import { onMounted, onUnmounted, type Ref } from 'vue';

export interface GlassSpotlightOptions {
  /** Minimum pointer travel (px) before updating CSS vars to prevent redundant repaints (Coda uses 8px). */
  thresholdPx?: number;
  /** Whether the surface is a compact control that should gently press-deform (Coda <= 160px rule). */
  pressDeform?: boolean;
  /** Disable updates (e.g. low-GPU mode or reduced motion). */
  isDisabled?: () => boolean;
}

/**
 * Computes Coda GlassSurface-style spotlight CSS custom properties for a pointer position inside a surface.
 * Exported as a pure function for deterministic testing.
 */
export function computeGlassSpotlightVars(
  localX: number,
  localY: number,
  width: number,
  height: number,
  pressed: boolean,
): Record<'--lg-spot-x' | '--lg-spot-y' | '--lg-spot-r' | '--lg-spot-o', string> {
  const safeW = Math.max(1, width);
  const safeH = Math.max(1, height);
  const cx = Math.max(0, Math.min(safeW, localX));
  const cy = Math.max(0, Math.min(safeH, localY));
  const radius = Math.max(44, Math.min(Math.max(safeW, safeH), 260) * 0.58);
  const glow = pressed ? 1 : 0.48;
  return {
    '--lg-spot-x': `${cx.toFixed(1)}px`,
    '--lg-spot-y': `${cy.toFixed(1)}px`,
    '--lg-spot-r': `${radius.toFixed(1)}px`,
    '--lg-spot-o': glow.toFixed(2),
  };
}

/**
 * Coda-inspired interactive Liquid Glass spotlight & specular rim follower.
 * Idle surfaces draw zero extra layers (`--lg-spot-o: 0`); light wakes smoothly on hover/touch
 * and tracks pointer/finger coordinates at display cadence via rAF coalescing.
 */
export function useGlassSpotlight(
  elRef: Ref<HTMLElement | null>,
  options: GlassSpotlightOptions = {},
) {
  const thresholdPx = options.thresholdPx ?? 6;
  let lastX = -9999;
  let lastY = -9999;
  let pendingX = 0;
  let pendingY = 0;
  let isPressed = false;
  let isActive = false;
  let rafId = 0;

  function applyVars(el: HTMLElement) {
    rafId = 0;
    if (!isActive || options.isDisabled?.()) {
      el.style.setProperty('--lg-spot-o', '0');
      el.classList.remove('lg-spot-active', 'lg-spot-pressed');
      return;
    }
    const rect = el.getBoundingClientRect();
    const vars = computeGlassSpotlightVars(pendingX - rect.left, pendingY - rect.top, rect.width, rect.height, isPressed);
    el.style.setProperty('--lg-spot-x', vars['--lg-spot-x']);
    el.style.setProperty('--lg-spot-y', vars['--lg-spot-y']);
    el.style.setProperty('--lg-spot-r', vars['--lg-spot-r']);
    el.style.setProperty('--lg-spot-o', vars['--lg-spot-o']);
    el.classList.add('lg-spot-active');
    if (options.pressDeform && isPressed) {
      el.classList.add('lg-spot-pressed');
    } else {
      el.classList.remove('lg-spot-pressed');
    }
  }

  function scheduleUpdate(el: HTMLElement) {
    if (rafId) return;
    rafId = requestAnimationFrame(() => applyVars(el));
  }

  function onPointerMove(e: PointerEvent) {
    const el = elRef.value;
    if (!el || options.isDisabled?.()) return;
    const dx = e.clientX - lastX;
    const dy = e.clientY - lastY;
    if (isActive && dx * dx + dy * dy < thresholdPx * thresholdPx) return;
    lastX = e.clientX;
    lastY = e.clientY;
    pendingX = e.clientX;
    pendingY = e.clientY;
    isActive = true;
    scheduleUpdate(el);
  }

  function onPointerDown(e: PointerEvent) {
    const el = elRef.value;
    if (!el || options.isDisabled?.()) return;
    isPressed = true;
    isActive = true;
    lastX = e.clientX;
    lastY = e.clientY;
    pendingX = e.clientX;
    pendingY = e.clientY;
    scheduleUpdate(el);
  }

  function onPointerUpOrLeave() {
    const el = elRef.value;
    isPressed = false;
    isActive = false;
    lastX = -9999;
    lastY = -9999;
    if (!el) return;
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
    el.style.setProperty('--lg-spot-o', '0');
    el.classList.remove('lg-spot-active', 'lg-spot-pressed');
  }

  onMounted(() => {
    const el = elRef.value;
    if (!el) return;
    el.addEventListener('pointermove', onPointerMove, { passive: true });
    el.addEventListener('pointerdown', onPointerDown, { passive: true });
    el.addEventListener('pointerup', onPointerUpOrLeave, { passive: true });
    el.addEventListener('pointercancel', onPointerUpOrLeave, { passive: true });
    el.addEventListener('pointerleave', onPointerUpOrLeave, { passive: true });
  });

  onUnmounted(() => {
    const el = elRef.value;
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
    if (!el) return;
    el.removeEventListener('pointermove', onPointerMove);
    el.removeEventListener('pointerdown', onPointerDown);
    el.removeEventListener('pointerup', onPointerUpOrLeave);
    el.removeEventListener('pointercancel', onPointerUpOrLeave);
    el.removeEventListener('pointerleave', onPointerUpOrLeave);
  });
}
