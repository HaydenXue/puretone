import 'dart:convert';
import 'dart:io';

import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/lx/lx_source_manager.dart';

/// Multi-source Lyrics Engine aligned 1:1 with MELUNE v2.9.1 `multiLyricSources.ts`:
/// Supports: `auto` (Smart Default) | `kugou` | `plugin` | `netease` | `qq` | `lrclib`
/// + chains all registered `melune-ext/v1` `registerLyricFilter` hooks!
class MultiLyricService {
  MultiLyricService._();
  static final MultiLyricService instance = MultiLyricService._();

  static const List<({String id, String label})> sourceOptions = [
    (id: 'auto', label: '智能默认'),
    (id: 'kugou', label: '酷狗 KRC'),
    (id: 'plugin', label: '插件歌词'),
    (id: 'netease', label: '网易云双语'),
    (id: 'qq', label: 'QQ 音乐'),
    (id: 'lrclib', label: 'LRCLIB'),
    (id: 'lx', label: '洛雪音源'),
  ];

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 15);

  Future<ParsedLyrics> fetchForSong(
    Song song, {
    String preferredSource = 'auto',
    Future<ParsedLyrics?> Function(Song song)? pluginProvider,
    Future<ParsedLyrics> Function(Song song, ParsedLyrics lyrics)? pluginFilter,
  }) async {
    ParsedLyrics result = ParsedLyrics.empty;

    Future<ParsedLyrics> trySource(String src) async {
      switch (src) {
        case 'kugou':
          return KugouApi.instance.fetchSongLyrics(song);
        case 'plugin':
          if (pluginProvider == null) return ParsedLyrics.empty;
          return (await pluginProvider(song)) ?? ParsedLyrics.empty;
        case 'netease':
          return _fetchNeteaseLyrics(song);
        case 'qq':
          return _fetchQqLyrics(song);
        case 'lrclib':
          return _fetchLrcLibLyrics(song);
        case 'lx':
          return _fetchLxLyrics(song);
        default:
          return ParsedLyrics.empty;
      }
    }

    if (preferredSource != 'auto') {
      result = await trySource(preferredSource);
    }

    if (result.lines.isEmpty) {
      final order = <String>[
        if (preferredSource != 'kugou') 'kugou',
        if (preferredSource != 'plugin') 'plugin',
        if (preferredSource != 'netease') 'netease',
        if (preferredSource != 'qq') 'qq',
        if (preferredSource != 'lrclib') 'lrclib',
        // 洛雪音源放最后：它要唤醒 .js 沙箱跑脚本，比前面几个纯 HTTP 源重
        if (preferredSource != 'lx') 'lx',
      ];
      for (final src in order) {
        final cand = await trySource(src);
        if (cand.lines.isNotEmpty) {
          result = cand;
          break;
        }
      }
    }

    if (result.lines.isNotEmpty && pluginFilter != null) {
      try {
        final filtered = await pluginFilter(song, result);
        if (filtered.lines.isNotEmpty) result = filtered;
      } catch (_) {}
    }

    return result;
  }

  /// 洛雪（.js）音源提供的歌词：脚本回什么格式就尽量吃，纯 LRC 走标准解析。
  Future<ParsedLyrics> _fetchLxLyrics(Song song) async {
    try {
      final raw = await LxSourceManager.instance.lyricFor(song);
      if (raw == null || raw.trim().isEmpty) return ParsedLyrics.empty;
      return KrcParser.parseAuto(raw, sourceLabel: '洛雪音源');
    } catch (e) {
      return ParsedLyrics.empty;
    }
  }

  Future<ParsedLyrics> _fetchNeteaseLyrics(Song song) async {    try {
      final kw = Uri.encodeQueryComponent('${song.title} ${song.artist}'.trim());
      final searchUri = Uri.parse(
        'https://music.163.com/api/search/get/web?csrf_token=&type=1&offset=0&limit=5&s=$kw',
      );
      final searchJson = await _getJson(searchUri, headers: {
        'Referer': 'https://music.163.com/',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36',
      });
      final songs = (searchJson['result'] is Map) ? searchJson['result']['songs'] : null;
      if (songs is! List || songs.isEmpty) return ParsedLyrics.empty;
      final firstId = (songs.first as Map)['id'];
      if (firstId == null) return ParsedLyrics.empty;

      final lrcUri = Uri.parse(
        'https://music.163.com/api/song/lyric?id=$firstId&lv=1&kv=1&tv=-1&rv=1',
      );
      final lrcJson = await _getJson(lrcUri, headers: {
        'Referer': 'https://music.163.com/',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36',
      });
      final rawLrc = ((lrcJson['lrc'] is Map) ? lrcJson['lrc']['lyric'] : '')?.toString() ?? '';
      if (rawLrc.trim().isEmpty) return ParsedLyrics.empty;
      final transLrc = ((lrcJson['tlyric'] is Map) ? lrcJson['tlyric']['lyric'] : '')?.toString() ?? '';
      final romaLrc = ((lrcJson['romalrc'] is Map) ? lrcJson['romalrc']['lyric'] : '')?.toString() ?? '';
      return _mergeLrcTracks(
        mainLrc: rawLrc,
        transLrc: transLrc,
        romaLrc: romaLrc,
        sourceLabel: '网易云双语',
      );
    } catch (_) {
      return ParsedLyrics.empty;
    }
  }

  Future<ParsedLyrics> _fetchQqLyrics(Song song) async {
    try {
      final kw = Uri.encodeQueryComponent('${song.title} ${song.artist}'.trim());
      final searchUri = Uri.parse(
        'https://c.y.qq.com/soso/fcgi-bin/client_search_cp?p=1&n=5&w=$kw&format=json',
      );
      final searchJson = await _getJson(searchUri, headers: {
        'Referer': 'https://y.qq.com/',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36',
      });
      final data = searchJson['data'];
      final list = (data is Map && data['song'] is Map) ? data['song']['list'] : null;
      if (list is! List || list.isEmpty) return ParsedLyrics.empty;
      final mid = (list.first as Map)['songmid']?.toString() ?? '';
      if (mid.isEmpty) return ParsedLyrics.empty;

      final lrcUri = Uri.parse(
        'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=$mid&format=json&nobase64=1',
      );
      final lrcJson = await _getJson(lrcUri, headers: {
        'Referer': 'https://y.qq.com/',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36',
      });
      final rawLrc = (lrcJson['lyric'] ?? '').toString();
      if (rawLrc.trim().isEmpty) return ParsedLyrics.empty;
      final transLrc = (lrcJson['trans'] ?? '').toString();
      return _mergeLrcTracks(
        mainLrc: rawLrc,
        transLrc: transLrc,
        romaLrc: '',
        sourceLabel: 'QQ 音乐',
      );
    } catch (_) {
      return ParsedLyrics.empty;
    }
  }

  Future<ParsedLyrics> _fetchLrcLibLyrics(Song song) async {
    try {
      final params = <String, String>{
        'track_name': song.title,
        if (song.artist.isNotEmpty) 'artist_name': song.artist,
        if (song.durationSec > 0) 'duration': '${song.durationSec}',
      };
      final uri = Uri.https('lrclib.net', '/api/get', params);
      final json = await _getJson(uri, headers: {
        'User-Agent': 'MELUNE/3.0 (https://melune.eu.cc)',
      });
      final synced = (json['syncedLyrics'] ?? '').toString().trim();
      if (synced.isNotEmpty) {
        return KrcParser.parseLrcText(synced, sourceLabel: 'LRCLIB');
      }
    } catch (_) {}
    return ParsedLyrics.empty;
  }

  ParsedLyrics _mergeLrcTracks({
    required String mainLrc,
    required String transLrc,
    required String romaLrc,
    required String sourceLabel,
  }) {
    final main = KrcParser.parseLrcText(mainLrc, sourceLabel: sourceLabel);
    if (main.lines.isEmpty) return ParsedLyrics.empty;
    final trans = transLrc.trim().isNotEmpty
        ? KrcParser.parseLrcText(transLrc, sourceLabel: sourceLabel).lines
        : const <LyricLine>[];
    final roma = romaLrc.trim().isNotEmpty
        ? KrcParser.parseLrcText(romaLrc, sourceLabel: sourceLabel).lines
        : const <LyricLine>[];
    if (trans.isEmpty && roma.isEmpty) return main;

    String? matchNear(List<LyricLine> list, int ms) {
      String? best;
      var bestDiff = 600;
      for (final l in list) {
        final d = (l.startMs - ms).abs();
        if (d <= bestDiff && l.text.trim().isNotEmpty && l.text.trim() != '//') {
          bestDiff = d;
          best = l.text.trim();
        }
      }
      return best;
    }

    var hasTrans = false;
    var hasRoma = false;
    final merged = <LyricLine>[];
    for (final line in main.lines) {
      final t = trans.isNotEmpty ? matchNear(trans, line.startMs) : null;
      final r = roma.isNotEmpty ? matchNear(roma, line.startMs) : null;
      if (t != null) hasTrans = true;
      if (r != null) hasRoma = true;
      merged.add(
        LyricLine(
          startMs: line.startMs,
          endMs: line.endMs,
          text: line.text,
          translation: t,
          romanization: r,
        ),
      );
    }
    return ParsedLyrics(
      lines: merged,
      isWordByWord: false,
      hasTranslation: hasTrans,
      hasRomanization: hasRoma,
      sourceLabel: sourceLabel,
    );
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    final req = await _http.getUrl(uri);
    headers.forEach((k, v) => req.headers.set(k, v));
    final resp = await req.close().timeout(const Duration(seconds: 8));
    final text = await utf8.decodeStream(resp);
    final decoded = jsonDecode(text);
    return decoded is Map<String, dynamic> ? decoded : const {};
  }
}
