<script setup lang="ts">
import { computed, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconDevices from '@iconify/icons-tabler/devices';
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
import iconSearch from '@iconify/icons-tabler/search';
import iconDisc from '@iconify/icons-tabler/disc';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconChartBar from '@iconify/icons-tabler/chart-bar';
import iconWifi from '@iconify/icons-tabler/wifi';
import iconCheck from '@iconify/icons-tabler/check';
import iconServer from '@iconify/icons-tabler/server';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { executeFullWebDavSync, executeLanStatsSync } from '@/services/sync/meluneSyncRunner';
import { WEBDAV_PRESETS, type WebDavPresetId } from '@/services/sync/webdavSyncService';
import type { ConnectNasTrackMeta } from '@/platform/tauriBridges';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';

type SheetTab = 'relay' | 'nas' | 'cloud';
type NasFilter = 'all' | 'lossless' | 'dsd';

const connect = useConnectStore();
const accounts = useAccountsStore();
const player = usePlayerStore();
const ui = useUiStore();

const activeTab = ref<SheetTab>('relay');
const scanning = ref(false);
const qrScanning = ref(false);
const lanStatsSyncing = ref(false);
const manualOpen = ref(false);
const manualIp = ref('');
const manualPort = ref(43828);
const manualPin = ref('');
const pairingManual = ref(false);

// PC Lossless NAS browser state
const nasQuery = ref('');
const nasFilter = ref<NasFilter>('all');
let nasSearchTimer: ReturnType<typeof setTimeout> | null = null;

// WebDAV cloud disclosure state
const davConfigOpen = ref(false);
const davTesting = ref(false);

const remotePb = computed(() => connect.remoteStatus?.playback || null);
const pcVolumePct = computed(() => Math.round((remotePb.value?.volume ?? 0.85) * 100));

const tabList: ReadonlyArray<{ id: SheetTab; label: string }> = [
  { id: 'relay', label: '接力遥控' },
  { id: 'nas', label: '电脑曲库' },
  { id: 'cloud', label: '跨网同步' },
];
const activeTabIndex = computed(() => Math.max(0, tabList.findIndex((t) => t.id === activeTab.value)));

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
  return 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]';
}

function hydrateVisibleNasCovers(list: ConnectNasTrackMeta[]) {
  const batch = list.filter((t) => t.hasCover && !connect.nasCoverMap[t.id]).slice(0, 18);
  for (const item of batch) {
    void connect.fetchRemoteNasCover(item.id);
  }
}

watch(
  () => ui.connectSheetOpen,
  async (open) => {
    if (open) {
      await connect.hydrateConfig();
      if (!connect.webdavConfig.endpointUrl && !connect.webdavConfig.username) {
        davConfigOpen.value = false;
      }
      void echoSystem.startLanDiscovery().catch(() => {});
      void refreshScan();
      if (connect.activeRemoteHost) {
        connect.startRemoteStatusPolling();
        if (activeTab.value === 'nas') {
          void refreshNasLibrary();
        }
      }
    } else {
      connect.stopRemoteStatusPolling();
    }
  },
  { immediate: true },
);

watch(activeTab, (tab) => {
  echoSystem.haptic('selection');
  if (tab === 'nas' && connect.activeRemoteHost) {
    if (connect.nasTracks.length === 0) {
      void refreshNasLibrary();
    } else {
      hydrateVisibleNasCovers(filteredNasTracks.value);
    }
  }
});

watch(nasQuery, () => {
  if (!connect.activeRemoteHost || activeTab.value !== 'nas') return;
  if (nasSearchTimer) clearTimeout(nasSearchTimer);
  nasSearchTimer = setTimeout(() => {
    void refreshNasLibrary();
  }, 260);
});

onUnmounted(() => {
  connect.stopRemoteStatusPolling();
  if (nasSearchTimer) clearTimeout(nasSearchTimer);
});

async function refreshScan() {
  scanning.value = true;
  try {
    await connect.scanLanHostsOnce(accounts.activeAccount?.userid);
    if (connect.activeRemoteHost) {
      await connect.pollActiveRemoteStatus();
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

async function handlePushToPc() {
  if (!connect.activeRemoteHost) return;
  if (!player.queue.length) {
    ui.showToast('当前手机暂无播放队列');
    return;
  }
  echoSystem.haptic('medium');
  // Freeze exact millisecond at tap time & pause mobile immediately so zero lyrics are skipped!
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
    ui.showToast('推送失败，请确认手机与电脑处于同一 Wi-Fi');
  }
}

async function handlePullToPhone() {
  echoSystem.haptic('medium');
  const res = await connect.pullHandoffFromRemoteHost();
  if (!res.ok || !res.queue.length) {
    ui.showToast('电脑当前暂无可拉回的队列');
    return;
  }
  await player.applyHandoffState(res);
  ui.showToast('已精准拉回手机继续播放');
  ui.connectSheetOpen = false;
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
  ui.connectSheetOpen = false;
}

function onPcVolumeInput(e: Event) {
  const val = Number((e.target as HTMLInputElement)?.value || 80);
  void connect.sendRemoteControl('volume', Math.max(0, Math.min(1, val / 100)));
}

async function handleSheetScanQr() {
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
  if (connect.activeRemoteHost) {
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
    ui.showToast(res.message);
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
  <Transition name="lg-modal" appear>
    <div
      v-if="ui.connectSheetOpen"
      class="lg-scrim fixed inset-0 z-[108] flex items-end justify-center"
      data-mobile-connect-sheet
      @click.self="ui.connectSheetOpen = false"
    >
      <div class="lg-sheet-slide w-full max-w-[560px]">
        <div
          class="lg-sheet-panel w-full rounded-t-[28px] overflow-hidden flex flex-col"
          style="max-height: 86vh;"
        >
          <!-- Drag Handle -->
          <div class="pt-2.5 pb-1 flex justify-center shrink-0">
            <div class="w-10 h-1 rounded-full bg-[var(--text-tertiary)] opacity-45" />
          </div>

          <!-- Header -->
          <div class="px-5 pt-1.5 pb-3 flex items-center justify-between gap-2 shrink-0">
            <div class="flex items-center gap-2.5 min-w-0">
              <div class="w-9 h-9 rounded-[12px] bg-[var(--accent)] text-[var(--accent-fg)] flex items-center justify-center shrink-0 shadow-xs">
                <Icon :icon="iconDevices" class="w-5 h-5" />
              </div>
              <div class="min-w-0">
                <div class="text-[16px] font-bold text-[var(--text-primary)] leading-tight truncate">
                  弥音接力
                </div>
                <div class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 truncate">
                  {{
                    connect.activeRemoteHost
                      ? `已连 ${connect.activeRemoteHost.deviceName}`
                      : '同 Wi-Fi 零后端直连 · 家庭无损 NAS'
                  }}
                </div>
              </div>
            </div>

            <div class="flex items-center gap-1.5 shrink-0">
              <button
                type="button"
                class="w-8 h-8 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-primary)] flex items-center justify-center am-tap"
                aria-label="刷新设备与曲库"
                @click="activeTab === 'nas' ? refreshNasLibrary() : refreshScan()"
              >
                <Icon
                  :icon="iconRefresh"
                  class="w-4 h-4"
                  :class="{ 'animate-spin': scanning || connect.nasLoading }"
                />
              </button>
              <button
                type="button"
                class="w-8 h-8 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-primary)] flex items-center justify-center am-tap"
                aria-label="关闭"
                @click="ui.connectSheetOpen = false"
              >
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
          </div>

          <!-- iOS 26 3-Tab Segmented Switcher -->
          <div class="px-5 pb-3 border-b border-[var(--hairline)] shrink-0">
            <div class="pt-seg-group grid-cols-3" data-mobile-connect-tabs>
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
                :class="activeTab === tab.id ? 'text-[var(--text-primary)]' : 'text-[var(--text-secondary)]'"
                :data-connect-tab="tab.id"
                @click="activeTab = tab.id"
              >
                <span>{{ tab.label }}</span>
                <span
                  v-if="tab.id === 'nas' && connect.nasTotal > 0"
                  class="ml-1 text-[10px] opacity-75 tabular-nums"
                >
                  {{ connect.nasTotal }}
                </span>
              </button>
            </div>
          </div>

          <!-- Tab Content Body -->
          <div
            class="flex-1 min-h-0 overflow-y-auto am-scroll px-5 py-4 space-y-4"
            style="padding-bottom: calc(24px + var(--safe-bottom, 0px));"
          >
            <!-- ================= TAB 1: RELAY & WIRELESS REMOTE ================= -->
            <template v-if="activeTab === 'relay'">
              <!-- Connected Host Stage -->
              <div
                v-if="connect.activeRemoteHost"
                class="rounded-[22px] p-4 space-y-3.5 border"
                style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
                data-mobile-connect-active-host
              >
                <div class="flex items-center justify-between gap-2">
                  <div class="flex items-center gap-2.5 min-w-0">
                    <div class="w-10 h-10 rounded-[13px] pt-tone-success flex items-center justify-center shrink-0">
                      <Icon :icon="iconDeviceDesktop" class="w-5 h-5" />
                    </div>
                    <div class="min-w-0">
                      <div class="flex items-center gap-1.5">
                        <span class="w-2 h-2 rounded-full bg-[#34c759] shrink-0" />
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
                  <span class="px-2.5 py-0.5 rounded-full text-[11px] font-bold pt-tone-success shrink-0">
                    已互联
                  </span>
                </div>

                <!-- Live PC Now Playing Preview -->
                <div
                  v-if="remotePb?.title"
                  class="rounded-[15px] p-2.5 flex items-center gap-2.5"
                  style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
                >
                  <img
                    v-if="remotePb.coverUrl"
                    :src="remotePb.coverUrl"
                    alt=""
                    referrerpolicy="no-referrer"
                    class="w-11 h-11 rounded-[10px] object-cover shrink-0 bg-[var(--bg-subtle)]"
                  />
                  <div
                    v-else
                    class="w-11 h-11 rounded-[10px] bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center shrink-0"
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
                    class="text-[10.5px] font-bold px-2 py-0.5 rounded-full shrink-0"
                    style="background: var(--ml-hero-pill-bg); color: var(--ml-hero-pill-fg);"
                  >
                    {{ remotePb.isPlaying ? '播放中' : '已暂停' }}
                  </span>
                </div>

                <!-- 1-Tap Millisecond Handoff Pair -->
                <div class="grid grid-cols-2 gap-2.5">
                  <button
                    type="button"
                    class="h-10.5 rounded-[13px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap shadow-xs"
                    data-mobile-connect-push
                    @click="handlePushToPc"
                  >
                    <Icon :icon="iconArrowUpRight" class="w-4 h-4 shrink-0" />
                    <span>推给电脑播</span>
                  </button>
                  <button
                    type="button"
                    class="h-10.5 rounded-[13px] text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap"
                    style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-title); border: 1px solid var(--ml-hero-tile-border);"
                    data-mobile-connect-pull
                    @click="handlePullToPhone"
                  >
                    <Icon :icon="iconArrowDownLeft" class="w-4 h-4 shrink-0" />
                    <span>拉回手机听</span>
                  </button>
                </div>

                <!-- Wireless Remote Deck -->
                <div
                  class="rounded-[16px] p-3 space-y-3"
                  style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
                >
                  <div class="flex items-center justify-around">
                    <button
                      type="button"
                      class="w-10 h-10 rounded-full border-0 bg-[var(--bg-card)] text-[var(--text-primary)] flex items-center justify-center am-tap"
                      aria-label="上一曲"
                      @click="echoSystem.haptic('light'); connect.sendRemoteControl('previous')"
                    >
                      <Icon :icon="iconPlayerTrackPrevFilled" class="w-4.5 h-4.5" />
                    </button>
                    <button
                      type="button"
                      class="w-12 h-12 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] flex items-center justify-center am-tap shadow-sm"
                      aria-label="播放暂停"
                      @click="echoSystem.haptic('medium'); connect.sendRemoteControl('toggle')"
                    >
                      <Icon
                        :icon="remotePb?.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
                        class="w-5.5 h-5.5"
                      />
                    </button>
                    <button
                      type="button"
                      class="w-10 h-10 rounded-full border-0 bg-[var(--bg-card)] text-[var(--text-primary)] flex items-center justify-center am-tap"
                      aria-label="下一曲"
                      @click="echoSystem.haptic('light'); connect.sendRemoteControl('next')"
                    >
                      <Icon :icon="iconPlayerTrackNextFilled" class="w-4.5 h-4.5" />
                    </button>
                    <button
                      type="button"
                      class="w-10 h-10 rounded-full border-0 bg-[var(--bg-card)] flex items-center justify-center am-tap"
                      :class="remotePb?.isFavorite ? 'text-[#ff2d55]' : 'text-[var(--text-secondary)]'"
                      aria-label="收藏"
                      @click="echoSystem.haptic('light'); connect.sendRemoteControl('favorite')"
                    >
                      <Icon :icon="remotePb?.isFavorite ? iconHeartFilled : iconHeart" class="w-4.5 h-4.5" />
                    </button>
                  </div>

                  <div class="flex items-center gap-2.5 px-1">
                    <Icon :icon="iconVolume" class="w-4 h-4 shrink-0" style="color: var(--ml-hero-sub);" />
                    <input
                      type="range"
                      min="0"
                      max="100"
                      :value="pcVolumePct"
                      class="flex-1 min-w-0 accent-[var(--accent)]"
                      aria-label="电脑音量"
                      @input="onPcVolumeInput"
                    />
                    <span
                      class="w-9 text-right text-[11.5px] font-semibold tabular-nums shrink-0"
                      style="color: var(--ml-hero-sub);"
                    >
                      {{ pcVolumePct }}%
                    </span>
                  </div>
                </div>

                <!-- Compact Quick Utilities (NAS shortcut + Stats Sync + Re-scan QR) -->
                <div class="grid grid-cols-3 gap-2">
                  <button
                    type="button"
                    class="h-9 rounded-[11px] text-[12px] font-semibold flex items-center justify-center gap-1 am-tap"
                    style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-title); border: 1px solid var(--ml-hero-tile-border);"
                    @click="activeTab = 'nas'"
                  >
                    <Icon :icon="iconServer" class="w-3.5 h-3.5 shrink-0" />
                    <span class="truncate">听电脑曲库</span>
                  </button>
                  <button
                    type="button"
                    class="h-9 rounded-[11px] text-[12px] font-semibold flex items-center justify-center gap-1 am-tap"
                    style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-title); border: 1px solid var(--ml-hero-tile-border);"
                    :disabled="lanStatsSyncing"
                    @click="handleSyncLanStats"
                  >
                    <Icon :icon="iconChartBar" class="w-3.5 h-3.5 shrink-0" />
                    <span class="truncate">{{ lanStatsSyncing ? '同步中' : '同步档案' }}</span>
                  </button>
                  <button
                    type="button"
                    class="h-9 rounded-[11px] text-[12px] font-semibold flex items-center justify-center gap-1 am-tap"
                    style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-title); border: 1px solid var(--ml-hero-tile-border);"
                    :disabled="qrScanning"
                    data-mobile-connect-scan-qr-btn
                    @click="handleSheetScanQr"
                  >
                    <Icon :icon="iconQrcode" class="w-3.5 h-3.5 shrink-0" />
                    <span class="truncate">扫码换机</span>
                  </button>
                </div>
              </div>

              <!-- Not Connected Radar Stage (Zero Form Clutter!) -->
              <div
                v-else
                class="rounded-[22px] p-5 space-y-4 border text-center"
                style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
                data-mobile-connect-empty-radar
              >
                <div class="mx-auto w-14 h-14 rounded-[18px] bg-[var(--accent)] text-[var(--accent-fg)] flex items-center justify-center shadow-md">
                  <Icon :icon="iconWifi" class="w-7 h-7" />
                </div>
                <div class="space-y-1">
                  <div class="text-[16.5px] font-bold" style="color: var(--ml-hero-title);">
                    扫一扫即刻连接电脑
                  </div>
                  <p class="m-0 text-[12.5px] leading-relaxed" style="color: var(--ml-hero-sub);">
                    在弥音 PC 端打开「弥音接力」，扫码即可秒连；支持毫秒续播接力与家庭无损 NAS 曲库直连。
                  </p>
                </div>

                <button
                  type="button"
                  class="w-full h-11 rounded-[14px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[14px] font-bold flex items-center justify-center gap-2 am-tap shadow-sm"
                  :disabled="qrScanning"
                  data-mobile-connect-scan-qr-btn
                  @click="handleSheetScanQr"
                >
                  <Icon :icon="iconQrcode" class="w-5 h-5" />
                  <span>{{ qrScanning ? '正在启动相机…' : '扫一扫连接电脑' }}</span>
                </button>
              </div>

              <!-- Discovered LAN Peers (shown cleanly if detected) -->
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
                  class="w-full px-3 py-2.5 rounded-[12px] border-0 bg-[var(--bg-subtle)] flex items-center justify-between gap-2.5 text-left am-tap"
                  @click="handleConnectPeer(peer)"
                >
                  <div class="flex items-center gap-2.5 min-w-0">
                    <Icon :icon="iconDeviceDesktop" class="w-4.5 h-4.5 am-accent-text shrink-0" />
                    <div class="min-w-0">
                      <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">
                        {{ peer.deviceName }}
                      </div>
                      <div class="text-[11px] font-mono text-[var(--text-secondary)]">
                        {{ peer.hostIp }}:{{ peer.port }}
                      </div>
                    </div>
                  </div>
                  <span class="px-2.5 py-1 rounded-full text-[11px] font-bold bg-[var(--accent)] text-[var(--accent-fg)] shrink-0">
                    连接
                  </span>
                </button>
              </div>

              <!-- Collapsible Manual Pairing Disclosure (Hidden by default!) -->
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
                      class="h-10 px-5 rounded-[11px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-bold am-tap shrink-0"
                      :disabled="pairingManual"
                      @click="handleManualPair"
                    >
                      {{ pairingManual ? '连接中…' : '配对' }}
                    </button>
                  </div>
                </div>
              </div>
            </template>

            <!-- ================= TAB 2: PC LOSSLESS MUSIC NAS ================= -->
            <template v-else-if="activeTab === 'nas'">
              <div
                v-if="!connect.activeRemoteHost"
                class="rounded-[20px] p-6 bg-[var(--bg-card)] border border-[var(--hairline)] text-center space-y-3"
                data-mobile-nas-unconnected
              >
                <div class="mx-auto w-12 h-12 rounded-[15px] bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center">
                  <Icon :icon="iconServer" class="w-6 h-6" />
                </div>
                <div class="text-[15px] font-bold text-[var(--text-primary)]">连接电脑即可变身无损音乐 NAS</div>
                <p class="m-0 text-[12.5px] text-[var(--text-secondary)] leading-relaxed">
                  免下载、零占用手机存储，直接局域网无损直连播放电脑本地 FLAC / Hi-Res / DSD 大碟。
                </p>
                <button
                  type="button"
                  class="h-10 px-5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-bold inline-flex items-center gap-1.5 am-tap"
                  @click="activeTab = 'relay'"
                >
                  <Icon :icon="iconQrcode" class="w-4 h-4" />
                  <span>前往扫码连接电脑</span>
                </button>
              </div>

              <template v-else>
                <!-- NAS Summary Banner -->
                <div
                  class="rounded-[18px] p-3.5 bg-[var(--bg-card)] border border-[var(--hairline)] space-y-3"
                  data-mobile-nas-browser
                >
                  <div class="flex items-center justify-between gap-2">
                    <div class="min-w-0">
                      <div class="text-[13.5px] font-bold text-[var(--text-primary)] truncate">
                        {{ connect.activeRemoteHost.deviceName }} · 本地无损曲库
                      </div>
                      <div class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 tabular-nums">
                        共 {{ connect.nasTotal }} 首
                        <span v-if="connect.nasLosslessCount > 0"> · {{ connect.nasLosslessCount }} 首无损/DSD</span>
                        <span v-if="nasTotalSizeLabel"> · {{ nasTotalSizeLabel }}</span>
                      </div>
                    </div>
                    <span class="px-2.5 py-0.5 rounded-full text-[10.5px] font-bold pt-tone-success shrink-0">
                      零缓存直推
                    </span>
                  </div>

                  <!-- Search + Format Chips -->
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

                  <div class="flex items-center gap-1.5">
                    <button
                      v-for="chip in [
                        { id: 'all', label: '全部曲目' },
                        { id: 'lossless', label: '无损 FLAC / Hi-Res' },
                        { id: 'dsd', label: 'DSD 母带' },
                      ]"
                      :key="chip.id"
                      type="button"
                      class="h-7 px-3 rounded-full text-[11.5px] font-semibold border-0 am-tap"
                      :class="
                        nasFilter === chip.id
                          ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
                          : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                      "
                      @click="nasFilter = chip.id as NasFilter"
                    >
                      {{ chip.label }}
                    </button>
                  </div>
                </div>

                <!-- Loading / Error / Empty / Track List -->
                <div
                  v-if="connect.nasLoading && !filteredNasTracks.length"
                  class="py-10 text-center text-[13px] text-[var(--text-secondary)]"
                >
                  正在读取电脑本地无损曲库…
                </div>

                <div
                  v-else-if="connect.nasError"
                  class="rounded-[16px] p-4 pt-tone-danger text-[12.5px] leading-relaxed"
                >
                  {{ connect.nasError }}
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
                      class="w-10.5 h-10.5 rounded-[10px] object-cover shrink-0 bg-[var(--bg-subtle)]"
                    />
                    <div
                      v-else
                      class="w-10.5 h-10.5 rounded-[10px] bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center shrink-0"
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
            </template>

            <!-- ================= TAB 3: CROSS-NETWORK WEBDAV SYNC ================= -->
            <template v-else>
              <div
                class="rounded-[20px] p-4 bg-[var(--bg-card)] border border-[var(--hairline)] space-y-3.5"
                data-mobile-connect-cloud
              >
                <div class="flex items-center justify-between gap-2.5">
                  <div class="flex items-center gap-2.5 min-w-0">
                    <div class="w-10 h-10 rounded-[13px] pt-tone-info flex items-center justify-center shrink-0">
                      <Icon :icon="iconCloud" class="w-5 h-5" />
                    </div>
                    <div class="min-w-0">
                      <div class="text-[14.5px] font-bold text-[var(--text-primary)] truncate">
                        跨网络 WebDAV 双向同步
                      </div>
                      <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                        {{
                          connect.webdavConfig.enabled
                            ? `${activePresetMeta.label} · ${connect.webdavConfig.lastSyncSummary || '已就绪'}`
                            : '出门在外用自有网盘静默同步档案与偏好'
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
                    class="h-10 rounded-[12px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap"
                    :disabled="connect.webdavSyncing"
                    @click="handleSyncWebDavNow"
                  >
                    <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': connect.webdavSyncing }" />
                    <span>{{ connect.webdavSyncing ? '同步合并中…' : '立即双向同步' }}</span>
                  </button>
                  <button
                    type="button"
                    class="h-10 rounded-[12px] border border-[var(--hairline)] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold flex items-center justify-center gap-1.5 am-tap"
                    :disabled="davTesting"
                    @click="handleTestWebDav"
                  >
                    <Icon :icon="iconCheck" class="w-4 h-4" />
                    <span>{{ davTesting ? '测试中…' : '测试连通性' }}</span>
                  </button>
                </div>
              </div>

              <!-- Collapsible WebDAV Server Form (Clean progressive disclosure!) -->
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
                      class="h-7.5 px-3 rounded-full text-[11.5px] font-semibold border-0 am-tap"
                      :class="
                        connect.webdavConfig.preset === p.id
                          ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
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
            </template>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>
