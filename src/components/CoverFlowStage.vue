<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconRepeat from '@iconify/icons-tabler/repeat';
import iconRepeatOnce from '@iconify/icons-tabler/repeat-once';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import iconDisc from '@iconify/icons-tabler/disc';
import type { MeluneLandscapeStageOptions } from '@/services/plugins/types';
import {
  computeCoverFlowCanvasCard,
  stepCriticallyDampedSpring,
  type CoverFlowProjectionOptions,
} from '@/utils/heroMorph';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';

const props = defineProps<{
  active: boolean;
  stageOptions?: MeluneLandscapeStageOptions;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const { t } = useI18n();

const stageRef = ref<HTMLElement | null>(null);
const centerIndex = ref(Math.max(0, player.currentIndex));
const cardSizePx = ref(200);
const controlsVisible = ref(true);
const showVinylDisc = ref(true);
const isDeckInMotion = ref(false);
let controlsHideTimer: ReturnType<typeof setTimeout> | null = null;

const auroraBackdropStyle = computed(() => {
  const c0 = player.palette.fluidColors?.[0] || '#243665';
  const c1 = player.palette.fluidColors?.[1] || '#3d2148';
  return {
    background: `radial-gradient(ellipse 68% 54% at 32% 28%, ${c0}77 0%, transparent 66%), radial-gradient(ellipse 62% 52% at 72% 68%, ${c1}66 0%, transparent 68%)`,
  };
});

function clearControlsTimer() {
  if (controlsHideTimer) {
    clearTimeout(controlsHideTimer);
    controlsHideTimer = null;
  }
}

function scheduleControlsAutoHide() {
  clearControlsTimer();
  if (!props.active || !player.isPlaying || isDragging) return;
  controlsHideTimer = setTimeout(() => {
    if (props.active && player.isPlaying && !isDragging) {
      controlsVisible.value = false;
    }
  }, 3500);
}

function wakeControls(autoHide = true) {
  controlsVisible.value = true;
  if (autoHide) scheduleControlsAutoHide();
  else clearControlsTimer();
}

const focusedQualityBadge = computed(() => {
  if (!isFocusedCurrent.value || !player.sourceTag) return '';
  const tag = String(player.sourceTag).trim();
  if (/flac|无损|sq|hires|hi-res|ape|wav/i.test(tag) && !tag.includes('无损')) {
    return `${tag.toUpperCase()} 无损`;
  }
  return tag;
});

const CARD_FALLBACK_COLORS: readonly string[] = [
  '#232b42',
  '#35223e',
  '#1d3533',
  '#3d232b',
  '#272c46',
  '#352d22',
];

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

const maxIndex = computed(() => Math.max(0, player.queue.length - 1));

const focusedSong = computed(() => {
  const idx = centerIndex.value;
  return idx >= 0 && idx < player.queue.length ? player.queue[idx] : null;
});

const isFocusedCurrent = computed(() => centerIndex.value === player.currentIndex);

const projectionTuning = computed<CoverFlowProjectionOptions>(() => {
  const compactSpread = props.stageOptions?.coverFlowSpread === 'compact';
  return compactSpread
    ? { spreadRatio: 0.72, outerStepRatio: 0.36, baseTiltDeg: 18, maxTiltDeg: 32 }
    : { spreadRatio: 0.84, outerStepRatio: 0.46, baseTiltDeg: 18, maxTiltDeg: 32 };
});

// Bounded center ± 8 window so DOM nodes & decoded cover <img> elements stay stable during pan
const visibleDeckSlots = computed(() => {
  const total = player.queue.length;
  if (!total) return [];
  const center = Math.max(0, Math.min(total - 1, centerIndex.value));
  const start = Math.max(0, center - 8);
  const end = Math.min(total - 1, center + 8);
  const list: Array<{ index: number; song: (typeof player.queue)[number]; fallbackColor: string }> = [];
  for (let i = start; i <= end; i += 1) {
    const song = player.queue[i];
    if (!song) continue;
    list.push({
      index: i,
      song,
      fallbackColor: CARD_FALLBACK_COLORS[i % CARD_FALLBACK_COLORS.length],
    });
  }
  return list;
});

const slotElByIndex = new Map<number, HTMLElement>();
const tiltElByIndex = new Map<number, HTMLElement>();
const refElByIndex = new Map<number, HTMLElement>();
const shadeLElByIndex = new Map<number, HTMLElement>();
const shadeRElByIndex = new Map<number, HTMLElement>();
const rimElByIndex = new Map<number, HTMLElement>();
const lastZByIndex = new Map<number, number>();

function applySingleCardTransform(
  idx: number,
  el: HTMLElement,
  cx = stageW * 0.5,
  cy = stageH * 0.49,
  opts = projectionTuning.value,
) {
  const offset = idx - scrollPos;
  const g = computeCoverFlowCanvasCard(offset, cardSize, cx, cy, opts);
  const txPx = g.cx - cx;
  const angleDeg = (g.angleRad * 180) / Math.PI;
  const yawDeg = offset < 0 ? angleDeg : offset > 0 ? -angleDeg : 0;
  // Quantize z-index to 0.25-card bands so Chromium never rebuilds stacking order 120 times/sec while
  // strictly guaranteeing the closer card wins the 0.5 crossover (center = 1000, vinyl = 960, side = <=900).
  const quantizedZ = 1000 - Math.round(Math.abs(offset) * 4) * 25;

  if (lastZByIndex.get(idx) !== quantizedZ) {
    lastZByIndex.set(idx, quantizedZ);
    el.style.zIndex = String(quantizedZ);
  }

  if (g.alpha <= 0.01) {
    el.style.opacity = '0';
    el.style.pointerEvents = 'none';
    el.style.transform = `translate3d(${txPx.toFixed(1)}px, 0, 0) scale(0.5)`;
    return;
  }

  el.style.opacity = g.alpha >= 0.995 ? '1' : g.alpha.toFixed(3);
  el.style.pointerEvents = 'auto';
  // Outer slot carries ONLY flat 2D transform + quantized z-index; inner .cf-tilt isolates permanent 3D perspective
  el.style.transform = `translate3d(${txPx.toFixed(2)}px, 0, 0) scale(${g.scale.toFixed(4)})`;

  // Permanent 3D GPU matrix: NEVER toggle between `none` and `perspective(...) rotateY(...)` at center
  // crossing (switching to `none` destroys/recreates Chromium RenderSurface and causes a 1-frame flash!).
  const safeYaw = Math.abs(yawDeg) < 0.08 ? 0 : yawDeg;
  const tiltEl = tiltElByIndex.get(idx);
  if (tiltEl) {
    tiltEl.style.transform = `perspective(920px) rotateY(${safeYaw.toFixed(2)}deg) translate3d(0, 0, 0)`;
  }
  const refEl = refElByIndex.get(idx);
  if (refEl) {
    refEl.style.transform = `perspective(920px) rotateY(${safeYaw.toFixed(2)}deg) scaleY(-1) translate3d(0, 0, 0)`;
  }

  const shadeL = shadeLElByIndex.get(idx);
  const shadeR = shadeRElByIndex.get(idx);
  const shadeStr = g.shadeAlpha <= 0.01 ? '0' : g.shadeAlpha.toFixed(3);
  if (shadeL) shadeL.style.opacity = offset < -0.02 ? shadeStr : '0';
  if (shadeR) shadeR.style.opacity = offset > 0.02 ? shadeStr : '0';

  const rimEl = rimElByIndex.get(idx);
  if (rimEl) {
    const isCenter = idx === centerIndex.value;
    if (rimEl.classList.contains('is-center') !== isCenter) {
      rimEl.classList.toggle('is-center', isCenter);
    }
  }
}

function bindSlotElement(idx: number, rawEl: unknown) {
  const el = rawEl instanceof HTMLElement ? rawEl : null;
  if (!el) {
    slotElByIndex.delete(idx);
    tiltElByIndex.delete(idx);
    refElByIndex.delete(idx);
    shadeLElByIndex.delete(idx);
    shadeRElByIndex.delete(idx);
    rimElByIndex.delete(idx);
    lastZByIndex.delete(idx);
    return;
  }
  slotElByIndex.set(idx, el);
  const tilt = el.querySelector<HTMLElement>('[data-cf-tilt]');
  const refl = el.querySelector<HTMLElement>('[data-coverflow-reflection]');
  const shadeL = el.querySelector<HTMLElement>('[data-cf-shade-l]');
  const shadeR = el.querySelector<HTMLElement>('[data-cf-shade-r]');
  const rim = el.querySelector<HTMLElement>('[data-cf-rim]');
  if (tilt) tiltElByIndex.set(idx, tilt);
  if (refl) refElByIndex.set(idx, refl);
  if (shadeL) shadeLElByIndex.set(idx, shadeL);
  if (shadeR) shadeRElByIndex.set(idx, shadeR);
  if (rim) rimElByIndex.set(idx, rim);
  // Position newly entering edge slots synchronously on mount — zero 1-frame unpositioned flash!
  if (stageW > 0 && stageH > 0) {
    applySingleCardTransform(idx, el, stageW * 0.5, stageH * 0.49, projectionTuning.value);
  }
}

function syncCardDomCache() {
  slotElByIndex.clear();
  tiltElByIndex.clear();
  refElByIndex.clear();
  shadeLElByIndex.clear();
  shadeRElByIndex.clear();
  rimElByIndex.clear();
  const deck = stageRef.value;
  if (!deck) return;
  const nodes = deck.querySelectorAll<HTMLElement>('[data-cf-index]');
  for (let i = 0; i < nodes.length; i += 1) {
    const el = nodes[i];
    const rawIdx = el.getAttribute('data-cf-index');
    const idx = rawIdx !== null ? Number(rawIdx) : NaN;
    if (!Number.isFinite(idx)) continue;
    slotElByIndex.set(idx, el);
    const tilt = el.querySelector<HTMLElement>('[data-cf-tilt]');
    const refl = el.querySelector<HTMLElement>('[data-coverflow-reflection]');
    const shadeL = el.querySelector<HTMLElement>('[data-cf-shade-l]');
    const shadeR = el.querySelector<HTMLElement>('[data-cf-shade-r]');
    const rim = el.querySelector<HTMLElement>('[data-cf-rim]');
    if (tilt) tiltElByIndex.set(idx, tilt);
    if (refl) refElByIndex.set(idx, refl);
    if (shadeL) shadeLElByIndex.set(idx, shadeL);
    if (shadeR) shadeRElByIndex.set(idx, shadeR);
    if (rim) rimElByIndex.set(idx, rim);
  }
  const activeKeys = new Set(slotElByIndex.keys());
  lastZByIndex.forEach((_v, k) => {
    if (!activeKeys.has(k)) lastZByIndex.delete(k);
  });
}

// ---- Flattened 2-Layer GPU Perspective Deck Physics (ZERO center-flash, ZERO gradient repaint!) ----
let stageW = 760;
let stageH = 260;
let cardSize = 200;
let scrollPos = Math.max(0, player.currentIndex);
let velocity = 0;
let animTarget: number | null = null;
let isDragging = false;
let didDragMove = false;
let dragStartX = 0;
let dragStartScroll = 0;
let lastDragX = 0;
let lastDragTime = 0;
let activePointerId = -1;
let rafId = 0;
let lastRafNow = 0;
let dirty = true;
let lastHapticIdx = Math.max(0, player.currentIndex);

function resolveCardSizePx(w: number, h: number): number {
  const scalePreset = props.stageOptions?.coverFlowScale;
  const maxPx = scalePreset === 'compact' ? 248 : 300;
  const ratioH = scalePreset === 'compact' ? 0.68 : 0.78;
  const ratioW = scalePreset === 'compact' ? 0.30 : 0.35;
  return Math.round(Math.max(156, Math.min(maxPx, (h - 24) * ratioH, w * ratioW)));
}

function applyDeckTransforms() {
  if (stageW <= 0 || stageH <= 0 || slotElByIndex.size === 0) return;
  const cx = stageW * 0.5;
  const cy = stageH * 0.49;
  const opts = projectionTuning.value;

  slotElByIndex.forEach((el, idx) => {
    applySingleCardTransform(idx, el, cx, cy, opts);
  });
}

function measureStage() {
  const el = stageRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  const w = Math.round(rect.width || el.clientWidth);
  const h = Math.round(rect.height || el.clientHeight);
  if (w < 120 || h < 80) return;
  stageW = w;
  stageH = h;
  cardSize = resolveCardSizePx(w, h);
  cardSizePx.value = cardSize;
  markDirty();
}

function syncCenterDetent() {
  const rounded = Math.max(0, Math.min(maxIndex.value, Math.round(scrollPos)));
  if (rounded !== centerIndex.value) {
    centerIndex.value = rounded;
    if (rounded !== lastHapticIdx) {
      lastHapticIdx = rounded;
      echoSystem.haptic('selection');
    }
    void nextTick(() => applyDeckTransforms());
  }
}

function markDirty() {
  dirty = true;
  ensureRaf();
}

function stopAnim() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
  lastRafNow = 0;
  animTarget = null;
  velocity = 0;
  isDeckInMotion.value = false;
}

function ensureRaf() {
  if (!props.active || rafId) return;
  lastRafNow = performance.now();
  rafId = requestAnimationFrame(stepFrame);
}

function stepFrame(now: number) {
  rafId = 0;
  if (!props.active) return;

  const dt = lastRafNow > 0 ? Math.min(0.05, Math.max(0.001, (now - lastRafNow) / 1000)) : 1 / 120;
  lastRafNow = now;
  let needMore = false;

  if (animTarget !== null && !isDragging) {
    const step = stepCriticallyDampedSpring(scrollPos, animTarget, velocity, dt, 13.5, 0.004, 0.04);
    scrollPos = step.position;
    velocity = step.velocity;
    syncCenterDetent();
    dirty = true;
    if (step.settled) {
      scrollPos = animTarget;
      syncCenterDetent();
      animTarget = null;
      velocity = 0;
      isDeckInMotion.value = false;
    } else {
      needMore = true;
    }
  }

  // Zero idle redraws: RAF halts completely when spring has settled & user is not dragging!
  if (dirty) {
    applyDeckTransforms();
    dirty = false;
  }

  if (needMore) {
    rafId = requestAnimationFrame(stepFrame);
  }
}

function springToIndex(targetIdx: number, initialVelocity = 0) {
  const clamped = Math.max(0, Math.min(maxIndex.value, Math.round(targetIdx)));
  animTarget = clamped;
  velocity = initialVelocity;
  if (Math.abs(scrollPos - clamped) > 0.04 || Math.abs(initialVelocity) > 0.2) {
    isDeckInMotion.value = true;
  }
  ensureRaf();
}

function onPointerDown(e: PointerEvent) {
  if (!props.active || !player.queue.length || (e.button !== 0 && e.pointerType === 'mouse')) return;
  e.stopPropagation();
  wakeControls(false);
  animTarget = null;
  velocity = 0;
  activePointerId = e.pointerId;
  isDragging = true;
  didDragMove = false;
  dragStartX = e.clientX;
  dragStartScroll = scrollPos;
  lastDragX = e.clientX;
  lastDragTime = performance.now();
  try {
    stageRef.value?.setPointerCapture(e.pointerId);
  } catch {
    // ignore synthetic pointer capture
  }
}

function onPointerMove(e: PointerEvent) {
  if (!isDragging || e.pointerId !== activePointerId) return;
  const dx = e.clientX - dragStartX;
  if (Math.abs(dx) > 7) {
    didDragMove = true;
    if (!isDeckInMotion.value) isDeckInMotion.value = true;
  }
  const stepPx = Math.max(88, cardSize * 0.76);
  let nextScroll = dragStartScroll - dx / stepPx;
  if (nextScroll < 0) nextScroll = nextScroll * 0.26;
  else if (nextScroll > maxIndex.value) nextScroll = maxIndex.value + (nextScroll - maxIndex.value) * 0.26;

  const now = performance.now();
  const dtMs = Math.max(4, now - lastDragTime);
  velocity = (-(e.clientX - lastDragX) / stepPx / dtMs) * 1000;
  lastDragX = e.clientX;
  lastDragTime = now;
  scrollPos = nextScroll;
  syncCenterDetent();
  markDirty();
}

function handleCardOrStageTap(targetIdx: number | null) {
  if (targetIdx === null) {
    if (controlsVisible.value && player.isPlaying) {
      clearControlsTimer();
      controlsVisible.value = false;
    } else {
      wakeControls(true);
    }
    return;
  }

  if (Math.abs(targetIdx - scrollPos) > 0.35) {
    echoSystem.haptic('selection');
    springToIndex(targetIdx);
    wakeControls(true);
    return;
  }
  wakeControls(true);
  if (targetIdx === player.currentIndex) {
    void player.togglePlay();
  } else {
    echoSystem.haptic('medium');
    void player.playQueue(player.queue, targetIdx);
  }
}

function onPointerUp(e: PointerEvent) {
  if (e.pointerId !== activePointerId) return;
  isDragging = false;
  activePointerId = -1;
  try {
    stageRef.value?.releasePointerCapture(e.pointerId);
  } catch {
    // ignore
  }

  if (didDragMove) {
    const projected = scrollPos + Math.max(-5, Math.min(5, velocity * 0.24));
    springToIndex(projected, Math.max(-16, Math.min(16, velocity * 0.5)));
    wakeControls(true);
    return;
  }

  // Hit-test topmost card under release coordinates (respects pointer capture redirect)
  const hitEl = typeof document !== 'undefined' ? document.elementFromPoint(e.clientX, e.clientY) : null;
  const cardNode = hitEl?.closest?.('[data-cf-index]') as HTMLElement | null;
  const rawIdx = cardNode?.getAttribute('data-cf-index');
  const targetIdx = rawIdx !== null && rawIdx !== undefined ? Number(rawIdx) : null;
  handleCardOrStageTap(Number.isFinite(targetIdx as number) ? targetIdx : null);
}

function onWheel(e: WheelEvent) {
  if (!player.queue.length) return;
  const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
  if (Math.abs(delta) < 4) return;
  wakeControls(true);
  springToIndex(Math.round(scrollPos) + (delta > 0 ? 1 : -1));
}

function playFocusedTrack() {
  wakeControls(true);
  const idx = centerIndex.value;
  if (idx < 0 || idx >= player.queue.length) return;
  if (idx === player.currentIndex) {
    void player.togglePlay();
  } else {
    echoSystem.haptic('medium');
    void player.playQueue(player.queue, idx);
  }
}

watch(
  () => player.currentIndex,
  (nextIdx) => {
    if (nextIdx >= 0 && !isDragging) {
      if (props.active) {
        springToIndex(nextIdx);
        wakeControls(true);
      } else {
        scrollPos = nextIdx;
        centerIndex.value = nextIdx;
        lastHapticIdx = nextIdx;
      }
    }
  },
);

watch(
  () => props.active,
  (isAct) => {
    if (isAct) {
      if (player.currentIndex >= 0 && !isDragging) {
        stopAnim();
        scrollPos = player.currentIndex;
        centerIndex.value = player.currentIndex;
        lastHapticIdx = player.currentIndex;
      }
      measureStage();
      void nextTick(() => {
        syncCardDomCache();
        applyDeckTransforms();
      });
      wakeControls(player.isPlaying);
    } else {
      stopAnim();
      clearControlsTimer();
    }
  },
  { immediate: true },
);

watch(
  () => player.queue.length,
  (len) => {
    const safeMax = Math.max(0, len - 1);
    if (scrollPos > safeMax) {
      scrollPos = safeMax;
      centerIndex.value = safeMax;
    }
    if (props.active) {
      void nextTick(() => applyDeckTransforms());
    }
  },
);

watch(
  () => player.isPlaying,
  (playingNow) => {
    if (props.active) {
      wakeControls(Boolean(playingNow));
    }
  },
);

watch(
  () => [props.stageOptions?.coverFlowScale, props.stageOptions?.coverFlowSpread],
  () => {
    if (props.active) {
      measureStage();
      void nextTick(() => applyDeckTransforms());
    }
  },
);

watch(
  visibleDeckSlots,
  () => {
    void nextTick(() => {
      syncCardDomCache();
      if (props.active) {
        applyDeckTransforms();
      }
    });
  },
);

let resizeObs: ResizeObserver | null = null;
onMounted(() => {
  syncCardDomCache();
  measureStage();
  if (typeof ResizeObserver !== 'undefined' && stageRef.value) {
    resizeObs = new ResizeObserver(() => measureStage());
    resizeObs.observe(stageRef.value);
  }
  if (props.active) {
    void nextTick(() => {
      syncCardDomCache();
      applyDeckTransforms();
    });
    wakeControls(player.isPlaying);
  }
});

onUnmounted(() => {
  stopAnim();
  clearControlsTimer();
  resizeObs?.disconnect();
  resizeObs = null;
  slotElByIndex.clear();
  tiltElByIndex.clear();
  shadeLElByIndex.clear();
  shadeRElByIndex.clear();
  rimElByIndex.clear();
  lastZByIndex.clear();
});
</script>

<template>
  <div class="cf-root" data-coverflow-stage>
    <!-- Dynamic Album Aurora Backdrop + Classic Glass Floor Horizon Line -->
    <div
      v-if="settings.liquidGlassPreset !== 'off'"
      class="cf-aurora-bg"
      :style="auroraBackdropStyle"
      aria-hidden="true"
    />
    <div class="cf-floor-horizon" aria-hidden="true" />

    <!-- Pure GPU Flat 17-Slot 3D Card Deck with Glass Floor Reflection & Center Spinning Vinyl -->
    <div
      ref="stageRef"
      class="cf-stage"
      data-coverflow-deck
      @wheel.passive="onWheel"
      @pointerdown="onPointerDown"
      @pointermove="onPointerMove"
      @pointerup="onPointerUp"
      @pointercancel="onPointerUp"
    >
      <!-- Single Persistent Center Vinyl Sleeve (tucks smoothly during swipe — ZERO DOM mount/unmount flicker!) -->
      <div
        v-if="showVinylDisc && focusedSong"
        class="cf-center-vinyl-anchor"
        :class="{ 'is-tucked': isDeckInMotion }"
        :style="{
          width: `${cardSizePx}px`,
          height: `${cardSizePx}px`,
          marginLeft: `${-cardSizePx * 0.5}px`,
          marginTop: `${-cardSizePx * 0.5}px`,
        }"
        data-coverflow-vinyl
        aria-hidden="true"
      >
        <div
          class="cf-vinyl-sleeve"
          :class="{
            'is-spinning': !isDeckInMotion && isFocusedCurrent && player.isPlaying && settings.liquidGlassPreset !== 'off',
          }"
        >
          <div class="cf-vinyl-grooves" />
          <div class="cf-vinyl-sheen" />
          <div class="cf-vinyl-label">
            <img
              v-if="focusedSong.coverUrl"
              :src="focusedSong.coverUrl"
              alt=""
              class="w-full h-full object-cover"
            />
          </div>
          <div class="cf-vinyl-hole" />
        </div>
      </div>

      <div
        v-for="slot in visibleDeckSlots"
        :key="slot.index"
        :ref="(el) => bindSlotElement(slot.index, el)"
        :data-cf-index="slot.index"
        class="cf-slot"
        :style="{
          width: `${cardSizePx}px`,
          height: `${cardSizePx}px`,
          marginLeft: `${-cardSizePx * 0.5}px`,
          marginTop: `${-cardSizePx * 0.5}px`,
        }"
      >
        <div
          data-cf-tilt
          class="cf-tilt"
          :style="{ background: slot.fallbackColor }"
        >
          <img
            v-if="slot.song.coverUrl"
            :src="slot.song.coverUrl"
            :alt="slot.song.title"
            decoding="async"
            referrerpolicy="no-referrer"
            draggable="false"
            class="cf-card-img"
          />
          <div v-else class="cf-card-fallback">
            <Icon :icon="iconMusic" class="w-14 h-14 text-white/35" />
          </div>

          <div class="cf-acrylic-sheen" aria-hidden="true" />
          <div data-cf-shade-l class="cf-shade-l" />
          <div data-cf-shade-r class="cf-shade-r" />
          <div data-cf-rim class="cf-card-rim" />
        </div>

        <!-- Classic Apple CoverFlow Glass Floor Mirror Reflection -->
        <div
          v-if="slot.song.coverUrl && settings.liquidGlassPreset !== 'off'"
          class="cf-reflection"
          data-coverflow-reflection
          aria-hidden="true"
        >
          <img
            :src="slot.song.coverUrl"
            alt=""
            decoding="async"
            referrerpolicy="no-referrer"
            draggable="false"
            class="cf-card-img"
          />
        </div>

        <!-- Outside 3D perspective & overflow-hidden so Android GPU never re-rasters card corners every frame -->
        <div
          v-if="slot.index === player.currentIndex && slot.index === centerIndex"
          class="cf-eq-badge"
          :class="{ 'is-paused': !player.isPlaying }"
        >
          <span class="cf-eq-bar cf-eq-1" />
          <span class="cf-eq-bar cf-eq-2" />
          <span class="cf-eq-bar cf-eq-3" />
        </div>
      </div>
    </div>

    <!-- Compact Centered Track Metadata + Auto-Hiding Floating Glass Controls -->
    <div v-if="focusedSong" class="cf-bottom-bar" @touchstart.stop>
      <div class="cf-meta-block">
        <div class="flex items-center justify-center min-w-0">
          <span class="text-[16.5px] font-bold text-white truncate max-w-[54vw] leading-tight">
            {{ focusedSong.title }}
          </span>
          <span
            v-if="focusedQualityBadge"
            class="ml-2 px-2 py-0.5 rounded-[6px] bg-white/14 border border-white/18 text-white/90 text-[10px] font-semibold tracking-wide shrink-0"
          >
            {{ focusedQualityBadge }}
          </span>
        </div>
        <div class="text-[12px] text-white/68 truncate mt-1 leading-tight">
          {{ focusedSong.artist }}
          <span v-if="focusedSong.album" class="opacity-70"> · {{ focusedSong.album }}</span>
          <span class="opacity-55 ml-2 tabular-nums">{{ centerIndex + 1 }} / {{ player.queue.length }}</span>
        </div>
      </div>

      <div class="cf-controls-row mt-2" :class="{ 'is-idle-hidden': !controlsVisible }" data-coverflow-controls>
        <button
          type="button"
          class="cf-icon-btn am-tap"
          :aria-label="t('song.favorite')"
          @click="wakeControls(true); player.currentSong && player.toggleFavorite(player.currentSong)"
        >
          <Icon
            :icon="player.isCurrentFavorite ? iconHeartFilled : iconHeart"
            class="w-4.5 h-4.5"
            :class="player.isCurrentFavorite ? 'text-[#ff375f]' : 'text-white/85'"
          />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap ml-2.5"
          aria-label="上一首"
          @click="wakeControls(true); player.previous(true)"
        >
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-5.5 h-5.5 text-white" />
        </button>

        <button
          type="button"
          class="cf-primary-btn am-tap ml-2.5"
          @click="playFocusedTrack"
        >
          <Icon
            :icon="isFocusedCurrent && player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
            class="w-5.5 h-5.5"
          />
          <span v-if="!isFocusedCurrent" class="text-[11.5px] font-semibold pr-1 ml-1">
            {{ t('common.play') }}
          </span>
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap ml-2.5"
          aria-label="下一首"
          @click="wakeControls(true); player.next()"
        >
          <Icon :icon="iconPlayerTrackNextFilled" class="w-5.5 h-5.5 text-white" />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap ml-2.5"
          :aria-label="playModeLabel"
          data-coverflow-playmode-btn
          @click="wakeControls(true); player.cyclePlayMode()"
        >
          <Icon :icon="playModeIcon" class="w-4.5 h-4.5 text-white/85" />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap ml-1.5"
          :class="{ '!bg-white/18': showVinylDisc }"
          title="切换黑胶唱片视觉"
          data-coverflow-vinyl-toggle
          @click="wakeControls(true); showVinylDisc = !showVinylDisc"
        >
          <Icon :icon="iconDisc" class="w-4.5 h-4.5" :class="showVinylDisc ? 'text-white' : 'text-white/60'" />
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.cf-root {
  position: relative;
  width: 100%;
  height: 100%;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  padding: max(var(--safe-top), 32px) max(var(--safe-right), 18px) max(var(--safe-bottom), 14px) max(var(--safe-left), 18px);
  overflow: hidden;
  user-select: none;
}

.cf-aurora-bg {
  position: absolute;
  inset: -8%;
  z-index: 0;
  pointer-events: none;
  transition: background 0.7s ease;
}

.cf-floor-horizon {
  position: absolute;
  left: 6%;
  right: 6%;
  top: 72%;
  height: 1px;
  z-index: 1;
  pointer-events: none;
  background: linear-gradient(90deg, transparent 0%, rgba(255, 255, 255, 0.14) 50%, transparent 100%);
}

.cf-stage {
  position: relative;
  z-index: 2;
  flex: 1;
  min-height: 0;
  width: 100%;
  overflow: visible;
  touch-action: none;
  cursor: grab;
}

.cf-stage:active {
  cursor: grabbing;
}

.cf-slot {
  position: absolute;
  left: 50%;
  top: 44%;
  opacity: 0;
  pointer-events: none;
  transform-origin: center center;
  backface-visibility: hidden;
  -webkit-backface-visibility: hidden;
}

.cf-center-vinyl-anchor {
  position: absolute;
  left: 50%;
  top: 44%;
  z-index: 960;
  pointer-events: none;
  opacity: 1;
  transform: translate3d(0, 0, 0) scale(1);
  transition:
    opacity 220ms ease,
    transform 280ms cubic-bezier(0.22, 1, 0.36, 1);
  backface-visibility: hidden;
  -webkit-backface-visibility: hidden;
}

.cf-center-vinyl-anchor.is-tucked {
  opacity: 0;
  transform: translate3d(-18%, 0, 0) scale(0.92);
}

.cf-tilt {
  position: relative;
  z-index: 2;
  width: 100%;
  height: 100%;
  border-radius: 18px;
  overflow: hidden;
  backface-visibility: hidden;
  -webkit-backface-visibility: hidden;
  transform: perspective(920px) rotateY(0deg) translate3d(0, 0, 0);
  transform-origin: center center;
  box-shadow: 0 22px 46px rgba(0, 0, 0, 0.56);
}

.cf-acrylic-sheen {
  position: absolute;
  inset: 0;
  pointer-events: none;
  background: linear-gradient(135deg, rgba(255, 255, 255, 0.22) 0%, rgba(255, 255, 255, 0.04) 36%, transparent 62%);
}

.cf-reflection {
  position: absolute;
  left: 0;
  right: 0;
  top: calc(100% + 6px);
  height: 46%;
  border-radius: 16px;
  overflow: hidden;
  pointer-events: none;
  opacity: 0.36;
  backface-visibility: hidden;
  -webkit-backface-visibility: hidden;
  transform: perspective(920px) rotateY(0deg) scaleY(-1) translate3d(0, 0, 0);
  -webkit-mask-image: linear-gradient(to top, rgba(0, 0, 0, 0.65) 0%, rgba(0, 0, 0, 0) 86%);
  mask-image: linear-gradient(to top, rgba(0, 0, 0, 0.65) 0%, rgba(0, 0, 0, 0) 86%);
}

.cf-vinyl-sleeve {
  position: absolute;
  top: 5%;
  right: -36%;
  width: 90%;
  height: 90%;
  z-index: 1;
  border-radius: 50%;
  pointer-events: none;
  background: radial-gradient(circle at 50% 50%, #191b25 0%, #0b0c12 52%, #171923 93%, #2e3244 100%);
  box-shadow: 0 14px 32px rgba(0, 0, 0, 0.58), inset 0 0 0 1px rgba(255, 255, 255, 0.12);
  display: flex;
  align-items: center;
  justify-content: center;
  animation: cf-vinyl-spin 12s linear infinite;
  animation-play-state: paused;
}

.cf-vinyl-sleeve.is-spinning {
  animation-play-state: running;
}

.cf-vinyl-grooves {
  position: absolute;
  inset: 6%;
  border-radius: 50%;
  background: repeating-radial-gradient(
    circle at 50% 50%,
    rgba(255, 255, 255, 0.05) 0px,
    rgba(255, 255, 255, 0.05) 1px,
    transparent 1px,
    transparent 5px
  );
}

.cf-vinyl-sheen {
  position: absolute;
  inset: 0;
  border-radius: 50%;
  background: conic-gradient(
    from 25deg,
    transparent 0deg,
    rgba(255, 255, 255, 0.14) 24deg,
    transparent 52deg,
    transparent 180deg,
    rgba(255, 255, 255, 0.14) 204deg,
    transparent 232deg
  );
}

.cf-vinyl-label {
  position: relative;
  width: 34%;
  height: 34%;
  border-radius: 50%;
  overflow: hidden;
  border: 1.5px solid rgba(255, 255, 255, 0.28);
  background: #222638;
}

.cf-vinyl-hole {
  position: absolute;
  width: 8%;
  height: 8%;
  border-radius: 50%;
  background: #07080d;
  border: 1px solid rgba(255, 255, 255, 0.4);
}

@keyframes cf-vinyl-spin {
  from {
    transform: rotate(0deg);
  }
  to {
    transform: rotate(360deg);
  }
}

.cf-card-img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  pointer-events: none;
}

.cf-card-fallback {
  width: 100%;
  height: 100%;
  display: flex;
  align-items: center;
  justify-content: center;
}

.cf-shade-l,
.cf-shade-r {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  pointer-events: none;
  opacity: 0;
}

.cf-shade-l {
  background: linear-gradient(90deg, rgba(6, 8, 16, 0.90) 0%, rgba(6, 8, 16, 0.16) 100%);
}

.cf-shade-r {
  background: linear-gradient(270deg, rgba(6, 8, 16, 0.90) 0%, rgba(6, 8, 16, 0.16) 100%);
}

.cf-card-rim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  border-radius: 16px;
  border: 1px solid rgba(255, 255, 255, 0.20);
  pointer-events: none;
}

.cf-card-rim.is-center {
  border-color: rgba(255, 255, 255, 0.42);
}

.cf-eq-badge {
  position: absolute;
  right: 8%;
  bottom: 8%;
  z-index: 4;
  width: 28px;
  height: 28px;
  border-radius: 50%;
  background: rgba(18, 22, 32, 0.72);
  border: 0.8px solid rgba(255, 255, 255, 0.24);
  display: flex;
  align-items: flex-end;
  justify-content: center;
  padding-bottom: 8px;
  pointer-events: none;
}

.cf-eq-bar {
  display: block;
  width: 2.4px;
  height: 11px;
  margin: 0 1.1px;
  border-radius: 1.2px;
  background: #ffffff;
  transform-origin: bottom center;
  animation: cf-eq-pulse 0.76s ease-in-out infinite alternate;
}

.cf-eq-2 {
  animation-delay: 0.24s;
}

.cf-eq-3 {
  animation-delay: 0.46s;
}

.cf-eq-badge.is-paused .cf-eq-bar {
  animation-play-state: paused;
  transform: scaleY(0.45);
}

.cf-eq-badge.is-paused .cf-eq-2 {
  transform: scaleY(0.72);
}

@keyframes cf-eq-pulse {
  0% {
    transform: scaleY(0.32);
  }
  100% {
    transform: scaleY(1);
  }
}

.cf-bottom-bar {
  position: relative;
  z-index: 20;
  transform: translate3d(0, 0, 0);
  flex-shrink: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  padding: 2px 12px 0;
}

.cf-meta-block {
  text-align: center;
  max-width: 82vw;
}

.cf-controls-row {
  display: inline-flex;
  align-items: center;
  padding: 4px 12px;
  border-radius: 999px;
  background: linear-gradient(180deg, rgba(255, 255, 255, 0.16) 0%, rgba(255, 255, 255, 0.08) 100%);
  border: 0.5px solid rgba(255, 255, 255, 0.20);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.24), 0 8px 22px rgba(0, 0, 0, 0.24);
  opacity: 1;
  transform: translate3d(0, 0, 0);
  transition: opacity 280ms ease, transform 280ms cubic-bezier(0.22, 1, 0.36, 1);
}

.cf-controls-row.is-idle-hidden {
  opacity: 0;
  transform: translate3d(0, 10px, 0);
  pointer-events: none;
}

.cf-icon-btn {
  width: 32px;
  height: 32px;
  border-radius: 50%;
  border: 0;
  background: transparent;
  display: flex;
  align-items: center;
  justify-content: center;
}

.cf-primary-btn {
  min-width: 38px;
  height: 38px;
  padding: 0 10px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.94);
  color: #111116;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.28);
}
</style>
