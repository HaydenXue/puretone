<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconDeviceDesktop from '@iconify/icons-tabler/device-desktop';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconArrowUpRight from '@iconify/icons-tabler/arrow-up-right';
import iconArrowDownLeft from '@iconify/icons-tabler/arrow-down-left';
import iconCloud from '@iconify/icons-tabler/cloud';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { WEBDAV_PRESETS, type MeluneSyncEnvelope, type WebDavPresetId } from '@/services/sync/webdavSyncService';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { useStatsStore } from '@/stores/stats';
import { useSettingsStore } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';

const router = useRouter();
const connect = useConnectStore();
const accounts = useAccountsStore();
const player = usePlayerStore();
const stats = useStatsStore();
const settings = useSettingsStore();
const ui = useUiStore();

const manualIp = ref('');
const manualPin = ref('');
const pairing = ref(false);
const scanning = ref(false);
let discoveryTimer: ReturnType<typeof setInterval> | null = null;

const remotePb = computed(() => connect.remoteStatus?.playback || null);

onMounted(async () => {
  await connect.hydrateConfig();
  await echoSystem.startLanDiscovery().catch(() => {});
  await refreshLanScan();
  if (connect.activeRemoteHost) {
    connect.startRemoteStatusPolling();
  }
  discoveryTimer = setInterval(() => {
    void connect.scanLanHostsOnce(accounts.activeAccount?.userid);
  }, 3000);
});

onUnmounted(() => {
  if (discoveryTimer) clearInterval(discoveryTimer);
  connect.stopRemoteStatusPolling();
  void echoSystem.stopLanDiscovery().catch(() => {});
});

async function refreshLanScan() {
  scanning.value = true;
  try {
    await connect.scanLanHostsOnce(accounts.activeAccount?.userid);
  } finally {
    scanning.value = false;
  }
}

async function handleManualPair() {
  if (pairing.value) return;
  pairing.value = true;
  try {
    const res = await connect.pairWithHostByPin({
      hostIp: manualIp.value,
      port: 43828,
      pin: manualPin.value,
      clientDeviceName: '弥音手机版',
    });
    if (res.ok) {
      ui.showToast(`已连接「${res.host?.deviceName}」`);
      manualPin.value = '';
      connect.startRemoteStatusPolling();
    } else {
      ui.showToast(res.error || '连接失败');
    }
  } finally {
    pairing.value = false;
  }
}

async function handleHandoffToPc() {
  if (!connect.activeRemoteHost) return;
  if (!player.queue.length) {
    ui.showToast('当前手机播放队列为空');
    return;
  }
  const ok = await connect.pushHandoffToRemoteHost({
    queue: player.queue,
    currentIndex: Math.max(0, player.currentIndex),
    positionMs: player.getInterpolatedTimeMs(),
    isPlaying: true,
    playMode: player.playMode,
  });
  if (ok) {
    if (player.isPlaying) void player.togglePlay(false);
    ui.showToast(`已无缝接力至「${connect.activeRemoteHost.deviceName}」`);
    connect.startRemoteStatusPolling();
  } else {
    ui.showToast('接力发送失败，请检查同 Wi-Fi 连接');
  }
}

async function handlePullBackToPhone() {
  const res = await connect.pullHandoffFromRemoteHost();
  if (!res.ok || !res.queue.length) {
    ui.showToast('电脑当前暂无可拉回的播放队列');
    return;
  }
  await player.playQueue(res.queue, res.currentIndex, res.playMode);
  if (res.positionMs > 1500) {
    setTimeout(() => void player.seek(res.positionMs), 450);
  }
  ui.showToast('已无缝拉回手机继续播放');
}

function selectWebDavPreset(id: WebDavPresetId) {
  const meta = WEBDAV_PRESETS.find((p) => p.id === id);
  void connect.updateWebDavConfig({
    preset: id,
    endpointUrl: meta?.placeholderUrl || connect.webdavConfig.endpointUrl,
  });
}

async function syncWebDavNow() {
  const deviceId = await connect.ensureLocalDeviceId();
  const dailySeconds: Record<string, number> = {};
  for (const [day, bucket] of Object.entries(stats.daily || {})) {
    dailySeconds[day] = Math.round(bucket?.seconds || 0);
  }
  const envelope: MeluneSyncEnvelope = {
    schemaVersion: 1,
    updatedAt: Date.now(),
    deviceShards: {
      [deviceId]: {
        deviceId,
        platform: 'android',
        totalListeningSec: Math.round(stats.totalSeconds || 0),
        dailySeconds,
        songPlayCounts: {},
        updatedAt: Date.now(),
      },
    },
    preferences: {
      updatedAt: Date.now(),
      eqPreset: settings.eqPreset,
      eqBands: [...settings.eqBands],
      transitionMode: settings.transitionMode,
      transitionDurationMs: settings.transitionDurationMs,
      quality: settings.quality,
      liquidGlassPreset: settings.liquidGlassPreset,
      volumeLeveling: settings.volumeLeveling,
    },
  };
  const res = await connect.runWebDavSync(envelope);
  ui.showToast(res.message);
}
</script>

<template>
  <div class="h-full flex flex-col bg-[var(--bg-canvas)] text-[var(--text-primary)]" data-mobile-connect-view>
    <header class="sticky-bar sticky-glass px-4 h-12 flex items-center justify-between">
      <button
        type="button"
        class="w-9 h-9 rounded-full border-0 bg-transparent flex items-center justify-center text-[var(--text-primary)]"
        @click="router.back()"
      >
        <Icon :icon="iconChevronLeft" class="w-5.5 h-5.5" />
      </button>
      <span class="text-[16px] font-bold">弥音接力 · PC 联动</span>
      <button
        type="button"
        class="w-9 h-9 rounded-full border-0 bg-transparent flex items-center justify-center text-[var(--text-secondary)]"
        @click="refreshLanScan"
      >
        <Icon :icon="iconRefresh" class="w-4.5 h-4.5" :class="{ 'animate-spin': scanning }" />
      </button>
    </header>

    <div class="flex-1 am-scroll px-5 pt-4 pb-36 space-y-5">
      <!-- Active Remote PC Deck -->
      <section
        v-if="connect.activeRemoteHost"
        class="rounded-[22px] p-5 space-y-4 border"
        style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
      >
        <div class="flex items-center justify-between gap-2">
          <div class="flex items-center gap-2.5 min-w-0">
            <Icon :icon="iconDeviceDesktop" class="w-5 h-5 am-accent-text shrink-0" />
            <div class="min-w-0">
              <div class="text-[15px] font-bold truncate" style="color: var(--ml-hero-title);">
                {{ connect.activeRemoteHost.deviceName }}
              </div>
              <div class="text-[11.5px]" style="color: var(--ml-hero-sub);">
                {{ connect.activeRemoteHost.autoMatched ? '同账号已自动免密就绪' : '已安全配对' }} · {{ connect.activeRemoteHost.hostIp }}
              </div>
            </div>
          </div>
          <span class="px-2 py-0.5 rounded-full bg-[#34c759]/18 text-[#249c43] dark:text-[#4ade80] text-[10.5px] font-bold shrink-0">
            已连接
          </span>
        </div>

        <!-- 1-Tap Handoff Action Pair -->
        <div class="grid grid-cols-2 gap-2.5">
          <button
            type="button"
            class="h-10 rounded-[12px] border-0 text-[13px] font-semibold flex items-center justify-center gap-1.5"
            style="background: var(--ml-hero-btn-primary-bg); color: var(--ml-hero-btn-primary-fg);"
            @click="handleHandoffToPc"
          >
            <Icon :icon="iconArrowUpRight" class="w-4 h-4" />
            <span>接力到电脑播</span>
          </button>
          <button
            type="button"
            class="h-10 rounded-[12px] text-[13px] font-semibold flex items-center justify-center gap-1.5"
            style="background: var(--ml-hero-btn-sec-bg); color: var(--ml-hero-btn-sec-fg); border: 1px solid var(--ml-hero-btn-sec-border);"
            @click="handlePullBackToPhone"
          >
            <Icon :icon="iconArrowDownLeft" class="w-4 h-4" />
            <span>拉回手机继续</span>
          </button>
        </div>

        <!-- Wireless Remote Control -->
        <div
          v-if="remotePb"
          class="p-3.5 rounded-[16px] space-y-3"
          style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
        >
          <div class="flex items-center gap-3">
            <img
              v-if="remotePb.coverUrl"
              :src="remotePb.coverUrl"
              alt=""
              referrerpolicy="no-referrer"
              class="w-12 h-12 rounded-[10px] object-cover shrink-0"
            />
            <div class="min-w-0 flex-1">
              <div class="text-[14px] font-bold truncate" style="color: var(--ml-hero-title);">
                {{ remotePb.title || '电脑等待播放' }}
              </div>
              <div class="text-[12px] truncate" style="color: var(--ml-hero-sub);">
                {{ remotePb.artist || '弥音 PC' }}
              </div>
              <div v-if="remotePb.lyricLine" class="text-[11px] am-accent-text truncate mt-0.5">
                {{ remotePb.lyricLine }}
              </div>
            </div>
          </div>

          <div class="flex items-center justify-center gap-5 pt-1">
            <button
              type="button"
              class="w-10 h-10 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-primary)] flex items-center justify-center"
              @click="connect.sendRemoteControl('previous')"
            >
              <Icon :icon="iconPlayerTrackPrevFilled" class="w-4.5 h-4.5" />
            </button>
            <button
              type="button"
              class="w-12 h-12 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] flex items-center justify-center shadow"
              @click="connect.sendRemoteControl('toggle')"
            >
              <Icon :icon="remotePb.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-5.5 h-5.5" />
            </button>
            <button
              type="button"
              class="w-10 h-10 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-primary)] flex items-center justify-center"
              @click="connect.sendRemoteControl('next')"
            >
              <Icon :icon="iconPlayerTrackNextFilled" class="w-4.5 h-4.5" />
            </button>
            <button
              type="button"
              class="w-10 h-10 rounded-full border-0 bg-[var(--bg-subtle)] flex items-center justify-center"
              @click="connect.sendRemoteControl('favorite')"
            >
              <Icon
                :icon="remotePb.isFavorite ? iconHeartFilled : iconHeart"
                class="w-4.5 h-4.5"
                :class="remotePb.isFavorite ? 'text-[#ff2d55]' : 'text-[var(--text-secondary)]'"
              />
            </button>
          </div>
        </div>
      </section>

      <!-- Auto-Discovered LAN PCs -->
      <section class="rounded-[18px] p-4 bg-[var(--bg-card)] border border-[var(--hairline)] space-y-3">
        <div class="text-[13px] font-bold">局域网自动发现的弥音电脑</div>
        <div v-if="connect.discoveredHosts.length" class="space-y-2">
          <button
            v-for="peer in connect.discoveredHosts"
            :key="peer.deviceId"
            type="button"
            class="w-full px-3 py-2.5 rounded-[12px] border border-[var(--hairline)] bg-[var(--bg-subtle)]/45 flex items-center justify-between gap-2 text-left"
            @click="manualIp = peer.hostIp; connect.trySilentAutoConnectPeer(peer, accounts.activeAccount?.userid).then((h) => h && (connect.activeRemoteHost = h))"
          >
            <div class="flex items-center gap-2.5 min-w-0">
              <Icon :icon="iconDeviceDesktop" class="w-4.5 h-4.5 am-accent-text shrink-0" />
              <div class="min-w-0">
                <div class="text-[13.5px] font-semibold truncate">{{ peer.deviceName }}</div>
                <div class="text-[11px] text-[var(--text-secondary)]">{{ peer.hostIp }}:{{ peer.port }}</div>
              </div>
            </div>
            <span class="text-[11.5px] font-semibold am-accent-text shrink-0">连接</span>
          </button>
        </div>
        <p v-else class="m-0 text-[12px] text-[var(--text-secondary)] leading-relaxed">
          在同一 Wi-Fi 下打开电脑端弥音 PC 后将自动出现。如跨网段，也可下方输入电脑 IP 与 6 位配对码一次性连接。
        </p>

        <div class="grid grid-cols-5 gap-2 pt-1">
          <input
            v-model="manualIp"
            type="text"
            placeholder="电脑 IP (如 192.168.1.8)"
            class="col-span-3 h-10 px-3 rounded-[10px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
          />
          <input
            v-model="manualPin"
            type="text"
            maxlength="6"
            placeholder="6位码"
            class="col-span-2 h-10 px-3 rounded-[10px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-center font-mono text-[var(--text-primary)] outline-none"
          />
        </div>
        <button
          type="button"
          class="w-full h-10 rounded-[11px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-semibold"
          :disabled="pairing"
          @click="handleManualPair"
        >
          {{ pairing ? '配对中...' : '配对并连接电脑' }}
        </button>
      </section>

      <!-- Cross-Network WebDAV Sync -->
      <section class="rounded-[18px] p-4 bg-[var(--bg-card)] border border-[var(--hairline)] space-y-3">
        <div class="flex items-center gap-2">
          <Icon :icon="iconCloud" class="w-4.5 h-4.5 am-accent-text" />
          <span class="text-[13.5px] font-bold">跨网 WebDAV 双向同步</span>
        </div>
        <div class="grid grid-cols-4 gap-1.5">
          <button
            v-for="p in WEBDAV_PRESETS"
            :key="p.id"
            type="button"
            class="h-8 rounded-[9px] border text-[11px] font-semibold"
            :class="
              connect.webdavConfig.preset === p.id
                ? 'border-[var(--accent)] bg-[var(--accent)]/14 am-accent-text'
                : 'border-[var(--hairline)] bg-[var(--bg-subtle)]/50 text-[var(--text-primary)]'
            "
            @click="selectWebDavPreset(p.id)"
          >
            {{ p.label }}
          </button>
        </div>
        <input
          v-model="connect.webdavConfig.endpointUrl"
          type="text"
          placeholder="https://dav.jianguoyun.com/dav/MELUNE/"
          class="w-full h-9.5 px-3 rounded-[10px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[12.5px] text-[var(--text-primary)] outline-none"
        />
        <div class="grid grid-cols-2 gap-2">
          <input
            v-model="connect.webdavConfig.username"
            type="text"
            placeholder="账号"
            class="h-9.5 px-3 rounded-[10px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[12.5px] text-[var(--text-primary)] outline-none"
          />
          <input
            v-model="connect.webdavConfig.password"
            type="password"
            placeholder="应用密码"
            class="h-9.5 px-3 rounded-[10px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[12.5px] text-[var(--text-primary)] outline-none"
          />
        </div>
        <button
          type="button"
          class="w-full h-9.5 rounded-[11px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-semibold"
          :disabled="connect.webdavSyncing"
          @click="syncWebDavNow"
        >
          {{ connect.webdavSyncing ? '同步中...' : '立即双向同步听歌档案与设置' }}
        </button>
      </section>
    </div>
  </div>
</template>
