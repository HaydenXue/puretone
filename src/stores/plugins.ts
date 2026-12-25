import { defineStore } from 'pinia';
import { computed, ref } from 'vue';
import router from '@/router';
import type { Song } from '@/types/music';
import { echoPlayer } from '@/native/echoPlayer';
import { isDesktopRuntime } from '@/platform/runtime';
import { isPluginDesktopCompatible } from '@/desktop/desktopPlugins';
import { echoSystem } from '@/native/echoSystem';
import { compareSemver, FALLBACK_APP_VERSION } from '@/services/update/updateService';
import { useAccountsStore } from './accounts';
import { usePlayerStore } from './player';
import { usePlaylistsStore } from './playlists';
import { useSettingsStore } from './settings';
import { useUiStore } from './ui';
import {
  buildMelunePluginShareLink,
  normalizeRegistryUrl,
  parseMeluneExtensionDeepLink,
} from '@/services/plugins/deepLink';
import {
  downloadAndVerifyPluginBundle,
  fetchPluginRegistry,
  parseLocalPluginImportJson,
  serializePluginBundleJson,
  serializePluginPackJson,
  validatePluginManifest,
} from '@/services/plugins/registryClient';
import { isDesktopUiMode } from '@/platform/runtime';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { useListenTogetherStore } from './listenTogether';
import { executeFullWebDavSync, executeLanPluginsSync, executeLanStatsSync } from '@/services/sync/meluneSyncRunner';
import {
  getCurrentPluginPlatform,
  importPluginRawStorage,
  isPluginCompatibleWithPlatform,
  shouldIncomingBundleReplaceLocal,
  validateSyncedPluginBundle,
  type PluginSyncApplySummary,
  type SyncedPluginBundle,
} from '@/services/sync/pluginSyncService';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import {
  DEFAULT_PLUGIN_REGISTRY_ID,
  DEFAULT_PLUGIN_REGISTRY_URL,
  LEGACY_PLUGIN_REGISTRY_ID,
  LEGACY_PLUGIN_REGISTRY_REPO,
  DEFAULT_PLUGIN_REGISTRY_REPO,
  type InstalledMelunePlugin,
  type MeluneAudioEffectState,
  type MeluneKaraokeMode,
  type MelunePanelBadge,
  type MelunePermission,
  type MelunePlayerFooterIcon,
  type MelunePluginManifest,
  type MelunePluginPresentation,
  type MeluneSourceWorkspaceDescriptor,
  type MeluneSourceWorkspaceHomeFeed,
  type MeluneSourceWorkspaceProfile,
  type SavedPluginRegistry,
} from '@/services/plugins/types';

const REGISTRIES_KEY = 'plugins.registries.v1';
const INSTALLED_KEY = 'plugins.installed.v1';
const SAFE_MODE_KEY = 'plugins.safemode.v1';
const META_KEY = 'plugins.meta.v1';
const DEFAULT_STALE_TTL_MS = 15 * 60_000;

interface PluginsMetaRecord {
  defaultRegistryDismissed?: boolean;
  pinnedIds?: string[];
  libraryPinnedIds?: string[];
  libraryDismissedIds?: string[];
  hiddenPlayerShortcutIds?: string[];
  developerMode?: boolean;
  lastAutoSyncAt?: number;
}

const LEGACY_PAGE_PLUGIN_IDS = new Set([
  'melune-local-music',
  'melune-song-download',
  'melune-playlist-import',
]);

const DEFAULT_LIBRARY_PLUGIN_IDS = new Set([
  'melune-local-music',
  'melune-song-download',
]);

// Plugins superseded by built-in features and automatically pruned on upgrade
const RETIRED_PLUGIN_IDS = new Set([
  'melune-sleep-timer',
  'melune-karaoke',
]);

function isDefaultLibraryPlugin(item: InstalledMelunePlugin): boolean {
  if (item.manifest.entrySurface === 'library') return true;
  if (item.manifest.entrySurface === 'home' || item.manifest.entrySurface === 'none') return false;
  return DEFAULT_LIBRARY_PLUGIN_IDS.has(item.manifest.id);
}

export interface PluginInstallReview {
  manifest: MelunePluginManifest;
  registryUrl?: string;
  registryName?: string;
  isUpdate: boolean;
}

export interface PendingLocalPluginImportItem {
  manifest: MelunePluginManifest;
  code: string;
  sha256: string;
  isUpdate: boolean;
  compatible: boolean;
}

export interface PendingLocalPluginImport {
  fileName: string;
  isPack: boolean;
  bundles: PendingLocalPluginImportItem[];
}

export interface PluginUpdateCandidate {
  manifest: MelunePluginManifest;
  registryUrl: string;
  registryName: string;
  isHotfixSameVersion: boolean;
}

export function migrateLegacyGithubPluginUrl(url: string): string {
  if (!url) return url;
  return url
    .replace(/github\.com\/xhd2005\/melune-plugins/gi, `github.com/${DEFAULT_PLUGIN_REGISTRY_REPO}`)
    .replace(/raw\.githubusercontent\.com\/xhd2005\/melune-plugins/gi, `raw.githubusercontent.com/${DEFAULT_PLUGIN_REGISTRY_REPO}`)
    .replace(/jsdelivr\.net\/gh\/xhd2005\/melune-plugins/gi, `jsdelivr.net/gh/${DEFAULT_PLUGIN_REGISTRY_REPO}`)
    .replace(new RegExp(LEGACY_PLUGIN_REGISTRY_REPO, 'gi'), DEFAULT_PLUGIN_REGISTRY_REPO);
}

export function isDefaultRegistryEntry(reg: Pick<SavedPluginRegistry, 'id' | 'url'>): boolean {
  const normalizedUrl = migrateLegacyGithubPluginUrl(reg.url || '');
  return (
    reg.id === DEFAULT_PLUGIN_REGISTRY_ID ||
    reg.id === LEGACY_PLUGIN_REGISTRY_ID ||
    reg.id === 'haydenxue-melune-desktop-plugins' ||
    reg.id === 'xhd2005-melune-desktop-plugins' ||
    normalizedUrl === DEFAULT_PLUGIN_REGISTRY_URL ||
    normalizedUrl.endsWith('/HaydenXue/melune-plugins/main/melune-desktop-registry.json')
  );
}

export interface ResolvedSourceWorkspaceItem extends MeluneSourceWorkspaceDescriptor {
  key: string;
  pluginId: string;
  pluginName: string;
}

export const usePluginsStore = defineStore('plugins', () => {
  const registries = ref<SavedPluginRegistry[]>([]);
  const installed = ref<InstalledMelunePlugin[]>([]);
  const safeMode = ref(false);
  const developerMode = ref(false);
  const busy = ref(false);
  const syncingRegistryUrl = ref('');
  const checkingSinglePluginId = ref('');
  const updatingAll = ref(false);
  const installingId = ref('');
  const activePanelPluginId = ref('');
  const carActivePluginId = ref('');
  const detailPluginId = ref('');
  const detailMode = ref<'panel' | 'manage'>('panel');
  const detailCanReturnToPanel = ref(false);
  const hubSubTab = ref<'installed' | 'store'>('installed');
  const hubScrollTop = ref<number>(0);
  const pendingReturnToHub = ref<boolean>(false);
  const pendingReturnTab = ref<'profile' | 'plugins' | 'settings'>('plugins');
  const hiddenPlayerShortcutIds = ref<string[]>([]);
  const pendingReview = ref<PluginInstallReview | null>(null);
  const pendingLocalImport = ref<PendingLocalPluginImport | null>(null);
  const defaultRegistryDismissed = ref(false);
  const defaultLoading = ref(false);
  const defaultLoadError = ref('');
  const pinnedIds = ref<string[]>([]);
  const libraryPinnedIds = ref<string[]>([]);
  const libraryDismissedIds = ref<string[]>([]);
  const lastAutoSyncAt = ref(0);
  const runtimeTick = ref(0);
  const availableSourceWorkspaces = ref<ResolvedSourceWorkspaceItem[]>([]);
  const workspaceHomeFeed = ref<MeluneSourceWorkspaceHomeFeed | null>(null);
  const workspaceProfile = ref<MeluneSourceWorkspaceProfile | null>(null);
  const workspaceLoading = ref(false);
  let workspaceSyncSeq = 0;

  async function refreshAvailableWorkspaces() {
    if (safeMode.value) {
      availableSourceWorkspaces.value = [];
      return;
    }
    const items = await pluginRuntime.listSourceWorkspaces().catch(() => []);
    availableSourceWorkspaces.value = items;
    const settings = useSettingsStore();
    const curKey = String(settings.activeSourceWorkspace || 'builtin').trim();
    if (curKey !== 'builtin' && !items.some((w) => w.key === curKey)) {
      settings.activeSourceWorkspace = 'builtin';
      workspaceHomeFeed.value = null;
      workspaceProfile.value = null;
    }
  }

  const activeWorkspaceKey = computed<string>(() => {
    const settings = useSettingsStore();
    const raw = String(settings.activeSourceWorkspace || 'builtin').trim();
    if (!raw || raw === 'builtin') return 'builtin';
    if (availableSourceWorkspaces.value.some((w) => w.key === raw)) return raw;
    return 'builtin';
  });

  const activeWorkspace = computed<ResolvedSourceWorkspaceItem | null>(() => {
    const key = activeWorkspaceKey.value;
    if (key === 'builtin') return null;
    return availableSourceWorkspaces.value.find((w) => w.key === key) || null;
  });

  async function refreshActiveWorkspace(force = false) {
    const ws = activeWorkspace.value;
    if (!ws) {
      workspaceHomeFeed.value = null;
      workspaceProfile.value = null;
      workspaceLoading.value = false;
      return;
    }
    const seq = ++workspaceSyncSeq;
    workspaceLoading.value = true;
    try {
      const [feed, prof] = await Promise.all([
        pluginRuntime.getSourceWorkspaceHomeFeed(ws.pluginId, ws.id, { force }).catch(() => null),
        pluginRuntime.getSourceWorkspaceProfile(ws.pluginId, ws.id).catch(() => null),
      ]);
      if (seq !== workspaceSyncSeq) return;
      workspaceHomeFeed.value = feed;
      workspaceProfile.value = prof;
      const latest = await pluginRuntime.listSourceWorkspaces().catch(() => null);
      if (seq === workspaceSyncSeq && Array.isArray(latest)) {
        availableSourceWorkspaces.value = latest;
      }
    } finally {
      if (seq === workspaceSyncSeq) {
        workspaceLoading.value = false;
      }
    }
  }

  async function setActiveWorkspace(key: string) {
    const clean = String(key || 'builtin').trim() || 'builtin';
    const settings = useSettingsStore();
    if (clean !== 'builtin' && !availableSourceWorkspaces.value.some((w) => w.key === clean)) {
      settings.activeSourceWorkspace = 'builtin';
      workspaceHomeFeed.value = null;
      workspaceProfile.value = null;
      return;
    }
    settings.activeSourceWorkspace = clean;
    if (clean === 'builtin') {
      workspaceHomeFeed.value = null;
      workspaceProfile.value = null;
      return;
    }
    await refreshActiveWorkspace(false);
  }

  async function dispatchActiveWorkspaceAction(action: string, payload?: Record<string, unknown>) {
    const ws = activeWorkspace.value;
    if (!ws) return;
    await pluginRuntime.dispatchSourceWorkspaceAction(ws.pluginId, ws.id, action, payload);
    await refreshActiveWorkspace(true);
  }

  let hydrated = false;
  let unsubStatus: (() => void) | null = null;
  let unsubPanel: (() => void) | null = null;
  let appVersionCache = FALLBACK_APP_VERSION;
  let defaultFetchPromise: Promise<boolean> | null = null;
  let staleSyncPromise: Promise<void> | null = null;

  function bindHostBridge() {
    const accounts = useAccountsStore();
    const player = usePlayerStore();
    const playlistsStore = usePlaylistsStore();
    const settingsStore = useSettingsStore();
    const ui = useUiStore();

    const toPluginPlaylist = (p: {
      id: string;
      listId?: string;
      globalCollectionId: string;
      name: string;
      trackCount: number;
      isFavorite?: boolean;
      isOwner?: boolean;
      isPrivate?: boolean;
    }) => ({
      id: p.id,
      listId: p.listId,
      globalCollectionId: p.globalCollectionId,
      name: p.name,
      trackCount: p.trackCount,
      isFavorite: p.isFavorite,
      isOwner: p.isOwner,
      isPrivate: p.isPrivate,
    });

    pluginRuntime.setHostBridge({
      getAppVersion: () => appVersionCache,
      getActiveAccount: () => {
        const a = accounts.activeAccount;
        if (!a) return null;
        return {
          userid: a.userid,
          nickname: a.nickname,
          avatar: a.avatar,
          isVip: Boolean(a.isVip || a.tvipEndTime),
          tvipEndTime: a.tvipEndTime,
          vipEndTime: a.vipEndTime,
        };
      },
      listAccounts: () =>
        accounts.accounts.map((a) => ({
          userid: a.userid,
          nickname: a.nickname,
          avatar: a.avatar,
          isVip: Boolean(a.isVip || a.tvipEndTime),
          tvipEndTime: a.tvipEndTime,
          vipEndTime: a.vipEndTime,
        })),
      getAuthForUser: (userid?: string) => {
        const target = userid
          ? accounts.accounts.find((a) => a.userid === String(userid))
          : accounts.activeAccount;
        if (!target?.token) return null;
        return { token: target.token, userid: target.userid, t1: target.t1 };
      },
      refreshAccount: async (userid?: string) => {
        const targetId = userid || accounts.activeAccount?.userid;
        if (targetId) {
          await accounts.refreshAccountProfile(targetId);
        }
      },
      showToast: (msg: string, durationMs?: number) => {
        ui.showToast(msg, durationMs);
      },
      getCurrentTrack: () => {
        const s = player.currentSong;
        if (!s) return null;
        return {
          id: s.id,
          hash: s.hash,
          title: s.title,
          artist: s.artist,
          album: s.album,
          albumId: s.albumId,
          mixSongId: s.mixSongId,
          duration: s.duration,
        };
      },
      isPlaying: () => Boolean(player.isPlaying),
      pausePlayback: async () => {
        await player.togglePlay(false);
      },
      playTracks: async (tracks, startIndex = 0) => {
        if (!tracks.length) return;
        await player.playQueue(tracks, startIndex);
      },
      favoriteTrack: async (song) => {
        if (!song?.hash) return false;
        const key = song.hash.toLowerCase();
        if (player.favoriteHashes.has(key)) {
          ui.showToast('已在“我喜欢”歌单中');
          return true;
        }
        await player.toggleFavorite(song);
        return player.favoriteHashes.has(key);
      },
      listUserPlaylists: async () => {
        const list = await playlistsStore.fetchPlaylists(false);
        return list.map(toPluginPlaylist);
      },
      createUserPlaylist: async (name: string, isPrivate = false) => {
        if (!accounts.isLoggedIn) {
          throw new Error('请先登录酷狗账号后再新建云端歌单');
        }
        const created = await playlistsStore.createPlaylist({ name, isPrivate });
        return created ? toPluginPlaylist(created) : null;
      },
      addTracksToUserPlaylist: async (listId: string, tracks) => {
        if (!accounts.isLoggedIn) {
          throw new Error('请先登录酷狗账号后再写入云端歌单');
        }
        const target =
          playlistsStore.findById(listId) ||
          ({
            id: listId,
            listId,
            globalCollectionId: '',
            name: '',
            coverUrl: '',
            trackCount: 0,
            isOwner: true,
          });
        return playlistsStore.addSongsToPlaylist(target, tracks);
      },
      refreshUserPlaylists: async () => {
        const list = await playlistsStore.fetchPlaylists(true);
        return list.map(toPluginPlaylist);
      },
      listLocalPlaylists: async () => {
        await playlistsStore.hydrateLocalCustomPlaylists();
        return playlistsStore.localCustomSummaries.map(toPluginPlaylist);
      },
      createLocalPlaylist: async (name: string, description = '') => {
        const created = await playlistsStore.createPlaylist({
          name,
          description,
          localOnly: true,
        });
        return created ? toPluginPlaylist(created) : null;
      },
      addTracksToLocalPlaylist: async (listId: string, tracks) => {
        await playlistsStore.hydrateLocalCustomPlaylists();
        const target =
          playlistsStore.findById(listId) ||
          ({
            id: listId,
            listId,
            globalCollectionId: '',
            name: '',
            coverUrl: '',
            trackCount: 0,
            isOwner: true,
            isLocalCustom: true,
          });
        return playlistsStore.addSongsToPlaylist(target, tracks);
      },
      removeTrackFromLocalPlaylist: async (listId: string, trackKey: string) => {
        return playlistsStore.removeTrackFromLocalPlaylistByKey(listId, trackKey);
      },
      getLocalPlaylistTracks: async (listId: string) => {
        await playlistsStore.hydrateLocalCustomPlaylists();
        return playlistsStore.getLocalPlaylistTracks(listId);
      },
      checkLocalAudioPermission: () => echoSystem.checkLocalAudioPermission(),
      requestLocalAudioPermission: () => echoSystem.requestLocalAudioPermission(),
      pickLocalAudioFolder: () => echoSystem.pickLocalAudioFolder(),
      scanLocalAudio: (opts) => echoSystem.scanLocalAudio(opts),
      downloadAudioFile: (opts) => echoSystem.downloadAudioFile(opts),
      cancelAudioDownload: (taskId) => echoSystem.cancelAudioDownload(taskId),
      onAudioDownloadProgress: (cb) => echoSystem.onAudioDownloadProgress(cb),
      getLyricStyle: () => settingsStore.lyricRenderMode,
      setLyricStyle: (styleId: string) => {
        if (styleId === 'karaoke' || styleId === 'line') {
          settingsStore.lyricRenderMode = styleId;
        } else {
          settingsStore.lyricRenderMode = 'karaoke';
        }
      },
      getLandscapeStage: () => settingsStore.landscapeDefaultMode,
      setLandscapeStage: (stageId: string) => {
        if (stageId === 'studio' || stageId === 'mosaic' || stageId === 'coverflow') {
          settingsStore.landscapeDefaultMode = stageId;
        }
      },
      previewLandscapeStage: (stageId: string) => {
        if (!hasLandscapeCapability.value) {
          ui.showToast('请先启用支持横屏舞台的扩展（如封面视界）');
          return false;
        }
        if (!player.currentSong) {
          ui.showToast('请先播放一首歌曲再进入横屏体验');
          return false;
        }
        detailPluginId.value = '';
        clearPendingReturnToHub();
        ui.accountSheetOpen = false;
        const targetStage =
          stageId === 'mosaic' || stageId === 'coverflow' || stageId === 'clock' ? stageId : 'studio';
        ui.openNowPlayingLandscape(targetStage);
        return true;
      },
      openPortraitCoverWall: (tab?: 'playlists' | 'albums' | 'artists' | 'queue') => {
        detailPluginId.value = '';
        detailCanReturnToPanel.value = false;
        clearPendingReturnToHub();
        ui.accountSheetOpen = false;
        const safeTab =
          tab === 'playlists' || tab === 'albums' || tab === 'artists' || tab === 'queue' ? tab : 'albums';
        ui.openPortraitCoverWall(safeTab);
        return true;
      },
      setVocalRemovalConfig: (config) => echoPlayer.setVocalRemovalConfig(config),
      swapTrackVariantStream: (opts) => echoPlayer.swapTrackVariantStream(opts),
      selectVariantAudioTrack: (audioTrackIndex, variantId) =>
        echoPlayer.selectVariantAudioTrack({ audioTrackIndex, variantId }),
      restoreOriginalTrackStream: () => echoPlayer.restoreOriginalTrackStream(),
      getTrackVariantStatus: () => echoPlayer.getTrackVariantStatus(),
      openPlaylist: (playlistId: string) => {
        const cleanId = String(playlistId || '').trim();
        if (!cleanId) return;
        detailPluginId.value = '';
        clearPendingReturnToHub();
        detailCanReturnToPanel.value = false;
        ui.accountSheetOpen = false;
        void router.push(`/playlist/${encodeURIComponent(cleanId)}`);
      },
      openPluginPanel: (pluginId: string) => {
        if (!pluginId) return;
        openPlugin(pluginId);
      },
      openHostWorkbench: (target: 'downloads' | 'connect' | 'listen-together') => {
        detailPluginId.value = '';
        detailCanReturnToPanel.value = false;
        clearPendingReturnToHub();
        if (target === 'listen-together') {
          activePanelPluginId.value = '';
          ui.accountSheetOpen = false;
          ui.listenTogetherOpen = true;
          return;
        }
        if (target === 'connect') {
          if (isDesktopUiMode()) {
            ui.accountSheetOpen = false;
            void router.push('/desktop/connect');
          } else {
            const connectPlugin = installed.value.find(
              (item) => item.enabled && pluginRuntime.hasPluginCapability(item.manifest.id, 'device.connect'),
            );
            if (connectPlugin) {
              detailMode.value = 'panel';
              detailCanReturnToPanel.value = false;
              detailPluginId.value = connectPlugin.manifest.id;
            } else {
              activePanelPluginId.value = '';
              ui.openConnectSheet();
            }
          }
        } else if (isDesktopUiMode()) {
          ui.accountSheetOpen = false;
          void router.push('/desktop/downloads');
        }
      },
      activateConnect: async () => {
        const connect = useConnectStore();
        await connect.hydrateConfig();
        if (isDesktopUiMode()) {
          await connect.setDiscoveryEnabled(true);
        } else {
          await connect.startMobileAutoSynergy(() => accounts.activeAccount?.userid);
        }
      },
      deactivateConnect: async () => {
        const connect = useConnectStore();
        if (isDesktopUiMode()) {
          await connect.deactivatePcConnectHost();
        } else {
          connect.stopMobileAutoSynergy();
        }
      },
      getListenTogetherStatus: () => useListenTogetherStore().getStatusSummary(),
      joinListenTogetherRoom: (roomId: string) => useListenTogetherStore().joinRoomById(roomId),
      leaveListenTogetherRoom: async () => {
        await useListenTogetherStore().leaveRoom(false);
        ui.listenTogetherOpen = false;
      },
      getConnectStatus: () => {
        const connect = useConnectStore();
        return {
          running: Boolean(connect.hostInfo.running),
          hostIp: connect.hostInfo.hostIp || '127.0.0.1',
          port: connect.hostInfo.port || 43828,
          pin: connect.hostInfo.pin || '',
          connectedCount: connect.hostInfo.connectedClients.length,
          discoveredCount: connect.discoveredHosts.length,
          activeRemoteName: connect.activeRemoteHost?.deviceName || '',
          webdavEnabled: Boolean(connect.webdavConfig.enabled),
          lastSyncSummary: connect.webdavConfig.lastSyncSummary || '',
        };
      },
      syncLanStatsNow: () => executeLanStatsSync(),
      syncLanPluginsNow: (includeConfigs = false) => executeLanPluginsSync({ includeConfigs: Boolean(includeConfigs) }),
      syncWebDavFullNow: () => executeFullWebDavSync(),
      scanQrCode: () => echoSystem.scanQrCode(),
      getPlayerShortcutVisible: (pluginId: string) => isPlayerShortcutVisible(pluginId),
      setPlayerShortcutVisible: (pluginId: string, visible: boolean) => {
        void setPlayerShortcutVisible(pluginId, visible);
      },
    });
  }

  async function persistMeta() {
    const record: PluginsMetaRecord = {
      defaultRegistryDismissed: defaultRegistryDismissed.value,
      pinnedIds: [...pinnedIds.value],
      libraryPinnedIds: [...libraryPinnedIds.value],
      libraryDismissedIds: [...libraryDismissedIds.value],
      hiddenPlayerShortcutIds: [...hiddenPlayerShortcutIds.value],
      developerMode: developerMode.value,
      lastAutoSyncAt: lastAutoSyncAt.value,
    };
    await echoSystem.kvSetJson(META_KEY, record);
  }

  const enabledCount = computed(() => {
    void runtimeTick.value;
    if (safeMode.value) return 0;
    return installed.value.filter((p) => p.enabled).length;
  });

  const hasAudioResolverPlugin = computed(() => {
    void runtimeTick.value;
    return pluginRuntime.hasAudioResolvers();
  });

  const registeredLandscapeStages = computed(() => {
    void runtimeTick.value;
    return pluginRuntime.getRegisteredLandscapeStages();
  });

  // Legacy v2.x melune-folia registered only 'mosaic': smoothly synthesize studio & coverflow until updated to v3.0.0
  const effectiveLandscapeStages = computed(() => {
    const raw = registeredLandscapeStages.value;
    const foliaLegacy = installed.value.some(
      (p) => p.manifest.id === 'melune-folia' && p.enabled && compareSemver(p.manifest.version, '3.0.0') < 0,
    );
    if (!foliaLegacy || !raw.length) return raw;
    const result = [...raw];
    if (!result.some((s) => s.id === 'studio' || s.engine === 'landscape-studio')) {
      result.unshift({
        id: 'studio',
        pluginId: 'melune-folia',
        label: '沉浸工作台',
        shortLabel: '沉浸台',
        engine: 'landscape-studio',
        opaque: false,
      });
    }
    if (!result.some((s) => s.id === 'coverflow' || s.engine === 'coverflow-3d')) {
      result.push({
        id: 'coverflow',
        pluginId: 'melune-folia',
        label: '3D 封面墙',
        shortLabel: '3D 封面',
        engine: 'coverflow-3d',
        opaque: false,
      });
    }
    return result;
  });

  const hasLandscapeCapability = computed(() => effectiveLandscapeStages.value.length > 0);

  const hasPortraitCoverWall = computed(() =>
    effectiveLandscapeStages.value.some(
      (s) => s.supportsPortraitWall || s.id === 'mosaic' || s.engine === 'folia-canvas-mosaic',
    ),
  );

  const hasMediaDownloader = computed(() => {
    void runtimeTick.value;
    return pluginRuntime.hasMediaDownloader();
  });

  const hasDeviceConnectCapability = computed(() => {
    void runtimeTick.value;
    return !safeMode.value && pluginRuntime.hasDeviceConnect();
  });

  const hasListenTogetherCapability = computed(() => {
    void runtimeTick.value;
    return !safeMode.value && pluginRuntime.hasListenTogether();
  });

  const hasDesktopDownloadCapability = computed(() => {
    void runtimeTick.value;
    return !safeMode.value && pluginRuntime.hasMediaDownloader();
  });

  function hasPluginCapability(
    pluginId: string,
    cap: 'device.connect' | 'media.download' | 'listen.together',
  ): boolean {
    void runtimeTick.value;
    return pluginRuntime.hasPluginCapability(pluginId, cap);
  }

  function getPluginWorkbenchRoute(pluginId: string): string | null {
    void runtimeTick.value;
    return pluginRuntime.getNativeWorkbenchRoute(pluginId);
  }

  async function enqueueMediaDownload(songs: Song[], playlistName?: string): Promise<boolean> {
    if (safeMode.value || !Array.isArray(songs) || !songs.length) return false;
    return pluginRuntime.enqueueMediaDownload(songs, playlistName ? { playlistName } : undefined);
  }

  const hasKaraokeCapability = computed(() => {
    void runtimeTick.value;
    return !safeMode.value && pluginRuntime.hasAudioEffect();
  });

  const karaokeState = computed<MeluneAudioEffectState | null>(() => {
    void runtimeTick.value;
    if (safeMode.value) return null;
    return pluginRuntime.getAudioEffectState();
  });

  async function setKaraokeMode(mode: MeluneKaraokeMode): Promise<boolean> {
    if (safeMode.value) return false;
    const ok = await pluginRuntime.setAudioEffectMode(mode);
    runtimeTick.value += 1;
    return ok;
  }

  async function setKaraokeEffect(effectId: string): Promise<boolean> {
    if (safeMode.value) return false;
    const ok = await pluginRuntime.setAudioEffectById(effectId);
    runtimeTick.value += 1;
    return ok;
  }

  async function setKaraokeStrength(strengthPctOrRatio: number): Promise<boolean> {
    if (safeMode.value) return false;
    const ratio = strengthPctOrRatio > 1 ? strengthPctOrRatio / 100 : strengthPctOrRatio;
    const ok = await pluginRuntime.setAudioEffectStrength(Math.max(0.1, Math.min(1, ratio)));
    runtimeTick.value += 1;
    return ok;
  }

  async function cycleKaraokeMode(): Promise<boolean> {
    if (safeMode.value) return false;
    const ok = await pluginRuntime.cycleAudioEffectMode();
    runtimeTick.value += 1;
    return ok;
  }

  const MAX_FOOTER_PLUGIN_ACTIONS = 2;

  interface ResolvedPlayerFooterAction {
    id: string;
    pluginId: string;
    icon: MelunePlayerFooterIcon;
    label: string;
    active: boolean;
    synthetic?: boolean;
  }

  const playerFooterActions = computed<ResolvedPlayerFooterAction[]>(() => {
    void runtimeTick.value;
    if (safeMode.value) return [];
    const list: ResolvedPlayerFooterAction[] = [];
    for (const item of pluginRuntime.getRegisteredPlayerActions()) {
      if (!isPlayerShortcutVisible(item.pluginId)) continue;
      list.push(item);
    }
    if (
      hasAudioResolverPlugin.value &&
      isPlayerShortcutVisible('melune-smart-unblock') &&
      !list.some((item) => item.pluginId === 'melune-smart-unblock')
    ) {
      list.push({
        id: 'unblock',
        pluginId: 'melune-smart-unblock',
        icon: 'sparkles',
        label: '音源匹配',
        active: false,
        synthetic: true,
      });
    }
    return list.slice(0, MAX_FOOTER_PLUGIN_ACTIONS);
  });

  async function triggerPlayerFooterAction(act: ResolvedPlayerFooterAction): Promise<void> {
    if (!act) return;
    if (act.synthetic && act.pluginId === 'melune-smart-unblock') {
      const song = usePlayerStore().currentSong;
      if (song) {
        useUiStore().unblockModalSong = song;
      }
      return;
    }
    await pluginRuntime.invokePlayerAction(act.pluginId, act.id);
    runtimeTick.value += 1;
  }

  const registeredLyricStyles = computed(() => {
    void runtimeTick.value;
    return pluginRuntime.getRegisteredLyricStyles();
  });

  const audioSourcePlugins = computed(() => {
    void runtimeTick.value;
    if (safeMode.value) return [];
    return pluginRuntime.listAudioSourcePlugins();
  });

  const searchProviders = computed(() => {
    void runtimeTick.value;
    if (safeMode.value) return [];
    return pluginRuntime.listSearchProviders();
  });

  async function searchViaProvider(providerId: string, query: string, page = 1, pageSize = 30) {
    if (safeMode.value) return { songs: [], total: 0 };
    return pluginRuntime.searchViaProvider(providerId, query, page, pageSize);
  }

  function hasLandscapeStagePreset(id?: string): boolean {
    void runtimeTick.value;
    return pluginRuntime.hasLandscapeStagePreset(id);
  }

  function hasLyricStylePreset(id?: string): boolean {
    void runtimeTick.value;
    return pluginRuntime.hasLyricStylePreset(id);
  }

  const hasDefaultRegistry = computed(() => registries.value.some((r) => isDefaultRegistryEntry(r)));

  const detailPlugin = computed(() => {
    if (!detailPluginId.value) return null;
    return installed.value.find((p) => p.manifest.id === detailPluginId.value) || null;
  });

  function isAppVersionCompatible(manifest: Pick<MelunePluginManifest, 'minAppVersion'>): boolean {
    if (!manifest.minAppVersion) return true;
    return compareSemver(appVersionCache, manifest.minAppVersion) >= 0;
  }

  /**
   * Independent OTA update detector:
   * Detects BOTH semantic version upgrades AND same-version SHA-256 hotfix updates.
   */
  function getAvailableUpdate(pluginId: string): PluginUpdateCandidate | null {
    const local = installed.value.find((p) => p.manifest.id === pluginId);
    if (!local) return null;
    const orderedRegs = local.registryUrl
      ? [
          ...registries.value.filter((r) => r.url === local.registryUrl),
          ...registries.value.filter((r) => r.url !== local.registryUrl),
        ]
      : registries.value;
    let best: PluginUpdateCandidate | null = null;
    for (const reg of orderedRegs) {
      const candidate = reg.plugins.find((p) => p.id === pluginId);
      if (!candidate) continue;
      const cmp = compareSemver(candidate.version, local.manifest.version);
      const hotfixSameVersion =
        cmp === 0 && candidate.sha256.toLowerCase() !== local.manifest.sha256.toLowerCase();
      if (cmp > 0 || hotfixSameVersion) {
        if (
          !best ||
          compareSemver(candidate.version, best.manifest.version) > 0 ||
          (compareSemver(candidate.version, best.manifest.version) === 0 &&
            local.registryUrl === reg.url &&
            best.registryUrl !== local.registryUrl) ||
          (compareSemver(candidate.version, best.manifest.version) === 0 && !best.isHotfixSameVersion)
        ) {
          best = {
            manifest: candidate,
            registryUrl: reg.url,
            registryName: reg.name,
            isHotfixSameVersion: hotfixSameVersion,
          };
        }
      }
    }
    return best;
  }

  const availableUpdatesCount = computed(() => {
    void runtimeTick.value;
    let count = 0;
    for (const item of installed.value) {
      if (getAvailableUpdate(item.manifest.id)) count += 1;
    }
    return count;
  });

  const pinnedPanelPlugins = computed(() => {
    void runtimeTick.value;
    if (safeMode.value || !pinnedIds.value.length) return [];
    const out: InstalledMelunePlugin[] = [];
    for (const id of pinnedIds.value) {
      const item = installed.value.find((p) => p.manifest.id === id && p.enabled);
      if (item) out.push(item);
    }
    return out;
  });

  function isPinned(pluginId: string): boolean {
    return pinnedIds.value.includes(pluginId);
  }

  async function togglePinPlugin(pluginId: string): Promise<boolean> {
    const idx = pinnedIds.value.indexOf(pluginId);
    let nextPinned = false;
    if (idx >= 0) {
      pinnedIds.value.splice(idx, 1);
      nextPinned = false;
    } else {
      pinnedIds.value.push(pluginId);
      nextPinned = true;
    }
    await persistMeta();
    return nextPinned;
  }

  function isPlayerShortcutVisible(pluginId: string): boolean {
    void runtimeTick.value;
    return !hiddenPlayerShortcutIds.value.includes(pluginId);
  }

  async function setPlayerShortcutVisible(pluginId: string, visible: boolean): Promise<boolean> {
    const cleanId = String(pluginId || '').trim();
    if (!cleanId) return true;
    const currentlyVisible = !hiddenPlayerShortcutIds.value.includes(cleanId);
    const nextVisible = Boolean(visible);
    if (currentlyVisible !== nextVisible) {
      if (nextVisible) {
        hiddenPlayerShortcutIds.value = hiddenPlayerShortcutIds.value.filter((id) => id !== cleanId);
      } else {
        hiddenPlayerShortcutIds.value = [...hiddenPlayerShortcutIds.value, cleanId];
      }
      runtimeTick.value += 1;
      await persistMeta();
    }
    return nextVisible;
  }

  async function togglePlayerShortcutVisible(pluginId: string): Promise<boolean> {
    return setPlayerShortcutVisible(pluginId, !isPlayerShortcutVisible(pluginId));
  }

  const libraryPanelPlugins = computed(() => {
    void runtimeTick.value;
    if (safeMode.value || !libraryPinnedIds.value.length) return [];
    const out: InstalledMelunePlugin[] = [];
    for (const id of libraryPinnedIds.value) {
      const item = installed.value.find((p) => p.manifest.id === id && p.enabled);
      if (item && pluginRuntime.getPluginRuntimeStatus(id).hasPanel) {
        out.push(item);
      }
    }
    return out;
  });

  function isLibraryPinned(pluginId: string): boolean {
    return libraryPinnedIds.value.includes(pluginId);
  }

  async function toggleLibraryPinPlugin(pluginId: string): Promise<boolean> {
    const idx = libraryPinnedIds.value.indexOf(pluginId);
    let nextPinned = false;
    if (idx >= 0) {
      libraryPinnedIds.value.splice(idx, 1);
      if (!libraryDismissedIds.value.includes(pluginId)) {
        libraryDismissedIds.value.push(pluginId);
      }
      nextPinned = false;
    } else {
      libraryPinnedIds.value.push(pluginId);
      libraryDismissedIds.value = libraryDismissedIds.value.filter((id) => id !== pluginId);
      nextPinned = true;
    }
    await persistMeta();
    return nextPinned;
  }

  async function setDeveloperMode(enabled: boolean) {
    developerMode.value = Boolean(enabled);
    await persistMeta();
  }

  async function persistAll() {
    await Promise.all([
      echoSystem.kvSetJson(REGISTRIES_KEY, registries.value),
      echoSystem.kvSetJson(INSTALLED_KEY, installed.value),
      echoSystem.kvSetJson(SAFE_MODE_KEY, { enabled: safeMode.value }),
      persistMeta(),
    ]);
  }

  async function hydrate(appVersion = FALLBACK_APP_VERSION) {
    appVersionCache = appVersion || FALLBACK_APP_VERSION;
    bindHostBridge();
    if (!unsubStatus) {
      unsubStatus = pluginRuntime.subscribeStatus(() => {
        runtimeTick.value += 1;
        void refreshAvailableWorkspaces();
      });
    }
    if (!unsubPanel) {
      unsubPanel = pluginRuntime.subscribePanelUpdates(() => {
        runtimeTick.value += 1;
      });
    }

    const [savedRegs, savedInstalled, savedSafe, savedMeta] = await Promise.all([
      echoSystem.kvGetJson<SavedPluginRegistry[]>(REGISTRIES_KEY, []),
      echoSystem.kvGetJson<InstalledMelunePlugin[]>(INSTALLED_KEY, []),
      echoSystem.kvGetJson<{ enabled?: boolean }>(SAFE_MODE_KEY, { enabled: false }),
      echoSystem.kvGetJson<PluginsMetaRecord>(META_KEY, {}),
    ]);

    // Strictly decoupled from App updates: NEVER overwrite or reset user's installed plugins or data!
    // Only auto-prune explicitly retired plugins superseded by core features (e.g. melune-sleep-timer).
    const rawInstalled = Array.isArray(savedInstalled) ? savedInstalled : [];
    const removedRetiredIds = rawInstalled
      .filter((p) => RETIRED_PLUGIN_IDS.has(p.manifest.id))
      .map((p) => p.manifest.id);
    let migratedLegacyUrls = false;
    const migratedRegs = (Array.isArray(savedRegs) ? savedRegs : []).map((reg) => {
      const nextUrl = migrateLegacyGithubPluginUrl(reg.url);
      const nextHome = reg.homepage ? migrateLegacyGithubPluginUrl(reg.homepage) : reg.homepage;
      const nextId =
        reg.id === LEGACY_PLUGIN_REGISTRY_ID
          ? DEFAULT_PLUGIN_REGISTRY_ID
          : reg.id === 'xhd2005-melune-desktop-plugins'
            ? 'haydenxue-melune-desktop-plugins'
            : reg.id;
      const nextPlugins = (reg.plugins || []).map((p) => {
        const nextDl = migrateLegacyGithubPluginUrl(p.downloadUrl || '');
        const nextHomepage = p.homepage ? migrateLegacyGithubPluginUrl(p.homepage) : p.homepage;
        if (nextDl !== (p.downloadUrl || '') || nextHomepage !== p.homepage) {
          migratedLegacyUrls = true;
          return { ...p, downloadUrl: nextDl, homepage: nextHomepage };
        }
        return p;
      });
      if (nextUrl !== reg.url || nextHome !== reg.homepage || nextId !== reg.id) {
        migratedLegacyUrls = true;
        return { ...reg, id: nextId, url: nextUrl, homepage: nextHome, plugins: nextPlugins };
      }
      return { ...reg, plugins: nextPlugins };
    });

    registries.value = migratedRegs;
    installed.value = rawInstalled
      .filter((p) => !RETIRED_PLUGIN_IDS.has(p.manifest.id))
      .map((item) => {
        const nextRegUrl = item.registryUrl ? migrateLegacyGithubPluginUrl(item.registryUrl) : item.registryUrl;
        const nextDl = item.manifest.downloadUrl
          ? migrateLegacyGithubPluginUrl(item.manifest.downloadUrl)
          : item.manifest.downloadUrl;
        const nextHome = item.manifest.homepage
          ? migrateLegacyGithubPluginUrl(item.manifest.homepage)
          : item.manifest.homepage;
        if (nextRegUrl !== item.registryUrl || nextDl !== item.manifest.downloadUrl || nextHome !== item.manifest.homepage) {
          migratedLegacyUrls = true;
          return {
            ...item,
            registryUrl: nextRegUrl,
            manifest: {
              ...item.manifest,
              downloadUrl: nextDl,
              homepage: nextHome,
            },
          };
        }
        return item;
      });
    safeMode.value = Boolean(savedSafe?.enabled);
    defaultRegistryDismissed.value = Boolean(savedMeta?.defaultRegistryDismissed);
    developerMode.value = Boolean(savedMeta?.developerMode);
    lastAutoSyncAt.value = Number(savedMeta?.lastAutoSyncAt || 0);
    pinnedIds.value = Array.isArray(savedMeta?.pinnedIds)
      ? savedMeta.pinnedIds.filter((id) => typeof id === 'string' && installed.value.some((p) => p.manifest.id === id))
      : [];
    const nextLibDismissed = Array.isArray(savedMeta?.libraryDismissedIds)
      ? savedMeta.libraryDismissedIds.filter((id): id is string => typeof id === 'string')
      : [];
    const nextLibPinned = Array.isArray(savedMeta?.libraryPinnedIds)
      ? savedMeta.libraryPinnedIds.filter(
          (id) => typeof id === 'string' && installed.value.some((p) => p.manifest.id === id),
        )
      : [];
    let libPinnedChanged = removedRetiredIds.length > 0;
    for (const item of installed.value) {
      if (
        isDefaultLibraryPlugin(item) &&
        !nextLibPinned.includes(item.manifest.id) &&
        !nextLibDismissed.includes(item.manifest.id)
      ) {
        nextLibPinned.push(item.manifest.id);
        libPinnedChanged = true;
      }
    }
    libraryDismissedIds.value = nextLibDismissed;
    libraryPinnedIds.value = nextLibPinned;
    hiddenPlayerShortcutIds.value = Array.isArray(savedMeta?.hiddenPlayerShortcutIds)
      ? savedMeta.hiddenPlayerShortcutIds.filter(
          (id): id is string => typeof id === 'string' && !RETIRED_PLUGIN_IDS.has(id),
        )
      : [];
    pluginRuntime.setSafeMode(safeMode.value);

    for (const retiredId of removedRetiredIds) {
      await pluginRuntime.clearPluginData(retiredId);
    }
    if (removedRetiredIds.length || migratedLegacyUrls) {
      await Promise.all([
        echoSystem.kvSetJson(REGISTRIES_KEY, registries.value),
        echoSystem.kvSetJson(INSTALLED_KEY, installed.value),
      ]);
    }

    // Strictly local hydration: ZERO network fetches on cold start!
    // Yield to the UI thread every 2 plugins so 10+ installed plugins never stall cold-start frames.
    if (!safeMode.value) {
      const desktopEnv = isDesktopRuntime();
      let loadedInSlice = 0;
      for (const item of installed.value) {
        if (item.enabled && (!desktopEnv || isPluginDesktopCompatible(item.manifest))) {
          await pluginRuntime.loadPlugin(item);
          loadedInSlice += 1;
          if (loadedInSlice % 2 === 0 && typeof window !== 'undefined') {
            await new Promise<void>((resolve) => setTimeout(resolve, 16));
          }
        }
      }
    }
    if (libPinnedChanged) {
      await persistMeta();
    }
    hydrated = true;
    runtimeTick.value += 1;
  }

  /**
   * On-demand official registry bootstrap:
   * Called ONLY when the user opens the "扩展插件" tab.
   * Never fires at cold start, never auto-installs any plugin, respects user dismissal.
   */
  async function ensureDefaultRegistryLoaded(): Promise<boolean> {
    if (defaultRegistryDismissed.value || hasDefaultRegistry.value) {
      return false;
    }
    if (defaultFetchPromise) return defaultFetchPromise;

    defaultLoading.value = true;
    defaultLoadError.value = '';
    defaultFetchPromise = (async () => {
      try {
        await addOrRefreshRegistry(DEFAULT_PLUGIN_REGISTRY_URL);
        lastAutoSyncAt.value = Date.now();
        await persistMeta();
        defaultLoadError.value = '';
        return true;
      } catch (err: any) {
        defaultLoadError.value = err?.message || '无法连接官方扩展源，请稍后重试';
        return false;
      } finally {
        defaultLoading.value = false;
        defaultFetchPromise = null;
      }
    })();
    return defaultFetchPromise;
  }

  /**
   * Silent independent OTA index check when opening the Plugins tab:
   * Refreshes cached registries if stale (>= 15 min), completely independent of App APK updates.
   */
  async function syncRegistriesIfStale(ttlMs = DEFAULT_STALE_TTL_MS): Promise<boolean> {
    if (!hasDefaultRegistry.value && !defaultRegistryDismissed.value) {
      return ensureDefaultRegistryLoaded();
    }
    if (!registries.value.length) return false;
    if (Date.now() - lastAutoSyncAt.value < ttlMs) return false;
    if (staleSyncPromise) {
      await staleSyncPromise;
      return true;
    }
    staleSyncPromise = (async () => {
      try {
        await refreshAllRegistries();
        lastAutoSyncAt.value = Date.now();
        await persistMeta();
      } finally {
        staleSyncPromise = null;
      }
    })();
    await staleSyncPromise;
    return true;
  }

  async function restoreDefaultRegistry(): Promise<SavedPluginRegistry> {
    defaultRegistryDismissed.value = false;
    defaultLoadError.value = '';
    await persistMeta();
    return addOrRefreshRegistry(DEFAULT_PLUGIN_REGISTRY_URL);
  }

  async function setSafeMode(enabled: boolean) {
    safeMode.value = Boolean(enabled);
    pluginRuntime.setSafeMode(safeMode.value);
    if (!safeMode.value) {
      bindHostBridge();
      for (const item of installed.value) {
        if (item.enabled) {
          await pluginRuntime.loadPlugin(item);
        }
      }
    }
    await echoSystem.kvSetJson(SAFE_MODE_KEY, { enabled: safeMode.value });
    runtimeTick.value += 1;
    void refreshAvailableWorkspaces();
  }

  async function addOrRefreshRegistry(rawUrl: string): Promise<SavedPluginRegistry> {
    const normalized = normalizeRegistryUrl(rawUrl);
    if (!normalized) {
      throw new Error('请输入有效的 HTTPS 插件源地址或 owner/repo');
    }
    syncingRegistryUrl.value = normalized;
    busy.value = true;
    try {
      const { registry, normalizedUrl } = await fetchPluginRegistry(normalized);
      const now = Date.now();
      const idx = registries.value.findIndex((r) => r.url === normalizedUrl || r.id === registry.id);
      const entry: SavedPluginRegistry = {
        id: registry.id,
        name: registry.name,
        url: normalizedUrl,
        homepage: registry.homepage,
        maintainer: registry.maintainer,
        description: registry.description,
        updatedAt: registry.updatedAt,
        addedAt: idx >= 0 ? registries.value[idx].addedAt : now,
        lastSyncedAt: now,
        plugins: registry.plugins,
      };
      if (idx >= 0) {
        registries.value.splice(idx, 1, entry);
      } else {
        registries.value.unshift(entry);
      }
      if (isDefaultRegistryEntry(entry) && defaultRegistryDismissed.value) {
        defaultRegistryDismissed.value = false;
        await persistMeta();
      }
      await echoSystem.kvSetJson(REGISTRIES_KEY, registries.value);
      runtimeTick.value += 1;
      return entry;
    } finally {
      syncingRegistryUrl.value = '';
      busy.value = false;
    }
  }

  async function refreshAllRegistries(): Promise<{ syncedCount: number; updatesCount: number }> {
    if (!registries.value.length) {
      if (!defaultRegistryDismissed.value) {
        await ensureDefaultRegistryLoaded();
      }
      return { syncedCount: registries.value.length, updatesCount: availableUpdatesCount.value };
    }
    const urls = registries.value.map((r) => r.url);
    let syncedCount = 0;
    for (const url of urls) {
      try {
        await addOrRefreshRegistry(url);
        syncedCount += 1;
      } catch {
        // continue syncing other registries
      }
    }
    if (syncedCount > 0) {
      lastAutoSyncAt.value = Date.now();
      await persistMeta();
    }
    return { syncedCount, updatesCount: availableUpdatesCount.value };
  }

  /**
   * Checks ONLY a single installed plugin against its own remote registry for independent OTA update.
   */
  async function checkSinglePluginUpdate(pluginId: string): Promise<{
    hasUpdate: boolean;
    update: PluginUpdateCandidate | null;
    latestVersion: string;
  }> {
    const local = getInstalledPlugin(pluginId);
    if (!local) {
      return { hasUpdate: false, update: null, latestVersion: '' };
    }
    checkingSinglePluginId.value = pluginId;
    try {
      const targetUrls = new Set<string>();
      if (local.registryUrl) targetUrls.add(local.registryUrl);
      if (isDesktopUiMode()) {
        targetUrls.add('https://raw.githubusercontent.com/HaydenXue/melune-plugins/main/melune-desktop-registry.json');
      }
      targetUrls.add(DEFAULT_PLUGIN_REGISTRY_URL);
      for (const u of targetUrls) {
        await addOrRefreshRegistry(u).catch(() => {});
      }
      const update = getAvailableUpdate(pluginId);
      return {
        hasUpdate: Boolean(update),
        update,
        latestVersion: update?.manifest.version || local.manifest.version,
      };
    } finally {
      checkingSinglePluginId.value = '';
    }
  }

  async function installVerifiedManifest(
    manifest: MelunePluginManifest,
    registryUrl?: string,
    options: { silentToast?: boolean; isUpdate?: boolean } = {},
  ): Promise<boolean> {
    const ui = useUiStore();
    if (!isAppVersionCompatible(manifest)) {
      if (!options.silentToast) {
        ui.showToast(`「${manifest.name}」需要弥音 v${manifest.minAppVersion} 及以上版本`, 3400);
      }
      return false;
    }
    installingId.value = manifest.id;
    try {
      const bundle = await downloadAndVerifyPluginBundle(manifest, registryUrl);
      const now = Date.now();
      const existingIdx = installed.value.findIndex((p) => p.manifest.id === manifest.id);
      const existing = existingIdx >= 0 ? installed.value[existingIdx] : null;
      const record: InstalledMelunePlugin = {
        manifest: { ...manifest, sha256: bundle.sha256 },
        code: bundle.code,
        sourceUrl: bundle.sourceUrl,
        registryUrl: registryUrl || existing?.registryUrl,
        enabled: existing ? existing.enabled : true,
        installedAt: existing ? existing.installedAt : now,
        updatedAt: now,
        grantedPermissions: [...manifest.permissions],
      };

      // Lossless upgrade: strictly preserves ext.data.<id>:* storage & user's enabled/pinned state!
      if (existingIdx >= 0) {
        installed.value.splice(existingIdx, 1, record);
      } else {
        installed.value.unshift(record);
      }
      await echoSystem.kvSetJson(INSTALLED_KEY, installed.value);
      if (
        isDefaultLibraryPlugin(record) &&
        !libraryPinnedIds.value.includes(record.manifest.id) &&
        !libraryDismissedIds.value.includes(record.manifest.id)
      ) {
        libraryPinnedIds.value.push(record.manifest.id);
        await persistMeta();
      }

      if (!safeMode.value && record.enabled) {
        bindHostBridge();
        const ok = await pluginRuntime.loadPlugin(record);
        if (!ok) {
          const st = pluginRuntime.getPluginRuntimeStatus(record.manifest.id);
          if (!options.silentToast) {
            ui.showToast(st.lastError || '插件已更新，但初始化异常', 3200);
          }
          return false;
        }
      }
      if (!options.silentToast) {
        echoSystem.haptic('success');
        ui.showToast(`${options.isUpdate ? '已独立热更新' : '已安装'}「${record.manifest.name}」`);
      }
      return true;
    } catch (err: any) {
      if (!options.silentToast) {
        ui.showToast(err?.message || '插件安装失败', 3400);
      }
      return false;
    } finally {
      installingId.value = '';
      runtimeTick.value += 1;
    }
  }

  async function applyParsedLocalBundles(
    bundles: Array<{ manifest: MelunePluginManifest; code: string; sha256: string }>,
    isPack: boolean,
  ): Promise<boolean> {
    const ui = useUiStore();
    try {
      const importedNames: string[] = [];
      const skippedReasons: string[] = [];

      for (const parsed of bundles) {
        const manifest = parsed.manifest;
        if (!isAppVersionCompatible(manifest)) {
          skippedReasons.push(`「${manifest.name}」需弥音 v${manifest.minAppVersion}+`);
          continue;
        }
        installingId.value = manifest.id;
        const now = Date.now();
        const existingIdx = installed.value.findIndex((p) => p.manifest.id === manifest.id);
        const existing = existingIdx >= 0 ? installed.value[existingIdx] : null;
        const record: InstalledMelunePlugin = {
          manifest: { ...manifest, sha256: parsed.sha256 },
          code: parsed.code,
          sourceUrl: `local://${manifest.id}.melune`,
          registryUrl: existing?.registryUrl,
          enabled: true,
          installedAt: existing ? existing.installedAt : now,
          updatedAt: now,
          grantedPermissions: [...manifest.permissions],
        };
        if (existingIdx >= 0) {
          installed.value.splice(existingIdx, 1, record);
        } else {
          installed.value.unshift(record);
        }
        if (
          isDefaultLibraryPlugin(record) &&
          !libraryPinnedIds.value.includes(record.manifest.id) &&
          !libraryDismissedIds.value.includes(record.manifest.id)
        ) {
          libraryPinnedIds.value.push(record.manifest.id);
          await persistMeta();
        }
        if (!safeMode.value) {
          bindHostBridge();
          const ok = await pluginRuntime.loadPlugin(record);
          if (!ok) {
            const st = pluginRuntime.getPluginRuntimeStatus(record.manifest.id);
            skippedReasons.push(`「${manifest.name}」初始化异常: ${st.lastError || '未知错误'}`);
            continue;
          }
        }
        importedNames.push(record.manifest.name);
      }

      if (importedNames.length > 0) {
        await echoSystem.kvSetJson(INSTALLED_KEY, installed.value);
        echoSystem.haptic('success');
        if (isPack) {
          const skipSuffix = skippedReasons.length > 0 ? `（跳过 ${skippedReasons.length} 款）` : '';
          ui.showToast(`已从离线包导入 ${importedNames.length} 款插件${skipSuffix}`, 3400);
        } else {
          ui.showToast(`已从本地导入并启用「${importedNames[0]}」`);
        }
        return true;
      }

      ui.showToast(skippedReasons[0] || '未能导入插件包', 3400);
      return false;
    } finally {
      installingId.value = '';
      runtimeTick.value += 1;
    }
  }

  function requestLocalPluginImportReview(rawJsonText: string, fileName = 'plugin.melune'): boolean {
    const ui = useUiStore();
    try {
      const { isPack, bundles } = parseLocalPluginImportJson(rawJsonText);
      const cleanName = String(fileName || '').trim() || 'plugin.melune';
      pendingReview.value = null;
      pendingLocalImport.value = {
        fileName: cleanName,
        isPack: isPack || bundles.length > 1,
        bundles: bundles.map((b) => ({
          manifest: b.manifest,
          code: b.code,
          sha256: b.sha256,
          isUpdate: Boolean(getInstalledPlugin(b.manifest.id)),
          compatible: isAppVersionCompatible(b.manifest),
        })),
      };
      return true;
    } catch (err: any) {
      ui.showToast(err?.message || '本地插件包解析失败', 3400);
      return false;
    }
  }

  function cancelLocalImportReview() {
    pendingLocalImport.value = null;
  }

  async function confirmLocalPluginImport(): Promise<boolean> {
    const req = pendingLocalImport.value;
    if (!req) return false;
    const ok = await applyParsedLocalBundles(req.bundles, req.isPack);
    pendingLocalImport.value = null;
    return ok;
  }

  async function installLocalPluginBundle(rawJsonText: string): Promise<boolean> {
    const ui = useUiStore();
    try {
      const { isPack, bundles } = parseLocalPluginImportJson(rawJsonText);
      return await applyParsedLocalBundles(bundles, isPack);
    } catch (err: any) {
      ui.showToast(err?.message || '本地插件包解析失败', 3400);
      return false;
    }
  }

  /**
   * Applies incoming plugin bundles from MELUNE Connect (LAN peer or WebDAV cloud) with full
   * manifest validation, SHA-256 verification, platform compatibility checks, and opt-in config restore.
   */
  async function applySyncedPluginBundles(
    rawBundles: readonly SyncedPluginBundle[],
    options: { includeConfigs?: boolean } = {},
  ): Promise<PluginSyncApplySummary> {
    const summary: PluginSyncApplySummary = {
      installed: [],
      updated: [],
      skippedIncompatible: [],
      skippedInvalid: [],
      skippedOlder: 0,
      configsRestored: 0,
    };
    if (!Array.isArray(rawBundles) || rawBundles.length === 0) return summary;

    const currentPlatform = getCurrentPluginPlatform();
    const restoreConfigs = Boolean(options.includeConfigs);
    let mutated = false;

    for (const raw of rawBundles) {
      const bundle = validateSyncedPluginBundle(raw);
      if (!bundle) {
        const rawId = String((raw as any)?.manifest?.id || 'unknown');
        summary.skippedInvalid.push(rawId);
        continue;
      }
      if (!isAppVersionCompatible(bundle.manifest) || !isPluginCompatibleWithPlatform(bundle.manifest, currentPlatform)) {
        summary.skippedIncompatible.push(bundle.manifest.name || bundle.manifest.id);
        continue;
      }

      const existingIdx = installed.value.findIndex((p) => p.manifest.id === bundle.manifest.id);
      const existing = existingIdx >= 0 ? installed.value[existingIdx] : undefined;
      const decision = shouldIncomingBundleReplaceLocal(existing, bundle);

      let restoredKeys = 0;
      if (restoreConfigs && bundle.configs && Object.keys(bundle.configs).length > 0) {
        restoredKeys = await importPluginRawStorage(bundle.manifest.id, bundle.configs);
        summary.configsRestored += restoredKeys;
      }

      if (decision === 'skip') {
        summary.skippedOlder += 1;
        // If user opted into config sync and configs were updated for an existing active plugin, hot-reload it
        if (restoredKeys > 0 && existing && existing.enabled && !safeMode.value) {
          bindHostBridge();
          await pluginRuntime.loadPlugin(existing);
        }
        continue;
      }

      const now = Date.now();
      const record: InstalledMelunePlugin = {
        manifest: { ...bundle.manifest, sha256: bundle.sha256 },
        code: bundle.code,
        sourceUrl: bundle.sourceUrl || existing?.sourceUrl || `sync://${bundle.manifest.id}.melune`,
        registryUrl: bundle.registryUrl || existing?.registryUrl,
        enabled: existing ? existing.enabled : bundle.enabled !== false,
        installedAt: existing ? existing.installedAt : now,
        updatedAt: Math.max(bundle.updatedAt || now, now),
        grantedPermissions: [...bundle.manifest.permissions],
      };

      if (existingIdx >= 0) {
        installed.value.splice(existingIdx, 1, record);
        summary.updated.push(record.manifest.name || record.manifest.id);
      } else {
        installed.value.unshift(record);
        summary.installed.push(record.manifest.name || record.manifest.id);
      }
      mutated = true;

      if (
        isDefaultLibraryPlugin(record) &&
        !libraryPinnedIds.value.includes(record.manifest.id) &&
        !libraryDismissedIds.value.includes(record.manifest.id)
      ) {
        libraryPinnedIds.value.push(record.manifest.id);
        await persistMeta();
      }

      if (!safeMode.value && record.enabled) {
        bindHostBridge();
        await pluginRuntime.loadPlugin(record);
      }
    }

    if (mutated) {
      await echoSystem.kvSetJson(INSTALLED_KEY, installed.value);
      runtimeTick.value += 1;
    } else if (summary.configsRestored > 0) {
      runtimeTick.value += 1;
    }

    return summary;
  }

  async function exportPluginBundle(pluginId: string): Promise<boolean> {
    const ui = useUiStore();
    const record = installed.value.find((p) => p.manifest.id === pluginId);
    if (!record) {
      ui.showToast('未找到已安装的该插件');
      return false;
    }
    try {
      const content = serializePluginBundleJson({
        manifest: record.manifest,
        code: record.code,
      });
      const safeId = record.manifest.id.replace(/[^a-zA-Z0-9._-]/g, '-');
      const safeVer = record.manifest.version.replace(/[^a-zA-Z0-9._-]/g, '-');
      const fileName = `${safeId}-v${safeVer}.melune`;
      const res = await echoSystem.saveOrShareTextFile({
        fileName,
        content,
        title: `导出离线插件包 · ${record.manifest.name}`,
        mimeType: 'application/octet-stream',
      });
      if (res.cancelled) return false;
      if (res.saved) {
        echoSystem.haptic('success');
        ui.showToast(res.path ? `已导出「${record.manifest.name}」(.melune)` : `已导出「${record.manifest.name}」离线包`);
        return true;
      }
      ui.showToast(res.message || '导出插件失败', 3000);
      return false;
    } catch (err: any) {
      ui.showToast(err?.message || '导出插件失败', 3000);
      return false;
    }
  }

  async function exportAllInstalledPlugins(filterIds?: string[]): Promise<boolean> {
    const ui = useUiStore();
    const list = filterIds?.length
      ? installed.value.filter((p) => filterIds.includes(p.manifest.id))
      : installed.value;
    if (!list.length) {
      ui.showToast('当前没有可导出的已安装插件');
      return false;
    }
    try {
      const content = serializePluginPackJson(
        list.map((p) => ({ manifest: p.manifest, code: p.code })),
      );
      const stamp = new Date().toISOString().slice(0, 10).replace(/-/g, '');
      const fileName = `melune-plugins-backup-${stamp}.melune`;
      const res = await echoSystem.saveOrShareTextFile({
        fileName,
        content,
        title: `备份全部 ${list.length} 款弥音插件`,
        mimeType: 'application/octet-stream',
      });
      if (res.cancelled) return false;
      if (res.saved) {
        echoSystem.haptic('success');
        ui.showToast(`已打包导出 ${list.length} 款已安装插件备份 (.melune)`);
        return true;
      }
      ui.showToast(res.message || '批量导出插件失败', 3000);
      return false;
    } catch (err: any) {
      ui.showToast(err?.message || '批量导出插件失败', 3000);
      return false;
    }
  }

  /**
   * Lossless 1-click hot-update for a single installed plugin:
   * - If the new version requests ZERO newly added permissions, updates immediately in place (preserving ext.data.*).
   * - If the new version adds permissions the user hasn't granted yet, opens the permission review modal cleanly.
   */
  async function updateSinglePlugin(pluginId: string): Promise<'updated' | 'review' | 'none' | 'failed'> {
    const local = getInstalledPlugin(pluginId);
    const up = getAvailableUpdate(pluginId);
    if (!local || !up) return 'none';
    const grantedSet = new Set<MelunePermission>(local.grantedPermissions || local.manifest.permissions || []);
    const hasNewPermission = (up.manifest.permissions || []).some((p) => !grantedSet.has(p));
    if (hasNewPermission) {
      requestInstallReview(up.manifest, up.registryUrl, up.registryName);
      return 'review';
    }
    const ok = await installVerifiedManifest(up.manifest, up.registryUrl, {
      isUpdate: true,
    });
    return ok ? 'updated' : 'failed';
  }

  async function updateAllAvailablePlugins(
    filterIds?: readonly string[],
  ): Promise<{ updated: number; failed: number }> {
    if (updatingAll.value) return { updated: 0, failed: 0 };
    updatingAll.value = true;
    let updated = 0;
    let failed = 0;
    try {
      const allowed = filterIds && filterIds.length ? new Set(filterIds) : null;
      const snapshot = allowed
        ? installed.value.filter((item) => allowed.has(item.manifest.id))
        : [...installed.value];
      for (const item of snapshot) {
        const up = getAvailableUpdate(item.manifest.id);
        if (!up) continue;
        const ok = await installVerifiedManifest(up.manifest, up.registryUrl, {
          silentToast: true,
          isUpdate: true,
        });
        if (ok) updated += 1;
        else failed += 1;
      }
      if (updated > 0) {
        echoSystem.haptic('success');
        useUiStore().showToast(
          failed > 0 ? `已热更新 ${updated} 款插件（${failed} 款失败）` : `已无损热更新 ${updated} 款插件`,
        );
      }
      return { updated, failed };
    } finally {
      updatingAll.value = false;
      runtimeTick.value += 1;
    }
  }

  async function removeRegistry(url: string) {
    const target = registries.value.find((r) => r.url === url);
    if (target && isDefaultRegistryEntry(target)) {
      defaultRegistryDismissed.value = true;
      await persistMeta();
    }
    registries.value = registries.value.filter((r) => r.url !== url);
    await echoSystem.kvSetJson(REGISTRIES_KEY, registries.value);
    runtimeTick.value += 1;
  }

  function getInstalledPlugin(id: string): InstalledMelunePlugin | undefined {
    return installed.value.find((p) => p.manifest.id === id);
  }

  function isPluginActive(pluginId: string): boolean {
    void runtimeTick.value;
    if (safeMode.value) return false;
    return installed.value.some((p) => p.manifest.id === pluginId && p.enabled);
  }

  function resolvePluginPresentation(pluginId: string): MelunePluginPresentation {
    if (!isDesktopUiMode() && pluginRuntime.hasPluginCapability(pluginId, 'device.connect')) {
      return 'sheet';
    }
    const manifest = getInstalledPlugin(pluginId)?.manifest;
    if (manifest?.presentation === 'page' || manifest?.presentation === 'sheet') {
      return manifest.presentation;
    }
    return LEGACY_PAGE_PLUGIN_IDS.has(pluginId) ? 'page' : 'sheet';
  }

  function saveHubScrollTop(top: number) {
    hubScrollTop.value = Math.max(0, Math.round(Number(top) || 0));
  }

  function clearPendingReturnToHub() {
    pendingReturnToHub.value = false;
  }

  function consumePendingReturnToHub(): { tab: 'profile' | 'plugins' | 'settings'; scrollTop: number } | null {
    if (!pendingReturnToHub.value) return null;
    pendingReturnToHub.value = false;
    return {
      tab: pendingReturnTab.value,
      scrollTop: hubScrollTop.value,
    };
  }

  function openPluginManage(pluginId: string, fromPanel = false) {
    if (!getInstalledPlugin(pluginId)) return;
    detailMode.value = 'manage';
    detailCanReturnToPanel.value = Boolean(fromPanel);
    detailPluginId.value = pluginId;
  }

  function closeCarPlugin() {
    carActivePluginId.value = '';
  }

  function openPlugin(pluginId: string): boolean {
    if (!getInstalledPlugin(pluginId)) return false;
    const ui = useUiStore();
    const inCarShell =
      typeof document !== 'undefined' && document.documentElement.classList.contains('is-car-mode');
    if (inCarShell) {
      if (!isPluginActive(pluginId) || !getStatus(pluginId).hasPanel) {
        openPluginManage(pluginId, false);
        return true;
      }
      activePanelPluginId.value = pluginId;
      carActivePluginId.value = pluginId;
      detailPluginId.value = '';
      detailCanReturnToPanel.value = false;
      return true;
    }
    const nativeRoute = isPluginActive(pluginId) ? pluginRuntime.getNativeWorkbenchRoute(pluginId) : null;
    if (nativeRoute) {
      if (ui.accountSheetOpen) {
        pendingReturnToHub.value = true;
        pendingReturnTab.value = ui.accountSheetTab || 'plugins';
        ui.accountSheetOpen = false;
      } else {
        pendingReturnToHub.value = false;
      }
      detailPluginId.value = '';
      detailCanReturnToPanel.value = false;
      void router.push(nativeRoute);
      return true;
    }
    if (!isPluginActive(pluginId) || !getStatus(pluginId).hasPanel) {
      // Sheet-stacked management view keeps underlying Plugin Center intact
      openPluginManage(pluginId, false);
      return true;
    }
    activePanelPluginId.value = pluginId;
    if (resolvePluginPresentation(pluginId) === 'page') {
      if (ui.accountSheetOpen) {
        pendingReturnToHub.value = true;
        pendingReturnTab.value = ui.accountSheetTab || 'plugins';
        ui.accountSheetOpen = false;
      } else {
        pendingReturnToHub.value = false;
      }
      detailPluginId.value = '';
      detailCanReturnToPanel.value = false;
      void router.push(`/plugin/${encodeURIComponent(pluginId)}`);
      return true;
    }
    // Sheet plugin (z-92) stacks cleanly over AccountVipSheet (z-75) without dismissing Plugin Center!
    detailMode.value = 'panel';
    detailCanReturnToPanel.value = false;
    detailPluginId.value = pluginId;
    return true;
  }

  function openPluginPanel(pluginId: string): boolean {
    if (!isPluginActive(pluginId)) return false;
    return openPlugin(pluginId);
  }

  function openPluginDetail(pluginId: string) {
    openPlugin(pluginId);
  }

  function closePluginDetail() {
    detailPluginId.value = '';
    detailCanReturnToPanel.value = false;
  }

  function requestInstallReview(manifest: MelunePluginManifest, registryUrl?: string, registryName?: string) {
    const validated = validatePluginManifest(manifest);
    const existing = getInstalledPlugin(validated.id);
    pendingReview.value = {
      manifest: validated,
      registryUrl,
      registryName,
      isUpdate: Boolean(existing),
    };
  }

  function cancelInstallReview() {
    pendingReview.value = null;
  }

  async function confirmPendingInstall(): Promise<boolean> {
    const req = pendingReview.value;
    if (!req) return false;
    const ok = await installVerifiedManifest(req.manifest, req.registryUrl, {
      isUpdate: req.isUpdate,
    });
    if (ok) pendingReview.value = null;
    return ok;
  }

  async function togglePluginEnabled(pluginId: string) {
    const idx = installed.value.findIndex((p) => p.manifest.id === pluginId);
    if (idx < 0) return;
    const target = installed.value[idx];
    const nextEnabled = !target.enabled;
    const updated: InstalledMelunePlugin = { ...target, enabled: nextEnabled };
    installed.value.splice(idx, 1, updated);
    await echoSystem.kvSetJson(INSTALLED_KEY, installed.value);

    if (nextEnabled && !safeMode.value) {
      bindHostBridge();
      await pluginRuntime.loadPlugin(updated);
    } else {
      if (carActivePluginId.value === pluginId) {
        carActivePluginId.value = '';
      }
      await pluginRuntime.unloadPlugin(pluginId);
    }
    runtimeTick.value += 1;
    void refreshAvailableWorkspaces();
  }

  async function batchSetPluginsEnabled(pluginIds: readonly string[], enabled: boolean): Promise<number> {
    const idSet = new Set(pluginIds.map((x) => String(x || '').trim()).filter(Boolean));
    if (!idSet.size) return 0;
    let changed = 0;
    bindHostBridge();
    const toLoad: InstalledMelunePlugin[] = [];
    const toUnload: string[] = [];
    for (let i = 0; i < installed.value.length; i += 1) {
      const item = installed.value[i];
      if (!idSet.has(item.manifest.id) || item.enabled === enabled) continue;
      const updated: InstalledMelunePlugin = { ...item, enabled };
      installed.value.splice(i, 1, updated);
      changed += 1;
      if (enabled && !safeMode.value) toLoad.push(updated);
      else toUnload.push(item.manifest.id);
    }
    if (!changed) return 0;
    await echoSystem.kvSetJson(INSTALLED_KEY, installed.value);
    for (const u of toUnload) {
      if (carActivePluginId.value === u) carActivePluginId.value = '';
      await pluginRuntime.unloadPlugin(u).catch(() => {});
    }
    for (const l of toLoad) {
      await pluginRuntime.loadPlugin(l).catch(() => {});
    }
    runtimeTick.value += 1;
    await refreshAvailableWorkspaces();
    return changed;
  }

  async function batchUninstallPlugins(pluginIds: readonly string[]): Promise<number> {
    const uniqueIds = Array.from(new Set(pluginIds.map((x) => String(x || '').trim()).filter(Boolean)));
    if (!uniqueIds.length) return 0;
    let removed = 0;
    for (const id of uniqueIds) {
      if (!installed.value.some((p) => p.manifest.id === id)) continue;
      await uninstallPlugin(id);
      removed += 1;
    }
    await refreshAvailableWorkspaces();
    return removed;
  }

  async function clearPluginStorage(pluginId: string): Promise<number> {
    const removed = await pluginRuntime.clearPluginData(pluginId);
    runtimeTick.value += 1;
    return removed;
  }

  async function uninstallPlugin(pluginId: string) {
    await pluginRuntime.unloadPlugin(pluginId);
    installed.value = installed.value.filter((p) => p.manifest.id !== pluginId);
    if (activePanelPluginId.value === pluginId) {
      activePanelPluginId.value = '';
    }
    if (carActivePluginId.value === pluginId) {
      carActivePluginId.value = '';
    }
    if (detailPluginId.value === pluginId) {
      detailPluginId.value = '';
      detailCanReturnToPanel.value = false;
    }
    let metaChanged = false;
    if (pinnedIds.value.includes(pluginId)) {
      pinnedIds.value = pinnedIds.value.filter((id) => id !== pluginId);
      metaChanged = true;
    }
    if (libraryPinnedIds.value.includes(pluginId)) {
      libraryPinnedIds.value = libraryPinnedIds.value.filter((id) => id !== pluginId);
      metaChanged = true;
    }
    if (hiddenPlayerShortcutIds.value.includes(pluginId)) {
      hiddenPlayerShortcutIds.value = hiddenPlayerShortcutIds.value.filter((id) => id !== pluginId);
      metaChanged = true;
    }
    if (metaChanged) {
      await persistMeta();
    }
    await echoSystem.kvSetJson(INSTALLED_KEY, installed.value);
    runtimeTick.value += 1;
  }

  async function handleDeepLinkUri(rawUri: string): Promise<boolean> {
    const intent = parseMeluneExtensionDeepLink(rawUri);
    if (!intent) return false;
    const ui = useUiStore();
    ui.openAccountSheet('plugins');
    try {
      const saved = await addOrRefreshRegistry(intent.registryUrl);
      if (intent.pluginId) {
        const target = saved.plugins.find((p) => p.id === intent.pluginId);
        if (target) {
          requestInstallReview(target, saved.url, saved.name);
        } else {
          ui.showToast(`源「${saved.name}」中未找到插件 ${intent.pluginId}`, 3000);
        }
      } else {
        ui.showToast(`已导入插件源「${saved.name}」（${saved.plugins.length} 款扩展）`);
      }
      return true;
    } catch (err: any) {
      ui.showToast(err?.message || '解析扩展链接失败', 3200);
      return false;
    }
  }

  async function copyShareLink(registryUrl: string, pluginId?: string) {
    const link = buildMelunePluginShareLink(registryUrl, pluginId);
    if (!link) return;
    await echoSystem.copyToClipboard(link);
    echoSystem.haptic('success');
    useUiStore().showToast('已复制 melune:// 扩展分享链接');
  }

  async function runLaunchHooks() {
    if (!hydrated || safeMode.value) return;
    await pluginRuntime.runLaunchHooks();
  }

  async function notifyAuthLogin(userid: string) {
    if (!hydrated || safeMode.value) return;
    await pluginRuntime.runAuthLoginHooks(userid);
  }

  function getStatus(pluginId: string) {
    void runtimeTick.value;
    return pluginRuntime.getPluginRuntimeStatus(pluginId);
  }

  function getDiagnostics(pluginId: string) {
    void runtimeTick.value;
    return pluginRuntime.getPluginDiagnostics(pluginId);
  }

  function getBadge(pluginId: string): MelunePanelBadge | null {
    void runtimeTick.value;
    return pluginRuntime.getPluginBadge(pluginId);
  }

  async function applyIncomingLanTransfer(payload: {
    kind: 'registry' | 'melune-bundle' | 'script-url' | 'script-code';
    content: string;
    fileName?: string;
  }): Promise<boolean> {
    const ui = useUiStore();
    const raw = String(payload?.content || '').trim();
    if (!raw) {
      ui.showToast('收到的内容为空');
      return false;
    }
    if (payload.kind === 'melune-bundle') {
      return requestLocalPluginImportReview(raw, payload.fileName || 'transfer.melune');
    }
    if (payload.kind === 'registry') {
      if (parseMeluneExtensionDeepLink(raw)) {
        return handleDeepLinkUri(raw);
      }
      const saved = await addOrRefreshRegistry(raw);
      hubSubTab.value = 'store';
      ui.showToast(`已通过手机扫码添加扩展源「${saved.name}」（${saved.plugins.length} 款）`, 3400);
      return true;
    }
    if (payload.kind === 'script-url' || payload.kind === 'script-code') {
      const lxPlugin = installed.value.find((p) => p.manifest.id === 'melune-lx-source-adapter' && p.enabled);
      if (lxPlugin && !safeMode.value) {
        const actionName = payload.kind === 'script-url' ? 'importUrl' : 'importCode';
        try {
          await pluginRuntime.dispatchPluginAction('melune-lx-source-adapter', actionName, { value: raw });
          runtimeTick.value += 1;
          return true;
        } catch {
          // fall through to clipboard helper
        }
      }
      await echoSystem.copyToClipboard(raw).catch(() => {});
      ui.showToast(
        lxPlugin
          ? '已收到自定义脚本并写入剪贴板，请在「自定音源」插件中粘贴导入'
          : '已收到自定义脚本并写入剪贴板；请先在扩展商店安装「自定音源」插件后再导入',
        4200,
      );
      return true;
    }
    return false;
  }

  return {
    registries,
    installed,
    safeMode,
    developerMode,
    busy,
    syncingRegistryUrl,
    checkingSinglePluginId,
    updatingAll,
    installingId,
    activePanelPluginId,
    carActivePluginId,
    closeCarPlugin,
    detailPluginId,
    detailMode,
    detailCanReturnToPanel,
    detailPlugin,
    hubSubTab,
    hubScrollTop,
    pendingReturnToHub,
    pendingReturnTab,
    saveHubScrollTop,
    clearPendingReturnToHub,
    consumePendingReturnToHub,
    pendingReview,
    pendingLocalImport,
    defaultRegistryDismissed,
    defaultLoading,
    defaultLoadError,
    pinnedIds,
    pinnedPanelPlugins,
    libraryPinnedIds,
    libraryDismissedIds,
    libraryPanelPlugins,
    hiddenPlayerShortcutIds,
    isPlayerShortcutVisible,
    setPlayerShortcutVisible,
    togglePlayerShortcutVisible,
    hasDefaultRegistry,
    enabledCount,
    hasAudioResolverPlugin,
    audioSourcePlugins,
    searchProviders,
    searchViaProvider,
    registeredLandscapeStages,
    effectiveLandscapeStages,
    hasLandscapeCapability,
    hasPortraitCoverWall,
    hasMediaDownloader,
    hasDeviceConnectCapability,
    hasListenTogetherCapability,
    hasDesktopDownloadCapability,
    hasPluginCapability,
    getPluginWorkbenchRoute,
    enqueueMediaDownload,
    installLocalPluginBundle,
    applySyncedPluginBundles,
    requestLocalPluginImportReview,
    cancelLocalImportReview,
    confirmLocalPluginImport,
    exportPluginBundle,
    exportAllInstalledPlugins,
    hasKaraokeCapability,
    karaokeState,
    setKaraokeMode,
    setKaraokeEffect,
    setKaraokeStrength,
    cycleKaraokeMode,
    playerFooterActions,
    triggerPlayerFooterAction,
    registeredLyricStyles,
    hasLandscapeStagePreset,
    hasLyricStylePreset,
    availableUpdatesCount,
    hydrate,
    persistAll,
    ensureDefaultRegistryLoaded,
    syncRegistriesIfStale,
    restoreDefaultRegistry,
    refreshAllRegistries,
    checkSinglePluginUpdate,
    updateSinglePlugin,
    updateAllAvailablePlugins,
    isAppVersionCompatible,
    setSafeMode,
    setDeveloperMode,
    addOrRefreshRegistry,
    removeRegistry,
    getInstalledPlugin,
    isPluginActive,
    resolvePluginPresentation,
    openPlugin,
    openPluginManage,
    openPluginPanel,
    getAvailableUpdate,
    openPluginDetail,
    closePluginDetail,
    isPinned,
    togglePinPlugin,
    isLibraryPinned,
    toggleLibraryPinPlugin,
    requestInstallReview,
    cancelInstallReview,
    confirmPendingInstall,
    togglePluginEnabled,
    batchSetPluginsEnabled,
    batchUninstallPlugins,
    availableSourceWorkspaces,
    activeWorkspaceKey,
    activeWorkspace,
    workspaceHomeFeed,
    workspaceProfile,
    workspaceLoading,
    refreshAvailableWorkspaces,
    refreshActiveWorkspace,
    setActiveWorkspace,
    dispatchActiveWorkspaceAction,
    clearPluginStorage,
    uninstallPlugin,
    handleDeepLinkUri,
    applyIncomingLanTransfer,
    copyShareLink,
    runLaunchHooks,
    notifyAuthLogin,
    getStatus,
    getDiagnostics,
    getBadge,
  };
});
