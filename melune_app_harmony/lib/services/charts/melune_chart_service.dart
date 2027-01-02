import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/music_models.dart';
import '../kugou/kugou_api.dart';

/// 一个平台榜单的静态描述。rankId 就是各平台自己的榜单 id（酷狗 rankid /
/// 网易云 playlist id / QQ topId / 酷我 bangId），platform 用来区分归属。
class ChartPlatform {
  const ChartPlatform(this.id, this.label);

  final String id;
  final String label;
}

/// 多平台真实榜单：直接抓各平台自己的榜单接口，而不是拿「热歌」当关键词去搜索。
///
/// 酷狗侧继续复用 [KugouApi]（带登录态与签名），其余平台走公开接口直连；
/// 曲目统一落成 [Song]（hash 留空），播放时由 app 状态的「按歌名+歌手回查酷狗」
/// 那条支路补 hash，保证点哪首就播哪首、且核对是同一首歌。
class MeluneChartService {
  MeluneChartService._();

  static final MeluneChartService instance = MeluneChartService._();

  static const List<ChartPlatform> platforms = <ChartPlatform>[
    ChartPlatform('kugou', '酷狗'),
    ChartPlatform('netease', '网易云'),
    ChartPlatform('qq', 'QQ音乐'),
    ChartPlatform('kuwo', '酷我'),
    ChartPlatform('migu', '咪咕'),
  ];

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 12; HarmonyOS) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';

  Future<List<RankChartSummary>> charts(String platform) async {
    final live = await _chartsLive(platform);
    if (live.isNotEmpty) {
      _mem[platform] = live;
      unawaited(_persist(platform, live));
      return live;
    }
    // 网络失败（或平台风控）就退回上一次落盘的榜单，至少封面和前三首还在。
    return cachedCharts(platform);
  }

  Future<List<RankChartSummary>> _chartsLive(String platform) async {
    switch (platform) {
      case 'kugou':
        return KugouApi.instance.getRankList();
      case 'netease':
        return _neteaseChartsLive();
      case 'qq':
        return _qqChartsLive();
      case 'kuwo':
        return _kuwoChartsLive();
      case 'migu':
        return _miguCharts();
      default:
        return const <RankChartSummary>[];
    }
  }

  // ---------------------------------------------------------------------------
  // 平台级缓存：内存 + prefs。排行榜页首帧就能拿到「带封面」的榜单卡，
  // 不用等四五个详情请求打完（以前串行请求，慢网下就是一片占位图）。
  // ---------------------------------------------------------------------------

  static final Map<String, List<RankChartSummary>> _mem =
      <String, List<RankChartSummary>>{};

  static const String _cachePrefix = 'v3.charts.';

  Future<List<RankChartSummary>> cachedCharts(String platform) async {
    final hit = _mem[platform];
    if (hit != null && hit.isNotEmpty) return hit;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_cachePrefix$platform');
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final listRaw = decoded['list'];
      if (listRaw is! List) return const [];
      final out = <RankChartSummary>[];
      for (final e in listRaw) {
        if (e is Map) {
          try {
            out.add(RankChartSummary.fromJson(Map<String, dynamic>.from(e)));
          } catch (_) {}
        }
      }
      if (out.isNotEmpty) _mem[platform] = out;
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _persist(
    String platform,
    List<RankChartSummary> list,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_cachePrefix$platform',
        jsonEncode({
          'ts': DateTime.now().millisecondsSinceEpoch,
          'list': list.map((c) => c.toJson()).toList(),
        }),
      );
    } catch (_) {}
  }

  /// 封面地址统一升到 https：网易云 picUrl / QQ frontPicUrl 都是 http，
  /// 鸿蒙默认禁明文，原样塞给 Image 会直接黑图 —— 榜单卡片「没封面」就是这个。
  static String _https(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    if (s.startsWith('//')) return 'https:$s';
    if (s.startsWith('http://')) return 'https://${s.substring(7)}';
    return s;
  }

  /// 网易云：静态表里只有名字，封面和预览曲要去 playlist 详情取。
  /// 详情请求并发打（以前串行 4 个请求，慢网下卡片一直是占位图）。
  Future<List<RankChartSummary>> _neteaseChartsLive() async {
    return Future.wait(_neteaseCharts.map((c) async {
      var cover = '';
      var preview = const <String>[];
      try {
        final body = await _get(
          Uri.parse(
            'https://music.163.com/api/v3/playlist/detail?id=${c.rankId}&n=3&s=0',
          ),
          headers: <String, String>{
            'User-Agent': _ua,
            'Referer': 'https://music.163.com/',
            'Cookie': 'appver=8.10.90; os=pc',
          },
        );
        final decoded = _decode(body);
        final playlist = decoded is Map ? decoded['playlist'] : null;
        if (playlist is Map) {
          cover = _https((playlist['coverImgUrl'] ?? '').toString());
          final tracks = playlist['tracks'];
          if (tracks is List) {
            final names = <String>[];
            for (final t in tracks) {
              if (t is! Map) continue;
              final n = (t['name'] ?? '').toString().trim();
              if (n.isEmpty) continue;
              final a = _joinedNames(t['ar'] ?? t['artists']);
              names.add(a.isEmpty ? n : '$a - $n');
              if (names.length >= 3) break;
            }
            preview = names;
          }
        }
      } catch (_) {}
      return c.copyWith(coverUrl: cover, previewSongs: preview);
    }));
  }

  /// QQ：GetDetail 自带 frontPicUrl/headPicUrl（http），预览曲就是榜内前三。
  Future<List<RankChartSummary>> _qqChartsLive() async {
    return Future.wait(_qqCharts.map((c) async {
      var cover = '';
      var preview = const <String>[];
      try {
        final payload = <String, dynamic>{
          'comm': <String, dynamic>{'ct': 24, 'cv': 0},
          'topList': <String, dynamic>{
            'module': 'musicToplist.ToplistInfoServer',
            'method': 'GetDetail',
            'param': <String, dynamic>{
              'topId': c.rankId,
              'offset': 0,
              'num': 3,
              'period': '',
            },
          },
        };
        final body = await _post(
          Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
          jsonEncode(payload),
          headers: <String, String>{
            'User-Agent': _ua,
            'Referer': 'https://y.qq.com/',
            'Content-Type': 'application/json',
          },
        );
        final decoded = _decode(body);
        final node = decoded is Map ? decoded['topList'] : null;
        final d1 = node is Map ? node['data'] : null;
        final d2 = d1 is Map ? d1['data'] : null;
        if (d2 is Map) {
          cover = _https(
            (d2['frontPicUrl'] ?? d2['headPicUrl'] ?? d2['mbFrontPicUrl'] ?? '')
                .toString(),
          );
          final list = d2['song'] ?? d2['songInfoList'];
          if (list is List) {
            final names = <String>[];
            for (final s in list) {
              if (s is! Map) continue;
              final t = (s['title'] ?? s['name'] ?? '').toString().trim();
              if (t.isEmpty) continue;
              final singer = (s['singerName'] ?? '').toString().trim();
              names.add(singer.isEmpty ? t : '$singer - $t');
              if (names.length >= 3) break;
            }
            preview = names;
          }
        }
      } catch (_) {}
      return c.copyWith(coverUrl: cover, previewSongs: preview);
    }));
  }

  /// 酷我：榜单接口的 `banginfo.pic2` 才是官方榜海报；
  /// 曲目行里没有 albumcover 字段，所以别再拿第一首封面糊弄了。
  Future<List<RankChartSummary>> _kuwoChartsLive() async {
    return Future.wait(_kuwoCharts.map((c) async {
      var cover = '';
      var preview = const <String>[];
      try {
        final body = await _kuwoBody(c.rankId, 3);
        cover = _kuwoBangPic(body);
        final songs = _kuwoSongsFromBody(body);
        if (songs.isNotEmpty) {
          // pic2 是 2013 年的老海报（180px），糊在卡片上很难看；
          // 优先用榜内第一首的专辑封面（网易云搜同名曲取 picUrl），拿不到再用老海报。
          final art = await _neteaseSearchCover(
            '${songs.first.artist} ${songs.first.title}',
          );
          if (art.isNotEmpty) cover = art;
          preview = songs
              .map((s) => s.artist.isEmpty ? s.title : '${s.artist} - ${s.title}')
              .take(3)
              .toList();
        }
      } catch (_) {}
      return c.copyWith(coverUrl: cover, previewSongs: preview);
    }));
  }

  /// 网易云搜一首歌，取它的专辑封面（https）。拿不到就返回空串。
  Future<String> _neteaseSearchCover(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return '';
    try {
      final body = await _get(
        Uri.parse(
          // 老 /api/search/get 不返 picUrl，必须走 cloudsearch，字段在 al.picUrl
          'https://music.163.com/api/cloudsearch/pc?s=${Uri.encodeQueryComponent(kw)}'
          '&type=1&limit=1&offset=0',
        ),
        headers: <String, String>{
          'User-Agent': _ua,
          'Referer': 'https://music.163.com/',
          'Cookie': 'appver=8.10.90; os=pc',
        },
      );
      final decoded = _decode(body);
      final result = decoded is Map ? decoded['result'] : null;
      final songs = result is Map ? result['songs'] : null;
      if (songs is List && songs.isNotEmpty) {
        final first = songs.first;
        if (first is Map) {
          final al = first['al'];
          if (al is Map) {
            final pic = (al['picUrl'] ?? '').toString();
            if (pic.isNotEmpty) return _https(pic);
          }
          final album = first['album'];
          if (album is Map) {
            return _https((album['picUrl'] ?? '').toString());
          }
        }
      }
    } catch (_) {}
    return '';
  }

  /// 从榜单响应里抠 `banginfo` 的海报地址（pic2 优先，pic 兜底）。
  /// 注意 banginfo 里有嵌套的 `'phase':{}`，不能整段当扁平对象匹配，直接按字段抓。
  static String _kuwoBangPic(String body) {
    if (body.isEmpty) return '';
    var pic = _kuwoField(body, 'pic2');
    if (pic.isEmpty) {
      final head = body.contains('musiclist')
          ? body.substring(0, body.indexOf('musiclist'))
          : body;
      pic = _kuwoField(head, 'pic');
    }
    // kwcdn 域名没开 https，同路径在 img*.kuwo.cn 上可用（实测 200、同字节），换域名再升级。
    return _https(pic.replaceAll('.kwcdn.kuwo.cn', '.kuwo.cn'));
  }

  Future<List<Song>> tracks(
    RankChartSummary chart, {
    required String platform,
    int page = 1,
    int pageSize = 50,
  }) async {
    switch (platform) {
      case 'kugou':
        return KugouApi.instance
            .getRankSongs(chart.rankId, page: page, pageSize: pageSize);
      case 'netease':
        return _neteaseTracks(chart.rankId, pageSize);
      case 'qq':
        return _qqTracks(chart.rankId, pageSize);
      case 'kuwo':
        return _kuwoTracks(chart.rankId, pageSize);
      case 'migu':
        return _miguTracks(chart.rankId, pageSize);
      default:
        return const <Song>[];
    }
  }

  // ---------------------------------------------------------------------------
  // 网易云：/api/v3/playlist/detail 才回完整 tracks（老接口只剩 trackIds）
  // ---------------------------------------------------------------------------

  static const List<RankChartSummary> _neteaseCharts = <RankChartSummary>[
    RankChartSummary(
      rankId: 3778678,
      name: '网易云热歌榜',
      intro: '网易云音乐官方热歌榜',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'netease',
    ),
    RankChartSummary(
      rankId: 3779629,
      name: '网易云新歌榜',
      intro: '网易云音乐官方新歌榜',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'netease',
    ),
    RankChartSummary(
      rankId: 19723756,
      name: '网易云飙升榜',
      intro: '网易云音乐官方飙升榜',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'netease',
    ),
    RankChartSummary(
      rankId: 2884035,
      name: '网易云原创榜',
      intro: '网易云音乐原创音乐榜',
      updateFrequency: '每周',
      zone: '特色榜',
      platform: 'netease',
    ),
  ];

  Future<List<Song>> _neteaseTracks(int playlistId, int limit) async {
    final uri = Uri.parse(
      'https://music.163.com/api/v3/playlist/detail'
      '?id=$playlistId&n=$limit&s=0',
    );
    final body = await _get(uri, headers: <String, String>{
      'User-Agent': _ua,
      'Referer': 'https://music.163.com/',
      'Cookie': 'appver=8.10.90; os=pc',
    });
    if (body.isEmpty) return const <Song>[];
    final decoded = _decode(body);
    final playlist = decoded is Map ? decoded['playlist'] : null;
    final tracks = playlist is Map ? playlist['tracks'] : null;
    if (tracks is! List) return const <Song>[];
    final out = <Song>[];
    for (var i = 0; i < tracks.length; i++) {
      final raw = tracks[i];
      if (raw is! Map) continue;
      final title = (raw['name'] ?? '').toString().trim();
      if (title.isEmpty) continue;
      final ar = raw['ar'] ?? raw['artists'];
      final artist = _joinedNames(ar);
      final al = raw['al'] ?? raw['album'];
      final cover = al is Map ? (al['picUrl'] ?? '').toString() : '';
      final albumName = al is Map ? (al['name'] ?? '').toString() : '';
      final dt = raw['dt'] ?? raw['duration'];
      final durMs = dt is num ? dt.toInt() : int.tryParse('$dt') ?? 0;
      out.add(
        Song(
          id: 'ne_${raw['id'] ?? i}',
          hash: '',
          title: title,
          artist: artist.isEmpty ? '未知歌手' : artist,
          album: albumName,
          durationSec: durMs > 1000 ? durMs ~/ 1000 : durMs,
          coverUrl: _https(cover),
          sourcePlatform: '网易云',
        ),
      );
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // QQ 音乐：musicu.fcg + ToplistInfoServer.GetDetail，数据在 topList.data.data
  // ---------------------------------------------------------------------------

  static const List<RankChartSummary> _qqCharts = <RankChartSummary>[
    RankChartSummary(
      rankId: 26,
      name: 'QQ热歌榜',
      intro: 'QQ 音乐官方热歌榜',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'qq',
    ),
    RankChartSummary(
      rankId: 62,
      name: 'QQ飙升榜',
      intro: 'QQ 音乐官方飙升榜',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'qq',
    ),
    RankChartSummary(
      rankId: 27,
      name: 'QQ新歌榜',
      intro: 'QQ 音乐官方新歌榜',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'qq',
    ),
    RankChartSummary(
      rankId: 4,
      name: 'QQ流行指数榜',
      intro: 'QQ 音乐流行指数',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'qq',
    ),
    RankChartSummary(
      rankId: 58,
      name: 'QQ说唱榜',
      intro: 'QQ 音乐说唱榜',
      updateFrequency: '每周',
      zone: '曲风榜',
      platform: 'qq',
    ),
  ];

  Future<List<Song>> _qqTracks(int topId, int limit) async {
    final payload = <String, dynamic>{
      'comm': <String, dynamic>{'ct': 24, 'cv': 0},
      'topList': <String, dynamic>{
        'module': 'musicToplist.ToplistInfoServer',
        'method': 'GetDetail',
        'param': <String, dynamic>{
          'topId': topId,
          'offset': 0,
          'num': limit,
          'period': '',
        },
      },
    };
    final body = await _post(
      Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
      jsonEncode(payload),
      headers: <String, String>{
        'User-Agent': _ua,
        'Referer': 'https://y.qq.com/',
        'Content-Type': 'application/json',
      },
    );
    if (body.isEmpty) return const <Song>[];
    final decoded = _decode(body);
    if (decoded is! Map) return const <Song>[];
    final node = decoded['topList'];
    final data1 = node is Map ? node['data'] : null;
    final data2 = data1 is Map ? data1['data'] : null;
    // 实测：ToplistInfoServer.GetDetail 的曲目在 data.data.song（不是 songInfoList）
    final rawList = data2 is Map ? (data2['song'] ?? data2['songInfoList']) : null;
    if (rawList is! List) return const <Song>[];
    final out = <Song>[];
    for (var i = 0; i < rawList.length; i++) {
      final raw = rawList[i];
      if (raw is! Map) continue;
      final title = _stripExt((raw['title'] ?? raw['name'] ?? '').toString());
      if (title.isEmpty) continue;
      // 实测曲目是扁平结构：singerName 直接是字符串；老结构才是 singer 列表
      final singerList = _joinedNames(raw['singer']);
      final singerFlat = (raw['singerName'] ?? '').toString().trim();
      final singer = singerFlat.isNotEmpty ? singerFlat : singerList;
      final albumMid = (raw['albumMid'] ?? '').toString();
      final albumName = raw['album'] is Map
          ? (raw['album']['name'] ?? '').toString()
          : '';
      final interval = raw['interval'] ?? raw['songInterval'];
      final dur = interval is num
          ? interval.toInt()
          : int.tryParse('$interval') ?? 0;
      out.add(
        Song(
          id: 'qq_${raw['mid'] ?? raw['songId'] ?? i}',
          hash: '',
          title: title,
          artist: singer.isEmpty ? '未知歌手' : singer,
          album: albumName,
          durationSec: dur,
          // 榜内曲目自带 cover（https），只有老结构才需要拿 albumMid 拼
          coverUrl: _https((raw['cover'] ?? '').toString()).isNotEmpty
              ? _https((raw['cover'] ?? '').toString())
              : (albumMid.isEmpty
                  ? ''
                  : 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$albumMid.jpg'),
          sourcePlatform: 'QQ音乐',
        ),
      );
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // 酷我：ksong.s 不是合法 JSON（单引号 + ks_data= 前缀），只能按段剖
  // ---------------------------------------------------------------------------

  static const List<RankChartSummary> _kuwoCharts = <RankChartSummary>[
    RankChartSummary(
      rankId: 3,
      name: '酷我热歌榜',
      intro: '酷我音乐季度热歌',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'kuwo',
    ),
    RankChartSummary(
      rankId: 5,
      name: '酷我新歌榜',
      intro: '酷我音乐新歌抢先',
      updateFrequency: '每天',
      zone: '热门榜',
      platform: 'kuwo',
    ),
    RankChartSummary(
      rankId: 98,
      name: '酷我流行金曲榜',
      intro: '酷我音乐流行金曲',
      updateFrequency: '每周',
      zone: '热门榜',
      platform: 'kuwo',
    ),
    RankChartSummary(
      rankId: 104,
      name: '酷我网络热歌榜',
      intro: '酷我音乐网络热歌',
      updateFrequency: '每周',
      zone: '特色榜',
      platform: 'kuwo',
    ),
    RankChartSummary(
      rankId: 11,
      name: '酷我情歌榜',
      intro: '酷我音乐情歌榜',
      updateFrequency: '每周',
      zone: '曲风榜',
      platform: 'kuwo',
    ),
    RankChartSummary(
      rankId: 6,
      name: '酷我经典金曲榜',
      intro: '酷我音乐经典金曲',
      updateFrequency: '每周',
      zone: '特色榜',
      platform: 'kuwo',
    ),
  ];

  Future<List<Song>> _kuwoTracks(int bangId, int limit) async {
    final body = await _kuwoBody(bangId, limit);
    if (body.isEmpty) return const <Song>[];
    return _kuwoSongsFromBody(body);
  }

  Future<String> _kuwoBody(int bangId, int limit) {
    // 必须走 https：鸿蒙默认禁明文，http 版接口在真机上直接失败，
    // 结果就是「酷我榜单没有封面、也没有前三首」（实测 https 同参数 200、同数据）。
    return _get(
      Uri.parse(
        'https://kbangserver.kuwo.cn/ksong.s?f=json&type=bang&data=content'
        '&bangid=$bangId&pn=0&rn=$limit&show_copyright_off=0',
      ),
      headers: <String, String>{'User-Agent': _ua},
    );
  }

  List<Song> _kuwoSongsFromBody(String body) {
    final out = <Song>[];
    final itemRe = RegExp(r'\{[^{}]*\}');
    for (final m in itemRe.allMatches(body)) {
      final seg = m.group(0);
      if (seg == null) continue;
      final title = _stripExt(_kuwoField(seg, 'name'));
      if (title.isEmpty) continue;
      final artist = _kuwoField(seg, 'artist');
      if (artist.isEmpty) continue;
      final album = _kuwoField(seg, 'album');
      final id = _kuwoField(seg, 'id');
      final dur = int.tryParse(_kuwoField(seg, 'duration')) ?? 0;
      final cover = _kuwoField(seg, 'albumcover');
      out.add(
        Song(
          id: 'kuwo_${id.isEmpty ? out.length : id}',
          hash: '',
          title: title,
          artist: artist,
          album: album,
          durationSec: dur,
          coverUrl: cover.isEmpty
              ? ''
              : _https(cover.replaceAll('.kwcdn.kuwo.cn', '.kuwo.cn')),
          sourcePlatform: '酷我',
        ),
      );
    }
    return out;
  }

  static String _kuwoField(String seg, String key) {
    final re = RegExp(
      "['\"]$key['\"]\\s*:\\s*['\"]([^'\"]*)['\"]",
      caseSensitive: false,
    );
    final m = re.firstMatch(seg);
    final v = m?.group(1) ?? '';
    return v.replaceAll(r'\/', '/').trim();
  }

  // ---------------------------------------------------------------------------
  // 咪咕：目录走 rank-index v2.0（特色榜/尖叫榜/精选榜单），曲目走 rank-info v1.0，
  // 每页 50 或 100 首、无需登录；曲目本体是 contents[].songData 的 JSON 字符串。
  // ---------------------------------------------------------------------------

  static const String _miguIndexUrl =
      'https://app.u.nf.migu.cn/bmw/rank/rank-index/v2.0';
  static const String _miguSongsUrl =
      'https://app.c.nf.migu.cn/bmw/rank/rank-info/v1.0';

  /// 目录接口不可用时的兜底（真机首屏不至于空）——这些 rankId 都已实测可出曲。
  static const List<RankChartSummary> _miguFallbackCharts =
      <RankChartSummary>[
        RankChartSummary(
          rankId: 83048887,
          name: '咪咕全网热歌榜',
          intro: '咪咕音乐 · 全网热歌',
          updateFrequency: '每天',
          zone: '特色榜',
          platform: 'migu',
        ),
        RankChartSummary(
          rankId: 83049014,
          name: '咪咕抖音热歌榜',
          intro: '咪咕音乐 · 抖音热歌',
          updateFrequency: '每天',
          zone: '特色榜',
          platform: 'migu',
        ),
        RankChartSummary(
          rankId: 83048867,
          name: '咪咕免费热歌榜',
          intro: '咪咕音乐 · 免费热歌',
          updateFrequency: '每天',
          zone: '特色榜',
          platform: 'migu',
        ),
        RankChartSummary(
          rankId: 83049056,
          name: '咪咕收藏人气榜',
          intro: '咪咕音乐 · 收藏人气',
          updateFrequency: '每天',
          zone: '特色榜',
          platform: 'migu',
        ),
        RankChartSummary(
          rankId: 76557745,
          name: '咪咕会员臻爱榜',
          intro: '咪咕音乐 · 会员臻爱',
          updateFrequency: '每天',
          zone: '特色榜',
          platform: 'migu',
        ),
        RankChartSummary(
          rankId: 83176390,
          name: '咪咕国风热歌榜',
          intro: '咪咕音乐 · 国风热歌',
          updateFrequency: '每天',
          zone: '尖叫榜',
          platform: 'migu',
        ),
        RankChartSummary(
          rankId: 23189399,
          name: '咪咕内地榜',
          intro: '咪咕音乐 · 内地榜',
          updateFrequency: '每天',
          zone: '尖叫榜',
          platform: 'migu',
        ),
      ];

  Future<List<RankChartSummary>> _miguCharts() async {
    final body = await _get(
      Uri.parse(_miguIndexUrl),
      headers: <String, String>{'User-Agent': _ua},
    );
    if (body.isEmpty) return _miguFallbackCharts;
    final decoded = _decode(body);
    if (decoded is! Map) return _miguFallbackCharts;
    final data = decoded['data'];
    final groups = data is Map ? data['contents'] : null;
    if (groups is! List) return _miguFallbackCharts;

    final out = <RankChartSummary>[];
    final seen = <int>{};
    for (final group in groups) {
      if (group is! Map) continue;
      final style = (group['style'] ?? '').toString().trim();
      final zoneRaw = style.replaceFirst('咪咕', '');
      final zone = zoneRaw.isEmpty ? '热门榜' : zoneRaw;
      final items = group['contents'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map) continue;
        final id = int.tryParse((item['rankId'] ?? '').toString());
        final name = (item['rankName'] ?? '').toString().trim();
        if (id == null || name.isEmpty || !seen.add(id)) continue;
        // 尖叫榜/精选榜分组里会带几条曲目预览（txt=歌名、txt2=歌手）
        final previews = <String>[];
        final inner = item['contents'];
        if (inner is List) {
          for (final p in inner) {
            if (p is! Map) continue;
            final t = (p['txt'] ?? '').toString().trim();
            if (t.isEmpty) continue;
            final a = (p['txt2'] ?? '').toString().trim();
            previews.add(a.isEmpty ? t : '$t - $a');
            if (previews.length >= 3) break;
          }
        }
        out.add(
          RankChartSummary(
            rankId: id,
            name: name,
            intro: '咪咕音乐 · ${style.isEmpty ? '榜单' : style}',
            updateFrequency: '每天',
            coverUrl: _https((item['imageUrl'] ?? '').toString()),
            zone: zone,
            previewSongs: previews,
            platform: 'migu',
          ),
        );
      }
    }
    return out.isEmpty ? _miguFallbackCharts : out;
  }

  Future<List<Song>> _miguTracks(int rankId, int limit) async {
    final out = <Song>[];
    for (var page = 1; page <= 4; page++) {
      final body = await _get(
        Uri.parse('$_miguSongsUrl?pageNo=$page&rankId=$rankId'),
        headers: <String, String>{'User-Agent': _ua},
      );
      if (body.isEmpty) break;
      final decoded = _decode(body);
      if (decoded is! Map) break;
      final data = decoded['data'];
      final items = data is Map ? data['contents'] : null;
      if (items is! List || items.isEmpty) break;

      for (final item in items) {
        if (item is! Map) continue;
        final rawSong = item['songData'];
        final songRaw = rawSong is String ? _decode(rawSong) : rawSong;
        if (songRaw is! Map) continue;
        final title = (songRaw['songName'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final artist = _joinedNames(songRaw['singerList']);
        final contentId = (songRaw['contentId'] ??
                songRaw['copyrightId'] ??
                songRaw['songId'] ??
                '')
            .toString();
        final durRaw = songRaw['duration'];
        var dur = durRaw is num ? durRaw.toInt() : int.tryParse('$durRaw') ?? 0;
        // 咪咕 duration 单位是秒；个别字段会给毫秒，超过 9999 就按毫秒折回。
        if (dur > 9999) dur = dur ~/ 1000;
        final cover = (songRaw['img1'] ??
                songRaw['img2'] ??
                songRaw['img3'] ??
                songRaw['albumImg'] ??
                '')
            .toString();
        out.add(
          Song(
            id: 'migu_${contentId.isEmpty ? '${rankId}_${out.length}' : contentId}',
            hash: '',
            title: _stripExt(title),
            artist: artist.isEmpty ? '未知歌手' : artist,
            album: (songRaw['album'] ?? '').toString(),
            durationSec: dur,
            coverUrl: cover,
            sourcePlatform: '咪咕',
          ),
        );
        if (out.length >= limit) return out;
      }

      final hasNext = data is Map && data['hasNextPage'] == true;
      if (!hasNext) break;
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // 公共小工具
  // ---------------------------------------------------------------------------

  static Future<String> _get(
    Uri uri, {
    required Map<String, String> headers,
    int timeoutSec = 8,
  }) async {
    final client = HttpClient()..connectionTimeout = Duration(seconds: timeoutSec);
    try {
      final req = await client.getUrl(uri);
      headers.forEach(req.headers.set);
      final res = await req.close().timeout(Duration(seconds: timeoutSec));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>();
        return '';
      }
      return await res.transform(utf8.decoder).join();
    } catch (_) {
      return '';
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _post(
    Uri uri,
    String body, {
    required Map<String, String> headers,
    int timeoutSec = 8,
  }) async {
    final client = HttpClient()..connectionTimeout = Duration(seconds: timeoutSec);
    try {
      final req = await client.postUrl(uri);
      headers.forEach(req.headers.set);
      req.add(utf8.encode(body));
      final res = await req.close().timeout(Duration(seconds: timeoutSec));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>();
        return '';
      }
      return await res.transform(utf8.decoder).join();
    } catch (_) {
      return '';
    } finally {
      client.close(force: true);
    }
  }

  static dynamic _decode(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  static String _joinedNames(dynamic raw) {
    if (raw is! List) return '';
    final names = <String>[];
    for (final item in raw) {
      if (item is Map) {
        final n = (item['name'] ?? item['singerName'] ?? '').toString().trim();
        if (n.isNotEmpty) names.add(n);
      } else if (item != null) {
        final n = item.toString().trim();
        if (n.isNotEmpty) names.add(n);
      }
    }
    return names.join('/');
  }

  static String _stripExt(String raw) {
    var s = raw.trim();
    s = s.replaceAll(RegExp(r'\.(mp3|flac|m4a|wav|ape|ogg|aac)$', caseSensitive: false), '');
    return s.trim();
  }
}
