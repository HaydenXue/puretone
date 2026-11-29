<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconRepeat from '@iconify/icons-tabler/repeat';
import iconRepeatOnce from '@iconify/icons-tabler/repeat-once';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import {
  computeCoverFlowCanvasCard,
  hitTestCoverFlowCanvasCard,
  stepCriticallyDampedSpring,
  type CoverFlowCanvasCardGeometry,
} from '@/utils/heroMorph';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';

const props = defineProps<{
  active: boolean;
}>();

const player = usePlayerStore();
const { t } = useI18n();

const stageRef = ref<HTMLElement | null>(null);
const canvasRef = ref<HTMLCanvasElement | null>(null);
const centerIndex = ref(Math.max(0, player.currentIndex));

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

// ---- Bounded LRU Cover Cache (Non-CORS CDN Safe) ----
interface CachedCover {
  img: HTMLImageElement;
  status: 'loading' | 'ready' | 'error';
  lastUsed: number;
}

const MAX_CACHE = 120;
const MAX_CONCURRENT = 6;
const coverCache = new Map<string, CachedCover>();
const loadQueue: string[] = [];
let inFlightLoads = 0;

function pumpImageQueue() {
  if (!props.active) return;
  while (inFlightLoads < MAX_CONCURRENT && loadQueue.length > 0) {
    const url = loadQueue.shift();
    if (!url) continue;
    const entry = coverCache.get(url);
    if (!entry || entry.status !== 'loading') continue;
    inFlightLoads += 1;
    entry.img.onload = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'ready';
      markDirty();
      pumpImageQueue();
    };
    entry.img.onerror = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'error';
      pumpImageQueue();
    };
    entry.img.src = url;
  }
}

function getCoverImage(url: string): HTMLImageElement | null {
  const clean = String(url || '').trim();
  if (!clean) return null;
  const now = performance.now();
  const existing = coverCache.get(clean);
  if (existing) {
    existing.lastUsed = now;
    return existing.status === 'ready' ? existing.img : null;
  }
  const img = new Image();
  img.decoding = 'async';
  img.referrerPolicy = 'no-referrer';
  coverCache.set(clean, { img, status: 'loading', lastUsed: now });
  if (coverCache.size > MAX_CACHE) {
    const oldest = Array.from(coverCache.entries()).sort((a, b) => a[1].lastUsed - b[1].lastUsed);
    const over = oldest.length - MAX_CACHE;
    for (let i = 0; i < over; i += 1) {
      coverCache.delete(oldest[i][0]);
    }
  }
  loadQueue.push(clean);
  pumpImageQueue();
  return null;
}

// ---- Single-Canvas State (Zero DOM Layer Culling!) ----
let stageW = 760;
let stageH = 260;
let cardSize = 156;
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
let lastCanvasW = 0;
let lastCanvasH = 0;
let lastDpr = 1;
let lastHapticIdx = Math.max(0, player.currentIndex);
let lastHitItems: Array<{ index: number; geom: CoverFlowCanvasCardGeometry }> = [];

function traceRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  radius: number,
) {
  const r = Math.max(0, Math.min(radius, Math.min(w, h) / 2));
  ctx.beginPath();
  if (r <= 0.25) {
    ctx.rect(x, y, w, h);
    return;
  }
  ctx.moveTo(x + r, y);
  ctx.lineTo(x + w - r, y);
  ctx.quadraticCurveTo(x + w, y, x + w, y + r);
  ctx.lineTo(x + w, y + h - r);
  ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
  ctx.lineTo(x + r, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - r);
  ctx.lineTo(x, y + r);
  ctx.quadraticCurveTo(x, y, x + r, y);
  ctx.closePath();
}

function getAspectCropRect(img: HTMLImageElement, targetRatio: number) {
  const iw = img.naturalWidth || img.width || 1;
  const ih = img.naturalHeight || img.height || 1;
  const imgRatio = iw / ih;
  if (imgRatio > targetRatio) {
    const sw = ih * targetRatio;
    return { sx: (iw - sw) * 0.5, sy: 0, sw, sh: ih };
  }
  const sh = iw / targetRatio;
  return { sx: 0, sy: (ih - sh) * 0.5, sw: iw, sh };
}

function drawPerspectiveTiltedCard(
  ctx: CanvasRenderingContext2D,
  img: HTMLImageElement | null,
  fallbackColor: string,
  g: CoverFlowCanvasCardGeometry,
) {
  const slices = 14;
  const xStart = g.cx - g.drawW / 2;
  const sliceDestW = g.drawW / slices;
  const crop = img ? getAspectCropRect(img, 1) : null;

  ctx.save();
  ctx.globalAlpha = g.alpha;

  // Soft floor reflection shadow ellipse
  ctx.fillStyle = `rgba(0, 0, 0, ${(0.28 * g.alpha).toFixed(3)})`;
  ctx.beginPath();
  const maxH = Math.max(g.leftH, g.rightH);
  ctx.ellipse(g.cx, g.cy + maxH * 0.5 + 8, g.drawW * 0.44, 5.5, 0, 0, Math.PI * 2);
  ctx.fill();

  for (let s = 0; s < slices; s += 1) {
    const t0 = s / slices;
    const t1 = (s + 1) / slices;
    const hMid = g.leftH + (g.rightH - g.leftH) * ((t0 + t1) * 0.5);
    const dx = xStart + s * sliceDestW;
    const dy = g.cy - hMid / 2;
    const dw = sliceDestW + 0.75; // +0.75px seam overlap prevents sub-pixel hairlines

    if (img && crop) {
      const sx = crop.sx + crop.sw * t0;
      const sw = Math.max(1, crop.sw / slices);
      ctx.drawImage(img, sx, crop.sy, sw, crop.sh, dx, dy, dw, hMid);
    } else {
      ctx.fillStyle = fallbackColor;
      ctx.fillRect(dx, dy, dw, hMid);
    }
  }

  // Smooth trapezoid depth shading + subtle crisp glass outline
  const leftTop = g.cy - g.leftH / 2;
  const leftBot = g.cy + g.leftH / 2;
  const rightTop = g.cy - g.rightH / 2;
  const rightBot = g.cy + g.rightH / 2;
  const xEnd = xStart + g.drawW;

  ctx.beginPath();
  ctx.moveTo(xStart, leftTop);
  ctx.lineTo(xEnd, rightTop);
  ctx.lineTo(xEnd, rightBot);
  ctx.lineTo(xStart, leftBot);
  ctx.closePath();

  if (g.shadeAlpha > 0.01) {
    const shadeGrad = ctx.createLinearGradient(xStart, 0, xEnd, 0);
    if (g.offset < 0) {
      shadeGrad.addColorStop(0, `rgba(6, 8, 16, ${(g.shadeAlpha * 1.15).toFixed(3)})`);
      shadeGrad.addColorStop(1, `rgba(6, 8, 16, ${(g.shadeAlpha * 0.3).toFixed(3)})`);
    } else {
      shadeGrad.addColorStop(0, `rgba(6, 8, 16, ${(g.shadeAlpha * 0.3).toFixed(3)})`);
      shadeGrad.addColorStop(1, `rgba(6, 8, 16, ${(g.shadeAlpha * 1.15).toFixed(3)})`);
    }
    ctx.fillStyle = shadeGrad;
    ctx.fill();
  }

  ctx.strokeStyle = 'rgba(255, 255, 255, 0.20)';
  ctx.lineWidth = 0.85;
  ctx.stroke();
  ctx.restore();
}

function drawCenterFocusedCard(
  ctx: CanvasRenderingContext2D,
  img: HTMLImageElement | null,
  fallbackColor: string,
  g: CoverFlowCanvasCardGeometry,
  isPlayingThis: boolean,
  eqPhaseMs: number,
) {
  const w = g.drawW;
  const h = (g.leftH + g.rightH) * 0.5;
  const x = g.cx - w / 2;
  const y = g.cy - h / 2;
  const radius = Math.round(Math.max(12, Math.min(18, w * 0.1)));

  ctx.save();
  ctx.globalAlpha = g.alpha;

  // Ambient floor contact shadow
  ctx.fillStyle = 'rgba(0, 0, 0, 0.42)';
  ctx.beginPath();
  ctx.ellipse(g.cx, y + h + 10, w * 0.44, 7, 0, 0, Math.PI * 2);
  ctx.fill();

  traceRoundedRect(ctx, x, y, w, h, radius);
  ctx.clip();

  ctx.fillStyle = fallbackColor;
  ctx.fillRect(x, y, w, h);

  if (img) {
    const crop = getAspectCropRect(img, w / Math.max(1, h));
    ctx.drawImage(img, crop.sx, crop.sy, crop.sw, crop.sh, x, y, w, h);
  } else {
    // Centered subtle music glyph fallback
    ctx.fillStyle = 'rgba(255, 255, 255, 0.34)';
    ctx.font = '700 28px sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('♪', g.cx, g.cy);
  }

  if (isPlayingThis) {
    const pillW = 26;
    const pillH = 18;
    const px = x + w - pillW - 9;
    const py = y + h - pillH - 9;
    traceRoundedRect(ctx, px, py, pillW, pillH, 9);
    ctx.fillStyle = 'rgba(10, 12, 20, 0.68)';
    ctx.fill();
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.24)';
    ctx.lineWidth = 0.75;
    ctx.stroke();

    ctx.fillStyle = '#ffffff';
    for (let b = 0; b < 3; b += 1) {
      const barH = player.isPlaying
        ? 4 + 5.5 * (0.5 + 0.5 * Math.sin(eqPhaseMs * 0.008 + b * 1.4))
        : 4.5 + (b === 1 ? 2.5 : 0);
      ctx.fillRect(px + 6 + b * 5.2, py + pillH - 4.5 - barH, 2.4, barH);
    }
  }

  ctx.restore();

  // Sharp glass border around focused card
  ctx.save();
  ctx.globalAlpha = g.alpha;
  traceRoundedRect(ctx, x + 0.5, y + 0.5, w - 1, h - 1, radius);
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.44)';
  ctx.lineWidth = 1.1;
  ctx.stroke();
  ctx.restore();
}

function renderCanvas(nowMs: number) {
  const canvas = canvasRef.value;
  if (!canvas || stageW <= 0 || stageH <= 0) return;

  const dpr = Math.min(2.5, Math.max(1, window.devicePixelRatio || 1));
  const pxW = Math.round(stageW * dpr);
  const pxH = Math.round(stageH * dpr);
  if (lastCanvasW !== pxW || lastCanvasH !== pxH || lastDpr !== dpr) {
    canvas.width = pxW;
    canvas.height = pxH;
    lastCanvasW = pxW;
    lastCanvasH = pxH;
    lastDpr = dpr;
  }

  const ctx = canvas.getContext('2d');
  if (!ctx) return;

  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, stageW, stageH);

  const total = player.queue.length;
  if (!total) {
    lastHitItems = [];
    return;
  }

  const center = Math.max(0, Math.min(total - 1, Math.round(scrollPos)));
  const start = Math.max(0, center - 4);
  const end = Math.min(total - 1, center + 4);
  const cx = stageW * 0.5;
  const cy = stageH * 0.5;

  const items: Array<{ index: number; geom: CoverFlowCanvasCardGeometry; coverUrl: string; isPlayingThis: boolean }> = [];
  for (let i = start; i <= end; i += 1) {
    const song = player.queue[i];
    if (!song) continue;
    const geom = computeCoverFlowCanvasCard(i - scrollPos, cardSize, cx, cy);
    items.push({
      index: i,
      geom,
      coverUrl: song.coverUrl || '',
      isPlayingThis: i === player.currentIndex,
    });
  }

  // Strictly sort back-to-front by zOrder so focused center card is ALWAYS drawn last on top!
  items.sort((a, b) => a.geom.zOrder - b.geom.zOrder);
  lastHitItems = items;

  for (let k = 0; k < items.length; k += 1) {
    const it = items[k];
    if (it.geom.alpha <= 0.01) continue;
    const img = getCoverImage(it.coverUrl);
    const fb = CARD_FALLBACK_COLORS[it.index % CARD_FALLBACK_COLORS.length];
    if (Math.abs(it.geom.offset) < 0.04) {
      drawCenterFocusedCard(ctx, img, fb, it.geom, it.isPlayingThis, nowMs);
    } else {
      drawPerspectiveTiltedCard(ctx, img, fb, it.geom);
    }
  }
}

function measureStage() {
  const el = stageRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  const w = Math.round(rect.width);
  const h = Math.round(rect.height);
  if (w < 120 || h < 80) return;
  stageW = w;
  stageH = h;
  cardSize = Math.round(Math.max(100, Math.min(182, (h - 22) * 0.78, w * 0.25)));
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
    } else {
      needMore = true;
    }
  }

  if (player.isPlaying && isFocusedCurrent.value) {
    dirty = true;
    needMore = true;
  }

  if (dirty) {
    renderCanvas(now);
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
  ensureRaf();
}

function getLocalPoint(clientX: number, clientY: number) {
  const el = stageRef.value;
  if (!el) return { x: clientX, y: clientY };
  const rect = el.getBoundingClientRect();
  return { x: clientX - rect.left, y: clientY - rect.top };
}

function onPointerDown(e: PointerEvent) {
  if (!props.active || !player.queue.length || (e.button !== 0 && e.pointerType === 'mouse')) return;
  e.stopPropagation();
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
    canvasRef.value?.setPointerCapture(e.pointerId);
  } catch {
    // ignore
  }
}

function onPointerMove(e: PointerEvent) {
  if (!isDragging || e.pointerId !== activePointerId) return;
  const dx = e.clientX - dragStartX;
  if (Math.abs(dx) > 7) didDragMove = true;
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

function onPointerUp(e: PointerEvent) {
  if (e.pointerId !== activePointerId) return;
  isDragging = false;
  activePointerId = -1;
  try {
    canvasRef.value?.releasePointerCapture(e.pointerId);
  } catch {
    // ignore
  }

  if (didDragMove) {
    const projected = scrollPos + Math.max(-5, Math.min(5, velocity * 0.24));
    springToIndex(projected, Math.max(-16, Math.min(16, velocity * 0.5)));
    return;
  }

  const pt = getLocalPoint(e.clientX, e.clientY);
  const hit = hitTestCoverFlowCanvasCard(lastHitItems, pt.x, pt.y);
  if (!hit) return;

  if (Math.abs(hit.index - scrollPos) > 0.35) {
    echoSystem.haptic('selection');
    springToIndex(hit.index);
    return;
  }
  if (hit.index === player.currentIndex) {
    void player.togglePlay();
  } else {
    echoSystem.haptic('medium');
    void player.playQueue(player.queue, hit.index);
  }
}

function onWheel(e: WheelEvent) {
  if (!player.queue.length) return;
  const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
  if (Math.abs(delta) < 4) return;
  springToIndex(Math.round(scrollPos) + (delta > 0 ? 1 : -1));
}

function playFocusedTrack() {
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
      } else {
        scrollPos = nextIdx;
        centerIndex.value = nextIdx;
        lastHapticIdx = nextIdx;
      }
    }
  },
);

watch(
  () => [props.active, player.queue.length, player.isPlaying],
  ([isAct]) => {
    if (isAct) {
      if (player.currentIndex >= 0 && !isDragging) {
        stopAnim();
        scrollPos = player.currentIndex;
        centerIndex.value = player.currentIndex;
        lastHapticIdx = player.currentIndex;
      }
      measureStage();
      pumpImageQueue();
      markDirty();
    } else {
      stopAnim();
    }
  },
  { immediate: true },
);

let resizeObs: ResizeObserver | null = null;
onMounted(() => {
  measureStage();
  if (typeof ResizeObserver !== 'undefined' && stageRef.value) {
    resizeObs = new ResizeObserver(() => measureStage());
    resizeObs.observe(stageRef.value);
  }
  if (props.active) markDirty();
});

onUnmounted(() => {
  stopAnim();
  resizeObs?.disconnect();
  resizeObs = null;
});
</script>

<template>
  <div class="cf-root" data-coverflow-stage>
    <!-- Single-Canvas 120Hz 3D Perspective Cover Flow (Zero DOM GPU-layer / positive-Z drop bugs!) -->
    <div
      ref="stageRef"
      class="cf-stage"
      @wheel.passive="onWheel"
    >
      <canvas
        ref="canvasRef"
        class="cf-canvas"
        data-coverflow-canvas
        @pointerdown="onPointerDown"
        @pointermove="onPointerMove"
        @pointerup="onPointerUp"
        @pointercancel="onPointerUp"
      />
    </div>

    <!-- Compact Centered Track Metadata + Independent Floating Glass Controls -->
    <div v-if="focusedSong" class="cf-bottom-bar" @touchstart.stop>
      <div class="cf-meta-block">
        <div class="flex items-center justify-center gap-2 min-w-0">
          <span class="text-[15px] font-bold text-white truncate max-w-[48vw] leading-tight">
            {{ focusedSong.title }}
          </span>
          <span
            v-if="isFocusedCurrent && player.sourceTag"
            class="px-1.5 py-0.5 rounded-[5px] bg-white/15 text-white/90 text-[9.5px] font-semibold shrink-0"
          >
            {{ player.sourceTag }}
          </span>
        </div>
        <div class="text-[11.5px] text-white/65 truncate mt-0.5 leading-tight">
          {{ focusedSong.artist }}
          <span v-if="focusedSong.album" class="opacity-65"> · {{ focusedSong.album }}</span>
          <span class="opacity-55 ml-1.5 tabular-nums">{{ centerIndex + 1 }} / {{ player.queue.length }}</span>
        </div>
      </div>

      <div class="cf-controls-row">
        <button
          type="button"
          class="cf-icon-btn am-tap"
          :aria-label="t('song.favorite')"
          @click="player.currentSong && player.toggleFavorite(player.currentSong)"
        >
          <Icon
            :icon="player.isCurrentFavorite ? iconHeartFilled : iconHeart"
            class="w-4.5 h-4.5"
            :class="player.isCurrentFavorite ? 'text-[#ff375f]' : 'text-white/85'"
          />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          aria-label="上一首"
          @click="player.previous(true)"
        >
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-5.5 h-5.5 text-white" />
        </button>

        <button
          type="button"
          class="cf-primary-btn am-tap"
          @click="playFocusedTrack"
        >
          <Icon
            :icon="isFocusedCurrent && player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
            class="w-5.5 h-5.5"
          />
          <span v-if="!isFocusedCurrent" class="text-[11.5px] font-semibold pr-1">
            {{ t('common.play') }}
          </span>
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          aria-label="下一首"
          @click="player.next()"
        >
          <Icon :icon="iconPlayerTrackNextFilled" class="w-5.5 h-5.5 text-white" />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          :aria-label="playModeLabel"
          data-coverflow-playmode-btn
          @click="player.cyclePlayMode()"
        >
          <Icon :icon="playModeIcon" class="w-4.5 h-4.5 text-white/85" />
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
  padding: max(var(--safe-top), 42px) max(var(--safe-right), 18px) max(var(--safe-bottom), 10px) max(var(--safe-left), 18px);
  overflow: hidden;
  user-select: none;
}

.cf-stage {
  position: relative;
  flex: 1;
  min-height: 0;
  width: 100%;
  overflow: hidden;
}

.cf-canvas {
  display: block;
  width: 100%;
  height: 100%;
  touch-action: none;
  cursor: grab;
}

.cf-canvas:active {
  cursor: grabbing;
}

.cf-bottom-bar {
  position: relative;
  z-index: 20;
  transform: translateZ(0);
  flex-shrink: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 4px;
  padding: 2px 12px 0;
}

.cf-meta-block {
  text-align: center;
  max-width: 78vw;
}

.cf-controls-row {
  display: inline-flex;
  align-items: center;
  gap: 12px;
  padding: 4px 12px;
  border-radius: 999px;
  background: linear-gradient(180deg, rgba(255, 255, 255, 0.16) 0%, rgba(255, 255, 255, 0.08) 100%);
  border: 0.5px solid rgba(255, 255, 255, 0.20);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.24), 0 8px 22px rgba(0, 0, 0, 0.24);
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
