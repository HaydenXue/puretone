<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconCast from '@iconify/icons-tabler/cast';
import iconX from '@iconify/icons-tabler/x';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconDeviceTv from '@iconify/icons-tabler/device-tv';
import iconDeviceSpeaker from '@iconify/icons-tabler/device-speaker';
import iconUnlink from '@iconify/icons-tabler/unlink';
import iconVolume from '@iconify/icons-tabler/volume';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { dlnaCast, normalizeUnicastTarget, type DlnaCastDevice } from '@/native/dlnaCast';
import { echoSystem } from '@/native/echoSystem';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';

const player = usePlayerStore();
const ui = useUiStore();

const devices = ref<DlnaCastDevice[]>([]);
const searching = ref(false);
const hasSearched = ref(false);
const searchError = ref('');
const busyDeviceId = ref('');
const disconnecting = ref(false);
const manualIp = ref('');
const manualError = ref('');
const volumeUi = ref(0);

const bodyScrollRef = ref<HTMLElement | null>(null);
const dragSheet = useDraggableSheet({
  scrollElRef: bodyScrollRef,
  onDismiss: () => {
    ui.castSheetOpen = false;
  },
});

const isCasting = computed(() => player.isCasting && Boolean(player.castTarget));
const castDevice = computed(() => player.castTarget);
const castPhaseLabel = computed(() => {
  switch (player.castPhase) {
    case 'connecting':
      return '正在连接';
    case 'playing':
      return '正在播放';
    case 'paused':
      return '已暂停';
    case 'buffering':
      return '缓冲中';
    case 'stopped':
      return '已停止';
    default:
      return '待机';
  }
});
const castDotClass = computed(() =>
  player.castPhase === 'playing'
    ? 'bg-[#34c759]'
    : player.castPhase === 'connecting' || player.castPhase === 'buffering'
      ? 'bg-[#38bdf8] animate-pulse'
      : 'bg-[#ff9500]',
);
let volumeTimer: ReturnType<typeof setTimeout> | null = null;

async function runSearch(unicastTargets: string[] = []) {
  if (searching.value || player.isCasting) return;
  if (unicastTargets.length > 0) devices.value = [];
  searching.value = true;
  searchError.value = '';
  try {
    const res = await dlnaCast.search({
      timeoutMs: unicastTargets.length > 0 ? 3000 : 4000,
      unicastTargets,
    });
    if (res.errorMessage) searchError.value = res.errorMessage;
    if (res.devices?.length) {
      const merged = new Map(devices.value.map((d) => [d.id, d]));
      for (const device of res.devices) merged.set(device.id, device);
      devices.value = Array.from(merged.values());
    }
  } finally {
    searching.value = false;
    hasSearched.value = true;
  }
}

async function discoverManual() {
  if (searching.value || player.isCasting) return;
  const target = normalizeUnicastTarget(manualIp.value);
  if (!target) {
    manualError.value = '请输入正确的设备 IP（例如 192.168.1.50）';
    return;
  }
  manualError.value = '';
  echoSystem.haptic('light');
  await runSearch([target]);
  if (!devices.value.length && !searchError.value) {
    searchError.value = '未发现该地址的设备，请确认设备已开机且与手机处于同一局域网';
  }
}

async function pickDevice(device: DlnaCastDevice) {
  if (busyDeviceId.value || searching.value) return;
  busyDeviceId.value = device.id;
  try {
    await player.startCasting(device);
  } finally {
    busyDeviceId.value = '';
  }
}

async function handleDisconnect() {
  if (disconnecting.value) return;
  disconnecting.value = true;
  try {
    await player.stopCasting();
  } finally {
    disconnecting.value = false;
  }
}

function onVolumeInput(event: Event) {
  const value = Math.max(0, Math.min(100, Number((event.target as HTMLInputElement).value) || 0));
  volumeUi.value = value;
  if (volumeTimer) clearTimeout(volumeTimer);
  volumeTimer = setTimeout(() => {
    volumeTimer = null;
    void player.setCastVolume(value);
  }, 180);
}

function onVolumeCommit(event: Event) {
  const value = Math.max(0, Math.min(100, Number((event.target as HTMLInputElement).value) || 0));
  volumeUi.value = value;
  if (volumeTimer) {
    clearTimeout(volumeTimer);
    volumeTimer = null;
  }
  void player.setCastVolume(value);
}

function closeSheet() {
  ui.castSheetOpen = false;
}

watch(
  () => player.castVolume,
  (value) => {
    if (volumeTimer) return;
    if (typeof value === 'number' && value >= 0) volumeUi.value = value;
  },
  { immediate: true },
);

watch(
  () => player.isCasting,
  (now, before) => {
    if (before && !now && ui.castSheetOpen && (player.castPhase === 'idle' || player.castPhase === 'error')) {
      devices.value = [];
      hasSearched.value = false;
      void runSearch();
    }
  },
);

onMounted(() => {
  if (player.isCasting) return;
  void runSearch();
});

onUnmounted(() => {
  if (volumeTimer) {
    clearTimeout(volumeTimer);
    volumeTimer = null;
  }
});
</script>

<template>
  <Transition name="lg-modal" appear>
    <div
      v-if="ui.castSheetOpen"
      class="lg-scrim fixed inset-0 z-[108] flex flex-col justify-end"
      data-dlna-cast-sheet
      @click="closeSheet"
    >
      <div class="lg-sheet-slide items-center" @click.stop>
        <div
          :ref="dragSheet.setSheetEl"
          class="lg-sheet-panel lg-sheet-wide w-full h-[72vh] max-h-[72vh] rounded-t-[28px] shadow-2xl overflow-hidden flex flex-col"
          :style="dragSheet.sheetStyle.value"
        >
          <div
            class="shrink-0 am-hairline-b"
            @touchstart.passive="dragSheet.onHandleTouchStart"
            @touchmove="dragSheet.onHandleTouchMove"
            @touchend.passive="dragSheet.onHandleTouchEnd"
            @touchcancel.passive="dragSheet.onHandleTouchEnd"
          >
            <div class="pt-3 pb-1.5 flex justify-center">
              <div class="w-10 h-1 rounded-full bg-[var(--text-tertiary)] opacity-40" />
            </div>
            <div class="px-4 pt-1 pb-3 flex items-center gap-2.5">
              <div
                class="w-10 h-10 rounded-[14px] flex items-center justify-center shrink-0"
                style="background: var(--tone-info-bg); color: var(--tone-info-fg);"
              >
                <Icon :icon="iconCast" class="w-5 h-5" />
              </div>
              <div class="min-w-0 flex-1">
                <h2 class="text-[17px] font-bold text-[var(--text-primary)] leading-tight truncate m-0">
                  投放至设备
                </h2>
                <div class="text-[12px] text-[var(--text-secondary)] mt-0.5 truncate flex items-center gap-1.5">
                  <template v-if="isCasting && castDevice">
                    <span class="w-1.5 h-1.5 rounded-full shrink-0" :class="castDotClass" />
                    <span class="truncate">{{ castPhaseLabel }} · {{ castDevice.name }}</span>
                  </template>
                  <template v-else-if="searching">
                    <span class="w-1.5 h-1.5 rounded-full bg-[#38bdf8] animate-pulse shrink-0" />
                    <span class="truncate">正在搜索同一局域网设备…</span>
                  </template>
                  <template v-else>
                    <span class="truncate">DLNA / UPnP 音频投放 · 同一 Wi-Fi 直连</span>
                  </template>
                </div>
              </div>
              <button
                type="button"
                class="w-9 h-9 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center shrink-0 am-tap"
                aria-label="关闭"
                @click="closeSheet"
              >
                <Icon :icon="iconX" class="w-4.5 h-4.5" />
              </button>
            </div>
          </div>

          <!-- Active casting control panel -->
          <div
            v-if="isCasting && castDevice"
            ref="bodyScrollRef"
            class="flex-1 min-h-0 am-scroll px-4 pt-4 pb-6 flex flex-col gap-4"
            data-dlna-cast-active
          >
            <div
              class="rounded-[20px] p-4 border"
              style="background: var(--bg-card); border-color: var(--hairline);"
            >
              <div class="flex items-center gap-3">
                <div
                  class="w-12 h-12 rounded-[16px] flex items-center justify-center shrink-0"
                  style="background: var(--tone-info-bg); color: var(--tone-info-fg);"
                >
                  <Icon :icon="castDevice.isTv ? iconDeviceTv : iconDeviceSpeaker" class="w-6 h-6" />
                </div>
                <div class="min-w-0 flex-1">
                  <div class="text-[16px] font-bold text-[var(--text-primary)] truncate">{{ castDevice.name }}</div>
                  <div class="text-[12px] text-[var(--text-secondary)] truncate mt-0.5">
                    {{ castDevice.address || '局域网设备' }} · {{ castPhaseLabel }}
                  </div>
                </div>
                <span
                  class="px-2.5 py-1 rounded-full text-[11px] font-semibold shrink-0 inline-flex items-center gap-1.5"
                  style="background: var(--tone-success-bg); color: var(--tone-success-fg);"
                >
                  <span class="w-1.5 h-1.5 rounded-full" :class="castDotClass" />
                  投放中
                </span>
              </div>

              <div class="mt-4 pt-3.5 border-t" style="border-color: var(--hairline);">
                <div class="flex items-center justify-between mb-2">
                  <div class="text-[13px] font-semibold text-[var(--text-primary)] inline-flex items-center gap-1.5">
                    <Icon :icon="iconVolume" class="w-4 h-4" />
                    <span>设备音量</span>
                  </div>
                  <span class="text-[12px] font-semibold tabular-nums text-[var(--text-secondary)]">
                    {{ volumeUi }}%
                  </span>
                </div>
                <input
                  type="range"
                  min="0"
                  max="100"
                  step="1"
                  class="dlna-volume-range w-full"
                  :value="volumeUi"
                  aria-label="设备音量"
                  data-dlna-cast-volume
                  @input="onVolumeInput"
                  @change="onVolumeCommit"
                />
              </div>

              <button
                type="button"
                class="mt-4 w-full h-11 rounded-[14px] border text-[13px] font-semibold am-tap inline-flex items-center justify-center gap-1.5 disabled:opacity-50"
                style="background: var(--tone-danger-bg); color: var(--tone-danger-fg); border-color: transparent;"
                :disabled="disconnecting"
                data-dlna-cast-disconnect
                @click="handleDisconnect"
              >
                <Icon :icon="iconUnlink" class="w-4 h-4" />
                <span>{{ disconnecting ? '正在断开…' : '断开投放' }}</span>
              </button>
            </div>

            <div class="text-[11.5px] leading-relaxed text-[var(--text-tertiary)] px-1">
              投放期间手机仅发送控制指令，本机 DSP / EQ / 空间音效 / 响度均衡已旁路不生效；进度、歌词与队列自动连播随远端同步，断开后自动恢复本机播放进度。当前版本仅支持在线直链音频（MP3 / AAC / M4A / FLAC）。
            </div>
          </div>

          <!-- Device discovery list -->
          <div
            v-else
            ref="bodyScrollRef"
            class="flex-1 min-h-0 am-scroll px-4 pt-3 pb-6 flex flex-col gap-3"
            data-dlna-cast-search
          >
            <div class="flex items-center justify-between gap-2">
              <div class="text-[12.5px] font-semibold text-[var(--text-secondary)]">
                {{ searching ? '正在发现设备…' : devices.length ? `发现 ${devices.length} 台设备` : '可用设备' }}
              </div>
              <button
                type="button"
                class="h-8 px-3 rounded-full border-0 text-[12px] font-semibold inline-flex items-center gap-1.5 am-tap disabled:opacity-50"
                style="background: var(--bg-subtle); color: var(--text-primary);"
                :disabled="searching"
                data-dlna-cast-refresh
                @click="runSearch()"
              >
                <Icon :icon="iconRefresh" class="w-3.5 h-3.5" :class="{ 'animate-spin': searching }" />
                <span>{{ searching ? '搜索中' : '重新搜索' }}</span>
              </button>
            </div>

            <div
              v-if="devices.length"
              class="flex flex-col gap-2"
              data-dlna-cast-device-list
            >
              <button
                v-for="device in devices"
                :key="device.id"
                type="button"
                class="w-full rounded-[18px] p-3.5 border text-left flex items-center gap-3 am-tap disabled:opacity-60"
                style="background: var(--bg-card); border-color: var(--hairline);"
                :disabled="Boolean(busyDeviceId)"
                :data-dlna-device-address="device.address"
                @click="pickDevice(device)"
              >
                <div
                  class="w-11 h-11 rounded-[14px] flex items-center justify-center shrink-0"
                  style="background: var(--bg-subtle); color: var(--text-primary);"
                >
                  <Icon :icon="device.isTv ? iconDeviceTv : iconDeviceSpeaker" class="w-5.5 h-5.5" />
                </div>
                <div class="min-w-0 flex-1">
                  <div class="text-[15px] font-semibold text-[var(--text-primary)] truncate">{{ device.name }}</div>
                  <div class="text-[12px] text-[var(--text-secondary)] truncate mt-0.5">
                    {{ device.address || '局域网设备' }} · {{ device.isTv ? '电视 / 大屏' : '音箱 / 音频设备' }}
                  </div>
                </div>
                <span
                  v-if="busyDeviceId === device.id || player.castPhase === 'connecting'"
                  class="text-[12px] font-semibold text-[var(--accent)] inline-flex items-center gap-1.5 shrink-0"
                >
                  <Icon :icon="iconRefresh" class="w-3.5 h-3.5 animate-spin" />
                  连接中
                </span>
                <span v-else class="text-[12px] font-semibold shrink-0" style="color: var(--accent);">
                  投放
                </span>
              </button>
            </div>

            <div
              v-else-if="searching || !hasSearched"
              class="flex-1 min-h-[150px] flex flex-col items-center justify-center gap-2.5 text-center px-4"
            >
              <Icon :icon="iconRefresh" class="w-7 h-7 animate-spin text-[var(--text-tertiary)]" />
              <div class="text-[13px] text-[var(--text-secondary)]">正在搜索同一局域网内的 DLNA 设备…</div>
              <div class="text-[11.5px] text-[var(--text-tertiary)]">约需 4 秒，请保持手机与设备处于同一 Wi-Fi</div>
            </div>

            <div
              v-else
              class="flex-1 min-h-[150px] flex flex-col items-center justify-center gap-2 text-center px-4"
            >
              <div
                class="w-12 h-12 rounded-full flex items-center justify-center"
                style="background: var(--bg-subtle); color: var(--text-tertiary);"
              >
                <Icon :icon="iconDeviceSpeaker" class="w-6 h-6" />
              </div>
              <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">未发现可用设备</div>
              <div class="text-[11.5px] leading-relaxed text-[var(--text-tertiary)]">
                请确认音箱 / 电视已开机并支持 DLNA，且路由器未开启 AP 隔离；也可在下方通过设备 IP 单播发现。
              </div>
            </div>

            <div
              v-if="searchError"
              class="rounded-[14px] px-3 py-2 text-[12px] leading-relaxed"
              style="background: var(--tone-warning-bg); color: var(--tone-warning-fg);"
              data-dlna-search-error
            >
              {{ searchError }}
            </div>

            <div
              class="rounded-[18px] p-3.5 border mt-auto"
              style="background: var(--bg-card); border-color: var(--hairline);"
            >
              <div class="text-[12.5px] font-semibold text-[var(--text-primary)]">找不到设备？</div>
              <div class="text-[11px] text-[var(--text-tertiary)] mt-0.5 mb-2 leading-relaxed">
                手动输入设备 IP 地址
              </div>
              <div class="flex items-center gap-2">
                <input
                  v-model="manualIp"
                  type="text"
                  inputmode="decimal"
                  autocomplete="off"
                  placeholder="例如 192.168.1.50"
                  class="flex-1 min-w-0 h-10 rounded-[12px] px-3 text-[13px] border bg-transparent outline-none"
                  style="color: var(--text-primary); border-color: var(--hairline);"
                  data-dlna-manual-ip
                  @keydown.enter.prevent="discoverManual"
                />
                <button
                  type="button"
                  class="h-10 px-3.5 rounded-[12px] border-0 text-[12.5px] font-semibold shrink-0 am-tap disabled:opacity-50"
                  style="background: var(--accent); color: var(--accent-fg);"
                  :disabled="searching"
                  data-dlna-manual-search
                  @click="discoverManual"
                >
                  单播发现
                </button>
              </div>
              <div v-if="manualError" class="text-[11.5px] mt-1.5" style="color: var(--tone-danger-fg);">
                {{ manualError }}
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
.dlna-volume-range {
  -webkit-appearance: none;
  appearance: none;
  height: 4px;
  border-radius: 999px;
  background: var(--bg-subtle);
  outline: none;
}

.dlna-volume-range::-webkit-slider-thumb {
  -webkit-appearance: none;
  appearance: none;
  width: 18px;
  height: 18px;
  border-radius: 50%;
  background: var(--accent);
  border: 2px solid #fff;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.25);
}
</style>
