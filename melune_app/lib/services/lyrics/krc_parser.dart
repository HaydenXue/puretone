import 'dart:convert';
import 'dart:io';

import 'package:melune_v3/models/music_models.dart';

/// Pure-Dart KuGou KRC word-by-word & LRC lyric decoder.
/// 100% faithful to MELUNE `v2.9.1` `src/services/playback/krcParser.ts`.
abstract final class KrcParser {
  static const List<int> _xorKey = [
    64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105,
  ];

  static final RegExp _krcLineRe = RegExp(r'^\[(\d+),(\d+)\](.*)$');
  static final RegExp _krcWordRe = RegExp(r'<(\d+),(\d+),\d+>([^<]*)');
  static final RegExp _lrcTagRe = RegExp(r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]');
  static final RegExp _langRe = RegExp(r'\[language:([^\]]+)\]', caseSensitive: false);

  /// Decode base64 KuGou KRC (`krc1` magic + 16-byte XOR + zlib) or plain UTF-8 text.
  static String decodeKrcBase64(String base64Content) {
    final clean = base64Content.trim();
    if (clean.isEmpty) return '';
    final raw = base64Decode(clean);
    if (raw.length < 5) return utf8.decode(raw, allowMalformed: true);
    final isMagic =
        raw[0] == 0x6b && raw[1] == 0x72 && raw[2] == 0x63 && raw[3] == 0x31;
    if (!isMagic) {
      return utf8.decode(raw, allowMalformed: true).replaceFirst('\uFEFF', '');
    }
    final decrypted = List<int>.filled(raw.length - 4, 0);
    for (var i = 0; i < decrypted.length; i++) {
      decrypted[i] = raw[i + 4] ^ _xorKey[i % _xorKey.length];
    }
    final inflated = ZLibDecoder().convert(decrypted);
    return utf8.decode(inflated, allowMalformed: true).replaceFirst('\uFEFF', '');
  }

  static ({List<String> translations, List<String> romanizations}) _parseLanguageHeader(
    String krcText,
  ) {
    final m = _langRe.firstMatch(krcText);
    if (m == null) return (translations: const [], romanizations: const []);
    try {
      final rawB64 = (m.group(1) ?? '').replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
      if (rawB64.isEmpty) return (translations: const [], romanizations: const []);
      final pad = (4 - (rawB64.length % 4)) % 4;
      final jsonStr = utf8.decode(
        base64Decode('$rawB64${'=' * pad}'),
        allowMalformed: true,
      );
      final map = jsonDecode(jsonStr);
      if (map is! Map) return (translations: const [], romanizations: const []);
      final content = map['content'];
      if (content is! List) return (translations: const [], romanizations: const []);

      var translations = <String>[];
      var romanizations = <String>[];
      for (final track in content) {
        if (track is! Map) continue;
        final type = (track['type'] as num?)?.toInt();
        final rowsRaw = track['lyricContent'];
        if (rowsRaw is! List) continue;
        if (type == 1) {
          final rows = rowsRaw
              .map((r) => r is List ? r.join('').trim() : '$r'.trim())
              .toList();
          if (rows.where((e) => e.isNotEmpty && e != '//').length >
              translations.where((e) => e.isNotEmpty && e != '//').length) {
            translations = rows;
          }
        } else if (type == 0) {
          final rows = rowsRaw
              .map((r) => r is List ? r.join(' ').trim() : '$r'.trim())
              .toList();
          if (rows.where((e) => e.isNotEmpty && e != '//').length >
              romanizations.where((e) => e.isNotEmpty && e != '//').length) {
            romanizations = rows;
          }
        }
      }
      return (translations: translations, romanizations: romanizations);
    } catch (_) {
      return (translations: const [], romanizations: const []);
    }
  }

  static ParsedLyrics parseAuto(String decodedText, {String sourceLabel = '酷狗原版'}) {
    final cleaned = decodedText.replaceFirst('\uFEFF', '').trim();
    if (cleaned.isEmpty) return ParsedLyrics.empty;
    if (_krcLineRe.hasMatch(cleaned.split('\n').firstWhere((l) => l.startsWith('[') && RegExp(r'^\[\d+,\d+\]').hasMatch(l), orElse: () => ''))) {
      return parseKrcText(cleaned, sourceLabel: sourceLabel);
    }
    return parseLrcText(cleaned, sourceLabel: sourceLabel);
  }

  static ParsedLyrics parseKrcText(String krcText, {String sourceLabel = '酷狗逐字 KRC'}) {
    final cleaned = krcText.replaceFirst('\uFEFF', '');
    final lang = _parseLanguageHeader(cleaned);
    final lines = <LyricLine>[];
    var lyricIdx = 0;
    var hasWordTiming = false;
    var hasTrans = false;
    var hasRoma = false;

    for (final raw in cleaned.split(RegExp(r'\r?\n'))) {
      final m = _krcLineRe.firstMatch(raw.trim());
      if (m == null) continue;
      final lineStart = int.tryParse(m.group(1) ?? '') ?? 0;
      final lineDur = int.tryParse(m.group(2) ?? '') ?? 400;
      final body = m.group(3) ?? '';

      final words = <LyricWord>[];
      final textBuf = StringBuffer();
      for (final wm in _krcWordRe.allMatches(body)) {
        final wOffset = int.tryParse(wm.group(1) ?? '') ?? 0;
        final wDur = int.tryParse(wm.group(2) ?? '') ?? 80;
        final wText = wm.group(3) ?? '';
        if (wText.isNotEmpty) {
          words.add(
            LyricWord(
              startMs: lineStart + wOffset,
              durationMs: wDur < 40 ? 40 : wDur,
              text: wText,
            ),
          );
          textBuf.write(wText);
        }
      }

      final trimmedText = (textBuf.isNotEmpty
              ? textBuf.toString()
              : body.replaceAll(RegExp(r'<[^>]+>'), ''))
          .trim();

      final transRaw =
          lyricIdx < lang.translations.length ? lang.translations[lyricIdx] : '';
      final romaRaw =
          lyricIdx < lang.romanizations.length ? lang.romanizations[lyricIdx] : '';
      lyricIdx++;

      if (trimmedText.isEmpty) continue;
      final trans =
          transRaw.isNotEmpty && transRaw != '//' ? transRaw : null;
      final roma = romaRaw.isNotEmpty && romaRaw != '//' ? romaRaw : null;
      if (words.isNotEmpty) hasWordTiming = true;
      if (trans != null) hasTrans = true;
      if (roma != null) hasRoma = true;

      lines.add(
        LyricLine(
          startMs: lineStart,
          endMs: lineStart + (lineDur < 200 ? 200 : lineDur),
          text: trimmedText,
          translation: trans,
          romanization: roma,
          words: words.isNotEmpty ? words : null,
        ),
      );
    }

    return ParsedLyrics(
      lines: lines,
      isWordByWord: hasWordTiming,
      hasTranslation: hasTrans,
      hasRomanization: hasRoma,
      sourceLabel: sourceLabel,
    );
  }

  static ParsedLyrics parseLrcText(String lrcText, {String sourceLabel = '标准 LRC'}) {
    final entries = <(int, String)>[];
    for (final raw in lrcText.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final matches = _lrcTagRe.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final text = line.replaceAll(_lrcTagRe, '').trim();
      if (text.isEmpty) continue;
      for (final m in matches) {
        final min = int.tryParse(m.group(1) ?? '') ?? 0;
        final sec = int.tryParse(m.group(2) ?? '') ?? 0;
        final fracRaw = m.group(3) ?? '0';
        final fracMs = fracRaw.length == 2
            ? (int.tryParse(fracRaw) ?? 0) * 10
            : (int.tryParse(fracRaw.padRight(3, '0').substring(0, 3)) ?? 0);
        entries.add((min * 60000 + sec * 1000 + fracMs, text));
      }
    }
    entries.sort((a, b) => a.$1.compareTo(b.$1));
    final lines = <LyricLine>[];
    for (var i = 0; i < entries.length; i++) {
      final start = entries[i].$1;
      final nextStart = i + 1 < entries.length ? entries[i + 1].$1 : start + 4500;
      lines.add(
        LyricLine(
          startMs: start,
          endMs: nextStart > start + 200 ? nextStart : start + 3500,
          text: entries[i].$2,
        ),
      );
    }
    return ParsedLyrics(
      lines: lines,
      isWordByWord: false,
      sourceLabel: sourceLabel,
    );
  }

  /// Binary search returning the active lyric line index for `posMs`.
  static int findActiveLineIndex(List<LyricLine> lines, int posMs) {
    if (lines.isEmpty) return -1;
    var lo = 0;
    var hi = lines.length - 1;
    var ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].startMs <= posMs + 60) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }

  static final RegExp _amllCreditLineRe = RegExp(
    r'^(?:作词|作曲|编曲|词|曲|词曲|制作人?|编配|混音|母带|录音|吉他|贝斯|鼓|弦乐|和声|监制|统筹|策划|企划|出品|发行|版权|演唱|原唱|翻唱|鸣谢|OP|SP|Lyricist|Composer|Arranger|Producer|Mixing|Mastering)\s*[:：]',
    caseSensitive: false,
  );
  static final RegExp _inlineTimeTagRe = RegExp(r'\[\d{1,2}:\d{2}(?:[.:]\d{1,3})?\]');

  /// Built-in AMLL Lyric Purification (preserves 100% of KRC word-by-word timings).
  /// Strips intrusive leading/trailing production-credit clutter, redundant timestamps,
  /// empty `//` translation placeholders, and full-width whitespace artifacts.
  static ParsedLyrics purifyAmll(ParsedLyrics input) {
    if (input.lines.isEmpty) return input;
    final cleaned = <LyricLine>[];
    var hasWordTiming = false;
    var hasTrans = false;
    var hasRoma = false;
    final total = input.lines.length;

    for (var i = 0; i < total; i++) {
      final line = input.lines[i];
      var text = line.text
          .replaceAll(_inlineTimeTagRe, '')
          .replaceAll('\u3000', ' ')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();
      if (text.isEmpty || text == '//') continue;

      // Strip production credit lines at the very beginning (first 8 lines / <25s) or tail
      final isEdgeLine = i < 8 || i >= total - 3;
      if (isEdgeLine && _amllCreditLineRe.hasMatch(text) && total > 6) {
        continue;
      }
      if (i == 0 && total > 5 && RegExp(r'^.+\s*[-–—]\s*.+$').hasMatch(text) && line.startMs < 3500) {
        continue;
      }

      String? trans = line.translation
          ?.replaceAll(_inlineTimeTagRe, '')
          .replaceAll('\u3000', ' ')
          .trim();
      if (trans != null && (trans.isEmpty || trans == '//' || trans == text)) {
        trans = null;
      }
      String? roma = line.romanization
          ?.replaceAll(_inlineTimeTagRe, '')
          .replaceAll('\u3000', ' ')
          .trim();
      if (roma != null && (roma.isEmpty || roma == '//' || roma == text)) {
        roma = null;
      }

      if (line.words != null && line.words!.isNotEmpty) hasWordTiming = true;
      if (trans != null) hasTrans = true;
      if (roma != null) hasRoma = true;

      cleaned.add(
        LyricLine(
          startMs: line.startMs,
          endMs: line.endMs,
          text: text,
          translation: trans,
          romanization: roma,
          words: line.words,
        ),
      );
    }

    if (cleaned.isEmpty) return input;
    return ParsedLyrics(
      lines: cleaned,
      isWordByWord: hasWordTiming,
      hasTranslation: hasTrans,
      hasRomanization: hasRoma,
      sourceLabel: input.sourceLabel.contains('AMLL')
          ? input.sourceLabel
          : '${input.sourceLabel} · AMLL',
    );
  }
}
