import { nativeHttpRequest } from '@/native/echoHttp';
import type { LyricLine, ParsedLyrics, Song } from '@/types/music';
import { fetchLyricsForSong } from './krcParser';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';

export type LyricSourceId = 'auto' | 'kugou' | 'lrclib' | 'netease';

export interface LyricSourceOption {
  id: LyricSourceId;
  label: string;
  subtitle: string;
}

export const LYRIC_SOURCE_OPTIONS: readonly LyricSourceOption[] = [
  { id: 'auto', label: '智能默认', subtitle: '优先酷狗逐字 KRC，外语缺失自动回落' },
  { id: 'kugou', label: '酷狗逐字 KRC', subtitle: '原版逐字卡拉 OK + 双语翻译/音译' },
  { id: 'lrclib', label: 'LRCLIB 全球库', subtitle: '欧美 / 日韩 / 独立发行高精准同步词' },
  { id: 'netease', label: '网易云公开歌词', subtitle: '华语与中文翻译补充源' },
] as const;

function parseStandardLrc(lrcText: string, transText = '', source: 'lrclib' | 'netease' = 'lrclib'): ParsedLyrics {
  const timeRe = /\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/g;
  const parseMap = (raw: string): Array<{ startMs: number; text: string }> => {
    const out: Array<{ startMs: number; text: string }> = [];
    for (const line of String(raw || '').split(/\r?\n/)) {
      const times: number[] = [];
      timeRe.lastIndex = 0;
      let m: RegExpExecArray | null;
      while ((m = timeRe.exec(line)) !== null) {
        const min = parseInt(m[1], 10);
        const sec = parseInt(m[2], 10);
        const fracRaw = m[3] || '0';
        const ms =
          fracRaw.length === 1
            ? parseInt(fracRaw, 10) * 100
            : fracRaw.length === 2
              ? parseInt(fracRaw, 10) * 10
              : parseInt(fracRaw.slice(0, 3), 10);
        times.push(min * 60000 + sec * 1000 + ms);
      }
      const text = line.replace(timeRe, '').trim();
      if (!times.length || !text) continue;
      for (const t of times) {
        out.push({ startMs: t, text });
      }
    }
    return out.sort((a, b) => a.startMs - b.startMs);
  };

  const mainEntries = parseMap(lrcText);
  const transEntries = parseMap(transText);
  const lines: LyricLine[] = mainEntries.map((item, idx) => {
    const nextStart = mainEntries[idx + 1]?.startMs ?? item.startMs + 5000;
    const durationMs = Math.max(800, nextStart - item.startMs);
    let translation: string | undefined;
    if (transEntries.length) {
      const hit = transEntries.find((t) => Math.abs(t.startMs - item.startMs) <= 450);
      if (hit && hit.text && hit.text !== item.text) translation = hit.text;
    }
    return {
      startMs: item.startMs,
      endMs: item.startMs + durationMs,
      text: item.text,
      translation,
    };
  });

  return {
    lines,
    hasWordTiming: false,
    hasTranslation: lines.some((l) => Boolean(l.translation)),
    hasRomanization: false,
    source,
  };
}

async function fetchFromLrcLib(song: Song): Promise<ParsedLyrics | null> {
  const title = String(song.title || '').trim();
  const artist = String(song.artist || '').split(/[/、&,，]+/)[0]?.trim() || '';
  if (!title) return null;
  const qs = `track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}${
    song.duration > 10 ? `&duration=${Math.round(song.duration)}` : ''
  }`;
  try {
    const res = await nativeHttpRequest({
      method: 'GET',
      url: `https://lrclib.net/api/get?${qs}`,
      headers: { 'User-Agent': 'MELUNE/2.8.7' },
      connectTimeoutMs: 5000,
      readTimeoutMs: 7000,
    });
    if (res.status >= 200 && res.status < 300 && res.body) {
      const data = JSON.parse(res.body);
      const synced = String(data?.syncedLyrics || '').trim();
      if (synced) {
        const parsed = parseStandardLrc(synced);
        if (parsed.lines.length >= 2) return parsed;
      }
    }
    const sRes = await nativeHttpRequest({
      method: 'GET',
      url: `https://lrclib.net/api/search?q=${encodeURIComponent(`${title} ${artist}`.trim())}`,
      headers: { 'User-Agent': 'MELUNE/2.8.7' },
      connectTimeoutMs: 5000,
      readTimeoutMs: 7000,
    });
    if (sRes.status >= 200 && sRes.status < 300 && sRes.body) {
      const arr = JSON.parse(sRes.body);
      if (Array.isArray(arr)) {
        const hit = arr.find((item: any) => typeof item?.syncedLyrics === 'string' && item.syncedLyrics.trim().length > 20);
        if (hit) {
          const parsed = parseStandardLrc(hit.syncedLyrics);
          if (parsed.lines.length >= 2) return parsed;
        }
      }
    }
  } catch {
    // non-fatal
  }
  return null;
}

async function fetchFromNeteasePublicLyrics(song: Song): Promise<ParsedLyrics | null> {
  const title = String(song.title || '').trim();
  const artist = String(song.artist || '').split(/[/、&,，]+/)[0]?.trim() || '';
  if (!title) return null;
  try {
    const q = encodeURIComponent(`${title} ${artist}`.trim());
    const searchRes = await nativeHttpRequest({
      method: 'GET',
      url: `https://music.163.com/api/search/get/web?s=${q}&type=1&limit=5&offset=0`,
      headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        Referer: 'https://music.163.com/',
      },
      connectTimeoutMs: 5000,
      readTimeoutMs: 7000,
    });
    const sJson = searchRes.body ? JSON.parse(searchRes.body) : null;
    const hitId = sJson?.result?.songs?.[0]?.id;
    if (!hitId) return null;
    const lyrRes = await nativeHttpRequest({
      method: 'GET',
      url: `https://music.163.com/api/song/lyric?id=${hitId}&lv=1&tv=1`,
      headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        Referer: 'https://music.163.com/',
      },
      connectTimeoutMs: 5000,
      readTimeoutMs: 7000,
    });
    const lJson = lyrRes.body ? JSON.parse(lyrRes.body) : null;
    const mainLrc = String(lJson?.lrc?.lyric || '').trim();
    const tLrc = String(lJson?.tlyric?.lyric || '').trim();
    if (!mainLrc) return null;
    const parsed = parseStandardLrc(mainLrc, tLrc, 'netease');
    return parsed.lines.length >= 2 ? parsed : null;
  } catch {
    return null;
  }
}

/**
 * EchoMusic-inspired multi-source lyric loader with explicit source override & graceful fallback.
 */
export async function fetchLyricsWithSourceOverride(
  song: Song,
  source: LyricSourceId = 'auto',
  _signal?: AbortSignal,
): Promise<{ lyrics: ParsedLyrics; actualSource: LyricSourceId }> {
  let result: ParsedLyrics | null = null;
  let actual: LyricSourceId = source;

  if (source === 'lrclib') {
    result = await fetchFromLrcLib(song);
    if (!result) {
      result = await fetchLyricsForSong(song);
      actual = 'kugou';
    }
  } else if (source === 'netease') {
    result = await fetchFromNeteasePublicLyrics(song);
    if (!result) {
      result = await fetchLyricsForSong(song);
      actual = 'kugou';
    }
  } else if (source === 'kugou') {
    result = await fetchLyricsForSong(song);
    actual = 'kugou';
  } else {
    result = await fetchLyricsForSong(song);
    actual = 'kugou';
    if (!result || result.lines.length < 2) {
      const lrcFallback = await fetchFromLrcLib(song);
      if (lrcFallback && lrcFallback.lines.length >= 2) {
        result = lrcFallback;
        actual = 'lrclib';
      }
    }
  }

  const finalLyrics: ParsedLyrics = result || {
    lines: [],
    hasWordTiming: false,
    hasTranslation: false,
    hasRomanization: false,
    source: 'none',
  };

  try {
    const filtered = await pluginRuntime.applyLyricFilters(finalLyrics, song);
    return { lyrics: filtered, actualSource: actual };
  } catch {
    return { lyrics: finalLyrics, actualSource: actual };
  }
}

export function formatLyricLineForCopy(
  line: Pick<LyricLine, 'text' | 'translation' | 'romanization'>,
  includeBilingual: boolean,
): string {
  const main = String(line.text || '').trim();
  if (!main) return '';
  if (!includeBilingual) return main;
  const parts = [main];
  if (line.romanization && line.romanization.trim()) parts.push(line.romanization.trim());
  if (line.translation && line.translation.trim()) parts.push(line.translation.trim());
  return parts.join('\n');
}
