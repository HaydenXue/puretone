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
  reloadLocal?: boolean;
  resumeLocal?: boolean;
  songId?: string;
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
  songId?: string;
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
  disconnect(options?: { resumeLocal?: boolean }): Promise<DlnaCastResult>;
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
    if (Object.prototype.hasOwnProperty.call(CAST_EXT_MIME, ext)) return CAST_EXT_MIME[ext];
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
  const match = /^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?$/.exec(withoutScheme);
  if (!match) return '';
  const parts = match[1].split('.');
  if (parts.some((part) => Number(part) > 255 || String(Number(part)) !== part)) return '';
  const [a, b] = parts.map(Number);
  const lan = a === 10 || (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) || (a === 169 && b === 254);
  const port = Number(match[2] || 1900);
  if (!lan || port <= 0 || port > 65535) return '';
  return match[1] + ':' + port;
}

async function runCastCommand(
  send: () => Promise<DlnaCastResult>,
  errorCode: string,
  message: string,
): Promise<DlnaCastResult> {
  if (!isAndroidNative()) {
    return { ok: false, errorCode: 'UNSUPPORTED_PLATFORM', errorMessage: '仅 Android 端支持 DLNA 投放' };
  }
  try {
    const result = await send();
    return { ...result, ok: Boolean(result?.ok) };
  } catch (err) {
    return { ok: false, errorCode, errorMessage: err instanceof Error ? err.message : message };
  }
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

  cast(request: DlnaCastRequest) {
    return runCastCommand(() => DlnaCastNative.cast(request), 'CAST_FAILED', '投放失败');
  },

  switchTrack(request: DlnaCastRequest) {
    return runCastCommand(() => DlnaCastNative.switchTrack(request), 'CAST_FAILED', '切换投放曲目失败');
  },

  control(options: Parameters<DlnaCastPluginInterface['control']>[0]) {
    return runCastCommand(() => DlnaCastNative.control(options), 'CONTROL_FAILED', '控制失败');
  },

  setVolume(volume: number) {
    const level = Math.max(0, Math.min(100, Math.round(volume)));
    return runCastCommand(() => DlnaCastNative.setVolume({ volume: level }), 'CONTROL_FAILED', '音量调节失败');
  },

  disconnect(resumeLocal?: boolean) {
    return runCastCommand(() => DlnaCastNative.disconnect({ resumeLocal }), 'DISCONNECT_FAILED', '断开投放失败');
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
