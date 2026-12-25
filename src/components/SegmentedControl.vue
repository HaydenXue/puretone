<script setup lang="ts" generic="T extends string | number">
import { computed, ref } from 'vue';
import { echoSystem } from '@/native/echoSystem';
import { useLiquidGlassDragSlider } from '@/composables/useLiquidGlassDragSlider';

export interface SegmentedOption<V extends string | number = string | number> {
  id: V;
  label: string;
}

const props = withDefaults(
  defineProps<{
    modelValue: T;
    options: ReadonlyArray<SegmentedOption<T>>;
    tabularNums?: boolean;
    variant?: 'default' | 'pill';
    size?: 'sm' | 'md';
  }>(),
  {
    tabularNums: false,
    variant: 'default',
    size: 'sm',
  },
);

const emit = defineEmits<{
  'update:modelValue': [value: T];
  change: [value: T];
}>();

const groupRef = ref<HTMLElement | null>(null);
const count = computed(() => Math.max(1, props.options.length));
const activeIndex = computed(() => {
  const idx = props.options.findIndex((o) => o.id === props.modelValue);
  return idx >= 0 ? idx : 0;
});

function selectOption(id: T) {
  if (id === props.modelValue) return;
  echoSystem.haptic('selection');
  emit('update:modelValue', id);
  emit('change', id);
}

const dragSlider = useLiquidGlassDragSlider({
  trackRef: groupRef,
  count: () => count.value,
  activeIndex: () => activeIndex.value,
  insetPx: () => (props.variant === 'pill' ? 4 : 3),
  onSelectIndex: (idx) => {
    const opt = props.options[idx];
    if (opt) selectOption(opt.id);
  },
});

function handleButtonClick(id: T) {
  if (dragSlider.shouldSuppressClick()) return;
  selectOption(id);
}

const groupStyle = computed(() => ({
  gridTemplateColumns: `repeat(${count.value}, minmax(0, 1fr))`,
}));

const thumbStyle = computed(() => {
  const insetPx = props.variant === 'pill' ? 4 : 3;
  const totalInsetPx = insetPx * 2;
  const n = count.value;
  const widthPct = (100 / n).toFixed(4);
  const widthInset = (totalInsetPx / n).toFixed(3);
  return {
    width: `calc(${widthPct}% - ${widthInset}px)`,
    left: `${insetPx}px`,
    ...dragSlider.dropletTransformStyle.value,
  };
});
</script>

<template>
  <div
    ref="groupRef"
    class="pt-seg-group touch-pan-y select-none"
    :class="[
      variant === 'pill' ? '!p-1 !rounded-full' : '',
      dragSlider.isDragging.value ? 'is-dragging' : '',
    ]"
    :style="groupStyle"
    role="tablist"
    data-segmented-control
    data-liquid-drag-slider
    @pointerdown="dragSlider.onPointerDown"
    @pointermove="dragSlider.onPointerMove"
    @pointerup="dragSlider.onPointerUp"
    @pointercancel="dragSlider.onPointerCancel"
  >
    <div
      class="pt-seg-thumb"
      :class="[
        variant === 'pill' ? '!top-1 !bottom-1 !rounded-full' : '',
        dragSlider.isDragging.value ? 'is-dragging' : '',
      ]"
      :style="thumbStyle"
    />
    <button
      v-for="(opt, optIdx) in options"
      :key="String(opt.id)"
      type="button"
      role="tab"
      :aria-selected="modelValue === opt.id"
      class="pt-seg-btn bg-transparent"
      :class="[
        dragSlider.effectiveHighlightIndex.value === optIdx
          ? 'text-[var(--text-primary)]'
          : 'text-[var(--text-secondary)]',
        tabularNums ? 'tabular-nums' : '',
        size === 'md' ? '!h-8 !text-[12.5px]' : '',
        variant === 'pill' ? '!rounded-full' : '',
      ]"
      @click="handleButtonClick(opt.id)"
    >
      <span class="block w-full truncate">{{ opt.label }}</span>
    </button>
  </div>
</template>
