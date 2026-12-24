import { Capacitor, registerPlugin, type PluginListenerHandle } from '@capacitor/core';

export type DlnaCastPhase =
  | 'idle'
  | 'connecting'
  | 'playing'
  | 'paused'
  | 'buffering'
  | 'stopped'
  | 'error';

export interface DlnaCastDevice {
  id: string;
  name: string;
  address: string;
  isTv: boolean;
}

export interface DlnaCastState {
  casting: boolean;
  device: DlnaCastDevice | null;
  phase: DlnaCastPhase;
  title: string;
  artist: string;
  album: string;
  coverUrl: string;
  positionMs: number;
  durationMs: number;
  volume: number;
  mimeType: string;
  isTrial: boolean;
  errorCode: string;
  errorMessage: string;
  trackSeq?: number;
}

export interface DlnaCastRequest {
  device: DlnaCastDevice;
  url: string;
  title: string;
  artist?: string;
  album?: string;
  coverUrl?: string;
  durationMs?: number;
  mimeType?: string;
  headers?: Record<string, string>;
  isTrial?: boolean;
  trackSeq?: number;
}

export interface DlnaCastSearchResult {
  devices: DlnaCastDevice[];
  errorCode?: string;
  errorMessage?: string;
}

export interface DlnaCastResult {
  ok: boolean;
  state?: DlnaCastState;
  errorCode?: string;
  errorMessage?: string;
}

export interface DlnaCastPluginInterface {
  isSupported(): Promise<{ supported: boolean }>;
  getState(): Promise<{ state: DlnaCastState }>;
  search(options?: { timeoutMs?: number; unicastTargets?: string[] }): Promise<DlnaCastSearchResult>;
  cast(options: DlnaCastRequest): Promise<DlnaCastResult>;
  switchTrack(options: DlnaCastRequest): Promise<DlnaCastResult>;
  control(options: {
    action: 'play' | 'pause' | 'seek' | 'volume';
    positionMs?: number;
    volume?: number;
  }): Promise<DlnaCastResult>;
  setVolume(options: { volume: number }): Promise<DlnaCastResult>;
  disconnect(): Promise<DlnaCastResult>;
  addListener(
    eventName: 'castState',
    listener: (event: { state: DlnaCastState }) => void,
  ): Promise<PluginListenerHandle>;
  removeAllListeners(): Promise<void>;
}

const DlnaCastNative = registerPlugin<DlnaCastPluginInterface>('DlnaCast');

function isAndroidNative(): boolean {
  return Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'android';
}

const CAST_EXT_MIME: Record<string, string> = {
  mp3: 'audio/mpeg',
  flac: 'audio/flac',
  m4a: 'audio/mp4',
  aac: 'audio/aac',
};

const CAST_UNSUPPORTED_EXT = new Set([
  'wav',
  'ogg',
  'oga',
  'ape',
  'dsf',
  'dff',
  'wma',
  'opus',
  'mka',
  'aif',
  'aiff',
  'alac',
  'm4b',
  'ts',
  'm3u8',
  'mp4',
]);

/** Mirrors DlnaMimeSupport in DlnaCastController for immediate UI feedback. */
export function guessCastMimeType(url: string, quality?: string | null): string {
  const clean = String(url || '').trim();
  const path = clean.split('#')[0].split('?')[0];
  const segment = path.substring(path.lastIndexOf('/') + 1);
  const dot = segment.lastIndexOf('.');
  const ext = dot >= 0 ? segment.slice(dot + 1).toLowerCase() : '';
  if (ext) {
    if (CAST_EXT_MIME[ext]) return CAST_EXT_MIME[ext];
    if (CAST_UNSUPPORTED_EXT.has(ext)) return '';
  }
  if (quality === 'flac' || quality === 'high') return 'audio/flac';
  return 'audio/mpeg';
}

export function hasCastBlockingHeaders(headers?: Record<string, string> | null): boolean {
  if (!headers) return false;
  return Object.entries(headers).some(([key, value]) => Boolean(key?.trim() && String(value ?? '').trim()));
}

/** Normalizes a user-entered renderer IP into an SSDP unicast target ("ip:1900"). */
export function normalizeUnicastTarget(raw: string): string {
  const clean = String(raw || '').trim();
  if (!clean) return '';
  const withoutScheme = clean.replace(/^https?:\/\//i, '').replace(/\/.*$/, '');
  if (!/^[0-9a-zA-Z.\-]+(?::\d{1,5})?$/.test(withoutScheme)) return '';
  if (withoutScheme.includes(':')) {
    const [host, port] = withoutScheme.split(':');
    const parsedPort = Number(port);
    if (!host || !Number.isInteger(parsedPort) || parsedPort <= 0 || parsedPort > 65535) return '';
    return `${host}:${parsedPort}`;
  }
  return `${withoutScheme}:1900`;
}

function fallbackUnsupported(): DlnaCastResult {
  return {
    ok: false,
    errorCode: 'UNSUPPORTED_PLATFORM',
    errorMessage: '仅 Android 端支持 DLNA 投放',
  };
}

export const dlnaCast = {
  async isSupported(): Promise<boolean> {
    if (!isAndroidNative()) return false;
    try {
      const res = await DlnaCastNative.isSupported();
      return Boolean(res?.supported);
    } catch {
      return false;
    }
  },

  async getState(): Promise<DlnaCastState | null> {
    if (!isAndroidNative()) return null;
    try {
      const res = await DlnaCastNative.getState();
      return res?.state || null;
    } catch {
      return null;
    }
  },

  async search(options?: { timeoutMs?: number; unicastTargets?: string[] }): Promise<DlnaCastSearchResult> {
    if (!isAndroidNative()) return { devices: [] };
    try {
      const res = await DlnaCastNative.search({
        timeoutMs: options?.timeoutMs ?? 4000,
        unicastTargets: options?.unicastTargets ?? [],
      });
      return {
        devices: Array.isArray(res?.devices) ? res.devices : [],
        errorCode: res?.errorCode || '',
        errorMessage: res?.errorMessage || '',
      };
    } catch (err: any) {
      return { devices: [], errorCode: 'SEARCH_FAILED', errorMessage: err?.message || '搜索设备失败' };
    }
  },

  async cast(request: DlnaCastRequest): Promise<DlnaCastResult> {
    if (!isAndroidNative()) return fallbackUnsupported();
    try {
      const res = await DlnaCastNative.cast(request);
      return {
        ok: Boolean(res?.ok),
        state: res?.state,
        errorCode: res?.errorCode || '',
        errorMessage: res?.errorMessage || '',
      };
    } catch (err: any) {
      return { ok: false, errorCode: 'CAST_FAILED', errorMessage: err?.message || '投放失败' };
    }
  },

  async switchTrack(request: DlnaCastRequest): Promise<DlnaCastResult> {
    if (!isAndroidNative()) return fallbackUnsupported();
    try {
      const res = await DlnaCastNative.switchTrack(request);
      return {
        ok: Boolean(res?.ok),
        state: res?.state,
        errorCode: res?.errorCode || '',
        errorMessage: res?.errorMessage || '',
      };
    } catch (err: any) {
      return { ok: false, errorCode: 'CAST_FAILED', errorMessage: err?.message || '切换投放曲目失败' };
    }
  },

  async control(options: {
    action: 'play' | 'pause' | 'seek' | 'volume';
    positionMs?: number;
    volume?: number;
  }): Promise<DlnaCastResult> {
    if (!isAndroidNative()) return fallbackUnsupported();
    try {
      const res = await DlnaCastNative.control(options);
      return {
        ok: Boolean(res?.ok),
        state: res?.state,
        errorCode: res?.errorCode || '',
        errorMessage: res?.errorMessage || '',
      };
    } catch (err: any) {
      return { ok: false, errorCode: 'CONTROL_FAILED', errorMessage: err?.message || '控制失败' };
    }
  },

  async setVolume(volume: number): Promise<DlnaCastResult> {
    if (!isAndroidNative()) return fallbackUnsupported();
    try {
      const res = await DlnaCastNative.setVolume({ volume: Math.max(0, Math.min(100, Math.round(volume))) });
      return {
        ok: Boolean(res?.ok),
        state: res?.state,
        errorCode: res?.errorCode || '',
        errorMessage: res?.errorMessage || '',
      };
    } catch (err: any) {
      return { ok: false, errorCode: 'CONTROL_FAILED', errorMessage: err?.message || '音量调节失败' };
    }
  },

  async disconnect(): Promise<DlnaCastResult> {
    if (!isAndroidNative()) return fallbackUnsupported();
    try {
      const res = await DlnaCastNative.disconnect();
      return { ok: Boolean(res?.ok), state: res?.state };
    } catch (err: any) {
      return { ok: false, errorCode: 'DISCONNECT_FAILED', errorMessage: err?.message || '断开投放失败' };
    }
  },

  async addListener(
    listener: (event: { state: DlnaCastState }) => void,
  ): Promise<PluginListenerHandle | null> {
    if (!isAndroidNative()) return null;
    try {
      return await DlnaCastNative.addListener('castState', listener);
    } catch {
      return null;
    }
  },
};
