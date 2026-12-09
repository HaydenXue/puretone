<script setup lang="ts">
import { computed, defineAsyncComponent, onMounted, onUnmounted, reactive, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { echoSystem } from '@/native/echoSystem';
import { isDesktopUiMode } from '@/platform/runtime';
import { initKugouEngine } from '@/services/kugou/kugouEngine';
import { hydratePlaylistCoverCache } from '@/services/playback/playlistCoverResolver';
import { checkForAppUpdate, FALLBACK_APP_VERSION, type ReleaseUpdateInfo } from '@/services/update/updateService';
import { useSettingsStore } from '@/stores/settings';
import { useAccountsStore } from '@/stores/accounts';
import { usePluginsStore } from '@/stores/plugins';
import { usePlayerStore } from '@/stores/player';
import { useStatsStore } from '@/stores/stats';
import { useUiStore } from '@/stores/ui';
import { useNetworkStore } from '@/stores/network';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import AppShell from '@/layouts/AppShell.vue';
import SplashOverlay from '@/components/SplashOverlay.vue';
import NowPlayingSheet from '@/components/NowPlayingSheet.vue';
import { DesktopShellAsync } from '@/desktop/loadDesktopShell';
import ComplianceDisclaimerModal, {
  COMPLIANCE_ACCEPTED_KEY,
  shouldShowComplianceDisclaimer,
  type ComplianceAcceptanceRecord,
} from '@/components/ComplianceDisclaimerModal.vue';

const FoliaPortraitWallStage = defineAsyncComponent(() => import('@/components/FoliaPortraitWallStage.vue'));
const AudioEffectSheet = defineAsyncComponent(() => import('@/components/AudioEffectSheet.vue'));
const AccountVipSheet = defineAsyncComponent(() => import('@/components/AccountVipSheet.vue'));
const LoginModal = defineAsyncComponent(() => import('@/components/LoginModal.vue'));
const SongActionSheet = defineAsyncComponent(() => import('@/components/SongActionSheet.vue'));
const AddToPlaylistSheet = defineAsyncComponent(() => import('@/components/AddToPlaylistSheet.vue'));
const SongCommentsSheet = defineAsyncComponent(() => import('@/components/SongCommentsSheet.vue'));
const ArtistPickerSheet = defineAsyncComponent(() => import('@/components/ArtistPickerSheet.vue'));
const UnblockSourceSheet = defineAsyncComponent(() => import('@/components/UnblockSourceSheet.vue'));
const PluginDetailSheet = defineAsyncComponent(() => import('@/components/PluginDetailSheet.vue'));
const PluginInstallModal = defineAsyncComponent(() => import('@/components/PluginInstallModal.vue'));
const LyricPosterModal = defineAsyncComponent(() => import('@/components/LyricPosterModal.vue'));
const VerificationModal = defineAsyncComponent(() => import('@/components/VerificationModal.vue'));
const UpdateModal = defineAsyncComponent(() => import('@/components/UpdateModal.vue'));
const DesktopUpdateModal = defineAsyncComponent(() => import('@/desktop/components/DesktopUpdateModal.vue'));
const MobileConnectSheet = defineAsyncComponent(() => import('@/components/MobileConnectSheet.vue'));

const mountedOverlays = reactive({
  portraitWall: false,
  audioEffect: false,
  accountVip: false,
  login: false,
  songAction: false,
  addToPlaylist: false,
  songComments: false,
  artistPicker: false,
  unblockSource: false,
  pluginDetail: false,
  pluginInstall: false,
  lyricPoster: false,
  verification: false,
  update: false,
  connect: false,
});

const router = useRouter();
const settings = useSettingsStore();
const accounts = useAccountsStore();
const plugins = usePluginsStore();
const player = usePlayerStore();
const stats = useStatsStore();
const ui = useUiStore();
const network = useNetworkStore();
const connect = useConnectStore();
const desktopMode = computed(() => isDesktopUiMode());

// On desktop, redirect legacy mobile account-sheet triggers directly to promoted top-level workbench routes
watch(
  () => [ui.accountSheetOpen, ui.accountSheetTab] as const,
  ([open, tab]) => {
    if (!desktopMode.value || !open) return;
    ui.accountSheetOpen = false;
    if (tab === 'plugins') {
      void router.push('/desktop/plugins');
    } else if (tab === 'settings') {
      void router.push('/desktop/settings');
    } else {
      void router.push('/desktop/replay');
    }
  },
);

const splashDone = ref(false);
const complianceReady = ref(false);
const pendingCompliancePrompt = ref(false);
const pendingAutoUpdate = ref<ReleaseUpdateInfo | null>(null);
let autoUpdatePromptTimer: ReturnType<typeof setTimeout> | null = null;
let nowPlayingPrewarmTimer: ReturnType<typeof setTimeout> | null = null;
let onlineServicesStarted = false;
let resolvedAppVersion = FALLBACK_APP_VERSION;
let pendingOpenNowPlayingOnConsent = false;
let pendingDeepLinkOnConsent = '';
let pendingOpenPluginIdOnConsent = '';
let removeAfterEachHook: (() => void) | null = null;

function openRequestedPluginSurface(pluginId: string) {
  const cleanId = String(pluginId || '').trim();
  if (!cleanId) return;
  if (!plugins.getInstalledPlugin(cleanId)) return;
  if (ui.nowPlayingOpen) {
    ui.nowPlayingOpen = false;
  }
  plugins.openPlugin(cleanId);
}

function flushPendingAutoUpdateIfReady() {
  if (!splashDone.value || !complianceReady.value || ui.complianceModalOpen || !pendingAutoUpdate.value) return;
  if (autoUpdatePromptTimer) clearTimeout(autoUpdatePromptTimer);
  autoUpdatePromptTimer = setTimeout(() => {
    autoUpdatePromptTimer = null;
    if (!splashDone.value || !complianceReady.value || ui.complianceModalOpen || !pendingAutoUpdate.value || ui.updateReleaseInfo) {
      return;
    }
    const next = pendingAutoUpdate.value;
    pendingAutoUpdate.value = null;
    ui.updateReleaseInfo = next;
  }, 260);
}

/**
 * Strictly gated behind explicit user acceptance of ComplianceDisclaimerModal:
 * ZERO external network requests or plugin launch hooks fire before the user agrees!
 */
function startOnlineServicesOnce() {
  if (onlineServicesStarted) return;
  onlineServicesStarted = true;
  complianceReady.value = true;

  void initKugouEngine().then(() => {
    player.syncNativeContextAndCatalog(true);
  });
  if (accounts.activeAccount) {
    void accounts.refreshAccountProfile(accounts.activeAccount.userid).finally(() => {
      player.syncNativeContextAndCatalog(true);
    });
  }
  if (pendingOpenNowPlayingOnConsent && player.currentSong) {
    pendingOpenNowPlayingOnConsent = false;
    ui.openNowPlaying('cover');
  }
  if (pendingDeepLinkOnConsent) {
    const uri = pendingDeepLinkOnConsent;
    pendingDeepLinkOnConsent = '';
    setTimeout(() => {
      void plugins.handleDeepLinkUri(uri);
    }, 450);
  }
  if (pendingOpenPluginIdOnConsent) {
    const pid = pendingOpenPluginIdOnConsent;
    pendingOpenPluginIdOnConsent = '';
    setTimeout(() => {
      openRequestedPluginSurface(pid);
    }, 420);
  }

  setTimeout(() => {
    void plugins.runLaunchHooks();
  }, 2000);

  // Plugin-gated mobile LAN auto-discovery & same-account PC handshake
  if (!desktopMode.value && plugins.hasDeviceConnectCapability) {
    void connect.startMobileAutoSynergy(() => accounts.activeAccount?.userid);
  }

  // Automatic cold-start update check (queues gracefully behind Splash & Compliance modal)
  setTimeout(async () => {
    if (!settings.autoCheckUpdate) return;
    try {
      const update = await checkForAppUpdate({
        silent: true,
        currentVersion: resolvedAppVersion,
        mirrorMode: settings.updateMirrorMode,
        customMirror: settings.customUpdateMirror,
        channel: settings.updateChannel,
      });
      if (update?.hasUpdate) {
        ui.availableUpdateVersion = update.latestVersion;
        pendingAutoUpdate.value = update;
      }
    } catch {
      // silent network error
    }
  }, 800);
}

watch([splashDone, complianceReady, () => ui.complianceModalOpen, pendingAutoUpdate], () => {
  flushPendingAutoUpdateIfReady();
});

watch(
  () => [ui.complianceAccepted, ui.complianceModalOpen],
  ([accepted, open]) => {
    if (accepted && !open && !onlineServicesStarted) {
      startOnlineServicesOnce();
    }
  },
);

watch(
  () => ({
    portraitWall: ui.portraitCoverWallOpen,
    audioEffect: ui.audioEffectSheetOpen,
    accountVip: ui.accountSheetOpen,
    login: ui.loginModalOpen,
    songAction: Boolean(ui.actionSheetSong),
    addToPlaylist: Boolean(ui.addToPlaylistSongs && ui.addToPlaylistSongs.length),
    songComments: Boolean(ui.commentsSheetSong),
    artistPicker: Boolean(ui.artistPickerCandidates && ui.artistPickerCandidates.length),
    unblockSource: Boolean(ui.unblockModalSong),
    pluginDetail: Boolean(plugins.detailPlugin),
    pluginInstall: Boolean(plugins.pendingReview),
    lyricPoster: Boolean(ui.lyricPosterSong),
    verification: Boolean(accounts.pendingChallenge),
    update: Boolean(ui.updateReleaseInfo),
    connect: Boolean(ui.connectSheetOpen),
  }),
  (next) => {
    if (next.portraitWall) mountedOverlays.portraitWall = true;
    if (next.audioEffect) mountedOverlays.audioEffect = true;
    if (next.accountVip) mountedOverlays.accountVip = true;
    if (next.login) mountedOverlays.login = true;
    if (next.songAction) mountedOverlays.songAction = true;
    if (next.addToPlaylist) mountedOverlays.addToPlaylist = true;
    if (next.songComments) mountedOverlays.songComments = true;
    if (next.artistPicker) mountedOverlays.artistPicker = true;
    if (next.unblockSource) mountedOverlays.unblockSource = true;
    if (next.pluginDetail) mountedOverlays.pluginDetail = true;
    if (next.pluginInstall) mountedOverlays.pluginInstall = true;
    if (next.lyricPoster) mountedOverlays.lyricPoster = true;
    if (next.verification) mountedOverlays.verification = true;
    if (next.update) mountedOverlays.update = true;
    if (next.connect) mountedOverlays.connect = true;
  },
  { immediate: true },
);

watch(
  () => ui.nowPlayingOpen,
  (open) => {
    if (!open) return;
    if (mountedOverlays.audioEffect && mountedOverlays.songComments && mountedOverlays.songAction) return;
    if (nowPlayingPrewarmTimer) clearTimeout(nowPlayingPrewarmTimer);
    // Pre-warm high-frequency NowPlaying bottom sheets after entrance settles so first tap never cold-snaps
    nowPlayingPrewarmTimer = setTimeout(() => {
      nowPlayingPrewarmTimer = null;
      mountedOverlays.audioEffect = true;
      mountedOverlays.songComments = true;
      mountedOverlays.songAction = true;
    }, 350);
  },
);

watch(
  () => router.currentRoute.value.path,
  (path) => {
    if (!isDesktopUiMode() && path === '/connect') {
      void router.replace('/home');
      ui.openConnectSheet();
    }
  },
  { immediate: true },
);

watch(
  () => network.lastRecoveredAt,
  (ts) => {
    if (!ts) return;
    player.recoverOnNetworkRestored();
    void initKugouEngine().then(() => {
      player.syncNativeContextAndCatalog(true);
    });
  },
);

watch(
  () => [accounts.activeAccount?.userid || '', accounts.activeAccount?.token || '', accounts.activeAccount?.vipType || 0],
  () => {
    player.syncNativeContextAndCatalog(false);
    if (!desktopMode.value && onlineServicesStarted && plugins.hasDeviceConnectCapability) {
      void connect.scanLanHostsOnce(accounts.activeAccount?.userid);
    }
  },
);

watch(
  () => plugins.hasDeviceConnectCapability,
  (enabled) => {
    if (desktopMode.value || !onlineServicesStarted) return;
    if (enabled && !(typeof document !== 'undefined' && document.hidden)) {
      void connect.startMobileAutoSynergy(() => accounts.activeAccount?.userid);
    } else {
      connect.stopMobileAutoSynergy({ pluginDisabled: !enabled });
    }
  },
);

watch(
  () => connect.lastDisconnectNotice?.seq || 0,
  (seq) => {
    if (desktopMode.value || !seq) return;
    const notice = connect.lastDisconnectNotice;
    if (notice?.message) {
      ui.showToast(notice.message, 3200);
    }
  },
);

function handleMobileConnectVisibility() {
  if (desktopMode.value || !onlineServicesStarted) return;
  if (document.hidden || !plugins.hasDeviceConnectCapability) {
    connect.stopMobileAutoSynergy();
  } else {
    void connect.startMobileAutoSynergy(() => accounts.activeAccount?.userid);
  }
}

onUnmounted(() => {
  if (typeof document !== 'undefined') {
    document.removeEventListener('visibilitychange', handleMobileConnectVisibility);
  }
  if (!desktopMode.value) {
    connect.stopMobileAutoSynergy();
  }
  if (autoUpdatePromptTimer) {
    clearTimeout(autoUpdatePromptTimer);
    autoUpdatePromptTimer = null;
  }
  if (nowPlayingPrewarmTimer) {
    clearTimeout(nowPlayingPrewarmTimer);
    nowPlayingPrewarmTimer = null;
  }
  if (removeAfterEachHook) {
    removeAfterEachHook();
    removeAfterEachHook = null;
  }
  network.dispose();
});

function onSplashDone() {
  splashDone.value = true;
  if (pendingCompliancePrompt.value) {
    pendingCompliancePrompt.value = false;
    ui.complianceModalOpen = true;
  }
  flushPendingAutoUpdateIfReady();
}

onMounted(async () => {
  network.init();
  if (typeof document !== 'undefined') {
    document.addEventListener('visibilitychange', handleMobileConnectVisibility);
  }
  await ui.initSystemInsets();
  const launchFlags = await echoSystem.getLaunchFlags();
  resolvedAppVersion = launchFlags.versionName || FALLBACK_APP_VERSION;
  pendingOpenNowPlayingOnConsent = Boolean(launchFlags.openNowPlaying);
  pendingDeepLinkOnConsent = String(launchFlags.pendingDeepLink || '').trim();
  pendingOpenPluginIdOnConsent = String(launchFlags.pendingOpenPluginId || '').trim();

  removeAfterEachHook = router.afterEach((to, from) => {
    if (from.name === 'plugin-page' && to.name !== 'plugin-page' && to.name !== 'playlist') {
      const restored = plugins.consumePendingReturnToHub();
      if (restored) {
        ui.accountSheetTab = restored.tab;
        ui.accountSheetOpen = true;
      }
    }
  });

  // Pure local-sandbox hydration first (zero external network calls)
  await Promise.all([
    settings.hydrate(),
    accounts.hydrate({ deferNetworkRefresh: true }),
    plugins.hydrate(resolvedAppVersion),
    player.hydrate(),
    stats.hydrate(),
    hydratePlaylistCoverCache(),
  ]);

  await echoSystem.onHardwareBack(() => {
    if (plugins.pendingReview) {
      plugins.cancelInstallReview();
      return;
    }
    if (plugins.detailPluginId) {
      plugins.closePluginDetail();
      return;
    }
    if (ui.closeTopOverlay()) return;
    const isRootTab = ['/home', '/library', '/search'].includes(router.currentRoute.value.path);
    if (!isRootTab && window.history.length > 1) {
      router.back();
    } else {
      void echoSystem.moveToBackground();
    }
  });

  await echoSystem.onOpenNowPlayingIntent(() => {
    if (complianceReady.value && player.currentSong) {
      ui.openNowPlaying('cover');
    }
  });

  await echoSystem.onDeepLink((uri) => {
    if (complianceReady.value) {
      void plugins.handleDeepLinkUri(uri);
    } else {
      pendingDeepLinkOnConsent = uri;
    }
  });

  await echoSystem.onOpenPluginIntent((pluginId) => {
    if (complianceReady.value) {
      openRequestedPluginSurface(pluginId);
    } else {
      pendingOpenPluginIdOnConsent = pluginId;
    }
  });

  await echoSystem.onAudioMatchOrbAction((ev) => {
    if (ev?.action === 'open_app') {
      if (complianceReady.value) {
        openRequestedPluginSurface('melune-audio-match');
      } else {
        pendingOpenPluginIdOnConsent = 'melune-audio-match';
      }
    }
  });

  // Mandatory compliance disclaimer gate on first launch AND after EVERY version update
  const compliance = await echoSystem.kvGetJson<ComplianceAcceptanceRecord | null>(COMPLIANCE_ACCEPTED_KEY, null);
  if (shouldShowComplianceDisclaimer(compliance, resolvedAppVersion)) {
    ui.complianceAccepted = false;
    complianceReady.value = false;
    if (splashDone.value) {
      ui.complianceModalOpen = true;
    } else {
      pendingCompliancePrompt.value = true;
    }
  } else {
    ui.complianceAccepted = true;
    startOnlineServicesOnce();
  }
});
</script>

<template>
  <template v-if="desktopMode">
    <DesktopShellAsync v-if="complianceReady" />
  </template>
  <template v-else>
    <AppShell v-if="complianceReady" />
    <NowPlayingSheet />
  </template>
  <FoliaPortraitWallStage v-if="mountedOverlays.portraitWall" />
  <AudioEffectSheet v-if="mountedOverlays.audioEffect" />
  <AccountVipSheet v-if="mountedOverlays.accountVip" />
  <LoginModal v-if="mountedOverlays.login" />
  <SongActionSheet v-if="mountedOverlays.songAction" />
  <AddToPlaylistSheet v-if="mountedOverlays.addToPlaylist" />
  <SongCommentsSheet v-if="mountedOverlays.songComments" />
  <ArtistPickerSheet v-if="mountedOverlays.artistPicker" />
  <UnblockSourceSheet v-if="mountedOverlays.unblockSource" />
  <PluginDetailSheet v-if="mountedOverlays.pluginDetail" />
  <PluginInstallModal v-if="mountedOverlays.pluginInstall" />
  <LyricPosterModal v-if="mountedOverlays.lyricPoster" />
  <VerificationModal v-if="mountedOverlays.verification" />
  <DesktopUpdateModal v-if="mountedOverlays.update && desktopMode" />
  <UpdateModal v-else-if="mountedOverlays.update" />
  <MobileConnectSheet v-if="mountedOverlays.connect && !desktopMode" />
  <ComplianceDisclaimerModal />
  <SplashOverlay @done="onSplashDone" />

  <!-- Lightweight Non-Intrusive Offline Status Pill (ONLY visible while truly offline) -->
  <Transition name="am-toast">
    <div
      v-if="!network.isOnline && complianceReady"
      data-offline-banner
      class="fixed top-[calc(var(--safe-top)+8px)] left-1/2 -translate-x-1/2 z-[114] px-3.5 py-1.5 rounded-full bg-[#1c1c1e]/92 text-white text-[11.5px] font-semibold flex items-center gap-2 whitespace-nowrap max-w-[90vw] shadow-md pointer-events-none"
    >
      <span class="w-2 h-2 rounded-full bg-[#ff9f0a] shrink-0" />
      <span class="truncate">当前无网络连接，恢复后将自动重连</span>
    </div>
  </Transition>

  <!-- iOS 26 Liquid Glass Top-Floating Pill Toast (keeps MiniPlayer, TabBar & Sheet footers clear) -->
  <Transition name="am-toast">
    <div
      v-if="ui.toastMessage"
      data-app-toast-pill
      class="fixed top-[calc(var(--safe-top)+12px)] left-1/2 -translate-x-1/2 z-[115] px-4 py-2 rounded-full lg-capsule text-[13px] font-semibold text-[var(--text-primary)] whitespace-nowrap max-w-[88vw] truncate pointer-events-none shadow-md"
    >
      {{ ui.toastMessage }}
    </div>
  </Transition>
</template>
