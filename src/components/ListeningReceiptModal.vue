<script setup lang="ts">
import { computed, nextTick, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconDownload from '@iconify/icons-tabler/download';
import iconShare from '@iconify/icons-tabler/share';
import iconReceipt from '@iconify/icons-tabler/receipt';
import {
  renderListeningReceiptToCanvas,
  renderListeningReceiptToDataUrl,
  type ListeningReceiptTrack,
  type ReceiptPaperTone,
  type ReceiptPeriod,
} from '@/services/share/listeningReceiptRenderer';
import { useStatsStore } from '@/stores/stats';
import { usePlayerStore } from '@/stores/player';
import { useAccountsStore } from '@/stores/accounts';
import { useUiStore } from '@/stores/ui';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { echoSystem } from '@/native/echoSystem';

const stats = useStatsStore();
const player = usePlayerStore();
const accounts = useAccountsStore();
const ui = useUiStore();

const period = ref<ReceiptPeriod>('week');
const tone = ref<ReceiptPaperTone>('paper');
const previewCanvasRef = ref<HTMLCanvasElement | null>(null);
const mobilePreviewUrl = ref('');
const previewReady = ref(false);
const saving = ref(false);
const sharing = ref(false);
const isDesktopViewport = ref(false);

const dragSheet = useDraggableSheet({
  onDismiss: () => {
    ui.listeningReceiptOpen = false;
  },
});

const periodOptions: Array<{ id: ReceiptPeriod; label: string }> = [
  { id: 'today', label: '今日小票' },
  { id: 'week', label: '本周小票' },
  { id: 'all', label: '常听精选' },
];

const toneOptions: Array<{ id: ReceiptPaperTone; label: string }> = [
  { id: 'paper', label: '经典热敏白' },
  { id: 'noir', label: '深夜胶片黑' },
];

const receiptData = computed(() => {
  const nowMs = Date.now();
  const startOfToday = new Date();
  startOfToday.setHours(0, 0, 0, 0);
  const cutoffMs =
    period.value === 'today'
      ? startOfToday.getTime()
      : period.value === 'week'
        ? nowMs - 7 * 86400 * 1000
        : 0;

  const filteredStats = stats.topSongs.filter((s) => !cutoffMs || (s.lastPlayedAt || 0) >= cutoffMs);
  let tracks: ListeningReceiptTrack[] = filteredStats.slice(0, 8).map((s) => ({
    title: s.title,
    artist: s.artist,
    plays: Math.max(1, Number(s.count || 1)),
  }));

  if (!tracks.length && player.recentPlays.length) {
    tracks = player.recentPlays.slice(0, 8).map((s) => ({
      title: s.title,
      artist: s.artist,
      plays: 1,
      durationSec: s.duration,
    }));
  }

  let totalPlays = stats.totalPlays;
  let totalMinutes = Math.round(stats.totalSeconds / 60);
  if (period.value === 'today') {
    totalPlays = stats.todayPlays || tracks.length;
    totalMinutes = Math.round((stats.todaySeconds || 0) / 60);
  } else if (period.value === 'week') {
    const days = Object.entries(stats.daily || {}).slice(-7);
    const sec = days.reduce((acc, [, b]) => acc + Number(b?.seconds || 0), 0);
    const plays = days.reduce((acc, [, b]) => acc + Number(b?.plays || 0), 0);
    totalPlays = plays || tracks.length;
    totalMinutes = Math.round(sec / 60);
  }

  return {
    period: period.value,
    tone: tone.value,
    listenerName: accounts.activeAccount?.nickname || 'MELUNE LISTENER',
    tracks,
    totalPlays,
    totalMinutes,
    topArtist: stats.topArtist?.name || tracks[0]?.artist || '',
  };
});

let renderSeq = 0;
let renderTimer: ReturnType<typeof setTimeout> | null = null;

function syncViewport() {
  if (typeof document === 'undefined' || typeof window === 'undefined') {
    isDesktopViewport.value = false;
    return;
  }
  isDesktopViewport.value =
    document.body.classList.contains('is-desktop-mode') && window.innerWidth >= 760;
}

function schedulePreview(delayMs = 20) {
  if (renderTimer) clearTimeout(renderTimer);
  if (!ui.listeningReceiptOpen) return;
  renderTimer = setTimeout(async () => {
    renderTimer = null;
    const seq = ++renderSeq;
    try {
      if (!isDesktopViewport.value) {
        const url = await renderListeningReceiptToDataUrl({ ...receiptData.value, scale: 0.45 });
        if (seq === renderSeq) {
          mobilePreviewUrl.value = url;
          previewReady.value = true;
        }
        return;
      }
      const canvas = previewCanvasRef.value;
      if (!canvas) return;
      await renderListeningReceiptToCanvas(canvas, { ...receiptData.value, scale: 0.45 });
      if (seq === renderSeq) previewReady.value = true;
    } catch {
      // ignore
    }
  }, delayMs);
}

watch(
  () => ui.listeningReceiptOpen,
  async (open) => {
    if (!open) {
      previewReady.value = false;
      mobilePreviewUrl.value = '';
      return;
    }
    syncViewport();
    dragSheet.reset();
    previewReady.value = false;
    await nextTick();
    schedulePreview(140);
  },
  { immediate: true },
);

watch([period, tone, receiptData], () => {
  if (ui.listeningReceiptOpen) schedulePreview(24);
});

onUnmounted(() => {
  if (renderTimer) clearTimeout(renderTimer);
});

async function handleSave() {
  if (saving.value) return;
  saving.value = true;
  echoSystem.haptic('medium');
  try {
    const url = await renderListeningReceiptToDataUrl({ ...receiptData.value, scale: 1 });
    const ok = await echoSystem.saveImageToGallery(url, `MELUNE_RECEIPT_${Date.now()}.png`);
    ui.showToast(ok ? '听歌小票已保存到相册' : '保存失败，请检查相册权限');
  } catch {
    ui.showToast('保存失败');
  } finally {
    saving.value = false;
  }
}

async function handleShare() {
  if (sharing.value) return;
  sharing.value = true;
  echoSystem.haptic('light');
  try {
    const url = await renderListeningReceiptToDataUrl({ ...receiptData.value, scale: 1 });
    const res = await echoSystem.shareImage(url, '我的弥音听歌小票 · MELUNE');
    if (!res.launched && res.message) ui.showToast(res.message);
  } catch {
    ui.showToast('分享失败');
  } finally {
    sharing.value = false;
  }
}
</script>

<template>
  <Teleport to="body">
    <Transition name="lg-modal" appear>
      <div
        v-if="ui.listeningReceiptOpen"
        class="fixed inset-0 z-[146] flex lg-scrim"
        :class="isDesktopViewport ? 'items-center justify-center p-6' : 'flex-col justify-end'"
        data-listening-receipt-modal
        @click="ui.listeningReceiptOpen = false"
      >
        <div
          class="lg-sheet-panel w-full flex flex-col overflow-hidden select-none"
          :class="
            isDesktopViewport
              ? 'dt-popover max-w-[740px] max-h-[86vh] rounded-[26px] shadow-2xl'
              : 'h-[86vh] max-h-[86vh] rounded-t-[28px]'
          "
          :style="!isDesktopViewport ? dragSheet.sheetStyle.value : undefined"
          @click.stop
        >
          <!-- Header -->
          <div
            class="flex items-center justify-between px-5 py-3.5 border-b border-[var(--hairline)] shrink-0"
            @touchstart="dragSheet.onHandleTouchStart"
            @touchmove="dragSheet.onHandleTouchMove"
            @touchend="dragSheet.onHandleTouchEnd"
          >
            <div class="flex items-center gap-2.5 min-w-0">
              <span class="w-8 h-8 rounded-xl am-accent-bg text-[var(--accent-fg)] flex items-center justify-center shrink-0">
                <Icon :icon="iconReceipt" class="w-4.5 h-4.5" />
              </span>
              <div class="min-w-0">
                <h2 class="text-[16px] font-bold text-[var(--text-primary)] truncate m-0">听歌小票</h2>
                <p class="text-[11px] text-[var(--text-secondary)] truncate m-0">一键导出今日 / 本周常听热敏纸小票</p>
              </div>
            </div>
            <button
              type="button"
              class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] cursor-pointer shrink-0"
              @click="ui.listeningReceiptOpen = false"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </div>

          <!-- Body -->
          <div class="flex-1 min-h-0 overflow-y-auto am-scroll p-5 space-y-4">
            <div class="flex flex-wrap items-center justify-center gap-2">
              <button
                v-for="opt in periodOptions"
                :key="opt.id"
                type="button"
                class="px-3.5 h-8 rounded-full text-[12px] font-semibold border-0 cursor-pointer transition-colors"
                :class="
                  period === opt.id
                    ? 'am-accent-bg text-[var(--accent-fg)]'
                    : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                "
                @click="echoSystem.haptic('selection'); period = opt.id"
              >
                {{ opt.label }}
              </button>

              <span class="w-px h-4 bg-[var(--hairline)] mx-1" />

              <button
                v-for="tOpt in toneOptions"
                :key="tOpt.id"
                type="button"
                class="px-3 h-8 rounded-full text-[12px] font-semibold border-0 cursor-pointer transition-colors"
                :class="
                  tone === tOpt.id
                    ? 'bg-[var(--text-primary)] text-[var(--bg-canvas)] shadow-xs'
                    : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                "
                @click="echoSystem.haptic('selection'); tone = tOpt.id"
              >
                {{ tOpt.label }}
              </button>
            </div>

            <div class="flex justify-center">
              <div class="w-full max-w-[300px] rounded-[20px] overflow-hidden shadow-xl bg-[#e6e2d8] min-h-[360px] flex items-center justify-center">
                <canvas
                  v-if="isDesktopViewport"
                  ref="previewCanvasRef"
                  class="w-full h-auto block transition-opacity duration-200"
                  :class="previewReady ? 'opacity-100' : 'opacity-0'"
                />
                <img
                  v-else-if="mobilePreviewUrl"
                  :src="mobilePreviewUrl"
                  alt="听歌小票预览"
                  class="w-full h-auto block"
                />
                <span v-else class="text-[12px] text-black/45">生成预览中…</span>
              </div>
            </div>
          </div>

          <!-- Footer Actions -->
          <div class="grid grid-cols-2 gap-2.5 px-5 py-3.5 border-t border-[var(--hairline)] shrink-0 pb-[calc(var(--safe-bottom)+14px)]">
            <button
              type="button"
              class="h-10 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13.5px] font-semibold border-0 flex items-center justify-center gap-1.5 cursor-pointer"
              :disabled="saving"
              @click="handleSave"
            >
              <Icon :icon="iconDownload" class="w-4 h-4" />
              <span>{{ saving ? '保存中…' : '保存高清小票' }}</span>
            </button>
            <button
              type="button"
              class="h-10 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13.5px] font-semibold border-0 flex items-center justify-center gap-1.5 cursor-pointer"
              :disabled="sharing"
              @click="handleShare"
            >
              <Icon :icon="iconShare" class="w-4 h-4" />
              <span>{{ sharing ? '准备中…' : '分享给好友' }}</span>
            </button>
          </div>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>
