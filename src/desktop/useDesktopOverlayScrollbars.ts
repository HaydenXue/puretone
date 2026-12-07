import { onMounted, onUnmounted } from 'vue';

export const OVERLAY_SCROLLBAR_HIDE_MS = 850;
export const OVERLAY_SCROLLBAR_ATTR = 'data-dt-scrolling';

/**
 * Lightweight macOS-style overlay scrollbar controller for Desktop WebView2/Chromium:
 * Scrollbar thumbs stay completely invisible while idle and smoothly fade in only
 * when a container is actively scrolling (automatically hiding again after `hideDelayMs`).
 */
export function createOverlayScrollbarController(
  targetDoc: Document | null = typeof document !== 'undefined' ? document : null,
  hideDelayMs = OVERLAY_SCROLLBAR_HIDE_MS,
) {
  const timers = new WeakMap<HTMLElement, ReturnType<typeof setTimeout>>();
  const activeEls = new Set<HTMLElement>();

  const markScrolling = (el: HTMLElement) => {
    const prev = timers.get(el);
    if (prev !== undefined) clearTimeout(prev);
    if (el.getAttribute(OVERLAY_SCROLLBAR_ATTR) !== 'true') {
      el.setAttribute(OVERLAY_SCROLLBAR_ATTR, 'true');
    }
    activeEls.add(el);
    const tid = setTimeout(() => {
      timers.delete(el);
      activeEls.delete(el);
      el.removeAttribute(OVERLAY_SCROLLBAR_ATTR);
    }, hideDelayMs);
    timers.set(el, tid);
  };

  const onScroll = (e: Event) => {
    const t = e.target;
    if (t instanceof HTMLElement) {
      markScrolling(t);
    } else if (t === targetDoc && targetDoc?.documentElement) {
      markScrolling(targetDoc.documentElement);
    }
  };

  const mount = () => {
    targetDoc?.addEventListener('scroll', onScroll, { capture: true, passive: true });
  };

  const unmount = () => {
    targetDoc?.removeEventListener('scroll', onScroll, true);
    for (const el of activeEls) {
      const tid = timers.get(el);
      if (tid !== undefined) clearTimeout(tid);
      timers.delete(el);
      el.removeAttribute(OVERLAY_SCROLLBAR_ATTR);
    }
    activeEls.clear();
  };

  return { mount, unmount, markScrolling };
}

export function useDesktopOverlayScrollbars(hideDelayMs = OVERLAY_SCROLLBAR_HIDE_MS) {
  const controller = createOverlayScrollbarController(
    typeof document !== 'undefined' ? document : null,
    hideDelayMs,
  );
  onMounted(() => controller.mount());
  onUnmounted(() => controller.unmount());
  return controller;
}
