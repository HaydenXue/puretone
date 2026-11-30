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
  projectCoverFlowCardPoint,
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
const controlsVisible = ref(true);
let controlsHideTimer: ReturnType<typeof setTimeout> | null = null;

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

/**
 * Traces a true perspective-projected rounded rectangle across local card coordinates `(u, v) in [-1, 1]`.
 * Guarantees smooth proportional rounded corners on BOTH the center hero AND fanned side cards.
 */
function traceProjectedRoundedQuad(
  ctx: CanvasRenderingContext2D,
  g: CoverFlowCanvasCardGeometry,
  uMin: number,
  uMax: number,
  vMin: number,
  vMax: number,
  cornerUV: number,
) {
  const tlA = projectCoverFlowCardPoint(g, uMin, vMin + cornerUV);
  const tlC = projectCoverFlowCardPoint(g, uMin, vMin);
  const tlB = projectCoverFlowCardPoint(g, uMin + cornerUV, vMin);

  const trA = projectCoverFlowCardPoint(g, uMax - cornerUV, vMin);
  const trC = projectCoverFlowCardPoint(g, uMax, vMin);
  const trB = projectCoverFlowCardPoint(g, uMax, vMin + cornerUV);

  const brA = projectCoverFlowCardPoint(g, uMax, vMax - cornerUV);
  const brC = projectCoverFlowCardPoint(g, uMax, vMax);
  const brB = projectCoverFlowCardPoint(g, uMax - cornerUV, vMax);

  const blA = projectCoverFlowCardPoint(g, uMin + cornerUV, vMax);
  const blC = projectCoverFlowCardPoint(g, uMin, vMax);
  const blB = projectCoverFlowCardPoint(g, uMin, vMax - cornerUV);

  ctx.beginPath();
  ctx.moveTo(tlA.x, tlA.y);
  ctx.quadraticCurveTo(tlC.x, tlC.y, tlB.x, tlB.y);
  ctx.lineTo(trA.x, trA.y);
  ctx.quadraticCurveTo(trC.x, trC.y, trB.x, trB.y);
  ctx.lineTo(brA.x, brA.y);
  ctx.quadraticCurveTo(brC.x, brC.y, brB.x, brB.y);
  ctx.lineTo(blA.x, blA.y);
  ctx.quadraticCurveTo(blC.x, blC.y, blB.x, blB.y);
  ctx.closePath();
}

function drawCoverFlowCard(
  ctx: CanvasRenderingContext2D,
  _coverUrl: string,
  img: HTMLImageElement | null,
  fallbackColor: string,
  g: CoverFlowCanvasCardGeometry,
  isPlayingThis: boolean,
  eqPhaseMs: number,
) {
  const cornerUV = 0.165;
  const absOff = Math.abs(g.offset);
  const slices = absOff < 0.01 ? 1 : 20;
  const crop = img ? getAspectCropRect(img, 1) : null;

  // 1. Soft floor shadow glow beneath the fanned deck stack (clean editorial depth, no mirror flip strip)
  if (absOff <= 1.15) {
    const botLeft = projectCoverFlowCardPoint(g, -1, 1);
    const botRight = projectCoverFlowCardPoint(g, 1, 1);
    const floorY = (botLeft.y + botRight.y) * 0.5 + 10;
    const shadowAlpha = g.alpha * Math.max(0, 1 - absOff * 0.85) * 0.55;
    if (shadowAlpha > 0.02) {
      ctx.save();
      ctx.globalAlpha = shadowAlpha;
      const halo = ctx.createRadialGradient(g.cx, floorY, 6, g.cx, floorY, Math.max(28, g.drawW * 0.72));
      halo.addColorStop(0, 'rgba(0, 0, 0, 0.52)');
      halo.addColorStop(0.65, 'rgba(0, 0, 0, 0.16)');
      halo.addColorStop(1, 'rgba(0, 0, 0, 0)');
      ctx.fillStyle = halo;
      ctx.beginPath();
      ctx.ellipse(g.cx, floorY, Math.max(24, g.drawW * 0.72), 14, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }
  }

  // 1b. Soft directional inter-layer elevation shadow separating tucked side cards
  ctx.save();
  ctx.globalAlpha = g.alpha * (absOff < 0.35 ? 0.52 : 0.42);
  ctx.shadowColor = 'rgba(0, 0, 0, 0.65)';
  ctx.shadowBlur = absOff < 0.35 ? 26 : 16;
  ctx.shadowOffsetX = g.offset === 0 ? 0 : g.offset < 0 ? 4 : -4;
  ctx.shadowOffsetY = absOff < 0.35 ? 10 : 6;
  traceProjectedRoundedQuad(ctx, g, -1, 1, -1, 1, cornerUV);
  ctx.fillStyle = 'rgba(0, 0, 0, 0.85)';
  ctx.fill();
  ctx.restore();

  // 2. Main card body clipped inside true perspective-projected rounded quad
  ctx.save();
  ctx.globalAlpha = g.alpha;
  traceProjectedRoundedQuad(ctx, g, -1, 1, -1, 1, cornerUV);
  ctx.clip();

  const outerTL = projectCoverFlowCardPoint(g, -1, -1);
  const outerBR = projectCoverFlowCardPoint(g, 1, 1);
  ctx.fillStyle = fallbackColor;
  ctx.fillRect(g.leftX - 2, Math.min(outerTL.y, outerBR.y) - 2, g.drawW + 4, Math.max(g.leftH, g.rightH) + 4);

  if (img && crop) {
    if (slices === 1) {
      const topY = outerTL.y;
      ctx.drawImage(img, crop.sx, crop.sy, crop.sw, crop.sh, g.leftX, topY, g.drawW, g.leftH);
    } else {
      for (let s = 0; s < slices; s += 1) {
        const frac0 = s / slices;
        const frac1 = (s + 1) / slices;
        const u0 = -1 + frac0 * 2;
        const u1 = -1 + frac1 * 2;
        const uMid = (u0 + u1) * 0.5;
        const p0 = projectCoverFlowCardPoint(g, u0, -1);
        const p1 = projectCoverFlowCardPoint(g, u1, -1);
        const topMid = projectCoverFlowCardPoint(g, uMid, -1);
        const botMid = projectCoverFlowCardPoint(g, uMid, 1);
        const dx = Math.min(p0.x, p1.x);
        const dw = Math.max(1, Math.abs(p1.x - p0.x)) + 0.85;
        const dh = Math.max(2, botMid.y - topMid.y);
        const sx = crop.sx + crop.sw * frac0;
        const sw = Math.max(1, crop.sw * (frac1 - frac0));
        ctx.drawImage(img, sx, crop.sy, sw, crop.sh, dx, topMid.y, dw, dh);
      }
    }
  } else {
    ctx.fillStyle = 'rgba(255, 255, 255, 0.34)';
    ctx.font = `700 ${Math.round(Math.max(18, 28 * g.scale))}px sans-serif`;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('♪', g.cx, g.cy);
  }

  // Smooth directional depth vignette across stacked cards
  if (g.shadeAlpha > 0.015) {
    const shadeGrad = ctx.createLinearGradient(g.leftX, 0, g.rightX, 0);
    if (g.offset < 0) {
      shadeGrad.addColorStop(0, `rgba(6, 8, 16, ${(g.shadeAlpha * 1.15).toFixed(3)})`);
      shadeGrad.addColorStop(1, `rgba(6, 8, 16, ${(g.shadeAlpha * 0.22).toFixed(3)})`);
    } else {
      shadeGrad.addColorStop(0, `rgba(6, 8, 16, ${(g.shadeAlpha * 0.22).toFixed(3)})`);
      shadeGrad.addColorStop(1, `rgba(6, 8, 16, ${(g.shadeAlpha * 1.15).toFixed(3)})`);
    }
    ctx.fillStyle = shadeGrad;
    ctx.fillRect(g.leftX - 2, outerTL.y - g.halfS * 0.4, g.drawW + 4, Math.max(g.leftH, g.rightH) + g.halfS * 0.8);
  }

  // Circular translucent EQ badge on bottom-right corner of the active hero cover
  if (isPlayingThis && absOff < 0.35) {
    const eqFade = Math.max(0, 1 - absOff / 0.35);
    ctx.save();
    ctx.globalAlpha = g.alpha * eqFade;
    const brAnchor = projectCoverFlowCardPoint(g, 0.78, 0.78);
    const radius = 14;
    ctx.beginPath();
    ctx.arc(brAnchor.x, brAnchor.y, radius, 0, Math.PI * 2);
    ctx.fillStyle = 'rgba(18, 22, 32, 0.72)';
    ctx.fill();
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.24)';
    ctx.lineWidth = 0.8;
    ctx.stroke();

    ctx.fillStyle = '#ffffff';
    for (let b = 0; b < 3; b += 1) {
      const barH = player.isPlaying
        ? 4.5 + 6.5 * (0.5 + 0.5 * Math.sin(eqPhaseMs * 0.0085 + b * 1.35))
        : 5 + (b === 1 ? 3 : 0);
      const bx = brAnchor.x - 5.2 + b * 4.2;
      const by = brAnchor.y + 5.5 - barH;
      traceRoundedRect(ctx, bx, by, 2.2, barH, 1.1);
      ctx.fill();
    }
    ctx.restore();
  }

  ctx.restore();

  // 3. Crisp frosted perimeter rim (strongest on hero cover, subtly fading deeper in deck)
  const rimAlpha = absOff < 0.25 ? 0.46 : Math.max(0.12, 0.26 - absOff * 0.04);
  ctx.save();
  ctx.globalAlpha = g.alpha;
  traceProjectedRoundedQuad(ctx, g, -1, 1, -1, 1, cornerUV);
  ctx.strokeStyle = `rgba(255, 255, 255, ${rimAlpha.toFixed(3)})`;
  ctx.lineWidth = absOff < 0.25 ? 1.15 : 0.8;
  ctx.stroke();
  ctx.restore();
}

function renderCanvas(nowMs: number) {
  const el = stageRef.value;
  const canvas = canvasRef.value;
  if (!el || !canvas) return;

  const cw = el.clientWidth || Math.round(el.getBoundingClientRect().width);
  const ch = el.clientHeight || Math.round(el.getBoundingClientRect().height);
  if (cw > 80 && ch > 40 && (cw !== stageW || ch !== stageH)) {
    stageW = cw;
    stageH = ch;
    cardSize = Math.round(Math.max(156, Math.min(300, (stageH - 24) * 0.78, stageW * 0.35)));
  }
  if (stageW <= 0 || stageH <= 0) return;

  const dpr = Math.min(2.5, Math.max(1, window.devicePixelRatio || 1));
  const pxW = Math.round(stageW * dpr);
  const pxH = Math.round(stageH * dpr);
  if (canvas.width !== pxW || canvas.height !== pxH || lastDpr !== dpr) {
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
  const start = Math.max(0, center - 8);
  const end = Math.min(total - 1, center + 8);
  const cx = stageW * 0.5;
  const cy = stageH * 0.49;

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
    drawCoverFlowCard(ctx, it.coverUrl, img, fb, it.geom, it.isPlayingThis, nowMs);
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
  cardSize = Math.round(Math.max(156, Math.min(300, (h - 24) * 0.78, w * 0.35)));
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
    wakeControls(true);
    return;
  }

  const pt = getLocalPoint(e.clientX, e.clientY);
  const hit = hitTestCoverFlowCanvasCard(lastHitItems, pt.x, pt.y);
  if (!hit) {
    if (controlsVisible.value && player.isPlaying) {
      clearControlsTimer();
      controlsVisible.value = false;
    } else {
      wakeControls(true);
    }
    return;
  }

  if (Math.abs(hit.index - scrollPos) > 0.35) {
    echoSystem.haptic('selection');
    springToIndex(hit.index);
    wakeControls(true);
    return;
  }
  wakeControls(true);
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
  () => [props.active, player.queue.length, player.isPlaying] as const,
  ([isAct, , isPlayingNow]) => {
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
      wakeControls(Boolean(isPlayingNow));
    } else {
      stopAnim();
      clearControlsTimer();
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
  if (props.active) {
    markDirty();
    wakeControls(player.isPlaying);
  }
});

onUnmounted(() => {
  stopAnim();
  clearControlsTimer();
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
