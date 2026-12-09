import { defineStore } from 'pinia';
import { computed, ref } from 'vue';
import type { PlayMode, Song } from '@/types/music';
import { isDesktopRuntime } from '@/platform/runtime';
import {
  tauriConnectBridge,
  type ConnectPeerInfo,
  type ConnectPlaybackSnapshotPayload,
  type ConnectServerInfo,
  type ConnectTrackReceivedEvent,
} from '@/platform/tauriBridges';
import { Capacitor } from '@capacitor/core';
import { nativeHttpRequest } from '@/native/echoHttp';
import { echoSystem } from '@/native/echoSystem';

async function connectLanFetch(options: {
  method: 'GET' | 'POST' | 'PUT' | 'DELETE';
  url: string;
  headers?: Record<string, string>;
  body?: string;
  callTimeoutMs?: number;
}): Promise<{ status: number; body: string }> {
  if (Capacitor.isNativePlatform()) {
    const res = await echoSystem.lanHttpRequest({
      method: options.method,
      url: options.url,
      headers: options.headers,
      body: options.body,
      timeoutMs: options.callTimeoutMs || 5000,
    });
    return { status: res.status, body: res.body };
  }
  const res = await nativeHttpRequest(options);
  return { status: res.status, body: res.body || '' };
}
import {
  DEFAULT_WEBDAV_CONFIG,
  loadWebDavConfig,
  saveWebDavConfig,
  syncWebDavBidirectional,
  testWebDavConnection,
  type MeluneSyncEnvelope,
  type WebDavConfig,
} from './webdavSyncService';

const PAIRED_HOSTS_KEY = 'connect.pairedHosts.v1';
const LOCAL_DEVICE_ID_KEY = 'connect.localDeviceId.v1';

export interface PairedConnectHost {
  deviceId: string;
  deviceName: string;
  platform: string;
  hostIp: string;
  port: number;
  token: string;
  accountFp?: string;
  lastSeenAt: number;
  autoMatched?: boolean;
}

export interface RemoteHostStatus {
  deviceId: string;
  deviceName: string;
  playback: ConnectPlaybackSnapshotPayload;
}

export function deriveAccountConnectSecret(userid?: string | number | null): string {
  const clean = String(userid || '').trim();
  if (!clean) return '';
  return `user-${clean}:melune-connect-v1`;
}

async function hmacSha256Hex(secret: string, message: string): Promise<string> {
  const enc = new TextEncoder();
  const subtle = typeof globalThis !== 'undefined' ? globalThis.crypto?.subtle : undefined;
  if (subtle) {
    const key = await subtle.importKey(
      'raw',
      enc.encode(secret),
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['sign'],
    );
    const sig = await subtle.sign('HMAC', key, enc.encode(message));
    return Array.from(new Uint8Array(sig))
      .map((b) => b.toString(16).padStart(2, '0'))
      .join('');
  }
  return '';
}

async function sha256Fingerprint24(secret: string): Promise<string> {
  if (!secret) return '';
  const subtle = typeof globalThis !== 'undefined' ? globalThis.crypto?.subtle : undefined;
  if (!subtle) return '';
  const digest = await subtle.digest('SHA-256', new TextEncoder().encode(`melune-fp-v1:${secret}`));
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .slice(0, 24);
}

export const useConnectStore = defineStore('meluneConnect', () => {
  // PC Host Server Info
  const hostInfo = ref<ConnectServerInfo>({
    running: false,
    discoveryEnabled: true,
    deviceId: '',
    deviceName: 'MELUNE PC',
    hostIp: '127.0.0.1',
    port: 43828,
    pin: '',
    pairingUrl: '',
    accountFp: '',
    peers: [],
    connectedClients: [],
  });

  // Mobile / Client-Side Discovered & Paired PC Hosts
  const localClientDeviceId = ref('');
  const discoveredHosts = ref<ConnectPeerInfo[]>([]);
  const pairedHosts = ref<PairedConnectHost[]>([]);
  const activeRemoteHost = ref<PairedConnectHost | null>(null);
  const remoteStatus = ref<RemoteHostStatus | null>(null);
  const receivedTracks = ref<ConnectTrackReceivedEvent[]>([]);
  const lastHandoffNotice = ref('');

  // Cross-Network WebDAV Bidirectional Sync state
  const webdavConfig = ref<WebDavConfig>({ ...DEFAULT_WEBDAV_CONFIG });
  const webdavSyncing = ref(false);
  const webdavTesting = ref(false);

  const hasLivePeers = computed(
    () =>
      hostInfo.value.connectedClients.length > 0 ||
      hostInfo.value.peers.length > 0 ||
      discoveredHosts.value.length > 0 ||
      Boolean(activeRemoteHost.value),
  );

  let pcListenersBound = false;
  let hostPollTimer: ReturnType<typeof setInterval> | null = null;
  let remotePollTimer: ReturnType<typeof setInterval> | null = null;

  async function ensureLocalDeviceId(): Promise<string> {
    if (localClientDeviceId.value) return localClientDeviceId.value;
    const saved = await echoSystem.kvGetJson<string>(LOCAL_DEVICE_ID_KEY, '');
    if (saved) {
      localClientDeviceId.value = saved;
      return saved;
    }
    const prefix = isDesktopRuntime() ? 'pc' : 'mobile';
    const generated = `${prefix}-${Math.random().toString(36).slice(2, 10)}${Date.now().toString(36).slice(-4)}`;
    localClientDeviceId.value = generated;
    await echoSystem.kvSetJson(LOCAL_DEVICE_ID_KEY, generated);
    return generated;
  }

  async function hydrateConfig() {
    await ensureLocalDeviceId();
    const [savedHosts, savedDav] = await Promise.all([
      echoSystem.kvGetJson<PairedConnectHost[]>(PAIRED_HOSTS_KEY, []),
      loadWebDavConfig(),
    ]);
    if (Array.isArray(savedHosts)) {
      pairedHosts.value = savedHosts;
    }
    webdavConfig.value = savedDav;
  }

  async function persistPairedHosts() {
    await echoSystem.kvSetJson(PAIRED_HOSTS_KEY, pairedHosts.value.slice(0, 8));
  }

  async function refreshPcHostInfo() {
    if (!isDesktopRuntime()) return;
    try {
      hostInfo.value = await tauriConnectBridge.getInfo();
    } catch {
      // non-fatal
    }
  }

  async function syncAccountFingerprintToPc(userid?: string | number | null) {
    if (!isDesktopRuntime()) return;
    const secret = deriveAccountConnectSecret(userid);
    await tauriConnectBridge.setAccountSecret(secret).catch(() => {});
    await refreshPcHostInfo();
  }

  async function setDiscoveryEnabled(enabled: boolean) {
    if (!isDesktopRuntime()) return;
    hostInfo.value = await tauriConnectBridge.setDiscovery(enabled).catch(() => hostInfo.value);
  }

  async function setDeviceName(name: string) {
    if (!isDesktopRuntime()) return;
    hostInfo.value = await tauriConnectBridge.setDeviceName(name).catch(() => hostInfo.value);
  }

  async function rotatePin() {
    if (!isDesktopRuntime()) return;
    hostInfo.value = await tauriConnectBridge.rotatePin().catch(() => hostInfo.value);
  }

  async function pushPcPlaybackSnapshot(snapshot: ConnectPlaybackSnapshotPayload) {
    if (!isDesktopRuntime()) return;
    await tauriConnectBridge.updateSnapshot(snapshot).catch(() => {});
  }

  async function bindPcConnectHost(handlers: {
    onRemoteCommand: (command: string, value: unknown, fromName: string) => void;
    onHandoffIncoming: (payload: {
      queue: Song[];
      currentIndex: number;
      positionMs: number;
      isPlaying: boolean;
      playMode?: PlayMode;
    }, fromName: string) => void;
    onHandoffPulled: (toName: string) => void;
    onStatsMerge?: (payload: Record<string, any>, fromName: string) => void;
    onTrackReceived?: (ev: ConnectTrackReceivedEvent) => void;
  }) {
    if (!isDesktopRuntime() || pcListenersBound) return;
    pcListenersBound = true;
    await refreshPcHostInfo();

    await tauriConnectBridge.onRemoteCommand((ev) => {
      handlers.onRemoteCommand(ev.command, ev.value, ev.fromDeviceName);
    });
    await tauriConnectBridge.onHandoffIncoming((ev) => {
      const p = ev.payload || {};
      const queue = Array.isArray(p.queue) ? (p.queue as Song[]) : [];
      handlers.onHandoffIncoming(
        {
          queue,
          currentIndex: Number(p.currentIndex ?? 0),
          positionMs: Number(p.positionMs ?? 0),
          isPlaying: p.isPlaying !== false,
          playMode: p.playMode as PlayMode | undefined,
        },
        ev.fromDeviceName,
      );
      lastHandoffNotice.value = `已从「${ev.fromDeviceName}」无缝接力播放`;
    });
    await tauriConnectBridge.onHandoffPulled((ev) => {
      handlers.onHandoffPulled(ev.toDeviceName);
      lastHandoffNotice.value = `已流转至「${ev.toDeviceName}」继续播放`;
    });
    await tauriConnectBridge.onStatsMerge((ev) => {
      handlers.onStatsMerge?.(ev.payload, ev.fromDeviceName);
    });
    await tauriConnectBridge.onTrackReceived((ev) => {
      receivedTracks.value = [ev, ...receivedTracks.value].slice(0, 20);
      handlers.onTrackReceived?.(ev);
    });
    await tauriConnectBridge.onPeerConnected(() => {
      void refreshPcHostInfo();
    });

    if (hostPollTimer) clearInterval(hostPollTimer);
    hostPollTimer = setInterval(() => {
      void refreshPcHostInfo();
    }, 3500);
  }

  // ==================== CLIENT / MOBILE SIDE ZERO-FRICTION AUTO-PAIR & HANDOFF ====================

  async function trySilentAutoConnectPeer(
    peer: ConnectPeerInfo,
    userid?: string | number | null,
    clientDeviceName = '弥音手机端',
  ): Promise<PairedConnectHost | null> {
    const base = `http://${peer.hostIp}:${peer.port}`;

    // 1. Check already-paired token first
    const existing = pairedHosts.value.find(
      (h) => h.deviceId === peer.deviceId || (h.hostIp === peer.hostIp && h.port === peer.port),
    );
    if (existing?.token) {
      const check = await nativeHttpRequest({
        method: 'GET',
        url: `${base}/api/v1/status`,
        headers: { Authorization: `Bearer ${existing.token}` },
        callTimeoutMs: 4000,
      }).catch(() => null);
      if (check && check.status === 200) {
        existing.hostIp = peer.hostIp;
        existing.port = peer.port;
        existing.deviceName = peer.deviceName;
        existing.lastSeenAt = Date.now();
        await persistPairedHosts();
        return existing;
      }
    }

    // 2. Zero-scan same-account HMAC auto-handshake!
    const secret = deriveAccountConnectSecret(userid);
    if (!secret || !peer.accountFp) return null;
    const myFp = await sha256Fingerprint24(secret);
    if (!myFp || myFp !== peer.accountFp) return null;

    const chalRes = await connectLanFetch({
      method: 'GET',
      url: `${base}/api/v1/challenge`,
      callTimeoutMs: 4000,
    }).catch(() => null);
    if (!chalRes || chalRes.status !== 200) return null;
    const chal = JSON.parse(chalRes.body || '{}');
    const nonce = String(chal.nonce || '');
    if (!nonce) return null;

    const cid = await ensureLocalDeviceId();
    const proof = await hmacSha256Hex(secret, `${nonce}:${cid}`);
    if (!proof) return null;

    const authRes = await connectLanFetch({
      method: 'POST',
      url: `${base}/api/v1/auth/auto`,
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        nonce,
        clientDeviceId: cid,
        clientDeviceName,
        platform: isDesktopRuntime() ? 'desktop' : 'android',
        proof,
      }),
      callTimeoutMs: 5000,
    }).catch(() => null);

    if (!authRes || authRes.status !== 200) return null;
    const authJson = JSON.parse(authRes.body || '{}');
    if (!authJson.ok || !authJson.token) return null;

    const paired: PairedConnectHost = {
      deviceId: String(authJson.deviceId || peer.deviceId),
      deviceName: String(authJson.deviceName || peer.deviceName),
      platform: peer.platform || 'windows',
      hostIp: peer.hostIp,
      port: peer.port,
      token: String(authJson.token),
      accountFp: peer.accountFp,
      lastSeenAt: Date.now(),
      autoMatched: true,
    };
    upsertPairedHost(paired);
    await persistPairedHosts();
    return paired;
  }

  async function pairWithHostByPin(options: {
    hostIp: string;
    port: number;
    pin: string;
    clientDeviceName?: string;
  }): Promise<{ ok: boolean; host?: PairedConnectHost; error?: string }> {
    const cleanIp = options.hostIp.trim();
    const port = Number(options.port || 43828);
    const pin = options.pin.trim();
    if (!cleanIp || !pin) {
      return { ok: false, error: '请输入电脑局域网 IP 和 6 位配对码' };
    }
    const cid = await ensureLocalDeviceId();
    try {
      const res = await connectLanFetch({
        method: 'POST',
        url: `http://${cleanIp}:${port}/api/v1/auth/pair`,
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          pin,
          clientDeviceId: cid,
          clientDeviceName: options.clientDeviceName || '弥音手机端',
          platform: isDesktopRuntime() ? 'desktop' : 'android',
        }),
        callTimeoutMs: 6000,
      });
      const data = JSON.parse(res.body || '{}');
      if (res.status !== 200 || !data.ok || !data.token) {
        return { ok: false, error: data.error || '配对码不正确或电脑未开启接力服务' };
      }
      const host: PairedConnectHost = {
        deviceId: String(data.deviceId || `pc-${cleanIp}`),
        deviceName: String(data.deviceName || `MELUNE PC (${cleanIp})`),
        platform: 'windows',
        hostIp: cleanIp,
        port,
        token: String(data.token),
        lastSeenAt: Date.now(),
        autoMatched: false,
      };
      upsertPairedHost(host);
      await persistPairedHosts();
      activeRemoteHost.value = host;
      void pollActiveRemoteStatus();
      return { ok: true, host };
    } catch (err: any) {
      return { ok: false, error: err?.message || '无法连接到电脑，请确认处于同一 Wi-Fi' };
    }
  }

  function upsertPairedHost(host: PairedConnectHost) {
    const idx = pairedHosts.value.findIndex((h) => h.deviceId === host.deviceId);
    if (idx >= 0) {
      pairedHosts.value[idx] = host;
    } else {
      pairedHosts.value.unshift(host);
    }
  }

  async function scanLanHostsOnce(userid?: string | number | null) {
    if (isDesktopRuntime()) return;
    const peers = await echoSystem.getDiscoveredLanPeers().catch(() => []);
    discoveredHosts.value = peers;
    for (const p of peers) {
      const auto = await trySilentAutoConnectPeer(p, userid).catch(() => null);
      if (auto && !activeRemoteHost.value) {
        activeRemoteHost.value = auto;
      }
    }
  }

  async function pollActiveRemoteStatus(): Promise<RemoteHostStatus | null> {
    const host = activeRemoteHost.value;
    if (!host) return null;
    try {
      const res = await connectLanFetch({
        method: 'GET',
        url: `http://${host.hostIp}:${host.port}/api/v1/status`,
        headers: { Authorization: `Bearer ${host.token}` },
        callTimeoutMs: 4500,
      });
      if (res.status === 200) {
        const data = JSON.parse(res.body || '{}');
        if (data.ok && data.playback) {
          remoteStatus.value = {
            deviceId: String(data.deviceId || host.deviceId),
            deviceName: String(data.deviceName || host.deviceName),
            playback: data.playback as ConnectPlaybackSnapshotPayload,
          };
          return remoteStatus.value;
        }
      }
    } catch {
      // non-fatal
    }
    return null;
  }

  function startRemoteStatusPolling() {
    if (remotePollTimer) clearInterval(remotePollTimer);
    void pollActiveRemoteStatus();
    remotePollTimer = setInterval(() => {
      if (activeRemoteHost.value) {
        void pollActiveRemoteStatus();
      }
    }, 1400);
  }

  function stopRemoteStatusPolling() {
    if (remotePollTimer) {
      clearInterval(remotePollTimer);
      remotePollTimer = null;
    }
  }

  async function sendRemoteControl(command: string, value?: unknown): Promise<boolean> {
    const host = activeRemoteHost.value;
    if (!host) return false;
    try {
      const res = await connectLanFetch({
        method: 'POST',
        url: `http://${host.hostIp}:${host.port}/api/v1/control`,
        headers: {
          Authorization: `Bearer ${host.token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ command, value }),
        callTimeoutMs: 4500,
      });
      if (res.status === 200) {
        setTimeout(() => void pollActiveRemoteStatus(), 180);
        return true;
      }
    } catch {
      // ignore
    }
    return false;
  }

  async function pushHandoffToRemoteHost(payload: {
    queue: Song[];
    currentIndex: number;
    positionMs: number;
    isPlaying: boolean;
    playMode: PlayMode;
  }): Promise<boolean> {
    const host = activeRemoteHost.value;
    if (!host) return false;
    try {
      const res = await connectLanFetch({
        method: 'POST',
        url: `http://${host.hostIp}:${host.port}/api/v1/handoff/push`,
        headers: {
          Authorization: `Bearer ${host.token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          queue: payload.queue.slice(0, 150),
          currentIndex: payload.currentIndex,
          positionMs: payload.positionMs,
          isPlaying: payload.isPlaying,
          playMode: payload.playMode,
        }),
        callTimeoutMs: 8000,
      });
      if (res.status === 200) {
        setTimeout(() => void pollActiveRemoteStatus(), 250);
        return true;
      }
    } catch {
      // ignore
    }
    return false;
  }

  async function pullHandoffFromRemoteHost(): Promise<{
    ok: boolean;
    queue: Song[];
    currentIndex: number;
    positionMs: number;
    isPlaying: boolean;
    playMode: PlayMode;
  }> {
    const host = activeRemoteHost.value;
    if (!host) {
      return { ok: false, queue: [], currentIndex: 0, positionMs: 0, isPlaying: false, playMode: 'sequence' };
    }
    try {
      const res = await connectLanFetch({
        method: 'GET',
        url: `http://${host.hostIp}:${host.port}/api/v1/handoff/pull`,
        headers: { Authorization: `Bearer ${host.token}` },
        callTimeoutMs: 7000,
      });
      if (res.status === 200) {
        const data = JSON.parse(res.body || '{}');
        const pb = data.playback || {};
        let queue: Song[] = [];
        try {
          queue = JSON.parse(pb.queueJson || '[]');
        } catch {
          queue = [];
        }
        return {
          ok: queue.length > 0,
          queue,
          currentIndex: Math.max(0, Number(pb.currentIndex ?? 0)),
          positionMs: Math.max(0, Number(pb.positionMs ?? 0)),
          isPlaying: pb.isPlaying !== false,
          playMode: (pb.playMode as PlayMode) || 'sequence',
        };
      }
    } catch {
      // ignore
    }
    return { ok: false, queue: [], currentIndex: 0, positionMs: 0, isPlaying: false, playMode: 'sequence' };
  }

  // ==================== MOBILE FOREGROUND ZERO-FRICTION SYNERGY ====================
  let mobileSynergyTimer: ReturnType<typeof setInterval> | null = null;

  async function startMobileAutoSynergy(getUserId: () => string | number | null | undefined) {
    if (isDesktopRuntime()) return;
    await hydrateConfig();
    if (!activeRemoteHost.value && pairedHosts.value.length > 0) {
      activeRemoteHost.value = pairedHosts.value[0];
    }
    await echoSystem.startLanDiscovery().catch(() => {});
    void scanLanHostsOnce(getUserId());
    if (mobileSynergyTimer) clearInterval(mobileSynergyTimer);
    mobileSynergyTimer = setInterval(() => {
      if (typeof document !== 'undefined' && document.hidden) return;
      void scanLanHostsOnce(getUserId());
    }, 4500);
  }

  function stopMobileAutoSynergy() {
    if (mobileSynergyTimer) {
      clearInterval(mobileSynergyTimer);
      mobileSynergyTimer = null;
    }
    stopRemoteStatusPolling();
    void echoSystem.stopLanDiscovery().catch(() => {});
  }

  // ==================== WEBDAV ACTIONS ====================

  async function updateWebDavConfig(patch: Partial<WebDavConfig>) {
    webdavConfig.value = { ...webdavConfig.value, ...patch };
    await saveWebDavConfig(webdavConfig.value);
  }

  async function testWebDav() {
    webdavTesting.value = true;
    try {
      return await testWebDavConnection(webdavConfig.value);
    } finally {
      webdavTesting.value = false;
    }
  }

  async function runWebDavSync(localEnvelope: MeluneSyncEnvelope) {
    if (webdavSyncing.value) return { ok: false, message: '同步正在进行中' };
    webdavSyncing.value = true;
    try {
      const res = await syncWebDavBidirectional(webdavConfig.value, localEnvelope);
      if (res.ok) {
        webdavConfig.value = {
          ...webdavConfig.value,
          lastSyncAt: Date.now(),
          lastSyncSummary: res.message,
        };
        await saveWebDavConfig(webdavConfig.value);
      }
      return res;
    } finally {
      webdavSyncing.value = false;
    }
  }

  return {
    hostInfo,
    localClientDeviceId,
    discoveredHosts,
    pairedHosts,
    activeRemoteHost,
    remoteStatus,
    receivedTracks,
    lastHandoffNotice,
    webdavConfig,
    webdavSyncing,
    webdavTesting,
    hasLivePeers,
    ensureLocalDeviceId,
    hydrateConfig,
    refreshPcHostInfo,
    syncAccountFingerprintToPc,
    setDiscoveryEnabled,
    setDeviceName,
    rotatePin,
    pushPcPlaybackSnapshot,
    bindPcConnectHost,
    trySilentAutoConnectPeer,
    pairWithHostByPin,
    scanLanHostsOnce,
    pollActiveRemoteStatus,
    startRemoteStatusPolling,
    stopRemoteStatusPolling,
    startMobileAutoSynergy,
    stopMobileAutoSynergy,
    sendRemoteControl,
    pushHandoffToRemoteHost,
    pullHandoffFromRemoteHost,
    updateWebDavConfig,
    testWebDav,
    runWebDavSync,
  };
});
