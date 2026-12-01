import type { AudioQuality, ParsedLyrics, PinnedSource, Song, UnblockCandidate } from '@/types/music';
import type { NativeHttpRequestOptions, NativeHttpResponse } from '@/native/echoHttp';
import type {
  AiKaraokeModelProgressEvent,
  AiKaraokeSeparationProgressEvent,
  AiKaraokeStatus,
} from '@/native/echoPlayer';
import type {
  AudioDownloadProgressEvent,
  DownloadAudioFileOptions,
  DownloadAudioFileResult,
  HapticStyle,
  LocalAudioFolderInfo,
  LocalAudioScanResult,
  LocalAudioTrackInfo,
} from '@/native/echoSystem';

export type PluginLocalAudioTrack = LocalAudioTrackInfo;
export type PluginLocalAudioFolder = LocalAudioFolderInfo;
export type PluginLocalAudioScanResult = LocalAudioScanResult;

export const MELUNE_EXT_PROTOCOL = 'melune-ext/v1' as const;
export const MELUNE_REGISTRY_PROTOCOL = 'melune-registry/v1' as const;
export const DEFAULT_PLUGIN_REGISTRY_ID = 'xhd2005-melune-plugins' as const;
export const DEFAULT_PLUGIN_REGISTRY_REPO = 'xhd2005/melune-plugins' as const;
export const DEFAULT_PLUGIN_REGISTRY_URL =
  'https://raw.githubusercontent.com/xhd2005/melune-plugins/main/melune-registry.json' as const;

export type PluginLogLevel = 'info' | 'warn' | 'error';

export interface PluginLogEntry {
  ts: number;
  level: PluginLogLevel;
  message: string;
}

export interface PluginRuntimeDiagnostics {
  loaded: boolean;
  loadDurationMs: number;
  hasPanel: boolean;
  hasAudioResolver: boolean;
  hasLyricFilter: boolean;
  hasLandscapeStage: boolean;
  hasLyricStyle: boolean;
  hasMediaDownloader: boolean;
  hasVocalRemover: boolean;
  hasLaunchHook: boolean;
  lastError: string;
  logs: PluginLogEntry[];
}

export type MelunePermission =
  | 'storage'
  | 'network'
  | 'kugou.api'
  | 'kugou.auth'
  | 'kugou.playlist'
  | 'audio.resolver'
  | 'audio.dsp'
  | 'lyric.filter'
  | 'lyric.style'
  | 'landscape.stage'
  | 'ui.panel'
  | 'lifecycle.launch'
  | 'player.control'
  | 'media.local'
  | 'media.download';

export const ALL_MELUNE_PERMISSIONS: readonly MelunePermission[] = [
  'storage',
  'network',
  'kugou.api',
  'kugou.auth',
  'kugou.playlist',
  'audio.resolver',
  'audio.dsp',
  'lyric.filter',
  'lyric.style',
  'landscape.stage',
  'ui.panel',
  'lifecycle.launch',
  'player.control',
  'media.local',
  'media.download',
] as const;

export type MelunePluginCategory = 'audio' | 'lyrics' | 'account' | 'utility';
export type MelunePluginPresentation = 'page' | 'sheet';
export type MelunePluginEntrySurface = 'library' | 'home' | 'none';

export interface MelunePluginManifest {
  protocol: typeof MELUNE_EXT_PROTOCOL;
  id: string;
  name: string;
  version: string;
  author: string;
  license?: string;
  description: string;
  tagline?: string;
  featured?: boolean;
  icon?: string;
  category?: MelunePluginCategory;
  presentation?: MelunePluginPresentation;
  entrySurface?: MelunePluginEntrySurface;
  entry?: string;
  downloadUrl?: string;
  sha256: string;
  minAppVersion?: string;
  homepage?: string;
  permissions: MelunePermission[];
  hostPermissions?: MelunePermission[];
}

export interface MeluneRegistryIndex {
  protocol: typeof MELUNE_REGISTRY_PROTOCOL;
  id: string;
  name: string;
  maintainer?: string;
  description?: string;
  homepage?: string;
  updatedAt?: string;
  plugins: MelunePluginManifest[];
}

export interface SavedPluginRegistry {
  id: string;
  name: string;
  url: string;
  homepage?: string;
  maintainer?: string;
  description?: string;
  updatedAt?: string;
  addedAt: number;
  lastSyncedAt?: number;
  plugins: MelunePluginManifest[];
}

export interface InstalledMelunePlugin {
  manifest: MelunePluginManifest;
  code: string;
  sourceUrl: string;
  registryUrl?: string;
  enabled: boolean;
  installedAt: number;
  updatedAt: number;
  grantedPermissions: MelunePermission[];
}

export interface PluginAccountSummary {
  userid: string;
  nickname: string;
  avatar?: string;
  isVip: boolean;
  tvipEndTime?: string;
  vipEndTime?: string;
}

export interface PluginResolvedAudio {
  url: string;
  quality: AudioQuality;
  sourceTag: string;
  headers?: Record<string, string>;
}

export interface MeluneAudioResolverProvider {
  id?: string;
  label?: string;
  searchCandidates: (song: Song, quality: AudioQuality) => Promise<UnblockCandidate[]>;
  resolveCandidate: (
    candidate: UnblockCandidate,
    quality: AudioQuality,
    expectedDurationSec?: number,
  ) => Promise<{ url: string; quality: AudioQuality; headers?: Record<string, string>; sourceTag?: string } | null>;
  resolveFallback: (song: Song, quality: AudioQuality) => Promise<PluginResolvedAudio | null>;
  getPinned?: (song: Song) => Promise<PinnedSource | null>;
  pin?: (
    song: Song,
    candidate: UnblockCandidate,
    resolvedUrl: string,
    headers?: Record<string, string>,
  ) => Promise<void>;
  unpin?: (song: Song) => Promise<void>;
}

export type MeluneLyricFilter = (lyrics: ParsedLyrics, song: Song) => ParsedLyrics | Promise<ParsedLyrics>;

export interface MeluneLandscapeStageOptions {
  gap?: number;
  showTileCaptions?: boolean;
  rimGlow?: boolean;
  autoRecenter?: boolean;
  contrast?: 'soft' | 'high';
  highlightGlow?: boolean;
  portraitGap?: number;
  portraitShowCaptions?: boolean;
  portraitDefaultTab?: 'playlists' | 'albums' | 'artists' | 'queue';
  coverFlowScale?: 'compact' | 'standard' | 'large';
  coverFlowSpread?: 'compact' | 'wide';
  honeycombScale?: 'compact' | 'standard' | 'large';
}

export interface MeluneLandscapeStagePreset {
  id: string;
  label: string;
  shortLabel?: string;
  engine: 'landscape-studio' | 'coverflow-3d' | 'folia-canvas-mosaic';
  opaque?: boolean;
  supportsPortraitWall?: boolean;
  options?: MeluneLandscapeStageOptions;
}

export interface MeluneLyricStyleOptions {
  variant?: 'classic' | 'poster' | 'editorial';
  fontScale?: number;
  highlightGlow?: boolean;
  contrast?: 'soft' | 'high';
  showBackgroundPill?: boolean;
}

export interface MeluneLyricStylePreset {
  id: string;
  label: string;
  shortLabel?: string;
  engine: 'folia-editorial';
  options?: MeluneLyricStyleOptions;
}

// ---- Declarative Liquid Glass UI Schema (Zero untrusted raw HTML!) ----

export type MelunePanelBlock =
  | {
      type: 'segmented';
      id: string;
      value: string;
      action: string;
      size?: 'sm' | 'md';
      options: Array<{ id: string; label: string; badge?: string }>;
    }
  | {
      type: 'compact-header';
      title: string;
      subtitle?: string;
      primaryAction?: {
        label: string;
        action: string;
        payload?: Record<string, unknown>;
        disabled?: boolean;
        loading?: boolean;
        allowWhileBusy?: boolean;
      };
      secondaryAction?: {
        label: string;
        action: string;
        payload?: Record<string, unknown>;
        disabled?: boolean;
        loading?: boolean;
        allowWhileBusy?: boolean;
      };
    }
  | {
      type: 'hero-banner';
      title: string;
      subtitle?: string;
      badge?: string;
      tone?: 'accent' | 'indigo' | 'emerald' | 'rose';
      stats?: Array<{ label: string; value: string }>;
      primaryAction?: {
        label: string;
        action: string;
        payload?: Record<string, unknown>;
        disabled?: boolean;
        loading?: boolean;
        allowWhileBusy?: boolean;
      };
      secondaryAction?: {
        label: string;
        action: string;
        payload?: Record<string, unknown>;
        disabled?: boolean;
        loading?: boolean;
        allowWhileBusy?: boolean;
      };
    }
  | {
      type: 'filter-chips';
      title?: string;
      items: Array<{
        id: string;
        label: string;
        count?: number | string;
        active?: boolean;
        action: string;
        payload?: Record<string, unknown>;
        allowWhileBusy?: boolean;
      }>;
    }
  | {
      type: 'search-bar';
      id: string;
      placeholder?: string;
      value: string;
      action: string;
      submitLabel?: string;
      clearAction?: string;
    }
  | {
      type: 'media-grid';
      title?: string;
      columns?: 2 | 3;
      circle?: boolean;
      emptyText?: string;
      items: Array<{
        id: string;
        title: string;
        subtitle?: string;
        badge?: string;
        coverUrl?: string;
        placeholderColor?: string;
        action: string;
        payload?: Record<string, unknown>;
      }>;
    }
  | {
      type: 'stepper';
      activeIndex: number;
      steps: Array<{
        label: string;
        status?: 'idle' | 'active' | 'done' | 'error';
      }>;
    }
  | {
      type: 'hero-stat';
      label: string;
      value: string;
      unit?: string;
      sub?: string;
      badge?: string;
    }
  | {
      type: 'kv-grid';
      columns?: 2 | 3;
      items: Array<{ label: string; value: string; accent?: boolean; muted?: boolean }>;
    }
  | {
      type: 'notice';
      tone?: 'info' | 'success' | 'warning' | 'error';
      title?: string;
      text: string;
    }
  | {
      type: 'copy-code';
      label: string;
      code: string;
      hint?: string;
    }
  | {
      type: 'button-row';
      buttons: Array<{
        id: string;
        label: string;
        action: string;
        payload?: Record<string, unknown>;
        variant?: 'primary' | 'secondary' | 'danger';
        disabled?: boolean;
        loading?: boolean;
        allowWhileBusy?: boolean;
      }>;
    }
  | {
      type: 'toggle';
      id: string;
      label: string;
      sub?: string;
      value: boolean;
      action: string;
    }
  | {
      type: 'text-input';
      id: string;
      label: string;
      placeholder?: string;
      value: string;
      submitLabel?: string;
      action: string;
      hint?: string;
      clearable?: boolean;
      multiline?: boolean;
      rows?: number;
    }
  | {
      type: 'steps';
      items: Array<{
        label: string;
        status: 'idle' | 'running' | 'success' | 'already' | 'failed' | 'skipped';
        detail?: string;
      }>;
    }
  | {
      type: 'calendar';
      title: string;
      cells: Array<{
        empty?: boolean;
        key: string;
        day?: number;
        isToday?: boolean;
        isClaimed?: boolean;
        isFailed?: boolean;
        isFuture?: boolean;
      }>;
    }
  | {
      type: 'badge-list';
      title?: string;
      items: Array<{
        label: string;
        active?: boolean;
        action?: string;
        payload?: Record<string, unknown>;
      }>;
    }
  | {
      type: 'progress';
      label: string;
      current: number;
      total: number;
      detail?: string;
      tone?: 'accent' | 'success' | 'warning';
    }
  | {
      type: 'track-list';
      title?: string;
      emptyText?: string;
      items: Array<{
        id: string;
        title: string;
        artist: string;
        album?: string;
        coverUrl?: string;
        badge?: string;
        badgeTone?: 'muted' | 'success' | 'warning' | 'accent';
        durationText?: string;
        active?: boolean;
        checked?: boolean;
        action: string;
        payload?: Record<string, unknown>;
        secondaryAction?: {
          label: string;
          icon?: 'wand' | 'search' | 'refresh' | 'edit' | 'check';
          action: string;
          payload?: Record<string, unknown>;
        };
      }>;
    }
  | {
      type: 'action-list';
      title?: string;
      items: Array<{
        id?: string;
        title: string;
        subtitle?: string;
        sub?: string;
        badge?: string;
        badgeTone?: 'default' | 'accent' | 'muted' | 'success' | 'warning';
        action?: string;
        payload?: Record<string, unknown>;
        actionLabel?: string;
        secondaryAction?:
          | string
          | {
              label: string;
              action: string;
              payload?: Record<string, unknown>;
            };
        secondaryPayload?: Record<string, unknown>;
        secondaryLabel?: string;
        variant?: 'primary' | 'secondary' | 'danger';
        disabled?: boolean;
      }>;
    }
  | {
      type: 'collapsible';
      id: string;
      title: string;
      summary?: string;
      defaultOpen?: boolean;
      blocks: MelunePanelBlock[];
    };

export interface MelunePanelBadge {
  text: string;
  tone?: 'accent' | 'success' | 'warning' | 'muted';
}

export interface MelunePanelSection {
  title?: string;
  blocks: MelunePanelBlock[];
}

export interface MelunePanelView {
  displayMode?: 'sheet' | 'page';
  subtitle?: string;
  sections: MelunePanelSection[];
}

export interface MelunePanelProvider {
  getBadge?: () => MelunePanelBadge | null;
  render: () => Promise<MelunePanelView> | MelunePanelView;
  onAction: (action: string, payload?: Record<string, unknown>) => Promise<void> | void;
}

export interface PluginPlaylistSummary {
  id: string;
  listId?: string;
  globalCollectionId: string;
  name: string;
  trackCount: number;
  isFavorite?: boolean;
  isOwner?: boolean;
  isPrivate?: boolean;
}

export interface PluginTrackSummary {
  id: string;
  hash: string;
  title: string;
  artist: string;
  album?: string;
  duration?: number;
}

export interface MeluneMediaDownloader {
  enqueueTracks: (songs: Song[], meta?: { playlistName?: string }) => Promise<void> | void;
}

export type MeluneKaraokeMode = 'off' | 'instrumental';

export interface MeluneVocalRemovalConfig {
  enabled: boolean;
  strength?: number;
  lowCutHz?: number;
  highCutHz?: number;
  bassBoostDb?: number;
}

export interface MeluneAudioEffectState {
  enabled: boolean;
  mode: MeluneKaraokeMode;
  modeLabel: string;
  strength: number;
  lowCutHz: number;
  highCutHz: number;
  bassBoostDb: number;
  engine?: 'stft' | 'ai';
}

export interface MeluneAudioEffectHandler {
  id: string;
  label: string;
  getState: () => MeluneAudioEffectState;
  setMode: (mode: MeluneKaraokeMode) => Promise<void> | void;
  setStrength?: (strength: number) => Promise<void> | void;
  cycleMode: () => Promise<void> | void;
}

export interface PluginResolvedDownload {
  url: string;
  quality: AudioQuality;
  sourceTag: string;
  isUnblocked: boolean;
  headers?: Record<string, string>;
}

export interface MelunePluginContext {
  readonly pluginId: string;
  readonly appVersion: string;
  readonly permissions: readonly MelunePermission[];
  readonly storage: {
    get: <T>(key: string, fallback: T) => Promise<T>;
    set: (key: string, value: unknown) => Promise<void>;
    remove: (key: string) => Promise<void>;
  };
  readonly http: {
    request: (opts: NativeHttpRequestOptions) => Promise<NativeHttpResponse>;
    getText: (
      url: string,
      headers?: Record<string, string>,
      timeoutMs?: number,
    ) => Promise<{ status: number; body: string; headers: Record<string, string>; url: string } | null>;
    getJson: (url: string, headers?: Record<string, string>, timeoutMs?: number) => Promise<any>;
    postJson: (
      url: string,
      body: unknown,
      headers?: Record<string, string>,
      timeoutMs?: number,
    ) => Promise<{ status: number; json: any; body: string }>;
  };
  readonly kugou: {
    callRoute: (
      route: string,
      params?: Record<string, unknown>,
      options?: { userid?: string },
    ) => Promise<{ status: number; body: Record<string, any> }>;
    searchSongs: (keyword: string, page?: number, pagesize?: number) => Promise<{ songs: Song[]; total: number }>;
    getSongUrl: (
      hash: string,
      quality?: string,
      opts?: { albumId?: string; albumAudioId?: number },
    ) => Promise<{ status: number; body: Record<string, any> }>;
    getActiveAccount: () => PluginAccountSummary | null;
    listAccounts: () => PluginAccountSummary[];
    refreshAccount: (userid?: string) => Promise<void>;
    listUserPlaylists: () => Promise<PluginPlaylistSummary[]>;
    createPlaylist: (name: string, isPrivate?: boolean) => Promise<PluginPlaylistSummary | null>;
    addTracksToPlaylist: (listId: string, tracks: Song[]) => Promise<number>;
    refreshPlaylists: () => Promise<PluginPlaylistSummary[]>;
    getPlaylistTracks?: (listId: string, globalCollectionId?: string) => Promise<Song[]>;
    resolveTrackDownload?: (
      song: Song,
      preferredQuality?: AudioQuality,
      enablePluginFallback?: boolean,
    ) => Promise<PluginResolvedDownload>;
    fetchFormattedLyrics?: (song: Song, preferBilingual?: boolean) => Promise<string>;
  };
  readonly ui: {
    toast: (msg: string, durationMs?: number) => void;
    haptic: (style?: HapticStyle) => void;
    copy: (text: string) => Promise<void>;
    refreshPanel: () => void;
    getLyricStyle?: () => string;
    setLyricStyle?: (styleId: string) => void;
    getLandscapeStage?: () => string;
    setLandscapeStage?: (stageId: string) => void;
    previewLandscapeStage?: (stageId: string) => void;
    openPortraitCoverWall?: (tab?: 'playlists' | 'albums' | 'artists' | 'queue') => void;
    openPlaylist?: (playlistId: string) => void;
    getPlayerShortcutVisible?: () => boolean;
    setPlayerShortcutVisible?: (visible: boolean) => void;
  };
  readonly player: {
    getCurrentTrack: () => PluginTrackSummary | null;
    isPlaying: () => boolean;
    pause: () => Promise<void>;
    playTracks: (tracks: Song[], startIndex?: number) => Promise<void>;
    onTrackChange: (handler: (track: PluginTrackSummary | null) => void) => void;
  };
  readonly media: {
    checkPermission: () => Promise<boolean>;
    requestPermission: () => Promise<boolean>;
    pickFolder?: () => Promise<{ cancelled: boolean; treeUri?: string; path?: string; label?: string }>;
    scanLocalAudio: (options?: {
      minDurationSec?: number;
      limit?: number;
      includeFolders?: string[];
      excludeFolders?: string[];
      excludeRecordings?: boolean;
      safTreeUris?: string[];
    }) => Promise<LocalAudioScanResult>;
    downloadAudioFile?: (options: DownloadAudioFileOptions) => Promise<DownloadAudioFileResult>;
    cancelAudioDownload?: (taskId: string) => Promise<{ cancelled: boolean }>;
    onDownloadProgress?: (handler: (ev: AudioDownloadProgressEvent) => void) => Promise<() => void>;
  };
  readonly audio?: {
    setVocalRemoval: (config: MeluneVocalRemovalConfig) => Promise<void>;
    getVocalRemoval: () => MeluneVocalRemovalConfig;
    getAiKaraokeStatus?: () => Promise<AiKaraokeStatus>;
    downloadAiKaraokeModel?: (modelId?: string, mirrors?: string[]) => Promise<{ ok: boolean; error?: string }>;
    cancelAiKaraokeModelDownload?: () => Promise<void>;
    deleteAiKaraokeModel?: (modelId: string) => Promise<boolean>;
    importCustomAiKaraokeModel?: () => Promise<{
      ok: boolean;
      cancelled?: boolean;
      fileName?: string;
      fileBytes?: number;
      dimF?: number;
      dimT?: number;
      primaryStem?: string;
      error?: string;
    }>;
    separateCurrentTrackAi?: (modelId?: string) => Promise<{ ok: boolean; stemPath?: string; error?: string }>;
    cancelAiSeparation?: () => Promise<void>;
    setAiStemPlayback?: (enabled: boolean, modelId?: string) => Promise<boolean>;
    clearAiStemCache?: () => Promise<boolean>;
    onAiKaraokeModelProgress?: (cb: (ev: AiKaraokeModelProgressEvent) => void) => Promise<() => void>;
    onAiKaraokeSeparationProgress?: (cb: (ev: AiKaraokeSeparationProgressEvent) => void) => Promise<() => void>;
  };
  readonly log: (level: PluginLogLevel, message: string) => void;
  readonly registerAudioResolver: (provider: MeluneAudioResolverProvider) => void;
  readonly registerAudioEffect?: (handler: MeluneAudioEffectHandler) => void;
  readonly registerLyricFilter: (filter: MeluneLyricFilter) => void;
  readonly registerLyricStyle: (preset: MeluneLyricStylePreset) => void;
  readonly registerLandscapeStage: (preset: MeluneLandscapeStagePreset) => void;
  readonly clearLandscapeStages?: () => void;
  readonly registerMediaDownloader?: (handler: MeluneMediaDownloader) => void;
  readonly registerPanel: (provider: MelunePanelProvider) => void;
  readonly onAppLaunch: (handler: () => Promise<void> | void) => void;
  readonly onAuthLogin: (handler: (userid: string) => Promise<void> | void) => void;
}

export interface MelunePluginDefinition {
  setup: (ctx: MelunePluginContext) => Promise<void> | void;
  teardown?: () => Promise<void> | void;
}

export interface PendingPluginInstallIntent {
  kind: 'registry' | 'plugin';
  registryUrl: string;
  pluginId?: string;
}
