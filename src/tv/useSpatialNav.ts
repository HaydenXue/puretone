import { onMounted, onUnmounted, type Ref } from 'vue';
import { echoSystem } from '@/native/echoSystem';

export type SpatialDirection = 'ArrowUp' | 'ArrowDown' | 'ArrowLeft' | 'ArrowRight';

export interface SpatialRect {
  left: number;
  top: number;
  width: number;
  height: number;
  right: number;
  bottom: number;
  cx: number;
  cy: number;
}

export interface SpatialCandidate<T = unknown> {
  item: T;
  rect: SpatialRect;
}

export function toSpatialRect(r: { left: number; top: number; width: number; height: number }): SpatialRect {
  const right = r.left + r.width;
  const bottom = r.top + r.height;
  return {
    left: r.left,
    top: r.top,
    width: r.width,
    height: r.height,
    right,
    bottom,
    cx: r.left + r.width / 2,
    cy: r.top + r.height / 2,
  };
}

/**
 * Pure geometric 4-way D-Pad spatial navigator (zero external dependencies).
 * Picks the closest candidate in the directional half-plane, heavily favoring elements
 * that share an overlapping alignment band on the orthogonal axis.
 */
export function findNextSpatialCandidate<T>(
  current: SpatialRect,
  candidates: Array<SpatialCandidate<T>>,
  direction: SpatialDirection,
): SpatialCandidate<T> | null {
  let best: SpatialCandidate<T> | null = null;
  let bestScore = Number.POSITIVE_INFINITY;

  for (const cand of candidates) {
    const r = cand.rect;
    if (r.width <= 0 || r.height <= 0) continue;

    let primary = 0;
    let secondary = 0;
    let aligned = false;

    if (direction === 'ArrowRight') {
      primary = r.cx - current.cx;
      if (primary <= 4) continue;
      secondary = Math.abs(r.cy - current.cy);
      aligned = r.bottom > current.top - 10 && r.top < current.bottom + 10;
    } else if (direction === 'ArrowLeft') {
      primary = current.cx - r.cx;
      if (primary <= 4) continue;
      secondary = Math.abs(r.cy - current.cy);
      aligned = r.bottom > current.top - 10 && r.top < current.bottom + 10;
    } else if (direction === 'ArrowDown') {
      primary = r.cy - current.cy;
      if (primary <= 4) continue;
      secondary = Math.abs(r.cx - current.cx);
      aligned = r.right > current.left - 8 && r.left < current.right + 8;
    } else {
      primary = current.cy - r.cy;
      if (primary <= 4) continue;
      secondary = Math.abs(r.cx - current.cx);
      aligned = r.right > current.left - 8 && r.left < current.right + 8;
    }

    // Strongly reward elements overlapping along the perpendicular axis (natural grid row/col)
    const orthogonalWeight = aligned ? 0.55 : 2.3;
    const score = primary + secondary * orthogonalWeight;
    if (score < bestScore) {
      bestScore = score;
      best = cand;
    }
  }

  return best;
}

export interface UseSpatialNavOptions {
  rootRef: Ref<HTMLElement | null>;
  isOverlayOpen?: () => boolean;
  isBlockedByGlobalModal?: () => boolean;
  onFocusChange?: (el: HTMLElement | null) => void;
  onKeyIntercept?: (rawKey: string, originalEvent?: KeyboardEvent) => boolean;
  onBack?: () => void;
  onMediaKey?: (key: 'MediaPlayPause' | 'MediaTrackNext' | 'MediaTrackPrevious') => void;
}

function isEditableInput(el: Element | null): boolean {
  if (!el) return false;
  const tag = el.tagName.toLowerCase();
  return tag === 'input' || tag === 'textarea' || (el as HTMLElement).isContentEditable;
}

export function isConfirmRemoteKey(rawKey: string, keyCode?: number): boolean {
  if (rawKey === 'Enter' || rawKey === ' ' || rawKey === 'Select' || rawKey === 'Accept' || rawKey === 'Execute') {
    return true;
  }
  return keyCode === 13 || keyCode === 23 || keyCode === 66 || keyCode === 160;
}

export function useSpatialNav(options: UseSpatialNavOptions) {
  const zoneMemory = new Map<string, HTMLElement>();
  let currentFocusedEl: HTMLElement | null = null;
  let removeNativeListener: (() => void) | null = null;
  let lastHandledKey = '';
  let lastHandledAt = 0;

  function getActiveGlobalModalScope(): HTMLElement | null {
    if (typeof document === 'undefined') return null;
    const modals = Array.from(document.querySelectorAll<HTMLElement>('[data-tv-scope="global-modal"]'));
    for (let i = modals.length - 1; i >= 0; i -= 1) {
      const m = modals[i];
      if (!m || !m.isConnected) continue;
      const rect = m.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) return m;
    }
    return null;
  }

  function getActiveScope(): HTMLElement | null {
    const globalModal = getActiveGlobalModalScope();
    if (globalModal) return globalModal;
    const root = options.rootRef.value;
    if (!root) return null;
    if (options.isOverlayOpen?.()) {
      const overlays = Array.from(root.querySelectorAll<HTMLElement>('[data-tv-scope="overlay"]'));
      for (let i = overlays.length - 1; i >= 0; i -= 1) {
        const ov = overlays[i];
        if (!ov || !ov.isConnected) continue;
        const rect = ov.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) return ov;
      }
    }
    return root;
  }

  function isElementFocusableInScope(el: HTMLElement | null, scope: HTMLElement | null): el is HTMLElement {
    if (!el || !scope || !el.isConnected || !scope.contains(el)) return false;
    if (!el.hasAttribute('data-tv-focusable')) return false;
    if (el.hasAttribute('disabled') || el.getAttribute('aria-disabled') === 'true') return false;
    const rect = el.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return false;
    const vw = typeof window !== 'undefined' ? window.innerWidth : 1920;
    // Reject elements clipped completely off the left/right edges of the TV viewport (Issue #51)
    if (vw > 0 && (rect.right <= 2 || rect.left >= vw - 2)) return false;
    const style = window.getComputedStyle(el);
    return style.visibility !== 'hidden' && style.display !== 'none';
  }

  function listFocusables(): HTMLElement[] {
    const scope = getActiveScope();
    if (!scope) return [];
    const nodes = Array.from(scope.querySelectorAll<HTMLElement>('[data-tv-focusable]'));
    return nodes.filter((el) => isElementFocusableInScope(el, scope));
  }

  function applyVirtualFocusClass(nextEl: HTMLElement | null) {
    const changed = currentFocusedEl !== nextEl;
    if (currentFocusedEl && currentFocusedEl !== nextEl) {
      currentFocusedEl.classList.remove('is-tv-focused');
    }
    currentFocusedEl = nextEl;
    if (nextEl) {
      nextEl.classList.add('is-tv-focused');
    }
    if (changed) {
      options.onFocusChange?.(nextEl);
    }
  }

  function focusElement(el: HTMLElement | null) {
    if (!el) return;
    applyVirtualFocusClass(el);
    try {
      el.focus({ preventScroll: true });
    } catch {
      try {
        el.focus();
      } catch {
        // Virtual focus class still keeps OK-key dispatch 100% functional on legacy TV WebViews
      }
    }
    const zone = el.closest<HTMLElement>('[data-tv-zone]')?.dataset.tvZone;
    if (zone) zoneMemory.set(zone, el);
    try {
      el.scrollIntoView({ behavior: 'smooth', block: 'nearest', inline: 'nearest' });
    } catch {
      try {
        el.scrollIntoView();
      } catch {
        // ignore legacy scrollIntoView errors
      }
    }
  }

  function resolveCurrentFocusable(focusables: HTMLElement[]): HTMLElement | null {
    const scope = getActiveScope();
    // Issue #104 fix: Authoritatively prefer virtual focus (`currentFocusedEl`) over `document.activeElement`
    // because many Android TV WebViews silently keep `document.activeElement` pinned on the first header tab ("发现")
    // after `el.focus({ preventScroll: true })`, causing Left/Right/OK to jump back to "发现"!
    if (currentFocusedEl && isElementFocusableInScope(currentFocusedEl, scope) && focusables.includes(currentFocusedEl)) {
      return currentFocusedEl;
    }
    const rawActive = document.activeElement as HTMLElement | null;
    const activeClosest = rawActive?.closest?.<HTMLElement>('[data-tv-focusable]') ?? null;
    if (activeClosest && focusables.includes(activeClosest)) {
      if (currentFocusedEl !== activeClosest) applyVirtualFocusClass(activeClosest);
      return activeClosest;
    }
    return null;
  }

  function focusFirstInScope(preferredSelector?: string) {
    const scope = getActiveScope();
    if (!scope) return;
    if (preferredSelector) {
      const target = scope.querySelector<HTMLElement>(preferredSelector);
      if (target && isElementFocusableInScope(target, scope)) {
        focusElement(target);
        return;
      }
    }
    const list = listFocusables();
    if (list.length > 0) focusElement(list[0]);
  }

  function moveFocus(direction: SpatialDirection): boolean {
    const focusables = listFocusables();
    if (!focusables.length) return false;

    const active = resolveCurrentFocusable(focusables);
    if (!active) {
      focusElement(focusables[0]);
      return true;
    }

    const currentZone = active.closest<HTMLElement>('[data-tv-zone]')?.dataset.tvZone;
    if (currentZone) zoneMemory.set(currentZone, active);

    const currentRect = toSpatialRect(active.getBoundingClientRect());
    const allCandidates: Array<SpatialCandidate<HTMLElement>> = [];
    const sameZoneCandidates: Array<SpatialCandidate<HTMLElement>> = [];
    for (const el of focusables) {
      if (el === active) continue;
      const cand: SpatialCandidate<HTMLElement> = { item: el, rect: toSpatialRect(el.getBoundingClientRect()) };
      allCandidates.push(cand);
      if (currentZone && el.closest<HTMLElement>('[data-tv-zone]')?.dataset.tvZone === currentZone) {
        sameZoneCandidates.push(cand);
      }
    }

    // Keep Left/Right D-Pad navigation locked inside topbar / dock when peers exist so focus never jumps randomly
    const preferSameZone =
      (direction === 'ArrowLeft' || direction === 'ArrowRight') &&
      (currentZone === 'topbar' || currentZone === 'dock') &&
      sameZoneCandidates.length > 0;
    const next =
      (preferSameZone ? findNextSpatialCandidate(currentRect, sameZoneCandidates, direction) : null) ||
      (preferSameZone ? null : findNextSpatialCandidate(currentRect, allCandidates, direction));
    if (!next) return false;

    // Restore zone memory when jumping back into the left navigation rail
    const nextZone = next.item.closest<HTMLElement>('[data-tv-zone]')?.dataset.tvZone;
    if (nextZone === 'rail' && currentZone !== 'rail') {
      const remembered = zoneMemory.get('rail');
      if (remembered && focusables.includes(remembered)) {
        focusElement(remembered);
        return true;
      }
    }

    focusElement(next.item);
    return true;
  }

  function handleKeyName(rawKey: string, originalEvent?: KeyboardEvent): boolean {
    const globalModal = getActiveGlobalModalScope();
    if (!globalModal && options.isBlockedByGlobalModal?.()) {
      return false;
    }

    const now = Date.now();
    // Deduplicate native dispatchKeyEvent + WebView synthetic keydown within 60ms
    if (!originalEvent) {
      lastHandledKey = rawKey;
      lastHandledAt = now;
    } else if (rawKey === lastHandledKey && now - lastHandledAt < 60) {
      originalEvent.preventDefault();
      return true;
    }

    if (
      rawKey === 'MediaPlayPause' ||
      rawKey === 'MediaTrackNext' ||
      rawKey === 'MediaTrackPrevious'
    ) {
      originalEvent?.preventDefault();
      options.onMediaKey?.(rawKey);
      return true;
    }

    if (!globalModal && options.onKeyIntercept?.(rawKey, originalEvent)) {
      return true;
    }

    const activeDom = document.activeElement as HTMLElement | null;
    const typing = isEditableInput(activeDom);

    if (rawKey === 'ArrowUp' || rawKey === 'ArrowDown' || rawKey === 'ArrowLeft' || rawKey === 'ArrowRight') {
      // Allow Left/Right cursor movement inside search input; Up/Down exits cleanly
      if (typing && (rawKey === 'ArrowLeft' || rawKey === 'ArrowRight')) {
        return false;
      }
      originalEvent?.preventDefault();
      return moveFocus(rawKey);
    }

    if (isConfirmRemoteKey(rawKey, originalEvent?.keyCode)) {
      if (typing) return false;
      const focusables = listFocusables();
      const target = resolveCurrentFocusable(focusables) || focusables[0] || null;
      if (target) {
        originalEvent?.preventDefault();
        focusElement(target);
        target.click();
        return true;
      }
      return false;
    }

    if (rawKey === 'Escape' || rawKey === 'Backspace') {
      if (typing && rawKey === 'Backspace') return false;
      originalEvent?.preventDefault();
      if (globalModal) {
        const closeBtn = globalModal.querySelector<HTMLElement>('[data-tv-modal-close]');
        if (closeBtn && !closeBtn.hasAttribute('disabled')) {
          closeBtn.click();
          return true;
        }
      }
      options.onBack?.();
      return true;
    }

    return false;
  }

  function onWindowKeyDown(ev: KeyboardEvent) {
    handleKeyName(ev.key, ev);
  }

  function onFocusIn(ev: FocusEvent) {
    const el = (ev.target as HTMLElement | null)?.closest?.<HTMLElement>('[data-tv-focusable]') ?? null;
    const scope = getActiveScope();
    if (el && isElementFocusableInScope(el, scope)) {
      applyVirtualFocusClass(el);
    }
  }

  onMounted(async () => {
    window.addEventListener('keydown', onWindowKeyDown, { passive: false });
    document.addEventListener('focusin', onFocusIn, true);
    removeNativeListener = await echoSystem.onTvKey((key) => {
      handleKeyName(key);
    });
    setTimeout(() => {
      if (!options.isBlockedByGlobalModal?.()) {
        focusFirstInScope('[data-tv-autofocus]');
      }
    }, 90);
  });

  onUnmounted(() => {
    window.removeEventListener('keydown', onWindowKeyDown);
    document.removeEventListener('focusin', onFocusIn, true);
    applyVirtualFocusClass(null);
    removeNativeListener?.();
    removeNativeListener = null;
  });

  return {
    focusFirstInScope,
    focusElement,
    moveFocus,
    getCurrentFocusedElement: () => currentFocusedEl,
  };
}
