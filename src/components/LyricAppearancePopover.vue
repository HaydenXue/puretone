<script setup lang="ts">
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

const sizeOptions: Array<{ id: LyricFontSize; label: string }> = [
  { id: 'standard', label: '标准' },
  { id: 'large', label: '偏大' },
  { id: 'xlarge', label: '超大' },
];

const fontOptions: Array<{ id: LyricFontFamily; label: string }> = [
  { id: 'system', label: '系统' },
  { id: 'pingfang', label: '苹方' },
  { id: 'source-han', label: '思源' },
  { id: 'lxgw', label: '霞鹜楷' },
];

const colorOptions: Array<{ id: LyricHighlightColor; label: string; swatch: string }> = [
  { id: 'white', label: '纯白', swatch: '#ffffff' },
  { id: 'accent', label: '随动', swatch: 'linear-gradient(135deg, #6b96ff, #ff375f)' },
  { id: 'gold', label: '鎏金', swatch: '#ffd60a' },
  { id: 'cyan', label: '冰蓝', swatch: '#64d2ff' },
];

const spacingOptions: Array<{ id: LyricLineSpacing; label: string }> = [
  { id: 'compact', label: '紧凑' },
  { id: 'normal', label: '标准' },
  { id: 'relaxed', label: '舒展' },
];

const alignOptions: Array<{ id: LyricAlignMode; label: string }> = [
  { id: 'auto', label: '默认' },
  { id: 'center', label: '居中' },
  { id: 'left', label: '居左' },
];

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
          <span class="text-[14px] font-bold tracking-tight">歌词外观</span>
          <span class="text-[11px] text-white/50">实时预览</span>
        </div>
        <div class="flex items-center gap-1.5">
          <button
            type="button"
            class="h-7 px-2.5 rounded-full border-0 bg-white/12 hover:bg-white/20 text-white/85 text-[11.5px] font-medium inline-flex items-center gap-1 cursor-pointer am-tap"
            data-lyric-appearance-reset
            @click="resetAppearance"
          >
            <Icon :icon="iconRotateClockwise" class="w-3 h-3" />
            <span>默认</span>
          </button>
          <button
            type="button"
            class="h-7 px-3 rounded-full border-0 bg-white text-[#10131e] text-[12px] font-semibold inline-flex items-center justify-center cursor-pointer am-tap"
            aria-label="完成歌词外观设置"
            @click="emit('close')"
          >
            完成
          </button>
        </div>
      </div>

      <div class="space-y-2.5 max-h-[42vh] overflow-y-auto am-scroll">
        <!-- Font Size + Line Spacing Compact Row -->
        <div class="grid grid-cols-2 gap-2.5">
          <div class="space-y-1">
            <div class="text-[11px] font-semibold text-white/62">字号</div>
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
            <div class="text-[11px] font-semibold text-white/62">行间距</div>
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
          <div class="text-[11px] font-semibold text-white/62">字体</div>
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
          <div class="text-[11px] font-semibold text-white/62">高亮配色</div>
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

        <!-- Alignment -->
        <div class="space-y-1">
          <div class="text-[11px] font-semibold text-white/62">对齐方式</div>
          <div class="grid grid-cols-3 gap-1.5">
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
          <span class="text-[13px] font-bold tracking-tight">歌词外观</span>
        </div>
        <div class="flex items-center gap-1">
          <button
            type="button"
            class="h-6.5 px-2 rounded-full border-0 bg-white/10 hover:bg-white/18 text-white/80 text-[11px] font-medium inline-flex items-center gap-1 cursor-pointer am-tap"
            data-lyric-appearance-reset
            @click="resetAppearance"
          >
            <Icon :icon="iconRotateClockwise" class="w-3 h-3" />
            <span>默认</span>
          </button>
          <button
            type="button"
            class="w-6.5 h-6.5 rounded-full border-0 bg-white/10 hover:bg-white/18 text-white/80 flex items-center justify-center cursor-pointer am-tap"
            aria-label="关闭歌词外观"
            @click="emit('close')"
          >
            <Icon :icon="iconX" class="w-3.5 h-3.5" />
          </button>
        </div>
      </div>

      <div class="space-y-3">
        <!-- Font Size -->
        <div class="space-y-1.5">
          <div class="text-[11px] font-semibold text-white/62">字号</div>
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
          <div class="text-[11px] font-semibold text-white/62">字体</div>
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
          <div class="text-[11px] font-semibold text-white/62">高亮配色</div>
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
            <div class="text-[11px] font-semibold text-white/62">行间距</div>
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
            <div class="text-[11px] font-semibold text-white/62">对齐</div>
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
