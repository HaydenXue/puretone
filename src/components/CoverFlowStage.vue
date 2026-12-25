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
import iconDisc from '@iconify/icons-tabler/disc';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconCompass from '@iconify/icons-tabler/compass';
import iconFocusCentered from '@iconify/icons-tabler/focus-centered';
import iconMusic from '@iconify/icons-tabler/music';
import type { MeluneLandscapeStageOptions } from '@/services/plugins/types';
import {
  computeCoverFlowCanvasCard,
  computeGravityScrollVelocity,
  stepCriticallyDampedSpring,
  type CoverFlowProjectionOptions,
  type GravityScrollSensitivity,
} from '@/utils/heroMorph';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { useGravityParallax } from '@/composables/useGravityParallax';

const props = defineProps<{
  active: boolean;
  stageOptions?: MeluneLandscapeStageOptions;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const ui = useUiStore();
const { t } = useI18n();

const stageRef = ref<HTMLElement | null>(null);
const canvasRef = ref<HTMLCanvasElement | null>(null);
const centerIndex = ref(Math.max(0, player.currentIndex));
const cardSizePx = ref(196);
const controlsVisible = ref(true);

const coverFlowStyle = computed<'coda' | 'aurora'>(() =>
  props.stageOptions?.coverFlowStyle === 'aurora' ? 'aurora' : 'coda',
);
const isLightGallery = computed(() => coverFlowStyle.value === 'coda' && !settings.isDark);
const showVinylDisc = ref(props.stageOptions?.coverFlowStyle === 'aurora' && props.stageOptions?.showVinyl !== false);

const gravityScrollEnabled = ref(props.stageOptions?.gravityScroll !== false && settings.gravity3dParallax);
const gravityScrollActive = computed(
  () =>
    props.active &&
    gravityScrollEnabled.value &&
    !settings.desktopLowGpuMode &&
    props.stageOptions?.gravityParallax !== false,
);
const gravitySensitivity = computed<GravityScrollSensitivity>(
  () => props.stageOptions?.gravityScrollSensitivity || 'normal',
);

const {
  tiltX: gravityTiltX,
  tiltY: gravityTiltY,
  mode: gravitySensorMode,
  permissionNeeded: iosMotionPermissionNeeded,
  recalibrate: recalibrateGravity,
  requestIosMotionPermission,
} = useGravityParallax({
  active: () => gravityScrollActive.value,
  containerRef: stageRef,
  strength: () => props.stageOptions?.gravityStrength || settings.gravity3dStrength || 'normal',
});

let controlsHideTimer: ReturnType<typeof setTimeout> | null = null;

watch([gravityTiltX, gravityTiltY], () => {
  if (props.active) {
    // Only continuous tilt-to-slide from real gyroscope (not accidental desktop mouse move!)
    if (gravitySensorMode.value === 'gyro' && Math.abs(gravityTiltX.value) > 0.25) {
      ensureRaf();
    }
    markDirty();
  }
});

const CARD_FALLBACK_COLORS: readonly string[] = [
  '#232b42',
  '#35223e',
  '#1d3533',
  '#3d232b',
  '#272c46',
  '#352d22',
];

function clearControlsTimer() {
  if (controlsHideTimer) {
    clearTimeout(controlsHideTimer);
    controlsHideTimer = null;
  }
}

function scheduleControlsAutoHide() {
  clearControlsTimer();
  if (coverFlowStyle.value === 'coda') {
    controlsVisible.value = true;
    return;
  }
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

const maxIndex = computed(() => Math.max(0, player.queue.length - 1));

const focusedSong = computed(() => {
  const idx = centerIndex.value;
  return idx >= 0 && idx < player.queue.length ? player.queue[idx] : null;
});

const isFocusedCurrent = computed(() => centerIndex.value === player.currentIndex);

const headerHeading = computed(() => {
  const alb = focusedSong.value?.album?.trim();
  if (player.queue.length > 1) return alb ? `${alb}` : '音乐库';
  return 'Cover Flow';
});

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

const projectionTuning = computed<CoverFlowProjectionOptions>(() => {
  if (coverFlowStyle.value === 'coda') {
    return {
      codaGeometry: true,
      spreadRatio: 0.62,
      outerStepRatio: 0.25,
      baseTiltDeg: 64,
      maxTiltDeg: 66,
    };
  }
  const compactSpread = props.stageOptions?.coverFlowSpread === 'compact';
  return compactSpread
    ? { spreadRatio: 0.72, outerStepRatio: 0.36, baseTiltDeg: 22, maxTiltDeg: 38 }
    : { spreadRatio: 0.84, outerStepRatio: 0.46, baseTiltDeg: 24, maxTiltDeg: 40 };
});

// ==================== Pure GPU 120Hz Single-Canvas Coda Cover Flow Engine ====================

interface CoverImageEntry {
  img: HTMLImageElement;
  status: 'loading' | 'ready' | 'error';
}

const MAX_IMAGE_CACHE = 96;
const MAX_SPRITE_CACHE = 56;
const MAX_CONCURRENT_LOADS = 6;
const imageCache = new Map<string, CoverImageEntry>();
const spriteCache = new Map<string, HTMLCanvasElement>();
const loadQueue: string[] = [];
let inFlightLoads = 0;

let reflectScratchCanvas: HTMLCanvasElement | null = null;
let lastCanvasDpr = 1;

let stageW = 844;
let stageH = 390;
let deckPos = Math.max(0, player.currentIndex);
let deckTarget = deckPos;
let deckVel = 0;
let vinylReveal = showVinylDisc.value ? 1 : 0;
let vinylAngleRad = 0;
let isDragging = false;
let didDrag = false;
let dragStartX = 0;
let dragStartY = 0;
let dragStartPos = 0;
let lastDragX = 0;
let lastDragTs = 0;
let dragVelPx = 0;
let activePointerId = -1;
let wheelSnapTimer: ReturnType<typeof setTimeout> | null = null;
let lastGravityHapticIndex = -1;
let wasGravityDriving = false;

interface DrawnCardHitBox {
  index: number;
  left: number;
  right: number;
  top: number;
  bottom: number;
  zDepth: number;
}
let lastDrawnHitBoxes: DrawnCardHitBox[] = [];

let rafId = 0;
let lastFrameTs = 0;
let dirty = true;

function markDirty() {
  dirty = true;
  ensureRaf();
}

function releaseCanvas(c: HTMLCanvasElement) {
  c.width = 0;
  c.height = 0;
}

function clearSpriteCaches() {
  spriteCache.forEach((c) => releaseCanvas(c));
  spriteCache.clear();
  if (reflectScratchCanvas) {
    releaseCanvas(reflectScratchCanvas);
    reflectScratchCanvas = null;
  }
}

function pumpCoverLoads() {
  if (!props.active) return;
  while (inFlightLoads < MAX_CONCURRENT_LOADS && loadQueue.length > 0) {
    const url = loadQueue.shift();
    if (!url) continue;
    const entry = imageCache.get(url);
    if (!entry || entry.status !== 'loading') continue;
    inFlightLoads += 1;
    entry.img.onload = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'ready';
      markDirty();
      pumpCoverLoads();
    };
    entry.img.onerror = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'error';
      pumpCoverLoads();
    };
    entry.img.src = url;
  }
}

function requestCoverImage(url: string): HTMLImageElement | null {
  const clean = String(url || '').trim();
  if (!clean) return null;
  const hit = imageCache.get(clean);
  if (hit) {
    imageCache.delete(clean);
    imageCache.set(clean, hit);
    return hit.status === 'ready' ? hit.img : null;
  }
  const img = new Image();
  img.decoding = 'async';
  img.referrerPolicy = 'no-referrer';
  imageCache.set(clean, { img, status: 'loading' });
  while (imageCache.size > MAX_IMAGE_CACHE) {
    const oldest = imageCache.keys().next().value;
    if (!oldest) break;
    imageCache.delete(oldest);
  }
  loadQueue.push(clean);
  pumpCoverLoads();
  return null;
}

function traceRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
) {
  const rr = Math.max(0, Math.min(r, w * 0.5, h * 0.5));
  ctx.beginPath();
  ctx.moveTo(x + rr, y);
  ctx.arcTo(x + w, y, x + w, y + h, rr);
  ctx.arcTo(x + w, y + h, x, y + h, rr);
  ctx.arcTo(x, y + h, x, y, rr);
  ctx.arcTo(x, y, x + w, y, rr);
  ctx.closePath();
}

function drawCoverFit(
  ctx: CanvasRenderingContext2D,
  img: HTMLImageElement,
  dx: number,
  dy: number,
  dw: number,
  dh: number,
) {
  const iw = img.naturalWidth || img.width;
  const ih = img.naturalHeight || img.height;
  if (!iw || !ih) return;
  const targetRatio = dw / dh;
  const imgRatio = iw / ih;
  let sx = 0;
  let sy = 0;
  let sw = iw;
  let sh = ih;
  if (imgRatio > targetRatio) {
    sw = ih * targetRatio;
    sx = (iw - sw) * 0.5;
  } else {
    sh = iw / targetRatio;
    sy = (ih - sh) * 0.5;
  }
  ctx.drawImage(img, sx, sy, sw, sh, dx, dy, dw, dh);
}

function getRoundedCardSprite(
  coverUrl: string,
  fallbackColor: string,
  spritePx: number,
  isCodaMode: boolean,
): HTMLCanvasElement | null {
  if (typeof document === 'undefined') return null;
  const img = requestCoverImage(coverUrl);
  const key = `${img ? coverUrl : `fb:${fallbackColor}`}|${spritePx}|${isCodaMode ? 'coda' : 'aurora'}`;
  const cached = spriteCache.get(key);
  if (cached) {
    spriteCache.delete(key);
    spriteCache.set(key, cached);
    return cached;
  }

  const off = document.createElement('canvas');
  off.width = spritePx;
  off.height = spritePx;
  const octx = off.getContext('2d');
  if (!octx) return null;

  // Coda Cover Flow uses crisp architectural sleeves (~3.2% corner radius)
  const radius = Math.round(spritePx * (isCodaMode ? 0.032 : 0.082));
  octx.save();
  traceRoundedRect(octx, 0, 0, spritePx, spritePx, radius);
  octx.clip();

  if (img) {
    drawCoverFit(octx, img, 0, 0, spritePx, spritePx);
  } else {
    const bg = octx.createLinearGradient(0, 0, spritePx, spritePx);
    bg.addColorStop(0, fallbackColor);
    bg.addColorStop(1, '#101320');
    octx.fillStyle = bg;
    octx.fillRect(0, 0, spritePx, spritePx);

    octx.fillStyle = 'rgba(255, 255, 255, 0.28)';
    const cx = spritePx * 0.5;
    const cy = spritePx * 0.52;
    const rNote = spritePx * 0.095;
    octx.beginPath();
    octx.ellipse(cx - rNote * 0.6, cy + rNote * 0.9, rNote, rNote * 0.72, -0.35, 0, Math.PI * 2);
    octx.fill();
    octx.fillRect(cx + rNote * 0.12, cy - rNote * 1.9, Math.max(4, spritePx * 0.032), rNote * 2.8);
    octx.fillRect(cx + rNote * 0.12, cy - rNote * 1.9, rNote * 1.35, Math.max(6, spritePx * 0.048));
  }

  if (!isCodaMode) {
    const sheen = octx.createLinearGradient(0, 0, 0, spritePx * 0.45);
    sheen.addColorStop(0, 'rgba(255, 255, 255, 0.16)');
    sheen.addColorStop(1, 'rgba(255, 255, 255, 0)');
    octx.fillStyle = sheen;
    octx.fillRect(0, 0, spritePx, spritePx * 0.45);
  }
  octx.restore();

  octx.strokeStyle = isCodaMode ? 'rgba(15, 23, 42, 0.10)' : 'rgba(255, 255, 255, 0.24)';
  octx.lineWidth = Math.max(1, spritePx * 0.004);
  traceRoundedRect(octx, 0.5, 0.5, spritePx - 1, spritePx - 1, Math.max(2, radius - 0.5));
  octx.stroke();

  spriteCache.set(key, off);
  while (spriteCache.size > MAX_SPRITE_CACHE) {
    const oldest = spriteCache.entries().next().value as [string, HTMLCanvasElement] | undefined;
    if (!oldest) break;
    spriteCache.delete(oldest[0]);
    releaseCanvas(oldest[1]);
  }
  return off;
}

function drawVinylBehindCenterCard(
  ctx: CanvasRenderingContext2D,
  cardCx: number,
  cardCy: number,
  cardSize: number,
  reveal: number,
  angleRad: number,
  coverImg: HTMLImageElement | null,
  accentHex: string,
) {
  if (reveal <= 0.02) return;
  const discR = cardSize * 0.445;
  const discCx = cardCx + cardSize * (0.04 + 0.36 * reveal);
  const discCy = cardCy;

  ctx.save();
  ctx.globalAlpha = Math.min(1, reveal * 1.15);
  ctx.translate(discCx, discCy);

  const shadow = ctx.createRadialGradient(0, 4, discR * 0.72, 0, 4, discR * 1.18);
  shadow.addColorStop(0, 'rgba(0, 0, 0, 0.46)');
  shadow.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = shadow;
  ctx.beginPath();
  ctx.arc(0, 4, discR * 1.18, 0, Math.PI * 2);
  ctx.fill();

  ctx.rotate(angleRad);

  const body = ctx.createRadialGradient(0, 0, discR * 0.14, 0, 0, discR);
  body.addColorStop(0, '#161820');
  body.addColorStop(0.55, '#0b0c12');
  body.addColorStop(0.86, '#151722');
  body.addColorStop(1, '#08090e');
  ctx.fillStyle = body;
  ctx.beginPath();
  ctx.arc(0, 0, discR, 0, Math.PI * 2);
  ctx.fill();

  ctx.strokeStyle = 'rgba(255, 255, 255, 0.055)';
  ctx.lineWidth = 0.85;
  for (let frac = 0.42; frac <= 0.92; frac += 0.085) {
    ctx.beginPath();
    ctx.arc(0, 0, discR * frac, 0, Math.PI * 2);
    ctx.stroke();
  }

  const labelR = discR * 0.34;
  ctx.save();
  ctx.beginPath();
  ctx.arc(0, 0, labelR, 0, Math.PI * 2);
  ctx.clip();
  if (coverImg) {
    drawCoverFit(ctx, coverImg, -labelR, -labelR, labelR * 2, labelR * 2);
  } else {
    ctx.fillStyle = accentHex;
    ctx.fillRect(-labelR, -labelR, labelR * 2, labelR * 2);
  }
  ctx.restore();

  ctx.fillStyle = '#090a10';
  ctx.beginPath();
  ctx.arc(0, 0, Math.max(3, discR * 0.068), 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();
}

function drawPerspectiveCard(
  ctx: CanvasRenderingContext2D,
  sprite: HTMLCanvasElement,
  cx: number,
  cy: number,
  size: number,
  yawDeg: number,
  opacity: number,
  isCenterFocused: boolean,
  accentHex: string,
  drawReflection: boolean,
  lightGallery: boolean,
  dpr: number,
): DrawnCardHitBox {
  const yawRad = (yawDeg * Math.PI) / 180;
  const cosYaw = Math.max(0.24, Math.cos(yawRad));
  const sinYaw = Math.sin(yawRad);
  const focal = Math.max(360, size * 2.85);

  const halfW = size * 0.5;
  const halfH = size * 0.5;
  const projX = (lx: number) => {
    const z = lx * sinYaw;
    const persp = focal / Math.max(80, focal + z);
    return { x: cx + lx * cosYaw * persp, persp };
  };

  const leftEdge = projX(-halfW);
  const rightEdge = projX(halfW);
  const minX = Math.min(leftEdge.x, rightEdge.x);
  const maxX = Math.max(leftEdge.x, rightEdge.x);
  const maxHalfH = halfH * Math.max(leftEdge.persp, rightEdge.persp);

  ctx.save();
  ctx.globalAlpha = Math.max(0, Math.min(1, opacity));

  // Crisp subtle floor contact shadow
  const shadowY = cy + halfH + 3;
  const shadowGrad = ctx.createRadialGradient(
    cx,
    shadowY,
    size * 0.1,
    cx,
    shadowY,
    Math.max(24, (maxX - minX) * 0.6),
  );
  if (lightGallery) {
    shadowGrad.addColorStop(0, isCenterFocused ? 'rgba(15, 23, 42, 0.22)' : 'rgba(15, 23, 42, 0.12)');
  } else {
    shadowGrad.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.54)' : 'rgba(0, 0, 0, 0.34)');
  }
  shadowGrad.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = shadowGrad;
  ctx.fillRect(minX - 20, shadowY - 10, maxX - minX + 40, 22);

  if (Math.abs(yawDeg) < 0.85) {
    const dx = cx - halfW;
    const dy = cy - halfH;
    if (isCenterFocused && coverFlowStyle.value === 'aurora') {
      ctx.save();
      const glow = ctx.createRadialGradient(cx, cy, size * 0.32, cx, cy, size * 0.78);
      glow.addColorStop(0, `${accentHex}44`);
      glow.addColorStop(1, 'rgba(0, 0, 0, 0)');
      ctx.fillStyle = glow;
      ctx.fillRect(dx - size * 0.35, dy - size * 0.35, size * 1.7, size * 1.7);
      ctx.restore();
    }
    ctx.drawImage(sprite, dx, dy, size, size);

    // Subtle Coda top-right translucent circular play affordance on centered cover
    if (isCenterFocused && coverFlowStyle.value === 'coda') {
      const btnR = Math.max(13, size * 0.085);
      const bx = dx + size - btnR - Math.max(8, size * 0.055);
      const by = dy + btnR + Math.max(8, size * 0.055);
      ctx.save();
      ctx.fillStyle = 'rgba(16, 18, 24, 0.52)';
      ctx.beginPath();
      ctx.arc(bx, by, btnR, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.36)';
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.fillStyle = '#ffffff';
      if (isFocusedCurrent.value && player.isPlaying) {
        const bw = Math.max(2.5, btnR * 0.22);
        const bh = btnR * 0.74;
        ctx.fillRect(bx - bw * 1.4, by - bh * 0.5, bw, bh);
        ctx.fillRect(bx + bw * 0.4, by - bh * 0.5, bw, bh);
      } else {
        const tr = btnR * 0.44;
        ctx.beginPath();
        ctx.moveTo(bx - tr * 0.65, by - tr * 0.9);
        ctx.lineTo(bx + tr * 1.05, by);
        ctx.lineTo(bx - tr * 0.65, by + tr * 0.9);
        ctx.closePath();
        ctx.fill();
      }
      ctx.restore();
    }
  } else {
    const slices = 24;
    const sw = sprite.width / slices;
    for (let i = 0; i < slices; i += 1) {
      const t0 = i / slices;
      const t1 = (i + 1) / slices;
      const lx0 = -halfW + t0 * size;
      const lx1 = -halfW + t1 * size;
      const p0 = projX(lx0);
      const p1 = projX(lx1);
      const x0 = p0.x;
      const x1 = p1.x;
      const stripW = Math.max(0.75, Math.abs(x1 - x0) + 0.65);
      const drawX = Math.min(x0, x1);
      const perspMid = (p0.persp + p1.persp) * 0.5;
      const drawH = size * perspMid;
      const drawY = cy - drawH * 0.5;
      ctx.drawImage(sprite, i * sw, 0, sw, sprite.height, drawX, drawY, stripW, drawH);
    }

    // Subtle Coda depth shading across angled covers
    const shadeGrad = ctx.createLinearGradient(minX, cy, maxX, cy);
    const farShade = lightGallery ? 'rgba(15, 23, 42, 0.22)' : 'rgba(0, 0, 0, 0.40)';
    const nearShade = lightGallery ? 'rgba(15, 23, 42, 0.02)' : 'rgba(0, 0, 0, 0.04)';
    if (yawDeg > 0) {
      shadeGrad.addColorStop(0, nearShade);
      shadeGrad.addColorStop(1, farShade);
    } else {
      shadeGrad.addColorStop(0, farShade);
      shadeGrad.addColorStop(1, nearShade);
    }
    ctx.fillStyle = shadeGrad;
    ctx.beginPath();
    ctx.moveTo(leftEdge.x, cy - halfH * leftEdge.persp);
    ctx.lineTo(rightEdge.x, cy - halfH * rightEdge.persp);
    ctx.lineTo(rightEdge.x, cy + halfH * rightEdge.persp);
    ctx.lineTo(leftEdge.x, cy + halfH * leftEdge.persp);
    ctx.closePath();
    ctx.fill();
  }

  // Native Canvas 42% Mirror Floor Reflection (matches Coda CoverFlowView.swift, ZERO CSS mask flicker!)
  if (drawReflection && typeof document !== 'undefined') {
    const reflH = Math.round(size * 0.42);
    const reflW = Math.max(16, Math.ceil(maxX - minX) + 4);
    if (!reflectScratchCanvas) {
      reflectScratchCanvas = document.createElement('canvas');
    }
    const rpxW = Math.max(16, Math.ceil(reflW * dpr));
    const rpxH = Math.max(16, Math.ceil(reflH * dpr));
    if (reflectScratchCanvas.width < rpxW || reflectScratchCanvas.height < rpxH) {
      reflectScratchCanvas.width = Math.max(reflectScratchCanvas.width, rpxW);
      reflectScratchCanvas.height = Math.max(reflectScratchCanvas.height, rpxH);
    }
    const rctx = reflectScratchCanvas.getContext('2d');
    if (rctx) {
      rctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      rctx.clearRect(0, 0, reflW, reflH);
      rctx.save();
      rctx.translate(0, reflH);
      rctx.scale(1, -1);

      const offsetX = minX - 2;
      if (Math.abs(yawDeg) < 0.85) {
        rctx.drawImage(
          sprite,
          0,
          sprite.height * 0.58,
          sprite.width,
          sprite.height * 0.42,
          2,
          0,
          size,
          reflH,
        );
      } else {
        const slices = 18;
        const sw = sprite.width / slices;
        for (let i = 0; i < slices; i += 1) {
          const t0 = i / slices;
          const t1 = (i + 1) / slices;
          const p0 = projX(-halfW + t0 * size);
          const p1 = projX(-halfW + t1 * size);
          const stripW = Math.max(0.75, Math.abs(p1.x - p0.x) + 0.65);
          const drawX = Math.min(p0.x, p1.x) - offsetX;
          const perspMid = (p0.persp + p1.persp) * 0.5;
          const sliceH = reflH * perspMid;
          rctx.drawImage(
            sprite,
            i * sw,
            sprite.height * 0.58,
            sw,
            sprite.height * 0.42,
            drawX,
            reflH - sliceH,
            stripW,
            sliceH,
          );
        }
      }
      rctx.restore();

      rctx.globalCompositeOperation = 'destination-in';
      const fade = rctx.createLinearGradient(0, 0, 0, reflH);
      if (lightGallery) {
        fade.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.36)' : 'rgba(0, 0, 0, 0.28)');
        fade.addColorStop(0.55, 'rgba(0, 0, 0, 0.11)');
        fade.addColorStop(1, 'rgba(0, 0, 0, 0)');
      } else {
        fade.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.38)' : 'rgba(0, 0, 0, 0.25)');
        fade.addColorStop(0.55, 'rgba(0, 0, 0, 0.10)');
        fade.addColorStop(1, 'rgba(0, 0, 0, 0)');
      }
      rctx.fillStyle = fade;
      rctx.fillRect(0, 0, reflW, reflH);
      rctx.globalCompositeOperation = 'source-over';

      const floorTop = cy + halfH + 2;
      ctx.drawImage(
        reflectScratchCanvas,
        0,
        0,
        Math.round(reflW * dpr),
        Math.round(reflH * dpr),
        offsetX,
        floorTop,
        reflW,
        reflH,
      );
    }
  }

  ctx.restore();
  return {
    index: -1,
    left: minX,
    right: maxX,
    top: cy - maxHalfH,
    bottom: cy + maxHalfH,
    zDepth: 0,
  };
}

function computeSafeCardSize(w: number, h: number): number {
  const scalePref = props.stageOptions?.coverFlowScale;
  const scaleFactor = scalePref === 'compact' ? 0.9 : scalePref === 'large' ? 1.04 : 1;
  const isCompactMobile = h < 500;
  // Coda CoverFlowGeometry proportion: min(400, max(112, min(h * 0.56, w * 0.36)))
  const topPad = isCompactMobile ? 38 : 54;
  const bottomPad = isCompactMobile ? 74 : 98;
  const usableH = Math.max(150, h - topPad - bottomPad);
  const maxByHeight = usableH / 1.32;
  const maxByWidth = w * (isCompactMobile ? 0.33 : 0.36);
  const raw = Math.min(maxByHeight, maxByWidth) * scaleFactor;
  return Math.max(114, Math.min(310, Math.round(raw)));
}

function renderFrame() {
  const el = stageRef.value;
  const canvas = canvasRef.value;
  if (!el || !canvas) return;

  const cw = el.clientWidth || Math.round(el.getBoundingClientRect().width);
  const ch = el.clientHeight || Math.round(el.getBoundingClientRect().height);
  if (cw > 40 && ch > 40 && (cw !== stageW || ch !== stageH)) {
    stageW = cw;
    stageH = ch;
    cardSizePx.value = computeSafeCardSize(stageW, stageH);
  }
  if (stageW <= 0 || stageH <= 0) return;

  const dpr = Math.min(2, Math.max(1, window.devicePixelRatio || 1));
  const pxW = Math.round(stageW * dpr);
  const pxH = Math.round(stageH * dpr);
  if (canvas.width !== pxW || canvas.height !== pxH || lastCanvasDpr !== dpr) {
    canvas.width = pxW;
    canvas.height = pxH;
    lastCanvasDpr = dpr;
  }

  const ctx = canvas.getContext('2d');
  if (!ctx) return;

  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

  const fluid = player.palette.fluidColors || ['#243665', '#3d2148', '#151c36', '#211530'];
  const accentHex = player.palette.accentDark || player.palette.accentLight || '#6b96ff';
  const isCoda = coverFlowStyle.value === 'coda';
  const lightGallery = isLightGallery.value;

  // 1. Stage backdrop: Pure Coda Mirror Gallery (Light White / Dark Obsidian) OR Aurora Cinema
  if (isCoda) {
    ctx.fillStyle = lightGallery ? '#fbfbfd' : '#08090e';
    ctx.fillRect(0, 0, stageW, stageH);
  } else {
    ctx.fillStyle = '#06070d';
    ctx.fillRect(0, 0, stageW, stageH);
    const g1 = ctx.createRadialGradient(stageW * 0.32, stageH * 0.28, 10, stageW * 0.32, stageH * 0.28, Math.max(stageW, stageH) * 0.68);
    g1.addColorStop(0, `${fluid[0] || '#243665'}72`);
    g1.addColorStop(1, 'rgba(6, 7, 13, 0)');
    ctx.fillStyle = g1;
    ctx.fillRect(0, 0, stageW, stageH);

    const g2 = ctx.createRadialGradient(stageW * 0.72, stageH * 0.68, 10, stageW * 0.72, stageH * 0.68, Math.max(stageW, stageH) * 0.62);
    g2.addColorStop(0, `${fluid[1] || '#3d2148'}5c`);
    g2.addColorStop(1, 'rgba(6, 7, 13, 0)');
    ctx.fillStyle = g2;
    ctx.fillRect(0, 0, stageW, stageH);
  }

  const total = player.queue.length;
  if (total === 0) {
    lastDrawnHitBoxes = [];
    return;
  }

  const cardSize = cardSizePx.value;
  const isCompactMobile = stageH < 500;
  const deckCy = stageH * (isCompactMobile ? 0.45 : 0.44);
  const deckCx = stageW * 0.5;

  // Subtle mirror floor plane transition below cover row
  const horizonY = deckCy + cardSize * 0.5 + 2;
  const floorGrad = ctx.createLinearGradient(0, horizonY, 0, stageH);
  if (lightGallery) {
    floorGrad.addColorStop(0, 'rgba(240, 242, 248, 0.55)');
    floorGrad.addColorStop(0.35, 'rgba(251, 251, 253, 0.92)');
    floorGrad.addColorStop(1, '#fbfbfd');
  } else {
    floorGrad.addColorStop(0, 'rgba(255, 255, 255, 0.035)');
    floorGrad.addColorStop(0.32, 'rgba(8, 9, 14, 0.45)');
    floorGrad.addColorStop(1, '#08090e');
  }
  ctx.fillStyle = floorGrad;
  ctx.fillRect(0, horizonY, stageW, stageH - horizonY);

  const centerSlot = Math.max(0, Math.min(total - 1, Math.round(deckPos)));
  const reach = isCoda ? 8 : 7;
  const start = Math.max(0, centerSlot - reach);
  const end = Math.min(total - 1, centerSlot + reach);
  const tuning = projectionTuning.value;
  const spritePx = Math.max(192, Math.min(440, Math.round(cardSize * dpr)));

  interface RenderSlot {
    index: number;
    offset: number;
    x: number;
    scale: number;
    yawDeg: number;
    opacity: number;
    zIndex: number;
  }

  const slots: RenderSlot[] = [];
  for (let i = start; i <= end; i += 1) {
    const offset = i - deckPos;
    const card = computeCoverFlowCanvasCard(offset, cardSize, deckCx, deckCy, tuning);
    if (card.alpha <= 0.01) continue;
    const yawDeg = (offset >= 0 ? 1 : -1) * ((card.angleRad * 180) / Math.PI);
    slots.push({
      index: i,
      offset,
      x: card.cx,
      scale: card.scale,
      yawDeg,
      opacity: card.alpha,
      zIndex: card.zOrder,
    });
  }

  slots.sort((a, b) => a.zIndex - b.zIndex);

  const hitBoxes: DrawnCardHitBox[] = [];
  const lowGpu = settings.liquidGlassPreset === 'off';

  for (const s of slots) {
    const song = player.queue[s.index];
    if (!song) continue;
    const fallbackColor = CARD_FALLBACK_COLORS[s.index % CARD_FALLBACK_COLORS.length];
    const sprite = getRoundedCardSprite(song.coverUrl || '', fallbackColor, spritePx, isCoda);
    if (!sprite) continue;

    const effSize = cardSize * s.scale;
    const isCenter = s.index === centerSlot && Math.abs(s.offset) < 0.35;

    if (isCenter && showVinylDisc.value && vinylReveal > 0.02) {
      const centerImg = requestCoverImage(song.coverUrl || '');
      drawVinylBehindCenterCard(ctx, s.x, deckCy, effSize, vinylReveal, vinylAngleRad, centerImg, accentHex);
    }

    const box = drawPerspectiveCard(
      ctx,
      sprite,
      s.x,
      deckCy,
      effSize,
      s.yawDeg,
      s.opacity,
      isCenter,
      accentHex,
      !lowGpu,
      lightGallery,
      dpr,
    );
    box.index = s.index;
    box.zDepth = s.zIndex;
    hitBoxes.push(box);
  }

  lastDrawnHitBoxes = hitBoxes;
}

function ensureRaf() {
  if (rafId || !props.active) return;
  lastFrameTs = performance.now();
  rafId = requestAnimationFrame(stepFrame);
}

function stopRaf() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
}

function stepFrame(now: number) {
  rafId = 0;
  if (!props.active) return;

  const dtSec = Math.min(0.05, Math.max(0.004, (now - lastFrameTs) / 1000));
  lastFrameTs = now;
  let needsMoreFrames = false;

  // True Gravity-Driven Continuous Cover Flow Sliding (gyroscope only, ±7 deg deadzone!)
  const gravVel =
    !isDragging && gravityScrollActive.value && gravitySensorMode.value === 'gyro'
      ? computeGravityScrollVelocity(gravityTiltX.value, gravitySensitivity.value, 0.25)
      : 0;

  if (!isDragging && Math.abs(gravVel) > 0.001) {
    wasGravityDriving = true;
    const nextPos = Math.max(0, Math.min(maxIndex.value, deckPos + gravVel * dtSec));
    if (Math.abs(nextPos - deckPos) > 0.0001) {
      deckPos = nextPos;
      deckTarget = clampIndex(Math.round(deckPos));
      deckVel = gravVel;
      dirty = true;
      needsMoreFrames = true;
      const crossed = clampIndex(Math.round(deckPos));
      if (crossed !== lastGravityHapticIndex) {
        lastGravityHapticIndex = crossed;
        echoSystem.haptic('selection');
      }
    } else {
      // Reached boundary smoothly
      deckVel = 0;
    }
  } else if (!isDragging) {
    if (wasGravityDriving) {
      wasGravityDriving = false;
      deckTarget = clampIndex(Math.round(deckPos));
    }
    const next = stepCriticallyDampedSpring(deckPos, deckTarget, deckVel, dtSec, 15, 0.0018, 0.004);
    deckPos = next.position;
    deckVel = next.velocity;
    if (next.settled) {
      deckPos = deckTarget;
      deckVel = 0;
    } else {
      needsMoreFrames = true;
      dirty = true;
    }
  } else {
    wasGravityDriving = false;
    needsMoreFrames = true;
  }

  const rounded = Math.max(0, Math.min(maxIndex.value, Math.round(deckPos)));
  if (rounded !== centerIndex.value) {
    centerIndex.value = rounded;
  }

  const inMotion = isDragging || wasGravityDriving || Math.abs(deckTarget - deckPos) > 0.03 || Math.abs(deckVel) > 0.08;
  const targetReveal = showVinylDisc.value && !inMotion ? 1 : 0;
  if (Math.abs(targetReveal - vinylReveal) > 0.004) {
    const k = 1 - Math.exp(-dtSec * 12);
    vinylReveal += (targetReveal - vinylReveal) * k;
    dirty = true;
    needsMoreFrames = true;
  } else if (vinylReveal !== targetReveal) {
    vinylReveal = targetReveal;
    dirty = true;
  }

  if (showVinylDisc.value && vinylReveal > 0.05 && player.isPlaying && isFocusedCurrent.value) {
    vinylAngleRad = (vinylAngleRad + dtSec * 0.42) % (Math.PI * 2);
    dirty = true;
    needsMoreFrames = true;
  }

  if (dirty) {
    renderFrame();
    dirty = false;
  }

  if (needsMoreFrames) {
    rafId = requestAnimationFrame(stepFrame);
  }
}

function clampIndex(idx: number): number {
  return Math.max(0, Math.min(maxIndex.value, idx));
}

function goToIndex(idx: number, animate = true) {
  const clamped = clampIndex(idx);
  deckTarget = clamped;
  centerIndex.value = clamped;
  lastGravityHapticIndex = clamped;
  if (!animate) {
    deckPos = clamped;
    deckVel = 0;
  }
  markDirty();
}

function stepBy(delta: number) {
  if (!player.queue.length) return;
  echoSystem.haptic('selection');
  wakeControls(true);
  goToIndex(Math.round(deckTarget) + delta, true);
}

function toggleFocusedPlay() {
  const idx = centerIndex.value;
  if (idx < 0 || idx >= player.queue.length) return;
  echoSystem.haptic('light');
  wakeControls(true);
  if (idx === player.currentIndex) {
    void player.togglePlay();
  } else {
    void player.playQueue(player.queue, idx);
  }
}

function handleStagePointerDown(e: PointerEvent) {
  if (!props.active || (e.button !== 0 && e.pointerType === 'mouse')) return;
  activePointerId = e.pointerId;
  isDragging = true;
  didDrag = false;
  dragStartX = e.clientX;
  dragStartY = e.clientY;
  dragStartPos = deckPos;
  lastDragX = e.clientX;
  lastDragTs = performance.now();
  dragVelPx = 0;
  deckVel = 0;
  wakeControls(false);
  try {
    canvasRef.value?.setPointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  ensureRaf();
}

function handleStagePointerMove(e: PointerEvent) {
  if (!isDragging || e.pointerId !== activePointerId) return;
  const dx = e.clientX - dragStartX;
  const dy = e.clientY - dragStartY;
  if (!didDrag && Math.abs(dx) > 6 && Math.abs(dx) > Math.abs(dy) * 0.8) {
    didDrag = true;
  }
  if (!didDrag) return;

  const pxPerCard = Math.max(76, cardSizePx.value * (coverFlowStyle.value === 'coda' ? 0.44 : 0.72));
  let raw = dragStartPos - dx / pxPerCard;
  if (raw < 0) raw *= 0.28;
  else if (raw > maxIndex.value) raw = maxIndex.value + (raw - maxIndex.value) * 0.28;

  deckPos = raw;
  const snapped = clampIndex(Math.round(raw));
  if (snapped !== deckTarget) {
    deckTarget = snapped;
    echoSystem.haptic('selection');
  }

  const now = performance.now();
  const dt = Math.max(4, now - lastDragTs);
  dragVelPx = (e.clientX - lastDragX) / dt;
  lastDragX = e.clientX;
  lastDragTs = now;
  dirty = true;
  ensureRaf();
}

function handleStagePointerUp(e: PointerEvent) {
  if (e.pointerId !== activePointerId) return;
  isDragging = false;
  activePointerId = -1;
  try {
    canvasRef.value?.releasePointerCapture(e.pointerId);
  } catch {
    // ignore
  }

  if (didDrag) {
    const pxPerCard = Math.max(76, cardSizePx.value * (coverFlowStyle.value === 'coda' ? 0.44 : 0.72));
    const velCardsPerSec = (-dragVelPx * 1000) / pxPerCard;
    const projected = deckPos + velCardsPerSec * 0.14;
    const target = clampIndex(Math.round(projected));
    deckVel = Math.max(-14, Math.min(14, velCardsPerSec * 0.55));
    goToIndex(target, true);
    scheduleControlsAutoHide();
    return;
  }

  const rect = canvasRef.value?.getBoundingClientRect();
  if (!rect) return;
  const lx = e.clientX - rect.left;
  const ly = e.clientY - rect.top;
  const ordered = [...lastDrawnHitBoxes].sort((a, b) => b.zDepth - a.zDepth);
  const hit = ordered.find((b) => lx >= b.left && lx <= b.right && ly >= b.top && ly <= b.bottom);

  if (hit) {
    if (hit.index === centerIndex.value) {
      toggleFocusedPlay();
    } else {
      echoSystem.haptic('selection');
      wakeControls(true);
      goToIndex(hit.index, true);
    }
  } else if (coverFlowStyle.value !== 'coda') {
    controlsVisible.value = !controlsVisible.value;
    if (controlsVisible.value) scheduleControlsAutoHide();
    else clearControlsTimer();
  }
}

function handleWheel(e: WheelEvent) {
  if (!props.active || !player.queue.length) return;
  const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
  if (Math.abs(delta) < 1) return;
  wakeControls(true);
  const step = delta / Math.max(100, cardSizePx.value * 0.75);
  deckTarget = Math.max(0, Math.min(maxIndex.value, deckTarget + step));
  ensureRaf();
  if (wheelSnapTimer) clearTimeout(wheelSnapTimer);
  wheelSnapTimer = setTimeout(() => {
    wheelSnapTimer = null;
    goToIndex(Math.round(deckTarget), true);
  }, 110);
}

function handleKeydown(e: KeyboardEvent) {
  if (!props.active) return;
  const target = e.target as HTMLElement | null;
  if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.isContentEditable)) {
    return;
  }
  if (e.key === 'ArrowLeft') {
    e.preventDefault();
    stepBy(-1);
  } else if (e.key === 'ArrowRight') {
    e.preventDefault();
    stepBy(1);
  } else if (e.key === ' ' || e.key === 'Enter') {
    e.preventDefault();
    toggleFocusedPlay();
  }
}

function toggleGravityScroll() {
  echoSystem.haptic('selection');
  gravityScrollEnabled.value = !gravityScrollEnabled.value;
  if (gravityScrollEnabled.value) {
    recalibrateGravity();
    ui.showToast('已开启重力倾斜滑动（左右轻倾手机浏览封面）', 2200);
  } else {
    ui.showToast('已暂停重力倾斜滑动', 1600);
  }
}

function handleRecalibrateGravity() {
  echoSystem.haptic('light');
  recalibrateGravity();
  ui.showToast('已重新校准当前握持零点', 1600);
}

function toggleVinylDisc() {
  echoSystem.haptic('selection');
  showVinylDisc.value = !showVinylDisc.value;
  wakeControls(true);
  markDirty();
}

function handleToggleFavorite() {
  if (!focusedSong.value) return;
  echoSystem.haptic('light');
  wakeControls(true);
  void player.toggleFavorite(focusedSong.value);
}

function handleCyclePlayMode() {
  echoSystem.haptic('selection');
  wakeControls(true);
  player.cyclePlayMode();
}

function handleExitCoverFlow() {
  echoSystem.haptic('light');
  ui.setNowPlayingLandscape(false);
}

const isFocusedFavorite = computed(() => {
  const h = focusedSong.value?.hash?.toLowerCase();
  return Boolean(h && player.favoriteHashes.has(h));
});

function syncStageSize() {
  const el = stageRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  if (rect.width > 40 && rect.height > 40) {
    stageW = Math.round(rect.width);
    stageH = Math.round(rect.height);
    cardSizePx.value = computeSafeCardSize(stageW, stageH);
    markDirty();
  }
}

watch(
  () => player.currentIndex,
  (idx) => {
    if (idx >= 0 && !isDragging) {
      goToIndex(idx, props.active);
    }
  },
);

watch(
  () => props.stageOptions?.gravityScroll,
  (val) => {
    if (typeof val === 'boolean') {
      gravityScrollEnabled.value = val;
    }
  },
);

watch(
  () => [
    props.active,
    props.stageOptions?.coverFlowScale,
    props.stageOptions?.coverFlowSpread,
    props.stageOptions?.coverFlowStyle,
    settings.isDark,
    player.queue.length,
    player.isPlaying,
    player.palette.accentDark,
  ],
  ([act]) => {
    cardSizePx.value = computeSafeCardSize(stageW, stageH);
    if (act) {
      wakeControls(true);
      pumpCoverLoads();
      markDirty();
    } else {
      stopRaf();
      clearControlsTimer();
      clearSpriteCaches();
    }
  },
);

let resizeObs: ResizeObserver | null = null;

onMounted(() => {
  syncStageSize();
  goToIndex(Math.max(0, player.currentIndex), false);
  if (typeof ResizeObserver !== 'undefined' && stageRef.value) {
    resizeObs = new ResizeObserver(() => syncStageSize());
    resizeObs.observe(stageRef.value);
  }
  window.addEventListener('keydown', handleKeydown);
  if (props.active) {
    wakeControls(true);
    markDirty();
  }
});

onUnmounted(() => {
  stopRaf();
  clearControlsTimer();
  if (wheelSnapTimer) clearTimeout(wheelSnapTimer);
  clearSpriteCaches();
  resizeObs?.disconnect();
  resizeObs = null;
  window.removeEventListener('keydown', handleKeydown);
});
</script>

<template>
  <div
    ref="stageRef"
    class="cf-stage"
    :class="isLightGallery ? 'is-coda-light' : 'is-coda-dark'"
    data-coverflow-stage
    :data-coverflow-style="coverFlowStyle"
    @wheel.prevent="handleWheel"
  >
    <div class="cf-deck" data-coverflow-deck>
      <canvas
        ref="canvasRef"
        class="cf-canvas"
        data-coverflow-canvas
        @pointerdown="handleStagePointerDown"
        @pointermove="handleStagePointerMove"
        @pointerup="handleStagePointerUp"
        @pointercancel="handleStagePointerUp"
      />
    </div>

    <!-- Coda-Style Minimal Top Header (Circular Back Pill + Centered Collection Title) -->
    <header class="cf-top-header" @pointerdown.stop @click.stop>
      <button
        type="button"
        class="cf-back-pill am-tap"
        aria-label="退出封面流"
        data-coverflow-back-btn
        @click="handleExitCoverFlow"
      >
        <Icon :icon="iconChevronLeft" class="w-4.5 h-4.5" />
      </button>
      <div class="cf-top-title truncate">{{ headerHeading }}</div>
      <div class="w-9 shrink-0" />
    </header>

    <!-- Coda-Style Centered Track Caption Floating Over Center Floor Reflection -->
    <div v-if="focusedSong" class="cf-center-caption pointer-events-none" data-coverflow-caption>
      <div class="cf-caption-title truncate">{{ focusedSong.title }}</div>
      <div class="cf-caption-sub truncate">
        {{ focusedSong.artist }}
        <span v-if="player.queue.length > 1" class="opacity-70 tabular-nums">
          · {{ centerIndex + 1 }} / {{ player.queue.length }}
        </span>
      </div>
    </div>

    <!-- Coda-Style Ultra-Clean Minimal Bottom Bar (Now Playing Mini + Transport + Gravity Scroll Controls) -->
    <div
      v-if="focusedSong"
      class="cf-bottom-bar"
      :class="{ 'is-idle': !controlsVisible }"
      data-coverflow-controls
      @pointerdown.stop
      @click.stop
    >
      <!-- Left: Current Playing Mini Track Pill -->
      <div class="cf-mini-track min-w-0 flex items-center gap-2.5">
        <div class="w-9 h-9 rounded-[9px] overflow-hidden bg-black/10 shrink-0 shadow-xs flex items-center justify-center">
          <img
            v-if="player.currentSong?.coverUrl"
            :src="player.currentSong.coverUrl"
            referrerpolicy="no-referrer"
            alt=""
            class="w-full h-full object-cover"
          />
          <Icon v-else :icon="iconMusic" class="w-4 h-4 opacity-50" />
        </div>
        <div class="min-w-0">
          <div class="cf-mini-title truncate">{{ player.currentSong?.title || focusedSong.title }}</div>
          <div class="cf-mini-artist truncate">{{ player.currentSong?.artist || focusedSong.artist }}</div>
        </div>
      </div>

      <!-- Center: Crisp Transport Controls -->
      <div class="cf-transport-row">
        <button type="button" class="cf-icon-btn am-tap" aria-label="上一张" @click="stepBy(-1)">
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-4.5 h-4.5" />
        </button>
        <button type="button" class="cf-play-btn am-tap" aria-label="播放暂停" @click="toggleFocusedPlay">
          <Icon
            :icon="isFocusedCurrent && player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
            class="w-4.5 h-4.5"
          />
        </button>
        <button type="button" class="cf-icon-btn am-tap" aria-label="下一张" @click="stepBy(1)">
          <Icon :icon="iconPlayerTrackNextFilled" class="w-4.5 h-4.5" />
        </button>
      </div>

      <!-- Right: Gravity Scroll Toggle, Calibrate, Play Mode, Vinyl, Favorite -->
      <div class="cf-tools-row">
        <button
          v-if="iosMotionPermissionNeeded && gravityScrollEnabled"
          type="button"
          class="cf-ios-perm-btn am-tap"
          data-coverflow-ios-gyro-btn
          @click="requestIosMotionPermission()"
        >
          授权重力
        </button>
        <button
          type="button"
          class="cf-icon-btn am-tap"
          :class="{ 'is-active': gravityScrollEnabled }"
          title="重力倾斜连续滑动"
          aria-label="重力倾斜连续滑动"
          data-coverflow-gravity-toggle
          @click="toggleGravityScroll"
        >
          <Icon :icon="iconCompass" class="w-4 h-4" />
        </button>
        <button
          v-if="gravityScrollEnabled"
          type="button"
          class="cf-icon-btn am-tap"
          title="重新校准握持零点"
          aria-label="重新校准握持零点"
          data-coverflow-recalibrate-btn
          @click="handleRecalibrateGravity"
        >
          <Icon :icon="iconFocusCentered" class="w-4 h-4" />
        </button>
        <button
          type="button"
          class="cf-icon-btn am-tap"
          :title="playModeLabel"
          :aria-label="playModeLabel"
          data-coverflow-playmode-btn
          @click="handleCyclePlayMode"
        >
          <Icon :icon="playModeIcon" class="w-4 h-4" />
        </button>
        <button
          v-if="coverFlowStyle === 'aurora'"
          type="button"
          class="cf-icon-btn am-tap"
          :class="{ 'is-active': showVinylDisc }"
          title="切换旋转黑胶"
          aria-label="切换旋转黑胶"
          data-coverflow-vinyl-toggle
          @click="toggleVinylDisc"
        >
          <Icon :icon="iconDisc" class="w-4 h-4" />
        </button>
        <button
          type="button"
          class="cf-icon-btn am-tap"
          :class="{ 'is-fav': isFocusedFavorite }"
          aria-label="喜欢"
          @click="handleToggleFavorite"
        >
          <Icon :icon="isFocusedFavorite ? iconHeartFilled : iconHeart" class="w-4 h-4" />
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.cf-stage {
  position: relative;
  width: 100%;
  height: 100%;
  overflow: hidden;
  user-select: none;
}

.cf-stage.is-coda-light {
  background: #fbfbfd;
  --cf-ink: #11131a;
  --cf-muted: rgba(17, 19, 26, 0.56);
  --cf-bar-bg: rgba(255, 255, 255, 0.86);
  --cf-bar-border: rgba(15, 23, 42, 0.08);
  --cf-bar-shadow: 0 10px 30px rgba(15, 23, 42, 0.08), inset 0 1px 0 rgba(255, 255, 255, 0.92);
  --cf-btn-active-bg: rgba(52, 86, 190, 0.14);
  --cf-btn-active-fg: #3456be;
  --cf-play-bg: #11131a;
  --cf-play-fg: #ffffff;
}

.cf-stage.is-coda-dark {
  background: #08090e;
  --cf-ink: #ffffff;
  --cf-muted: rgba(255, 255, 255, 0.66);
  --cf-bar-bg: rgba(22, 24, 34, 0.82);
  --cf-bar-border: rgba(255, 255, 255, 0.14);
  --cf-bar-shadow: 0 16px 38px rgba(0, 0, 0, 0.48), inset 0 1px 0 rgba(255, 255, 255, 0.14);
  --cf-btn-active-bg: rgba(107, 150, 255, 0.22);
  --cf-btn-active-fg: #8bb0ff;
  --cf-play-bg: #ffffff;
  --cf-play-fg: #0e1018;
}

.cf-deck {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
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

.cf-top-header {
  position: absolute;
  top: max(var(--safe-top), 10px);
  left: max(var(--safe-left), 16px);
  right: max(var(--safe-right), 16px);
  z-index: 20;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  pointer-events: none;
}

.cf-back-pill {
  pointer-events: auto;
  width: 34px;
  height: 34px;
  border-radius: 999px;
  border: 0.5px solid var(--cf-bar-border);
  background: var(--cf-bar-bg);
  color: var(--cf-ink);
  box-shadow: var(--cf-bar-shadow);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}

.cf-top-title {
  font-size: 13.5px;
  font-weight: 700;
  letter-spacing: -0.01em;
  color: var(--cf-ink);
  text-align: center;
}

.cf-center-caption {
  position: absolute;
  left: 50%;
  bottom: calc(max(var(--safe-bottom), 10px) + 64px);
  transform: translateX(-50%);
  z-index: 15;
  width: min(360px, 64vw);
  text-align: center;
}

.cf-caption-title {
  font-size: 14.5px;
  font-weight: 700;
  color: var(--cf-ink);
  line-height: 1.3;
}

.cf-caption-sub {
  margin-top: 2px;
  font-size: 11.5px;
  font-weight: 500;
  color: var(--cf-muted);
}

.cf-bottom-bar {
  position: absolute;
  left: 50%;
  bottom: max(var(--safe-bottom), 10px);
  transform: translate3d(-50%, 0, 0);
  z-index: 20;
  width: min(680px, calc(100vw - 28px));
  height: 52px;
  padding: 0 12px;
  border-radius: 999px;
  border: 0.5px solid var(--cf-bar-border);
  background: var(--cf-bar-bg);
  -webkit-backdrop-filter: blur(22px) saturate(1.6);
  backdrop-filter: blur(22px) saturate(1.6);
  box-shadow: var(--cf-bar-shadow);
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr);
  align-items: center;
  gap: 10px;
  transition: opacity 240ms ease;
}

.cf-bottom-bar.is-idle {
  opacity: 0.36;
}

.cf-mini-title {
  font-size: 12.5px;
  font-weight: 700;
  color: var(--cf-ink);
  line-height: 1.2;
}

.cf-mini-artist {
  font-size: 10.5px;
  font-weight: 500;
  color: var(--cf-muted);
  margin-top: 1px;
}

.cf-transport-row {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
}

.cf-tools-row {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 3px;
}

.cf-icon-btn {
  width: 32px;
  height: 32px;
  border-radius: 999px;
  border: 0;
  background: transparent;
  color: var(--cf-ink);
  opacity: 0.82;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  transition: background-color 160ms ease, opacity 160ms ease, color 160ms ease;
}

.cf-icon-btn.is-active {
  opacity: 1;
  background: var(--cf-btn-active-bg);
  color: var(--cf-btn-active-fg);
}

.cf-icon-btn.is-fav {
  opacity: 1;
  color: #fa2d48;
}

.cf-play-btn {
  width: 36px;
  height: 36px;
  border-radius: 999px;
  border: 0;
  background: var(--cf-play-bg);
  color: var(--cf-play-fg);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.22);
}

.cf-ios-perm-btn {
  height: 26px;
  padding: 0 9px;
  border-radius: 999px;
  border: 0;
  background: var(--cf-btn-active-bg);
  color: var(--cf-btn-active-fg);
  font-size: 10.5px;
  font-weight: 700;
  cursor: pointer;
}

@media (max-height: 440px) {
  .cf-bottom-bar {
    height: 46px;
    bottom: max(var(--safe-bottom), 8px);
  }
  .cf-center-caption {
    bottom: calc(max(var(--safe-bottom), 8px) + 52px);
  }
  .cf-icon-btn {
    width: 28px;
    height: 28px;
  }
  .cf-play-btn {
    width: 32px;
    height: 32px;
  }
}
</style>
