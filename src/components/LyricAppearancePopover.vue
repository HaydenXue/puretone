<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconDots from '@iconify/icons-tabler/dots';
import iconLanguage from '@iconify/icons-tabler/language';
import iconPhoto from '@iconify/icons-tabler/photo';
import iconRotateClockwise from '@iconify/icons-tabler/rotate-clockwise';
import iconTypography from '@iconify/icons-tabler/typography';
import {
  useSettingsStore,
  type LyricAlignMode,
  type LyricFontFamily,
  type LyricFontSize,
  type LyricHighlightColor,
  type LyricLineSpacing,
} from '@/stores/settings';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { LYRIC_SOURCE_OPTIONS, type LyricSourceId } from '@/services/playback/multiLyricSources';
import { echoSystem } from '@/native/echoSystem';

const props = withDefaults(
  defineProps<{
    open: boolean;
    /** 'stage' = desktop immersive glass popover; 'inspector' = compact right-panel popover; 'mobile' = bottom half-sheet */
    variant?: 'stage' | 'mobile' | 'inspector';
  }>(),
  {
    variant: 'stage',
  },
);

const emit = defineEmits<{
  close: [];
}>();

const settings = useSettingsStore();
const player = usePlayerStore();
const ui = useUiStore();
const { t } = useI18n();

// Secondary typography/appearance section starts COLLAPSED by default so practical tools stay front & center!
const showTypographyFold = ref(false);

watch(
  () => props.open,
  (isOpen) => {
    if (!isOpen) {
      showTypographyFold.value = false;
    }
  },
);

const isMobileSheet = computed(() => props.variant === 'mobile');
const isInspectorVariant = computed(() => props.variant === 'inspector');

const currentTrackKey = computed(() => {
  const s = player.currentSong;
  return s ? (s.hash ? s.hash.toLowerCase() : s.id) : '';
});

const currentOffsetMs = computed(() =>
  currentTrackKey.value ? settings.getLyricOffset(currentTrackKey.value) : 0,
);

const currentOffsetLabel = computed(() => {
  const sec = currentOffsetMs.value / 1000;
  if (Math.abs(sec) < 0.01) return '0.0s';
  return `${sec > 0 ? '+' : ''}${sec.toFixed(1)}s`;
});

const selectedLyricSource = computed<LyricSourceId>(() =>
  currentTrackKey.value ? (settings.getLyricSourcePref(currentTrackKey.value) as LyricSourceId) : 'auto',
);

function nudgeOffset(deltaMs: number) {
  if (!currentTrackKey.value) return;
  echoSystem.haptic('selection');
  const next = settings.adjustLyricOffset(currentTrackKey.value, deltaMs);
  ui.showToast(`歌词偏移：${next >= 0 ? '+' : ''}${(next / 1000).toFixed(1)}s`);
}

function resetOffset() {
  if (!currentTrackKey.value) return;
  echoSystem.haptic('light');
  settings.resetLyricOffset(currentTrackKey.value);
  ui.showToast('已重置本曲歌词偏移');
}

function chooseLyricSource(src: LyricSourceId) {
  echoSystem.haptic('selection');
  void player.switchLyricSource(src);
  const opt = LYRIC_SOURCE_OPTIONS.find((o) => o.id === src);
  ui.showToast(`已切换歌词源：${opt?.label || src}`);
}

function toggleTranslation() {
  echoSystem.haptic('selection');
  settings.showTranslation = !settings.showTranslation;
}

function toggleRomanization() {
  echoSystem.haptic('selection');
  settings.showRomanization = !settings.showRomanization;
}

function openLyricPoster() {
  if (!player.currentSong) return;
  echoSystem.haptic('light');
  ui.lyricPosterSong = player.currentSong;
  emit('close');
}

function openSongActionsFromTools() {
  if (!player.currentSong) return;
  echoSystem.haptic('light');
  emit('close');
  ui.openSongActions(player.currentSong);
}

const sizeOptions = computed<Array<{ id: LyricFontSize; label: string }>>(() => [
  { id: 'standard', label: t('lyrics.sizeStandard') },
  { id: 'large', label: t('lyrics.sizeLarge') },
  { id: 'xlarge', label: t('lyrics.sizeXLarge') },
]);

const fontOptions = computed<Array<{ id: LyricFontFamily; label: string }>>(() => [
  { id: 'system', label: t('desktop.settings.fontSystem') },
  { id: 'pingfang', label: t('desktop.settings.fontPingfang') },
  { id: 'source-han', label: t('desktop.settings.fontSourceHan') },
  { id: 'lxgw', label: t('desktop.settings.fontLxgw') },
]);

const colorOptions = computed<Array<{ id: LyricHighlightColor; label: string; swatch: string }>>(() => [
  { id: 'white', label: t('lyrics.colorWhite'), swatch: '#ffffff' },
  { id: 'accent', label: t('lyrics.colorAccent'), swatch: 'linear-gradient(135deg, #6b96ff, #ff375f)' },
  { id: 'gold', label: t('lyrics.colorGold'), swatch: '#ffd60a' },
  { id: 'cyan', label: t('lyrics.colorCyan'), swatch: '#64d2ff' },
]);

const spacingOptions = computed<Array<{ id: LyricLineSpacing; label: string }>>(() => [
  { id: 'compact', label: t('lyrics.spacingCompact') },
  { id: 'normal', label: t('lyrics.spacingNormal') },
  { id: 'relaxed', label: t('lyrics.spacingRelaxed') },
]);

const alignOptions = computed<Array<{ id: LyricAlignMode; label: string }>>(() => [
  { id: 'auto', label: t('lyrics.alignAuto') },
  { id: 'center', label: t('lyrics.alignCenter') },
  { id: 'left', label: t('lyrics.alignLeft') },
]);

const typographySummary = computed(() => {
  const sizeLabel = sizeOptions.value.find((o) => o.id === settings.lyricFontSize)?.label || t('lyrics.sizeStandard');
  const alignLabel = alignOptions.value.find((o) => o.id === settings.lyricAlign)?.label || t('lyrics.alignAuto');
  return `${sizeLabel} · ${alignLabel}`;
});

function pick<T>(setter: (v: T) => void, val: T) {
  echoSystem.haptic('selection');
  setter(val);
}

function toggleTypographyFold() {
  echoSystem.haptic('selection');
  showTypographyFold.value = !showTypographyFold.value;
}

function resetAppearance() {
  echoSystem.haptic('light');
  settings.lyricFontSize = 'standard';
  settings.lyricFontFamily = 'system';
  settings.lyricHighlightColor = 'white';
  settings.lyricLineSpacing = 'normal';
  settings.lyricAlign = 'auto';
  settings.lyricDepthBlur = true;
}
</script>

<template>
  <Transition :name="isMobileSheet ? 'lyric-sheet-up' : 'dt-popover'">
    <div
      v-if="props.open"
      class="lyric-crystal-surface text-white select-none"
      :class="
        isMobileSheet
          ? 'lyric-appearance-sheet fixed inset-x-0 bottom-0 z-[55] rounded-t-[28px] px-4 pt-2.5 pb-[calc(var(--safe-bottom)+18px)]'
          : isInspectorVariant
            ? 'lyric-appearance-popover w-[280px] rounded-[22px] p-3.5'
            : 'lyric-appearance-popover w-[316px] rounded-[22px] p-4'
      "
      data-lyric-appearance-popover
      :data-lyric-appearance-half-sheet="isMobileSheet ? '' : undefined"
      @click.stop
      @mousedown.stop
      @touchstart.stop
    >
      <!-- Mobile Half-Sheet Grabber -->
      <div v-if="isMobileSheet" class="w-10 h-1 rounded-full bg-white/28 mx-auto mb-2.5" aria-hidden="true" />

      <!-- Unified Clean Header -->
      <div class="flex items-center justify-between gap-2 pb-2.5 mb-3 border-b border-white/[0.11]">
        <div class="flex items-center gap-2 min-w-0">
          <span class="text-[14.5px] font-bold tracking-tight text-white/96 truncate">歌词工具</span>
          <span
            v-if="currentOffsetMs !== 0"
            class="px-2 py-0.5 rounded-full bg-[#ffd60a]/16 text-[#ffd60a] text-[10.5px] font-bold tabular-nums shrink-0"
          >
            {{ currentOffsetLabel }}
          </span>
        </div>
        <button
          type="button"
          class="h-7 px-3.5 rounded-full border-0 bg-white/14 hover:bg-white/22 text-white/92 text-[12px] font-semibold inline-flex items-center justify-center cursor-pointer transition-colors am-tap shrink-0"
          :aria-label="t('common.done')"
          @click="emit('close')"
        >
          {{ t('common.done') }}
        </button>
      </div>

      <div
        class="space-y-3.5 overflow-y-auto am-scroll"
        :class="isMobileSheet ? 'max-h-[48vh] pr-0.5' : 'max-h-[66vh] pr-0.5'"
      >
        <!-- PRIMARY 1: Quick Practical Pills (Translation / Romanization / Lyric Poster / Mobile Song Actions) -->
        <div
          v-if="player.currentSong"
          class="flex flex-wrap items-center gap-1.5"
          data-lyric-quick-toggles
        >
          <button
            v-if="player.lyrics.hasTranslation || settings.showTranslation"
            type="button"
            class="lyric-pill-btn h-8 px-3 rounded-full border-0 text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer transition-all am-tap"
            :class="settings.showTranslation ? 'is-active' : ''"
            data-lyric-tools-trans-btn
            @click="toggleTranslation"
          >
            <Icon :icon="iconLanguage" class="w-3.5 h-3.5 shrink-0" />
            <span>翻译</span>
          </button>

          <button
            v-if="player.lyrics.hasRomanization"
            type="button"
            class="lyric-pill-btn h-8 px-3 rounded-full border-0 text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer transition-all am-tap"
            :class="settings.showRomanization ? 'is-active' : ''"
            data-lyric-tools-roma-btn
            @click="toggleRomanization"
          >
            <span class="text-[11px] font-extrabold leading-none">音</span>
            <span>罗马音</span>
          </button>

          <button
            type="button"
            class="lyric-pill-btn h-8 px-3 rounded-full border-0 text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer transition-all am-tap"
            data-lyric-tools-poster-btn
            @click="openLyricPoster"
          >
            <Icon :icon="iconPhoto" class="w-3.5 h-3.5 shrink-0" />
            <span>歌词海报</span>
          </button>

          <button
            v-if="isMobileSheet"
            type="button"
            class="lyric-pill-btn h-8 px-3 rounded-full border-0 text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer transition-all am-tap"
            data-lyric-tools-actions-btn
            @click="openSongActionsFromTools"
          >
            <Icon :icon="iconDots" class="w-3.5 h-3.5 shrink-0" />
            <span>歌曲操作</span>
          </button>
        </div>

        <!-- PRIMARY 2: Per-Track Lyric Timing Offset Capsule -->
        <div v-if="currentTrackKey" class="space-y-1.5" data-lyric-offset-controls>
          <div class="flex items-center justify-between px-0.5 text-[11.5px] font-semibold text-white/64">
            <span>歌词时间轴微调</span>
            <span
              class="tabular-nums text-[11.5px]"
              :class="currentOffsetMs !== 0 ? 'text-[#ffd60a] font-bold' : 'text-white/75'"
            >
              {{ currentOffsetLabel }}
            </span>
          </div>
          <div class="lyric-capsule-track grid grid-cols-5 gap-0.5 p-1 rounded-full">
            <button
              type="button"
              class="lyric-capsule-item h-7.5 rounded-full border-0 text-[11.5px] font-semibold tabular-nums cursor-pointer am-tap"
              @click="nudgeOffset(-500)"
            >
              -0.5s
            </button>
            <button
              type="button"
              class="lyric-capsule-item h-7.5 rounded-full border-0 text-[11.5px] font-semibold tabular-nums cursor-pointer am-tap"
              @click="nudgeOffset(-200)"
            >
              -0.2s
            </button>
            <button
              type="button"
              class="h-7.5 rounded-full border-0 text-[11px] font-bold tabular-nums cursor-pointer transition-colors am-tap px-1 truncate"
              :class="
                currentOffsetMs !== 0
                  ? 'bg-white text-[#10131e] shadow-sm'
                  : 'bg-white/14 text-white/92 hover:bg-white/22'
              "
              :title="t('lyrics.offsetReset')"
              @click="resetOffset"
            >
              {{ currentOffsetMs !== 0 ? `${currentOffsetLabel} 重置` : '0.0s 重置' }}
            </button>
            <button
              type="button"
              class="lyric-capsule-item h-7.5 rounded-full border-0 text-[11.5px] font-semibold tabular-nums cursor-pointer am-tap"
              @click="nudgeOffset(200)"
            >
              +0.2s
            </button>
            <button
              type="button"
              class="lyric-capsule-item h-7.5 rounded-full border-0 text-[11.5px] font-semibold tabular-nums cursor-pointer am-tap"
              @click="nudgeOffset(500)"
            >
              +0.5s
            </button>
          </div>
        </div>

        <!-- PRIMARY 3: Single-Track Remembered Lyric Source Switcher -->
        <div v-if="currentTrackKey" class="space-y-1.5" data-lyric-source-switcher>
          <div class="flex items-center justify-between px-0.5 text-[11.5px] font-semibold text-white/64">
            <span>歌词源切换</span>
            <span class="text-[10.5px] text-white/48 font-medium">{{ t('lyrics.sourcePerTrack') }}</span>
          </div>
          <div class="flex flex-wrap gap-1.5">
            <button
              v-for="src in LYRIC_SOURCE_OPTIONS"
              :key="src.id"
              type="button"
              class="lyric-pill-btn h-7.5 px-3 rounded-full border-0 text-[11.5px] font-semibold cursor-pointer transition-all am-tap"
              :class="selectedLyricSource === src.id ? 'is-active' : ''"
              :data-lyric-source-opt="src.id"
              @click="chooseLyricSource(src.id)"
            >
              {{ src.label }}
            </button>
          </div>
        </div>

        <!-- SECONDARY (COLLAPSED BY DEFAULT): Typography & Visual Appearance Accordion -->
        <div class="pt-1 border-t border-white/[0.10]">
          <button
            type="button"
            class="w-full h-9.5 px-3 rounded-full border-0 bg-white/[0.08] hover:bg-white/[0.13] text-white flex items-center justify-between gap-2 cursor-pointer transition-colors am-tap"
            :aria-expanded="showTypographyFold"
            data-lyric-typography-toggle
            @click="toggleTypographyFold"
          >
            <span class="inline-flex items-center gap-2 text-[12.5px] font-semibold text-white/92 min-w-0">
              <Icon :icon="iconTypography" class="w-4 h-4 text-white/75 shrink-0" />
              <span class="truncate">字体与排版样式</span>
            </span>
            <span class="inline-flex items-center gap-1.5 shrink-0">
              <span class="px-2 py-0.5 rounded-full bg-white/12 text-[10.5px] font-medium text-white/78">
                {{ typographySummary }}
              </span>
              <Icon
                :icon="iconChevronDown"
                class="w-3.5 h-3.5 text-white/68 transition-transform duration-200"
                :class="showTypographyFold ? 'rotate-180' : ''"
              />
            </span>
          </button>

          <div v-if="showTypographyFold" class="mt-3 space-y-3" data-lyric-typography-panel>
            <!-- Font Size -->
            <div class="space-y-1.5">
              <div class="px-0.5 text-[11px] font-semibold text-white/60">{{ t('lyrics.sizeLabel') }}</div>
              <div class="lyric-capsule-track grid grid-cols-3 gap-0.5 p-1 rounded-full">
                <button
                  v-for="opt in sizeOptions"
                  :key="opt.id"
                  type="button"
                  class="lyric-capsule-item h-7 rounded-full border-0 text-[11.5px] font-semibold cursor-pointer transition-all am-tap"
                  :class="settings.lyricFontSize === opt.id ? 'is-active' : ''"
                  :data-lyric-size-opt="opt.id"
                  @click="pick((v) => (settings.lyricFontSize = v), opt.id)"
                >
                  {{ opt.label }}
                </button>
              </div>
            </div>

            <!-- Font Family -->
            <div class="space-y-1.5">
              <div class="px-0.5 text-[11px] font-semibold text-white/60">{{ t('lyrics.fontLabel') }}</div>
              <div class="lyric-capsule-track grid grid-cols-4 gap-0.5 p-1 rounded-full">
                <button
                  v-for="opt in fontOptions"
                  :key="opt.id"
                  type="button"
                  class="lyric-capsule-item h-7 rounded-full border-0 text-[11px] font-semibold cursor-pointer transition-all am-tap truncate px-1.5"
                  :class="settings.lyricFontFamily === opt.id ? 'is-active' : ''"
                  :data-lyric-font-opt="opt.id"
                  @click="pick((v) => (settings.lyricFontFamily = v), opt.id)"
                >
                  {{ opt.label }}
                </button>
              </div>
            </div>

            <!-- Line Spacing -->
            <div class="space-y-1.5">
              <div class="px-0.5 text-[11px] font-semibold text-white/60">{{ t('lyrics.spacingLabel') }}</div>
              <div class="lyric-capsule-track grid grid-cols-3 gap-0.5 p-1 rounded-full">
                <button
                  v-for="opt in spacingOptions"
                  :key="opt.id"
                  type="button"
                  class="lyric-capsule-item h-7 rounded-full border-0 text-[11.5px] font-semibold cursor-pointer transition-all am-tap"
                  :class="settings.lyricLineSpacing === opt.id ? 'is-active' : ''"
                  :data-lyric-spacing-opt="opt.id"
                  @click="pick((v) => (settings.lyricLineSpacing = v), opt.id)"
                >
                  {{ opt.label }}
                </button>
              </div>
            </div>

            <!-- Alignment -->
            <div class="space-y-1.5">
              <div class="px-0.5 text-[11px] font-semibold text-white/60">{{ t('lyrics.alignLabel') }}</div>
              <div class="lyric-capsule-track grid grid-cols-3 gap-0.5 p-1 rounded-full">
                <button
                  v-for="opt in alignOptions"
                  :key="opt.id"
                  type="button"
                  class="lyric-capsule-item h-7 rounded-full border-0 text-[11.5px] font-semibold cursor-pointer transition-all am-tap"
                  :class="settings.lyricAlign === opt.id ? 'is-active' : ''"
                  :data-lyric-align-opt="opt.id"
                  @click="pick((v) => (settings.lyricAlign = v), opt.id)"
                >
                  {{ opt.label }}
                </button>
              </div>
            </div>

            <!-- Highlight Color Swatches -->
            <div class="space-y-1.5">
              <div class="px-0.5 text-[11px] font-semibold text-white/60">{{ t('lyrics.colorLabel') }}</div>
              <div class="flex flex-wrap gap-1.5">
                <button
                  v-for="opt in colorOptions"
                  :key="opt.id"
                  type="button"
                  class="lyric-pill-btn h-7.5 px-2.5 rounded-full border-0 text-[11.5px] font-semibold cursor-pointer transition-all am-tap inline-flex items-center gap-1.5"
                  :class="settings.lyricHighlightColor === opt.id ? 'is-active' : ''"
                  :data-lyric-color-opt="opt.id"
                  @click="pick((v) => (settings.lyricHighlightColor = v), opt.id)"
                >
                  <span
                    class="w-2.5 h-2.5 rounded-full shrink-0 ring-1 ring-black/25"
                    :style="{ background: opt.swatch }"
                  />
                  <span>{{ opt.label }}</span>
                </button>
              </div>
            </div>

            <!-- Depth Blur + Reset Defaults Row -->
            <div class="flex items-center justify-between gap-2 pt-1">
              <button
                type="button"
                class="lyric-pill-btn flex-1 h-8 px-3 rounded-full border-0 text-[11.5px] font-semibold cursor-pointer transition-all am-tap inline-flex items-center justify-between"
                :class="settings.lyricDepthBlur ? 'is-active' : ''"
                data-lyric-depth-blur-toggle
                @click="pick((v) => (settings.lyricDepthBlur = v), !settings.lyricDepthBlur)"
              >
                <span>{{ t('lyrics.depthBlurLabel') }}</span>
                <span class="text-[10.5px] opacity-80">
                  {{ settings.lyricDepthBlur ? t('common.open') : t('common.close') }}
                </span>
              </button>

              <button
                type="button"
                class="h-8 px-3 rounded-full border-0 bg-white/10 hover:bg-white/18 text-white/82 text-[11.5px] font-semibold inline-flex items-center gap-1 cursor-pointer transition-colors am-tap shrink-0"
                data-lyric-appearance-reset
                @click="resetAppearance"
              >
                <Icon :icon="iconRotateClockwise" class="w-3.5 h-3.5" />
                <span>{{ t('lyrics.resetDefault') }}</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
.lyric-crystal-surface {
  background: var(--lg-stage-sheet-bg, rgba(18, 22, 34, 0.72));
  -webkit-backdrop-filter: blur(36px) saturate(210%);
  backdrop-filter: blur(36px) saturate(210%);
  border: 1px solid rgba(255, 255, 255, 0.18);
  box-shadow:
    0 24px 64px rgba(0, 0, 0, 0.54),
    inset 0 1px 0 rgba(255, 255, 255, 0.22);
}

.lyric-appearance-sheet {
  border-bottom: 0;
  border-left: 0;
  border-right: 0;
}

.lyric-capsule-track {
  background: rgba(255, 255, 255, 0.08);
  box-shadow: inset 0 0.5px 1px rgba(255, 255, 255, 0.08);
}

.lyric-capsule-item {
  background: transparent;
  color: rgba(255, 255, 255, 0.82);
  transition: background-color 160ms ease, color 160ms ease;
}

.lyric-capsule-item:hover {
  background: rgba(255, 255, 255, 0.1);
  color: #ffffff;
}

.lyric-capsule-item.is-active {
  background: #ffffff;
  color: #10131e;
  box-shadow: 0 2px 10px rgba(0, 0, 0, 0.24);
}

.lyric-pill-btn {
  background: rgba(255, 255, 255, 0.1);
  color: rgba(255, 255, 255, 0.86);
  box-shadow: inset 0 0.5px 1px rgba(255, 255, 255, 0.14);
}

.lyric-pill-btn:hover {
  background: rgba(255, 255, 255, 0.16);
  color: #ffffff;
}

.lyric-pill-btn.is-active {
  background: #ffffff;
  color: #10131e;
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.26);
}

.lyric-sheet-up-enter-active,
.lyric-sheet-up-leave-active {
  transition: transform 280ms cubic-bezier(0.22, 1, 0.36, 1), opacity 220ms ease;
}

.lyric-sheet-up-enter-from,
.lyric-sheet-up-leave-to {
  transform: translate3d(0, 100%, 0);
  opacity: 0;
}
</style>
