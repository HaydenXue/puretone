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
  LocalAudioTrackInfo,
  PickedLocalFilesResult,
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
  miniMode?: boolean;
  platform: 'windows' | 'macos' | 'linux' | string;
}

export interface DesktopLyricsWindowState {
  visible: boolean;
  locked: boolean;
}

export interface DesktopLyricsSyncPayload {
  title: string;
  artist: string;
  currentLine: string;
  nextLine: string;
  translation: string;
  lineProgress: number;
  isPlaying: boolean;
  locked: boolean;
  dualLine: boolean;
  fontSize: 'standard' | 'large' | 'xlarge';
  colorPreset: 'dynamic' | 'white' | 'gold' | 'cyan';
  accentColor: string;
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
  pickLocalAudioFiles(): Promise<PickedLocalFilesResult> {
    return tauriInvoke<PickedLocalFilesResult>('echo_sys_pick_audio_files');
  },
  probeLocalAudioPaths(paths: string[]): Promise<LocalAudioTrackInfo[]> {
    return tauriInvoke<LocalAudioTrackInfo[]>('echo_sys_probe_local_audio_paths', { paths });
  },
  importDroppedAudio(fileName: string, dataBase64: string): Promise<LocalAudioTrackInfo> {
    return tauriInvoke<LocalAudioTrackInfo>('echo_sys_import_dropped_audio', { fileName, dataBase64 });
  },
  scanLocalAudio(options: LocalAudioScanOptions): Promise<LocalAudioScanResult> {
    return tauriInvoke<LocalAudioScanResult>('echo_sys_scan_local_audio', { options });
  },
  readCoverDataUrl(path: string): Promise<string | null> {
    return tauriInvoke<string | null>('echo_sys_read_cover_data_url', { path });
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
  saveTextFile(defaultName: string, content: string): Promise<{ saved: boolean; path?: string }> {
    return tauriInvoke<{ saved: boolean; path?: string }>('echo_sys_save_text_file', { defaultName, content });
  },
  openExternalUrl(url: string): Promise<{ opened: boolean }> {
    return tauriInvoke<{ opened: boolean }>('echo_sys_open_external', { url });
  },
  openFolder(path?: string): Promise<{ opened: boolean }> {
    return tauriInvoke<{ opened: boolean }>('echo_sys_open_folder', { path: path || '' });
  },
  revealInFolder(path: string): Promise<{ opened: boolean }> {
    return tauriInvoke<{ opened: boolean }>('echo_sys_reveal_in_folder', { path });
  },
  openAudioCacheDir(): Promise<{ opened: boolean }> {
    return tauriInvoke<{ opened: boolean }>('echo_sys_open_audio_cache_dir');
  },
  windowAction(action: DesktopWindowAction): Promise<DesktopWindowState> {
    return tauriInvoke<DesktopWindowState>('echo_sys_window_action', { action });
  },
  getWindowState(): Promise<DesktopWindowState> {
    return tauriInvoke<DesktopWindowState>('echo_sys_window_state');
  },
  setMiniMode(enabled: boolean): Promise<DesktopWindowState> {
    return tauriInvoke<DesktopWindowState>('echo_sys_set_mini_mode', { enabled });
  },
  toggleDesktopLyrics(visible: boolean): Promise<DesktopLyricsWindowState> {
    return tauriInvoke<DesktopLyricsWindowState>('echo_sys_desktop_lyrics_toggle', { visible });
  },
  setDesktopLyricsLocked(locked: boolean): Promise<DesktopLyricsWindowState> {
    return tauriInvoke<DesktopLyricsWindowState>('echo_sys_desktop_lyrics_set_locked', { locked });
  },
  resetDesktopLyricsPosition(): Promise<DesktopLyricsWindowState> {
    return tauriInvoke<DesktopLyricsWindowState>('echo_sys_desktop_lyrics_reset_pos');
  },
  getDesktopLyricsState(): Promise<DesktopLyricsWindowState> {
    return tauriInvoke<DesktopLyricsWindowState>('echo_sys_desktop_lyrics_state');
  },
  syncDesktopLyrics(payload: DesktopLyricsSyncPayload): Promise<void> {
    return tauriInvoke<void>('echo_sys_desktop_lyrics_sync', { payload });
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
  onDesktopLyricsStateChange(cb: (ev: DesktopLyricsWindowState) => void): Promise<() => void> {
    return tauriListen<DesktopLyricsWindowState>('echo-sys://desktop-lyrics-state', cb);
  },
  onDesktopLyricsSync(cb: (ev: DesktopLyricsSyncPayload) => void): Promise<() => void> {
    return tauriListen<DesktopLyricsSyncPayload>('echo-desktop-lyrics://sync', cb);
  },
  onMinimizedToTrayHint(cb: (ev: { closeToTray: boolean }) => void): Promise<() => void> {
    return tauriListen<{ closeToTray: boolean }>('echo-sys://minimized-to-tray-hint', cb);
  },
};
