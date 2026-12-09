import { onUnmounted, ref, watch, type ComputedRef, type Ref } from 'vue';

export type ApplePaneDirection = 'forward' | 'backward';

export interface ApplePaneTransitionApi {
  leavingIndex: Ref<number>;
  direction: Ref<ApplePaneDirection>;
  isAnimating: Ref<boolean>;
  getPaneClass: (index: number) => string[];
}

/**
 * Apple iOS 26 UINavigationController-parity simultaneous parallax pane state machine.
 *
 * Works with persistent `.pt-pane-stage` / `.pt-pane` containers (ZERO DOM unmount,
 * ZERO `mode="out-in"` blank gap, ZERO transient `will-change` / `scale()` WebView flash):
 * - Forward (prev < next): incoming slides `100% -> 0` on top (`z-index: 6`, left micro-shadow);
 *   outgoing recedes `0 -> -28%` + `opacity: 0.86` (`z-index: 4`).
 * - Backward (prev > next): outgoing slides `0 -> 100%` on top (`z-index: 6`, left micro-shadow);
 *   incoming returns `-28%` + `0.86` -> `0` (`z-index: 4`).
 * - Skipped middle panes jump instantly with `is-idle` (`transition: none`) so jumping `0 -> 3`
 *   never flashes panes `1` or `2`.
 */
export function useApplePaneTransition(
  activeIndex: ComputedRef<number> | Ref<number>,
  durationMs = 390,
): ApplePaneTransitionApi {
  const leavingIndex = ref(-1);
  const direction = ref<ApplePaneDirection>('forward');
  const isAnimating = ref(false);
  let settleTimer: ReturnType<typeof setTimeout> | null = null;

  function clearTimer() {
    if (settleTimer !== null) {
      clearTimeout(settleTimer);
      settleTimer = null;
    }
  }

  watch(activeIndex, (next, prev) => {
    if (typeof prev !== 'number' || prev === next) return;
    clearTimer();
    direction.value = next > prev ? 'forward' : 'backward';
    leavingIndex.value = prev;
    isAnimating.value = true;
    settleTimer = setTimeout(() => {
      settleTimer = null;
      leavingIndex.value = -1;
      isAnimating.value = false;
    }, durationMs);
  });

  onUnmounted(() => {
    clearTimer();
  });

  function getPaneClass(index: number): string[] {
    const active = activeIndex.value;
    if (index === active) {
      const classes = ['is-active'];
      if (isAnimating.value) {
        classes.push(direction.value === 'forward' ? 'is-ios-push-front' : 'is-ios-pop-back');
      }
      return classes;
    }
    if (isAnimating.value && index === leavingIndex.value) {
      return direction.value === 'forward'
        ? ['is-leaving', 'is-before']
        : ['is-leaving', 'is-after', 'is-ios-pop-front'];
    }
    return [index < active ? 'is-before' : 'is-after', 'is-idle'];
  }

  return {
    leavingIndex,
    direction,
    isAnimating,
    getPaneClass,
  };
}
