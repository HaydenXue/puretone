<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';

export interface SegmentedOption<T extends string = string> {
  id: T;
  label: string;
  dotStyle?: string;
}

const props = defineProps<{
  modelValue: string;
  options: readonly SegmentedOption[];
  compact?: boolean;
  fullWidth?: boolean;
}>();

const emit = defineEmits<{
  'update:modelValue': [value: string];
}>();

const trackRef = ref<HTMLElement | null>(null);
const itemRefs = ref<Record<string, HTMLButtonElement | null>>({});
const thumbLeft = ref(0);
const thumbWidth = ref(0);
const thumbReady = ref(false);

// Interactive Liquid Glass mouse/touch drag state across variable-width desktop tabs
const isDragging = ref(false);
const dragLeftPx = ref(0);
const dragWidthPx = ref(0);
const dragHoverId = ref<string | null>(null);
const dragScaleX = ref(1);
const dragScaleY = ref(1);

let pointerActive = false;
let activePointerId: number | null = null;
let capturedEl: HTMLElement | null = null;
let startX = 0;
let lastX = 0;
let lastTime = 0;
let suppressClickUntil = 0;

function setItemRef(id: string, el: unknown) {
  itemRefs.value[id] = el as HTMLButtonElement | null;
}

function measureThumb() {
  const track = trackRef.value;
  const activeEl = itemRefs.value[props.modelValue];
  if (!track || !activeEl) {
    thumbReady.value = false;
    return;
  }
  const offsetLeft = activeEl.offsetLeft;
  const width = activeEl.offsetWidth;
  if (width <= 0) return;
  thumbLeft.value = offsetLeft;
  thumbWidth.value = width;
  thumbReady.value = true;
}

function resolveHoveredOption(clientX: number) {
  const track = trackRef.value;
  if (!track || !props.options.length) return null;
  const trackRect = track.getBoundingClientRect();
  const relX = clientX - trackRect.left;
  let bestOpt = props.options[0];
  let bestDist = Infinity;
  let bestEl: HTMLButtonElement | null = null;

  for (const opt of props.options) {
    const el = itemRefs.value[opt.id];
    if (!el) continue;
    const center = el.offsetLeft + el.offsetWidth * 0.5;
    const dist = Math.abs(relX - center);
    if (dist < bestDist) {
      bestDist = dist;
      bestOpt = opt;
      bestEl = el;
    }
  }
  return { opt: bestOpt, el: bestEl, trackWidth: track.clientWidth, relX };
}

function releaseCapture() {
  if (capturedEl && activePointerId !== null) {
    try {
      capturedEl.releasePointerCapture?.(activePointerId);
    } catch {
      // ignore
    }
  }
  capturedEl = null;
}

function resetDrag() {
  releaseCapture();
  pointerActive = false;
  activePointerId = null;
  isDragging.value = false;
  dragHoverId.value = null;
  dragScaleX.value = 1;
  dragScaleY.value = 1;
}

function onPointerDown(e: PointerEvent) {
  if ((e.pointerType === 'mouse' && e.button !== 0) || props.options.length <= 1) return;
  pointerActive = true;
  activePointerId = e.pointerId;
  capturedEl = null;
  startX = e.clientX;
  lastX = e.clientX;
  lastTime = typeof performance !== 'undefined' ? performance.now() : Date.now();
  // Capture lazily only once drag exceeds 5px so normal clicks reach child buttons cleanly
}

function onPointerMove(e: PointerEvent) {
  if (!pointerActive || (activePointerId !== null && e.pointerId !== activePointerId)) return;
  const dx = e.clientX - startX;
  if (!isDragging.value) {
    if (Math.abs(dx) < 5) return;
    isDragging.value = true;
    const hostEl = (e.currentTarget as HTMLElement | null) || trackRef.value;
    if (hostEl) {
      try {
        hostEl.setPointerCapture?.(e.pointerId);
        capturedEl = hostEl;
      } catch {
        // ignore
      }
    }
  }
  if (e.cancelable) e.preventDefault();

  const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
  const dt = Math.max(4, now - lastTime);
  const vel = Math.min(1800, Math.abs(((e.clientX - lastX) / dt) * 1000));
  lastX = e.clientX;
  lastTime = now;

  const hit = resolveHoveredOption(e.clientX);
  if (!hit || !hit.el) return;
  const w = hit.el.offsetWidth || thumbWidth.value || 64;
  const clampedLeft = Math.max(4, Math.min(Math.max(4, hit.trackWidth - w - 4), hit.relX - w * 0.5));
  dragLeftPx.value = clampedLeft;
  dragWidthPx.value = w;
  dragHoverId.value = hit.opt.id;
  const stretch = Math.min(0.1, (vel / 1800) * 0.1);
  dragScaleX.value = Number((1.05 + stretch).toFixed(3));
  dragScaleY.value = Number((1.04 - stretch * 0.4).toFixed(3));
}

function finishDrag(e: PointerEvent, commit: boolean) {
  if (!pointerActive || (activePointerId !== null && e.pointerId !== activePointerId)) return;
  const wasDragging = isDragging.value;
  const targetId = dragHoverId.value;
  resetDrag();
  if (wasDragging) {
    suppressClickUntil = Date.now() + 240;
    if (commit && targetId && targetId !== props.modelValue) {
      emit('update:modelValue', targetId);
    }
  }
}

function handleClick(id: string) {
  if (Date.now() < suppressClickUntil) return;
  emit('update:modelValue', id);
}

const activeVisualId = computed(() =>
  isDragging.value && dragHoverId.value ? dragHoverId.value : props.modelValue,
);

const gliderThumbStyle = computed(() => {
  if (isDragging.value) {
    return {
      width: `${dragWidthPx.value}px`,
      transform: `translate3d(${dragLeftPx.value.toFixed(1)}px, 0, 0) scale(${dragScaleX.value}, ${dragScaleY.value})`,
      transition: 'width 140ms ease',
    };
  }
  return {
    width: `${thumbWidth.value}px`,
    transform: `translate3d(${thumbLeft.value}px, 0, 0)`,
    transition: 'transform 280ms cubic-bezier(0.34, 1.34, 0.64, 1), width 260ms cubic-bezier(0.22, 1, 0.36, 1)',
  };
});

let resizeObs: ResizeObserver | null = null;

watch(
  () => [props.modelValue, props.options.length] as const,
  () => {
    void nextTick(measureThumb);
  },
  { immediate: true },
);

onMounted(() => {
  void nextTick(measureThumb);
  if (typeof ResizeObserver !== 'undefined' && trackRef.value) {
    resizeObs = new ResizeObserver(() => measureThumb());
    resizeObs.observe(trackRef.value);
  }
});

onUnmounted(() => {
  resizeObs?.disconnect();
  resizeObs = null;
  resetDrag();
});
</script>

<template>
  <div
    ref="trackRef"
    class="dt-seg-group relative items-center p-1 rounded-full select-none touch-pan-y"
    :class="[fullWidth ? 'flex w-full' : 'inline-flex', isDragging ? 'is-dragging' : '']"
    data-desktop-segmented-glider
    data-liquid-drag-slider
    @pointerdown="onPointerDown"
    @pointermove="onPointerMove"
    @pointerup="(e) => finishDrag(e, true)"
    @pointercancel="(e) => finishDrag(e, false)"
  >
    <div
      v-if="thumbReady"
      class="dt-seg-active absolute top-1 bottom-1 left-0 rounded-full pointer-events-none"
      :class="{ 'is-dragging': isDragging }"
      :style="gliderThumbStyle"
    />
    <button
      v-for="opt in options"
      :key="opt.id"
      :ref="(el) => setItemRef(opt.id, el)"
      type="button"
      class="relative z-10 border-0 bg-transparent rounded-full font-medium flex items-center justify-center gap-1.5 cursor-pointer transition-colors whitespace-nowrap"
      :class="[
        fullWidth ? 'flex-1 min-w-0' : '',
        compact ? 'h-6.5 px-2.5 text-[11.5px]' : 'h-7 px-3.5 text-[12px]',
        activeVisualId === opt.id ? 'text-[var(--text-primary)] font-semibold' : 'text-[var(--text-secondary)] hover:text-[var(--text-primary)]',
      ]"
      :data-segment-id="opt.id"
      @click="handleClick(opt.id)"
    >
      <span
        v-if="opt.dotStyle"
        class="w-2.5 h-2.5 rounded-full shrink-0 ring-1 ring-black/15"
        :style="opt.dotStyle"
      />
      <span>{{ opt.label }}</span>
    </button>
  </div>
</template>

<style scoped>
.dt-seg-active.is-dragging {
  box-shadow:
    0 6px 18px rgba(15, 23, 42, 0.16),
    inset 0 1.25px 0 rgba(255, 255, 255, 0.92),
    0 0 0 0.75px rgba(255, 255, 255, 0.48);
}

.dark .dt-seg-active.is-dragging {
  box-shadow:
    0 8px 22px rgba(0, 0, 0, 0.48),
    inset 0 1.25px 0 rgba(220, 240, 255, 0.42),
    0 0 0 0.75px rgba(255, 255, 255, 0.22);
}
</style>
