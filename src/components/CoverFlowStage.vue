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

interface RgbColor {
  r: number;
  g: number;
  b: number;
}

const STUDIO_AMBIENT_PRESETS: readonly [RgbColor, RgbColor, RgbColor][] = [
  [{ r: 44, g: 68, b: 126 }, { r: 28, g: 38, b: 74 }, { r: 112, g: 154, b: 255 }],
  [{ r: 88, g: 46, b: 102 }, { r: 40, g: 24, b: 58 }, { r: 192, g: 122, b: 235 }],
  [{ r: 34, g: 82, b: 84 }, { r: 18, g: 46, b: 54 }, { r: 96, g: 204, b: 196 }],
  [{ r: 102, g: 52, b: 58 }, { r: 52, g: 24, b: 34 }, { r: 236, g: 130, b: 142 }],
  [{ r: 88, g: 68, b: 42 }, { r: 46, g: 36, b: 24 }, { r: 224, g: 178, b: 116 }],
  [{ r: 54, g: 62, b: 110 }, { r: 28, g: 32, b: 64 }, { r: 142, g: 158, b: 246 }],
];

function parseColorToRgb(input: string | undefined, fallback: RgbColor): RgbColor {
  const raw = String(input || '').trim();
  if (!raw) return fallback;
  if (raw.startsWith('#')) {
    const clean = raw.slice(1);
    const full =
      clean.length === 3
        ? clean
            .split('')
            .map((ch) => ch + ch)
            .join('')
        : clean.slice(0, 6);
    if (/^[0-9a-fA-F]{6}$/.test(full)) {
      return {
        r: parseInt(full.slice(0, 2), 16),
        g: parseInt(full.slice(2, 4), 16),
        b: parseInt(full.slice(4, 6), 16),
      };
    }
  }
  const m = raw.match(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i);
  if (m) {
    return {
      r: Math.max(0, Math.min(255, Number(m[1]) || 0)),
      g: Math.max(0, Math.min(255, Number(m[2]) || 0)),
      b: Math.max(0, Math.min(255, Number(m[3]) || 0)),
    };
  }
  return fallback;
}

function rgbaOf(c: RgbColor, alpha: number): string {
  const a = Math.max(0, Math.min(1, alpha));
  return `rgba(${Math.round(c.r)}, ${Math.round(c.g)}, ${Math.round(c.b)}, ${a.toFixed(3)})`;
}

function mixRgb(a: RgbColor, b: RgbColor, t: number): RgbColor {
  const k = Math.max(0, Math.min(1, t));
  return {
    r: a.r + (b.r - a.r) * k,
    g: a.g + (b.g - a.g) * k,
    b: a.b + (b.b - a.b) * k,
  };
}

function hashStringIdx(text: string): number {
  let h = 2166136261;
  for (let i = 0; i < text.length; i += 1) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return Math.abs(h);
}

let ambientPrimaryRgb: RgbColor = { r: 44, g: 68, b: 126 };
let ambientSecondaryRgb: RgbColor = { r: 30, g: 40, b: 78 };
let ambientAccentRgb: RgbColor = { r: 107, g: 150, b: 255 };
let centerTapPulse = 0;

function resolveTargetStudioColors(): { primary: RgbColor; secondary: RgbColor; accent: RgbColor } {
  const fluid = player.palette.fluidColors || ['#243665', '#3d2148', '#151c36', '#211530'];
  const basePrimary = parseColorToRgb(fluid[0], { r: 44, g: 68, b: 126 });
  const baseSecondary = parseColorToRgb(fluid[1], { r: 36, g: 28, b: 64 });
  const baseAccent = parseColorToRgb(
    isLightGallery.value ? player.palette.accentLight : player.palette.accentDark || player.palette.accentLight,
    { r: 107, g: 150, b: 255 },
  );

  if (isFocusedCurrent.value || !focusedSong.value) {
    return { primary: basePrimary, secondary: baseSecondary, accent: baseAccent };
  }

  const key = `${focusedSong.value.coverUrl || ''}|${focusedSong.value.album || ''}|${focusedSong.value.title || ''}`;
  const preset = STUDIO_AMBIENT_PRESETS[hashStringIdx(key) % STUDIO_AMBIENT_PRESETS.length];
  return {
    primary: mixRgb(basePrimary, preset[0], 0.58),
    secondary: mixRgb(baseSecondary, preset[1], 0.58),
    accent: mixRgb(baseAccent, preset[2], 0.55),
  };
}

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
  if (coverFlowStyle.value === 'coda') {
    return {
      codaGeometry: true,
      spreadRatio: compactSpread ? 0.72 : 0.80,
      outerStepRatio: compactSpread ? 0.30 : 0.36,
      baseTiltDeg: 44,
      maxTiltDeg: 50,
    };
  }
  return compactSpread
    ? { spreadRatio: 0.74, outerStepRatio: 0.38, baseTiltDeg: 24, maxTiltDeg: 38 }
    : { spreadRatio: 0.86, outerStepRatio: 0.48, baseTiltDeg: 28, maxTiltDeg: 42 };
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

  // Apple Studio physical vinyl jacket corner radius (~7.2% smooth rounded corners)
  const radius = Math.round(spritePx * (isCodaMode ? 0.072 : 0.084));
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

  // Subtle matte-gloss studio sleeve key light sheen across upper-left jacket surface
  const sheen = octx.createLinearGradient(0, 0, spritePx * 0.72, spritePx * 0.58);
  sheen.addColorStop(0, isCodaMode ? 'rgba(255, 255, 255, 0.13)' : 'rgba(255, 255, 255, 0.17)');
  sheen.addColorStop(0.32, isCodaMode ? 'rgba(255, 255, 255, 0.035)' : 'rgba(255, 255, 255, 0.05)');
  sheen.addColorStop(1, 'rgba(255, 255, 255, 0)');
  octx.fillStyle = sheen;
  octx.fillRect(0, 0, spritePx, spritePx);
  octx.restore();

  // Crisp subtle inner edge bevel rim on sprite
  octx.strokeStyle = isCodaMode ? 'rgba(255, 255, 255, 0.16)' : 'rgba(255, 255, 255, 0.24)';
  octx.lineWidth = Math.max(1, spritePx * 0.0045);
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

function tracePerspectiveRoundedQuad(
  ctx: CanvasRenderingContext2D,
  tlX: number,
  tlY: number,
  trX: number,
  trY: number,
  brX: number,
  brY: number,
  blX: number,
  blY: number,
  cornerRatio: number,
) {
  const r = Math.max(0, Math.min(0.22, cornerRatio));
  const lerp = (a: number, b: number, t: number) => a + (b - a) * t;
  const topLeftX = lerp(tlX, trX, r);
  const topLeftY = lerp(tlY, trY, r);
  const topRightX = lerp(trX, tlX, r);
  const topRightY = lerp(trY, tlY, r);
  const rightTopX = lerp(trX, brX, r);
  const rightTopY = lerp(trY, brY, r);
  const rightBotX = lerp(brX, trX, r);
  const rightBotY = lerp(brY, trY, r);
  const botRightX = lerp(brX, blX, r);
  const botRightY = lerp(brY, blY, r);
  const botLeftX = lerp(blX, brX, r);
  const botLeftY = lerp(blY, brY, r);
  const leftBotX = lerp(blX, tlX, r);
  const leftBotY = lerp(blY, tlY, r);
  const leftTopX = lerp(tlX, blX, r);
  const leftTopY = lerp(tlY, blY, r);

  ctx.beginPath();
  ctx.moveTo(topLeftX, topLeftY);
  ctx.lineTo(topRightX, topRightY);
  ctx.quadraticCurveTo(trX, trY, rightTopX, rightTopY);
  ctx.lineTo(rightBotX, rightBotY);
  ctx.quadraticCurveTo(brX, brY, botRightX, botRightY);
  ctx.lineTo(botLeftX, botLeftY);
  ctx.quadraticCurveTo(blX, blY, leftBotX, leftBotY);
  ctx.lineTo(leftTopX, leftTopY);
  ctx.quadraticCurveTo(tlX, tlY, topLeftX, topLeftY);
  ctx.closePath();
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
  accentRgb: RgbColor,
  drawReflection: boolean,
  lightGallery: boolean,
  dpr: number,
): DrawnCardHitBox {
  const yawRad = (yawDeg * Math.PI) / 180;
  const cosYaw = Math.max(0.32, Math.cos(yawRad));
  const sinYaw = Math.sin(yawRad);
  const focal = Math.max(480, size * 3.55);

  const halfW = size * 0.5;
  const halfH = size * 0.5;
  const projX = (lx: number) => {
    const z = lx * sinYaw;
    const persp = focal / Math.max(120, focal + z);
    return { x: cx + lx * cosYaw * persp, persp };
  };

  const leftEdge = projX(-halfW);
  const rightEdge = projX(halfW);
  const minX = Math.min(leftEdge.x, rightEdge.x);
  const maxX = Math.max(leftEdge.x, rightEdge.x);
  const spanX = Math.max(4, maxX - minX);
  const leftHalfH = halfH * leftEdge.persp;
  const rightHalfH = halfH * rightEdge.persp;
  const maxHalfH = Math.max(leftHalfH, rightHalfH);
  const cornerRatio = coverFlowStyle.value === 'coda' ? 0.072 : 0.084;
  const cardRadius = size * cornerRatio;

  ctx.save();
  ctx.globalAlpha = Math.max(0, Math.min(1, opacity));

  // Soft studio floor contact shadow beneath the jacket base
  const shadowY = cy + maxHalfH + 4;
  const shadowGrad = ctx.createRadialGradient(
    cx,
    shadowY,
    spanX * 0.12,
    cx,
    shadowY,
    Math.max(28, spanX * 0.68),
  );
  if (lightGallery) {
    shadowGrad.addColorStop(0, isCenterFocused ? 'rgba(15, 23, 42, 0.20)' : 'rgba(15, 23, 42, 0.11)');
    shadowGrad.addColorStop(0.55, isCenterFocused ? 'rgba(15, 23, 42, 0.07)' : 'rgba(15, 23, 42, 0.035)');
  } else {
    shadowGrad.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.62)' : 'rgba(0, 0, 0, 0.42)');
    shadowGrad.addColorStop(0.58, isCenterFocused ? 'rgba(0, 0, 0, 0.24)' : 'rgba(0, 0, 0, 0.14)');
  }
  shadowGrad.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = shadowGrad;
  ctx.fillRect(minX - 28, shadowY - 12, spanX + 56, 26);

  if (Math.abs(yawDeg) < 0.85) {
    const dx = cx - halfW;
    const dy = cy - halfH;

    // Soft ambient backlight aura behind centered artwork
    if (isCenterFocused && !lightGallery) {
      const auraR = size * 0.92;
      const glow = ctx.createRadialGradient(cx, cy, size * 0.28, cx, cy, auraR);
      glow.addColorStop(0, rgbaOf(accentRgb, coverFlowStyle.value === 'aurora' ? 0.34 : 0.24));
      glow.addColorStop(0.58, rgbaOf(accentRgb, 0.08));
      glow.addColorStop(1, 'rgba(0, 0, 0, 0)');
      ctx.fillStyle = glow;
      ctx.fillRect(cx - auraR, cy - auraR, auraR * 2, auraR * 2);
    }

    // Layered soft ambient drop shadow (zero GPU blur stall)
    for (let layer = 2; layer >= 0; layer -= 1) {
      const spread = (layer + 1) * 5.5;
      const dropY = (layer + 1) * 4.5;
      ctx.fillStyle = lightGallery
        ? layer === 0
          ? 'rgba(15, 23, 42, 0.11)'
          : layer === 1
            ? 'rgba(15, 23, 42, 0.055)'
            : 'rgba(15, 23, 42, 0.025)'
        : layer === 0
          ? 'rgba(0, 0, 0, 0.38)'
          : layer === 1
            ? 'rgba(0, 0, 0, 0.20)'
            : 'rgba(0, 0, 0, 0.09)';
      traceRoundedRect(
        ctx,
        dx - spread * 0.36,
        dy + dropY - spread * 0.12,
        size + spread * 0.72,
        size + spread * 0.44,
        cardRadius + spread * 0.32,
      );
      ctx.fill();
    }

    ctx.drawImage(sprite, dx, dy, size, size);

    // Subtle beveled studio glass edge highlight around centered vinyl jacket
    const rimGrad = ctx.createLinearGradient(dx, dy, dx + size, dy + size);
    if (lightGallery) {
      rimGrad.addColorStop(0, 'rgba(255, 255, 255, 0.85)');
      rimGrad.addColorStop(0.5, 'rgba(15, 23, 42, 0.09)');
      rimGrad.addColorStop(1, 'rgba(15, 23, 42, 0.15)');
    } else {
      rimGrad.addColorStop(0, 'rgba(255, 255, 255, 0.34)');
      rimGrad.addColorStop(0.45, 'rgba(255, 255, 255, 0.14)');
      rimGrad.addColorStop(1, 'rgba(255, 255, 255, 0.06)');
    }
    ctx.strokeStyle = rimGrad;
    ctx.lineWidth = 1.15;
    traceRoundedRect(ctx, dx + 0.6, dy + 0.6, size - 1.2, size - 1.2, Math.max(2, cardRadius - 0.5));
    ctx.stroke();

    // Brief tactile rim feedback when tapping center artwork to toggle play/pause (zero persistent overlay!)
    if (isCenterFocused && centerTapPulse > 0.01) {
      const expand = (1 - centerTapPulse) * 14;
      ctx.save();
      ctx.strokeStyle = lightGallery
        ? rgbaOf(accentRgb, 0.32 * centerTapPulse)
        : `rgba(255, 255, 255, ${(0.34 * centerTapPulse).toFixed(3)})`;
      ctx.lineWidth = 1.6;
      traceRoundedRect(
        ctx,
        dx - expand * 0.5,
        dy - expand * 0.5,
        size + expand,
        size + expand,
        cardRadius + expand * 0.45,
      );
      ctx.stroke();
      ctx.restore();
    }
  } else {
    // Smooth clipped perspective quad eliminates jagged staircase edges completely!
    const tlX = leftEdge.x;
    const tlY = cy - leftHalfH;
    const trX = rightEdge.x;
    const trY = cy - rightHalfH;
    const brX = rightEdge.x;
    const brY = cy + rightHalfH;
    const blX = leftEdge.x;
    const blY = cy + leftHalfH;

    // Subtle soft ambient backing shadow behind angled vinyl jacket
    ctx.save();
    ctx.fillStyle = lightGallery ? 'rgba(15, 23, 42, 0.09)' : 'rgba(0, 0, 0, 0.32)';
    tracePerspectiveRoundedQuad(
      ctx,
      tlX,
      tlY + 6,
      trX,
      trY + 6,
      brX,
      brY + 8,
      blX,
      blY + 8,
      cornerRatio,
    );
    ctx.fill();
    ctx.restore();

    ctx.save();
    tracePerspectiveRoundedQuad(ctx, tlX, tlY, trX, trY, brX, brY, blX, blY, cornerRatio);
    ctx.clip();

    const slices = Math.max(40, Math.min(68, Math.ceil(spanX * 0.72)));
    const sw = sprite.width / slices;
    for (let i = 0; i < slices; i += 1) {
      const t0 = i / slices;
      const t1 = (i + 1) / slices;
      const p0 = projX(-halfW + t0 * size);
      const p1 = projX(-halfW + t1 * size);
      const stripW = Math.max(0.85, Math.abs(p1.x - p0.x) + 1.05);
      const drawX = Math.min(p0.x, p1.x) - 0.3;
      const perspMid = (p0.persp + p1.persp) * 0.5;
      const drawH = size * perspMid;
      const drawY = cy - drawH * 0.5;
      ctx.drawImage(sprite, i * sw, 0, sw, sprite.height, drawX, drawY, stripW, drawH);
    }

    // Refined studio key-light & depth falloff across angled vinyl sleeve
    const shadeGrad = ctx.createLinearGradient(minX, cy, maxX, cy);
    const farShade = lightGallery ? 'rgba(15, 23, 42, 0.20)' : 'rgba(5, 7, 14, 0.44)';
    const nearShade = lightGallery ? 'rgba(255, 255, 255, 0.06)' : 'rgba(255, 255, 255, 0.05)';
    if (yawDeg > 0) {
      shadeGrad.addColorStop(0, nearShade);
      shadeGrad.addColorStop(0.32, 'rgba(0, 0, 0, 0)');
      shadeGrad.addColorStop(1, farShade);
    } else {
      shadeGrad.addColorStop(0, farShade);
      shadeGrad.addColorStop(0.68, 'rgba(0, 0, 0, 0)');
      shadeGrad.addColorStop(1, nearShade);
    }
    ctx.fillStyle = shadeGrad;
    ctx.fillRect(minX - 2, cy - maxHalfH - 2, spanX + 4, maxHalfH * 2 + 4);
    ctx.restore();

    // Specular beveled jacket edge highlight (brighter along front-facing near edge)
    const bevelGrad = ctx.createLinearGradient(minX, cy - maxHalfH, maxX, cy + maxHalfH);
    if (lightGallery) {
      if (yawDeg > 0) {
        bevelGrad.addColorStop(0, 'rgba(255, 255, 255, 0.80)');
        bevelGrad.addColorStop(1, 'rgba(15, 23, 42, 0.14)');
      } else {
        bevelGrad.addColorStop(0, 'rgba(15, 23, 42, 0.14)');
        bevelGrad.addColorStop(1, 'rgba(255, 255, 255, 0.80)');
      }
    } else {
      if (yawDeg > 0) {
        bevelGrad.addColorStop(0, 'rgba(255, 255, 255, 0.30)');
        bevelGrad.addColorStop(0.45, 'rgba(255, 255, 255, 0.12)');
        bevelGrad.addColorStop(1, 'rgba(255, 255, 255, 0.05)');
      } else {
        bevelGrad.addColorStop(0, 'rgba(255, 255, 255, 0.05)');
        bevelGrad.addColorStop(0.55, 'rgba(255, 255, 255, 0.12)');
        bevelGrad.addColorStop(1, 'rgba(255, 255, 255, 0.30)');
      }
    }
    ctx.strokeStyle = bevelGrad;
    ctx.lineWidth = 1.05;
    tracePerspectiveRoundedQuad(ctx, tlX, tlY, trX, trY, brX, brY, blX, blY, cornerRatio);
    ctx.stroke();
  }

  // Native Canvas Feathered Mirror Floor Reflection (flush to perspective base, zero flicker)
  if (drawReflection && typeof document !== 'undefined') {
    const reflH = Math.round(size * 0.40);
    const minBotY = cy + Math.min(leftHalfH, rightHalfH);
    const maxBotY = cy + maxHalfH;
    const extraSlope = Math.ceil(Math.max(0, maxBotY - minBotY));
    const scratchH = reflH + extraSlope + 4;
    const reflW = Math.max(16, Math.ceil(spanX) + 6);
    if (!reflectScratchCanvas) {
      reflectScratchCanvas = document.createElement('canvas');
    }
    const rpxW = Math.max(16, Math.ceil(reflW * dpr));
    const rpxH = Math.max(16, Math.ceil(scratchH * dpr));
    if (reflectScratchCanvas.width < rpxW || reflectScratchCanvas.height < rpxH) {
      reflectScratchCanvas.width = Math.max(reflectScratchCanvas.width, rpxW);
      reflectScratchCanvas.height = Math.max(reflectScratchCanvas.height, rpxH);
    }
    const rctx = reflectScratchCanvas.getContext('2d');
    if (rctx) {
      rctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      rctx.clearRect(0, 0, reflW, scratchH);

      const offsetX = minX - 3;
      const floorTop = minBotY + 3;

      if (Math.abs(yawDeg) < 0.85) {
        rctx.save();
        traceRoundedRect(rctx, 3, 0, size, reflH, cardRadius);
        rctx.clip();
        rctx.translate(3, reflH);
        rctx.scale(1, -1);
        rctx.drawImage(
          sprite,
          0,
          sprite.height * 0.60,
          sprite.width,
          sprite.height * 0.40,
          0,
          0,
          size,
          reflH,
        );
        rctx.restore();
      } else {
        const slices = 34;
        const sw = sprite.width / slices;
        for (let i = 0; i < slices; i += 1) {
          const t0 = i / slices;
          const t1 = (i + 1) / slices;
          const p0 = projX(-halfW + t0 * size);
          const p1 = projX(-halfW + t1 * size);
          const stripW = Math.max(0.85, Math.abs(p1.x - p0.x) + 1.0);
          const drawX = Math.min(p0.x, p1.x) - offsetX - 0.25;
          const perspMid = (p0.persp + p1.persp) * 0.5;
          const sliceH = reflH * perspMid;
          const stripTop = cy + halfH * perspMid + 3 - floorTop;
          rctx.save();
          rctx.translate(drawX, stripTop + sliceH);
          rctx.scale(1, -1);
          rctx.drawImage(
            sprite,
            i * sw,
            sprite.height * 0.60,
            sw,
            sprite.height * 0.40,
            0,
            0,
            stripW,
            sliceH,
          );
          rctx.restore();
        }
      }

      rctx.globalCompositeOperation = 'destination-in';
      const fade = rctx.createLinearGradient(0, 0, 0, reflH + extraSlope * 0.6);
      if (lightGallery) {
        fade.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.28)' : 'rgba(0, 0, 0, 0.18)');
        fade.addColorStop(0.38, isCenterFocused ? 'rgba(0, 0, 0, 0.11)' : 'rgba(0, 0, 0, 0.065)');
        fade.addColorStop(0.75, 'rgba(0, 0, 0, 0.025)');
        fade.addColorStop(1, 'rgba(0, 0, 0, 0)');
      } else {
        fade.addColorStop(0, isCenterFocused ? 'rgba(0, 0, 0, 0.36)' : 'rgba(0, 0, 0, 0.22)');
        fade.addColorStop(0.36, isCenterFocused ? 'rgba(0, 0, 0, 0.15)' : 'rgba(0, 0, 0, 0.08)');
        fade.addColorStop(0.74, 'rgba(0, 0, 0, 0.03)');
        fade.addColorStop(1, 'rgba(0, 0, 0, 0)');
      }
      rctx.fillStyle = fade;
      rctx.fillRect(0, 0, reflW, scratchH);
      rctx.globalCompositeOperation = 'source-over';

      ctx.drawImage(
        reflectScratchCanvas,
        0,
        0,
        Math.round(reflW * dpr),
        Math.round(scratchH * dpr),
        offsetX,
        floorTop,
        reflW,
        scratchH,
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

  const accentHex = player.palette.accentDark || player.palette.accentLight || '#6b96ff';
  const isCoda = coverFlowStyle.value === 'coda';
  const lightGallery = isLightGallery.value;
  const cardSize = cardSizePx.value;
  const isCompactMobile = stageH < 500;
  const deckCy = stageH * (isCompactMobile ? 0.42 : 0.43);
  const deckCx = stageW * 0.5;

  // 1. Dynamic Apple Studio Ambient Gallery Backdrop (palette-reactive spotlight + subtle floor sheen)
  if (lightGallery) {
    const bgGrad = ctx.createLinearGradient(0, 0, 0, stageH);
    bgGrad.addColorStop(0, '#f6f7fa');
    bgGrad.addColorStop(0.55, '#fbfbfd');
    bgGrad.addColorStop(1, '#eff2f8');
    ctx.fillStyle = bgGrad;
    ctx.fillRect(0, 0, stageW, stageH);

    const lightSpot = ctx.createRadialGradient(
      deckCx,
      deckCy - cardSize * 0.12,
      cardSize * 0.15,
      deckCx,
      deckCy,
      Math.max(stageW * 0.52, cardSize * 2.4),
    );
    lightSpot.addColorStop(0, rgbaOf(ambientAccentRgb, 0.11));
    lightSpot.addColorStop(0.5, rgbaOf(ambientPrimaryRgb, 0.045));
    lightSpot.addColorStop(1, 'rgba(251, 251, 253, 0)');
    ctx.fillStyle = lightSpot;
    ctx.fillRect(0, 0, stageW, stageH);
  } else {
    const baseGrad = ctx.createLinearGradient(0, 0, 0, stageH);
    baseGrad.addColorStop(0, '#10131e');
    baseGrad.addColorStop(0.52, '#0c0f18');
    baseGrad.addColorStop(1, '#07090f');
    ctx.fillStyle = baseGrad;
    ctx.fillRect(0, 0, stageW, stageH);

    // Primary overhead studio gallery spotlight anchored behind the focused cover
    const spotR = Math.max(stageW * 0.56, cardSize * 2.55);
    const spotGrad = ctx.createRadialGradient(
      deckCx,
      deckCy - cardSize * 0.08,
      cardSize * 0.1,
      deckCx,
      deckCy,
      spotR,
    );
    spotGrad.addColorStop(0, rgbaOf(ambientPrimaryRgb, isCoda ? 0.46 : 0.56));
    spotGrad.addColorStop(0.36, rgbaOf(ambientPrimaryRgb, isCoda ? 0.21 : 0.28));
    spotGrad.addColorStop(0.72, rgbaOf(ambientSecondaryRgb, 0.08));
    spotGrad.addColorStop(1, 'rgba(7, 9, 15, 0)');
    ctx.fillStyle = spotGrad;
    ctx.fillRect(0, 0, stageW, stageH);

    // Secondary atmospheric counter-fill washes for sculptural gallery depth
    const fill1 = ctx.createRadialGradient(
      stageW * 0.24,
      stageH * 0.24,
      10,
      stageW * 0.24,
      stageH * 0.24,
      Math.max(stageW, stageH) * 0.62,
    );
    fill1.addColorStop(0, rgbaOf(ambientSecondaryRgb, isCoda ? 0.24 : 0.34));
    fill1.addColorStop(1, 'rgba(7, 9, 15, 0)');
    ctx.fillStyle = fill1;
    ctx.fillRect(0, 0, stageW, stageH);

    const fill2 = ctx.createRadialGradient(
      stageW * 0.78,
      stageH * 0.34,
      10,
      stageW * 0.78,
      stageH * 0.34,
      Math.max(stageW, stageH) * 0.58,
    );
    fill2.addColorStop(0, rgbaOf(ambientAccentRgb, isCoda ? 0.16 : 0.24));
    fill2.addColorStop(1, 'rgba(7, 9, 15, 0)');
    ctx.fillStyle = fill2;
    ctx.fillRect(0, 0, stageW, stageH);
  }

  const total = player.queue.length;
  if (total === 0) {
    lastDrawnHitBoxes = [];
    return;
  }

  // Satin studio gallery floor plane + subtle horizon sheen below cover row
  const horizonY = deckCy + cardSize * 0.5 + 3;
  const floorGrad = ctx.createLinearGradient(0, horizonY, 0, stageH);
  if (lightGallery) {
    floorGrad.addColorStop(0, 'rgba(255, 255, 255, 0.68)');
    floorGrad.addColorStop(0.32, 'rgba(244, 246, 251, 0.90)');
    floorGrad.addColorStop(1, '#eff2f8');
  } else {
    floorGrad.addColorStop(0, rgbaOf(ambientPrimaryRgb, 0.11));
    floorGrad.addColorStop(0.28, 'rgba(9, 11, 18, 0.54)');
    floorGrad.addColorStop(1, '#07090f');
  }
  ctx.fillStyle = floorGrad;
  ctx.fillRect(0, horizonY, stageW, stageH - horizonY);

  // Subtle horizontal studio floor highlight kiss right at the horizon seam
  const sheenHalfW = Math.min(stageW * 0.46, cardSize * 1.9);
  const horizonSheen = ctx.createLinearGradient(deckCx - sheenHalfW, horizonY, deckCx + sheenHalfW, horizonY);
  if (lightGallery) {
    horizonSheen.addColorStop(0, 'rgba(15, 23, 42, 0)');
    horizonSheen.addColorStop(0.5, 'rgba(15, 23, 42, 0.08)');
    horizonSheen.addColorStop(1, 'rgba(15, 23, 42, 0)');
  } else {
    horizonSheen.addColorStop(0, 'rgba(255, 255, 255, 0)');
    horizonSheen.addColorStop(0.32, rgbaOf(ambientAccentRgb, 0.14));
    horizonSheen.addColorStop(0.5, 'rgba(255, 255, 255, 0.16)');
    horizonSheen.addColorStop(0.68, rgbaOf(ambientAccentRgb, 0.14));
    horizonSheen.addColorStop(1, 'rgba(255, 255, 255, 0)');
  }
  ctx.fillStyle = horizonSheen;
  ctx.fillRect(deckCx - sheenHalfW, horizonY - 0.5, sheenHalfW * 2, 1.25);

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
      ambientAccentRgb,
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

  // Smoothly crossfade dynamic studio ambient lighting toward focused cover palette
  const targetColors = resolveTargetStudioColors();
  const colorDiff =
    Math.abs(targetColors.primary.r - ambientPrimaryRgb.r) +
    Math.abs(targetColors.primary.g - ambientPrimaryRgb.g) +
    Math.abs(targetColors.primary.b - ambientPrimaryRgb.b) +
    Math.abs(targetColors.secondary.r - ambientSecondaryRgb.r) +
    Math.abs(targetColors.secondary.g - ambientSecondaryRgb.g) +
    Math.abs(targetColors.secondary.b - ambientSecondaryRgb.b) +
    Math.abs(targetColors.accent.r - ambientAccentRgb.r) +
    Math.abs(targetColors.accent.g - ambientAccentRgb.g) +
    Math.abs(targetColors.accent.b - ambientAccentRgb.b);
  if (colorDiff > 1.2) {
    const ck = 1 - Math.exp(-dtSec * 6.5);
    ambientPrimaryRgb = mixRgb(ambientPrimaryRgb, targetColors.primary, ck);
    ambientSecondaryRgb = mixRgb(ambientSecondaryRgb, targetColors.secondary, ck);
    ambientAccentRgb = mixRgb(ambientAccentRgb, targetColors.accent, ck);
    dirty = true;
    needsMoreFrames = true;
  } else if (colorDiff > 0.01) {
    ambientPrimaryRgb = targetColors.primary;
    ambientSecondaryRgb = targetColors.secondary;
    ambientAccentRgb = targetColors.accent;
    dirty = true;
  }

  if (centerTapPulse > 0.008) {
    centerTapPulse = Math.max(0, centerTapPulse - dtSec * 2.8);
    dirty = true;
    needsMoreFrames = true;
  } else if (centerTapPulse !== 0) {
    centerTapPulse = 0;
    dirty = true;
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

function toggleFocusedPlay(fromArtworkTap = false) {
  const idx = centerIndex.value;
  if (idx < 0 || idx >= player.queue.length) return;
  echoSystem.haptic('light');
  wakeControls(true);
  if (fromArtworkTap) {
    centerTapPulse = 1;
    markDirty();
  }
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
      toggleFocusedPlay(true);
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
    player.palette.accentLight,
    player.palette.fluidColors?.[0],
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
  const initColors = resolveTargetStudioColors();
  ambientPrimaryRgb = initColors.primary;
  ambientSecondaryRgb = initColors.secondary;
  ambientAccentRgb = initColors.accent;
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

    <!-- Minimal Top Header: Back Pill Only (Zero duplicated song/album title; top-right pills sit cleanly unobstructed) -->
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
    </header>

    <!-- Single Refined Apple Studio Typography Caption Below Center Cover -->
    <div v-if="focusedSong" class="cf-center-caption pointer-events-none" data-coverflow-caption>
      <div class="cf-caption-title truncate">{{ focusedSong.title }}</div>
      <div class="cf-caption-sub truncate">
        <span>{{ focusedSong.artist }}</span>
        <span v-if="player.queue.length > 1" class="cf-caption-idx tabular-nums">
          · {{ centerIndex + 1 }} / {{ player.queue.length }}
        </span>
      </div>
    </div>

    <!-- Sleek Minimal Floating Studio Transport Capsule -->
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
        <div class="cf-mini-thumb shrink-0 flex items-center justify-center">
          <img
            v-if="player.currentSong?.coverUrl"
            :src="player.currentSong.coverUrl"
            referrerpolicy="no-referrer"
            alt=""
            class="w-full h-full object-cover"
          />
          <Icon v-else :icon="iconMusic" class="w-4 h-4 opacity-50" />
        </div>
        <div class="min-w-0 flex-1">
          <div class="cf-mini-title truncate">{{ player.currentSong?.title || focusedSong.title }}</div>
          <div class="cf-mini-artist truncate">{{ player.currentSong?.artist || focusedSong.artist }}</div>
        </div>
      </div>

      <!-- Center: Crisp Transport Controls -->
      <div class="cf-transport-row">
        <button type="button" class="cf-icon-btn am-tap" aria-label="上一张" @click="stepBy(-1)">
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-4.5 h-4.5" />
        </button>
        <button type="button" class="cf-play-btn am-tap" aria-label="播放暂停" @click="toggleFocusedPlay()">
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
  background: linear-gradient(180deg, #f6f7fa 0%, #fbfbfd 55%, #eff2f8 100%);
  --cf-ink: #11131a;
  --cf-muted: rgba(17, 19, 26, 0.56);
  --cf-bar-bg: rgba(255, 255, 255, 0.82);
  --cf-bar-border: rgba(15, 23, 42, 0.09);
  --cf-bar-shadow: 0 14px 36px rgba(15, 23, 42, 0.09), inset 0 1px 0 rgba(255, 255, 255, 0.96);
  --cf-thumb-border: rgba(15, 23, 42, 0.08);
  --cf-btn-hover-bg: rgba(15, 23, 42, 0.06);
  --cf-btn-active-bg: rgba(52, 86, 190, 0.13);
  --cf-btn-active-fg: #3456be;
  --cf-play-bg: #11131a;
  --cf-play-fg: #ffffff;
  --cf-caption-shadow: none;
}

.cf-stage.is-coda-dark {
  background: radial-gradient(ellipse 80% 62% at 50% 42%, #1b2236 0%, #0e111b 56%, #07090f 100%);
  --cf-ink: rgba(255, 255, 255, 0.96);
  --cf-muted: rgba(255, 255, 255, 0.62);
  --cf-bar-bg: linear-gradient(180deg, rgba(28, 32, 46, 0.66) 0%, rgba(14, 16, 25, 0.78) 100%);
  --cf-bar-border: rgba(255, 255, 255, 0.15);
  --cf-bar-shadow: 0 20px 44px rgba(0, 0, 0, 0.44), inset 0 1px 0 rgba(255, 255, 255, 0.16);
  --cf-thumb-border: rgba(255, 255, 255, 0.16);
  --cf-btn-hover-bg: rgba(255, 255, 255, 0.10);
  --cf-btn-active-bg: rgba(139, 176, 255, 0.20);
  --cf-btn-active-fg: #a4c2ff;
  --cf-play-bg: rgba(255, 255, 255, 0.96);
  --cf-play-fg: #0e1018;
  --cf-caption-shadow: 0 2px 14px rgba(0, 0, 0, 0.45);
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
  top: max(var(--safe-top), 12px);
  left: max(var(--safe-left), 16px);
  z-index: 20;
  display: flex;
  align-items: center;
  pointer-events: none;
}

.cf-back-pill {
  pointer-events: auto;
  width: 34px;
  height: 34px;
  border-radius: 999px;
  border: 0.5px solid var(--cf-bar-border);
  background: var(--cf-bar-bg);
  -webkit-backdrop-filter: blur(22px) saturate(1.65);
  backdrop-filter: blur(22px) saturate(1.65);
  color: var(--cf-ink);
  box-shadow: var(--cf-bar-shadow);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}

.cf-center-caption {
  position: absolute;
  left: 50%;
  bottom: calc(max(var(--safe-bottom), 12px) + 68px);
  transform: translateX(-50%);
  z-index: 15;
  width: min(400px, 68vw);
  text-align: center;
  text-shadow: var(--cf-caption-shadow);
}

.cf-caption-title {
  font-size: 16px;
  font-weight: 650;
  letter-spacing: -0.02em;
  color: var(--cf-ink);
  line-height: 1.28;
}

.cf-caption-sub {
  margin-top: 3px;
  font-size: 12px;
  font-weight: 500;
  letter-spacing: -0.005em;
  color: var(--cf-muted);
}

.cf-caption-idx {
  margin-left: 3px;
  opacity: 0.72;
}

.cf-bottom-bar {
  position: absolute;
  left: 50%;
  bottom: max(var(--safe-bottom), 12px);
  transform: translate3d(-50%, 0, 0);
  z-index: 20;
  width: min(656px, calc(100vw - 32px));
  height: 54px;
  padding: 0 10px 0 9px;
  border-radius: 999px;
  border: 0.5px solid var(--cf-bar-border);
  background: var(--cf-bar-bg);
  -webkit-backdrop-filter: blur(28px) saturate(1.75);
  backdrop-filter: blur(28px) saturate(1.75);
  box-shadow: var(--cf-bar-shadow);
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr);
  align-items: center;
  gap: 12px;
  transition: opacity 240ms ease;
}

.cf-bottom-bar.is-idle {
  opacity: 0.36;
}

.cf-mini-thumb {
  width: 36px;
  height: 36px;
  border-radius: 10px;
  overflow: hidden;
  background: rgba(128, 128, 128, 0.14);
  border: 0.5px solid var(--cf-thumb-border);
}

.cf-mini-title {
  font-size: 12.5px;
  font-weight: 650;
  letter-spacing: -0.015em;
  color: var(--cf-ink);
  line-height: 1.22;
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
  gap: 8px;
}

.cf-tools-row {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 4px;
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

.cf-icon-btn:hover {
  opacity: 1;
  background: var(--cf-btn-hover-bg);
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
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.24);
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

@media (max-width: 680px) {
  .cf-bottom-bar {
    gap: 8px;
    padding: 0 8px;
  }
  .cf-transport-row {
    gap: 4px;
  }
  .cf-tools-row {
    gap: 2px;
  }
}

@media (max-height: 440px) {
  .cf-bottom-bar {
    height: 48px;
    bottom: max(var(--safe-bottom), 8px);
  }
  .cf-mini-thumb {
    width: 32px;
    height: 32px;
    border-radius: 8px;
  }
  .cf-center-caption {
    bottom: calc(max(var(--safe-bottom), 8px) + 56px);
  }
  .cf-caption-title {
    font-size: 14.5px;
  }
  .cf-caption-sub {
    font-size: 11px;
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
