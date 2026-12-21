<script setup lang="ts">
import { computed, nextTick, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconDownload from '@iconify/icons-tabler/download';
import iconShare from '@iconify/icons-tabler/share';
import iconCheck from '@iconify/icons-tabler/check';
import iconLanguage from '@iconify/icons-tabler/language';
import iconCalendar from '@iconify/icons-tabler/calendar';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import type { LyricLine } from '@/types/music';
import {
  renderLyricPosterToCanvas,
  renderLyricPosterToDataUrl,
  type PosterAspectRatio,
  type PosterLyricItem,
  type PosterThemeId,
} from '@/services/share/lyricPosterRenderer';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { fetchLyricsForSong } from '@/services/playback/krcParser';
import { echoSystem } from '@/native/echoSystem';

const player = usePlayerStore();
const ui = useUiStore();
const { t, effectiveLocale } = useI18n();

const scrollRef = ref<HTMLElement | null>(null);
const previewCanvasRef = ref<HTMLCanvasElement | null>(null);
const previewReady = ref(false);
const loading = ref(false);
const saving = ref(false);
const sharing = ref(false);
const lines = ref<LyricLine[]>([]);
const selectedIndices = ref<number[]>([]);
const theme = ref<PosterThemeId>('glass');
const aspectRatio = ref<PosterAspectRatio>('3:4');
const showBrandWatermark = ref(true);
const includeTranslation = ref(true);
const showDateStamp = ref(true);

const song = computed(() => ui.lyricPosterSong);
const hasAnyTranslation = computed(() => lines.value.some((l) => Boolean(l.translation?.trim())));

const dragSheet = useDraggableSheet({
  scrollElRef: scrollRef,
  onDismiss: () => {
    ui.lyricPosterSong = null;
  },
});

const themes = computed<Array<{ id: PosterThemeId; label: string; sub: string }>>(() => [
  { id: 'glass', label: t('poster.themeGlass'), sub: '液态磨砂' },
  { id: 'vinyl', label: t('poster.themeVinyl'), sub: '经典黑胶' },
  { id: 'polaroid', label: t('poster.themePolaroid'), sub: '复古相纸' },
  { id: 'cinema', label: t('poster.themeCinema'), sub: '宽幅剧照' },
  { id: 'jewelcase', label: '透明CD盒', sub: '亚克力壳' },
  { id: 'ticket', label: '演出票根', sub: 'Live 撕边' },
]);

const aspectRatios: Array<{ id: PosterAspectRatio; label: string }> = [
  { id: '3:4', label: '3:4 卡片' },
  { id: '9:16', label: '9:16 壁纸' },
  { id: '1:1', label: '1:1 方图' },
];

const desktopPreviewAspectClass = computed(() => {
  if (aspectRatio.value === '9:16') return 'aspect-[9/16] max-w-[230px]';
  if (aspectRatio.value === '1:1') return 'aspect-square max-w-[292px]';
  return 'aspect-[1080/1520] max-w-[276px]';
});

const selectedItems = computed<PosterLyricItem[]>(() =>
  selectedIndices.value
    .slice()
    .sort((a, b) => a - b)
    .map((idx) => {
      const item = lines.value[idx];
      return {
        text: item?.text?.trim() || '',
        translation: item?.translation?.trim() || undefined,
      };
    })
    .filter((i) => Boolean(i.text)),
);

function pickDefaultLines(all: LyricLine[]) {
  if (!all.length) {
    selectedIndices.value = [];
    return;
  }
  const isCurrent =
    song.value && player.currentSong && song.value.hash === player.currentSong.hash;
  let anchor = 0;
  if (isCurrent && player.currentTimeMs > 0) {
    for (let i = 0; i < all.length; i += 1) {
      if (all[i].startMs <= player.currentTimeMs + 200) anchor = i;
      else break;
    }
  }
  const picks: number[] = [];
  for (let i = anchor; i < all.length && picks.length < 3; i += 1) {
    if (all[i].text.trim()) picks.push(i);
  }
  if (!picks.length) picks.push(0);
  selectedIndices.value = picks;
}

let previewSeq = 0;
let previewTimer: ReturnType<typeof setTimeout> | null = null;
let previewRaf = 0;
const mobilePreviewUrl = ref('');

function cancelScheduledPreview() {
  if (previewTimer) {
    clearTimeout(previewTimer);
    previewTimer = null;
  }
  if (previewRaf) {
    cancelAnimationFrame(previewRaf);
    previewRaf = 0;
  }
}

function buildRenderConfig(scale: number) {
  const s = song.value!;
  return {
    title: s.title,
    artist: s.artist,
    album: s.album,
    coverUrl: s.coverUrl,
    lines: selectedItems.value,
    theme: theme.value,
    aspectRatio: aspectRatio.value,
    showBrandWatermark: showBrandWatermark.value,
    fluidColors: player.palette.fluidColors,
    showTranslation: includeTranslation.value && hasAnyTranslation.value,
    showDateStamp: showDateStamp.value,
    locale: effectiveLocale.value,
    brandName: t('app.fullName'),
    brandSlogan: t('app.slogan'),
    scale,
  };
}

function schedulePreviewRender(delayMs = 16) {
  cancelScheduledPreview();
  if (!song.value) return;
  const runPaint = () => {
    previewRaf = requestAnimationFrame(async () => {
      previewRaf = 0;
      if (!song.value) return;
      const seq = ++previewSeq;
      try {
        if (!isDesktopViewport.value) {
          const dataUrl = await renderLyricPosterToDataUrl(buildRenderConfig(0.45));
          if (seq === previewSeq) {
            mobilePreviewUrl.value = dataUrl;
            previewReady.value = true;
          }
          return;
        }
        const canvas = previewCanvasRef.value;
        if (!canvas) return;
        await renderLyricPosterToCanvas(canvas, buildRenderConfig(0.42));
        if (seq === previewSeq) {
          previewReady.value = true;
        }
      } catch {
        // ignore preview error
      }
    });
  };
  if (delayMs <= 16) {
    runPaint();
  } else {
    previewTimer = setTimeout(() => {
      previewTimer = null;
      runPaint();
    }, delayMs);
  }
}

watch(
  () => ui.lyricPosterSong,
  async (s) => {
    cancelScheduledPreview();
    if (!s) {
      previewReady.value = false;
      mobilePreviewUrl.value = '';
      return;
    }
    dragSheet.reset();
    echoSystem.haptic('light');
    previewReady.value = false;
    mobilePreviewUrl.value = '';

    const isCurrent = Boolean(
      player.currentSong &&
        s.hash === player.currentSong.hash &&
        player.lyrics.lines.length > 0,
    );
    if (isCurrent) {
      lines.value = player.lyrics.lines.filter((l) => l.text.trim().length > 0);
      pickDefaultLines(lines.value);
      await nextTick();
      schedulePreviewRender(180);
      return;
    }

    loading.value = true;
    lines.value = [];
    selectedIndices.value = [];
    await nextTick();
    schedulePreviewRender(180);
    try {
      const parsed = await fetchLyricsForSong(s);
      if (ui.lyricPosterSong?.id !== s.id) return;
      lines.value = parsed.lines.filter((l) => l.text.trim().length > 0);
      pickDefaultLines(lines.value);
    } catch {
      lines.value = [];
    } finally {
      loading.value = false;
      if (ui.lyricPosterSong?.id === s.id) {
        schedulePreviewRender(16);
      }
    }
  },
  { immediate: true },
);

watch(
  () => [
    theme.value,
    aspectRatio.value,
    showBrandWatermark.value,
    selectedItems.value,
    includeTranslation.value,
    showDateStamp.value,
    effectiveLocale.value,
  ],
  () => {
    if (song.value && previewReady.value) {
      schedulePreviewRender(16);
    }
  },
  { deep: true },
);

onUnmounted(() => {
  cancelScheduledPreview();
});

function toggleLine(idx: number) {
  echoSystem.haptic('selection');
  const pos = selectedIndices.value.indexOf(idx);
  if (pos >= 0) {
    if (selectedIndices.value.length <= 1) return;
    selectedIndices.value = selectedIndices.value.filter((i) => i !== idx);
  } else if (selectedIndices.value.length >= 4) {
    selectedIndices.value = [...selectedIndices.value.slice(1), idx];
  } else {
    selectedIndices.value = [...selectedIndices.value, idx];
  }
}

async function handleSavePoster() {
  if (saving.value || !song.value) return;
  saving.value = true;
  echoSystem.haptic('medium');
  try {
    const dataUrl = await renderLyricPosterToDataUrl(buildRenderConfig(1));
    const ok = await echoSystem.saveImageToGallery(dataUrl, `MELUNE_${Date.now()}.png`);
    ui.showToast(ok ? t('poster.savedToast') : t('poster.saveFailed'));
  } catch {
    ui.showToast(t('poster.saveFailed'));
  } finally {
    saving.value = false;
  }
}

async function handleSharePoster() {
  if (sharing.value || !song.value) return;
  sharing.value = true;
  echoSystem.haptic('light');
  try {
    const dataUrl = await renderLyricPosterToDataUrl(buildRenderConfig(1));
    const res = await echoSystem.shareImage(dataUrl, `${song.value.title} · MELUNE`);
    if (!res.launched && res.message) {
      ui.showToast(res.message);
    }
  } catch {
    ui.showToast(t('poster.saveFailed'));
  } finally {
    sharing.value = false;
  }
}

const isDesktopViewport = ref(false);
function syncDesktopViewport() {
  if (typeof document === 'undefined' || typeof window === 'undefined') {
    isDesktopViewport.value = false;
    return;
  }
  isDesktopViewport.value =
    document.body.classList.contains('is-desktop-mode') && window.innerWidth >= 760;
}

watch(
  song,
  (s) => {
    if (s) syncDesktopViewport();
  },
  { immediate: true },
);
</script>

<template>
  <Teleport to="body">
    <Transition name="lg-modal" appear>
      <div
        v-if="song"
        class="fixed inset-0 z-[145] flex lg-scrim"
        :class="isDesktopViewport ? 'items-center justify-center p-6' : 'flex-col justify-end'"
        data-lyric-poster-modal
        @click="ui.lyricPosterSong = null"
      >
        <!-- ==================== DESKTOP STUDIO CARD ==================== -->
        <div
          v-if="isDesktopViewport"
          class="dt-popover w-full max-w-[820px] max-h-[88vh] rounded-[26px] flex flex-col overflow-hidden select-none shadow-2xl"
          data-lyric-poster-desktop-card
          @click.stop
        >
          <div class="flex items-center justify-between px-6 py-4 border-b border-[var(--hairline)] shrink-0">
            <div class="min-w-0 pr-3">
              <h2 class="text-[17px] font-bold tracking-tight text-[var(--text-primary)] truncate m-0">{{ t('poster.title') }}</h2>
              <p class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5 mb-0">{{ t('poster.sub') }}</p>
            </div>
            <button
              type="button"
              class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] border-0 flex items-center justify-center text-[var(--text-primary)] cursor-pointer transition-colors shrink-0"
              :aria-label="t('common.close')"
              @click="ui.lyricPosterSong = null"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </div>

          <div class="flex-1 min-h-0 grid grid-cols-12 gap-6 p-6 overflow-hidden">
            <!-- Left: Live Direct-Painted Poster Preview -->
            <div class="col-span-5 flex flex-col items-center justify-center rounded-[22px] bg-[var(--bg-subtle)]/50 p-4">
              <div
                class="relative w-full rounded-[18px] overflow-hidden shadow-2xl bg-[#0b1336] flex items-center justify-center ring-1 ring-black/10 transition-all duration-200"
                :class="desktopPreviewAspectClass"
              >
                <canvas
                  ref="previewCanvasRef"
                  class="w-full h-full block transition-opacity duration-200"
                  :class="previewReady ? 'opacity-100' : 'opacity-0'"
                />
                <div
                  v-if="!previewReady"
                  class="absolute inset-0 flex items-center justify-center text-[12px] text-white/60 pointer-events-none"
                >
                  {{ t('common.loading') }}
                </div>
              </div>
            </div>

            <!-- Right: 6 Visual Style Cards + Crisp 2-Row Controls + Lyric Picker -->
            <div class="col-span-7 min-h-0 flex flex-col gap-3">
              <div class="grid grid-cols-3 gap-2 shrink-0" data-poster-theme-rail>
                <button
                  v-for="item in themes"
                  :key="item.id"
                  type="button"
                  class="poster-style-card"
                  :class="{ 'is-active': theme === item.id }"
                  data-poster-theme-card
                  @click="echoSystem.haptic('selection'); theme = item.id"
                >
                  <span class="poster-mini-thumb" :class="`is-${item.id}`" aria-hidden="true">
                    <span class="poster-mini-core" />
                  </span>
                  <span class="min-w-0 text-left">
                    <span class="block text-[12px] font-bold text-[var(--text-primary)] truncate leading-tight">{{ item.label }}</span>
                    <span class="block text-[10px] text-[var(--text-tertiary)] truncate mt-0.5">{{ item.sub }}</span>
                  </span>
                </button>
              </div>

              <!-- Row 1: Segmented Aspect Ratio Switcher (Zero Black Pills!) -->
              <div class="grid grid-cols-3 p-1 rounded-[12px] bg-[var(--bg-subtle)] shrink-0">
                <button
                  v-for="ar in aspectRatios"
                  :key="ar.id"
                  type="button"
                  class="h-7.5 rounded-[9px] text-[12px] font-semibold border-0 transition-colors cursor-pointer"
                  :class="
                    aspectRatio === ar.id
                      ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs'
                      : 'bg-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)]'
                  "
                  data-poster-ratio-btn
                  @click="echoSystem.haptic('selection'); aspectRatio = ar.id"
                >
                  {{ ar.label }}
                </button>
              </div>

              <!-- Row 2: Compact Studio Toggles + Picked Count -->
              <div class="flex items-center gap-1.5 shrink-0">
                <button
                  v-if="hasAnyTranslation"
                  type="button"
                  class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 transition-colors cursor-pointer"
                  :class="includeTranslation ? 'bg-[var(--accent-dim)] am-accent-text' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                  @click="echoSystem.haptic('selection'); includeTranslation = !includeTranslation"
                >
                  <Icon :icon="iconLanguage" class="w-3.5 h-3.5" />
                  <span>{{ t('poster.optTranslation') }}</span>
                </button>

                <button
                  type="button"
                  class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 transition-colors cursor-pointer"
                  :class="showDateStamp ? 'bg-[var(--accent-dim)] am-accent-text' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                  @click="echoSystem.haptic('selection'); showDateStamp = !showDateStamp"
                >
                  <Icon :icon="iconCalendar" class="w-3.5 h-3.5" />
                  <span>{{ t('poster.optDate') }}</span>
                </button>

                <button
                  type="button"
                  class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 transition-colors cursor-pointer"
                  :class="showBrandWatermark ? 'bg-[var(--accent-dim)] am-accent-text' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                  @click="echoSystem.haptic('selection'); showBrandWatermark = !showBrandWatermark"
                >
                  <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
                  <span>弥音角标</span>
                </button>

                <span class="ml-auto text-[11px] text-[var(--text-tertiary)] tabular-nums whitespace-nowrap">
                  {{ t('poster.pickedCount', { count: selectedIndices.length }) }}
                </span>
              </div>

              <div class="flex-1 min-h-0 flex flex-col">
                <div v-if="loading" class="py-10 text-center text-[13px] text-[var(--text-secondary)]">
                  {{ t('poster.loading') }}
                </div>
                <div v-else-if="!lines.length" class="py-8 text-center text-[12.5px] text-[var(--text-secondary)]">
                  {{ t('poster.noLyrics') }}
                </div>
                <div v-else class="flex-1 dt-scroll space-y-1.5 pr-2">
                  <button
                    v-for="(line, idx) in lines"
                    :key="`${line.startMs}-${idx}`"
                    type="button"
                    class="w-full px-3 py-2 rounded-xl text-left text-[13px] border-0 flex items-center justify-between gap-2 transition-colors cursor-pointer"
                    :class="
                      selectedIndices.includes(idx)
                        ? 'bg-[var(--accent-dim)] text-[var(--text-primary)] font-semibold'
                        : 'bg-[var(--bg-subtle)]/55 hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)]'
                    "
                    @click="toggleLine(idx)"
                  >
                    <span class="truncate">{{ line.text }}</span>
                    <Icon
                      v-if="selectedIndices.includes(idx)"
                      :icon="iconCheck"
                      class="w-4 h-4 am-accent-text shrink-0"
                    />
                  </button>
                </div>
              </div>

              <div class="grid grid-cols-2 gap-2.5 pt-2 border-t border-[var(--hairline)] shrink-0">
                <button
                  type="button"
                  class="dt-spring-press h-10 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13.5px] font-semibold border-0 flex items-center justify-center gap-1.5 cursor-pointer"
                  :disabled="saving"
                  @click="handleSavePoster"
                >
                  <Icon :icon="iconDownload" class="w-4 h-4 shrink-0" />
                  <span class="truncate">{{ saving ? t('poster.saving') : t('poster.save') }}</span>
                </button>
                <button
                  type="button"
                  class="dt-spring-press h-10 rounded-full bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] text-[13.5px] font-semibold border-0 flex items-center justify-center gap-1.5 cursor-pointer"
                  :disabled="sharing"
                  @click="handleSharePoster"
                >
                  <Icon :icon="iconShare" class="w-4 h-4 shrink-0" />
                  <span class="truncate">{{ sharing ? t('poster.sharing') : t('poster.share') }}</span>
                </button>
              </div>
            </div>
          </div>
        </div>

        <!-- ==================== MOBILE DRAGGABLE STUDIO SHEET (ZERO PREVIEW CLIPPING!) ==================== -->
        <div v-else class="lg-sheet-slide" @click.stop>
          <div
            :ref="dragSheet.setSheetEl"
            class="lg-sheet-panel w-full h-[90vh] max-h-[90vh] rounded-t-[28px] flex flex-col overflow-hidden"
            :style="dragSheet.sheetStyle.value"
          >
            <!-- Draggable Header -->
            <div
              class="shrink-0 touch-none select-none"
              @touchstart="dragSheet.onHandleTouchStart"
              @touchmove="dragSheet.onHandleTouchMove"
              @touchend="dragSheet.onHandleTouchEnd"
              @touchcancel="dragSheet.onHandleTouchEnd"
            >
              <div class="pt-2.5 pb-1 flex justify-center">
                <div class="w-11 h-1.5 rounded-full bg-[var(--text-tertiary)]/55" />
              </div>
              <div class="flex items-center justify-between px-5 pt-0.5 pb-2.5 am-hairline-b">
                <div class="min-w-0 pr-2">
                  <h2 class="text-[17px] font-bold tracking-tight text-[var(--text-primary)] truncate m-0">{{ t('poster.title') }}</h2>
                  <p class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5 mb-0">{{ t('poster.sub') }}</p>
                </div>
                <button
                  type="button"
                  class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] am-tap shrink-0"
                  @click="ui.lyricPosterSong = null"
                >
                  <Icon :icon="iconX" class="w-4 h-4" />
                </button>
              </div>
            </div>

            <!-- Fixed Non-Scrolling Poster Preview Stage (all 4 corners ALWAYS intact!) -->
            <div
              class="shrink-0 px-5 py-3 bg-[var(--bg-subtle)]/45 am-hairline-b flex items-center justify-center"
              style="height: clamp(220px, 34vh, 320px); contain: layout paint; transform: translateZ(0);"
              data-mobile-poster-preview-box
            >
              <img
                v-if="mobilePreviewUrl"
                :src="mobilePreviewUrl"
                :alt="song.title"
                draggable="false"
                class="max-h-full max-w-full w-auto h-full block object-contain rounded-[16px] shadow-xl transition-opacity duration-200"
                :class="previewReady ? 'opacity-100' : 'opacity-0'"
                data-mobile-poster-preview-img
              />
              <div
                v-else
                class="w-[170px] h-full rounded-[16px] bg-[#12172a] flex items-center justify-center text-[12px] text-white/60"
              >
                {{ t('common.loading') }}
              </div>
            </div>

            <!-- Scrollable Controls & Lyric Picker -->
            <div
              ref="scrollRef"
              class="flex-1 min-h-0 am-scroll px-4 pt-3 pb-3 space-y-3"
              @touchstart.passive="dragSheet.onBodyTouchStart"
              @touchmove="dragSheet.onBodyTouchMove"
              @touchend.passive="dragSheet.onBodyTouchEnd"
              @touchcancel.passive="dragSheet.onBodyTouchEnd"
            >
              <!-- 6 Curated Visual Thumbnail Cards -->
              <div class="flex items-center gap-2 overflow-x-auto no-scrollbar pb-0.5 -mx-1 px-1" data-poster-theme-rail>
                <button
                  v-for="item in themes"
                  :key="item.id"
                  type="button"
                  class="poster-style-tile am-tap"
                  :class="{ 'is-active': theme === item.id }"
                  data-poster-theme-card
                  @click="echoSystem.haptic('selection'); theme = item.id"
                >
                  <span class="poster-mini-thumb" :class="`is-${item.id}`" aria-hidden="true">
                    <span class="poster-mini-core" />
                  </span>
                  <span class="text-[11px] font-semibold truncate max-w-full leading-tight" :class="theme === item.id ? 'am-accent-text font-bold' : 'text-[var(--text-secondary)]'">
                    {{ item.label }}
                  </span>
                </button>
              </div>

              <!-- Row 1: Full-Width 3-Segment Ratio Switcher (Zero Black Pills!) -->
              <div class="grid grid-cols-3 p-1 rounded-[12px] bg-[var(--bg-subtle)]">
                <button
                  v-for="ar in aspectRatios"
                  :key="ar.id"
                  type="button"
                  class="h-7.5 rounded-[9px] text-[12px] font-semibold border-0 transition-colors am-tap"
                  :class="
                    aspectRatio === ar.id
                      ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs'
                      : 'bg-transparent text-[var(--text-secondary)]'
                  "
                  data-poster-ratio-btn
                  @click="echoSystem.haptic('selection'); aspectRatio = ar.id"
                >
                  {{ ar.label }}
                </button>
              </div>

              <!-- Row 2: Crisp Single-Row Studio Toggles + Picked Count -->
              <div class="flex items-center justify-between gap-2">
                <div class="flex items-center gap-1.5 overflow-x-auto no-scrollbar">
                  <button
                    v-if="hasAnyTranslation"
                    type="button"
                    class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 shrink-0 transition-colors am-tap"
                    :class="includeTranslation ? 'bg-[var(--accent-dim)] am-accent-text' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                    @click="echoSystem.haptic('selection'); includeTranslation = !includeTranslation"
                  >
                    <Icon :icon="iconLanguage" class="w-3.5 h-3.5" />
                    <span>{{ t('poster.optTranslation') }}</span>
                  </button>

                  <button
                    type="button"
                    class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 shrink-0 transition-colors am-tap"
                    :class="showDateStamp ? 'bg-[var(--accent-dim)] am-accent-text' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                    @click="echoSystem.haptic('selection'); showDateStamp = !showDateStamp"
                  >
                    <Icon :icon="iconCalendar" class="w-3.5 h-3.5" />
                    <span>{{ t('poster.optDate') }}</span>
                  </button>

                  <button
                    type="button"
                    class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 shrink-0 transition-colors am-tap"
                    :class="showBrandWatermark ? 'bg-[var(--accent-dim)] am-accent-text' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                    @click="echoSystem.haptic('selection'); showBrandWatermark = !showBrandWatermark"
                  >
                    <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
                    <span>弥音角标</span>
                  </button>
                </div>

                <span class="text-[11px] text-[var(--text-tertiary)] tabular-nums shrink-0 whitespace-nowrap">
                  {{ t('poster.pickedCount', { count: selectedIndices.length }) }}
                </span>
              </div>

              <!-- Lyric Line Picker -->
              <div class="space-y-1.5">
                <div v-if="loading" class="py-6 text-center text-[13px] text-[var(--text-secondary)]">
                  {{ t('poster.loading') }}
                </div>
                <div v-else-if="!lines.length" class="py-4 text-center text-[12px] text-[var(--text-secondary)]">
                  {{ t('poster.noLyrics') }}
                </div>
                <template v-else>
                  <button
                    v-for="(line, idx) in lines"
                    :key="`${line.startMs}-${idx}`"
                    type="button"
                    class="w-full px-3 py-2 rounded-xl text-left text-[13px] border-0 flex items-center justify-between gap-2 transition-colors"
                    :class="
                      selectedIndices.includes(idx)
                        ? 'bg-[var(--accent-dim)] text-[var(--text-primary)] font-semibold'
                        : 'bg-[var(--bg-card)] text-[var(--text-secondary)]'
                    "
                    @click="toggleLine(idx)"
                  >
                    <span class="truncate">{{ line.text }}</span>
                    <Icon
                      v-if="selectedIndices.includes(idx)"
                      :icon="iconCheck"
                      class="w-4 h-4 am-accent-text shrink-0"
                    />
                  </button>
                </template>
              </div>
            </div>

            <!-- Footer Actions -->
            <div class="shrink-0 px-5 pt-2.5 pb-[calc(var(--safe-bottom)+14px)] am-hairline-t grid grid-cols-2 gap-2.5">
              <button
                type="button"
                class="h-11 rounded-[14px] am-accent-bg text-[var(--accent-fg)] text-[14px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap"
                :disabled="saving"
                @click="handleSavePoster"
              >
                <Icon :icon="iconDownload" class="w-4.5 h-4.5 shrink-0" />
                <span class="truncate">{{ saving ? t('poster.saving') : t('poster.save') }}</span>
              </button>
              <button
                type="button"
                class="h-11 rounded-[14px] bg-[var(--bg-card)] text-[var(--text-primary)] text-[14px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap shadow-xs"
                :disabled="sharing"
                @click="handleSharePoster"
              >
                <Icon :icon="iconShare" class="w-4.5 h-4.5 am-accent-text shrink-0" />
                <span class="truncate">{{ sharing ? t('poster.sharing') : t('poster.share') }}</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
/* Desktop horizontal compact style card */
.poster-style-card {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 6px 8px;
  border-radius: 13px;
  border: 1.5px solid var(--hairline);
  background: var(--bg-subtle);
  cursor: pointer;
  transition: border-color 160ms ease, background-color 160ms ease, transform 160ms ease;
}

.poster-style-card:hover {
  background: var(--dt-hover-row);
}

.poster-style-card.is-active {
  border-color: var(--accent);
  background: var(--accent-dim);
}

/* Mobile vertical miniature style tile */
.poster-style-tile {
  width: 68px;
  flex-shrink: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 5px;
  padding: 6px 4px;
  border-radius: 14px;
  border: 1.5px solid transparent;
  background: var(--bg-subtle);
  cursor: pointer;
  transition: border-color 160ms ease, background-color 160ms ease;
}

.poster-style-tile.is-active {
  border-color: var(--accent);
  background: var(--accent-dim);
}

/* Miniature pure-CSS visual theme thumbnails */
.poster-mini-thumb {
  position: relative;
  width: 32px;
  height: 40px;
  border-radius: 7px;
  overflow: hidden;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.16);
}

.poster-mini-thumb.is-glass {
  background: linear-gradient(145deg, #4b74e0 0%, #1d2d6c 55%, #0c122e 100%);
}
.poster-mini-thumb.is-glass .poster-mini-core {
  width: 22px;
  height: 28px;
  border-radius: 5px;
  background: rgba(255, 255, 255, 0.22);
  border: 1px solid rgba(255, 255, 255, 0.42);
}

.poster-mini-thumb.is-vinyl {
  background: linear-gradient(160deg, #1d1f29 0%, #090a0f 100%);
}
.poster-mini-thumb.is-vinyl .poster-mini-core {
  width: 22px;
  height: 22px;
  border-radius: 999px;
  background: radial-gradient(circle, #5b8cff 0%, #5b8cff 32%, #13151c 34%, #2d303d 68%, #0f1015 100%);
  border: 1px solid rgba(255, 255, 255, 0.24);
}

.poster-mini-thumb.is-polaroid {
  background: #ede8dc;
  box-shadow: inset 0 0 0 1px rgba(24, 22, 18, 0.12);
}
.poster-mini-thumb.is-polaroid .poster-mini-core {
  width: 22px;
  height: 26px;
  border-radius: 3px;
  background: #ffffff;
  border-top: 15px solid #4c6496;
  border-left: 3px solid #ffffff;
  border-right: 3px solid #ffffff;
  border-bottom: 7px solid #ffffff;
  box-shadow: 0 2px 5px rgba(0, 0, 0, 0.14);
}

.poster-mini-thumb.is-cinema {
  background: #080a12;
}
.poster-mini-thumb.is-cinema .poster-mini-core {
  width: 24px;
  height: 15px;
  border-radius: 2px;
  background: linear-gradient(135deg, #d97706 0%, #4b2d1b 100%);
  box-shadow: 0 6px 0 -1px rgba(255, 255, 255, 0.72), 0 10px 0 -2px rgba(230, 211, 156, 0.72);
  transform: translateY(-4px);
}

.poster-mini-thumb.is-jewelcase {
  background: linear-gradient(150deg, #1b2848 0%, #0a0c14 100%);
}
.poster-mini-thumb.is-jewelcase .poster-mini-core {
  width: 24px;
  height: 21px;
  border-radius: 3px;
  background: linear-gradient(135deg, rgba(255, 255, 255, 0.36) 0%, #38bdf8 48%, #1e3a8a 100%);
  border-left: 4px solid rgba(255, 255, 255, 0.32);
  border-top: 1px solid rgba(255, 255, 255, 0.5);
  border-right: 1px solid rgba(255, 255, 255, 0.4);
  border-bottom: 1px solid rgba(255, 255, 255, 0.4);
}

.poster-mini-thumb.is-ticket {
  background: linear-gradient(155deg, #2d3c74 0%, #141724 100%);
}
.poster-mini-thumb.is-ticket .poster-mini-core {
  width: 22px;
  height: 28px;
  border-radius: 4px;
  border: 1px dashed rgba(255, 255, 255, 0.55);
  background: linear-gradient(180deg, rgba(139, 92, 246, 0.45) 0%, rgba(139, 92, 246, 0.45) 48%, rgba(255, 255, 255, 0.08) 52%);
}
</style>
