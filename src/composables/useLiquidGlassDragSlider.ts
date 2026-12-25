import { computed, onUnmounted, ref, type Ref } from 'vue';
import { echoSystem } from '@/native/echoSystem';

export interface LiquidDragProjection {
  /** Normalized slot offset in [0, count - 1], fractional while dragging */
  slotPosition: number;
  /** Nearest discrete slot index in [0, count - 1] */
  snappedIndex: number;
  /** Translucent droplet X translate in px relative to track inner start */
  offsetPx: number;
  /** Jelly stretch factors driven by pointer velocity while dragging */
  scaleX: number;
  scaleY: number;
}

/**
 * Pure deterministic projection for iOS 26 Liquid Glass draggable droplet slider.
 */
export function computeLiquidDragProjection(params: {
  pointerX: number;
  trackLeft: number;
  trackWidth: number;
  insetPx: number;
  count: number;
  velocityPxPerSec?: number;
}): LiquidDragProjection {
  const safeCount = Math.max(1, Math.floor(params.count));
  const innerWidth = Math.max(1, params.trackWidth - params.insetPx * 2);
  const slotWidth = innerWidth / safeCount;
  const rawCenterX = params.pointerX - params.trackLeft - params.insetPx;
  const maxOffset = Math.max(0, innerWidth - slotWidth);
  const clampedOffset = Math.max(0, Math.min(maxOffset, rawCenterX - slotWidth * 0.5));
  const slotPosition = slotWidth > 0 ? Math.max(0, Math.min(safeCount - 1, clampedOffset / slotWidth)) : 0;
  const snappedIndex = Math.max(0, Math.min(safeCount - 1, Math.round(slotPosition)));
  const speed = Math.min(1800, Math.abs(Number(params.velocityPxPerSec || 0)));
  const stretch = Math.min(0.11, (speed / 1800) * 0.11);
  return {
    slotPosition,
    snappedIndex,
    offsetPx: clampedOffset,
    scaleX: Number((1.06 + stretch).toFixed(3)),
    scaleY: Number((1.05 - stretch * 0.42).toFixed(3)),
  };
}

export interface UseLiquidGlassDragSliderOptions {
  trackRef: Ref<HTMLElement | null>;
  count: () => number;
  activeIndex: () => number;
  onSelectIndex: (index: number) => void;
  insetPx?: () => number;
  disabled?: () => boolean;
}

/**
 * 120fps Touch + Pointer draggable iOS 26 / macOS 26 Liquid Glass droplet slider.
 * Short tap fires standard click; dragging horizontally (> 5px) inflates the glass droplet,
 * tracks the finger/cursor 1:1 with velocity jelly-stretch + haptic slot ticks, and springs on release.
 */
export function useLiquidGlassDragSlider(options: UseLiquidGlassDragSliderOptions) {
  const isDragging = ref(false);
  const dragSlotPos = ref<number | null>(null);
  const dragHoverIndex = ref<number | null>(null);
  const dragScaleX = ref(1);
  const dragScaleY = ref(1);

  let pointerActive = false;
  let activePointerId: number | null = null;
  let capturedEl: HTMLElement | null = null;
  let startX = 0;
  let startY = 0;
  let lastX = 0;
  let lastTime = 0;
  let velocity = 0;
  let lastHapticIdx = -1;
  let suppressClickUntil = 0;

  function resolveInset(): number {
    return typeof options.insetPx === 'function' ? options.insetPx() : 4;
  }

  function updateFromClientX(clientX: number) {
    const track = options.trackRef.value;
    if (!track) return;
    const rect = track.getBoundingClientRect();
    if (rect.width <= 4) return;
    const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
    const dt = Math.max(4, now - lastTime);
    velocity = ((clientX - lastX) / dt) * 1000;
    lastX = clientX;
    lastTime = now;

    const proj = computeLiquidDragProjection({
      pointerX: clientX,
      trackLeft: rect.left,
      trackWidth: rect.width,
      insetPx: resolveInset(),
      count: options.count(),
      velocityPxPerSec: velocity,
    });
    dragSlotPos.value = proj.slotPosition;
    dragScaleX.value = proj.scaleX;
    dragScaleY.value = proj.scaleY;

    if (dragHoverIndex.value !== proj.snappedIndex) {
      dragHoverIndex.value = proj.snappedIndex;
      if (lastHapticIdx !== proj.snappedIndex) {
        lastHapticIdx = proj.snappedIndex;
        echoSystem.haptic('selection');
      }
    }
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

  function resetDragState() {
    releaseCapture();
    pointerActive = false;
    activePointerId = null;
    isDragging.value = false;
    dragSlotPos.value = null;
    dragHoverIndex.value = null;
    dragScaleX.value = 1;
    dragScaleY.value = 1;
    velocity = 0;
    lastHapticIdx = -1;
  }

  function onPointerDown(e: PointerEvent) {
    if (options.disabled?.()) return;
    if (e.pointerType === 'mouse' && e.button !== 0) return;
    if (options.count() <= 1) return;
    pointerActive = true;
    activePointerId = e.pointerId;
    capturedEl = null;
    startX = e.clientX;
    startY = e.clientY;
    lastX = e.clientX;
    lastTime = typeof performance !== 'undefined' ? performance.now() : Date.now();
    velocity = 0;
    lastHapticIdx = options.activeIndex();
    // Do NOT call setPointerCapture on pointerdown: doing so retargets pointerup/click
    // away from child <button> elements and breaks normal clicks/taps. Capture lazily once
    // horizontal drag crosses the 5px threshold in onPointerMove.
  }

  function onPointerMove(e: PointerEvent) {
    if (!pointerActive || (activePointerId !== null && e.pointerId !== activePointerId)) return;
    const dx = e.clientX - startX;
    const dy = e.clientY - startY;
    if (!isDragging.value) {
      if (Math.abs(dy) > 14 && Math.abs(dy) > Math.abs(dx) * 1.4) {
        resetDragState();
        return;
      }
      if (Math.abs(dx) < 5) return;
      isDragging.value = true;
      const hostEl = (e.currentTarget as HTMLElement | null) || options.trackRef.value;
      if (hostEl) {
        try {
          hostEl.setPointerCapture?.(e.pointerId);
          capturedEl = hostEl;
        } catch {
          // ignore on synthetic events
        }
      }
    }
    if (e.cancelable) e.preventDefault();
    updateFromClientX(e.clientX);
  }

  function finishDrag(e: PointerEvent, commit: boolean) {
    if (!pointerActive || (activePointerId !== null && e.pointerId !== activePointerId)) return;
    const wasDragging = isDragging.value;
    const targetIdx = dragHoverIndex.value;
    resetDragState();
    if (wasDragging) {
      suppressClickUntil = Date.now() + 260;
      if (commit && targetIdx !== null && targetIdx !== options.activeIndex()) {
        options.onSelectIndex(targetIdx);
      }
    }
  }

  function onPointerUp(e: PointerEvent) {
    finishDrag(e, true);
  }

  function onPointerCancel(e: PointerEvent) {
    finishDrag(e, false);
  }

  function shouldSuppressClick(): boolean {
    return Date.now() < suppressClickUntil;
  }

  const effectiveSlotPos = computed(() =>
    isDragging.value && dragSlotPos.value !== null ? dragSlotPos.value : options.activeIndex(),
  );

  const effectiveHighlightIndex = computed(() =>
    isDragging.value && dragHoverIndex.value !== null ? dragHoverIndex.value : options.activeIndex(),
  );

  const dropletTransformStyle = computed(() => {
    const inset = resolveInset();
    const totalInset = inset * 2;
    const n = Math.max(1, options.count());
    const idx = Math.max(0, Math.min(n - 1, options.activeIndex()));
    if (isDragging.value) {
      const posPct = (effectiveSlotPos.value * 100).toFixed(3);
      return {
        left: `${inset}px`,
        transform: `translate3d(${posPct}%, 0, 0) scale(${dragScaleX.value}, ${dragScaleY.value})`,
        transition: 'none',
      };
    }
    // Resting state uses pure flat CSS `left` (ZERO resting `translate3d` GPU layer -> eliminates Android WebView flicker!)
    return {
      left: `calc(${inset}px + (100% - ${totalInset}px) * ${idx} / ${n})`,
      transform: 'none',
      transition: 'left 260ms var(--spring-coda, cubic-bezier(0.22, 1.08, 0.36, 1))',
    };
  });

  onUnmounted(() => {
    resetDragState();
  });

  return {
    isDragging,
    effectiveSlotPos,
    effectiveHighlightIndex,
    dragScaleX,
    dragScaleY,
    dropletTransformStyle,
    onPointerDown,
    onPointerMove,
    onPointerUp,
    onPointerCancel,
    shouldSuppressClick,
  };
}
