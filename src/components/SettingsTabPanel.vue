<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconAdjustments from '@iconify/icons-tabler/adjustments';
import iconAppWindow from '@iconify/icons-tabler/app-window';
import iconBrandGithub from '@iconify/icons-tabler/brand-github';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconCopy from '@iconify/icons-tabler/copy';
import iconDatabase from '@iconify/icons-tabler/database';
import iconDeviceMobile from '@iconify/icons-tabler/device-mobile';
import iconDownload from '@iconify/icons-tabler/download';
import iconEye from '@iconify/icons-tabler/eye';
import iconFileExport from '@iconify/icons-tabler/file-export';
import iconFileImport from '@iconify/icons-tabler/file-import';
import iconFileText from '@iconify/icons-tabler/file-text';
import iconFolder from '@iconify/icons-tabler/folder';
import iconHeadphones from '@iconify/icons-tabler/headphones';
import iconInfoCircle from '@iconify/icons-tabler/info-circle';
import iconLanguage from '@iconify/icons-tabler/language';
import iconLockOpen from '@iconify/icons-tabler/lock-open';
import iconMessageQuote from '@iconify/icons-tabler/blockquote';
import iconPalette from '@iconify/icons-tabler/palette';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconWorld from '@iconify/icons-tabler/world';
import {
  useSettingsStore,
  type AccentThemeMode,
  type AppearanceMode,
  type AppLocale,
  type AudioCacheLimitMb,
  type DesktopLyricsColorPreset,
  type DesktopLyricsStyle,
  type LandscapeStageMode,
  type LyricFontSize,
  type LyricRenderMode,
  type UpdateChannel,
  type UpdateMirrorMode,
} from '@/stores/settings';
import { useStatsStore } from '@/stores/stats';
import { usePluginsStore } from '@/stores/plugins';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { echoPlayer } from '@/native/echoPlayer';
import { exportLocalBackupJson, restoreLocalBackupJson } from '@/services/backup/backupService';
import {
  APP_AUTHOR,
  APP_REPO_URL,
  checkForAppUpdate,
  FALLBACK_APP_VERSION,
  getCurrentAppVersion,
} from '@/services/update/updateService';
import { extractVersionChangelog } from '@/utils/changelogParser';
import changelogMd from '../../CHANGELOG.md?raw';
import PureToneMark from './PureToneMark.vue';
import SegmentedControl from './SegmentedControl.vue';

const props = defineProps<{
  active: boolean;
}>();

const emit = defineEmits<{
  (e: 'switch-to-plugins'): void;
}>();

const settings = useSettingsStore();
const stats = useStatsStore();
const plugins = usePluginsStore();
const ui = useUiStore();
const { t } = useI18n();

const showSystemPermPanel = ref(false);
const showBackupPanel = ref(false);
const showUpdateRoutePanel = ref(false);
const showUpdateMorePanel = ref(false);
const showCurrentChangelog = ref(false);
const showPhilosophy = ref(false);
const showOemIslandHint = ref(false);

const importJsonText = ref('');
const importingBackup = ref(false);
const notifGranted = ref(true);
const batteryUnrestricted = ref(true);
const lockScreenPermGranted = ref(true);
const cacheUsedBytes = ref(0);
const cacheMaxBytes = ref(2048 * 1024 * 1024);
const clearingCache = ref(false);
const snapshotUsedBytes = ref(0);
const snapshotPlaylistCount = ref(0);
const clearingSnapshots = ref(false);
const checkingUpdate = ref(false);
const appVersion = ref(FALLBACK_APP_VERSION);

function formatStorageSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 MB';
  if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  const mb = bytes / (1024 * 1024);
  if (mb >= 1024) return `${(mb / 1024).toFixed(2)} GB`;
  return `${mb.toFixed(1)} MB`;
}

const cacheUsedLabel = computed(() => formatStorageSize(cacheUsedBytes.value));
const cacheLimitLabel = computed(() => {
  const mb = settings.audioCacheMaxMb;
  if (mb <= 0) return t('settings.cacheUnlimited');
  return mb >= 1024 ? `${mb / 1024} GB` : `${mb} MB`;
});
const cacheUsagePercent = computed(() => {
  if (settings.audioCacheMaxMb <= 0 || cacheMaxBytes.value <= 0) return 0;
  return Math.min(100, Math.max(0, Math.round((cacheUsedBytes.value / cacheMaxBytes.value) * 100)));
});
const snapshotUsedLabel = computed(() => formatStorageSize(snapshotUsedBytes.value));

const audioEntryBadge = computed(() => {
  const qualityMap = {
    '128': t('settings.quality128'),
    '320': t('settings.quality320'),
    flac: t('settings.qualityFlac'),
    high: t('settings.qualityHigh'),
  } as const;
  const qLabel = qualityMap[settings.quality] || t('settings.qualityFlac');
  const eqLabel = t(`settings.eq.${settings.eqPreset}` as any);
  return `${qLabel} · ${eqLabel}`;
});

const audioCacheOptions = computed<Array<{ id: AudioCacheLimitMb; label: string }>>(() => [
  { id: 500, label: '500M' },
  { id: 1024, label: '1G' },
  { id: 2048, label: '2G' },
  { id: 4096, label: '4G' },
  { id: 0, label: t('settings.cacheUnlimitedShort') },
]);

const appearanceOptions = computed<Array<{ id: AppearanceMode; label: string }>>(() => [
  { id: 'system', label: t('settings.ap.system') },
  { id: 'light', label: t('settings.ap.light') },
  { id: 'dark', label: t('settings.ap.dark') },
]);

const accentOptions = computed<Array<{ id: AccentThemeMode; label: string }>>(() => [
  { id: 'dynamic', label: t('settings.ac.dynamic') },
  { id: 'apple-red', label: t('settings.ac.red') },
]);

const langOptions = computed<Array<{ id: AppLocale; label: string }>>(() => [
  { id: 'system', label: t('settings.lang.system') },
  { id: 'zh-CN', label: t('settings.lang.zhCN') },
  { id: 'zh-TW', label: t('settings.lang.zhTW') },
  { id: 'en', label: t('settings.lang.en') },
]);

const lyricSizeOptions = computed<Array<{ id: LyricFontSize; label: string }>>(() => [
  { id: 'standard', label: t('settings.lyricSize.standard') },
  { id: 'large', label: t('settings.lyricSize.large') },
  { id: 'xlarge', label: t('settings.lyricSize.xlarge') },
]);

const lyricRenderModeOptions = computed<Array<{ id: LyricRenderMode; label: string }>>(() => [
  { id: 'karaoke', label: t('settings.lyricModeKaraoke') },
  { id: 'line', label: t('settings.lyricModeLine') },
]);

const effectiveLyricRenderMode = computed<LyricRenderMode>({
  get: () => (settings.lyricRenderMode === 'line' ? 'line' : 'karaoke'),
  set: (val) => {
    settings.lyricRenderMode = val === 'line' ? 'line' : 'karaoke';
  },
});

const landscapeDefaultModeOptions = computed<Array<{ id: LandscapeStageMode; label: string }>>(() => {
  const list: Array<{ id: LandscapeStageMode; label: string }> = [];
  for (const stage of plugins.effectiveLandscapeStages) {
    if (stage.id === 'studio' || stage.engine === 'landscape-studio') {
      if (!list.some((o) => o.id === 'studio')) {
        list.push({ id: 'studio', label: stage.shortLabel || stage.label || t('np.landscapeStudio') });
      }
    } else if (stage.id === 'mosaic' || stage.engine === 'folia-canvas-mosaic') {
      if (!list.some((o) => o.id === 'mosaic')) {
        list.push({ id: 'mosaic', label: stage.shortLabel || stage.label || t('np.landscapeMosaic') });
      }
    } else if (stage.id === 'coverflow' || stage.engine === 'coverflow-3d') {
      if (!list.some((o) => o.id === 'coverflow')) {
        list.push({ id: 'coverflow', label: stage.shortLabel || stage.label || t('np.landscapeCoverFlow') });
      }
    }
  }
  return list;
});

const effectiveLandscapeDefaultMode = computed<LandscapeStageMode>({
  get: () => {
    const allowed = landscapeDefaultModeOptions.value;
    if (allowed.some((item) => item.id === settings.landscapeDefaultMode)) {
      return settings.landscapeDefaultMode;
    }
    return allowed[0]?.id || 'studio';
  },
  set: (val) => {
    settings.landscapeDefaultMode = val;
  },
});

const mirrorOptions = computed<Array<{ id: UpdateMirrorMode; label: string }>>(() => [
  { id: 'auto', label: t('update.channelAuto') },
  { id: 'direct', label: t('update.channelDirect') },
]);

const releaseChannelOptions = computed<Array<{ id: UpdateChannel; label: string }>>(() => [
  { id: 'stable', label: t('update.releaseStable') },
  { id: 'beta', label: t('update.releaseBeta') },
]);

const desktopLyricsColorOptions = computed<Array<{ id: DesktopLyricsColorPreset; label: string }>>(() => [
  { id: 'dynamic', label: t('settings.desktopLyricsColorDynamic') },
  { id: 'white', label: t('settings.desktopLyricsColorWhite') },
  { id: 'gold', label: t('settings.desktopLyricsColorGold') },
  { id: 'cyan', label: t('settings.desktopLyricsColorCyan') },
]);

const desktopLyricsStyleOptions = computed<Array<{ id: DesktopLyricsStyle; label: string }>>(() => [
  { id: 'glass', label: t('settings.desktopLyricsStyleGlass') },
  { id: 'clean', label: t('settings.desktopLyricsStyleClean') },
]);

const currentChangelogBody = computed(() => extractVersionChangelog(changelogMd, appVersion.value));

async function refreshDeviceStats() {
  const [perm, overlayPerm, batteryOk, cache, snapStats, ver] = await Promise.all([
    echoSystem.checkNotificationPermission(),
    echoSystem.checkLockScreenOverlayPermission(),
    echoSystem.isIgnoringBatteryOptimizations(),
    echoPlayer.getAudioCacheStats(),
    echoSystem.getSnapshotCacheStats(),
    getCurrentAppVersion(),
  ]);
  notifGranted.value = perm.granted;
  lockScreenPermGranted.value = overlayPerm;
  batteryUnrestricted.value = batteryOk;
  cacheUsedBytes.value = cache.usedBytes;
  cacheMaxBytes.value = cache.maxBytes;
  snapshotUsedBytes.value = snapStats.usedBytes;
  snapshotPlaylistCount.value = snapStats.playlistCount;
  appVersion.value = ver;
}

watch(
  () => [ui.accountSheetOpen, props.active] as const,
  ([open, active]) => {
    if (open && active) {
      void refreshDeviceStats();
    } else if (!open) {
      showBackupPanel.value = false;
      showSystemPermPanel.value = false;
    }
  },
  { immediate: true },
);

function handleAppFocusRefresh() {
  if (ui.accountSheetOpen && props.active) {
    void refreshDeviceStats();
  }
}

if (typeof window !== 'undefined') {
  window.addEventListener('focus', handleAppFocusRefresh);
}
if (typeof document !== 'undefined') {
  document.addEventListener('visibilitychange', handleAppFocusRefresh);
}

onBeforeUnmount(() => {
  if (typeof window !== 'undefined') {
    window.removeEventListener('focus', handleAppFocusRefresh);
  }
  if (typeof document !== 'undefined') {
    document.removeEventListener('visibilitychange', handleAppFocusRefresh);
  }
});

function openAudioEffectSheet() {
  echoSystem.haptic('light');
  ui.audioEffectSheetOpen = true;
}

async function handleToggleDesktopLyrics(ev: Event) {
  const input = ev.target as HTMLInputElement | null;
  const nextEnabled = Boolean(input?.checked);
  echoSystem.haptic('light');
  settings.desktopLyricsEnabled = nextEnabled;
  const res = await echoSystem.setDesktopLyricsConfig({
    enabled: nextEnabled,
    dualLine: settings.desktopLyricsDualLine,
    fontSize: settings.desktopLyricsFontSize,
    colorPreset: settings.desktopLyricsColor,
    style: settings.desktopLyricsStyle,
    showInForeground: settings.desktopLyricsShowInApp,
  });
  if (!nextEnabled) return;
  const granted =
    typeof res?.hasPermission === 'boolean'
      ? res.hasPermission
      : await echoSystem.checkLockScreenOverlayPermission();
  lockScreenPermGranted.value = granted;
  if (!granted) {
    ui.showToast(t('settings.desktopLyricsNeedPerm'), 3200);
    await echoSystem.openLockScreenPermissionSettings();
    return;
  }
  await echoSystem.previewDesktopLyrics(3500);
}

async function handlePreviewDesktopLyrics() {
  echoSystem.haptic('light');
  const granted = await echoSystem.checkLockScreenOverlayPermission();
  lockScreenPermGranted.value = granted;
  if (!granted) {
    ui.showToast(t('settings.desktopLyricsNeedPerm'), 3200);
    await echoSystem.openLockScreenPermissionSettings();
    return;
  }
  const ok = await echoSystem.previewDesktopLyrics(5000);
  ui.showToast(ok ? t('settings.desktopLyricsPreviewToast') : t('settings.desktopLyricsPreviewNativeOnly'));
}

async function handleUnlockDesktopLyrics() {
  echoSystem.haptic('light');
  await echoSystem.unlockDesktopLyrics();
  ui.showToast(t('settings.desktopLyricsUnlocked'));
}

async function handleMediaControlAction() {
  echoSystem.haptic('light');
  if (!notifGranted.value) {
    const ok = await echoSystem.requestNotificationPermission();
    notifGranted.value = ok;
    if (ok) {
      ui.showToast(t('settings.mediaControl'));
      return;
    }
  }
  await echoSystem.openAppNotificationSettings();
}

async function handleOpenAppBatterySettings() {
  echoSystem.haptic('light');
  const opened = await echoSystem.openBatteryOptimizationSettings();
  if (!opened) {
    await echoSystem.openAppDetailsSettings();
  }
}

async function handleOpenLockScreenPerm() {
  echoSystem.haptic('light');
  await echoSystem.openLockScreenPermissionSettings();
}

async function handleSelectCacheLimit(mb: AudioCacheLimitMb) {
  echoSystem.haptic('selection');
  settings.audioCacheMaxMb = mb;
  const statsRes = await echoPlayer.setAudioCacheMaxMb(mb);
  cacheUsedBytes.value = statsRes.usedBytes;
  cacheMaxBytes.value = statsRes.maxBytes;
}

async function handleClearAudioCache() {
  if (clearingCache.value) return;
  echoSystem.haptic('medium');
  clearingCache.value = true;
  try {
    await echoPlayer.clearAudioCache();
    await refreshDeviceStats();
    ui.showToast(t('settings.audioCacheCleared'));
  } finally {
    clearingCache.value = false;
  }
}

async function handleClearSnapshotCache() {
  if (clearingSnapshots.value) return;
  echoSystem.haptic('medium');
  clearingSnapshots.value = true;
  try {
    await echoSystem.clearSnapshotCache();
    await refreshDeviceStats();
    ui.showToast(t('settings.snapshotCleared'));
  } finally {
    clearingSnapshots.value = false;
  }
}

async function handleExportBackup() {
  echoSystem.haptic('light');
  try {
    const json = await exportLocalBackupJson(stats.exportSnapshot(), settings.exportSnapshot());
    await echoSystem.copyToClipboard(json);
    ui.showToast(t('settings.backupCopied'));
  } catch {
    ui.showToast('Backup failed');
  }
}

async function handleRestoreBackup() {
  if (importingBackup.value) return;
  importingBackup.value = true;
  echoSystem.haptic('medium');
  try {
    const summary = await restoreLocalBackupJson(importJsonText.value, {
      applyStats: (s) => stats.importSnapshot(s),
      applySettings: (s) => settings.importSnapshot(s),
    });
    importJsonText.value = '';
    showBackupPanel.value = false;
    ui.showToast(`Restored ${summary.totalPlays} plays & ${summary.pinnedCount} pinned sources`);
  } catch (e: any) {
    ui.showToast(e?.message || 'Restore failed', 3000);
  } finally {
    importingBackup.value = false;
  }
}

async function handleCheckUpdate() {
  if (checkingUpdate.value) return;
  echoSystem.haptic('light');
  checkingUpdate.value = true;
  try {
    const res = await checkForAppUpdate({
      silent: false,
      currentVersion: appVersion.value,
      mirrorMode: settings.updateMirrorMode,
      customMirror: settings.customUpdateMirror,
      channel: settings.updateChannel,
    });
    if (res && res.hasUpdate) {
      ui.availableUpdateVersion = res.latestVersion;
      ui.updateReleaseInfo = res;
    } else {
      ui.availableUpdateVersion = '';
      const via = res?.checkedVia ? ` (${res.checkedVia})` : '';
      ui.showToast(`${t('settings.upToDate', { ver: appVersion.value })}${via}`);
    }
  } catch (e: any) {
    ui.showToast(e?.message || 'Update check failed', 3200);
  } finally {
    checkingUpdate.value = false;
  }
}

async function openGithubRepo() {
  echoSystem.haptic('light');
  await echoSystem.openExternalUrl(APP_REPO_URL);
}

async function openAuthorProfile() {
  echoSystem.haptic('light');
  await echoSystem.openExternalUrl(`https://github.com/${APP_AUTHOR}`);
}

async function openExternalLink(url: string) {
  echoSystem.haptic('light');
  await echoSystem.openExternalUrl(url);
}

async function handleCopyDiagnostics() {
  echoSystem.haptic('light');
  const ua = typeof navigator !== 'undefined' ? navigator.userAgent : 'unknown';
  const info = [
    `App: MELUNE v${appVersion.value}`,
    `Channel: ${settings.updateChannel} (${settings.updateMirrorMode})`,
    `Theme: ${settings.appearance} / ${settings.accentMode}`,
    `Quality: ${settings.quality} / EQ: ${settings.eqPreset}`,
    `DesktopLyrics: enabled=${settings.desktopLyricsEnabled}, perm=${lockScreenPermGranted.value}, style=${settings.desktopLyricsStyle}, inApp=${settings.desktopLyricsShowInApp}`,
    `Plugins: ${plugins.installed.filter((p) => p.enabled).length}/${plugins.installed.length} enabled`,
    `AudioCache: ${cacheUsedLabel.value} / ${cacheLimitLabel.value}`,
    `UA: ${ua}`,
  ].join('\n');
  await echoSystem.copyToClipboard(info);
  ui.showToast(t('about.diagnosticsCopied'));
}
</script>

<template>
  <!-- Group 1: 外观与体验 (Appearance, Accent, Language & Haptics) -->
  <section class="space-y-2">
    <div class="flex items-center gap-2 px-1.5">
      <span
        class="w-6 h-6 rounded-[8px] inline-flex items-center justify-center shrink-0"
        style="background: rgba(175, 82, 222, 0.14); color: #af52de"
      >
        <Icon :icon="iconPalette" class="w-3.5 h-3.5" />
      </span>
      <span class="text-[12px] font-semibold uppercase tracking-wide text-[var(--text-secondary)]">
        {{ t('settings.groupAppearance') }}
      </span>
    </div>
    <div class="rounded-[24px] bg-[var(--bg-card)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs">
      <div class="px-4 py-3 space-y-2">
        <div class="text-[14px] font-medium text-[var(--text-primary)]">{{ t('settings.appearance') }}</div>
        <SegmentedControl v-model="settings.appearance" :options="appearanceOptions" />
      </div>

      <div class="px-4 py-3 space-y-2">
        <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
          <Icon :icon="iconPalette" class="w-4 h-4 am-accent-text shrink-0" />
          <span class="truncate">{{ t('settings.accent') }}</span>
        </div>
        <SegmentedControl v-model="settings.accentMode" :options="accentOptions" />
      </div>

      <div class="px-4 py-3 space-y-2">
        <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
          <Icon :icon="iconLanguage" class="w-4 h-4 am-accent-text shrink-0" />
          <span class="truncate">{{ t('settings.language') }}</span>
        </div>
        <SegmentedControl v-model="settings.locale" :options="langOptions" />
      </div>

      <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-haptics-setting>
        <div class="min-w-0">
          <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.hapticsTitle') }}</div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug truncate mt-0.5">{{ t('settings.hapticsSub') }}</div>
        </div>
        <input v-model="settings.hapticsEnabled" type="checkbox" class="ios-switch shrink-0" data-haptics-toggle />
      </label>
    </div>
  </section>

  <!-- Group 2: 播放与歌词 (Audio Sheet Entry, Landscape Stage, Lyrics & Floating Overlay) -->
  <section class="space-y-2">
    <div class="flex items-center gap-2 px-1.5">
      <span
        class="w-6 h-6 rounded-[8px] inline-flex items-center justify-center shrink-0"
        style="background: rgba(250, 45, 72, 0.14); color: #fa2d48"
      >
        <Icon :icon="iconHeadphones" class="w-3.5 h-3.5" />
      </span>
      <span class="text-[12px] font-semibold uppercase tracking-wide text-[var(--text-secondary)]">
        {{ t('settings.groupLyrics') }}
      </span>
    </div>
    <div class="rounded-[24px] bg-[var(--bg-card)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs">
      <!-- Single entry to AudioEffectSheet (prevents duplicating EQ & loudness controls here) -->
      <button
        type="button"
        class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2.5 text-left am-tap"
        data-settings-audio-entry
        @click="openAudioEffectSheet"
      >
        <div class="flex items-center gap-2.5 min-w-0">
          <Icon :icon="iconAdjustments" class="w-4 h-4 am-accent-text shrink-0" />
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate">
              {{ t('settings.audioEffectEntryTitle') }}
            </div>
            <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
              {{ t('settings.audioEffectEntrySub') }}
            </div>
          </div>
        </div>
        <span class="px-2 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[11px] font-semibold am-accent-text shrink-0">
          {{ audioEntryBadge }}
        </span>
      </button>

      <!-- Default Landscape Stage Mode (unlocked when landscape plugin active) -->
      <div
        v-if="landscapeDefaultModeOptions.length > 0"
        class="px-4 py-3 space-y-2"
        data-landscape-default-mode-setting
      >
        <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
          <Icon :icon="iconDeviceMobile" class="w-4 h-4 am-accent-text shrink-0" />
          <span class="truncate">{{ t('settings.landscapeDefaultMode') }}</span>
        </div>
        <SegmentedControl v-model="effectiveLandscapeDefaultMode" :options="landscapeDefaultModeOptions" />
      </div>
      <button
        v-else
        type="button"
        class="w-full px-4 py-3 flex items-center justify-between gap-3 text-left am-tap bg-transparent border-0"
        data-landscape-plugin-hint
        @click="emit('switch-to-plugins')"
      >
        <div class="min-w-0">
          <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">
            {{ t('settings.landscapeDefaultMode') }}
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug truncate mt-0.5">
            {{ t('settings.landscapeDecoupledHint') }}
          </div>
        </div>
        <span class="text-[12px] font-semibold am-accent-text shrink-0">{{ t('settings.enableAction') }}</span>
      </button>

      <!-- Lyrics Font Size & Render Mode -->
      <div class="px-4 py-3 space-y-2">
        <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
          <Icon :icon="iconMessageQuote" class="w-4 h-4 am-accent-text shrink-0" />
          <span class="truncate">{{ t('settings.lyricSize') }}</span>
        </div>
        <SegmentedControl v-model="settings.lyricFontSize" :options="lyricSizeOptions" />
      </div>

      <div class="px-4 py-3 space-y-2" data-lyric-render-mode-setting>
        <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
          <Icon :icon="iconSparkles" class="w-4 h-4 am-accent-text shrink-0" />
          <span class="truncate">{{ t('settings.lyricRenderMode') }}</span>
        </div>
        <SegmentedControl v-model="effectiveLyricRenderMode" :options="lyricRenderModeOptions" />
      </div>

      <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
        <div class="min-w-0">
          <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.coverLyrics') }}</div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug truncate mt-0.5">{{ t('settings.coverLyricsSub') }}</div>
        </div>
        <input v-model="settings.showCoverLyricsPreview" type="checkbox" class="ios-switch shrink-0" />
      </label>

      <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
        <div class="min-w-0">
          <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.lockLyrics') }}</div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug truncate mt-0.5">{{ t('settings.lockLyricsSub') }}</div>
        </div>
        <input v-model="settings.showLockScreenLyrics" type="checkbox" class="ios-switch shrink-0" />
      </label>

      <!-- Dual-Track Immersive Fullscreen Multi-Line Lockscreen Lyrics -->
      <div class="px-4 py-3 space-y-2.5" data-immersive-lockscreen-card>
        <label class="flex items-center justify-between gap-3 cursor-pointer">
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">沉浸式锁屏多行歌词</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              播放时息屏显示毛玻璃封面与多行滚动歌词，免 Root 全安卓通用
            </div>
          </div>
          <input v-model="settings.immersiveLockscreenLyrics" type="checkbox" class="ios-switch shrink-0" />
        </label>
        <div v-if="settings.immersiveLockscreenLyrics" class="flex items-center justify-between gap-2 pt-0.5">
          <span class="text-[11px] text-[var(--text-secondary)] leading-snug">
            若息屏后未弹出，请在系统权限中允许“锁屏显示”
          </span>
          <button
            type="button"
            class="h-7.5 px-2.5 rounded-lg bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[11.5px] font-semibold border-0 shrink-0 am-tap"
            @click="handleOpenLockScreenPerm"
          >
            权限设置
          </button>
        </div>
      </div>

      <!-- Native Desktop Floating Lyrics -->
      <div class="px-4 py-3 space-y-3" data-desktop-lyrics-card>
        <label class="flex items-center justify-between gap-3 cursor-pointer">
          <div class="flex items-start gap-2.5 min-w-0 flex-1">
            <Icon :icon="iconAppWindow" class="w-4 h-4 am-accent-text shrink-0 mt-0.5" />
            <div class="min-w-0">
              <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
                <span class="truncate">{{ t('settings.desktopLyrics') }}</span>
                <span
                  v-if="settings.desktopLyricsEnabled"
                  class="w-2 h-2 rounded-full shrink-0"
                  :class="lockScreenPermGranted ? 'bg-[#34c759]' : 'bg-[#ff9500]'"
                />
              </div>
              <div class="text-[11px] text-[var(--text-secondary)] leading-snug truncate mt-0.5">
                {{ t('settings.desktopLyricsSub') }}
              </div>
            </div>
          </div>
          <input
            :checked="settings.desktopLyricsEnabled"
            type="checkbox"
            class="ios-switch shrink-0"
            @change="handleToggleDesktopLyrics"
          />
        </label>

        <div v-if="settings.desktopLyricsEnabled" class="space-y-3 pt-1" data-desktop-lyrics-controls>
          <div class="grid grid-cols-2 gap-2">
            <button
              type="button"
              class="h-8.5 px-3 rounded-xl am-accent-bg text-white text-[12px] font-semibold border-0 inline-flex items-center justify-center gap-1 am-tap truncate"
              @click="handlePreviewDesktopLyrics"
            >
              <Icon :icon="iconEye" class="w-3.5 h-3.5 shrink-0" />
              <span class="truncate">{{ t('settings.btnPreviewDesktopLyrics') }}</span>
            </button>
            <button
              type="button"
              class="h-8.5 px-3 rounded-xl bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 inline-flex items-center justify-center gap-1 am-tap truncate"
              @click="lockScreenPermGranted ? handleUnlockDesktopLyrics() : handleOpenLockScreenPerm()"
            >
              <Icon :icon="iconLockOpen" class="w-3.5 h-3.5 shrink-0" />
              <span class="truncate">
                {{ lockScreenPermGranted ? t('settings.btnUnlockDesktopLyrics') : t('settings.btnOverlayPerm') }}
              </span>
            </button>
          </div>

          <div class="space-y-1.5">
            <div class="text-[12px] font-medium text-[var(--text-secondary)]">{{ t('settings.desktopLyricsStyle') }}</div>
            <SegmentedControl v-model="settings.desktopLyricsStyle" :options="desktopLyricsStyleOptions" />
          </div>

          <label class="flex items-center justify-between gap-3 cursor-pointer">
            <div class="min-w-0">
              <div class="text-[13px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.desktopLyricsShowInApp') }}</div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">{{ t('settings.desktopLyricsShowInAppSub') }}</div>
            </div>
            <input v-model="settings.desktopLyricsShowInApp" type="checkbox" class="ios-switch shrink-0" />
          </label>

          <label class="flex items-center justify-between gap-3 cursor-pointer">
            <div class="min-w-0">
              <div class="text-[13px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.desktopLyricsDualLine') }}</div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">{{ t('settings.desktopLyricsDualLineSub') }}</div>
            </div>
            <input v-model="settings.desktopLyricsDualLine" type="checkbox" class="ios-switch shrink-0" />
          </label>

          <div class="space-y-1.5">
            <div class="text-[12px] font-medium text-[var(--text-secondary)]">{{ t('settings.desktopLyricsSize') }}</div>
            <SegmentedControl v-model="settings.desktopLyricsFontSize" :options="lyricSizeOptions" />
          </div>

          <div class="space-y-1.5">
            <div class="text-[12px] font-medium text-[var(--text-secondary)]">{{ t('settings.desktopLyricsColor') }}</div>
            <SegmentedControl v-model="settings.desktopLyricsColor" :options="desktopLyricsColorOptions" />
          </div>
        </div>
      </div>
    </div>
  </section>

  <!-- Group 3: 存储与系统 (Audio Cache, Snapshot Cache, Folded System Perms & JSON Backup) -->
  <section class="space-y-2">
    <div class="flex items-center gap-2 px-1.5">
      <span
        class="w-6 h-6 rounded-[8px] inline-flex items-center justify-center shrink-0"
        style="background: rgba(52, 199, 89, 0.14); color: #34c759"
      >
        <Icon :icon="iconDatabase" class="w-3.5 h-3.5" />
      </span>
      <span class="text-[12px] font-semibold uppercase tracking-wide text-[var(--text-secondary)]">
        {{ t('settings.groupSystem') }}
      </span>
    </div>
    <div class="rounded-[24px] bg-[var(--bg-card)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs">
      <!-- Audio Cache -->
      <div class="px-4 py-3 space-y-2.5">
        <div class="flex items-center justify-between gap-3">
          <div class="flex items-center gap-2.5 min-w-0">
            <Icon :icon="iconDatabase" class="w-4 h-4 am-accent-text shrink-0" />
            <div class="min-w-0">
              <div class="text-[14px] font-medium text-[var(--text-primary)] truncate">{{ t('settings.cacheTitle') }}</div>
              <div class="text-[11px] text-[var(--text-secondary)] tabular-nums truncate mt-0.5">
                {{ t('settings.cacheSub', { used: cacheUsedLabel, limit: cacheLimitLabel }) }}
              </div>
            </div>
          </div>
          <button
            type="button"
            class="px-3 h-7.5 rounded-full bg-[var(--bg-subtle)] text-[12px] font-semibold text-[var(--text-primary)] border-0 am-tap shrink-0"
            :disabled="clearingCache"
            @click="handleClearAudioCache"
          >
            {{ clearingCache ? t('settings.btnClearing') : t('settings.btnClear') }}
          </button>
        </div>
        <div v-if="settings.audioCacheMaxMb > 0" class="h-[5px] rounded-full bg-[var(--bg-subtle)] overflow-hidden">
          <div class="h-full rounded-full am-accent-bg transition-all duration-300" :style="{ width: `${cacheUsagePercent}%` }" />
        </div>
        <SegmentedControl
          :model-value="settings.audioCacheMaxMb"
          :options="audioCacheOptions"
          tabular-nums
          @change="handleSelectCacheLimit"
        />
      </div>

      <!-- Playlist & Home Snapshot Cache -->
      <div class="px-4 py-3 flex items-center justify-between gap-3">
        <div class="flex items-center gap-2.5 min-w-0">
          <Icon :icon="iconFolder" class="w-4 h-4 am-accent-text shrink-0" />
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate">{{ t('settings.snapshotCacheTitle') }}</div>
            <div class="text-[11px] text-[var(--text-secondary)] tabular-nums truncate mt-0.5">
              {{ t('settings.snapshotCacheSub', { count: snapshotPlaylistCount, size: snapshotUsedLabel }) }}
            </div>
          </div>
        </div>
        <button
          type="button"
          class="px-3 h-7.5 rounded-full bg-[var(--bg-subtle)] text-[12px] font-semibold text-[var(--text-primary)] border-0 am-tap shrink-0"
          :disabled="clearingSnapshots"
          @click="handleClearSnapshotCache"
        >
          {{ clearingSnapshots ? t('settings.btnClearing') : t('settings.btnClear') }}
        </button>
      </div>

      <!-- Folded Subpanel 1: Notification & Background Keep-Alive -->
      <div>
        <button
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2.5 text-left am-tap"
          @click="echoSystem.haptic('selection'); showSystemPermPanel = !showSystemPermPanel"
        >
          <div class="flex items-center gap-2.5 min-w-0">
            <Icon :icon="iconDeviceMobile" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="text-[14px] font-medium text-[var(--text-primary)] truncate">{{ t('settings.systemAndPermissions') }}</span>
          </div>
          <div class="flex items-center gap-1.5 shrink-0">
            <span class="w-2 h-2 rounded-full" :class="notifGranted && batteryUnrestricted ? 'bg-[#34c759]' : 'bg-[#ff9500]'" />
            <Icon
              :icon="iconChevronDown"
              class="w-3.5 h-3.5 transition-transform opacity-70"
              :class="{ 'rotate-180': showSystemPermPanel }"
            />
          </div>
        </button>
        <div v-if="showSystemPermPanel" class="px-4 pb-3.5 pt-0.5 space-y-2.5">
          <div class="text-[11px] text-[var(--text-secondary)] leading-relaxed">
            {{ notifGranted ? t('settings.mediaControlSubGranted') : t('settings.mediaControlSubDenied') }}
          </div>
          <div class="grid gap-2" :class="notifGranted ? 'grid-cols-2' : 'grid-cols-1'">
            <button
              type="button"
              class="h-8.5 px-3 rounded-xl text-[12px] font-semibold border-0 am-tap truncate"
              :class="notifGranted ? 'bg-[var(--bg-subtle)] text-[var(--text-primary)]' : 'am-accent-bg text-white'"
              @click="handleMediaControlAction"
            >
              {{ notifGranted ? t('settings.btnNotif') : t('common.open') }}
            </button>
            <button
              v-if="notifGranted"
              type="button"
              class="h-8.5 px-3 rounded-xl bg-[var(--bg-subtle)] text-[12px] font-semibold border-0 inline-flex items-center justify-center am-tap truncate"
              :class="batteryUnrestricted ? 'text-[#239941]' : 'text-[#c97200]'"
              @click="handleOpenAppBatterySettings"
            >
              <span class="w-1.5 h-1.5 rounded-full mr-1.5 shrink-0" :class="batteryUnrestricted ? 'bg-[#34c759]' : 'bg-[#ff9500]'" />
              <span class="truncate">{{ batteryUnrestricted ? `${t('settings.btnKeepAlive')} · 已放行` : `${t('settings.btnKeepAlive')} · 待放行` }}</span>
            </button>
          </div>
          <button
            type="button"
            class="w-full flex items-center justify-between gap-2 pt-0.5 bg-transparent border-0 text-[11px] font-medium text-[var(--text-tertiary)] text-left"
            @click="echoSystem.haptic('selection'); showOemIslandHint = !showOemIslandHint"
          >
            <span class="inline-flex items-center gap-1 min-w-0 truncate">
              <Icon :icon="iconInfoCircle" class="w-3.5 h-3.5 shrink-0 opacity-75" />
              <span class="truncate">{{ t('settings.oemIslandToggle') }}</span>
            </span>
            <Icon
              :icon="iconChevronDown"
              class="w-3.5 h-3.5 shrink-0 transition-transform opacity-70"
              :class="{ 'rotate-180': showOemIslandHint }"
            />
          </button>
          <p v-if="showOemIslandHint" class="m-0 px-3 py-2 rounded-xl bg-[var(--bg-subtle)] text-[11px] leading-relaxed text-[var(--text-secondary)]">
            {{ t('settings.oemIslandHint') }}
          </p>
        </div>
      </div>

      <!-- Folded Subpanel 2: JSON Backup & Restore -->
      <div>
        <button
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2.5 text-left am-tap"
          @click="echoSystem.haptic('selection'); showBackupPanel = !showBackupPanel"
        >
          <div class="flex items-center gap-2.5 min-w-0">
            <Icon :icon="iconFileExport" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="text-[14px] font-medium text-[var(--text-primary)] truncate">{{ t('settings.backupEntryTitle') }}</span>
          </div>
          <Icon
            :icon="iconChevronDown"
            class="w-3.5 h-3.5 shrink-0 transition-transform opacity-70"
            :class="{ 'rotate-180': showBackupPanel }"
          />
        </button>
        <div v-if="showBackupPanel" class="px-4 pb-3.5 pt-0.5 space-y-2.5">
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug">{{ t('settings.backupSub') }}</div>
          <div class="grid grid-cols-2 gap-2">
            <button
              type="button"
              class="h-8.5 px-3 rounded-xl bg-[var(--bg-subtle)] text-[12px] font-semibold am-accent-text border-0 inline-flex items-center justify-center gap-1 am-tap truncate"
              @click="handleExportBackup"
            >
              <Icon :icon="iconFileExport" class="w-3.5 h-3.5 shrink-0" />
              <span class="truncate">{{ t('settings.btnBackup') }}</span>
            </button>
            <button
              type="button"
              class="h-8.5 px-3 rounded-xl am-accent-bg text-white text-[12px] font-semibold border-0 inline-flex items-center justify-center gap-1 am-tap truncate"
              :disabled="importingBackup"
              @click="handleRestoreBackup"
            >
              <Icon :icon="iconFileImport" class="w-3.5 h-3.5 shrink-0" />
              <span class="truncate">{{ importingBackup ? t('common.loading') : t('settings.btnConfirmRestore') }}</span>
            </button>
          </div>
          <textarea
            v-model="importJsonText"
            rows="3"
            :placeholder="t('settings.restorePlaceholder')"
            class="w-full rounded-xl bg-[var(--bg-subtle)] p-2.5 text-[12px] text-[var(--text-primary)] border-0 outline-none resize-none"
          />
        </div>
      </div>
    </div>
  </section>

  <!-- Group 4: 更新与关于 (Version Update + Folded Brand Philosophy / Legal / Diagnostics) -->
  <section class="space-y-2.5" data-settings-update>
    <div class="flex items-center gap-2 px-1.5">
      <span
        class="w-6 h-6 rounded-[8px] inline-flex items-center justify-center shrink-0"
        style="background: rgba(255, 149, 0, 0.14); color: #ff9500"
      >
        <Icon :icon="iconDownload" class="w-3.5 h-3.5" />
      </span>
      <span class="text-[12px] font-semibold uppercase tracking-wide text-[var(--text-secondary)]">
        {{ t('settings.groupUpdate') }}
      </span>
    </div>
    <div class="rounded-[24px] bg-[var(--bg-card)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs">
      <!-- Hero Version Row -->
      <div class="px-4 py-3 space-y-2.5">
        <div class="flex items-center justify-between gap-3">
          <div class="flex items-center gap-3 min-w-0">
            <div class="w-9 h-9 rounded-xl am-accent-soft am-accent-text flex items-center justify-center shrink-0">
              <Icon :icon="iconDownload" class="w-4.5 h-4.5" />
            </div>
            <div class="min-w-0">
              <div class="flex items-center gap-1.5">
                <span class="text-[15px] font-bold text-[var(--text-primary)] tabular-nums truncate">
                  v{{ appVersion }}
                </span>
                <span class="px-2 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[10px] font-semibold text-[var(--text-secondary)] shrink-0">
                  {{ settings.updateChannel === 'beta' ? t('update.releaseBetaShort') : t('update.releaseStable') }}
                </span>
                <span v-if="ui.availableUpdateVersion" class="w-2 h-2 rounded-full bg-[#ff3b30] shrink-0" />
              </div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
                {{
                  ui.availableUpdateVersion
                    ? t('settings.updateStatusNew', { ver: ui.availableUpdateVersion })
                    : t('settings.updateStatusLatest')
                }}
              </div>
            </div>
          </div>
          <button
            type="button"
            class="h-8.5 px-3.5 rounded-full text-[12px] font-semibold border-0 inline-flex items-center gap-1.5 am-tap shrink-0"
            :class="ui.availableUpdateVersion ? 'am-accent-bg text-white shadow-xs' : 'bg-[var(--bg-subtle)] text-[var(--text-primary)]'"
            :disabled="checkingUpdate"
            @click="handleCheckUpdate"
          >
            <Icon :icon="checkingUpdate ? iconRefresh : iconDownload" class="w-3.5 h-3.5 shrink-0" :class="{ 'animate-spin': checkingUpdate }" />
            <span>
              {{
                checkingUpdate
                  ? t('about.checking')
                  : ui.availableUpdateVersion
                    ? t('update.newBadge', { ver: ui.availableUpdateVersion })
                    : t('about.checkUpdate')
              }}
            </span>
          </button>
        </div>

        <button
          type="button"
          class="w-full h-8.5 px-3 rounded-xl bg-[var(--bg-subtle)] border-0 flex items-center justify-between gap-2 text-[12px] font-semibold text-[var(--text-primary)] am-tap"
          data-current-changelog-toggle
          @click="echoSystem.haptic('selection'); showCurrentChangelog = !showCurrentChangelog"
        >
          <span class="inline-flex items-center gap-1.5 min-w-0 truncate">
            <Icon :icon="iconFileText" class="w-3.5 h-3.5 am-accent-text shrink-0" />
            <span class="truncate">{{ showCurrentChangelog ? t('update.hideCurrentChangelog') : t('update.viewCurrentChangelog') }}</span>
          </span>
          <Icon :icon="iconChevronDown" class="w-3.5 h-3.5 shrink-0 transition-transform opacity-70" :class="{ 'rotate-180': showCurrentChangelog }" />
        </button>

        <div
          v-if="showCurrentChangelog"
          class="rounded-2xl bg-[var(--bg-subtle)] p-3 text-[12px] leading-relaxed text-[var(--text-secondary)] whitespace-pre-line max-h-56 overflow-y-auto"
          data-current-changelog-body
        >
          {{ currentChangelogBody || `v${appVersion}` }}
        </div>
      </div>

      <!-- Auto-check Update Toggle -->
      <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
        <div class="min-w-0">
          <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.autoCheckUpdate') }}</div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug truncate mt-0.5">{{ t('settings.autoCheckUpdateSub') }}</div>
        </div>
        <input v-model="settings.autoCheckUpdate" type="checkbox" class="ios-switch shrink-0" />
      </label>

      <!-- Collapsible Channel / Mirror -->
      <div data-update-channel-fold>
        <button
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2.5 text-left am-tap"
          @click="echoSystem.haptic('selection'); showUpdateRoutePanel = !showUpdateRoutePanel"
        >
          <span class="text-[14px] font-medium text-[var(--text-primary)] truncate">{{ t('update.channel') }}</span>
          <div class="flex items-center gap-1 text-[12px] text-[var(--text-secondary)] shrink-0">
            <span>
              {{ settings.updateChannel === 'beta' ? t('update.releaseBetaShort') : t('update.releaseStable') }} ·
              {{ settings.updateMirrorMode === 'direct' ? t('update.channelDirect') : t('update.channelAuto') }}
            </span>
            <Icon :icon="iconChevronDown" class="w-3.5 h-3.5 transition-transform opacity-70" :class="{ 'rotate-180': showUpdateRoutePanel }" />
          </div>
        </button>

        <div v-if="showUpdateRoutePanel" class="px-4 pb-3.5 pt-0.5 space-y-2.5">
          <div class="space-y-1.5">
            <div class="text-[11.5px] font-medium text-[var(--text-secondary)]">{{ t('update.releaseChannelLabel') }}</div>
            <SegmentedControl v-model="settings.updateChannel" :options="releaseChannelOptions" />
            <p class="text-[11px] text-[var(--text-tertiary)] leading-relaxed m-0">
              {{ settings.updateChannel === 'beta' ? t('update.releaseBetaHint') : t('update.releaseStableHint') }}
            </p>
          </div>
          <div class="space-y-1.5 pt-1">
            <div class="text-[11.5px] font-medium text-[var(--text-secondary)]">{{ t('update.routeLabel') }}</div>
            <SegmentedControl v-model="settings.updateMirrorMode" :options="mirrorOptions" />
          </div>
          <input
            v-model.trim="settings.customUpdateMirror"
            type="url"
            inputmode="url"
            :placeholder="t('update.customMirrorPlaceholder')"
            class="w-full h-9 px-3 rounded-xl bg-[var(--bg-subtle)] text-[12.5px] text-[var(--text-primary)] border-0 outline-none"
          />
          <p class="text-[11px] text-[var(--text-tertiary)] leading-relaxed m-0">{{ t('update.customMirrorHint') }}</p>
        </div>
      </div>

      <!-- Folded About / Brand / Author / Diagnostics Row -->
      <div>
        <button
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2.5 text-left am-tap"
          @click="echoSystem.haptic('selection'); showUpdateMorePanel = !showUpdateMorePanel"
        >
          <div class="flex items-center gap-2.5 min-w-0">
            <Icon :icon="iconInfoCircle" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="text-[14px] font-medium text-[var(--text-primary)] truncate">{{ t('settings.moreAboutEntryTitle') }}</span>
          </div>
          <div class="flex items-center gap-1.5 text-[12px] text-[var(--text-secondary)] shrink-0">
            <span>{{ t('settings.groupAbout') }}</span>
            <Icon :icon="iconChevronDown" class="w-3.5 h-3.5 transition-transform opacity-70" :class="{ 'rotate-180': showUpdateMorePanel }" />
          </div>
        </button>

        <div v-if="showUpdateMorePanel" class="px-4 pb-4 pt-1 space-y-3" data-settings-about>
          <!-- Compact Brand Card -->
          <div class="ml-about-hero relative rounded-[20px] px-4 py-3.5 overflow-hidden" data-brand-philosophy>
            <div class="ml-about-glow pointer-events-none absolute -top-12 -right-10 w-44 h-44 rounded-full" />
            <div class="relative z-10">
              <div class="flex items-center gap-3">
                <PureToneMark :size="44" class="shadow-md rounded-[12px] shrink-0" />
                <div class="min-w-0 flex-1">
                  <div class="flex items-center gap-2">
                    <span class="text-[16px] font-bold tracking-[0.04em] ml-about-title truncate">{{ t('app.fullName') }}</span>
                    <span class="px-2 py-0.5 rounded-full ml-about-meta-pill text-[10px] font-semibold tabular-nums shrink-0">
                      v{{ appVersion }} · GPL-3.0
                    </span>
                  </div>
                  <p class="m-0 mt-0.5 text-[11.5px] ml-about-copy truncate">{{ t('app.slogan') }}</p>
                </div>
              </div>

              <div class="mt-3 pt-2.5 ml-about-divider flex items-center justify-between gap-2">
                <button
                  type="button"
                  class="flex items-center gap-1.5 bg-transparent border-0 p-0 text-[12px] font-semibold ml-about-title am-tap min-w-0"
                  @click="echoSystem.haptic('selection'); showPhilosophy = !showPhilosophy"
                >
                  <span class="truncate">{{ t('about.philosophyToggle') }}</span>
                  <Icon :icon="iconChevronDown" class="w-3.5 h-3.5 shrink-0 transition-transform opacity-75" :class="{ 'rotate-180': showPhilosophy }" />
                </button>
                <button
                  type="button"
                  class="h-7 px-2.5 rounded-full ml-about-secondary-btn text-[11px] font-semibold inline-flex items-center gap-1 am-tap shrink-0"
                  @click="ui.replaySplash()"
                >
                  <Icon :icon="iconSparkles" class="w-3 h-3 shrink-0" />
                  <span>{{ t('about.replaySplash') }}</span>
                </button>
              </div>

              <div v-if="showPhilosophy" class="mt-2.5 pt-2.5 ml-about-divider space-y-2">
                <p class="m-0 flex items-start gap-2">
                  <span class="ml-about-char w-[18px] h-[18px] rounded-[5px] text-[10px] font-bold inline-flex items-center justify-center shrink-0 mt-[2px]">
                    {{ t('about.miChar') }}
                  </span>
                  <span class="text-[12px] leading-relaxed ml-about-copy">{{ t('about.miDesc') }}</span>
                </p>
                <p class="m-0 flex items-start gap-2">
                  <span class="ml-about-char w-[18px] h-[18px] rounded-[5px] text-[10px] font-bold inline-flex items-center justify-center shrink-0 mt-[2px]">
                    {{ t('about.yinChar') }}
                  </span>
                  <span class="text-[12px] leading-relaxed ml-about-copy">{{ t('about.yinDesc') }}</span>
                </p>
                <p class="m-0 pt-0.5 text-[11.5px] font-semibold ml-about-title">{{ t('about.closing') }}</p>
              </div>
            </div>
          </div>

          <!-- Author & Links Card -->
          <div class="rounded-[20px] bg-[var(--bg-subtle)] p-3.5 space-y-2.5" data-about-author-card>
            <div class="flex items-center gap-2.5">
              <span class="w-9 h-9 rounded-xl am-accent-bg text-white text-[12px] font-extrabold flex items-center justify-center shrink-0">
                HX
              </span>
              <div class="min-w-0 flex-1">
                <div class="flex items-center gap-1.5 flex-wrap">
                  <span class="text-[14px] font-bold text-[var(--text-primary)]">{{ t('about.authorTitle') }}</span>
                  <span class="px-1.5 py-0.5 rounded-full bg-[var(--bg-card)] text-[10.5px] font-mono text-[var(--text-secondary)]">
                    @{{ APP_AUTHOR }}
                  </span>
                </div>
                <p class="m-0 text-[11px] text-[var(--text-secondary)] truncate">{{ t('about.authorShortBio') }}</p>
              </div>
            </div>
            <div class="grid grid-cols-3 gap-2">
              <button
                type="button"
                class="h-8 px-2 rounded-xl bg-[var(--bg-card)] border-0 inline-flex items-center justify-center gap-1 text-[11px] font-semibold text-[var(--text-primary)] am-tap truncate"
                @click="openExternalLink('https://melune.eu.cc')"
              >
                <Icon :icon="iconWorld" class="w-3.5 h-3.5 am-accent-text shrink-0" />
                <span class="truncate">{{ t('about.websiteLabel') }}</span>
              </button>
              <button
                type="button"
                class="h-8 px-2 rounded-xl bg-[var(--bg-card)] border-0 inline-flex items-center justify-center gap-1 text-[11px] font-semibold text-[var(--text-primary)] am-tap truncate"
                @click="openAuthorProfile"
              >
                <Icon :icon="iconBrandGithub" class="w-3.5 h-3.5 shrink-0" />
                <span class="truncate">GitHub</span>
              </button>
              <button
                type="button"
                class="h-8 px-2 rounded-xl bg-[var(--bg-card)] border-0 inline-flex items-center justify-center gap-1 text-[11px] font-semibold text-[var(--text-primary)] am-tap truncate"
                @click="openExternalLink('https://github.com/xhd2005/melune-plugins')"
              >
                <Icon :icon="iconSparkles" class="w-3.5 h-3.5 am-accent-text shrink-0" />
                <span class="truncate">{{ t('about.pluginRepoLabel') }}</span>
              </button>
            </div>
          </div>

          <!-- Repo / Compliance / Copy Diagnostics -->
          <div class="rounded-[20px] bg-[var(--bg-subtle)] overflow-hidden divide-y divide-[var(--hairline)]">
            <button
              type="button"
              class="w-full px-3.5 py-2.5 bg-transparent border-0 flex items-center justify-between gap-2 text-left am-tap"
              @click="openGithubRepo"
            >
              <span class="flex items-center gap-2 min-w-0 text-[13px] font-medium text-[var(--text-primary)] truncate">
                <Icon :icon="iconBrandGithub" class="w-4 h-4 text-[var(--text-secondary)] shrink-0" />
                <span class="truncate">{{ t('about.repoTitle') }}</span>
              </span>
              <span class="text-[11.5px] text-[var(--text-tertiary)] font-mono shrink-0">xhd2005/puretone ↗</span>
            </button>
            <button
              type="button"
              class="w-full px-3.5 py-2.5 bg-transparent border-0 flex items-center justify-between gap-2 text-left am-tap"
              @click="echoSystem.haptic('light'); ui.complianceModalOpen = true"
            >
              <span class="flex items-center gap-2 min-w-0 text-[13px] font-medium text-[var(--text-primary)] truncate">
                <Icon :icon="iconShieldCheck" class="w-4 h-4 am-accent-text shrink-0" />
                <span class="truncate">{{ t('about.disclaimerShort') }}</span>
              </span>
              <span class="text-[11.5px] text-[var(--text-tertiary)] shrink-0">{{ t('common.view') }}</span>
            </button>
            <button
              type="button"
              class="w-full px-3.5 py-2.5 bg-transparent border-0 flex items-center justify-between gap-2 text-left am-tap"
              data-copy-diagnostics-btn
              @click="handleCopyDiagnostics"
            >
              <span class="flex items-center gap-2 min-w-0 text-[13px] font-medium text-[var(--text-primary)] truncate">
                <Icon :icon="iconCopy" class="w-4 h-4 am-accent-text shrink-0" />
                <span class="truncate">{{ t('about.copyDiagnostics') }}</span>
              </span>
              <span class="text-[11.5px] text-[var(--text-tertiary)] shrink-0">v{{ appVersion }}</span>
            </button>
          </div>

          <p class="text-[11px] text-[var(--text-tertiary)] leading-relaxed text-center m-0 pt-0.5">
            {{ t('about.thanks') }}
          </p>
        </div>
      </div>
    </div>
  </section>
</template>

<style scoped>
.ml-about-hero {
  background: var(--ml-about-bg);
  border: 1px solid var(--ml-about-border);
}
.ml-about-glow {
  background: var(--ml-about-glow);
}
.ml-about-title {
  color: var(--ml-about-title);
}
.ml-about-meta-pill {
  background: var(--ml-about-meta-bg);
  color: var(--ml-about-meta-fg);
}
.ml-about-secondary-btn {
  background: var(--ml-about-btn-bg);
  border: 1px solid var(--ml-about-btn-border);
  color: var(--ml-about-btn-fg);
}
.ml-about-divider {
  border-top: 1px solid var(--ml-about-divider);
}
.ml-about-char {
  background: var(--ml-about-char-bg);
  border: 1px solid var(--ml-about-char-border);
  color: var(--ml-about-char-fg);
}
.ml-about-copy {
  color: var(--ml-about-copy);
}
</style>
