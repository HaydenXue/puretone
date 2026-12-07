<script setup lang="ts">
import { onMounted, onUnmounted, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconUpload from '@iconify/icons-tabler/upload';
import { usePlayerStore } from '@/stores/player';
import { usePluginsStore } from '@/stores/plugins';
import { useSettingsStore } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoPlayer } from '@/native/echoPlayer';
import { isDesktopRuntime, prewarmTauriBindings } from '@/platform/runtime';
import { tauriSystemBridge, type DesktopLyricsSyncPayload } from '@/platform/tauriBridges';
import DesktopTitlebar from './DesktopTitlebar.vue';
import DesktopSidebar from './DesktopSidebar.vue';
import DesktopPlayerDock from './DesktopPlayerDock.vue';
import DesktopRightInspector from './DesktopRightInspector.vue';
import DesktopImmersiveStage from './DesktopImmersiveStage.vue';
import DesktopMiniPlayer from './DesktopMiniPlayer.vue';
import DesktopContextMenu from './DesktopContextMenu.vue';
import DesktopMvModal from './components/DesktopMvModal.vue';
import DesktopImportPlaylistModal from './components/DesktopImportPlaylistModal.vue';
import DesktopCommandPalette from './components/DesktopCommandPalette.vue';
import { resolveDesktopRouteComponent } from './desktopRouteMap';
import { useDesktopStore } from './desktopState';
import { useDesktopShortcuts } from './useDesktopShortcuts';
import { useDesktopOverlayScrollbars } from './useDesktopOverlayScrollbars';
import { importDroppedAudioFiles } from './localAudioHelper';
import './desktop-glass.css';

const route = useRoute();
const router = useRouter();
const player = usePlayerStore();
const plugins = usePluginsStore();
const settings = useSettingsStore();
const ui = useUiStore();
const desktop = useDesktopStore();
const { t } = useI18n();
useDesktopOverlayScrollbars();

let unlistenWindowState: (() => void) | null = null;
let unlistenLyricsState: (() => void) | null = null;
let unlistenTrayHint: (() => void) | null = null;
let lyricsSyncTimer: ReturnType<typeof setInterval> | null = null;
let lyricsCmdChannel: BroadcastChannel | null = null;
let lyricsSyncChannel: BroadcastChannel | null = null;
let lastLyricsBroadcastKey = '';
let autoCollapsedByNarrowInspector = false;
const audioFileDragOver = ref(false);
let audioDragDepth = 0;

function isExternalAudioDrag(e: DragEvent): boolean {
  if (desktop.draggingSongs.length > 0) return false;
  const types = Array.from(e.dataTransfer?.types || []);
  return types.includes('Files');
}

function onShellDragEnter(e: DragEvent) {
  if (!isExternalAudioDrag(e)) return;
  e.preventDefault();
  audioDragDepth += 1;
  audioFileDragOver.value = true;
}

function onShellDragOver(e: DragEvent) {
  if (!isExternalAudioDrag(e)) return;
  e.preventDefault();
  if (e.dataTransfer) e.dataTransfer.dropEffect = 'copy';
  audioFileDragOver.value = true;
}

function onShellDragLeave(e: DragEvent) {
  if (!isExternalAudioDrag(e)) return;
  audioDragDepth = Math.max(0, audioDragDepth - 1);
  if (audioDragDepth === 0) {
    audioFileDragOver.value = false;
  }
}

async function onShellDrop(e: DragEvent) {
  if (!isExternalAudioDrag(e)) return;
  e.preventDefault();
  audioDragDepth = 0;
  audioFileDragOver.value = false;
  const files = Array.from(e.dataTransfer?.files || []);
  if (!files.length) return;
  const { songs } = await importDroppedAudioFiles(files);
  if (!songs.length) {
    ui.showToast(t('desktop.local.noValidAudio'));
    return;
  }
  void player.playQueue(songs, 0);
  ui.showToast(t('desktop.local.importedAndPlayed', { count: songs.length }));
}

function enforceNarrowInspectorBudget() {
  if (typeof window === 'undefined') return;
  const isNarrow = window.innerWidth < 1140;
  if (isNarrow && desktop.inspectorOpen && !desktop.sidebarCollapsed) {
    desktop.sidebarCollapsed = true;
    autoCollapsedByNarrowInspector = true;
  } else if ((!isNarrow || !desktop.inspectorOpen) && autoCollapsedByNarrowInspector) {
    desktop.sidebarCollapsed = false;
    autoCollapsedByNarrowInspector = false;
  }
}

watch(
  () => desktop.inspectorOpen,
  () => {
    enforceNarrowInspectorBudget();
  },
);

const FILTERABLE_ROUTES = new Set([
  'playlist',
  'album',
  'rank-detail',
  'new-songs',
  'recent',
  'artist',
  'library',
  'desktop-local',
  'desktop-similar',
  'desktop-downloads',
]);

useDesktopShortcuts({
  isEnabled: () => settings.desktopGlobalShortcuts,
  getCustomShortcuts: () => settings.desktopCustomShortcuts,
  onTogglePlay: () => void player.togglePlay(),
  onNext: () => void player.next(),
  onPrevious: () => void player.previous(),
  onSeekForward: () => {
    const nextMs = Math.min(player.durationMs || player.currentTimeMs + 5000, player.getInterpolatedTimeMs() + 5000);
    void player.seek(nextMs);
  },
  onSeekBackward: () => {
    const prevMs = Math.max(0, player.getInterpolatedTimeMs() - 5000);
    void player.seek(prevMs);
  },
  onVolumeUp: () => desktop.adjustVolume(0.05),
  onVolumeDown: () => desktop.adjustVolume(-0.05),
  onToggleMute: () => desktop.toggleMute(),
  onFocusSearch: () => desktop.toggleCommandPalette(),
  onFocusPageFilter: () => {
    const name = String(route.name || '');
    if (FILTERABLE_ROUTES.has(name)) {
      desktop.requestFocusPageFilter();
    } else {
      desktop.openCommandPalette();
    }
  },
  onLocateCurrent: () => desktop.requestLocateCurrentSong(),
  onToggleDesktopLyrics: () => void desktop.toggleDesktopLyrics(),
  onZoomIn: () => {
    settings.stepDesktopUiScale(5);
    ui.showToast(`${t('desktop.settings.uiScale')}: ${settings.desktopUiScale}%`, 1200);
  },
  onZoomOut: () => {
    settings.stepDesktopUiScale(-5);
    ui.showToast(`${t('desktop.settings.uiScale')}: ${settings.desktopUiScale}%`, 1200);
  },
  onZoomReset: () => {
    settings.resetDesktopUiScale();
    ui.showToast(`${t('desktop.settings.uiScale')}: 100%`, 1200);
  },
  onToggleFullscreen: () => void desktop.runWindowAction('toggleFullscreen'),
  onEscape: () => {
    if (desktop.commandPaletteOpen) {
      desktop.closeCommandPalette();
      return;
    }
    if (desktop.contextMenu.open) {
      desktop.closeContextMenu();
      return;
    }
    if (desktop.activeDockPopover !== 'none') {
      desktop.closeDockPopover();
      return;
    }
    if (desktop.importModalOpen) {
      desktop.closeImportModal();
      return;
    }
    if (desktop.mvModalSong) {
      desktop.closeMvModal();
      return;
    }
    if (plugins.pendingReview) {
      plugins.cancelInstallReview();
      return;
    }
    if (ui.closeTopOverlay()) return;
    if (desktop.immersiveOpen) {
      desktop.closeImmersive();
      return;
    }
    if (desktop.inspectorOpen) {
      desktop.closeInspector();
    }
  },
  onHistoryBack: () => router.back(),
  onHistoryForward: () => router.forward(),
});

function buildDesktopLyricsPayload(): DesktopLyricsSyncPayload {
  const song = player.currentSong;
  const lines = player.lyrics.lines;
  const trackKey = song ? (song.hash ? song.hash.toLowerCase() : song.id) : '';
  const offsetMs = trackKey ? settings.getLyricOffset(trackKey) : 0;
  const posMs = player.getInterpolatedTimeMs() + offsetMs;
  const accentColor =
    settings.accentMode === 'classic-red'
      ? '#fa2d48'
      : settings.accentMode === 'apple-red'
        ? '#6b96ff'
        : player.palette?.accentDark || '#ff4d6d';

  if (!lines.length) {
    return {
      title: song?.title || '',
      artist: song?.artist || '',
      currentLine: '',
      nextLine: '',
      translation: '',
      lineProgress: 0,
      isPlaying: player.isPlaying,
      locked: desktop.desktopLyricsState.locked,
      dualLine: settings.desktopLyricsDualLine,
      fontSize: settings.desktopLyricsFontSize,
      colorPreset: settings.desktopLyricsColor,
      accentColor,
    };
  }

  let lo = 0;
  let hi = lines.length - 1;
  let ans = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].startMs <= posMs + 60) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }

  const active = ans >= 0 ? lines[ans] : lines[0];
  const next = ans >= 0 ? lines[ans + 1] : lines[1];
  const lineSpanMs = active.endMs > active.startMs ? active.endMs - active.startMs : 0;
  const dur = Math.max(
    400,
    lineSpanMs || (next ? Math.max(400, next.startMs - active.startMs) : 3500),
  );
  const lineProgress = ans >= 0 ? Math.max(0, Math.min(1, (posMs - active.startMs) / dur)) : 0;

  return {
    title: song?.title || '',
    artist: song?.artist || '',
    currentLine: active.text.trim(),
    nextLine: next?.text.trim() || '',
    translation: settings.showTranslation ? active.translation?.trim() || '' : '',
    lineProgress,
    isPlaying: player.isPlaying,
    locked: desktop.desktopLyricsState.locked,
    dualLine: settings.desktopLyricsDualLine,
    fontSize: settings.desktopLyricsFontSize,
    colorPreset: settings.desktopLyricsColor,
    accentColor,
  };
}

function pushDesktopLyricsSnapshot(force = false) {
  if (!desktop.desktopLyricsState.visible) return;
  const payload = buildDesktopLyricsPayload();
  const quantizedProgress = Math.round(payload.lineProgress * 40);
  const key = `${payload.currentLine}|${payload.nextLine}|${payload.translation}|${payload.title}|${payload.isPlaying ? 1 : 0}|${payload.dualLine ? 1 : 0}|${payload.fontSize}|${payload.colorPreset}|${payload.locked ? 1 : 0}|${quantizedProgress}`;
  if (!force && key === lastLyricsBroadcastKey) return;
  lastLyricsBroadcastKey = key;
  void tauriSystemBridge.syncDesktopLyrics(payload);
  try {
    lyricsSyncChannel?.postMessage(payload);
  } catch {
    // ignore broadcast channel error
  }
}

function startDesktopLyricsBroadcast() {
  stopDesktopLyricsBroadcast();
  lastLyricsBroadcastKey = '';
  pushDesktopLyricsSnapshot(true);
  lyricsSyncTimer = setInterval(() => {
    pushDesktopLyricsSnapshot(false);
  }, 85);
}

function stopDesktopLyricsBroadcast() {
  if (lyricsSyncTimer !== null) {
    clearInterval(lyricsSyncTimer);
    lyricsSyncTimer = null;
  }
}

function switchCloseToDirectQuit() {
  settings.setDesktopCloseToTray(false);
  desktop.trayHintVisible = false;
  ui.showToast(t('common.done'));
}

watch(
  () => desktop.desktopLyricsState.visible,
  (visible) => {
    if (visible) {
      startDesktopLyricsBroadcast();
    } else {
      stopDesktopLyricsBroadcast();
    }
  },
  { immediate: true },
);

watch(
  () =>
    [
      player.currentSong?.hash,
      player.isPlaying,
      player.lyrics.lines.length,
      settings.showTranslation,
      settings.desktopLyricsDualLine,
      settings.desktopLyricsFontSize,
      settings.desktopLyricsColor,
      desktop.desktopLyricsState.locked,
    ] as const,
  () => {
    if (desktop.desktopLyricsState.visible) {
      pushDesktopLyricsSnapshot(true);
    }
  },
);

// Sync dynamic album palette to CSS variables for subtle ambient glass refraction
watch(
  () => player.palette,
  (pal) => {
    if (typeof document === 'undefined' || !pal) return;
    const root = document.documentElement.style;
    const [c1, c2, c3, c4] = pal.fluidColors;
    root.setProperty('--fluid-1', c1);
    root.setProperty('--fluid-2', c2);
    root.setProperty('--fluid-3', c3);
    root.setProperty('--fluid-4', c4);
  },
  { immediate: true, deep: true },
);

onMounted(async () => {
  if (typeof document !== 'undefined') {
    document.body.classList.add('is-desktop-mode');
  }
  if (typeof window !== 'undefined') {
    window.addEventListener('resize', enforceNarrowInspectorBudget);
    enforceNarrowInspectorBudget();
  }
  settings.applyDesktopVisualPrefs();
  await prewarmTauriBindings();
  // Sync saved desktop volume into Rust engine immediately on startup
  void echoPlayer.setVolume?.(desktop.muted ? 0 : desktop.volume);
  await desktop.syncWindowState();
  await desktop.refreshOutputDevices();

  if (typeof BroadcastChannel !== 'undefined') {
    lyricsCmdChannel = new BroadcastChannel('melune-desktop-lyrics-cmd');
    lyricsSyncChannel = new BroadcastChannel('melune-desktop-lyrics-sync');
    lyricsCmdChannel.onmessage = (ev) => {
      const action = ev.data?.action;
      if (action === 'togglePlay') void player.togglePlay();
      else if (action === 'next') void player.next();
      else if (action === 'previous') void player.previous();
    };
  }

  if (isDesktopRuntime()) {
    const lyricsSt = await tauriSystemBridge.getDesktopLyricsState().catch(() => null);
    if (lyricsSt) {
      desktop.desktopLyricsState = lyricsSt;
    }
    unlistenWindowState = await tauriSystemBridge
      .onWindowStateChange((next) => {
        desktop.windowState = next;
        desktop.miniPlayerMode = Boolean(next.miniMode);
      })
      .catch(() => null);
    unlistenLyricsState = await tauriSystemBridge
      .onDesktopLyricsStateChange((next) => {
        desktop.desktopLyricsState = next;
      })
      .catch(() => null);
    unlistenTrayHint = await tauriSystemBridge
      .onMinimizedToTrayHint(() => {
        desktop.trayHintVisible = true;
      })
      .catch(() => null);
  }
});

onUnmounted(() => {
  if (typeof window !== 'undefined') {
    window.removeEventListener('resize', enforceNarrowInspectorBudget);
  }
  stopDesktopLyricsBroadcast();
  if (typeof document !== 'undefined') {
    document.body.classList.remove('is-desktop-mode');
    (document.documentElement.style as unknown as Record<string, string>).zoom = '';
  }
  if (unlistenWindowState) {
    unlistenWindowState();
    unlistenWindowState = null;
  }
  if (unlistenLyricsState) {
    unlistenLyricsState();
    unlistenLyricsState = null;
  }
  if (unlistenTrayHint) {
    unlistenTrayHint();
    unlistenTrayHint = null;
  }
  lyricsCmdChannel?.close();
  lyricsSyncChannel?.close();
});
</script>

<template>
  <!-- Apple Music Compact Always-on-Top MiniPlayer Mode -->
  <DesktopMiniPlayer v-if="desktop.miniPlayerMode" />

  <!-- Full Apple Music macOS Edge-to-Edge Native Desktop Workspace -->
  <div
    v-else
    class="is-desktop-shell w-full h-full flex flex-col overflow-hidden relative bg-[#000000] text-[var(--text-primary)]"
    data-desktop-shell
    @dragenter="onShellDragEnter"
    @dragover="onShellDragOver"
    @dragleave="onShellDragLeave"
    @drop="onShellDrop"
  >
    <!-- macOS Depth-Recede Main Workspace Container (Spotify × Apple Music Inset Rounded Canvas) -->
    <div
      class="dt-workspace-depth w-full h-full flex flex-col overflow-hidden relative bg-[var(--dt-frame-bg)]"
      :class="{
        'is-stage-open': desktop.immersiveOpen && settings.desktopImmersiveMotion,
        'dt-window-rim': !desktop.windowState.maximized && !desktop.windowState.fullscreen,
      }"
      data-desktop-workspace-depth
    >
      <!-- Subtle Album Ambient Tint -->
      <div class="dt-ambient-layer" :class="{ 'is-disabled': !settings.desktopAmbientTint }" />

      <!-- Top Frameless Unified Titlebar -->
      <DesktopTitlebar />

      <!-- Inset Rounded 3-Column Workspace (Embedded Sidebar | 14px Rounded Main Canvas | 14px Rounded Inspector) -->
      <div class="flex-1 min-h-0 flex gap-2 pr-2 pb-2 relative z-10 overflow-hidden" data-desktop-inset-workspace>
        <!-- Left Embedded Translucent Sidebar -->
        <DesktopSidebar />

        <!-- Center 14px Rounded Editorial Canvas -->
        <main
          class="dt-content-stage dt-canvas-panel flex-1 min-w-0 h-full relative overflow-hidden flex flex-col"
          data-desktop-rounded-canvas
        >
          <div class="flex-1 min-h-0 relative overflow-hidden">
            <router-view v-slot="{ Component, route: currentRoute }">
              <Transition name="dt-page" mode="out-in">
                <KeepAlive include="DesktopHomeView,DesktopLibraryView,DesktopSearchView">
                  <component
                    :is="resolveDesktopRouteComponent(currentRoute, Component)"
                    :key="currentRoute.meta?.depth ? currentRoute.fullPath : String(currentRoute.name)"
                    class="w-full h-full"
                  />
                </KeepAlive>
              </Transition>
            </router-view>
          </div>
        </main>

        <!-- Right 14px Rounded 4-Tab Inspector (Spotify Now Playing + Lyrics | Queue | Comments | Similar) -->
        <DesktopRightInspector />
      </div>

      <!-- Full-Width Edge-to-Edge Frosted Bottom Player Bar (Never Squeezed!) -->
      <DesktopPlayerDock />
    </div>

    <!-- First-Time Minimized-to-Tray Gentle Liquid Glass Hint Card -->
    <Transition name="dt-popover">
      <div
        v-if="desktop.trayHintVisible"
        class="dt-popover fixed top-[60px] right-4 z-[120] w-[332px] rounded-[18px] p-3.5 space-y-2.5 select-none"
        data-desktop-tray-hint
      >
        <div class="flex items-start justify-between gap-2">
          <div>
            <div class="text-[13px] font-bold text-[var(--text-primary)]">
              {{ t('desktop.trayHint.title') }}
            </div>
            <p class="text-[11.5px] text-[var(--text-secondary)] mt-1 mb-0 leading-relaxed">
              {{ t('desktop.trayHint.desc') }}
            </p>
          </div>
          <button
            type="button"
            class="w-6 h-6 rounded-full border-0 bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center cursor-pointer shrink-0"
            @click="desktop.trayHintVisible = false"
          >
            <Icon :icon="iconX" class="w-3.5 h-3.5" />
          </button>
        </div>
        <div class="flex items-center justify-end gap-2">
          <button
            type="button"
            class="h-7 px-3 rounded-full border border-[var(--hairline)] bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] text-[11.5px] font-semibold text-[var(--text-primary)] cursor-pointer"
            @click="switchCloseToDirectQuit"
          >
            {{ t('desktop.trayHint.switchDirect') }}
          </button>
          <button
            type="button"
            class="h-7 px-3 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[11.5px] font-semibold cursor-pointer"
            @click="desktop.trayHintVisible = false"
          >
            {{ t('desktop.trayHint.gotIt') }}
          </button>
        </div>
      </div>
    </Transition>

    <!-- Global External Audio File Drag-and-Drop Veil -->
    <Transition name="dt-popover">
      <div
        v-if="audioFileDragOver"
        class="fixed inset-0 z-[150] bg-black/42 backdrop-blur-md flex items-center justify-center p-8 pointer-events-none select-none"
        data-desktop-audio-dropzone
      >
        <div
          class="dt-popover max-w-[460px] w-full rounded-[28px] p-8 border-2 border-dashed border-[var(--accent)] flex flex-col items-center text-center gap-3 shadow-2xl"
        >
          <div class="w-16 h-16 rounded-2xl bg-[var(--accent)] text-[var(--accent-fg)] flex items-center justify-center shadow-lg">
            <Icon :icon="iconUpload" class="w-8 h-8" />
          </div>
          <div class="text-[18px] font-bold text-[var(--text-primary)]">
            {{ t('desktop.local.dropTitle') }}
          </div>
          <p class="text-[12.5px] text-[var(--text-secondary)] m-0 leading-relaxed">
            {{ t('desktop.local.dropDesc') }}
          </p>
        </div>
      </div>
    </Transition>

    <!-- Full-Window / Full-Screen Immersive Stage -->
    <DesktopImmersiveStage />

    <!-- Global Desktop Glass Right-Click Menu, Command Palette & Modals -->
    <DesktopCommandPalette />
    <DesktopContextMenu />
    <DesktopMvModal />
    <DesktopImportPlaylistModal />
  </div>
</template>
