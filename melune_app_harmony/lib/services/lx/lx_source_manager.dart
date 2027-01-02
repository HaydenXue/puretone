import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/lx/lx_js_engine.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';

/// 调试用：把捆包里的脚本当成一条音源自动导入（验证真实社区脚本能否跑通）。
/// 置空即关闭该自检入口。
/// `demo_kw.js` 是「酷我直连」示例音源，能真的换到可播放直链，验证完取址链路。
const List<String> kLxBundledDevSources = [
  'assets/lx/demo_kw.js',
];

/// 早期自检用的两条源，后端（公共聚合 API / onrender 服务）已失效，载入时清掉。
const Set<String> kLxDeprecatedSources = {
  'dev_test.js',
  'dev_test2.js',
  'dev_test3.js',
};

/// 一个导入的洛雪（LX）自定义源。
class LxSourceEntry {
  LxSourceEntry({
    required this.fileName,
    required this.code,
    this.enabled = true,
    this.status = 'idle',
    this.displayName = '',
    this.error = '',
    this.qualitys = const [],
    this.sources = const {},
    this.importedAt = 0,
  });

  final String fileName;
  final String code;
  bool enabled;

  /// idle / inited / error
  String status;
  String displayName;
  String error;
  List<String> qualitys;

  /// 脚本自报支持的源：`kw` / `kg` / `tx` / `wy` / `mg` …，值是 {name, actions, qualitys}
  Map<String, dynamic> sources;
  final int importedAt;

  String get id => fileName;

  bool get hasMusicUrlAction {
    for (final v in sources.values) {
      final actions = (v is Map && v['actions'] is List)
          ? (v['actions'] as List).map((e) => '$e').toList()
          : const <String>[];
      if (actions.contains('musicUrl')) return true;
    }
    return false;
  }

  bool get hasLyricAction {
    for (final v in sources.values) {
      final actions = (v is Map && v['actions'] is List)
          ? (v['actions'] as List).map((e) => '$e').toList()
          : const <String>[];
      if (actions.contains('lyric')) return true;
    }
    return false;
  }

  /// 该源能不能给 `source`（我们这边基本只有酷狗 kw）取址
  bool supports(String source) {
    if (sources.isEmpty) return true;
    if (sources.containsKey(source)) return true;
    return sources.keys.any((k) => k == '*' || k.isEmpty);
  }

  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'code': code,
    'enabled': enabled,
    'displayName': displayName,
    'qualitys': qualitys,
    'importedAt': importedAt,
  };

  factory LxSourceEntry.fromJson(Map<String, dynamic> j) => LxSourceEntry(
    fileName: '${j['fileName'] ?? ''}',
    code: '${j['code'] ?? ''}',
    enabled: j['enabled'] != false,
    displayName: '${j['displayName'] ?? ''}',
    qualitys: (j['qualitys'] is List)
        ? (j['qualitys'] as List).map((e) => '$e').toList()
        : const [],
    importedAt: (j['importedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 洛雪音源管理：导入、持久化、初始化握手、按歌取址 / 取歌词。
///
/// 说明：洛雪自定义源不是搜索源，它只负责「给定一首歌的源内标识 → 播放地址/歌词」。
/// 因此这里接在「播放取址」链路上：酷狗直链拿不到时，交给已启用的 .js 源解。
class LxSourceManager extends ChangeNotifier {
  LxSourceManager._();

  static final LxSourceManager instance = LxSourceManager._();

  /// 自检时打开，把每个源/每个平台的取址尝试都打到 hilog。
  static bool verbose = false;

  static const _storeKey = 'lx/sources.json';

  final List<LxSourceEntry> sources = [];
  bool _loaded = false;
  bool _initializing = false;
  String lastInitError = '';

  List<LxSourceEntry> get enabledSources =>
      sources.where((e) => e.enabled).toList(growable: false);

  bool get hasEnabledSource => enabledSources.isNotEmpty;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await AtomicFileStore.instance.readJson(_storeKey);
      final list = raw?['sources'];
      if (list is List) {
        for (final item in list) {
          if (item is Map) {
            sources.add(
              LxSourceEntry.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[LX] load failed: $e');
    }
    final before = sources.length;
    sources.removeWhere((e) => kLxDeprecatedSources.contains(e.fileName));
    if (sources.length != before) {
      await _persist();
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      await AtomicFileStore.instance.writeJsonAtomic(_storeKey, {
        'sources': sources.map((e) => e.toJson()).toList(),
      });
    } catch (e) {
      debugPrint('[LX] persist failed: $e');
    }
  }

  /// 从系统文件选择器导入 .js 音源（可多次导入，同名覆盖）。
  /// 导入脚本。一次可以选多个文件（洛雪/安妮系的脚本常常成堆），
  /// 逐个导入并统计成功数，别让用户一个文件点一次。
  Future<({bool ok, String message})> importFromPicker() async {
    final pick = await MeluneNativeSystem.instance.pickFileTextMulti(
      extensions: const ['js'],
      maxSelect: 50,
    );
    if (pick.cancelled) {
      return (ok: false, message: '已取消');
    }
    final usable = pick.files
        .where((f) => f.text.trim().isNotEmpty)
        .toList();
    if (usable.isEmpty) {
      final firstError = pick.files
          .firstWhere((f) => f.error.isNotEmpty, orElse: () => (name: '', text: '', error: ''))
          .error;
      return (
        ok: false,
        message: firstError.isNotEmpty ? firstError : '所选文件内容为空',
      );
    }
    var okCount = 0;
    final failed = <String>[];
    for (final file in usable) {
      final res = await addSource(file.name, file.text);
      if (res.ok) {
        okCount += 1;
      } else {
        failed.add(file.name);
      }
    }
    if (usable.length == 1) {
      return (
        ok: okCount == 1,
        message: failed.isEmpty ? '已导入：${usable.first.name}' : '已导入但初始化失败：${failed.first}',
      );
    }
    final tail = failed.isEmpty
        ? ''
        : '，${failed.length} 个初始化失败（${failed.take(3).join('、')}${failed.length > 3 ? '…' : ''}）';
    return (
      ok: okCount > 0,
      message: '已导入 $okCount/${usable.length} 个音源$tail',
    );
  }

  Future<({bool ok, String message})> addSource(
    String fileName,
    String code, {
    bool autoInit = true,
  }) async {
    final name = fileName.trim().isEmpty ? '未命名音源.js' : fileName.trim();
    sources.removeWhere((e) => e.fileName == name);
    final entry = LxSourceEntry(
      fileName: name,
      code: code,
      importedAt: DateTime.now().millisecondsSinceEpoch,
    );
    sources.add(entry);
    await _persist();
    notifyListeners();
    if (autoInit) {
      await initSource(entry);
    }
    return (
      ok: entry.status == 'inited',
      message: entry.status == 'inited'
          ? '已导入：${entry.displayName.isEmpty ? name : entry.displayName}'
          : '已导入，但初始化失败：${entry.error}',
    );
  }

  Future<({bool ok, String message})> importBundledDevSource(String assetPath) async {
    final name = assetPath.split('/').last;
    try {
      final code = await rootBundle.loadString(assetPath);
      debugPrint('[LX] bundled load $name len=${code.length}');
      return await addSource(name, code);
    } catch (e) {
      debugPrint('[LX] bundled load failed $name: $e');
      return (ok: false, message: '内置自检源读取失败：$e');
    }
  }

  Future<void> removeSource(String fileName) async {
    sources.removeWhere((e) => e.fileName == fileName);
    await _persist();
    notifyListeners();
  }

  Future<void> setEnabled(String fileName, bool enabled) async {
    final e = sources.where((s) => s.fileName == fileName).firstOrNull;
    if (e == null) return;
    e.enabled = enabled;
    await _persist();
    notifyListeners();
    if (enabled && e.status != 'inited') {
      await initSource(e);
    }
  }

  /// 从脚本头部的 `@version` 注释里取版本号（洛雪脚本惯例），取不到回落 1.0.0。
  static String _scriptVersion(String code) {
    final head = code.length > 4000 ? code.substring(0, 4000) : code;
    final m = RegExp(r'@version\s+([^\s*]+)').firstMatch(head);
    final v = m?.group(1)?.trim();
    return (v == null || v.isEmpty) ? '1.0.0' : v;
  }

  /// 唤醒沙箱 + 灌脚本 + 收 inited
  Future<void> initSource(LxSourceEntry entry) async {
    final engine = LxJsEngine.instance;
    final res = await engine.loadScript(
      entry.code,
      id: entry.fileName,
      info: {
        'name': entry.fileName,
        'description': '',
        // 社区脚本会拿 currentScriptInfo.version 去服务端索引（野草：vinfo[version]），
        // 所以必须用脚本头部声明的真实版本号，不能写死 1.0.0。
        'version': _scriptVersion(entry.code),
        'author': 'community',
        'homepage': '',
        'rawScript': entry.code,
      },
    );
    if (res['ok'] != true) {
      entry.status = 'error';
      entry.error = '${res['error'] ?? '脚本执行失败'}';
      debugPrint('[LX] load fail ${entry.fileName}: ${entry.error}');
      notifyListeners();
      return;
    }
    final inited = res['inited'];
    if (inited is! Map) {
      entry.status = 'error';
      entry.error = '脚本没有上报 inited（缺 lx.send(EVENT_NAMES.inited)）';
      notifyListeners();
      return;
    }
    // 洛雪对 inited 的判定是「没写 status: false 就算成功」：社区脚本里有不少
    // 只发 {sources} 的（例如「野草」），所以这里不能硬要求 status == true。
    if (inited['status'] == false) {
      entry.status = 'error';
      entry.error = '${inited['message'] ?? '脚本初始化返回失败'}';
      notifyListeners();
      return;
    }
    entry.status = 'inited';
    entry.error = '';
    entry.displayName = '${inited['name'] ?? entry.fileName}';
    entry.qualitys = (inited['qualitys'] is List)
        ? (inited['qualitys'] as List).map((e) => '$e').toList()
        : const [];
    entry.sources = (inited['sources'] is Map)
        ? Map<String, dynamic>.from(inited['sources'] as Map)
        : const {};
    debugPrint(
        '[LX] inited ${entry.fileName} => name=${entry.displayName} '
        'sources=${entry.sources.keys.join(",")} qualitys=${entry.qualitys.join(",")}');
    notifyListeners();
  }

  Future<void> initAll() async {
    await load();
    if (_initializing) return;
    _initializing = true;
    lastInitError = '';
    try {
      for (final entry in enabledSources) {
        if (entry.status == 'inited') continue;
        await initSource(entry);
      }
    } finally {
      _initializing = false;
    }
  }

  /// 洛雪官方的 musicInfo 是「meta 里塞一份」，但社区脚本大量直接读顶层
  /// （野草🌾 取址就是 `musicInfo.hash`，只给 meta 它会拼出 …/undefined/…），
  /// 所以两个位置都给。
  Map<String, dynamic> _musicInfo(
    Song song,
    String source, {
    String kgHash = '',
  }) {
    // 跨平台曲目（QQ/网易云/汽水榜）本身没有酷狗 hash，但「同名匹配」能查到一个。
    // 酷狗平台优先用这个 hash，否则脚本只能拿到空 id 去拼 …/kg//320k。
    final hash = song.hash.isNotEmpty
        ? song.hash
        : (source == 'kg' ? kgHash : '');
    final nid = hash.isNotEmpty ? hash : song.id;
    final meta = <String, dynamic>{
      'songId': nid,
      'songmid': nid,
      'albumName': song.album,
      'duration': song.durationSec,
      'quality': '',
    };
    // 社区脚本大量写 `musicInfo.hash ?? musicInfo.songmid`：只要把空串塞进 hash，
    // `??` 就认为它「有值」，于是拼出 …/url/tx//320k 这种空 id 请求（真机实测 404）。
    // 所以空值一律不写这个键，让脚本的兜底顺序生效。
    if (hash.isNotEmpty) meta['hash'] = hash;
    if ((song.hash320 ?? '').isNotEmpty) meta['hash320'] = song.hash320;
    if ((song.hashFlac ?? '').isNotEmpty) meta['hashFlac'] = song.hashFlac;
    if ((song.albumId ?? '').isNotEmpty) {
      meta['albumId'] = song.albumId;
      meta['albumMid'] = song.albumId;
    }
    if (song.coverUrl.isNotEmpty) meta['pic'] = song.coverUrl;
    return <String, dynamic>{
      'source': source,
      'name': song.title,
      'singer': song.artist,
      'interval': _mmss(song.durationSec * 1000),
      'meta': meta,
      ...meta,
    };
  }

  /// 洛雪兼容源支持的平台代号（酷狗/酷我/QQ/网易/咪咕/本地）。
  static const List<String> _lxPlatforms = ['kg', 'kw', 'tx', 'wy', 'mg', 'local'];

  /// 猜这首歌在洛雪源里的平台代号，猜不到就把全部平台依次试一遍。
  List<String> _platformCandidates(Song song) {
    final out = <String>[];
    final p = (song.sourcePlatform ?? '').toLowerCase();
    if (p.isNotEmpty) {
      const map = {
        'kugou': 'kg',
        'kg': 'kg',
        'kuwo': 'kw',
        'kw': 'kw',
        'tencent': 'tx',
        'qq': 'tx',
        'tx': 'tx',
        'netease': 'wy',
        'wy': 'wy',
        'migu': 'mg',
        'mg': 'mg',
      };
      for (final e in map.entries) {
        if (p.contains(e.key)) {
          out.add(e.value);
          break;
        }
      }
    }
    for (final x in _lxPlatforms) {
      if (!out.contains(x)) out.add(x);
    }
    return out;
  }

  /// 这个源在这个平台上到底给哪些音质（社区源大多只写 128k，硬要 320k 会直接空手）。
  String _qualityFor(
    LxSourceEntry entry,
    String platform,
    String requested,
  ) {
    final meta = entry.sources[platform];
    final raw = (meta is Map) ? meta['qualitys'] : null;
    final qs = (raw is List) ? raw.map((e) => '$e').toList() : const <String>[];
    if (qs.isEmpty) return requested;
    if (qs.contains(requested)) return requested;
    for (final c in const ['320k', '128k', 'flac', 'flac24bit', '192k']) {
      if (qs.contains(c)) return c;
    }
    return requested;
  }

  /// 把已启用的洛雪源摊成「换源/解灰」候选，供播放页的换源面板直接列出来。
  ///
  /// 以前换源面板只认商店里的音源插件，装了内置 .js 源反而在面板里看不到，
  /// 用户得先把洛雪拖到顺位第一才可能被问到。这里每个能取址的源给一条候选，
  /// sourceId 用 `lx:<文件名>`，播放时由 [resolve] 现取地址。
  List<AudioSourceCandidate> candidatesFor(
    Song song, {
    AudioQuality quality = AudioQuality.high320,
  }) {
    final out = <AudioSourceCandidate>[];
    for (final e in enabledSources) {
      if (e.status != 'inited' || !e.hasMusicUrlAction) continue;
      out.add(
        AudioSourceCandidate(
          sourceId: 'lx:${e.fileName}',
          sourceName: e.displayName.isEmpty ? e.fileName : e.displayName,
          title: song.title,
          artist: song.artist,
          album: song.album,
          quality: quality.label,
          durationSec: song.durationSec,
          rawCandidate: {'lxSource': e.fileName},
        ),
      );
    }
    return out;
  }

  /// 只问某一条洛雪源取址（换源面板点选后走这里，而不是把所有源轮一遍）。
  Future<ResolvedPlayStream?> resolveWith(
    String fileName,
    Song song, {
    String quality = '320k',
    String kgHash = '',
  }) async {
    await load();
    LxSourceEntry? entry;
    for (final e in sources) {
      if (e.fileName == fileName) {
        entry = e;
        break;
      }
    }
    if (entry == null || entry.status != 'inited') return null;
    if (!LxJsEngine.instance.isBooted) {
      await initAll();
    }
    if (!await LxJsEngine.instance.ensureScript(entry.fileName, entry.code)) {
      return null;
    }
    for (final platform in _platformCandidates(song)) {
      if (entry.sources.isNotEmpty && !entry.supports(platform)) continue;
      final askQuality = _qualityFor(entry, platform, quality);
      final info = _musicInfo(song, platform, kgHash: kgHash);
      final res = await LxJsEngine.instance.request('musicUrl', {
        'source': platform,
        'info': {'musicInfo': info, 'type': askQuality},
      });
      final data = res?['data'];
      var url = '';
      if (data is Map) {
        url = '${data['url'] ?? ''}'.trim();
        if (url.isEmpty && data['urls'] is List) {
          final urls = data['urls'] as List;
          if (urls.isNotEmpty) url = '${urls.first}'.trim();
        }
      }
      if (url.isEmpty) {
        final err = '${res?['error'] ?? res?['message'] ?? ''}'.trim();
        await LxJsEngine.instance.logVia(
          '[URL] ${entry.fileName} $platform $askQuality id=${info['hash'] ?? info['songmid']} '
          '=> miss ${err.isEmpty ? '' : err}',
        );
        continue;
      }
      await LxJsEngine.instance.logVia(
        '[URL] ${entry.fileName} $platform $askQuality id=${info['hash'] ?? info['songmid']} '
        '=> hit host=${Uri.tryParse(url)?.host ?? '?'}',
      );
      return ResolvedPlayStream(
        url: url,
        quality: _qualityFromLabel(
          '${data is Map ? data['quality'] ?? quality : quality}',
        ),
        sourceLabel: entry.displayName.isEmpty ? entry.fileName : entry.displayName,
      );
    }
    return null;
  }

  /// 依次问所有已启用的源要播放地址，第一个给出来的就用。
  Future<ResolvedPlayStream?> resolve(
    Song song, {
    String quality = '320k',
    String kgHash = '',
  }) async {
    await load();
    final candidates = enabledSources.where((e) => e.hasMusicUrlAction).toList();
    if (candidates.isEmpty) return null;
    if (!LxJsEngine.instance.isBooted) {
      await initAll();
    }
    for (final platform in _platformCandidates(song)) {
      for (final entry in candidates) {
        if (entry.status != 'inited') continue;
        if (entry.sources.isNotEmpty && !entry.supports(platform)) continue;
        if (!await LxJsEngine.instance.ensureScript(entry.fileName, entry.code)) {
          continue;
        }
        final askQuality = _qualityFor(entry, platform, quality);
        final res = await LxJsEngine.instance.request('musicUrl', {
          'source': platform,
          'info': {
            'musicInfo': _musicInfo(song, platform, kgHash: kgHash),
            'type': askQuality,
          },
        });
        if (res == null) continue;
        final data = res['data'];
        var url = '';
        if (data is Map) {
          url = '${data['url'] ?? ''}'.trim();
          if (url.isEmpty && data['urls'] is List) {
            final urls = data['urls'] as List;
            if (urls.isNotEmpty) url = '${urls.first}'.trim();
          }
        }
        if (url.isEmpty) {
          final err = '${res['error'] ?? res['message'] ?? ''}'.trim();
          if (err.isNotEmpty) entry.error = err;
          debugPrint('[LX] ${entry.fileName} $platform 取址失败: $err');
          if (verbose) {
            await LxJsEngine.instance.logVia(
              '[TRY] ${entry.fileName} $platform $askQuality hash=${song.hash} '
              '=> ${err.isEmpty ? "空地址" : err}',
            );
          }
          continue;
        }
        debugPrint('[LX] ${entry.fileName} $platform 取址成功 len=${url.length}');
        return ResolvedPlayStream(
          url: url,
          quality:
              _qualityFromLabel('${data is Map ? data['quality'] ?? quality : quality}'),
          sourceLabel: entry.displayName.isEmpty ? entry.fileName : entry.displayName,
        );
      }
    }
    return null;
  }

  /// 歌词：歌词舞台/播放页拿不到酷狗歌词时的兜底
  ///
  /// 注意：歌词是按「歌名 + 歌手」找的，跨平台都成立，所以这里不像取址那样
  /// 死卡平台是不是对得上——先试平台对得上的源，再试其余的源。
  Future<String?> lyricFor(Song song) async {
    await load();
    final candidates = enabledSources.where((e) => e.hasLyricAction).toList();
    if (candidates.isEmpty) return null;
    if (!LxJsEngine.instance.isBooted) {
      await initAll();
    }
    final platforms = _platformCandidates(song);
    final p0 = platforms.first;
    // 每个源只问一次（歌词是按名字找的，换平台问 6 次纯属浪费请求）
    final ordered = <(LxSourceEntry, String)>[];
    for (final e in candidates) {
      if (e.sources.isEmpty || e.supports(p0)) ordered.add((e, p0));
    }
    for (final e in candidates) {
      if (e.sources.isNotEmpty && !e.supports(p0)) {
        ordered.add((e, e.sources.keys.first));
      }
    }
    for (final (entry, platform) in ordered) {
      if (entry.status != 'inited') continue;
      if (!await LxJsEngine.instance.ensureScript(entry.fileName, entry.code)) {
        continue;
      }
      final res = await LxJsEngine.instance.request('lyric', {
        'source': platform,
        'info': {'musicInfo': _musicInfo(song, platform)},
      });
      final data = res?['data'];
      if (data is Map) {
        final lrc = '${data['lyric'] ?? ''}'.trim();
        if (lrc.isNotEmpty) {
          if (verbose) {
            await LxJsEngine.instance.logVia(
              '[LYRIC] ${entry.fileName} $platform hit len=${lrc.length}',
            );
          }
          return lrc;
        }
      }
      final err = '${res?['error'] ?? ''}'.trim();
      if (verbose) {
        await LxJsEngine.instance.logVia(
          '[LYRIC] ${entry.fileName} $platform miss ${err.isEmpty ? "" : "=> $err"}',
        );
      }
    }
    return null;
  }

  static String _mmss(int ms) {
    final total = ms ~/ 1000;
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  static AudioQuality _qualityFromLabel(String label) {
    final l = label.toLowerCase();
    if (l.contains('flac') || l.contains('lossless') || l.contains('999')) {
      return AudioQuality.flac;
    }
    if (l.contains('hires') || l.contains('hi-res') || l.contains('192')) {
      return AudioQuality.hiRes;
    }
    if (l.contains('128')) return AudioQuality.standard;
    if (l.contains('320')) return AudioQuality.high320;
    return AudioQuality.high320;
  }
}

