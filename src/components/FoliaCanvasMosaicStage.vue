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
let hudAutoHideTimer: ReturnType<typeof setTimeout> | null = null;
const HUD_AUTO_HIDE_MS = 3000;
const hoveredTileMeta = ref<{
  key: string;
  song: Song;
  screenX: number;
  screenY: number;
} | null>(null);

function clearHudHideTimer() {
  if (hudAutoHideTimer) {
    clearTimeout(hudAutoHideTimer);
    hudAutoHideTimer = null;
  }
}

function scheduleHudAutoHide() {
  clearHudHideTimer();
  if (!props.active || !player.isPlaying || isDragging || isPinching || props.cleanHeroMode) return;
  hudAutoHideTimer = setTimeout(() => {
    if (props.active && player.isPlaying && !isDragging && !isPinching) {
      hudHidden.value = true;
    }
  }, HUD_AUTO_HIDE_MS);
}

function wakeHud(autoHide = true) {
  if (hudHidden.value) {
    hudHidden.value = false;
  }
  if (autoHide) scheduleHudAutoHide();
  else clearHudHideTimer();
}

defineExpose({
  hudHidden,
  wakeHud,
});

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

interface MosaicArtworkIdentity {
  coverKey: string;
  albumKey: string;
  idKey: string;
}

interface MosaicArtworkCandidate extends MosaicArtworkIdentity {
  song: Song;
  queueIndex: number;
}

const GENERIC_ALBUM_NAMES = new Set(['', '未知专辑', 'unknown', 'unknown album', 'single', '单曲']);

function normalizeMosaicCoverKey(url: string | undefined): string {
  const clean = String(url || '').trim();
  if (!clean) return '';
  return clean.replace(/^http:\/\//i, 'https://');
}

function normalizeMosaicAlbumKey(song: Song): string {
  const alb = String(song.album || '').trim().toLowerCase();
  if (GENERIC_ALBUM_NAMES.has(alb)) return '';
  const artist = String(song.artist || '').trim().toLowerCase();
  return `${alb}::${artist}`;
}

function makeArtworkIdentity(song: Song, overrideCoverUrl?: string): MosaicArtworkIdentity {
  return {
    coverKey: normalizeMosaicCoverKey(overrideCoverUrl || song.coverUrl),
    albumKey: normalizeMosaicAlbumKey(song),
    idKey: String(song.id || song.hash || song.title || '').trim().toLowerCase(),
  };
}

function sharesMosaicArtwork(a: MosaicArtworkIdentity, b: MosaicArtworkIdentity): boolean {
  if (a.coverKey && b.coverKey && a.coverKey === b.coverKey) return true;
  if (a.albumKey && b.albumKey && a.albumKey === b.albumKey) return true;
  if (!a.coverKey && !b.coverKey && a.idKey && b.idKey && a.idKey === b.idKey) return true;
  return false;
}

function coordMixHash(col: number, row: number, idx: number): number {
  return (((col + 1) * 73856093) ^ ((row + 1) * 19349663) ^ ((idx + 1) * 83492791)) >>> 0;
}

function buildUniqueMosaicArtworkPool(
  queue: readonly Song[],
  safeCur: number,
  heroIdentity: MosaicArtworkIdentity,
): MosaicArtworkCandidate[] {
  const pool: MosaicArtworkCandidate[] = [];
  const seenCovers = new Set<string>();
  const seenAlbums = new Set<string>();
  const seenIds = new Set<string>();

  const tryAdd = (song: Song | null | undefined, queueIndex: number, requireCover: boolean) => {
    if (!song) return;
    const identity = makeArtworkIdentity(song);
    if (requireCover && !identity.coverKey) return;
    if (sharesMosaicArtwork(identity, heroIdentity)) return;
    if (identity.coverKey && seenCovers.has(identity.coverKey)) return;
    if (identity.albumKey && seenAlbums.has(identity.albumKey)) return;
    if (!identity.coverKey && !identity.albumKey && identity.idKey && seenIds.has(identity.idKey)) return;

    if (identity.coverKey) seenCovers.add(identity.coverKey);
    if (identity.albumKey) seenAlbums.add(identity.albumKey);
    if (identity.idKey) seenIds.add(identity.idKey);
    pool.push({
      song,
      queueIndex,
      ...identity,
    });
  };

  // Pass 1: Deduplicated unique artwork from active queue (prioritizing tracks with real cover URLs)
  for (let i = 0; i < queue.length; i += 1) {
    if (i === safeCur) continue;
    tryAdd(queue[i], i, true);
  }

  // Pass 2: Enrich sparse/single-album queues with distinct covers from recent plays & local favorites
  for (const s of player.recentPlays) {
    tryAdd(s, -1, true);
  }
  for (const s of player.localFavorites) {
    tryAdd(s, -1, true);
  }

  // Pass 3: Include coverless distinct queue tracks if unique artwork pool is still tiny
  if (pool.length < 6) {
    for (let i = 0; i < queue.length; i += 1) {
      if (i === safeCur) continue;
      tryAdd(queue[i], i, false);
    }
  }

  // Ultimate fallback for single-track queue with empty history
  if (pool.length === 0 && queue[safeCur]) {
    pool.push({
      song: queue[safeCur],
      queueIndex: safeCur,
      ...heroIdentity,
    });
  }

  return pool;
}

function deduplicateMosaicGridLayout(layout: Folia2DLayout, queue: readonly Song[], safeCur: number): void {
  const heroIdentity = makeArtworkIdentity(layout.hero.song, props.displayedCoverUrl || layout.hero.song.coverUrl);
  const pool = buildUniqueMosaicArtworkPool(queue, safeCur, heroIdentity);
  if (pool.length === 0) return;

  const grid: Array<Array<MosaicArtworkIdentity | null>> = Array.from({ length: layout.rows }, () =>
    Array<MosaicArtworkIdentity | null>(layout.cols).fill(null),
  );

  // Reserve the 2x2 hero cells in the adjacency grid so no adjacent 1x1 tile duplicates the active hero artwork
  for (let hr = layout.hero.row; hr <= layout.hero.row + 1; hr += 1) {
    for (let hc = layout.hero.col; hc <= layout.hero.col + 1; hc += 1) {
      if (hr >= 0 && hr < layout.rows && hc >= 0 && hc < layout.cols) {
        grid[hr][hc] = heroIdentity;
      }
    }
  }

  const usageCounts = new Int32Array(pool.length);

  for (let idx = 0; idx < layout.cells.length; idx += 1) {
    const cell = layout.cells[idx];
    const c = cell.col;
    const r = cell.row;

    const orthoNeighbors: MosaicArtworkIdentity[] = [];
    const diagNeighbors: MosaicArtworkIdentity[] = [];
    const radius2Neighbors: MosaicArtworkIdentity[] = [];

    for (let dr = -2; dr <= 2; dr += 1) {
      const nr = r + dr;
      if (nr < 0 || nr >= layout.rows) continue;
      for (let dc = -2; dc <= 2; dc += 1) {
        if (dc === 0 && dr === 0) continue;
        const nc = c + dc;
        if (nc < 0 || nc >= layout.cols) continue;
        const neighbor = grid[nr][nc];
        if (!neighbor) continue;
        const dist = Math.max(Math.abs(dc), Math.abs(dr));
        if (dist === 1) {
          if (dc === 0 || dr === 0) orthoNeighbors.push(neighbor);
          else diagNeighbors.push(neighbor);
        } else {
          radius2Neighbors.push(neighbor);
        }
      }
    }

    let bestIdx = 0;
    let bestScore = Number.POSITIVE_INFINITY;

    for (let p = 0; p < pool.length; p += 1) {
      const cand = pool[p];
      let orthoConflict = 0;
      for (let k = 0; k < orthoNeighbors.length; k += 1) {
        if (sharesMosaicArtwork(cand, orthoNeighbors[k])) orthoConflict += 1;
      }
      let diagConflict = 0;
      for (let k = 0; k < diagNeighbors.length; k += 1) {
        if (sharesMosaicArtwork(cand, diagNeighbors[k])) diagConflict += 1;
      }
      let r2Conflict = 0;
      for (let k = 0; k < radius2Neighbors.length; k += 1) {
        if (sharesMosaicArtwork(cand, radius2Neighbors[k])) r2Conflict += 1;
      }

      const score =
        orthoConflict * 1_000_000 +
        diagConflict * 100_000 +
        usageCounts[p] * 120 +
        r2Conflict * 35 +
        (coordMixHash(c, r, p) % 23) * 0.05;

      if (score < bestScore) {
        bestScore = score;
        bestIdx = p;
      }
    }

    const picked = pool[bestIdx];
    usageCounts[bestIdx] += 1;
    grid[r][c] = picked;
    cell.song = picked.song;
    cell.queueIndex = picked.queueIndex;
    cell.isCurrent = picked.queueIndex === safeCur;
    cell.key = `f2d-${c}-${r}-${picked.song.id}`;
  }
}

function parseColorHexToRgb(input: string | undefined, fallback: [number, number, number]): [number, number, number] {
  const raw = String(input || '').trim();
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
      return [
        parseInt(full.slice(0, 2), 16),
        parseInt(full.slice(2, 4), 16),
        parseInt(full.slice(4, 6), 16),
      ];
    }
  }
  const m = raw.match(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i);
  if (m) {
    return [
      Math.max(0, Math.min(255, Number(m[1]) || 0)),
      Math.max(0, Math.min(255, Number(m[2]) || 0)),
      Math.max(0, Math.min(255, Number(m[3]) || 0)),
    ];
  }
  return fallback;
}

function rgbaFromColor(input: string | undefined, alpha: number, fallback: [number, number, number] = [107, 150, 255]): string {
  const [r, g, b] = parseColorHexToRgb(input, fallback);
  const a = Math.max(0, Math.min(1, alpha));
  return `rgba(${r}, ${g}, ${b}, ${a.toFixed(3)})`;
}

function rebuildLayout(centerHero: boolean) {
  const density = props.stageOptions?.mosaicDensity || 'auto';
  const tileSize = resolveFoliaTileSize(viewportW, viewportH, density);
  const gap = props.stageOptions?.gap ?? 2;
  const next = computeFolia2DLayout(player.queue, player.currentIndex, tileSize, gap);
  if (next) {
    const safeCur = player.currentIndex >= 0 && player.currentIndex < player.queue.length ? player.currentIndex : 0;
    deduplicateMosaicGridLayout(next, player.queue, safeCur);
  }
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
  const cx = hx + hw * 0.90;
  const cy = hy + hh * 0.5;
  const labelR = radius * 0.34;

  // Soft GPU-fast ambient drop shadow under the emerging audiophile LP
  const vShadowGrad = ctx.createRadialGradient(
    cx + 6,
    cy + 9,
    radius * 0.68,
    cx + 6,
    cy + 9,
    radius * 1.24,
  );
  vShadowGrad.addColorStop(0, 'rgba(0, 0, 0, 0.64)');
  vShadowGrad.addColorStop(0.58, 'rgba(0, 0, 0, 0.28)');
  vShadowGrad.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = vShadowGrad;
  ctx.beginPath();
  ctx.arc(cx + 6, cy + 9, radius * 1.24, 0, Math.PI * 2);
  ctx.fill();

  // 1. Rotating vinyl record body, micro-grooves & pressed album-art center label
  ctx.save();
  ctx.translate(cx, cy);
  ctx.rotate(angleRad);

  // Virgin black LP radial base with glossy dead-wax & outer lead-in bevel
  const discGrad = ctx.createRadialGradient(0, 0, labelR * 0.85, 0, 0, radius);
  discGrad.addColorStop(0, '#1c1f2b');
  discGrad.addColorStop(0.36, '#151823');
  discGrad.addColorStop(0.42, '#0a0b10');
  discGrad.addColorStop(0.68, '#131621');
  discGrad.addColorStop(0.92, '#090a0f');
  discGrad.addColorStop(0.975, '#1e2230');
  discGrad.addColorStop(1, '#2f3447');
  ctx.beginPath();
  ctx.arc(0, 0, radius, 0, Math.PI * 2);
  ctx.fillStyle = discGrad;
  ctx.fill();

  // Multi-ring authentic micro-grooves across playing surface (alternating highlight/shadow pitch)
  const grooveSteps = 20;
  for (let g = 0; g < grooveSteps; g += 1) {
    const frac = 0.41 + (g / (grooveSteps - 1)) * 0.53;
    const gr = radius * frac;
    const isTrackDivider = g === 6 || g === 13;
    ctx.beginPath();
    ctx.arc(0, 0, gr, 0, Math.PI * 2);
    ctx.strokeStyle = isTrackDivider
      ? 'rgba(0, 0, 0, 0.52)'
      : g % 2 === 0
        ? 'rgba(255, 255, 255, 0.062)'
        : 'rgba(255, 255, 255, 0.028)';
    ctx.lineWidth = isTrackDivider ? 1.35 : 0.7;
    ctx.stroke();
  }

  // Glossy inner lead-out dead-wax ring
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.09)';
  ctx.lineWidth = 0.8;
  ctx.beginPath();
  ctx.arc(0, 0, radius * 0.375, 0, Math.PI * 2);
  ctx.stroke();

  // Center circular album-art vinyl label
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
  // Subtle matte paper label shading
  const paperVignette = ctx.createRadialGradient(0, 0, labelR * 0.35, 0, 0, labelR);
  paperVignette.addColorStop(0, 'rgba(255, 255, 255, 0.04)');
  paperVignette.addColorStop(1, 'rgba(0, 0, 0, 0.24)');
  ctx.fillStyle = paperVignette;
  ctx.fillRect(-labelR, -labelR, labelR * 2, labelR * 2);
  ctx.restore();

  // Label perimeter + authentic 12" pressing indentation ring
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.26)';
  ctx.lineWidth = 1.05;
  ctx.beginPath();
  ctx.arc(0, 0, labelR, 0, Math.PI * 2);
  ctx.stroke();

  ctx.strokeStyle = 'rgba(0, 0, 0, 0.28)';
  ctx.lineWidth = 0.85;
  ctx.beginPath();
  ctx.arc(0, 0, labelR * 0.72, 0, Math.PI * 2);
  ctx.stroke();

  // Metallic spindle collar + crisp center spindle hole
  const holeR = Math.max(3.6, radius * 0.068);
  ctx.fillStyle = '#07080d';
  ctx.beginPath();
  ctx.arc(0, 0, holeR, 0, Math.PI * 2);
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.46)';
  ctx.lineWidth = 1.1;
  ctx.stroke();
  ctx.restore();

  // 2. Fixed studio-space diagonal specular light reflection across the spinning vinyl grooves
  ctx.save();
  ctx.translate(cx, cy);
  ctx.beginPath();
  ctx.arc(0, 0, radius * 0.99, 0, Math.PI * 2);
  ctx.arc(0, 0, labelR + 0.5, 0, Math.PI * 2, true);
  ctx.clip('evenodd');

  for (const baseAng of [-Math.PI * 0.24, Math.PI * 0.76]) {
    // Broad soft atmospheric satin sheen cone
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.arc(0, 0, radius, baseAng - 0.42, baseAng + 0.42);
    ctx.closePath();
    const softCone = ctx.createRadialGradient(0, 0, labelR, 0, 0, radius);
    softCone.addColorStop(0, 'rgba(255, 255, 255, 0.02)');
    softCone.addColorStop(0.5, rgbaFromColor(accentHex, 0.14));
    softCone.addColorStop(0.75, 'rgba(255, 255, 255, 0.11)');
    softCone.addColorStop(1, 'rgba(255, 255, 255, 0.02)');
    ctx.fillStyle = softCone;
    ctx.fill();

    // Crisp core specular ribbon catching overhead studio light
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.arc(0, 0, radius, baseAng - 0.14, baseAng + 0.14);
    ctx.closePath();
    const brightCore = ctx.createRadialGradient(0, 0, labelR * 1.1, 0, 0, radius * 0.98);
    brightCore.addColorStop(0, 'rgba(255, 255, 255, 0)');
    brightCore.addColorStop(0.42, 'rgba(255, 255, 255, 0.22)');
    brightCore.addColorStop(0.78, 'rgba(255, 255, 255, 0.14)');
    brightCore.addColorStop(1, 'rgba(255, 255, 255, 0.03)');
    ctx.fillStyle = brightCore;
    ctx.fill();
  }
  ctx.restore();

  // 3. Crisp outer bevel rim + subtle sleeve edge occlusion shadow
  ctx.save();
  ctx.translate(cx, cy);
  const rimGrad = ctx.createLinearGradient(-radius, -radius, radius, radius);
  rimGrad.addColorStop(0, 'rgba(255, 255, 255, 0.30)');
  rimGrad.addColorStop(0.45, 'rgba(255, 255, 255, 0.12)');
  rimGrad.addColorStop(1, 'rgba(255, 255, 255, 0.22)');
  ctx.strokeStyle = rimGrad;
  ctx.lineWidth = 1.15;
  ctx.beginPath();
  ctx.arc(0, 0, radius - 0.5, 0, Math.PI * 2);
  ctx.stroke();
  ctx.restore();

  // Sleeve cast shadow hugging right edge of the album jacket so vinyl tucks realistically behind it
  ctx.save();
  ctx.beginPath();
  ctx.arc(cx, cy, radius, 0, Math.PI * 2);
  ctx.clip();
  const sleeveShadowW = Math.max(10, radius * 0.26);
  const sleeveGrad = ctx.createLinearGradient(hx + hw - 2, cy, hx + hw + sleeveShadowW, cy);
  sleeveGrad.addColorStop(0, 'rgba(0, 0, 0, 0.62)');
  sleeveGrad.addColorStop(0.55, 'rgba(0, 0, 0, 0.22)');
  sleeveGrad.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = sleeveGrad;
  ctx.fillRect(hx + hw - 2, cy - radius, sleeveShadowW + 4, radius * 2);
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
  const nextWallKey = `${Math.round(camX * dpr)}|${Math.round(camY * dpr)}|${zoomQ}|${pixelW}x${pixelH}|${layout.cols}x${layout.rows}:${layout.cellSize}:${layout.gap}|${showCaptions ? 1 : 0}|${fluidColors[0] || ''}|${fluidColors[1] || ''}|${wallBitmapRevision}`;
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
  vignette.addColorStop(0, highContrast ? 'rgba(6, 8, 16, 0.10)' : 'rgba(6, 8, 16, 0.05)');
  vignette.addColorStop(0.68, highContrast ? 'rgba(6, 8, 16, 0.46)' : 'rgba(6, 8, 16, 0.34)');
  vignette.addColorStop(1, highContrast ? 'rgba(4, 5, 10, 0.78)' : 'rgba(4, 5, 10, 0.66)');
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
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.68)';
      ctx.lineWidth = 1.6;
      traceRoundedRect(ctx, hsx + 1, hsy + 1, hsize - 2, hsize - 2, tileRadius * z);
      ctx.stroke();
      ctx.restore();
    }
  }

  // 2. Render center 2x2 Now-Playing Hero Card (elevated ambient halo + hairline glass rim)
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

    // Elevated soft ambient halo tinted by active artwork palette (replaces flat thick border!)
    if (!lowGpu && highlightGlow) {
      const haloExpand = (18 + energy * 24) * z;
      const haloCx = hx + hw * (showVinylSleeve.value ? 0.60 : 0.5);
      const haloCy = hy + hh * 0.5;
      const haloR = hw * 0.88 + haloExpand;
      const haloGrad = ctx.createRadialGradient(
        haloCx,
        haloCy,
        hw * 0.24,
        haloCx,
        haloCy,
        haloR,
      );
      haloGrad.addColorStop(0, rgbaFromColor(haloColor, 0.34 + energy * 0.18));
      haloGrad.addColorStop(0.52, rgbaFromColor(haloColor, 0.14 + energy * 0.08));
      haloGrad.addColorStop(1, 'rgba(0, 0, 0, 0)');
      ctx.fillStyle = haloGrad;
      ctx.fillRect(haloCx - haloR, haloCy - haloR, haloR * 2, haloR * 2);

      // Soft feathered backlit perimeter cushion behind the album sleeve
      for (let gLayer = 2; gLayer >= 0; gLayer -= 1) {
        const pad = (gLayer + 1) * 4.5 * z;
        const alpha = (gLayer === 0 ? 0.16 : gLayer === 1 ? 0.09 : 0.04) + energy * 0.04;
        ctx.fillStyle = rgbaFromColor(haloColor, alpha);
        traceRoundedRect(
          ctx,
          hx - pad,
          hy - pad,
          hw + pad * 2,
          hh + pad * 2,
          heroRadius + pad * 0.6,
        );
        ctx.fill();
      }
    }

    // Half-exposed rotating Vinyl Record emerging cleanly from behind the right edge of the 2x2 album jacket
    if (showVinylSleeve.value && hw >= 110) {
      drawVinylDiscHalfExposed(ctx, hx, hy, hw, hh, vinylAngleRad, heroImg, haloColor);
    }

    // Layered GPU-fast soft drop shadow under album sleeve (zero canvas blur overhead)
    for (let layer = 2; layer >= 0; layer -= 1) {
      const spread = (layer + 1) * 5.5 * z;
      const offsetY = (layer + 1) * 4.5 * z;
      ctx.fillStyle = layer === 0 ? 'rgba(0, 0, 0, 0.40)' : layer === 1 ? 'rgba(0, 0, 0, 0.22)' : 'rgba(0, 0, 0, 0.10)';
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

    // Crisp unobstructed high-resolution album cover art
    ctx.fillStyle = '#121521';
    ctx.fillRect(hx, hy, hw, hh);
    if (heroImg) {
      drawCoverBitmap(ctx, heroImg, hx, hy, hw, hh);
    }

    // Subtle Apple Studio diagonal specular glass sheen across upper-left corner
    const acrylicSheen = ctx.createLinearGradient(hx, hy, hx + hw * 0.72, hy + hh * 0.62);
    acrylicSheen.addColorStop(0, 'rgba(255, 255, 255, 0.18)');
    acrylicSheen.addColorStop(0.28, 'rgba(255, 255, 255, 0.045)');
    acrylicSheen.addColorStop(0.62, 'rgba(255, 255, 255, 0)');
    ctx.fillStyle = acrylicSheen;
    ctx.fillRect(hx, hy, hw, hh);

    // Clicking anywhere on the crisp album sleeve toggles Play/Pause cleanly
    hitControls.push({ id: 'play', x: hx, y: hy, w: hw, h: hh });

    ctx.restore();

    // Crisp hairline glass rim (replaces thick flat beige/colored border!)
    ctx.save();
    if (rimGlow) {
      ctx.strokeStyle = rgbaFromColor(haloColor, 0.18 + energy * 0.10);
      ctx.lineWidth = Math.max(1.2, 1.5 * z);
      traceRoundedRect(ctx, hx - 0.5, hy - 0.5, hw + 1, hh + 1, heroRadius + 0.5);
      ctx.stroke();
    }
    const glassRim = ctx.createLinearGradient(hx, hy, hx + hw, hy + hh);
    glassRim.addColorStop(0, 'rgba(255, 255, 255, 0.36)');
    glassRim.addColorStop(0.5, 'rgba(255, 255, 255, 0.28)');
    glassRim.addColorStop(1, 'rgba(255, 255, 255, 0.14)');
    ctx.strokeStyle = glassRim;
    ctx.lineWidth = Math.max(1, 1.1 * z);
    traceRoundedRect(ctx, hx + 0.55, hy + 0.55, hw - 1.1, hh - 1.1, Math.max(2, heroRadius - 0.5));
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

let lastPointerWakeTs = 0;

function handlePointerDown(e: PointerEvent) {
  if (!props.active || (e.button !== 0 && e.pointerType === 'mouse')) return;
  wakeHud(false);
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
  if (props.active) {
    const now = performance.now();
    if (hudHidden.value || now - lastPointerWakeTs > 400) {
      lastPointerWakeTs = now;
      wakeHud(!isDragging && !isPinching);
    }
  }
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
      scheduleHudAutoHide();
    }
    return;
  }
  if (e.pointerId !== activePointerId) return;
  isDragging = false;
  activePointerId = -1;

  if (didDragMove) {
    scheduleHudAutoHide();
    ensureRaf();
    return;
  }

  // Handle tap inside canvas
  const pt = getLocalPoint(e.clientX, e.clientY);
  for (const ctrl of hitControls) {
    if (pt.x >= ctrl.x && pt.x <= ctrl.x + ctrl.w && pt.y >= ctrl.y && pt.y <= ctrl.y + ctrl.h) {
      echoSystem.haptic('light');
      wakeHud(true);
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
    wakeHud(true);
    const qIdx = hit.cell.queueIndex;
    if (qIdx >= 0 && qIdx < player.queue.length && player.queue[qIdx]?.id === hit.cell.song.id) {
      if (qIdx === player.currentIndex) {
        void player.togglePlay();
      } else {
        void player.playQueue(player.queue, qIdx);
      }
    } else {
      void player.playSong(hit.cell.song);
    }
  } else {
    // Tapping empty space wakes controls cleanly when hidden, or hides them for pure wallpaper view
    if (hudHidden.value) {
      wakeHud(true);
    } else {
      clearHudHideTimer();
      hudHidden.value = true;
    }
  }
}

function handleWheel(e: WheelEvent) {
  if (!props.active || !cachedLayout) return;
  wakeHud(true);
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
  () => [
    props.active,
    player.queue.length,
    player.currentIndex,
    player.currentSong?.id,
    player.recentPlays.length,
    player.localFavorites.length,
    props.stageOptions?.gap,
    props.stageOptions?.mosaicDensity,
  ],
  ([act], prev) => {
    const prevIdx = Array.isArray(prev) ? prev[2] : -1;
    const trackChanged = player.currentIndex !== prevIdx;
    rebuildLayout(!pannedAway.value || (trackChanged && props.stageOptions?.autoRecenter !== false));
    if (act) {
      wakeHud(true);
      pumpCoverQueue();
      ensureRaf();
    } else {
      clearHudHideTimer();
      hudHidden.value = false;
      stopRaf();
      clearMosaicSpritePool();
    }
  },
);

watch(
  () => player.isPlaying,
  (playing) => {
    if (!props.active) return;
    if (playing) {
      scheduleHudAutoHide();
    } else {
      wakeHud(false);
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
  if (props.active) {
    wakeHud(true);
    ensureRaf();
  }
});

onUnmounted(() => {
  clearHudHideTimer();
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
    :data-hud-hidden="hudHidden ? 'true' : 'false'"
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
      v-if="hoveredTileMeta"
      class="fc-hover-pill pointer-events-none"
      :style="{
        left: `${hoveredTileMeta.screenX}px`,
        top: `${hoveredTileMeta.screenY}px`,
      }"
    >
      <span class="font-semibold truncate max-w-[180px]">{{ hoveredTileMeta.song.title }}</span>
      <span class="opacity-65 truncate max-w-[120px]">{{ hoveredTileMeta.song.artist }}</span>
    </div>

    <!-- Refined Apple Studio Translucent Floating Mini-Dock -->
    <div
      v-if="!cleanHeroMode && player.currentSong"
      class="fc-vinyl-dock"
      :class="{ 'is-hidden': hudHidden }"
      data-folia-vinyl-dock
      @pointerdown.stop="wakeHud(true)"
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
          @click="wakeHud(true); echoSystem.haptic('light'); player.previous(true)"
        >
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-4 h-4" />
        </button>
        <button
          type="button"
          class="fc-dock-play am-tap"
          aria-label="播放暂停"
          @click="wakeHud(true); echoSystem.haptic('light'); player.togglePlay()"
        >
          <Icon :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-4.5 h-4.5" />
        </button>
        <button
          type="button"
          class="fc-dock-icon am-tap"
          aria-label="下一首"
          @click="wakeHud(true); echoSystem.haptic('light'); player.next()"
        >
          <Icon :icon="iconPlayerTrackNextFilled" class="w-4 h-4" />
        </button>
        <button
          type="button"
          class="fc-dock-icon am-tap"
          :class="{ 'is-active': showVinylSleeve }"
          title="切换黑胶唱片视觉"
          @click="wakeHud(true); echoSystem.haptic('selection'); showVinylSleeve = !showVinylSleeve; if (!pannedAway) recenterCamera(true); markDirty()"
        >
          <Icon :icon="iconDisc" class="w-4 h-4" />
        </button>
      </div>

      <div class="fc-vinyl-dock-progress">
        <div class="fc-vinyl-dock-fill" :style="{ width: `${floatingProgressPct}%` }" />
      </div>
    </div>

    <div class="fc-bottom-pills" :class="{ 'is-hidden': hudHidden }">
      <button
        v-if="canShowRecenter"
        type="button"
        class="fc-recenter-btn am-tap"
        data-folia-recenter-btn
        @click.stop="wakeHud(true); recenterCamera(true); echoSystem.haptic('light')"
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
  transition: opacity 260ms ease, transform 280ms var(--spring-ease);
}

.fc-bottom-pills.is-hidden {
  opacity: 0;
  transform: translate3d(0, -6px, 0);
  pointer-events: none;
}

.fc-recenter-btn {
  height: 30px;
  padding: 0 12px;
  border-radius: 999px;
  border: 0.5px solid rgba(255, 255, 255, 0.20);
  background: rgba(16, 19, 28, 0.68);
  -webkit-backdrop-filter: blur(22px) saturate(1.65);
  backdrop-filter: blur(22px) saturate(1.65);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.16), 0 8px 22px rgba(0, 0, 0, 0.36);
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
  border: 0.5px solid rgba(255, 255, 255, 0.16);
  background: rgba(16, 19, 28, 0.60);
  -webkit-backdrop-filter: blur(20px) saturate(1.5);
  backdrop-filter: blur(20px) saturate(1.5);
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
  padding: 5px 12px;
  border-radius: 999px;
  border: 0.5px solid rgba(255, 255, 255, 0.22);
  background: rgba(14, 17, 26, 0.78);
  -webkit-backdrop-filter: blur(18px) saturate(1.6);
  backdrop-filter: blur(18px) saturate(1.6);
  color: #ffffff;
  font-size: 11.5px;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  box-shadow: 0 10px 26px rgba(0, 0, 0, 0.44);
}

.fc-vinyl-dock {
  position: absolute;
  left: 50%;
  bottom: max(var(--safe-bottom), 14px);
  transform: translate3d(-50%, 0, 0);
  z-index: 21;
  width: min(468px, calc(100vw - 28px));
  padding: 9px 14px 11px 16px;
  border-radius: 22px;
  border: 0.5px solid rgba(255, 255, 255, 0.18);
  background: linear-gradient(180deg, rgba(26, 30, 44, 0.66) 0%, rgba(12, 14, 22, 0.80) 100%);
  -webkit-backdrop-filter: blur(28px) saturate(1.75);
  backdrop-filter: blur(28px) saturate(1.75);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.18), 0 18px 42px rgba(0, 0, 0, 0.44);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  overflow: hidden;
  transition: opacity 260ms ease, transform 280ms var(--spring-ease);
}

.fc-vinyl-dock.is-hidden {
  opacity: 0;
  transform: translate3d(-50%, 14px, 0);
  pointer-events: none;
}

@media (max-width: 760px), (max-height: 480px) {
  .fc-bottom-pills {
    top: max(var(--safe-top), 12px);
    bottom: auto;
    left: max(var(--safe-left), 14px);
  }

  .fc-vinyl-dock {
    width: min(424px, calc(100vw - 28px));
    padding: 8px 12px 10px 14px;
    border-radius: 20px;
    bottom: max(var(--safe-bottom), 10px);
    gap: 10px;
  }
}

.fc-vinyl-dock-meta {
  min-width: 0;
  flex: 1;
}

.fc-vinyl-dock-title {
  font-size: 13px;
  font-weight: 650;
  letter-spacing: -0.015em;
  color: rgba(255, 255, 255, 0.96);
  line-height: 1.24;
}

.fc-vinyl-dock-sub {
  margin-top: 2px;
  font-size: 11px;
  font-weight: 500;
  letter-spacing: -0.005em;
  color: rgba(255, 255, 255, 0.66);
  line-height: 1.28;
}

.fc-vinyl-dock-actions {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex-shrink: 0;
}

.fc-dock-icon {
  width: 31px;
  height: 31px;
  border-radius: 999px;
  border: 0;
  background: transparent;
  color: rgba(255, 255, 255, 0.84);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  transition: background-color 160ms ease, color 160ms ease;
}

.fc-dock-icon:hover {
  background: rgba(255, 255, 255, 0.10);
  color: #ffffff;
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
  background: rgba(255, 255, 255, 0.95);
  color: #0f1119;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.28);
}

.fc-vinyl-dock-progress {
  position: absolute;
  left: 16px;
  right: 16px;
  bottom: 0;
  height: 2px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.12);
  overflow: hidden;
}

.fc-vinyl-dock-fill {
  height: 100%;
  border-radius: 999px;
  background: linear-gradient(90deg, rgba(255, 255, 255, 0.78) 0%, rgba(255, 255, 255, 0.96) 100%);
  transition: width 180ms linear;
}
</style>
