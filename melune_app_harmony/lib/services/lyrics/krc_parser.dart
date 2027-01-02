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
  static final RegExp _elrcInlineTagRe = RegExp(r'[\[<](\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?[\]>]');
  static final RegExp _leadingLrcTagsRe = RegExp(r'^(?:\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]\s*)+');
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

  static int _parseLrcTimestampMs(RegExpMatch m) {
    final min = int.tryParse(m.group(1) ?? '') ?? 0;
    final sec = int.tryParse(m.group(2) ?? '') ?? 0;
    final fracRaw = m.group(3) ?? '0';
    final fracMs = fracRaw.length == 1
        ? (int.tryParse(fracRaw) ?? 0) * 100
        : (fracRaw.length == 2
            ? (int.tryParse(fracRaw) ?? 0) * 10
            : (int.tryParse(fracRaw.padRight(3, '0').substring(0, 3)) ?? 0));
    return min * 60000 + sec * 1000 + fracMs;
  }

  static ParsedLyrics parseLrcText(String lrcText, {String sourceLabel = '标准 LRC'}) {
    final entries = <({
      int startMs,
      int? explicitEndMs,
      String text,
      List<LyricWord>? words,
      int seq,
    })>[];
    var anyWordTiming = false;
    var seq = 0;

    for (final raw in lrcText.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      final leadMatch = _leadingLrcTagsRe.firstMatch(line);
      if (leadMatch == null) continue;
      final leadChunk = line.substring(0, leadMatch.end);
      final leadTimestamps = _lrcTagRe.allMatches(leadChunk).map(_parseLrcTimestampMs).toList();
      if (leadTimestamps.isEmpty) continue;

      final body = line.substring(leadMatch.end);
      final inlineTags = _elrcInlineTagRe.allMatches(body).toList();

      if (inlineTags.isNotEmpty) {
        // Enhanced LRC (ELRC) word-by-word format:
        // e.g. `[00:12.00]可[00:12.30]能[00:12.60]在...` or `[00:12.00]<00:12.30>可<00:12.60>能...`
        // NEVER duplicate the full line for each inline word timestamp (Fixes #139)!
        final lineStart = leadTimestamps.first;
        final rawSegments = <({int startMs, String text})>[];
        var cursor = 0;
        var currentTs = lineStart;
        for (final tm in inlineTags) {
          final segText = body.substring(cursor, tm.start);
          if (segText.isNotEmpty) {
            rawSegments.add((startMs: currentTs, text: segText));
          }
          currentTs = _parseLrcTimestampMs(tm);
          cursor = tm.end;
        }
        if (cursor < body.length) {
          final tailText = body.substring(cursor);
          if (tailText.isNotEmpty) {
            rawSegments.add((startMs: currentTs, text: tailText));
          }
        }
        final trailingEndMs = (cursor == body.length && currentTs > lineStart) ? currentTs : null;
        final fullText = rawSegments.map((s) => s.text).join().trim();
        if (fullText.isEmpty) continue;

        final words = <LyricWord>[];
        for (var i = 0; i < rawSegments.length; i++) {
          final seg = rawSegments[i];
          final nextTs = i + 1 < rawSegments.length
              ? rawSegments[i + 1].startMs
              : (trailingEndMs ?? (seg.startMs + 320));
          final dur = (nextTs - seg.startMs).clamp(40, 8000);
          words.add(LyricWord(startMs: seg.startMs, durationMs: dur, text: seg.text));
        }
        if (words.isNotEmpty) anyWordTiming = true;
        entries.add((
          startMs: lineStart,
          explicitEndMs: trailingEndMs,
          text: fullText,
          words: words.isNotEmpty ? words : null,
          seq: seq++,
        ));
      } else {
        // Standard LRC (supports compressed repeated chorus timestamps at line start: `[00:10.00][01:20.00]Chorus`)
        final text = body.trim();
        if (text.isEmpty) continue;
        for (final ts in leadTimestamps) {
          entries.add((
            startMs: ts,
            explicitEndMs: null,
            text: text,
            words: null,
            seq: seq++,
          ));
        }
      }
    }

    // Preserve source order for identical timestamps so original stays first and translation second!
    entries.sort((a, b) {
      final cmp = a.startMs.compareTo(b.startMs);
      return cmp != 0 ? cmp : a.seq.compareTo(b.seq);
    });

    // Group consecutive lines with identical timestamps (or within <= 30ms) as text + translation.
    final grouped = <({
      int startMs,
      int? explicitEndMs,
      String text,
      String? translation,
      List<LyricWord>? words,
    })>[];
    var anyTranslation = false;

    for (final cur in entries) {
      if (grouped.isNotEmpty) {
        final prev = grouped.last;
        if ((cur.startMs - prev.startMs).abs() <= 30) {
          if (cur.text == prev.text || cur.text == '//') {
            continue;
          }
          if (prev.translation == null) {
            grouped[grouped.length - 1] = (
              startMs: prev.startMs,
              explicitEndMs: prev.explicitEndMs ?? cur.explicitEndMs,
              text: prev.text,
              translation: cur.text,
              words: prev.words,
            );
            anyTranslation = true;
            continue;
          }
        }
      }
      grouped.add((
        startMs: cur.startMs,
        explicitEndMs: cur.explicitEndMs,
        text: cur.text,
        translation: null,
        words: cur.words,
      ));
    }

    final lines = <LyricLine>[];
    for (var i = 0; i < grouped.length; i++) {
      final cur = grouped[i];
      final start = cur.startMs;
      final nextStart = i + 1 < grouped.length ? grouped[i + 1].startMs : start + 4500;
      final computedEnd = cur.explicitEndMs != null && cur.explicitEndMs! > start + 120
          ? cur.explicitEndMs!
          : (nextStart > start + 200 ? nextStart : start + 3500);
      lines.add(
        LyricLine(
          startMs: start,
          endMs: computedEnd,
          text: cur.text,
          translation: cur.translation,
          words: cur.words,
        ),
      );
    }
    return ParsedLyrics(
      lines: lines,
      isWordByWord: anyWordTiming,
      hasTranslation: anyTranslation,
      sourceLabel: anyWordTiming ? '逐字 ELRC' : sourceLabel,
    );
  }

  static final RegExp _kanaRe = RegExp(r'[\u3040-\u309F\u30A0-\u30FF]');
  static final RegExp _hangulRe = RegExp(r'[\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F]');
  static final RegExp _latinRe = RegExp(r'[A-Za-z\u00C0-\u024F]');
  static final RegExp _cjkRe = RegExp(r'[\u4E00-\u9FFF]');

  /// Heuristic matching v2.9.1 `krcParser.ts`: detects Japanese/Korean/English/Cantonese-romanized
  /// tracks that should look for Chinese translation candidates or NetEase translation fallback.
  static bool looksForeignLanguageLyrics(ParsedLyrics parsed) {
    if (parsed.lines.isEmpty) return false;
    if (parsed.hasRomanization) return true;

    var kana = 0;
    var hangul = 0;
    var latin = 0;
    var cjk = 0;

    for (final line in parsed.lines) {
      final t = line.text;
      if (t.isEmpty) continue;
      kana += _kanaRe.allMatches(t).length;
      hangul += _hangulRe.allMatches(t).length;
      if (kana >= 2 || hangul >= 2) return true;
      latin += _latinRe.allMatches(t).length;
      cjk += _cjkRe.allMatches(t).length;
    }

    return latin >= 8 && cjk * 4 <= latin;
  }

  /// Merges missing `translation` and/or `romanization` from [donor] onto [target]
  /// by closest `startMs` within [toleranceMs], preserving 100% of [target]'s KRC `words`.
  static ParsedLyrics mergeSecondaryFieldFuzzy(
    ParsedLyrics target,
    ParsedLyrics donor, {
    required bool mergeTranslation,
    required bool mergeRomanization,
    int toleranceMs = 450,
  }) {
    if (target.lines.isEmpty ||
        donor.lines.isEmpty ||
        (!mergeTranslation && !mergeRomanization)) {
      return target;
    }

    final transDonors = <({int startMs, String value})>[];
    final romaDonors = <({int startMs, String value})>[];
    for (final d in donor.lines) {
      if (mergeTranslation) {
        final tv = d.translation?.trim() ?? '';
        if (tv.isNotEmpty && tv != '//') {
          transDonors.add((startMs: d.startMs, value: tv));
        }
      }
      if (mergeRomanization) {
        final rv = d.romanization?.trim() ?? '';
        if (rv.isNotEmpty && rv != '//') {
          romaDonors.add((startMs: d.startMs, value: rv));
        }
      }
    }

    if (transDonors.isEmpty && romaDonors.isEmpty) return target;

    final usedTrans = <int>{};
    final usedRoma = <int>{};

    String? pickClosest(
      List<({int startMs, String value})> pool,
      Set<int> used,
      int targetMs,
      String targetText,
    ) {
      var bestIdx = -1;
      var bestDiff = toleranceMs + 1;
      for (var i = 0; i < pool.length; i++) {
        if (used.contains(i)) continue;
        final diff = (pool[i].startMs - targetMs).abs();
        if (diff <= toleranceMs && diff < bestDiff) {
          if (pool[i].value == targetText) continue;
          bestDiff = diff;
          bestIdx = i;
        }
      }
      if (bestIdx < 0) return null;
      used.add(bestIdx);
      return pool[bestIdx].value;
    }

    var changed = false;
    var hasTrans = false;
    var hasRoma = false;
    final mergedLines = <LyricLine>[];

    for (final line in target.lines) {
      var trans = line.translation;
      var roma = line.romanization;

      if (mergeTranslation &&
          (trans == null || trans.trim().isEmpty) &&
          transDonors.isNotEmpty) {
        final matched = pickClosest(transDonors, usedTrans, line.startMs, line.text);
        if (matched != null) {
          trans = matched;
          changed = true;
        }
      }
      if (mergeRomanization &&
          (roma == null || roma.trim().isEmpty) &&
          romaDonors.isNotEmpty) {
        final matched = pickClosest(romaDonors, usedRoma, line.startMs, line.text);
        if (matched != null) {
          roma = matched;
          changed = true;
        }
      }

      if (trans != null && trans.trim().isNotEmpty) hasTrans = true;
      if (roma != null && roma.trim().isNotEmpty) hasRoma = true;

      mergedLines.add(
        LyricLine(
          startMs: line.startMs,
          endMs: line.endMs,
          text: line.text,
          translation: trans,
          romanization: roma,
          words: line.words,
        ),
      );
    }

    if (!changed) return target;
    return ParsedLyrics(
      lines: mergedLines,
      isWordByWord: target.isWordByWord,
      hasTranslation: hasTrans || target.hasTranslation,
      hasRomanization: hasRoma || target.hasRomanization,
      sourceLabel: target.sourceLabel,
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
    r'^(?:作词|作曲|编曲人?|词曲|词\s*[/／&、]\s*曲|词|曲|填词|谱曲|原词|原曲|改编词|改编曲|制作人?|联合制作人?|联合制作|执行制作人?|制作助理|制作团队|制作统筹|制作公司|制作|音乐制作人?|音乐制作|音乐总监|音乐企划|编配|混音助理|母带助理|录音助理|监棚|声乐指导|配唱制作人?|配唱|合音|伴唱|电吉他|木吉他|箱吉他|古典吉他|吉他|贝斯|低音吉他|鼓手|架子鼓|打击乐|鼓|第一小提琴|第二小提琴|小提琴|中提琴|大提琴|弦乐团|弦乐|管弦乐团?|管乐|萨克斯|钢琴|键盘|合成器|编程|笛子|古筝|二胡|琵琶|萧|箫|乐器|(?:弦乐|人声|鼓|吉他|贝斯|钢琴|乐器|和声|伴唱|管弦乐)?(?:录音棚|录音室|录音师|录音工程|录制|录音|混音棚|混音室|混音师|混音工程|混音|母带棚|母带室|母带工程师?|母带处理|母带工程|母带后期|母带|编写|设计|演唱|监制|编排|独奏|演奏|编辑|处理)|和声|总监制|监制|总策划|策划|总企划|企划营销|企划|宣传|宣发|文案|视觉设计|封面设计|美术设计|统筹策划|艺人统筹|项目统筹|项目经理|统筹|出品人?|出品方|出品公司|出品|发行方|发行公司|发行|推广|营销|版权声明|版权方|词曲版权|版权|演唱者?|歌手|歌曲名?|歌名|专辑|原唱|翻唱|鸣谢|特别鸣谢|OP\s*[/／]\s*SP|OP|SP|Lyricist|Lyrics\s*by|Lyrics|Compose|Composer|Music\s*by|Arranger|Arrangement|Producer|Executive\s*Producer|Produced\s*by|Vocal|Vocals|Guitar|Bass|Drums|Piano|Keyboard|Strings|Recorded\s*(?:by|at)?|Recording|Mixed\s*(?:by|at)?|Mixing|Mastered\s*(?:by|at)?|Mastering|Studio|Copyright)\s*(?:[\(（][^\)）]{1,24}[\)）])?\s*[:：]',
    caseSensitive: false,
  );
  static final RegExp _amllBoilerplateRe = RegExp(
    r'(?:未经(?:著作权人|许可|授权).{0,24}(?:不得|禁止)|本歌曲商用授权|版权归.{0,16}所有|(?:QQ音乐|酷狗音乐|网易云音乐|酷我音乐|虾米音乐|TME制作家|腾讯音乐).{0,16}(?:提供|制作|出品|版权|首发|独家)|^(?:纯音乐|Pure Music)[，,、\s]*(?:请欣赏|敬请欣赏)?$)',
    caseSensitive: false,
  );
  static final RegExp _dramaThemeRe = RegExp(
    r'^(?:电影|电视剧|网剧|动画|动漫|游戏|综艺|纪录片|音乐剧)?\s*[《「『].{1,30}[》」』]\s*(?:主题曲|片头曲|片尾曲|插曲|推广曲|宣传曲|印象曲|人物曲|概念曲|OST)',
    caseSensitive: false,
  );
  static final RegExp _inlineTimeTagRe = RegExp(r'\[\d{1,2}:\d{2}(?:[.:]\d{1,3})?\]');

  /// Shared credit / intro / watermark line detector used by BOTH `KrcParser.purifyAmll`
  /// and `KrcLyricsView` so leading/trailing production credits are stripped consistently.
  static bool isCreditOrIntroLine(
    String rawText, {
    required int index,
    required int total,
    int startMs = 0,
    String? trackTitle,
    String? trackArtist,
  }) {
    final text = rawText.trim();
    if (text.isEmpty || text == '//') return true;
    if (_amllBoilerplateRe.hasMatch(text)) return true;

    final isLeadingWindow = index < 32 || startMs < 48000;
    final isTrailingWindow = total > 8 && index >= total - 8;
    if ((isLeadingWindow || isTrailingWindow) &&
        total > 5 &&
        _amllCreditLineRe.hasMatch(text)) {
      return true;
    }

    if (isLeadingWindow && total > 5 && _dramaThemeRe.hasMatch(text)) {
      return true;
    }

    // Leading "Title - Artist" / "Artist - Title" banner line (first 4 lines, < 18s)
    if (index < 4 && total > 5 && startMs < 18000) {
      if (RegExp(r'^.{1,48}\s+[-–—]\s+.{1,48}$').hasMatch(text)) {
        final tLow = (trackTitle ?? '').trim().toLowerCase();
        final aLow = (trackArtist ?? '').trim().toLowerCase();
        final low = text.toLowerCase();
        if (index == 0 ||
            (tLow.isNotEmpty && low.contains(tLow)) ||
            (aLow.isNotEmpty && low.contains(aLow))) {
          return true;
        }
      }
      // Also match compact `歌名-歌手` without spaces when it matches the active track title
      final tLow = (trackTitle ?? '').trim().toLowerCase();
      if (tLow.length >= 2 &&
          text.toLowerCase().contains(tLow) &&
          RegExp(r'[-–—]').hasMatch(text) &&
          text.length <= tLow.length + 36) {
        return true;
      }
    }
    return false;
  }

  /// Built-in AMLL Lyric Purification (preserves 100% of KRC word-by-word timings).
  /// Strips intrusive leading/trailing production-credit clutter (up to 32 intro lines / 8 tail lines),
  /// `Title - Artist` banners, copyright watermarks, redundant timestamps, and empty `//` placeholders.
  static ParsedLyrics purifyAmll(
    ParsedLyrics input, {
    String? trackTitle,
    String? trackArtist,
  }) {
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
      if (isCreditOrIntroLine(
        text,
        index: i,
        total: total,
        startMs: line.startMs,
        trackTitle: trackTitle,
        trackArtist: trackArtist,
      )) {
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
