import { defineStore } from 'pinia';
import { computed, ref, watch } from 'vue';
import type { AudioQuality, CoverPalette, ParsedLyrics, PlayMode, SleepTimerMode, Song, SongClimaxRange, UnblockCandidate } from '@/types/music';
import {
  echoPlayer,
  type AudioStreamSpecEvent,
  type ExclusiveAudioStatus,
  type LoudnessStatsEvent,
  type NativeCatalogTrackPayload,
  type UpcomingNativeTrack,
} from '@/native/echoPlayer';
import { echoSystem } from '@/native/echoSystem';
import {
  dlnaCast,
  guessCastMimeType,
  hasCastBlockingHeaders,
  type DlnaCastDevice,
  type DlnaCastState,
} from '@/native/dlnaCast';
import {
  cleanSongTitleAndArtist,
  getActiveKugouSessionSnapshot,
  kugouApi,
  type PersonalFmMode,
  type PersonalFmPoolId,
} from '@/services/kugou/kugouEngine';
import {
  clearCachedResolvedStream,
  buildAudioCacheKey,
  extractAvailableQualities,
  extractQualityHashesFromPrivilege,
  formatQualityShortName,
  isDirectAudioUri,
  isLanNasAudioUri,
  isLocalAudioUri,
  qualitiesUpTo,
  resolvePlayableStream,
} from '@/services/playback/urlResolver';
import {
  getSongEffectLabel,
  sanitizeSongEffectId,
  type SongEffectId,
} from '@/constants/songEffects';
import { decidePlaybackRecovery, MAX_STREAM_RECOVERY_ATTEMPTS } from '@/services/playback/playbackRecovery';
import { fetchLyricsForSong, type FetchLyricsOptions } from '@/services/playback/krcParser';
import { fetchLyricsWithSourceOverride, type LyricSourceId } from '@/services/playback/multiLyricSources';
import { DEFAULT_APPLE_PALETTE, extractPaletteFromCoverUrl, resolveAccentForeground } from '@/services/playback/coverPalette';
import { getTrackKey } from '@/services/playback/trackUtils';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import {
  prependSongsToPlaylistSnapshot,
  readPlaylistSnapshot,
  removeSongsFromPlaylistSnapshot,
  resolveFavoriteQuickPlaySongs,
  stampPlaylistSnapshotVersion,
} from '@/services/playback/playlistSnapshotCache';
import { resolveNetworkAwareQuality, useSettingsStore } from './settings';
import { useStatsStore } from './stats';
import { useUiStore } from './ui';
import { useNetworkStore } from './network';
import { useAccountsStore } from './accounts';

const RECENT_KEY = 'player.recent.v1';
const QUEUE_KEY = 'player.queue.v1';
const FM_CONFIG_KEY = 'player.fm.config.v1';
const LOCAL_FAVORITES_KEY = 'local.favorites.v1';

export function isLocalTrackSong(song?: Partial<Song> | null): boolean {
  if (!song) return false;
  if (isLocalAudioUri(song.resolvedUrl)) return true;
  if (song.localFilePath) return true;
  const rawHash = String(song.hash || '').trim().toLowerCase();
  const rawId = String(song.id || '').trim().toLowerCase();
  if (rawHash.startsWith('local_') || rawHash.startsWith('local:') || rawId.startsWith('local_') || rawId.startsWith('local:')) {
    return true;
  }
  return false;
}

export function isExternalPluginSong(song?: Partial<Song> | null): boolean {
  if (!song) return false;
  if (isLocalTrackSong(song)) return false;
  const rawHash = String(song.hash || '').trim();
  if (rawHash) return false;
  if (String(song.sourcePluginId || '').trim()) return true;
  const rawId = String(song.id || '').trim().toLowerCase();
  return rawId.startsWith('msrv:') || rawId.startsWith('ext:') || rawId.startsWith('external:') || Boolean(song.resolvedUrl);
}

export function usesLocalFavoriteVault(song?: Partial<Song> | null): boolean {
  if (!song) return false;
  if (isLocalTrackSong(song) || isExternalPluginSong(song)) return true;
  return !String(song.hash || '').trim() && Boolean(String(song.id || '').trim());
}

export function getExternalSourceLabel(song?: Partial<Song> | null): string {
  if (!song) return '';
  if (isLocalTrackSong(song)) return '本地';
  const pid = String(song.sourcePluginId || '').trim().toLowerCase();
  const rawId = String(song.id || '').trim().toLowerCase();
  if (pid === 'melune-media-server' || rawId.startsWith('msrv:')) return '私有曲库';
  const rawTag = String(song.sourceTag || '').trim();
  if (rawTag) {
    const head = rawTag.split(/[·|｜/]/)[0]?.trim() || rawTag;
    return head.slice(0, 12);
  }
  return pid ? '扩展源' : '';
}

/**
 * Strips volatile expiring HTTP stream URLs / auth headers from external plugin tracks
 * before saving to favorites or local custom playlists so future replays always resolve fresh streams.
 */
export function sanitizeSongForVaultStorage(song: Song): Song {
  const isLocal = isLocalTrackSong(song);
  if (isLocal) {
    return {
      ...song,
      addedAt: song.addedAt || Date.now(),
    };
  }
  const sourceLabel = getExternalSourceLabel(song);
  const cleaned: Song = {
    ...song,
    sourceTag: song.sourceTag || sourceLabel || undefined,
    addedAt: song.addedAt || Date.now(),
  };
  if (cleaned.resolvedUrl && /^https?:\/\//i.test(cleaned.resolvedUrl)) {
    delete cleaned.resolvedUrl;
    delete cleaned.resolvedHeaders;
  }
  return cleaned;
}

export function getLocalFavoriteKey(song?: Partial<Song> | null): string {
  if (!song) return '';
  const uri = String(song.resolvedUrl || '').trim();
  if (uri && isLocalAudioUri(uri)) return `uri:${uri}`;
  const path = String(song.localFilePath || '').trim();
  if (path) return `path:${path.toLowerCase()}`;
  const h = String(song.hash || '').trim().toLowerCase();
  if (h) return `hash:${h}`;
  const id = String(song.id || '').trim().toLowerCase();
  if (id) return `id:${id}`;
  return `meta:${String(song.artist || '').trim().toLowerCase()}::${String(song.title || '').trim().toLowerCase()}`;
}

export interface FmStationSelection {
  fmid: string;
  fmtype: number;
  name: string;
  coverUrl?: string;
}

export interface LastFmSongSummary {
  title: string;
  artist: string;
  coverUrl: string;
}

interface PersistedFmConfig {
  mode: PersonalFmMode;
  poolId: PersonalFmPoolId;
  station: FmStationSelection | null;
  lastSong?: LastFmSongSummary | null;
}

export interface PersistedQueue {
  queue: Song[];
  currentIndex: number;
  playMode: PlayMode;
  currentTimeMs?: number;
  savedAt?: number;
}

export function selectPreferredQueueSnapshot(
  primary: PersistedQueue | null | undefined,
  backup: PersistedQueue | null | undefined,
): PersistedQueue {
  const validA = primary && Array.isArray(primary.queue) && primary.queue.length > 0 ? primary : null;
  const validB = backup && Array.isArray(backup.queue) && backup.queue.length > 0 ? backup : null;
  if (validA && validB) {
    return (validB.savedAt || 0) > (validA.savedAt || 0) ? validB : validA;
  }
  return validA || validB || { queue: [], currentIndex: -1, playMode: 'sequence' };
}

export function deduplicateFmIncomingTracks(
  existingQueue: readonly Song[],
  incoming: readonly Song[],
): Song[] {
  const seen = new Set<string>();
  const tailWindow = existingQueue.slice(-120);
  for (const s of tailWindow) {
    if (s.hash) seen.add(`h:${s.hash.toLowerCase()}`);
    if (s.id) seen.add(`id:${s.id.toLowerCase()}`);
    if (s.title) seen.add(`t:${s.title.trim().toLowerCase()}|${(s.artist || '').trim().toLowerCase()}`);
  }
  const out: Song[] = [];
  for (const s of incoming) {
    if (!s || !s.title) continue;
    const kh = s.hash ? `h:${s.hash.toLowerCase()}` : '';
    const ki = s.id ? `id:${s.id.toLowerCase()}` : '';
    const kt = `t:${s.title.trim().toLowerCase()}|${(s.artist || '').trim().toLowerCase()}`;
    if ((kh && seen.has(kh)) || (ki && seen.has(ki)) || seen.has(kt)) continue;
    if (kh) seen.add(kh);
    if (ki) seen.add(ki);
    seen.add(kt);
    out.push(s);
  }
  return out;
}

export function buildPersistedQueueSnapshot(
  fullQueue: readonly Song[],
  currentIdx: number,
  mode: PlayMode,
  positionMs = 0,
  trackDurationMs = 0,
  maxItems = 300,
): PersistedQueue {
  const safeDuration = Math.max(0, Math.round(trackDurationMs || 0));
  const rawPos = Math.max(0, Math.round(positionMs || 0));
  // Don't save < 2s or final 3s of a finished track so restarting at EOF cleanly starts from 0:00
  const savedTimeMs =
    rawPos >= 2000 && (safeDuration <= 0 || rawPos < safeDuration - 3000) ? rawPos : 0;
  const savedAt = Date.now();

  const total = fullQueue.length;
  if (total <= maxItems) {
    return {
      queue: [...fullQueue],
      currentIndex: currentIdx >= 0 && currentIdx < total ? currentIdx : total > 0 ? 0 : -1,
      playMode: mode,
      currentTimeMs: savedTimeMs,
      savedAt,
    };
  }
  const safeCur = Math.max(0, Math.min(total - 1, currentIdx));
  const lead = Math.min(100, Math.floor(maxItems / 3));
  const maxStart = Math.max(0, total - maxItems);
  const start = Math.max(0, Math.min(maxStart, safeCur - lead));
  const sliced = fullQueue.slice(start, start + maxItems);
  return {
    queue: sliced,
    currentIndex: Math.max(0, Math.min(sliced.length - 1, safeCur - start)),
    playMode: mode,
    currentTimeMs: savedTimeMs,
    savedAt,
  };
}

export function reorderQueueWithCurrentIndex<T>(
  items: readonly T[],
  currentIdx: number,
  fromIndex: number,
  toIndex: number,
): { queue: T[]; currentIndex: number } {
  const nextQueue = [...items];
  if (
    fromIndex < 0 ||
    fromIndex >= nextQueue.length ||
    toIndex < 0 ||
    toIndex >= nextQueue.length ||
    fromIndex === toIndex
  ) {
    return { queue: nextQueue, currentIndex: currentIdx };
  }
  const [moved] = nextQueue.splice(fromIndex, 1);
  nextQueue.splice(toIndex, 0, moved);
  let nextCurrent = currentIdx;
  if (currentIdx === fromIndex) {
    nextCurrent = toIndex;
  } else if (fromIndex < currentIdx && toIndex >= currentIdx) {
    nextCurrent = currentIdx - 1;
  } else if (fromIndex > currentIdx && toIndex <= currentIdx) {
    nextCurrent = currentIdx + 1;
  }
  return { queue: nextQueue, currentIndex: nextCurrent };
}

export function buildCenteredNativeCatalogWindow<T>(
  items: readonly T[],
  currentIdx: number,
  maxSize = 1200,
): { tracks: T[]; mappedIndex: number; startOffset: number } {
  const cap = Math.max(1, Math.floor(maxSize));
  if (items.length <= cap) {
    const safeIdx = currentIdx >= 0 && currentIdx < items.length ? currentIdx : items.length > 0 ? 0 : -1;
    return { tracks: [...items], mappedIndex: safeIdx, startOffset: 0 };
  }
  const clampedCur = currentIdx >= 0 && currentIdx < items.length ? currentIdx : 0;
  const backSpan = Math.floor(cap * 0.25);
  const maxStart = Math.max(0, items.length - cap);
  const startOffset = Math.max(0, Math.min(maxStart, clampedCur - backSpan));
  const tracks = items.slice(startOffset, startOffset + cap);
  return {
    tracks,
    mappedIndex: clampedCur - startOffset,
    startOffset,
  };
}

export const usePlayerStore = defineStore('player', () => {
  const queue = ref<Song[]>([]);
  const currentIndex = ref<number>(-1);
  const playMode = ref<PlayMode>('sequence');
  const fmMode = ref<PersonalFmMode>('normal');
  const fmPoolId = ref<PersonalFmPoolId>(0);
  const fmStation = ref<FmStationSelection | null>(null);
  const lastFmSong = ref<LastFmSongSummary | null>(null);
  const activeFmMode = ref<PersonalFmMode | ''>('');
  const activeFmPoolId = ref<PersonalFmPoolId | -1>(-1);
  const activeFmStationId = ref<string>('');
  const isPlaying = ref(false);
  const isBuffering = ref(false);
  const isResolving = ref(false);
  const isResolvingSlow = ref(false);
  const isBufferingSlow = ref(false);
  const playbackStalledReason = ref<'offline' | 'timeout' | 'error' | ''>('');
  const currentTimeMs = ref(0);
  const durationMs = ref(0);
  const audioEnergy = ref(0);
  const audioSpectrum = ref<number[]>(Array.from({ length: 16 }, () => 0));
  const playbackSpeed = ref<number>(1);
  const sourceTag = ref('');
  // Active DLNA renderer target (Phase 1: direct-link online tracks only; DSP/gapless are bypassed).
  const castTarget = ref<DlnaCastDevice | null>(null);
  const castPhase = ref<DlnaCastState['phase']>('idle');
  const castVolume = ref<number>(-1);
  const isCasting = computed(() => Boolean(castTarget.value));
  const availableQualities = ref<AudioQuality[]>([]);
  const activeStreamQuality = ref<AudioQuality | null>(null);
  const qualityCapReason = ref('');
  const activeSongEffectId = ref<SongEffectId>('off');
  const activeSongEffectLabel = ref<string>('');
  const songEffectSwitching = ref<boolean>(false);
  const songEffectSlow = ref<boolean>(false);
  const songEffectFallbackForCurrent = ref<boolean>(false);
  const palette = ref<CoverPalette>(DEFAULT_APPLE_PALETTE);

  const lyrics = ref<ParsedLyrics>({
    lines: [],
    hasWordTiming: false,
    hasTranslation: false,
    source: 'none',
  });
  const lyricsLoading = ref(false);
  const activeLyricSource = ref<LyricSourceId>('auto');

  const recentPlays = ref<Song[]>([]);
  const localFavorites = ref<Song[]>([]);
  const localFavoriteKeys = computed<Set<string>>(() => {
    const out = new Set<string>();
    for (const s of localFavorites.value) {
      const k = getLocalFavoriteKey(s);
      if (k) out.add(k);
    }
    return out;
  });
  const favoriteHashes = ref<Set<string>>(new Set());
  const favoriteFileIds = ref<Map<string, number>>(new Map());
  const favoriteListId = ref<string>('');
  const favoriteGlobalId = ref<string>('');

  // Sleep timer & bedtime comfort state (wall-clock deadline + native Android service backup — zero drift in Doze/background)
  const sleepTimerMode = ref<SleepTimerMode>('off');
  const sleepRemainingSec = ref<number>(0);
  const sleepGuardActive = ref(false);
  let sleepDeadlineAtMs = 0;
  let sleepInterval: ReturnType<typeof setInterval> | null = null;
  let sleepVisibilityBound = false;

  // Real-time ITU-R BS.1770 loudness telemetry streamed from PureToneDspAudioProcessor / Rust DSP
  const loudnessTelemetry = ref<LoudnessStatsEvent>({
    measuredLufs: -11,
    targetLufs: -11,
    appliedGainDb: 0,
    integratedLufs: -70,
    levelingEnabled: false,
  });

  // Honest real-time Symphonia decoded audio stream specification (codec, sampleRate, bitDepth, bitrateKbps)
  const activeAudioSpec = ref<AudioStreamSpecEvent | null>(null);
  // Real-time hardware exclusive / USB DAC Bit-Perfect telemetry (Windows WASAPI / macOS CoreAudio / Android 14+)
  const exclusiveAudioStatus = ref<ExclusiveAudioStatus>({
    requested: false,
    active: false,
    mode: 'shared',
    deviceName: '',
    sampleRate: 48000,
    bitDepth: 16,
    isUsbDevice: false,
    dspBypassed: false,
    fallbackReason: null,
  });

  // High-frequency monotonic sub-millisecond interpolation anchor for 120Hz KRC karaoke
  const lastSampleTimeMs = ref(0);
  const lastSampleAt = ref(0);
  const monotonicNow = () => (typeof performance !== 'undefined' ? performance.now() : Date.now());

  let trackSeq = 0;
  let fmSwitchSeq = 0;
  let songEffectOpSeq = 0;
  let songEffectSlowTimer: ReturnType<typeof setTimeout> | null = null;
  let resolvingSlowTimer: ReturnType<typeof setTimeout> | null = null;
  let bufferingSlowTimer: ReturnType<typeof setTimeout> | null = null;
  let listenersBound = false;

  function clearSongEffectTimers() {
    if (songEffectSlowTimer !== null) {
      clearTimeout(songEffectSlowTimer);
      songEffectSlowTimer = null;
    }
  }

  function clearResolvingSlowTimer() {
    if (resolvingSlowTimer !== null) {
      clearTimeout(resolvingSlowTimer);
      resolvingSlowTimer = null;
    }
    isResolvingSlow.value = false;
  }

  function armResolvingSlowTimer(expectedSeq: number) {
    clearResolvingSlowTimer();
    resolvingSlowTimer = setTimeout(() => {
      resolvingSlowTimer = null;
      if (expectedSeq === trackSeq && isResolving.value) {
        isResolvingSlow.value = true;
      }
    }, 2500);
  }

  function clearBufferingSlowTimer() {
    if (bufferingSlowTimer !== null) {
      clearTimeout(bufferingSlowTimer);
      bufferingSlowTimer = null;
    }
    isBufferingSlow.value = false;
  }

  function armBufferingSlowTimer(expectedSeq: number) {
    clearBufferingSlowTimer();
    bufferingSlowTimer = setTimeout(() => {
      bufferingSlowTimer = null;
      if (expectedSeq === trackSeq && isBuffering.value && !isResolving.value) {
        isBufferingSlow.value = true;
      }
    }, 2500);
  }
  let notifPromptedThisSession = false;
  let prefetchTimer: ReturnType<typeof setTimeout> | null = null;
  let shuffleNextIndexCache = -1;
  const shuffleNextIndexRef = ref(-1);
  // Dedicated FIFO "Play Next" pin stack so adding/pinning next track works cleanly in Shuffle mode (Issue #28)
  const pinnedNextKeys = ref<string[]>([]);
  function getSongPinKey(song: Pick<Song, 'id' | 'hash'>): string {
    return `${String(song.id || '')}::${String(song.hash || '')}`;
  }
  function resolvePinnedNextIndices(): number[] {
    if (!pinnedNextKeys.value.length || !queue.value.length) return [];
    const out: number[] = [];
    const seen = new Set<number>([currentIndex.value]);
    for (const key of pinnedNextKeys.value) {
      const idx = queue.value.findIndex((s) => getSongPinKey(s) === key);
      if (idx >= 0 && !seen.has(idx)) {
        seen.add(idx);
        out.push(idx);
      }
    }
    return out;
  }
  function consumePinnedKeyAt(index: number) {
    const song = queue.value[index];
    if (!song || !pinnedNextKeys.value.length) return;
    const key = getSongPinKey(song);
    if (pinnedNextKeys.value.includes(key)) {
      pinnedNextKeys.value = pinnedNextKeys.value.filter((k) => k !== key);
    }
  }
  function setShuffleNextIndex(idx: number) {
    shuffleNextIndexCache = idx;
    shuffleNextIndexRef.value = idx;
  }
  let lastLiveLyricSent = '';
  let lastDesktopLyricKey = '';
  let lastStatSampleAt = 0;
  let pendingOfficialDurationSec = 0;
  let activeTrackCacheKey = '';
  let activeTrackIsUnblocked = false;
  let activeSongEffectUrl = '';
  let lastOriginalSourceTag = '';
  let lastNonVipTrialNoticeAt = 0;
  const upcomingTrackMeta = new Map<
    number,
    {
      sourceTag: string;
      quality: AudioQuality;
      availableQualities?: AudioQuality[];
      qualityCapReason?: string;
      effectId: SongEffectId;
      effectLabel: string;
      effectUrl: string;
      effectFallback: boolean;
    }
  >();
  let recoveryAttemptsForCurrentTrack = 0;
  let recoveryInFlight = false;
  let needsRecoveryResumeOnPlay = false;
  let pendingSeekTargetMs = -1;
  let pendingSeekGuardUntil = 0;
  let playPauseClockGuardUntil = 0;
  let lastHandledEndedSeq = -1;
  let autoSkipStreak = 0;
  const MAX_AUTO_SKIP_STREAK = 5;
  const MAX_EXTERNAL_AUTO_SKIP_STREAK = 3;
  let external403Streak = 0;
  const MAX_EXTERNAL_403_SKIP_STREAK = 2;
  let currentTrackWasAutoAdvanced = false;
  let reconcileInFlight = false;
  let nativeCatalogSyncTimer: ReturnType<typeof setTimeout> | null = null;
  let nativeCatalogOffset = 0;

  function toNativeCatalogIndex(fullIdx: number): number {
    if (fullIdx < 0) return -1;
    const rel = fullIdx - nativeCatalogOffset;
    return rel >= 0 ? rel : fullIdx;
  }

  function fromNativeCatalogIndex(nativeIdx: number): number {
    if (nativeIdx < 0) return -1;
    const full = nativeIdx + nativeCatalogOffset;
    return full >= 0 && full < queue.value.length ? full : -1;
  }

  const settingsStore = useSettingsStore();
  const networkStore = useNetworkStore();
  const statsStore = useStatsStore();

  function getEffectivePreferredQuality(): AudioQuality {
    return resolveNetworkAwareQuality(
      settingsStore.quality,
      settingsStore.cellularQuality,
      networkStore.isCellular,
    );
  }
  const accountsStore = useAccountsStore();

  const currentSong = computed<Song | null>(() => {
    if (currentIndex.value < 0 || currentIndex.value >= queue.value.length) return null;
    return queue.value[currentIndex.value] || null;
  });

  /** Exact next track that `next()` will advance to (honors Shuffle cache, Repeat-One, and Sequence). */
  const upcomingNextSong = computed<Song | null>(() => {
    const len = queue.value.length;
    if (len <= 1 || currentIndex.value < 0) return null;
    if (playMode.value === 'repeat-one') {
      return queue.value[currentIndex.value] || null;
    }
    if (playMode.value === 'shuffle') {
      const cached = shuffleNextIndexRef.value;
      if (cached >= 0 && cached < len && cached !== currentIndex.value) {
        return queue.value[cached] || null;
      }
      // Deterministically pre-pick and cache the next shuffle track so swipe preview matches `next()` 100%!
      const nextIdx = pickUpcomingIndex();
      return nextIdx >= 0 ? queue.value[nextIdx] || null : null;
    }
    return queue.value[(currentIndex.value + 1) % len] || null;
  });

  const fmSummaryLabel = computed(() => {
    if (fmMode.value === 'radio') {
      return fmStation.value?.name || '风格电台';
    }
    const modeName =
      fmMode.value === 'small' ? '小众 Radio' : fmMode.value === 'peak' ? '速览 Radio' : '红心 Radio';
    const poolName = fmPoolId.value === 1 ? '风格' : fmPoolId.value === 2 ? '探索' : '口味';
    return `${modeName} · ${poolName}`;
  });

  let lastCastErrorToastAt = 0;
  let lastCastErrorToastMessage = '';
  let castTrackSwitched = false;
  let suppressCastResumeOnExit = false;
  let castSwitchInFlight = false;
  let castAdvanceChain: Promise<unknown> = Promise.resolve();
  let castSwitchSucceededAt = 0;
  let castRestartedEndedSeq = -1;

  function showCastErrorOnce(message: string, duration = 3600) {
    const clean = String(message || '').trim();
    if (!clean) return;
    const now = Date.now();
    if (clean === lastCastErrorToastMessage && now - lastCastErrorToastAt < 1500) return;
    lastCastErrorToastMessage = clean;
    lastCastErrorToastAt = now;
    useUiStore().showToast(clean, duration);
  }

  function applyDlnaCastState(state: DlnaCastState | null | undefined) {
    if (!state) return;
    if (state.casting && state.device) {
      if (!castTarget.value) {
        castTrackSwitched = false;
        suppressCastResumeOnExit = false;
        castSwitchSucceededAt = 0;
        castRestartedEndedSeq = -1;
      }
      castTarget.value = state.device;
      castPhase.value = state.phase;
      if (typeof state.volume === 'number' && state.volume >= 0) {
        castVolume.value = state.volume;
      }
      if (state.phase === 'playing') {
        isPlaying.value = true;
        isBuffering.value = false;
        playbackStalledReason.value = '';
      } else if (state.phase === 'buffering') {
        isPlaying.value = false;
        isBuffering.value = true;
      } else {
        isPlaying.value = false;
        isBuffering.value = false;
        if (state.phase === 'connecting') playbackStalledReason.value = '';
      }
      if (state.durationMs > 0) durationMs.value = state.durationMs;
      return;
    }
    const hadTarget = Boolean(castTarget.value);
    const switchedTrack = castTrackSwitched;
    const resumeAfterExit =
      hadTarget &&
      !suppressCastResumeOnExit &&
      (isPlaying.value || castPhase.value === 'playing' || castPhase.value === 'buffering');
    const castPosMs = Math.max(0, currentTimeMs.value);
    castTarget.value = null;
    castTrackSwitched = false;
    suppressCastResumeOnExit = false;
    castSwitchSucceededAt = 0;
    castRestartedEndedSeq = -1;
    castPhase.value = state.phase || 'idle';
    castVolume.value = -1;
    if (state.phase === 'error' && state.errorMessage) {
      isPlaying.value = false;
      isBuffering.value = false;
      playbackStalledReason.value = '';
      showCastErrorOnce(state.errorMessage);
    } else if (hadTarget) {
      isBuffering.value = false;
      if (state.phase === 'idle') {
        castPhase.value = 'idle';
      }
    }
    if (!hadTarget || !currentSong.value) return;
    if (switchedTrack) {
      // The local deck still holds the pre-cast track; reload the current cast song
      // and continue from the cast position (or stay paused if the cast was paused).
      void loadAndPlayCurrent(resumeAfterExit, undefined, {
        startPositionMs: Math.round(castPosMs),
      });
      return;
    }
    // Same track: native keeps the local deck and resumes it at this position.
    currentTimeMs.value = castPosMs;
    lastSampleTimeMs.value = castPosMs;
    lastSampleAt.value = monotonicNow();
  }

  function blockWhileCasting(): boolean {
    if (!castTarget.value) return false;
    useUiStore().showToast('正在投放中，请先断开投放再切换歌曲', 2800);
    return true;
  }

  async function startCasting(device: DlnaCastDevice): Promise<boolean> {
    const ui = useUiStore();
    const song = currentSong.value;
    if (!song) {
      ui.showToast('当前没有可投放的歌曲', 2400);
      return false;
    }
    if (castTarget.value) {
      ui.showToast('正在投放中，请先断开当前设备', 2600);
      return false;
    }
    const supported = await dlnaCast.isSupported().catch(() => false);
    if (!supported) {
      ui.showToast('当前版本暂不支持 DLNA 投放（需 Android 7.0+）', 3000);
      return false;
    }
    try {
      echoSystem.haptic('light');
      clearCachedResolvedStream(song);
      const resolved = await resolvePlayableStream(song, getEffectivePreferredQuality(), {
        enableUnblock: pluginRuntime.hasAudioResolvers(),
        bypassCache: true,
        sourcePriority: settingsStore.audioSourcePriority,
      });
      if (!/^https?:\/\//i.test(resolved.url) || /melune\.local\.cache/i.test(resolved.url)) {
        ui.showToast('本地音乐与离线缓存暂不支持投放，请选择在线歌曲', 3200);
        return false;
      }
      if (hasCastBlockingHeaders(resolved.headers)) {
        ui.showToast('该音源需要特殊请求头，首期暂不支持直接投放', 3200);
        return false;
      }
      const isTrial = resolved.sourceTag === '试听片段' || /试听/i.test(resolved.sourceTag || '');
      const mimeType = guessCastMimeType(resolved.url, resolved.quality);
      if (!mimeType) {
        ui.showToast('该音频格式暂不支持投放（首期支持 MP3 / AAC / M4A / FLAC）', 3400);
        return false;
      }
      if (isTrial) {
        ui.showToast('当前为试听片段，音箱最多播放约 60 秒', 3200);
      }
      const res = await dlnaCast.cast({
        device,
        url: resolved.url,
        title: song.title,
        artist: song.artist || '',
        album: song.album || '',
        coverUrl: song.coverUrl || '',
        durationMs: Math.round((song.duration || 0) * 1000),
        mimeType,
        headers: resolved.headers || {},
        isTrial,
        trackSeq: trackSeq > 0 ? trackSeq : 0,
      });
      if (res?.state) applyDlnaCastState(res.state);
      if (!res?.ok) {
        if (res?.errorMessage) showCastErrorOnce(res.errorMessage);
        return false;
      }
      castTrackSwitched = false;
      return true;
    } catch (err: any) {
      const message = String(err?.message || err || '投放音源解析失败，请稍后重试');
      ui.showToast(message, 3400);
      return false;
    }
  }

  async function stopCasting(): Promise<void> {
    if (!castTarget.value) return;
    echoSystem.haptic('light');
    const res = await dlnaCast.disconnect().catch(() => null);
    if (res?.state) applyDlnaCastState(res.state);
  }

  async function setCastVolume(volume: number): Promise<void> {
    if (!castTarget.value) return;
    const previous = castVolume.value;
    const clean = Math.max(0, Math.min(100, Math.round(Number(volume) || 0)));
    castVolume.value = clean;
    const res = await dlnaCast.setVolume(clean).catch(() => null);
    if (res?.state) applyDlnaCastState(res.state);
    if (!res?.ok) {
      castVolume.value = previous;
      if (res?.errorMessage) showCastErrorOnce(res.errorMessage, 2600);
    }
  }

  async function persistFmConfig() {
    await echoSystem.kvSetJson(FM_CONFIG_KEY, {
      mode: fmMode.value,
      poolId: fmPoolId.value,
      station: fmStation.value,
      lastSong: lastFmSong.value,
    });
  }

  function recordLastFmSong(song: Song | null) {
    if (!song?.coverUrl) return;
    const prev = lastFmSong.value;
    if (prev && prev.coverUrl === song.coverUrl && prev.title === song.title && prev.artist === song.artist) {
      return;
    }
    lastFmSong.value = {
      title: song.title || '',
      artist: song.artist || '',
      coverUrl: song.coverUrl,
    };
    void persistFmConfig();
  }

  function setPersonalFmPreferences(partial: {
    mode?: PersonalFmMode;
    poolId?: PersonalFmPoolId;
    station?: PersistedFmConfig['station'];
  }) {
    if (partial.mode) fmMode.value = partial.mode;
    if (partial.poolId !== undefined) fmPoolId.value = partial.poolId;
    if (partial.station !== undefined) fmStation.value = partial.station;
    void persistFmConfig();
  }

  async function fetchFmBatch(action: 'play' | 'garbage' = 'play'): Promise<Song[]> {
    if (fmMode.value === 'radio' && fmStation.value?.fmid) {
      return kugouApi.getFmStationSongs(fmStation.value.fmid, fmStation.value.fmtype || 2, 20);
    }
    const apiMode: 'normal' | 'small' | 'peak' =
      fmMode.value === 'small' ? 'small' : fmMode.value === 'peak' ? 'peak' : 'normal';
    const cur = currentSong.value;
    return kugouApi.getPersonalFm({
      mode: apiMode,
      songPoolId: fmPoolId.value,
      action,
      hash: action === 'garbage' ? cur?.hash : undefined,
      songid: action === 'garbage' && cur?.mixSongId ? String(cur.mixSongId) : undefined,
    });
  }

  async function fetchFmBatchResilient(action: 'play' | 'garbage' = 'play', maxRetries = 2): Promise<Song[]> {
    for (let attempt = 0; attempt <= maxRetries; attempt += 1) {
      try {
        const list = await fetchFmBatch(action);
        if (list.length > 0) return list;
      } catch {
        // retry with backoff below
      }
      if (attempt < maxRetries) {
        await new Promise((r) => setTimeout(r, 1200 * (attempt + 1)));
      }
    }
    return [];
  }

  function songToNativeCatalogTrack(song: Song): NativeCatalogTrackPayload {
    return {
      id: song.id,
      hash: song.hash || '',
      hash320: song.hash320 || '',
      hashFlac: song.hashFlac || '',
      hashHigh: song.hashHigh || '',
      title: song.title || '未知歌曲',
      artist: song.artist || '未知歌手',
      album: song.album || '',
      coverUrl: song.coverUrl || '',
      durationMs: Math.max(0, Math.round((song.duration || 0) * 1000)),
      albumId: song.albumId || '',
      mixSongId: song.mixSongId || 0,
      resolvedUrl: song.resolvedUrl || '',
    };
  }

  function nativeCatalogTrackToSong(raw: NativeCatalogTrackPayload): Song {
    const cleaned = cleanSongTitleAndArtist(raw.title || '未知歌曲', raw.artist || '未知歌手');
    return {
      id: raw.id || raw.hash,
      hash: raw.hash || '',
      hash320: raw.hash320 || undefined,
      hashFlac: raw.hashFlac || undefined,
      hashHigh: raw.hashHigh || undefined,
      title: cleaned.title,
      artist: cleaned.artist,
      album: raw.album || '',
      coverUrl: raw.coverUrl || '',
      duration: Math.max(0, Math.round((raw.durationMs || 0) / 1000)),
      albumId: raw.albumId || undefined,
      mixSongId: raw.mixSongId || undefined,
    };
  }

  let cachedCloudFavoritesForCar: Song[] = [];
  let cachedLocalTracksForCar: Song[] = [];

  function syncCarBrowseCollections(favoritesOverride?: Song[], localOverride?: Song[]) {
    if (Array.isArray(favoritesOverride)) {
      cachedCloudFavoritesForCar = favoritesOverride.slice(0, 260);
    }
    if (Array.isArray(localOverride)) {
      cachedLocalTracksForCar = localOverride.slice(0, 260);
    }
    const mergedFavs: Song[] = [];
    const seen = new Set<string>();
    for (const s of [...localFavorites.value, ...cachedCloudFavoritesForCar]) {
      const key = (s.hash || s.id || `${s.title}|${s.artist}`).toLowerCase();
      if (!key || seen.has(key)) continue;
      seen.add(key);
      mergedFavs.push(s);
      if (mergedFavs.length >= 260) break;
    }
    const favPayload = mergedFavs.map(songToNativeCatalogTrack);
    const localPayload = cachedLocalTracksForCar.map(songToNativeCatalogTrack);
    void echoPlayer.syncCarBrowseCollections?.(favPayload, localPayload);
  }

  function syncNativeContextAndCatalog(immediate = false) {
    const pushNow = () => {
      nativeCatalogSyncTimer = null;
      const sess = getActiveKugouSessionSnapshot();
      const activeAcc = accountsStore.activeAccount;
      const effectiveFmMode = activeFmMode.value || fmMode.value;
      const effectiveFmPoolId = activeFmPoolId.value >= 0 ? activeFmPoolId.value : fmPoolId.value;
      const effectiveFmStationId =
        effectiveFmMode === 'radio' ? activeFmStationId.value || fmStation.value?.fmid || '' : fmStation.value?.fmid || '';
      void echoPlayer.syncNativePlaybackContext({
        dfid: sess.dfid,
        mid: sess.mid,
        userid: sess.userid || activeAcc?.userid || '',
        token: sess.token || activeAcc?.token || '',
        vipToken: sess.vipToken || activeAcc?.vipToken || '',
        vipType: activeAcc?.vipType || 0,
        quality: getEffectivePreferredQuality(),
        fmMode: effectiveFmMode,
        fmPoolId: effectiveFmPoolId,
        fmStationId: effectiveFmStationId,
        fmStationType: fmStation.value?.fmtype || 2,
      });
      const win = buildCenteredNativeCatalogWindow(queue.value, currentIndex.value, 1200);
      nativeCatalogOffset = win.startOffset;
      const catalog = win.tracks.map(songToNativeCatalogTrack);
      void echoPlayer.syncFullQueueCatalog(catalog, win.mappedIndex);
    };
    if (nativeCatalogSyncTimer !== null) {
      clearTimeout(nativeCatalogSyncTimer);
      nativeCatalogSyncTimer = null;
    }
    if (immediate) {
      pushNow();
    } else {
      nativeCatalogSyncTimer = setTimeout(pushNow, 150);
    }
  }

  async function reconcileNativeStateFromService(forcePrefetch = false) {
    if (reconcileInFlight || castSwitchInFlight) return;
    reconcileInFlight = true;
    try {
      const snap = await echoPlayer.getState().catch(() => null);
      if (!snap) return;

      if (snap.hasNativeAppendedFmTracks) {
        const appended = await echoPlayer.drainNativeAppendedFmTracks();
        if (appended.length > 0) {
          const existingIds = new Set(queue.value.map((s) => s.id));
          const freshSongs = appended
            .map(nativeCatalogTrackToSong)
            .filter((s) => s.id && !existingIds.has(s.id));
          if (freshSongs.length > 0) {
            queue.value.push(...freshSongs);
            void persistQueue();
          }
        }
      }

      if (snap.trackSeq > trackSeq) {
        trackSeq = snap.trackSeq;
        let matchedIdx = -1;
        if (snap.currentSongId) {
          matchedIdx = queue.value.findIndex((s) => s.id === snap.currentSongId);
        }
        if (
          matchedIdx < 0 &&
          typeof snap.currentQueueIndex === 'number' &&
          snap.currentQueueIndex >= 0
        ) {
          matchedIdx = fromNativeCatalogIndex(snap.currentQueueIndex);
        }
        if (matchedIdx >= 0 && matchedIdx !== currentIndex.value) {
          currentIndex.value = matchedIdx;
        }
        isPlaying.value = snap.isPlaying;
        isBuffering.value = snap.isBuffering;
        currentTimeMs.value = snap.currentTimeMs;
        if (snap.durationMs > 0) durationMs.value = snap.durationMs;
        lastSampleTimeMs.value = snap.currentTimeMs;
        lastSampleAt.value = monotonicNow();
        recoveryAttemptsForCurrentTrack = 0;
        needsRecoveryResumeOnPlay = false;
        playbackStalledReason.value = '';
        autoSkipStreak = 0;
        external403Streak = 0;

        const song = currentSong.value;
        if (song) {
          if (!snap.durationMs) durationMs.value = (song.duration || 0) * 1000;
          void refreshCoverPalette(song.coverUrl);
          void loadLyrics(song);
          pushRecent(song);
          statsStore.recordSongPlay(song);
          void persistQueue();
          void echoPlayer.setFavoriteState(isCurrentFavorite.value);
        }
        syncNativeContextAndCatalog(true);
        if (snap.isPlaying) {
          scheduleNextTrackPrefetch(trackSeq, 0);
        }
        return;
      }

      isPlaying.value = snap.isPlaying;
      isBuffering.value = snap.isBuffering;
      if (snap.currentTimeMs > 0) {
        currentTimeMs.value = snap.currentTimeMs;
        lastSampleTimeMs.value = snap.currentTimeMs;
        lastSampleAt.value = monotonicNow();
      }
      if (snap.durationMs > 0) durationMs.value = snap.durationMs;
      if (forcePrefetch && snap.isPlaying && currentSong.value && trackSeq > 0) {
        scheduleNextTrackPrefetch(trackSeq, 0);
      }
    } finally {
      reconcileInFlight = false;
    }
  }

  function isSongFavorite(song?: Partial<Song> | null): boolean {
    if (!song) return false;
    if (usesLocalFavoriteVault(song)) {
      const lk = getLocalFavoriteKey(song);
      return Boolean(lk && localFavoriteKeys.value.has(lk));
    }
    const h = song.hash?.toLowerCase();
    return Boolean(h && favoriteHashes.value.has(h));
  }

  const isCurrentFavorite = computed(() => isSongFavorite(currentSong.value));

  const sleepTimerBadge = computed(() => {
    if (sleepTimerMode.value === 'off') return '';
    if (sleepTimerMode.value === 'track') return '本曲后停';
    const sec = Math.max(0, sleepRemainingSec.value);
    const m = Math.floor(sec / 60);
    const s = sec % 60;
    return `${m}:${String(s).padStart(2, '0')}`;
  });

  function applyPaletteToCss(p: CoverPalette) {
    if (typeof document === 'undefined') return;
    const root = document.documentElement;
    const mode = settingsStore.accentMode;
    let lightHex = p.accentLight;
    let darkHex = p.accentDark;
    if (mode === 'classic-red') {
      lightHex = '#fa2d48';
      darkHex = '#ff4d6d';
    } else if (mode === 'apple-red') {
      lightHex = DEFAULT_APPLE_PALETTE.accentLight;
      darkHex = DEFAULT_APPLE_PALETTE.accentDark;
    }
    const hexToRgbTuple = (hex: string, fallback: string) => {
      const m = /^#?([0-9a-f]{6})$/i.exec(String(hex || '').trim());
      if (!m) return fallback;
      const n = parseInt(m[1], 16);
      return `${(n >> 16) & 255}, ${(n >> 8) & 255}, ${n & 255}`;
    };
    root.style.setProperty('--accent-light', lightHex);
    root.style.setProperty('--accent-dark', darkHex);
    root.style.setProperty('--accent-light-rgb', hexToRgbTuple(lightHex, '52, 86, 190'));
    root.style.setProperty('--accent-dark-rgb', hexToRgbTuple(darkHex, '107, 150, 255'));
    root.style.setProperty('--accent-fg-light', resolveAccentForeground(lightHex));
    root.style.setProperty('--accent-fg-dark', resolveAccentForeground(darkHex));
    root.style.setProperty('--fluid-1', p.fluidColors[0]);
    root.style.setProperty('--fluid-2', p.fluidColors[1]);
    root.style.setProperty('--fluid-3', p.fluidColors[2]);
    root.style.setProperty('--fluid-4', p.fluidColors[3]);
  }

  // Shared Chorus / Climax range for both Desktop & Mobile scrubbers
  const climaxRange = ref<SongClimaxRange | null>(null);
  let climaxSeq = 0;
  let climaxRetryTimer: ReturnType<typeof setTimeout> | null = null;

  function clearClimaxTimer() {
    if (climaxRetryTimer) {
      clearTimeout(climaxRetryTimer);
      climaxRetryTimer = null;
    }
  }

  async function tryAcousticClimaxFallback(seq: number): Promise<boolean> {
    if (typeof echoPlayer?.getTrackAcousticProfile !== 'function') return false;
    const profile = await echoPlayer.getTrackAcousticProfile().catch(() => null);
    if (seq !== climaxSeq) return true;
    if (
      profile?.found &&
      Number.isFinite(profile.climaxStartMs) &&
      Number.isFinite(profile.climaxEndMs) &&
      Number(profile.climaxEndMs) > Number(profile.climaxStartMs) + 5000
    ) {
      climaxRange.value = {
        startMs: Number(profile.climaxStartMs),
        endMs: Number(profile.climaxEndMs),
      };
      return true;
    }
    return false;
  }

  function estimateChorusRangeFromLyrics(
    lines: Array<{ startMs: number; text: string }>,
    durMs: number,
  ): SongClimaxRange | null {
    const safeDur = Math.max(0, Math.round(durMs));
    if (safeDur < 45_000) return null;

    // 1. Detect repeated chorus hook lines inside 18%..82% of the song
    if (Array.isArray(lines) && lines.length >= 6) {
      const normalizeLine = (txt: string) =>
        String(txt || '')
          .toLowerCase()
          .replace(/[\s\-_.,!?;:'"()[\]{}【】（）《》「」『』、，。！？；：·•~`@#$%^&*+=|\\/<>]+/g, '')
          .trim();
      const seen = new Map<string, number[]>();
      const minStart = Math.round(safeDur * 0.16);
      const maxStart = Math.round(safeDur * 0.84);
      for (const ln of lines) {
        if (!Number.isFinite(ln.startMs) || ln.startMs < minStart || ln.startMs > maxStart) continue;
        const norm = normalizeLine(ln.text);
        if (norm.length < 4) continue;
        const list = seen.get(norm) || [];
        list.push(ln.startMs);
        seen.set(norm, list);
      }
      let bestStart = -1;
      for (const timestamps of seen.values()) {
        if (timestamps.length >= 2 && timestamps[timestamps.length - 1] - timestamps[0] >= 18_000) {
          const candidate = timestamps[0];
          if (bestStart < 0 || candidate < bestStart) {
            bestStart = candidate;
          }
        }
      }
      if (bestStart >= minStart) {
        const span = Math.min(40_000, Math.max(22_000, Math.round(safeDur * 0.18)));
        const endMs = Math.min(safeDur - 4000, bestStart + span);
        if (endMs > bestStart + 8000) {
          return { startMs: bestStart, endMs };
        }
      }
    }

    // 2. Golden chorus window fallback (30%–48%) for classic/foreign tracks >= 90s
    if (safeDur >= 90_000) {
      const startMs = Math.round(safeDur * 0.30);
      const endMs = Math.min(safeDur - 5000, Math.round(safeDur * 0.48));
      if (endMs > startMs + 10_000) {
        return { startMs, endMs };
      }
    }
    return null;
  }

  function applyLyricOrGoldenClimaxFallback(song: Song | null, seq: number): boolean {
    if (!song || seq !== climaxSeq || climaxRange.value) return false;
    const durMs = durationMs.value || (song.duration ? song.duration * 1000 : 0);
    const est = estimateChorusRangeFromLyrics(lyrics.value.lines, durMs);
    if (est) {
      climaxRange.value = est;
      return true;
    }
    return false;
  }

  async function refreshSongClimax(song: Song | null) {
    clearClimaxTimer();
    const seq = ++climaxSeq;
    climaxRange.value = null;
    if (!song) return;
    const durMs = durationMs.value || (song.duration ? song.duration * 1000 : 0);
    const hash = song.hash ? String(song.hash) : '';
    const clx = hash ? await kugouApi.getSongClimax(hash, durMs).catch(() => null) : null;
    if (seq !== climaxSeq) return;
    if (clx && clx.endMs > clx.startMs + 2000) {
      climaxRange.value = clx;
      return;
    }
    const foundNative = await tryAcousticClimaxFallback(seq);
    if (!foundNative && seq === climaxSeq) {
      applyLyricOrGoldenClimaxFallback(song, seq);
      climaxRetryTimer = setTimeout(() => {
        climaxRetryTimer = null;
        if (seq === climaxSeq) {
          void tryAcousticClimaxFallback(seq).then((ok) => {
            if (!ok) applyLyricOrGoldenClimaxFallback(song, seq);
          });
        }
      }, 1800);
    }
  }

  function jumpToClimax(): boolean {
    let clx = climaxRange.value;
    if (!clx && currentSong.value) {
      applyLyricOrGoldenClimaxFallback(currentSong.value, climaxSeq);
      clx = climaxRange.value;
    }
    if (!clx) return false;
    echoSystem.haptic('medium');
    void seek(clx.startMs, { autoResume: true });
    return true;
  }

  watch(
    () => [currentSong.value?.id, currentSong.value?.hash] as const,
    () => {
      void refreshSongClimax(currentSong.value);
    },
    { immediate: true },
  );

  watch(
    () => lyrics.value.lines.length,
    () => {
      if (currentSong.value && !climaxRange.value) {
        applyLyricOrGoldenClimaxFallback(currentSong.value, climaxSeq);
      }
    },
  );

  watch([palette, () => settingsStore.accentMode], ([p]) => applyPaletteToCss(p), { immediate: true });
  watch(isCurrentFavorite, (fav) => {
    void echoPlayer.setFavoriteState(fav);
  });
  watch(playMode, (mode) => {
    void echoPlayer.setPlayModeState(mode);
    syncNativeContextAndCatalog();
  });
  watch(
    [fmMode, fmPoolId, fmStation, () => settingsStore.quality, () => settingsStore.cellularQuality, () => networkStore.isCellular],
    () => {
      syncNativeContextAndCatalog();
    },
  );

  const QUALITY_RANK_MAP: Record<AudioQuality, number> = {
    '128': 1,
    '320': 2,
    flac: 3,
    high: 4,
  };

  function inferQualityFromAudioSpec(spec: AudioStreamSpecEvent): { quality: AudioQuality; label: string } | null {
    const codec = String(spec?.codec || '').trim().toUpperCase();
    if (!codec) return null;
    if (codec.startsWith('DSD')) {
      return { quality: 'high', label: codec };
    }
    const isLossless = codec === 'FLAC' || codec === 'ALAC' || codec === 'WAV' || codec === 'PCM';
    if (isLossless) {
      if ((spec.bitDepth || 0) >= 24 || (spec.sampleRate || 0) >= 88200 || (spec.bitrateKbps || 0) >= 1100) {
        return { quality: 'high', label: 'Hi-Res' };
      }
      return { quality: 'flac', label: codec === 'FLAC' ? '无损 FLAC' : `无损 ${codec}` };
    }
    if ((spec.bitrateKbps || 0) >= 256) {
      return { quality: '320', label: codec === 'OGG' || codec === 'OPUS' ? `${codec} 320k` : '高品 320k' };
    }
    if ((spec.bitrateKbps || 0) > 0) {
      return { quality: '128', label: codec === 'OGG' || codec === 'OPUS' ? `${codec} 128k` : '标准 128k' };
    }
    return null;
  }

  function isPlainOfficialQualityTag(tag: string): boolean {
    const clean = String(tag || '').trim();
    return (
      !clean ||
      /^(?:Hi-Res|无损\s*(?:FLAC|WAV|ALAC|PCM)|高品\s*320k|标准\s*128k|OGG\s*(?:128|320)k|OPUS\s*(?:128|320)k)$/i.test(
        clean,
      )
    );
  }

  let qualitySwitchSuppressWatch = false;

  function triggerLiveQualityReload(nextQ: AudioQuality) {
    if (castTarget.value) return;
    const song = currentSong.value;
    if (!song || trackSeq <= 0 || isResolving.value) return;
    if (activeSongEffectId.value !== 'off') {
      useUiStore().showToast(`已设为优先${formatQualityShortName(nextQ)}（切回原声后生效）`);
      return;
    }
    clearCachedResolvedStream(song);
    const resumePos = currentTimeMs.value;
    const keepPlaying = isPlaying.value;
    void loadAndPlayCurrent(keepPlaying, undefined, {
      startPositionMs: resumePos,
      bypassCache: true,
      overrideQuality: nextQ,
      isRecovery: true,
    }).then((ok) => {
      if (!ok) return;
      const actualQ = activeStreamQuality.value || nextQ;
      const actualRank = QUALITY_RANK_MAP[actualQ] || 1;
      const targetRank = QUALITY_RANK_MAP[nextQ] || 1;
      if (actualRank < targetRank) {
        useUiStore().showToast(
          qualityCapReason.value ||
            `偏好已设为${formatQualityShortName(nextQ)}，当前实播${sourceTag.value || formatQualityShortName(actualQ)}`,
          3400,
        );
      } else {
        useUiStore().showToast(`已切换音质：${sourceTag.value || formatQualityShortName(nextQ)}`);
      }
    });
  }

  function selectQualityForCurrentTrack(nextQ: AudioQuality) {
    if (castTarget.value) {
      useUiStore().showToast('正在投放中，请先断开投放再切换音质', 2600);
      return false;
    }
    const avail = availableQualities.value;
    if (currentSong.value && avail.length > 0 && !avail.includes(nextQ)) {
      useUiStore().showToast(
        qualityCapReason.value || `当前曲目/音源不支持${formatQualityShortName(nextQ)}`,
        2600,
      );
      return false;
    }
    const prevQ = settingsStore.quality;
    if (prevQ !== nextQ) {
      qualitySwitchSuppressWatch = true;
      settingsStore.quality = nextQ;
      qualitySwitchSuppressWatch = false;
      triggerLiveQualityReload(nextQ);
      return true;
    }
    // Same preference tapped while actual stream is lower -> force re-resolve for current track!
    if (currentSong.value && activeStreamQuality.value && activeStreamQuality.value !== nextQ) {
      triggerLiveQualityReload(nextQ);
      return true;
    }
    return true;
  }

  // Live quality switching: reload active track in-place at exact playback position
  watch(
    () => settingsStore.quality,
    (nextQ, prevQ) => {
      if (qualitySwitchSuppressWatch || !prevQ || nextQ === prevQ) return;
      triggerLiveQualityReload(nextQ);
    },
  );

  let fmRefillInFlight = false;
  let lastFmRefillAt = 0;

  async function ensureFmQueueToppedUp(force = false): Promise<number> {
    if (playMode.value !== 'fm' || fmRefillInFlight) return 0;
    const remaining = queue.value.length - 1 - currentIndex.value;
    if (!force && remaining > 3) return 0;
    const now = Date.now();
    if (!force && now - lastFmRefillAt < 2500) return 0;
    fmRefillInFlight = true;
    lastFmRefillAt = now;
    try {
      const incoming = await fetchFmBatchResilient('play', 2);
      if (playMode.value !== 'fm' || !incoming.length) return 0;
      const fresh = deduplicateFmIncomingTracks(queue.value, incoming);
      const toAppend = fresh.length > 0 ? fresh : incoming;
      if (!toAppend.length) return 0;
      queue.value.push(...toAppend);
      // Trim ancient already-played FM history if queue grows very long (> 240)
      if (queue.value.length > 240 && currentIndex.value > 80) {
        const dropCount = currentIndex.value - 40;
        queue.value.splice(0, dropCount);
        currentIndex.value -= dropCount;
      }
      syncNativeContextAndCatalog(true);
      void flushPersistQueueNow();
      return toAppend.length;
    } finally {
      fmRefillInFlight = false;
    }
  }

  let persistQueueTimer: ReturnType<typeof setTimeout> | null = null;
  let lastPositionPersistedAt = 0;
  const QUEUE_FAST_LS_KEY = 'melune.queue.fast.v1';

  async function flushPersistQueueNow() {
    if (persistQueueTimer) {
      clearTimeout(persistQueueTimer);
      persistQueueTimer = null;
    }
    const snapshot = buildPersistedQueueSnapshot(
      queue.value,
      currentIndex.value,
      playMode.value,
      currentTimeMs.value,
      durationMs.value || (currentSong.value?.duration || 0) * 1000,
    );
    lastPositionPersistedAt = Date.now();
    try {
      if (typeof localStorage !== 'undefined') {
        localStorage.setItem(QUEUE_FAST_LS_KEY, JSON.stringify(snapshot));
      }
    } catch {
      // ignore quota/private mode errors
    }
    await echoSystem.kvSetJson(QUEUE_KEY, snapshot);
  }

  function persistQueue(): Promise<void> {
    if (persistQueueTimer) {
      clearTimeout(persistQueueTimer);
    }
    persistQueueTimer = setTimeout(() => {
      persistQueueTimer = null;
      void flushPersistQueueNow();
    }, 320);
    return Promise.resolve();
  }

  function pushRecent(song: Song) {
    const cleaned = cleanSongTitleAndArtist(song.title, song.artist);
    const clean: Song = {
      ...song,
      title: cleaned.title,
      artist: cleaned.artist,
    };
    const filtered = recentPlays.value.filter((s) => s.id !== clean.id && s.hash !== clean.hash);
    recentPlays.value = [clean, ...filtered].slice(0, 120);
    void echoSystem.kvSetJson(RECENT_KEY, recentPlays.value);
  }

  function clearRecentPlays() {
    recentPlays.value = [];
    void echoSystem.kvSetJson(RECENT_KEY, []);
  }

  function syncLiveLyricLine(posMs: number, force = false) {
    if (!isPlaying.value && !force) return;
    const needsNativeLive = Boolean(settingsStore.showLockScreenLyrics || settingsStore.bluetoothCarLyrics);
    if (!needsNativeLive && !settingsStore.desktopLyricsEnabled) return;
    const lines = lyrics.value.lines;
    if (!lines.length) {
      if (lastLiveLyricSent !== '') {
        lastLiveLyricSent = '';
        void echoPlayer.setLiveLyric('');
      }
      if (lastDesktopLyricKey !== '') {
        lastDesktopLyricKey = '';
        void echoPlayer.setDesktopLyricsLines?.('', '', '');
      }
      return;
    }
    let lo = 0;
    let hi = lines.length - 1;
    let ans = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (lines[mid].startMs <= posMs + 120) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    const activeLine = ans >= 0 ? lines[ans] : lines[0];
    const currentText = activeLine?.text.trim() || '';
    const nextText = ans >= 0 ? lines[ans + 1]?.text.trim() || '' : lines[1]?.text.trim() || '';
    const translationText = settingsStore.showTranslation ? activeLine?.translation?.trim() || '' : '';
    if (settingsStore.desktopLyricsEnabled) {
      const pairKey = `${currentText}\n${nextText}\n${translationText}`;
      if (pairKey !== lastDesktopLyricKey) {
        lastDesktopLyricKey = pairKey;
        void echoPlayer.setDesktopLyricsLines?.(currentText, nextText, translationText);
      }
    }
    if (needsNativeLive && currentText && currentText !== lastLiveLyricSent) {
      lastLiveLyricSent = currentText;
      void echoPlayer.setLiveLyric(currentText);
    }
  }

  function clearSleepTimer(restoreAudio = true, syncNative = true) {
    if (sleepInterval) {
      clearInterval(sleepInterval);
      sleepInterval = null;
    }
    sleepDeadlineAtMs = 0;
    sleepTimerMode.value = 'off';
    sleepRemainingSec.value = 0;
    if (syncNative) {
      void echoPlayer.clearSleepTimer?.();
    }
    if (sleepGuardActive.value) {
      sleepGuardActive.value = false;
      if (restoreAudio) {
        settingsStore.pushLoudnessConfigToNative();
        settingsStore.pushTransitionConfigToNative();
      }
    }
  }

  function tickSleepTimerFromWallClock() {
    if (sleepTimerMode.value === 'off' || sleepTimerMode.value === 'track' || sleepDeadlineAtMs <= 0) {
      return;
    }
    const remainingMs = sleepDeadlineAtMs - Date.now();
    if (remainingMs <= 0) {
      if (isPlaying.value) {
        void echoPlayer.fadeOutAndPause(3000);
        isPlaying.value = false;
      }
      clearSleepTimer(true);
      useUiStore().showToast('睡眠定时已到，晚安');
      return;
    }
    sleepRemainingSec.value = Math.max(1, Math.ceil(remainingMs / 1000));
  }

  function applySleepComfortIfNeeded() {
    if (!settingsStore.sleepComfortEnabled) return;
    sleepGuardActive.value = true;
    const nightTargetLufs = Math.min(settingsStore.volumeTargetLufs, -18);
    if (typeof echoPlayer.setLoudnessConfig === 'function') {
      void echoPlayer.setLoudnessConfig({
        enabled: true,
        targetLufs: nightTargetLufs,
      }).then((stats) => {
        loudnessTelemetry.value = stats;
      });
    } else {
      void echoPlayer.setVolumeLeveling?.(true);
    }
    if (typeof echoPlayer.setTransitionConfig === 'function') {
      void echoPlayer.setTransitionConfig({
        mode: settingsStore.transitionMode,
        durationMs: settingsStore.transitionDurationMs,
        beatSync: settingsStore.transitionBeatSync,
        fadeInEnabled: true,
        fadeInMs: Math.max(settingsStore.playbackFadeInMs, 1000),
      });
    }
  }

  function setSleepTimer(mode: SleepTimerMode) {
    clearSleepTimer(mode === 'off', mode === 'off');
    sleepTimerMode.value = mode;
    echoSystem.haptic('selection');
    const ui = useUiStore();
    if (mode === 'off') {
      ui.showToast('已关闭睡眠定时');
      return;
    }
    if (mode === 'track') {
      void echoPlayer.setSleepTimer?.('track', 0);
      ui.showToast('已设定：播完当前曲目后柔和停止');
      return;
    }
    const mins = Number(mode);
    const durationMs = Math.max(1, mins) * 60 * 1000;
    sleepDeadlineAtMs = Date.now() + durationMs;
    sleepRemainingSec.value = Math.ceil(durationMs / 1000);
    void echoPlayer.setSleepTimer?.('countdown', durationMs);
    ui.showToast(`睡眠定时已开启：${mins} 分钟后柔和淡出暂停`);
    if (!sleepVisibilityBound && typeof document !== 'undefined') {
      sleepVisibilityBound = true;
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'visible') {
          tickSleepTimerFromWallClock();
        }
      });
    }
    sleepInterval = setInterval(tickSleepTimerFromWallClock, 1000);
  }

  async function ensureNotificationReadyForMedia() {
    if (notifPromptedThisSession) return;
    notifPromptedThisSession = true;
    try {
      const check = await echoSystem.checkNotificationPermission();
      if (!check.granted) {
        await echoSystem.requestNotificationPermission();
      }
    } catch {
      // non-fatal
    }
  }

  function pickUpcomingIndex(): number {
    if (queue.value.length <= 1) return -1;
    if (playMode.value === 'repeat-one') return currentIndex.value;
    if (playMode.value === 'shuffle') {
      const pinnedIndices = resolvePinnedNextIndices();
      if (pinnedIndices.length > 0) {
        setShuffleNextIndex(pinnedIndices[0]);
        return pinnedIndices[0];
      }
      if (
        shuffleNextIndexCache >= 0 &&
        shuffleNextIndexCache < queue.value.length &&
        shuffleNextIndexCache !== currentIndex.value
      ) {
        return shuffleNextIndexCache;
      }
      let nextIdx = currentIndex.value;
      while (nextIdx === currentIndex.value) {
        nextIdx = Math.floor(Math.random() * queue.value.length);
      }
      setShuffleNextIndex(nextIdx);
      return nextIdx;
    }
    return (currentIndex.value + 1) % queue.value.length;
  }

  function pickUpcomingIndices(count = 3): number[] {
    if (queue.value.length <= 1 || playMode.value === 'repeat-one') return [];
    const maxItems = Math.min(count, queue.value.length - 1);
    const picked: number[] = [];
    const used = new Set<number>([currentIndex.value]);

    if (playMode.value === 'shuffle') {
      for (const pinnedIdx of resolvePinnedNextIndices()) {
        if (picked.length >= maxItems) break;
        if (!used.has(pinnedIdx)) {
          used.add(pinnedIdx);
          picked.push(pinnedIdx);
        }
      }
      if (
        picked.length < maxItems &&
        shuffleNextIndexCache >= 0 &&
        shuffleNextIndexCache < queue.value.length &&
        !used.has(shuffleNextIndexCache)
      ) {
        picked.push(shuffleNextIndexCache);
        used.add(shuffleNextIndexCache);
      }
      let guard = 0;
      while (picked.length < maxItems && guard < 40) {
        guard += 1;
        const cand = Math.floor(Math.random() * queue.value.length);
        if (!used.has(cand)) {
          used.add(cand);
          picked.push(cand);
        }
      }
      if (picked.length > 0) setShuffleNextIndex(picked[0]);
      return picked;
    }

    for (let step = 1; step <= maxItems; step += 1) {
      const idx = (currentIndex.value + step) % queue.value.length;
      if (!used.has(idx)) {
        used.add(idx);
        picked.push(idx);
      }
    }
    return picked;
  }

  /**
   * Resolves a fresh 4-track sliding window and pushes it into ExoPlayer's NATIVE playlist queue.
   * Keeping the window at 4 songs prevents resolving URLs 25-40 minutes before they play
   * (avoiding KuGou CDN 15-min token expiration), while NativeTrackResolver + 4-min freshness
   * heartbeat guarantees infinite continuation even if WebView freezes completely.
   */
  async function runUpcomingPrefetch(expectedSeq: number, options?: { bypassCache?: boolean }) {
    if (expectedSeq !== trackSeq) return;
    if (playMode.value === 'repeat-one') {
      await echoPlayer.clearNext();
      return;
    }

    // If FM queue is near the end, fetch more tracks proactively (<= 6 remaining) with resilient backoff
    if (playMode.value === 'fm' && queue.value.length - currentIndex.value <= 6) {
      const more = await fetchFmBatchResilient('play', 2);
      if (expectedSeq === trackSeq && more.length > 0) {
        const existingIds = new Set(queue.value.map((s) => s.id));
        const deduped = more.filter((s) => s.id && !existingIds.has(s.id));
        if (deduped.length > 0) {
          queue.value.push(...deduped);
          syncNativeContextAndCatalog();
        }
      }
    }

    const upcomingIndices = pickUpcomingIndices(4);
    if (!upcomingIndices.length) {
      upcomingTrackMeta.clear();
      await echoPlayer.clearNext();
      return;
    }

    const desiredEffect = sanitizeSongEffectId(settingsStore.songEffectId);
    upcomingTrackMeta.clear();

    const resolvedTracks: UpcomingNativeTrack[] = [];
    let pushedInitialCount = 0;
    for (const qIdx of upcomingIndices) {
      if (expectedSeq !== trackSeq) return;
      const nextSong = queue.value[qIdx];
      if (!nextSong) continue;
      try {
        let upUrl = '';
        let upHeaders: Record<string, string> | undefined;
        let upCacheKey: string | undefined;
        let upVariantId = '';
        let upAudioTrackIndex = -1;
        let upSourceTag = '';
        let upQuality: AudioQuality = getEffectivePreferredQuality();
        let upAvail: AudioQuality[] | undefined;
        let upCapReason: string | undefined;
        let upEffectId: SongEffectId = 'off';
        let upEffectLabel = '';
        let upEffectFallback = false;

        if (desiredEffect !== 'off' && nextSong.hash && !isDirectAudioUri(nextSong.resolvedUrl)) {
          const fx = await kugouApi.resolveSongEffectUrl(nextSong, desiredEffect).catch(() => null);
          if (expectedSeq !== trackSeq) return;
          if (fx?.url) {
            upUrl = fx.url;
            upVariantId = desiredEffect;
            upAudioTrackIndex = fx.audioTrackIndex;
            upSourceTag = `歌曲音效 · ${fx.label}`;
            upEffectId = desiredEffect;
            upEffectLabel = fx.label;
          } else {
            upEffectFallback = true;
          }
        }

        if (!upUrl) {
          const resolved = await resolvePlayableStream(nextSong, getEffectivePreferredQuality(), {
            enableUnblock: pluginRuntime.hasAudioResolvers(),
            bypassCache: Boolean(options?.bypassCache),
            sourcePriority: settingsStore.audioSourcePriority,
          });
          if (expectedSeq !== trackSeq) return;
          upUrl = resolved.url;
          upHeaders = resolved.headers;
          upSourceTag = resolved.sourceTag;
          upQuality = resolved.quality;
          upAvail = resolved.availableQualities;
          upCapReason = resolved.qualityCapReason;
          upCacheKey =
            resolved.cacheKey ?? buildAudioCacheKey(nextSong, resolved.quality, resolved.sourceTag, resolved.isUnblocked);
        }

        upcomingTrackMeta.set(qIdx, {
          sourceTag: upSourceTag,
          quality: upQuality,
          availableQualities: upAvail,
          qualityCapReason: upCapReason,
          effectId: upEffectId,
          effectLabel: upEffectLabel,
          effectUrl: upEffectId !== 'off' ? upUrl : '',
          effectFallback: upEffectFallback,
        });

        resolvedTracks.push({
          mediaId: `pt_${expectedSeq}_${qIdx}_${nextSong.id}`,
          queueIndex: toNativeCatalogIndex(qIdx),
          url: upUrl,
          headers: upHeaders,
          metadata: {
            title: nextSong.title,
            artist: nextSong.artist,
            album: nextSong.album,
            coverUrl: nextSong.coverUrl,
            durationMs: (nextSong.duration || 0) * 1000,
          },
          cacheKey: upCacheKey,
          variantId: upVariantId || undefined,
          audioTrackIndex: upVariantId ? upAudioTrackIndex : undefined,
          resolvedAtMs: Date.now(),
          songId: nextSong.id,
          hash: nextSong.hash || '',
          albumId: nextSong.albumId || '',
          mixSongId: nextSong.mixSongId || 0,
        });
        // Push incrementally on first track so immediate EOF/skip works with 0ms delay
        if (resolvedTracks.length === 1) {
          pushedInitialCount = 1;
          await echoPlayer.syncUpcomingTracks([...resolvedTracks]);
        }
      } catch {
        // Skip unresolvable track gracefully so remaining lookahead still loads
      }
    }

    if (expectedSeq === trackSeq && resolvedTracks.length > pushedInitialCount) {
      await echoPlayer.syncUpcomingTracks(resolvedTracks);
    }
  }

  function scheduleNextTrackPrefetch(expectedSeq: number, delayMs = 0) {
    if (prefetchTimer) {
      clearTimeout(prefetchTimer);
      prefetchTimer = null;
    }
    if (delayMs <= 0) {
      void runUpcomingPrefetch(expectedSeq);
      return;
    }
    prefetchTimer = setTimeout(() => {
      prefetchTimer = null;
      void runUpcomingPrefetch(expectedSeq);
    }, delayMs);
  }

  async function bindNativeListeners() {
    if (listenersBound) return;
    listenersBound = true;

    await dlnaCast.addListener((ev) => {
      if (castSwitchInFlight) return;
      if (ev?.state) applyDlnaCastState(ev.state);
    });
    const initialCastState = await dlnaCast.getState().catch(() => null);
    if (initialCastState) applyDlnaCastState(initialCastState);

    await echoPlayer.onTimeUpdate((ev) => {
      if (castSwitchInFlight && ev.trackSeq !== trackSeq) return;
      if (ev.trackSeq < trackSeq) return;
      if (ev.trackSeq > trackSeq) {
        void reconcileNativeStateFromService(true);
        return;
      }
      const wallNow = ev.sampledAt || Date.now();
      const perfNow = monotonicNow();
      // Ignore stale in-flight native ticks emitted right before an optimistic Play/Pause toggle
      if (perfNow < playPauseClockGuardUntil && ev.isPlaying !== isPlaying.value) {
        return;
      }
      // Ignore stale pre-seek ticks still in flight across the native bridge while ExoPlayer seeks/buffers
      if (pendingSeekTargetMs >= 0 && wallNow < pendingSeekGuardUntil) {
        if (Math.abs(ev.currentTimeMs - pendingSeekTargetMs) > 1500) {
          return;
        }
        pendingSeekTargetMs = -1;
      }
      currentTimeMs.value = ev.currentTimeMs;
      if (ev.durationMs > 0) durationMs.value = ev.durationMs;
      if (typeof ev.energy === 'number' && Number.isFinite(ev.energy)) {
        audioEnergy.value = Math.max(0, Math.min(1, ev.energy));
      } else {
        audioEnergy.value = ev.isPlaying ? 0.35 : 0;
      }
      if (Array.isArray(ev.spectrum) && ev.spectrum.length === 16) {
        audioSpectrum.value = ev.spectrum.map((v) => Math.max(0, Math.min(1, Number(v || 0) / 255)));
      } else if (!ev.isPlaying) {
        audioSpectrum.value = Array.from({ length: 16 }, () => 0);
      }
      lastSampleTimeMs.value = ev.currentTimeMs;
      lastSampleAt.value = perfNow;

      if (castTarget.value) {
        // Cast progress/seek also drives lyric highlight even when the renderer is paused.
        syncLiveLyricLine(ev.currentTimeMs, true);
      }
      if (ev.isPlaying) {
        if (ev.currentTimeMs >= 1000) {
          autoSkipStreak = 0;
          external403Streak = 0;
        }
        if (lastStatSampleAt > 0) {
          const deltaSec = (wallNow - lastStatSampleAt) / 1000;
          if (deltaSec > 0 && deltaSec <= 5) {
            statsStore.addListeningDeltaSec(deltaSec, currentSong.value);
            // Genuine real-time listening duration accumulator for official KuGou sync (strictly wall-clock, zero seek inflation!)
            if (settingsStore.syncOfficialKugouDuration && accountsStore.isLoggedIn && currentSong.value?.hash) {
              pendingOfficialDurationSec += deltaSec;
              if (pendingOfficialDurationSec >= 60) {
                const flushSec = Math.floor(pendingOfficialDurationSec);
                pendingOfficialDurationSec -= flushSec;
                void accountsStore.syncGenuineListenDuration(flushSec, currentSong.value.mixSongId);
              }
            }
          }
        }
        lastStatSampleAt = wallNow;
        syncLiveLyricLine(ev.currentTimeMs);
        if (wallNow - lastPositionPersistedAt >= 8000 && ev.currentTimeMs >= 2000) {
          lastPositionPersistedAt = wallNow;
          void persistQueue();
        }
      } else {
        if (pendingOfficialDurationSec >= 30 && settingsStore.syncOfficialKugouDuration && accountsStore.isLoggedIn) {
          const flushSec = Math.floor(pendingOfficialDurationSec);
          pendingOfficialDurationSec = 0;
          void accountsStore.syncGenuineListenDuration(flushSec, currentSong.value?.mixSongId);
        }
        lastStatSampleAt = 0;
      }
    });

    await echoPlayer.onStateChange((ev) => {
      if (castSwitchInFlight && ev.trackSeq !== trackSeq) return;
      if (ev.trackSeq < trackSeq) return;
      if (ev.trackSeq > trackSeq) {
        void reconcileNativeStateFromService(true);
        return;
      }
      const wasPlaying = isPlaying.value;
      if (ev.isPlaying !== wasPlaying) {
        const perfNow = monotonicNow();
        if (!ev.isPlaying) {
          // Freeze timeline at current interpolated position so pausing NEVER snaps backward!
          const frozenMs = Math.max(currentTimeMs.value, Math.round(getInterpolatedTimeMs()));
          currentTimeMs.value = frozenMs;
          lastSampleTimeMs.value = frozenMs;
          lastSampleAt.value = perfNow;
        } else {
          // Re-anchor interpolation clock BEFORE flipping isPlaying=true so resuming NEVER jumps +450ms!
          lastSampleTimeMs.value = currentTimeMs.value;
          lastSampleAt.value = perfNow;
        }
      }
      isPlaying.value = ev.isPlaying;
      isBuffering.value = ev.isBuffering;
      if (!ev.isPlaying) {
        audioEnergy.value = 0;
        audioSpectrum.value = Array.from({ length: 16 }, () => 0);
      }
      if (ev.isBuffering) {
        armBufferingSlowTimer(ev.trackSeq);
      } else {
        clearBufferingSlowTimer();
        if (ev.isPlaying) {
          playbackStalledReason.value = '';
          autoSkipStreak = 0;
          external403Streak = 0;
        }
      }
      if (ev.ended) {
        void handleTrackEnded();
      }
    });

    await echoPlayer.onError((ev) => {
      if (castSwitchInFlight && ev.trackSeq !== trackSeq) return;
      if (ev.trackSeq < trackSeq) return;
      if (ev.trackSeq > trackSeq) {
        void reconcileNativeStateFromService(true);
        return;
      }
      isPlaying.value = false;
      isBuffering.value = false;
      clearBufferingSlowTimer();
      const ui = useUiStore();
      const network = useNetworkStore();
      if (currentSong.value) {
        clearCachedResolvedStream(currentSong.value);
      }
      if (activeTrackCacheKey) {
        void echoPlayer.removeCachedTrack(activeTrackCacheKey);
      }
      const decision = decidePlaybackRecovery({
        reason: 'stream_error',
        positionMs: currentTimeMs.value,
        attemptsSoFar: MAX_STREAM_RECOVERY_ATTEMPTS,
        enableUnblock: pluginRuntime.hasAudioResolvers(),
        alreadyUnblocked: activeTrackIsUnblocked,
        songTitle: currentSong.value?.title || '当前歌曲',
        errorMessage: ev.message,
      });
      if (decision.action === 'stop_with_notice') {
        autoSkipStreak = 0;
        external403Streak = 0;
        needsRecoveryResumeOnPlay = true;
        playbackStalledReason.value = !network.isOnline ? 'offline' : 'error';
        ui.showToast(decision.toastMessage);
      }
    });

    await echoPlayer.onPlaybackRecovery(async (ev) => {
      if (castSwitchInFlight && ev.trackSeq !== trackSeq) return;
      if (ev.trackSeq < trackSeq) return;
      if (ev.trackSeq > trackSeq) {
        await reconcileNativeStateFromService(true);
        return;
      }
      const song = currentSong.value;
      if (!song) return;

      if (ev.reason === 'upcoming_dropped' || ev.reason === 'upcoming_refresh') {
        // Upcoming lookahead item failed pre-buffering or neared URL expiration.
        // Quietly invalidate cached URLs and push fresh URLs to native without interrupting active playback.
        for (const qIdx of pickUpcomingIndices(4)) {
          const upSong = queue.value[qIdx];
          if (upSong) clearCachedResolvedStream(upSong);
        }
        if (ev.reason === 'upcoming_refresh') {
          void runUpcomingPrefetch(trackSeq, { bypassCache: true });
        } else {
          scheduleNextTrackPrefetch(trackSeq, 900);
        }
        return;
      }

      if (recoveryInFlight) return;
      recoveryInFlight = true;
      const ui = useUiStore();
      const targetPosMs = ev.positionMs || currentTimeMs.value;
      try {
        // Dedicated fast-fail / token-heal branch for PC Lossless NAS LAN streams
        if (isLanNasAudioUri(song.resolvedUrl)) {
          const rawErr = `${ev.errorCode || ''} ${ev.message || ''}`;
          const isAuthFail = /401|unauthorized/i.test(rawErr);
          if (isAuthFail && recoveryAttemptsForCurrentTrack === 0) {
            recoveryAttemptsForCurrentTrack = 1;
            const { useConnectStore } = await import('@/services/sync/meluneConnectService');
            const { useAccountsStore } = await import('@/stores/accounts');
            const connectStore = useConnectStore();
            const accountsStore = useAccountsStore();
            const reconnected = await connectStore.verifyOrReconnectActiveHost(accountsStore.activeAccount?.userid);
            const freshToken = connectStore.activeRemoteHost?.token;
            if (reconnected && freshToken && song.resolvedUrl) {
              try {
                const parsed = new URL(song.resolvedUrl);
                parsed.searchParams.set('token', freshToken);
                song.resolvedUrl = parsed.toString();
                const ok = await loadAndPlayCurrent(true, undefined, {
                  startPositionMs: targetPosMs,
                  bypassCache: true,
                  isRecovery: true,
                });
                if (ok) return;
              } catch {
                // fall through to clean notice
              }
            }
          }
          isPlaying.value = false;
          isBuffering.value = false;
          isResolving.value = false;
          clearBufferingSlowTimer();
          clearResolvingSlowTimer();
          needsRecoveryResumeOnPlay = true;
          playbackStalledReason.value = 'error';
          const nasMsg = /401|unauthorized/i.test(rawErr)
            ? '电脑配对令牌已失效，请在「弥音接力」重新扫码配对'
            : /503/i.test(rawErr)
              ? '电脑端已关闭「弥音接力」插件，请重新开启'
              : /404/i.test(rawErr)
                ? '电脑本地文件已移动或尚未同步索引，请在电脑端刷新本地曲库'
                : '电脑无损 NAS 连接中断，请确认与电脑处于同一 Wi-Fi';
          ui.showToast(nasMsg, 3600);
          return;
        }

        while (currentSong.value?.id === song.id) {
          const isExternalPluginOrigin = Boolean(String(song.sourcePluginId || '').trim());
          const errRaw = `${ev.errorCode || ''} ${ev.message || ''}`;
          const isNonRecoverableExternalAuthErr =
            isExternalPluginOrigin &&
            /login_required|人机|风控|captcha|unauthorized/i.test(errRaw);
          const isExternal403Err =
            isExternalPluginOrigin &&
            !isNonRecoverableExternalAuthErr &&
            /403|forbidden/i.test(errRaw);
          const maxStreak = isExternalPluginOrigin ? MAX_EXTERNAL_AUTO_SKIP_STREAK : MAX_AUTO_SKIP_STREAK;
          const canSkipExternal403 = !isExternal403Err || external403Streak < MAX_EXTERNAL_403_SKIP_STREAK;
          const canAutoSkip =
            currentTrackWasAutoAdvanced &&
            !isNonRecoverableExternalAuthErr &&
            canSkipExternal403 &&
            queue.value.length > 1 &&
            autoSkipStreak < Math.min(maxStreak, queue.value.length - 1);
          const decision = decidePlaybackRecovery({
            reason: ev.reason,
            positionMs: targetPosMs,
            attemptsSoFar: isNonRecoverableExternalAuthErr
              ? MAX_STREAM_RECOVERY_ATTEMPTS
              : recoveryAttemptsForCurrentTrack,
            enableUnblock: pluginRuntime.hasAudioResolvers(),
            alreadyUnblocked: activeTrackIsUnblocked,
            songTitle: song.title,
            errorMessage: ev.message,
            canAutoSkip,
          });

          if (
            decision.action === 'reload_same_source' ||
            decision.action === 'reload_force_unblock' ||
            decision.action === 'reload_stable_quality'
          ) {
            recoveryAttemptsForCurrentTrack = decision.attempt;
            clearCachedResolvedStream(song);
            if (activeTrackCacheKey) {
              await echoPlayer.removeCachedTrack(activeTrackCacheKey).catch(() => {});
            }
            const ok = await loadAndPlayCurrent(true, undefined, {
              startPositionMs: decision.positionMs,
              bypassCache: true,
              forceUnblock: decision.action === 'reload_force_unblock',
              overrideQuality: decision.action === 'reload_stable_quality' ? '128' : undefined,
              isRecovery: true,
            });
            if (ok) return;
            if (decision.action === 'reload_force_unblock') {
              activeTrackIsUnblocked = true;
            }
            continue;
          }

          if (decision.action === 'skip_next') {
            autoSkipStreak += 1;
            if (isExternal403Err) {
              external403Streak += 1;
              ui.showToast(`「${song.title}」单曲暂无版权/风控，已自动跳过`);
            } else {
              external403Streak = 0;
              ui.showToast(decision.toastMessage);
            }
            await next({ autoAdvance: true });
            return;
          }

          if (decision.action === 'stop_with_notice') {
            const hitExternalSkipLimit =
              isExternalPluginOrigin &&
              currentTrackWasAutoAdvanced &&
              !isNonRecoverableExternalAuthErr &&
              (autoSkipStreak >= Math.min(maxStreak, Math.max(1, queue.value.length - 1)) ||
                (isExternal403Err && external403Streak >= MAX_EXTERNAL_403_SKIP_STREAK));
            autoSkipStreak = 0;
            external403Streak = 0;
            isPlaying.value = false;
            isBuffering.value = false;
            clearBufferingSlowTimer();
            needsRecoveryResumeOnPlay = true;
            playbackStalledReason.value = !useNetworkStore().isOnline ? 'offline' : 'error';
            ui.showToast(
              hitExternalSkipLimit ? '连续多首外部曲目不可用，已暂停自动切歌' : decision.toastMessage,
              hitExternalSkipLimit ? 3800 : undefined,
            );
          }
          return;
        }
      } finally {
        recoveryInFlight = false;
      }
    });

    await echoPlayer.onMediaCommand((ev) => {
      if (ev.command === 'next') void next();
      else if (ev.command === 'previous') void previous(true);
      else if (ev.command === 'castAutoNext') {
        if (!castSwitchInFlight) void handleCastTrackEnded();
      }
      else if (ev.command === 'play') void togglePlay(true);
      else if (ev.command === 'pause') void togglePlay(false);
      else if (ev.command === 'toggle') void togglePlay();
      else if (ev.command === 'seek' && typeof ev.positionMs === 'number') void seek(ev.positionMs);
      else if (ev.command === 'toggleFavorite' && currentSong.value) void toggleFavorite(currentSong.value);
      else if (ev.command === 'cyclePlayMode') cyclePlayMode();
      else if (ev.command === 'startPersonalFm') void playPersonalFm();
      else if (ev.command === 'playDailyRecommend') {
        void kugouApi
          .getEverydayRecommend()
          .then((list) => {
            if (list.length) void playQueue(list, 0);
          })
          .catch(() => {});
      } else if (ev.command === 'playCloudDisk') {
        void kugouApi
          .getCloudSongs(1, 50)
          .then((res) => {
            if (res.songs.length) void playQueue(res.songs, 0);
          })
          .catch(() => {});
      }
      else if (typeof ev.command === 'string' && ev.command.startsWith('playIndex:')) {
        const rawIdx = Number(ev.command.slice('playIndex:'.length));
        const idx = Number.isInteger(rawIdx) ? fromNativeCatalogIndex(rawIdx) : -1;
        if (idx >= 0 && idx < queue.value.length) {
          currentIndex.value = idx;
          void loadAndPlayCurrent(true, undefined, { manualCrossfade: true });
        }
      }
    });

    if (typeof echoPlayer.onLoudnessStats === 'function') {
      await echoPlayer.onLoudnessStats((ev) => {
        loudnessTelemetry.value = ev;
      });
    }

    if (typeof echoPlayer.onSleepTimerEnded === 'function') {
      await echoPlayer.onSleepTimerEnded(() => {
        isPlaying.value = false;
        clearSleepTimer(true, false);
        useUiStore().showToast('睡眠定时已到，晚安');
      });
    }

    if (typeof echoPlayer.onExclusiveAudioStatus === 'function') {
      await echoPlayer.onExclusiveAudioStatus((st) => {
        if (st) exclusiveAudioStatus.value = st;
      });
    }
    if (typeof echoPlayer.getExclusiveAudioStatus === 'function') {
      void echoPlayer
        .getExclusiveAudioStatus()
        .then((st) => {
          if (st) exclusiveAudioStatus.value = st;
        })
        .catch(() => {});
    }
    if (typeof echoPlayer.onAudioSpec === 'function') {
      await echoPlayer.onAudioSpec((spec) => {
        if (!spec || spec.trackSeq < trackSeq) return;
        activeAudioSpec.value = spec;
        // Reconcile official stream label with real hardware decoded codec/sampleRate/bitDepth/bitrate (Issue #22)
        const inferred = inferQualityFromAudioSpec(spec);
        if (inferred) {
          activeStreamQuality.value = inferred.quality;
          if (activeSongEffectId.value === 'off' && isPlainOfficialQualityTag(sourceTag.value)) {
            sourceTag.value = inferred.label;
            lastOriginalSourceTag = inferred.label;
          }
        }
      });
    }

    await echoPlayer.onTrackAutoAdvanced((ev) => {
      // ExoPlayer seamlessly advanced natively (screen-off or Bluetooth headset skip)
      trackSeq = Math.max(trackSeq, ev.trackSeq);
      const realIdx = fromNativeCatalogIndex(ev.queueIndex);
      if (realIdx >= 0 && realIdx < queue.value.length) {
        currentIndex.value = realIdx;
      }
      shuffleNextIndexCache = -1;
      lastLiveLyricSent = '';
      lastDesktopLyricKey = '';
      lastStatSampleAt = 0;
      recoveryAttemptsForCurrentTrack = 0;
      recoveryInFlight = false;
      currentTrackWasAutoAdvanced = true;
      needsRecoveryResumeOnPlay = false;
      activeTrackCacheKey = '';
      activeTrackIsUnblocked = false;
      currentTimeMs.value = 0;
      isPlaying.value = true;
      isBuffering.value = false;
      clearBufferingSlowTimer();
      clearResolvingSlowTimer();
      playbackStalledReason.value = '';
      // Invalidate any stale in-flight song-effect switch from the previous track
      songEffectOpSeq += 1;
      clearSongEffectTimers();
      songEffectSwitching.value = false;
      songEffectSlow.value = false;

      const song = currentSong.value;
      const advancedMeta = upcomingTrackMeta.get(realIdx >= 0 ? realIdx : ev.queueIndex);
      if (advancedMeta) {
        sourceTag.value = advancedMeta.sourceTag;
        activeStreamQuality.value = advancedMeta.quality;
        availableQualities.value = advancedMeta.availableQualities ?? [];
        qualityCapReason.value = advancedMeta.qualityCapReason ?? '';
        activeAudioSpec.value = null;
        activeSongEffectId.value = advancedMeta.effectId;
        activeSongEffectLabel.value = advancedMeta.effectLabel;
        activeSongEffectUrl = advancedMeta.effectUrl;
        songEffectFallbackForCurrent.value = advancedMeta.effectFallback;
        if (advancedMeta.effectId === 'off') {
          lastOriginalSourceTag = advancedMeta.sourceTag;
        }
      } else {
        activeSongEffectId.value = 'off';
        activeSongEffectLabel.value = '';
        activeSongEffectUrl = '';
        songEffectFallbackForCurrent.value = false;
        availableQualities.value = [];
        qualityCapReason.value = '';
        activeAudioSpec.value = null;
      }
      if (song) {
        durationMs.value = (song.duration || 0) * 1000;
        void refreshCoverPalette(song.coverUrl);
        void loadLyrics(song);
        if (availableQualities.value.length === 0 && song.hash && !isDirectAudioUri(song.resolvedUrl)) {
          void refreshSongAvailableQualities(song, trackSeq);
        }
        pushRecent(song);
        statsStore.recordSongPlay(song);
        void flushPersistQueueNow();
        void echoPlayer.setFavoriteState(isCurrentFavorite.value);
      }

      if (sleepTimerMode.value === 'track') {
        clearSleepTimer();
        void echoPlayer.pause();
        isPlaying.value = false;
        return;
      }

      // Issues #96 & #98: keep Personal FM / Roam / Style Radio endlessly refilling ahead of track end
      if (playMode.value === 'fm') {
        void ensureFmQueueToppedUp();
      }

      // Immediately top up the next 4 fresh upcoming tracks in ExoPlayer + sync catalog
      autoSkipStreak = 0;
      external403Streak = 0;
      syncNativeContextAndCatalog();
      scheduleNextTrackPrefetch(trackSeq, 0);
    });

    if (typeof document !== 'undefined') {
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'visible') {
          void reconcileNativeStateFromService(true);
        } else if (document.visibilityState === 'hidden') {
          if (currentSong.value) {
            void flushPersistQueueNow();
          }
          if (isPlaying.value && currentSong.value) {
            // Proactively top up upcoming tracks (including NetEase / QQ / Qishui / Unblock / Cloud URLs)
            // into native Media3 right before WebView freezes under screen-off Doze!
            syncNativeContextAndCatalog(true);
            scheduleNextTrackPrefetch(trackSeq, 0);
          }
        }
      });
    }
    if (typeof window !== 'undefined') {
      const flushOnUnload = () => {
        if (currentSong.value) void flushPersistQueueNow();
      };
      window.addEventListener('pagehide', flushOnUnload);
      window.addEventListener('beforeunload', flushOnUnload);
    }
  }

  async function hydrate() {
    await bindNativeListeners();
    const [savedRecent, savedQueue, savedFm, savedLocalFavs] = await Promise.all([
      echoSystem.kvGetJson<Song[]>(RECENT_KEY, []),
      echoSystem.kvGetJson<PersistedQueue>(QUEUE_KEY, { queue: [], currentIndex: -1, playMode: 'sequence' }),
      echoSystem.kvGetJson<PersistedFmConfig | null>(FM_CONFIG_KEY, null),
      echoSystem.kvGetJson<Song[]>(LOCAL_FAVORITES_KEY, []),
    ]);
    if (Array.isArray(savedLocalFavs)) {
      localFavorites.value = savedLocalFavs.filter((s) => Boolean(s && s.title));
    }
    if (savedFm && typeof savedFm === 'object') {
      if (savedFm.mode === 'normal' || savedFm.mode === 'small' || savedFm.mode === 'peak' || savedFm.mode === 'radio') {
        fmMode.value = savedFm.mode;
      }
      if (savedFm.poolId === 0 || savedFm.poolId === 1 || savedFm.poolId === 2) {
        fmPoolId.value = savedFm.poolId;
      }
      if (savedFm.station && savedFm.station.fmid) {
        fmStation.value = savedFm.station;
      }
      if (savedFm.lastSong && savedFm.lastSong.coverUrl) {
        lastFmSong.value = savedFm.lastSong;
      }
    }
    const cleanSong = (s: Song): Song => {
      const cleaned = cleanSongTitleAndArtist(s.title, s.artist);
      return {
        ...s,
        title: cleaned.title,
        artist: cleaned.artist,
      };
    };
    let fastLsQueue: PersistedQueue | null = null;
    try {
      if (typeof localStorage !== 'undefined') {
        const raw = localStorage.getItem(QUEUE_FAST_LS_KEY);
        if (raw) fastLsQueue = JSON.parse(raw) as PersistedQueue;
      }
    } catch {
      fastLsQueue = null;
    }
    const effectiveSavedQueue = selectPreferredQueueSnapshot(savedQueue, fastLsQueue);
    recentPlays.value = Array.isArray(savedRecent) ? savedRecent.map(cleanSong) : [];
    queue.value = Array.isArray(effectiveSavedQueue.queue) ? effectiveSavedQueue.queue.map(cleanSong) : [];
    currentIndex.value =
      effectiveSavedQueue.currentIndex >= 0 && effectiveSavedQueue.currentIndex < queue.value.length
        ? effectiveSavedQueue.currentIndex
        : queue.value.length > 0
          ? 0
          : -1;
    playMode.value = effectiveSavedQueue.playMode || 'sequence';
    if (playMode.value === 'fm' && queue.value.length > 0) {
      activeFmMode.value = fmMode.value;
      activeFmPoolId.value = fmPoolId.value;
      activeFmStationId.value = fmMode.value === 'radio' ? fmStation.value?.fmid || '' : '';
    }

    if (currentSong.value) {
      durationMs.value = (currentSong.value.duration || 0) * 1000;
      const savedPos = Math.max(0, Math.round(Number(effectiveSavedQueue.currentTimeMs) || 0));
      const clampedPos =
        durationMs.value > 3000 && savedPos >= durationMs.value - 2500 ? 0 : savedPos;
      currentTimeMs.value = clampedPos;
      lastSampleTimeMs.value = clampedPos;
      lastSampleAt.value = monotonicNow();
      void refreshCoverPalette(currentSong.value.coverUrl);
      void loadLyrics(currentSong.value);
    }
    if (queue.value.length > 0) {
      syncNativeContextAndCatalog(true);
    }
    syncCarBrowseCollections();
  }

  watch(
    () => [currentSong.value?.id || '', currentSong.value?.coverUrl || '', playMode.value] as const,
    ([nextId, , mode], prev) => {
      const prevId = prev?.[0] ?? '';
      if (nextId !== prevId) {
        pluginRuntime.notifyTrackChange(currentSong.value);
      }
      if (mode === 'fm' && currentSong.value?.coverUrl) {
        recordLastFmSong(currentSong.value);
      }
    },
    { immediate: true },
  );

  function pushDesktopLyricsTimeline() {
    const song = currentSong.value;
    const offsetKey = song ? (song.hash ? song.hash.toLowerCase() : song.id) : '';
    const offsetMs = offsetKey ? settingsStore.getLyricOffset(offsetKey) : 0;
    const timeline = lyrics.value.lines.map((l) => ({
      startMs: Math.round(l.startMs),
      endMs: l.endMs > l.startMs ? Math.round(l.endMs) : 0,
      text: l.text,
      translation: l.translation || '',
      phonetic: l.romanization || '',
      words:
        l.words && l.words.length > 0
          ? l.words.map((w) => {
              const wStart = Math.round(w.startMs);
              const wEnd = Math.round(w.startMs + Math.max(0, w.durationMs || 0));
              return { startMs: wStart, endMs: wEnd, text: w.text };
            })
          : undefined,
    }));
    void echoPlayer.setDesktopLyricsTimeline?.(timeline, offsetMs, settingsStore.showTranslation);
  }

  watch(
    [
      () => lyrics.value,
      () => currentSong.value?.id || '',
      () => settingsStore.desktopLyricsEnabled,
      () => settingsStore.showTranslation,
      () => {
        const s = currentSong.value;
        const k = s ? (s.hash ? s.hash.toLowerCase() : s.id) : '';
        return k ? settingsStore.getLyricOffset(k) : 0;
      },
    ],
    () => {
      pushDesktopLyricsTimeline();
      syncLiveLyricLine(currentTimeMs.value);
    },
  );

  async function refreshCoverPalette(coverUrl: string) {
    const p = await extractPaletteFromCoverUrl(coverUrl);
    palette.value = p;
  }

  let activeLyricSourceKey = '';
  let lyricLoadSeq = 0;
  let loadedLyricsTrackKey = '';

  async function loadLyrics(song: Song, options?: FetchLyricsOptions & { lyricSourceOverride?: LyricSourceId }) {
    const scopeKey = `${options?.resolvedSourcePlatform || ''}:${options?.resolvedExternalId || ''}`;
    const trackKey = song.hash ? song.hash.toLowerCase() : song.id;
    const preferredSrc = (options?.lyricSourceOverride || settingsStore.getLyricSourcePref(trackKey) || 'auto') as LyricSourceId;
    const loadId = ++lyricLoadSeq;
    activeLyricSourceKey = scopeKey;
    const isSameTrackSoftReload =
      loadedLyricsTrackKey === trackKey &&
      lyrics.value.lines.length > 0 &&
      !options?.lyricSourceOverride;
    if (!isSameTrackSoftReload) {
      lyricsLoading.value = true;
      lyrics.value = { lines: [], hasWordTiming: false, hasTranslation: false, source: 'none' };
      loadedLyricsTrackKey = trackKey;
    }
    const reqSeq = trackSeq;
    try {
      if (preferredSrc !== 'auto') {
        const res = await fetchLyricsWithSourceOverride(song, preferredSrc);
        if (reqSeq === trackSeq && loadId === lyricLoadSeq) {
          if (!isSameTrackSoftReload || res.lyrics.lines.length >= 2) {
            lyrics.value = res.lyrics;
            activeLyricSource.value = res.actualSource;
            loadedLyricsTrackKey = trackKey;
          }
        }
      } else {
        let parsed = await fetchLyricsForSong(song, options);
        let actual: LyricSourceId = 'kugou';
        if (!parsed || parsed.lines.length < 2) {
          const fallback = await fetchLyricsWithSourceOverride(song, 'auto');
          if (fallback.lyrics.lines.length >= 2) {
            parsed = fallback.lyrics;
            actual = fallback.actualSource;
          }
        }
        if (reqSeq === trackSeq && loadId === lyricLoadSeq) {
          if (!isSameTrackSoftReload || (parsed && parsed.lines.length >= 2)) {
            lyrics.value = parsed;
            activeLyricSource.value = actual;
            loadedLyricsTrackKey = trackKey;
          }
        }
      }
    } finally {
      if (reqSeq === trackSeq && loadId === lyricLoadSeq) lyricsLoading.value = false;
    }
  }

  async function switchLyricSource(sourceId: LyricSourceId) {
    const song = currentSong.value;
    if (!song) return;
    const trackKey = song.hash ? song.hash.toLowerCase() : song.id;
    settingsStore.setLyricSourcePref(trackKey, sourceId);
    activeLyricSource.value = sourceId;
    await loadLyrics(song, { lyricSourceOverride: sourceId });
  }

  async function refreshSongAvailableQualities(song: Song, expectedSeq: number) {
    if (!song.hash || isDirectAudioUri(song.resolvedUrl)) return;
    try {
      const priv = await kugouApi.getSongPrivilegeLite(song.hash, song.albumId);
      if (expectedSeq !== trackSeq) return;
      const hashes = extractQualityHashesFromPrivilege(priv?.body, song);
      availableQualities.value = extractAvailableQualities(hashes);
    } catch {
      // non-fatal
    }
  }

  async function loadAndPlayCurrent(
    autoPlay = true,
    customStream?: {
      url: string;
      sourceTag: string;
      headers?: Record<string, string>;
      quality?: AudioQuality;
      availableQualities?: AudioQuality[];
      qualityCapReason?: string;
    },
    resumeOptions?: {
      startPositionMs?: number;
      bypassCache?: boolean;
      forceUnblock?: boolean;
      overrideQuality?: AudioQuality;
      isRecovery?: boolean;
      manualCrossfade?: boolean;
      autoAdvance?: boolean;
      ignoreSongEffect?: boolean;
      castSwitchApplied?: boolean;
      castSwitchState?: DlnaCastState | null;
    },
  ): Promise<boolean> {
    const song = currentSong.value;
    if (!song) return false;
    if (castTarget.value && !resumeOptions?.castSwitchApplied) {
      if (blockWhileCasting()) return false;
    }
    if (prefetchTimer) clearTimeout(prefetchTimer);
    shuffleNextIndexCache = -1;

    const isRecovery = Boolean(resumeOptions?.isRecovery);
    const resumePosMs = Math.max(0, Math.round(resumeOptions?.startPositionMs || 0));

    const seq = ++trackSeq;
    lastStatSampleAt = 0;
    needsRecoveryResumeOnPlay = false;
    playbackStalledReason.value = '';
    isResolving.value = true;
    isBuffering.value = true;
    clearBufferingSlowTimer();
    armResolvingSlowTimer(seq);

    if (!isRecovery) {
      // Unconditionally release any stale song-effect switching lock from the previous track
      songEffectOpSeq += 1;
      clearSongEffectTimers();
      songEffectSwitching.value = false;
      songEffectSlow.value = false;
      recoveryAttemptsForCurrentTrack = 0;
      recoveryInFlight = false;
      currentTrackWasAutoAdvanced = Boolean(resumeOptions?.autoAdvance);
      if (!currentTrackWasAutoAdvanced) {
        autoSkipStreak = 0;
        external403Streak = 0;
      }
      lastLiveLyricSent = '';
      lastDesktopLyricKey = '';
      currentTimeMs.value = resumePosMs;
      lastSampleTimeMs.value = resumePosMs;
      lastSampleAt.value = monotonicNow();
      durationMs.value = (song.duration || 0) * 1000;
      sourceTag.value = customStream?.sourceTag || '';
      availableQualities.value = customStream?.availableQualities ?? [];
      activeStreamQuality.value = customStream?.quality ?? null;
      qualityCapReason.value = customStream?.qualityCapReason ?? '';
      activeAudioSpec.value = null;
      songEffectFallbackForCurrent.value = false;

      void ensureNotificationReadyForMedia();
      void refreshCoverPalette(song.coverUrl);
      void loadLyrics(song);
      pushRecent(song);
      statsStore.recordSongPlay(song);
      void persistQueue();
      void echoPlayer.setFavoriteState(isCurrentFavorite.value);
      void echoPlayer.setPlayModeState(playMode.value);
      settingsStore.syncEqToNative?.();
    } else {
      currentTimeMs.value = resumePosMs;
      lastSampleTimeMs.value = resumePosMs;
      lastSampleAt.value = monotonicNow();
    }

    const ui = useUiStore();
    try {
      let playUrl = customStream?.url || '';
      let tag = customStream?.sourceTag || '';
      let headers = customStream?.headers;
      let resolvedQuality = resumeOptions?.overrideQuality || getEffectivePreferredQuality();
      let resolvedUnblocked = Boolean(customStream && /解灰|酷狗异版/i.test(customStream.sourceTag || ''));
      let cacheKey: string | undefined;
      let resolvedVariantId = '';
      let resolvedAudioTrackIndex = -1;
      let resolvedEffectId: SongEffectId = 'off';
      let resolvedEffectLabel = '';
      let effectFallback = false;

      const desiredEffect = resumeOptions?.ignoreSongEffect
        ? 'off'
        : sanitizeSongEffectId(settingsStore.songEffectId);

      if (!playUrl && desiredEffect !== 'off' && !resumeOptions?.forceUnblock && song.hash && !isDirectAudioUri(song.resolvedUrl)) {
        const fx = await kugouApi.resolveSongEffectUrl(song, desiredEffect).catch(() => null);
        if (seq !== trackSeq) return false;
        if (fx?.url) {
          playUrl = fx.url;
          tag = `歌曲音效 · ${fx.label}`;
          resolvedVariantId = desiredEffect;
          resolvedAudioTrackIndex = fx.audioTrackIndex;
          resolvedEffectId = desiredEffect;
          resolvedEffectLabel = fx.label;
          resolvedUnblocked = false;
          cacheKey = undefined;
          void refreshSongAvailableQualities(song, seq);
        } else {
          effectFallback = true;
        }
      }

      if (!playUrl) {
        const resolved = await resolvePlayableStream(song, resolvedQuality, {
          enableUnblock: pluginRuntime.hasAudioResolvers(),
          bypassCache: resumeOptions?.bypassCache,
          forceUnblock: resumeOptions?.forceUnblock,
          sourcePriority: settingsStore.audioSourcePriority,
        });
        if (seq !== trackSeq) return false;
        playUrl = resolved.url;
        tag = resolved.sourceTag;
        headers = resolved.headers;
        resolvedQuality = resolved.quality;
        resolvedUnblocked = resolved.isUnblocked;
        cacheKey = resolved.cacheKey;
        availableQualities.value = resolved.availableQualities ?? [];
        activeStreamQuality.value = resolved.quality;
        qualityCapReason.value = resolved.qualityCapReason ?? '';
        lastOriginalSourceTag = resolved.sourceTag;

        if (resolved.sourceTag === '试听片段' && resolved.qualityCapReason && !resumeOptions?.isRecovery) {
          const nowTs = Date.now();
          if (nowTs - lastNonVipTrialNoticeAt > 5 * 60_000) {
            lastNonVipTrialNoticeAt = nowTs;
            ui.showToast(resolved.qualityCapReason, 4200);
          }
        }

        // Re-align lyrics strictly to NetEase master whenever audio resolves from NetEase (eliminates cross-source desync!)
        const isNeteaseStream =
          resolved.sourcePlatform === 'netease' || /网易云|netease|ncm/i.test(resolved.sourceTag || '');
        const alreadyNeteaseTrack = String(song.id || '').startsWith('ncm_') && !resolved.externalId;
        if (isNeteaseStream && !alreadyNeteaseTrack) {
          const desiredKey = `netease:${resolved.externalId || ''}`;
          if (activeLyricSourceKey !== desiredKey) {
            void loadLyrics(song, {
              resolvedSourcePlatform: 'netease',
              resolvedExternalId: resolved.externalId,
              sourceTag: resolved.sourceTag,
            });
          }
        }
      } else if (customStream) {
        if (customStream.quality) {
          resolvedQuality = customStream.quality;
          activeStreamQuality.value = customStream.quality;
        }
        if (customStream.availableQualities) {
          availableQualities.value = customStream.availableQualities;
        }
        if (customStream.qualityCapReason !== undefined) {
          qualityCapReason.value = customStream.qualityCapReason;
        }
      }

      if (!cacheKey && !resolvedVariantId) {
        cacheKey = buildAudioCacheKey(song, resolvedQuality, tag, resolvedUnblocked);
      }
      activeTrackCacheKey = cacheKey || '';
      activeTrackIsUnblocked = resolvedUnblocked;
      activeSongEffectId.value = resolvedEffectId;
      activeSongEffectLabel.value = resolvedEffectLabel;
      activeSongEffectUrl = resolvedEffectId !== 'off' ? playUrl : '';
      songEffectFallbackForCurrent.value = effectFallback;
      sourceTag.value = tag;

      // Sync native session + centered 1200-track catalog IMMEDIATELY before starting ExoPlayer
      // so turning off the screen right after tapping Play NEVER leaves native blind (eliminates 1-song stop).
      syncNativeContextAndCatalog(true);
      const nativeQueueIndex = toNativeCatalogIndex(currentIndex.value);

      if (castTarget.value) {
        if (!resumeOptions?.castSwitchApplied) {
          // Cast switching is serialized by castSwitchToIndex after the native
          // renderer confirmed the new URL; never load a local deck while casting.
          return false;
        }
        const appliedState = resumeOptions.castSwitchState;
        if (appliedState) applyDlnaCastState(appliedState);
        castTrackSwitched = true;
        if (seq === trackSeq) {
          autoSkipStreak = 0;
          isPlaying.value = !appliedState || appliedState.phase === 'playing';
          isBuffering.value =
            appliedState?.phase === 'connecting' || appliedState?.phase === 'buffering';
          if (appliedState?.durationMs && appliedState.durationMs > 0) {
            durationMs.value = appliedState.durationMs;
          }
        }
        return true;
      }

      await echoPlayer.setRepeatOne(playMode.value === 'repeat-one');
      const transitionAllowsCrossfade =
        settingsStore.transitionMode === 'fade' ||
        settingsStore.transitionMode === 'rhythm' ||
        settingsStore.transitionMode === 'natural';
      const isExternalPluginTrack = Boolean(String(song.sourcePluginId || '').trim());
      const useCrossfade =
        Boolean(resumeOptions?.manualCrossfade) &&
        autoPlay &&
        isPlaying.value &&
        !isRecovery &&
        !isExternalPluginTrack &&
        resumePosMs === 0 &&
        transitionAllowsCrossfade &&
        typeof echoPlayer.crossfadeToTrack === 'function';
      if (useCrossfade) {
        await echoPlayer.crossfadeToTrack({
          url: playUrl,
          headers,
          metadata: {
            title: song.title,
            artist: song.artist,
            album: song.album,
            coverUrl: song.coverUrl,
            durationMs: (song.duration || 0) * 1000,
          },
          autoPlay,
          trackSeq: seq,
          cacheKey,
          queueIndex: nativeQueueIndex,
          variantId: resolvedVariantId || undefined,
          audioTrackIndex: resolvedVariantId ? resolvedAudioTrackIndex : undefined,
          resolvedAtMs: Date.now(),
          songId: song.id,
          hash: song.hash || '',
          albumId: song.albumId || '',
          mixSongId: song.mixSongId || 0,
        });
      } else {
        await echoPlayer.load({
          url: playUrl,
          headers,
          metadata: {
            title: song.title,
            artist: song.artist,
            album: song.album,
            coverUrl: song.coverUrl,
            durationMs: (song.duration || 0) * 1000,
          },
          autoPlay,
          trackSeq: seq,
          cacheKey,
          queueIndex: nativeQueueIndex,
          startPositionMs: resumePosMs,
          isRecovery,
          variantId: resolvedVariantId || undefined,
          audioTrackIndex: resolvedVariantId ? resolvedAudioTrackIndex : undefined,
          resolvedAtMs: Date.now(),
          songId: song.id,
          hash: song.hash || '',
          albumId: song.albumId || '',
          mixSongId: song.mixSongId || 0,
        });
      }
      if (seq === trackSeq) {
        if (playbackSpeed.value !== 1) {
          void echoPlayer.setSpeed(playbackSpeed.value);
        }
        if (!resumeOptions?.autoAdvance) {
          autoSkipStreak = 0;
          external403Streak = 0;
        }
        isPlaying.value = autoPlay;
        // Issue #95: persist active track immediately on play start so swiping away the app never loses Song A
        void flushPersistQueueNow();
        // Issues #96 & #98: proactively refill Personal FM / Style Radio when approaching queue end
        if (playMode.value === 'fm') {
          void ensureFmQueueToppedUp();
        }
        scheduleNextTrackPrefetch(seq, 0);
      }
      return true;
    } catch (err: any) {
      if (seq !== trackSeq) return false;
      if (!isRecovery) {
        const msg = String(err?.message || err || '');
        const isExternalPluginOrigin = Boolean(String(song.sourcePluginId || '').trim());
        const isNonRecoverableExternalAuthErr =
          isExternalPluginOrigin &&
          /login_required|人机|风控|captcha|unauthorized/i.test(msg);
        const isExternal403Err =
          isExternalPluginOrigin &&
          !isNonRecoverableExternalAuthErr &&
          /403|forbidden/i.test(msg);
        const maxStreak = isExternalPluginOrigin ? MAX_EXTERNAL_AUTO_SKIP_STREAK : MAX_AUTO_SKIP_STREAK;
        const canSkipExternal403 = !isExternal403Err || external403Streak < MAX_EXTERNAL_403_SKIP_STREAK;
        const canAutoSkip =
          Boolean(resumeOptions?.autoAdvance) &&
          !isNonRecoverableExternalAuthErr &&
          canSkipExternal403 &&
          queue.value.length > 1 &&
          autoSkipStreak < Math.min(maxStreak, queue.value.length - 1);
        if (canAutoSkip) {
          autoSkipStreak += 1;
          if (isExternal403Err) {
            external403Streak += 1;
            ui.showToast(`「${song.title}」单曲暂无版权/风控，已自动跳过`);
          } else {
            external403Streak = 0;
            ui.showToast(`「${song.title}」暂无可用音源，已自动切下一首`);
          }
          await next({ autoAdvance: true });
          return false;
        }
        const hitExternalSkipLimit =
          isExternalPluginOrigin &&
          Boolean(resumeOptions?.autoAdvance) &&
          !isNonRecoverableExternalAuthErr &&
          (autoSkipStreak >= Math.min(maxStreak, Math.max(1, queue.value.length - 1)) ||
            (isExternal403Err && external403Streak >= MAX_EXTERNAL_403_SKIP_STREAK));
        autoSkipStreak = 0;
        external403Streak = 0;
        isPlaying.value = false;
        isBuffering.value = false;
        clearBufferingSlowTimer();
        needsRecoveryResumeOnPlay = true;
        const isTimeout = /超时|timeout|abort/i.test(msg);
        playbackStalledReason.value = !useNetworkStore().isOnline ? 'offline' : isTimeout ? 'timeout' : 'error';
        if (isExternalPluginOrigin) {
          // External plugin track failed on manual click, auth wall, or repeated streak limit
          if (hitExternalSkipLimit) {
            ui.showToast('连续多首外部曲目不可用，已暂停自动切歌', 3800);
          } else if (isNonRecoverableExternalAuthErr) {
            ui.showToast(msg || `「${song.title}」需要登录或触发风控验证，请检查插件设置`, 3800);
          } else {
            ui.showToast(
              /403|forbidden/i.test(msg)
                ? `「${song.title}」音频直链被拒 (HTTP 403)，请切换代理节点或检查插件设置`
                : msg || `「${song.title}」加载失败，请检查代理或插件设置`,
              3800,
            );
          }
        } else if (pluginRuntime.hasAudioResolvers() && !isTimeout && useNetworkStore().isOnline) {
          if (song.isGray && accountsStore.isLoggedIn && !isSongFavorite(song)) {
            ui.showToast('无版权曲目，点击 ❤️ 收藏后可尝试酷狗官方解锁，或使用换源', 3200);
          } else {
            ui.showToast(msg || '暂无官方直链，已为你打开扩展音源面板');
          }
          ui.unblockModalSong = song;
        } else if (song.isGray && accountsStore.isLoggedIn && !isSongFavorite(song) && useNetworkStore().isOnline) {
          ui.showToast('无版权曲目，点击 ❤️ 收藏后可尝试酷狗官方解锁播放', 3200);
        } else {
          ui.showToast(
            !useNetworkStore().isOnline
              ? '当前无网络连接，联网后可一键重试'
              : isTimeout
                ? '网络加载超时，请点击播放条重试'
                : msg || '当前曲目暂无可用官方音源',
          );
        }
      }
      return false;
    } finally {
      if (seq === trackSeq) {
        isResolving.value = false;
        clearResolvingSlowTimer();
      }
    }
  }

  async function playSong(song: Song, newQueue?: Song[]) {
    if (blockWhileCasting()) return;
    echoSystem.haptic('light');
    if (newQueue && newQueue.length > 0) {
      queue.value = [...newQueue];
      const idx = queue.value.findIndex((s) => s.id === song.id && s.hash === song.hash);
      currentIndex.value = idx >= 0 ? idx : 0;
    } else {
      const existingIdx = queue.value.findIndex((s) => s.id === song.id && s.hash === song.hash);
      if (existingIdx >= 0) {
        currentIndex.value = existingIdx;
      } else {
        const insertAt = currentIndex.value >= 0 ? currentIndex.value + 1 : 0;
        queue.value.splice(insertAt, 0, song);
        currentIndex.value = insertAt;
      }
    }
    if (playMode.value === 'fm') {
      playMode.value = 'sequence';
      activeFmMode.value = '';
      activeFmPoolId.value = -1;
      activeFmStationId.value = '';
    }
    await loadAndPlayCurrent(true, undefined, { manualCrossfade: true });
  }

  async function playQueue(
    songs: Song[],
    startIndex = 0,
    mode?: PlayMode,
    options?: {
      startPositionMs?: number;
      autoPlay?: boolean;
      skipCrossfade?: boolean;
    },
  ) {
    if (!songs.length) return;
    if (blockWhileCasting()) return;
    echoSystem.haptic('light');
    queue.value = [...songs];
    currentIndex.value = Math.max(0, Math.min(startIndex, songs.length - 1));
    if (mode) playMode.value = mode;
    else if (playMode.value === 'fm') playMode.value = 'sequence';
    if (playMode.value !== 'fm') {
      activeFmMode.value = '';
      activeFmPoolId.value = -1;
      activeFmStationId.value = '';
    }
    const startPositionMs = Math.max(0, Math.round(options?.startPositionMs || 0));
    const autoPlay = options?.autoPlay !== false;
    const skipCrossfade = Boolean(options?.skipCrossfade || startPositionMs > 0);
    await loadAndPlayCurrent(autoPlay, undefined, {
      startPositionMs,
      manualCrossfade: !skipCrossfade,
    });
  }

  /**
   * Millisecond-accurate cross-device handoff receiver (zero blind setTimeout seek!).
   * - Freezes precisely at the pushed/pulled millisecond so zero lyrics are skipped.
   * - Reuses the currently loaded stream (0ms seek) when both devices are already on the exact same song.
   * - Strips stale/device-local resolvedUrl from remote queue items while preserving valid PC NAS LAN URLs.
   */
  async function applyHandoffState(payload: {
    queue: Song[];
    currentIndex: number;
    positionMs: number;
    isPlaying: boolean;
    playMode?: PlayMode;
  }): Promise<boolean> {
    if (!Array.isArray(payload.queue) || payload.queue.length === 0) return false;
    if (blockWhileCasting()) return false;
    const sanitizedQueue: Song[] = payload.queue.map((item) => {
      if (item.resolvedUrl && isLanNasAudioUri(item.resolvedUrl)) {
        return { ...item };
      }
      const copy: Song = { ...item };
      delete copy.resolvedUrl;
      return copy;
    });
    const safeIdx = Math.max(0, Math.min(Math.round(payload.currentIndex || 0), sanitizedQueue.length - 1));
    const targetSong = sanitizedQueue[safeIdx];
    const rawPos = Math.max(0, Math.round(payload.positionMs || 0));
    const targetDurationMs = Math.max(0, (targetSong?.duration || 0) * 1000);
    const targetPosMs = targetDurationMs > 2000 ? Math.min(rawPos, targetDurationMs - 500) : rawPos;
    const shouldPlay = payload.isPlaying !== false;
    const nextMode = payload.playMode || 'sequence';

    const cur = currentSong.value;
    const sameTrackLoaded =
      Boolean(cur && targetSong) &&
      trackSeq > 0 &&
      !playbackStalledReason.value &&
      getTrackKey(cur!) === getTrackKey(targetSong);

    if (sameTrackLoaded) {
      queue.value = sanitizedQueue;
      currentIndex.value = safeIdx;
      playMode.value = nextMode;
      await seek(targetPosMs, { autoResume: shouldPlay });
      if (!shouldPlay && isPlaying.value) {
        await togglePlay(false);
      } else if (shouldPlay && !isPlaying.value) {
        await togglePlay(true);
      }
      void persistQueue();
      return true;
    }

    await playQueue(sanitizedQueue, safeIdx, nextMode, {
      startPositionMs: targetPosMs,
      autoPlay: shouldPlay,
      skipCrossfade: true,
    });
    return true;
  }

  async function playPersonalFm(override?: {
    mode?: PersonalFmMode;
    poolId?: PersonalFmPoolId;
    station?: FmStationSelection | null;
  }) {
    if (blockWhileCasting()) return;
    echoSystem.haptic('medium');
    const ui = useUiStore();
    const opSeq = ++fmSwitchSeq;
    if (override) {
      if (override.mode) fmMode.value = override.mode;
      if (override.poolId !== undefined) fmPoolId.value = override.poolId;
      if (override.station !== undefined) fmStation.value = override.station;
      void persistFmConfig();
    }
    try {
      const tracks = await fetchFmBatch('play');
      if (opSeq !== fmSwitchSeq) return;
      if (!tracks.length) {
        ui.showToast('私人 FM 暂无推荐歌曲，请稍后重试');
        return;
      }
      activeFmMode.value = fmMode.value;
      activeFmPoolId.value = fmPoolId.value;
      activeFmStationId.value = fmMode.value === 'radio' ? fmStation.value?.fmid || '' : '';
      await playQueue(tracks, 0, 'fm');
      if (opSeq === fmSwitchSeq) {
        ui.showToast(`已切换：${fmSummaryLabel.value}`);
      }
    } catch {
      if (opSeq === fmSwitchSeq) {
        ui.showToast('加载私人 FM 失败');
      }
    }
  }

  async function dislikeCurrentFmTrack() {
    if (playMode.value !== 'fm') {
      await next();
      return;
    }
    echoSystem.haptic('light');
    try {
      const more = await fetchFmBatch('garbage');
      if (more.length > 0) {
        queue.value.splice(currentIndex.value + 1, 0, ...more);
      }
    } catch {
      // non-fatal, still skip current track
    }
    await next();
  }

  async function togglePlay(forceState?: boolean) {
    if (!currentSong.value) return;
    echoSystem.haptic('light');
    const target = forceState !== undefined ? forceState : !isPlaying.value;
    if (castTarget.value) {
      // Native service routes play/pause to the DLNA renderer while casting; actual state arrives via cast events.
      if (target) await echoPlayer.play();
      else await echoPlayer.pause();
      return;
    }
    if (target) {
      if (trackSeq === 0) {
        await loadAndPlayCurrent(true, undefined, {
          startPositionMs: currentTimeMs.value > 0 ? currentTimeMs.value : 0,
        });
        return;
      }
      if (needsRecoveryResumeOnPlay) {
        needsRecoveryResumeOnPlay = false;
        recoveryAttemptsForCurrentTrack = 0;
        await loadAndPlayCurrent(true, undefined, {
          startPositionMs: currentTimeMs.value,
          bypassCache: true,
          isRecovery: true,
        });
        return;
      }
      const perfNow = monotonicNow();
      lastSampleTimeMs.value = currentTimeMs.value;
      lastSampleAt.value = perfNow;
      playPauseClockGuardUntil = perfNow + 260;
      isPlaying.value = true;
      await echoPlayer.play();
    } else {
      const perfNow = monotonicNow();
      const frozenMs = Math.max(currentTimeMs.value, Math.round(getInterpolatedTimeMs()));
      currentTimeMs.value = frozenMs;
      lastSampleTimeMs.value = frozenMs;
      lastSampleAt.value = perfNow;
      playPauseClockGuardUntil = perfNow + 260;
      isPlaying.value = false;
      await echoPlayer.pause();
      void flushPersistQueueNow();
    }
  }

  async function handleTrackEnded() {
    if (lastHandledEndedSeq === trackSeq) return;
    lastHandledEndedSeq = trackSeq;
    if (sleepTimerMode.value === 'track') {
      clearSleepTimer();
      isPlaying.value = false;
      useUiStore().showToast('当前曲目已播完，晚安');
      return;
    }
    if (playMode.value === 'repeat-one') {
      await seek(0);
      await echoPlayer.play();
      return;
    }
    await next({ autoAdvance: true });
  }

  type CastAdvanceOutcome = 'ok' | 'retryable' | 'fatal';

  async function castSwitchToIndex(
    targetIndex: number,
    opts?: { autoAdvance?: boolean },
  ): Promise<CastAdvanceOutcome> {
    const song = queue.value[targetIndex];
    const ui = useUiStore();
    if (!song || !castTarget.value) return 'fatal';
    const device = castTarget.value;
    let resolved: Awaited<ReturnType<typeof resolvePlayableStream>> | null = null;
    try {
      clearCachedResolvedStream(song);
      resolved = await resolvePlayableStream(song, getEffectivePreferredQuality(), {
        enableUnblock: pluginRuntime.hasAudioResolvers(),
        bypassCache: true,
        sourcePriority: settingsStore.audioSourcePriority,
      });
    } catch (err: any) {
      ui.showToast(`「${song.title}」${String(err?.message || err || '音源解析失败')}`, 3000);
      return 'retryable';
    }
    const url = String(resolved?.url || '');
    if (!/^https?:\/\//i.test(url) || /melune\.local\.cache/i.test(url)) {
      ui.showToast(`「${song.title}」为本地或离线缓存音源，暂不支持投放`, 3000);
      return 'retryable';
    }
    if (hasCastBlockingHeaders(resolved?.headers)) {
      ui.showToast(`「${song.title}」需要特殊请求头，暂不支持投放`, 3200);
      return 'retryable';
    }
    const castMime = guessCastMimeType(url, resolved?.quality);
    if (!castMime) {
      ui.showToast(`「${song.title}」格式暂不支持投放`, 3000);
      return 'retryable';
    }
    if (!castTarget.value) return 'fatal';

    const nextSeq = trackSeq + 1;
    const castIsTrial =
      resolved?.sourceTag === '试听片段' || /试听/i.test(resolved?.sourceTag || '');
    let res: Awaited<ReturnType<typeof dlnaCast.switchTrack>> | null = null;
    castSwitchInFlight = true;
    try {
      res = await dlnaCast.switchTrack({
        device,
        url,
        title: song.title,
        artist: song.artist || '',
        album: song.album || '',
        coverUrl: song.coverUrl || '',
        durationMs: Math.round((song.duration || 0) * 1000),
        mimeType: castMime,
        headers: resolved?.headers || {},
        isTrial: castIsTrial,
        trackSeq: nextSeq,
      });
    } catch (_err) {
      res = null;
    }
    if (!res?.ok) {
      castSwitchInFlight = false;
      if (res?.state) applyDlnaCastState(res.state);
      if (res?.errorMessage) showCastErrorOnce(res.errorMessage);
      else if (!res) useUiStore().showToast('切换投放曲目失败，请稍后重试', 3000);
      return castTarget.value ? 'retryable' : 'fatal';
    }
    if (!castTarget.value) {
      castSwitchInFlight = false;
      return 'fatal';
    }

    const previousIndex = currentIndex.value;
    currentIndex.value = targetIndex;
    if (playMode.value === 'shuffle') {
      consumePinnedKeyAt(targetIndex);
      setShuffleNextIndex(-1);
    }
    const ok = await loadAndPlayCurrent(
      true,
      {
        url,
        sourceTag: resolved?.sourceTag || '',
        headers: resolved?.headers,
        quality: resolved?.quality,
        availableQualities: resolved?.availableQualities,
        qualityCapReason: resolved?.qualityCapReason,
      },
      {
        autoAdvance: Boolean(opts?.autoAdvance),
        castSwitchApplied: true,
        castSwitchState: res.state,
        ignoreSongEffect: true,
      },
    );
    castSwitchInFlight = false;
    if (ok) {
      castSwitchSucceededAt = Date.now();
      castRestartedEndedSeq = -1;
      return 'ok';
    }
    currentIndex.value = previousIndex;
    const prevSong = queue.value[previousIndex];
    if (prevSong) {
      void loadLyrics(prevSong);
      void refreshCoverPalette(prevSong.coverUrl);
      durationMs.value = Math.max(0, (prevSong.duration || 0) * 1000);
    }
    return castTarget.value ? 'retryable' : 'fatal';
  }

  function enqueueCastAdvance(
    direction: 1 | -1,
    options?: { autoAdvance?: boolean },
  ): Promise<boolean> {
    const run = castAdvanceChain.then(
      () => advanceCastQueue(direction, options),
      () => advanceCastQueue(direction, options),
    );
    castAdvanceChain = run.then(
      () => undefined,
      () => undefined,
    );
    return run;
  }

  async function advanceCastQueue(direction: 1 | -1, options?: { autoAdvance?: boolean }): Promise<boolean> {
    if (!queue.value.length || !castTarget.value) return false;
    const isAuto = Boolean(options?.autoAdvance);
    const ui = useUiStore();
    if (!isAuto) {
      autoSkipStreak = 0;
      echoSystem.haptic('light');
    }
    if (direction === 1 && playMode.value === 'fm' && currentIndex.value === queue.value.length - 1) {
      const more = await fetchFmBatchResilient('play', 2);
      if (more.length > 0) {
        queue.value.push(...more);
        syncNativeContextAndCatalog(true);
      }
    }
    const total = queue.value.length;
    if (total <= 0) return false;
    const maxSteps = isAuto ? Math.max(1, Math.min(total - 1, MAX_AUTO_SKIP_STREAK)) : 1;
    const tried = new Set<number>();
    let cursor = currentIndex.value;
    for (let step = 0; step < maxSteps; step += 1) {
      let target = -1;
      if (total === 1) {
        target = currentIndex.value;
      } else if (playMode.value === 'shuffle' && direction === 1) {
        if (step === 0) {
          target = pickUpcomingIndex();
          if (target < 0) target = (currentIndex.value + 1) % total;
        } else {
          let guard = 0;
          do {
            target = Math.floor(Math.random() * total);
            guard += 1;
          } while ((target === currentIndex.value || tried.has(target)) && guard < 40);
        }
      } else if (direction === 1) {
        target = (cursor + 1) % total;
      } else {
        target = (cursor - 1 + total) % total;
      }
      if (target < 0 || target >= total) break;
      if (tried.has(target) && tried.size < total) {
        cursor = target;
        continue;
      }
      tried.add(target);
      cursor = target;
      const outcome = await castSwitchToIndex(target, { autoAdvance: isAuto });
      if (outcome === 'ok') {
        return true;
      }
      if (outcome === 'fatal') return false;
      if (!isAuto) return false;
      autoSkipStreak += 1;
      if (autoSkipStreak > MAX_AUTO_SKIP_STREAK || tried.size >= total) break;
    }
    if (isAuto) ui.showToast('后续曲目暂无可投放音源', 2800);
    return false;
  }

  async function handleCastTrackEnded() {
    if (!castTarget.value) return;
    const justSwitched = castSwitchSucceededAt > 0 && Date.now() - castSwitchSucceededAt < 3500;
    const atTrackEnd = durationMs.value > 0 && currentTimeMs.value >= durationMs.value - 2500;
    if (justSwitched && atTrackEnd && castRestartedEndedSeq !== trackSeq) {
      // Some renderers finish the previous item's EOF task right after the new
      // URI starts, reporting STOPPED at the new track's end. Restart the new
      // track once instead of skipping to the following song.
      castRestartedEndedSeq = trackSeq;
      await seek(0);
      await echoPlayer.play().catch(() => {});
      return;
    }
    if (sleepTimerMode.value === 'track') {
      clearSleepTimer();
      isPlaying.value = false;
      suppressCastResumeOnExit = true;
      await stopCasting();
      await echoPlayer.pause().catch(() => {});
      useUiStore().showToast('当前曲目已播完，晚安');
      return;
    }
    if (playMode.value === 'repeat-one') {
      await seek(0);
      await echoPlayer.play();
      return;
    }
    await enqueueCastAdvance(1, { autoAdvance: true });
  }

  async function next(options?: { autoAdvance?: boolean }) {
    if (!queue.value.length) return;
    if (castTarget.value) {
      await enqueueCastAdvance(1, options);
      return;
    }
    if (blockWhileCasting()) return;
    const isAutoAdvance = Boolean(options?.autoAdvance);
    if (!isAutoAdvance) {
      autoSkipStreak = 0;
      external403Streak = 0;
      echoSystem.haptic('light');
    }
    if (playMode.value === 'shuffle' && queue.value.length > 1) {
      const nextIdx = pickUpcomingIndex();
      const target = nextIdx >= 0 ? nextIdx : 0;
      consumePinnedKeyAt(target);
      currentIndex.value = target;
      setShuffleNextIndex(-1);
      await loadAndPlayCurrent(true, undefined, {
        manualCrossfade: !isAutoAdvance,
        autoAdvance: isAutoAdvance,
      });
      return;
    }

    if (currentIndex.value + 1 < queue.value.length) {
      currentIndex.value += 1;
      consumePinnedKeyAt(currentIndex.value);
      if (playMode.value === 'fm') {
        void ensureFmQueueToppedUp();
      }
      await loadAndPlayCurrent(true, undefined, {
        manualCrossfade: !isAutoAdvance,
        autoAdvance: isAutoAdvance,
      });
    } else if (playMode.value === 'fm') {
      const appended = await ensureFmQueueToppedUp(true);
      if (appended > 0 && currentIndex.value + 1 < queue.value.length) {
        currentIndex.value += 1;
        await loadAndPlayCurrent(true, undefined, {
          manualCrossfade: !isAutoAdvance,
          autoAdvance: isAutoAdvance,
        });
      }
    } else {
      currentIndex.value = 0;
      await loadAndPlayCurrent(true, undefined, {
        manualCrossfade: !isAutoAdvance,
        autoAdvance: isAutoAdvance,
      });
    }
  }

  async function previous(_forcePrevTrack = true) {
    if (!queue.value.length) return;
    if (castTarget.value) {
      echoSystem.haptic('light');
      await enqueueCastAdvance(-1);
      return;
    }
    if (blockWhileCasting()) return;
    echoSystem.haptic('light');
    currentIndex.value = (currentIndex.value - 1 + queue.value.length) % queue.value.length;
    await loadAndPlayCurrent(true, undefined, { manualCrossfade: true });
  }

  async function seek(positionMs: number, options?: { autoResume?: boolean }) {
    const knownDurMs = durationMs.value || (currentSong.value?.duration ? currentSong.value.duration * 1000 : 0);
    const clamped = Math.max(0, knownDurMs > 0 ? Math.min(knownDurMs, positionMs) : positionMs);
    pendingSeekTargetMs = clamped;
    pendingSeekGuardUntil = Date.now() + 1800;
    currentTimeMs.value = clamped;
    lastSampleTimeMs.value = clamped;
    lastSampleAt.value = monotonicNow();
    if (castTarget.value) {
      await echoPlayer.seek(clamped);
      syncLiveLyricLine(clamped, true);
      return;
    }
    if (trackSeq === 0 && currentSong.value) {
      await loadAndPlayCurrent(Boolean(options?.autoResume), undefined, {
        startPositionMs: clamped,
      });
      return;
    }
    await echoPlayer.seek(clamped);
    void persistQueue();
    if (options?.autoResume && !isPlaying.value) {
      await togglePlay(true);
    }
  }

  async function setPlaybackSpeed(speed: number) {
    const clamped = Math.max(0.5, Math.min(2.0, Number(speed) || 1));
    playbackSpeed.value = clamped;
    echoSystem.haptic('selection');
    await echoPlayer.setSpeed(clamped);
    useUiStore().showToast(`播放倍速：${clamped}x`);
  }

  function cyclePlayMode() {
    echoSystem.haptic('selection');
    const order: PlayMode[] = ['sequence', 'shuffle', 'repeat-one'];
    const idx = order.indexOf(playMode.value === 'fm' ? 'sequence' : playMode.value);
    if (playMode.value === 'fm') {
      activeFmMode.value = '';
      activeFmPoolId.value = -1;
      activeFmStationId.value = '';
    }
    playMode.value = order[(idx + 1) % order.length];
    setShuffleNextIndex(-1);
    void echoPlayer.setRepeatOne(playMode.value === 'repeat-one');
    void persistQueue();
    if (trackSeq > 0) scheduleNextTrackPrefetch(trackSeq, 400);
  }

  function addToQueueNext(song: Song) {
    echoSystem.haptic('light');
    const ui = useUiStore();
    if (!queue.value.length) {
      void playSong(song);
      return;
    }
    const existing = queue.value.findIndex((s) => s.id === song.id && s.hash === song.hash);
    if (existing >= 0 && existing !== currentIndex.value) {
      queue.value.splice(existing, 1);
      if (existing < currentIndex.value) currentIndex.value -= 1;
    }
    if (existing !== currentIndex.value) {
      const insertAt = currentIndex.value + 1;
      queue.value.splice(insertAt, 0, song);
      const pinKey = getSongPinKey(song);
      pinnedNextKeys.value = [pinKey, ...pinnedNextKeys.value.filter((k) => k !== pinKey)];
      if (playMode.value === 'shuffle') {
        setShuffleNextIndex(insertAt);
      }
    }
    void persistQueue();
    if (trackSeq > 0) scheduleNextTrackPrefetch(trackSeq, 300);
    ui.showToast('已添加到下一首播放');
  }

  function moveQueueItemNext(index: number) {
    if (index < 0 || index >= queue.value.length || index === currentIndex.value) return;
    echoSystem.haptic('selection');
    const [item] = queue.value.splice(index, 1);
    if (index < currentIndex.value) {
      currentIndex.value -= 1;
    }
    const insertAt = currentIndex.value + 1;
    queue.value.splice(insertAt, 0, item);
    const pinKey = getSongPinKey(item);
    pinnedNextKeys.value = [pinKey, ...pinnedNextKeys.value.filter((k) => k !== pinKey)];
    if (playMode.value === 'shuffle') {
      setShuffleNextIndex(insertAt);
    } else {
      setShuffleNextIndex(-1);
    }
    void persistQueue();
    if (trackSeq > 0) scheduleNextTrackPrefetch(trackSeq, 300);
    useUiStore().showToast(`已置顶「${item.title}」为下一首`);
  }

  function reorderQueueItem(fromIndex: number, toIndex: number) {
    if (
      fromIndex < 0 ||
      fromIndex >= queue.value.length ||
      toIndex < 0 ||
      toIndex >= queue.value.length ||
      fromIndex === toIndex
    ) {
      return;
    }
    const { queue: reordered, currentIndex: nextCurrent } = reorderQueueWithCurrentIndex(
      queue.value,
      currentIndex.value,
      fromIndex,
      toIndex,
    );
    queue.value = reordered;
    currentIndex.value = nextCurrent;
    shuffleNextIndexCache = -1;
    void persistQueue();
    if (trackSeq > 0) scheduleNextTrackPrefetch(trackSeq, 180);
  }

  function clearQueue() {
    echoSystem.haptic('medium');
    queue.value = [];
    currentIndex.value = -1;
    shuffleNextIndexCache = -1;
    isPlaying.value = false;
    activeFmMode.value = '';
    activeFmPoolId.value = -1;
    activeFmStationId.value = '';
    nativeCatalogOffset = 0;
    void echoPlayer.stop();
    void persistQueue();
  }

  function removeFromQueue(index: number) {
    if (index < 0 || index >= queue.value.length) return;
    if (blockWhileCasting()) return;
    echoSystem.haptic('selection');
    const removingCurrent = index === currentIndex.value;
    queue.value.splice(index, 1);
    if (queue.value.length === 0) {
      currentIndex.value = -1;
      void echoPlayer.stop();
      isPlaying.value = false;
    } else if (removingCurrent) {
      currentIndex.value = Math.min(index, queue.value.length - 1);
      void loadAndPlayCurrent(isPlaying.value);
    } else if (index < currentIndex.value) {
      currentIndex.value -= 1;
      if (trackSeq > 0) scheduleNextTrackPrefetch(trackSeq, 400);
    } else if (trackSeq > 0) {
      scheduleNextTrackPrefetch(trackSeq, 400);
    }
    void persistQueue();
  }

  async function applyUnblockCandidate(song: Song, candidate: UnblockCandidate, pin: boolean) {
    const ui = useUiStore();
    let resolved: { url: string; quality: AudioQuality; headers?: Record<string, string>; sourceTag?: string } | null =
      null;
    if (candidate.channel === 'kugou-alt' && (candidate.hash || candidate.externalId)) {
      try {
        const altSong: Song = {
          ...song,
          hash: candidate.hash || candidate.externalId || song.hash,
          albumId: candidate.hash && candidate.externalId ? candidate.externalId : song.albumId,
          duration: candidate.duration || song.duration,
          resolvedUrl: undefined,
          sourcePluginId: undefined,
        };
        const kgRes = await resolvePlayableStream(altSong, getEffectivePreferredQuality(), {
          enableUnblock: false,
          bypassCache: true,
        });
        if (kgRes?.url) {
          resolved = {
            url: kgRes.url,
            quality: kgRes.quality,
            headers: kgRes.headers,
            sourceTag: '同曲异版',
          };
        }
      } catch {
        resolved = null;
      }
    } else {
      resolved = await pluginRuntime.resolveAudioCandidate(
        candidate,
        getEffectivePreferredQuality(),
        song.duration,
      );
    }
    if (!resolved?.url) {
      ui.showToast('该候选音源解析失败，请换一个试试');
      return false;
    }
    clearCachedResolvedStream(song);
    if (pin) {
      await pluginRuntime.pinAudioSource(song, candidate, resolved.url, resolved.headers);
    }
    const tag =
      resolved.sourceTag ||
      candidate.channelLabel ||
      (candidate.channel === 'kugou-alt'
        ? '酷狗异版'
        : `扩展 · ${(candidate.sourcePlatform || 'EXT').toUpperCase()}`);

    const isCurrent = currentSong.value && currentSong.value.hash === song.hash && currentSong.value.id === song.id;
    if (isCurrent) {
      const capQ = resolved.quality || '128';
      await loadAndPlayCurrent(true, {
        url: resolved.url,
        sourceTag: tag,
        headers: resolved.headers,
        quality: capQ,
        availableQualities: qualitiesUpTo(capQ),
        qualityCapReason: `当前为手动切源「${tag}」 · 最高支持 ${formatQualityShortName(capQ)}`,
      });
    } else {
      await playSong(song);
    }
    echoSystem.haptic('success');
    ui.showToast(pin ? `已切换并锁定：${tag}` : `正在试听：${tag}`);
    return true;
  }

  async function syncFavoritesFromPlaylist(listId: string, tracks: Song[], globalId?: string) {
    favoriteListId.value = listId;
    if (globalId) favoriteGlobalId.value = globalId;
    const set = new Set<string>();
    const fidMap = new Map<string, number>();
    for (const s of tracks) {
      if (s.hash) {
        const key = s.hash.toLowerCase();
        set.add(key);
        if (s.fileId) fidMap.set(key, s.fileId);
      }
    }
    favoriteHashes.value = set;
    favoriteFileIds.value = fidMap;
    const newestFirstFavorites = resolveFavoriteQuickPlaySongs(tracks);
    syncCarBrowseCollections(newestFirstFavorites);
    if (newestFirstFavorites.length > 0) {
      const latestCover =
        newestFirstFavorites.find((s) => Boolean(String(s.coverUrl || '').trim()))?.coverUrl || '';
      if (latestCover) {
        void import('./playlists')
          .then(({ usePlaylistsStore }) => {
            usePlaylistsStore().updateFavoriteCover(latestCover);
          })
          .catch(() => {});
      }
    }
  }

  const pendingFavoriteFileIdLookups = new Map<string, Promise<{ fileId?: number; scannedAll: boolean }>>();

  function extractAddedTrackFileId(body: any): number {
    if (!body || typeof body !== 'object') return 0;
    const candidates = [
      body?.data?.[0]?.fileid,
      body?.data?.[0]?.file_id,
      body?.data?.fileid,
      body?.data?.file_id,
      body?.data?.info?.[0]?.fileid,
      body?.info?.[0]?.fileid,
    ];
    for (const c of candidates) {
      const n = Number(c || 0);
      if (Number.isFinite(n) && n > 0) return n;
    }
    return 0;
  }

  async function refreshFavoriteFileId(
    targetHashLower: string,
    options?: { allowFullScan?: boolean },
  ): Promise<{ fileId?: number; scannedAll: boolean }> {
    if (!favoriteListId.value) return { scannedAll: false };
    const allowFullScan = Boolean(options?.allowFullScan);
    const run = async (): Promise<{ fileId?: number; scannedAll: boolean }> => {
      const recordMatches = (songs: Song[]): number | undefined => {
        let hit: number | undefined;
        for (const s of songs) {
          const h = s.hash?.toLowerCase();
          if (h && s.fileId && s.fileId > 0) {
            favoriteFileIds.value.set(h, s.fileId);
            if (h === targetHashLower) hit = s.fileId;
          }
        }
        return hit;
      };
      try {
        // KuGou appends newly favorited songs to the END of "我喜欢" (oldest-first ordering!),
        // so probe page 1 AND the last page immediately instead of only checking the oldest 30 tracks (Issue #70).
        const page1 = await kugouApi.getPlaylistTracksPaged({
          listId: favoriteListId.value,
          globalCollectionId: favoriteGlobalId.value,
          page: 1,
          pagesize: 50,
        });
        const hit1 = recordMatches(page1.songs);
        if (hit1) return { fileId: hit1, scannedAll: page1.total <= 50 };

        const total = Math.max(page1.total || 0, page1.songs.length);
        if (total > 50) {
          const lastPageNum = Math.ceil(total / 50);
          const lastPage = await kugouApi.getPlaylistTracksPaged({
            listId: favoriteListId.value,
            globalCollectionId: favoriteGlobalId.value,
            page: lastPageNum,
            pagesize: 50,
          });
          const hitLast = recordMatches(lastPage.songs);
          if (hitLast) return { fileId: hitLast, scannedAll: false };
          if (lastPageNum > 2) {
            const prevPage = await kugouApi.getPlaylistTracksPaged({
              listId: favoriteListId.value,
              globalCollectionId: favoriteGlobalId.value,
              page: lastPageNum - 1,
              pagesize: 50,
            });
            const hitPrev = recordMatches(prevPage.songs);
            if (hitPrev) return { fileId: hitPrev, scannedAll: false };
          }
        }

        if (allowFullScan) {
          // Wait briefly for KuGou CDN replication if user just clicked favorite -> unfavorite rapidly
          await new Promise((r) => setTimeout(r, 450));
          const all = await kugouApi.fetchAllPlaylistTracks({
            listId: favoriteListId.value,
            globalCollectionId: favoriteGlobalId.value,
            isOwner: true,
          });
          const hitAll = recordMatches(all.songs);
          return { fileId: hitAll, scannedAll: true };
        }
        return { scannedAll: total <= 50 };
      } catch {
        return { scannedAll: false };
      }
    };

    const existing = pendingFavoriteFileIdLookups.get(targetHashLower);
    if (existing && !allowFullScan) {
      return existing;
    }
    const p = run().finally(() => {
      if (pendingFavoriteFileIdLookups.get(targetHashLower) === p) {
        pendingFavoriteFileIdLookups.delete(targetHashLower);
      }
    });
    pendingFavoriteFileIdLookups.set(targetHashLower, p);
    return p;
  }

  function exportSyncableExternalFavorites(): Song[] {
    return localFavorites.value
      .filter((s) => Boolean(s) && !isLocalTrackSong(s))
      .map((s) => sanitizeSongForVaultStorage(s));
  }

  function mergeIncomingExternalFavorites(remoteSongs: Song[]): number {
    if (!Array.isArray(remoteSongs) || !remoteSongs.length) return 0;
    const existingByKey = new Map<string, Song>();
    for (const s of localFavorites.value) {
      const lk = getLocalFavoriteKey(s);
      if (lk) existingByKey.set(lk, s);
    }
    let added = 0;
    for (const raw of remoteSongs) {
      if (!raw || isLocalTrackSong(raw)) continue;
      const clean = sanitizeSongForVaultStorage(raw);
      const lk = getLocalFavoriteKey(clean);
      if (!lk) continue;
      const prev = existingByKey.get(lk);
      if (!prev) {
        existingByKey.set(lk, clean);
        added += 1;
      } else if ((clean.addedAt || 0) > (prev.addedAt || 0)) {
        existingByKey.set(lk, { ...prev, ...clean });
      }
    }
    if (added > 0) {
      localFavorites.value = Array.from(existingByKey.values()).sort(
        (a, b) => (Number(b.addedAt) || 0) - (Number(a.addedAt) || 0),
      );
      void echoSystem.kvSetJson(LOCAL_FAVORITES_KEY, localFavorites.value);
      syncCarBrowseCollections();
    }
    return added;
  }

  function syncFavoriteSnapshotVersion(favKey: string) {
    if (!favKey) return;
    void kugouApi
      .getUserPlaylists()
      .then((pls) => {
        const fav = pls.find((p) => p.isFavorite || p.listId === favoriteListId.value);
        if (fav?.totalVer) {
          void stampPlaylistSnapshotVersion(favKey, fav.totalVer, fav.trackCount);
        }
      })
      .catch(() => {});
  }

  async function ensureFavoriteListReady(): Promise<boolean> {
    if (favoriteListId.value) return true;
    const accounts = useAccountsStore();
    if (!accounts.isLoggedIn) return false;
    try {
      const { usePlaylistsStore } = await import('./playlists');
      const playlistsStore = usePlaylistsStore();
      let fav = playlistsStore.favoritePlaylist;
      if (!fav?.listId) {
        const list = await playlistsStore.fetchPlaylists(true);
        fav = list.find((p) => p.isFavorite) || playlistsStore.favoritePlaylist;
      }
      if (fav?.listId) {
        favoriteListId.value = fav.listId;
        if (fav.globalCollectionId) favoriteGlobalId.value = fav.globalCollectionId;
        const favKey = fav.globalCollectionId || fav.listId;
        const snap = await readPlaylistSnapshot(favKey).catch(() => null);
        if (snap?.songs?.length && favoriteHashes.value.size === 0) {
          await syncFavoritesFromPlaylist(fav.listId, snap.songs, fav.globalCollectionId);
        }
        return true;
      }
    } catch {
      // non-fatal
    }
    return Boolean(favoriteListId.value);
  }

  async function toggleFavorite(song: Song) {
    const ui = useUiStore();
    const accounts = useAccountsStore();

    // 1. Local device files & cross-source external plugin tracks (YouTube / Bilibili / NAS / NetEase / QQ):
    //    Persist cleanly in unified fused favorites without requiring KuGou cloud hashes or storing expiring stream URLs!
    if (usesLocalFavoriteVault(song)) {
      const lk = getLocalFavoriteKey(song);
      if (!lk) return;
      const sourceLabel = getExternalSourceLabel(song);
      const existingIdx = localFavorites.value.findIndex((s) => getLocalFavoriteKey(s) === lk);
      if (existingIdx >= 0) {
        echoSystem.haptic('selection');
        localFavorites.value = localFavorites.value.filter((_, idx) => idx !== existingIdx);
        void echoSystem.kvSetJson(LOCAL_FAVORITES_KEY, localFavorites.value);
        syncCarBrowseCollections();
        ui.showToast(isLocalTrackSong(song) ? '已从“我喜欢”移除本地歌曲' : `已从“我喜欢”移除${sourceLabel ? ` (${sourceLabel})` : ''}`);
      } else {
        echoSystem.haptic('success');
        const sanitized = sanitizeSongForVaultStorage(song);
        localFavorites.value = [sanitized, ...localFavorites.value];
        void echoSystem.kvSetJson(LOCAL_FAVORITES_KEY, localFavorites.value);
        syncCarBrowseCollections();
        ui.showToast(isLocalTrackSong(song) ? '已加入“我喜欢”（本地）' : `已加入“我喜欢”${sourceLabel ? `（${sourceLabel}）` : ''}`);
      }
      return;
    }

    const key = song.hash?.toLowerCase();
    if (!key) return;
    if (accounts.sessionExpired) {
      ui.showToast('登录状态已过期，请重新登录后再收藏', 2600);
      ui.loginModalOpen = true;
      return;
    }
    if (!accounts.isLoggedIn) {
      ui.showToast('请先登录账号后再收藏歌曲');
      ui.loginModalOpen = true;
      return;
    }
    if (!favoriteListId.value) {
      await ensureFavoriteListReady();
    }
    if (accounts.sessionExpired) {
      ui.showToast('登录状态已过期，请重新登录后再收藏', 2600);
      ui.loginModalOpen = true;
      return;
    }
    if (!favoriteListId.value) {
      ui.showToast('“我喜欢”歌单暂未同步成功，请稍后重试');
      return;
    }
    const favSnapKey = favoriteGlobalId.value || favoriteListId.value;

    if (favoriteHashes.value.has(key)) {
      echoSystem.haptic('selection');
      // Wait for any in-flight fileId lookup triggered by an immediate prior favorite tap (Issue #70)
      const pendingLookup = pendingFavoriteFileIdLookups.get(key);
      if (pendingLookup) {
        await pendingLookup.catch(() => {});
      }
      let fileId = song.fileId || favoriteFileIds.value.get(key);
      let cloudConfirmedAbsent = false;
      if (!fileId) {
        const lookup = await refreshFavoriteFileId(key, { allowFullScan: true });
        fileId = lookup.fileId || favoriteFileIds.value.get(key);
        cloudConfirmedAbsent = !fileId && lookup.scannedAll;
      }
      if (!fileId && !cloudConfirmedAbsent) {
        ui.showToast('未能获取云端歌曲编号，请稍后重试取消收藏', 2600);
        return;
      }
      try {
        if (fileId) {
          const res = await kugouApi.removeTracksFromPlaylist(favoriteListId.value, [fileId]);
          if (accounts.sessionExpired || Number(res?.body?.status ?? 1) === 0) {
            ui.showToast(accounts.sessionExpired ? '登录状态已过期，请重新登录' : '取消收藏失败，请稍后重试');
            if (accounts.sessionExpired) ui.loginModalOpen = true;
            return;
          }
        }
        favoriteHashes.value.delete(key);
        favoriteFileIds.value.delete(key);
        favoriteHashes.value = new Set(favoriteHashes.value);
        const nextSnap = await removeSongsFromPlaylistSnapshot(favSnapKey, [{ ...song, fileId }]);
        void import('./playlists')
          .then(({ usePlaylistsStore }) => {
            const ps = usePlaylistsStore();
            const fav = ps.favoritePlaylist;
            if (fav) {
              fav.trackCount = Math.max(0, (fav.trackCount || 0) - 1);
            }
            if (nextSnap?.songs?.length) {
              const nextCover =
                resolveFavoriteQuickPlaySongs(nextSnap.songs).find((s) => Boolean(String(s.coverUrl || '').trim()))?.coverUrl ||
                '';
              if (nextCover) ps.updateFavoriteCover(nextCover);
            }
            ps.playlistMutationSeq += 1;
          })
          .catch(() => {});
        syncFavoriteSnapshotVersion(favSnapKey);
        ui.showToast('已从“我喜欢”移除');
      } catch {
        ui.showToast('取消收藏失败，请检查网络');
      }
      return;
    }

    echoSystem.haptic('success');
    try {
      const res = await kugouApi.addTracksToPlaylist(favoriteListId.value, [song]);
      if (accounts.sessionExpired) {
        ui.showToast('登录状态已过期，请重新登录后再收藏', 2600);
        ui.loginModalOpen = true;
        return;
      }
      const b = res?.body;
      if (b && Number(b.status ?? 1) === 0 && Number(b.error_code ?? b.errcode ?? 0) !== 0) {
        ui.showToast(String(b.error || b.errmsg || '收藏失败，请检查登录状态'));
        return;
      }
      const returnedFileId = extractAddedTrackFileId(b);
      if (returnedFileId > 0) {
        favoriteFileIds.value.set(key, returnedFileId);
      }
      const stampedSong = returnedFileId > 0 ? { ...song, fileId: returnedFileId, addedAt: Date.now() } : { ...song, addedAt: Date.now() };
      favoriteHashes.value.add(key);
      favoriteHashes.value = new Set(favoriteHashes.value);
      await prependSongsToPlaylistSnapshot(favSnapKey, [stampedSong]);
      void import('./playlists')
        .then(({ usePlaylistsStore }) => {
          const ps = usePlaylistsStore();
          const fav = ps.favoritePlaylist;
          if (fav) fav.trackCount = (fav.trackCount || 0) + 1;
          if (song.coverUrl) ps.updateFavoriteCover(song.coverUrl);
          ps.playlistMutationSeq += 1;
        })
        .catch(() => {});
      clearCachedResolvedStream(song);
      if (!returnedFileId) {
        void refreshFavoriteFileId(key);
      }
      syncFavoriteSnapshotVersion(favSnapKey);

      // Respectful KuGou Concept Favorite-to-Unlock: if this gray/trial/stalled track is active, immediately re-resolve!
      const isCurrentTarget =
        currentSong.value &&
        ((currentSong.value.hash && currentSong.value.hash.toLowerCase() === key) ||
          currentSong.value.id === song.id);
      const shouldRetryUnlock =
        isCurrentTarget &&
        (Boolean(song.isGray) ||
          sourceTag.value === '试听片段' ||
          playbackStalledReason.value === 'error' ||
          needsRecoveryResumeOnPlay);
      if (shouldRetryUnlock) {
        ui.showToast('已收藏到“我喜欢”，正在尝试酷狗官方解锁播放…');
        void loadAndPlayCurrent(true, undefined, { bypassCache: true });
      } else {
        ui.showToast('已收藏到“我喜欢”');
      }
    } catch {
      ui.showToast('收藏失败，请检查网络或登录状态');
    }
  }

  function cancelSongEffectSwitch() {
    songEffectOpSeq += 1;
    clearSongEffectTimers();
    songEffectSwitching.value = false;
    songEffectSlow.value = false;
    settingsStore.songEffectId = activeSongEffectId.value;
  }

  async function retryCurrentPlayback(): Promise<boolean> {
    if (!currentSong.value) return false;
    if (blockWhileCasting()) return false;
    needsRecoveryResumeOnPlay = false;
    playbackStalledReason.value = '';
    recoveryAttemptsForCurrentTrack = 0;
    return loadAndPlayCurrent(true, undefined, {
      startPositionMs: currentTimeMs.value,
      bypassCache: true,
      isRecovery: currentTimeMs.value > 0,
    });
  }

  function recoverOnNetworkRestored() {
    // Release any stuck slow/switching states immediately when network returns
    if (songEffectSwitching.value && songEffectSlow.value) {
      cancelSongEffectSwitch();
    }
    if (isResolvingSlow.value) {
      clearResolvingSlowTimer();
    }
    if (isBufferingSlow.value && !isPlaying.value) {
      clearBufferingSlowTimer();
    }
    // If playback had stopped specifically due to offline/timeout while waiting to resume, auto-retry cleanly
    if (currentSong.value && needsRecoveryResumeOnPlay && (playbackStalledReason.value === 'offline' || playbackStalledReason.value === 'timeout')) {
      void retryCurrentPlayback();
    }
  }

  async function applySongEffect(rawEffectId: SongEffectId): Promise<boolean> {
    if (blockWhileCasting()) return false;
    const effectId = sanitizeSongEffectId(rawEffectId);
    const ui = useUiStore();
    settingsStore.songEffectId = effectId;
    echoSystem.haptic('selection');

    const song = currentSong.value;
    if (!song || trackSeq <= 0) {
      songEffectOpSeq += 1;
      clearSongEffectTimers();
      songEffectSwitching.value = false;
      songEffectSlow.value = false;
      activeSongEffectId.value = 'off';
      activeSongEffectLabel.value = '';
      activeSongEffectUrl = '';
      songEffectFallbackForCurrent.value = false;
      return true;
    }

    if (effectId !== 'off' && (!song.hash || isDirectAudioUri(song.resolvedUrl))) {
      songEffectOpSeq += 1;
      clearSongEffectTimers();
      songEffectSwitching.value = false;
      songEffectSlow.value = false;
      activeSongEffectId.value = 'off';
      activeSongEffectLabel.value = '';
      activeSongEffectUrl = '';
      songEffectFallbackForCurrent.value = true;
      ui.showToast('本地音频暂不支持云端歌曲音效');
      return false;
    }

    // Independent monotonic opSeq (decoupled from trackSeq!) so inner loadAndPlayCurrent()
    // or preemption by a newer user tap can NEVER leave songEffectSwitching stuck at true.
    const opSeq = ++songEffectOpSeq;
    const reqSongKey = song.hash || song.id;
    clearSongEffectTimers();
    songEffectSwitching.value = true;
    songEffectSlow.value = false;
    songEffectSlowTimer = setTimeout(() => {
      songEffectSlowTimer = null;
      if (opSeq === songEffectOpSeq && songEffectSwitching.value) {
        songEffectSlow.value = true;
      }
    }, 2500);

    const isStale = () => opSeq !== songEffectOpSeq || (currentSong.value?.hash || currentSong.value?.id) !== reqSongKey;
    const runWithEffectTimeout = <T>(p: Promise<T>, timeoutMs = 12000): Promise<T | null> => {
      let t: ReturnType<typeof setTimeout> | null = null;
      return Promise.race<T | null>([
        p,
        new Promise<null>((resolve) => {
          t = setTimeout(() => resolve(null), timeoutMs);
        }),
      ]).finally(() => {
        if (t !== null) clearTimeout(t);
      });
    };

    try {
      if (effectId === 'off') {
        const hadVariant = activeSongEffectId.value !== 'off';
        const restored = hadVariant
          ? Boolean(await runWithEffectTimeout(echoPlayer.restoreOriginalTrackStream(), 8000))
          : true;
        if (isStale()) return false;
        if (restored) {
          activeSongEffectId.value = 'off';
          activeSongEffectLabel.value = '';
          activeSongEffectUrl = '';
          songEffectFallbackForCurrent.value = false;
          if (lastOriginalSourceTag) sourceTag.value = lastOriginalSourceTag;
          scheduleNextTrackPrefetch(trackSeq, 0);
          return true;
        }
        // Track was loaded directly as a variant stream (e.g. after track switch) — reload original in-place
        const reloaded = await runWithEffectTimeout(
          loadAndPlayCurrent(isPlaying.value, undefined, {
            startPositionMs: currentTimeMs.value,
            isRecovery: true,
            ignoreSongEffect: true,
          }),
          12000,
        );
        return Boolean(reloaded);
      }

      // Fast 0ms in-place MKV track switch between 伴奏 (Track 0) <-> 人声 (Track 1)
      if (
        (effectId === 'accompany' || effectId === 'vocal') &&
        (activeSongEffectId.value === 'accompany' || activeSongEffectId.value === 'vocal') &&
        activeSongEffectUrl
      ) {
        const nextIdx = effectId === 'accompany' ? 0 : 1;
        const ok = Boolean(
          await runWithEffectTimeout(
            echoPlayer.selectVariantAudioTrack({ audioTrackIndex: nextIdx, variantId: effectId }),
            6000,
          ),
        );
        if (isStale()) return false;
        if (ok) {
          const label = getSongEffectLabel(effectId);
          activeSongEffectId.value = effectId;
          activeSongEffectLabel.value = label;
          songEffectFallbackForCurrent.value = false;
          sourceTag.value = `歌曲音效 · ${label}`;
          scheduleNextTrackPrefetch(trackSeq, 0);
          return true;
        }
      }

      const fx = await runWithEffectTimeout(kugouApi.resolveSongEffectUrl(song, effectId).catch(() => null), 12000);
      if (isStale()) return false;
      if (!fx?.url) {
        const isOffline = !useNetworkStore().isOnline;
        if (isOffline) {
          settingsStore.songEffectId = activeSongEffectId.value;
          ui.showToast('当前无网络连接，请联网后重试切换音效');
          return false;
        }
        songEffectFallbackForCurrent.value = true;
        const label = getSongEffectLabel(effectId);
        if (activeSongEffectId.value !== 'off') {
          const restored = Boolean(await runWithEffectTimeout(echoPlayer.restoreOriginalTrackStream(), 8000));
          if (isStale()) return false;
          if (!restored) {
            await runWithEffectTimeout(
              loadAndPlayCurrent(isPlaying.value, undefined, {
                startPositionMs: currentTimeMs.value,
                isRecovery: true,
                ignoreSongEffect: true,
              }),
              12000,
            );
          } else {
            activeSongEffectId.value = 'off';
            activeSongEffectLabel.value = '';
            activeSongEffectUrl = '';
            if (lastOriginalSourceTag) sourceTag.value = lastOriginalSourceTag;
          }
        }
        scheduleNextTrackPrefetch(trackSeq, 0);
        ui.showToast(`当前歌曲暂不支持「${label}」或网络超时，已保留原声`);
        return false;
      }

      const swapped = await runWithEffectTimeout(
        echoPlayer.swapTrackVariantStream({
          url: fx.url,
          variantId: effectId,
          audioTrackIndex: fx.audioTrackIndex,
        }),
        12000,
      );
      if (isStale()) return false;
      if (swapped?.ok) {
        activeSongEffectId.value = effectId;
        activeSongEffectLabel.value = fx.label;
        activeSongEffectUrl = fx.url;
        songEffectFallbackForCurrent.value = false;
        sourceTag.value = `歌曲音效 · ${fx.label}`;
        scheduleNextTrackPrefetch(trackSeq, 0);
        return true;
      }

      // Fallback for non-native preview or unavailable swap
      const fallbackOk = await runWithEffectTimeout(
        loadAndPlayCurrent(isPlaying.value, undefined, {
          startPositionMs: currentTimeMs.value,
          isRecovery: true,
        }),
        12000,
      );
      return Boolean(fallbackOk);
    } finally {
      if (opSeq === songEffectOpSeq) {
        clearSongEffectTimers();
        songEffectSwitching.value = false;
        songEffectSlow.value = false;
      }
    }
  }

  async function resetAllAudioEffects(): Promise<void> {
    echoSystem.haptic('selection');
    settingsStore.resetEq();
    settingsStore.clearSpatialEffectState();
    if (settingsStore.songEffectId !== 'off' || activeSongEffectId.value !== 'off') {
      await applySongEffect('off');
    }
    useUiStore().showToast('已恢复纯音原声');
  }

  function getInterpolatedTimeMs(): number {
    if (!isPlaying.value || isBuffering.value) return currentTimeMs.value;
    if (lastSampleAt.value <= 0) return currentTimeMs.value;
    // Cast progress arrives from 1s DLNA polling; extrapolate across a full poll
    // window so lyric karaoke time never freezes between remote state samples.
    const maxExtrapolationMs = castTarget.value ? 1800 : 450;
    const elapsed = Math.max(0, Math.min(maxExtrapolationMs, monotonicNow() - lastSampleAt.value));
    return currentTimeMs.value + elapsed * (playbackSpeed.value || 1);
  }

  return {
    queue,
    currentIndex,
    currentSong,
    upcomingNextSong,
    playMode,
    fmMode,
    fmPoolId,
    fmStation,
    lastFmSong,
    activeFmMode,
    activeFmPoolId,
    activeFmStationId,
    fmSummaryLabel,
    isPlaying,
    isBuffering,
    isResolving,
    isResolvingSlow,
    isBufferingSlow,
    playbackStalledReason,
    currentTimeMs,
    durationMs,
    audioEnergy,
    audioSpectrum,
    playbackSpeed,
    sourceTag,
    castTarget,
    castPhase,
    castVolume,
    isCasting,
    startCasting,
    stopCasting,
    setCastVolume,
    availableQualities,
    activeStreamQuality,
    qualityCapReason,
    selectQualityForCurrentTrack,
    activeSongEffectId,
    activeSongEffectLabel,
    songEffectSwitching,
    songEffectSlow,
    songEffectFallbackForCurrent,
    palette,
    climaxRange,
    lyrics,
    lyricsLoading,
    activeLyricSource,
    switchLyricSource,
    recentPlays,
    localFavorites,
    localFavoriteKeys,
    favoriteHashes,
    favoriteFileIds,
    isSongFavorite,
    isCurrentFavorite,
    sleepTimerMode,
    sleepRemainingSec,
    sleepTimerBadge,
    sleepGuardActive,
    loudnessTelemetry,
    activeAudioSpec,
    exclusiveAudioStatus,
    hydrate,
    playSong,
    playQueue,
    applyHandoffState,
    playPersonalFm,
    setPersonalFmPreferences,
    dislikeCurrentFmTrack,
    togglePlay,
    next,
    previous,
    seek,
    jumpToClimax,
    setPlaybackSpeed,
    cyclePlayMode,
    addToQueueNext,
    moveQueueItemNext,
    reorderQueueItem,
    clearQueue,
    removeFromQueue,
    applyUnblockCandidate,
    syncFavoritesFromPlaylist,
    ensureFavoriteListReady,
    toggleFavorite,
    exportSyncableExternalFavorites,
    mergeIncomingExternalFavorites,
    setSleepTimer,
    clearSleepTimer,
    clearRecentPlays,
    applySongEffect,
    cancelSongEffectSwitch,
    retryCurrentPlayback,
    recoverOnNetworkRestored,
    resetAllAudioEffects,
    syncNativeContextAndCatalog,
    syncCarBrowseCollections,
    reconcileNativeStateFromService,
    getInterpolatedTimeMs,
  };
});
