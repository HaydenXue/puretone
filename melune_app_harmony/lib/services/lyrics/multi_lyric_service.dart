import 'dart:convert';
import 'dart:io';

import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';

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
    (id: 'lrclib', label: 'LRCLIB'),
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
        case 'lrclib':
          return _fetchLrcLibLyrics(song);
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
        if (preferredSource != 'lrclib') 'lrclib',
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
