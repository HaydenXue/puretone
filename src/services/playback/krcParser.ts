import pako from 'pako';
import { Buffer } from 'buffer';
import type { LyricLine, LyricWord, ParsedLyrics, Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { nativeHttpRequest } from '@/native/echoHttp';
import { echoSystem } from '@/native/echoSystem';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';

// Standard KuGou KRC XOR decryption key (16 bytes)
const KRC_XOR_KEY = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105];

/**
 * Decode Base64-encoded encrypted KuGou KRC payload -> UTF-8 KRC text
 */
export function decodeKrcBase64(base64Content: string): string {
  const raw = Buffer.from(base64Content.trim(), 'base64');
  // KRC starts with 4-byte magic header "krc1"
  if (raw.length < 5) return raw.toString('utf8');
  const isMagic = raw[0] === 0x6b && raw[1] === 0x72 && raw[2] === 0x63 && raw[3] === 0x31;
  if (!isMagic) {
    // Already plain text / LRC encoded in base64
    return raw.toString('utf8');
  }
  const decrypted = new Uint8Array(raw.length - 4);
  for (let i = 0; i < decrypted.length; i += 1) {
    decrypted[i] = raw[i + 4] ^ KRC_XOR_KEY[i % KRC_XOR_KEY.length];
  }
  const inflated = pako.inflate(decrypted);
  return Buffer.from(inflated).toString('utf8').replace(/^\uFEFF/, '');
}

interface KrcLanguageTrack {
  type: number; // 0 = romanization/transliteration, 1 = translation
  lyricContent: string[][];
}

export function parseKrcLanguageHeader(krcText: string): { translations: string[]; romanizations: string[] } {
  const m = /\[language:([^\]]+)\]/i.exec(krcText);
  if (!m) return { translations: [], romanizations: [] };
  try {
    const cleanedB64 = m[1].replace(/[^A-Za-z0-9+/=]/g, '');
    if (!cleanedB64) return { translations: [], romanizations: [] };
    const padLen = (4 - (cleanedB64.length % 4)) % 4;
    const paddedB64 = `${cleanedB64}${'='.repeat(padLen)}`;
    const jsonStr = Buffer.from(paddedB64, 'base64').toString('utf8');
    const parsed = JSON.parse(jsonStr) as { content?: KrcLanguageTrack[] };
    const tracks = Array.isArray(parsed?.content) ? parsed.content : [];
    let translations: string[] = [];
    let romanizations: string[] = [];
    for (const track of tracks) {
      if (!Array.isArray(track?.lyricContent)) continue;
      if (track.type === 1) {
        const rows = track.lyricContent.map((row) =>
          Array.isArray(row) ? row.join('').trim() : String(row || '').trim(),
        );
        const nonEmpty = rows.filter((r) => r && r !== '//').length;
        const prevNonEmpty = translations.filter((r) => r && r !== '//').length;
        if (nonEmpty > prevNonEmpty) {
          translations = rows;
        }
      } else if (track.type === 0) {
        const rows = track.lyricContent.map((row) =>
          Array.isArray(row) ? row.join(' ').trim() : String(row || '').trim(),
        );
        const nonEmpty = rows.filter((r) => r && r !== '//').length;
        const prevNonEmpty = romanizations.filter((r) => r && r !== '//').length;
        if (nonEmpty > prevNonEmpty) {
          romanizations = rows;
        }
      }
    }
    return { translations, romanizations };
  } catch {
    return { translations: [], romanizations: [] };
  }
}

/**
 * Parse decoded KRC text into word-by-word LyricLine[] with translations
 */
export function parseKrcText(krcText: string): ParsedLyrics {
  const cleaned = String(krcText || '').replace(/^\uFEFF/, '');
  const { translations, romanizations } = parseKrcLanguageHeader(cleaned);
  const rawLines = cleaned.split(/\r?\n/);

  const lineRe = /^\[(\d+),(\d+)\](.*)$/;
  const wordRe = /<(\d+),(\d+),\d+>([^<]*)/g;

  const lines: LyricLine[] = [];
  let lyricIdx = 0;

  for (const raw of rawLines) {
    const m = lineRe.exec(raw.trim());
    if (!m) continue;
    const lineStart = Number(m[1]);
    const lineDur = Number(m[2]);
    const body = m[3] || '';

    const words: LyricWord[] = [];
    let fullText = '';
    wordRe.lastIndex = 0;
    let wm: RegExpExecArray | null;
    while ((wm = wordRe.exec(body)) !== null) {
      const wOffset = Number(wm[1]);
      const wDur = Number(wm[2]);
      const wText = wm[3] || '';
      if (wText.length > 0) {
        words.push({
          startMs: lineStart + wOffset,
          durationMs: Math.max(40, wDur),
          text: wText,
        });
        fullText += wText;
      }
    }

    const trimmedText = (fullText || body.replace(/<[^>]+>/g, '')).trim();
    const translation = translations[lyricIdx] || undefined;
    const romanization = romanizations[lyricIdx] || undefined;
    lyricIdx += 1;

    if (!trimmedText) continue;
    lines.push({
      startMs: lineStart,
      endMs: lineStart + Math.max(200, lineDur),
      text: trimmedText,
      translation: translation && translation !== '//' ? translation : undefined,
      romanization: romanization && romanization !== '//' ? romanization : undefined,
      words: words.length > 0 ? words : undefined,
    });
  }

  lines.sort((a, b) => a.startMs - b.startMs);
  return {
    lines,
    hasWordTiming: lines.some((l) => Boolean(l.words && l.words.length > 0)),
    hasTranslation: lines.some((l) => Boolean(l.translation)),
    hasRomanization: lines.some((l) => Boolean(l.romanization)),
    source: 'kugou-krc',
  };
}

function parseLrcOffsetMs(text: string): { hasTag: boolean; offsetMs: number } {
  const m = /\[offset\s*:\s*([+-]?\d+)\]/i.exec(String(text || ''));
  if (!m) return { hasTag: false, offsetMs: 0 };
  const val = Number(m[1]);
  return {
    hasTag: true,
    offsetMs: Number.isFinite(val) ? Math.max(-30000, Math.min(30000, Math.round(val))) : 0,
  };
}

interface TimestampedTextEntry {
  startMs: number;
  endMs?: number;
  text: string;
  words?: LyricWord[];
}

function parseLrcTagToMs(minStr: string, secStr: string, fracStr: string | undefined, offsetMs: number): number {
  const min = Number(minStr) || 0;
  const sec = Number(secStr) || 0;
  const ms = Number(String(fracStr || '0').padEnd(3, '0').slice(0, 3)) || 0;
  return Math.max(0, min * 60000 + sec * 1000 + ms - offsetMs);
}

function parseInlineWordTimedLrcLine(rawLine: string, offsetMs: number): TimestampedTextEntry | null {
  const tokenRe = /(?:\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]|<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>)/g;
  const tokens: Array<{ ms: number; index: number; end: number }> = [];
  let m: RegExpExecArray | null;
  while ((m = tokenRe.exec(rawLine)) !== null) {
    const ms =
      m[1] !== undefined
        ? parseLrcTagToMs(m[1], m[2], m[3], offsetMs)
        : parseLrcTagToMs(m[4], m[5], m[6], offsetMs);
    tokens.push({ ms, index: m.index, end: m.index + m[0].length });
  }
  if (tokens.length < 2) return null;

  const words: LyricWord[] = [];
  let fullText = '';
  let explicitEndMs: number | undefined;

  for (let i = 0; i < tokens.length; i += 1) {
    const cur = tokens[i];
    const next = tokens[i + 1];
    const seg = rawLine.slice(cur.end, next ? next.index : rawLine.length);
    if (!seg) {
      if (!next && words.length > 0 && cur.ms >= words[words.length - 1].startMs) {
        explicitEndMs = cur.ms;
      }
      continue;
    }
    const nextMs = next ? next.ms : cur.ms + 320;
    const durationMs = Math.max(60, nextMs > cur.ms ? nextMs - cur.ms : 220);
    words.push({
      startMs: cur.ms,
      durationMs,
      text: seg,
    });
    fullText += seg;
  }

  const trimmed = fullText.trim();
  if (!trimmed || trimmed === '//') return null;
  const lineStartMs = words.length ? words[0].startMs : tokens[0].ms;
  const lastWord = words[words.length - 1];
  const computedEndMs = explicitEndMs ?? (lastWord ? lastWord.startMs + lastWord.durationMs : lineStartMs + 3000);
  return {
    startMs: lineStartMs,
    endMs: Math.max(lineStartMs + 200, computedEndMs),
    text: trimmed,
    words: words.length >= 2 ? words : undefined,
  };
}

function parseTimestampedLrcEntries(text: string, fallbackOffsetMs = 0): TimestampedTextEntry[] {
  const leadingTagsRe = /^((?:\s*\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\])+)/;
  const singleBracketTagRe = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g;
  const inlineAnyTagRe = /(?:\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]|<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>)/;
  const parsedOffset = parseLrcOffsetMs(text);
  const offsetMs = parsedOffset.hasTag ? parsedOffset.offsetMs : fallbackOffsetMs;
  const out: TimestampedTextEntry[] = [];

  for (const rawLine of String(text || '').replace(/^\uFEFF/, '').split(/\r?\n/)) {
    const raw = rawLine.trim();
    if (!raw) continue;
    const leading = leadingTagsRe.exec(raw);
    if (!leading) continue;
    const bodyAfterLeading = raw.slice(leading[0].length);

    // Inline word-timed LRC (e.g. `[00:01.00]编[00:01.20]曲[00:01.40]` or `[00:01.00]<00:01.00>word`):
    // Emit ONE line with per-word timings instead of repeating the whole sentence N times!
    if (inlineAnyTagRe.test(bodyAfterLeading)) {
      const parsedWordLine = parseInlineWordTimedLrcLine(raw, offsetMs);
      if (parsedWordLine) {
        out.push(parsedWordLine);
      }
      continue;
    }

    const content = bodyAfterLeading.trim();
    if (!content || content === '//') continue;

    // Classic leading multi-timestamp chorus line (e.g. `[00:10.00][01:20.00]Chorus`)
    const leadingMatches = [...leading[0].matchAll(singleBracketTagRe)];
    for (const m of leadingMatches) {
      const startMs = parseLrcTagToMs(m[1], m[2], m[3], offsetMs);
      out.push({ startMs, text: content });
    }
  }
  out.sort((a, b) => a.startMs - b.startMs);
  return out;
}

function attachSecondaryTrackFuzzy(
  lines: LyricLine[],
  secondary: TimestampedTextEntry[],
  field: 'translation' | 'romanization',
  toleranceMs = 250,
): void {
  if (!lines.length || !secondary.length) return;
  const usedSecondary = new Set<number>();
  for (const line of lines) {
    if (line[field]) continue;
    let bestIdx = -1;
    let bestDiff = toleranceMs + 1;
    for (let i = 0; i < secondary.length; i += 1) {
      if (usedSecondary.has(i)) continue;
      const diff = Math.abs(secondary[i].startMs - line.startMs);
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
      if (secondary[i].startMs > line.startMs + toleranceMs) break;
    }
    if (bestIdx >= 0) {
      const txt = secondary[bestIdx].text;
      if (txt && txt !== line.text) {
        line[field] = txt;
        usedSecondary.add(bestIdx);
      }
    }
  }
}

/**
 * Parse NetEase Cloud Music word-level YRC lyrics (`[lineStart,lineDur](wordStart,wordDur,0)text...`)
 * with optional translation (`ytlrc` / `tlyric`) and romanization (`yromalrc` / `romalrc`) merged within ±250ms.
 */
export function parseNeteaseYrcText(
  yrcText: string,
  translationLrc?: string,
  romanizationLrc?: string,
): ParsedLyrics {
  const cleaned = String(yrcText || '').replace(/^\uFEFF/, '');
  const rawLines = cleaned.split(/\r?\n/);
  const lineRe = /^\[(\d+),(\d+)\](.*)$/;
  const wordRe = /\((\d+),(\d+),\d+\)([^(]*)/g;

  const lines: LyricLine[] = [];
  for (const raw of rawLines) {
    const trimmed = raw.trim();
    if (!trimmed || trimmed.startsWith('{')) continue;
    const m = lineRe.exec(trimmed);
    if (!m) continue;
    const lineStart = Number(m[1]);
    const lineDur = Number(m[2]);
    const body = m[3] || '';

    const words: LyricWord[] = [];
    let fullText = '';
    wordRe.lastIndex = 0;
    let wm: RegExpExecArray | null;
    while ((wm = wordRe.exec(body)) !== null) {
      const wStartRaw = Number(wm[1]);
      const wDur = Number(wm[2]);
      const wText = wm[3] || '';
      if (!wText) continue;
      // NetEase YRC word timestamps are absolute ms; guard against relative offsets if any exist.
      const startMs = wStartRaw >= lineStart - 200 || lineStart === 0 ? wStartRaw : lineStart + wStartRaw;
      words.push({
        startMs: Math.max(0, startMs),
        durationMs: Math.max(40, wDur),
        text: wText,
      });
      fullText += wText;
    }

    const text = (fullText || body.replace(/\(\d+,\d+,\d+\)/g, '')).trim();
    if (!text || text === '//') continue;
    lines.push({
      startMs: lineStart,
      endMs: lineStart + Math.max(200, lineDur),
      text,
      words: words.length > 0 ? words : undefined,
    });
  }

  lines.sort((a, b) => a.startMs - b.startMs);
  if (translationLrc) {
    attachSecondaryTrackFuzzy(lines, parseTimestampedLrcEntries(translationLrc), 'translation', 250);
  }
  if (romanizationLrc) {
    attachSecondaryTrackFuzzy(lines, parseTimestampedLrcEntries(romanizationLrc), 'romanization', 250);
  }

  return {
    lines,
    hasWordTiming: lines.some((l) => Boolean(l.words && l.words.length > 0)),
    hasTranslation: lines.some((l) => Boolean(l.translation)),
    hasRomanization: lines.some((l) => Boolean(l.romanization)),
    source: 'netease',
  };
}

/**
 * Parse standard LRC (supporting `[offset:±ms]`, interleaved bilingual translation,
 * and ±250ms fuzzy alignment for separate translation/romanization tracks).
 */
export function parseLrcText(
  lrcText: string,
  translationLrc?: string,
  source: ParsedLyrics['source'] = 'kugou-lrc',
  romanizationLrc?: string,
): ParsedLyrics {
  const mainOffset = parseLrcOffsetMs(lrcText).offsetMs;
  const mainEntries = parseTimestampedLrcEntries(lrcText);
  const grouped = new Map<number, TimestampedTextEntry[]>();
  for (const item of mainEntries) {
    const bucket = grouped.get(item.startMs) ?? [];
    if (!bucket.some((b) => b.text === item.text)) bucket.push(item);
    grouped.set(item.startMs, bucket);
  }

  const sortedTimes = Array.from(grouped.keys()).sort((a, b) => a - b);
  const rawLines: LyricLine[] = sortedTimes.map((startMs, idx) => {
    const entries = grouped.get(startMs)!;
    const primary = entries[0];
    const nextStart = sortedTimes[idx + 1] ?? (primary.endMs ?? startMs + 4000);
    const endMs = primary.endMs
      ? Math.max(startMs + 250, Math.min(primary.endMs, Math.max(startMs + 300, nextStart)))
      : Math.max(startMs + 300, nextStart);
    return {
      startMs,
      endMs,
      text: primary.text,
      translation: entries.length > 1 ? entries[1].text : undefined,
      words: primary.words,
    };
  });

  // Deduplicate accidental near-identical consecutive timestamps (<= 150ms apart with identical text)
  const lines: LyricLine[] = [];
  for (const line of rawLines) {
    const prev = lines[lines.length - 1];
    if (prev && prev.text === line.text && Math.abs(line.startMs - prev.startMs) <= 150) {
      if (!prev.words && line.words) prev.words = line.words;
      if (!prev.translation && line.translation) prev.translation = line.translation;
      continue;
    }
    lines.push(line);
  }

  if (translationLrc) {
    attachSecondaryTrackFuzzy(lines, parseTimestampedLrcEntries(translationLrc, mainOffset), 'translation', 250);
  }
  if (romanizationLrc) {
    attachSecondaryTrackFuzzy(lines, parseTimestampedLrcEntries(romanizationLrc, mainOffset), 'romanization', 250);
  }

  return {
    lines,
    hasWordTiming: lines.some((l) => Boolean(l.words && l.words.length > 0)),
    hasTranslation: lines.some((l) => Boolean(l.translation)),
    hasRomanization: lines.some((l) => Boolean(l.romanization)),
    source,
  };
}

export async function fetchNeteaseLyricsById(ncmId: string): Promise<ParsedLyrics | null> {
  const cleanId = String(ncmId || '').trim();
  if (!/^\d+$/.test(cleanId)) return null;
  const headers = {
    Referer: 'https://music.163.com/',
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
  };
  const endpoints = [
    `https://music.163.com/api/song/lyric/new?id=${cleanId}&cp=false&tv=0&lv=0&rv=0&kv=0&yv=0&ytv=0&yrv=0`,
    `https://music.163.com/api/song/lyric?id=${cleanId}&lv=1&tv=1&rv=1&yv=1`,
  ];

  for (const url of endpoints) {
    try {
      const lrcRes = await nativeHttpRequest({
        method: 'GET',
        url,
        headers,
        readTimeoutMs: 6500,
      });
      const parsedLrc = JSON.parse(lrcRes.body);
      const yrc = String(parsedLrc?.yrc?.lyric || '').trim();
      const ytlrc = String(parsedLrc?.ytlrc?.lyric || parsedLrc?.tlyric?.lyric || '').trim();
      const yromalrc = String(parsedLrc?.yromalrc?.lyric || parsedLrc?.romalrc?.lyric || '').trim();
      if (yrc && /\[\d+,\d+\]/.test(yrc)) {
        const parsedYrc = parseNeteaseYrcText(yrc, ytlrc, yromalrc);
        if (parsedYrc.lines.length > 0) return parsedYrc;
      }

      const orig = String(parsedLrc?.lrc?.lyric || '').trim();
      const trans = String(parsedLrc?.tlyric?.lyric || '').trim();
      const roma = String(parsedLrc?.romalrc?.lyric || '').trim();
      if (orig) {
        const parsed = parseLrcText(orig, trans, 'netease', roma);
        if (parsed.lines.length > 0) return parsed;
      }
    } catch {
      // try next endpoint
    }
  }
  return null;
}

async function fetchNeteaseFallbackLyrics(song: Song, strictConfidence = false): Promise<ParsedLyrics | null> {
  try {
    const rawId = String(song.id || '').trim();
    if (rawId.startsWith('ncm_') && /^\d+$/.test(rawId.slice(4))) {
      const direct = await fetchNeteaseLyricsById(rawId.slice(4));
      if (direct) return direct;
    }

    const kw = encodeURIComponent(`${song.title} ${song.artist}`.trim());
    const searchRes = await nativeHttpRequest({
      method: 'GET',
      url: `https://music.163.com/api/search/get/web?s=${kw}&type=1&offset=0&limit=6`,
      headers: { Referer: 'https://music.163.com/', 'User-Agent': 'Mozilla/5.0' },
      readTimeoutMs: 6000,
    });
    const parsedSearch = JSON.parse(searchRes.body);
    const songs = Array.isArray(parsedSearch?.result?.songs) ? parsedSearch.result.songs : [];
    if (!songs.length) return null;

    // Pick the candidate whose duration matches the playing audio track most closely (prevents Studio vs Live desync!)
    const targetDurMs = Math.max(0, Math.round((song.duration || 0) * 1000));
    let bestSong = songs[0];
    if (targetDurMs > 0) {
      let bestDiff = Number.POSITIVE_INFINITY;
      for (const cand of songs) {
        const candDur = Number(cand?.duration || cand?.dt || 0);
        const diff = candDur > 0 ? Math.abs(candDur - targetDurMs) : 60000;
        if (diff < bestDiff) {
          bestDiff = diff;
          bestSong = cand;
        }
      }
    }
    const id = bestSong?.id;
    if (!id) return null;
    if (
      strictConfidence &&
      !isConfidentLyricCandidate(
        song,
        bestSong?.name,
        Number(bestSong?.duration || bestSong?.dt || 0),
        Array.isArray(bestSong?.artists)
          ? bestSong.artists.map((a: any) => a?.name || '').filter(Boolean).join('/')
          : Array.isArray(bestSong?.ar)
            ? bestSong.ar.map((a: any) => a?.name || '').filter(Boolean).join('/')
            : '',
      )
    ) {
      return null;
    }
    return await fetchNeteaseLyricsById(String(id));
  } catch {
    return null;
  }
}

function looksForeignLanguageLyrics(parsed: ParsedLyrics): boolean {
  if (parsed.hasRomanization) return true;
  const sample = parsed.lines
    .slice(0, 14)
    .map((l) => l.text)
    .join(' ');
  // Japanese Kana or Korean Hangul -> almost always benefits from Chinese translation
  if (/[\u3040-\u30ff\uac00-\ud7af]/.test(sample)) return true;
  // Predominantly Latin / European song lyrics (few or zero CJK ideographs)
  const latinCount = (sample.match(/[A-Za-z]/g) || []).length;
  const cjkCount = (sample.match(/[\u4e00-\u9fff]/g) || []).length;
  return latinCount >= 24 && cjkCount < Math.max(4, latinCount * 0.12);
}

function mergeSecondaryFieldFromParsed(
  target: ParsedLyrics,
  donor: ParsedLyrics,
  field: 'translation' | 'romanization',
  toleranceMs = 450,
): boolean {
  const entries: TimestampedTextEntry[] = [];
  for (const line of donor.lines) {
    const value = line[field];
    if (value) entries.push({ startMs: line.startMs, text: value });
  }
  if (!entries.length) return false;
  attachSecondaryTrackFuzzy(target.lines, entries, field, toleranceMs);
  if (field === 'translation') {
    target.hasTranslation = target.lines.some((l) => Boolean(l.translation));
    return target.hasTranslation;
  }
  target.hasRomanization = target.lines.some((l) => Boolean(l.romanization));
  return target.hasRomanization;
}

async function downloadAndParseKugouCandidate(cand: any): Promise<ParsedLyrics | null> {
  if (!cand?.id || !cand?.accesskey) return null;
  const dlRes = await kugouApi.downloadLyric(String(cand.id), String(cand.accesskey), 'krc');
  const content = String(dlRes?.body?.content || '');
  if (!content) return null;
  const decoded = decodeKrcBase64(content);
  const parsed =
    decoded.includes('<') && /\[\d+,\d+\]/.test(decoded)
      ? parseKrcText(decoded)
      : parseLrcText(decoded, undefined, 'kugou-lrc');
  return parsed.lines.length > 0 ? parsed : null;
}

async function fetchKugouLyrics(song: Song, strictConfidence = false): Promise<ParsedLyrics | null> {
  try {
    const keyword = `${song.artist} - ${song.title}`.trim();
    const durationMs = Math.max(0, Math.round((song.duration || 0) * 1000));
    const searchOpts = { albumAudioId: song.mixSongId, man: 'yes' as const };
    let searchRes = await kugouApi.searchLyric(keyword, song.hash, durationMs, searchOpts);
    let candidates: any[] = Array.isArray(searchRes?.body?.candidates) ? searchRes.body.candidates : [];
    if (candidates.length === 0) {
      searchRes = await kugouApi.searchLyric(keyword, song.hash, durationMs, {
        albumAudioId: song.mixSongId,
        man: 'no',
      });
      candidates = Array.isArray(searchRes?.body?.candidates) ? searchRes.body.candidates : [];
    }
    if (!candidates.length) return null;

    if (strictConfidence) {
      candidates = candidates.filter((c) =>
        isConfidentLyricCandidate(song, c?.song || c?.songname || '', Number(c?.duration || 0), c?.singer || ''),
      );
      if (!candidates.length) return null;
    }

    const primary = await downloadAndParseKugouCandidate(candidates[0]);
    if (!primary) return null;

    // Issue #59: If candidate[0] lacks Chinese translation on a foreign / romanized track,
    // probe up to 3 top KuGou candidates (closest duration / highest score) for an official
    // bilingual KRC before falling back to NetEase translation enrichment.
    if (!primary.hasTranslation && looksForeignLanguageLyrics(primary)) {
      const altCandidates = candidates
        .slice(1, 8)
        .filter((c) => {
          if (!c?.id || !c?.accesskey) return false;
          if (durationMs > 0 && Number(c.duration || 0) > 0) {
            return Math.abs(Number(c.duration) - durationMs) <= 6000;
          }
          return true;
        })
        .sort((a, b) => Number(b?.score || 0) - Number(a?.score || 0))
        .slice(0, 3);

      for (const alt of altCandidates) {
        try {
          const parsedAlt = await downloadAndParseKugouCandidate(alt);
          if (parsedAlt?.hasTranslation) {
            // Preserve romanization track from primary if the bilingual candidate omitted it
            if (!parsedAlt.hasRomanization && primary.hasRomanization) {
              mergeSecondaryFieldFromParsed(parsedAlt, primary, 'romanization', 350);
            }
            return parsedAlt;
          }
        } catch {
          // ignore individual candidate fetch failure
        }
      }

      // Final bilingual safety net: enrich primary KuGou KRC with NetEase Chinese translation
      // while keeping KuGou's exact word-by-word karaoke timestamps intact!
      try {
        const neDonor = await fetchNeteaseFallbackLyrics(song);
        if (neDonor?.hasTranslation) {
          mergeSecondaryFieldFromParsed(primary, neDonor, 'translation', 480);
        }
      } catch {
        // non-fatal
      }
    }

    return primary;
  } catch {
    // non-fatal
  }
  return null;
}

async function fetchLrclibFallbackLyrics(song: Song, strictConfidence = false): Promise<ParsedLyrics | null> {
  try {
    const url = `https://lrclib.net/api/get?track_name=${encodeURIComponent(song.title)}&artist_name=${encodeURIComponent(song.artist)}`;
    const res = await nativeHttpRequest({
      method: 'GET',
      url,
      headers: { 'User-Agent': 'EchoMusicMobile/1.0' },
      readTimeoutMs: 6000,
    });
    if (res.status !== 200) return null;
    const data = JSON.parse(res.body);
    if (
      strictConfidence &&
      !isConfidentLyricCandidate(
        song,
        data?.trackName || data?.name || '',
        Number(data?.duration || 0) * 1000,
        data?.artistName || '',
      )
    ) {
      return null;
    }
    const synced = String(data?.syncedLyrics || '').trim();
    if (!synced) return null;
    const parsed = parseLrcText(synced, undefined, 'lrclib');
    return parsed.lines.length > 0 ? parsed : null;
  } catch {
    return null;
  }
}

const lyricsCache = new Map<string, ParsedLyrics>();

export function clearLyricsCache(): void {
  lyricsCache.clear();
}

export interface FetchLyricsOptions {
  resolvedSourcePlatform?: string;
  resolvedExternalId?: string;
  sourceTag?: string;
  lyricsMode?: 'auto' | 'strict' | 'unsupported';
}

function isLocalAudioUriOrPath(raw?: string): boolean {
  const s = String(raw || '').trim();
  if (!s) return false;
  if (/^(content:\/\/|file:\/\/|asset:\/\/)/i.test(s)) return true;
  if (/^[a-zA-Z]:[\\/]/.test(s) || s.startsWith('/')) return true;
  return false;
}

export function isLocalAudioSong(song: Song): boolean {
  if (song.localFilePath && isLocalAudioUriOrPath(song.localFilePath)) return true;
  if (song.resolvedUrl && isLocalAudioUriOrPath(song.resolvedUrl)) return true;
  if (song.sourcePluginId === 'melune-local-music') return true;
  if (/^本地/i.test(String(song.sourceTag || '').trim())) return true;
  return false;
}

/**
 * Parses offline embedded or sidecar local audio lyrics. Supports both timestamped LRC
 * (`[mm:ss.xx]text`) and plain static lyrics (split into readable sequential lines).
 */
export function parseLocalEmbeddedOrPlainLyrics(rawText: string, durationSec = 0): ParsedLyrics | null {
  const cleaned = String(rawText || '')
    .replace(/^\uFEFF/, '')
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '\n')
    .trim();
  if (!cleaned) return null;

  const timed = parseLrcText(cleaned, undefined, 'local-embedded');
  if (timed.lines.length > 0) {
    return timed;
  }

  // Fallback for plain unsynced embedded ID3v2 USLT / FLAC LYRICS tags
  const plainLines = cleaned
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line.length > 0 && !/^\[(?:ti|ar|al|by|offset|re|ve):/i.test(line));
  if (!plainLines.length) return null;

  const totalMs = Math.max(plainLines.length * 3000, Math.round((durationSec || 0) * 1000));
  const stepMs = Math.max(1500, Math.floor(totalMs / plainLines.length));
  const lines: LyricLine[] = plainLines.map((text, idx) => ({
    startMs: idx * stepMs,
    endMs: (idx + 1) * stepMs,
    text,
  }));
  return {
    lines,
    hasWordTiming: false,
    hasTranslation: false,
    source: 'local-embedded',
  };
}

async function fetchLocalOfflineLyrics(song: Song): Promise<ParsedLyrics | null> {
  const localRef = String(song.localFilePath || song.resolvedUrl || '').trim();
  if (!localRef || !isLocalAudioUriOrPath(localRef)) return null;
  const formatMatch = /\.([a-z0-9]{2,5})$/i.exec(song.localFileName || localRef);
  const formatHint = formatMatch ? formatMatch[1].toUpperCase() : '';
  try {
    const res = await echoSystem.readLocalAudioLyrics(localRef, formatHint);
    if (!res?.found || !res.lyrics) return null;
    return parseLocalEmbeddedOrPlainLyrics(res.lyrics, song.duration);
  } catch {
    return null;
  }
}

function normalizeLyricMatchStr(raw?: string): string {
  return String(raw || '')
    .toLowerCase()
    .replace(/[（(\[【][^）)\]】]{0,48}[）)\]】]/g, ' ')
    .replace(/[^0-9a-z\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]+/g, '')
    .trim();
}

export function isVideoOrUnadaptedLyricSource(song: Song, options?: FetchLyricsOptions): boolean {
  if (song.lyricsMode === 'unsupported' || options?.lyricsMode === 'unsupported') return true;
  if (song.hash || isLocalAudioSong(song)) return false;
  const rawId = String(song.id || '').trim();
  // Generic video/UGC identifier or explicitly marked video-audio stream
  if (/^BV1[0-9A-Za-z]{9,}$/i.test(rawId) || /_BV1[0-9A-Za-z]{9,}/i.test(rawId)) return true;
  const tag = String(options?.sourceTag || song.sourceTag || '').toLowerCase();
  if (/(视频音频|video[\s-]*audio|ugc[\s-]*audio)/i.test(tag)) return true;
  return false;
}

export function isStrictExternalCatalogTrack(song: Song, options?: FetchLyricsOptions): boolean {
  if (song.lyricsMode === 'strict' || options?.lyricsMode === 'strict') return true;
  if (song.hash) return false;
  if (isLocalAudioSong(song)) return false;
  if (isVideoOrUnadaptedLyricSource(song, options)) return false;
  const pid = String(song.sourcePluginId || '').trim();
  const id = String(song.id || '').trim().toLowerCase();
  return Boolean(pid || id.startsWith('msrv:') || id.startsWith('ext:') || id.startsWith('external:') || song.resolvedUrl);
}

export function isConfidentLyricCandidate(
  song: Pick<Song, 'title' | 'artist' | 'duration'>,
  candTitle?: string,
  candDurationMs?: number,
  candArtist?: string,
): boolean {
  const targetTitle = normalizeLyricMatchStr(song.title);
  const candidateTitle = normalizeLyricMatchStr(candTitle);
  if (targetTitle && candidateTitle) {
    const titleMatched =
      candidateTitle === targetTitle ||
      (targetTitle.length >= 2 && (candidateTitle.includes(targetTitle) || targetTitle.includes(candidateTitle)));
    if (!titleMatched) return false;
  }
  const targetArtist = normalizeLyricMatchStr(song.artist);
  const candidateArtist = normalizeLyricMatchStr(candArtist);
  if (targetArtist && candidateArtist && targetArtist !== '未知歌手') {
    const artistMatched =
      candidateArtist === targetArtist ||
      candidateArtist.includes(targetArtist) ||
      targetArtist.includes(candidateArtist);
    if (!artistMatched) return false;
  }
  const songDurMs = Math.max(0, Math.round((song.duration || 0) * 1000));
  const cDur = Math.max(0, Math.round(Number(candDurationMs || 0)));
  if (songDurMs > 15_000 && cDur > 15_000) {
    if (Math.abs(songDurMs - cDur) > 12_000) return false;
  }
  return true;
}

export async function fetchLyricsForSong(song: Song, options?: FetchLyricsOptions): Promise<ParsedLyrics> {
  if (isVideoOrUnadaptedLyricSource(song, options)) {
    return {
      lines: [],
      hasWordTiming: false,
      hasTranslation: false,
      source: 'unsupported',
      unsupportedReason: '当前外部 / 视频音源暂未适配精准歌词',
    };
  }

  const strictExternal = isStrictExternalCatalogTrack(song, options);
  const rawId = String(song.id || '').trim();
  const explicitNcmId =
    options?.resolvedSourcePlatform === 'netease' && options?.resolvedExternalId && /^\d+$/.test(options.resolvedExternalId)
      ? options.resolvedExternalId
      : rawId.startsWith('ncm_') && /^\d+$/.test(rawId.slice(4))
        ? rawId.slice(4)
        : '';

  const preferNetease = Boolean(
    explicitNcmId ||
      options?.resolvedSourcePlatform === 'netease' ||
      /网易云|netease|ncm/i.test(String(options?.sourceTag || song.sourceTag || '')),
  );

  const localTrack = isLocalAudioSong(song);
  const scopePrefix = localTrack ? 'local' : preferNetease ? `ncm:${explicitNcmId || 'search'}` : strictExternal ? 'strict' : 'default';
  const cacheKey = `${scopePrefix}:${song.hash || song.id || `${song.artist}:${song.title}`}`;
  const cached = lyricsCache.get(cacheKey);
  if (cached) {
    return pluginRuntime.applyLyricFilters(cached, song);
  }

  // 0. Offline-first for local audio tracks: read embedded USLT / FLAC LYRICS / sidecar .lrc before any network call (Issue #46)
  if (localTrack) {
    const localLyrics = await fetchLocalOfflineLyrics(song);
    if (localLyrics) {
      lyricsCache.set(cacheKey, localLyrics);
      return pluginRuntime.applyLyricFilters(localLyrics, song);
    }
  }

  if (preferNetease) {
    // Same-source strict priority: playing NetEase audio MUST load NetEase YRC/LRC first so intro/silence offsets match 1:1!
    const neLyrics = explicitNcmId
      ? await fetchNeteaseLyricsById(explicitNcmId)
      : await fetchNeteaseFallbackLyrics(song, strictExternal);
    if (neLyrics) {
      lyricsCache.set(cacheKey, neLyrics);
      return pluginRuntime.applyLyricFilters(neLyrics, song);
    }
    const kgFallback = await fetchKugouLyrics(song, strictExternal);
    if (kgFallback) {
      lyricsCache.set(cacheKey, kgFallback);
      return pluginRuntime.applyLyricFilters(kgFallback, song);
    }
  } else {
    // 1. KuGou KRC (word-by-word + embedded translation)
    const kgLyrics = await fetchKugouLyrics(song, strictExternal);
    if (kgLyrics) {
      lyricsCache.set(cacheKey, kgLyrics);
      return pluginRuntime.applyLyricFilters(kgLyrics, song);
    }

    // 2. NetEase YRC/LRC fallback
    const neLyrics = await fetchNeteaseFallbackLyrics(song, strictExternal);
    if (neLyrics) {
      lyricsCache.set(cacheKey, neLyrics);
      return pluginRuntime.applyLyricFilters(neLyrics, song);
    }
  }

  // 3. LRCLIB international fallback
  const lrcLib = await fetchLrclibFallbackLyrics(song, strictExternal);
  if (lrcLib) {
    lyricsCache.set(cacheKey, lrcLib);
    return pluginRuntime.applyLyricFilters(lrcLib, song);
  }

  if (strictExternal) {
    return {
      lines: [],
      hasWordTiming: false,
      hasTranslation: false,
      source: 'unsupported',
      unsupportedReason: '该外部音源暂未匹配到精准时间轴歌词',
    };
  }

  return { lines: [], hasWordTiming: false, hasTranslation: false, source: 'none' };
}
