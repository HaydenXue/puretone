<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconFocus2 from '@iconify/icons-tabler/focus-2';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconDisc from '@iconify/icons-tabler/disc';
import type { MeluneLandscapeStageOptions } from '@/services/plugins/types';
import type { Song } from '@/types/music';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { useGravityParallax } from '@/composables/useGravityParallax';
import {
  clampFoliaCamera,
  clampFoliaZoom,
  computeActiveLineSweepRatio,
  computeCenteredHeroCamera,
  computeFolia2DLayout,
  computeMosaicSpriteCapacity,
  computeVisibleFoliaCells,
  computeZoomedFoliaCamera,
  hitTestFoliaCanvasPoint,
  resolveFoliaTileSize,
  type Folia2DLayout,
} from '@/utils/foliaMosaic';

const props = defineProps<{
  active: boolean;
  displayedCoverUrl: string;
  stageOptions?: MeluneLandscapeStageOptions;
  cleanHeroMode?: boolean;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const { t } = useI18n();

const stageRef = ref<HTMLElement | null>(null);
const canvasRef = ref<HTMLCanvasElement | null>(null);

const { tiltX: mosaicTiltX, tiltY: mosaicTiltY } = useGravityParallax({
  active: () =>
    props.active &&
    settings.gravity3dParallax &&
    !settings.desktopLowGpuMode &&
    props.stageOptions?.gravityParallax !== false,
  containerRef: stageRef,
  strength: () => props.stageOptions?.gravityStrength || settings.gravity3dStrength || 'normal',
});

const mosaicCanvasParallaxStyle = computed(() => {
  const x = mosaicTiltX.value * 9;
  const y = mosaicTiltY.value * 7;
  if (Math.abs(x) < 0.1 && Math.abs(y) < 0.1) return undefined;
  return {
    transform: `translate3d(${x.toFixed(1)}px, ${y.toFixed(1)}px, 0) scale(1.022)`,
  };
});
const pannedAway = ref(false);
const zoomBadgeText = ref('1.00×');
const showVinylSleeve = ref(props.stageOptions?.showVinyl !== false);
const hudHidden = ref(false);
const floatingLyricText = ref('');
const floatingProgressPct = ref(0);
let vinylAngleRad = 0;
let lastDomHudSyncTs = 0;
const hoveredTileMeta = ref<{
  key: string;
  song: Song;
  screenX: number;
  screenY: number;
} | null>(null);

const SYSTEM_FONT =
  '-apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "HarmonyOS Sans SC", "MiSans", "Noto Sans CJK SC", sans-serif';

const TILE_FALLBACK_RGB: readonly string[] = [
  '#1b2436',
  '#271e38',
  '#1a2e2c',
  '#332028',
  '#23273b',
  '#2c261f',
];

interface CoverEntry {
  img: HTMLImageElement;
  status: 'loading' | 'ready' | 'error';
  lastUsed: number;
}

interface HitControlRect {
  id: 'play' | 'prev' | 'next' | 'mode' | 'scrub';
  x: number;
  y: number;
  w: number;
  h: number;
}

const MAX_CACHE_ENTRIES = 420;
let maxMosaicSprites = 384;
const MAX_LYRIC_WRAP_CACHE = 32;
const MAX_CONCURRENT_LOADS = 8;
const MAX_SPRITES_PER_FRAME = 10;
const coverCache = new Map<string, CoverEntry>();
const mosaicSpriteCache = new Map<string, HTMLCanvasElement>();
const lyricWrapCache = new Map<string, { lines: string[]; widths: number[] }>();
const pendingUrls: string[] = [];
let inFlightLoads = 0;
let spriteBudgetRemaining = MAX_SPRITES_PER_FRAME;
let spritesDeferred = false;
let wallBitmapRevision = 0;
let wallCacheKey = '';
let wallCacheCanvas: HTMLCanvasElement | null = null;

function releaseMosaicSprite(canvas: HTMLCanvasElement) {
  canvas.width = 0;
  canvas.height = 0;
}

function clearMosaicWallCache() {
  wallCacheKey = '';
  if (wallCacheCanvas) {
    releaseMosaicSprite(wallCacheCanvas);
    wallCacheCanvas = null;
  }
}

function clearMosaicSpritePool() {
  mosaicSpriteCache.forEach((c) => releaseMosaicSprite(c));
  mosaicSpriteCache.clear();
  lyricWrapCache.clear();
  clearMosaicWallCache();
}

let heroBlurKey = '';
let heroBlurCanvas: HTMLCanvasElement | null = null;
let lastRenderedCanvasW = 0;
let lastRenderedCanvasH = 0;
let lastRenderedDpr = 1;

let viewportW = 800;
let viewportH = 390;
let camX = 0;
let camY = 0;
let camZoom = 1;
let velX = 0;
let velY = 0;
let targetCamX: number | null = null;
let targetCamY: number | null = null;
let targetZoom: number | null = null;
let hoveredKey = '';
let isDragging = false;
let didDragMove = false;
let dragStartX = 0;
let dragStartY = 0;
let dragOriginCamX = 0;
let dragOriginCamY = 0;
let lastMoveX = 0;
let lastMoveY = 0;
let lastMoveTs = 0;
let activePointerId = -1;

let rafId = 0;
let lastFrameTs = 0;
let dirty = true;
let hitControls: HitControlRect[] = [];
let cachedLayout: Folia2DLayout | null = null;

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

function buildBlurredHeroTexture(url: string, img: HTMLImageElement) {
  if (!url || !img.complete || img.naturalWidth <= 0 || typeof document === 'undefined') return;
  try {
    const s1 = document.createElement('canvas');
    s1.width = 36;
    s1.height = 36;
    const c1 = s1.getContext('2d');
    if (!c1) return;
    c1.drawImage(img, 0, 0, 36, 36);

    const s2 = document.createElement('canvas');
    s2.width = 72;
    s2.height = 72;
    const c2 = s2.getContext('2d');
    if (!c2) return;
    c2.imageSmoothingEnabled = true;
    c2.drawImage(s1, 0, 0, 72, 72);

    c1.clearRect(0, 0, 36, 36);
    c1.imageSmoothingEnabled = true;
    c1.drawImage(s2, 0, 0, 36, 36);

    c2.clearRect(0, 0, 72, 72);
    c2.drawImage(s1, 0, 0, 72, 72);

    heroBlurKey = url;
    heroBlurCanvas = s2;
  } catch {
    heroBlurCanvas = null;
  }
}

function pumpCoverQueue() {
  if (!props.active) return;
  while (inFlightLoads < MAX_CONCURRENT_LOADS && pendingUrls.length > 0) {
    const url = pendingUrls.shift();
    if (!url) continue;
    const entry = coverCache.get(url);
    if (!entry || entry.status !== 'loading') continue;
    inFlightLoads += 1;
    entry.img.onload = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'ready';
      wallBitmapRevision += 1;
      if (url === (props.displayedCoverUrl || cachedLayout?.hero.song.coverUrl || '')) {
        buildBlurredHeroTexture(url, entry.img);
      }
      markDirty();
      pumpCoverQueue();
    };
    entry.img.onerror = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'error';
      pumpCoverQueue();
    };
    entry.img.src = url;
  }
}

function evictCoverCacheIfNeeded() {
  while (coverCache.size > MAX_CACHE_ENTRIES) {
    const oldestKey = coverCache.keys().next().value;
    if (!oldestKey) break;
    coverCache.delete(oldestKey);
    if (coverCache.size <= MAX_CACHE_ENTRIES) break;
  }
}

function requestCoverImage(url: string): HTMLImageElement | null {
  const clean = String(url || '').trim();
  if (!clean) return null;
  const existing = coverCache.get(clean);
  if (existing) {
    coverCache.delete(clean);
    coverCache.set(clean, existing);
    if (existing.status === 'ready') return existing.img;
    return null;
  }

  const img = new Image();
  img.decoding = 'async';
  img.referrerPolicy = 'no-referrer';
  coverCache.set(clean, { img, status: 'loading', lastUsed: 0 });
  evictCoverCacheIfNeeded();
  pendingUrls.push(clean);
  pumpCoverQueue();
  return null;
}

function getMosaicTileSprite(url: string, tileRadius: number, cellSize: number, hasHairline: boolean): HTMLCanvasElement | null {
  const clean = String(url || '').trim();
  if (!clean || typeof document === 'undefined') return null;
  const ratioKey = Math.round((tileRadius / Math.max(1, cellSize)) * 100);
  const key = `${clean}|${ratioKey}|${hasHairline ? 1 : 0}`;
  const hit = mosaicSpriteCache.get(key);
  if (hit) {
    mosaicSpriteCache.delete(key);
    mosaicSpriteCache.set(key, hit);
    return hit;
  }
  const img = requestCoverImage(clean);
  if (!img) return null;
  if (spriteBudgetRemaining <= 0) {
    spritesDeferred = true;
    return null;
  }
  spriteBudgetRemaining -= 1;

  const spriteSize = 192;
  const sprite = document.createElement('canvas');
  sprite.width = spriteSize;
  sprite.height = spriteSize;
  const sctx = sprite.getContext('2d');
  if (!sctx) {
    releaseMosaicSprite(sprite);
    return null;
  }
  const rPx = (tileRadius / Math.max(1, cellSize)) * spriteSize;
  sctx.save();
  traceRoundedRect(sctx, 0, 0, spriteSize, spriteSize, rPx);
  sctx.clip();
  drawCoverBitmap(sctx, img, 0, 0, spriteSize, spriteSize);
  sctx.restore();
  if (hasHairline) {
    sctx.strokeStyle = 'rgba(255, 255, 255, 0.08)';
    sctx.lineWidth = 1.4;
    traceRoundedRect(sctx, 0.7, 0.7, spriteSize - 1.4, spriteSize - 1.4, Math.max(0, rPx - 0.7));
    sctx.stroke();
  }

  mosaicSpriteCache.set(key, sprite);
  wallBitmapRevision += 1;
  while (mosaicSpriteCache.size > maxMosaicSprites) {
    const oldest = mosaicSpriteCache.entries().next().value as [string, HTMLCanvasElement] | undefined;
    if (!oldest) break;
    mosaicSpriteCache.delete(oldest[0]);
    releaseMosaicSprite(oldest[1]);
  }
  return sprite;
}

function drawCoverBitmap(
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

function wrapCanvasText(ctx: CanvasRenderingContext2D, text: string, maxW: number, maxLines: number): string[] {
  const clean = String(text || '').trim();
  if (!clean || maxW <= 16) return [];
  const lines: string[] = [];
  let remaining = clean;
  while (remaining.length > 0 && lines.length < maxLines) {
    if (ctx.measureText(remaining).width <= maxW) {
      lines.push(remaining);
      remaining = '';
      break;
    }
    let lo = 1;
    let hi = remaining.length;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (ctx.measureText(remaining.slice(0, mid)).width <= maxW) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    let split = Math.max(1, lo);
    const spaceIdx = remaining.lastIndexOf(' ', split);
    if (spaceIdx > Math.floor(split * 0.45)) {
      split = spaceIdx;
    }
    const isLast = lines.length === maxLines - 1;
    let chunk = remaining.slice(0, split).trim();
    if (isLast && remaining.slice(split).trim().length > 0) {
      while (chunk.length > 1 && ctx.measureText(`${chunk}…`).width > maxW) {
        chunk = chunk.slice(0, -1);
      }
      chunk = `${chunk}…`;
      lines.push(chunk);
      remaining = '';
    } else {
      lines.push(chunk);
      remaining = remaining.slice(split).trim();
    }
  }
  return lines;
}

function getCachedLyricLayout(
  ctx: CanvasRenderingContext2D,
  text: string,
  maxW: number,
  maxLines: number,
  fontKey: string,
): { lines: string[]; widths: number[] } {
  const key = `${fontKey}|${Math.round(maxW)}|${maxLines}|${text}`;
  const hit = lyricWrapCache.get(key);
  if (hit) {
    lyricWrapCache.delete(key);
    lyricWrapCache.set(key, hit);
    return hit;
  }
  const lines = wrapCanvasText(ctx, text, maxW, maxLines);
  const widths = lines.map((line) => ctx.measureText(line).width);
  const entry = { lines, widths };
  lyricWrapCache.set(key, entry);
  while (lyricWrapCache.size > MAX_LYRIC_WRAP_CACHE) {
    const oldest = lyricWrapCache.keys().next().value;
    if (!oldest) break;
    lyricWrapCache.delete(oldest);
  }
  return entry;
}

function formatClock(ms: number): string {
  const sec = Math.max(0, Math.floor((ms || 0) / 1000));
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${m}:${String(s).padStart(2, '0')}`;
}

function computeInterpolatedNowMs(): number {
  const est = Math.max(0, player.getInterpolatedTimeMs());
  return player.durationMs > 0 ? Math.min(player.durationMs, est) : est;
}

function computeVinylOpticalOffsetX(layout: Folia2DLayout, zoom: number): number {
  if (!showVinylSleeve.value) return 0;
  const hw = layout.hero.width * clampFoliaZoom(zoom);
  if (hw < 110) return 0;
  // Half-exposed vinyl protrudes right by ~0.34*hw; shift camera left by ~0.16*hw so [cover + vinyl] sits optically dead-center!
  return -Math.round(hw * 0.16);
}

function rebuildLayout(centerHero: boolean) {
  const density = props.stageOptions?.mosaicDensity || 'auto';
  const tileSize = resolveFoliaTileSize(viewportW, viewportH, density);
  const gap = props.stageOptions?.gap ?? 2;
  const next = computeFolia2DLayout(player.queue, player.currentIndex, tileSize, gap);
  cachedLayout = next;
  wallCacheKey = '';
  if (!next) return;
  if (centerHero) {
    camZoom = 1;
    targetZoom = null;
    zoomBadgeText.value = '1.00×';
    const centered = computeCenteredHeroCamera(
      next,
      viewportW,
      viewportH,
      camZoom,
      computeVinylOpticalOffsetX(next, camZoom),
    );
    camX = centered.camX;
    camY = centered.camY;
    targetCamX = null;
    targetCamY = null;
    velX = 0;
    velY = 0;
    pannedAway.value = false;
  } else {
    const clamped = clampFoliaCamera(next, camX, camY, viewportW, viewportH, 16, camZoom);
    camX = clamped.camX;
    camY = clamped.camY;
    updatePannedState();
  }
  markDirty();
}

function updatePannedState() {
  if (!cachedLayout) {
    pannedAway.value = false;
    return;
  }
  const centered = computeCenteredHeroCamera(
    cachedLayout,
    viewportW,
    viewportH,
    camZoom,
    computeVinylOpticalOffsetX(cachedLayout, camZoom),
  );
  const dist = Math.hypot(camX - centered.camX, camY - centered.camY);
  const away = dist > 72 || Math.abs(camZoom - 1) > 0.04;
  if (pannedAway.value !== away) {
    pannedAway.value = away;
  }
}

function recenterCamera(smooth = true) {
  if (!cachedLayout) return;
  const centered = computeCenteredHeroCamera(
    cachedLayout,
    viewportW,
    viewportH,
    1,
    computeVinylOpticalOffsetX(cachedLayout, 1),
  );
  velX = 0;
  velY = 0;
  if (smooth) {
    targetZoom = 1;
    targetCamX = centered.camX;
    targetCamY = centered.camY;
    ensureRaf();
  } else {
    camZoom = 1;
    zoomBadgeText.value = '1.00×';
    targetZoom = null;
    camX = centered.camX;
    camY = centered.camY;
    targetCamX = null;
    targetCamY = null;
    pannedAway.value = false;
    markDirty();
  }
}

function drawPlayIcon(ctx: CanvasRenderingContext2D, cx: number, cy: number, playing: boolean) {
  ctx.fillStyle = '#ffffff';
  if (playing) {
    ctx.fillRect(cx - 4.5, cy - 5.5, 3, 11);
    ctx.fillRect(cx + 1.5, cy - 5.5, 3, 11);
  } else {
    ctx.beginPath();
    ctx.moveTo(cx - 4, cy - 6);
    ctx.lineTo(cx + 6, cy);
    ctx.lineTo(cx - 4, cy + 6);
    ctx.closePath();
    ctx.fill();
  }
}

function drawPrevNextIcon(ctx: CanvasRenderingContext2D, cx: number, cy: number, isNext: boolean) {
  ctx.fillStyle = 'rgba(255, 255, 255, 0.88)';
  const dir = isNext ? 1 : -1;
  ctx.beginPath();
  ctx.moveTo(cx - 5 * dir, cy - 4.5);
  ctx.lineTo(cx + 3 * dir, cy);
  ctx.lineTo(cx - 5 * dir, cy + 4.5);
  ctx.closePath();
  ctx.fill();
  ctx.fillRect(cx + (dir > 0 ? 3.5 : -5.5), cy - 4.5, 2, 9);
}

function drawPlayModeBadge(ctx: CanvasRenderingContext2D, cx: number, cy: number) {
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.85)';
  ctx.lineWidth = 1.4;
  ctx.beginPath();
  if (player.playMode === 'shuffle') {
    ctx.moveTo(cx - 5, cy - 3);
    ctx.lineTo(cx + 5, cy + 3);
    ctx.moveTo(cx - 5, cy + 3);
    ctx.lineTo(cx + 5, cy - 3);
  } else if (player.playMode === 'repeat-one') {
    ctx.arc(cx, cy, 4.5, 0, Math.PI * 2);
    ctx.stroke();
    ctx.fillStyle = '#ffffff';
    ctx.font = `700 7px ${SYSTEM_FONT}`;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('1', cx, cy + 0.5);
    return;
  } else {
    ctx.arc(cx, cy, 4.5, 0.25, Math.PI * 1.85);
  }
  ctx.stroke();
}

function drawVinylDiscHalfExposed(
  ctx: CanvasRenderingContext2D,
  hx: number,
  hy: number,
  hw: number,
  hh: number,
  angleRad: number,
  heroImg: HTMLImageElement | null,
  accentHex: string,
) {
  const radius = Math.min(hw, hh) * 0.455;
  const cx = hx + hw * 0.94;
  const cy = hy + hh * 0.5;

  // Soft GPU-fast radial drop shadow under the emerging vinyl record (zero canvas blur stall)
  const vShadowGrad = ctx.createRadialGradient(
    cx + 5,
    cy + 7,
    radius * 0.72,
    cx + 5,
    cy + 7,
    radius * 1.18,
  );
  vShadowGrad.addColorStop(0, 'rgba(0, 0, 0, 0.56)');
  vShadowGrad.addColorStop(0.65, 'rgba(0, 0, 0, 0.24)');
  vShadowGrad.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = vShadowGrad;
  ctx.beginPath();
  ctx.arc(cx + 5, cy + 7, radius * 1.18, 0, Math.PI * 2);
  ctx.fill();

  ctx.save();
  ctx.translate(cx, cy);
  ctx.rotate(angleRad);

  // Outer beveled vinyl rim + matte dark disc base
  const discGrad = ctx.createRadialGradient(0, 0, radius * 0.26, 0, 0, radius);
  discGrad.addColorStop(0, '#171923');
  discGrad.addColorStop(0.55, '#0b0c12');
  discGrad.addColorStop(0.94, '#151722');
  discGrad.addColorStop(1, '#2a2d3d');
  ctx.beginPath();
  ctx.arc(0, 0, radius, 0, Math.PI * 2);
  ctx.fillStyle = discGrad;
  ctx.fill();

  // Dual anisotropic brushed-vinyl metallic specular light cones (45deg & 225deg)
  const coneAlpha = 0.14;
  for (const baseAng of [-Math.PI * 0.28, Math.PI * 0.72]) {
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.arc(0, 0, radius * 0.97, baseAng - 0.34, baseAng + 0.34);
    ctx.closePath();
    const sheenGrad = ctx.createRadialGradient(0, 0, radius * 0.32, 0, 0, radius);
    sheenGrad.addColorStop(0, 'rgba(255,255,255,0)');
    sheenGrad.addColorStop(0.55, `rgba(255,255,255,${coneAlpha})`);
    sheenGrad.addColorStop(1, 'rgba(255,255,255,0.03)');
    ctx.fillStyle = sheenGrad;
    ctx.fill();
  }

  // Concentric fine vinyl record grooves
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.055)';
  ctx.lineWidth = 0.85;
  for (let g = 0; g < 7; g += 1) {
    const gr = radius * (0.44 + g * 0.075);
    ctx.beginPath();
    ctx.arc(0, 0, gr, 0, Math.PI * 2);
    ctx.stroke();
  }

  // Center circular album-art vinyl label
  const labelR = radius * 0.34;
  ctx.save();
  ctx.beginPath();
  ctx.arc(0, 0, labelR, 0, Math.PI * 2);
  ctx.clip();
  if (heroImg) {
    drawCoverBitmap(ctx, heroImg, -labelR, -labelR, labelR * 2, labelR * 2);
  } else {
    ctx.fillStyle = accentHex;
    ctx.fillRect(-labelR, -labelR, labelR * 2, labelR * 2);
  }
  ctx.restore();

  // Label border + metallic spindle ring + center hole
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.28)';
  ctx.lineWidth = 1.2;
  ctx.beginPath();
  ctx.arc(0, 0, labelR, 0, Math.PI * 2);
  ctx.stroke();

  ctx.fillStyle = '#090a0f';
  ctx.beginPath();
  ctx.arc(0, 0, Math.max(3.5, radius * 0.065), 0, Math.PI * 2);
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.42)';
  ctx.lineWidth = 1;
  ctx.stroke();
  ctx.restore();
}

function renderCanvasFrame() {
  const el = stageRef.value;
  const canvas = canvasRef.value;
  if (!el || !canvas) return;

  const cw = el.clientWidth || Math.round(el.getBoundingClientRect().width);
  const ch = el.clientHeight || Math.round(el.getBoundingClientRect().height);
  if (cw > 40 && ch > 40 && (cw !== viewportW || ch !== viewportH)) {
    viewportW = cw;
    viewportH = ch;
    rebuildLayout(!pannedAway.value);
  }
  if (viewportW <= 0 || viewportH <= 0) return;

  const dpr = Math.min(2, Math.max(1, window.devicePixelRatio || 1));
  const pixelW = Math.round(viewportW * dpr);
  const pixelH = Math.round(viewportH * dpr);
  if (canvas.width !== pixelW || canvas.height !== pixelH || lastRenderedDpr !== dpr) {
    canvas.width = pixelW;
    canvas.height = pixelH;
    lastRenderedCanvasW = pixelW;
    lastRenderedCanvasH = pixelH;
    lastRenderedDpr = dpr;
  }

  const ctx = canvas.getContext('2d');
  if (!ctx) return;

  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  const layout = cachedLayout;
  const highContrast = props.stageOptions?.contrast === 'high';
  const highlightGlow = props.stageOptions?.highlightGlow !== false;
  const fluidColors = player.palette.fluidColors || ['#1b2436', '#271e38', '#1a2e2c', '#23273b'];
  const energy = Math.max(0, Math.min(1, Number(player.audioEnergy || 0)));

  // Dynamic Monet lattice atmospheric backdrop tinted directly by extracted album palette
  const baseGrad = ctx.createRadialGradient(
    viewportW * 0.28,
    viewportH * 0.25,
    12,
    viewportW * 0.5,
    viewportH * 0.5,
    Math.max(viewportW, viewportH) * 0.85,
  );
  baseGrad.addColorStop(0, fluidColors[0] || '#12182b');
  baseGrad.addColorStop(0.55, fluidColors[1] || '#090c16');
  baseGrad.addColorStop(1, '#05060b');
  ctx.fillStyle = baseGrad;
  ctx.fillRect(0, 0, viewportW, viewportH);

  if (!layout) return;

  const tileRadius = layout.gap === 0 ? 0 : layout.gap >= 6 ? 8 : 4;
  const showCaptions = Boolean(props.stageOptions?.showTileCaptions);
  const rimGlow = props.stageOptions?.rimGlow !== false;
  const z = clampFoliaZoom(camZoom);
  const visibleCells = computeVisibleFoliaCells(layout, camX, camY, viewportW, viewportH, 1, z);
  maxMosaicSprites = computeMosaicSpriteCapacity(visibleCells.length);
  spriteBudgetRemaining = MAX_SPRITES_PER_FRAME;
  spritesDeferred = false;

  // 1. Render background 1x1 album mosaic tiles via offscreen wall cache so stationary 175Hz karaoke frames blit in 1 GPU call
  const zoomQ = Math.round(z * 1000);
  const nextWallKey = `${Math.round(camX * dpr)}|${Math.round(camY * dpr)}|${zoomQ}|${pixelW}x${pixelH}|${layout.cols}x${layout.rows}:${layout.cellSize}:${layout.gap}|${showCaptions ? 1 : 0}|${wallBitmapRevision}`;
  if (typeof document !== 'undefined') {
    if (!wallCacheCanvas) {
      wallCacheCanvas = document.createElement('canvas');
    }
    if (wallCacheCanvas.width !== pixelW || wallCacheCanvas.height !== pixelH) {
      wallCacheCanvas.width = pixelW;
      wallCacheCanvas.height = pixelH;
      wallCacheKey = '';
    }
  }

  if (wallCacheCanvas && wallCacheKey === nextWallKey) {
    ctx.drawImage(wallCacheCanvas, 0, 0, viewportW, viewportH);
  } else {
    const targetCtx = wallCacheCanvas?.getContext('2d') || ctx;
    if (targetCtx !== ctx) {
      targetCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
      targetCtx.fillStyle = baseGrad;
      targetCtx.fillRect(0, 0, viewportW, viewportH);
    }

    const scaledSize = layout.cellSize * z;
    for (let i = 0; i < visibleCells.length; i += 1) {
      const cell = visibleCells[i];
      const sx = cell.x * z + camX;
      const sy = cell.y * z + camY;
      const size = scaledSize;
      const coverUrl = cell.song.coverUrl || '';
      const sprite = !showCaptions ? getMosaicTileSprite(coverUrl, tileRadius, layout.cellSize, layout.gap > 0) : null;

      if (sprite) {
        targetCtx.drawImage(sprite, sx, sy, size, size);
        continue;
      }

      targetCtx.save();
      traceRoundedRect(targetCtx, sx, sy, size, size, tileRadius * z);
      targetCtx.clip();

      targetCtx.fillStyle = TILE_FALLBACK_RGB[(cell.queueIndex + cell.col) % TILE_FALLBACK_RGB.length];
      targetCtx.fillRect(sx, sy, size, size);

      const img = requestCoverImage(coverUrl);
      if (img) {
        drawCoverBitmap(targetCtx, img, sx, sy, size, size);
      }

      if (showCaptions && size >= 64) {
        const grad = targetCtx.createLinearGradient(0, sy + size * 0.58, 0, sy + size);
        grad.addColorStop(0, 'rgba(0, 0, 0, 0)');
        grad.addColorStop(1, 'rgba(6, 7, 12, 0.78)');
        targetCtx.fillStyle = grad;
        targetCtx.fillRect(sx, sy + size * 0.56, size, size * 0.44);

        targetCtx.fillStyle = '#ffffff';
        targetCtx.textBaseline = 'bottom';
        targetCtx.textAlign = 'left';
        targetCtx.font = `600 10px ${SYSTEM_FONT}`;
        const caption = wrapCanvasText(targetCtx, cell.song.title, size - 12, 1)[0] || '';
        if (caption) targetCtx.fillText(caption, sx + 6, sy + size - 6);
      }

      // Subtle crisp tile hairline so adjacent dark covers never bleed ambiguously
      if (layout.gap > 0) {
        targetCtx.strokeStyle = 'rgba(255, 255, 255, 0.08)';
        targetCtx.lineWidth = 1;
        traceRoundedRect(targetCtx, sx + 0.5, sy + 0.5, size - 1, size - 1, tileRadius * z);
        targetCtx.stroke();
      }
      targetCtx.restore();
    }

    if (wallCacheCanvas && targetCtx !== ctx) {
      wallCacheKey = spritesDeferred ? '' : nextWallKey;
      ctx.drawImage(wallCacheCanvas, 0, 0, viewportW, viewportH);
    }
  }

  // Monet radial spotlight vignette keeping eye anchored softly toward centered album hero
  const vignette = ctx.createRadialGradient(
    viewportW * 0.5,
    viewportH * 0.5,
    Math.min(viewportW, viewportH) * 0.18,
    viewportW * 0.5,
    viewportH * 0.5,
    Math.max(viewportW, viewportH) * 0.72,
  );
  vignette.addColorStop(0, 'rgba(6, 8, 16, 0.06)');
  vignette.addColorStop(0.68, 'rgba(6, 8, 16, 0.34)');
  vignette.addColorStop(1, 'rgba(4, 5, 10, 0.68)');
  ctx.fillStyle = vignette;
  ctx.fillRect(0, 0, viewportW, viewportH);

  // Hovered brick spotlight ring (pure GPU stroke, zero wall cache rebuild!)
  if (hoveredKey) {
    const hoveredCell = visibleCells.find((c) => c.key === hoveredKey);
    if (hoveredCell) {
      const hsx = hoveredCell.x * z + camX;
      const hsy = hoveredCell.y * z + camY;
      const hsize = layout.cellSize * z;
      ctx.save();
      ctx.strokeStyle = player.palette.accentDark || '#ffffff';
      ctx.lineWidth = 2.2;
      traceRoundedRect(ctx, hsx + 1, hsy + 1, hsize - 2, hsize - 2, tileRadius * z);
      ctx.stroke();
      ctx.restore();
    }
  }

  // 2. Render center 2x2 Now-Playing Hero Card (zero SaveLayer black-hole bug!)
  const h = layout.hero;
  const hx = h.x * z + camX;
  const hy = h.y * z + camY;
  const hw = h.width * z;
  const hh = h.height * z;
  hitControls = [];

  if (hx + hw >= -24 && hx <= viewportW + 24 && hy + hh >= -24 && hy <= viewportH + 24) {
    const heroRadius = (layout.gap === 0 ? 10 : 18) * z;
    const heroCoverUrl = props.displayedCoverUrl || h.song.coverUrl || '';
    const heroImg = requestCoverImage(heroCoverUrl);
    if (heroImg && heroBlurKey !== heroCoverUrl) {
      buildBlurredHeroTexture(heroCoverUrl, heroImg);
    }

    const lowGpu = settings.liquidGlassPreset === 'off';
    const haloColor = player.palette.accentDark || player.palette.accentLight || '#6b96ff';

    // Audio-energy Aurora halo behind the crisp 2x2 Hero Album Jacket
    if (!lowGpu) {
      const haloExpand = (10 + energy * 24) * z;
      const haloGrad = ctx.createRadialGradient(
        hx + hw * 0.56,
        hy + hh * 0.5,
        hw * 0.36,
        hx + hw * 0.56,
        hy + hh * 0.5,
        hw * 0.78 + haloExpand,
      );
      haloGrad.addColorStop(0, `${haloColor}${Math.round((0.26 + energy * 0.34) * 255).toString(16).padStart(2, '0')}`);
      haloGrad.addColorStop(1, 'rgba(0,0,0,0)');
      ctx.fillStyle = haloGrad;
      ctx.fillRect(hx - haloExpand * 2, hy - haloExpand * 2, hw + haloExpand * 5.2, hh + haloExpand * 4);
    }

    // Half-exposed rotating Vinyl Record emerging cleanly from behind the right edge of the 2x2 album jacket!
    if (showVinylSleeve.value && hw >= 110) {
      drawVinylDiscHalfExposed(ctx, hx, hy, hw, hh, vinylAngleRad, heroImg, haloColor);
    }

    // Layered GPU-fast soft drop shadow under album sleeve (zero canvas blur overhead)
    for (let layer = 2; layer >= 0; layer -= 1) {
      const spread = (layer + 1) * 5 * z;
      const offsetY = (layer + 1) * 4 * z;
      ctx.fillStyle = layer === 0 ? 'rgba(0, 0, 0, 0.34)' : layer === 1 ? 'rgba(0, 0, 0, 0.2)' : 'rgba(0, 0, 0, 0.1)';
      traceRoundedRect(
        ctx,
        hx - spread * 0.4,
        hy + offsetY - spread * 0.15,
        hw + spread * 0.8,
        hh + spread * 0.55,
        heroRadius + spread * 0.45,
      );
      ctx.fill();
    }

    ctx.save();
    traceRoundedRect(ctx, hx, hy, hw, hh, heroRadius);
    ctx.clip();

    // Always draw CRISP unobstructed high-resolution album cover art (zero muddy 36px blur!)
    ctx.fillStyle = '#121521';
    ctx.fillRect(hx, hy, hw, hh);
    if (heroImg) {
      drawCoverBitmap(ctx, heroImg, hx, hy, hw, hh);
    }

    // Subtle Apple Acrylic diagonal glass specular sheen across the upper-left corner of the album jacket
    const acrylicSheen = ctx.createLinearGradient(hx, hy, hx + hw * 0.75, hy + hh * 0.65);
    acrylicSheen.addColorStop(0, 'rgba(255, 255, 255, 0.22)');
    acrylicSheen.addColorStop(0.28, 'rgba(255, 255, 255, 0.06)');
    acrylicSheen.addColorStop(0.62, 'rgba(255, 255, 255, 0)');
    ctx.fillStyle = acrylicSheen;
    ctx.fillRect(hx, hy, hw, hh);

    // Clicking anywhere on the crisp album sleeve toggles Play/Pause cleanly
    hitControls.push({ id: 'play', x: hx, y: hy, w: hw, h: hh });

    ctx.restore();

    // Outer subtle luminous rim around active 2x2 hero tile (zero expensive per-frame blur pass)
    ctx.save();
    const accentRim = player.palette.accentDark || player.palette.accentLight || 'rgba(255, 96, 130, 0.85)';
    if (rimGlow) {
      ctx.globalAlpha = 0.28 + energy * 0.34;
      ctx.strokeStyle = accentRim;
      ctx.lineWidth = (4.2 + energy * 2.5) * z;
      traceRoundedRect(ctx, hx + 0.8, hy + 0.8, hw - 1.6, hh - 1.6, heroRadius);
      ctx.stroke();
      ctx.globalAlpha = 1;
    }
    ctx.strokeStyle = rimGlow ? accentRim : 'rgba(255, 255, 255, 0.36)';
    ctx.lineWidth = (rimGlow ? 1.8 : 1.2) * z;
    traceRoundedRect(ctx, hx + 0.8, hy + 0.8, hw - 1.6, hh - 1.6, heroRadius);
    ctx.stroke();
    ctx.restore();
  }
}

function markDirty() {
  dirty = true;
  ensureRaf();
}

function stopRaf() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
}

function ensureRaf() {
  if (!props.active || rafId) return;
  lastFrameTs = performance.now();
  rafId = requestAnimationFrame(stepFrame);
}

function stepFrame(now: number) {
  rafId = 0;
  if (!props.active) return;

  const dt = Math.min(0.05, Math.max(0.001, (now - lastFrameTs) / 1000));
  lastFrameTs = now;
  let needsMoreFrames = false;

  if (cachedLayout && !isDragging) {
    if (targetZoom !== null) {
      const kz = 1 - Math.exp(-14 * dt);
      const nextZ = camZoom + (targetZoom - camZoom) * kz;
      const stepZoom = computeZoomedFoliaCamera(
        cachedLayout,
        camX,
        camY,
        camZoom,
        nextZ,
        viewportW / 2,
        viewportH / 2,
        viewportW,
        viewportH,
        16,
      );
      camZoom = stepZoom.zoom;
      if (targetCamX === null) camX = stepZoom.camX;
      if (targetCamY === null) camY = stepZoom.camY;
      zoomBadgeText.value = `${camZoom.toFixed(2)}×`;
      if (Math.abs(targetZoom - camZoom) < 0.004) {
        camZoom = targetZoom;
        targetZoom = null;
        zoomBadgeText.value = `${camZoom.toFixed(2)}×`;
      } else {
        needsMoreFrames = true;
      }
      dirty = true;
    }
    if (targetCamX !== null && targetCamY !== null) {
      const k = 1 - Math.exp(-12 * dt);
      camX += (targetCamX - camX) * k;
      camY += (targetCamY - camY) * k;
      if (Math.hypot(targetCamX - camX, targetCamY - camY) < 0.4) {
        camX = targetCamX;
        camY = targetCamY;
        targetCamX = null;
        targetCamY = null;
        updatePannedState();
      } else {
        needsMoreFrames = true;
      }
      dirty = true;
    } else if (Math.abs(velX) > 8 || Math.abs(velY) > 8) {
      const clamped = clampFoliaCamera(cachedLayout, camX + velX * dt, camY + velY * dt, viewportW, viewportH, 16, camZoom);
      if (clamped.camX !== camX + velX * dt) velX = 0;
      if (clamped.camY !== camY + velY * dt) velY = 0;
      camX = clamped.camX;
      camY = clamped.camY;
      const friction = Math.exp(-5.4 * dt);
      velX *= friction;
      velY *= friction;
      updatePannedState();
      dirty = true;
      needsMoreFrames = true;
    } else if (velX !== 0 || velY !== 0) {
      velX = 0;
      velY = 0;
      updatePannedState();
    }
  }

  if (player.isPlaying) {
    if (settings.liquidGlassPreset !== 'off') {
      vinylAngleRad = (vinylAngleRad + dt * 0.55) % (Math.PI * 2);
    }
    if (now - lastDomHudSyncTs >= 180) {
      lastDomHudSyncTs = now;
      const ms = computeInterpolatedNowMs();
      floatingProgressPct.value = player.durationMs > 0 ? Math.max(0, Math.min(100, (ms / player.durationMs) * 100)) : 0;
      const lines = player.lyrics.lines;
      if (lines.length > 0) {
        let activeIdx = 0;
        for (let i = 0; i < lines.length; i += 1) {
          if (lines[i].startMs <= ms + 140) activeIdx = i;
          else break;
        }
        floatingLyricText.value = lines[activeIdx]?.text || '';
      } else {
        floatingLyricText.value = '';
      }
    }
    dirty = true;
    needsMoreFrames = true;
  }

  if (dirty) {
    renderCanvasFrame();
    dirty = false;
    if (spritesDeferred) {
      needsMoreFrames = true;
    }
  }

  if (needsMoreFrames) {
    rafId = requestAnimationFrame(stepFrame);
  }
}

function getLocalPoint(clientX: number, clientY: number): { x: number; y: number } {
  const el = stageRef.value;
  if (!el) return { x: clientX, y: clientY };
  const rect = el.getBoundingClientRect();
  return { x: clientX - rect.left, y: clientY - rect.top };
}

const activePointers = new Map<number, { x: number; y: number }>();
let isPinching = false;
let pinchStartDist = 0;
let pinchStartZoom = 1;

function handlePointerDown(e: PointerEvent) {
  if (!props.active || (e.button !== 0 && e.pointerType === 'mouse')) return;
  activePointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
  try {
    canvasRef.value?.setPointerCapture(e.pointerId);
  } catch {
    // ignore pointer capture issues on synthetic tests
  }

  // Two-finger mobile pinch-to-zoom!
  if (activePointers.size >= 2) {
    const pts = Array.from(activePointers.values());
    pinchStartDist = Math.max(12, Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y));
    pinchStartZoom = camZoom;
    isPinching = true;
    isDragging = false;
    didDragMove = true;
    targetCamX = null;
    targetCamY = null;
    targetZoom = null;
    velX = 0;
    velY = 0;
    return;
  }

  activePointerId = e.pointerId;
  isDragging = true;
  didDragMove = false;
  targetCamX = null;
  targetCamY = null;
  velX = 0;
  velY = 0;
  dragStartX = e.clientX;
  dragStartY = e.clientY;
  dragOriginCamX = camX;
  dragOriginCamY = camY;
  lastMoveX = e.clientX;
  lastMoveY = e.clientY;
  lastMoveTs = performance.now();
}

function handlePointerMove(e: PointerEvent) {
  if (activePointers.has(e.pointerId)) {
    activePointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
  }
  if (isPinching && activePointers.size >= 2 && cachedLayout) {
    const pts = Array.from(activePointers.values());
    const dist = Math.max(12, Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y));
    const nextZoom = clampFoliaZoom(pinchStartZoom * (dist / pinchStartDist));
    const mid = getLocalPoint((pts[0].x + pts[1].x) * 0.5, (pts[0].y + pts[1].y) * 0.5);
    const zoomed = computeZoomedFoliaCamera(
      cachedLayout,
      camX,
      camY,
      camZoom,
      nextZoom,
      mid.x,
      mid.y,
      viewportW,
      viewportH,
      16,
    );
    camX = zoomed.camX;
    camY = zoomed.camY;
    camZoom = zoomed.zoom;
    zoomBadgeText.value = `${camZoom.toFixed(2)}×`;
    hoveredTileMeta.value = null;
    updatePannedState();
    markDirty();
    return;
  }

  if (!isDragging || e.pointerId !== activePointerId || !cachedLayout) {
    if (props.active && cachedLayout && !isDragging) {
      const pt = getLocalPoint(e.clientX, e.clientY);
      const hit = hitTestFoliaCanvasPoint(cachedLayout, camX, camY, pt.x, pt.y, camZoom);
      if (hit?.kind === 'tile') {
        if (hoveredKey !== hit.cell.key) {
          hoveredKey = hit.cell.key;
          dirty = true;
          ensureRaf();
        }
        hoveredTileMeta.value = {
          key: hit.cell.key,
          song: hit.cell.song,
          screenX: Math.min(Math.max(120, pt.x), Math.max(120, viewportW - 120)),
          screenY: Math.max(54, hit.cell.y * camZoom + camY - 10),
        };
      } else if (hoveredKey) {
        hoveredKey = '';
        hoveredTileMeta.value = null;
        dirty = true;
        ensureRaf();
      }
    }
    return;
  }
  const dx = e.clientX - dragStartX;
  const dy = e.clientY - dragStartY;
  if (!didDragMove && (Math.abs(dx) > 5 || Math.abs(dy) > 5)) {
    didDragMove = true;
    hoveredKey = '';
    hoveredTileMeta.value = null;
  }
  if (!didDragMove) return;

  const next = clampFoliaCamera(
    cachedLayout,
    dragOriginCamX + dx,
    dragOriginCamY + dy,
    viewportW,
    viewportH,
    16,
    camZoom,
  );
  camX = next.camX;
  camY = next.camY;
  const now = performance.now();
  const dt = Math.max(4, now - lastMoveTs);
  velX = ((e.clientX - lastMoveX) / dt) * 1000;
  velY = ((e.clientY - lastMoveY) / dt) * 1000;
  lastMoveX = e.clientX;
  lastMoveY = e.clientY;
  lastMoveTs = now;
  updatePannedState();
  markDirty();
}

function handlePointerLeave() {
  if (hoveredKey || hoveredTileMeta.value) {
    hoveredKey = '';
    hoveredTileMeta.value = null;
    markDirty();
  }
}

function handlePointerUp(e: PointerEvent) {
  activePointers.delete(e.pointerId);
  try {
    canvasRef.value?.releasePointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  if (isPinching) {
    if (activePointers.size < 2) {
      isPinching = false;
      activePointerId = -1;
      isDragging = false;
    }
    return;
  }
  if (e.pointerId !== activePointerId) return;
  isDragging = false;
  activePointerId = -1;

  if (didDragMove) {
    ensureRaf();
    return;
  }

  // Handle tap inside canvas
  const pt = getLocalPoint(e.clientX, e.clientY);
  for (const ctrl of hitControls) {
    if (pt.x >= ctrl.x && pt.x <= ctrl.x + ctrl.w && pt.y >= ctrl.y && pt.y <= ctrl.y + ctrl.h) {
      echoSystem.haptic('light');
      if (ctrl.id === 'play') void player.togglePlay();
      else if (ctrl.id === 'prev') void player.previous();
      else if (ctrl.id === 'next') void player.next();
      else if (ctrl.id === 'mode') player.cyclePlayMode();
      else if (ctrl.id === 'scrub' && player.durationMs > 0) {
        const ratio = Math.max(0, Math.min(1, (pt.x - ctrl.x) / Math.max(1, ctrl.w)));
        void player.seek(Math.round(ratio * player.durationMs));
      }
      markDirty();
      return;
    }
  }

  const hit = hitTestFoliaCanvasPoint(cachedLayout, camX, camY, pt.x, pt.y, camZoom);
  if (hit?.kind === 'tile') {
    echoSystem.haptic('medium');
    if (hit.cell.queueIndex === player.currentIndex) {
      void player.togglePlay();
    } else {
      void player.playQueue(player.queue, hit.cell.queueIndex);
    }
  } else {
    // Tapping the hero or empty backdrop smoothly toggles floating dock visibility for pure wallpaper view
    hudHidden.value = !hudHidden.value;
  }
}

function handleWheel(e: WheelEvent) {
  if (!props.active || !cachedLayout) return;
  targetCamX = null;
  targetCamY = null;
  targetZoom = null;

  // Desktop vertical wheel zooms camera cleanly around cursor; Shift+wheel or horizontal wheel pans
  if (!e.shiftKey && Math.abs(e.deltaY) > Math.abs(e.deltaX)) {
    const pt = getLocalPoint(e.clientX, e.clientY);
    const factor = e.deltaY < 0 ? 1.11 : 0.90;
    const zoomed = computeZoomedFoliaCamera(
      cachedLayout,
      camX,
      camY,
      camZoom,
      camZoom * factor,
      pt.x,
      pt.y,
      viewportW,
      viewportH,
      16,
    );
    camX = zoomed.camX;
    camY = zoomed.camY;
    camZoom = zoomed.zoom;
    zoomBadgeText.value = `${camZoom.toFixed(2)}×`;
    hoveredTileMeta.value = null;
    updatePannedState();
    markDirty();
    return;
  }

  const clamped = clampFoliaCamera(
    cachedLayout,
    camX - e.deltaX,
    camY - e.deltaY,
    viewportW,
    viewportH,
    16,
    camZoom,
  );
  camX = clamped.camX;
  camY = clamped.camY;
  updatePannedState();
  markDirty();
}

function syncViewportSize() {
  const el = stageRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  if (rect.width > 0 && rect.height > 0) {
    viewportW = Math.round(rect.width);
    viewportH = Math.round(rect.height);
    rebuildLayout(!pannedAway.value);
  }
}

watch(
  () => [props.active, player.queue.length, player.currentIndex, props.stageOptions?.gap, props.stageOptions?.mosaicDensity],
  ([act], prev) => {
    const prevIdx = Array.isArray(prev) ? prev[2] : -1;
    const trackChanged = player.currentIndex !== prevIdx;
    rebuildLayout(!pannedAway.value || (trackChanged && props.stageOptions?.autoRecenter !== false));
    if (act) {
      pumpCoverQueue();
      ensureRaf();
    } else {
      stopRaf();
      clearMosaicSpritePool();
    }
  },
);

watch(
  () => props.stageOptions?.showVinyl,
  (val) => {
    if (typeof val === 'boolean') {
      showVinylSleeve.value = val;
      if (!pannedAway.value) recenterCamera(true);
      markDirty();
    }
  },
);

watch(
  () => [
    player.isPlaying,
    player.lyrics.lines.length,
    props.displayedCoverUrl,
    settings.showTranslation,
    props.stageOptions?.showTileCaptions,
    props.stageOptions?.rimGlow,
    props.stageOptions?.contrast,
    props.stageOptions?.highlightGlow,
    props.stageOptions?.autoRecenter,
  ],
  () => {
    markDirty();
  },
);

const canShowRecenter = computed(() => pannedAway.value);

let resizeObs: ResizeObserver | null = null;
onMounted(() => {
  syncViewportSize();
  recenterCamera(false);
  if (typeof ResizeObserver !== 'undefined' && stageRef.value) {
    resizeObs = new ResizeObserver(() => {
      syncViewportSize();
    });
    resizeObs.observe(stageRef.value);
  }
  if (props.active) ensureRaf();
});

onUnmounted(() => {
  stopRaf();
  clearMosaicSpritePool();
  resizeObs?.disconnect();
  resizeObs = null;
});
</script>

<template>
  <div
    ref="stageRef"
    class="fc-root"
    data-folia-mosaic-stage
    @wheel.prevent="handleWheel"
  >
    <canvas
      ref="canvasRef"
      class="fc-canvas"
      :style="mosaicCanvasParallaxStyle"
      data-folia-canvas
      @pointerdown="handlePointerDown"
      @pointermove="handlePointerMove"
      @pointerup="handlePointerUp"
      @pointercancel="handlePointerUp"
      @pointerleave="handlePointerLeave"
      @dblclick="recenterCamera(true)"
    />

    <!-- Floating Folia Hover Spotlight Pill -->
    <div
      v-if="hoveredTileMeta && !cleanHeroMode"
      class="fc-hover-pill pointer-events-none"
      :style="{
        left: `${hoveredTileMeta.screenX}px`,
        top: `${hoveredTileMeta.screenY}px`,
      }"
    >
      <span class="font-semibold truncate max-w-[180px]">{{ hoveredTileMeta.song.title }}</span>
      <span class="opacity-65 truncate max-w-[120px]">{{ hoveredTileMeta.song.artist }}</span>
    </div>
    <div
      v-else-if="hoveredTileMeta && cleanHeroMode"
      class="fc-hover-pill pointer-events-none"
      :style="{
        left: `${hoveredTileMeta.screenX}px`,
        top: `${hoveredTileMeta.screenY}px`,
      }"
    >
      <span class="font-semibold truncate max-w-[180px]">{{ hoveredTileMeta.song.title }}</span>
      <span class="opacity-65 truncate max-w-[120px]">{{ hoveredTileMeta.song.artist }}</span>
    </div>

    <!-- Native Liquid Glass Floating Now-Playing & Lyrics Dock (Replaces crude Canvas buttons!) -->
    <div
      v-if="!cleanHeroMode && player.currentSong"
      class="fc-vinyl-dock"
      :class="{ 'is-hidden': hudHidden }"
      data-folia-vinyl-dock
      @pointerdown.stop
    >
      <div class="fc-vinyl-dock-meta">
        <div class="fc-vinyl-dock-title truncate">{{ player.currentSong.title }}</div>
        <div class="fc-vinyl-dock-sub truncate">
          {{ floatingLyricText || player.currentSong.artist }}
        </div>
      </div>

      <div class="fc-vinyl-dock-actions">
        <button
          type="button"
          class="fc-dock-icon am-tap"
          aria-label="上一首"
          @click="echoSystem.haptic('light'); player.previous(true)"
        >
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-4 h-4" />
        </button>
        <button
          type="button"
          class="fc-dock-play am-tap"
          aria-label="播放暂停"
          @click="echoSystem.haptic('light'); player.togglePlay()"
        >
          <Icon :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-4.5 h-4.5" />
        </button>
        <button
          type="button"
          class="fc-dock-icon am-tap"
          aria-label="下一首"
          @click="echoSystem.haptic('light'); player.next()"
        >
          <Icon :icon="iconPlayerTrackNextFilled" class="w-4 h-4" />
        </button>
        <button
          type="button"
          class="fc-dock-icon am-tap"
          :class="{ 'is-active': showVinylSleeve }"
          title="切换黑胶唱片视觉"
          @click="echoSystem.haptic('selection'); showVinylSleeve = !showVinylSleeve; if (!pannedAway) recenterCamera(true); markDirty()"
        >
          <Icon :icon="iconDisc" class="w-4 h-4" />
        </button>
      </div>

      <div class="fc-vinyl-dock-progress">
        <div class="fc-vinyl-dock-fill" :style="{ width: `${floatingProgressPct}%` }" />
      </div>
    </div>

    <div class="fc-bottom-pills">
      <button
        v-if="canShowRecenter"
        type="button"
        class="fc-recenter-btn am-tap"
        data-folia-recenter-btn
        @click.stop="recenterCamera(true); echoSystem.haptic('light')"
      >
        <Icon :icon="iconFocus2" class="w-3.5 h-3.5" />
        <span>{{ t('np.mosaicRecenter') }}</span>
      </button>
      <span
        v-if="zoomBadgeText !== '1.00×'"
        class="fc-zoom-pill tabular-nums"
      >
        {{ zoomBadgeText }}
      </span>
    </div>
  </div>
</template>

<style scoped>
.fc-root {
  position: relative;
  width: 100%;
  height: 100%;
  overflow: hidden;
  background: #08090f;
  user-select: none;
}

.fc-canvas {
  display: block;
  width: 100%;
  height: 100%;
  touch-action: none;
  cursor: grab;
}

.fc-bottom-pills {
  position: absolute;
  left: max(var(--safe-left), 16px);
  bottom: max(var(--safe-bottom), 14px);
  z-index: 20;
  display: inline-flex;
  align-items: center;
  gap: 8px;
}

.fc-recenter-btn {
  height: 30px;
  padding: 0 11px;
  border-radius: 999px;
  border: 0.5px solid rgba(255, 255, 255, 0.24);
  background: rgba(10, 12, 20, 0.72);
  backdrop-filter: blur(14px);
  color: rgba(255, 255, 255, 0.94);
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  font-weight: 600;
  cursor: pointer;
}

.fc-zoom-pill {
  height: 28px;
  padding: 0 10px;
  border-radius: 999px;
  border: 0.5px solid rgba(255, 255, 255, 0.18);
  background: rgba(10, 12, 20, 0.58);
  backdrop-filter: blur(14px);
  color: rgba(255, 255, 255, 0.86);
  display: inline-flex;
  align-items: center;
  font-size: 11px;
  font-weight: 600;
}

.fc-hover-pill {
  position: absolute;
  transform: translate3d(-50%, -100%, 0);
  z-index: 22;
  padding: 5px 11px;
  border-radius: 999px;
  border: 0.5px solid rgba(255, 255, 255, 0.26);
  background: rgba(10, 12, 22, 0.78);
  -webkit-backdrop-filter: blur(16px);
  backdrop-filter: blur(16px);
  color: #ffffff;
  font-size: 11.5px;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.42);
}

.fc-vinyl-dock {
  position: absolute;
  left: 50%;
  bottom: max(var(--safe-bottom), 14px);
  transform: translate3d(-50%, 0, 0);
  z-index: 21;
  width: min(460px, calc(100vw - 24px));
  padding: 9px 14px 11px;
  border-radius: 22px;
  border: 0.5px solid rgba(255, 255, 255, 0.22);
  background: linear-gradient(180deg, rgba(22, 26, 40, 0.72) 0%, rgba(11, 13, 22, 0.84) 100%);
  -webkit-backdrop-filter: blur(26px) saturate(1.65);
  backdrop-filter: blur(26px) saturate(1.65);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.24), 0 16px 38px rgba(0, 0, 0, 0.48);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  overflow: hidden;
  transition: opacity 240ms ease, transform 280ms var(--spring-ease);
}

.fc-vinyl-dock.is-hidden {
  opacity: 0;
  transform: translate3d(-50%, 16px, 0);
  pointer-events: none;
}

@media (max-width: 760px), (max-height: 480px) {
  .fc-bottom-pills {
    top: max(var(--safe-top), 14px);
    bottom: auto;
    left: max(var(--safe-left), 14px);
  }

  .fc-vinyl-dock {
    width: min(420px, calc(100vw - 24px));
    padding: 7px 12px 9px;
    border-radius: 18px;
    bottom: max(var(--safe-bottom), 10px);
    gap: 8px;
  }
}

.fc-vinyl-dock-meta {
  min-width: 0;
  flex: 1;
}

.fc-vinyl-dock-title {
  font-size: 13px;
  font-weight: 700;
  color: #ffffff;
  line-height: 1.25;
}

.fc-vinyl-dock-sub {
  margin-top: 2px;
  font-size: 11.5px;
  font-weight: 500;
  color: rgba(255, 255, 255, 0.72);
  line-height: 1.3;
}

.fc-vinyl-dock-actions {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex-shrink: 0;
}

.fc-dock-icon {
  width: 30px;
  height: 30px;
  border-radius: 999px;
  border: 0;
  background: transparent;
  color: rgba(255, 255, 255, 0.86);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}

.fc-dock-icon.is-active {
  background: rgba(255, 255, 255, 0.16);
  color: #ffffff;
}

.fc-dock-play {
  width: 34px;
  height: 34px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.94);
  color: #10121a;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.3);
}

.fc-vinyl-dock-progress {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 2.5px;
  background: rgba(255, 255, 255, 0.14);
}

.fc-vinyl-dock-fill {
  height: 100%;
  background: var(--accent, #fa2d48);
  transition: width 180ms linear;
}
</style>
