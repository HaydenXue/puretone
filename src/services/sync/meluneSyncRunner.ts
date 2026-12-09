import type { Song } from '@/types/music';
import { echoSystem } from '@/native/echoSystem';
import { isDesktopRuntime } from '@/platform/runtime';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useStatsStore } from '@/stores/stats';
import { useConnectStore } from './meluneConnectService';
import {
  aggregateMergedListeningSec,
  type MeluneSyncEnvelope,
  type SyncedLyricOffsetItem,
} from './webdavSyncService';

const RECENT_KEY = 'player.recent.v1';

/**
 * Builds a complete local sync envelope covering Replay listening archive,
 * recent plays (up to 100), per-song lyric offsets, and audio/appearance/sidebar preferences.
 */
export async function buildLocalSyncEnvelope(): Promise<MeluneSyncEnvelope> {
  const connect = useConnectStore();
  const stats = useStatsStore();
  const player = usePlayerStore();
  const settings = useSettingsStore();

  const devId = await connect.ensureLocalDeviceId();
  const snap = stats.exportSnapshot();
  const dailySeconds: Record<string, number> = {};
  for (const [day, bucket] of Object.entries(snap.daily || {})) {
    dailySeconds[day] = Number(bucket?.seconds || 0);
  }
  const songPlayCounts: Record<string, { title: string; artist: string; coverUrl?: string; count: number }> = {};
  for (const [k, item] of Object.entries(snap.songs || {})) {
    songPlayCounts[k] = {
      title: item.title,
      artist: item.artist,
      coverUrl: item.coverUrl,
      count: item.count,
    };
  }

  const now = Date.now();
  const recentPlays = (player.recentPlays || []).slice(0, 100).map((song, idx) => ({
    song,
    playedAt: now - idx * 1000,
  }));

  const lyricOffsets: Record<string, SyncedLyricOffsetItem> = {};
  for (const [key, offsetMs] of Object.entries(settings.lyricOffsets || {})) {
    if (typeof offsetMs === 'number' && Number.isFinite(offsetMs) && offsetMs !== 0) {
      lyricOffsets[key] = { offsetMs, updatedAt: now };
    }
  }

  const desktopHiddenSidebarItems = Array.isArray((settings as any).desktopHiddenSidebarItems)
    ? [...((settings as any).desktopHiddenSidebarItems as string[])]
    : undefined;

  return {
    schemaVersion: 1,
    updatedAt: now,
    deviceShards: {
      [devId]: {
        deviceId: devId,
        platform: isDesktopRuntime() ? 'windows' : 'android',
        totalListeningSec: stats.totalSeconds,
        dailySeconds,
        songPlayCounts,
        updatedAt: now,
      },
    },
    recentPlays,
    lyricOffsets,
    preferences: {
      updatedAt: now,
      eqPreset: settings.eqPreset,
      eqBands: [...settings.eqBands],
      transitionMode: settings.transitionMode,
      transitionDurationMs: settings.transitionDurationMs,
      quality: settings.quality,
      liquidGlassPreset: settings.liquidGlassPreset,
      volumeLeveling: settings.volumeLeveling,
      appearance: settings.appearance,
      accentMode: settings.accentMode,
      desktopHiddenSidebarItems,
    },
  };
}

/**
 * Applies a merged bidirectional sync envelope cleanly back into local Replay stats,
 * recent plays, lyric offsets, and compatible audio/appearance preferences.
 */
export async function applyMergedSyncEnvelope(merged: MeluneSyncEnvelope): Promise<void> {
  const stats = useStatsStore();
  const player = usePlayerStore();
  const settings = useSettingsStore();

  // 1. Merge Replay listening archive (lossless accumulation across device shards)
  const agg = aggregateMergedListeningSec(merged);
  const currentSnap = stats.exportSnapshot();
  const nextDaily = { ...(currentSnap.daily || {}) };
  for (const [day, sec] of Object.entries(agg.dailyTotals)) {
    const prev = nextDaily[day] || { seconds: 0, plays: 0 };
    nextDaily[day] = {
      seconds: Math.max(prev.seconds, sec),
      plays: prev.plays,
    };
  }
  const nextSongs = { ...(currentSnap.songs || {}) };
  for (const shard of Object.values(merged.deviceShards || {})) {
    for (const [k, item] of Object.entries(shard.songPlayCounts || {})) {
      const prev = nextSongs[k];
      if (!prev || item.count > prev.count) {
        nextSongs[k] = {
          key: k,
          title: item.title,
          artist: item.artist,
          coverUrl: item.coverUrl || prev?.coverUrl || '',
          count: Math.max(prev?.count || 0, item.count),
          lastPlayedAt: prev?.lastPlayedAt || shard.updatedAt || Date.now(),
        };
      }
    }
  }
  await stats.importSnapshot({
    ...currentSnap,
    totalSeconds: Math.max(currentSnap.totalSeconds, agg.totalSeconds),
    daily: nextDaily,
    songs: nextSongs,
  });

  // 2. Merge recent plays (top 100 deduplicated)
  if (Array.isArray(merged.recentPlays) && merged.recentPlays.length > 0) {
    const seen = new Set<string>();
    const combined: Song[] = [];
    for (const item of merged.recentPlays) {
      if (!item?.song) continue;
      const key = String(item.song.hash || item.song.id || '').trim().toLowerCase();
      if (!key || seen.has(key)) continue;
      seen.add(key);
      combined.push(item.song);
    }
    for (const localSong of player.recentPlays || []) {
      const key = String(localSong.hash || localSong.id || '').trim().toLowerCase();
      if (!key || seen.has(key)) continue;
      seen.add(key);
      combined.push(localSong);
    }
    const capped = combined.slice(0, 120);
    player.recentPlays = capped;
    await echoSystem.kvSetJson(RECENT_KEY, capped);
  }

  // 3. Merge per-song lyric offsets
  if (merged.lyricOffsets && typeof merged.lyricOffsets === 'object') {
    const nextOffsets: Record<string, number> = { ...(settings.lyricOffsets || {}) };
    let changed = false;
    for (const [key, entry] of Object.entries(merged.lyricOffsets)) {
      if (entry && typeof entry.offsetMs === 'number' && Number.isFinite(entry.offsetMs)) {
        if (nextOffsets[key] !== entry.offsetMs) {
          nextOffsets[key] = entry.offsetMs;
          changed = true;
        }
      }
    }
    if (changed) {
      settings.lyricOffsets = nextOffsets;
    }
  }

  // 4. Sync compatible preferences when remote side is newer
  const prefs = merged.preferences;
  if (prefs) {
    if (prefs.quality === '128' || prefs.quality === '320' || prefs.quality === 'flac' || prefs.quality === 'high') {
      settings.quality = prefs.quality;
    }
    if (typeof prefs.volumeLeveling === 'boolean') {
      settings.volumeLeveling = prefs.volumeLeveling;
    }
    if (Array.isArray(prefs.desktopHiddenSidebarItems) && typeof (settings as any).setDesktopHiddenSidebarItems === 'function') {
      (settings as any).setDesktopHiddenSidebarItems(prefs.desktopHiddenSidebarItems);
    }
  }
}

export async function executeFullWebDavSync(): Promise<{ ok: boolean; message: string }> {
  const connect = useConnectStore();
  const envelope = await buildLocalSyncEnvelope();
  const res = await connect.runWebDavSync(envelope);
  if (res.ok && res.merged) {
    await applyMergedSyncEnvelope(res.merged);
  }
  return { ok: res.ok, message: res.message };
}

export async function executeLanStatsSync(): Promise<{ ok: boolean; message: string }> {
  const connect = useConnectStore();
  const stats = useStatsStore();
  const player = usePlayerStore();
  const deviceId = await connect.ensureLocalDeviceId();
  const snap = stats.exportSnapshot();
  return connect.syncStatsOverLan({
    deviceId,
    totalSeconds: stats.totalSeconds,
    daily: snap.daily || {},
    recentPlays: (player.recentPlays || []).slice(0, 40),
  });
}

export async function mergeIncomingLanStatsPayload(payload: Record<string, any>): Promise<void> {
  const stats = useStatsStore();
  const player = usePlayerStore();
  if (!payload || typeof payload !== 'object') return;

  const snap = stats.exportSnapshot();
  const remoteDaily = payload.daily && typeof payload.daily === 'object' ? payload.daily : {};
  const nextDaily = { ...(snap.daily || {}) };
  let addedSec = 0;
  for (const [day, rawBucket] of Object.entries(remoteDaily)) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || !rawBucket || typeof rawBucket !== 'object') continue;
    const prev = nextDaily[day] || { seconds: 0, plays: 0 };
    const rSec = Math.max(0, Number((rawBucket as any).seconds) || 0);
    const rPlays = Math.max(0, Number((rawBucket as any).plays) || 0);
    if (rSec > prev.seconds) addedSec += rSec - prev.seconds;
    nextDaily[day] = {
      seconds: Math.max(prev.seconds, rSec),
      plays: Math.max(prev.plays, rPlays),
    };
  }
  const remoteTotal = Math.max(0, Number(payload.totalSeconds) || 0);
  await stats.importSnapshot({
    ...snap,
    totalSeconds: Math.max(snap.totalSeconds + addedSec, remoteTotal),
    daily: nextDaily,
  });

  if (Array.isArray(payload.recentPlays) && payload.recentPlays.length > 0) {
    const seen = new Set<string>();
    const mergedList: Song[] = [];
    for (const s of [...(payload.recentPlays as Song[]), ...(player.recentPlays || [])]) {
      if (!s) continue;
      const key = String(s.hash || s.id || '').trim().toLowerCase();
      if (!key || seen.has(key)) continue;
      seen.add(key);
      mergedList.push(s);
    }
    const capped = mergedList.slice(0, 120);
    player.recentPlays = capped;
    await echoSystem.kvSetJson(RECENT_KEY, capped);
  }
}
