<script setup lang="ts">
import { onMounted, onUnmounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { echoSystem } from '@/native/echoSystem';
import { initKugouEngine } from '@/services/kugou/kugouEngine';
import { hydratePlaylistCoverCache } from '@/services/playback/playlistCoverResolver';
import { checkForAppUpdate, FALLBACK_APP_VERSION, type ReleaseUpdateInfo } from '@/services/update/updateService';
import { useSettingsStore } from '@/stores/settings';
import { useAccountsStore } from '@/stores/accounts';
import { usePluginsStore } from '@/stores/plugins';
import { usePlayerStore } from '@/stores/player';
import { useStatsStore } from '@/stores/stats';
import { useUiStore } from '@/stores/ui';
import AppShell from '@/layouts/AppShell.vue';
import SplashOverlay from '@/components/SplashOverlay.vue';
import NowPlayingSheet from '@/components/NowPlayingSheet.vue';
import FoliaPortraitWallStage from '@/components/FoliaPortraitWallStage.vue';
import AudioEffectSheet from '@/components/AudioEffectSheet.vue';
import AccountVipSheet from '@/components/AccountVipSheet.vue';
import LoginModal from '@/components/LoginModal.vue';
import SongActionSheet from '@/components/SongActionSheet.vue';
import AddToPlaylistSheet from '@/components/AddToPlaylistSheet.vue';
import SongCommentsSheet from '@/components/SongCommentsSheet.vue';
import ArtistPickerSheet from '@/components/ArtistPickerSheet.vue';
import UnblockSourceSheet from '@/components/UnblockSourceSheet.vue';
import PluginDetailSheet from '@/components/PluginDetailSheet.vue';
import PluginInstallModal from '@/components/PluginInstallModal.vue';
import VerificationModal from '@/components/VerificationModal.vue';
import UpdateModal from '@/components/UpdateModal.vue';
import LyricPosterModal from '@/components/LyricPosterModal.vue';
import ComplianceDisclaimerModal, {
  COMPLIANCE_ACCEPTED_KEY,
  shouldShowComplianceDisclaimer,
  type ComplianceAcceptanceRecord,
} from '@/components/ComplianceDisclaimerModal.vue';

const router = useRouter();
const settings = useSettingsStore();
const accounts = useAccountsStore();
const plugins = usePluginsStore();
const player = usePlayerStore();
const stats = useStatsStore();
const ui = useUiStore();

const splashDone = ref(false);
const complianceReady = ref(false);
const pendingCompliancePrompt = ref(false);
const pendingAutoUpdate = ref<ReleaseUpdateInfo | null>(null);
let autoUpdatePromptTimer: ReturnType<typeof setTimeout> | null = null;
let onlineServicesStarted = false;
let resolvedAppVersion = FALLBACK_APP_VERSION;
let pendingOpenNowPlayingOnConsent = false;
let pendingDeepLinkOnConsent = '';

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

  void initKugouEngine();
  if (accounts.activeAccount) {
    void accounts.refreshAccountProfile(accounts.activeAccount.userid);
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

  setTimeout(() => {
    void plugins.runLaunchHooks();
  }, 2000);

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

onUnmounted(() => {
  if (autoUpdatePromptTimer) {
    clearTimeout(autoUpdatePromptTimer);
    autoUpdatePromptTimer = null;
  }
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
  await ui.initSystemInsets();
  const launchFlags = await echoSystem.getLaunchFlags();
  resolvedAppVersion = launchFlags.versionName || FALLBACK_APP_VERSION;
  pendingOpenNowPlayingOnConsent = Boolean(launchFlags.openNowPlaying);
  pendingDeepLinkOnConsent = String(launchFlags.pendingDeepLink || '').trim();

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
  <AppShell v-if="complianceReady" />
  <NowPlayingSheet />
  <FoliaPortraitWallStage />
  <AudioEffectSheet />
  <AccountVipSheet />
  <LoginModal />
  <SongActionSheet />
  <AddToPlaylistSheet />
  <SongCommentsSheet />
  <ArtistPickerSheet />
  <UnblockSourceSheet />
  <PluginDetailSheet />
  <PluginInstallModal />
  <LyricPosterModal />
  <VerificationModal />
  <UpdateModal />
  <ComplianceDisclaimerModal />
  <SplashOverlay @done="onSplashDone" />

  <!-- iOS 26 Liquid Glass Bottom-Floating Pill Toast (keeps dynamic island & Cover Wall header clear) -->
  <Transition name="am-toast">
    <div
      v-if="ui.toastMessage"
      data-app-toast-pill
      class="fixed bottom-[calc(var(--safe-bottom)+92px)] left-1/2 -translate-x-1/2 z-[115] px-4 py-2 rounded-full lg-capsule text-[13px] font-semibold text-[var(--text-primary)] whitespace-nowrap max-w-[88vw] truncate pointer-events-none"
    >
      {{ ui.toastMessage }}
    </div>
  </Transition>
</template>
