import { defineStore } from 'pinia';
import { computed, ref, watch } from 'vue';
import type { AudioQuality } from '@/types/music';
import {
  echoSystem,
  type IslandEnginePreference,
  type IslandTextMode,
} from '@/native/echoSystem';
export type { IslandEnginePreference, IslandTextMode };
import {
  EQ_BAND_FREQUENCIES,
  EQ_PRESET_BANDS,
  type EqPresetId,
} from '@/constants/audioEq';
import {
  sanitizeSongEffectId,
  type SongEffectId,
} from '@/constants/songEffects';
import {
  echoPlayer,
  type OutputGainDb,
  type TransitionModeId,
} from '@/native/echoPlayer';
import { applyLocaleToDocument, resolveEffectiveLocale } from '@/i18n';

export type AppearanceMode = 'system' | 'light' | 'dark';
export type AccentThemeMode = 'dynamic' | 'apple-red';
export type AppLocale = 'system' | 'zh-CN' | 'zh-TW' | 'en';
export type LyricFontSize = 'standard' | 'large' | 'xlarge';
export type LyricRenderMode = 'karaoke' | 'line';
export type TrackTransitionFadeMs = 0 | 1500 | 3000 | 5000;
export type { OutputGainDb, TransitionModeId };
export type UpdateMirrorMode = 'auto' | 'direct';
export type UpdateChannel = 'stable' | 'beta';
export type DesktopLyricsColorPreset = 'dynamic' | 'white' | 'gold' | 'cyan';
export type DesktopLyricsStyle = 'glass' | 'clean';
export type LandscapeStageMode = 'studio' | 'mosaic' | 'coverflow';
export type AudioCacheLimitMb = 500 | 1024 | 2048 | 4096 | 0;

export type SpatialEffectSource = 'artist' | 'headphone' | 'market' | 'local' | '';
export type { SongEffectId };

export interface PersistedSettings {
  appearance: AppearanceMode;
  accentMode: AccentThemeMode;
  locale: AppLocale;
  lyricFontSize: LyricFontSize;
  lyricRenderMode: LyricRenderMode;
  quality: AudioQuality;
  songEffectId: SongEffectId;
  eqPreset: EqPresetId;
  eqBands: number[];
  spatialEffectId: string;
  spatialEffectName: string;
  spatialEffectSource: SpatialEffectSource;
  spatialEffectUrl: string;
  spatialEffectWetMix: number;
  transitionFadeMs: TrackTransitionFadeMs;
  transitionMode: TransitionModeId;
  transitionDurationMs: number;
  transitionBeatSync: boolean;
  playbackFadeInEnabled: boolean;
  playbackFadeInMs: number;
  volumeLeveling: boolean;
  volumeTargetLufs: number;
  outputGainDb: OutputGainDb;
  sleepComfortEnabled: boolean;
  lyricOffsets: Record<string, number>;
  showTranslation: boolean;
  showCoverLyricsPreview: boolean;
  showLockScreenLyrics: boolean;
  desktopLyricsEnabled: boolean;
  desktopLyricsDualLine: boolean;
  desktopLyricsFontSize: LyricFontSize;
  desktopLyricsColor: DesktopLyricsColorPreset;
  desktopLyricsStyle: DesktopLyricsStyle;
  desktopLyricsShowInApp: boolean;
  islandEngineMode: IslandEnginePreference;
  islandTextMode: IslandTextMode;
  islandFlymeTicker: boolean;
  islandOpenLyricBridge: boolean;
  islandOffsetX: number;
  islandOffsetY: number;
  islandCompactWidth: number;
  islandShowInApp: boolean;
  landscapeDefaultMode: LandscapeStageMode;
  hapticsEnabled: boolean;
  autoCheckUpdate: boolean;
  audioCacheMaxMb: AudioCacheLimitMb;
  updateMirrorMode: UpdateMirrorMode;
  updateChannel: UpdateChannel;
  customUpdateMirror: string;
}

const STORAGE_KEY = 'settings.v1';

const DEFAULTS: PersistedSettings = {
  appearance: 'system',
  accentMode: 'dynamic',
  locale: 'system',
  lyricFontSize: 'standard',
  lyricRenderMode: 'karaoke',
  quality: 'flac',
  songEffectId: 'off',
  eqPreset: 'flat',
  eqBands: Array.from({ length: EQ_BAND_FREQUENCIES.length }, () => 0),
  spatialEffectId: '',
  spatialEffectName: '',
  spatialEffectSource: '',
  spatialEffectUrl: '',
  spatialEffectWetMix: 1,
  transitionFadeMs: 1500,
  transitionMode: 'rhythm',
  transitionDurationMs: 4500,
  transitionBeatSync: false,
  playbackFadeInEnabled: true,
  playbackFadeInMs: 1600,
  volumeLeveling: false,
  volumeTargetLufs: -11,
  outputGainDb: 2.5,
  sleepComfortEnabled: true,
  lyricOffsets: {},
  showTranslation: true,
  showCoverLyricsPreview: true,
  showLockScreenLyrics: false,
  desktopLyricsEnabled: false,
  desktopLyricsDualLine: true,
  desktopLyricsFontSize: 'standard',
  desktopLyricsColor: 'dynamic',
  desktopLyricsStyle: 'glass',
  desktopLyricsShowInApp: false,
  islandEngineMode: 'auto',
  islandTextMode: 'lyric',
  islandFlymeTicker: false,
  islandOpenLyricBridge: false,
  islandOffsetX: 0,
  islandOffsetY: 0,
  islandCompactWidth: 228,
  islandShowInApp: false,
  landscapeDefaultMode: 'studio',
  hapticsEnabled: true,
  autoCheckUpdate: true,
  audioCacheMaxMb: 2048,
  updateMirrorMode: 'auto',
  updateChannel: 'stable',
  customUpdateMirror: '',
};

function sanitizeQuality(raw: unknown): AudioQuality {
  if (raw === '128' || raw === '320' || raw === 'flac' || raw === 'high') return raw;
  return DEFAULTS.quality;
}

function sanitizeFadeMs(raw: unknown): TrackTransitionFadeMs {
  const n = Number(raw);
  if (n === 0 || n === 1500 || n === 3000 || n === 5000) return n;
  return DEFAULTS.transitionFadeMs;
}

export function sanitizeTransitionMode(raw: unknown): TransitionModeId {
  if (raw === 'rhythm' || raw === 'natural' || raw === 'fade' || raw === 'gapless' || raw === 'off') {
    return raw;
  }
  return DEFAULTS.transitionMode;
}

export function sanitizeTransitionDurationMs(raw: unknown): number {
  const n = Math.round(Number(raw));
  if (!Number.isFinite(n)) return DEFAULTS.transitionDurationMs;
  if (n <= 0) return 0;
  return Math.max(1500, Math.min(10000, n));
}

export function sanitizeFadeInMs(raw: unknown): number {
  const n = Math.round(Number(raw) / 100) * 100;
  if (!Number.isFinite(n)) return DEFAULTS.playbackFadeInMs;
  return Math.max(200, Math.min(3000, n));
}

export function sanitizeTargetLufs(raw: unknown): number {
  const n = Math.round(Number(raw));
  if (!Number.isFinite(n)) return DEFAULTS.volumeTargetLufs;
  return Math.max(-24, Math.min(-8, n));
}

export function sanitizeOutputGainDb(raw: unknown): OutputGainDb {
  const n = Number(raw);
  if (n === 0 || n === 2.5 || n === 4.5 || n === 6) return n;
  return DEFAULTS.outputGainDb;
}

function sanitizeMirrorMode(raw: unknown): UpdateMirrorMode {
  return raw === 'direct' ? 'direct' : 'auto';
}

function sanitizeUpdateChannel(raw: unknown): UpdateChannel {
  return raw === 'beta' ? 'beta' : 'stable';
}

function sanitizeDesktopLyricsColor(raw: unknown): DesktopLyricsColorPreset {
  if (raw === 'white' || raw === 'gold' || raw === 'cyan' || raw === 'dynamic') return raw;
  return DEFAULTS.desktopLyricsColor;
}

function sanitizeDesktopLyricsStyle(raw: unknown): DesktopLyricsStyle {
  return raw === 'clean' ? 'clean' : 'glass';
}

export function sanitizeIslandEngineMode(raw: unknown): IslandEnginePreference {
  if (raw === 'system' || raw === 'builtin' || raw === 'off') return raw;
  return 'auto';
}

export function sanitizeIslandTextMode(raw: unknown): IslandTextMode {
  return raw === 'title' ? 'title' : 'lyric';
}

export function sanitizeIslandOffsetX(raw: unknown): number {
  const n = Math.round(Number(raw));
  return Number.isFinite(n) ? Math.max(-90, Math.min(90, n)) : 0;
}

export function sanitizeIslandOffsetY(raw: unknown): number {
  const n = Math.round(Number(raw));
  return Number.isFinite(n) ? Math.max(-16, Math.min(48, n)) : 0;
}

export function sanitizeIslandCompactWidth(raw: unknown): number {
  const n = Math.round(Number(raw));
  return Number.isFinite(n) ? Math.max(176, Math.min(300, n)) : 228;
}

function sanitizeLyricFontSize(raw: unknown): LyricFontSize {
  if (raw === 'large' || raw === 'xlarge' || raw === 'standard') return raw;
  return DEFAULTS.lyricFontSize;
}

function sanitizeLandscapeMode(raw: unknown): LandscapeStageMode {
  if (raw === 'mosaic' || raw === 'coverflow' || raw === 'studio') return raw;
  return DEFAULTS.landscapeDefaultMode;
}

function sanitizeLyricRenderMode(raw: unknown): LyricRenderMode {
  if (raw === 'line') return 'line';
  return 'karaoke';
}

export function sanitizeAudioCacheLimitMb(raw: unknown): AudioCacheLimitMb {
  const n = Number(raw);
  if (n === 0 || n === 500 || n === 1024 || n === 2048 || n === 4096) return n;
  return DEFAULTS.audioCacheMaxMb;
}

const VALID_EQ_PRESETS = new Set<string>([
  'flat',
  'pop',
  'rock',
  'classical',
  'jazz',
  'electronic',
  'metal',
  'folk',
  'vocal',
  'bass',
  'night',
  'live',
  'custom',
]);

export function sanitizeEqPreset(raw: unknown): EqPresetId {
  const s = String(raw || '').trim().toLowerCase();
  return (VALID_EQ_PRESETS.has(s) ? s : DEFAULTS.eqPreset) as EqPresetId;
}

export function sanitizeEqBands(raw: unknown, fallbackPreset: EqPresetId = 'flat'): number[] {
  if (Array.isArray(raw) && raw.length === EQ_BAND_FREQUENCIES.length) {
    return raw.map((v) => {
      const n = Number(v);
      if (!Number.isFinite(n)) return 0;
      return Math.max(-12, Math.min(12, Math.round(n * 10) / 10));
    });
  }
  const base = fallbackPreset === 'custom' ? EQ_PRESET_BANDS.flat : EQ_PRESET_BANDS[fallbackPreset] || EQ_PRESET_BANDS.flat;
  return [...base];
}

export function sanitizeSpatialSource(raw: unknown): SpatialEffectSource {
  if (raw === 'artist' || raw === 'headphone' || raw === 'market' || raw === 'local') return raw;
  return '';
}

export function sanitizeWetMix(raw: unknown): number {
  const n = Number(raw);
  if (!Number.isFinite(n)) return DEFAULTS.spatialEffectWetMix;
  return Math.max(0, Math.min(1, Math.round(n * 100) / 100));
}

export const useSettingsStore = defineStore('settings', () => {
  const appearance = ref<AppearanceMode>(DEFAULTS.appearance);
  const accentMode = ref<AccentThemeMode>(DEFAULTS.accentMode);
  const locale = ref<AppLocale>(DEFAULTS.locale);
  const lyricFontSize = ref<LyricFontSize>(DEFAULTS.lyricFontSize);
  const lyricRenderMode = ref<LyricRenderMode>(DEFAULTS.lyricRenderMode);
  const quality = ref<AudioQuality>(DEFAULTS.quality);
  const songEffectId = ref<SongEffectId>(DEFAULTS.songEffectId);
  const eqPreset = ref<EqPresetId>(DEFAULTS.eqPreset);
  const eqBands = ref<number[]>([...DEFAULTS.eqBands]);
  const spatialEffectId = ref<string>(DEFAULTS.spatialEffectId);
  const spatialEffectName = ref<string>(DEFAULTS.spatialEffectName);
  const spatialEffectSource = ref<SpatialEffectSource>(DEFAULTS.spatialEffectSource);
  const spatialEffectUrl = ref<string>(DEFAULTS.spatialEffectUrl);
  const spatialEffectWetMix = ref<number>(DEFAULTS.spatialEffectWetMix);
  const transitionFadeMs = ref<TrackTransitionFadeMs>(DEFAULTS.transitionFadeMs);
  const transitionMode = ref<TransitionModeId>(DEFAULTS.transitionMode);
  const transitionDurationMs = ref<number>(DEFAULTS.transitionDurationMs);
  const transitionBeatSync = ref<boolean>(DEFAULTS.transitionBeatSync);
  const playbackFadeInEnabled = ref<boolean>(DEFAULTS.playbackFadeInEnabled);
  const playbackFadeInMs = ref<number>(DEFAULTS.playbackFadeInMs);
  const volumeLeveling = ref<boolean>(DEFAULTS.volumeLeveling);
  const volumeTargetLufs = ref<number>(DEFAULTS.volumeTargetLufs);
  const outputGainDb = ref<OutputGainDb>(DEFAULTS.outputGainDb);
  const sleepComfortEnabled = ref<boolean>(DEFAULTS.sleepComfortEnabled);
  const lyricOffsets = ref<Record<string, number>>({});
  const showTranslation = ref<boolean>(DEFAULTS.showTranslation);
  const showCoverLyricsPreview = ref<boolean>(DEFAULTS.showCoverLyricsPreview);
  const showLockScreenLyrics = ref<boolean>(DEFAULTS.showLockScreenLyrics);
  const desktopLyricsEnabled = ref<boolean>(DEFAULTS.desktopLyricsEnabled);
  const desktopLyricsDualLine = ref<boolean>(DEFAULTS.desktopLyricsDualLine);
  const desktopLyricsFontSize = ref<LyricFontSize>(DEFAULTS.desktopLyricsFontSize);
  const desktopLyricsColor = ref<DesktopLyricsColorPreset>(DEFAULTS.desktopLyricsColor);
  const desktopLyricsStyle = ref<DesktopLyricsStyle>(DEFAULTS.desktopLyricsStyle);
  const desktopLyricsShowInApp = ref<boolean>(DEFAULTS.desktopLyricsShowInApp);
  const islandEngineMode = ref<IslandEnginePreference>(DEFAULTS.islandEngineMode);
  const islandTextMode = ref<IslandTextMode>(DEFAULTS.islandTextMode);
  const islandFlymeTicker = ref<boolean>(DEFAULTS.islandFlymeTicker);
  const islandOpenLyricBridge = ref<boolean>(DEFAULTS.islandOpenLyricBridge);
  const islandOffsetX = ref<number>(DEFAULTS.islandOffsetX);
  const islandOffsetY = ref<number>(DEFAULTS.islandOffsetY);
  const islandCompactWidth = ref<number>(DEFAULTS.islandCompactWidth);
  const islandShowInApp = ref<boolean>(DEFAULTS.islandShowInApp);
  const landscapeDefaultMode = ref<LandscapeStageMode>(DEFAULTS.landscapeDefaultMode);
  const hapticsEnabled = ref<boolean>(DEFAULTS.hapticsEnabled);
  const autoCheckUpdate = ref<boolean>(DEFAULTS.autoCheckUpdate);
  const audioCacheMaxMb = ref<AudioCacheLimitMb>(DEFAULTS.audioCacheMaxMb);
  const updateMirrorMode = ref<UpdateMirrorMode>(DEFAULTS.updateMirrorMode);
  const updateChannel = ref<UpdateChannel>(DEFAULTS.updateChannel);
  const customUpdateMirror = ref<string>(DEFAULTS.customUpdateMirror);

  const systemPrefersDark = ref<boolean>(
    typeof window !== 'undefined' && window.matchMedia?.('(prefers-color-scheme: dark)').matches,
  );

  if (typeof window !== 'undefined' && window.matchMedia) {
    const mq = window.matchMedia('(prefers-color-scheme: dark)');
    mq.addEventListener?.('change', (ev) => {
      systemPrefersDark.value = ev.matches;
    });
  }

  const isDark = computed(() => {
    if (appearance.value === 'dark') return true;
    if (appearance.value === 'light') return false;
    return systemPrefersDark.value;
  });

  function applyThemeClass(forceDarkStatusBar = false) {
    if (typeof document === 'undefined') return;
    document.documentElement.classList.toggle('dark', isDark.value);
    void echoSystem.setStatusBarStyle(!isDark.value && !forceDarkStatusBar);
  }

  watch(isDark, () => applyThemeClass(), { immediate: true });
  watch(
    locale,
    (loc) => {
      applyLocaleToDocument(resolveEffectiveLocale(loc));
    },
    { immediate: true },
  );
  function pushTransitionConfigToNative() {
    if (typeof echoPlayer.setTransitionConfig === 'function') {
      void echoPlayer.setTransitionConfig({
        mode: transitionMode.value,
        durationMs: transitionDurationMs.value,
        beatSync: transitionBeatSync.value,
        fadeInEnabled: playbackFadeInEnabled.value,
        fadeInMs: sanitizeFadeInMs(playbackFadeInMs.value),
      });
    } else {
      void echoPlayer.setTransitionFadeMs?.(transitionDurationMs.value);
    }
  }

  function pushLoudnessConfigToNative() {
    if (typeof echoPlayer.setLoudnessConfig === 'function') {
      void echoPlayer.setLoudnessConfig({
        enabled: volumeLeveling.value,
        targetLufs: sanitizeTargetLufs(volumeTargetLufs.value),
      });
    } else {
      void echoPlayer.setVolumeLeveling?.(volumeLeveling.value);
    }
  }

  function syncEqToNative() {
    if (eqPreset.value === 'custom') {
      void echoPlayer.setEqBands?.(eqBands.value);
    } else {
      void echoPlayer.setEqPreset(eqPreset.value);
    }
  }

  function applyEqPreset(preset: Exclude<EqPresetId, 'custom'>) {
    const clean = sanitizeEqPreset(preset) as Exclude<EqPresetId, 'custom'>;
    eqPreset.value = clean;
    eqBands.value = [...(EQ_PRESET_BANDS[clean] || EQ_PRESET_BANDS.flat)];
  }

  function setEqBandGain(index: number, gainDb: number) {
    if (index < 0 || index >= EQ_BAND_FREQUENCIES.length) return;
    const clamped = Math.max(-12, Math.min(12, Math.round(Number(gainDb) * 10) / 10));
    const next = [...eqBands.value];
    next[index] = Number.isFinite(clamped) ? clamped : 0;
    eqBands.value = next;
    eqPreset.value = 'custom';
    void echoPlayer.setEqBands?.(next);
  }

  function resetEq() {
    applyEqPreset('flat');
  }

  function setSpatialEffectState(payload: {
    id: string;
    name: string;
    source: 'artist' | 'headphone' | 'market' | 'local';
    url?: string;
  }) {
    spatialEffectId.value = payload.id;
    spatialEffectName.value = payload.name;
    spatialEffectSource.value = payload.source;
    spatialEffectUrl.value = payload.url || '';
  }

  function clearSpatialEffectState() {
    spatialEffectId.value = '';
    spatialEffectName.value = '';
    spatialEffectSource.value = '';
    spatialEffectUrl.value = '';
    void echoPlayer.clearSpatialEffect?.();
  }

  watch(eqPreset, (preset) => {
    if (preset === 'custom') {
      void echoPlayer.setEqBands?.(eqBands.value);
    } else {
      eqBands.value = [...(EQ_PRESET_BANDS[preset] || EQ_PRESET_BANDS.flat)];
      void echoPlayer.setEqPreset(preset);
    }
  });
  watch(spatialEffectWetMix, (wetMix) => {
    if (!hydrated || !spatialEffectId.value) return;
    void echoPlayer.setSpatialEffectWetMix?.(sanitizeWetMix(wetMix));
  });
  watch(transitionFadeMs, (ms) => {
    if (ms === 0 && transitionMode.value !== 'off') {
      transitionMode.value = 'off';
    } else if (ms > 0) {
      transitionDurationMs.value = ms;
    }
    void echoPlayer.setTransitionFadeMs(ms);
  });
  watch([transitionMode, transitionDurationMs, transitionBeatSync, playbackFadeInEnabled, playbackFadeInMs], () => {
    pushTransitionConfigToNative();
  });
  watch([volumeLeveling, volumeTargetLufs], () => {
    pushLoudnessConfigToNative();
  });
  watch(outputGainDb, (gainDb) => {
    void echoPlayer.setOutputGainDb?.(sanitizeOutputGainDb(gainDb));
  });
  watch(showLockScreenLyrics, (enabled) => {
    if (!enabled) void echoPlayer.setLiveLyric('');
  });
  watch(
    hapticsEnabled,
    (enabled) => {
      void echoSystem.setHapticsEnabled?.(enabled);
    },
    { immediate: true },
  );
  watch(audioCacheMaxMb, (mb) => {
    void echoPlayer.setAudioCacheMaxMb(sanitizeAudioCacheLimitMb(mb));
  });

  function getLyricOffset(trackKey: string): number {
    if (!trackKey) return 0;
    return Number(lyricOffsets.value[trackKey] || 0);
  }

  function adjustLyricOffset(trackKey: string, deltaMs: number): number {
    if (!trackKey) return 0;
    const prev = getLyricOffset(trackKey);
    const next = Math.max(-10000, Math.min(10000, Math.round((prev + deltaMs) / 100) * 100));
    const copy = { ...lyricOffsets.value };
    if (next === 0) {
      delete copy[trackKey];
    } else {
      copy[trackKey] = next;
    }
    const keys = Object.keys(copy);
    if (keys.length > 200) {
      for (const k of keys.slice(0, keys.length - 200)) {
        delete copy[k];
      }
    }
    lyricOffsets.value = copy;
    return next;
  }

  function resetLyricOffset(trackKey: string): void {
    if (!trackKey || lyricOffsets.value[trackKey] === undefined) return;
    const copy = { ...lyricOffsets.value };
    delete copy[trackKey];
    lyricOffsets.value = copy;
  }

  let hydrated = false;

  async function hydrate() {
    const saved = await echoSystem.kvGetJson<Partial<PersistedSettings>>(STORAGE_KEY, {});
    appearance.value = saved.appearance ?? DEFAULTS.appearance;
    accentMode.value = saved.accentMode ?? DEFAULTS.accentMode;
    locale.value = saved.locale ?? DEFAULTS.locale;
    lyricFontSize.value = saved.lyricFontSize ?? DEFAULTS.lyricFontSize;
    lyricRenderMode.value = sanitizeLyricRenderMode(saved.lyricRenderMode);
    quality.value = sanitizeQuality(saved.quality);
    songEffectId.value = sanitizeSongEffectId(saved.songEffectId);
    eqPreset.value = sanitizeEqPreset(saved.eqPreset);
    eqBands.value = sanitizeEqBands(saved.eqBands, eqPreset.value);
    spatialEffectId.value = typeof saved.spatialEffectId === 'string' ? saved.spatialEffectId.trim() : '';
    spatialEffectName.value = typeof saved.spatialEffectName === 'string' ? saved.spatialEffectName.trim() : '';
    spatialEffectSource.value = sanitizeSpatialSource(saved.spatialEffectSource);
    spatialEffectUrl.value = typeof saved.spatialEffectUrl === 'string' ? saved.spatialEffectUrl.trim() : '';
    spatialEffectWetMix.value = sanitizeWetMix(saved.spatialEffectWetMix);
    transitionFadeMs.value = sanitizeFadeMs(saved.transitionFadeMs);
    if (saved.transitionMode !== undefined) {
      transitionMode.value = sanitizeTransitionMode(saved.transitionMode);
      transitionDurationMs.value = sanitizeTransitionDurationMs(saved.transitionDurationMs);
    } else if (saved.transitionFadeMs !== undefined) {
      transitionMode.value = transitionFadeMs.value === 0 ? 'off' : 'rhythm';
      transitionDurationMs.value = transitionFadeMs.value === 0 ? 0 : Math.max(2500, transitionFadeMs.value);
    } else {
      transitionMode.value = DEFAULTS.transitionMode;
      transitionDurationMs.value = DEFAULTS.transitionDurationMs;
    }
    transitionBeatSync.value = saved.transitionBeatSync ?? DEFAULTS.transitionBeatSync;
    playbackFadeInEnabled.value = saved.playbackFadeInEnabled ?? DEFAULTS.playbackFadeInEnabled;
    playbackFadeInMs.value = sanitizeFadeInMs(saved.playbackFadeInMs);
    volumeLeveling.value = saved.volumeLeveling ?? DEFAULTS.volumeLeveling;
    volumeTargetLufs.value = sanitizeTargetLufs(saved.volumeTargetLufs);
    outputGainDb.value = sanitizeOutputGainDb(saved.outputGainDb);
    sleepComfortEnabled.value = saved.sleepComfortEnabled ?? DEFAULTS.sleepComfortEnabled;
    lyricOffsets.value =
      saved.lyricOffsets && typeof saved.lyricOffsets === 'object' ? { ...saved.lyricOffsets } : {};
    showTranslation.value = saved.showTranslation ?? DEFAULTS.showTranslation;
    showCoverLyricsPreview.value = saved.showCoverLyricsPreview ?? DEFAULTS.showCoverLyricsPreview;
    showLockScreenLyrics.value = saved.showLockScreenLyrics ?? DEFAULTS.showLockScreenLyrics;
    desktopLyricsEnabled.value = saved.desktopLyricsEnabled ?? DEFAULTS.desktopLyricsEnabled;
    desktopLyricsDualLine.value = saved.desktopLyricsDualLine ?? DEFAULTS.desktopLyricsDualLine;
    desktopLyricsFontSize.value = sanitizeLyricFontSize(saved.desktopLyricsFontSize);
    desktopLyricsColor.value = sanitizeDesktopLyricsColor(saved.desktopLyricsColor);
    desktopLyricsStyle.value = sanitizeDesktopLyricsStyle(saved.desktopLyricsStyle);
    desktopLyricsShowInApp.value = saved.desktopLyricsShowInApp ?? DEFAULTS.desktopLyricsShowInApp;
    islandEngineMode.value = sanitizeIslandEngineMode(saved.islandEngineMode);
    islandTextMode.value = sanitizeIslandTextMode(saved.islandTextMode);
    islandFlymeTicker.value = saved.islandFlymeTicker ?? DEFAULTS.islandFlymeTicker;
    islandOpenLyricBridge.value = saved.islandOpenLyricBridge ?? DEFAULTS.islandOpenLyricBridge;
    islandOffsetX.value = sanitizeIslandOffsetX(saved.islandOffsetX);
    islandOffsetY.value = sanitizeIslandOffsetY(saved.islandOffsetY);
    islandCompactWidth.value = sanitizeIslandCompactWidth(saved.islandCompactWidth);
    islandShowInApp.value = saved.islandShowInApp ?? DEFAULTS.islandShowInApp;
    landscapeDefaultMode.value = sanitizeLandscapeMode(saved.landscapeDefaultMode);
    hapticsEnabled.value = typeof saved.hapticsEnabled === 'boolean' ? saved.hapticsEnabled : DEFAULTS.hapticsEnabled;
    autoCheckUpdate.value = saved.autoCheckUpdate ?? DEFAULTS.autoCheckUpdate;
    audioCacheMaxMb.value = sanitizeAudioCacheLimitMb(saved.audioCacheMaxMb);
    updateMirrorMode.value = sanitizeMirrorMode(saved.updateMirrorMode);
    updateChannel.value = sanitizeUpdateChannel(saved.updateChannel);
    customUpdateMirror.value = typeof saved.customUpdateMirror === 'string' ? saved.customUpdateMirror.trim() : '';
    hydrated = true;
    applyThemeClass();
    applyLocaleToDocument(resolveEffectiveLocale(locale.value));
    void echoSystem.setHapticsEnabled?.(hapticsEnabled.value);
    syncEqToNative();
    if (spatialEffectId.value && spatialEffectSource.value) {
      void echoPlayer.applySpatialEffect?.({
        id: spatialEffectId.value,
        name: spatialEffectName.value || spatialEffectId.value,
        source: spatialEffectSource.value,
        url: spatialEffectUrl.value || undefined,
        wetMix: spatialEffectWetMix.value,
      });
    }
    pushTransitionConfigToNative();
    pushLoudnessConfigToNative();
    void echoPlayer.setOutputGainDb?.(sanitizeOutputGainDb(outputGainDb.value));
    void echoPlayer.setAudioCacheMaxMb(audioCacheMaxMb.value);
    void echoSystem.setDesktopLyricsConfig?.({
      enabled: desktopLyricsEnabled.value,
      dualLine: desktopLyricsDualLine.value,
      fontSize: desktopLyricsFontSize.value,
      colorPreset: desktopLyricsColor.value,
      style: desktopLyricsStyle.value,
      showInForeground: desktopLyricsShowInApp.value,
    });
    void echoSystem.setLiveIslandConfig?.({
      enginePreference: islandEngineMode.value,
      textMode: islandTextMode.value,
      flymeTickerEnabled: islandFlymeTicker.value,
      openLyricBridgeEnabled: islandOpenLyricBridge.value,
    });
    void echoSystem.setDynamicIslandConfig?.({
      offsetX: islandOffsetX.value,
      offsetY: islandOffsetY.value,
      compactWidthDp: islandCompactWidth.value,
      showInApp: islandShowInApp.value,
    });
  }

  async function persist() {
    if (!hydrated) return;
    await echoSystem.kvSetJson(STORAGE_KEY, exportSnapshot());
  }

  watch(
    [
      appearance,
      accentMode,
      locale,
      lyricFontSize,
      lyricRenderMode,
      quality,
      songEffectId,
      eqPreset,
      eqBands,
      spatialEffectId,
      spatialEffectName,
      spatialEffectSource,
      spatialEffectUrl,
      spatialEffectWetMix,
      transitionFadeMs,
      transitionMode,
      transitionDurationMs,
      transitionBeatSync,
      playbackFadeInEnabled,
      playbackFadeInMs,
      volumeLeveling,
      volumeTargetLufs,
      outputGainDb,
      sleepComfortEnabled,
      lyricOffsets,
      showTranslation,
      showCoverLyricsPreview,
      showLockScreenLyrics,
      desktopLyricsEnabled,
      desktopLyricsDualLine,
      desktopLyricsFontSize,
      desktopLyricsColor,
      desktopLyricsStyle,
      desktopLyricsShowInApp,
      islandEngineMode,
      islandTextMode,
      islandFlymeTicker,
      islandOpenLyricBridge,
      islandOffsetX,
      islandOffsetY,
      islandCompactWidth,
      islandShowInApp,
      landscapeDefaultMode,
      hapticsEnabled,
      autoCheckUpdate,
      audioCacheMaxMb,
      updateMirrorMode,
      updateChannel,
      customUpdateMirror,
    ],
    () => {
      void persist();
    },
    { deep: true },
  );

  watch(
    [
      desktopLyricsEnabled,
      desktopLyricsDualLine,
      desktopLyricsFontSize,
      desktopLyricsColor,
      desktopLyricsStyle,
      desktopLyricsShowInApp,
    ],
    () => {
      if (!hydrated) return;
      void echoSystem.setDesktopLyricsConfig?.({
        enabled: desktopLyricsEnabled.value,
        dualLine: desktopLyricsDualLine.value,
        fontSize: desktopLyricsFontSize.value,
        colorPreset: desktopLyricsColor.value,
        style: desktopLyricsStyle.value,
        showInForeground: desktopLyricsShowInApp.value,
      });
    },
  );

  watch(
    [islandEngineMode, islandTextMode, islandFlymeTicker, islandOpenLyricBridge],
    () => {
      if (!hydrated) return;
      void echoSystem.setLiveIslandConfig?.({
        enginePreference: islandEngineMode.value,
        textMode: islandTextMode.value,
        flymeTickerEnabled: islandFlymeTicker.value,
        openLyricBridgeEnabled: islandOpenLyricBridge.value,
      });
    },
  );

  watch(
    [islandOffsetX, islandOffsetY, islandCompactWidth, islandShowInApp],
    () => {
      if (!hydrated) return;
      void echoSystem.setDynamicIslandConfig?.({
        offsetX: sanitizeIslandOffsetX(islandOffsetX.value),
        offsetY: sanitizeIslandOffsetY(islandOffsetY.value),
        compactWidthDp: sanitizeIslandCompactWidth(islandCompactWidth.value),
        showInApp: islandShowInApp.value,
      });
    },
  );

  function exportSnapshot(): PersistedSettings {
    return {
      appearance: appearance.value,
      accentMode: accentMode.value,
      locale: locale.value,
      lyricFontSize: lyricFontSize.value,
      lyricRenderMode: lyricRenderMode.value,
      quality: quality.value,
      songEffectId: sanitizeSongEffectId(songEffectId.value),
      eqPreset: eqPreset.value,
      eqBands: [...eqBands.value],
      spatialEffectId: spatialEffectId.value,
      spatialEffectName: spatialEffectName.value,
      spatialEffectSource: spatialEffectSource.value,
      spatialEffectUrl: spatialEffectUrl.value,
      spatialEffectWetMix: sanitizeWetMix(spatialEffectWetMix.value),
      transitionFadeMs: transitionFadeMs.value,
      transitionMode: transitionMode.value,
      transitionDurationMs: sanitizeTransitionDurationMs(transitionDurationMs.value),
      transitionBeatSync: transitionBeatSync.value,
      playbackFadeInEnabled: playbackFadeInEnabled.value,
      playbackFadeInMs: sanitizeFadeInMs(playbackFadeInMs.value),
      volumeLeveling: volumeLeveling.value,
      volumeTargetLufs: sanitizeTargetLufs(volumeTargetLufs.value),
      outputGainDb: sanitizeOutputGainDb(outputGainDb.value),
      sleepComfortEnabled: sleepComfortEnabled.value,
      lyricOffsets: { ...lyricOffsets.value },
      showTranslation: showTranslation.value,
      showCoverLyricsPreview: showCoverLyricsPreview.value,
      showLockScreenLyrics: showLockScreenLyrics.value,
      desktopLyricsEnabled: desktopLyricsEnabled.value,
      desktopLyricsDualLine: desktopLyricsDualLine.value,
      desktopLyricsFontSize: desktopLyricsFontSize.value,
      desktopLyricsColor: desktopLyricsColor.value,
      desktopLyricsStyle: desktopLyricsStyle.value,
      desktopLyricsShowInApp: desktopLyricsShowInApp.value,
      islandEngineMode: islandEngineMode.value,
      islandTextMode: islandTextMode.value,
      islandFlymeTicker: islandFlymeTicker.value,
      islandOpenLyricBridge: islandOpenLyricBridge.value,
      islandOffsetX: sanitizeIslandOffsetX(islandOffsetX.value),
      islandOffsetY: sanitizeIslandOffsetY(islandOffsetY.value),
      islandCompactWidth: sanitizeIslandCompactWidth(islandCompactWidth.value),
      islandShowInApp: islandShowInApp.value,
      landscapeDefaultMode: landscapeDefaultMode.value,
      hapticsEnabled: hapticsEnabled.value,
      autoCheckUpdate: autoCheckUpdate.value,
      audioCacheMaxMb: sanitizeAudioCacheLimitMb(audioCacheMaxMb.value),
      updateMirrorMode: updateMirrorMode.value,
      updateChannel: updateChannel.value,
      customUpdateMirror: customUpdateMirror.value.trim(),
    };
  }

  async function importSnapshot(saved: Partial<PersistedSettings>) {
    if (saved.appearance) appearance.value = saved.appearance;
    if (saved.accentMode) accentMode.value = saved.accentMode;
    if (saved.locale) locale.value = saved.locale;
    if (saved.lyricFontSize) lyricFontSize.value = saved.lyricFontSize;
    if (saved.lyricRenderMode) lyricRenderMode.value = sanitizeLyricRenderMode(saved.lyricRenderMode);
    if (saved.quality) quality.value = sanitizeQuality(saved.quality);
    if (saved.songEffectId !== undefined) songEffectId.value = sanitizeSongEffectId(saved.songEffectId);
    if (saved.eqPreset) eqPreset.value = sanitizeEqPreset(saved.eqPreset);
    if (saved.eqBands !== undefined || saved.eqPreset) {
      eqBands.value = sanitizeEqBands(saved.eqBands, eqPreset.value);
    }
    if (typeof saved.spatialEffectId === 'string') spatialEffectId.value = saved.spatialEffectId.trim();
    if (typeof saved.spatialEffectName === 'string') spatialEffectName.value = saved.spatialEffectName.trim();
    if (saved.spatialEffectSource !== undefined) {
      spatialEffectSource.value = sanitizeSpatialSource(saved.spatialEffectSource);
    }
    if (typeof saved.spatialEffectUrl === 'string') spatialEffectUrl.value = saved.spatialEffectUrl.trim();
    if (saved.spatialEffectWetMix !== undefined) spatialEffectWetMix.value = sanitizeWetMix(saved.spatialEffectWetMix);
    if (saved.transitionFadeMs !== undefined) transitionFadeMs.value = sanitizeFadeMs(saved.transitionFadeMs);
    if (saved.transitionMode !== undefined) {
      transitionMode.value = sanitizeTransitionMode(saved.transitionMode);
    } else if (saved.transitionFadeMs !== undefined) {
      transitionMode.value = transitionFadeMs.value === 0 ? 'off' : 'rhythm';
    }
    if (saved.transitionDurationMs !== undefined) {
      transitionDurationMs.value = sanitizeTransitionDurationMs(saved.transitionDurationMs);
    }
    if (typeof saved.transitionBeatSync === 'boolean') transitionBeatSync.value = saved.transitionBeatSync;
    if (typeof saved.playbackFadeInEnabled === 'boolean') playbackFadeInEnabled.value = saved.playbackFadeInEnabled;
    if (saved.playbackFadeInMs !== undefined) playbackFadeInMs.value = sanitizeFadeInMs(saved.playbackFadeInMs);
    if (typeof saved.volumeLeveling === 'boolean') volumeLeveling.value = saved.volumeLeveling;
    if (saved.volumeTargetLufs !== undefined) volumeTargetLufs.value = sanitizeTargetLufs(saved.volumeTargetLufs);
    if (saved.outputGainDb !== undefined) outputGainDb.value = sanitizeOutputGainDb(saved.outputGainDb);
    if (typeof saved.sleepComfortEnabled === 'boolean') sleepComfortEnabled.value = saved.sleepComfortEnabled;
    if (saved.lyricOffsets && typeof saved.lyricOffsets === 'object') {
      lyricOffsets.value = { ...saved.lyricOffsets };
    }
    if (typeof saved.showTranslation === 'boolean') showTranslation.value = saved.showTranslation;
    if (typeof saved.showCoverLyricsPreview === 'boolean') showCoverLyricsPreview.value = saved.showCoverLyricsPreview;
    if (typeof saved.showLockScreenLyrics === 'boolean') showLockScreenLyrics.value = saved.showLockScreenLyrics;
    if (typeof saved.desktopLyricsEnabled === 'boolean') desktopLyricsEnabled.value = saved.desktopLyricsEnabled;
    if (typeof saved.desktopLyricsDualLine === 'boolean') desktopLyricsDualLine.value = saved.desktopLyricsDualLine;
    if (saved.desktopLyricsFontSize !== undefined) {
      desktopLyricsFontSize.value = sanitizeLyricFontSize(saved.desktopLyricsFontSize);
    }
    if (saved.desktopLyricsColor !== undefined) {
      desktopLyricsColor.value = sanitizeDesktopLyricsColor(saved.desktopLyricsColor);
    }
    if (saved.desktopLyricsStyle !== undefined) {
      desktopLyricsStyle.value = sanitizeDesktopLyricsStyle(saved.desktopLyricsStyle);
    }
    if (typeof saved.desktopLyricsShowInApp === 'boolean') {
      desktopLyricsShowInApp.value = saved.desktopLyricsShowInApp;
    }
    if (saved.islandEngineMode !== undefined) {
      islandEngineMode.value = sanitizeIslandEngineMode(saved.islandEngineMode);
    }
    if (saved.islandTextMode !== undefined) {
      islandTextMode.value = sanitizeIslandTextMode(saved.islandTextMode);
    }
    if (typeof saved.islandFlymeTicker === 'boolean') {
      islandFlymeTicker.value = saved.islandFlymeTicker;
    }
    if (typeof saved.islandOpenLyricBridge === 'boolean') {
      islandOpenLyricBridge.value = saved.islandOpenLyricBridge;
    }
    if (saved.islandOffsetX !== undefined) {
      islandOffsetX.value = sanitizeIslandOffsetX(saved.islandOffsetX);
    }
    if (saved.islandOffsetY !== undefined) {
      islandOffsetY.value = sanitizeIslandOffsetY(saved.islandOffsetY);
    }
    if (saved.islandCompactWidth !== undefined) {
      islandCompactWidth.value = sanitizeIslandCompactWidth(saved.islandCompactWidth);
    }
    if (typeof saved.islandShowInApp === 'boolean') {
      islandShowInApp.value = saved.islandShowInApp;
    }
    if (saved.landscapeDefaultMode !== undefined) {
      landscapeDefaultMode.value = sanitizeLandscapeMode(saved.landscapeDefaultMode);
    }
    if (typeof saved.hapticsEnabled === 'boolean') hapticsEnabled.value = saved.hapticsEnabled;
    if (typeof saved.autoCheckUpdate === 'boolean') autoCheckUpdate.value = saved.autoCheckUpdate;
    if (saved.audioCacheMaxMb !== undefined) {
      audioCacheMaxMb.value = sanitizeAudioCacheLimitMb(saved.audioCacheMaxMb);
    }
    if (saved.updateMirrorMode !== undefined) updateMirrorMode.value = sanitizeMirrorMode(saved.updateMirrorMode);
    if (saved.updateChannel !== undefined) updateChannel.value = sanitizeUpdateChannel(saved.updateChannel);
    if (typeof saved.customUpdateMirror === 'string') customUpdateMirror.value = saved.customUpdateMirror.trim();
    applyThemeClass();
    applyLocaleToDocument(resolveEffectiveLocale(locale.value));
    void echoSystem.setHapticsEnabled?.(hapticsEnabled.value);
    syncEqToNative();
    if (spatialEffectId.value && spatialEffectSource.value) {
      void echoPlayer.applySpatialEffect?.({
        id: spatialEffectId.value,
        name: spatialEffectName.value || spatialEffectId.value,
        source: spatialEffectSource.value,
        url: spatialEffectUrl.value || undefined,
        wetMix: spatialEffectWetMix.value,
      });
    } else {
      void echoPlayer.clearSpatialEffect?.();
    }
    pushTransitionConfigToNative();
    pushLoudnessConfigToNative();
    void echoPlayer.setOutputGainDb?.(sanitizeOutputGainDb(outputGainDb.value));
    void echoPlayer.setAudioCacheMaxMb(audioCacheMaxMb.value);
    void echoSystem.setDesktopLyricsConfig?.({
      enabled: desktopLyricsEnabled.value,
      dualLine: desktopLyricsDualLine.value,
      fontSize: desktopLyricsFontSize.value,
      colorPreset: desktopLyricsColor.value,
      style: desktopLyricsStyle.value,
      showInForeground: desktopLyricsShowInApp.value,
    });
    void echoSystem.setLiveIslandConfig?.({
      enginePreference: islandEngineMode.value,
      textMode: islandTextMode.value,
      flymeTickerEnabled: islandFlymeTicker.value,
      openLyricBridgeEnabled: islandOpenLyricBridge.value,
    });
    void echoSystem.setDynamicIslandConfig?.({
      offsetX: islandOffsetX.value,
      offsetY: islandOffsetY.value,
      compactWidthDp: islandCompactWidth.value,
      showInApp: islandShowInApp.value,
    });
    await echoSystem.kvSetJson(STORAGE_KEY, exportSnapshot());
  }

  return {
    appearance,
    accentMode,
    locale,
    lyricFontSize,
    lyricRenderMode,
    quality,
    songEffectId,
    eqPreset,
    eqBands,
    spatialEffectId,
    spatialEffectName,
    spatialEffectSource,
    spatialEffectUrl,
    spatialEffectWetMix,
    applyEqPreset,
    setEqBandGain,
    resetEq,
    syncEqToNative,
    setSpatialEffectState,
    clearSpatialEffectState,
    transitionFadeMs,
    transitionMode,
    transitionDurationMs,
    transitionBeatSync,
    playbackFadeInEnabled,
    playbackFadeInMs,
    volumeLeveling,
    volumeTargetLufs,
    outputGainDb,
    sleepComfortEnabled,
    pushTransitionConfigToNative,
    pushLoudnessConfigToNative,
    lyricOffsets,
    showTranslation,
    showCoverLyricsPreview,
    showLockScreenLyrics,
    desktopLyricsEnabled,
    desktopLyricsDualLine,
    desktopLyricsFontSize,
    desktopLyricsColor,
    desktopLyricsStyle,
    desktopLyricsShowInApp,
    islandEngineMode,
    islandTextMode,
    islandFlymeTicker,
    islandOpenLyricBridge,
    islandOffsetX,
    islandOffsetY,
    islandCompactWidth,
    islandShowInApp,
    landscapeDefaultMode,
    hapticsEnabled,
    autoCheckUpdate,
    audioCacheMaxMb,
    updateMirrorMode,
    updateChannel,
    customUpdateMirror,
    isDark,
    applyThemeClass,
    getLyricOffset,
    adjustLyricOffset,
    resetLyricOffset,
    hydrate,
    exportSnapshot,
    importSnapshot,
  };
});
