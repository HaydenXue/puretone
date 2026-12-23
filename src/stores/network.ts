import { defineStore } from 'pinia';
import { computed, ref } from 'vue';
import { echoSystem } from '@/native/echoSystem';

/**
 * Lightweight reactive network & weak-network state store.
 * - Tracks online/offline transitions via browser/WebView events AND native Android ConnectivityManager
 *   (which explicitly allows TRANSPORT_VPN so TUN VPN toggles never stick WebView offline — Issue #66).
 * - Self-heals immediately whenever any `nativeHttpRequest` succeeds (`notifyNetworkAlive`).
 * - Tracks slow in-flight requests (> 2.5s) driven by `echoHttp.ts` without intrusive popups.
 * - Exposes `lastRecoveredAt` so views (Home, FM, AudioEffectSheet) and Player auto-heal once online.
 */

type SlowRequestObserver = (delta: 1 | -1) => void;
type NetworkAliveObserver = () => void;
const slowRequestObservers = new Set<SlowRequestObserver>();
const networkAliveObservers = new Set<NetworkAliveObserver>();

const OFFLINE_VERIFY_DEBOUNCE_MS = 1200;

export function registerSlowRequestObserver(fn: SlowRequestObserver): () => void {
  slowRequestObservers.add(fn);
  return () => slowRequestObservers.delete(fn);
}

export function notifySlowRequestDelta(delta: 1 | -1): void {
  for (const fn of slowRequestObservers) {
    try {
      fn(delta);
    } catch {
      // non-fatal
    }
  }
}

export function registerNetworkAliveObserver(fn: NetworkAliveObserver): () => void {
  networkAliveObservers.add(fn);
  return () => networkAliveObservers.delete(fn);
}

export function notifyNetworkAlive(): void {
  for (const fn of networkAliveObservers) {
    try {
      fn();
    } catch {
      // non-fatal
    }
  }
}

export type NetworkTransportType = 'wifi' | 'cellular' | 'ethernet' | 'unknown';

export const useNetworkStore = defineStore('network', () => {
  const isOnline = ref<boolean>(typeof navigator !== 'undefined' ? navigator.onLine !== false : true);
  const connectionType = ref<NetworkTransportType>('unknown');
  const isMetered = ref<boolean>(false);
  const slowRequestCount = ref<number>(0);
  const lastRecoveredAt = ref<number>(0);
  const lastOfflineAt = ref<number>(0);

  const isWeakNetwork = computed(() => isOnline.value && slowRequestCount.value > 0);
  const isCellular = computed(() => connectionType.value === 'cellular');

  let initialized = false;
  let unsubSlow: (() => void) | null = null;
  let unsubAlive: (() => void) | null = null;
  let unsubNativeNetwork: (() => void) | null = null;
  let pendingOfflineTimer: ReturnType<typeof setTimeout> | null = null;

  function clearPendingOfflineTimer() {
    if (pendingOfflineTimer !== null) {
      clearTimeout(pendingOfflineTimer);
      pendingOfflineTimer = null;
    }
  }

  function setOnline(next: boolean) {
    const normalized = Boolean(next);
    if (normalized) {
      clearPendingOfflineTimer();
    }
    const wasOffline = !isOnline.value;
    isOnline.value = normalized;
    if (!normalized) {
      lastOfflineAt.value = Date.now();
    } else if (wasOffline) {
      slowRequestCount.value = 0;
      lastRecoveredAt.value = Date.now();
    }
  }

  function applySlowDelta(delta: 1 | -1) {
    slowRequestCount.value = Math.max(0, slowRequestCount.value + delta);
  }

  function handleNetworkAlive() {
    clearPendingOfflineTimer();
    if (!isOnline.value) {
      setOnline(true);
    }
  }

  function triggerRecoverySignal() {
    clearPendingOfflineTimer();
    isOnline.value = true;
    slowRequestCount.value = 0;
    lastRecoveredAt.value = Date.now();
  }

  function applyTransport(transport?: NetworkTransportType, metered?: boolean) {
    if (transport === 'wifi' || transport === 'cellular' || transport === 'ethernet' || transport === 'unknown') {
      connectionType.value = transport;
    }
    if (typeof metered === 'boolean') {
      isMetered.value = metered;
    } else if (transport === 'cellular') {
      isMetered.value = true;
    } else if (transport === 'wifi' || transport === 'ethernet') {
      isMetered.value = false;
    }
  }

  async function syncNativeNetworkStatus(): Promise<boolean> {
    try {
      const res = await echoSystem.getNetworkStatus();
      const online = Boolean(res?.online);
      applyTransport(res?.transport, res?.isMetered);
      if (online) {
        if (!isOnline.value || pendingOfflineTimer !== null) {
          setOnline(true);
        }
      } else {
        setOnline(false);
      }
      return online;
    } catch {
      return isOnline.value;
    }
  }

  function scheduleOfflineVerify() {
    clearPendingOfflineTimer();
    pendingOfflineTimer = setTimeout(() => {
      pendingOfflineTimer = null;
      void syncNativeNetworkStatus();
    }, OFFLINE_VERIFY_DEBOUNCE_MS);
  }

  const handleWindowOnline = () => setOnline(true);
  const handleWindowOffline = () => scheduleOfflineVerify();
  const handleWindowFocus = () => {
    void syncNativeNetworkStatus();
  };
  const handleVisibilityChange = () => {
    if (typeof document !== 'undefined' && document.visibilityState === 'visible') {
      void syncNativeNetworkStatus();
    }
  };

  function init() {
    if (initialized) return;
    initialized = true;
    if (typeof navigator !== 'undefined') {
      isOnline.value = navigator.onLine !== false;
    }
    if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
      window.addEventListener('online', handleWindowOnline);
      window.addEventListener('offline', handleWindowOffline);
      window.addEventListener('focus', handleWindowFocus);
    }
    if (typeof document !== 'undefined' && typeof document.addEventListener === 'function') {
      document.addEventListener('visibilitychange', handleVisibilityChange);
    }
    unsubSlow = registerSlowRequestObserver(applySlowDelta);
    unsubAlive = registerNetworkAliveObserver(handleNetworkAlive);
    void echoSystem
      .onNetworkStatusChange((ev) => {
        applyTransport(ev.transport, ev.isMetered);
        if (ev.online) {
          setOnline(true);
        } else {
          scheduleOfflineVerify();
        }
      })
      .then((unsub) => {
        if (initialized) {
          unsubNativeNetwork = unsub;
        } else {
          unsub();
        }
      })
      .catch(() => {});
    void syncNativeNetworkStatus();
  }

  function dispose() {
    clearPendingOfflineTimer();
    if (typeof window !== 'undefined' && typeof window.removeEventListener === 'function') {
      window.removeEventListener('online', handleWindowOnline);
      window.removeEventListener('offline', handleWindowOffline);
      window.removeEventListener('focus', handleWindowFocus);
    }
    if (typeof document !== 'undefined' && typeof document.removeEventListener === 'function') {
      document.removeEventListener('visibilitychange', handleVisibilityChange);
    }
    if (unsubSlow) {
      unsubSlow();
      unsubSlow = null;
    }
    if (unsubAlive) {
      unsubAlive();
      unsubAlive = null;
    }
    if (unsubNativeNetwork) {
      unsubNativeNetwork();
      unsubNativeNetwork = null;
    }
    initialized = false;
  }

  return {
    isOnline,
    connectionType,
    isMetered,
    isCellular,
    slowRequestCount,
    isWeakNetwork,
    lastRecoveredAt,
    lastOfflineAt,
    setOnline,
    applyTransport,
    applySlowDelta,
    triggerRecoverySignal,
    syncNativeNetworkStatus,
    init,
    dispose,
  };
});
