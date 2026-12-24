<script setup lang="ts">
import { computed } from 'vue';
import { Icon } from '@iconify/vue';
import iconRotateClockwise from '@iconify/icons-tabler/rotate-clockwise';
import iconX from '@iconify/icons-tabler/x';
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
    /** 'stage' = dark translucent Apple Music glass popover; 'sheet' = mobile sheet overlay */
    variant?: 'stage' | 'mobile';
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

function pick<T>(setter: (v: T) => void, val: T) {
  echoSystem.haptic('selection');
  setter(val);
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
  <!-- Mobile: Bottom Half-Sheet Liquid Glass Drawer (keeps upper lyrics 100% visible for real-time preview!) -->
  <Transition v-if="props.variant === 'mobile'" name="lyric-sheet-up">
    <div
      v-if="props.open"
      class="lyric-appearance-sheet fixed inset-x-0 bottom-0 z-[55] rounded-t-[26px] px-4 pt-2.5 pb-[calc(var(--safe-bottom)+18px)] text-white select-none shadow-2xl border-t border-white/18 bg-[#121520]/84 backdrop-blur-2xl"
      data-lyric-appearance-popover
      data-lyric-appearance-half-sheet
      @click.stop
      @mousedown.stop
      @touchstart.stop
    >
      <div class="w-10 h-1 rounded-full bg-white/28 mx-auto mb-2.5" aria-hidden="true" />
      <div class="flex items-center justify-between gap-2 pb-2 mb-2.5 border-b border-white/12">
        <div class="flex items-center gap-2">
          <span class="px-2 py-0.5 rounded-full bg-white/14 text-[11px] font-bold tracking-wide">Aa</span>
          <span class="text-[14px] font-bold tracking-tight">{{ t('lyrics.appearanceTitle') }}</span>
          <span class="text-[11px] text-white/50">{{ t('lyrics.livePreview') }}</span>
        </div>
        <div class="flex items-center gap-1.5">
          <button
            type="button"
            class="h-7 px-2.5 rounded-full border-0 bg-white/12 hover:bg-white/20 text-white/85 text-[11.5px] font-medium inline-flex items-center gap-1 cursor-pointer am-tap"
            data-lyric-appearance-reset
            @click="resetAppearance"
          >
            <Icon :icon="iconRotateClockwise" class="w-3 h-3" />
            <span>{{ t('lyrics.resetDefault') }}</span>
          </button>
          <button
            type="button"
            class="h-7 px-3 rounded-full border-0 bg-white text-[#10131e] text-[12px] font-semibold inline-flex items-center justify-center cursor-pointer am-tap"
            :aria-label="t('common.done')"
            @click="emit('close')"
          >
            {{ t('common.done') }}
          </button>
        </div>
      </div>

      <div class="space-y-2.5 max-h-[42vh] overflow-y-auto am-scroll">
        <!-- Font Size + Line Spacing Compact Row -->
        <div class="grid grid-cols-2 gap-2.5">
          <div class="space-y-1">
            <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.sizeLabel') }}</div>
            <div class="grid grid-cols-3 gap-1">
              <button
                v-for="opt in sizeOptions"
                :key="opt.id"
                type="button"
                class="h-8 rounded-xl border text-[12px] font-semibold cursor-pointer transition-colors am-tap"
                :class="
                  settings.lyricFontSize === opt.id
                    ? 'border-white/35 bg-white text-[#10131e]'
                    : 'border-white/10 bg-white/8 text-white/82'
                "
                :data-lyric-size-opt="opt.id"
                @click="pick((v) => (settings.lyricFontSize = v), opt.id)"
              >
                {{ opt.label }}
              </button>
            </div>
          </div>

          <div class="space-y-1">
            <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.spacingLabel') }}</div>
            <div class="grid grid-cols-3 gap-1">
              <button
                v-for="opt in spacingOptions"
                :key="opt.id"
                type="button"
                class="h-8 rounded-xl border text-[12px] font-semibold cursor-pointer transition-colors am-tap"
                :class="
                  settings.lyricLineSpacing === opt.id
                    ? 'border-white/35 bg-white text-[#10131e]'
                    : 'border-white/10 bg-white/8 text-white/82'
                "
                :data-lyric-spacing-opt="opt.id"
                @click="pick((v) => (settings.lyricLineSpacing = v), opt.id)"
              >
                {{ opt.label }}
              </button>
            </div>
          </div>
        </div>

        <!-- Font Family -->
        <div class="space-y-1">
          <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.fontLabel') }}</div>
          <div class="grid grid-cols-4 gap-1.5">
            <button
              v-for="opt in fontOptions"
              :key="opt.id"
              type="button"
              class="h-8 rounded-xl border text-[12px] font-semibold cursor-pointer transition-colors am-tap truncate px-1"
              :class="
                settings.lyricFontFamily === opt.id
                  ? 'border-white/35 bg-white text-[#10131e]'
                  : 'border-white/10 bg-white/8 text-white/82'
              "
              :data-lyric-font-opt="opt.id"
              @click="pick((v) => (settings.lyricFontFamily = v), opt.id)"
            >
              {{ opt.label }}
            </button>
          </div>
        </div>

        <!-- Highlight Color -->
        <div class="space-y-1">
          <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.colorLabel') }}</div>
          <div class="grid grid-cols-4 gap-1.5">
            <button
              v-for="opt in colorOptions"
              :key="opt.id"
              type="button"
              class="h-8 rounded-xl border text-[12px] font-semibold cursor-pointer transition-colors am-tap inline-flex items-center justify-center gap-1.5 px-1"
              :class="
                settings.lyricHighlightColor === opt.id
                  ? 'border-white/40 bg-white/22 text-white shadow-xs'
                  : 'border-white/10 bg-white/8 text-white/78'
              "
              :data-lyric-color-opt="opt.id"
              @click="pick((v) => (settings.lyricHighlightColor = v), opt.id)"
            >
              <span
                class="w-2.5 h-2.5 rounded-full shrink-0 border border-black/20"
                :style="{ background: opt.swatch }"
              />
              <span class="truncate">{{ opt.label }}</span>
            </button>
          </div>
        </div>

        <!-- Alignment + Depth Blur -->
        <div class="grid grid-cols-2 gap-2.5">
          <div class="space-y-1">
            <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.alignLabel') }}</div>
            <div class="grid grid-cols-3 gap-1">
              <button
                v-for="opt in alignOptions"
                :key="opt.id"
                type="button"
                class="h-8 rounded-xl border text-[12px] font-semibold cursor-pointer transition-colors am-tap"
                :class="
                  settings.lyricAlign === opt.id
                    ? 'border-white/35 bg-white text-[#10131e]'
                    : 'border-white/10 bg-white/8 text-white/82'
                "
                :data-lyric-align-opt="opt.id"
                @click="pick((v) => (settings.lyricAlign = v), opt.id)"
              >
                {{ opt.label }}
              </button>
            </div>
          </div>

          <div class="space-y-1">
            <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.depthBlurLabel') }}</div>
            <button
              type="button"
              class="w-full h-8 rounded-xl border text-[12px] font-semibold cursor-pointer transition-colors am-tap"
              :class="
                settings.lyricDepthBlur
                  ? 'border-white/35 bg-white text-[#10131e]'
                  : 'border-white/10 bg-white/8 text-white/80'
              "
              data-lyric-depth-blur-toggle
              @click="pick((v) => (settings.lyricDepthBlur = v), !settings.lyricDepthBlur)"
            >
              {{ settings.lyricDepthBlur ? t('lyrics.depthBlurOn') : t('lyrics.depthBlurOff') }}
            </button>
          </div>
        </div>

        <!-- Per-Track Lyric Timing Offset (EchoMusic / Salt Style) -->
        <div v-if="currentTrackKey" class="space-y-1" data-lyric-offset-controls>
          <div class="flex items-center justify-between text-[11px] font-semibold text-white/62">
            <span>{{ t('lyrics.offsetLabel') }}</span>
            <span class="tabular-nums text-white/88">{{ currentOffsetLabel }}</span>
          </div>
          <div class="grid grid-cols-5 gap-1">
            <button type="button" class="h-8 rounded-xl border border-white/10 bg-white/8 text-white/85 text-[11.5px] font-semibold cursor-pointer am-tap" @click="nudgeOffset(-500)">-0.5s</button>
            <button type="button" class="h-8 rounded-xl border border-white/10 bg-white/8 text-white/85 text-[11.5px] font-semibold cursor-pointer am-tap" @click="nudgeOffset(-200)">-0.2s</button>
            <button type="button" class="h-8 rounded-xl border border-white/12 bg-white/14 text-white text-[11.5px] font-semibold cursor-pointer am-tap" @click="resetOffset">{{ t('lyrics.offsetReset') }}</button>
            <button type="button" class="h-8 rounded-xl border border-white/10 bg-white/8 text-white/85 text-[11.5px] font-semibold cursor-pointer am-tap" @click="nudgeOffset(200)">+0.2s</button>
            <button type="button" class="h-8 rounded-xl border border-white/10 bg-white/8 text-white/85 text-[11.5px] font-semibold cursor-pointer am-tap" @click="nudgeOffset(500)">+0.5s</button>
          </div>
        </div>

        <!-- Multi-Lyric Source Switcher (Remembers Per Track) -->
        <div v-if="currentTrackKey" class="space-y-1" data-lyric-source-switcher>
          <div class="flex items-center justify-between text-[11px] font-semibold text-white/62">
            <span>{{ t('lyrics.sourceLabel') }}</span>
            <span class="text-[10.5px] text-white/55">{{ t('lyrics.sourcePerTrack') }}</span>
          </div>
          <div class="grid grid-cols-2 gap-1.5">
            <button
              v-for="src in LYRIC_SOURCE_OPTIONS"
              :key="src.id"
              type="button"
              class="h-8 rounded-xl border text-[11.5px] font-semibold cursor-pointer transition-colors am-tap px-2 truncate"
              :class="
                selectedLyricSource === src.id
                  ? 'border-white/35 bg-white text-[#10131e]'
                  : 'border-white/10 bg-white/8 text-white/82'
              "
              :data-lyric-source-opt="src.id"
              @click="chooseLyricSource(src.id)"
            >
              {{ src.label }}
            </button>
          </div>
        </div>
      </div>
    </div>
  </Transition>

  <!-- Desktop Stage: Corner Floating Liquid Glass Popover -->
  <Transition v-else name="dt-popover">
    <div
      v-if="props.open"
      class="lyric-appearance-popover w-[308px] bg-[#121623]/84 rounded-[22px] p-3.5 text-white select-none shadow-2xl border border-white/18 backdrop-blur-2xl"
      data-lyric-appearance-popover
      @click.stop
      @mousedown.stop
      @touchstart.stop
    >
      <div class="flex items-center justify-between gap-2 pb-2.5 mb-2.5 border-b border-white/12">
        <div class="flex items-center gap-2">
          <span class="px-2 py-0.5 rounded-full bg-white/14 text-[11px] font-bold tracking-wide">Aa</span>
          <span class="text-[13px] font-bold tracking-tight">{{ t('lyrics.appearanceTitle') }}</span>
        </div>
        <div class="flex items-center gap-1">
          <button
            type="button"
            class="h-6.5 px-2 rounded-full border-0 bg-white/10 hover:bg-white/18 text-white/80 text-[11px] font-medium inline-flex items-center gap-1 cursor-pointer am-tap"
            data-lyric-appearance-reset
            @click="resetAppearance"
          >
            <Icon :icon="iconRotateClockwise" class="w-3 h-3" />
            <span>{{ t('lyrics.resetDefault') }}</span>
          </button>
          <button
            type="button"
            class="w-6.5 h-6.5 rounded-full border-0 bg-white/10 hover:bg-white/18 text-white/80 flex items-center justify-center cursor-pointer am-tap"
            :aria-label="t('common.close')"
            @click="emit('close')"
          >
            <Icon :icon="iconX" class="w-3.5 h-3.5" />
          </button>
        </div>
      </div>

      <div class="space-y-3">
        <!-- Font Size -->
        <div class="space-y-1.5">
          <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.sizeLabel') }}</div>
          <div class="grid grid-cols-3 gap-1.5">
            <button
              v-for="opt in sizeOptions"
              :key="opt.id"
              type="button"
              class="h-7.5 rounded-xl border text-[12px] font-semibold cursor-pointer transition-colors am-tap"
              :class="
                settings.lyricFontSize === opt.id
                  ? 'border-white/35 bg-white text-[#10131e]'
                  : 'border-white/10 bg-white/8 text-white/82 hover:bg-white/14'
              "
              :data-lyric-size-opt="opt.id"
              @click="pick((v) => (settings.lyricFontSize = v), opt.id)"
            >
              {{ opt.label }}
            </button>
          </div>
        </div>

        <!-- Font Family -->
        <div class="space-y-1.5">
          <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.fontLabel') }}</div>
          <div class="grid grid-cols-4 gap-1.5">
            <button
              v-for="opt in fontOptions"
              :key="opt.id"
              type="button"
              class="h-7.5 rounded-xl border text-[11.5px] font-semibold cursor-pointer transition-colors am-tap truncate px-1"
              :class="
                settings.lyricFontFamily === opt.id
                  ? 'border-white/35 bg-white text-[#10131e]'
                  : 'border-white/10 bg-white/8 text-white/82 hover:bg-white/14'
              "
              :data-lyric-font-opt="opt.id"
              @click="pick((v) => (settings.lyricFontFamily = v), opt.id)"
            >
              {{ opt.label }}
            </button>
          </div>
        </div>

        <!-- Highlight Color -->
        <div class="space-y-1.5">
          <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.colorLabel') }}</div>
          <div class="grid grid-cols-4 gap-1.5">
            <button
              v-for="opt in colorOptions"
              :key="opt.id"
              type="button"
              class="h-7.5 rounded-xl border text-[11.5px] font-semibold cursor-pointer transition-colors am-tap inline-flex items-center justify-center gap-1.5 px-1"
              :class="
                settings.lyricHighlightColor === opt.id
                  ? 'border-white/40 bg-white/22 text-white shadow-xs'
                  : 'border-white/10 bg-white/8 text-white/78 hover:bg-white/14'
              "
              :data-lyric-color-opt="opt.id"
              @click="pick((v) => (settings.lyricHighlightColor = v), opt.id)"
            >
              <span
                class="w-2.5 h-2.5 rounded-full shrink-0 border border-black/20"
                :style="{ background: opt.swatch }"
              />
              <span class="truncate">{{ opt.label }}</span>
            </button>
          </div>
        </div>

        <!-- Line Spacing & Alignment -->
        <div class="grid grid-cols-2 gap-2.5">
          <div class="space-y-1.5">
            <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.spacingLabel') }}</div>
            <div class="grid grid-cols-3 gap-1">
              <button
                v-for="opt in spacingOptions"
                :key="opt.id"
                type="button"
                class="h-7 rounded-lg border text-[11px] font-semibold cursor-pointer transition-colors am-tap"
                :class="
                  settings.lyricLineSpacing === opt.id
                    ? 'border-white/35 bg-white text-[#10131e]'
                    : 'border-white/10 bg-white/8 text-white/80 hover:bg-white/14'
                "
                :data-lyric-spacing-opt="opt.id"
                @click="pick((v) => (settings.lyricLineSpacing = v), opt.id)"
              >
                {{ opt.label }}
              </button>
            </div>
          </div>

          <div class="space-y-1.5">
            <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.alignLabel') }}</div>
            <div class="grid grid-cols-3 gap-1">
              <button
                v-for="opt in alignOptions"
                :key="opt.id"
                type="button"
                class="h-7 rounded-lg border text-[11px] font-semibold cursor-pointer transition-colors am-tap"
                :class="
                  settings.lyricAlign === opt.id
                    ? 'border-white/35 bg-white text-[#10131e]'
                    : 'border-white/10 bg-white/8 text-white/80 hover:bg-white/14'
                "
                :data-lyric-align-opt="opt.id"
                @click="pick((v) => (settings.lyricAlign = v), opt.id)"
              >
                {{ opt.label }}
              </button>
            </div>
          </div>
        </div>

        <!-- Depth Blur + Per-Track Offset + Multi-Source (Desktop Stage) -->
        <div class="flex items-center justify-between gap-2 pt-1 border-t border-white/10">
          <span class="text-[11px] font-semibold text-white/68">{{ t('lyrics.depthBlurLabel') }}</span>
          <button
            type="button"
            class="h-6.5 px-2.5 rounded-lg border text-[11px] font-semibold cursor-pointer transition-colors"
            :class="
              settings.lyricDepthBlur
                ? 'border-white/35 bg-white text-[#10131e]'
                : 'border-white/10 bg-white/8 text-white/75'
            "
            @click="pick((v) => (settings.lyricDepthBlur = v), !settings.lyricDepthBlur)"
          >
            {{ settings.lyricDepthBlur ? t('common.open') : t('common.close') }}
          </button>
        </div>

        <div v-if="currentTrackKey" class="space-y-1.5">
          <div class="flex items-center justify-between text-[11px] font-semibold text-white/62">
            <span>{{ t('lyrics.offsetLabel') }}</span>
            <span class="tabular-nums text-white/88">{{ currentOffsetLabel }}</span>
          </div>
          <div class="grid grid-cols-5 gap-1">
            <button type="button" class="h-7 rounded-lg border border-white/10 bg-white/8 hover:bg-white/16 text-white/85 text-[11px] font-semibold cursor-pointer" @click="nudgeOffset(-500)">-0.5s</button>
            <button type="button" class="h-7 rounded-lg border border-white/10 bg-white/8 hover:bg-white/16 text-white/85 text-[11px] font-semibold cursor-pointer" @click="nudgeOffset(-200)">-0.2s</button>
            <button type="button" class="h-7 rounded-lg border border-white/14 bg-white/14 hover:bg-white/22 text-white text-[11px] font-semibold cursor-pointer" @click="resetOffset">{{ t('lyrics.offsetReset') }}</button>
            <button type="button" class="h-7 rounded-lg border border-white/10 bg-white/8 hover:bg-white/16 text-white/85 text-[11px] font-semibold cursor-pointer" @click="nudgeOffset(200)">+0.2s</button>
            <button type="button" class="h-7 rounded-lg border border-white/10 bg-white/8 hover:bg-white/16 text-white/85 text-[11px] font-semibold cursor-pointer" @click="nudgeOffset(500)">+0.5s</button>
          </div>
        </div>

        <div v-if="currentTrackKey" class="space-y-1.5" data-lyric-source-switcher>
          <div class="text-[11px] font-semibold text-white/62">{{ t('lyrics.sourceLabel') }} · {{ t('lyrics.sourcePerTrack') }}</div>
          <div class="grid grid-cols-2 gap-1.5">
            <button
              v-for="src in LYRIC_SOURCE_OPTIONS"
              :key="src.id"
              type="button"
              class="h-7 rounded-lg border text-[11px] font-semibold cursor-pointer transition-colors truncate px-2"
              :class="
                selectedLyricSource === src.id
                  ? 'border-white/35 bg-white text-[#10131e]'
                  : 'border-white/10 bg-white/8 text-white/80 hover:bg-white/14'
              "
              :data-lyric-source-opt="src.id"
              @click="chooseLyricSource(src.id)"
            >
              {{ src.label }}
            </button>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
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
