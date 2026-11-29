import { defineStore } from 'pinia';
import { computed, ref, watch } from 'vue';
import type { AudioQuality } from '@/types/music';
import type { EqPresetId } from '@/native/echoPlayer';
import { echoSystem } from '@/native/echoSystem';
import { echoPlayer } from '@/native/echoPlayer';
import { applyLocaleToDocument, resolveEffectiveLocale } from '@/i18n';

export type AppearanceMode = 'system' | 'light' | 'dark';
export type AccentThemeMode = 'dynamic' | 'apple-red';
export type AppLocale = 'system' | 'zh-CN' | 'zh-TW' | 'en';
export type LyricFontSize = 'standard' | 'large' | 'xlarge';
export type LyricRenderMode = 'karaoke' | 'line' | 'folia';
export type TrackTransitionFadeMs = 0 | 1500 | 3000 | 5000;
export type UpdateMirrorMode = 'auto' | 'direct';
export type UpdateChannel = 'stable' | 'beta';
export type DesktopLyricsColorPreset = 'dynamic' | 'white' | 'gold' | 'cyan';
export type LandscapeStageMode = 'studio' | 'mosaic' | 'coverflow';
export type AudioCacheLimitMb = 500 | 1024 | 2048 | 4096 | 0;

export interface PersistedSettings {
  appearance: AppearanceMode;
  accentMode: AccentThemeMode;
  locale: AppLocale;
  lyricFontSize: LyricFontSize;
  lyricRenderMode: LyricRenderMode;
  quality: AudioQuality;
  eqPreset: EqPresetId;
  transitionFadeMs: TrackTransitionFadeMs;
  volumeLeveling: boolean;
  lyricOffsets: Record<string, number>;
  showTranslation: boolean;
  showCoverLyricsPreview: boolean;
  showLockScreenLyrics: boolean;
  customLockScreen: boolean;
  desktopLyricsEnabled: boolean;
  desktopLyricsDualLine: boolean;
  desktopLyricsFontSize: LyricFontSize;
  desktopLyricsColor: DesktopLyricsColorPreset;
  landscapeDefaultMode: LandscapeStageMode;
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
  eqPreset: 'flat',
  transitionFadeMs: 1500,
  volumeLeveling: false,
  lyricOffsets: {},
  showTranslation: true,
  showCoverLyricsPreview: true,
  showLockScreenLyrics: false,
  customLockScreen: false,
  desktopLyricsEnabled: false,
  desktopLyricsDualLine: true,
  desktopLyricsFontSize: 'standard',
  desktopLyricsColor: 'dynamic',
  landscapeDefaultMode: 'studio',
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

function sanitizeLyricFontSize(raw: unknown): LyricFontSize {
  if (raw === 'large' || raw === 'xlarge' || raw === 'standard') return raw;
  return DEFAULTS.lyricFontSize;
}

function sanitizeLandscapeMode(raw: unknown): LandscapeStageMode {
  if (raw === 'mosaic' || raw === 'coverflow' || raw === 'studio') return raw;
  return DEFAULTS.landscapeDefaultMode;
}

function sanitizeLyricRenderMode(raw: unknown): LyricRenderMode {
  if (raw === 'line' || raw === 'folia') return raw;
  return 'karaoke';
}

export function sanitizeAudioCacheLimitMb(raw: unknown): AudioCacheLimitMb {
  const n = Number(raw);
  if (n === 0 || n === 500 || n === 1024 || n === 2048 || n === 4096) return n;
  return DEFAULTS.audioCacheMaxMb;
}

export const useSettingsStore = defineStore('settings', () => {
  const appearance = ref<AppearanceMode>(DEFAULTS.appearance);
  const accentMode = ref<AccentThemeMode>(DEFAULTS.accentMode);
  const locale = ref<AppLocale>(DEFAULTS.locale);
  const lyricFontSize = ref<LyricFontSize>(DEFAULTS.lyricFontSize);
  const lyricRenderMode = ref<LyricRenderMode>(DEFAULTS.lyricRenderMode);
  const quality = ref<AudioQuality>(DEFAULTS.quality);
  const eqPreset = ref<EqPresetId>(DEFAULTS.eqPreset);
  const transitionFadeMs = ref<TrackTransitionFadeMs>(DEFAULTS.transitionFadeMs);
  const volumeLeveling = ref<boolean>(DEFAULTS.volumeLeveling);
  const lyricOffsets = ref<Record<string, number>>({});
  const showTranslation = ref<boolean>(DEFAULTS.showTranslation);
  const showCoverLyricsPreview = ref<boolean>(DEFAULTS.showCoverLyricsPreview);
  const showLockScreenLyrics = ref<boolean>(DEFAULTS.showLockScreenLyrics);
  const customLockScreen = ref<boolean>(DEFAULTS.customLockScreen);
  const desktopLyricsEnabled = ref<boolean>(DEFAULTS.desktopLyricsEnabled);
  const desktopLyricsDualLine = ref<boolean>(DEFAULTS.desktopLyricsDualLine);
  const desktopLyricsFontSize = ref<LyricFontSize>(DEFAULTS.desktopLyricsFontSize);
  const desktopLyricsColor = ref<DesktopLyricsColorPreset>(DEFAULTS.desktopLyricsColor);
  const landscapeDefaultMode = ref<LandscapeStageMode>(DEFAULTS.landscapeDefaultMode);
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
  watch(eqPreset, (preset) => {
    void echoPlayer.setEqPreset(preset);
  });
  watch(transitionFadeMs, (ms) => {
    void echoPlayer.setTransitionFadeMs(ms);
  });
  watch(volumeLeveling, (enabled) => {
    void echoPlayer.setVolumeLeveling(enabled);
  });
  watch(showLockScreenLyrics, (enabled) => {
    if (!enabled) void echoPlayer.setLiveLyric('');
  });
  watch(customLockScreen, (enabled) => {
    void echoPlayer.setCustomLockScreenEnabled?.(enabled);
  });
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
    eqPreset.value = saved.eqPreset ?? DEFAULTS.eqPreset;
    transitionFadeMs.value = sanitizeFadeMs(saved.transitionFadeMs);
    volumeLeveling.value = saved.volumeLeveling ?? DEFAULTS.volumeLeveling;
    lyricOffsets.value =
      saved.lyricOffsets && typeof saved.lyricOffsets === 'object' ? { ...saved.lyricOffsets } : {};
    showTranslation.value = saved.showTranslation ?? DEFAULTS.showTranslation;
    showCoverLyricsPreview.value = saved.showCoverLyricsPreview ?? DEFAULTS.showCoverLyricsPreview;
    showLockScreenLyrics.value = saved.showLockScreenLyrics ?? DEFAULTS.showLockScreenLyrics;
    customLockScreen.value = saved.customLockScreen ?? DEFAULTS.customLockScreen;
    desktopLyricsEnabled.value = saved.desktopLyricsEnabled ?? DEFAULTS.desktopLyricsEnabled;
    desktopLyricsDualLine.value = saved.desktopLyricsDualLine ?? DEFAULTS.desktopLyricsDualLine;
    desktopLyricsFontSize.value = sanitizeLyricFontSize(saved.desktopLyricsFontSize);
    desktopLyricsColor.value = sanitizeDesktopLyricsColor(saved.desktopLyricsColor);
    landscapeDefaultMode.value = sanitizeLandscapeMode(saved.landscapeDefaultMode);
    autoCheckUpdate.value = saved.autoCheckUpdate ?? DEFAULTS.autoCheckUpdate;
    audioCacheMaxMb.value = sanitizeAudioCacheLimitMb(saved.audioCacheMaxMb);
    updateMirrorMode.value = sanitizeMirrorMode(saved.updateMirrorMode);
    updateChannel.value = sanitizeUpdateChannel(saved.updateChannel);
    customUpdateMirror.value = typeof saved.customUpdateMirror === 'string' ? saved.customUpdateMirror.trim() : '';
    hydrated = true;
    applyThemeClass();
    applyLocaleToDocument(resolveEffectiveLocale(locale.value));
    void echoPlayer.setEqPreset(eqPreset.value);
    void echoPlayer.setTransitionFadeMs(transitionFadeMs.value);
    void echoPlayer.setVolumeLeveling(volumeLeveling.value);
    void echoPlayer.setAudioCacheMaxMb(audioCacheMaxMb.value);
    void echoPlayer.setCustomLockScreenEnabled?.(customLockScreen.value);
    void echoSystem.setDesktopLyricsConfig?.({
      enabled: desktopLyricsEnabled.value,
      dualLine: desktopLyricsDualLine.value,
      fontSize: desktopLyricsFontSize.value,
      colorPreset: desktopLyricsColor.value,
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
      eqPreset,
      transitionFadeMs,
      volumeLeveling,
      lyricOffsets,
      showTranslation,
      showCoverLyricsPreview,
      showLockScreenLyrics,
      customLockScreen,
      desktopLyricsEnabled,
      desktopLyricsDualLine,
      desktopLyricsFontSize,
      desktopLyricsColor,
      landscapeDefaultMode,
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

  watch([desktopLyricsDualLine, desktopLyricsFontSize, desktopLyricsColor], () => {
    if (!hydrated) return;
    void echoSystem.setDesktopLyricsConfig?.({
      dualLine: desktopLyricsDualLine.value,
      fontSize: desktopLyricsFontSize.value,
      colorPreset: desktopLyricsColor.value,
    });
  });

  function exportSnapshot(): PersistedSettings {
    return {
      appearance: appearance.value,
      accentMode: accentMode.value,
      locale: locale.value,
      lyricFontSize: lyricFontSize.value,
      lyricRenderMode: lyricRenderMode.value,
      quality: quality.value,
      eqPreset: eqPreset.value,
      transitionFadeMs: transitionFadeMs.value,
      volumeLeveling: volumeLeveling.value,
      lyricOffsets: { ...lyricOffsets.value },
      showTranslation: showTranslation.value,
      showCoverLyricsPreview: showCoverLyricsPreview.value,
      showLockScreenLyrics: showLockScreenLyrics.value,
      customLockScreen: customLockScreen.value,
      desktopLyricsEnabled: desktopLyricsEnabled.value,
      desktopLyricsDualLine: desktopLyricsDualLine.value,
      desktopLyricsFontSize: desktopLyricsFontSize.value,
      desktopLyricsColor: desktopLyricsColor.value,
      landscapeDefaultMode: landscapeDefaultMode.value,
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
    if (saved.eqPreset) eqPreset.value = saved.eqPreset;
    if (saved.transitionFadeMs !== undefined) transitionFadeMs.value = sanitizeFadeMs(saved.transitionFadeMs);
    if (typeof saved.volumeLeveling === 'boolean') volumeLeveling.value = saved.volumeLeveling;
    if (saved.lyricOffsets && typeof saved.lyricOffsets === 'object') {
      lyricOffsets.value = { ...saved.lyricOffsets };
    }
    if (typeof saved.showTranslation === 'boolean') showTranslation.value = saved.showTranslation;
    if (typeof saved.showCoverLyricsPreview === 'boolean') showCoverLyricsPreview.value = saved.showCoverLyricsPreview;
    if (typeof saved.showLockScreenLyrics === 'boolean') showLockScreenLyrics.value = saved.showLockScreenLyrics;
    if (typeof saved.customLockScreen === 'boolean') customLockScreen.value = saved.customLockScreen;
    if (typeof saved.desktopLyricsEnabled === 'boolean') desktopLyricsEnabled.value = saved.desktopLyricsEnabled;
    if (typeof saved.desktopLyricsDualLine === 'boolean') desktopLyricsDualLine.value = saved.desktopLyricsDualLine;
    if (saved.desktopLyricsFontSize !== undefined) {
      desktopLyricsFontSize.value = sanitizeLyricFontSize(saved.desktopLyricsFontSize);
    }
    if (saved.desktopLyricsColor !== undefined) {
      desktopLyricsColor.value = sanitizeDesktopLyricsColor(saved.desktopLyricsColor);
    }
    if (saved.landscapeDefaultMode !== undefined) {
      landscapeDefaultMode.value = sanitizeLandscapeMode(saved.landscapeDefaultMode);
    }
    if (typeof saved.autoCheckUpdate === 'boolean') autoCheckUpdate.value = saved.autoCheckUpdate;
    if (saved.audioCacheMaxMb !== undefined) {
      audioCacheMaxMb.value = sanitizeAudioCacheLimitMb(saved.audioCacheMaxMb);
    }
    if (saved.updateMirrorMode !== undefined) updateMirrorMode.value = sanitizeMirrorMode(saved.updateMirrorMode);
    if (saved.updateChannel !== undefined) updateChannel.value = sanitizeUpdateChannel(saved.updateChannel);
    if (typeof saved.customUpdateMirror === 'string') customUpdateMirror.value = saved.customUpdateMirror.trim();
    applyThemeClass();
    applyLocaleToDocument(resolveEffectiveLocale(locale.value));
    void echoPlayer.setEqPreset(eqPreset.value);
    void echoPlayer.setTransitionFadeMs(transitionFadeMs.value);
    void echoPlayer.setVolumeLeveling(volumeLeveling.value);
    void echoPlayer.setAudioCacheMaxMb(audioCacheMaxMb.value);
    void echoPlayer.setCustomLockScreenEnabled?.(customLockScreen.value);
    void echoSystem.setDesktopLyricsConfig?.({
      enabled: desktopLyricsEnabled.value,
      dualLine: desktopLyricsDualLine.value,
      fontSize: desktopLyricsFontSize.value,
      colorPreset: desktopLyricsColor.value,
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
    eqPreset,
    transitionFadeMs,
    volumeLeveling,
    lyricOffsets,
    showTranslation,
    showCoverLyricsPreview,
    showLockScreenLyrics,
    customLockScreen,
    desktopLyricsEnabled,
    desktopLyricsDualLine,
    desktopLyricsFontSize,
    desktopLyricsColor,
    landscapeDefaultMode,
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
