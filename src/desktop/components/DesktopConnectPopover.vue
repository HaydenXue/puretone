<script setup lang="ts">
import { computed } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconDevices from '@iconify/icons-tabler/devices';
import iconDeviceMobile from '@iconify/icons-tabler/device-mobile';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconRefresh from '@iconify/icons-tabler/refresh';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { buildQrSvgPath } from '@/utils/qrSvg';
import { useDesktopStore } from '../desktopState';

defineProps<{
  open: boolean;
}>();

const router = useRouter();
const connect = useConnectStore();
const desktop = useDesktopStore();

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
            class="w-8.5 h-8.5 rounded-[10px] text-white flex items-center justify-center shrink-0 shadow-xs"
            style="background: linear-gradient(135deg, #4f7cff 0%, #6d5dfc 55%, #38bdf8 100%);"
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
