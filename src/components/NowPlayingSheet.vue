<script setup lang="ts">
import { computed, defineAsyncComponent, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Capacitor } from '@capacitor/core';
import { Icon } from '@iconify/vue';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconDots from '@iconify/icons-tabler/dots';
import iconMessageQuote from '@iconify/icons-tabler/blockquote';
import iconMessageCircle from '@iconify/icons-tabler/message-circle';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconPlaylist from '@iconify/icons-tabler/playlist';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import iconRepeat from '@iconify/icons-tabler/repeat';
import iconRepeatOnce from '@iconify/icons-tabler/repeat-once';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconX from '@iconify/icons-tabler/x';
import iconMusic from '@iconify/icons-tabler/music';
import iconLanguage from '@iconify/icons-tabler/language';
import iconMoon from '@iconify/icons-tabler/moon';
import iconPhoto from '@iconify/icons-tabler/photo';
import iconPlayerTrackNext from '@iconify/icons-tabler/player-track-next';
import iconTrash from '@iconify/icons-tabler/trash';
import iconAdjustments from '@iconify/icons-tabler/adjustments';
import iconAdjustmentsHorizontal from '@iconify/icons-tabler/adjustments-horizontal';
import iconMicrophone2 from '@iconify/icons-tabler/microphone-2';
import iconWand from '@iconify/icons-tabler/wand';
import iconDeviceMobileRotated from '@iconify/icons-tabler/device-mobile-rotated';
import iconLayoutGrid from '@iconify/icons-tabler/layout-grid';
import iconGripVertical from '@iconify/icons-tabler/grip-vertical';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconDevices from '@iconify/icons-tabler/devices';
import iconCast from '@iconify/icons-tabler/cast';
import iconDownload from '@iconify/icons-tabler/download';
import { nativeHttpRequest } from '@/native/echoHttp';
import type { SongClimaxRange } from '@/types/music';
import { formatCompactCount, kugouApi } from '@/services/kugou/kugouEngine';
import { openArtistProfileFromSong } from '@/services/playback/artistNavigation';
import {
  computeCoverCarouselLayout,
  computeInscribedSquareRect,
  computeQueueWindow,
  computeSharedArtworkTransform,
  getRingSlotAssignment,
  rotateRingCenter,
  stepCriticallyDampedSpring,
  type BoxRect,
  type RingSlotId,
} from '@/utils/heroMorph';
import {
  computeOrientationStageClass,
  doesViewportMatchOrientation,
  GPU_SETTLE_DELAY_MS,
  normalizeFluidCurtainColors,
  ROTATION_WAIT_CEILING_MS,
  type OrientationTransitionPhase,
} from '@/utils/orientationTransition';
import { shouldKeepNowPlayingScreenOn } from '@/utils/keepScreenOnPolicy';
import { preloadAndDecodeImage, useDecodedCover } from '@/composables/useDecodedCover';
import { useResponsiveViewport } from '@/composables/useResponsiveViewport';
import { usePlayerStore } from '@/stores/player';
import { usePluginsStore } from '@/stores/plugins';
import { useSettingsStore } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { useNetworkStore } from '@/stores/network';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { useI18n } from '@/i18n';
import { echoPlayer } from '@/native/echoPlayer';
import { dlnaCast } from '@/native/dlnaCast';
import { echoSystem } from '@/native/echoSystem';
import FluidCoverBackground from './FluidCoverBackground.vue';
import KrcLyricsView from './KrcLyricsView.vue';
import LyricAppearancePopover from './LyricAppearancePopover.vue';
import { computeSpecularGlintParams, useGravityParallax } from '@/composables/useGravityParallax';
import { useGlassSpotlight } from '@/composables/useGlassSpotlight';
const LandscapeStudioStage = defineAsyncComponent(() => import('./LandscapeStudioStage.vue'));

const router = useRouter();
const player = usePlayerStore();
const plugins = usePluginsStore();
const settings = useSettingsStore();
const ui = useUiStore();
const network = useNetworkStore();
const connect = useConnectStore();
const dlnaSupported = ref(false);
// Tablet & unfolded foldable horizontal dual-column NowPlaying (declared before immediate orientation watchers!)
const { isTabletLandscapeSplit } = useResponsiveViewport();
const tabletRightTab = ref<'lyrics' | 'queue'>('lyrics');

// Lightweight cached comment count badge for the symmetric 4-icon footer Comments button
const commentCountCache = new Map<string, number>();
const currentCommentCount = ref(0);
let commentCountFetchSeq = 0;

const commentBadgeText = computed(() => {
  const n = currentCommentCount.value;
  if (!n || n <= 0) return '';
  if (n >= 10000) return `${(n / 10000).toFixed(n >= 100000 ? 0 : 1)}w`;
  if (n >= 1000) return `${(n / 1000).toFixed(1)}k`;
  return String(n);
});

watch(
  () => [ui.nowPlayingOpen, player.currentSong?.hash || player.currentSong?.id || '', player.currentSong?.mixSongId || 0] as const,
  async ([open, key, mixId]) => {
    if (!open || !key) return;
    if (commentCountCache.has(key)) {
      currentCommentCount.value = commentCountCache.get(key) || 0;
      return;
    }
    currentCommentCount.value = 0;
    if (!mixId || mixId <= 0) return;
    const seq = ++commentCountFetchSeq;
    try {
      const res = await kugouApi.getSongComments(mixId, 1, 1);
      if (seq !== commentCountFetchSeq) return;
      const total = Math.max(0, Number(res?.total || 0));
      commentCountCache.set(key, total);
      currentCommentCount.value = total;
    } catch {
      // non-fatal
    }
  },
  { immediate: true },
);

watch(
  () => [ui.nowPlayingOpen, ui.nowPlayingMode],
  ([open, mode]) => {
    if (!open || mode !== 'lyrics') {
      ui.lyricAppearanceOpen = false;
    }
  },
);

// Smart Physical Auto-Landscape (works even when Android system auto-rotate is locked;
// cleanly controlled by the user's autoLandscapeNowPlaying toggle in Settings!)
let autoLandMedia: MediaQueryList | null = null;
let unsubNativePhysicalOrient: (() => void) | null = null;
let nativeOrientSensorRunning = false;

function handleAutoLandscapeOrientation() {
  if (!settings.autoLandscapeNowPlaying || !ui.nowPlayingOpen || !plugins.hasLandscapeCapability) return;
  if (isTabletLandscapeSplit.value || hasBlockingOverlaySheet.value) return;
  const isPhysLandscape =
    typeof window !== 'undefined' &&
    (window.innerWidth > window.innerHeight * 1.15 ||
      (window.screen?.orientation?.type || '').startsWith('landscape'));
  if (isPhysLandscape && !ui.nowPlayingLandscape) {
    ui.setNowPlayingLandscape(true);
  } else if (!isPhysLandscape && ui.nowPlayingLandscape) {
    ui.setNowPlayingLandscape(false);
  }
}

async function syncNativeOrientationSensor() {
  const shouldSense =
    Capacitor.isNativePlatform() &&
    Capacitor.getPlatform() === 'android' &&
    ui.nowPlayingOpen &&
    settings.autoLandscapeNowPlaying &&
    !isTabletLandscapeSplit.value &&
    plugins.hasLandscapeCapability;

  if (shouldSense && !nativeOrientSensorRunning) {
    nativeOrientSensorRunning = true;
    await echoSystem.startMotionSensors({ orientation: true, gravity: ui.nowPlayingLandscape }).catch(() => {});
  } else if (!shouldSense && nativeOrientSensorRunning) {
    nativeOrientSensorRunning = false;
    if (!ui.nowPlayingOpen) {
      await echoSystem.stopMotionSensors().catch(() => {});
    } else {
      await echoSystem.startMotionSensors({ orientation: false, gravity: npGravityActive.value || ui.nowPlayingLandscape }).catch(() => {});
    }
  }
}

watch(
  () => [
    ui.nowPlayingOpen,
    settings.autoLandscapeNowPlaying,
    isTabletLandscapeSplit.value,
    ui.nowPlayingLandscape,
  ],
  () => {
    void syncNativeOrientationSensor();
  },
  { immediate: true },
);

onMounted(() => {
  ensureUnityMobileVolume();
  if (typeof window !== 'undefined' && typeof window.matchMedia === 'function') {
    autoLandMedia = window.matchMedia('(orientation: landscape)');
    autoLandMedia.addEventListener?.('change', handleAutoLandscapeOrientation);
  }
  void echoSystem
    .onPhysicalOrientationChange((ev) => {
      if (!ui.nowPlayingOpen || !settings.autoLandscapeNowPlaying) return;
      if (isTabletLandscapeSplit.value || hasBlockingOverlaySheet.value || !plugins.hasLandscapeCapability) return;
      if (ev.isLandscape && !ui.nowPlayingLandscape) {
        ui.setNowPlayingLandscape(true);
      } else if (!ev.isLandscape && ui.nowPlayingLandscape) {
        ui.setNowPlayingLandscape(false);
      }
    })
    .then((unsub) => {
      unsubNativePhysicalOrient = unsub;
    })
    .catch(() => {});
  void dlnaCast
    .isSupported()
    .then((ok) => {
      dlnaSupported.value = ok;
    })
    .catch(() => {});
});
onUnmounted(() => {
  autoLandMedia?.removeEventListener?.('change', handleAutoLandscapeOrientation);
  autoLandMedia = null;
  unsubNativePhysicalOrient?.();
  unsubNativePhysicalOrient = null;
  if (nativeOrientSensorRunning) {
    nativeOrientSensorRunning = false;
    void echoSystem.stopMotionSensors().catch(() => {});
  }
});
const { t } = useI18n();

const weakNetworkPill = computed<{ text: string; canRetry: boolean } | null>(() => {
  if (!network.isOnline && (player.isResolving || player.isBuffering || player.playbackStalledReason === 'offline')) {
    return { text: '网络已断开 · 点击重试', canRetry: true };
  }
  if (player.playbackStalledReason === 'timeout') {
    return { text: '加载超时 · 点击重试', canRetry: true };
  }
  if (player.playbackStalledReason === 'error') {
    return { text: '连接中断 · 点击重试', canRetry: true };
  }
  if (player.isResolvingSlow || player.isBufferingSlow) {
    return { text: '网络较慢，正在缓冲…', canRetry: false };
  }
  return null;
});

// Double-buffered pre-decoded cover URL: zero empty gray flash on track switch!
const { displayedCoverUrl } = useDecodedCover(() => player.currentSong?.coverUrl || '');

function onTabletCoverTap() {
  const now = Date.now();
  if (now - lastCoverTapAt < 290 && player.currentSong) {
    lastCoverTapAt = 0;
    void player.toggleFavorite(player.currentSong);
    heartBurst.value = true;
    if (heartBurstTimer) clearTimeout(heartBurstTimer);
    heartBurstTimer = setTimeout(() => {
      heartBurst.value = false;
    }, 650);
  } else {
    lastCoverTapAt = now;
  }
}

// Native fluid curtain + bidirectional render-ready orientation handshake:
// Native DecorView curtain (110ms fade-in + VSync) -> OS Crossfade rotation -> viewport flip ->
// single-shot mount + 2x rAF + GPU texture settle -> native curtain unveil (220ms). Zero half-screen white flash!
const renderedLandscape = ref(false);
const orientationPhase = ref<OrientationTransitionPhase>('idle');
const orientationStageClass = computed(() => computeOrientationStageClass(orientationPhase.value));
const isLandscape = computed(() => renderedLandscape.value);

let orientationSeq = 0;
let orientationFadeTimer: ReturnType<typeof setTimeout> | null = null;
let orientationWaitTimer: ReturnType<typeof setTimeout> | null = null;
let orientationSettleTimer: ReturnType<typeof setTimeout> | null = null;
let orientationResizeHandler: (() => void) | null = null;
let orientationRaf = 0;

function clearOrientationTransitionTimers() {
  if (orientationFadeTimer) {
    clearTimeout(orientationFadeTimer);
    orientationFadeTimer = null;
  }
  if (orientationWaitTimer) {
    clearTimeout(orientationWaitTimer);
    orientationWaitTimer = null;
  }
  if (orientationSettleTimer) {
    clearTimeout(orientationSettleTimer);
    orientationSettleTimer = null;
  }
  if (orientationResizeHandler && typeof window !== 'undefined') {
    window.removeEventListener('resize', orientationResizeHandler);
    window.removeEventListener('orientationchange', orientationResizeHandler);
    orientationResizeHandler = null;
  }
  if (orientationRaf) {
    cancelAnimationFrame(orientationRaf);
    orientationRaf = 0;
  }
}

function setDocumentDarkBackdrop(active: boolean) {
  if (typeof document === 'undefined') return;
  document.documentElement.classList.toggle('np-dark-backdrop', active);
}

watch(
  () => ui.nowPlayingOpen,
  (open) => {
    setDocumentDarkBackdrop(open);
  },
  { immediate: true },
);

async function runOrientationChoreography(targetLandscape: boolean) {
  const seq = ++orientationSeq;
  clearOrientationTransitionTimers();

  const curtainColors = normalizeFluidCurtainColors(player.palette.fluidColors);

  if (!ui.nowPlayingOpen) {
    renderedLandscape.value = false;
    orientationPhase.value = 'idle';
    void echoSystem.setScreenOrientation('portrait', {
      fluidColors: curtainColors,
      useCurtain: true,
      autoDismissMs: 320,
    });
    return;
  }

  if (renderedLandscape.value === targetLandscape && orientationPhase.value === 'idle') {
    return;
  }

  // Native Android path: synchronous DecorView FluidTransitionCurtainView covers WebView across the entire rotation
  if (Capacitor.isNativePlatform()) {
    const res = await echoSystem.setScreenOrientation(targetLandscape ? 'landscape' : 'portrait', {
      fluidColors: curtainColors,
      useCurtain: true,
      autoDismissMs: 1100,
    });
    if (seq !== orientationSeq) return;

    const transitionId = res.transitionId;
    const commitNativeRotatedStage = () => {
      if (seq !== orientationSeq) return;
      clearOrientationTransitionTimers();
      // Mount target stage ONCE behind the 100%-opaque native fluid curtain
      renderedLandscape.value = targetLandscape;
      orientationPhase.value = 'idle';
      void nextTick(() => {
        if (seq !== orientationSeq) return;
        orientationRaf = requestAnimationFrame(() => {
          if (seq !== orientationSeq) return;
          orientationRaf = requestAnimationFrame(() => {
            if (seq !== orientationSeq) return;
            orientationRaf = 0;
            // Allow Chromium Viz/GPU thread to swap the new full-width texture before native curtain fades out
            orientationSettleTimer = setTimeout(() => {
              orientationSettleTimer = null;
              if (seq !== orientationSeq) return;
              void echoSystem.completeOrientationTransition(transitionId);
            }, GPU_SETTLE_DELAY_MS);
          });
        });
      });
    };

    if (
      typeof window === 'undefined' ||
      !res.rotated ||
      doesViewportMatchOrientation(window.innerWidth, window.innerHeight, targetLandscape)
    ) {
      commitNativeRotatedStage();
      return;
    }

    const checkNativeSettled = () => {
      if (seq !== orientationSeq) return;
      if (doesViewportMatchOrientation(window.innerWidth, window.innerHeight, targetLandscape)) {
        commitNativeRotatedStage();
      }
    };

    orientationResizeHandler = checkNativeSettled;
    window.addEventListener('resize', checkNativeSettled);
    window.addEventListener('orientationchange', checkNativeSettled);
    orientationWaitTimer = setTimeout(() => {
      if (seq === orientationSeq) commitNativeRotatedStage();
    }, ROTATION_WAIT_CEILING_MS);
    return;
  }

  // Non-native / Web fallback: pure-GPU stage dissolve & spring reveal
  orientationPhase.value = 'fading-out';

  const commitWebRotatedStage = () => {
    if (seq !== orientationSeq) return;
    clearOrientationTransitionTimers();
    renderedLandscape.value = targetLandscape;
    orientationPhase.value = 'revealing';
    orientationRaf = requestAnimationFrame(() => {
      if (seq !== orientationSeq) return;
      orientationRaf = requestAnimationFrame(() => {
        if (seq !== orientationSeq) return;
        orientationPhase.value = 'idle';
      });
    });
  };

  orientationFadeTimer = setTimeout(() => {
    if (seq !== orientationSeq) return;
    orientationFadeTimer = null;
    orientationPhase.value = 'rotating';

    if (typeof window === 'undefined') {
      commitWebRotatedStage();
      return;
    }

    const checkWebSettled = () => {
      if (seq !== orientationSeq) return;
      if (doesViewportMatchOrientation(window.innerWidth, window.innerHeight, targetLandscape)) {
        clearOrientationTransitionTimers();
        orientationRaf = requestAnimationFrame(() => {
          if (seq === orientationSeq) commitWebRotatedStage();
        });
      }
    };

    orientationResizeHandler = checkWebSettled;
    window.addEventListener('resize', checkWebSettled);
    window.addEventListener('orientationchange', checkWebSettled);

    orientationWaitTimer = setTimeout(() => {
      if (seq === orientationSeq) commitWebRotatedStage();
    }, 260);
  }, 110);
}

watch(
  () => ui.nowPlayingLandscape,
  (target) => {
    runOrientationChoreography(target);
  },
);

function enterLandscapeMode() {
  if (!plugins.hasLandscapeCapability) {
    ui.showToast('请先在「我的 → 插件中心」启用「封面视界」体验横屏舞台');
    return;
  }
  ui.setNowPlayingLandscape(true);
}

watch(
  () => plugins.hasLandscapeCapability,
  (enabled) => {
    if (!enabled && ui.nowPlayingLandscape) {
      ui.setNowPlayingLandscape(false);
    }
  },
);

function handleViewportResize() {
  if (!renderedLandscape.value && ui.nowPlayingOpen) {
    measureArtworkSlots();
  }
}

watch([renderedLandscape, isTabletLandscapeSplit], ([nextLand, nextSplit]) => {
  if (!nextLand && !nextSplit && ui.nowPlayingOpen) {
    artworkReadyForTransition.value = false;
    void nextTick(() => {
      measureArtworkSlots();
      attachSlotObserver();
      readyRaf1 = requestAnimationFrame(() => {
        measureArtworkSlots();
        readyRaf2 = requestAnimationFrame(() => {
          artworkReadyForTransition.value = true;
        });
      });
    });
  } else {
    detachSlotObserver();
  }
});

onMounted(() => {
  if (typeof window !== 'undefined') {
    window.addEventListener('resize', handleViewportResize);
    window.addEventListener('orientationchange', handleViewportResize);
  }
});

// Track active landscape sub-mode / opacity so opaque plugin stages pause hidden FluidCoverBackground (saves GPU!)
const activeLandscapeMode = ref<'studio' | 'mosaic' | 'coverflow' | 'clock'>('studio');
const activeLandscapeOpaque = ref(false);
const npControlsSpotlightRef = ref<HTMLElement | null>(null);
const stageHostRef = ref<HTMLElement | null>(null);

const npGravityActive = computed(
  () =>
    ui.nowPlayingOpen &&
    !isLandscape.value &&
    ui.nowPlayingMode === 'cover' &&
    !ringGestureLocked.value &&
    settings.gravity3dParallax &&
    !settings.desktopLowGpuMode,
);

const { tiltX: npTiltX, tiltY: npTiltY } = useGravityParallax({
  active: () => npGravityActive.value,
  containerRef: stageHostRef,
  strength: () => settings.gravity3dStrength || 'normal',
});

useGlassSpotlight(npControlsSpotlightRef, {
  pressDeform: false,
  isDisabled: () => Boolean(settings.desktopLowGpuMode),
});

const centerCoverParallaxStyle = computed(() => {
  if (!npGravityActive.value || !player.isPlaying) return undefined;
  const rx = (-npTiltY.value * 5.8).toFixed(2);
  const ry = (npTiltX.value * 6.4).toFixed(2);
  if (Math.abs(npTiltX.value) < 0.02 && Math.abs(npTiltY.value) < 0.02) return undefined;
  return {
    transform: `perspective(820px) rotateX(${rx}deg) rotateY(${ry}deg)`,
  };
});

const centerCoverGlintStyle = computed(() => {
  if (!npGravityActive.value || !player.isPlaying) return { opacity: '0' };
  const mag = Math.hypot(npTiltX.value, npTiltY.value);
  if (mag < 0.04) return { opacity: '0' };
  const g = computeSpecularGlintParams(npTiltX.value, npTiltY.value);
  return {
    opacity: String(Math.min(0.65, g.intensity * 2.1).toFixed(3)),
    background: `linear-gradient(${g.angleDeg.toFixed(1)}deg, rgba(255,255,255,0) ${Math.max(0, g.offsetPct - 24).toFixed(1)}%, rgba(255,255,255,0.28) ${g.offsetPct.toFixed(1)}%, rgba(255,255,255,0) ${Math.min(100, g.offsetPct + 24).toFixed(1)}%)`,
  };
});

// Shared Chorus Climax marker unified from player store (KuGou climax -> native acoustic -> lyric/golden fallback)
const climaxRange = computed(() => player.climaxRange);

// Adjacent queue songs for 3-slot ring cover carousel
const prevQueueSong = computed(() => {
  const len = player.queue.length;
  if (len <= 1 || player.currentIndex < 0) return null;
  return player.queue[(player.currentIndex - 1 + len) % len] || null;
});

const nextQueueSong = computed(() => {
  if (player.upcomingNextSong) return player.upcomingNextSong;
  const len = player.queue.length;
  if (len <= 1 || player.currentIndex < 0) return null;
  return player.queue[(player.currentIndex + 1) % len] || null;
});

// Background pre-decode adjacent covers into shared decodedUrlCache so frame 1 of swipe & post-commit handoff are 100% crisp
function preloadCoverImage(url?: string) {
  if (!url) return;
  void preloadAndDecodeImage(url, 3000);
}

watch(
  () => [prevQueueSong.value?.coverUrl, nextQueueSong.value?.coverUrl],
  ([prevUrl, nextUrl]) => {
    preloadCoverImage(prevUrl);
    preloadCoverImage(nextUrl);
  },
  { immediate: true },
);

// Windowed Up Next Queue (~60 rows max instead of 1,500+ DOM nodes)
const queueBeforeCount = ref(15);
const queueAfterCount = ref(45);

const queueWindow = computed(() =>
  computeQueueWindow(
    player.queue.length,
    player.currentIndex,
    queueBeforeCount.value,
    queueAfterCount.value,
  ),
);

const visibleQueueItems = computed(() => {
  const { start, end } = queueWindow.value;
  return player.queue.slice(start, end).map((item, offset) => ({
    item,
    index: start + offset,
  }));
});

function expandQueuePrev() {
  echoSystem.haptic('selection');
  queueBeforeCount.value += 50;
}

function expandQueueNext() {
  echoSystem.haptic('selection');
  queueAfterCount.value += 50;
}

watch(
  () => [player.currentIndex, player.queue.length],
  () => {
    if (queueBeforeCount.value > 15 || queueAfterCount.value > 45) {
      queueBeforeCount.value = 15;
      queueAfterCount.value = 45;
    }
  },
);

// ---- Direct-DOM Zero-Flicker Drag Reordering for Up Next Queue (Instant ≡ Grip Handle + Touch Long-Press) ----
const queueScrollRef = ref<HTMLElement | null>(null);
const draggingQueueIndex = ref(-1);
const queueCommitting = ref(false);

const queueRowEls = new Map<number, HTMLElement>();
let dragOverQueueIdx = -1;
let dragRowTranslateY = 0;
let queueDragPaintRaf = 0;
let queueCommitRaf1 = 0;
let queueCommitRaf2 = 0;
let queueTouchId: number | null = null;
let queueMouseActive = false;
let queueHoldTimer: ReturnType<typeof setTimeout> | null = null;
let queueDragStartX = 0;
let queueDragStartY = 0;
let queueDragStartScrollTop = 0;
let queueDragCurrentClientY = 0;
let queueRowPitch = 64;
let queueSuppressClickUntil = 0;
let queueAutoScrollRaf = 0;

function setQueueRowEl(rowIndex: number, el: unknown) {
  if (el instanceof HTMLElement) {
    queueRowEls.set(rowIndex, el);
  } else {
    queueRowEls.delete(rowIndex);
  }
}

function clearQueueRowDomTransforms() {
  if (queueDragPaintRaf) {
    cancelAnimationFrame(queueDragPaintRaf);
    queueDragPaintRaf = 0;
  }
  queueRowEls.forEach((el) => {
    el.style.transform = '';
    el.style.transition = '';
    el.style.zIndex = '';
    el.style.position = '';
  });
}

function paintQueueDragFrame() {
  queueDragPaintRaf = 0;
  const from = draggingQueueIndex.value;
  if (from < 0) return;
  const to = dragOverQueueIdx;
  const dy = dragRowTranslateY;

  queueRowEls.forEach((el, rowIndex) => {
    if (rowIndex === from) {
      el.style.position = 'relative';
      el.style.zIndex = '30';
      el.style.transition = 'none';
      el.style.transform = `translate3d(0, ${dy.toFixed(1)}px, 0) scale(1.02)`;
      return;
    }
    let shiftY = 0;
    if (from < to && rowIndex > from && rowIndex <= to) {
      shiftY = -queueRowPitch;
    } else if (from > to && rowIndex >= to && rowIndex < from) {
      shiftY = queueRowPitch;
    }
    el.style.position = '';
    el.style.zIndex = '';
    el.style.transition = 'transform 160ms cubic-bezier(0.22, 1, 0.36, 1)';
    el.style.transform = shiftY !== 0 ? `translate3d(0, ${shiftY}px, 0)` : 'translate3d(0, 0, 0)';
  });
}

function scheduleQueueDragPaint() {
  if (!queueDragPaintRaf) {
    queueDragPaintRaf = requestAnimationFrame(paintQueueDragFrame);
  }
}

function stopQueueAutoScroll() {
  if (queueAutoScrollRaf) {
    cancelAnimationFrame(queueAutoScrollRaf);
    queueAutoScrollRaf = 0;
  }
}

function updateQueueDragTarget(clientY: number) {
  queueDragCurrentClientY = clientY;
  const scrollEl = queueScrollRef.value;
  const scrollDelta = scrollEl ? scrollEl.scrollTop - queueDragStartScrollTop : 0;
  const dy = (clientY - queueDragStartY) + scrollDelta;
  dragRowTranslateY = dy;

  const fromIdx = draggingQueueIndex.value;
  if (fromIdx < 0) return;
  const win = queueWindow.value;
  const minIdx = win.start;
  const maxIdx = Math.max(minIdx, win.end - 1);
  const offsetSlots = Math.round(dy / Math.max(44, queueRowPitch));
  const nextTarget = Math.max(minIdx, Math.min(maxIdx, fromIdx + offsetSlots));
  if (nextTarget !== dragOverQueueIdx) {
    dragOverQueueIdx = nextTarget;
    echoSystem.haptic('selection');
  }
  scheduleQueueDragPaint();
}

function stepQueueAutoScroll() {
  queueAutoScrollRaf = 0;
  if (draggingQueueIndex.value < 0) return;
  const scroller = queueScrollRef.value;
  if (!scroller) return;
  const rect = scroller.getBoundingClientRect();
  const edgeZone = 54;
  let speed = 0;
  if (queueDragCurrentClientY < rect.top + edgeZone) {
    const ratio = (rect.top + edgeZone - queueDragCurrentClientY) / edgeZone;
    speed = -Math.max(2, Math.min(10, ratio * 10));
  } else if (queueDragCurrentClientY > rect.bottom - edgeZone) {
    const ratio = (queueDragCurrentClientY - (rect.bottom - edgeZone)) / edgeZone;
    speed = Math.max(2, Math.min(10, ratio * 10));
  }
  if (speed !== 0) {
    scroller.scrollTop += speed;
    updateQueueDragTarget(queueDragCurrentClientY);
    queueAutoScrollRaf = requestAnimationFrame(stepQueueAutoScroll);
  }
}

function detachQueueWindowListeners() {
  if (typeof window === 'undefined') return;
  window.removeEventListener('touchmove', onQueueWindowTouchMove);
  window.removeEventListener('touchend', onQueueWindowTouchEnd);
  window.removeEventListener('touchcancel', onQueueWindowTouchEnd);
  window.removeEventListener('mousemove', onQueueWindowMouseMove);
  window.removeEventListener('mouseup', onQueueWindowMouseUp);
}

function cancelQueueDrag() {
  if (queueHoldTimer) {
    clearTimeout(queueHoldTimer);
    queueHoldTimer = null;
  }
  stopQueueAutoScroll();
  detachQueueWindowListeners();
  clearQueueRowDomTransforms();
  const scroller = queueScrollRef.value;
  if (scroller) {
    scroller.style.touchAction = '';
  }
  draggingQueueIndex.value = -1;
  dragOverQueueIdx = -1;
  dragRowTranslateY = 0;
  queueTouchId = null;
  queueMouseActive = false;
}

function beginActiveQueueDrag(rowIndex: number) {
  if (queueHoldTimer) {
    clearTimeout(queueHoldTimer);
    queueHoldTimer = null;
  }
  draggingQueueIndex.value = rowIndex;
  dragOverQueueIdx = rowIndex;
  dragRowTranslateY = 0;
  const scroller = queueScrollRef.value;
  if (scroller) {
    // Keep overflowY untouched so Chromium's composited scroll layer never tears down & flashes!
    scroller.style.touchAction = 'none';
  }
  scheduleQueueDragPaint();
  echoSystem.haptic('medium');
}

function commitAndFinishQueueDrag() {
  const fromIdx = draggingQueueIndex.value;
  const toIdx = dragOverQueueIdx;
  if (queueCommitRaf1) cancelAnimationFrame(queueCommitRaf1);
  if (queueCommitRaf2) cancelAnimationFrame(queueCommitRaf2);

  // Suppress CSS transitions across the atomic DOM reorder commit so rows never snap-flash
  queueCommitting.value = true;
  if (fromIdx >= 0) {
    queueSuppressClickUntil = performance.now() + 280;
    if (toIdx >= 0 && toIdx !== fromIdx) {
      player.reorderQueueItem(fromIdx, toIdx);
      echoSystem.haptic('light');
    }
  }
  cancelQueueDrag();
  queueCommitRaf1 = requestAnimationFrame(() => {
    queueCommitRaf1 = 0;
    queueCommitRaf2 = requestAnimationFrame(() => {
      queueCommitRaf2 = 0;
      queueCommitting.value = false;
    });
  });
}

function findTrackedTouch(touches: TouchList): Touch | null {
  if (queueTouchId === null) return touches[0] ?? null;
  for (let i = 0; i < touches.length; i += 1) {
    if (touches[i].identifier === queueTouchId) return touches[i];
  }
  return null;
}

function onQueueWindowTouchMove(e: TouchEvent) {
  const touch = findTrackedTouch(e.touches);
  if (!touch) return;
  const dx = touch.clientX - queueDragStartX;
  const dy = touch.clientY - queueDragStartY;
  if (draggingQueueIndex.value < 0) {
    if (Math.hypot(dx, dy) > 10) {
      cancelQueueDrag();
    }
    return;
  }
  if (e.cancelable) e.preventDefault();
  updateQueueDragTarget(touch.clientY);
  if (!queueAutoScrollRaf) {
    queueAutoScrollRaf = requestAnimationFrame(stepQueueAutoScroll);
  }
}

function onQueueWindowTouchEnd(e: TouchEvent) {
  if (queueTouchId !== null && findTrackedTouch(e.touches)) return;
  commitAndFinishQueueDrag();
}

function onQueueWindowMouseMove(e: MouseEvent) {
  if (!queueMouseActive) return;
  const dx = e.clientX - queueDragStartX;
  const dy = e.clientY - queueDragStartY;
  if (draggingQueueIndex.value < 0) {
    if (Math.hypot(dx, dy) > 8) {
      cancelQueueDrag();
    }
    return;
  }
  e.preventDefault();
  updateQueueDragTarget(e.clientY);
  if (!queueAutoScrollRaf) {
    queueAutoScrollRaf = requestAnimationFrame(stepQueueAutoScroll);
  }
}

function onQueueWindowMouseUp() {
  if (!queueMouseActive) return;
  commitAndFinishQueueDrag();
}

function measureQueueRowPitchFrom(el: HTMLElement | null) {
  const rowEl = el?.closest('.np-queue-row') as HTMLElement | null;
  const measured = rowEl ? rowEl.getBoundingClientRect().height + 4 : 64;
  queueRowPitch = Math.max(48, Math.round(measured));
}

function onQueueGripTouchStart(e: TouchEvent, rowIndex: number) {
  const touch = e.changedTouches[0] || e.touches[0];
  if (!touch) return;
  cancelQueueDrag();
  queueTouchId = touch.identifier;
  queueDragStartX = touch.clientX;
  queueDragStartY = touch.clientY;
  queueDragCurrentClientY = touch.clientY;
  measureQueueRowPitchFrom(e.currentTarget as HTMLElement | null);
  queueDragStartScrollTop = queueScrollRef.value?.scrollTop ?? 0;

  if (typeof window !== 'undefined') {
    window.addEventListener('touchmove', onQueueWindowTouchMove, { passive: false });
    window.addEventListener('touchend', onQueueWindowTouchEnd);
    window.addEventListener('touchcancel', onQueueWindowTouchEnd);
  }
  beginActiveQueueDrag(rowIndex);
}

function onQueueGripMouseDown(e: MouseEvent, rowIndex: number) {
  if (e.button !== 0) return;
  cancelQueueDrag();
  queueMouseActive = true;
  queueDragStartX = e.clientX;
  queueDragStartY = e.clientY;
  queueDragCurrentClientY = e.clientY;
  measureQueueRowPitchFrom(e.currentTarget as HTMLElement | null);
  queueDragStartScrollTop = queueScrollRef.value?.scrollTop ?? 0;

  if (typeof window !== 'undefined') {
    window.addEventListener('mousemove', onQueueWindowMouseMove, { passive: false });
    window.addEventListener('mouseup', onQueueWindowMouseUp);
  }
  beginActiveQueueDrag(rowIndex);
}

function onQueueRowTouchStart(e: TouchEvent, rowIndex: number) {
  if ((e.target as HTMLElement | null)?.closest('button')) return;
  const touch = e.changedTouches[0] || e.touches[0];
  if (!touch) return;
  cancelQueueDrag();
  queueTouchId = touch.identifier;
  queueDragStartX = touch.clientX;
  queueDragStartY = touch.clientY;
  queueDragCurrentClientY = touch.clientY;
  measureQueueRowPitchFrom(e.currentTarget as HTMLElement | null);
  queueDragStartScrollTop = queueScrollRef.value?.scrollTop ?? 0;

  if (typeof window !== 'undefined') {
    window.addEventListener('touchmove', onQueueWindowTouchMove, { passive: false });
    window.addEventListener('touchend', onQueueWindowTouchEnd);
    window.addEventListener('touchcancel', onQueueWindowTouchEnd);
  }

  queueHoldTimer = setTimeout(() => {
    beginActiveQueueDrag(rowIndex);
  }, 260);
}

function handleQueueRowClick(rowIndex: number) {
  if (performance.now() < queueSuppressClickUntil || draggingQueueIndex.value >= 0) return;
  void player.playQueue(player.queue, rowIndex);
}

// ==================== DIRECT-DOM 3-SLOT RING CAROUSEL & HERO MORPH ====================
// Three permanent DOM card slots (0, 1, 2) rotate in-place on swipe commit:
// - Dragging mutates DOM transforms directly inside rAF -> ZERO Vue re-renders per frame!
// - On swipe commit, the incoming card glides to tx=0 and BECOMES centerSlotId in-place ->
//   0.00px teleport delta, mathematically IMPOSSIBLE to bounce back from the opposite direction!
// stageHostRef declared earlier alongside NowPlaying parallax hooks
const artworkWrapRef = ref<HTMLElement | null>(null);
const coverSlotRef = ref<HTMLElement | null>(null);
const miniSlotRef = ref<HTMLElement | null>(null);

const stageRect = ref<BoxRect | null>(null);
const coverSlotRect = ref<BoxRect | null>(null);
const miniSlotRect = ref<BoxRect | null>(null);
const artworkReadyForTransition = ref(false);
let slotResizeObserver: ResizeObserver | null = null;
let readyRaf1 = 0;
let readyRaf2 = 0;
let layoutMeasureRaf = 0;

const RING_SLOT_IDS: readonly RingSlotId[] = [0, 1, 2];
const centerSlotId = ref<RingSlotId>(0);
const slotUrls = ref<[string, string, string]>(['', '', '']);
const slotEls: Array<HTMLElement | null> = [null, null, null];
// Reactive locks preventing Vue :style patches from overwriting active 120Hz direct-DOM transforms
// and preventing recycled off-screen slots from CSS-transitioning across the center!
const ringGestureLocked = ref(false);
const ringPostCommitFreeze = ref(false);
let ringUnfreezeRaf1 = 0;
let ringUnfreezeRaf2 = 0;

function cancelRingUnfreezeRafs() {
  if (ringUnfreezeRaf1) {
    cancelAnimationFrame(ringUnfreezeRaf1);
    ringUnfreezeRaf1 = 0;
  }
  if (ringUnfreezeRaf2) {
    cancelAnimationFrame(ringUnfreezeRaf2);
    ringUnfreezeRaf2 = 0;
  }
}

function setSlotEl(id: RingSlotId, el: unknown) {
  const nextEl = el instanceof HTMLElement ? el : null;
  // Vue 3 invokes inline function refs on EVERY component re-render (e.g. toggling Play/Pause).
  // Ignoring identical DOM references preserves CSS spring transitions (`scale3d(0.84) <-> scale3d(1)`)!
  if (slotEls[id] === nextEl) return;
  slotEls[id] = nextEl;
  if (nextEl && !ringSwipeActive && !ringCommitDir && !ringGestureLocked.value) {
    applyRingIdleTransforms(true);
  }
}

const ringAssignment = computed(() => getRingSlotAssignment(centerSlotId.value));
// Locks the landed center artwork URL until `displayedCoverUrl` finishes decoding the committed song
let pendingCommitCenterUrl = '';
let pendingCommitClearTimer: ReturnType<typeof setTimeout> | null = null;

function clearPendingCommitCenterLock() {
  pendingCommitCenterUrl = '';
  if (pendingCommitClearTimer) {
    clearTimeout(pendingCommitClearTimer);
    pendingCommitClearTimer = null;
  }
}

function syncIdleSlotUrls(preferCurrentSongCover = false) {
  const assign = getRingSlotAssignment(centerSlotId.value);
  const nextUrls: [string, string, string] = [...slotUrls.value];
  const currentCover = player.currentSong?.coverUrl || '';
  if (pendingCommitCenterUrl && (displayedCoverUrl.value === pendingCommitCenterUrl || currentCover !== pendingCommitCenterUrl)) {
    // Once decoded cache catches up (or user switched track elsewhere), release commit lock
    if (displayedCoverUrl.value === pendingCommitCenterUrl) {
      clearPendingCommitCenterLock();
    }
  }
  if (preferCurrentSongCover) {
    nextUrls[assign.center] = currentCover || pendingCommitCenterUrl || nextUrls[assign.center] || displayedCoverUrl.value || '';
  } else if (pendingCommitCenterUrl) {
    nextUrls[assign.center] = pendingCommitCenterUrl;
  } else {
    nextUrls[assign.center] = displayedCoverUrl.value || currentCover || '';
  }
  nextUrls[assign.prev] = prevQueueSong.value?.coverUrl || '';
  nextUrls[assign.next] = nextQueueSong.value?.coverUrl || '';
  slotUrls.value = nextUrls;
}

const dragOffsetY = ref(0);
const isDraggingSheet = ref(false);
const heartBurst = ref(false);
const coverPreviewOpen = ref(false);
const savingCoverImage = ref(false);
let coverLongPressTimer: ReturnType<typeof setTimeout> | null = null;
let suppressNextCoverTap = false;

function clearCoverLongPressTimer() {
  if (coverLongPressTimer) {
    clearTimeout(coverLongPressTimer);
    coverLongPressTimer = null;
  }
}

async function fetchCoverAsDataUrl(rawUrl: string): Promise<string | null> {
  const url = String(rawUrl || '').trim();
  if (!url) return null;
  if (url.startsWith('data:image/')) return url;
  // 1. Native HTTP binary fetch avoids WebView CORS tainting on CDN artwork
  try {
    const nativeRes = await nativeHttpRequest({
      url,
      method: 'GET',
      responseType: 'base64',
      callTimeoutMs: 12000,
    });
    if (nativeRes.status >= 200 && nativeRes.status < 300 && nativeRes.body) {
      if (typeof nativeRes.body === 'string' && nativeRes.body.length > 64) {
        const mime =
          String(nativeRes.headers?.['content-type'] || nativeRes.headers?.['Content-Type'] || 'image/jpeg').split(';')[0] ||
          'image/jpeg';
        return nativeRes.body.startsWith('data:') ? nativeRes.body : `data:${mime};base64,${nativeRes.body}`;
      }
    }
  } catch {
    // fallback to browser fetch / canvas below
  }
  try {
    const resp = await fetch(url);
    if (resp.ok) {
      const blob = await resp.blob();
      return await new Promise<string | null>((resolve) => {
        const reader = new FileReader();
        reader.onload = () => resolve(typeof reader.result === 'string' ? reader.result : null);
        reader.onerror = () => resolve(null);
        reader.readAsDataURL(blob);
      });
    }
  } catch {
    // fallback to canvas draw
  }
  return await new Promise<string | null>((resolve) => {
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      try {
        const canvas = document.createElement('canvas');
        canvas.width = img.naturalWidth || 800;
        canvas.height = img.naturalHeight || 800;
        const ctx = canvas.getContext('2d');
        if (!ctx) return resolve(null);
        ctx.drawImage(img, 0, 0);
        resolve(canvas.toDataURL('image/jpeg', 0.95));
      } catch {
        resolve(null);
      }
    };
    img.onerror = () => resolve(null);
    img.src = url;
  });
}

async function savePreviewCoverToGallery() {
  const song = player.currentSong;
  const url = displayedCoverUrl.value || song?.coverUrl || '';
  if (!url || savingCoverImage.value) return;
  savingCoverImage.value = true;
  try {
    const hiResUrl = url.replace(/\/\{size\}\//g, '/800/').replace(/\/(150|240|400)\//g, '/800/');
    const dataUrl = (await fetchCoverAsDataUrl(hiResUrl)) || (await fetchCoverAsDataUrl(url));
    if (!dataUrl) {
      ui.showToast('获取高清封面失败，请检查网络连接', 2400);
      return;
    }
    const safeName = String(song?.title || 'MELUNE_Cover')
      .replace(/[\\/:*?"<>|]+/g, '_')
      .slice(0, 40);
    const ok = await echoSystem.saveImageToGallery(dataUrl, `${safeName}_${Date.now()}.jpg`);
    if (ok) {
      echoSystem.haptic('success');
      ui.showToast('高清封面已保存到相册');
      coverPreviewOpen.value = false;
    } else {
      ui.showToast('保存失败，请检查存储/相册权限', 2600);
    }
  } finally {
    savingCoverImage.value = false;
  }
}

watch(
  () => ui.nowPlayingOpen,
  (open) => {
    if (!open) {
      clearCoverLongPressTimer();
      coverPreviewOpen.value = false;
    }
  },
);

// Non-reactive 120Hz gesture & spring state (ZERO Vue reactivity overhead while swiping!)
let ringSwipeActive = false;
let ringDragX = 0;
let ringTargetX = 0;
let ringVelocity = 0; // px/sec
let ringCommitDir: 'next' | 'prev' | null = null;
let ringRafId = 0;
let ringRafLast = 0;
let sheetTouchY = 0;
let coverTouchStartX = 0;
let coverTouchStartY = 0;
let coverLastTouchX = 0;
let coverLastTouchTime = 0;
let coverGestureAxis: 'none' | 'x' | 'y' = 'none';
let lastCoverTapAt = 0;
let heartBurstTimer: ReturnType<typeof setTimeout> | null = null;

function getPortraitStride(): number {
  return Math.max(220, (coverSlotRect.value?.width || 300) + 34);
}

function stopRingSpring() {
  if (ringRafId) {
    cancelAnimationFrame(ringRafId);
    ringRafId = 0;
  }
  ringRafLast = 0;
}

function clearRingDirectStyles() {
  for (const id of RING_SLOT_IDS) {
    const el = slotEls[id];
    if (!el) continue;
    el.style.removeProperty('display');
    el.style.removeProperty('transition');
    el.style.removeProperty('transform');
    el.style.removeProperty('opacity');
    el.style.removeProperty('z-index');
    el.style.removeProperty('visibility');
  }
}

/**
 * Writes synchronized GPU transforms directly to the 3 inner ring card DOM nodes (0 Vue VDOM diff!).
 * Unused opposite sibling is strictly `display: none` so it has NO compositor layer and can NEVER flash!
 */
function paintRingDirect(tx: number) {
  const assign = getRingSlotAssignment(centerSlotId.value);
  const stride = getPortraitStride();
  const baseScale = player.isPlaying ? 1 : 0.85;
  const layout = computeCoverCarouselLayout(tx, stride, baseScale);

  const applyOne = (id: RingSlotId, transform: string, opacity: number, zIndex: number) => {
    const el = slotEls[id];
    if (!el) return;
    const visible = opacity > 0.002;
    el.style.transition = 'none';
    if (!visible) {
      el.style.display = 'none';
      el.style.opacity = '0';
      el.style.visibility = 'hidden';
      el.style.zIndex = '22';
      el.style.pointerEvents = 'none';
      return;
    }
    el.style.display = '';
    el.style.transform = transform;
    el.style.opacity = String(opacity);
    el.style.visibility = 'visible';
    el.style.zIndex = String(zIndex);
    el.style.pointerEvents = id === assign.center ? 'auto' : 'none';
  };

  applyOne(assign.prev, layout.prev.transform, slotUrls.value[assign.prev] ? layout.prev.opacity : 0, 23);
  applyOne(assign.center, layout.current.transform, layout.current.opacity, 24);
  applyOne(assign.next, layout.next.transform, slotUrls.value[assign.next] ? layout.next.opacity : 0, 23);
}

/**
 * Imperatively positions all 3 inner ring cards in their idle state (Cover <-> Mini morph for center,
 * `display: none` invisible parking for prev/next siblings). Never competes with Vue `:style` patching!
 */
function applyRingIdleTransforms(disableTransition = false) {
  const hr = stageRect.value;
  const cr = coverSlotRect.value;
  const mr = miniSlotRect.value;
  if (!hr || !cr || !mr) {
    for (const id of RING_SLOT_IDS) {
      const el = slotEls[id];
      if (!el) continue;
      el.style.transition = 'none';
      el.style.display = 'none';
      el.style.opacity = '0';
      el.style.visibility = 'hidden';
      el.style.pointerEvents = 'none';
    }
    return;
  }

  const assign = getRingSlotAssignment(centerSlotId.value);
  const stride = getPortraitStride();
  const centerTf = computeSharedArtworkTransform(cr, mr, {
    mode: ui.nowPlayingMode,
    isPlaying: player.isPlaying,
    swipeX: 0,
  });
  const idleCoverTransform =
    ui.nowPlayingMode === 'cover' && !player.isPlaying
      ? 'translate3d(0, 0, 0) scale3d(0.85, 0.85, 1)'
      : centerTf.transform;
  const freezeNow = disableTransition || !artworkReadyForTransition.value || ringPostCommitFreeze.value;

  for (const id of RING_SLOT_IDS) {
    const el = slotEls[id];
    if (!el) continue;
    if (id === assign.center) {
      el.style.display = '';
      el.style.transition = freezeNow ? 'none' : '';
      el.style.transform = idleCoverTransform;
      el.style.opacity = '1';
      el.style.visibility = 'visible';
      el.style.zIndex = '24';
      el.style.pointerEvents = 'auto';
    } else {
      const offX = id === assign.prev ? -stride : stride;
      el.style.transition = 'none';
      el.style.display = 'none';
      el.style.transform = `perspective(1000px) translate3d(${offX.toFixed(2)}px, 0, 0) scale3d(0.85, 0.85, 1)`;
      el.style.opacity = '0';
      el.style.visibility = 'hidden';
      el.style.zIndex = '22';
      el.style.pointerEvents = 'none';
    }
  }
}

function finishRingSpring() {
  stopRingSpring();
  cancelRingUnfreezeRafs();
  const committed = ringCommitDir;
  const oldAssign = getRingSlotAssignment(centerSlotId.value);
  ringCommitDir = null;
  ringDragX = 0;
  ringTargetX = 0;
  ringVelocity = 0;

  // Keep CSS transitions hard-disabled across all 3 slots during atomic ring rotation
  ringPostCommitFreeze.value = true;

  if (committed) {
    // 1. Immediately hide BOTH outgoing slots (old center + old opposite sibling) via display:none BEFORE track commit
    const landedId = committed === 'next' ? oldAssign.next : oldAssign.prev;
    for (const id of RING_SLOT_IDS) {
      if (id === landedId) continue;
      const outEl = slotEls[id];
      if (outEl) {
        outEl.style.transition = 'none';
        outEl.style.display = 'none';
        outEl.style.opacity = '0';
        outEl.style.visibility = 'hidden';
        outEl.style.zIndex = '22';
      }
    }
    // 2. Lock landed artwork URL so `displayedCoverUrl` decoding can never revert the landed slot back to the outgoing cover
    const landedUrl = slotUrls.value[landedId] || '';
    clearPendingCommitCenterLock();
    if (landedUrl) {
      pendingCommitCenterUrl = landedUrl;
      pendingCommitClearTimer = setTimeout(() => {
        clearPendingCommitCenterLock();
      }, 1400);
    }
    // 3. Rotate ring center in-place: the incoming card already sitting at tx=0 stays at tx=0 with ZERO flash!
    centerSlotId.value = rotateRingCenter(centerSlotId.value, committed);
    // 4. Defer track switch UNTIL the incoming card has physically landed -> ±2 covers mathematically CANNOT appear mid-slide!
    if (committed === 'next') void player.next();
    else void player.previous(true);
  }

  ringSwipeActive = false;
  ringGestureLocked.value = false;

  // Synchronously park center at tx=0 and BOTH off-screen siblings as display:none BEFORE updating hidden sibling URLs!
  applyRingIdleTransforms(true);

  void nextTick(() => {
    for (const id of RING_SLOT_IDS) {
      const el = slotEls[id];
      if (el && id === centerSlotId.value) {
        void el.offsetWidth;
      }
    }
    ringUnfreezeRaf1 = requestAnimationFrame(() => {
      ringUnfreezeRaf1 = 0;
      // Populate hidden off-screen sibling URLs ONLY after both siblings are committed as display:none!
      if (!ringSwipeActive && !ringCommitDir) {
        syncIdleSlotUrls(Boolean(committed));
      }
      ringUnfreezeRaf2 = requestAnimationFrame(() => {
        ringUnfreezeRaf2 = 0;
        ringPostCommitFreeze.value = false;
        if (!ringSwipeActive && !ringCommitDir && !ringGestureLocked.value) {
          applyRingIdleTransforms(false);
        }
      });
    });
  });
}

function stepRingSpring(now: number) {
  const dt = ringRafLast > 0 ? (now - ringRafLast) / 1000 : 1 / 120;
  ringRafLast = now;

  // Crisp 150-190ms critically damped settle so deferred audio commit feels instantaneous
  const step = stepCriticallyDampedSpring(ringDragX, ringTargetX, ringVelocity, dt, 20.5, 0.75, 14);
  ringDragX = step.position;
  ringVelocity = step.velocity;
  paintRingDirect(ringDragX);

  if (step.settled) {
    finishRingSpring();
    return;
  }
  ringRafId = requestAnimationFrame(stepRingSpring);
}

watch(
  () => [displayedCoverUrl.value, prevQueueSong.value?.coverUrl, nextQueueSong.value?.coverUrl],
  () => {
    if (!ringSwipeActive && !ringCommitDir && !ringPostCommitFreeze.value) {
      syncIdleSlotUrls();
    }
  },
  { immediate: true },
);

function isBoxRectClose(a: BoxRect | null, b: BoxRect): boolean {
  if (!a) return false;
  return (
    Math.abs(a.left - b.left) < 0.25 &&
    Math.abs(a.top - b.top) < 0.25 &&
    Math.abs(a.width - b.width) < 0.25 &&
    Math.abs(a.height - b.height) < 0.25
  );
}

function measureArtworkSlots() {
  const host = stageHostRef.value;
  const wrap = artworkWrapRef.value;
  const cover = coverSlotRef.value;
  const mini = miniSlotRef.value;
  if (!host || (!wrap && !cover) || !mini) return;

  const hr = host.getBoundingClientRect();
  const mr = mini.getBoundingClientRect();
  const boundsEl = wrap || cover!;
  const br = boundsEl.getBoundingClientRect();
  if (hr.width < 10 || br.width < 10 || br.height < 10 || mr.width < 10) return;

  const vwCap = typeof window !== 'undefined' && window.innerWidth > 0 ? Math.min(336, window.innerWidth * 0.79) : 336;
  const nextStage: BoxRect = { left: hr.left, top: hr.top, width: hr.width, height: hr.height };
  const nextCover = computeInscribedSquareRect(
    { left: br.left, top: br.top, width: br.width, height: br.height },
    vwCap,
  );
  const nextMini: BoxRect = { left: mr.left, top: mr.top, width: mr.width, height: mr.height };
  if (nextCover.width < 10 || nextCover.height < 10) return;

  if (!isBoxRectClose(stageRect.value, nextStage)) stageRect.value = nextStage;
  if (!isBoxRectClose(coverSlotRect.value, nextCover)) coverSlotRect.value = nextCover;
  if (!isBoxRectClose(miniSlotRect.value, nextMini)) miniSlotRect.value = nextMini;
}

function scheduleMeasureArtworkSlots() {
  if (isLandscape.value || !ui.nowPlayingOpen) return;
  measureArtworkSlots();
  if (layoutMeasureRaf) {
    cancelAnimationFrame(layoutMeasureRaf);
    layoutMeasureRaf = 0;
  }
  layoutMeasureRaf = requestAnimationFrame(() => {
    layoutMeasureRaf = 0;
    if (!isLandscape.value && ui.nowPlayingOpen) {
      measureArtworkSlots();
    }
  });
}

function attachSlotObserver() {
  detachSlotObserver();
  if (typeof ResizeObserver !== 'undefined' && stageHostRef.value) {
    slotResizeObserver = new ResizeObserver(() => measureArtworkSlots());
    slotResizeObserver.observe(stageHostRef.value);
    if (artworkWrapRef.value) slotResizeObserver.observe(artworkWrapRef.value);
    if (coverSlotRef.value) slotResizeObserver.observe(coverSlotRef.value);
  }
}

function detachSlotObserver() {
  if (slotResizeObserver) {
    slotResizeObserver.disconnect();
    slotResizeObserver = null;
  }
  if (readyRaf1) {
    cancelAnimationFrame(readyRaf1);
    readyRaf1 = 0;
  }
  if (readyRaf2) {
    cancelAnimationFrame(readyRaf2);
    readyRaf2 = 0;
  }
  if (layoutMeasureRaf) {
    cancelAnimationFrame(layoutMeasureRaf);
    layoutMeasureRaf = 0;
  }
}

/** Static layout box for each ring slot — ONLY left/top/width/height so Vue NEVER wipes GPU transforms! */
function getSlotBoxStyle() {
  const hr = stageRect.value;
  const cr = coverSlotRect.value;
  const mr = miniSlotRect.value;
  if (!hr || !cr || !mr) {
    return { display: 'none' };
  }
  return {
    left: `${(cr.left - hr.left).toFixed(2)}px`,
    top: `${(cr.top - hr.top).toFixed(2)}px`,
    width: `${cr.width.toFixed(2)}px`,
    height: `${cr.height.toFixed(2)}px`,
  };
}

watch(
  () => [
    player.currentSong?.id,
    Boolean(weakNetworkPill.value),
    settings.showCoverLyricsPreview,
    settings.coverLyricsFontSize,
    Boolean(player.sleepTimerBadge),
    ui.nowPlayingMode,
  ],
  () => {
    scheduleMeasureArtworkSlots();
  },
  { flush: 'post' },
);

watch(
  () => [
    stageRect.value,
    coverSlotRect.value,
    miniSlotRect.value,
    centerSlotId.value,
    ui.nowPlayingMode,
    player.isPlaying,
    artworkReadyForTransition.value,
    ringPostCommitFreeze.value,
  ],
  () => {
    if (!ringSwipeActive && !ringCommitDir && !ringGestureLocked.value) {
      applyRingIdleTransforms();
    }
  },
  { flush: 'post' },
);

// ---- Track Extras & Climax ----

const currentTrackOffsetKey = computed(() => {
  const s = player.currentSong;
  return s ? (s.hash ? s.hash.toLowerCase() : s.id) : '';
});

const currentLyricOffsetMs = computed(() => settings.getLyricOffset(currentTrackOffsetKey.value));

const climaxBarStyle = computed(() => {
  const clx = climaxRange.value;
  const dur = player.durationMs || (player.currentSong?.duration ? player.currentSong.duration * 1000 : 0);
  if (!clx || dur <= 0) return null;
  const startPct = Math.max(0, Math.min(98, (clx.startMs / dur) * 100));
  const endPct = Math.max(startPct + 2, Math.min(100, (clx.endMs / dur) * 100));
  return {
    left: `${startPct.toFixed(2)}%`,
    width: `${(endPct - startPct).toFixed(2)}%`,
  };
});

const showChorusJump = computed(() => {
  const clx = climaxRange.value;
  const dur = player.durationMs || (player.currentSong?.duration ? player.currentSong.duration * 1000 : 0);
  if (!clx || !dur) return false;
  return player.currentTimeMs < clx.startMs - 2000;
});

function jumpToChorus() {
  player.jumpToClimax();
}

async function openCurrentArtist() {
  const s = player.currentSong;
  if (!s) return;
  echoSystem.haptic('light');
  ui.reopenNowPlayingAfterArtistBack = true;
  ui.reopenNowPlayingMode = ui.nowPlayingMode;
  await openArtistProfileFromSong(s, router, ui, {
    resolving: t('artist.resolving'),
    notFound: t('artist.notFound'),
  });
}

// Pointer-captured Scrubber state
const scrubbing = ref(false);
const scrubRatio = ref(0);
let activeScrubPointerId: number | null = null;

// Mobile NowPlaying uses hardware volume keys; keep software playback gain at 1.0 unity gain
function ensureUnityMobileVolume() {
  if (typeof echoPlayer?.setVolume === 'function') {
    void Promise.resolve(echoPlayer.setVolume(1)).catch(() => {});
  }
}

const whisperAudioBadgeLabel = computed(() => {
  if (player.isCasting) return t('audio.sheetTitle');
  const sp = player.activeAudioSpec;
  if (sp?.codec) {
    const codec = String(sp.codec).toUpperCase();
    if ((sp.bitDepth || 0) >= 24 || (sp.sampleRate || 0) >= 88200) {
      return `母带 · ${codec}`;
    }
    if (codec === 'FLAC' || codec === 'ALAC' || codec === 'WAV') {
      return `无损 · ${codec}`;
    }
    if (player.sourceTag) return player.sourceTag;
    return codec;
  }
  return player.sourceTag || t('audio.sheetTitle');
});

// Lyrics 3s Auto-Immersive HUD state
const lyricsHudVisible = ref(true);
let lyricsHideTimer: ReturnType<typeof setTimeout> | null = null;

const overlayDragStyle = computed(() => {
  if (dragOffsetY.value <= 0) return undefined;
  return {
    transform: `translate3d(0, ${dragOffsetY.value}px, 0)`,
    transition: isDraggingSheet.value ? 'none' : undefined,
  };
});

function clearLyricsHideTimer() {
  if (lyricsHideTimer) {
    clearTimeout(lyricsHideTimer);
    lyricsHideTimer = null;
  }
}

function scheduleLyricsAutoHide() {
  clearLyricsHideTimer();
  if (isLandscape.value || ui.nowPlayingMode !== 'lyrics' || !ui.nowPlayingOpen) return;
  if (!player.isPlaying || scrubbing.value) return;
  lyricsHideTimer = setTimeout(() => {
    if (!isLandscape.value && ui.nowPlayingMode === 'lyrics' && player.isPlaying && !scrubbing.value) {
      lyricsHudVisible.value = false;
    }
  }, 3000);
}

function revealLyricsHud(autoHide = true) {
  lyricsHudVisible.value = true;
  if (autoHide) scheduleLyricsAutoHide();
  else clearLyricsHideTimer();
}

function onLyricsUserScroll(direction: 'up' | 'down' = 'down') {
  if (isLandscape.value || ui.nowPlayingMode !== 'lyrics') return;
  if (direction === 'up') {
    if (lyricsHudVisible.value) {
      lyricsHudVisible.value = false;
    }
    clearLyricsHideTimer();
    return;
  }
  revealLyricsHud(true);
}

function onLyricsTapBlank() {
  if (isLandscape.value || ui.nowPlayingMode !== 'lyrics') return;
  if (lyricsHudVisible.value) {
    clearLyricsHideTimer();
    lyricsHudVisible.value = false;
  } else {
    revealLyricsHud(true);
  }
}

const isLyricsImmersive = computed(() => !isLandscape.value && ui.nowPlayingMode === 'lyrics' && !lyricsHudVisible.value);

const coverLyricsPreview = computed(() => {
  if (!settings.showCoverLyricsPreview) return null;
  const lines = player.lyrics.lines;
  if (!lines.length) return null;
  const tMs = Math.max(0, player.currentTimeMs + currentLyricOffsetMs.value + 120);
  let lo = 0;
  let hi = lines.length - 1;
  let idx = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].startMs <= tMs) {
      idx = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  if (idx < 0) {
    return {
      current: lines[0]?.text || '',
      next: lines[1]?.text || '',
      isIntro: true,
    };
  }
  return {
    current: lines[idx]?.text || '',
    next: lines[idx + 1]?.text || '',
    isIntro: false,
  };
});

watch(
  () => [ui.nowPlayingOpen, Boolean(player.currentSong)],
  async ([open, hasSong]) => {
    settings.applyThemeClass(Boolean(open));
    if (open && hasSong) {
      artworkReadyForTransition.value = false;
      syncIdleSlotUrls();
      ensureUnityMobileVolume();
      await nextTick();
      if (!isLandscape.value) {
        measureArtworkSlots();
        attachSlotObserver();
        readyRaf1 = requestAnimationFrame(() => {
          measureArtworkSlots();
          readyRaf2 = requestAnimationFrame(() => {
            artworkReadyForTransition.value = true;
          });
        });
      }
      if (ui.nowPlayingMode === 'lyrics') {
        revealLyricsHud(true);
      }
    } else {
      if (ui.nowPlayingLandscape) {
        ui.setNowPlayingLandscape(false);
      }
      clearOrientationTransitionTimers();
      renderedLandscape.value = false;
      orientationPhase.value = 'idle';
      detachSlotObserver();
      stopRingSpring();
      cancelRingUnfreezeRafs();
      clearPendingCommitCenterLock();
      ringGestureLocked.value = false;
      ringPostCommitFreeze.value = false;
      clearRingDirectStyles();
      ringSwipeActive = false;
      ringCommitDir = null;
      ringDragX = 0;
      artworkReadyForTransition.value = false;
      isDraggingSheet.value = false;
      dragOffsetY.value = 0;
      clearLyricsHideTimer();
      lyricsHudVisible.value = true;
    }
  },
  { immediate: true },
);

watch(
  () => ui.nowPlayingMode,
  (mode) => {
    if (mode === 'lyrics') {
      revealLyricsHud(true);
    } else {
      clearLyricsHideTimer();
      lyricsHudVisible.value = true;
    }
  },
);

watch(
  () => player.isPlaying,
  (playing) => {
    if (ui.nowPlayingMode !== 'lyrics') return;
    if (!playing) {
      revealLyricsHud(false);
    } else {
      scheduleLyricsAutoHide();
    }
  },
);

const effectiveKeepScreenOn = computed(() =>
  shouldKeepNowPlayingScreenOn({
    mode: settings.keepScreenOnMode,
    nowPlayingOpen: ui.nowPlayingOpen,
    isPlaying: player.isPlaying,
    nowPlayingMode: ui.nowPlayingMode,
    isLandscape: isLandscape.value,
    isTabletLandscapeSplit: isTabletLandscapeSplit.value,
    tabletRightTab: tabletRightTab.value,
  }),
);

watch(
  effectiveKeepScreenOn,
  (enabled) => {
    void echoSystem.setKeepScreenOn(enabled);
  },
  { immediate: true },
);

onUnmounted(() => {
  void echoSystem.setKeepScreenOn(false);
  setDocumentDarkBackdrop(false);
  if (typeof window !== 'undefined') {
    window.removeEventListener('resize', handleViewportResize);
    window.removeEventListener('orientationchange', handleViewportResize);
  }
  detachSlotObserver();
  clearOrientationTransitionTimers();
  stopRingSpring();
  cancelRingUnfreezeRafs();
  clearPendingCommitCenterLock();
  clearLyricsHideTimer();
  cancelQueueDrag();
  if (heartBurstTimer) clearTimeout(heartBurstTimer);
});

// ---- Progress Computation (Monotonic post-seek & play/pause anti-flicker lock!) ----
const postSeekLockUntil = ref(0);
const postSeekTargetMs = ref(0);
const toggleFreezeUntil = ref(0);
const toggleFrozenMs = ref(0);

watch(
  () => player.isPlaying,
  () => {
    // Hold displayed scrubber cleanly for 220ms across Media3 play/pause state transitions -> zero jump flash!
    toggleFrozenMs.value = Math.max(0, player.getInterpolatedTimeMs());
    toggleFreezeUntil.value = performance.now() + 220;
  },
);

watch(
  () => player.currentSong?.hash || player.currentSong?.id || '',
  () => {
    postSeekLockUntil.value = 0;
    toggleFreezeUntil.value = 0;
  },
);

const effectiveScrubTimeMs = computed(() => {
  if (scrubbing.value) return Math.round(scrubRatio.value * player.durationMs);
  const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
  if (now < postSeekLockUntil.value) {
    return Math.max(0, Math.min(player.durationMs || postSeekTargetMs.value, postSeekTargetMs.value));
  }
  if (now < toggleFreezeUntil.value) {
    return Math.max(0, Math.min(player.durationMs || toggleFrozenMs.value, toggleFrozenMs.value));
  }
  return Math.max(0, player.currentTimeMs);
});

const progressRatio = computed(() => {
  if (scrubbing.value) return scrubRatio.value;
  if (!player.durationMs) return 0;
  return Math.max(0, Math.min(1, effectiveScrubTimeMs.value / player.durationMs));
});

const displayElapsedMs = computed(() => effectiveScrubTimeMs.value);

const displayRemainingMs = computed(() => Math.max(0, player.durationMs - displayElapsedMs.value));

function fmtTime(ms: number): string {
  const sec = Math.max(0, Math.floor(ms / 1000));
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${m}:${String(s).padStart(2, '0')}`;
}

// ---- Pointer-Captured Scrubber ----

function updateScrubFromClientX(el: HTMLElement, clientX: number) {
  const rect = el.getBoundingClientRect();
  scrubRatio.value = Math.max(0, Math.min(1, (clientX - rect.left) / Math.max(1, rect.width)));
}

function onScrubPointerDown(e: PointerEvent) {
  e.stopPropagation();
  const el = e.currentTarget as HTMLElement;
  activeScrubPointerId = e.pointerId;
  try {
    el.setPointerCapture(e.pointerId);
  } catch {
    // non-fatal
  }
  scrubbing.value = true;
  clearLyricsHideTimer();
  echoSystem.haptic('selection');
  updateScrubFromClientX(el, e.clientX);
}

function onScrubPointerMove(e: PointerEvent) {
  if (!scrubbing.value || e.pointerId !== activeScrubPointerId) return;
  e.stopPropagation();
  const el = e.currentTarget as HTMLElement;
  updateScrubFromClientX(el, e.clientX);
}

function finishScrub(e: PointerEvent, commit: boolean) {
  if (!scrubbing.value || e.pointerId !== activeScrubPointerId) return;
  e.stopPropagation();
  const el = e.currentTarget as HTMLElement;
  try {
    if (el.hasPointerCapture?.(e.pointerId)) {
      el.releasePointerCapture(e.pointerId);
    }
  } catch {
    // ignore
  }
  activeScrubPointerId = null;
  if (commit && player.durationMs > 0) {
    const targetMs = Math.round(scrubRatio.value * player.durationMs);
    postSeekTargetMs.value = targetMs;
    postSeekLockUntil.value = (typeof performance !== 'undefined' ? performance.now() : Date.now()) + 450;
    scrubbing.value = false;
    echoSystem.haptic('light');
    void player.seek(targetMs);
  } else {
    scrubbing.value = false;
  }
  scheduleLyricsAutoHide();
}

// ---- Top Handle Drag-to-Dismiss ----

function onHandleTouchStart(e: TouchEvent) {
  sheetTouchY = e.touches[0]?.clientY ?? 0;
  isDraggingSheet.value = true;
}
function onHandleTouchMove(e: TouchEvent) {
  const dy = (e.touches[0]?.clientY ?? 0) - sheetTouchY;
  dragOffsetY.value = Math.max(0, dy);
}
function onHandleTouchEnd() {
  isDraggingSheet.value = false;
  if (dragOffsetY.value > 95) {
    echoSystem.haptic('light');
    ui.nowPlayingOpen = false;
  }
  dragOffsetY.value = 0;
}

// ---- Cover Gestures: 120Hz Direct-DOM 3-Slot Ring Swipe / Drag Down Dismiss / Double-Tap Heart ----

function onCoverTouchStart(e: TouchEvent) {
  if (isLandscape.value || ui.nowPlayingMode !== 'cover') return;
  cancelRingUnfreezeRafs();
  // If a prior commit spring was still settling, finalize it immediately so rapid flicks commit cleanly!
  if (ringCommitDir) {
    finishRingSpring();
  } else {
    stopRingSpring();
    if (ringGestureLocked.value) {
      finishRingSpring();
    }
  }
  // Ensure fresh [prev, current, next] URLs are strictly latched BEFORE locking horizontal swipe
  ringPostCommitFreeze.value = false;
  syncIdleSlotUrls();
  const touch = e.touches[0];
  if (!touch) return;
  coverTouchStartX = touch.clientX;
  coverTouchStartY = touch.clientY;
  coverLastTouchX = touch.clientX;
  coverLastTouchTime = typeof performance !== 'undefined' ? performance.now() : Date.now();
  ringDragX = 0;
  ringVelocity = 0;
  coverGestureAxis = 'none';
  suppressNextCoverTap = false;
  clearCoverLongPressTimer();
  if (player.currentSong && (displayedCoverUrl.value || player.currentSong.coverUrl)) {
    coverLongPressTimer = setTimeout(() => {
      coverLongPressTimer = null;
      if (coverGestureAxis !== 'none' || isDraggingSheet.value || ringSwipeActive) return;
      suppressNextCoverTap = true;
      echoSystem.haptic('medium');
      coverPreviewOpen.value = true;
    }, 450);
  }
}

function onCoverTouchCancel() {
  clearCoverLongPressTimer();
  isDraggingSheet.value = false;
  dragOffsetY.value = 0;
  if (coverGestureAxis === 'x' || ringSwipeActive) {
    ringCommitDir = null;
    ringTargetX = 0;
    ringRafLast = typeof performance !== 'undefined' ? performance.now() : 0;
    ringRafId = requestAnimationFrame(stepRingSpring);
  }
  coverGestureAxis = 'none';
}

function onCoverTouchMove(e: TouchEvent) {
  if (isLandscape.value || ui.nowPlayingMode !== 'cover') return;
  const touch = e.touches[0];
  if (!touch) return;
  const dx = touch.clientX - coverTouchStartX;
  const dy = touch.clientY - coverTouchStartY;

  if (coverGestureAxis === 'none') {
    if (Math.hypot(dx, dy) > 8) {
      clearCoverLongPressTimer();
    }
    if (Math.abs(dx) > 9 || Math.abs(dy) > 9) {
      coverGestureAxis = Math.abs(dx) >= Math.abs(dy) ? 'x' : 'y';
      if (coverGestureAxis === 'x') {
        ringSwipeActive = true;
        ringGestureLocked.value = true;
      } else if (coverGestureAxis === 'y' && dy > 0) {
        isDraggingSheet.value = true;
      }
    }
  }

  if (coverGestureAxis === 'x') {
    const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
    const dt = Math.max(4, now - coverLastTouchTime);
    ringVelocity = ((touch.clientX - coverLastTouchX) / dt) * 1000;
    coverLastTouchX = touch.clientX;
    coverLastTouchTime = now;

    const hasSiblings = player.queue.length > 1;
    ringDragX = hasSiblings ? dx * 0.96 : dx * 0.24;
    paintRingDirect(ringDragX);
  } else if (coverGestureAxis === 'y' && dy > 0) {
    isDraggingSheet.value = true;
    dragOffsetY.value = dy * 0.85;
  }
}

function onCoverTouchEnd(e: TouchEvent) {
  clearCoverLongPressTimer();
  if (suppressNextCoverTap) {
    suppressNextCoverTap = false;
    coverGestureAxis = 'none';
    return;
  }
  if (isLandscape.value || ui.nowPlayingMode !== 'cover') return;
  const touch = e.changedTouches[0];
  const dx = (touch?.clientX ?? coverTouchStartX) - coverTouchStartX;
  const dy = (touch?.clientY ?? coverTouchStartY) - coverTouchStartY;

  isDraggingSheet.value = false;

  if (coverGestureAxis === 'x') {
    const stride = getPortraitStride();
    const hasSiblings = player.queue.length > 1;
    const commitNext = hasSiblings && (dx < -stride * 0.22 || (ringVelocity < -420 && dx < -18));
    const commitPrev = hasSiblings && (dx > stride * 0.22 || (ringVelocity > 420 && dx > 18));

    if (commitNext || commitPrev) {
      ringCommitDir = commitNext ? 'next' : 'prev';
      ringTargetX = commitNext ? -stride : stride;
      // Do NOT call player.next()/previous() yet — wait until finishRingSpring() lands at tx=0
      // so prevQueueSong/nextQueueSong never advance to ±2 while the incoming ±1 card is still sliding!
    } else {
      ringCommitDir = null;
      ringTargetX = 0;
    }

    ringRafLast = typeof performance !== 'undefined' ? performance.now() : 0;
    ringRafId = requestAnimationFrame(stepRingSpring);
  } else if (coverGestureAxis === 'y') {
    if (dragOffsetY.value > 95) {
      echoSystem.haptic('light');
      ui.nowPlayingOpen = false;
    }
    dragOffsetY.value = 0;
  } else if (Math.abs(dx) < 12 && Math.abs(dy) < 12) {
    const now = Date.now();
    if (now - lastCoverTapAt < 290 && player.currentSong) {
      lastCoverTapAt = 0;
      void player.toggleFavorite(player.currentSong);
      heartBurst.value = true;
      if (heartBurstTimer) clearTimeout(heartBurstTimer);
      heartBurstTimer = setTimeout(() => {
        heartBurst.value = false;
      }, 650);
    } else {
      lastCoverTapAt = now;
    }
  }
  coverGestureAxis = 'none';
}

function onSharedArtworkClick(slotId: RingSlotId) {
  if (slotId !== centerSlotId.value) return;
  if (!isLandscape.value && ui.nowPlayingMode !== 'cover') {
    returnToCover();
  }
}

function toggleMode(target: 'lyrics' | 'queue') {
  echoSystem.haptic('selection');
  measureArtworkSlots();
  ui.nowPlayingMode = ui.nowPlayingMode === target ? 'cover' : target;
}

function returnToCover() {
  echoSystem.haptic('selection');
  measureArtworkSlots();
  ui.nowPlayingMode = 'cover';
}

const playModeIcon = computed(() => {
  if (player.playMode === 'shuffle') return iconArrowsShuffle;
  if (player.playMode === 'repeat-one') return iconRepeatOnce;
  return iconRepeat;
});

const playModeLabel = computed(() => {
  if (player.playMode === 'shuffle') return t('np.mode.shuffle');
  if (player.playMode === 'repeat-one') return t('np.mode.repeatOne');
  if (player.playMode === 'fm') return t('np.mode.fm');
  return t('np.mode.sequence');
});

function handlePortraitCyclePlayMode() {
  player.cyclePlayMode();
  ui.showToast(t('np.modeSwitched', { mode: playModeLabel.value }));
}

function handleClearQueue() {
  player.clearQueue();
  ui.nowPlayingOpen = false;
  ui.showToast(t('np.queueCleared'));
}

const hasBlockingOverlaySheet = computed(() =>
  Boolean(
    ui.audioEffectSheetOpen ||
      ui.connectSheetOpen ||
      ui.castSheetOpen ||
      ui.commentsSheetSong ||
      ui.actionSheetSong ||
      (ui.addToPlaylistSongs && ui.addToPlaylistSongs.length > 0) ||
      ui.lyricPosterSong ||
      ui.listeningReceiptOpen ||
      ui.listenTogetherOpen ||
      ui.unblockModalSong ||
      ui.accountSheetOpen ||
      ui.loginModalOpen ||
      ui.artistPickerCandidates ||
      ui.portraitCoverWallOpen ||
      coverPreviewOpen.value ||
      plugins.activePanelPluginId,
  ),
);

const fluidBgActive = computed(
  () =>
    ui.nowPlayingOpen &&
    !isLandscape.value &&
    settings.liquidGlassPreset !== 'off' &&
    !settings.desktopLowGpuMode &&
    !hasBlockingOverlaySheet.value,
);

function openAudioEffectSheet() {
  echoSystem.haptic('light');
  ui.audioEffectSheetOpen = true;
}

const isIosAirPlayAvailable = computed(
  () => Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'ios' && Boolean(echoPlayer.presentAirPlayPicker),
);

function handleFooterConnectAction() {
  echoSystem.haptic('light');
  if (player.isCasting) {
    ui.openCastSheet();
    return;
  }
  if (plugins.hasDeviceConnectCapability) {
    ui.openConnectSheet();
    return;
  }
  if (isIosAirPlayAvailable.value && echoPlayer.presentAirPlayPicker) {
    void echoPlayer.presentAirPlayPicker();
    return;
  }
  ui.audioEffectSheetOpen = true;
}

function toggleLyricsAppearanceDrawer() {
  echoSystem.haptic('selection');
  ui.lyricAppearanceOpen = !ui.lyricAppearanceOpen;
  if (ui.lyricAppearanceOpen) {
    clearLyricsHideTimer();
  } else {
    scheduleLyricsAutoHide();
  }
}

function pluginFooterIconFor(iconName: string) {
  switch (iconName) {
    case 'microphone':
      return iconMicrophone2;
    case 'wand':
      return iconWand;
    case 'music':
      return iconMusic;
    case 'sliders':
      return iconAdjustments;
    case 'sparkles':
    default:
      return iconSparkles;
  }
}

function onTapPluginFooterAction(act: (typeof plugins.playerFooterActions)[number]) {
  echoSystem.haptic('light');
  void plugins.triggerPlayerFooterAction(act);
}

const heartPopAnim = ref(false);
let heartPopTimer: ReturnType<typeof setTimeout> | null = null;

function handleFavoriteButtonClick() {
  if (!player.currentSong) return;
  void player.toggleFavorite(player.currentSong);
  heartPopAnim.value = false;
  if (heartPopTimer) {
    clearTimeout(heartPopTimer);
    heartPopTimer = null;
  }
  requestAnimationFrame(() => {
    heartPopAnim.value = true;
    heartPopTimer = setTimeout(() => {
      heartPopAnim.value = false;
      heartPopTimer = null;
    }, 390);
  });
}

onUnmounted(() => {
  clearCoverLongPressTimer();
  if (heartPopTimer) {
    clearTimeout(heartPopTimer);
    heartPopTimer = null;
  }
});
</script>

<template>
  <Transition name="am-sheet">
    <div
      v-if="ui.nowPlayingOpen && player.currentSong"
      class="np-overlay"
      :class="{ 'is-dragging': isDraggingSheet, 'is-landscape': isLandscape }"
      :style="overlayDragStyle"
    >
      <FluidCoverBackground
        :active="fluidBgActive && !(renderedLandscape && activeLandscapeOpaque)"
        :colors="player.palette.fluidColors"
        :cover-url="player.currentSong?.coverUrl"
        :mist-intensity="ui.nowPlayingMode === 'lyrics' ? 'lyrics' : 'normal'"
        :static-mode="renderedLandscape"
        :tilt-x="npTiltX"
        :tilt-y="npTiltY"
      />

      <!-- Choreographed Rotation Stage (smooth dissolve -> Crossfade rotate -> single-shot mount & spring reveal) -->
      <div
        class="np-rot-stage"
        :class="orientationStageClass"
        :data-landscape-mode="renderedLandscape ? activeLandscapeMode : undefined"
        data-orientation-stage
      >
        <!-- ==================== LANDSCAPE STUDIO + EXTENSIBLE PLUGIN STAGES ==================== -->
        <LandscapeStudioStage
          v-if="renderedLandscape && plugins.hasLandscapeCapability"
          :active="ui.nowPlayingOpen && renderedLandscape && orientationPhase === 'idle'"
          :displayed-cover-url="displayedCoverUrl"
          :climax-range="climaxRange"
          @mode-change="(m) => { activeLandscapeMode = m; }"
          @opaque-change="(oq) => { activeLandscapeOpaque = oq; }"
        />

        <!-- ==================== PORTRAIT STAGE (Direct-DOM 3-Slot Ring + Hero Morph) ==================== -->
        <div v-else-if="!isTabletLandscapeSplit" class="np-content">
        <div
          class="np-handle-area"
          @click="ui.nowPlayingOpen = false"
          @touchstart.passive="onHandleTouchStart"
          @touchmove.passive="onHandleTouchMove"
          @touchend.passive="onHandleTouchEnd"
        >
          <!-- Left minimalist Portrait Cover Wall entry (Restored — Issue #117, symmetric with right landscape button!) -->
          <button
            v-if="ui.nowPlayingMode === 'cover' && plugins.hasPortraitCoverWall"
            type="button"
            class="np-portrait-wall-trigger np-glass-chip border-0 am-tap"
            aria-label="进入竖版封面视界"
            data-np-portrait-wall-btn
            @click.stop="ui.openPortraitCoverWall('queue')"
          >
            <Icon :icon="iconLayoutGrid" class="w-[17px] h-[17px]" />
          </button>

          <button
            v-if="player.sleepTimerBadge && ui.nowPlayingMode === 'cover'"
            type="button"
            data-np-sleep-pill
            class="np-handle-sleep-pill np-glass-chip px-3 py-1 rounded-full text-[11px] font-semibold text-white/92 inline-flex items-center gap-1 am-tap"
            @click.stop="ui.openSongActions(player.currentSong)"
          >
            <Icon :icon="iconMoon" class="w-3.5 h-3.5" />
            <span class="tabular-nums">{{ player.sleepTimerBadge }}</span>
          </button>
          <div v-else class="np-handle" />

          <!-- Right minimalist Landscape 3D Cover World / Vinyl entry (Restored — Issues #103 & #107!) -->
          <button
            v-if="ui.nowPlayingMode === 'cover' && plugins.hasLandscapeCapability"
            type="button"
            class="np-landscape-trigger np-glass-chip border-0 am-tap"
            aria-label="进入横屏 3D 封面视界与黑胶舞台"
            data-np-landscape-btn
            @click.stop="enterLandscapeMode"
          >
            <Icon :icon="iconDeviceMobileRotated" class="w-[18px] h-[18px]" />
          </button>
        </div>

        <div ref="stageHostRef" class="np-stage-host" data-ring-carousel>
          <!-- 3 PERMANENT RING ARTWORK SLOTS (0, 1, 2): 2-layer decoupled (outer static box + inner pure direct-DOM GPU card) -->
          <div
            v-for="slotId in RING_SLOT_IDS"
            :key="slotId"
            class="np-ring-slot-box"
            :style="getSlotBoxStyle()"
          >
            <div
              :ref="(el) => setSlotEl(slotId, el)"
              class="np-shared-artwork"
              :class="{
                'is-center-slot': slotId === centerSlotId,
                'is-ring-locked': ringGestureLocked || ringPostCommitFreeze,
                'is-paused-depth': slotId === centerSlotId && !player.isPlaying,
              }"
              @click="onSharedArtworkClick(slotId)"
              @contextmenu.prevent
              @touchstart.passive="onCoverTouchStart"
              @touchmove.passive="onCoverTouchMove"
              @touchend.passive="onCoverTouchEnd"
              @touchcancel.passive="onCoverTouchCancel"
            >
              <img
                v-if="slotUrls[slotId]"
                :src="slotUrls[slotId]"
                decoding="async"
                :alt="slotId === centerSlotId ? player.currentSong.title : ''"
                class="art-layer w-full h-full object-cover transition-transform duration-150 ease-out"
                :style="slotId === centerSlotId ? centerCoverParallaxStyle : undefined"
              />
              <div
                v-else
                class="art-layer w-full h-full flex items-center justify-center bg-white/10 text-white/40"
              >
                <Icon :icon="iconMusic" class="w-20 h-20" />
              </div>

              <!-- Liquid 3D Gravity Specular Sheen Overlay -->
              <div
                v-if="slotId === centerSlotId"
                class="absolute inset-0 pointer-events-none transition-opacity duration-200"
                :style="centerCoverGlintStyle"
                data-np-cover-glint
              />

              <Transition name="heart-pop">
                <div v-if="heartBurst && slotId === centerSlotId" class="heart-burst-overlay">
                  <Icon :icon="iconHeartFilled" class="w-20 h-20 text-[#ff375f] drop-shadow-2xl" />
                </div>
              </Transition>
            </div>
          </div>

          <!-- Persistent Mini Header (absolute top inside stage host -> ZERO layout reflow!) -->
          <div
            class="np-mini-header"
            :class="{ 'is-visible': ui.nowPlayingMode !== 'cover' }"
          >
            <button
              type="button"
              class="flex items-center gap-3 flex-1 min-w-0 text-left bg-transparent border-0 p-0"
              @click="returnToCover"
            >
              <div ref="miniSlotRef" class="np-mini-slot" aria-hidden="true" />
              <div class="np-mini-meta min-w-0 flex-1">
                <div class="text-[16px] font-semibold text-white truncate">{{ player.currentSong.title }}</div>
                <div class="text-[13px] text-white/65 truncate flex items-center gap-1.5">
                  <span class="truncate">{{ player.currentSong.artist }}</span>
                  <span
                    v-if="player.sleepTimerBadge"
                    class="px-1.5 py-0.5 rounded-full bg-white/15 text-[10px] font-semibold text-white/90 tabular-nums shrink-0 inline-flex items-center gap-0.5"
                  >
                    <Icon :icon="iconMoon" class="w-2.5 h-2.5" />
                    {{ player.sleepTimerBadge }}
                  </span>
                </div>
              </div>
            </button>

            <!-- Coda-Style Frameless Minimal Floating Mini Header -->
            <div
              class="np-mini-actions flex items-center shrink-0"
              :class="ui.nowPlayingMode === 'lyrics' ? 'gap-1' : 'gap-2'"
              data-np-minimal-mini-actions
            >
              <template v-if="ui.nowPlayingMode === 'lyrics'">
                <button
                  v-if="player.lyrics.hasTranslation"
                  type="button"
                  class="np-bare-icon-btn am-tap text-[13px] font-bold"
                  :class="settings.showTranslation ? 'text-white' : 'text-white/48'"
                  aria-label="切换歌词翻译"
                  data-np-mini-trans-btn
                  @click.stop="settings.showTranslation = !settings.showTranslation; echoSystem.haptic('selection')"
                >
                  译
                </button>
                <button
                  v-if="player.lyrics.hasRomanization"
                  type="button"
                  class="np-bare-icon-btn am-tap text-[13px] font-bold"
                  :class="settings.showRomanization ? 'text-white' : 'text-white/48'"
                  aria-label="切换歌词音译或罗马音"
                  data-np-mini-roma-btn
                  @click.stop="settings.showRomanization = !settings.showRomanization; echoSystem.haptic('selection')"
                >
                  音
                </button>
                <button
                  type="button"
                  class="np-bare-icon-btn am-tap"
                  :class="ui.lyricAppearanceOpen ? 'text-white is-active-bare' : 'text-white/76'"
                  aria-label="歌词工具与样式"
                  data-np-mini-lyric-tools-btn
                  @click.stop="toggleLyricsAppearanceDrawer"
                >
                  <Icon :icon="iconAdjustmentsHorizontal" class="w-[18px] h-[18px]" />
                </button>
                <button
                  type="button"
                  class="np-bare-icon-btn am-tap"
                  aria-label="收藏到我喜欢"
                  data-np-mini-fav-btn
                  @click.stop="handleFavoriteButtonClick"
                >
                  <Icon
                    :icon="player.isCurrentFavorite ? iconHeartFilled : iconHeart"
                    class="w-[19px] h-[19px] transition-transform duration-200"
                    :class="player.isCurrentFavorite ? 'text-[#ff375f] scale-108' : 'text-white/82'"
                  />
                </button>
              </template>
              <button
                v-else
                type="button"
                class="np-circle-btn np-glass-chip am-tap"
                aria-label="收藏到我喜欢"
                data-np-mini-fav-btn
                @click.stop="handleFavoriteButtonClick"
              >
                <Icon
                  :icon="player.isCurrentFavorite ? iconHeartFilled : iconHeart"
                  class="w-[19px] h-[19px] transition-transform duration-200"
                  :class="player.isCurrentFavorite ? 'text-[#ff375f] scale-108' : 'text-white/95'"
                />
              </button>
              <button
                type="button"
                class="am-tap"
                :class="ui.nowPlayingMode === 'lyrics' ? 'np-bare-icon-btn text-white/84' : 'np-circle-btn np-glass-chip'"
                aria-label="更多选项与歌词工具"
                data-np-mini-more-btn
                @click="ui.lyricAppearanceOpen = false; ui.openSongActions(player.currentSong)"
              >
                <Icon :icon="iconDots" :class="ui.nowPlayingMode === 'lyrics' ? 'w-[19px] h-[19px]' : 'w-5 h-5'" />
              </button>
            </div>
          </div>

          <!-- PERSISTENT LAYER 1: COVER STAGE -->
          <div
            class="np-pane np-pane-cover np-cover-stage"
            :class="{ 'is-active': ui.nowPlayingMode === 'cover' }"
            @touchstart.passive="onCoverTouchStart"
            @touchmove.passive="onCoverTouchMove"
            @touchend.passive="onCoverTouchEnd"
            @touchcancel.passive="onCoverTouchCancel"
          >
            <div ref="artworkWrapRef" class="np-artwork-wrap">
              <div ref="coverSlotRef" class="np-artwork-slot" aria-hidden="true" />
            </div>

            <button
              v-if="weakNetworkPill"
              type="button"
              data-nowplaying-network-pill
              class="mx-auto mt-1 mb-0.5 px-3 h-7 rounded-full np-glass-chip text-[11.5px] font-semibold text-white/92 inline-flex items-center gap-1.5 border-0 am-tap shrink-0"
              @click.stop="weakNetworkPill.canRetry ? player.retryCurrentPlayback() : undefined"
            >
              <Icon
                :icon="iconRefresh"
                class="w-3.5 h-3.5 shrink-0"
                :class="{ 'animate-spin': !weakNetworkPill.canRetry }"
              />
              <span>{{ weakNetworkPill.text }}</span>
            </button>

            <button
              v-if="settings.showCoverLyricsPreview"
              type="button"
              class="np-cover-lyrics am-tap"
              :class="[
                `is-size-${settings.coverLyricsFontSize}`,
                { 'is-empty': !coverLyricsPreview },
              ]"
              :disabled="!coverLyricsPreview"
              data-np-cover-lyrics
              @click.stop="coverLyricsPreview && toggleMode('lyrics')"
            >
              <div
                class="np-cover-lyrics-line w-full text-center leading-snug truncate transition-colors duration-300"
                :class="[
                  settings.coverLyricsFontSize === 'xlarge'
                    ? 'text-[18px]'
                    : settings.coverLyricsFontSize === 'standard'
                      ? 'text-[14px]'
                      : 'text-[16px]',
                  coverLyricsPreview?.isIntro ? 'text-white/64 font-medium' : 'text-white/95 font-semibold',
                ]"
              >
                {{ coverLyricsPreview?.current || '\u00A0' }}
              </div>
              <div
                class="np-cover-lyrics-sub w-full text-center leading-snug text-white/50 truncate mt-0.5"
                :class="
                  settings.coverLyricsFontSize === 'xlarge'
                    ? 'text-[14.5px]'
                    : settings.coverLyricsFontSize === 'standard'
                      ? 'text-[12px]'
                      : 'text-[13px]'
                "
              >
                {{ coverLyricsPreview?.next || '\u00A0' }}
              </div>
            </button>

            <div class="np-meta-row">
              <div class="min-w-0 flex-1 pr-3">
                <h1 class="text-[22px] font-bold text-white truncate tracking-tight leading-snug m-0">
                  {{ player.currentSong.title }}
                </h1>
                <button
                  type="button"
                  class="mt-0.5 max-w-full inline-flex items-center gap-0.5 bg-transparent border-0 p-0 text-[16px] font-medium text-white/70 active:text-white transition-colors text-left"
                  @click.stop="openCurrentArtist"
                >
                  <span class="truncate">{{ player.currentSong.artist }}</span>
                  <Icon :icon="iconChevronRight" class="w-4 h-4 opacity-55 shrink-0" />
                </button>
              </div>
              <div class="flex items-center gap-2.5 shrink-0">
                <button
                  type="button"
                  class="np-circle-btn np-glass-chip am-tap"
                  aria-label="收藏到我喜欢"
                  @click="handleFavoriteButtonClick"
                >
                  <Icon
                    :icon="player.isCurrentFavorite ? iconHeartFilled : iconHeart"
                    class="w-[21px] h-[21px] transition-transform duration-200"
                    :class="[
                      player.isCurrentFavorite ? 'text-[#ff375f] scale-108' : 'text-white/95',
                      heartPopAnim ? 'is-heart-pop' : '',
                    ]"
                  />
                </button>
                <button
                  type="button"
                  class="np-circle-btn np-glass-chip am-tap"
                  aria-label="更多选项"
                  @click="ui.openSongActions(player.currentSong)"
                >
                  <Icon :icon="iconDots" class="w-[21px] h-[21px] text-white/95" />
                </button>
              </div>
            </div>
          </div>

          <!-- PERSISTENT LAYER 2: 120HZ CANVAS ZERO-FLICKER LYRICS -->
          <div
            class="np-pane np-pane-detail np-pane-lyrics"
            :class="{
              'is-active': ui.nowPlayingMode === 'lyrics',
              'is-immersive': isLyricsImmersive && !ui.lyricAppearanceOpen,
              'is-appearance-open': ui.lyricAppearanceOpen,
            }"
          >
            <KrcLyricsView
              :active="ui.nowPlayingOpen && !isLandscape && ui.nowPlayingMode === 'lyrics' && !hasBlockingOverlaySheet"
              @user-scroll="(dir) => { ui.lyricAppearanceOpen = false; onLyricsUserScroll(dir); }"
              @tap-blank="ui.lyricAppearanceOpen ? (ui.lyricAppearanceOpen = false) : onLyricsTapBlank()"
              @line-seek="ui.lyricAppearanceOpen = false; scheduleLyricsAutoHide()"
            />
          </div>
          <!-- Mobile Bottom Half-Sheet Live-Preview Lyric Appearance Drawer -->
          <LyricAppearancePopover
            v-if="ui.nowPlayingMode === 'lyrics'"
            :open="ui.lyricAppearanceOpen"
            variant="mobile"
            @close="ui.lyricAppearanceOpen = false"
          />

          <!-- PERSISTENT LAYER 3: WINDOWED UP NEXT QUEUE -->
          <div
            class="np-pane np-pane-detail np-pane-queue flex flex-col px-6 pt-[72px]"
            :class="{ 'is-active': ui.nowPlayingMode === 'queue' }"
          >
            <div class="flex items-center justify-between gap-2 mb-3 shrink-0">
              <div class="min-w-0">
                <h2 class="text-[17px] font-bold text-white">{{ t('np.upNext') }}</h2>
                <p class="text-[12px] text-white/55 truncate">
                  {{ t('np.queueMeta', { count: player.queue.length, mode: playModeLabel }) }}
                </p>
              </div>
              <div class="flex items-center gap-1.5 shrink-0">
                <button
                  type="button"
                  class="np-glass-chip px-3 py-1.5 rounded-full text-white text-[12px] font-medium flex items-center gap-1.5 am-tap"
                  @click="player.cyclePlayMode()"
                >
                  <Icon :icon="playModeIcon" class="w-4 h-4" />
                  <span>{{ playModeLabel }}</span>
                </button>
                <button
                  type="button"
                  class="np-glass-chip w-8 h-8 rounded-full text-white/80 flex items-center justify-center am-tap"
                  :aria-label="t('np.clearQueue')"
                  @click="handleClearQueue"
                >
                  <Icon :icon="iconTrash" class="w-4 h-4" />
                </button>
              </div>
            </div>

            <div
              ref="queueScrollRef"
              class="flex-1 am-scroll -mx-2 px-2 space-y-1"
              :class="{ 'is-queue-committing': queueCommitting }"
            >
              <button
                v-if="queueWindow.hasPrev"
                type="button"
                class="w-full py-2 mb-1 rounded-xl bg-white/10 text-white/80 text-[12px] font-semibold border-0 am-tap"
                @click="expandQueuePrev"
              >
                ↑ {{ t('common.loadMore') }} ({{ queueWindow.prevCount }})
              </button>

              <div
                v-for="row in visibleQueueItems"
                :key="row.item.id || `${row.item.hash}-${row.index}`"
                :ref="(el) => setQueueRowEl(row.index, el)"
                class="np-queue-row flex items-center p-2 rounded-xl select-none"
                :class="[
                  row.index === player.currentIndex ? 'bg-white/18' : 'active:bg-white/10',
                  row.index === draggingQueueIndex ? 'is-dragging bg-white/24 shadow-lg' : '',
                ]"
                @touchstart.passive="onQueueRowTouchStart($event, row.index)"
                @contextmenu.prevent
                @click="handleQueueRowClick(row.index)"
              >
                <div class="w-11 h-11 rounded-[9px] overflow-hidden shrink-0 bg-white/10">
                  <img
                    v-if="row.item.coverUrl"
                    :src="row.item.coverUrl"
                    loading="lazy"
                    decoding="async"
                    class="w-full h-full object-cover pointer-events-none"
                    alt=""
                  />
                </div>
                <div class="min-w-0 flex-1 ml-2.5 mr-1">
                  <div
                    class="text-[15px] font-medium truncate"
                    :class="row.index === player.currentIndex ? 'text-white' : 'text-white/90'"
                  >
                    {{ row.item.title }}
                  </div>
                  <div class="text-[13px] text-white/55 truncate">{{ row.item.artist }}</div>
                </div>
                <button
                  v-if="row.index !== player.currentIndex && row.index !== player.currentIndex + 1"
                  type="button"
                  class="w-8 h-8 rounded-full flex items-center justify-center text-white/65 bg-transparent border-0 am-tap shrink-0"
                  :aria-label="t('np.pinNext')"
                  @click.stop="player.moveQueueItemNext(row.index)"
                >
                  <Icon :icon="iconPlayerTrackNext" class="w-4 h-4" />
                </button>
                <button
                  type="button"
                  class="w-8 h-8 rounded-full flex items-center justify-center text-white/50 bg-transparent border-0 am-tap shrink-0"
                  aria-label="Remove"
                  @click.stop="player.removeFromQueue(row.index)"
                >
                  <Icon :icon="iconX" class="w-4 h-4" />
                </button>
                <button
                  type="button"
                  class="np-drag-handle w-9 h-10 -mr-1 rounded-xl flex items-center justify-center text-white/55 bg-transparent border-0 shrink-0"
                  aria-label="拖动调整顺序"
                  data-queue-drag-handle
                  @touchstart.stop.prevent="onQueueGripTouchStart($event, row.index)"
                  @mousedown.stop.prevent="onQueueGripMouseDown($event, row.index)"
                  @click.stop.prevent
                >
                  <Icon :icon="iconGripVertical" class="w-4.5 h-4.5 pointer-events-none" />
                </button>
              </div>

              <button
                v-if="queueWindow.hasNext"
                type="button"
                class="w-full py-2 mt-1 rounded-xl bg-white/10 text-white/80 text-[12px] font-semibold border-0 am-tap"
                @click="expandQueueNext"
              >
                ↓ {{ t('common.loadMore') }} ({{ queueWindow.nextCount }})
              </button>
            </div>
          </div>
        </div>

        <!-- Pure-GPU Floating Overlay Scrubber & Transport Controls (ZERO layout reflow!) -->
        <div
          ref="npControlsSpotlightRef"
          class="np-controls lg-spotlight-surface"
          :class="{
            'is-immersive-hidden': isLyricsImmersive,
            'is-lyrics-backdrop': ui.nowPlayingMode === 'lyrics',
          }"
        >
          <div class="px-1">
            <div
              v-if="player.isCasting && player.castTarget"
              class="relative z-40 flex justify-center"
              style="margin-bottom: -4px;">
              <button
                type="button"
                class="px-2.5 py-0.5 rounded-[7px] bg-white/15 text-white/92 text-[10.5px] font-semibold tracking-wide border-0 inline-flex items-center gap-1 truncate am-tap"
                data-np-cast-badge
                @click.stop="ui.openCastSheet()"
              >
                <Icon :icon="iconCast" class="w-3 h-3 shrink-0 opacity-85" />
                <span class="truncate">
                  {{ player.castPhase === 'connecting' ? '连接中' : '投放中' }} · {{ player.castTarget.name }}
                </span>
              </button>
            </div>
            <div
              class="scrub-hit"
              @pointerdown="onScrubPointerDown"
              @pointermove="onScrubPointerMove"
              @pointerup="finishScrub($event, true)"
              @pointercancel="finishScrub($event, false)"
            >
              <div class="scrub-track" :class="{ 'is-scrubbing': scrubbing }">
                <div v-if="climaxBarStyle" class="scrub-climax" :style="climaxBarStyle" />
                <div
                  class="scrub-fill"
                  :style="{ transform: `scaleX(${progressRatio.toFixed(5)})` }"
                />
              </div>
            </div>
            <div
              class="flex items-center justify-between text-[11px] font-medium tabular-nums mt-0.5 transition-colors gap-2"
              :class="scrubbing ? 'text-white' : 'text-white/58'"
            >
              <span class="shrink-0">{{ fmtTime(displayElapsedMs) }}</span>
              <div class="flex items-center justify-center gap-1.5 min-w-0">
                <button
                  type="button"
                  class="np-audio-badge border-0 inline-flex items-center justify-center truncate am-tap"
                  data-np-audio-pill
                  @click.stop="openAudioEffectSheet"
                >
                  <span class="truncate">{{ whisperAudioBadgeLabel }}</span>
                </button>
                <button
                  v-if="showChorusJump"
                  type="button"
                  class="px-2 py-0.5 rounded-[6px] bg-white/18 text-white/95 text-[10px] font-semibold tracking-wide border-0 inline-flex items-center gap-0.5 am-tap shrink-0"
                  data-np-chorus-jump-btn
                  @click.stop="jumpToChorus"
                >
                  <Icon :icon="iconSparkles" class="w-2.5 h-2.5 shrink-0" />
                  <span>{{ t('np.chorusJump') }}</span>
                </button>
                <span
                  v-if="
                    player.activeSongEffectId !== 'off' ||
                    player.songEffectSwitching ||
                    (plugins.hasKaraokeCapability && (plugins.karaokeState?.enabled || plugins.karaokeState?.switching))
                  "
                  class="px-2 py-0.5 rounded-[6px] bg-white/18 text-white/90 text-[10px] font-semibold tracking-wide inline-flex items-center gap-0.5 shrink-0 pointer-events-none select-none"
                  data-karaoke-status-pill
                >
                  <Icon :icon="iconMicrophone2" class="w-2.5 h-2.5 shrink-0" />
                  <span>
                    {{
                      player.songEffectSwitching || plugins.karaokeState?.switching
                        ? t('karaoke.switching')
                        : player.activeSongEffectLabel ||
                          plugins.karaokeState?.effectLabel ||
                          plugins.karaokeState?.modeLabel ||
                          t('karaoke.modeInstrumental')
                    }}
                  </span>
                </span>
              </div>
              <span class="shrink-0">-{{ fmtTime(displayRemainingMs) }}</span>
            </div>
          </div>

          <div class="np-transport">
            <button
              type="button"
              class="np-skip-btn np-transport-btn np-skip-prev"
              aria-label="上一首"
              @click="player.previous(); scheduleLyricsAutoHide()"
            >
              <Icon :icon="iconPlayerTrackPrevFilled" class="w-9 h-9" />
            </button>
            <button
              type="button"
              class="np-play-btn np-transport-btn"
              :aria-label="player.isPlaying ? '暂停' : '播放'"
              @click="player.togglePlay()"
            >
              <Transition name="np-play-swap" mode="out-in">
                <Icon
                  :key="player.isPlaying ? 'pause' : 'play'"
                  :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
                  class="w-12 h-12"
                />
              </Transition>
            </button>
            <button
              type="button"
              class="np-skip-btn np-transport-btn np-skip-next"
              aria-label="下一首"
              @click="player.next(); scheduleLyricsAutoHide()"
            >
              <Icon :icon="iconPlayerTrackNextFilled" class="w-9 h-9" />
            </button>
          </div>

          <!-- Apple Music Minimal 3-Icon Footer Dock: Lyrics | Connect/Audio | Queue -->
          <div class="np-footer-bar">
            <button
              type="button"
              class="np-tool-btn am-tap"
              :class="{ 'is-on': ui.nowPlayingMode === 'lyrics' }"
              aria-label="Lyrics"
              @click="toggleMode('lyrics')"
            >
              <Icon :icon="iconMessageQuote" class="w-6 h-6" />
            </button>

            <button
              type="button"
              class="np-tool-btn relative am-tap"
              :class="{ 'is-on': Boolean(ui.commentsSheetSong) }"
              :aria-label="t('np.comments')"
              data-np-comments-btn
              @click="ui.openSongComments(player.currentSong, 'comments')"
            >
              <Icon :icon="iconMessageCircle" class="w-6 h-6" />
              <span
                v-if="commentBadgeText"
                class="np-comment-count-badge"
                data-np-comment-badge
              >
                {{ commentBadgeText }}
              </span>
            </button>

            <button
              v-if="plugins.hasDeviceConnectCapability || player.isCasting || isIosAirPlayAvailable"
              type="button"
              class="np-tool-btn relative am-tap"
              :class="{
                'is-on': ui.connectSheetOpen || ui.castSheetOpen || player.isCasting,
                'text-white': (connect.hasLivePeers || player.isCasting) && !ui.connectSheetOpen && !ui.castSheetOpen,
              }"
              :aria-label="player.isCasting ? '正在投屏投放' : plugins.hasDeviceConnectCapability ? '弥音接力 / 输出' : 'AirPlay 音频输出'"
              data-np-connect-btn
              @click="handleFooterConnectAction"
            >
              <Icon :icon="player.isCasting ? iconCast : iconDevices" class="w-6 h-6" />
              <span
                v-if="connect.hasLivePeers || player.isCasting"
                class="absolute top-1.5 right-1.5 w-2 h-2 rounded-full bg-[#34c759] ring-1 ring-black/35"
              />
            </button>

            <button
              v-for="act in plugins.playerFooterActions"
              :key="`${act.pluginId}:${act.id}`"
              type="button"
              class="np-tool-btn relative am-tap"
              :aria-label="act.label"
              data-plugin-footer-action
              :data-plugin-id="act.pluginId"
              :data-unblock-quick-btn="act.pluginId === 'melune-smart-unblock' ? '' : undefined"
              @click="onTapPluginFooterAction(act)"
            >
              <Icon :icon="pluginFooterIconFor(act.icon)" class="w-6 h-6" />
              <span
                v-if="act.active"
                class="absolute bottom-0.5 w-1 h-1 rounded-full bg-white"
              />
            </button>

            <button
              type="button"
              class="np-tool-btn am-tap"
              :class="{ 'is-on': ui.nowPlayingMode === 'queue' }"
              aria-label="Up Next"
              @click="toggleMode('queue')"
            >
              <Icon :icon="iconPlaylist" class="w-6 h-6" />
            </button>
          </div>
        </div>
        </div>

        <!-- ==================== TABLET LANDSCAPE APPLE MUSIC DUAL-COLUMN STAGE ==================== -->
        <div v-else class="np-tablet-split" data-tablet-split-stage>
          <!-- Top Dismiss Handle & Optional Folia Shortcuts -->
          <div
            class="np-handle-area"
            @click="ui.nowPlayingOpen = false"
            @touchstart.passive="onHandleTouchStart"
            @touchmove.passive="onHandleTouchMove"
            @touchend.passive="onHandleTouchEnd"
          >
            <button
              v-if="plugins.hasPortraitCoverWall && plugins.isPlayerShortcutVisible('melune-folia')"
              type="button"
              class="np-portrait-wall-trigger np-glass-chip am-tap"
              aria-label="竖版封面视界"
              @click.stop="ui.openPortraitCoverWall('queue')"
            >
              <Icon :icon="iconLayoutGrid" class="w-4 h-4 text-white/92" />
            </button>
            <div class="np-handle" />
            <button
              v-if="plugins.hasLandscapeCapability && plugins.isPlayerShortcutVisible('melune-folia')"
              type="button"
              class="np-landscape-trigger np-glass-chip am-tap"
              :aria-label="t('np.enterLandscape')"
              data-enter-landscape-btn
              @click.stop="enterLandscapeMode"
            >
              <Icon :icon="iconDeviceMobileRotated" class="w-4 h-4 text-white/92" />
            </button>
          </div>

          <div class="np-tablet-body">
            <!-- LEFT COLUMN: Artwork + Track Meta + Scrubber + Transport + Actions -->
            <div class="np-tablet-left">
              <!-- Intrinsic 1:1 Cover Artwork (Chromium 80+ safe padding-top square, zero aspect-ratio) -->
              <div class="np-tablet-art-shell" @click="onTabletCoverTap">
                <div class="np-tablet-art-box" :class="{ 'is-paused-depth': !player.isPlaying }">
                  <img
                    v-if="displayedCoverUrl"
                    :src="displayedCoverUrl"
                    decoding="async"
                    :alt="player.currentSong.title"
                    class="art-layer w-full h-full object-cover"
                  />
                  <div
                    v-else
                    class="art-layer w-full h-full flex items-center justify-center bg-white/10 text-white/40"
                  >
                    <Icon :icon="iconMusic" class="w-16 h-16" />
                  </div>
                  <Transition name="heart-pop">
                    <div v-if="heartBurst" class="heart-burst-overlay">
                      <Icon :icon="iconHeartFilled" class="w-16 h-16 text-[#ff375f] drop-shadow-2xl" />
                    </div>
                  </Transition>
                </div>
              </div>

              <!-- Optional Weak-Network Pill -->
              <button
                v-if="weakNetworkPill"
                type="button"
                class="mx-auto px-3 h-7 rounded-full np-glass-chip text-[11.5px] font-semibold text-white/92 inline-flex items-center gap-1.5 border-0 am-tap"
                @click.stop="weakNetworkPill.canRetry ? player.retryCurrentPlayback() : undefined"
              >
                <Icon
                  :icon="iconRefresh"
                  class="w-3.5 h-3.5 shrink-0"
                  :class="{ 'animate-spin': !weakNetworkPill.canRetry }"
                />
                <span>{{ weakNetworkPill.text }}</span>
              </button>

              <!-- Title / Artist / Quick Buttons -->
              <div class="flex items-center justify-between gap-2">
                <div class="min-w-0 flex-1">
                  <h1 class="text-[20px] font-bold text-white truncate tracking-tight leading-snug m-0">
                    {{ player.currentSong.title }}
                  </h1>
                  <button
                    type="button"
                    class="mt-0.5 max-w-full inline-flex items-center gap-0.5 bg-transparent border-0 p-0 text-[15px] text-white/70 active:text-white transition-colors text-left"
                    @click.stop="openCurrentArtist"
                  >
                    <span class="truncate">{{ player.currentSong.artist }}</span>
                    <Icon :icon="iconChevronRight" class="w-4 h-4 opacity-60 shrink-0" />
                  </button>
                </div>
                <div class="flex items-center gap-1.5 shrink-0">
                  <button
                    type="button"
                    class="np-circle-btn np-glass-chip am-tap"
                    :class="player.playMode !== 'sequence' ? 'am-accent-text' : 'text-white/90'"
                    :aria-label="playModeLabel"
                    @click.stop="handlePortraitCyclePlayMode"
                  >
                    <Icon :icon="playModeIcon" class="w-[18px] h-[18px]" />
                  </button>
                  <button
                    type="button"
                    class="np-circle-btn np-glass-chip am-tap"
                    aria-label="收藏到我喜欢"
                    @click="handleFavoriteButtonClick"
                  >
                    <Icon
                      :icon="player.isCurrentFavorite ? iconHeartFilled : iconHeart"
                      class="w-[20px] h-[20px]"
                      :class="[
                        player.isCurrentFavorite ? 'text-[#ff375f]' : 'text-white/95',
                        heartPopAnim ? 'is-heart-pop' : '',
                      ]"
                    />
                  </button>
                  <button
                    type="button"
                    class="np-circle-btn np-glass-chip am-tap"
                    aria-label="更多选项"
                    @click="ui.openSongActions(player.currentSong)"
                  >
                    <Icon :icon="iconDots" class="w-[20px] h-[20px] text-white/95" />
                  </button>
                </div>
              </div>

              <!-- Scrubber -->
              <div class="w-full">
                <div
                  v-if="player.isCasting && player.castTarget"
                  class="relative z-40 flex justify-center"
                  style="margin-bottom: -4px;"
                >
                  <button
                    type="button"
                    class="px-2 py-0.5 rounded-[6px] bg-white/14 text-white/90 text-[10px] font-semibold tracking-wide border-0 inline-flex items-center gap-1 truncate am-tap"
                    data-np-cast-badge
                    @click.stop="ui.openCastSheet()"
                  >
                    <Icon :icon="iconCast" class="w-2.5 h-2.5 shrink-0" />
                    <span class="truncate">
                      {{ player.castPhase === 'connecting' ? '连接中' : '投放中' }} · {{ player.castTarget.name }}
                    </span>
                  </button>
                </div>
                <div
                  class="scrub-hit"
                  @pointerdown="onScrubPointerDown"
                  @pointermove="onScrubPointerMove"
                  @pointerup="finishScrub($event, true)"
                  @pointercancel="finishScrub($event, false)"
                >
                  <div class="scrub-track" :class="{ 'is-scrubbing': scrubbing }">
                    <div v-if="climaxBarStyle" class="scrub-climax" :style="climaxBarStyle" />
                    <div class="scrub-fill" :style="{ width: `${progressRatio * 100}%` }" />
                  </div>
                </div>
                <div
                  class="flex items-center justify-between text-[11px] font-medium tabular-nums mt-0.5 gap-2"
                  :class="scrubbing ? 'text-white' : 'text-white/58'"
                >
                  <span>{{ fmtTime(displayElapsedMs) }}</span>
                  <div class="flex items-center justify-center gap-1.5 min-w-0">
                    <button
                      v-if="player.sourceTag"
                      type="button"
                      class="px-2 py-0.5 rounded-[6px] bg-white/14 text-white/90 text-[10px] font-semibold tracking-wide border-0 truncate am-tap"
                      @click.stop="openAudioEffectSheet"
                    >
                      {{ player.sourceTag }}
                    </button>
                    <button
                      v-if="showChorusJump"
                      type="button"
                      class="px-2 py-0.5 rounded-[6px] bg-white/18 text-white/95 text-[10px] font-semibold tracking-wide border-0 inline-flex items-center gap-0.5 am-tap shrink-0"
                      @click.stop="jumpToChorus"
                    >
                      <Icon :icon="iconSparkles" class="w-2.5 h-2.5" />
                      <span>{{ t('np.chorusJump') }}</span>
                    </button>
                  </div>
                  <span>-{{ fmtTime(displayRemainingMs) }}</span>
                </div>
              </div>

              <!-- Transport Controls -->
              <div class="np-transport !my-1">
                <button type="button" class="np-skip-btn np-transport-btn np-skip-prev" aria-label="上一首" @click="player.previous()">
                  <Icon :icon="iconPlayerTrackPrevFilled" class="w-8 h-8" />
                </button>
                <button
                  type="button"
                  class="np-play-btn np-transport-btn"
                  :aria-label="player.isPlaying ? '暂停' : '播放'"
                  @click="player.togglePlay()"
                >
                  <Transition name="np-play-swap" mode="out-in">
                    <Icon
                      :key="player.isPlaying ? 'pause' : 'play'"
                      :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
                      class="w-11 h-11"
                    />
                  </Transition>
                </button>
                <button type="button" class="np-skip-btn np-transport-btn np-skip-next" aria-label="下一首" @click="player.next()">
                  <Icon :icon="iconPlayerTrackNextFilled" class="w-8 h-8" />
                </button>
              </div>

              <!-- Tablet Footer Tools (Right column owns Lyrics/Queue switcher — zero duplicate buttons!) -->
              <div class="np-footer-bar">
                <button
                  type="button"
                  class="np-tool-btn am-tap"
                  :aria-label="t('np.comments')"
                  @click="ui.openSongComments(player.currentSong, 'comments')"
                >
                  <Icon :icon="iconMessageCircle" class="w-5.5 h-5.5" />
                </button>
                <button
                  type="button"
                  class="np-tool-btn relative am-tap"
                  :aria-label="t('audio.sheetTitle')"
                  @click="openAudioEffectSheet"
                >
                  <Icon :icon="iconAdjustments" class="w-5.5 h-5.5" />
                </button>
                <button
                  v-if="dlnaSupported"
                  type="button"
                  class="np-tool-btn relative am-tap"
                  :class="{ 'is-on': ui.castSheetOpen || player.isCasting }"
                  aria-label="投放至设备"
                  data-np-cast-btn
                  @click="ui.openCastSheet()"
                >
                  <Icon :icon="iconCast" class="w-5.5 h-5.5" />
                  <span
                    v-if="player.isCasting"
                    class="absolute top-1.5 right-1.5 w-2 h-2 rounded-full bg-[#34c759] ring-1 ring-black/35"
                  />
                </button>
                <button
                  v-if="plugins.hasDeviceConnectCapability"
                  type="button"
                  class="np-tool-btn relative am-tap"
                  :class="{ 'is-on': ui.connectSheetOpen, 'text-white': connect.hasLivePeers && !ui.connectSheetOpen }"
                  aria-label="弥音接力"
                  @click="ui.openConnectSheet()"
                >
                  <Icon :icon="iconDevices" class="w-5.5 h-5.5" />
                  <span
                    v-if="connect.hasLivePeers"
                    class="absolute top-1.5 right-1.5 w-2 h-2 rounded-full bg-[#34c759] ring-1 ring-black/35"
                  />
                </button>
                <button
                  v-for="act in plugins.playerFooterActions"
                  :key="`tab-${act.pluginId}:${act.id}`"
                  type="button"
                  class="np-tool-btn relative am-tap"
                  :aria-label="act.label"
                  @click="onTapPluginFooterAction(act)"
                >
                  <Icon :icon="pluginFooterIconFor(act.icon)" class="w-5.5 h-5.5" />
                  <span v-if="act.active" class="absolute bottom-0.5 w-1 h-1 rounded-full bg-white" />
                </button>
              </div>
            </div>

            <!-- RIGHT COLUMN: Persistent Live 120Hz Lyrics / Up Next Queue Stage -->
            <div class="np-tablet-right">
              <div class="flex items-center justify-between gap-3 px-4 pt-3 pb-2 shrink-0">
                <div class="inline-flex items-center gap-1 p-1 rounded-full bg-white/12 border border-white/14">
                  <button
                    type="button"
                    class="h-7.5 px-3.5 rounded-full text-[12.5px] font-semibold border-0 transition-colors am-tap"
                    :class="tabletRightTab === 'lyrics' ? 'bg-white text-[#101420] shadow-xs' : 'bg-transparent text-white/75'"
                    @click="echoSystem.haptic('selection'); tabletRightTab = 'lyrics'"
                  >
                    {{ t('np.lyrics') }}
                  </button>
                  <button
                    type="button"
                    class="h-7.5 px-3.5 rounded-full text-[12.5px] font-semibold border-0 transition-colors am-tap"
                    :class="tabletRightTab === 'queue' ? 'bg-white text-[#101420] shadow-xs' : 'bg-transparent text-white/75'"
                    @click="echoSystem.haptic('selection'); tabletRightTab = 'queue'"
                  >
                    {{ t('np.upNext') }} ({{ player.queue.length }})
                  </button>
                </div>

                <div class="flex items-center gap-1.5 shrink-0">
                  <button
                    v-if="player.sleepTimerBadge"
                    type="button"
                    class="h-7.5 px-2.5 rounded-full np-glass-chip text-[11px] font-semibold text-white/92 inline-flex items-center gap-1 am-tap"
                    @click="ui.openSongActions(player.currentSong)"
                  >
                    <Icon :icon="iconMoon" class="w-3.5 h-3.5" />
                    <span class="tabular-nums">{{ player.sleepTimerBadge }}</span>
                  </button>
                  <template v-if="tabletRightTab === 'lyrics'">
                    <button
                      type="button"
                      class="np-circle-btn np-glass-chip am-tap"
                      :aria-label="t('song.poster')"
                      @click="ui.lyricPosterSong = player.currentSong"
                    >
                      <Icon :icon="iconPhoto" class="w-4.5 h-4.5" />
                    </button>
                    <button
                      v-if="player.lyrics.hasRomanization"
                      type="button"
                      class="np-circle-btn np-glass-chip am-tap text-[12px] font-bold"
                      :class="{ '!bg-white/30 !text-white': settings.showRomanization }"
                      aria-label="切换音译或罗马音"
                      @click="settings.showRomanization = !settings.showRomanization; echoSystem.haptic('selection')"
                    >
                      音
                    </button>
                    <button
                      v-if="player.lyrics.hasTranslation"
                      type="button"
                      class="np-circle-btn np-glass-chip am-tap"
                      :class="{ '!bg-white/30 !text-white': settings.showTranslation }"
                      aria-label="Toggle translation"
                      @click="settings.showTranslation = !settings.showTranslation; echoSystem.haptic('selection')"
                    >
                      <Icon :icon="iconLanguage" class="w-4.5 h-4.5" />
                    </button>
                  </template>
                  <template v-else>
                    <button
                      type="button"
                      class="np-glass-chip px-3 py-1.5 rounded-full text-white text-[12px] font-medium flex items-center gap-1.5 am-tap"
                      @click="player.cyclePlayMode()"
                    >
                      <Icon :icon="playModeIcon" class="w-4 h-4" />
                      <span>{{ playModeLabel }}</span>
                    </button>
                    <button
                      type="button"
                      class="np-glass-chip w-8 h-8 rounded-full text-white/80 flex items-center justify-center am-tap"
                      :aria-label="t('np.clearQueue')"
                      @click="handleClearQueue"
                    >
                      <Icon :icon="iconTrash" class="w-4 h-4" />
                    </button>
                  </template>
                </div>
              </div>

              <div class="flex-1 min-h-0 relative overflow-hidden">
                <KrcLyricsView
                  v-if="tabletRightTab === 'lyrics'"
                  :active="ui.nowPlayingOpen && !isLandscape && isTabletLandscapeSplit && tabletRightTab === 'lyrics' && !hasBlockingOverlaySheet"
                />

                <div v-else class="h-full am-scroll px-4 pb-4 space-y-1">
                  <button
                    v-if="queueWindow.hasPrev"
                    type="button"
                    class="w-full py-2 mb-1 rounded-xl bg-white/10 text-white/80 text-[12px] font-semibold border-0 am-tap"
                    @click="expandQueuePrev"
                  >
                    ↑ {{ t('common.loadMore') }} ({{ queueWindow.prevCount }})
                  </button>

                  <div
                    v-for="row in visibleQueueItems"
                    :key="`tab-q-${row.item.id || row.item.hash}-${row.index}`"
                    class="np-queue-row flex items-center p-2 rounded-xl select-none cursor-pointer"
                    :class="row.index === player.currentIndex ? 'bg-white/18' : 'active:bg-white/10'"
                    @click="handleQueueRowClick(row.index)"
                  >
                    <div class="w-11 h-11 rounded-[9px] overflow-hidden shrink-0 bg-white/10">
                      <img
                        v-if="row.item.coverUrl"
                        :src="row.item.coverUrl"
                        loading="lazy"
                        decoding="async"
                        class="w-full h-full object-cover pointer-events-none"
                        alt=""
                      />
                    </div>
                    <div class="min-w-0 flex-1 ml-2.5 mr-1">
                      <div
                        class="text-[15px] font-medium truncate"
                        :class="row.index === player.currentIndex ? 'text-white' : 'text-white/90'"
                      >
                        {{ row.item.title }}
                      </div>
                      <div class="text-[13px] text-white/55 truncate">{{ row.item.artist }}</div>
                    </div>
                    <button
                      v-if="row.index !== player.currentIndex && row.index !== player.currentIndex + 1"
                      type="button"
                      class="w-8 h-8 rounded-full flex items-center justify-center text-white/65 bg-transparent border-0 am-tap shrink-0"
                      :aria-label="t('np.pinNext')"
                      @click.stop="player.moveQueueItemNext(row.index)"
                    >
                      <Icon :icon="iconPlayerTrackNext" class="w-4 h-4" />
                    </button>
                    <button
                      type="button"
                      class="w-8 h-8 rounded-full flex items-center justify-center text-white/50 bg-transparent border-0 am-tap shrink-0"
                      aria-label="Remove"
                      @click.stop="player.removeFromQueue(row.index)"
                    >
                      <Icon :icon="iconX" class="w-4 h-4" />
                    </button>
                  </div>

                  <button
                    v-if="queueWindow.hasNext"
                    type="button"
                    class="w-full py-2 mt-1 rounded-xl bg-white/10 text-white/80 text-[12px] font-semibold border-0 am-tap"
                    @click="expandQueueNext"
                  >
                    ↓ {{ t('common.loadMore') }} ({{ queueWindow.nextCount }})
                  </button>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
      <!-- Issue #117: Portrait Cover Long-Press High-Res Artwork Lightbox & Save to Gallery -->
      <Teleport to="body">
        <Transition name="lg-dialog" appear>
          <div
            v-if="coverPreviewOpen && player.currentSong"
            class="fixed inset-0 z-[260] bg-black/84 flex flex-col items-center justify-center p-6 select-none"
            data-np-cover-preview-modal
            @click="coverPreviewOpen = false"
          >
            <div class="w-full max-w-[340px] flex flex-col items-center gap-5" @click.stop>
              <div class="w-full aspect-square rounded-[24px] overflow-hidden shadow-2xl border border-white/18 bg-white/8">
                <img
                  v-if="displayedCoverUrl || player.currentSong.coverUrl"
                  :src="displayedCoverUrl || player.currentSong.coverUrl"
                  alt=""
                  class="w-full h-full object-cover"
                />
              </div>

              <div class="text-center space-y-1 max-w-full px-2">
                <div class="text-[18px] font-bold text-white truncate">{{ player.currentSong.title }}</div>
                <div class="text-[13.5px] text-white/68 truncate">
                  {{ player.currentSong.artist }}
                  <span v-if="player.currentSong.album"> · {{ player.currentSong.album }}</span>
                </div>
              </div>

              <div class="flex items-center gap-3 w-full">
                <button
                  type="button"
                  class="flex-1 h-11 rounded-full bg-white text-[#101420] text-[14px] font-bold border-0 inline-flex items-center justify-center gap-1.5 shadow-lg am-tap disabled:opacity-60"
                  :disabled="savingCoverImage"
                  data-np-save-cover-btn
                  @click="savePreviewCoverToGallery"
                >
                  <Icon :icon="iconDownload" class="w-4.5 h-4.5" />
                  <span>{{ savingCoverImage ? '正在保存…' : '保存高清封面' }}</span>
                </button>
                <button
                  type="button"
                  class="w-11 h-11 rounded-full bg-white/14 border border-white/18 text-white flex items-center justify-center am-tap shrink-0"
                  aria-label="关闭封面预览"
                  @click="coverPreviewOpen = false"
                >
                  <Icon :icon="iconX" class="w-5 h-5" />
                </button>
              </div>
            </div>
          </div>
        </Transition>
      </Teleport>
    </div>
  </Transition>
</template>

<style scoped>
.np-overlay {
  position: fixed;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 60;
  display: flex;
  flex-direction: column;
  overflow: hidden;
  color: #ffffff;
  transition: transform 380ms var(--spring-ease);
  will-change: transform;
}

.np-overlay.is-dragging {
  transition: none;
}

.np-rot-stage {
  position: relative;
  z-index: 1;
  width: 100%;
  height: 100%;
  opacity: 1;
  transform-origin: center center;
  transition:
    opacity 240ms ease-out,
    transform 290ms var(--spring-ease);
}

.np-rot-stage.is-rot-fading-out {
  opacity: 0;
  transform: scale3d(0.972, 0.972, 1);
  transition:
    opacity 110ms ease-out,
    transform 120ms ease-out;
  pointer-events: none;
}

.np-rot-stage.is-rot-hidden,
.np-rot-stage.is-rot-revealing {
  opacity: 0;
  transform: scale3d(0.962, 0.962, 1);
  transition: none;
  pointer-events: none;
}

.np-content {
  position: relative;
  z-index: 1;
  display: flex;
  flex-direction: column;
  height: 100%;
  padding-top: calc(var(--safe-top) + 6px);
}

.np-handle-area {
  position: relative;
  height: 36px;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  cursor: pointer;
}

.np-handle-sleep-pill {
  height: 28px;
  line-height: 1;
}

.np-landscape-trigger,
.np-portrait-wall-trigger {
  position: absolute;
  top: 50%;
  transform: translateY(-50%);
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: flex;
  align-items: center;
  justify-content: center;
  color: #ffffff;
}

.np-portrait-wall-trigger {
  left: 22px;
}

.np-landscape-trigger {
  right: 22px;
}

.np-handle {
  width: 40px;
  height: 5px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.38);
}

.np-glass-chip {
  background: var(--lg-fluid-btn-bg);
  -webkit-backdrop-filter: blur(var(--lg-blur, 22px)) saturate(var(--lg-sat, 180%));
  backdrop-filter: blur(var(--lg-blur, 22px)) saturate(var(--lg-sat, 180%));
  box-shadow: var(--lg-fluid-btn-shadow);
  border: 0.5px solid var(--lg-fluid-btn-border);
}

.np-glass-chip-active {
  background: rgba(255, 255, 255, 0.28);
  border-color: rgba(255, 255, 255, 0.36);
}

.np-glass-chip-lit {
  background: rgba(255, 255, 255, 0.92);
  border-color: rgba(255, 255, 255, 0.96);
  color: #101420;
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.24);
}

.np-stage-host {
  position: relative;
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

/* 3 Permanent Ring Artwork Slots: outer static rect box + inner direct-DOM GPU card */
.np-ring-slot-box {
  position: absolute;
  pointer-events: none;
}

.np-shared-artwork {
  position: relative;
  width: 100%;
  height: 100%;
  border-radius: 22px;
  overflow: hidden;
  background: rgba(255, 255, 255, 0.08);
  transform-origin: center center;
  box-shadow:
    0 28px 68px rgba(0, 0, 0, 0.54),
    0 10px 26px rgba(0, 0, 0, 0.32),
    0 0 0 0.5px rgba(255, 255, 255, 0.14);
  transition: none;
  will-change: transform, opacity;
  backface-visibility: hidden;
  cursor: pointer;
  -webkit-touch-callout: none;
  -webkit-user-select: none;
  user-select: none;
}

.np-shared-artwork img {
  -webkit-touch-callout: none;
  -webkit-user-select: none;
  user-select: none;
  pointer-events: none;
}

.np-shared-artwork.is-center-slot:not(.is-ring-locked) {
  transition:
    transform 440ms var(--spring-ease),
    opacity 220ms ease,
    box-shadow 440ms var(--spring-ease);
}

.np-shared-artwork.is-ring-locked,
.np-shared-artwork:not(.is-center-slot) {
  transition: none !important;
}

.np-shared-artwork.is-paused-depth {
  box-shadow:
    0 8px 20px rgba(0, 0, 0, 0.28),
    0 2px 6px rgba(0, 0, 0, 0.18),
    0 0 0 0.5px rgba(255, 255, 255, 0.08);
}

.np-mini-header {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  height: 64px;
  z-index: 20;
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 6px 20px 8px;
  opacity: 0;
  visibility: hidden;
  pointer-events: none;
  transition:
    opacity 200ms ease,
    visibility 0s linear 220ms;
  will-change: opacity;
}

.np-mini-header.is-visible {
  opacity: 1;
  visibility: visible;
  pointer-events: auto;
  transition:
    opacity 240ms ease 40ms,
    visibility 0s linear 0s;
}

.np-mini-slot {
  width: 48px;
  height: 48px;
  flex-shrink: 0;
  pointer-events: none;
}

.np-mini-meta {
  transform: translate3d(0, 10px, 0);
  transition: transform 340ms var(--spring-ease);
  will-change: transform;
}

.np-mini-header.is-visible .np-mini-meta {
  transform: translate3d(0, 0, 0);
}

.np-mini-actions {
  transform: translate3d(10px, 0, 0);
  opacity: 0;
  transition:
    transform 320ms var(--spring-ease),
    opacity 220ms ease;
  will-change: transform, opacity;
}

.np-mini-header.is-visible .np-mini-actions {
  transform: translate3d(0, 0, 0);
  opacity: 1;
  transition-delay: 60ms;
}

.np-pane {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  opacity: 0;
  visibility: hidden;
  pointer-events: none;
  backface-visibility: hidden;
  transition:
    opacity 220ms ease,
    transform 360ms var(--spring-ease),
    visibility 0s linear 360ms;
}

.np-pane-cover {
  transform: none;
}

.np-pane-cover .np-cover-lyrics,
.np-pane-cover .np-meta-row {
  opacity: 0;
  transform: translate3d(0, 10px, 0);
  transition:
    opacity 220ms ease,
    transform 360ms var(--spring-ease);
}

.np-pane-cover.is-active .np-cover-lyrics,
.np-pane-cover.is-active .np-meta-row {
  opacity: 1;
  transform: translate3d(0, 0, 0);
  transition-delay: 40ms;
}

.np-pane-detail {
  padding-top: 64px;
  transform: translate3d(0, 14px, 0);
}

.np-pane-lyrics {
  padding-top: 68px;
  padding-bottom: calc(var(--safe-bottom) + 198px);
  /* Edge vertical feathering is handled per-line inside renderLyricCanvas() (ZERO CSS mask-image FBO,
   * eliminating the Android WebView Skia GPU surface eviction bug that permanently blanked lyrics until restart!) */
  transition: padding-bottom 260ms cubic-bezier(0.22, 1, 0.36, 1);
}

.np-pane-lyrics.is-immersive {
  padding-bottom: calc(var(--safe-bottom) + 28px);
}

.np-pane-lyrics.is-appearance-open {
  padding-bottom: calc(var(--safe-bottom) + 34vh);
}

.np-pane-queue {
  padding-bottom: calc(var(--safe-bottom) + 188px);
}

.np-pane.is-active {
  z-index: 6;
  opacity: 1;
  visibility: visible;
  pointer-events: auto;
  transform: translate3d(0, 0, 0);
  transition:
    opacity 220ms ease 20ms,
    transform 360ms var(--spring-ease),
    visibility 0s linear 0s;
}

.np-cover-stage {
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 18px;
  padding: 8px 28px calc(var(--safe-bottom) + 196px);
}

.np-artwork-wrap {
  flex: 1 1 0;
  min-height: 0;
  width: 100%;
  max-height: min(79vw, 336px);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 0;
  overflow: hidden;
}

.np-artwork-slot {
  width: min(79vw, 336px);
  height: min(79vw, 336px);
  max-height: 100%;
  max-width: 100%;
  aspect-ratio: 1;
  pointer-events: none;
}

.art-layer {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
}

.np-cover-lyrics {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  width: 100%;
  min-height: 44px;
  text-align: center;
  background: transparent;
  border: 0;
  padding: 2px 8px 0;
  margin-top: 0;
  flex-shrink: 0;
  transition:
    opacity 220ms ease,
    transform 360ms var(--spring-ease);
}

.np-cover-lyrics-line,
.np-cover-lyrics-sub {
  width: 100%;
  text-align: center;
}

.np-cover-lyrics.is-size-standard {
  min-height: 40px;
}

.np-cover-lyrics.is-size-large {
  min-height: 44px;
}

.np-cover-lyrics.is-size-xlarge {
  min-height: 50px;
}

.np-pane-cover.is-active .np-cover-lyrics.is-empty,
.np-cover-lyrics.is-empty {
  opacity: 0;
  pointer-events: none;
}

.np-queue-row {
  contain: layout style;
}

.heart-burst-overlay {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 5;
  display: flex;
  align-items: center;
  justify-content: center;
  background: rgba(0, 0, 0, 0.16);
  pointer-events: none;
}

.heart-pop-enter-active {
  animation: heart-pop-kf 560ms var(--spring-bounce);
}
.heart-pop-leave-active {
  transition: opacity 180ms ease;
}
.heart-pop-leave-to {
  opacity: 0;
}
@keyframes heart-pop-kf {
  0% { opacity: 0; transform: scale(0.45); }
  45% { opacity: 1; transform: scale(1.14); }
  100% { opacity: 0.96; transform: scale(1); }
}

.np-meta-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-top: 12px;
}

.np-circle-btn {
  width: 38px;
  height: 38px;
  border-radius: 50%;
  color: rgba(255, 255, 255, 0.92);
  display: flex;
  align-items: center;
  justify-content: center;
}

.np-mini-circle-btn {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  color: rgba(255, 255, 255, 0.92);
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.np-bare-icon-btn {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  border: 0;
  background: transparent;
  color: rgba(255, 255, 255, 0.86);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  transition: background-color 180ms ease, color 180ms ease, transform 180ms var(--spring-ease);
}

.np-bare-icon-btn.is-active-bare {
  background: rgba(255, 255, 255, 0.22);
  color: #ffffff;
}

.np-controls {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  z-index: 25;
  padding: 8px 28px calc(var(--safe-bottom) + 14px);
  opacity: 1;
  transform: translate3d(0, 0, 0);
  transition:
    opacity 260ms ease,
    transform 360ms var(--spring-ease),
    background 260ms ease;
}

.np-controls.is-lyrics-backdrop {
  padding-top: 24px;
  background: linear-gradient(
    180deg,
    rgba(10, 12, 20, 0) 0%,
    rgba(10, 12, 20, 0.48) 32%,
    rgba(10, 12, 20, 0.78) 100%
  );
}

.np-controls.is-immersive-hidden {
  opacity: 0;
  transform: translate3d(0, 100%, 0);
  pointer-events: none;
}

.scrub-hit {
  position: relative;
  z-index: 30;
  padding: 14px 0 8px;
  cursor: pointer;
  touch-action: none;
  user-select: none;
}

.scrub-track {
  position: relative;
  height: 5px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.25);
  overflow: hidden;
  transition: height 180ms var(--spring-ease);
}

.scrub-climax {
  position: absolute;
  top: 0;
  bottom: 0;
  background: linear-gradient(90deg, rgba(166, 204, 255, 0.32), rgba(255, 255, 255, 0.56), rgba(166, 204, 255, 0.32));
  border-radius: 999px;
  pointer-events: none;
}

.scrub-track.is-scrubbing {
  height: 10px;
}

.scrub-fill {
  position: relative;
  z-index: 1;
  width: 100%;
  height: 100%;
  background: rgba(255, 255, 255, 0.94);
  border-radius: 999px;
  transform-origin: left center;
  will-change: transform;
}

.np-comment-count-badge {
  position: absolute;
  top: 2px;
  right: -2px;
  min-width: 16px;
  height: 14px;
  padding: 0 4px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.22);
  border: 0.5px solid rgba(255, 255, 255, 0.26);
  color: #ffffff;
  font-size: 9px;
  font-weight: 700;
  line-height: 13px;
  text-align: center;
  font-variant-numeric: tabular-nums;
  pointer-events: none;
}

.np-audio-badge {
  padding: 2px 9px;
  border-radius: 6px;
  background: rgba(255, 255, 255, 0.11);
  box-shadow: inset 0 0 0 0.5px rgba(255, 255, 255, 0.12);
  color: rgba(255, 255, 255, 0.78);
  font-size: 10px;
  font-weight: 600;
  letter-spacing: 0.03em;
  line-height: 1.4;
  max-width: 168px;
}

.np-transport {
  display: flex;
  align-items: center;
  justify-content: space-evenly;
  margin: 12px 0 10px;
}

.np-skip-btn,
.np-play-btn {
  border: 0;
  background: transparent;
  color: #ffffff;
  width: 56px;
  height: 56px;
  border-radius: 50%;
  display: flex;
  align-items: center;
  justify-content: center;
}

.np-transport-btn {
  transition:
    transform 220ms var(--spring-pop),
    opacity 160ms ease;
}

.np-play-btn:active {
  transform: scale(0.86);
  opacity: 0.88;
}

.np-skip-prev:active {
  transform: translate3d(-3px, 0, 0) scale(0.88);
  opacity: 0.85;
}

.np-skip-next:active {
  transform: translate3d(3px, 0, 0) scale(0.88);
  opacity: 0.85;
}

.np-play-swap-enter-active {
  transition: opacity 110ms ease, transform 200ms var(--spring-pop);
}
.np-play-swap-leave-active {
  transition: opacity 75ms ease, transform 75ms ease;
}
.np-play-swap-enter-from,
.np-play-swap-leave-to {
  opacity: 0;
  transform: scale(0.72);
}

.is-heart-pop {
  animation: np-heart-btn-pop 380ms var(--spring-pop);
}

@keyframes np-heart-btn-pop {
  0% {
    transform: scale(0.76);
  }
  48% {
    transform: scale(1.28);
  }
  76% {
    transform: scale(0.95);
  }
  100% {
    transform: scale(1.08);
  }
}

.np-footer-bar {
  display: flex;
  align-items: center;
  justify-content: space-around;
  min-height: 44px;
  padding-top: 2px;
}

.np-tool-btn {
  width: 46px;
  height: 38px;
  border-radius: 12px;
  border: 0;
  background: transparent;
  color: rgba(255, 255, 255, 0.68);
  display: flex;
  align-items: center;
  justify-content: center;
  transition:
    background-color 220ms ease,
    color 220ms ease,
    transform 200ms var(--spring-bounce);
}

.np-tool-btn.is-on {
  background: rgba(255, 255, 255, 0.92);
  color: #111111;
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.22);
}

.np-queue-row {
  -webkit-touch-callout: none;
  -webkit-user-select: none;
  user-select: none;
}

.np-drag-handle {
  touch-action: none;
  -webkit-touch-callout: none;
  -webkit-user-select: none;
  user-select: none;
  cursor: grab;
}

.np-drag-handle:active {
  cursor: grabbing;
}

.np-queue-row.is-dragging {
  box-shadow: 0 14px 32px rgba(0, 0, 0, 0.42);
  outline: 1px solid rgba(255, 255, 255, 0.28);
}

.is-queue-committing .np-queue-row {
  transition: none !important;
}

/* ==================== TABLET LANDSCAPE APPLE MUSIC DUAL-COLUMN STAGE ==================== */
.np-tablet-split {
  position: relative;
  z-index: 1;
  display: flex;
  flex-direction: column;
  height: 100%;
  padding-top: calc(var(--safe-top) + 6px);
  padding-left: var(--safe-left);
  padding-right: var(--safe-right);
}

.np-tablet-body {
  flex: 1;
  min-height: 0;
  display: flex;
  align-items: stretch;
  justify-content: center;
  gap: 32px;
  padding: 8px 36px calc(var(--safe-bottom) + 22px);
  max-width: 1280px;
  width: 100%;
  margin: 0 auto;
}

.np-tablet-left {
  width: 42%;
  max-width: 410px;
  min-width: 290px;
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 12px;
  flex-shrink: 0;
}

.np-tablet-art-shell {
  width: min(100%, 40vh);
  margin: 0 auto;
  cursor: pointer;
}

.np-tablet-art-box {
  position: relative;
  width: 100%;
  padding-top: 100%;
  border-radius: 22px;
  overflow: hidden;
  background: rgba(255, 255, 255, 0.08);
  box-shadow:
    0 24px 58px rgba(0, 0, 0, 0.48),
    0 8px 20px rgba(0, 0, 0, 0.28),
    0 0 0 0.5px rgba(255, 255, 255, 0.14);
  transform: scale3d(1, 1, 1);
  transition:
    transform 440ms var(--spring-ease),
    box-shadow 440ms var(--spring-ease);
}

.np-tablet-art-box.is-paused-depth {
  transform: scale3d(0.85, 0.85, 1);
  box-shadow:
    0 8px 20px rgba(0, 0, 0, 0.28),
    0 2px 6px rgba(0, 0, 0, 0.18),
    0 0 0 0.5px rgba(255, 255, 255, 0.08);
}

.np-tablet-right {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  overflow: hidden;
  border-radius: 26px;
  background: rgba(255, 255, 255, 0.06);
  border: 0.5px solid rgba(255, 255, 255, 0.12);
}
</style>
