import type { PlaylistSummary, Song } from '@/types/music';

export interface MultiSourceSearchGroup {
  sourceId: string;
  sourceLabel: string;
  songs: Song[];
  priority?: number;
}

export interface DesktopSuggestEntry {
  key: string;
  kind: 'query' | 'suggest' | 'song' | 'playlist' | 'history';
  label: string;
  subtitle?: string;
  coverUrl?: string;
  song?: Song;
  playlist?: PlaylistSummary;
  keyword?: string;
}

function normalizeSearchKeyPart(raw: string): string {
  return String(raw || '')
    .toLowerCase()
    .replace(/\([^)]*\)|\[[^\]]*\]|（[^）]*）|【[^】]*】/g, '')
    .replace(/[\s\-_'".,·•!！?？/\\&、]+/g, '')
    .trim();
}

export function buildCanonicalTrackDedupKey(song: Pick<Song, 'title' | 'artist'>): string {
  const title = normalizeSearchKeyPart(song.title);
  const firstArtist = normalizeSearchKeyPart(String(song.artist || '').split(/[/、&,，]+/)[0] || '');
  return `${title}::${firstArtist}`;
}

function scoreMergedSong(song: Song, groupPriority: number): number {
  let score = Math.max(0, 100 - groupPriority * 6);
  if (song.hash && !song.isGray) score += 18;
  if (song.hashFlac || song.hashHigh) score += 8;
  if (song.coverUrl) score += 4;
  if (song.duration > 30) score += 2;
  if (song.isGray) score -= 22;
  return score;
}

/**
 * Merges multi-source search groups ("聚合全源") into a clean deduplicated list:
 * - Preserves sourceTag on every song so the user can see where each track comes from
 * - Deduplicates identical title+artist across sources, preferring non-gray / higher-quality entries
 * - Interleaves diverse sources so one provider doesn't monopolize the entire top viewport
 */
export function mergeMultiSourceSearchResults(
  groups: readonly MultiSourceSearchGroup[],
  maxTotal = 80,
): Song[] {
  const normalizedGroups = groups
    .filter((g) => Array.isArray(g.songs) && g.songs.length > 0)
    .map((g, idx) => ({
      ...g,
      priority: typeof g.priority === 'number' ? g.priority : idx,
      stamped: g.songs.map((s) => ({
        ...s,
        sourceTag: s.sourceTag || g.sourceLabel,
      })),
    }));

  if (!normalizedGroups.length) return [];

  // Interleave round-robin across providers so multi-source diversity shows right away
  const interleaved: Array<{ song: Song; priority: number }> = [];
  let maxLen = 0;
  for (const g of normalizedGroups) {
    if (g.stamped.length > maxLen) maxLen = g.stamped.length;
  }
  for (let i = 0; i < maxLen; i += 1) {
    for (const g of normalizedGroups) {
      if (i < g.stamped.length) {
        interleaved.push({ song: g.stamped[i], priority: g.priority });
      }
    }
  }

  const byKey = new Map<string, { song: Song; score: number; order: number }>();
  let orderCounter = 0;
  for (const item of interleaved) {
    const key = buildCanonicalTrackDedupKey(item.song);
    const fallbackKey = `${item.song.id || item.song.hash || orderCounter}`;
    const dedupKey = key !== '::' ? key : fallbackKey;
    const sc = scoreMergedSong(item.song, item.priority);
    const existing = byKey.get(dedupKey);
    if (!existing) {
      byKey.set(dedupKey, { song: item.song, score: sc, order: orderCounter++ });
    } else if (sc > existing.score) {
      byKey.set(dedupKey, { song: item.song, score: sc, order: existing.order });
    }
  }

  return Array.from(byKey.values())
    .sort((a, b) => a.order - b.order)
    .slice(0, Math.max(1, maxTotal))
    .map((entry) => entry.song);
}

/**
 * Builds the flat keyboard-navigable list for PC DesktopSearchPopover autocomplete.
 */
export function buildDesktopSuggestEntries(params: {
  query: string;
  suggestions: readonly string[];
  quickSongs: readonly Song[];
  playlists: readonly PlaylistSummary[];
  history: readonly string[];
}): DesktopSuggestEntry[] {
  const q = params.query.trim();
  const entries: DesktopSuggestEntry[] = [];
  const seenKeywords = new Set<string>();

  if (q) {
    entries.push({
      key: `query:${q}`,
      kind: 'query',
      label: q,
      keyword: q,
    });
    seenKeywords.add(q.toLowerCase());
  }

  for (const raw of params.suggestions.slice(0, 7)) {
    const kw = String(raw || '').trim();
    if (!kw || seenKeywords.has(kw.toLowerCase())) continue;
    seenKeywords.add(kw.toLowerCase());
    entries.push({
      key: `suggest:${kw}`,
      kind: 'suggest',
      label: kw,
      keyword: kw,
    });
  }

  for (const s of params.quickSongs.slice(0, 3)) {
    entries.push({
      key: `song:${s.hash || s.id}`,
      kind: 'song',
      label: s.title,
      subtitle: [s.artist, s.album].filter(Boolean).join(' · '),
      coverUrl: s.coverUrl || '',
      song: s,
    });
  }

  for (const pl of params.playlists.slice(0, 4)) {
    entries.push({
      key: `pl:${pl.id}`,
      kind: 'playlist',
      label: pl.name,
      subtitle: `${pl.trackCount}`,
      playlist: pl,
    });
  }

  if (!q) {
    for (const h of params.history.slice(0, 6)) {
      const kw = String(h || '').trim();
      if (!kw || seenKeywords.has(kw.toLowerCase())) continue;
      seenKeywords.add(kw.toLowerCase());
      entries.push({
        key: `hist:${kw}`,
        kind: 'history',
        label: kw,
        keyword: kw,
      });
    }
  }

  return entries;
}
