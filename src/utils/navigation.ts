import type { Router } from 'vue-router';

const ROOT_TAB_PATHS = new Set<string>([
  '/',
  '/home',
  '/library',
  '/search',
  '/desktop',
  '/desktop/replay',
  '/desktop/plugins',
  '/desktop/settings',
  '/desktop/cloud',
  '/desktop/local',
  '/desktop/downloads',
  '/desktop/connect',
]);

const MAX_STACK_DEPTH = 40;
const WEBVIEW_BACK_WATCHDOG_MS = 85;

let trackedRouter: Router | null = null;
let routeStack: string[] = ['/'];
let forcedPopNext = false;
let backWatchdogTimer: ReturnType<typeof setTimeout> | null = null;

export function isRootAppRoute(path: string): boolean {
  const clean = String(path || '/').split('?')[0].split('#')[0] || '/';
  return ROOT_TAB_PATHS.has(clean);
}

export function getAppRouteStack(): readonly string[] {
  return routeStack;
}

export function resetAppRouteTrackerForTest(initialPath = '/'): void {
  if (backWatchdogTimer) {
    clearTimeout(backWatchdogTimer);
    backWatchdogTimer = null;
  }
  trackedRouter = null;
  routeStack = [initialPath];
  forcedPopNext = false;
}

export function consumeForcedPopTransition(): boolean {
  if (!forcedPopNext) return false;
  forcedPopNext = false;
  return true;
}

/**
 * Installs an in-memory route history tracker immune to Chromium Android WebView's
 * History Manipulation Intervention (which silently swallows `window.history.go(-1)`
 * back to Entry 0 when a pre-gesture `replaceState` occurred on cold start — Issue #118).
 */
export function installAppRouteTracker(router: Router): void {
  if (trackedRouter === router) return;
  trackedRouter = router;
  const initialFull = router.currentRoute.value.fullPath || '/';
  routeStack = [initialFull];

  router.afterEach((to) => {
    if (backWatchdogTimer) {
      clearTimeout(backWatchdogTimer);
      backWatchdogTimer = null;
    }
    const targetFull = to.fullPath || to.path || '/';
    const depth = Number(to.meta?.depth ?? 0);

    if (depth === 0 && isRootAppRoute(to.path)) {
      routeStack = [targetFull];
      return;
    }

    const top = routeStack[routeStack.length - 1];
    if (top === targetFull) return;

    // If navigating back to an ancestor already on the stack, unwind cleanly
    const prevIdx = routeStack.lastIndexOf(targetFull);
    if (prevIdx >= 0) {
      routeStack = routeStack.slice(0, prevIdx + 1);
      return;
    }

    routeStack.push(targetFull);
    if (routeStack.length > MAX_STACK_DEPTH) {
      routeStack = routeStack.slice(routeStack.length - MAX_STACK_DEPTH);
    }
  });
}

/**
 * Bulletproof back navigation across Android Capacitor WebView, iOS WKWebView & Desktop Tauri:
 * 1. Computes the deterministic previous route from the in-app stack (falling back to `/home` / `/`).
 * 2. Attempts native `router.back()` when WebView history reports a back entry.
 * 3. Arms an 85ms watchdog: if Chromium silently swallowed `history.go(-1)` (Issue #118),
 *    immediately unwinds via `router.replace(target)` with forced `ios-pop` transition!
 */
export function safeRouterBack(router: Router, fallbackPath = '/'): boolean {
  const curRoute = router.currentRoute.value;
  const curPath = curRoute.path || '/';
  const curFull = curRoute.fullPath || curPath;
  const curDepth = Number(curRoute.meta?.depth ?? 0);

  if (curDepth === 0 && isRootAppRoute(curPath) && routeStack.length <= 1) {
    return false;
  }

  let target = fallbackPath;
  if (routeStack.length > 1) {
    // Peek previous route without prematurely corrupting stack if native router.back succeeds
    target = routeStack[routeStack.length - 2] || fallbackPath;
  }
  if (target === curFull) {
    target = curPath === '/' || curPath === '/home' ? '/home' : fallbackPath;
  }

  if (backWatchdogTimer) {
    clearTimeout(backWatchdogTimer);
    backWatchdogTimer = null;
  }

  const hasNativeHistoryBack =
    typeof window !== 'undefined' &&
    window.history.length > 1 &&
    Boolean((window.history.state as { back?: string | null } | null)?.back);

  if (hasNativeHistoryBack) {
    forcedPopNext = true;
    router.back();
    backWatchdogTimer = setTimeout(() => {
      backWatchdogTimer = null;
      if (router.currentRoute.value.fullPath === curFull) {
        if (routeStack.length > 1) {
          routeStack = routeStack.slice(0, routeStack.length - 1);
        }
        forcedPopNext = true;
        void router.replace(target);
      }
    }, WEBVIEW_BACK_WATCHDOG_MS);
    return true;
  }

  if (routeStack.length > 1) {
    routeStack = routeStack.slice(0, routeStack.length - 1);
  }
  forcedPopNext = true;
  void router.replace(target);
  return true;
}
