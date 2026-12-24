import { defineStore } from 'pinia';
import { computed, ref } from 'vue';
import type { PlaylistSummary, Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { echoSystem } from '@/native/echoSystem';
import {
  backfillMissingPlaylistCovers,
  getPlaylistCacheKey,
  recordPlaylistCoversFromSongs,
} from '@/services/playback/playlistCoverResolver';
import {
  deletePlaylistSnapshot,
  prependSongsToPlaylistSnapshot,
  readPlaylistSnapshot,
  removeSongsFromPlaylistSnapshot,
  sortPlaylistSongs,
  stampPlaylistSnapshotVersion,
  writePlaylistSnapshot,
} from '@/services/playback/playlistSnapshotCache';
import { useAccountsStore } from './accounts';
import { getLocalFavoriteKey, sanitizeSongForVaultStorage, usePlayerStore } from './player';

const PLAYLISTS_LIST_PREFIX = 'playlists.list.v1:';
const FAVORITE_COVER_PREFIX = 'playlists.favCover.v1:';
const LOCAL_CUSTOM_PLAYLISTS_KEY = 'playlists.localCustom.v1';
const PENDING_GUARD_TTL_MS = 25_000;
const CLOUD_RECONCILE_DELAY_MS = 1800;

export type LocalPlaylistSortMode = 'updated' | 'created' | 'name' | 'tracks';

export interface LocalCustomPlaylistRecord {
  id: string;
  name: string;
  description?: string;
  createdAt: number;
  updatedAt: number;
  pinned?: boolean;
  tracks: Song[];
}

export function sortLocalCustomPlaylistRecords(
  records: readonly LocalCustomPlaylistRecord[],
  mode: LocalPlaylistSortMode = 'updated',
): LocalCustomPlaylistRecord[] {
  const list = [...records];
  list.sort((a, b) => {
    const pinDiff = Number(Boolean(b.pinned)) - Number(Boolean(a.pinned));
    if (pinDiff !== 0) return pinDiff;
    if (mode === 'created') return (b.createdAt || 0) - (a.createdAt || 0);
    if (mode === 'tracks') return (b.tracks?.length || 0) - (a.tracks?.length || 0);
    if (mode === 'name') return String(a.name || '').localeCompare(String(b.name || ''), 'zh-CN');
    return (b.updatedAt || 0) - (a.updatedAt || 0);
  });
  return list;
}

export function isLocalCustomPlaylistId(id?: string | null): boolean {
  return String(id || '').trim().startsWith('localpl_');
}

function getLocalPlaylistTrackKey(song: Partial<Song> | null | undefined): string {
  if (!song) return '';
  const h = String(song.hash || '').trim().toLowerCase();
  if (h) return `hash:${h}`;
  return getLocalFavoriteKey(song);
}

function toLocalCustomSummary(rec: LocalCustomPlaylistRecord): PlaylistSummary {
  const firstCover = (rec.tracks || []).find((s) => Boolean(String(s?.coverUrl || '').trim()))?.coverUrl || '';
  return {
    id: rec.id,
    listId: rec.id,
    globalCollectionId: rec.id,
    name: rec.name,
    coverUrl: firstCover,
    trackCount: Array.isArray(rec.tracks) ? rec.tracks.length : 0,
    creator: '弥音本地歌单',
    description: rec.description || '',
    isFavorite: false,
    isOwner: true,
    isPrivate: true,
    isLocalCustom: true,
  };
}

/** Picks the newest liked track's cover URL (respecting KuGou's oldest-first ordering). */
export function pickLatestFavoriteCover(tracks: readonly Song[]): string {
  if (!tracks.length) return '';
  const sorted = sortPlaylistSongs([...tracks], 'newest');
  for (const s of sorted) {
    const cover = String(s?.coverUrl || '').trim();
    if (cover) return cover;
  }
  return '';
}

export interface PendingCreatedGuard {
  playlist: PlaylistSummary;
  expiresAt: number;
}

export interface PendingCountGuard {
  minCount?: number;
  maxCount?: number;
  fallbackCoverUrl?: string;
  expiresAt: number;
}

export interface PendingDeletedGuard {
  id: string;
  listId?: string;
  globalCollectionId?: string;
  expiresAt: number;
}

export interface PendingPlaylistGuards {
  created: PendingCreatedGuard[];
  counts: Record<string, PendingCountGuard>;
  deleted: PendingDeletedGuard[];
}

function collectPlaylistMatchKeys(
  pl: Pick<PlaylistSummary, 'id' | 'listId' | 'globalCollectionId'>,
): string[] {
  const keys: string[] = [];
  const push = (val?: string) => {
    const clean = String(val || '').trim();
    if (clean && !keys.includes(clean)) keys.push(clean);
  };
  push(pl.listId);
  push(pl.id);
  push(pl.globalCollectionId);
  return keys;
}

function matchesDeletedGuard(pl: PlaylistSummary, g: PendingDeletedGuard): boolean {
  if (g.listId && pl.listId && pl.listId === g.listId) return true;
  if (g.id && (pl.id === g.id || pl.listId === g.id)) return true;
  if (g.globalCollectionId && pl.globalCollectionId && pl.globalCollectionId === g.globalCollectionId) return true;
  return false;
}

function matchesCreatedPlaylist(cloudItem: PlaylistSummary, optimistic: PlaylistSummary): boolean {
  if (optimistic.listId && cloudItem.listId && cloudItem.listId === optimistic.listId) return true;
  if (
    optimistic.globalCollectionId &&
    cloudItem.globalCollectionId &&
    cloudItem.globalCollectionId === optimistic.globalCollectionId
  ) {
    return true;
  }
  if (optimistic.id && !optimistic.id.startsWith('local-') && cloudItem.id === optimistic.id) return true;
  if (
    !cloudItem.isFavorite &&
    cloudItem.isOwner !== false &&
    cloudItem.name.trim() === optimistic.name.trim()
  ) {
    return true;
  }
  return false;
}

function applyCountGuardsToItem(
  item: PlaylistSummary,
  counts: Record<string, PendingCountGuard>,
  now: number,
  extraKeys: string[] = [],
): PlaylistSummary {
  const keys = [...collectPlaylistMatchKeys(item)];
  for (const k of extraKeys) {
    if (k && !keys.includes(k)) keys.push(k);
  }
  let nextCount = item.trackCount;
  let nextCover = item.coverUrl;

  for (const key of keys) {
    const guard = counts[key];
    if (!guard || guard.expiresAt <= now) continue;
    if (typeof guard.minCount === 'number' && nextCount < guard.minCount) {
      nextCount = guard.minCount;
    }
    if (typeof guard.maxCount === 'number' && nextCount > guard.maxCount) {
      nextCount = guard.maxCount;
    }
    if (!nextCover && guard.fallbackCoverUrl) {
      nextCover = guard.fallbackCoverUrl;
    }
  }

  if (nextCount === item.trackCount && nextCover === item.coverUrl) {
    return item;
  }
  return {
    ...item,
    trackCount: nextCount,
    coverUrl: nextCover,
  };
}

/**
 * Pure merge helper protecting newly created playlists, optimistic track counts,
 * first-track cover backfills, and deleted playlists against KuGou `/user/playlist`
 * 1–3s CDN replication lag.
 */
export function mergeCloudPlaylistsWithPendingGuards(
  cloudList: readonly PlaylistSummary[],
  guards: PendingPlaylistGuards,
  now = Date.now(),
): PlaylistSummary[] {
  const activeDeleted = guards.deleted.filter((g) => g.expiresAt > now);
  const activeCreated = guards.created.filter((g) => g.expiresAt > now);

  // 1. Exclude recently deleted playlists so stale cloud responses never resurrect them
  const merged: PlaylistSummary[] = [];
  for (const raw of cloudList) {
    if (activeDeleted.some((g) => matchesDeletedGuard(raw, g))) {
      continue;
    }
    merged.push(applyCountGuardsToItem({ ...raw }, guards.counts, now));
  }

  // 2. Preserve recently created playlists until KuGou cloud catches up
  const missingCreated: PlaylistSummary[] = [];
  for (const entry of activeCreated) {
    const optimistic = entry.playlist;
    const optKeys = collectPlaylistMatchKeys(optimistic);
    const existingIdx = merged.findIndex((item) => matchesCreatedPlaylist(item, optimistic));
    if (existingIdx >= 0) {
      const updated = applyCountGuardsToItem(merged[existingIdx], guards.counts, now, optKeys);
      merged[existingIdx] = {
        ...updated,
        coverUrl: updated.coverUrl || optimistic.coverUrl,
        trackCount: Math.max(updated.trackCount, optimistic.trackCount),
      };
    } else {
      missingCreated.push(applyCountGuardsToItem({ ...optimistic }, guards.counts, now));
    }
  }

  if (missingCreated.length > 0) {
    const favIdx = merged.findIndex((p) => p.isFavorite);
    const insertAt = favIdx >= 0 ? favIdx + 1 : 0;
    merged.splice(insertAt, 0, ...missingCreated);
  }

  return merged;
}

/**
 * Mirrors an optimistic local snapshot saved under a temporary `listId` onto the real
 * cloud `globalCollectionId` key once `/user/playlist` reconcile resolves it, preventing
 * an empty-snapshot miss when reopening a freshly created playlist that already had songs added.
 */
export async function mirrorPlaylistSnapshotOnIdUpgrade(
  oldCacheKey: string,
  newCacheKey: string,
  cloudMeta?: { totalVer?: number; trackCount?: number },
): Promise<boolean> {
  const fromKey = String(oldCacheKey || '').trim();
  const toKey = String(newCacheKey || '').trim();
  if (!fromKey || !toKey || fromKey === toKey) return false;
  const oldSnap = await readPlaylistSnapshot(fromKey);
  if (!oldSnap || !oldSnap.songs.length) return false;
  const existingNew = await readPlaylistSnapshot(toKey);
  if (existingNew && existingNew.songs.length >= oldSnap.songs.length && existingNew.updatedAt >= oldSnap.updatedAt) {
    return false;
  }
  await writePlaylistSnapshot(
    toKey,
    oldSnap.songs,
    Math.max(oldSnap.totalCount, cloudMeta?.trackCount ?? 0),
    cloudMeta?.totalVer || oldSnap.totalVer,
  );
  return true;
}

export const usePlaylistsStore = defineStore('playlists', () => {
  const playlists = ref<PlaylistSummary[]>([]);
  const localCustomPlaylists = ref<LocalCustomPlaylistRecord[]>([]);
  const localPlaylistSortMode = ref<LocalPlaylistSortMode>('updated');
  let localCustomHydrated = false;
  const loading = ref(false);
  const loadedUserId = ref('');
  const lastSyncError = ref('');
  const playlistMutationSeq = ref(0);
  const favoriteCoverOverride = ref('');

  const guards: PendingPlaylistGuards = {
    created: [],
    counts: {},
    deleted: [],
  };
  const reconcileTimers = new Map<string, ReturnType<typeof setTimeout>>();

  const accounts = useAccountsStore();
  const player = usePlayerStore();

  const sortedLocalCustomRecords = computed(() =>
    sortLocalCustomPlaylistRecords(localCustomPlaylists.value, localPlaylistSortMode.value),
  );
  const localCustomSummaries = computed<PlaylistSummary[]>(() =>
    sortedLocalCustomRecords.value.map(toLocalCustomSummary),
  );

  const favoritePlaylist = computed(() => playlists.value.find((p) => p.isFavorite) || null);
  const createdPlaylists = computed(() => [
    ...localCustomSummaries.value,
    ...playlists.value.filter((p) => !p.isFavorite && p.isOwner !== false),
  ]);
  const collectedPlaylists = computed(() =>
    playlists.value.filter((p) => !p.isFavorite && p.isOwner === false),
  );
  /** All playlists the user can add songs into ("我喜欢" first, then local custom + self-created cloud playlists). */
  const editablePlaylists = computed<PlaylistSummary[]>(() => {
    const out: PlaylistSummary[] = [];
    if (favoritePlaylist.value) out.push(favoritePlaylist.value);
    out.push(...createdPlaylists.value);
    return out;
  });

  async function hydrateLocalCustomPlaylists(force = false): Promise<LocalCustomPlaylistRecord[]> {
    if (localCustomHydrated && !force) return localCustomPlaylists.value;
    try {
      const saved = await echoSystem.kvGetJson<LocalCustomPlaylistRecord[]>(LOCAL_CUSTOM_PLAYLISTS_KEY, []);
      if (Array.isArray(saved)) {
        localCustomPlaylists.value = saved
          .filter((r) => Boolean(r && isLocalCustomPlaylistId(r.id) && r.name))
          .map((r) => ({
            id: String(r.id),
            name: String(r.name).trim(),
            description: String(r.description || ''),
            createdAt: Number(r.createdAt || Date.now()),
            updatedAt: Number(r.updatedAt || r.createdAt || Date.now()),
            tracks: Array.isArray(r.tracks) ? r.tracks : [],
          }));
      }
    } catch {
      // non-fatal
    }
    localCustomHydrated = true;
    return localCustomPlaylists.value;
  }

  function persistLocalCustomPlaylistsNow() {
    void echoSystem.kvSetJson(LOCAL_CUSTOM_PLAYLISTS_KEY, localCustomPlaylists.value);
  }

  function getLocalPlaylistTracks(id: string): Song[] {
    const rec = localCustomPlaylists.value.find((r) => r.id === id);
    return rec ? [...rec.tracks] : [];
  }

  async function removeTrackFromLocalPlaylistByKey(listId: string, trackKey: string): Promise<boolean> {
    await hydrateLocalCustomPlaylists();
    const idx = localCustomPlaylists.value.findIndex((r) => r.id === listId);
    if (idx < 0) return false;
    const rec = localCustomPlaylists.value[idx];
    const cleanKey = String(trackKey || '').trim().toLowerCase();
    if (!cleanKey) return false;
    const before = rec.tracks.length;
    const nextTracks = rec.tracks.filter((t) => {
      const k = getLocalPlaylistTrackKey(t).toLowerCase();
      const idMatch = String(t.id || '').trim().toLowerCase() === cleanKey;
      const hashMatch = String(t.hash || '').trim().toLowerCase() === cleanKey;
      return k !== cleanKey && !idMatch && !hashMatch;
    });
    if (nextTracks.length === before) return false;
    localCustomPlaylists.value[idx] = {
      ...rec,
      tracks: nextTracks,
      updatedAt: Date.now(),
    };
    persistLocalCustomPlaylistsNow();
    playlistMutationSeq.value += 1;
    return true;
  }

  function togglePinLocalPlaylist(listId: string) {
    const idx = localCustomPlaylists.value.findIndex((r) => r.id === listId);
    if (idx < 0) return;
    const rec = localCustomPlaylists.value[idx];
    localCustomPlaylists.value[idx] = {
      ...rec,
      pinned: !rec.pinned,
      updatedAt: Date.now(),
    };
    persistLocalCustomPlaylistsNow();
    playlistMutationSeq.value += 1;
  }

  function exportLocalPlaylistsForSync(): LocalCustomPlaylistRecord[] {
    return localCustomPlaylists.value.map((r) => ({
      ...r,
      tracks: (r.tracks || []).map((s) => sanitizeSongForVaultStorage(s)),
    }));
  }

  function mergeIncomingLocalPlaylists(remoteList: LocalCustomPlaylistRecord[]): number {
    if (!Array.isArray(remoteList) || !remoteList.length) return 0;
    const byId = new Map<string, LocalCustomPlaylistRecord>();
    for (const local of localCustomPlaylists.value) {
      byId.set(local.id, { ...local, tracks: [...(local.tracks || [])] });
    }
    let changed = 0;
    for (const remote of remoteList) {
      if (!remote || !isLocalCustomPlaylistId(remote.id) || !String(remote.name || '').trim()) continue;
      const existing = byId.get(remote.id);
      if (!existing) {
        byId.set(remote.id, {
          id: remote.id,
          name: String(remote.name).trim(),
          description: String(remote.description || ''),
          createdAt: Number(remote.createdAt || Date.now()),
          updatedAt: Number(remote.updatedAt || Date.now()),
          tracks: Array.isArray(remote.tracks) ? remote.tracks.map(sanitizeSongForVaultStorage) : [],
        });
        changed += 1;
        continue;
      }
      const seen = new Set(existing.tracks.map((t) => getLocalPlaylistTrackKey(t)).filter(Boolean));
      let trackAdded = false;
      for (const rt of Array.isArray(remote.tracks) ? remote.tracks : []) {
        const clean = sanitizeSongForVaultStorage(rt);
        const key = getLocalPlaylistTrackKey(clean);
        if (!key || seen.has(key)) continue;
        seen.add(key);
        existing.tracks.push(clean);
        trackAdded = true;
      }
      if ((remote.updatedAt || 0) > (existing.updatedAt || 0)) {
        existing.name = String(remote.name).trim() || existing.name;
        existing.description = remote.description ?? existing.description;
        existing.updatedAt = Number(remote.updatedAt) || existing.updatedAt;
        changed += 1;
      } else if (trackAdded) {
        existing.updatedAt = Math.max(existing.updatedAt, Number(remote.updatedAt) || Date.now());
        changed += 1;
      }
    }
    if (changed > 0) {
      localCustomPlaylists.value = Array.from(byId.values()).sort((a, b) => b.updatedAt - a.updatedAt);
      persistLocalCustomPlaylistsNow();
      playlistMutationSeq.value += 1;
    }
    return changed;
  }

  void hydrateLocalCustomPlaylists();

  function clearReconcileTimers() {
    for (const timer of reconcileTimers.values()) {
      clearTimeout(timer);
    }
    reconcileTimers.clear();
  }

  function pruneExpiredGuards(now = Date.now()) {
    guards.created = guards.created.filter((g) => g.expiresAt > now);
    guards.deleted = guards.deleted.filter((g) => g.expiresAt > now);
    for (const key of Object.keys(guards.counts)) {
      if (guards.counts[key].expiresAt <= now) {
        delete guards.counts[key];
      }
    }
  }

  function persistPlaylistsNow(uid?: string) {
    const activeUid = uid || loadedUserId.value || accounts.activeAccount?.userid || '';
    if (!activeUid) return;
    void echoSystem.kvSetJson(`${PLAYLISTS_LIST_PREFIX}${activeUid}`, playlists.value);
  }

  function scheduleCloudReconcile(
    key: string,
    opts?: { cacheKey?: string; targetListId?: string; playlistId?: string },
    delayMs = CLOUD_RECONCILE_DELAY_MS,
  ) {
    const existing = reconcileTimers.get(key);
    if (existing) clearTimeout(existing);
    const timer = setTimeout(() => {
      reconcileTimers.delete(key);
      void fetchPlaylists(true).then(async (freshList) => {
        if (!opts?.cacheKey) return;
        const fresh = freshList.find(
          (p) =>
            (opts.targetListId && p.listId === opts.targetListId) ||
            (opts.playlistId && p.id === opts.playlistId),
        );
        if (!fresh) return;
        const freshCacheKey = getPlaylistCacheKey(fresh);
        if (freshCacheKey && freshCacheKey !== opts.cacheKey) {
          await mirrorPlaylistSnapshotOnIdUpgrade(opts.cacheKey, freshCacheKey, {
            totalVer: fresh.totalVer,
            trackCount: fresh.trackCount,
          });
        }
        if (fresh.totalVer) {
          await stampPlaylistSnapshotVersion(freshCacheKey || opts.cacheKey, fresh.totalVer, fresh.trackCount);
        }
      });
    }, delayMs);
    reconcileTimers.set(key, timer);
  }

  function applyFavoriteCoverOverride(list: PlaylistSummary[]): PlaylistSummary[] {
    const override = favoriteCoverOverride.value.trim();
    if (!override) return list;
    return list.map((p) => (p.isFavorite ? { ...p, coverUrl: override } : p));
  }

  function updateFavoriteCover(coverUrl: string) {
    const clean = String(coverUrl || '').trim();
    if (!clean) return;
    const prevOverride = favoriteCoverOverride.value;
    favoriteCoverOverride.value = clean;
    const fav = playlists.value.find((p) => p.isFavorite);
    let mutated = prevOverride !== clean;
    if (fav && fav.coverUrl !== clean) {
      fav.coverUrl = clean;
      mutated = true;
    }
    const uid = loadedUserId.value || accounts.activeAccount?.userid || '';
    if (uid) {
      void echoSystem.kvSetJson(`${FAVORITE_COVER_PREFIX}${uid}`, clean);
    }
    if (mutated) {
      playlistMutationSeq.value += 1;
      persistPlaylistsNow(uid);
    }
  }

  function reset() {
    clearReconcileTimers();
    guards.created = [];
    guards.counts = {};
    guards.deleted = [];
    playlists.value = [];
    loadedUserId.value = '';
    lastSyncError.value = '';
    favoriteCoverOverride.value = '';
  }

  function findById(globalOrListId: string): PlaylistSummary | null {
    const clean = String(globalOrListId || '').trim();
    if (!clean) return null;
    if (isLocalCustomPlaylistId(clean)) {
      return localCustomSummaries.value.find((p) => p.id === clean) || null;
    }
    return (
      playlists.value.find(
        (p) => p.globalCollectionId === clean || p.listId === clean || p.id === clean,
      ) || null
    );
  }

  function isCollected(globalCollectionId: string, albumId?: string): PlaylistSummary | null {
    const clean = String(globalCollectionId || '').trim();
    const cleanAlbumId = String(albumId || '').trim();
    if (!clean && !cleanAlbumId) return null;
    return (
      playlists.value.find((p) => {
        if (clean && (p.globalCollectionId === clean || p.id === clean)) return true;
        if (
          cleanAlbumId &&
          (p.collectionSource === 2 || /^collection_2_/i.test(p.globalCollectionId || '')) &&
          (p.createListId === cleanAlbumId ||
            p.id === cleanAlbumId ||
            Boolean(p.globalCollectionId && p.globalCollectionId.startsWith(`collection_2_${cleanAlbumId}_`)))
        ) {
          return true;
        }
        return false;
      }) || null
    );
  }

  async function fetchPlaylists(force = false): Promise<PlaylistSummary[]> {
    const uid = accounts.activeAccount?.userid || '';
    if (!accounts.isLoggedIn || !uid) {
      reset();
      return [];
    }

    if (loadedUserId.value && loadedUserId.value !== uid) {
      clearReconcileTimers();
      guards.created = [];
      guards.counts = {};
      guards.deleted = [];
      favoriteCoverOverride.value = '';
    }

    // 1. Instant 0ms SQLite cache hydration on cold start / account switch (zero skeleton wait!)
    if (loadedUserId.value !== uid || playlists.value.length === 0) {
      if (!favoriteCoverOverride.value) {
        const savedFavCover = await echoSystem.kvGetJson<string>(`${FAVORITE_COVER_PREFIX}${uid}`, '');
        if (typeof savedFavCover === 'string' && savedFavCover.trim()) {
          favoriteCoverOverride.value = savedFavCover.trim();
        }
      }
      const cached = await echoSystem.kvGetJson<PlaylistSummary[]>(`${PLAYLISTS_LIST_PREFIX}${uid}`, []);
      if (Array.isArray(cached) && cached.length > 0) {
        playlists.value = applyFavoriteCoverOverride(mergeCloudPlaylistsWithPendingGuards(cached, guards));
        loadedUserId.value = uid;
      }
    }

    if (!force && loadedUserId.value === uid && playlists.value.length > 0) {
      return playlists.value;
    }

    const hadLocal = playlists.value.length > 0;
    if (!hadLocal) loading.value = true;
    lastSyncError.value = '';
    try {
      const list = await kugouApi.getUserPlaylists();
      if (list.length > 0 || !hadLocal) {
        const now = Date.now();
        pruneExpiredGuards(now);
        const merged = applyFavoriteCoverOverride(mergeCloudPlaylistsWithPendingGuards(list, guards, now));
        playlists.value = merged;
        loadedUserId.value = uid;
        void echoSystem.kvSetJson(`${PLAYLISTS_LIST_PREFIX}${uid}`, merged);
        void backfillMissingPlaylistCovers(merged);
      }
      return playlists.value;
    } catch (err: any) {
      lastSyncError.value = String(err?.message || '').trim() || '云端歌单同步失败，请稍后重试';
      // Offline / weak network: gracefully keep cached playlist list
      return playlists.value;
    } finally {
      loading.value = false;
    }
  }

  async function createPlaylist(options: {
    name: string;
    isPrivate?: boolean;
    localOnly?: boolean;
    description?: string;
  }): Promise<PlaylistSummary | null> {
    const cleanName = options.name.trim();
    if (!cleanName) return null;

    if (options.localOnly || !accounts.isLoggedIn) {
      await hydrateLocalCustomPlaylists();
      const now = Date.now();
      const rand = Math.random().toString(36).slice(2, 8);
      const rec: LocalCustomPlaylistRecord = {
        id: `localpl_${now}_${rand}`,
        name: cleanName,
        description: String(options.description || '').trim(),
        createdAt: now,
        updatedAt: now,
        tracks: [],
      };
      localCustomPlaylists.value = [rec, ...localCustomPlaylists.value];
      persistLocalCustomPlaylistsNow();
      playlistMutationSeq.value += 1;
      return toLocalCustomSummary(rec);
    }

    const res = await kugouApi.createPlaylist(cleanName, Boolean(options.isPrivate));
    if (!res.ok) {
      throw new Error(res.message || '创建歌单失败');
    }

    const now = Date.now();
    const uid = accounts.activeAccount?.userid || '';
    const optimisticId = res.listId || res.globalCollectionId || `local-${now}`;
    const optimistic: PlaylistSummary = {
      id: optimisticId,
      listId: res.listId || undefined,
      globalCollectionId: res.globalCollectionId || '',
      name: cleanName,
      coverUrl: '',
      trackCount: 0,
      creator: accounts.activeAccount?.nickname || '',
      description: '',
      isFavorite: false,
      isOwner: true,
      isPrivate: Boolean(options.isPrivate),
    };

    // 0ms optimistic insertion + 25s anti-wipe guard so stale KuGou /user/playlist never erases it
    guards.created = [
      { playlist: optimistic, expiresAt: now + PENDING_GUARD_TTL_MS },
      ...guards.created.filter((g) => g.expiresAt > now && !matchesCreatedPlaylist(optimistic, g.playlist)),
    ];
    playlists.value = mergeCloudPlaylistsWithPendingGuards(playlists.value, guards, now);
    if (uid) loadedUserId.value = uid;
    playlistMutationSeq.value += 1;
    persistPlaylistsNow(uid);

    if (res.listId) {
      // We already have a valid cloud listId -> return in 0ms and reconcile cloud metadata smoothly
      scheduleCloudReconcile(`create:${res.listId}`);
      return (
        playlists.value.find((p) => p.listId === res.listId || p.id === optimisticId) || optimistic
      );
    }

    // Rare fallback when /playlist/add omitted listId: fetch once to resolve real listId while guard preserves item
    const list = await fetchPlaylists(true);
    scheduleCloudReconcile(`create:${optimisticId}`);
    return (
      list.find((p) => !p.isFavorite && p.isOwner !== false && p.name === cleanName) || optimistic
    );
  }

  async function updatePlaylist(options: {
    listId: string;
    name: string;
    intro?: string;
    totalVer?: number;
  }): Promise<boolean> {
    const cleanName = options.name.trim();
    if (!options.listId || !cleanName) return false;
    if (isLocalCustomPlaylistId(options.listId)) {
      await hydrateLocalCustomPlaylists();
      const idx = localCustomPlaylists.value.findIndex((r) => r.id === options.listId);
      if (idx < 0) return false;
      localCustomPlaylists.value[idx] = {
        ...localCustomPlaylists.value[idx],
        name: cleanName,
        description: options.intro !== undefined ? options.intro : localCustomPlaylists.value[idx].description,
        updatedAt: Date.now(),
      };
      persistLocalCustomPlaylistsNow();
      playlistMutationSeq.value += 1;
      return true;
    }
    const target = playlists.value.find((p) => p.listId === options.listId || p.id === options.listId);
    const res = await kugouApi.updatePlaylist({
      listId: options.listId,
      name: cleanName,
      intro: options.intro ?? target?.description ?? '',
      totalVer: options.totalVer ?? target?.totalVer ?? 0,
    });
    if (!res.ok) {
      throw new Error(res.message || '更新歌单失败');
    }
    if (target) {
      target.name = cleanName;
      if (options.intro !== undefined) target.description = options.intro;
    }
    for (const g of guards.created) {
      if (g.playlist.listId === options.listId || g.playlist.id === options.listId) {
        g.playlist.name = cleanName;
        if (options.intro !== undefined) g.playlist.description = options.intro;
      }
    }
    playlistMutationSeq.value += 1;
    persistPlaylistsNow();
    scheduleCloudReconcile(`update:${options.listId}`);
    return true;
  }

  async function deletePlaylist(pl: Pick<PlaylistSummary, 'id' | 'listId' | 'globalCollectionId' | 'isLocalCustom'>): Promise<boolean> {
    const targetListId = pl.listId || pl.id;
    if (!targetListId) return false;
    if (pl.isLocalCustom || isLocalCustomPlaylistId(targetListId) || isLocalCustomPlaylistId(pl.id)) {
      await hydrateLocalCustomPlaylists();
      const targetId = isLocalCustomPlaylistId(pl.id) ? pl.id : targetListId;
      localCustomPlaylists.value = localCustomPlaylists.value.filter((r) => r.id !== targetId);
      persistLocalCustomPlaylistsNow();
      playlistMutationSeq.value += 1;
      return true;
    }
    const res = await kugouApi.deletePlaylist(targetListId);
    if (!res.ok) {
      throw new Error(res.message || '删除歌单失败');
    }
    const now = Date.now();
    const deleteGuard: PendingDeletedGuard = {
      id: pl.id,
      listId: pl.listId || targetListId,
      globalCollectionId: pl.globalCollectionId || undefined,
      expiresAt: now + PENDING_GUARD_TTL_MS,
    };
    guards.deleted.push(deleteGuard);
    guards.created = guards.created.filter((g) => !matchesDeletedGuard(g.playlist, deleteGuard));
    for (const key of collectPlaylistMatchKeys(pl)) {
      delete guards.counts[key];
    }

    const cacheKey = getPlaylistCacheKey({
      id: pl.id,
      listId: pl.listId,
      globalCollectionId: pl.globalCollectionId,
    });
    playlists.value = playlists.value.filter(
      (item) => !matchesDeletedGuard(item, deleteGuard),
    );
    playlistMutationSeq.value += 1;
    persistPlaylistsNow();
    void deletePlaylistSnapshot(cacheKey);
    scheduleCloudReconcile(`delete:${targetListId}`);
    return true;
  }

  async function collectPlaylist(options: {
    name: string;
    globalCollectionId: string;
    createUserId?: string;
    createListId?: string;
    source?: number;
    coverUrl?: string;
    trackCount?: number;
    creator?: string;
  }): Promise<boolean> {
    const res = await kugouApi.collectPlaylist(options);
    if (!res.ok) {
      throw new Error(res.message || '收藏歌单失败');
    }
    const now = Date.now();
    const gid = String(options.globalCollectionId || '').trim();
    const createListId = String(options.createListId || '').trim();
    const effectiveSource = res.source ?? options.source ?? (/^collection_2_/i.test(gid) ? 2 : 1);
    // Issue #91 fix: clear any 25s pending-delete guard for this playlist/album before re-collecting!
    guards.deleted = guards.deleted.filter((g) => {
      if (gid && (g.globalCollectionId === gid || g.id === gid)) return false;
      if (createListId && (g.listId === createListId || g.id === createListId)) return false;
      if (res.listId && (g.listId === res.listId || g.id === res.listId)) return false;
      return true;
    });
    const optimistic: PlaylistSummary = {
      id: res.listId || gid || createListId || `col-${now}`,
      listId: res.listId || createListId || undefined,
      globalCollectionId: gid,
      name: String(options.name || '收藏歌单').trim(),
      coverUrl: options.coverUrl || '',
      trackCount: Math.max(0, Number(options.trackCount) || 0),
      creator: options.creator || '',
      isFavorite: false,
      isOwner: false,
      createUserId: options.createUserId || undefined,
      createListId: createListId || undefined,
      collectionSource: effectiveSource,
    };
    guards.created = [
      { playlist: optimistic, expiresAt: now + PENDING_GUARD_TTL_MS },
      ...guards.created.filter((g) => g.expiresAt > now && !matchesCreatedPlaylist(optimistic, g.playlist)),
    ];
    playlists.value = mergeCloudPlaylistsWithPendingGuards(playlists.value, guards, now);
    playlistMutationSeq.value += 1;
    persistPlaylistsNow();
    scheduleCloudReconcile(`collect:${gid || createListId}`);
    return true;
  }

  async function matchLocalSongToKugouCloud(song: Song): Promise<Song | null> {
    const title = String(song.title || '').trim();
    if (!title) return null;
    const rawArtist = String(song.artist || '')
      .replace(/未知歌手|本地音频|本地车机曲库|unknown/gi, '')
      .trim();
    const kw = rawArtist ? `${title} ${rawArtist}` : title;
    try {
      const res = await kugouApi.searchSongs(kw, 1, 8);
      const list = Array.isArray(res?.songs) ? res.songs : [];
      if (!list.length) return null;
      const norm = (v: string) =>
        v
          .toLowerCase()
          .replace(/[（(\[【][^）)\]】]{0,40}[）)\]】]/g, '')
          .replace(/[^0-9a-z\u4e00-\u9fff]+/g, '');
      const targetT = norm(title);
      const targetA = norm(rawArtist.split(/[/、,&，]/)[0] || '');
      for (const cand of list) {
        if (!cand.hash) continue;
        const ct = norm(cand.title || '');
        const ca = norm(cand.artist || '');
        const titleOk = ct === targetT || (targetT.length >= 2 && (ct.includes(targetT) || targetT.includes(ct)));
        if (!titleOk) continue;
        const artistOk = !targetA || ca.includes(targetA) || targetA.includes(ca);
        if (!artistOk) continue;
        if (song.duration > 0 && cand.duration > 0 && Math.abs(song.duration - cand.duration) > 20) continue;
        return cand;
      }
      return null;
    } catch {
      return null;
    }
  }

  async function addSongsToPlaylist(playlist: PlaylistSummary, songs: Song[]): Promise<number> {
    const targetListId = playlist.listId || playlist.id;
    if (!targetListId || !songs.length) return 0;

    if (playlist.isLocalCustom || isLocalCustomPlaylistId(targetListId) || isLocalCustomPlaylistId(playlist.id)) {
      await hydrateLocalCustomPlaylists();
      const targetId = isLocalCustomPlaylistId(playlist.id) ? playlist.id : targetListId;
      const idx = localCustomPlaylists.value.findIndex((r) => r.id === targetId);
      if (idx < 0) return 0;
      const rec = localCustomPlaylists.value[idx];
      const existingKeys = new Set(rec.tracks.map((t) => getLocalPlaylistTrackKey(t)).filter(Boolean));
      const toPrepend: Song[] = [];
      for (const s of songs) {
        if (!s) continue;
        const clean = sanitizeSongForVaultStorage(s);
        const key = getLocalPlaylistTrackKey(clean);
        if (key && existingKeys.has(key)) continue;
        if (key) existingKeys.add(key);
        toPrepend.push(clean);
      }
      if (!toPrepend.length) return 0;
      localCustomPlaylists.value[idx] = {
        ...rec,
        tracks: [...toPrepend, ...rec.tracks],
        updatedAt: Date.now(),
      };
      persistLocalCustomPlaylistsNow();
      playlistMutationSeq.value += 1;
      return toPrepend.length;
    }

    const validSongs: Song[] = [];
    let skippedLocal = 0;
    for (const s of songs) {
      if (s?.hash) {
        validSongs.push(s);
      } else if (s) {
        // Smart cloud catalog matching for local/NAS/external tracks lacking a KuGou cloud hash
        const matched = await matchLocalSongToKugouCloud(s);
        if (matched?.hash) {
          validSongs.push(matched);
        } else {
          skippedLocal += 1;
        }
      }
    }

    if (!validSongs.length) {
      if (skippedLocal > 0) {
        throw new Error('该外部/本地曲目未命中酷狗云库，请将其加入「弥音本地歌单」（支持全源混装并可 WebDAV 同步）');
      }
      return 0;
    }

    // Chunk at 30 songs per call so large batch additions never hit KuGou payload limits
    for (let i = 0; i < validSongs.length; i += 30) {
      const chunk = validSongs.slice(i, i + 30);
      await kugouApi.addTracksToPlaylist(targetListId, chunk);
    }

    const now = Date.now();
    const firstCover = validSongs.find((s) => Boolean(s.coverUrl))?.coverUrl || '';
    const found = playlists.value.find(
      (p) =>
        p.listId === targetListId ||
        p.id === playlist.id ||
        (playlist.globalCollectionId && p.globalCollectionId === playlist.globalCollectionId),
    );
    const baseCount = found ? found.trackCount : playlist.trackCount || 0;
    const nextCount = baseCount + validSongs.length;

    if (found) {
      found.trackCount = nextCount;
      if (playlist.isFavorite && firstCover) {
        found.coverUrl = firstCover;
      } else if (!found.coverUrl && firstCover) {
        found.coverUrl = firstCover;
      }
    }
    // Keep any matching pendingCreated entry aligned too
    for (const g of guards.created) {
      if (g.playlist.listId === targetListId || g.playlist.id === playlist.id) {
        g.playlist.trackCount = Math.max(g.playlist.trackCount, nextCount);
        if (!g.playlist.coverUrl && firstCover) {
          g.playlist.coverUrl = firstCover;
        }
      }
    }

    // 25s minimum-count & cover guard so delayed KuGou cloud cache NEVER rolls trackCount back to 0!
    const guardKeys = collectPlaylistMatchKeys(found || playlist);
    if (!guardKeys.includes(targetListId)) guardKeys.push(targetListId);
    for (const key of guardKeys) {
      const prev = guards.counts[key];
      const prevMin = prev && prev.expiresAt > now ? prev.minCount ?? 0 : 0;
      guards.counts[key] = {
        minCount: Math.max(prevMin, nextCount),
        fallbackCoverUrl: firstCover || found?.coverUrl || prev?.fallbackCoverUrl || '',
        expiresAt: now + PENDING_GUARD_TTL_MS,
      };
    }

    const cacheKey = getPlaylistCacheKey(found || playlist);
    if (firstCover) {
      recordPlaylistCoversFromSongs(cacheKey, validSongs);
    }
    await prependSongsToPlaylistSnapshot(cacheKey, validSongs);
    if (playlist.isFavorite) {
      const nextFav = new Set(player.favoriteHashes);
      for (const s of validSongs) {
        if (s.hash) nextFav.add(s.hash.toLowerCase());
      }
      player.favoriteHashes = nextFav;
      if (firstCover) {
        updateFavoriteCover(firstCover);
      }
    }

    playlistMutationSeq.value += 1;
    persistPlaylistsNow();

    // Delayed cloud reconcile (1800ms) avoids KuGou's immediate stale CDN response
    scheduleCloudReconcile(`tracks:${targetListId}`, {
      cacheKey,
      targetListId,
      playlistId: playlist.id,
    });
    return validSongs.length;
  }

  async function removeSongsFromPlaylist(
    playlist: Pick<PlaylistSummary, 'id' | 'listId' | 'isFavorite' | 'isLocalCustom'> & { globalCollectionId?: string },
    songs: Song[],
  ): Promise<number> {
    const targetListId = playlist.listId || playlist.id;
    if (!targetListId || !songs.length) return 0;

    if (playlist.isLocalCustom || isLocalCustomPlaylistId(targetListId) || isLocalCustomPlaylistId(playlist.id)) {
      await hydrateLocalCustomPlaylists();
      const targetId = isLocalCustomPlaylistId(playlist.id) ? playlist.id : targetListId;
      const idx = localCustomPlaylists.value.findIndex((r) => r.id === targetId);
      if (idx < 0) return 0;
      const rec = localCustomPlaylists.value[idx];
      const dropKeys = new Set(songs.map((s) => getLocalPlaylistTrackKey(s)).filter(Boolean));
      const before = rec.tracks.length;
      const nextTracks = rec.tracks.filter((t) => !dropKeys.has(getLocalPlaylistTrackKey(t)));
      const removed = before - nextTracks.length;
      if (removed > 0) {
        localCustomPlaylists.value[idx] = {
          ...rec,
          tracks: nextTracks,
          updatedAt: Date.now(),
        };
        persistLocalCustomPlaylistsNow();
        playlistMutationSeq.value += 1;
      }
      return removed;
    }

    const found = playlists.value.find(
      (p) =>
        p.listId === targetListId ||
        p.id === playlist.id ||
        (playlist.globalCollectionId && p.globalCollectionId === playlist.globalCollectionId),
    );
    const cacheKey = getPlaylistCacheKey({
      id: playlist.id,
      listId: playlist.listId,
      globalCollectionId: playlist.globalCollectionId || found?.globalCollectionId || '',
    });

    const resolvedFileIds = new Set<number>();
    const missingHashes: string[] = [];
    for (const s of songs) {
      const fid = Number(s.fileId || 0);
      if (Number.isFinite(fid) && fid > 0) {
        resolvedFileIds.add(fid);
        continue;
      }
      const h = String(s.hash || '').trim().toLowerCase();
      if (!h) continue;
      if (playlist.isFavorite) {
        const favFid = player.favoriteFileIds.get(h);
        if (favFid && favFid > 0) {
          resolvedFileIds.add(favFid);
          continue;
        }
      }
      missingHashes.push(h);
    }

    // Fallback resolution when a track row lacks fileId (e.g. opened from snapshot/search cache)
    if (missingHashes.length > 0) {
      const missingSet = new Set(missingHashes);
      const snap = await readPlaylistSnapshot(cacheKey).catch(() => null);
      if (snap?.songs?.length) {
        for (const item of snap.songs) {
          const ih = String(item.hash || '').trim().toLowerCase();
          if (ih && missingSet.has(ih) && item.fileId && item.fileId > 0) {
            resolvedFileIds.add(item.fileId);
            missingSet.delete(ih);
          }
        }
      }
      if (missingSet.size > 0) {
        try {
          const firstPage = await kugouApi.getPlaylistTracksPaged({
            listId: targetListId,
            globalCollectionId: playlist.globalCollectionId || found?.globalCollectionId || '',
            page: 1,
            pagesize: 100,
          });
          for (const item of firstPage.songs) {
            const ih = String(item.hash || '').trim().toLowerCase();
            if (ih && missingSet.has(ih) && item.fileId && item.fileId > 0) {
              resolvedFileIds.add(item.fileId);
              missingSet.delete(ih);
            }
          }
          if (missingSet.size > 0) {
            const all = await kugouApi.fetchAllPlaylistTracks({
              listId: targetListId,
              globalCollectionId: playlist.globalCollectionId || found?.globalCollectionId || '',
            });
            for (const item of all.songs) {
              const ih = String(item.hash || '').trim().toLowerCase();
              if (ih && missingSet.has(ih) && item.fileId && item.fileId > 0) {
                resolvedFileIds.add(item.fileId);
                missingSet.delete(ih);
              }
            }
          }
        } catch {
          // non-fatal; proceed with any resolved fileIds
        }
      }
    }

    const fileIds = Array.from(resolvedFileIds);
    if (!fileIds.length) return 0;

    for (let i = 0; i < fileIds.length; i += 50) {
      const chunk = fileIds.slice(i, i + 50);
      await kugouApi.removeTracksFromPlaylist(targetListId, chunk);
    }

    const now = Date.now();
    const nextCount = Math.max(0, (found?.trackCount ?? 0) - fileIds.length);
    if (found) {
      found.trackCount = nextCount;
    }

    const guardKeys = collectPlaylistMatchKeys({
      id: found?.id || playlist.id,
      listId: found?.listId || playlist.listId,
      globalCollectionId: found?.globalCollectionId || playlist.globalCollectionId || '',
    });
    if (!guardKeys.includes(targetListId)) guardKeys.push(targetListId);
    for (const key of guardKeys) {
      guards.counts[key] = {
        maxCount: nextCount,
        fallbackCoverUrl: found?.coverUrl || '',
        expiresAt: now + PENDING_GUARD_TTL_MS,
      };
    }

    const nextSnap = await removeSongsFromPlaylistSnapshot(cacheKey, songs);
    if (playlist.isFavorite) {
      const nextFav = new Set(player.favoriteHashes);
      for (const s of songs) {
        if (s.hash) nextFav.delete(s.hash.toLowerCase());
      }
      player.favoriteHashes = nextFav;
      if (nextSnap?.songs?.length) {
        const nextCover = pickLatestFavoriteCover(nextSnap.songs);
        if (nextCover) updateFavoriteCover(nextCover);
      }
    }

    playlistMutationSeq.value += 1;
    persistPlaylistsNow();

    scheduleCloudReconcile(`tracks:${targetListId}`, {
      cacheKey,
      targetListId,
      playlistId: playlist.id,
    });
    return fileIds.length;
  }

  return {
    playlists,
    localCustomPlaylists,
    localCustomSummaries,
    localPlaylistSortMode,
    loading,
    lastSyncError,
    playlistMutationSeq,
    favoriteCoverOverride,
    favoritePlaylist,
    createdPlaylists,
    collectedPlaylists,
    editablePlaylists,
    hydrateLocalCustomPlaylists,
    getLocalPlaylistTracks,
    removeTrackFromLocalPlaylistByKey,
    togglePinLocalPlaylist,
    exportLocalPlaylistsForSync,
    mergeIncomingLocalPlaylists,
    reset,
    findById,
    isCollected,
    updateFavoriteCover,
    fetchPlaylists,
    createPlaylist,
    updatePlaylist,
    deletePlaylist,
    collectPlaylist,
    addSongsToPlaylist,
    removeSongsFromPlaylist,
  };
});
