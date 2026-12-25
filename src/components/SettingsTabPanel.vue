<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconAdjustments from '@iconify/icons-tabler/adjustments';
import iconBrandGithub from '@iconify/icons-tabler/brand-github';
import iconCheck from '@iconify/icons-tabler/check';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconCopy from '@iconify/icons-tabler/copy';
import iconDatabase from '@iconify/icons-tabler/database';
import iconDownload from '@iconify/icons-tabler/download';
import iconEye from '@iconify/icons-tabler/eye';
import iconFileText from '@iconify/icons-tabler/file-text';
import iconInfoCircle from '@iconify/icons-tabler/info-circle';
import iconListNumbers from '@iconify/icons-tabler/list-numbers';
import iconLockOpen from '@iconify/icons-tabler/lock-open';
import iconMusic from '@iconify/icons-tabler/music';
import iconPalette from '@iconify/icons-tabler/palette';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconSearch from '@iconify/icons-tabler/search';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconSun from '@iconify/icons-tabler/sun';
import iconWorld from '@iconify/icons-tabler/world';
import iconX from '@iconify/icons-tabler/x';
import {
  useSettingsStore,
  type AccentThemeMode,
  type AppearanceMode,
  type AppLocale,
  type AudioCacheLimitMb,
  type DesktopLyricsColorPreset,
  type DesktopLyricsStyle,
  type KeepScreenOnMode,
  type LiquidGlassPreset,
  type LyricFontSize,
  type LyricRenderMode,
  type UpdateChannel,
  type UpdateMirrorMode,
} from '@/stores/settings';
import { usePluginsStore } from '@/stores/plugins';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { isIosUiMode, needsFormFactorSwitchConfirmation, type UiFormFactorOverride } from '@/platform/runtime';
import { echoSystem, type DeviceRomInfo } from '@/native/echoSystem';
import { echoPlayer } from '@/native/echoPlayer';
import {
  APP_AUTHOR,
  APP_QQ_CHAT_GROUP,
  APP_QQ_NOTICE_GROUP,
  APP_REPO_URL,
  checkForAppUpdate,
  FALLBACK_APP_VERSION,
  getCurrentAppVersion,
  probeUpdateMirrorsLatency,
  type UpdateMirrorProbeResult,
} from '@/services/update/updateService';
import { extractVersionChangelog } from '@/utils/changelogParser';
import changelogMd from '../../CHANGELOG.md?raw';
import PureToneMark from './PureToneMark.vue';
import SegmentedControl from './SegmentedControl.vue';
import AudioSourcePriorityCard from './AudioSourcePriorityCard.vue';
import ChangelogCardView from './ChangelogCardView.vue';
import SmoothCollapse from './SmoothCollapse.vue';
import { getSongEffectLabel } from '@/constants/songEffects';

const props = defineProps<{
  active: boolean;
}>();

const emit = defineEmits<{
  (e: 'switch-to-plugins'): void;
}>();

const settings = useSettingsStore();
const plugins = usePluginsStore();
const ui = useUiStore();
const { t } = useI18n();

type SettingsCategoryId = 'appearance' | 'audio' | 'lyrics' | 'system' | 'updates' | 'about';

const activeCategory = ref<SettingsCategoryId>('appearance');
const searchQuery = ref('');
const showSourcesPanel = ref(false);
const showCurrentChangelog = ref(false);
const probingMirrors = ref(false);
const mirrorProbeResults = ref<UpdateMirrorProbeResult[]>([]);
const notifGranted = ref(true);
const batteryUnrestricted = ref(true);
const lockScreenPermGranted = ref(true);
const isIos = computed(() => isIosUiMode());
const romInfo = ref<DeviceRomInfo | null>(null);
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
  if (settings.songEffectId !== 'off') {
    return `${qLabel} · ${getSongEffectLabel(settings.songEffectId)}`;
  }
  if (settings.spatialEffectId) {
    return `${qLabel} · ${t('audio.tabSpatial')}`;
  }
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

const glassPresetOptions = computed<Array<{ id: LiquidGlassPreset; label: string }>>(() => [
  { id: 'off', label: t('settings.glassPresetOff') },
  { id: 'frosted', label: t('settings.glassPresetFrosted') },
  { id: 'liquid', label: t('settings.glassPresetLiquid') },
  { id: 'crystal', label: t('settings.glassPresetCrystal') },
]);

const activeGlassPresetLabel = computed(() => {
  const found = glassPresetOptions.value.find((o) => o.id === settings.liquidGlassPreset);
  return found?.label || t('settings.glassPresetLiquid');
});

const keepScreenOnOptions = computed<Array<{ id: KeepScreenOnMode; label: string }>>(() => [
  { id: 'off', label: t('settings.keepScreenOnOff') },
  { id: 'lyrics', label: t('settings.keepScreenOnLyrics') },
  { id: 'both', label: t('settings.keepScreenOnBoth') },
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

const allowLyricTapSeek = computed<boolean>({
  get: () => settings.lyricSeekMode !== 'off',
  set: (enabled) => {
    echoSystem.haptic('selection');
    settings.lyricSeekMode = enabled ? 'tap' : 'off';
  },
});

const primarySourceLabel = computed(() => {
  const first = settings.audioSourcePriority?.[0] || 'kugou';
  if (first === 'kugou') return '酷狗优先';
  const inst = plugins.getInstalledPlugin(first);
  if (inst?.manifest?.name) return `${inst.manifest.name}优先`;
  return '自定义排序';
});

const hasLandscapeStages = computed(() => plugins.effectiveLandscapeStages.length > 0);

const releaseChannelOptions = computed<Array<{ id: UpdateChannel; label: string }>>(() => [
  { id: 'stable', label: t('update.releaseStable') },
  { id: 'beta', label: t('update.releaseBeta') },
]);

const mirrorModeOptions: ReadonlyArray<{ id: UpdateMirrorMode; label: string }> = [
  { id: 'auto', label: '智能国内加速' },
  { id: 'direct', label: 'GitHub 直连' },
];

const directoryItems = computed<
  Array<{
    id: SettingsCategoryId;
    group: 'primary' | 'secondary';
    title: string;
    shortTitle: string;
    subtitle: string;
    badge: string;
    icon: any;
    toneClass: string;
    hasDot?: boolean;
    keywords: string;
  }>
>(() => [
  {
    id: 'appearance',
    group: 'primary',
    title: '外观与液态玻璃',
    shortTitle: '外观玻璃',
    subtitle: '深浅主题、强调色、通透折射与 3D 重力感应',
    badge: `${appearanceOptions.value.find((o) => o.id === settings.appearance)?.label || ''} · ${activeGlassPresetLabel.value}`,
    icon: iconPalette,
    toneClass: 'st-tone-pink',
    keywords: '外观 主题 深色 浅色 跟随系统 强调色 液态玻璃 毛玻璃 3D 视差 重力 省电 theme dark light glass',
  },
  {
    id: 'audio',
    group: 'primary',
    title: '音频与音源',
    shortTitle: '音频音源',
    subtitle: '无损音质、EQ 音效、独占直通与多音源排序',
    badge: audioEntryBadge.value,
    icon: iconAdjustments,
    toneClass: 'st-tone-audio-grad',
    keywords: '音质 音效 EQ 均衡器 空间 音源 优先级 FLAC Hi-Res USB DAC 独占 audio quality source',
  },
  {
    id: 'lyrics',
    group: 'primary',
    title: '歌词与播放体验',
    shortTitle: '歌词播放',
    subtitle: '逐字卡拉OK、景深虚化、声明过滤、悬浮歌词与锁屏',
    badge: `${settings.lyricRenderMode === 'line' ? '逐行' : '逐字'} · ${settings.desktopLyricsEnabled ? '悬浮已开' : '常亮设置'}`,
    icon: iconMusic,
    toneClass: 'st-tone-amber',
    keywords: '歌词 逐字 翻译 罗马音 景深 虚化 过滤 声明 悬浮 桌面歌词 画中画 锁屏 灵动岛 原子岛 蓝牙 车载 横屏 常亮 lyrics',
  },
  {
    id: 'system',
    group: 'primary',
    title: '存储、保活与通用',
    shortTitle: '存储系统',
    subtitle: '缓存上限、后台白名单、设备形态与多语言',
    badge: `${cacheUsedLabel.value} / ${cacheLimitLabel.value}`,
    icon: iconDatabase,
    toneClass: 'st-tone-blue',
    keywords: '缓存 清理 存储 保活 电池 通知 权限 焦点 车机 电视 形态 震动 触感 语言 cache storage language',
  },
  {
    id: 'updates',
    group: 'secondary',
    title: '更新与国内加速',
    shortTitle: '更新加速',
    subtitle: '检查新版、测试通道、国内镜像测速与自定义节点',
    badge: ui.availableUpdateVersion ? `新版 v${ui.availableUpdateVersion}` : `v${appVersion.value}`,
    icon: iconDownload,
    toneClass: 'st-tone-emerald',
    hasDot: Boolean(ui.availableUpdateVersion),
    keywords: '更新 升级 测试版 正式版 国内 加速 镜像 测速 节点 代理 GFW update mirror beta stable',
  },
  {
    id: 'about',
    group: 'secondary',
    title: '关于弥音与开源共建',
    shortTitle: '关于弥音',
    subtitle: '官方交流群、开源仓库、免责声明与诊断信息',
    badge: 'GPL-3.0',
    icon: iconInfoCircle,
    toneClass: 'st-tone-indigo',
    keywords: '关于 弥音 作者 群 QQ 交流 通知 GitHub 贡献 开源 免责 诊断 about melune',
  },
]);

const normalizedSettingsSearch = computed(() => searchQuery.value.trim().toLowerCase());

const filteredDirectoryItems = computed(() => {
  const q = normalizedSettingsSearch.value;
  if (!q) return directoryItems.value;
  return directoryItems.value.filter(
    (item) =>
      item.title.toLowerCase().includes(q) ||
      item.shortTitle.toLowerCase().includes(q) ||
      item.subtitle.toLowerCase().includes(q) ||
      item.keywords.toLowerCase().includes(q),
  );
});

const activeCategoryMeta = computed(
  () => directoryItems.value.find((item) => item.id === activeCategory.value) || directoryItems.value[0],
);

function selectCategory(id: SettingsCategoryId) {
  if (activeCategory.value === id && !searchQuery.value) return;
  echoSystem.haptic('selection');
  searchQuery.value = '';
  activeCategory.value = id;
}

function showCategorySection(id: SettingsCategoryId): boolean {
  if (normalizedSettingsSearch.value) {
    return filteredDirectoryItems.value.some((item) => item.id === id);
  }
  return activeCategory.value === id;
}

async function handleProbeMirrors() {
  if (probingMirrors.value) return;
  echoSystem.haptic('light');
  probingMirrors.value = true;
  try {
    mirrorProbeResults.value = await probeUpdateMirrorsLatency({
      customMirror: settings.customUpdateMirror,
      timeoutMs: 4200,
    });
    const okCount = mirrorProbeResults.value.filter((r) => r.ok).length;
    const fastest = mirrorProbeResults.value.find((r) => r.ok);
    if (fastest) {
      ui.showToast(`测速完成：${okCount} 个节点可用，最快 ${fastest.label} (${fastest.latencyMs}ms)`, 3000);
    } else {
      ui.showToast('暂未探测到可用节点，请检查网络或配置自定义镜像', 3200);
    }
  } finally {
    probingMirrors.value = false;
  }
}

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

const formFactorOptions: Array<{ id: UiFormFactorOverride; label: string }> = [
  { id: 'auto', label: '自动识别' },
  { id: 'mobile', label: '手机平板' },
  { id: 'car', label: '车机' },
  { id: 'tv', label: '电视' },
];

const currentChangelogBody = computed(() => extractVersionChangelog(changelogMd, appVersion.value));

function selectAppearance(mode: AppearanceMode) {
  if (settings.appearance === mode) return;
  echoSystem.haptic('selection');
  settings.appearance = mode;
}

function selectAccentMode(mode: AccentThemeMode) {
  if (settings.accentMode === mode) return;
  echoSystem.haptic('selection');
  settings.accentMode = mode;
}

function selectFormFactorMode(mode: UiFormFactorOverride) {
  if (settings.uiFormFactorMode === mode) return;
  echoSystem.haptic('selection');
  if (needsFormFactorSwitchConfirmation(mode, ui.detectedFormFactor)) {
    ui.pendingFormFactorConfirm = mode as 'car' | 'tv';
    return;
  }
  ui.clearFormFactorRevertTimer();
  settings.uiFormFactorMode = mode;
  if (mode === 'car' || mode === 'tv') {
    ui.accountSheetOpen = false;
  }
}

async function refreshDeviceStats() {
  const [perm, overlayPerm, batteryOk, cache, snapStats, ver, rom] = await Promise.all([
    echoSystem.checkNotificationPermission(),
    echoSystem.checkLockScreenOverlayPermission(),
    echoSystem.isIgnoringBatteryOptimizations(),
    echoPlayer.getAudioCacheStats(),
    echoSystem.getSnapshotCacheStats(),
    getCurrentAppVersion(),
    echoSystem.getDeviceRomInfo(),
  ]);
  notifGranted.value = perm.granted;
  lockScreenPermGranted.value = overlayPerm;
  batteryUnrestricted.value = batteryOk;
  cacheUsedBytes.value = cache.usedBytes;
  cacheMaxBytes.value = cache.maxBytes;
  snapshotUsedBytes.value = snapStats.usedBytes;
  snapshotPlaylistCount.value = snapStats.playlistCount;
  appVersion.value = ver;
  romInfo.value = rom;
}

watch(
  () => [ui.accountSheetOpen, props.active] as const,
  ([open, active]) => {
    if (open && active) {
      void refreshDeviceStats();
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
    showInForeground: false,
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

async function handleOpenOemBgSettings() {
  echoSystem.haptic('light');
  const res = await echoSystem.openOemBackgroundSettings();
  if (!res.opened) {
    await handleOpenAppBatterySettings();
  }
}

function openComplianceReview() {
  echoSystem.haptic('light');
  requestAnimationFrame(() => {
    ui.complianceModalOpen = true;
  });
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
      if (res?.channelEmptyNotice) {
        ui.showToast(res.channelEmptyNotice, 3800);
      } else {
        const via = res?.checkedVia ? ` (${res.checkedVia})` : '';
        ui.showToast(`${t('settings.upToDate', { ver: appVersion.value })}${via}`);
      }
    }
  } catch (e: any) {
    ui.showToast(e?.message || '检查更新失败，请稍后重试', 3200);
  } finally {
    checkingUpdate.value = false;
  }
}

async function openExternalLink(url: string) {
  echoSystem.haptic('light');
  await echoSystem.openExternalUrl(url);
}

async function copyQqGroup(label: string, groupId: string) {
  echoSystem.haptic('light');
  await echoSystem.copyToClipboard(groupId);
  ui.showToast(`已复制${label}：${groupId}`);
}

async function handleCopyDiagnostics() {
  echoSystem.haptic('light');
  const ua = typeof navigator !== 'undefined' ? navigator.userAgent : 'unknown';
  const playbackDiag = await echoPlayer.getPlaybackDiagnostics().catch(() => null);
  const infoLines = [
    `App: MELUNE v${appVersion.value} (${settings.updateChannel})`,
    `Theme: ${settings.appearance} / ${settings.accentMode} / Glass=${settings.liquidGlassPreset}`,
    `Quality: ${settings.quality} / EQ: ${settings.eqPreset} / Transition: ${settings.transitionMode}`,
    `Device: rom=${romInfo.value?.rom || 'unknown'}, sdk=${romInfo.value?.sdkInt || '?'}, batteryUnrestricted=${batteryUnrestricted.value}`,
    `Plugins: ${plugins.installed.filter((p) => p.enabled).length}/${plugins.installed.length} enabled`,
    `AudioCache: ${cacheUsedLabel.value} / ${cacheLimitLabel.value}`,
    `UA: ${ua}`,
  ];
  if (playbackDiag?.formattedText) {
    infoLines.push('', playbackDiag.formattedText);
  }
  await echoSystem.copyToClipboard(infoLines.join('\n'));
  ui.showToast(t('about.diagnosticsCopied'));
}
</script>

<template>
  <!-- Unified Apple × Coda Preferences: Compact Search + Horizontal Category Pills + Direct Single-Page Cards -->
  <div class="space-y-3.5 pb-6" data-settings-flat-page data-settings-unified-pills>
    <!-- Compact Crystal Search Field -->
    <div class="st-search-bar px-3.5 h-10 rounded-full bg-[var(--bg-card)] border border-[var(--hairline)] flex items-center gap-2">
      <Icon :icon="iconSearch" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
      <input
        v-model="searchQuery"
        type="text"
        placeholder="搜索设置项（主题、液态玻璃、歌词、国内加速…）"
        class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[13px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
        data-mobile-settings-search-input
      />
      <button
        v-if="searchQuery"
        type="button"
        class="w-5 h-5 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] am-tap"
        @click="searchQuery = ''"
      >
        <Icon :icon="iconX" class="w-3 h-3" />
      </button>
    </div>

    <!-- Horizontal Scrollable Category Pills (1-Tap Direct Access, Zero Subpage Maze!) -->
    <div class="am-hscroll flex items-center gap-2 -mx-4 px-4 py-0.5" data-settings-category-pills>
      <button
        v-for="item in directoryItems"
        :key="item.id"
        type="button"
        class="st-cat-pill am-tap shrink-0"
        :class="!normalizedSettingsSearch && activeCategory === item.id ? 'is-active' : ''"
        :data-settings-cat-pill="item.id"
        @click="selectCategory(item.id)"
      >
        <span class="st-cat-pill-icon" :class="item.toneClass">
          <Icon :icon="item.icon" class="w-3 h-3 text-white" />
        </span>
        <span class="whitespace-nowrap">{{ item.shortTitle }}</span>
        <span v-if="item.hasDot" class="w-1.5 h-1.5 rounded-full bg-[#ff3b30] shrink-0" />
      </button>
    </div>

    <!-- Active Category Contextual Caption (when not searching) -->
    <div v-if="!normalizedSettingsSearch && activeCategoryMeta" class="px-1 flex items-center justify-between gap-2">
      <div class="min-w-0">
        <div class="text-[15px] font-bold tracking-tight text-[var(--text-primary)] truncate">
          {{ activeCategoryMeta.title }}
        </div>
        <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
          {{ activeCategoryMeta.subtitle }}
        </div>
      </div>
      <span class="px-2.5 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[11px] font-semibold text-[var(--text-secondary)] shrink-0 max-w-[132px] truncate">
        {{ activeCategoryMeta.badge }}
      </span>
    </div>

    <!-- Empty Search Notice -->
    <div
      v-if="normalizedSettingsSearch && !filteredDirectoryItems.length"
      class="st-card px-5 py-8 text-center text-[13px] text-[var(--text-secondary)]"
    >
      未找到与「{{ searchQuery }}」相关的设置项
    </div>

    <Transition name="st-pane-fade" mode="out-in">
      <div :key="normalizedSettingsSearch ? `search:${normalizedSettingsSearch}` : activeCategory" class="space-y-3.5">
      <!-- ==================== CATEGORY 1: 外观与液态玻璃 ==================== -->
      <section v-if="showCategorySection('appearance')" class="space-y-1.5" data-settings-group="appearance">
        <div class="st-card divide-y divide-[var(--hairline)]">

        <!-- Visual 3-Card Theme Picker -->
        <div class="px-4 py-3.5 space-y-2.5" data-appearance-cards>
          <div class="flex items-center justify-between gap-2">
            <span class="text-[14px] font-semibold text-[var(--text-primary)] truncate">
              {{ t('settings.appearance') }}
            </span>
            <span class="text-[11.5px] font-medium text-[var(--text-tertiary)] shrink-0">
              {{ appearanceOptions.find((o) => o.id === settings.appearance)?.label }}
            </span>
          </div>

          <div class="grid grid-cols-3 gap-2.5">
            <button
              v-for="opt in appearanceOptions"
              :key="opt.id"
              type="button"
              class="st-theme-tile am-tap"
              :class="{ 'is-selected': settings.appearance === opt.id }"
              @click="selectAppearance(opt.id)"
            >
              <div class="st-theme-preview" :class="`is-${opt.id}`">
                <template v-if="opt.id === 'system'">
                  <div class="st-preview-half is-light">
                    <div class="st-mini-bar w-7 bg-[#d7dce8]" />
                    <div class="st-mini-card bg-white" />
                  </div>
                  <div class="st-preview-half is-dark">
                    <div class="st-mini-bar w-6 bg-[#3b4254]" />
                    <div class="st-mini-card bg-[#252730]" />
                  </div>
                </template>
                <template v-else-if="opt.id === 'light'">
                  <div class="st-preview-full is-light">
                    <div class="st-mini-bar w-10 bg-[#d8dde9]" />
                    <div class="st-mini-card bg-white" />
                    <div class="st-mini-pill bg-[#3456be]/20" />
                  </div>
                </template>
                <template v-else>
                  <div class="st-preview-full is-dark">
                    <div class="st-mini-bar w-10 bg-[#3c4152]" />
                    <div class="st-mini-card bg-[#23252d]" />
                    <div class="st-mini-pill bg-[#6b96ff]/35" />
                  </div>
                </template>
                <span v-if="settings.appearance === opt.id" class="st-theme-check">
                  <Icon :icon="iconCheck" class="w-2.5 h-2.5 text-white" />
                </span>
              </div>
              <span
                class="text-[11.5px] font-semibold mt-1.5 truncate"
                :class="settings.appearance === opt.id ? 'am-accent-text' : 'text-[var(--text-secondary)]'"
              >
                {{ opt.label }}
              </span>
            </button>
          </div>
        </div>

        <!-- Visual 2-Card Accent Swatch Selector -->
        <div class="px-4 py-3.5 space-y-2.5" data-accent-cards>
          <div class="text-[14px] font-semibold text-[var(--text-primary)] truncate">
            {{ t('settings.accent') }}
          </div>
          <div class="grid grid-cols-2 gap-2.5">
            <button
              v-for="opt in accentOptions"
              :key="opt.id"
              type="button"
              class="st-swatch-card am-tap"
              :class="{ 'is-selected': settings.accentMode === opt.id }"
              @click="selectAccentMode(opt.id)"
            >
              <span
                class="st-swatch-orb shrink-0"
                :class="opt.id === 'dynamic' ? 'is-dynamic' : 'is-moonlit'"
              />
              <span class="text-[12.5px] font-semibold text-[var(--text-primary)] truncate flex-1 text-left">
                {{ opt.label }}
              </span>
              <Icon
                v-if="settings.accentMode === opt.id"
                :icon="iconCheck"
                class="w-4 h-4 am-accent-text shrink-0"
              />
            </button>
          </div>
        </div>

        <!-- 4-Tier Liquid Glass Picker -->
        <div class="px-4 py-3.5 space-y-2.5" data-liquid-glass-card>
          <div class="flex items-center justify-between gap-2">
            <div class="min-w-0">
              <div class="text-[14px] font-semibold text-[var(--text-primary)] truncate">
                {{ t('settings.glassTitle') }}
              </div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
                选「关闭」可停用毛玻璃模糊并显著省电
              </div>
            </div>
            <span class="px-2.5 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[11.5px] font-bold am-accent-text shrink-0">
              {{ activeGlassPresetLabel }}
            </span>
          </div>

          <SegmentedControl
            v-model="settings.liquidGlassPreset"
            :options="glassPresetOptions"
            data-liquid-glass-control
          />
        </div>

        <!-- 3D Gravity Parallax Toggle -->
        <div class="px-4 py-3.5 flex items-center justify-between gap-3" data-mobile-gravity3d-setting>
          <div class="min-w-0">
            <div class="text-[14px] font-semibold text-[var(--text-primary)] truncate">
              {{ t('desktop.settings.gravity3dParallax') }}
            </div>
            <div class="text-[11px] text-[var(--text-secondary)] mt-0.5 leading-snug">
              {{ t('desktop.settings.gravity3dParallaxSub') }}
            </div>
          </div>
          <button
            type="button"
            role="switch"
            :aria-checked="settings.gravity3dParallax"
            class="relative inline-flex h-[28px] w-[48px] shrink-0 items-center rounded-full border-0 p-0.5 transition-colors cursor-pointer"
            :class="settings.gravity3dParallax ? 'am-accent-bg' : 'bg-[var(--bg-subtle)]'"
            data-mobile-gravity3d-toggle
            @click="echoSystem.haptic('selection'); settings.gravity3dParallax = !settings.gravity3dParallax"
          >
            <span
              class="inline-block h-[24px] w-[24px] rounded-full bg-white shadow transition-transform duration-200"
              :class="settings.gravity3dParallax ? 'translate-x-[20px]' : 'translate-x-0'"
            />
          </button>
        </div>
      </div>
    </section>

    <!-- ==================== CATEGORY 2: 音频与音源 ==================== -->
    <section v-if="showCategorySection('audio')" class="space-y-3" data-settings-group="audio">
      <div class="st-card divide-y divide-[var(--hairline)]">
        <button
          type="button"
          class="st-dir-row am-row-press"
          data-settings-audio-entry
          @click="openAudioEffectSheet"
        >
          <span class="st-badge st-tone-audio-grad">
            <Icon :icon="iconAdjustments" class="w-4 h-4 text-white" />
          </span>
          <span class="text-[14.5px] font-medium text-[var(--text-primary)] truncate flex-1 text-left">
            {{ t('settings.audioEffectEntryTitle') }}
          </span>
          <span class="text-[12px] font-medium text-[var(--text-secondary)] truncate max-w-[136px] shrink-0">
            {{ audioEntryBadge }}
          </span>
          <Icon :icon="iconChevronRight" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
        </button>

        <div data-settings-sources-fold>
          <button
            type="button"
            class="st-dir-row am-row-press"
            @click="echoSystem.haptic('selection'); showSourcesPanel = !showSourcesPanel"
          >
            <span class="st-badge st-tone-blue">
              <Icon :icon="iconListNumbers" class="w-4 h-4 text-white" />
            </span>
            <span class="text-[14.5px] font-medium text-[var(--text-primary)] truncate flex-1 text-left">
              多音源优先级
            </span>
            <span class="text-[12px] text-[var(--text-secondary)] truncate max-w-[116px] shrink-0">
              {{ primarySourceLabel }}
            </span>
            <Icon
              :icon="iconChevronDown"
              class="w-4 h-4 text-[var(--text-tertiary)] shrink-0 transition-transform duration-200"
              :class="{ 'rotate-180': showSourcesPanel }"
            />
          </button>
          <SmoothCollapse :open="showSourcesPanel">
            <div class="border-t border-[var(--hairline)]">
              <AudioSourcePriorityCard variant="mobile" @open-plugins="emit('switch-to-plugins')" />
            </div>
          </SmoothCollapse>
        </div>

        <button
          v-if="isIos"
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2.5 text-left am-row-press"
          data-ios-airplay-btn
          @click="echoSystem.haptic('selection'); echoPlayer.presentAirPlayPicker()"
        >
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate">AirPlay 2 隔空投屏与音频设备</div>
            <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
              切换 HomePod / AirPods / 蓝牙音响输出
            </div>
          </div>
          <Icon :icon="iconChevronRight" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
        </button>
      </div>
    </section>

    <!-- ==================== CATEGORY 3: 歌词与播放体验 ==================== -->
    <section v-if="showCategorySection('lyrics')" class="space-y-1.5" data-settings-group="playback">
      <div class="st-card divide-y divide-[var(--hairline)]">

        <!-- Lyric Render Mode & Font Size -->
        <div class="px-4 py-3.5 space-y-2.5" data-lyric-render-mode-setting>
          <div class="flex items-center justify-between gap-2">
            <span class="text-[14px] font-medium text-[var(--text-primary)]">{{ t('settings.lyricRenderMode') }}</span>
            <div class="w-[176px] shrink-0">
              <SegmentedControl v-model="effectiveLyricRenderMode" :options="lyricRenderModeOptions" />
            </div>
          </div>
          <div class="flex items-center justify-between gap-2">
            <span class="text-[14px] font-medium text-[var(--text-primary)]">{{ t('settings.lyricSize') }}</span>
            <div class="w-[186px] shrink-0">
              <SegmentedControl v-model="settings.lyricFontSize" :options="lyricSizeOptions" />
            </div>
          </div>
        </div>

        <!-- Auto Filter Lyric Credit / Metadata Lines (Coda parity) -->
        <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-filter-lyric-credits-setting>
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">自动过滤制作人/版权声明行</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              自动净化作词、作曲、母带师、发行公司等非正文行，只留纯粹歌词
            </div>
          </div>
          <input v-model="settings.filterLyricCredits" type="checkbox" class="ios-switch shrink-0" />
        </label>

        <!-- Progressive Depth Blur Toggle -->
        <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-lyric-depth-blur-setting>
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">歌词渐进景深虚化</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              非当前行歌词随距离柔和虚化融入彩雾背景，滑动查阅时自动恢复清晰
            </div>
          </div>
          <input v-model="settings.lyricDepthBlur" type="checkbox" class="ios-switch shrink-0" />
        </label>

        <!-- Single Clean Tap-to-Seek Lyric Switch (with built-in bottom guard & post-scroll shield) -->
        <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-lyric-seek-toggle>
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">点击歌词跳转进度</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              内置底缘防误触与滑动后保护，关闭后歌词仅支持滑动浏览
            </div>
          </div>
          <input v-model="allowLyricTapSeek" type="checkbox" class="ios-switch shrink-0" />
        </label>

        <!-- Lockscreen / Live Island / Atomic Walkman Lyrics -->
        <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-live-island-lyrics-card>
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.lockLyrics') }}</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">{{ t('settings.lockLyricsSub') }}</div>
          </div>
          <input v-model="settings.showLockScreenLyrics" type="checkbox" class="ios-switch shrink-0" />
        </label>

        <!-- Swap Title / Live Lyric Position (Issue #72) -->
        <label
          v-if="!isIos && settings.showLockScreenLyrics"
          class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer"
          data-live-lyric-prefer-title-setting
        >
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">灵动岛 / 锁屏大字优先显示歌词</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              开启后主行大字滚动歌词、副行显示「歌名 · 歌手」；关闭则恢复歌名在上、歌词在下
            </div>
          </div>
          <input v-model="settings.liveLyricPreferTitle" type="checkbox" class="ios-switch shrink-0" />
        </label>

        <!-- Car Bluetooth AVRCP Lyrics -->
        <label v-if="!isIos" class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-bluetooth-car-lyrics-setting>
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">车载蓝牙歌词（AVRCP）</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              连接车载蓝牙音频时同步推送歌词至中控屏与仪表盘
            </div>
          </div>
          <input v-model="settings.bluetoothCarLyrics" type="checkbox" class="ios-switch shrink-0" />
        </label>

        <!-- Native Desktop Floating Lyrics (or iOS PiP) -->
        <div class="px-4 py-3 space-y-3" data-desktop-lyrics-card>
          <label class="flex items-center justify-between gap-3 cursor-pointer">
            <div class="min-w-0 flex-1">
              <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
                <span class="truncate">{{ isIos ? '画中画悬浮歌词（PiP）' : t('settings.desktopLyrics') }}</span>
                <span
                  v-if="settings.desktopLyricsEnabled"
                  class="w-2 h-2 rounded-full shrink-0"
                  :class="lockScreenPermGranted || isIos ? 'bg-[#34c759]' : 'bg-[#ff9500]'"
                />
              </div>
              <div class="text-[11px] text-[var(--text-secondary)] leading-snug truncate mt-0.5">
                {{ isIos ? '通过苹果原生画中画，在任意应用顶层悬浮双语歌词' : t('settings.desktopLyricsSub') }}
              </div>
            </div>
            <input
              :checked="settings.desktopLyricsEnabled"
              type="checkbox"
              class="ios-switch shrink-0"
              @change="handleToggleDesktopLyrics"
            />
          </label>

          <SmoothCollapse :open="settings.desktopLyricsEnabled">
            <div class="st-inset-box p-3 space-y-3" data-desktop-lyrics-controls>
              <div class="grid grid-cols-2 gap-2">
                <button
                  type="button"
                  class="h-8.5 px-3 rounded-xl am-accent-bg text-[var(--accent-fg)] text-[12px] font-semibold border-0 inline-flex items-center justify-center gap-1 am-tap truncate"
                  @click="handlePreviewDesktopLyrics"
                >
                  <Icon :icon="iconEye" class="w-3.5 h-3.5 shrink-0" />
                  <span class="truncate">{{ t('settings.btnPreviewDesktopLyrics') }}</span>
                </button>
                <button
                  type="button"
                  class="h-8.5 px-3 rounded-xl bg-[var(--bg-card)] text-[var(--text-primary)] text-[12px] font-semibold border-0 inline-flex items-center justify-center gap-1 am-tap truncate shadow-xs"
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
          </SmoothCollapse>
        </div>

        <!-- Auto Landscape Now Playing (only shown when a landscape stage plugin like Folia is enabled) -->
        <label
          v-if="hasLandscapeStages"
          class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer"
          data-auto-landscape-setting
        >
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">播放页随重力自动横屏</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              横握手机自动切换横屏舞台，默认关闭防躺卧误转
            </div>
          </div>
          <input
            v-model="settings.autoLandscapeNowPlaying"
            type="checkbox"
            class="ios-switch shrink-0"
            data-auto-landscape-toggle
          />
        </label>

        <!-- Keep Screen On -->
        <div class="px-4 py-3.5 space-y-2" data-keep-screen-on-setting>
          <div class="flex items-center gap-2">
            <Icon :icon="iconSun" class="w-4 h-4 text-[#e08200] shrink-0" />
            <span class="text-[13.5px] font-semibold text-[var(--text-primary)]">
              {{ t('settings.keepScreenOnTitle') }}
            </span>
          </div>
          <SegmentedControl v-model="settings.keepScreenOnMode" :options="keepScreenOnOptions" />
        </div>
      </div>
    </section>

    <!-- ==================== CATEGORY 4: 存储、保活与通用 ==================== -->
    <section v-if="showCategorySection('system')" class="space-y-1.5" data-settings-group="system">
      <div class="st-card divide-y divide-[var(--hairline)]">
        <!-- Audio Cache Limit & Clear -->
        <div class="px-4 py-3.5 space-y-2.5">
          <div class="flex items-center justify-between gap-3">
            <div class="min-w-0">
              <div class="text-[14px] font-semibold text-[var(--text-primary)] truncate">{{ t('settings.cacheTitle') }}</div>
              <div class="text-[11px] text-[var(--text-secondary)] tabular-nums truncate mt-0.5">
                {{ t('settings.cacheSub', { used: cacheUsedLabel, limit: cacheLimitLabel }) }}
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
          <div v-if="settings.audioCacheMaxMb > 0" class="h-[6px] rounded-full bg-[var(--bg-subtle)] overflow-hidden">
            <div class="h-full rounded-full st-cache-fill transition-all duration-300" :style="{ width: `${cacheUsagePercent}%` }" />
          </div>
          <SegmentedControl
            :model-value="settings.audioCacheMaxMb"
            :options="audioCacheOptions"
            tabular-nums
            @change="handleSelectCacheLimit"
          />
        </div>

        <!-- Playlist Snapshot Cache -->
        <div class="px-4 py-3 flex items-center justify-between gap-3">
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate">{{ t('settings.snapshotCacheTitle') }}</div>
            <div class="text-[11px] text-[var(--text-secondary)] tabular-nums truncate mt-0.5">
              {{ t('settings.snapshotCacheSub', { count: snapshotPlaylistCount, size: snapshotUsedLabel }) }}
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

        <!-- iOS Native AirPlay 2 -->
        <button
          v-if="isIos"
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2.5 text-left am-row-press"
          data-ios-airplay-btn
          @click="echoSystem.haptic('selection'); echoPlayer.presentAirPlayPicker()"
        >
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate">AirPlay 2 隔空投屏与音频设备</div>
            <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
              切换 HomePod / AirPods / 蓝牙音响输出
            </div>
          </div>
          <Icon :icon="iconChevronRight" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
        </button>

        <!-- Android Background Keep-Alive & Notifications -->
        <div v-if="!isIos" class="px-4 py-3.5 space-y-2.5">
          <div class="flex items-center justify-between gap-2">
            <span class="text-[14px] font-semibold text-[var(--text-primary)]">{{ t('settings.systemAndPermissions') }}</span>
            <span
              class="px-2 py-0.5 rounded-full text-[10.5px] font-semibold inline-flex items-center gap-1"
              :class="notifGranted && batteryUnrestricted ? 'pt-tone-success' : 'pt-tone-warning'"
            >
              <span class="w-1.5 h-1.5 rounded-full" :class="notifGranted && batteryUnrestricted ? 'bg-[#34c759]' : 'bg-[#ff9500]'" />
              <span>{{ notifGranted && batteryUnrestricted ? t('settings.permStatusReady') : t('settings.permStatusPending') }}</span>
            </span>
          </div>
          <div class="grid gap-2" :class="notifGranted ? 'grid-cols-2' : 'grid-cols-1'">
            <button
              type="button"
              class="h-8.5 px-3 rounded-xl text-[12px] font-semibold border-0 am-tap truncate"
              :class="notifGranted ? 'bg-[var(--bg-subtle)] text-[var(--text-primary)]' : 'am-accent-bg text-[var(--accent-fg)]'"
              @click="handleMediaControlAction"
            >
              {{ notifGranted ? t('settings.btnNotif') : t('common.open') }}
            </button>
            <button
              v-if="notifGranted"
              type="button"
              class="h-8.5 px-3 rounded-xl bg-[var(--bg-subtle)] text-[12px] font-semibold border-0 inline-flex items-center justify-center am-tap truncate"
              :class="batteryUnrestricted ? 'text-[var(--tone-success-fg)]' : 'text-[var(--tone-warning-fg)]'"
              @click="handleOpenAppBatterySettings"
            >
              <span class="w-1.5 h-1.5 rounded-full mr-1.5 shrink-0" :class="batteryUnrestricted ? 'bg-[#34c759]' : 'bg-[#ff9500]'" />
              <span class="truncate">{{ batteryUnrestricted ? `${t('settings.btnKeepAlive')} · 已放行` : `${t('settings.btnKeepAlive')} · 待放行` }}</span>
            </button>
          </div>
          <button
            type="button"
            class="w-full h-8.5 px-3 rounded-xl bg-[var(--bg-subtle)] text-[12px] font-semibold text-[var(--text-primary)] border-0 inline-flex items-center justify-center gap-1.5 am-tap truncate"
            data-oem-bg-settings-btn
            @click="handleOpenOemBgSettings"
          >
            <Icon :icon="iconShieldCheck" class="w-3.5 h-3.5 am-accent-text shrink-0" />
            <span class="truncate">{{ t('settings.oemBgKeepAliveBtn') }}</span>
          </button>
        </div>

        <!-- Ignore Brief Audio Focus Loss -->
        <label
          v-if="!isIos"
          class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer"
          data-ignore-brief-focus-setting
        >
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)]">后台防短暂抢占打断</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
              系统提示音或车载播报后自动恢复播放
            </div>
          </div>
          <input
            v-model="settings.ignoreBriefAudioFocusLoss"
            type="checkbox"
            class="ios-switch shrink-0"
            data-ignore-brief-focus-toggle
          />
        </label>

        <!-- Device Form Factor (Android universal APK) -->
        <div v-if="!isIos" class="px-4 py-3.5 space-y-2" data-form-factor-setting>
          <div>
            <div class="text-[14px] font-semibold text-[var(--text-primary)]">设备界面形态</div>
            <div class="text-[11px] text-[var(--text-secondary)] mt-0.5">
              自动识别手机、平板、车机与电视，亦可手动切换
            </div>
          </div>
          <SegmentedControl
            :model-value="settings.uiFormFactorMode"
            :options="formFactorOptions"
            data-form-factor-control
            @update:model-value="(v) => selectFormFactorMode(v as UiFormFactorOverride)"
          />
        </div>

        <!-- Haptics -->
        <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-haptics-setting>
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.hapticsTitle') }}</div>
            <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">{{ t('settings.hapticsSub') }}</div>
          </div>
          <input v-model="settings.hapticsEnabled" type="checkbox" class="ios-switch shrink-0" data-haptics-toggle />
        </label>

        <!-- Language -->
        <div class="px-4 py-3.5 space-y-2" data-language-fold>
          <div class="text-[14px] font-semibold text-[var(--text-primary)]">{{ t('settings.language') }}</div>
          <SegmentedControl v-model="settings.locale" :options="langOptions" />
        </div>
      </div>
    </section>

    <!-- ==================== CATEGORY 5: 更新与国内加速 ==================== -->
    <section v-if="showCategorySection('updates')" class="space-y-3" data-settings-update>
      <div class="st-card divide-y divide-[var(--hairline)]">
        <!-- Hero Version & One-Tap Update Check -->
        <div class="px-4 py-3.5 space-y-2.5">
          <div class="flex items-center justify-between gap-3">
            <div class="flex items-center gap-3 min-w-0">
              <PureToneMark :size="40" class="rounded-[12px] shadow-xs shrink-0" />
              <div class="min-w-0">
                <div class="flex items-center gap-1.5">
                  <span class="text-[15px] font-bold text-[var(--text-primary)] tabular-nums truncate">
                    MELUNE v{{ appVersion }}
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
              :class="ui.availableUpdateVersion ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs' : 'bg-[var(--bg-subtle)] text-[var(--text-primary)]'"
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
            class="w-full h-8.5 px-3 rounded-xl bg-[var(--bg-subtle)] border-0 flex items-center justify-between gap-2 text-[12px] font-semibold text-[var(--text-primary)] am-row-press"
            data-current-changelog-toggle
            @click="echoSystem.haptic('selection'); showCurrentChangelog = !showCurrentChangelog"
          >
            <span class="inline-flex items-center gap-1.5 min-w-0 truncate">
              <Icon :icon="iconFileText" class="w-3.5 h-3.5 am-accent-text shrink-0" />
              <span class="truncate">{{ showCurrentChangelog ? t('update.hideCurrentChangelog') : t('update.viewCurrentChangelog') }}</span>
            </span>
            <Icon :icon="iconChevronDown" class="w-3.5 h-3.5 shrink-0 transition-transform opacity-70" :class="{ 'rotate-180': showCurrentChangelog }" />
          </button>

          <SmoothCollapse :open="showCurrentChangelog">
            <div class="rounded-2xl bg-[var(--bg-subtle)] p-2.5 max-h-72 overflow-y-auto" data-current-changelog-body>
              <ChangelogCardView :markdown="currentChangelogBody || `v${appVersion}`" compact collapse-details />
            </div>
          </SmoothCollapse>
        </div>

        <!-- Auto Check Update + Channel -->
        <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
          <div class="min-w-0">
            <div class="text-[14px] font-medium text-[var(--text-primary)] leading-snug">{{ t('settings.autoCheckUpdate') }}</div>
            <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">下载更新时自动竞速优选最快线路</div>
          </div>
          <input v-model="settings.autoCheckUpdate" type="checkbox" class="ios-switch shrink-0" />
        </label>

        <div class="px-4 py-3.5 space-y-1.5" data-update-channel-fold>
          <div class="text-[12px] font-semibold text-[var(--text-secondary)]">{{ t('update.releaseChannelLabel') }}</div>
          <SegmentedControl v-model="settings.updateChannel" :options="releaseChannelOptions" />
        </div>
      </div>

      <!-- China Zero-VPN Acceleration & Live Node Speed Probe Card -->
      <div class="st-card divide-y divide-[var(--hairline)]" data-mobile-update-mirror-card>
        <div class="px-4 py-3.5 space-y-2">
          <div>
            <div class="text-[14px] font-semibold text-[var(--text-primary)]">国内更新与插件源加速</div>
            <div class="text-[11px] text-[var(--text-secondary)] mt-0.5">
              内置 7 条高可用国内镜像并发竞速，免梯子流畅检查与下载更新
            </div>
          </div>
          <SegmentedControl v-model="settings.updateMirrorMode" :options="mirrorModeOptions" />
        </div>

        <div class="px-4 py-3.5 space-y-2">
          <div class="flex items-center justify-between gap-2">
            <span class="text-[13px] font-semibold text-[var(--text-primary)]">自定义镜像前缀（可选）</span>
            <button
              v-if="settings.customUpdateMirror"
              type="button"
              class="text-[11px] font-semibold am-accent-text bg-transparent border-0 p-0 am-tap"
              @click="settings.customUpdateMirror = ''"
            >
              清空
            </button>
          </div>
          <input
            v-model.trim="settings.customUpdateMirror"
            type="url"
            placeholder="例如 https://gh-proxy.org/ （留空自动竞速）"
            class="w-full h-9.5 px-3.5 rounded-full bg-[var(--bg-subtle)] text-[12.5px] text-[var(--text-primary)] border-0 outline-none"
            data-mobile-custom-mirror-input
          />
        </div>

        <div class="px-4 py-3.5 space-y-2.5">
          <div class="flex items-center justify-between gap-2">
            <div class="min-w-0">
              <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">一键测速全部节点</div>
              <div class="text-[11px] text-[var(--text-secondary)]">实时检测各国内加速节点与 CDN 响应延迟</div>
            </div>
            <button
              type="button"
              class="h-8.5 px-3.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12px] font-semibold border-0 inline-flex items-center gap-1.5 shrink-0 am-tap"
              :disabled="probingMirrors"
              data-mobile-probe-mirrors-btn
              @click="handleProbeMirrors"
            >
              <Icon :icon="iconRefresh" class="w-3.5 h-3.5" :class="{ 'animate-spin': probingMirrors }" />
              <span>{{ probingMirrors ? '测速中…' : '立即测速' }}</span>
            </button>
          </div>

          <div v-if="mirrorProbeResults.length" class="space-y-1.5 pt-1" data-mobile-mirror-probe-results>
            <div
              v-for="node in mirrorProbeResults"
              :key="node.id"
              class="px-3 py-2 rounded-[12px] bg-[var(--bg-subtle)]/75 flex items-center justify-between gap-2 text-[12px]"
            >
              <div class="flex items-center gap-2 min-w-0">
                <span
                  class="w-2 h-2 rounded-full shrink-0"
                  :class="node.ok ? 'bg-[#34c759]' : 'bg-[#ff3b30]'"
                />
                <span class="font-medium text-[var(--text-primary)] truncate">{{ node.label }}</span>
              </div>
              <span
                class="font-mono font-semibold tabular-nums shrink-0 text-[11.5px]"
                :class="node.ok ? 'text-[#2fb350]' : 'text-[#ff3b30]'"
              >
                {{ node.ok ? `${node.latencyMs} ms` : '超时' }}
              </span>
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- ==================== CATEGORY 6: 关于弥音与开源共建 ==================== -->
    <section v-if="showCategorySection('about')" class="space-y-2.5" data-settings-about>
      <!-- Compact MELUNE Brand & Author Card -->
      <div class="st-card divide-y divide-[var(--hairline)]" data-about-author-card>
        <div class="px-4 py-3.5 space-y-2.5">
          <div class="flex items-center gap-3">
            <PureToneMark :size="40" class="rounded-[11px] shadow-xs shrink-0" />
            <div class="min-w-0 flex-1">
              <div class="flex items-center gap-1.5 flex-wrap">
                <span class="text-[15px] font-bold text-[var(--text-primary)]">{{ t('app.fullName') }}</span>
                <span class="px-1.5 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[10px] font-semibold text-[var(--text-secondary)]">
                  GPL-3.0
                </span>
              </div>
              <p class="m-0 mt-0.5 text-[11.5px] text-[var(--text-secondary)] leading-snug">
                {{ t('app.slogan') }} · 作者 @{{ APP_AUTHOR }}
              </p>
              <p class="m-0 mt-0.5 text-[10.5px] text-[var(--text-tertiary)] leading-snug">
                GPL-3.0 永久免费 · 零广告 · 不接受任何商业合作或捐赠
              </p>
            </div>
          </div>

          <div class="grid grid-cols-3 gap-2">
            <button
              type="button"
              class="h-8 px-2 rounded-xl bg-[var(--bg-subtle)] border-0 inline-flex items-center justify-center gap-1 text-[11px] font-semibold text-[var(--text-primary)] am-tap truncate"
              @click="openExternalLink('https://melune.eu.cc')"
            >
              <Icon :icon="iconWorld" class="w-3.5 h-3.5 am-accent-text shrink-0" />
              <span class="truncate">{{ t('about.websiteLabel') }}</span>
            </button>
            <button
              type="button"
              class="h-8 px-2 rounded-xl bg-[var(--bg-subtle)] border-0 inline-flex items-center justify-center gap-1 text-[11px] font-semibold text-[var(--text-primary)] am-tap truncate"
              @click="openExternalLink(`https://github.com/${APP_AUTHOR}`)"
            >
              <Icon :icon="iconBrandGithub" class="w-3.5 h-3.5 shrink-0" />
              <span class="truncate">GitHub</span>
            </button>
            <button
              type="button"
              class="h-8 px-2 rounded-xl bg-[var(--bg-subtle)] border-0 inline-flex items-center justify-center gap-1 text-[11px] font-semibold text-[var(--text-primary)] am-tap truncate"
              @click="openExternalLink('https://github.com/HaydenXue/melune-plugins')"
            >
              <Icon :icon="iconSparkles" class="w-3.5 h-3.5 am-accent-text shrink-0" />
              <span class="truncate">{{ t('about.pluginRepoLabel') }}</span>
            </button>
          </div>

          <div class="grid grid-cols-2 gap-2" data-about-qq-groups>
            <button
              type="button"
              class="px-2.5 py-2 rounded-xl bg-[var(--bg-subtle)] border-0 flex items-center justify-between gap-1.5 text-left am-tap min-w-0"
              data-copy-qq-chat
              @click="copyQqGroup('官方交流群', APP_QQ_CHAT_GROUP)"
            >
              <div class="min-w-0">
                <div class="text-[10px] font-semibold text-[var(--text-secondary)] truncate">官方交流群</div>
                <div class="text-[11.5px] font-bold font-mono tabular-nums text-[var(--text-primary)] truncate">
                  {{ APP_QQ_CHAT_GROUP }}
                </div>
              </div>
              <Icon :icon="iconCopy" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
            </button>
            <button
              type="button"
              class="px-2.5 py-2 rounded-xl bg-[var(--bg-subtle)] border-0 flex items-center justify-between gap-1.5 text-left am-tap min-w-0"
              data-copy-qq-notice
              @click="copyQqGroup('信息通知群', APP_QQ_NOTICE_GROUP)"
            >
              <div class="min-w-0">
                <div class="text-[10px] font-semibold text-[var(--text-secondary)] truncate">信息通知群</div>
                <div class="text-[11.5px] font-bold font-mono tabular-nums text-[var(--text-primary)] truncate">
                  {{ APP_QQ_NOTICE_GROUP }}
                </div>
              </div>
              <Icon :icon="iconCopy" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
            </button>
          </div>

          <div
            class="px-3 py-2.5 rounded-xl bg-[var(--bg-subtle)] flex items-center justify-between gap-2.5"
            data-melune-contributors-wall
          >
            <div class="min-w-0 flex-1">
              <div class="text-[12px] font-bold text-[var(--text-primary)] truncate">开源共建与致谢 · Contributors</div>
              <div class="text-[10.5px] text-[var(--text-secondary)] truncate mt-0.5">欢迎 PR 或发布第三方插件源，合并即永久署名</div>
            </div>
            <div class="flex items-center gap-1.5 shrink-0">
              <button
                type="button"
                class="h-7 px-2.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[11px] font-semibold border-0 am-tap"
                @click="openExternalLink(`${APP_REPO_URL}/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22`)"
              >
                新手任务
              </button>
              <button
                type="button"
                class="h-7 px-2.5 rounded-full bg-[var(--bg-card)] text-[var(--text-primary)] text-[11px] font-semibold border-0 am-tap"
                @click="openExternalLink(`${APP_REPO_URL}/graphs/contributors`)"
              >
                贡献者榜
              </button>
            </div>
          </div>
        </div>

        <button
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2 text-left am-row-press"
          data-about-github-star-cta
          @click="openExternalLink(APP_REPO_URL)"
        >
          <span class="flex items-center gap-2 min-w-0 text-[13.5px] font-medium text-[var(--text-primary)] truncate">
            <Icon :icon="iconBrandGithub" class="w-4 h-4 text-[var(--text-secondary)] shrink-0" />
            <span class="truncate">{{ t('about.repoTitle') }}</span>
          </span>
          <span class="text-[11.5px] am-accent-text font-semibold shrink-0">★ 点亮 Star ↗</span>
        </button>

        <button
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2 text-left am-row-press"
          data-open-compliance-btn
          @click="openComplianceReview"
        >
          <span class="flex items-center gap-2 min-w-0 text-[13.5px] font-medium text-[var(--text-primary)] truncate">
            <Icon :icon="iconShieldCheck" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="truncate">{{ t('about.disclaimerShort') }}</span>
          </span>
          <span class="text-[11.5px] text-[var(--text-tertiary)] shrink-0">{{ t('common.view') }}</span>
        </button>

        <button
          type="button"
          class="w-full px-4 py-3 bg-transparent border-0 flex items-center justify-between gap-2 text-left am-row-press"
          data-copy-diagnostics-btn
          @click="handleCopyDiagnostics"
        >
          <span class="flex items-center gap-2 min-w-0 text-[13.5px] font-medium text-[var(--text-primary)] truncate">
            <Icon :icon="iconCopy" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="truncate">{{ t('about.copyDiagnostics') }}</span>
          </span>
          <span class="text-[11.5px] text-[var(--text-tertiary)] shrink-0">v{{ appVersion }}</span>
        </button>
      </div>
    </section>
      </div>
    </Transition>
  </div>
</template>

<style scoped>
.st-search-bar {
  box-shadow: 0 2px 10px rgba(15, 23, 42, 0.035);
}

.dark .st-search-bar {
  box-shadow: 0 2px 12px rgba(0, 0, 0, 0.24);
}

.st-cat-pill {
  height: 36px;
  padding: 0 13px 0 7px;
  border-radius: 999px;
  border: 0.5px solid var(--hairline);
  background: var(--bg-card);
  color: var(--text-secondary);
  font-size: 12.5px;
  font-weight: 600;
  display: inline-flex;
  align-items: center;
  gap: 6.5px;
  cursor: pointer;
  box-shadow: 0 1px 4px rgba(15, 23, 42, 0.04);
  transition: background-color 200ms ease, color 180ms ease, border-color 180ms ease, box-shadow 200ms ease, transform 200ms var(--spring-coda);
}

.st-cat-pill.is-active {
  background: var(--accent);
  color: var(--accent-fg);
  border-color: transparent;
  box-shadow: 0 6px 16px rgba(var(--accent-rgb, 52, 86, 190), 0.26);
}

.st-cat-pill-icon {
  width: 22px;
  height: 22px;
  border-radius: 999px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.st-cat-pill.is-active .st-cat-pill-icon {
  background: rgba(255, 255, 255, 0.22) !important;
  box-shadow: none;
}

.st-pane-fade-enter-active {
  transition: opacity 200ms ease, transform 240ms var(--spring-coda, cubic-bezier(0.22, 1.08, 0.36, 1));
}
.st-pane-fade-leave-active {
  transition: opacity 120ms ease, transform 130ms ease;
}
.st-pane-fade-enter-from {
  opacity: 0;
  transform: translate3d(0, 8px, 0);
}
.st-pane-fade-leave-to {
  opacity: 0;
  transform: translate3d(0, -4px, 0);
}
.st-group-head {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 0 8px;
}

.st-dir-row {
  width: 100%;
  min-height: 50px;
  padding: 10px 14px;
  background: transparent;
  border: 0;
  display: flex;
  align-items: center;
  gap: 11px;
  text-align: left;
  cursor: pointer;
}

.st-group-title {
  font-size: 12px;
  font-weight: 700;
  letter-spacing: 0.03em;
  text-transform: uppercase;
  color: var(--text-secondary);
}

.st-card {
  border-radius: 22px;
  background: var(--bg-card);
  overflow: hidden;
  border: 0.5px solid var(--hairline);
  box-shadow: 0 2px 10px rgba(15, 23, 42, 0.04);
}

.dark .st-card {
  box-shadow: 0 4px 16px rgba(0, 0, 0, 0.28);
}

.st-badge {
  width: 28px;
  height: 28px;
  border-radius: 8px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.st-tone-blue {
  background: linear-gradient(135deg, #3b82f6 0%, #2563eb 100%);
  color: #fff;
}

.st-tone-pink {
  background: linear-gradient(135deg, #ec4899 0%, #8b5cf6 100%);
  color: #fff;
}

.st-tone-amber {
  background: linear-gradient(135deg, #f59e0b 0%, #ef4444 100%);
  color: #fff;
}

.st-tone-emerald {
  background: linear-gradient(135deg, #10b981 0%, #059669 100%);
  color: #fff;
}

.st-tone-indigo {
  background: linear-gradient(135deg, #3456be 0%, #6366f1 100%);
  color: #fff;
}

.st-tone-audio-grad {
  background: linear-gradient(135deg, #fa2d48 0%, #6366f1 100%);
  box-shadow: 0 2px 6px rgba(99, 102, 241, 0.28);
}

.st-theme-tile {
  display: flex;
  flex-direction: column;
  align-items: center;
  background: transparent;
  border: 0;
  padding: 0;
  min-width: 0;
}

.st-theme-preview {
  position: relative;
  width: 100%;
  height: 54px;
  border-radius: 13px;
  overflow: hidden;
  border: 1.5px solid var(--hairline);
  display: flex;
  transition: border-color 180ms ease;
}

.st-theme-tile.is-selected .st-theme-preview {
  border-color: var(--accent);
  box-shadow: 0 0 0 2px rgba(52, 86, 190, 0.16);
}

.dark .st-theme-tile.is-selected .st-theme-preview {
  box-shadow: 0 0 0 2px rgba(107, 150, 255, 0.24);
}

.st-preview-half {
  width: 50%;
  height: 100%;
  padding: 8px 5px;
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.st-preview-full {
  width: 100%;
  height: 100%;
  padding: 8px 9px;
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.st-preview-half.is-light,
.st-preview-full.is-light {
  background: #f2f4f9;
}

.st-preview-half.is-dark,
.st-preview-full.is-dark {
  background: #14151a;
}

.st-mini-bar {
  height: 5px;
  border-radius: 999px;
}

.st-mini-card {
  height: 16px;
  border-radius: 5px;
  box-shadow: 0 1px 2px rgba(0, 0, 0, 0.06);
}

.st-mini-pill {
  width: 24px;
  height: 6px;
  border-radius: 999px;
}

.st-theme-check {
  position: absolute;
  top: 5px;
  right: 5px;
  width: 16px;
  height: 16px;
  border-radius: 999px;
  background: var(--accent);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.25);
}

.st-swatch-card {
  height: 44px;
  padding: 0 12px;
  border-radius: 14px;
  background: var(--bg-subtle);
  border: 1.5px solid transparent;
  display: flex;
  align-items: center;
  gap: 9px;
  min-width: 0;
  transition: border-color 180ms ease, background-color 180ms ease;
}

.st-swatch-card.is-selected {
  background: rgba(52, 86, 190, 0.10);
  border-color: rgba(52, 86, 190, 0.40);
}

.dark .st-swatch-card.is-selected {
  background: rgba(107, 150, 255, 0.15);
  border-color: rgba(107, 150, 255, 0.45);
}

.st-swatch-orb {
  width: 20px;
  height: 20px;
  border-radius: 999px;
  box-shadow: inset 0 1px 1px rgba(255, 255, 255, 0.45), 0 1px 4px rgba(0, 0, 0, 0.18);
}

.st-swatch-orb.is-dynamic {
  background: linear-gradient(135deg, #fa2d48 0%, #f59e0b 38%, #10b981 72%, #3b82f6 100%);
}

.st-swatch-orb.is-moonlit {
  background: linear-gradient(135deg, #4b7bff 0%, #2a49b8 100%);
}

.st-inset-box {
  border-radius: 16px;
  background: var(--bg-subtle);
  overflow: hidden;
}

.st-cache-fill {
  background: linear-gradient(90deg, var(--accent) 0%, #6366f1 100%);
}
</style>
