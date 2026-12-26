import { nativeHttpRequest } from '@/native/echoHttp';
import type { LyricLine, ParsedLyrics, Song } from '@/types/music';
import { fetchLyricsForSong } from './krcParser';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';

export type LyricSourceId = 'auto' | 'kugou' | 'plugin' | 'netease' | 'qq' | 'lrclib';

export interface LyricSourceOption {
  id: LyricSourceId;
  label: string;
  subtitle: string;
}

export const LYRIC_SOURCE_OPTIONS: readonly LyricSourceOption[] = [
  { id: 'auto', label: '智能默认', subtitle: '酷狗逐字 KRC → 自定义源 → 网易云 → QQ → LRCLIB' },
  { id: 'kugou', label: '酷狗逐字 KRC', subtitle: '原版逐字卡拉 OK + 双语翻译/音译' },
  { id: 'plugin', label: '自定义音源歌词', subtitle: '调用已导入的 LX / MusicFree / 自定义源歌词接口' },
  { id: 'netease', label: '网易云双语歌词', subtitle: '华语/日韩/欧美与中文翻译音译补充源' },
  { id: 'qq', label: 'QQ 音乐歌词', subtitle: '海量流行与双语译文同步歌词' },
  { id: 'lrclib', label: 'LRCLIB 全球库', subtitle: '欧美 / 日韩 / 独立发行高精准同步词' },
] as const;

export function parseStandardLrc(
  lrcText: string,
  transText = '',
  source: 'lrclib' | 'netease' | 'qq' | 'plugin' = 'lrclib',
  romaText = '',
): ParsedLyrics {
  const timeRe = /\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/g;
  const wordRe = /<(\d+),(\d+)(?:,\d+)?>([^<]+)/g;
  const parseMap = (raw: string): Array<{ startMs: number; text: string; words?: LyricLine['words'] }> => {
    const out: Array<{ startMs: number; text: string; words?: LyricLine['words'] }> = [];
    for (const rawLine of String(raw || '').split(/\r?\n/)) {
      const line = rawLine.trim();
      if (!line) continue;
      // Support LX/KRC enhanced `[startMs,durMs]<offset,dur,0>word` line format when returned by custom lyric providers
      const enhancedMatch = /^\[(\d+),(\d+)\](.+)$/.exec(line);
      if (enhancedMatch) {
        const lineStart = parseInt(enhancedMatch[1], 10);
        const body = enhancedMatch[3];
        const words: NonNullable<LyricLine['words']> = [];
        wordRe.lastIndex = 0;
        let wm: RegExpExecArray | null;
        let joined = '';
        while ((wm = wordRe.exec(body)) !== null) {
          const wStart = lineStart + parseInt(wm[1], 10);
          const wDur = Math.max(10, parseInt(wm[2], 10));
          const wText = wm[3];
          words.push({ startMs: wStart, durationMs: wDur, text: wText });
          joined += wText;
        }
        const cleanText = (joined || body.replace(wordRe, '$3')).trim();
        if (cleanText) {
          out.push({ startMs: lineStart, text: cleanText, words: words.length ? words : undefined });
        }
        continue;
      }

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
      const text = line.replace(timeRe, '').replace(/<\d+,\d+(?:,\d+)?>/g, '').trim();
      if (!times.length || !text) continue;
      for (const t of times) {
        out.push({ startMs: t, text });
      }
    }
    return out.sort((a, b) => a.startMs - b.startMs);
  };

  const mainEntries = parseMap(lrcText);
  const transEntries = parseMap(transText);
  const romaEntries = parseMap(romaText);
  const lines: LyricLine[] = mainEntries.map((item, idx) => {
    const nextStart = mainEntries[idx + 1]?.startMs ?? item.startMs + 5000;
    const durationMs = Math.max(800, nextStart - item.startMs);
    let translation: string | undefined;
    if (transEntries.length) {
      const hit = transEntries.find((t) => Math.abs(t.startMs - item.startMs) <= 450);
      if (hit && hit.text && hit.text !== item.text) translation = hit.text;
    }
    let romanization: string | undefined;
    if (romaEntries.length) {
      const rHit = romaEntries.find((r) => Math.abs(r.startMs - item.startMs) <= 450);
      if (rHit && rHit.text && rHit.text !== item.text) romanization = rHit.text;
    }
    return {
      startMs: item.startMs,
      endMs: item.startMs + durationMs,
      text: item.text,
      words: item.words,
      translation,
      romanization,
    };
  });

  return {
    lines,
    hasWordTiming: lines.some((l) => Boolean(l.words && l.words.length > 0)),
    hasTranslation: lines.some((l) => Boolean(l.translation)),
    hasRomanization: lines.some((l) => Boolean(l.romanization)),
    source: source as ParsedLyrics['source'],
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
      headers: { 'User-Agent': 'MELUNE/2.9.0' },
      connectTimeoutMs: 5000,
      readTimeoutMs: 7000,
    });
    if (res.status >= 200 && res.status < 300 && res.body) {
      const data = JSON.parse(res.body);
      const synced = String(data?.syncedLyrics || '').trim();
      if (synced) {
        const parsed = parseStandardLrc(synced, '', 'lrclib');
        if (parsed.lines.length >= 2) return parsed;
      }
    }
    const sRes = await nativeHttpRequest({
      method: 'GET',
      url: `https://lrclib.net/api/search?q=${encodeURIComponent(`${title} ${artist}`.trim())}`,
      headers: { 'User-Agent': 'MELUNE/2.9.0' },
      connectTimeoutMs: 5000,
      readTimeoutMs: 7000,
    });
    if (sRes.status >= 200 && sRes.status < 300 && sRes.body) {
      const arr = JSON.parse(sRes.body);
      if (Array.isArray(arr)) {
        const hit = arr.find((item: any) => typeof item?.syncedLyrics === 'string' && item.syncedLyrics.trim().length > 20);
        if (hit) {
          const parsed = parseStandardLrc(hit.syncedLyrics, '', 'lrclib');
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
      url: `https://music.163.com/api/song/lyric?id=${hitId}&lv=1&tv=1&rv=1`,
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
    const rLrc = String(lJson?.romalrc?.lyric || '').trim();
    if (!mainLrc) return null;
    const parsed = parseStandardLrc(mainLrc, tLrc, 'netease', rLrc);
    return parsed.lines.length >= 2 ? parsed : null;
  } catch {
    return null;
  }
}

function decodeBase64Utf8(b64: string): string {
  const clean = String(b64 || '').trim();
  if (!clean) return '';
  try {
    if (typeof atob === 'function') {
      const bin = atob(clean);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i += 1) bytes[i] = bin.charCodeAt(i);
      return new TextDecoder('utf-8').decode(bytes);
    }
  } catch {
    // ignore
  }
  return '';
}

async function fetchFromQqPublicLyrics(song: Song): Promise<ParsedLyrics | null> {
  const title = String(song.title || '').trim();
  const artist = String(song.artist || '').split(/[/、&,，]+/)[0]?.trim() || '';
  if (!title) return null;
  try {
    const extraMid = String((song.extra as Record<string, unknown> | undefined)?.songmid || '').trim();
    let songmid = extraMid;
    if (!songmid) {
      const searchRes = await nativeHttpRequest({
        method: 'POST',
        url: 'https://u.y.qq.com/cgi-bin/musicu.fcg',
        headers: {
          'Content-Type': 'application/json',
          Referer: 'https://y.qq.com/',
          Origin: 'https://y.qq.com',
          'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        },
        body: JSON.stringify({
          comm: { ct: '19', cv: '1859', uin: '0' },
          req: {
            method: 'DoSearchForQQMusicDesktop',
            module: 'music.search.SearchCgiService',
            param: { grp: 1, num_per_page: 5, page_num: 1, query: `${title} ${artist}`.trim(), search_type: 0 },
          },
        }),
        connectTimeoutMs: 4500,
        readTimeoutMs: 6500,
      });
      const sData = searchRes.body ? JSON.parse(searchRes.body) : null;
      const list = sData?.req?.data?.body?.song?.list;
      if (Array.isArray(list) && list.length > 0) {
        songmid = String(list[0]?.mid || list[0]?.songmid || '').trim();
      }
    }
    if (!songmid) return null;
    const lyrRes = await nativeHttpRequest({
      method: 'GET',
      url: `https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=${encodeURIComponent(songmid)}&format=json&nobase64=0`,
      headers: {
        Referer: 'https://y.qq.com/',
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
      },
      connectTimeoutMs: 4500,
      readTimeoutMs: 6500,
    });
    const lJson = lyrRes.body ? JSON.parse(lyrRes.body) : null;
    const mainLrc = decodeBase64Utf8(String(lJson?.lyric || ''));
    const transLrc = decodeBase64Utf8(String(lJson?.trans || ''));
    if (!mainLrc) return null;
    const parsed = parseStandardLrc(mainLrc, transLrc, 'qq');
    return parsed.lines.length >= 2 ? parsed : null;
  } catch {
    return null;
  }
}

async function fetchFromPluginLyricProviders(song: Song): Promise<ParsedLyrics | null> {
  try {
    const payload = await pluginRuntime.fetchPluginLyrics(song);
    if (!payload) return null;
    const mainText = String(payload.crlyric || payload.lyric || '').trim();
    if (!mainText) return null;
    const parsed = parseStandardLrc(mainText, payload.tlyric || '', 'plugin', payload.rlyric || '');
    return parsed.lines.length >= 2 ? parsed : null;
  } catch {
    return null;
  }
}

/**
 * 5-Tier Multi-Source Lyric Waterfall (v2.9.0-beta.3):
 * KuGou word-level KRC -> Custom Source Plugin Lyrics (LX/MusicFree) -> NetEase bilingual -> QQ bilingual -> LRCLIB
 */
export async function fetchLyricsWithSourceOverride(
  song: Song,
  source: LyricSourceId = 'auto',
  _signal?: AbortSignal,
): Promise<{ lyrics: ParsedLyrics; actualSource: LyricSourceId }> {
  let result: ParsedLyrics | null = null;
  let actual: LyricSourceId = source;

  const tryChain = async (order: LyricSourceId[]) => {
    for (const id of order) {
      let hit: ParsedLyrics | null = null;
      if (id === 'kugou') hit = await fetchLyricsForSong(song);
      else if (id === 'plugin') hit = await fetchFromPluginLyricProviders(song);
      else if (id === 'netease') hit = await fetchFromNeteasePublicLyrics(song);
      else if (id === 'qq') hit = await fetchFromQqPublicLyrics(song);
      else if (id === 'lrclib') hit = await fetchFromLrcLib(song);
      if (hit && hit.lines.length >= 2) {
        result = hit;
        actual = id;
        return;
      }
    }
  };

  if (source === 'kugou') {
    await tryChain(['kugou']);
  } else if (source === 'plugin') {
    await tryChain(['plugin', 'kugou', 'netease']);
  } else if (source === 'netease') {
    await tryChain(['netease', 'kugou', 'lrclib']);
  } else if (source === 'qq') {
    await tryChain(['qq', 'kugou', 'netease']);
  } else if (source === 'lrclib') {
    await tryChain(['lrclib', 'kugou', 'netease']);
  } else {
    await tryChain(['kugou', 'plugin', 'netease', 'qq', 'lrclib']);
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
