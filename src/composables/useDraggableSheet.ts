import { computed, getCurrentInstance, onUnmounted, ref, type Ref } from 'vue';
import { echoSystem } from '@/native/echoSystem';

export interface DraggableSheetOptions {
  /** Height detents as viewport height ratios (ascending), e.g. [0.78, 0.90] */
  detents?: number[];
  /** Index into detents when sheet opens */
  initialDetentIndex?: number;
  /** Optional ref to inner scrollable element for seamless pull-down at top */
  scrollElRef?: Readonly<Ref<HTMLElement | null>>;
  /** Called when user drags past dismiss threshold or flicks downward */
  onDismiss: () => void;
}

export interface ZeroFlickerSheetFrame {
  /** Explicit pixel height for multi-detent sheets, or null for fixed-height CSS sheets */
  heightPx: number | null;
  /** Non-positive bottom margin (<= 0) for downward dismiss slide without GPU transform toggles */
  marginBottomPx: number;
}

/**
 * Legacy pure offset calculator preserved for backward-compatible unit tests.
 */
export function computeDetentOffsetPx(
  detents: number[],
  detentIndex: number,
  viewportH: number,
  dragDeltaY: number,
): number {
  const vh = Math.max(400, Number.isFinite(viewportH) ? viewportH : 840);
  if (!detents.length) {
    return dragDeltaY >= 0 ? Math.round(dragDeltaY) : Math.round(dragDeltaY * 0.16);
  }
  const sorted = [...detents].sort((a, b) => a - b);
  const clampedIdx = Math.min(Math.max(0, detentIndex), sorted.length - 1);
  const maxPx = sorted[sorted.length - 1] * vh;
  const baseOffset = Math.max(0, maxPx - sorted[clampedIdx] * vh);
  const raw = baseOffset + dragDeltaY;
  if (raw < 0) {
    return Math.round(raw * 0.16);
  }
  return Math.round(raw);
}

/**
 * Zero-flicker sheet geometry calculator for Android Chromium WebView:
 * - Multi-detent sheets adjust real `height` between min/max detents (so sticky bottom bars like
 *   SongCommentsSheet's composer stay 100% visible at 78vh AND zero `translate3d` layer toggles occur!)
 * - Fixed-height sheets clamp upward pull strictly to 0 (never exposing a dark bottom gap) and slide
 *   downward via negative `margin-bottom` inside the `overflow: hidden` flex-end scrim (zero GPU
 *   RenderSurface promotion/demotion flash!).
 */
export function computeZeroFlickerSheetFrame(
  detents: number[],
  detentIndex: number,
  viewportH: number,
  dragDeltaY: number,
): ZeroFlickerSheetFrame {
  const vh = Math.max(400, Number.isFinite(viewportH) ? viewportH : 840);
  if (!detents.length) {
    return {
      heightPx: null,
      marginBottomPx: dragDeltaY > 0 ? -Math.round(dragDeltaY) : 0,
    };
  }
  const sorted = [...detents].sort((a, b) => a - b);
  const clampedIdx = Math.min(Math.max(0, detentIndex), sorted.length - 1);
  const minPx = Math.round(sorted[0] * vh);
  const maxPx = Math.round(sorted[sorted.length - 1] * vh);
  const basePx = Math.round(sorted[clampedIdx] * vh);
  const targetH = basePx - dragDeltaY;

  if (targetH > maxPx) {
    const resistancePx = Math.min(20, (targetH - maxPx) * 0.12);
    return {
      heightPx: Math.round(maxPx + resistancePx),
      marginBottomPx: 0,
    };
  }
  if (targetH >= minPx) {
    return {
      heightPx: Math.round(targetH),
      marginBottomPx: 0,
    };
  }
  return {
    heightPx: minPx,
    marginBottomPx: -Math.round(minPx - targetH),
  };
}

/**
 * Direct-DOM rAF zero-flicker bottom sheet drag controller.
 * - ZERO reactive Vue re-renders during 120Hz touchmove dragging
 * - ZERO `transform: none <-> translate3d(...)` GPU RenderSurface promotion/demotion flashes
 * - Always wraps the panel inside `.lg-sheet-slide` handled by Vue `<Transition name="lg-modal" appear>`.
 */
export function useDraggableSheet(options: DraggableSheetOptions) {
  const detents = options.detents && options.detents.length ? [...options.detents].sort((a, b) => a - b) : [];
  const defaultIdx = Math.min(
    Math.max(0, options.initialDetentIndex ?? Math.max(0, detents.length - 1)),
    Math.max(0, detents.length - 1),
  );

  const detentIndex = ref(defaultIdx);
  const isDragging = ref(false);

  let sheetEl: HTMLElement | null = null;
  let dragDeltaY = 0;
  let startY = 0;
  let lastY = 0;
  let lastAt = 0;
  let velocityY = 0; // px/ms
  let active = false;
  let paintRaf = 0;
  let settleTimer: ReturnType<typeof setTimeout> | null = null;

  function getViewportH(): number {
    return typeof window !== 'undefined' ? Math.max(480, window.innerHeight) : 840;
  }

  function cancelPendingPaint() {
    if (paintRaf && typeof cancelAnimationFrame === 'function') {
      cancelAnimationFrame(paintRaf);
      paintRaf = 0;
    }
    if (settleTimer) {
      clearTimeout(settleTimer);
      settleTimer = null;
    }
  }

  function setSheetEl(el: unknown) {
    if (el instanceof HTMLElement) {
      sheetEl = el;
    } else if (el === null) {
      sheetEl = null;
    }
  }

  function captureSheetElFromEvent(e: TouchEvent) {
    if (sheetEl && sheetEl.isConnected) return;
    const cur = e.currentTarget as HTMLElement | null;
    const found = cur?.closest?.('.lg-sheet-panel') as HTMLElement | null;
    if (found) sheetEl = found;
  }

  function applyDirectDragFrame() {
    paintRaf = 0;
    const el = sheetEl;
    if (!el || !active) return;
    const frame = computeZeroFlickerSheetFrame(detents, detentIndex.value, getViewportH(), dragDeltaY);
    el.style.transition = 'none';
    if (frame.heightPx !== null) {
      el.style.height = `${frame.heightPx}px`;
    }
    el.style.marginBottom = frame.marginBottomPx !== 0 ? `${frame.marginBottomPx}px` : '';
  }

  function scheduleDirectDragFrame() {
    if (paintRaf) return;
    if (typeof requestAnimationFrame === 'function') {
      paintRaf = requestAnimationFrame(applyDirectDragFrame);
    } else {
      applyDirectDragFrame();
    }
  }

  function clearInlineDragStyles() {
    const el = sheetEl;
    if (!el) return;
    el.style.transition = '';
    el.style.marginBottom = '';
    if (detents.length > 0) {
      el.style.height = `${Math.round(detents[detentIndex.value] * getViewportH())}px`;
    } else {
      el.style.height = '';
    }
  }

  function animateBackToRest() {
    const el = sheetEl;
    if (!el) return;
    const targetH = detents.length > 0 ? Math.round(detents[detentIndex.value] * getViewportH()) : null;
    el.style.transition = 'height 260ms var(--spring-ease), margin-bottom 260ms var(--spring-ease)';
    if (targetH !== null) {
      el.style.height = `${targetH}px`;
    }
    el.style.marginBottom = '0px';
    if (settleTimer) clearTimeout(settleTimer);
    settleTimer = setTimeout(() => {
      settleTimer = null;
      if (!active && sheetEl === el) {
        el.style.transition = '';
        el.style.marginBottom = '';
      }
    }, 280);
  }

  function reset() {
    cancelPendingPaint();
    detentIndex.value = defaultIdx;
    isDragging.value = false;
    dragDeltaY = 0;
    active = false;
    clearInlineDragStyles();
  }

  // Resting sheet style ONLY emits static detent height — ZERO transform / ZERO transition / ZERO dragDeltaY dependency!
  const sheetStyle = computed((): Record<string, string> => {
    if (!detents.length) return {};
    const vh = getViewportH();
    return {
      height: `${Math.round(detents[detentIndex.value] * vh)}px`,
    };
  });

  function beginDrag(clientY: number) {
    cancelPendingPaint();
    active = true;
    isDragging.value = true;
    startY = clientY;
    lastY = clientY;
    lastAt = performance.now();
    velocityY = 0;
    dragDeltaY = 0;
  }

  function updateDrag(clientY: number) {
    if (!active) return;
    const now = performance.now();
    const dt = Math.max(1, now - lastAt);
    velocityY = (clientY - lastY) / dt;
    lastY = clientY;
    lastAt = now;
    dragDeltaY = clientY - startY;
    scheduleDirectDragFrame();
  }

  function endDrag() {
    if (!active) return;
    cancelPendingPaint();
    active = false;
    isDragging.value = false;

    const dy = dragDeltaY;
    const vy = velocityY;
    dragDeltaY = 0;

    if (detents.length > 0) {
      const vh = getViewportH();
      const basePx = detents[detentIndex.value] * vh;
      const projectedH = basePx - dy - vy * 140;
      const minPx = detents[0] * vh;

      if ((vy > 0.72 && detentIndex.value === 0) || projectedH < minPx - 115 || (vy > 1.2 && dy > 85)) {
        echoSystem.haptic('light');
        clearInlineDragStyles();
        options.onDismiss();
        return;
      }

      let bestIdx = 0;
      let bestDist = Number.POSITIVE_INFINITY;
      for (let i = 0; i < detents.length; i += 1) {
        const dist = Math.abs(projectedH - detents[i] * vh);
        if (dist < bestDist) {
          bestDist = dist;
          bestIdx = i;
        }
      }
      if (bestIdx !== detentIndex.value) {
        detentIndex.value = bestIdx;
        echoSystem.haptic('selection');
      }
      animateBackToRest();
      return;
    }

    // Fixed-height sheet dismiss check (only downward drags)
    if (dy > 96 || (vy > 0.62 && dy > 38)) {
      echoSystem.haptic('light');
      clearInlineDragStyles();
      options.onDismiss();
      return;
    }
    animateBackToRest();
  }

  function onHandleTouchStart(e: TouchEvent) {
    captureSheetElFromEvent(e);
    const t = e.touches[0];
    if (!t) return;
    beginDrag(t.clientY);
  }

  function onHandleTouchMove(e: TouchEvent) {
    if (!active) return;
    const t = e.touches[0];
    if (!t) return;
    if (e.cancelable) e.preventDefault();
    updateDrag(t.clientY);
  }

  function onHandleTouchEnd() {
    endDrag();
  }

  let bodyStartY = 0;
  let bodyTracking = false;

  function onBodyTouchStart(e: TouchEvent) {
    captureSheetElFromEvent(e);
    const scroller = options.scrollElRef?.value;
    if (!scroller || scroller.scrollTop > 2) {
      bodyTracking = false;
      return;
    }
    bodyStartY = e.touches[0]?.clientY ?? 0;
    bodyTracking = true;
  }

  function onBodyTouchMove(e: TouchEvent) {
    if (!bodyTracking) return;
    const scroller = options.scrollElRef?.value;
    const curY = e.touches[0]?.clientY ?? bodyStartY;
    const dy = curY - bodyStartY;

    if (!active) {
      if (dy > 14 && (!scroller || scroller.scrollTop <= 2)) {
        beginDrag(bodyStartY);
        updateDrag(curY);
      } else if (dy < -6) {
        bodyTracking = false;
      }
    } else {
      if (e.cancelable) e.preventDefault();
      updateDrag(curY);
    }
  }

  function onBodyTouchEnd() {
    bodyTracking = false;
    if (active) endDrag();
  }

  if (getCurrentInstance()) {
    onUnmounted(() => {
      cancelPendingPaint();
      sheetEl = null;
    });
  }

  return {
    detentIndex,
    isDragging,
    sheetStyle,
    setSheetEl,
    reset,
    onHandleTouchStart,
    onHandleTouchMove,
    onHandleTouchEnd,
    onBodyTouchStart,
    onBodyTouchMove,
    onBodyTouchEnd,
  };
}
