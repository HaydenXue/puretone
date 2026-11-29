<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconRepeat from '@iconify/icons-tabler/repeat';
import iconRepeatOnce from '@iconify/icons-tabler/repeat-once';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import iconCurrentLocation from '@iconify/icons-tabler/current-location';
import {
  clampFoliaCamera,
  computeActiveLineSweepRatio,
  computeCenteredHeroCamera,
  computeFolia2DLayout,
  computeVisibleFoliaCells,
} from '@/utils/foliaMosaic';
import { stepCriticallyDampedSpring } from '@/utils/heroMorph';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';

const props = defineProps<{
  active: boolean;
  displayedCoverUrl: string;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const { t } = useI18n();

const viewportRef = ref<HTMLElement | null>(null);
const canvasRef = ref<HTMLElement | null>(null);
const viewportW = ref(780);
const viewportH = ref(360);

// Sizing: ~3 rows tall so the flush in-grid 2x2 hero occupies ~66% of viewport height with full album rings around it
const cellSizePx = computed(() => Math.max(92, Math.min(136, Math.floor((viewportH.value - 12) / 3.05))));
const GAP_PX = 4;

const layout = computed(() =>
  computeFolia2DLayout(player.queue, player.currentIndex, cellSizePx.value, GAP_PX),
);

// ---- Pure-GPU 2D Camera Pan & Spring Physics (Zero Vue 120Hz Ref Thrash!) ----

let camX = 0;
let camY = 0;
let velX = 0;
let velY = 0;
let targetCamX: number | null = null;
let targetCamY: number | null = null;
let panRafId = 0;
let lastPanRaf = 0;

// Quantized camera position for 2D viewport virtualization (updates only when crossing ~half-cell bucket)
const cullCamX = ref(0);
const cullCamY = ref(0);
const heroOffscreen = ref(false);

const visibleCells = computed(() =>
  computeVisibleFoliaCells(
    layout.value,
    cullCamX.value,
    cullCamY.value,
    viewportW.value,
    viewportH.value,
    1,
  ),
);

function applyCameraDirect() {
  const el = canvasRef.value;
  if (el) {
    el.style.transform = `translate3d(${camX.toFixed(1)}px, ${camY.toFixed(1)}px, 0)`;
  }
  const lay = layout.value;
  if (!lay) return;
  const bucket = Math.max(40, lay.stride * 0.45);
  if (Math.abs(camX - cullCamX.value) >= bucket || Math.abs(camY - cullCamY.value) >= bucket) {
    cullCamX.value = camX;
    cullCamY.value = camY;
  }
  const centered = computeCenteredHeroCamera(lay, viewportW.value, viewportH.value);
  const dist = Math.hypot(camX - centered.camX, camY - centered.camY);
  const shouldShowBtn = dist > lay.cellSize * 1.45;
  if (shouldShowBtn !== heroOffscreen.value) {
    heroOffscreen.value = shouldShowBtn;
  }
}

function syncCullNow() {
  cullCamX.value = camX;
  cullCamY.value = camY;
  applyCameraDirect();
}

function stopPanAnim() {
  if (panRafId) {
    cancelAnimationFrame(panRafId);
    panRafId = 0;
  }
  lastPanRaf = 0;
  targetCamX = null;
  targetCamY = null;
  velX = 0;
  velY = 0;
}

function stepPanSpring(now: number) {
  const dt = lastPanRaf > 0 ? Math.min(0.05, (now - lastPanRaf) / 1000) : 1 / 120;
  lastPanRaf = now;

  if (targetCamX !== null && targetCamY !== null) {
    const sx = stepCriticallyDampedSpring(camX, targetCamX, velX, dt, 10.5, 0.4, 8);
    const sy = stepCriticallyDampedSpring(camY, targetCamY, velY, dt, 10.5, 0.4, 8);
    camX = sx.position;
    camY = sy.position;
    velX = sx.velocity;
    velY = sy.velocity;
    applyCameraDirect();

    if (sx.settled && sy.settled) {
      camX = targetCamX;
      camY = targetCamY;
      stopPanAnim();
      syncCullNow();
      return;
    }
    panRafId = requestAnimationFrame(stepPanSpring);
    return;
  }

  stopPanAnim();
}

function animateCameraTo(tx: number, ty: number, initVx = 0, initVy = 0) {
  const lay = layout.value;
  if (!lay) return;
  const clamped = clampFoliaCamera(lay, tx, ty, viewportW.value, viewportH.value);
  targetCamX = clamped.camX;
  targetCamY = clamped.camY;
  velX = initVx;
  velY = initVy;
  if (!panRafId) {
    lastPanRaf = typeof performance !== 'undefined' ? performance.now() : 0;
    panRafId = requestAnimationFrame(stepPanSpring);
  }
}

function recenterOnHero(smooth = true) {
  const lay = layout.value;
  if (!lay) return;
  const target = computeCenteredHeroCamera(lay, viewportW.value, viewportH.value);
  if (!smooth) {
    stopPanAnim();
    camX = target.camX;
    camY = target.camY;
    syncCullNow();
    return;
  }
  animateCameraTo(target.camX, target.camY);
}

function measureViewport() {
  const el = viewportRef.value;
  if (!el) return;
  const w = el.clientWidth;
  const h = el.clientHeight;
  if (w < 120 || h < 120) return;
  const changed = Math.abs(w - viewportW.value) > 2 || Math.abs(h - viewportH.value) > 2;
  viewportW.value = w;
  viewportH.value = h;
  if (changed && layout.value) {
    recenterOnHero(false);
  }
}

watch(
  () => props.active,
  (isAct) => {
    if (isAct) {
      void nextTick(() => {
        measureViewport();
        recenterOnHero(false);
      });
    } else {
      stopPanAnim();
    }
  },
  { immediate: true },
);

// Smoothly glide camera to new in-grid 2x2 hero whenever track changes (ZERO wall remount!)
watch(
  () => player.currentIndex,
  () => {
    if (!props.active || !layout.value) return;
    recenterOnHero(true);
  },
);

// ---- Native 2D Touch & Mouse Drag with Anti-Misclick Threshold (>10px) ----

let isPanning = false;
let dragStartX = 0;
let dragStartY = 0;
let dragStartCamX = 0;
let dragStartCamY = 0;
let lastPtX = 0;
let lastPtY = 0;
let lastPtTime = 0;
let didPanMove = false;
let lastPanReleaseAt = 0;

function beginPan(clientX: number, clientY: number) {
  stopPanAnim();
  isPanning = true;
  didPanMove = false;
  dragStartX = clientX;
  dragStartY = clientY;
  dragStartCamX = camX;
  dragStartCamY = camY;
  lastPtX = clientX;
  lastPtY = clientY;
  lastPtTime = typeof performance !== 'undefined' ? performance.now() : Date.now();
}

function movePan(clientX: number, clientY: number) {
  if (!isPanning || !layout.value) return;
  const dx = clientX - dragStartX;
  const dy = clientY - dragStartY;
  if (!didPanMove && Math.hypot(dx, dy) > 10) {
    didPanMove = true;
  }
  const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
  const dt = Math.max(4, now - lastPtTime);
  velX = ((clientX - lastPtX) / dt) * 1000;
  velY = ((clientY - lastPtY) / dt) * 1000;
  lastPtX = clientX;
  lastPtY = clientY;
  lastPtTime = now;

  // Rubber-band softly past world edges
  const rawX = dragStartCamX + dx;
  const rawY = dragStartCamY + dy;
  const clamped = clampFoliaCamera(layout.value, rawX, rawY, viewportW.value, viewportH.value);
  camX = clamped.camX + (rawX - clamped.camX) * 0.25;
  camY = clamped.camY + (rawY - clamped.camY) * 0.25;
  applyCameraDirect();
}

function endPan() {
  if (!isPanning || !layout.value) return;
  isPanning = false;
  if (didPanMove) {
    lastPanReleaseAt = Date.now();
    // 2D momentum projection with smooth damped settling
    const projX = camX + Math.max(-360, Math.min(360, velX * 0.22));
    const projY = camY + Math.max(-240, Math.min(240, velY * 0.22));
    animateCameraTo(projX, projY, velX * 0.45, velY * 0.45);
  } else {
    const clamped = clampFoliaCamera(layout.value, camX, camY, viewportW.value, viewportH.value);
    if (Math.abs(clamped.camX - camX) > 1 || Math.abs(clamped.camY - camY) > 1) {
      animateCameraTo(clamped.camX, clamped.camY);
    }
  }
}

function onTouchStart(e: TouchEvent) {
  if (scrubbing.value || e.touches.length !== 1) return;
  e.stopPropagation();
  const t0 = e.touches[0];
  beginPan(t0.clientX, t0.clientY);
}

function onTouchMove(e: TouchEvent) {
  if (!isPanning || scrubbing.value || !e.touches.length) return;
  e.stopPropagation();
  e.preventDefault();
  const t0 = e.touches[0];
  movePan(t0.clientX, t0.clientY);
}

function onTouchEnd(e: TouchEvent) {
  if (!isPanning) return;
  e.stopPropagation();
  endPan();
}

function onMouseDown(e: MouseEvent) {
  if (scrubbing.value || e.button !== 0) return;
  e.stopPropagation();
  beginPan(e.clientX, e.clientY);
  window.addEventListener('mousemove', onWindowMouseMove);
  window.addEventListener('mouseup', onWindowMouseUp);
}

function onWindowMouseMove(e: MouseEvent) {
  movePan(e.clientX, e.clientY);
}

function onWindowMouseUp() {
  window.removeEventListener('mousemove', onWindowMouseMove);
  window.removeEventListener('mouseup', onWindowMouseUp);
  endPan();
}

function onWheel(e: WheelEvent) {
  if (!layout.value) return;
  const clamped = clampFoliaCamera(
    layout.value,
    camX - e.deltaX,
    camY - e.deltaY,
    viewportW.value,
    viewportH.value,
  );
  camX = clamped.camX;
  camY = clamped.camY;
  syncCullNow();
}

function onTileClick(queueIndex: number) {
  if (didPanMove || Date.now() - lastPanReleaseAt < 220) return;
  if (queueIndex < 0 || queueIndex >= player.queue.length) return;
  echoSystem.haptic('light');
  if (queueIndex === player.currentIndex) {
    void player.togglePlay();
    recenterOnHero(true);
  } else {
    void player.playQueue(player.queue, queueIndex);
  }
}

// ---- Dynamic Accent Glow for Flush 2x2 In-Grid Hero Tile ----

function hexToRgbTuple(hex: string): [number, number, number] {
  const clean = String(hex || '').replace(/^#/, '').trim();
  if (/^[0-9a-fA-F]{6}$/.test(clean)) {
    return [
      parseInt(clean.slice(0, 2), 16),
      parseInt(clean.slice(2, 4), 16),
      parseInt(clean.slice(4, 6), 16),
    ];
  }
  return [250, 45, 72];
}

const accentHex = computed(() => player.palette?.accentDark || '#fa2d48');

const heroTileStyle = computed(() => {
  const lay = layout.value;
  if (!lay) return {};
  const [r, g, b] = hexToRgbTuple(accentHex.value);
  return {
    transform: `translate3d(${lay.hero.x}px, ${lay.hero.y}px, 0)`,
    width: `${lay.hero.width}px`,
    height: `${lay.hero.height}px`,
    borderColor: `rgba(${r}, ${g}, ${b}, 0.90)`,
    boxShadow: `0 18px 46px rgba(0, 0, 0, 0.72), 0 0 24px rgba(${r}, ${g}, ${b}, 0.36)`,
  };
});

const accentDotStyle = computed(() => {
  const [r, g, b] = hexToRgbTuple(accentHex.value);
  return {
    backgroundColor: accentHex.value,
    boxShadow: `0 0 10px rgba(${r}, ${g}, ${b}, 0.9)`,
  };
});

// ---- Real-Time 2-Line Synced Lyrics with KRC Sweep ----

const currentTrackOffsetKey = computed(() => {
  const s = player.currentSong;
  return s ? (s.hash ? s.hash.toLowerCase() : s.id) : '';
});
const lyricOffsetMs = computed(() => settings.getLyricOffset(currentTrackOffsetKey.value));

const interpolatedMs = ref(player.currentTimeMs);
let lyricRafId = 0;

function stopLyricRaf() {
  if (lyricRafId) {
    cancelAnimationFrame(lyricRafId);
    lyricRafId = 0;
  }
}

function tickLyricRaf() {
  interpolatedMs.value = player.getInterpolatedTimeMs();
  if (props.active && player.isPlaying) {
    lyricRafId = requestAnimationFrame(tickLyricRaf);
  } else {
    lyricRafId = 0;
  }
}

function syncLyricRafState() {
  interpolatedMs.value = player.getInterpolatedTimeMs();
  if (props.active && player.isPlaying) {
    if (!lyricRafId) lyricRafId = requestAnimationFrame(tickLyricRaf);
  } else {
    stopLyricRaf();
  }
}

watch(
  () => [props.active, player.isPlaying, player.currentTimeMs],
  () => syncLyricRafState(),
  { immediate: true },
);

const lyricPlaybackMs = computed(() => interpolatedMs.value + lyricOffsetMs.value);

const activeLyricIndex = computed(() => {
  const lines = player.lyrics.lines;
  if (!lines.length) return -1;
  const tMs = lyricPlaybackMs.value;
  let lo = 0;
  let hi = lines.length - 1;
  let ans = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].startMs <= tMs + 100) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans >= 0 ? ans : 0;
});

const activeLyricLine = computed(() => {
  const idx = activeLyricIndex.value;
  return idx >= 0 ? player.lyrics.lines[idx] ?? null : null;
});

const secondaryLyricText = computed(() => {
  const idx = activeLyricIndex.value;
  if (idx < 0) return '';
  const cur = player.lyrics.lines[idx];
  if (settings.showTranslation && cur?.translation?.trim()) {
    return cur.translation.trim();
  }
  return player.lyrics.lines[idx + 1]?.text?.trim() || '';
});

const activeSweepPct = computed(() => {
  const ratio = computeActiveLineSweepRatio(activeLyricLine.value, lyricPlaybackMs.value);
  return Math.round(ratio * 1000) / 10;
});

const activeLyricSweepStyle = computed(() => {
  const p = activeSweepPct.value;
  const edge = Math.min(100, p + 4);
  return {
    backgroundImage: `linear-gradient(90deg, #ffffff 0%, #ffffff ${p}%, rgba(255, 255, 255, 0.44) ${edge}%, rgba(255, 255, 255, 0.44) 100%)`,
  };
});

// ---- Minimal Bottom Scrubber & Transport ----

const scrubbing = ref(false);
const scrubRatio = ref(0);
let scrubPointerId: number | null = null;

const progressRatio = computed(() => {
  if (scrubbing.value) return scrubRatio.value;
  if (!player.durationMs) return 0;
  return Math.max(0, Math.min(1, interpolatedMs.value / player.durationMs));
});

const displayElapsedMs = computed(() =>
  scrubbing.value ? Math.round(scrubRatio.value * player.durationMs) : interpolatedMs.value,
);

function fmtMmSs(ms: number): string {
  const sec = Math.max(0, Math.floor(ms / 1000));
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
}

function updateScrub(el: HTMLElement, clientX: number) {
  const rect = el.getBoundingClientRect();
  scrubRatio.value = Math.max(0, Math.min(1, (clientX - rect.left) / Math.max(1, rect.width)));
}

function onScrubDown(e: PointerEvent) {
  e.stopPropagation();
  const el = e.currentTarget as HTMLElement;
  scrubPointerId = e.pointerId;
  try {
    el.setPointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  scrubbing.value = true;
  echoSystem.haptic('selection');
  updateScrub(el, e.clientX);
}

function onScrubMove(e: PointerEvent) {
  if (!scrubbing.value || e.pointerId !== scrubPointerId) return;
  e.stopPropagation();
  updateScrub(e.currentTarget as HTMLElement, e.clientX);
}

function finishScrub(e: PointerEvent, commit: boolean) {
  if (!scrubbing.value || e.pointerId !== scrubPointerId) return;
  e.stopPropagation();
  const el = e.currentTarget as HTMLElement;
  try {
    if (el.hasPointerCapture?.(e.pointerId)) el.releasePointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  scrubPointerId = null;
  scrubbing.value = false;
  if (commit && player.durationMs > 0) {
    echoSystem.haptic('light');
    void player.seek(Math.round(scrubRatio.value * player.durationMs));
  }
}

const playModeIcon = computed(() => {
  if (player.playMode === 'shuffle') return iconArrowsShuffle;
  if (player.playMode === 'repeat-one') return iconRepeatOnce;
  return iconRepeat;
});

let resizeObs: ResizeObserver | null = null;
onMounted(() => {
  measureViewport();
  recenterOnHero(false);
  if (typeof ResizeObserver !== 'undefined' && viewportRef.value) {
    resizeObs = new ResizeObserver(() => measureViewport());
    resizeObs.observe(viewportRef.value);
  }
});

onUnmounted(() => {
  stopPanAnim();
  stopLyricRaf();
  resizeObs?.disconnect();
  resizeObs = null;
  window.removeEventListener('mousemove', onWindowMouseMove);
  window.removeEventListener('mouseup', onWindowMouseUp);
});
</script>

<template>
  <div
    v-if="player.currentSong && layout"
    ref="viewportRef"
    class="fm-root"
    data-folia-mosaic-stage
    @touchstart="onTouchStart"
    @touchmove="onTouchMove"
    @touchend="onTouchEnd"
    @touchcancel="onTouchEnd"
    @mousedown="onMouseDown"
    @wheel.passive="onWheel"
  >
    <!-- Pure-GPU 2D Free-Pan Album World (120Hz translate3d, 2D Viewport Virtualized) -->
    <div
      ref="canvasRef"
      class="fm-world"
      data-folia-mosaic-wall
      :style="{
        width: `${layout.worldWidth}px`,
        height: `${layout.worldHeight}px`,
      }"
    >
      <!-- Virtualized 1x1 Neighbor Album Tiles -->
      <button
        v-for="cell in visibleCells"
        :key="cell.key"
        type="button"
        class="fm-tile"
        :class="{ 'is-current': cell.isCurrent }"
        :style="{
          transform: `translate3d(${cell.x}px, ${cell.y}px, 0)`,
          width: `${layout.cellSize}px`,
          height: `${layout.cellSize}px`,
        }"
        :aria-label="cell.song.title"
        @click.stop="onTileClick(cell.queueIndex)"
      >
        <img
          v-if="cell.song.coverUrl"
          :src="cell.song.coverUrl"
          loading="lazy"
          decoding="async"
          draggable="false"
          alt=""
          class="fm-tile-img"
        />
        <div v-else class="fm-tile-fallback">
          <Icon :icon="iconMusic" class="w-5 h-5 text-white/30" />
        </div>
        <div class="fm-tile-scrim" />
        <span class="fm-tile-badge tabular-nums">{{ cell.badge }}</span>
        <span class="fm-tile-title">{{ cell.song.title }}</span>
      </button>

      <!-- FLUSH IN-GRID 2x2 HERO TILE (Aligned on exact grid seams — NEVER floats awkwardly over neighbors!) -->
      <div
        class="fm-hero-card"
        :style="heroTileStyle"
        data-folia-hero-card
        @click.stop
      >
        <img
          v-if="displayedCoverUrl"
          :src="displayedCoverUrl"
          decoding="async"
          draggable="false"
          :alt="player.currentSong.title"
          class="fm-hero-bg"
        />
        <div v-else class="fm-hero-bg fm-hero-bg-empty" />
        <div class="fm-hero-scrim" />

        <div class="fm-hero-content">
          <div class="fm-hero-header">
            <div class="fm-status-row">
              <span class="fm-status-dot" :style="accentDotStyle" />
              <span class="fm-status-text tabular-nums">
                {{ t('np.mosaicNowPlaying') }} · #{{ layout.hero.badge }}
              </span>
            </div>
            <div class="fm-track-title">{{ player.currentSong.title }}</div>
            <div class="fm-track-artist">{{ player.currentSong.artist }}</div>
          </div>

          <div
            class="fm-lyrics-stage"
            data-folia-lyrics
            @click="!didPanMove && player.togglePlay()"
          >
            <template v-if="activeLyricLine?.text">
              <div class="fm-lyric-active" :style="activeLyricSweepStyle">
                {{ activeLyricLine.text }}
              </div>
              <div v-if="secondaryLyricText" class="fm-lyric-next">
                {{ secondaryLyricText }}
              </div>
            </template>
            <div v-else class="fm-lyric-empty">
              {{ player.lyricsLoading ? t('common.loading') : t('np.mosaicNoLyrics') }}
            </div>
          </div>

          <div class="fm-hero-controls">
            <div class="fm-transport-group">
              <button
                type="button"
                class="fm-ctl-btn am-tap"
                :aria-label="player.isPlaying ? 'Pause' : 'Play'"
                data-folia-play-btn
                @click.stop="player.togglePlay()"
              >
                <Icon :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-4 h-4" />
              </button>
              <button
                type="button"
                class="fm-ctl-btn am-tap"
                aria-label="Previous"
                data-folia-prev-btn
                @click.stop="player.previous(true)"
              >
                <Icon :icon="iconPlayerTrackPrevFilled" class="w-3.5 h-3.5" />
              </button>
              <button
                type="button"
                class="fm-ctl-btn am-tap"
                aria-label="Next"
                data-folia-next-btn
                @click.stop="player.next()"
              >
                <Icon :icon="iconPlayerTrackNextFilled" class="w-3.5 h-3.5" />
              </button>
              <button
                type="button"
                class="fm-ctl-btn am-tap"
                aria-label="Play Mode"
                data-folia-mode-btn
                @click.stop="player.cyclePlayMode()"
              >
                <Icon :icon="playModeIcon" class="w-3.5 h-3.5" />
              </button>
            </div>
            <span class="fm-time-readout tabular-nums">
              {{ fmtMmSs(displayElapsedMs) }} / {{ fmtMmSs(player.durationMs) }}
            </span>
          </div>
        </div>

        <div
          class="fm-edge-scrub-hit"
          data-folia-scrubber
          @touchstart.stop
          @touchmove.stop
          @touchend.stop
          @pointerdown="onScrubDown"
          @pointermove="onScrubMove"
          @pointerup="finishScrub($event, true)"
          @pointercancel="finishScrub($event, false)"
        >
          <div class="fm-edge-scrub-track" :class="{ 'is-scrubbing': scrubbing }">
            <div
              class="fm-edge-scrub-fill"
              :style="{
                width: `${progressRatio * 100}%`,
                backgroundColor: accentHex,
              }"
            />
          </div>
        </div>
      </div>
    </div>

    <!-- Subtle Soft Outer Vignette -->
    <div class="fm-vignette" />

    <!-- Subtle Recenter Pill (appears only when user pans far from the in-grid 2x2 hero) -->
    <Transition name="fm-pill-fade">
      <button
        v-if="heroOffscreen"
        type="button"
        class="fm-recenter-pill am-tap"
        data-folia-recenter-btn
        @touchstart.stop
        @click.stop="echoSystem.haptic('light'); recenterOnHero(true)"
      >
        <Icon :icon="iconCurrentLocation" class="w-3.5 h-3.5 shrink-0" />
        <span>{{ t('np.mosaicRecenter') }}</span>
      </button>
    </Transition>
  </div>
</template>

<style scoped>
.fm-root {
  position: relative;
  width: 100%;
  height: 100%;
  background: #07080d;
  overflow: hidden;
  user-select: none;
  touch-action: none;
  cursor: grab;
}

.fm-root:active {
  cursor: grabbing;
}

.fm-world {
  position: absolute;
  top: 0;
  left: 0;
  will-change: transform;
  backface-visibility: hidden;
}

.fm-tile {
  position: absolute;
  top: 0;
  left: 0;
  border: 0;
  padding: 0;
  border-radius: 5px;
  overflow: hidden;
  background: #141722;
  text-align: left;
  cursor: pointer;
  will-change: transform;
  backface-visibility: hidden;
}

.fm-tile.is-current {
  box-shadow: inset 0 0 0 1.5px rgba(255, 255, 255, 0.55);
}

.fm-tile-img {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
  filter: brightness(0.68) saturate(0.88);
  pointer-events: none;
}

.fm-tile:active .fm-tile-img {
  filter: brightness(0.88);
}

.fm-tile-fallback {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  background: linear-gradient(145deg, #1b2030 0%, #10131e 100%);
}

.fm-tile-scrim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  pointer-events: none;
  background: linear-gradient(
    180deg,
    rgba(6, 8, 12, 0.34) 0%,
    rgba(6, 8, 12, 0.08) 42%,
    rgba(6, 8, 12, 0.80) 100%
  );
}

.fm-tile-badge {
  position: absolute;
  top: 5px;
  left: 5px;
  z-index: 2;
  font-size: 9px;
  font-weight: 600;
  letter-spacing: 0.04em;
  color: rgba(255, 255, 255, 0.64);
  padding: 1px 4px;
  border-radius: 3px;
  background: rgba(8, 10, 16, 0.48);
  pointer-events: none;
}

.fm-tile-title {
  position: absolute;
  left: 6px;
  right: 6px;
  bottom: 5px;
  z-index: 2;
  font-size: 10.5px;
  font-weight: 600;
  line-height: 1.2;
  color: rgba(255, 255, 255, 0.88);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  pointer-events: none;
  text-shadow: 0 1px 4px rgba(0, 0, 0, 0.85);
}

/* ==================== Flush In-Grid 2x2 Hero Tile ==================== */
.fm-hero-card {
  position: absolute;
  top: 0;
  left: 0;
  z-index: 8;
  border-radius: 8px;
  border-width: 1.5px;
  border-style: solid;
  overflow: hidden;
  background: #10131c;
  will-change: transform;
  backface-visibility: hidden;
  transition: transform 280ms var(--spring-ease), border-color 280ms ease;
}

.fm-hero-bg {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
  transform: scale(1.02);
  pointer-events: none;
}

.fm-hero-bg-empty {
  background: linear-gradient(145deg, #252b42 0%, #111420 100%);
}

.fm-hero-scrim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  pointer-events: none;
  background: linear-gradient(
    180deg,
    rgba(8, 10, 16, 0.64) 0%,
    rgba(8, 10, 16, 0.42) 38%,
    rgba(8, 10, 16, 0.56) 72%,
    rgba(6, 8, 14, 0.90) 100%
  );
}

.fm-hero-content {
  position: relative;
  z-index: 2;
  width: 100%;
  height: 100%;
  padding: 10px 12px 10px;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
}

.fm-hero-header {
  min-width: 0;
}

.fm-status-row {
  display: inline-flex;
  align-items: center;
  gap: 5px;
}

.fm-status-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex-shrink: 0;
}

.fm-status-text {
  font-size: 9px;
  font-weight: 700;
  letter-spacing: 0.05em;
  color: rgba(255, 255, 255, 0.78);
}

.fm-track-title {
  margin-top: 2px;
  font-size: 13.5px;
  font-weight: 700;
  line-height: 1.24;
  color: #ffffff;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  text-shadow: 0 2px 10px rgba(0, 0, 0, 0.55);
}

.fm-track-artist {
  font-size: 10.5px;
  font-weight: 500;
  color: rgba(255, 255, 255, 0.70);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fm-lyrics-stage {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 4px;
  padding: 4px 0;
  cursor: pointer;
}

.fm-lyric-active {
  font-size: 17px;
  font-weight: 800;
  line-height: 1.3;
  letter-spacing: -0.01em;
  color: transparent;
  -webkit-background-clip: text;
  background-clip: text;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
  filter: drop-shadow(0 2px 8px rgba(0, 0, 0, 0.65));
}

.fm-lyric-next {
  font-size: 11.5px;
  font-weight: 500;
  line-height: 1.28;
  color: rgba(255, 255, 255, 0.64);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  text-shadow: 0 1px 6px rgba(0, 0, 0, 0.6);
}

.fm-lyric-empty {
  font-size: 12.5px;
  font-weight: 600;
  color: rgba(255, 255, 255, 0.58);
}

.fm-hero-controls {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding-bottom: 2px;
}

.fm-transport-group {
  display: inline-flex;
  align-items: center;
  gap: 3px;
}

.fm-ctl-btn {
  width: 26px;
  height: 26px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.10);
  color: rgba(255, 255, 255, 0.94);
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.fm-time-readout {
  font-size: 9.5px;
  font-weight: 600;
  color: rgba(255, 255, 255, 0.72);
  letter-spacing: 0.02em;
  flex-shrink: 0;
}

.fm-edge-scrub-hit {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  z-index: 5;
  height: 14px;
  display: flex;
  align-items: flex-end;
  cursor: pointer;
  touch-action: none;
}

.fm-edge-scrub-track {
  width: 100%;
  height: 2.5px;
  background: rgba(255, 255, 255, 0.20);
  overflow: hidden;
  transition: height 140ms ease;
}

.fm-edge-scrub-track.is-scrubbing {
  height: 5px;
}

.fm-edge-scrub-fill {
  height: 100%;
  border-radius: 0 999px 999px 0;
}

.fm-vignette {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 12;
  pointer-events: none;
  background: radial-gradient(
    ellipse at center,
    rgba(6, 8, 14, 0) 48%,
    rgba(6, 8, 14, 0.44) 100%
  );
}

.fm-recenter-pill {
  position: absolute;
  left: max(var(--safe-left), 16px);
  bottom: max(var(--safe-bottom), 14px);
  z-index: 20;
  height: 30px;
  padding: 0 12px;
  border-radius: 999px;
  border: 0.5px solid rgba(255, 255, 255, 0.24);
  background: rgba(14, 18, 30, 0.72);
  color: rgba(255, 255, 255, 0.94);
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  font-weight: 600;
  box-shadow: 0 8px 22px rgba(0, 0, 0, 0.44);
}

.fm-pill-fade-enter-active,
.fm-pill-fade-leave-active {
  transition: opacity 200ms ease, transform 220ms var(--spring-ease);
}
.fm-pill-fade-enter-from,
.fm-pill-fade-leave-to {
  opacity: 0;
  transform: translate3d(0, 8px, 0);
}
</style>
