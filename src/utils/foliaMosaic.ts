import type { LyricLine, Song } from '@/types/music';

export interface FoliaMosaicTile {
  key: string;
  song: Song;
  queueIndex: number;
  badge: string;
  isCurrent: boolean;
}

export interface FoliaMosaicColumn {
  colIndex: number;
  tiles: FoliaMosaicTile[];
}

/**
 * Formats a 0-based queue index into Folia's thin track index badge ("01", "09", "42", "1082").
 */
export function formatTrackIndexBadge(index: number): string {
  const n = Number.isFinite(index) ? Math.max(0, Math.floor(index)) + 1 : 1;
  return n < 10 ? `0${n}` : String(n);
}

/**
 * Builds a virtualized 3-row (default) album-cover mosaic matrix for landscape Folia mode.
 * - Small queues seamlessly wrap across columns so the wall NEVER shows black holes.
 * - Large queues slice a centered window around `currentIndex` to maintain locked 120Hz scrolling.
 */
export function buildFoliaMosaicColumns(
  queue: readonly Song[],
  currentIndex: number,
  columnCount = 12,
  rows = 3,
): FoliaMosaicColumn[] {
  const len = queue.length;
  if (len === 0) return [];

  const safeRows = Math.max(1, Math.min(4, Math.floor(rows) || 3));
  const safeCols = Math.max(3, Math.min(24, Math.floor(columnCount) || 12));
  const totalSlots = safeCols * safeRows;
  const safeCur = currentIndex >= 0 && currentIndex < len ? currentIndex : 0;

  let startOffset = 0;
  if (len > totalSlots) {
    const half = Math.floor(totalSlots / 2);
    startOffset = Math.max(0, Math.min(len - totalSlots, safeCur - half));
  } else {
    // Center the current song near the middle column so adjacent songs flank the hero card
    const midSlot = Math.floor(totalSlots / 2);
    startOffset = ((safeCur - midSlot) % len + len) % len;
  }

  const columns: FoliaMosaicColumn[] = [];
  for (let col = 0; col < safeCols; col += 1) {
    const tiles: FoliaMosaicTile[] = [];
    for (let row = 0; row < safeRows; row += 1) {
      const slot = col * safeRows + row;
      const queueIndex = len > totalSlots ? startOffset + slot : (startOffset + slot) % len;
      const song = queue[queueIndex];
      if (!song) continue;
      tiles.push({
        key: `fm-${col}-${row}-${queueIndex}-${song.id}`,
        song,
        queueIndex,
        badge: formatTrackIndexBadge(queueIndex),
        isCurrent: queueIndex === safeCur,
      });
    }
    columns.push({ colIndex: col, tiles });
  }
  return columns;
}

/**
 * Computes the 0..1 horizontal sweep ratio of the active lyric line at `timeMs`.
 * Uses KRC word-level timing when present, otherwise interpolates smoothly across [startMs, endMs].
 */
export function computeActiveLineSweepRatio(line: LyricLine | null | undefined, timeMs: number): number {
  if (!line || !Number.isFinite(timeMs)) return 0;

  const words = line.words;
  if (Array.isArray(words) && words.length > 0) {
    let totalChars = 0;
    for (const w of words) {
      totalChars += Math.max(1, (w.text || '').length);
    }
    if (totalChars <= 0) return 0;

    let filled = 0;
    for (const w of words) {
      const chars = Math.max(1, (w.text || '').length);
      const start = Number(w.startMs) || 0;
      const dur = Math.max(1, Number(w.durationMs) || 1);
      if (timeMs >= start + dur) {
        filled += chars;
      } else if (timeMs > start) {
        const frac = Math.max(0, Math.min(1, (timeMs - start) / dur));
        filled += chars * frac;
        break;
      } else {
        break;
      }
    }
    return Math.max(0, Math.min(1, filled / totalChars));
  }

  const start = Number(line.startMs) || 0;
  const end = Number(line.endMs) > start ? Number(line.endMs) : start + 4000;
  if (timeMs <= start) return 0;
  if (timeMs >= end) return 1;
  return Math.max(0, Math.min(1, (timeMs - start) / (end - start)));
}
