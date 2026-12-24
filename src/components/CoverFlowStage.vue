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
import { computeSpecularGlintParams, useGravityParallax } from '@/composables/useGravityParallax';

const props = defineProps<{
  active: boolean;
  stageOptions?: MeluneLandscapeStageOptions;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const { t } = useI18n();

const stageRef = ref<HTMLElement | null>(null);
const canvasRef = ref<HTMLCanvasElement | null>(null);
const centerIndex = ref(Math.max(0, player.currentIndex));
const cardSizePx = ref(190);
const controlsVisible = ref(true);
const showVinylDisc = ref(props.stageOptions?.showVinyl !== false);
let controlsHideTimer: ReturnType<typeof setTimeout> | null = null;

const coverFlowStyle = computed<'aurora' | 'minimal'>(() =>
  props.stageOptions?.coverFlowStyle === 'minimal' ? 'minimal' : 'aurora',
);

const gravityEnabled = computed(
  () =>
    props.active &&
    settings.gravity3dParallax &&
    !settings.desktopLowGpuMode &&
    props.stageOptions?.gravityParallax !== false,
);

const {
  tiltX: gravityTiltX,
  tiltY: gravityTiltY,
  permissionNeeded: iosMotionPermissionNeeded,
  recalibrate: recalibrateGravity,
  requestIosMotionPermission,
} = useGravityParallax({
  active: () => gravityEnabled.value,
  containerRef: stageRef,
  strength: () => props.stageOptions?.gravityStrength || settings.gravity3dStrength || 'normal',
});

watch([gravityTiltX, gravityTiltY], () => {
  if (props.active) markDirty();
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

const focusedQualityBadge = computed(() => {
  if (!isFocusedCurrent.value || !player.sourceTag) return '';
  const tag = String(player.sourceTag).trim();
  if (/flac|无损|sq|hires|hi-res|ape|wav/i.test(tag) && !tag.includes('无损')) {
    return `${tag.toUpperCase()} 无损`;
  }
  return tag;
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
  const compactSpread = props.stageOptions?.coverFlowSpread === 'compact';
  return compactSpread
    ? { spreadRatio: 0.72, outerStepRatio: 0.36, baseTiltDeg: 22, maxTiltDeg: 38 }
    : { spreadRatio: 0.84, outerStepRatio: 0.46, baseTiltDeg: 24, maxTiltDeg: 40 };
});

// ==================== Pure GPU 120Hz Single-Canvas 3D CoverFlow Engine ====================
// Eliminates Android WebView 3D RenderSurface tearing, CSS mask flicker,
// and DOM slot mount/unmount glitches during rapid left/right swiping.

interface CoverImageEntry {
  img: HTMLImageElement;
  status: 'loading' | 'ready' | 'error';
}

const MAX_IMAGE_CACHE = 96;
const MAX_SPRITE_CACHE = 48;
const MAX_CONCURRENT_LOADS = 6;
const imageCache = new Map<string, CoverImageEntry>();
const spriteCache = new Map<string, HTMLCanvasElement>();
const loadQueue: string[] = [];
let inFlightLoads = 0;

let reflectScratchCanvas: HTMLCanvasElement | null = null;
let lastCanvasW = 0;
let lastCanvasH = 0;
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
): HTMLCanvasElement | null {
  if (typeof document === 'undefined') return null;
  const img = requestCoverImage(coverUrl);
  const key = `${img ? coverUrl : `fb:${fallbackColor}`}|${spritePx}`;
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

  const radius = Math.round(spritePx * 0.082);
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

    // Subtle crisp eighth-note silhouette
    octx.fillStyle = 'rgba(255, 255, 255, 0.24)';
    const cx = spritePx * 0.5;
    const cy = spritePx * 0.52;
    const rNote = spritePx * 0.095;
    octx.beginPath();
    octx.ellipse(cx - rNote * 0.6, cy + rNote * 0.9, rNote, rNote * 0.72, -0.35, 0, Math.PI * 2);
    octx.fill();
    octx.fillRect(cx + rNote * 0.12, cy - rNote * 1.9, Math.max(4, spritePx * 0.032), rNote * 2.8);
    octx.fillRect(cx + rNote * 0.12, cy - rNote * 1.9, rNote * 1.35, Math.max(6, spritePx * 0.048));
  }

  // Subtle top studio specular bevel
  const sheen = octx.createLinearGradient(0, 0, 0, spritePx * 0.45);
  sheen.addColorStop(0, 'rgba(255, 255, 255, 0.16)');
  sheen.addColorStop(1, 'rgba(255, 255, 255, 0)');
  octx.fillStyle = sheen;
  octx.fillRect(0, 0, spritePx, spritePx * 0.45);
  octx.restore();

  // Crisp 1.5px glass rim hairline
  octx.strokeStyle = 'rgba(255, 255, 255, 0.24)';
  octx.lineWidth = Math.max(1.5, spritePx * 0.006);
  traceRoundedRect(octx, 1, 1, spritePx - 2, spritePx - 2, Math.max(2, radius - 1));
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

  // Soft disc drop shadow
  const shadow = ctx.createRadialGradient(0, 4, discR * 0.72, 0, 4, discR * 1.18);
  shadow.addColorStop(0, 'rgba(0, 0, 0, 0.52)');
  shadow.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = shadow;
  ctx.beginPath();
  ctx.arc(0, 4, discR * 1.18, 0, Math.PI * 2);
  ctx.fill();

  ctx.rotate(angleRad);

  // Vinyl body
  const body = ctx.createRadialGradient(0, 0, discR * 0.14, 0, 0, discR);
  body.addColorStop(0, '#161820');
  body.addColorStop(0.55, '#0b0c12');
  body.addColorStop(0.86, '#151722');
  body.addColorStop(1, '#08090e');
  ctx.fillStyle = body;
  ctx.beginPath();
  ctx.arc(0, 0, discR, 0, Math.PI * 2);
  ctx.fill();

  // Concentric vinyl micro-grooves
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.055)';
  ctx.lineWidth = 0.85;
  for (let frac = 0.42; frac <= 0.92; frac += 0.085) {
    ctx.beginPath();
    ctx.arc(0, 0, discR * frac, 0, Math.PI * 2);
    ctx.stroke();
  }

  // Diagonal studio highlight sheen on vinyl surface
  const sheen = ctx.createLinearGradient(-discR, -discR * 0.6, discR, discR * 0.6);
  sheen.addColorStop(0, 'rgba(255, 255, 255, 0)');
  sheen.addColorStop(0.45, 'rgba(255, 255, 255, 0.12)');
  sheen.addColorStop(0.55, 'rgba(255, 255, 255, 0)');
  ctx.fillStyle = sheen;
  ctx.beginPath();
  ctx.arc(0, 0, discR * 0.97, 0, Math.PI * 2);
  ctx.fill();

  // Center artwork label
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

  ctx.strokeStyle = 'rgba(255, 255, 255, 0.32)';
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.arc(0, 0, labelR, 0, Math.PI * 2);
  ctx.stroke();

  // Spindle hole
  ctx.fillStyle = '#090a10';
  ctx.beginPath();
  ctx.arc(0, 0, Math.max(3, discR * 0.068), 0, Math.PI * 2);
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.46)';
  ctx.lineWidth = 1;
  ctx.stroke();

  // Outer vinyl rim
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.18)';
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.arc(0, 0, discR - 0.5, 0, Math.PI * 2);
  ctx.stroke();
  ctx.restore();
}

/**
 * Draws a true 3D perspective-tilted album cover directly onto 2D Canvas.
 * - Center card (`|yawDeg| < 0.8`) renders in a single crisp `drawImage` (zero strip seam).
 * - Side cards project vertical strips with foreshortened width & perspective trapezoid heights,
 *   plus directional studio depth shading so the 3D shelf looks crisp and physically solid.
 */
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
  dpr: number,
): DrawnCardHitBox {
  const yawRad = (yawDeg * Math.PI) / 180;
  const cosYaw = Math.max(0.28, Math.cos(yawRad));
  const sinYaw = Math.sin(yawRad);
  const focal = Math.max(380, size * 3.1);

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

  // Soft studio contact shadow underneath card
  const shadowY = cy + halfH + 8;
  const shadowGrad = ctx.createRadialGradient(
    cx,
    shadowY,
    size * 0.12,
    cx,
    shadowY,
    Math.max(24, (maxX - minX) * 0.62),
  );
  shadowGrad.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.56)' : 'rgba(0, 0, 0, 0.36)');
  shadowGrad.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = shadowGrad;
  ctx.fillRect(minX - 24, shadowY - 14, maxX - minX + 48, 28);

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
  } else {
    const slices = 22;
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

    // Directional 3D shading across tilted card face (farther edge darker)
    const shadeGrad = ctx.createLinearGradient(minX, cy, maxX, cy);
    if (yawDeg > 0) {
      shadeGrad.addColorStop(0, 'rgba(0, 0, 0, 0.04)');
      shadeGrad.addColorStop(1, 'rgba(0, 0, 0, 0.38)');
    } else {
      shadeGrad.addColorStop(0, 'rgba(0, 0, 0, 0.38)');
      shadeGrad.addColorStop(1, 'rgba(0, 0, 0, 0.04)');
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

  // Native Canvas floor reflection (ZERO CSS mask -> physically impossible to flicker!)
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
        const slices = 16;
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

      // Smooth alpha fade-out downward into obsidian stage floor
      rctx.globalCompositeOperation = 'destination-in';
      const fade = rctx.createLinearGradient(0, 0, 0, reflH);
      fade.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.34)' : 'rgba(0, 0, 0, 0.22)');
      fade.addColorStop(0.55, 'rgba(0, 0, 0, 0.08)');
      fade.addColorStop(1, 'rgba(0, 0, 0, 0)');
      rctx.fillStyle = fade;
      rctx.fillRect(0, 0, reflW, reflH);
      rctx.globalCompositeOperation = 'source-over';

      const floorTop = cy + halfH + 6;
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
  const scaleFactor = scalePref === 'compact' ? 0.88 : scalePref === 'large' ? 1.1 : 1;
  // Reserve strict vertical clearance for top corner HUD + bottom controls bar + floor reflection
  const isCompactMobile = h < 500;
  const topPad = isCompactMobile ? 34 : 52;
  const bottomPad = isCompactMobile ? 104 : 138;
  const usableH = Math.max(150, h - topPad - bottomPad);
  // Card + 0.32x visible reflection fits cleanly inside usableH with zero overlap
  const maxByHeight = usableH / 1.32;
  const maxByWidth = w * (isCompactMobile ? 0.34 : 0.38);
  const raw = Math.min(maxByHeight, maxByWidth) * scaleFactor;
  return Math.max(114, Math.min(286, Math.round(raw)));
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
    lastCanvasW = pxW;
    lastCanvasH = pxH;
    lastCanvasDpr = dpr;
  }

  const ctx = canvas.getContext('2d');
  if (!ctx) return;

  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

  const fluid = player.palette.fluidColors || ['#243665', '#3d2148', '#151c36', '#211530'];
  const accentHex = player.palette.accentDark || player.palette.accentLight || '#6b96ff';

  // 1. Stage atmospheric backdrop (aurora vs minimal gallery)
  ctx.fillStyle = '#06070d';
  ctx.fillRect(0, 0, stageW, stageH);

  const gx = gravityEnabled.value ? gravityTiltX.value : 0;
  const gy = gravityEnabled.value ? gravityTiltY.value : 0;

  if (coverFlowStyle.value === 'aurora') {
    const g1 = ctx.createRadialGradient(
      stageW * (0.32 - gx * 0.08),
      stageH * (0.28 - gy * 0.06),
      10,
      stageW * (0.32 - gx * 0.08),
      stageH * (0.28 - gy * 0.06),
      Math.max(stageW, stageH) * 0.68,
    );
    g1.addColorStop(0, `${fluid[0] || '#243665'}72`);
    g1.addColorStop(1, 'rgba(6, 7, 13, 0)');
    ctx.fillStyle = g1;
    ctx.fillRect(0, 0, stageW, stageH);

    const g2 = ctx.createRadialGradient(
      stageW * (0.72 + gx * 0.08),
      stageH * (0.68 + gy * 0.06),
      10,
      stageW * (0.72 + gx * 0.08),
      stageH * (0.68 + gy * 0.06),
      Math.max(stageW, stageH) * 0.62,
    );
    g2.addColorStop(0, `${fluid[1] || '#3d2148'}5c`);
    g2.addColorStop(1, 'rgba(6, 7, 13, 0)');
    ctx.fillStyle = g2;
    ctx.fillRect(0, 0, stageW, stageH);
  } else {
    const gMin = ctx.createRadialGradient(
      stageW * 0.5,
      stageH * 0.42,
      10,
      stageW * 0.5,
      stageH * 0.42,
      Math.max(stageW, stageH) * 0.65,
    );
    gMin.addColorStop(0, 'rgba(34, 38, 52, 0.55)');
    gMin.addColorStop(1, 'rgba(6, 7, 13, 0)');
    ctx.fillStyle = gMin;
    ctx.fillRect(0, 0, stageW, stageH);
  }

  const total = player.queue.length;
  if (total === 0) {
    lastDrawnHitBoxes = [];
    return;
  }

  const cardSize = cardSizePx.value;
  const isCompactMobile = stageH < 500;
  const deckCy = stageH * (isCompactMobile ? 0.42 : 0.44);
  const deckCx = stageW * 0.5;

  // Subtle glass shelf horizon line directly below centered card
  const horizonY = deckCy + cardSize * 0.5 + 5;
  const floorGrad = ctx.createLinearGradient(0, horizonY, 0, stageH);
  floorGrad.addColorStop(0, 'rgba(255, 255, 255, 0.045)');
  floorGrad.addColorStop(0.28, 'rgba(8, 10, 18, 0.25)');
  floorGrad.addColorStop(1, 'rgba(4, 5, 10, 0.78)');
  ctx.fillStyle = floorGrad;
  ctx.fillRect(0, horizonY, stageW, stageH - horizonY);

  const horizonLine = ctx.createLinearGradient(stageW * 0.1, horizonY, stageW * 0.9, horizonY);
  horizonLine.addColorStop(0, 'rgba(255, 255, 255, 0)');
  horizonLine.addColorStop(0.5, 'rgba(255, 255, 255, 0.14)');
  horizonLine.addColorStop(1, 'rgba(255, 255, 255, 0)');
  ctx.fillStyle = horizonLine;
  ctx.fillRect(0, horizonY, stageW, 1);

  const centerSlot = Math.max(0, Math.min(total - 1, Math.round(deckPos)));
  const start = Math.max(0, centerSlot - 7);
  const end = Math.min(total - 1, centerSlot + 7);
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

  // Painter's order: draw farthest cards first, centered card last!
  slots.sort((a, b) => a.zIndex - b.zIndex);

  const hitBoxes: DrawnCardHitBox[] = [];
  const lowGpu = settings.liquidGlassPreset === 'off';

  for (const s of slots) {
    const song = player.queue[s.index];
    if (!song) continue;
    const fallbackColor = CARD_FALLBACK_COLORS[s.index % CARD_FALLBACK_COLORS.length];
    const sprite = getRoundedCardSprite(song.coverUrl || '', fallbackColor, spritePx);
    if (!sprite) continue;

    const effSize = cardSize * s.scale;
    const isCenter = s.index === centerSlot && Math.abs(s.offset) < 0.35;
    // Gravity / Cursor 3D physical perspective shift: center card leans with wrist/cursor, side cards shift by depth
    const depthWeight = Math.max(0.35, s.scale);
    const cardCx = s.x + gx * 18 * depthWeight;
    const cardCy = deckCy + gy * 12 * depthWeight;
    const cardYawDeg = s.yawDeg + gx * (isCenter ? 11.5 : 8.5);

    // Draw emerging spinning vinyl disc right behind the centered card!
    if (isCenter && showVinylDisc.value && vinylReveal > 0.02) {
      const centerImg = requestCoverImage(song.coverUrl || '');
      drawVinylBehindCenterCard(
        ctx,
        cardCx - gx * 4,
        cardCy - gy * 2,
        effSize,
        vinylReveal,
        vinylAngleRad,
        centerImg,
        accentHex,
      );
    }

    const box = drawPerspectiveCard(
      ctx,
      sprite,
      cardCx,
      cardCy,
      effSize,
      cardYawDeg,
      s.opacity,
      isCenter,
      accentHex,
      !lowGpu,
      dpr,
    );

    // Physical liquid specular glint sweep across centered album sleeve when tilted
    if (isCenter && (Math.abs(gx) > 0.03 || Math.abs(gy) > 0.03)) {
      const glint = computeSpecularGlintParams(gx, gy);
      const gw = Math.max(20, box.right - box.left);
      const gh = Math.max(20, box.bottom - box.top);
      const sweepCenter = box.left + (glint.offsetPct / 100) * gw;
      ctx.save();
      traceRoundedRect(ctx, box.left, box.top, gw, gh, Math.max(8, effSize * 0.068));
      ctx.clip();
      const glintGrad = ctx.createLinearGradient(
        sweepCenter - gw * 0.45,
        box.top,
        sweepCenter + gw * 0.45,
        box.bottom,
      );
      glintGrad.addColorStop(0, 'rgba(255, 255, 255, 0)');
      glintGrad.addColorStop(0.46, `rgba(255, 255, 255, ${glint.intensity.toFixed(3)})`);
      glintGrad.addColorStop(0.54, `rgba(255, 255, 255, ${(glint.intensity * 0.55).toFixed(3)})`);
      glintGrad.addColorStop(1, 'rgba(255, 255, 255, 0)');
      ctx.fillStyle = glintGrad;
      ctx.fillRect(box.left, box.top, gw, gh);
      ctx.restore();
    }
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

  if (!isDragging) {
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
    needsMoreFrames = true;
  }

  const rounded = Math.max(0, Math.min(maxIndex.value, Math.round(deckPos)));
  if (rounded !== centerIndex.value) {
    centerIndex.value = rounded;
  }

  // Smoothly emerge vinyl behind center card when settled; retract while swiping
  const inMotion = isDragging || Math.abs(deckTarget - deckPos) > 0.03 || Math.abs(deckVel) > 0.08;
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

  const pxPerCard = Math.max(92, cardSizePx.value * 0.72);
  let raw = dragStartPos - dx / pxPerCard;
  if (raw < 0) raw *= 0.28;
  else if (raw > maxIndex.value) raw = maxIndex.value + (raw - maxIndex.value) * 0.28;

  deckPos = raw;
  deckTarget = clampIndex(Math.round(raw));

  const now = performance.now();
  const dt = Math.max(4, now - lastDragTs);
  dragVelPx = (e.clientX - lastDragX) / dt; // px/ms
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
    const pxPerCard = Math.max(92, cardSizePx.value * 0.72);
    const velCardsPerSec = (-dragVelPx * 1000) / pxPerCard;
    const projected = deckPos + velCardsPerSec * 0.14;
    const target = clampIndex(Math.round(projected));
    deckVel = Math.max(-14, Math.min(14, velCardsPerSec * 0.55));
    goToIndex(target, true);
    scheduleControlsAutoHide();
    return;
  }

  // Hit-test cards top-to-bottom (highest zDepth first!)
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
  } else {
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
  const step = delta / Math.max(120, cardSizePx.value * 0.9);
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
  () => props.stageOptions?.showVinyl,
  (val) => {
    if (typeof val === 'boolean') {
      showVinylDisc.value = val;
      markDirty();
    }
  },
);

watch(
  () => [
    props.active,
    props.stageOptions?.coverFlowScale,
    props.stageOptions?.coverFlowSpread,
    props.stageOptions?.coverFlowStyle,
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
    data-coverflow-stage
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

    <!-- Floating Bottom Metadata & Minimal Glass Transport Bar -->
    <div
      v-if="focusedSong"
      class="cf-bottom-bar"
      :class="{ 'is-idle': !controlsVisible }"
      data-coverflow-controls
      @pointerdown.stop
      @click.stop
    >
      <div class="cf-meta-block">
        <div class="cf-title-row">
          <span class="cf-title truncate">{{ focusedSong.title }}</span>
          <span v-if="focusedQualityBadge" class="cf-quality-pill">
            {{ focusedQualityBadge }}
          </span>
        </div>
        <div class="cf-artist truncate">
          {{ focusedSong.artist }}
          <span v-if="player.queue.length > 1" class="cf-counter tabular-nums">
            · {{ centerIndex + 1 }} / {{ player.queue.length }}
          </span>
        </div>
        <button
          v-if="iosMotionPermissionNeeded && gravityEnabled"
          type="button"
          class="mt-1 px-2.5 py-0.5 rounded-full border border-white/25 bg-white/14 text-white text-[10.5px] font-semibold cursor-pointer am-tap"
          data-coverflow-ios-gyro-btn
          @click.stop="requestIosMotionPermission()"
        >
          启用 3D 重力感应
        </button>
        <button
          v-else-if="gravityEnabled"
          type="button"
          class="sr-only"
          data-coverflow-recalibrate-btn
          @click.stop="recalibrateGravity()"
        >
          校准 3D 零点
        </button>
      </div>

      <div class="cf-transport-row">
        <button
          type="button"
          class="cf-icon-btn am-tap"
          :class="{ 'is-fav': isFocusedFavorite }"
          aria-label="喜欢"
          @click="handleToggleFavorite"
        >
          <Icon :icon="isFocusedFavorite ? iconHeartFilled : iconHeart" class="w-4 h-4" />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          aria-label="上一张"
          @click="stepBy(-1)"
        >
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-4.5 h-4.5" />
        </button>

        <button
          type="button"
          class="cf-play-btn am-tap"
          aria-label="播放暂停"
          @click="toggleFocusedPlay"
        >
          <Icon
            :icon="isFocusedCurrent && player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
            class="w-5 h-5"
          />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          aria-label="下一张"
          @click="stepBy(1)"
        >
          <Icon :icon="iconPlayerTrackNextFilled" class="w-4.5 h-4.5" />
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
  background: #06070d;
  user-select: none;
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

.cf-bottom-bar {
  position: absolute;
  left: 50%;
  bottom: max(var(--safe-bottom), 14px);
  transform: translate3d(-50%, 0, 0);
  z-index: 20;
  width: min(560px, calc(100vw - 28px));
  padding: 10px 16px;
  border-radius: 22px;
  border: 0.5px solid rgba(255, 255, 255, 0.2);
  background: rgba(14, 16, 26, 0.78);
  -webkit-backdrop-filter: blur(22px) saturate(1.5);
  backdrop-filter: blur(22px) saturate(1.5);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.16), 0 16px 36px rgba(0, 0, 0, 0.45);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  transition: opacity 260ms ease, transform 280ms var(--spring-ease);
}

.cf-bottom-bar.is-idle {
  opacity: 0.34;
}

.cf-meta-block {
  min-width: 0;
  flex: 1;
}

.cf-title-row {
  display: flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
}

.cf-title {
  font-size: 14px;
  font-weight: 700;
  color: #ffffff;
  line-height: 1.25;
}

.cf-quality-pill {
  flex-shrink: 0;
  padding: 1.5px 6px;
  border-radius: 6px;
  background: rgba(255, 255, 255, 0.14);
  color: rgba(255, 255, 255, 0.9);
  font-size: 9.5px;
  font-weight: 700;
  letter-spacing: 0.02em;
}

.cf-artist {
  margin-top: 2px;
  font-size: 12px;
  font-weight: 500;
  color: rgba(255, 255, 255, 0.7);
}

.cf-counter {
  opacity: 0.72;
}

.cf-transport-row {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex-shrink: 0;
}

.cf-icon-btn {
  width: 32px;
  height: 32px;
  border-radius: 999px;
  border: 0;
  background: transparent;
  color: rgba(255, 255, 255, 0.84);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}

.cf-icon-btn.is-active {
  background: rgba(255, 255, 255, 0.16);
  color: #ffffff;
}

.cf-icon-btn.is-fav {
  color: #ff4568;
}

.cf-play-btn {
  width: 38px;
  height: 38px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.95);
  color: #0e1018;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  box-shadow: 0 6px 16px rgba(0, 0, 0, 0.35);
}

@media (max-height: 460px) {
  .cf-bottom-bar {
    padding: 7px 12px;
    border-radius: 18px;
    bottom: max(var(--safe-bottom), 10px);
    gap: 10px;
  }

  .cf-title {
    font-size: 13px;
  }

  .cf-icon-btn {
    width: 28px;
    height: 28px;
  }

  .cf-play-btn {
    width: 34px;
    height: 34px;
  }
}
</style>
