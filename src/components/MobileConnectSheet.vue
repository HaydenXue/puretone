<script setup lang="ts">
import { computed, onUnmounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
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
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconVolume from '@iconify/icons-tabler/volume';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';

const router = useRouter();
const connect = useConnectStore();
const accounts = useAccountsStore();
const player = usePlayerStore();
const ui = useUiStore();

const scanning = ref(false);
const qrScanning = ref(false);
const remotePb = computed(() => connect.remoteStatus?.playback || null);
const pcVolumePct = computed(() => Math.round((remotePb.value?.volume ?? 0.85) * 100));

watch(
  () => ui.connectSheetOpen,
  async (open) => {
    if (open) {
      await connect.hydrateConfig();
      void echoSystem.startLanDiscovery().catch(() => {});
      void refreshScan();
      if (connect.activeRemoteHost) {
        connect.startRemoteStatusPolling();
      }
    } else {
      connect.stopRemoteStatusPolling();
    }
  },
  { immediate: true },
);

onUnmounted(() => {
  connect.stopRemoteStatusPolling();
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

async function handlePushToPc() {
  if (!connect.activeRemoteHost) return;
  if (!player.queue.length) {
    ui.showToast('当前手机暂无播放队列');
    return;
  }
  echoSystem.haptic('medium');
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
  await player.playQueue(res.queue, res.currentIndex, res.playMode);
  if (res.positionMs > 1500) {
    setTimeout(() => void player.seek(res.positionMs), 450);
  }
  ui.showToast('已无缝拉回手机继续播放');
  ui.connectSheetOpen = false;
}

function onPcVolumeInput(e: Event) {
  const val = Number((e.target as HTMLInputElement)?.value || 80);
  void connect.sendRemoteControl('volume', Math.max(0, Math.min(1, val / 100)));
}

function openFullConnectPage() {
  ui.connectSheetOpen = false;
  if (ui.nowPlayingOpen) {
    ui.nowPlayingOpen = false;
  }
  void router.push('/connect');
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
    } else {
      ui.showToast(res.error || '扫码配对失败，请确认处于同一 Wi-Fi', 3200);
    }
  } finally {
    qrScanning.value = false;
  }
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
      <div class="lg-sheet-slide w-full max-w-[540px]">
        <div
          class="lg-sheet-panel w-full rounded-t-[28px] overflow-hidden flex flex-col"
          style="max-height: 78vh;"
        >
          <!-- Drag handle -->
          <div class="pt-2.5 pb-1 flex justify-center">
            <div class="w-10 h-1 rounded-full bg-[var(--hairline)]" />
          </div>

          <!-- Header -->
          <div class="px-5 pt-2 pb-3 flex items-center justify-between border-b border-[var(--hairline)]">
            <div class="flex items-center gap-2.5 min-w-0">
              <div class="w-9 h-9 rounded-xl bg-[var(--accent)] text-[var(--accent-fg)] flex items-center justify-center shrink-0">
                <Icon :icon="iconDevices" class="w-5 h-5" />
              </div>
              <div class="min-w-0">
                <div class="text-[16px] font-bold text-[var(--text-primary)] leading-tight truncate">
                  弥音接力 · MELUNE Connect
                </div>
                <div class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 truncate">
                  同 Wi-Fi 同账号自动发现 · 零后端原生直连
                </div>
              </div>
            </div>

            <div class="flex items-center gap-1.5 shrink-0">
              <button
                type="button"
                class="w-8 h-8 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center am-tap"
                aria-label="扫描局域网设备"
                @click="refreshScan"
              >
                <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': scanning }" />
              </button>
              <button
                type="button"
                class="w-8 h-8 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center am-tap"
                aria-label="关闭"
                @click="ui.connectSheetOpen = false"
              >
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
          </div>

          <!-- Body -->
          <div class="flex-1 overflow-y-auto px-5 py-4 space-y-4">
            <!-- Connected Active PC Card -->
            <div
              v-if="connect.activeRemoteHost"
              class="rounded-2xl p-4 bg-[var(--bg-subtle)] border border-[var(--hairline)] space-y-3.5"
              data-mobile-connect-active-host
            >
              <div class="flex items-center justify-between gap-2">
                <div class="flex items-center gap-2.5 min-w-0">
                  <div class="w-10 h-10 rounded-xl bg-[#34c759]/16 text-[#249c43] flex items-center justify-center shrink-0">
                    <Icon :icon="iconDeviceDesktop" class="w-5 h-5" />
                  </div>
                  <div class="min-w-0">
                    <div class="flex items-center gap-1.5">
                      <span class="w-2 h-2 rounded-full bg-[#34c759] shrink-0" />
                      <span class="text-[14px] font-bold text-[var(--text-primary)] truncate">
                        {{ connect.activeRemoteHost.deviceName }}
                      </span>
                    </div>
                    <div class="text-[11px] font-mono text-[var(--text-tertiary)] truncate">
                      {{ connect.activeRemoteHost.hostIp }}:{{ connect.activeRemoteHost.port }}
                      <span v-if="connect.activeRemoteHost.autoMatched"> · 同账号无感已连</span>
                    </div>
                  </div>
                </div>
              </div>

              <!-- Remote Now Playing Preview -->
              <div
                v-if="remotePb?.title"
                class="rounded-xl p-2.5 bg-[var(--bg-card)] border border-[var(--hairline)] flex items-center gap-2.5"
              >
                <img
                  v-if="remotePb.coverUrl"
                  :src="remotePb.coverUrl"
                  alt=""
                  referrerpolicy="no-referrer"
                  class="w-10 h-10 rounded-lg object-cover shrink-0 bg-[var(--bg-subtle)]"
                />
                <div class="min-w-0 flex-1">
                  <div class="text-[13px] font-semibold text-[var(--text-primary)] truncate">{{ remotePb.title }}</div>
                  <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ remotePb.artist || '电脑正在播放' }}</div>
                </div>
                <span class="text-[10px] font-bold px-2 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] shrink-0">
                  {{ remotePb.isPlaying ? '播放中' : '已暂停' }}
                </span>
              </div>

              <!-- 1-Tap Handoff Buttons -->
              <div class="grid grid-cols-2 gap-2.5">
                <button
                  type="button"
                  class="h-10 rounded-xl border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap"
                  data-mobile-connect-push
                  @click="handlePushToPc"
                >
                  <Icon :icon="iconArrowUpRight" class="w-4 h-4" />
                  <span>推给电脑播放</span>
                </button>
                <button
                  type="button"
                  class="h-10 rounded-xl border border-[var(--hairline)] bg-[var(--bg-card)] text-[var(--text-primary)] text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap"
                  data-mobile-connect-pull
                  @click="handlePullToPhone"
                >
                  <Icon :icon="iconArrowDownLeft" class="w-4 h-4" />
                  <span>拉回手机听</span>
                </button>
              </div>

              <!-- Wireless Remote Transport + PC Volume -->
              <div class="pt-1 space-y-3">
                <div class="flex items-center justify-around">
                  <button
                    type="button"
                    class="w-10 h-10 rounded-full border-0 bg-[var(--bg-card)] text-[var(--text-primary)] flex items-center justify-center am-tap"
                    aria-label="上一曲"
                    @click="echoSystem.haptic('light'); connect.sendRemoteControl('previous')"
                  >
                    <Icon :icon="iconPlayerTrackPrevFilled" class="w-5 h-5" />
                  </button>
                  <button
                    type="button"
                    class="w-12 h-12 rounded-full border-0 bg-[var(--text-primary)] text-[var(--bg-canvas)] flex items-center justify-center am-tap"
                    aria-label="播放暂停"
                    @click="echoSystem.haptic('medium'); connect.sendRemoteControl('toggle')"
                  >
                    <Icon :icon="remotePb?.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-6 h-6" />
                  </button>
                  <button
                    type="button"
                    class="w-10 h-10 rounded-full border-0 bg-[var(--bg-card)] text-[var(--text-primary)] flex items-center justify-center am-tap"
                    aria-label="下一曲"
                    @click="echoSystem.haptic('light'); connect.sendRemoteControl('next')"
                  >
                    <Icon :icon="iconPlayerTrackNextFilled" class="w-5 h-5" />
                  </button>
                  <button
                    type="button"
                    class="w-10 h-10 rounded-full border-0 bg-[var(--bg-card)] flex items-center justify-center am-tap"
                    :class="remotePb?.isFavorite ? 'text-[#ff2d55]' : 'text-[var(--text-secondary)]'"
                    aria-label="收藏"
                    @click="echoSystem.haptic('light'); connect.sendRemoteControl('favorite')"
                  >
                    <Icon :icon="remotePb?.isFavorite ? iconHeartFilled : iconHeart" class="w-5 h-5" />
                  </button>
                </div>

                <div class="flex items-center gap-2.5 px-1">
                  <Icon :icon="iconVolume" class="w-4 h-4 text-[var(--text-secondary)] shrink-0" />
                  <input
                    type="range"
                    min="0"
                    max="100"
                    :value="pcVolumePct"
                    class="flex-1 accent-[var(--accent)]"
                    aria-label="电脑音量"
                    @input="onPcVolumeInput"
                  />
                  <span class="w-9 text-right text-[11px] font-semibold text-[var(--text-tertiary)] tabular-nums">
                    {{ pcVolumePct }}%
                  </span>
                </div>
              </div>
            </div>

            <!-- Discovered LAN PCs when not yet connected -->
            <div v-else class="rounded-2xl p-4 bg-[var(--bg-subtle)] border border-[var(--hairline)] space-y-3">
              <div class="text-[13px] font-bold text-[var(--text-primary)]">
                正在同一 Wi-Fi 寻找弥音 PC…
              </div>
              <button
                type="button"
                class="w-full h-10 rounded-xl border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-bold flex items-center justify-center gap-1.5 am-tap"
                :disabled="qrScanning"
                data-mobile-sheet-scan-qr-btn
                @click="handleSheetScanQr"
              >
                <Icon :icon="iconQrcode" class="w-4.5 h-4.5" />
                <span>{{ qrScanning ? '正在打开相机…' : '扫一扫电脑二维码连接' }}</span>
              </button>
              <div v-if="connect.discoveredHosts.length" class="space-y-2">
                <button
                  v-for="peer in connect.discoveredHosts"
                  :key="peer.deviceId"
                  type="button"
                  class="w-full p-3 rounded-xl border border-[var(--hairline)] bg-[var(--bg-card)] flex items-center justify-between gap-2 text-left am-tap"
                  @click="refreshScan"
                >
                  <div class="flex items-center gap-2.5 min-w-0">
                    <Icon :icon="iconDeviceDesktop" class="w-5 h-5 am-accent-text shrink-0" />
                    <div class="min-w-0">
                      <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">{{ peer.deviceName }}</div>
                      <div class="text-[11px] font-mono text-[var(--text-tertiary)] truncate">{{ peer.hostIp }}:{{ peer.port }}</div>
                    </div>
                  </div>
                  <span class="text-[11.5px] font-semibold am-accent-text shrink-0">自动握手</span>
                </button>
              </div>
              <p v-else class="text-[12px] text-[var(--text-secondary)] m-0 leading-relaxed">
                在电脑上打开弥音 PC v2.8.0 并保持同 Wi-Fi，登录同一账号即可自动连接；也可点击下方通过 6 位配对码或 WebDAV 跨网同步。
              </p>
            </div>

            <!-- Full Connect & WebDAV Setup Link -->
            <button
              type="button"
              class="w-full p-3.5 rounded-2xl border border-[var(--hairline)] bg-[var(--bg-subtle)] flex items-center justify-between gap-2 text-left am-tap"
              @click="openFullConnectPage"
            >
              <div class="min-w-0">
                <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">
                  手动 IP / PIN 配对与 WebDAV 跨网同步
                </div>
                <div class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 truncate">
                  支持坚果云 / Alist / Nextcloud 双端无损合并听歌档案
                </div>
              </div>
              <Icon :icon="iconChevronRight" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
            </button>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>
