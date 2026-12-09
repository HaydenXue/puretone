<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconDeviceDesktop from '@iconify/icons-tabler/device-desktop';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconQrcode from '@iconify/icons-tabler/qrcode';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconArrowUpRight from '@iconify/icons-tabler/arrow-up-right';
import iconArrowDownLeft from '@iconify/icons-tabler/arrow-down-left';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconVolume from '@iconify/icons-tabler/volume';
import iconVolumeOff from '@iconify/icons-tabler/volume-off';
import iconSearch from '@iconify/icons-tabler/search';
import iconDisc from '@iconify/icons-tabler/disc';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconChartBar from '@iconify/icons-tabler/chart-bar';
import iconWifi from '@iconify/icons-tabler/wifi';
import iconWifiOff from '@iconify/icons-tabler/wifi-off';
import iconCheck from '@iconify/icons-tabler/check';
import iconServer from '@iconify/icons-tabler/server';
import iconPlugOff from '@iconify/icons-tabler/plug-off';
import iconAlertTriangle from '@iconify/icons-tabler/alert-triangle';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { executeFullWebDavSync, executeLanStatsSync } from '@/services/sync/meluneSyncRunner';
import { WEBDAV_PRESETS, type WebDavPresetId } from '@/services/sync/webdavSyncService';
import type { ConnectNasTrackMeta } from '@/platform/tauriBridges';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';

type PanelTab = 'relay' | 'nas' | 'cloud';
type NasFilter = 'all' | 'lossless' | 'dsd';

const props = withDefaults(
  defineProps<{
    active?: boolean;
  }>(),
  { active: true },
);

const emit = defineEmits<{
  (e: 'close'): void;
}>();

const connect = useConnectStore();
const accounts = useAccountsStore();
const player = usePlayerStore();
const ui = useUiStore();

const activeTab = ref<PanelTab>('relay');
const tabDirection = ref<'forward' | 'backward'>('forward');
const scanning = ref(false);
const qrScanning = ref(false);
const lanStatsSyncing = ref(false);
const manualOpen = ref(false);
const manualIp = ref('');
const manualPort = ref(43828);
const manualPin = ref('');
const pairingManual = ref(false);
const disconnecting = ref(false);

// PC Lossless NAS browser state
const nasQuery = ref('');
const nasFilter = ref<NasFilter>('all');
let nasSearchTimer: ReturnType<typeof setTimeout> | null = null;

// WebDAV cloud disclosure state
const davConfigOpen = ref(false);
const davTesting = ref(false);

// 120Hz Silky Optimistic Volume Slider state (zero poll snap-back!)
const volumeTrackRef = ref<HTMLElement | null>(null);
const localVolumePct = ref(85);
const isDraggingVolume = ref(false);
let volumeSyncHoldUntil = 0;
let volumeSendTimer: ReturnType<typeof setTimeout> | null = null;
let lastVolumeSentAt = 0;
let pendingVolumePct: number | null = null;

const remotePb = computed(() => connect.remoteStatus?.playback || null);
const isLiveConnected = computed(
  () => Boolean(connect.activeRemoteHost) && connect.connectionState === 'connected',
);
const isConnectingState = computed(
  () =>
    Boolean(connect.activeRemoteHost) &&
    (connect.connectionState === 'connecting' || connect.connectionState === 'reconnecting'),
);
const isBrokenConnection = computed(
  () =>
    Boolean(connect.activeRemoteHost) &&
    (connect.connectionState === 'auth_expired' ||
      connect.connectionState === 'pc_disabled' ||
      connect.connectionState === 'offline'),
);

watch(
  () => remotePb.value?.volume,
  (vol) => {
    if (typeof vol !== 'number' || !Number.isFinite(vol)) return;
    if (isDraggingVolume.value || Date.now() < volumeSyncHoldUntil) return;
    localVolumePct.value = Math.max(0, Math.min(100, Math.round(vol * 100)));
  },
  { immediate: true },
);

const tabList: ReadonlyArray<{ id: PanelTab; label: string }> = [
  { id: 'relay', label: '接力遥控' },
  { id: 'nas', label: '电脑曲库' },
  { id: 'cloud', label: '跨网同步' },
];
const activeTabIndex = computed(() => Math.max(0, tabList.findIndex((t) => t.id === activeTab.value)));
const tabTransitionName = computed(() =>
  tabDirection.value === 'forward' ? 'pt-tab-forward' : 'pt-tab-backward',
);

function switchTab(next: PanelTab) {
  if (activeTab.value === next) return;
  const curIdx = tabList.findIndex((t) => t.id === activeTab.value);
  const nextIdx = tabList.findIndex((t) => t.id === next);
  tabDirection.value = nextIdx >= curIdx ? 'forward' : 'backward';
  activeTab.value = next;
}

const activePresetMeta = computed(
  () => WEBDAV_PRESETS.find((p) => p.id === connect.webdavConfig.preset) || WEBDAV_PRESETS[0],
);

const filteredNasTracks = computed<ConnectNasTrackMeta[]>(() => {
  const list = connect.nasTracks;
  if (nasFilter.value === 'all') return list;
  if (nasFilter.value === 'dsd') {
    return list.filter((t) => /^(DSF|DFF|DSD)$/i.test(t.format));
  }
  return list.filter((t) => /^(FLAC|WAV|ALAC|AIFF|DSF|DFF|DSD)$/i.test(t.format));
});

const nasTotalSizeLabel = computed(() => {
  const bytes = connect.nasTotalSizeBytes || 0;
  if (bytes <= 0) return '';
  if (bytes >= 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  return `${(bytes / (1024 * 1024)).toFixed(0)} MB`;
});

const brokenBadgeLabel = computed(() => {
  if (connect.connectionState === 'auth_expired') return '令牌已失效';
  if (connect.connectionState === 'pc_disabled') return '电脑未开启接力';
  return '已断开离线';
});

const brokenHeadline = computed(() => {
  if (connect.connectionState === 'auth_expired') return '配对授权已失效，需要重新扫码配对';
  if (connect.connectionState === 'pc_disabled') return '电脑端当前已关闭「弥音接力」插件';
  return '电脑已退出或不在同一 Wi-Fi 网络';
});

function formatDuration(sec: number): string {
  const s = Math.max(0, Math.floor(sec || 0));
  const m = Math.floor(s / 60);
  const r = s % 60;
  return `${m}:${String(r).padStart(2, '0')}`;
}

function formatBadgeClass(fmt: string): string {
  const up = String(fmt || '').toUpperCase();
  if (up === 'DSF' || up === 'DFF' || up === 'DSD') return 'pt-tone-warning';
  if (up === 'FLAC' || up === 'WAV' || up === 'ALAC' || up === 'AIFF') return 'pt-tone-success';
  return 'pt-tone-info';
}

function hydrateVisibleNasCovers(list: ConnectNasTrackMeta[]) {
  const batch = list.filter((t) => t.hasCover && !connect.nasCoverMap[t.id]).slice(0, 18);
  for (const item of batch) {
    void connect.fetchRemoteNasCover(item.id);
  }
}

async function activatePanel() {
  await connect.hydrateConfig();
  void echoSystem.startLanDiscovery().catch(() => {});
  void refreshScan();
  if (connect.activeRemoteHost) {
    connect.startRemoteStatusPolling();
    if (activeTab.value === 'nas') {
      void refreshNasLibrary();
    }
  }
}

onMounted(() => {
  if (props.active) {
    void activatePanel();
  }
});

watch(
  () => props.active,
  (isActive) => {
    if (isActive) {
      void activatePanel();
    } else {
      connect.stopRemoteStatusPolling();
    }
  },
);

watch(activeTab, (tab) => {
  echoSystem.haptic('selection');
  if (tab === 'nas' && isLiveConnected.value) {
    if (connect.nasTracks.length === 0) {
      void refreshNasLibrary();
    } else {
      hydrateVisibleNasCovers(filteredNasTracks.value);
    }
  }
});

watch(nasQuery, () => {
  if (!isLiveConnected.value || activeTab.value !== 'nas') return;
  if (nasSearchTimer) clearTimeout(nasSearchTimer);
  nasSearchTimer = setTimeout(() => {
    void refreshNasLibrary();
  }, 260);
});

onUnmounted(() => {
  connect.stopRemoteStatusPolling();
  if (nasSearchTimer) clearTimeout(nasSearchTimer);
  if (volumeSendTimer) clearTimeout(volumeSendTimer);
});

async function refreshScan() {
  scanning.value = true;
  try {
    await connect.scanLanHostsOnce(accounts.activeAccount?.userid);
    if (connect.activeRemoteHost) {
      await connect.verifyOrReconnectActiveHost(accounts.activeAccount?.userid, { silentFailureThreshold: 1 });
    }
  } finally {
    scanning.value = false;
  }
}

async function refreshNasLibrary() {
  const list = await connect.fetchRemoteNasLibrary(nasQuery.value);
  if (list.length > 0) {
    hydrateVisibleNasCovers(list);
  }
}

async function refreshCurrentTab() {
  if (activeTab.value === 'nas') {
    await refreshNasLibrary();
  } else {
    await refreshScan();
  }
}

defineExpose({
  refresh: refreshCurrentTab,
  isBusy: computed(() => scanning.value || connect.nasLoading),
});

function scheduleThrottledVolumeSend(pct: number, immediate = false) {
  const clamped = Math.max(0, Math.min(100, Math.round(pct)));
  pendingVolumePct = clamped;
  const now = Date.now();
  const elapsed = now - lastVolumeSentAt;

  const flush = () => {
    if (volumeSendTimer) {
      clearTimeout(volumeSendTimer);
      volumeSendTimer = null;
    }
    if (pendingVolumePct === null) return;
    const target = pendingVolumePct;
    pendingVolumePct = null;
    lastVolumeSentAt = Date.now();
    void connect.sendRemoteControl('volume', target / 100, { skipImmediatePoll: true });
  };

  if (immediate || elapsed >= 80) {
    flush();
  } else if (!volumeSendTimer) {
    volumeSendTimer = setTimeout(flush, 80 - elapsed);
  }
}

function computeVolumeFromClientX(clientX: number): number {
  const el = volumeTrackRef.value;
  if (!el) return localVolumePct.value;
  const rect = el.getBoundingClientRect();
  if (rect.width <= 0) return localVolumePct.value;
  const ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
  return Math.round(ratio * 100);
}

function onVolumePointerDown(e: PointerEvent) {
  const target = e.currentTarget as HTMLElement | null;
  target?.setPointerCapture?.(e.pointerId);
  isDraggingVolume.value = true;
  volumeSyncHoldUntil = Date.now() + 900;
  const nextPct = computeVolumeFromClientX(e.clientX);
  localVolumePct.value = nextPct;
  echoSystem.haptic('light');
  scheduleThrottledVolumeSend(nextPct, false);
}

function onVolumePointerMove(e: PointerEvent) {
  if (!isDraggingVolume.value) return;
  volumeSyncHoldUntil = Date.now() + 900;
  const nextPct = computeVolumeFromClientX(e.clientX);
  if (nextPct !== localVolumePct.value) {
    if (nextPct === 0 || nextPct === 100) echoSystem.haptic('light');
    localVolumePct.value = nextPct;
    scheduleThrottledVolumeSend(nextPct, false);
  }
}

function onVolumePointerEnd(e: PointerEvent) {
  if (!isDraggingVolume.value) return;
  const target = e.currentTarget as HTMLElement | null;
  target?.releasePointerCapture?.(e.pointerId);
  isDraggingVolume.value = false;
  volumeSyncHoldUntil = Date.now() + 900;
  scheduleThrottledVolumeSend(localVolumePct.value, true);
}

async function handlePushToPc() {
  if (!connect.activeRemoteHost) return;
  if (!player.queue.length) {
    ui.showToast('当前手机暂无播放队列');
    return;
  }
  echoSystem.haptic('medium');
  const capturedMs = Math.max(0, Math.round(player.getInterpolatedTimeMs()));
  const wasPlaying = player.isPlaying;
  if (wasPlaying) {
    await player.togglePlay(false);
  }
  const ok = await connect.pushHandoffToRemoteHost({
    queue: player.queue,
    currentIndex: Math.max(0, player.currentIndex),
    positionMs: capturedMs,
    isPlaying: true,
    playMode: player.playMode,
  });
  if (ok) {
    ui.showToast(`已精准接力至「${connect.activeRemoteHost.deviceName}」`);
    connect.startRemoteStatusPolling();
  } else {
    if (wasPlaying) void player.togglePlay(true);
    ui.showToast(connect.lastActionError || '推送失败，请确认电脑已启动且处于同一 Wi-Fi', 3200);
  }
}

async function handlePullToPhone() {
  echoSystem.haptic('medium');
  const res = await connect.pullHandoffFromRemoteHost();
  if (!res.ok || !res.queue.length) {
    ui.showToast(res.error || '电脑当前暂无可拉回的队列', 3000);
    return;
  }
  await player.applyHandoffState(res);
  ui.showToast('已精准拉回手机继续播放');
  emit('close');
}

async function handlePlayNasTrack(index: number) {
  const list = filteredNasTracks.value;
  if (!list.length || index < 0 || index >= list.length) return;
  echoSystem.haptic('medium');
  const songs = list
    .map((t) => connect.buildNasPlayableSong(t))
    .filter((s): s is NonNullable<typeof s> => Boolean(s));
  if (!songs.length) {
    ui.showToast('请先连接电脑设备');
    return;
  }
  const picked = list[index];
  if (picked && picked.hasCover && !connect.nasCoverMap[picked.id]) {
    const coverUrl = await connect.fetchRemoteNasCover(picked.id);
    if (coverUrl && songs[index]) {
      songs[index].coverUrl = coverUrl;
    }
  }
  await player.playQueue(songs, index, 'sequence', { skipCrossfade: true });
  ui.showToast(`正在直连无损串流：${picked.title}`);
  emit('close');
}

async function handleRetryReconnect() {
  echoSystem.haptic('light');
  scanning.value = true;
  try {
    const ok = await connect.verifyOrReconnectActiveHost(accounts.activeAccount?.userid, {
      silentFailureThreshold: 1,
    });
    if (ok) {
      echoSystem.haptic('success');
      ui.showToast(`已重新连上「${connect.activeRemoteHost?.deviceName}」`);
      connect.startRemoteStatusPolling();
      if (activeTab.value === 'nas') void refreshNasLibrary();
    } else {
      ui.showToast(connect.connectionNotice || '暂未连上电脑，可尝试重新扫码配对', 3000);
    }
  } finally {
    scanning.value = false;
  }
}

async function handleDisconnect(forget = false) {
  if (disconnecting.value) return;
  echoSystem.haptic('light');
  disconnecting.value = true;
  try {
    const name = connect.activeRemoteHost?.deviceName || '电脑';
    await connect.disconnectActiveHost(forget);
    ui.showToast(forget ? `已断开并移除「${name}」配对记录` : `已断开与「${name}」的连接`);
  } finally {
    disconnecting.value = false;
  }
}

async function handleScanQr() {
  if (qrScanning.value) return;
  echoSystem.haptic('medium');
  qrScanning.value = true;
  try {
    const qr = await echoSystem.scanQrCode();
    if (qr.cancelled) {
      if (qr.error) ui.showToast(qr.error, 3000);
      return;
    }
    const res = await connect.pairByQrContent(qr.content, '弥音手机版');
    if (res.ok && res.host) {
      echoSystem.haptic('success');
      ui.showToast(`已扫码连接「${res.host.deviceName}」`);
      connect.startRemoteStatusPolling();
      void refreshNasLibrary();
    } else {
      ui.showToast(res.error || '扫码配对失败，请确认处于同一 Wi-Fi', 3200);
    }
  } finally {
    qrScanning.value = false;
  }
}

async function handleManualPair() {
  if (pairingManual.value) return;
  pairingManual.value = true;
  try {
    const res = await connect.pairWithHostByPin({
      hostIp: manualIp.value,
      port: manualPort.value,
      pin: manualPin.value,
      clientDeviceName: '弥音手机版',
    });
    if (res.ok && res.host) {
      echoSystem.haptic('success');
      ui.showToast(`已连接「${res.host.deviceName}」`);
      manualPin.value = '';
      manualOpen.value = false;
      connect.startRemoteStatusPolling();
      void refreshNasLibrary();
    } else {
      ui.showToast(res.error || '配对失败，请检查 IP 与 6 位配对码', 3200);
    }
  } finally {
    pairingManual.value = false;
  }
}

async function handleConnectPeer(peer: { hostIp: string; port: number; deviceName: string }) {
  echoSystem.haptic('light');
  await connect.scanLanHostsOnce(accounts.activeAccount?.userid);
  if (isLiveConnected.value && connect.activeRemoteHost) {
    ui.showToast(`已连接「${connect.activeRemoteHost.deviceName}」`);
    connect.startRemoteStatusPolling();
    void refreshNasLibrary();
  } else {
    manualIp.value = peer.hostIp;
    manualPort.value = peer.port;
    manualOpen.value = true;
    ui.showToast(`已填入 ${peer.deviceName}，请输入 6 位配对码或直接扫码`);
  }
}

async function handleSyncLanStats() {
  if (lanStatsSyncing.value) return;
  lanStatsSyncing.value = true;
  try {
    const res = await executeLanStatsSync();
    ui.showToast(res.message, 3200);
  } finally {
    lanStatsSyncing.value = false;
  }
}

function selectWebDavPreset(id: WebDavPresetId) {
  const meta = WEBDAV_PRESETS.find((p) => p.id === id);
  void connect.updateWebDavConfig({
    preset: id,
    endpointUrl: meta?.placeholderUrl || connect.webdavConfig.endpointUrl,
  });
}

async function handleTestWebDav() {
  if (davTesting.value) return;
  davTesting.value = true;
  try {
    await connect.updateWebDavConfig({ ...connect.webdavConfig });
    const res = await connect.testWebDav();
    ui.showToast(res.message);
  } finally {
    davTesting.value = false;
  }
}

async function handleSyncWebDavNow() {
  await connect.updateWebDavConfig({ ...connect.webdavConfig });
  const res = await executeFullWebDavSync();
  ui.showToast(res.message);
}
</script>

<template>
  <div class="space-y-3.5" data-mobile-connect-panel>
    <!-- Sticky Non-Clipping iOS 26 3-Tab Segmented Switcher -->
    <div
      class="sticky -top-3.5 z-20 -mx-4 px-4 pt-2 pb-2.5 flex items-center gap-2 backdrop-blur-xl"
      style="background: var(--lg-sheet-bg);"
    >
      <div class="pt-seg-group grid-cols-3 flex-1" data-mobile-connect-tabs>
        <div
          class="pt-seg-thumb"
          :style="{
            width: 'calc((100% - 6px) / 3)',
            left: `calc(3px + ((100% - 6px) / 3) * ${activeTabIndex})`,
          }"
        />
        <button
          v-for="tab in tabList"
          :key="tab.id"
          type="button"
          class="pt-seg-btn"
          :class="activeTab === tab.id ? 'text-[var(--text-primary)] font-bold' : 'text-[var(--text-secondary)]'"
          :data-connect-tab="tab.id"
          @click="switchTab(tab.id)"
        >
          <span>{{ tab.label }}</span>
          <span
            v-if="tab.id === 'nas' && connect.nasTotal > 0"
            class="ml-1 px-1.5 py-0.2 rounded-full text-[10px] font-bold tabular-nums pt-tone-success"
          >
            {{ connect.nasTotal }}
          </span>
        </button>
      </div>

      <button
        type="button"
        class="w-9 h-9 rounded-[12px] border-0 bg-[var(--bg-subtle)] text-[var(--text-primary)] flex items-center justify-center shrink-0 am-tap"
        aria-label="刷新设备与曲库"
        @click="refreshCurrentTab"
      >
        <Icon
          :icon="iconRefresh"
          class="w-4 h-4"
          :class="{ 'animate-spin': scanning || connect.nasLoading }"
        />
      </button>
    </div>

    <!-- Apple Directional Spring Tab Content Transition -->
    <Transition :name="tabTransitionName" mode="out-in">
      <!-- ================= TAB 1: RELAY & WIRELESS REMOTE ================= -->
      <div v-if="activeTab === 'relay'" key="relay" class="space-y-3.5">
        <!-- STATE A: VERIFIED LIVE CONNECTED -->
        <div
          v-if="isLiveConnected && connect.activeRemoteHost"
          class="rounded-[22px] p-4 space-y-3.5 border shadow-sm"
          style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
          data-mobile-connect-active-host
        >
          <div class="flex items-center justify-between gap-2">
            <div class="flex items-center gap-2.5 min-w-0">
              <div
                class="w-10.5 h-10.5 rounded-[13px] text-white flex items-center justify-center shrink-0 shadow-sm"
                style="background: linear-gradient(135deg, #22c55e 0%, #10b981 55%, #06b6d4 100%);"
              >
                <Icon :icon="iconDeviceDesktop" class="w-5.5 h-5.5" />
              </div>
              <div class="min-w-0">
                <div class="flex items-center gap-1.5">
                  <span class="w-2 h-2 rounded-full bg-[#34c759] shrink-0 shadow-[0_0_8px_#34c759]" />
                  <span class="text-[14.5px] font-bold truncate" style="color: var(--ml-hero-title);">
                    {{ connect.activeRemoteHost.deviceName }}
                  </span>
                </div>
                <div class="text-[11px] font-mono truncate mt-0.5" style="color: var(--ml-hero-sub);">
                  {{ connect.activeRemoteHost.hostIp }}:{{ connect.activeRemoteHost.port }}
                  <span v-if="connect.activeRemoteHost.autoMatched"> · 同账号免密</span>
                </div>
              </div>
            </div>
            <div class="flex items-center gap-1.5 shrink-0">
              <span class="px-2.5 py-0.5 rounded-full text-[11px] font-bold pt-tone-success">
                已实时互联
              </span>
              <button
                type="button"
                class="w-7.5 h-7.5 rounded-full border-0 pt-tone-danger flex items-center justify-center am-tap"
                title="断开连接"
                aria-label="断开连接"
                :disabled="disconnecting"
                data-mobile-connect-disconnect-btn
                @click="handleDisconnect(false)"
              >
                <Icon :icon="iconPlugOff" class="w-3.5 h-3.5" />
              </button>
            </div>
          </div>

          <!-- PC Now Playing Card -->
          <div
            v-if="remotePb?.title"
            class="rounded-[16px] p-2.5 flex items-center gap-2.5"
            style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
          >
            <img
              v-if="remotePb.coverUrl"
              :src="remotePb.coverUrl"
              alt=""
              referrerpolicy="no-referrer"
              class="w-11 h-11 rounded-[10px] object-cover shrink-0 bg-[var(--bg-subtle)] shadow-xs"
            />
            <div
              v-else
              class="w-11 h-11 rounded-[10px] text-white flex items-center justify-center shrink-0"
              style="background: linear-gradient(135deg, #6366f1 0%, #3b82f6 100%);"
            >
              <Icon :icon="iconDisc" class="w-5 h-5" />
            </div>
            <div class="min-w-0 flex-1">
              <div class="text-[13.5px] font-bold truncate" style="color: var(--ml-hero-title);">
                {{ remotePb.title }}
              </div>
              <div class="text-[11.5px] truncate" style="color: var(--ml-hero-sub);">
                {{ remotePb.lyricLine || remotePb.artist || '电脑正在播放' }}
              </div>
            </div>
            <span
              class="text-[10.5px] font-bold px-2.5 py-0.5 rounded-full shrink-0"
              :class="remotePb.isPlaying ? 'pt-tone-success' : 'pt-tone-info'"
            >
              {{ remotePb.isPlaying ? '播放中' : '已暂停' }}
            </span>
          </div>

          <!-- Primary Colorful Handoff Actions -->
          <div class="grid grid-cols-2 gap-2.5">
            <button
              type="button"
              class="h-11 rounded-[14px] border-0 am-accent-bg text-[13.5px] font-bold flex items-center justify-center gap-1.5 am-tap shadow-md"
              data-mobile-connect-push
              @click="handlePushToPc"
            >
              <Icon :icon="iconArrowUpRight" class="w-4.5 h-4.5 shrink-0" />
              <span>推给电脑播</span>
            </button>
            <button
              type="button"
              class="h-11 rounded-[14px] text-[13.5px] font-bold flex items-center justify-center gap-1.5 am-tap"
              style="background: var(--tone-info-bg); color: var(--tone-info-fg); border: 1px solid var(--ml-hero-pill-border);"
              data-mobile-connect-pull
              @click="handlePullToPhone"
            >
              <Icon :icon="iconArrowDownLeft" class="w-4.5 h-4.5 shrink-0" />
              <span>拉回手机听</span>
            </button>
          </div>

          <!-- Transport Controls + 120Hz Silky Apple Music Capsule Volume Slider -->
          <div
            class="rounded-[18px] p-3.5 space-y-3.5"
            style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
          >
            <div class="flex items-center justify-around">
              <button
                type="button"
                class="w-10.5 h-10.5 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] text-[var(--text-primary)] flex items-center justify-center am-tap shadow-xs"
                aria-label="上一曲"
                @click="echoSystem.haptic('light'); connect.sendRemoteControl('previous')"
              >
                <Icon :icon="iconPlayerTrackPrevFilled" class="w-4.5 h-4.5" />
              </button>
              <button
                type="button"
                class="w-13 h-13 rounded-full border-0 am-accent-bg flex items-center justify-center am-tap shadow-lg"
                aria-label="播放暂停"
                @click="echoSystem.haptic('medium'); connect.sendRemoteControl('toggle')"
              >
                <Icon
                  :icon="remotePb?.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
                  class="w-6 h-6"
                />
              </button>
              <button
                type="button"
                class="w-10.5 h-10.5 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] text-[var(--text-primary)] flex items-center justify-center am-tap shadow-xs"
                aria-label="下一曲"
                @click="echoSystem.haptic('light'); connect.sendRemoteControl('next')"
              >
                <Icon :icon="iconPlayerTrackNextFilled" class="w-4.5 h-4.5" />
              </button>
              <button
                type="button"
                class="w-10.5 h-10.5 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] flex items-center justify-center am-tap shadow-xs"
                :class="remotePb?.isFavorite ? 'text-[#ff2d55]' : 'text-[var(--text-secondary)]'"
                aria-label="收藏"
                @click="echoSystem.haptic('light'); connect.sendRemoteControl('favorite')"
              >
                <Icon :icon="remotePb?.isFavorite ? iconHeartFilled : iconHeart" class="w-4.5 h-4.5" />
              </button>
            </div>

            <!-- 120Hz Silky Apple Capsule Volume Slider (Optimistic + Throttled + Zero Snap-back!) -->
            <div class="flex items-center gap-3 px-0.5 select-none">
              <button
                type="button"
                class="w-7 h-7 rounded-full border-0 bg-transparent text-[var(--text-secondary)] flex items-center justify-center shrink-0 am-tap"
                aria-label="静音切换"
                @click="
                  localVolumePct = localVolumePct > 0 ? 0 : 80;
                  volumeSyncHoldUntil = Date.now() + 900;
                  scheduleThrottledVolumeSend(localVolumePct, true);
                "
              >
                <Icon :icon="localVolumePct === 0 ? iconVolumeOff : iconVolume" class="w-4.5 h-4.5" />
              </button>
              <div
                ref="volumeTrackRef"
                class="relative flex-1 h-8 flex items-center cursor-pointer touch-none"
                role="slider"
                aria-label="电脑音量"
                :aria-valuenow="localVolumePct"
                aria-valuemin="0"
                aria-valuemax="100"
                data-mobile-connect-volume-slider
                @pointerdown="onVolumePointerDown"
                @pointermove="onVolumePointerMove"
                @pointerup="onVolumePointerEnd"
                @pointercancel="onVolumePointerEnd"
              >
                <div
                  class="w-full rounded-full overflow-hidden bg-[var(--bg-subtle)] transition-[height] duration-150"
                  :class="isDraggingVolume ? 'h-3' : 'h-2'"
                >
                  <div
                    class="h-full rounded-full am-accent-bg"
                    :style="{
                      width: `${localVolumePct}%`,
                      transition: isDraggingVolume ? 'none' : 'width 140ms cubic-bezier(0.25, 1, 0.5, 1)',
                    }"
                  />
                </div>
              </div>
              <span
                class="w-9 text-right text-[12px] font-bold tabular-nums shrink-0"
                style="color: var(--ml-hero-title);"
              >
                {{ localVolumePct }}%
              </span>
            </div>
          </div>

          <!-- Colorful Apple Continuity Feature Tiles -->
          <div class="grid grid-cols-3 gap-2">
            <button
              type="button"
              class="py-2.5 px-2 rounded-[14px] flex flex-col items-center justify-center gap-1.5 am-tap"
              style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-title); border: 1px solid var(--ml-hero-tile-border);"
              @click="switchTab('nas')"
            >
              <span
                class="w-7.5 h-7.5 rounded-[10px] text-white flex items-center justify-center shadow-xs"
                style="background: linear-gradient(135deg, #10b981 0%, #059669 100%);"
              >
                <Icon :icon="iconServer" class="w-4 h-4" />
              </span>
              <span class="text-[11.5px] font-bold truncate">听电脑曲库</span>
            </button>
            <button
              type="button"
              class="py-2.5 px-2 rounded-[14px] flex flex-col items-center justify-center gap-1.5 am-tap"
              style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-title); border: 1px solid var(--ml-hero-tile-border);"
              :disabled="lanStatsSyncing"
              @click="handleSyncLanStats"
            >
              <span
                class="w-7.5 h-7.5 rounded-[10px] text-white flex items-center justify-center shadow-xs"
                style="background: linear-gradient(135deg, #6366f1 0%, #8b5cf6 100%);"
              >
                <Icon :icon="iconChartBar" class="w-4 h-4" :class="{ 'animate-pulse': lanStatsSyncing }" />
              </span>
              <span class="text-[11.5px] font-bold truncate">{{ lanStatsSyncing ? '双向同步中' : '同步档案' }}</span>
            </button>
            <button
              type="button"
              class="py-2.5 px-2 rounded-[14px] flex flex-col items-center justify-center gap-1.5 am-tap"
              style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-title); border: 1px solid var(--ml-hero-tile-border);"
              :disabled="qrScanning"
              data-mobile-connect-scan-qr-btn
              @click="handleScanQr"
            >
              <span
                class="w-7.5 h-7.5 rounded-[10px] text-white flex items-center justify-center shadow-xs"
                style="background: linear-gradient(135deg, #f59e0b 0%, #f97316 100%);"
              >
                <Icon :icon="iconQrcode" class="w-4 h-4" />
              </span>
              <span class="text-[11.5px] font-bold truncate">扫码换机</span>
            </button>
          </div>
        </div>

        <!-- STATE B: CONNECTING / RECONNECTING -->
        <div
          v-else-if="isConnectingState && connect.activeRemoteHost"
          class="rounded-[22px] p-5 space-y-3.5 border text-center"
          style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
          data-mobile-connect-connecting
        >
          <div
            class="mx-auto w-13 h-13 rounded-[16px] text-white flex items-center justify-center shadow-md"
            style="background: linear-gradient(135deg, #3b82f6 0%, #38bdf8 100%);"
          >
            <Icon :icon="iconRefresh" class="w-6.5 h-6.5 animate-spin" />
          </div>
          <div class="space-y-1">
            <div class="text-[15.5px] font-bold" style="color: var(--ml-hero-title);">
              正在连接 {{ connect.activeRemoteHost.deviceName }}…
            </div>
            <p class="m-0 text-[12px] font-mono" style="color: var(--ml-hero-sub);">
              {{ connect.activeRemoteHost.hostIp }}:{{ connect.activeRemoteHost.port }}
            </p>
          </div>
          <div class="flex items-center justify-center gap-2">
            <button
              type="button"
              class="h-9 px-4 rounded-full border-0 am-accent-bg text-[12.5px] font-bold am-tap"
              data-mobile-connect-scan-qr-btn
              @click="handleScanQr"
            >
              改用扫码连接
            </button>
            <button
              type="button"
              class="h-9 px-4 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] text-[var(--text-secondary)] text-[12.5px] font-semibold am-tap"
              @click="handleDisconnect(false)"
            >
              取消连接
            </button>
          </div>
        </div>

        <!-- STATE C: DISCONNECTED / AUTH EXPIRED / PC PLUGIN DISABLED (NEVER fake green!) -->
        <div
          v-else-if="isBrokenConnection && connect.activeRemoteHost"
          class="rounded-[22px] p-4 space-y-3.5 border"
          style="background: var(--bg-card); border-color: var(--hairline);"
          data-mobile-connect-disconnected-card
        >
          <div class="flex items-start justify-between gap-2.5">
            <div class="flex items-center gap-2.5 min-w-0">
              <div
                class="w-10.5 h-10.5 rounded-[13px] text-white flex items-center justify-center shrink-0 shadow-sm"
                :style="
                  connect.connectionState === 'auth_expired'
                    ? 'background: linear-gradient(135deg, #f59e0b 0%, #ea580c 100%);'
                    : 'background: linear-gradient(135deg, #ef4444 0%, #f97316 100%);'
                "
              >
                <Icon :icon="connect.connectionState === 'auth_expired' ? iconAlertTriangle : iconWifiOff" class="w-5.5 h-5.5" />
              </div>
              <div class="min-w-0">
                <div class="text-[14.5px] font-bold text-[var(--text-primary)] truncate">
                  {{ connect.activeRemoteHost.deviceName }}
                </div>
                <div class="text-[11px] font-mono text-[var(--text-secondary)] truncate mt-0.5">
                  {{ connect.activeRemoteHost.hostIp }}:{{ connect.activeRemoteHost.port }}
                </div>
              </div>
            </div>
            <span
              class="px-2.5 py-0.5 rounded-full text-[11px] font-bold shrink-0"
              :class="connect.connectionState === 'auth_expired' ? 'pt-tone-warning' : 'pt-tone-danger'"
            >
              {{ brokenBadgeLabel }}
            </span>
          </div>

          <div
            class="rounded-[13px] px-3.5 py-2.5 text-[12.5px] leading-relaxed"
            :class="connect.connectionState === 'auth_expired' ? 'pt-tone-warning' : 'pt-tone-danger'"
          >
            {{ connect.connectionNotice || brokenHeadline }}
          </div>

          <div class="grid grid-cols-2 gap-2.5">
            <button
              type="button"
              class="h-10.5 rounded-[13px] border-0 am-accent-bg text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap shadow-sm"
              :disabled="qrScanning"
              data-mobile-connect-scan-qr-btn
              @click="handleScanQr"
            >
              <Icon :icon="iconQrcode" class="w-4 h-4 shrink-0" />
              <span>重新扫码配对</span>
            </button>
            <button
              type="button"
              class="h-10.5 rounded-[13px] border border-[var(--hairline)] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap"
              :disabled="scanning"
              @click="handleRetryReconnect"
            >
              <Icon :icon="iconRefresh" class="w-4 h-4 shrink-0" :class="{ 'animate-spin': scanning }" />
              <span>重试连接</span>
            </button>
          </div>

          <button
            type="button"
            class="w-full h-8.5 rounded-[11px] border-0 bg-transparent text-[12px] font-semibold text-[var(--tone-danger-fg)] am-tap"
            @click="handleDisconnect(true)"
          >
            断开并移除此电脑记录
          </button>
        </div>

        <!-- STATE D: NEVER CONNECTED RADAR STAGE -->
        <div
          v-else
          class="rounded-[22px] p-5 space-y-4 border text-center shadow-sm"
          style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
          data-mobile-connect-empty-radar
        >
          <div
            class="mx-auto w-14 h-14 rounded-[18px] text-white flex items-center justify-center shadow-lg"
            style="background: linear-gradient(135deg, #4f7cff 0%, #6d5dfc 55%, #38bdf8 100%);"
          >
            <Icon :icon="iconWifi" class="w-7 h-7" />
          </div>
          <div class="space-y-1">
            <div class="text-[16.5px] font-bold" style="color: var(--ml-hero-title);">
              扫一扫即刻连接电脑
            </div>
            <p class="m-0 text-[12.5px] leading-relaxed" style="color: var(--ml-hero-sub);">
              在弥音 PC 端打开「弥音接力」，扫码一次永久记住；支持毫秒续播接力、双端听歌档案累加同步与无损 NAS 曲库直连。
            </p>
          </div>

          <button
            type="button"
            class="w-full h-11.5 rounded-[15px] border-0 am-accent-bg text-[14px] font-bold flex items-center justify-center gap-2 am-tap shadow-md"
            :disabled="qrScanning"
            data-mobile-connect-scan-qr-btn
            @click="handleScanQr"
          >
            <Icon :icon="iconQrcode" class="w-5 h-5" />
            <span>{{ qrScanning ? '正在启动相机…' : '扫一扫连接电脑' }}</span>
          </button>
        </div>

        <!-- Discovered LAN Peers -->
        <div
          v-if="connect.discoveredHosts.length > 0"
          class="rounded-[18px] p-3.5 bg-[var(--bg-card)] border border-[var(--hairline)] space-y-2"
        >
          <div class="text-[12px] font-bold text-[var(--text-secondary)] px-1">
            同 Wi-Fi 发现的电脑 ({{ connect.discoveredHosts.length }})
          </div>
          <button
            v-for="peer in connect.discoveredHosts"
            :key="peer.deviceId"
            type="button"
            class="w-full px-3 py-2.5 rounded-[13px] border-0 bg-[var(--bg-subtle)] flex items-center justify-between gap-2.5 text-left am-tap"
            @click="handleConnectPeer(peer)"
          >
            <div class="flex items-center gap-2.5 min-w-0">
              <div
                class="w-8.5 h-8.5 rounded-[10px] text-white flex items-center justify-center shrink-0"
                style="background: linear-gradient(135deg, #4f7cff 0%, #38bdf8 100%);"
              >
                <Icon :icon="iconDeviceDesktop" class="w-4.5 h-4.5" />
              </div>
              <div class="min-w-0">
                <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">
                  {{ peer.deviceName }}
                </div>
                <div class="text-[11px] font-mono text-[var(--text-secondary)]">
                  {{ peer.hostIp }}:{{ peer.port }}
                </div>
              </div>
            </div>
            <span class="px-3 py-1 rounded-full text-[11.5px] font-bold am-accent-bg shrink-0 shadow-xs">
              连接
            </span>
          </button>
        </div>

        <!-- Collapsible Manual Pairing Disclosure -->
        <div class="rounded-[18px] bg-[var(--bg-card)] border border-[var(--hairline)] overflow-hidden">
          <button
            type="button"
            class="w-full px-4 py-3 border-0 bg-transparent flex items-center justify-between text-left"
            @click="manualOpen = !manualOpen"
          >
            <span class="text-[13px] font-semibold text-[var(--text-secondary)]">
              无法扫码？展开手动输入 IP 与配对码
            </span>
            <Icon
              :icon="iconChevronDown"
              class="w-4 h-4 text-[var(--text-tertiary)] transition-transform duration-200"
              :class="manualOpen ? 'rotate-180' : ''"
            />
          </button>
          <div v-if="manualOpen" class="px-4 pb-4 pt-1 space-y-2.5 border-t border-[var(--hairline)]">
            <div class="grid grid-cols-3 gap-2">
              <input
                v-model="manualIp"
                type="text"
                placeholder="电脑 IP (192.168.x.x)"
                class="col-span-2 h-10 px-3 rounded-[11px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
              />
              <input
                v-model.number="manualPort"
                type="number"
                placeholder="43828"
                class="h-10 px-2.5 rounded-[11px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none text-center font-mono"
              />
            </div>
            <div class="flex gap-2">
              <input
                v-model="manualPin"
                type="text"
                maxlength="6"
                placeholder="6 位配对码"
                class="flex-1 min-w-0 h-10 px-3 rounded-[11px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[14px] text-[var(--text-primary)] font-mono tracking-[0.2em] outline-none"
              />
              <button
                type="button"
                class="h-10 px-5 rounded-[11px] border-0 am-accent-bg text-[13px] font-bold am-tap shrink-0 shadow-xs"
                :disabled="pairingManual"
                @click="handleManualPair"
              >
                {{ pairingManual ? '连接中…' : '配对' }}
              </button>
            </div>
          </div>
        </div>
      </div>

      <!-- ================= TAB 2: PC LOSSLESS MUSIC NAS ================= -->
      <div v-else-if="activeTab === 'nas'" key="nas" class="space-y-3.5">
        <div
          v-if="!isLiveConnected"
          class="rounded-[20px] p-6 bg-[var(--bg-card)] border border-[var(--hairline)] text-center space-y-3"
          data-mobile-nas-unconnected
        >
          <div
            class="mx-auto w-13 h-13 rounded-[16px] text-white flex items-center justify-center shadow-md"
            style="background: linear-gradient(135deg, #10b981 0%, #059669 55%, #06b6d4 100%);"
          >
            <Icon :icon="iconServer" class="w-6.5 h-6.5" />
          </div>
          <div class="text-[15px] font-bold text-[var(--text-primary)]">
            {{ isBrokenConnection ? brokenHeadline : '连接电脑即可变身无损音乐 NAS' }}
          </div>
          <p class="m-0 text-[12.5px] text-[var(--text-secondary)] leading-relaxed">
            {{
              isBrokenConnection
                ? (connect.connectionNotice || '请返回「接力遥控」重试连接或重新扫码配对')
                : '免下载、零占用手机存储，直接局域网无损直连播放电脑本地 FLAC / Hi-Res / DSD 大碟。'
            }}
          </p>
          <button
            type="button"
            class="h-10 px-5 rounded-full border-0 am-accent-bg text-[13px] font-bold inline-flex items-center gap-1.5 am-tap shadow-sm"
            @click="switchTab('relay')"
          >
            <Icon :icon="iconQrcode" class="w-4 h-4" />
            <span>{{ isBrokenConnection ? '前往重新连接' : '前往扫码连接电脑' }}</span>
          </button>
        </div>

        <template v-else>
          <div
            class="rounded-[18px] p-3.5 bg-[var(--bg-card)] border border-[var(--hairline)] space-y-3"
            data-mobile-nas-browser
          >
            <div class="flex items-center justify-between gap-2">
              <div class="flex items-center gap-2.5 min-w-0">
                <div
                  class="w-9 h-9 rounded-[11px] text-white flex items-center justify-center shrink-0 shadow-xs"
                  style="background: linear-gradient(135deg, #10b981 0%, #06b6d4 100%);"
                >
                  <Icon :icon="iconServer" class="w-4.5 h-4.5" />
                </div>
                <div class="min-w-0">
                  <div class="text-[13.5px] font-bold text-[var(--text-primary)] truncate">
                    {{ connect.activeRemoteHost?.deviceName }} · 无损曲库
                  </div>
                  <div class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 tabular-nums">
                    共 {{ connect.nasTotal }} 首
                    <span v-if="connect.nasLosslessCount > 0"> · {{ connect.nasLosslessCount }} 首无损/DSD</span>
                    <span v-if="nasTotalSizeLabel"> · {{ nasTotalSizeLabel }}</span>
                  </div>
                </div>
              </div>
              <span class="px-2.5 py-0.5 rounded-full text-[10.5px] font-bold pt-tone-success shrink-0">
                零缓存直推
              </span>
            </div>

            <div class="relative">
              <Icon
                :icon="iconSearch"
                class="w-4 h-4 text-[var(--text-tertiary)] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none"
              />
              <input
                v-model="nasQuery"
                type="text"
                placeholder="搜索电脑里的歌名、歌手、专辑或 DSD/FLAC…"
                class="w-full h-9.5 pl-9 pr-3 rounded-[11px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
              />
            </div>

            <div class="flex items-center gap-1.5 flex-wrap">
              <button
                v-for="chip in [
                  { id: 'all', label: '全部曲目' },
                  { id: 'lossless', label: '无损 FLAC / Hi-Res' },
                  { id: 'dsd', label: 'DSD 母带' },
                ]"
                :key="chip.id"
                type="button"
                class="h-7.5 px-3 rounded-full text-[11.5px] font-bold border-0 am-tap"
                :class="
                  nasFilter === chip.id
                    ? 'am-accent-bg shadow-xs'
                    : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                "
                @click="nasFilter = chip.id as NasFilter"
              >
                {{ chip.label }}
              </button>
            </div>
          </div>

          <div
            v-if="connect.nasLoading && !filteredNasTracks.length"
            class="py-10 text-center text-[13px] text-[var(--text-secondary)]"
          >
            正在读取电脑本地无损曲库…
          </div>

          <div
            v-else-if="connect.nasError"
            class="rounded-[16px] p-4 pt-tone-danger text-[12.5px] leading-relaxed space-y-2.5"
          >
            <div>{{ connect.nasError }}</div>
            <button
              type="button"
              class="h-8.5 px-3.5 rounded-full border-0 am-accent-bg text-[12px] font-bold am-tap"
              @click="switchTab('relay')"
            >
              前往接力遥控重新连接
            </button>
          </div>

          <div
            v-else-if="!filteredNasTracks.length"
            class="rounded-[18px] p-6 bg-[var(--bg-card)] border border-[var(--hairline)] text-center space-y-2"
          >
            <div class="text-[14px] font-bold text-[var(--text-primary)]">电脑端暂无可串流的本地歌曲</div>
            <div class="text-[12px] text-[var(--text-secondary)] leading-relaxed">
              请在弥音 PC 端「本地音乐」添加音乐文件夹并扫描一次，手机端刷新后即可直接无损直连收听。
            </div>
          </div>

          <div v-else class="rounded-[18px] bg-[var(--bg-card)] border border-[var(--hairline)] divide-y divide-[var(--hairline)] overflow-hidden">
            <button
              v-for="(track, idx) in filteredNasTracks"
              :key="track.id"
              type="button"
              class="w-full px-3.5 py-2.5 border-0 bg-transparent flex items-center gap-3 text-left am-row-press"
              @click="handlePlayNasTrack(idx)"
            >
              <img
                v-if="connect.nasCoverMap[track.id]"
                :src="connect.nasCoverMap[track.id]"
                alt=""
                class="w-10.5 h-10.5 rounded-[10px] object-cover shrink-0 bg-[var(--bg-subtle)] shadow-xs"
              />
              <div
                v-else
                class="w-10.5 h-10.5 rounded-[10px] text-white flex items-center justify-center shrink-0"
                style="background: linear-gradient(135deg, #10b981 0%, #3b82f6 100%);"
              >
                <Icon :icon="iconDisc" class="w-5 h-5" />
              </div>
              <div class="min-w-0 flex-1">
                <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">
                  {{ track.title }}
                </div>
                <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                  {{ track.artist }}<span v-if="track.album"> · {{ track.album }}</span>
                </div>
              </div>
              <div class="flex flex-col items-end gap-1 shrink-0">
                <span
                  class="px-1.5 py-0.5 rounded-[6px] text-[10px] font-bold tracking-wide"
                  :class="formatBadgeClass(track.format)"
                >
                  {{ track.format }}
                </span>
                <span class="text-[10.5px] text-[var(--text-tertiary)] tabular-nums">
                  {{ formatDuration(track.duration) }}
                </span>
              </div>
            </button>
          </div>
        </template>
      </div>

      <!-- ================= TAB 3: CROSS-NETWORK WEBDAV SYNC ================= -->
      <div v-else key="cloud" class="space-y-3.5">
        <div
          class="rounded-[20px] p-4 bg-[var(--bg-card)] border border-[var(--hairline)] space-y-3.5"
          data-mobile-connect-cloud
        >
          <div class="flex items-center justify-between gap-2.5">
            <div class="flex items-center gap-2.5 min-w-0">
              <div
                class="w-10.5 h-10.5 rounded-[13px] text-white flex items-center justify-center shrink-0 shadow-sm"
                style="background: linear-gradient(135deg, #3b82f6 0%, #06b6d4 100%);"
              >
                <Icon :icon="iconCloud" class="w-5.5 h-5.5" />
              </div>
              <div class="min-w-0">
                <div class="text-[14.5px] font-bold text-[var(--text-primary)] truncate">
                  跨网络 WebDAV 双向同步
                </div>
                <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                  {{
                    connect.webdavConfig.enabled
                      ? `${activePresetMeta.label} · ${connect.webdavConfig.lastSyncSummary || '已就绪'}`
                      : '出门在外用自有网盘双向无重复累加听歌档案'
                  }}
                </div>
              </div>
            </div>
            <input
              type="checkbox"
              class="ios-switch"
              :checked="connect.webdavConfig.enabled"
              aria-label="启用 WebDAV 跨网同步"
              @change="connect.updateWebDavConfig({ enabled: !connect.webdavConfig.enabled })"
            />
          </div>

          <div class="grid grid-cols-2 gap-2.5">
            <button
              type="button"
              class="h-10.5 rounded-[13px] border-0 am-accent-bg text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap shadow-sm"
              :disabled="connect.webdavSyncing"
              @click="handleSyncWebDavNow"
            >
              <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': connect.webdavSyncing }" />
              <span>{{ connect.webdavSyncing ? '同步合并中…' : '立即双向同步' }}</span>
            </button>
            <button
              type="button"
              class="h-10.5 rounded-[13px] border border-[var(--hairline)] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold flex items-center justify-center gap-1.5 am-tap"
              :disabled="davTesting"
              @click="handleTestWebDav"
            >
              <Icon :icon="iconCheck" class="w-4 h-4" />
              <span>{{ davTesting ? '测试中…' : '测试连通性' }}</span>
            </button>
          </div>
        </div>

        <div class="rounded-[18px] bg-[var(--bg-card)] border border-[var(--hairline)] overflow-hidden">
          <button
            type="button"
            class="w-full px-4 py-3 border-0 bg-transparent flex items-center justify-between text-left"
            @click="davConfigOpen = !davConfigOpen"
          >
            <span class="text-[13px] font-semibold text-[var(--text-primary)]">
              配置 WebDAV 服务器账号与路径
            </span>
            <Icon
              :icon="iconChevronDown"
              class="w-4 h-4 text-[var(--text-tertiary)] transition-transform duration-200"
              :class="davConfigOpen ? 'rotate-180' : ''"
            />
          </button>
          <div v-if="davConfigOpen" class="px-4 pb-4 pt-2 space-y-3 border-t border-[var(--hairline)]">
            <div class="flex flex-wrap gap-1.5">
              <button
                v-for="p in WEBDAV_PRESETS"
                :key="p.id"
                type="button"
                class="h-7.5 px-3 rounded-full text-[11.5px] font-bold border-0 am-tap"
                :class="
                  connect.webdavConfig.preset === p.id
                    ? 'am-accent-bg shadow-xs'
                    : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                "
                @click="selectWebDavPreset(p.id)"
              >
                {{ p.label }}
              </button>
            </div>
            <div class="space-y-2">
              <input
                v-model="connect.webdavConfig.endpointUrl"
                type="url"
                :placeholder="activePresetMeta.placeholderUrl"
                class="w-full h-10 px-3 rounded-[11px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
              />
              <div class="grid grid-cols-2 gap-2">
                <input
                  v-model="connect.webdavConfig.username"
                  type="text"
                  placeholder="账号 / 邮箱"
                  class="h-10 px-3 rounded-[11px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
                />
                <input
                  v-model="connect.webdavConfig.password"
                  type="password"
                  placeholder="应用专用密码"
                  class="h-10 px-3 rounded-[11px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
                />
              </div>
              <label class="flex items-center justify-between gap-2 pt-1">
                <span class="text-[12.5px] font-medium text-[var(--text-secondary)]">启动应用时自动静默合并档案</span>
                <input
                  type="checkbox"
                  class="ios-switch"
                  :checked="connect.webdavConfig.autoSyncOnLaunch"
                  @change="connect.updateWebDavConfig({ autoSyncOnLaunch: !connect.webdavConfig.autoSyncOnLaunch })"
                />
              </label>
            </div>
          </div>
        </div>
      </div>
    </Transition>
  </div>
</template>
