import { tauriInvoke, tauriListen } from './runtime';
import type { NativeHttpRequestOptions, NativeHttpResponse } from '@/native/echoHttp';
import type {
  AudioCacheStats,
  EqPresetId,
  MediaCommandEvent,
  PlaybackRecoveryEvent,
  PlayerErrorEvent,
  PlayerStateEvent,
  PlayerStateSnapshot,
  PlayerTimeEvent,
  PlayerTrackMetadata,
} from '@/native/echoPlayer';
import type {
  AppLaunchFlags,
  AudioDownloadProgressEvent,
  DownloadAudioFileOptions,
  DownloadAudioFileResult,
  LocalAudioScanOptions,
  LocalAudioScanResult,
  PickedLocalFolderResult,
  SnapshotCacheStats,
} from '@/native/echoSystem';

export interface DesktopAudioOutputDevice {
  id: string;
  name: string;
  isDefault: boolean;
  isSelected: boolean;
}

export type DesktopWindowAction = 'minimize' | 'toggleMaximize' | 'close' | 'hideToTray' | 'toggleFullscreen';

export interface DesktopWindowState {
  maximized: boolean;
  fullscreen: boolean;
  platform: 'windows' | 'macos' | 'linux' | string;
}

export const tauriHttpBridge = {
  request(options: NativeHttpRequestOptions): Promise<NativeHttpResponse> {
    return tauriInvoke<NativeHttpResponse>('echo_http_request', { options });
  },
  cancel(requestId: string): Promise<void> {
    return tauriInvoke<void>('echo_http_cancel', { requestId });
  },
};

export const tauriPlayerBridge = {
  load(options: {
    url: string;
    headers?: Record<string, string>;
    metadata: PlayerTrackMetadata;
    autoPlay?: boolean;
    trackSeq: number;
    cacheKey?: string;
    queueIndex?: number;
    startPositionMs?: number;
    isRecovery?: boolean;
    variantId?: string;
    audioTrackIndex?: number;
  }): Promise<void> {
    return tauriInvoke<void>('echo_player_load', { options });
  },
  play(): Promise<void> {
    return tauriInvoke<void>('echo_player_play');
  },
  pause(): Promise<void> {
    return tauriInvoke<void>('echo_player_pause');
  },
  fadeOutAndPause(durationMs: number): Promise<void> {
    return tauriInvoke<void>('echo_player_fade_out_pause', { durationMs });
  },
  stop(): Promise<void> {
    return tauriInvoke<void>('echo_player_stop');
  },
  seek(positionMs: number): Promise<void> {
    return tauriInvoke<void>('echo_player_seek', { positionMs });
  },
  setVolume(volume: number): Promise<void> {
    return tauriInvoke<void>('echo_player_set_volume', { volume });
  },
  setSpeed(speed: number): Promise<void> {
    return tauriInvoke<void>('echo_player_set_speed', { speed });
  },
  setRepeatOne(enabled: boolean): Promise<void> {
    return tauriInvoke<void>('echo_player_set_repeat_one', { enabled });
  },
  setEqPreset(preset: EqPresetId): Promise<void> {
    return tauriInvoke<void>('echo_player_set_eq_preset', { preset });
  },
  setEqBands(bands: number[]): Promise<void> {
    return tauriInvoke<void>('echo_player_set_eq_bands', { bands });
  },
  setOutputGainDb(gainDb: number): Promise<void> {
    return tauriInvoke<void>('echo_player_set_output_gain', { gainDb });
  },
  updateMetadata(metadata: PlayerTrackMetadata): Promise<void> {
    return tauriInvoke<void>('echo_player_update_metadata', { metadata });
  },
  getState(): Promise<PlayerStateSnapshot> {
    return tauriInvoke<PlayerStateSnapshot>('echo_player_get_state');
  },
  getAudioCacheStats(): Promise<AudioCacheStats> {
    return tauriInvoke<AudioCacheStats>('echo_player_cache_stats');
  },
  setAudioCacheMaxMb(maxMb: number): Promise<AudioCacheStats> {
    return tauriInvoke<AudioCacheStats>('echo_player_set_cache_max_mb', { maxMb });
  },
  isTrackCached(cacheKey: string): Promise<{ cached: boolean }> {
    return tauriInvoke<{ cached: boolean }>('echo_player_is_cached', { cacheKey });
  },
  removeCachedTrack(cacheKey: string): Promise<{ removed: boolean }> {
    return tauriInvoke<{ removed: boolean }>('echo_player_remove_cached', { cacheKey });
  },
  clearAudioCache(): Promise<{ cleared: boolean }> {
    return tauriInvoke<{ cleared: boolean }>('echo_player_clear_cache');
  },
  listAudioDevices(): Promise<DesktopAudioOutputDevice[]> {
    return tauriInvoke<DesktopAudioOutputDevice[]>('echo_player_list_devices');
  },
  setAudioDevice(deviceId: string): Promise<{ ok: boolean }> {
    return tauriInvoke<{ ok: boolean }>('echo_player_set_device', { deviceId });
  },
  onTimeUpdate(cb: (ev: PlayerTimeEvent) => void): Promise<() => void> {
    return tauriListen<PlayerTimeEvent>('echo-player://time-update', cb);
  },
  onStateChange(cb: (ev: PlayerStateEvent) => void): Promise<() => void> {
    return tauriListen<PlayerStateEvent>('echo-player://state-change', cb);
  },
  onError(cb: (ev: PlayerErrorEvent) => void): Promise<() => void> {
    return tauriListen<PlayerErrorEvent>('echo-player://error', cb);
  },
  onMediaCommand(cb: (ev: MediaCommandEvent) => void): Promise<() => void> {
    return tauriListen<MediaCommandEvent>('echo-player://media-command', cb);
  },
  onPlaybackRecovery(cb: (ev: PlaybackRecoveryEvent) => void): Promise<() => void> {
    return tauriListen<PlaybackRecoveryEvent>('echo-player://playback-recovery', cb);
  },
};

export const tauriSystemBridge = {
  kvGet(key: string): Promise<{ value: string | null }> {
    return tauriInvoke<{ value: string | null }>('echo_sys_kv_get', { key });
  },
  kvSet(key: string, value: string): Promise<void> {
    return tauriInvoke<void>('echo_sys_kv_set', { key, value });
  },
  kvDelete(key: string): Promise<void> {
    return tauriInvoke<void>('echo_sys_kv_delete', { key });
  },
  kvKeys(prefix: string): Promise<{ keys: string[] }> {
    return tauriInvoke<{ keys: string[] }>('echo_sys_kv_keys', { prefix });
  },
  getSnapshotCacheStats(): Promise<SnapshotCacheStats> {
    return tauriInvoke<SnapshotCacheStats>('echo_sys_snapshot_stats');
  },
  clearSnapshotCache(): Promise<{ cleared: boolean }> {
    return tauriInvoke<{ cleared: boolean }>('echo_sys_snapshot_clear');
  },
  getLaunchFlags(): Promise<AppLaunchFlags> {
    return tauriInvoke<AppLaunchFlags>('echo_sys_launch_flags');
  },
  pickLocalAudioFolder(): Promise<PickedLocalFolderResult> {
    return tauriInvoke<PickedLocalFolderResult>('echo_sys_pick_audio_folder');
  },
  scanLocalAudio(options: LocalAudioScanOptions): Promise<LocalAudioScanResult> {
    return tauriInvoke<LocalAudioScanResult>('echo_sys_scan_local_audio', { options });
  },
  downloadAudioFile(options: DownloadAudioFileOptions): Promise<DownloadAudioFileResult> {
    return tauriInvoke<DownloadAudioFileResult>('echo_sys_download_audio', { options });
  },
  cancelAudioDownload(taskId: string): Promise<{ cancelled: boolean }> {
    return tauriInvoke<{ cancelled: boolean }>('echo_sys_cancel_download', { taskId });
  },
  saveImageToPictures(base64Image: string, fileName?: string): Promise<{ saved: boolean; path?: string }> {
    return tauriInvoke<{ saved: boolean; path?: string }>('echo_sys_save_image', { base64Image, fileName });
  },
  openExternalUrl(url: string): Promise<{ opened: boolean }> {
    return tauriInvoke<{ opened: boolean }>('echo_sys_open_external', { url });
  },
  windowAction(action: DesktopWindowAction): Promise<DesktopWindowState> {
    return tauriInvoke<DesktopWindowState>('echo_sys_window_action', { action });
  },
  getWindowState(): Promise<DesktopWindowState> {
    return tauriInvoke<DesktopWindowState>('echo_sys_window_state');
  },
  setWindowTheme(dark: boolean): Promise<void> {
    return tauriInvoke<void>('echo_sys_set_theme', { dark });
  },
  setCloseToTray(enabled: boolean): Promise<void> {
    return tauriInvoke<void>('echo_sys_set_close_to_tray', { enabled });
  },
  exitApp(): Promise<void> {
    return tauriInvoke<void>('echo_sys_exit_app');
  },
  onDeepLink(cb: (ev: { url: string }) => void): Promise<() => void> {
    return tauriListen<{ url: string }>('echo-sys://deep-link', cb);
  },
  onAudioDownloadProgress(cb: (ev: AudioDownloadProgressEvent) => void): Promise<() => void> {
    return tauriListen<AudioDownloadProgressEvent>('echo-sys://audio-download-progress', cb);
  },
  onWindowStateChange(cb: (ev: DesktopWindowState) => void): Promise<() => void> {
    return tauriListen<DesktopWindowState>('echo-sys://window-state', cb);
  },
};
