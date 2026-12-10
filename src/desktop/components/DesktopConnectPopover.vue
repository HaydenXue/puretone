<script setup lang="ts">
import { computed } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconDevices from '@iconify/icons-tabler/devices';
import iconDeviceMobile from '@iconify/icons-tabler/device-mobile';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconArrowUpRight from '@iconify/icons-tabler/arrow-up-right';
import iconArrowDownLeft from '@iconify/icons-tabler/arrow-down-left';
import { formatDevicePlatformLabel, useConnectStore } from '@/services/sync/meluneConnectService';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { buildQrSvgPath } from '@/utils/qrSvg';
import { useDesktopStore } from '../desktopState';

defineProps<{
  open: boolean;
}>();

const router = useRouter();
const connect = useConnectStore();
const player = usePlayerStore();
const ui = useUiStore();
const desktop = useDesktopStore();

async function quickPushToActivePeer() {
  if (!connect.activeRemoteHost || !player.queue.length) {
    ui.showToast('当前电脑暂无可推送的播放队列');
    return;
  }
  const pos = Math.max(0, Math.round(player.getInterpolatedTimeMs()));
  if (player.isPlaying) await player.togglePlay(false);
  const ok = await connect.pushHandoffToRemoteHost({
    queue: player.queue,
    currentIndex: Math.max(0, player.currentIndex),
    positionMs: pos,
    isPlaying: true,
    playMode: player.playMode,
  });
  ui.showToast(ok ? `已推给「${connect.activeRemoteHost.deviceName}」继续播放` : connect.lastActionError || '推送失败');
}

async function quickPullFromActivePeer() {
  const res = await connect.pullHandoffFromRemoteHost();
  if (!res.ok || !res.queue.length) {
    ui.showToast(res.error || '对方暂无可拉回的播放队列');
    return;
  }
  await player.applyHandoffState(res);
  ui.showToast(`已从「${connect.activeRemoteHost?.deviceName || '远端设备'}」拉回电脑继续播放`);
}

const qr = computed(() =>
  buildQrSvgPath(connect.hostInfo.pairingUrl || `http://${connect.hostInfo.hostIp}:${connect.hostInfo.port}/`),
);

const formattedPin = computed(() => {
  const raw = String(connect.hostInfo.pin || '').trim();
  return raw.length === 6 ? `${raw.slice(0, 3)} · ${raw.slice(3)}` : raw || '--- · ---';
});

function openFullConnectView() {
  desktop.closeDockPopover();
  void router.push('/desktop/connect');
}
</script>

<template>
  <Transition name="dt-popover">
    <div
      v-if="open"
      class="dt-popover dt-popover-origin-br w-[320px] rounded-[20px] p-4 space-y-3.5 select-none"
      data-desktop-connect-popover
      @mousedown.stop
      @click.stop
    >
      <div class="flex items-center justify-between gap-2">
        <div class="flex items-center gap-2 min-w-0">
          <div
            class="w-8.5 h-8.5 rounded-[10px] bg-[var(--bg-subtle)] am-accent-text flex items-center justify-center shrink-0"
          >
            <Icon :icon="iconDevices" class="w-4.5 h-4.5" />
          </div>
          <div class="min-w-0">
            <div class="text-[13.5px] font-bold text-[var(--text-primary)] truncate">弥音接力 · MELUNE Connect</div>
            <div class="text-[11px] text-[var(--text-secondary)] truncate">
              {{ connect.hostInfo.accountFp ? '同 Wi-Fi 同账号自动免密就绪' : '同 Wi-Fi 扫码即刻接力与遥控' }}
            </div>
          </div>
        </div>
        <button
          type="button"
          class="w-7 h-7 rounded-full border-0 bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] flex items-center justify-center cursor-pointer"
          title="刷新状态"
          @click="connect.refreshPcHostInfo()"
        >
          <Icon :icon="iconRefresh" class="w-3.5 h-3.5" />
        </button>
      </div>

      <!-- Connected Mobile Devices -->
      <div class="space-y-1.5">
        <div class="text-[10.5px] font-bold uppercase tracking-wider text-[var(--text-tertiary)]">
          局域网设备 ({{ connect.hostInfo.connectedClients.length }})
        </div>
        <div
          v-if="connect.hostInfo.connectedClients.length"
          class="space-y-1.5"
        >
          <div
            v-for="c in connect.hostInfo.connectedClients"
            :key="c.deviceId"
            class="px-2.5 py-2 rounded-[11px] flex items-center gap-2.5"
            :class="c.online !== false ? 'pt-tone-success' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
          >
            <Icon :icon="iconDeviceMobile" class="w-4 h-4 shrink-0" />
            <div class="min-w-0 flex-1">
              <div class="text-[12.5px] font-semibold text-[var(--text-primary)] truncate">{{ c.deviceName }}</div>
              <div class="text-[10.5px] text-[var(--text-secondary)] truncate">
                {{ c.hostIp }} · {{ c.online !== false ? '实时在线遥控/接力' : '已离线（保留配对）' }}
              </div>
            </div>
            <span
              class="w-2 h-2 rounded-full shrink-0"
              :class="c.online !== false ? 'bg-[#34c759]' : 'bg-[#f59e0b]'"
            />
          </div>
        </div>

        <div
          v-else
          class="p-3 rounded-[13px] bg-[var(--dt-glass-card-bg)] border border-[var(--hairline)] flex items-center gap-3"
        >
          <div class="w-[74px] h-[74px] rounded-[10px] bg-white p-1.5 shrink-0 shadow-xs">
            <svg
              :viewBox="`0 0 ${qr.viewBoxSize} ${qr.viewBoxSize}`"
              class="w-full h-full block"
              shape-rendering="crispEdges"
            >
              <path :d="qr.path" fill="#0b0d14" />
            </svg>
          </div>
          <div class="min-w-0 flex-1 space-y-1">
            <div class="text-[12px] font-semibold text-[var(--text-primary)]">手机打开弥音自动发现</div>
            <div class="text-[11px] text-[var(--text-secondary)] leading-snug">
              未登录同账号时，用手机相机或弥音扫码即刻连接
            </div>
            <div class="text-[11px] font-mono font-bold am-accent-text">
              配对码：{{ formattedPin }}
            </div>
          </div>
        </div>
      </div>

      <!-- Quick Push / Pull Handoff Bar when actively connected to a Phone / Tablet Host -->
      <div
        v-if="connect.activeRemoteHost && connect.isHostOnline"
        class="p-2.5 rounded-[13px] bg-[var(--bg-subtle)]/75 border border-[var(--hairline)] space-y-2"
        data-desktop-popover-active-remote
      >
        <div class="flex items-center justify-between gap-2 text-[11.5px]">
          <span class="font-semibold text-[var(--text-primary)] truncate">
            目标{{ formatDevicePlatformLabel(connect.activeRemoteHost.platform) }}：{{ connect.activeRemoteHost.deviceName }}
          </span>
          <span class="px-1.5 py-0.5 rounded-full text-[10px] font-bold pt-tone-success shrink-0">在线</span>
        </div>
        <div class="grid grid-cols-2 gap-1.5">
          <button
            type="button"
            class="h-7.5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[11.5px] font-semibold inline-flex items-center justify-center gap-1 cursor-pointer dt-spring-press"
            @click="quickPushToActivePeer"
          >
            <Icon :icon="iconArrowUpRight" class="w-3.5 h-3.5" />
            <span>推给对方播</span>
          </button>
          <button
            type="button"
            class="h-7.5 rounded-full border-0 bg-[var(--bg-card)] text-[var(--text-primary)] text-[11.5px] font-semibold inline-flex items-center justify-center gap-1 cursor-pointer dt-spring-press"
            @click="quickPullFromActivePeer"
          >
            <Icon :icon="iconArrowDownLeft" class="w-3.5 h-3.5" />
            <span>拉回电脑听</span>
          </button>
        </div>
      </div>

      <!-- WebDAV Cross-Network Summary -->
      <button
        type="button"
        class="w-full px-3 py-2.5 rounded-[12px] border border-[var(--hairline)] bg-[var(--bg-subtle)]/55 hover:bg-[var(--dt-hover-row)] flex items-center justify-between gap-2 cursor-pointer transition-colors duration-120"
        @click="openFullConnectView"
      >
        <div class="flex items-center gap-2 min-w-0">
          <Icon :icon="iconCloud" class="w-4 h-4 am-accent-text shrink-0" />
          <div class="min-w-0 text-left">
            <div class="text-[12px] font-semibold text-[var(--text-primary)] truncate">打开多端接力与 WebDAV 同步中心</div>
            <div class="text-[10.5px] text-[var(--text-secondary)] truncate">
              {{ connect.webdavConfig.lastSyncSummary || '坚果云 / Alist / NAS 跨网自动合并听歌档案' }}
            </div>
          </div>
        </div>
        <Icon :icon="iconChevronRight" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
      </button>
    </div>
  </Transition>
</template>
