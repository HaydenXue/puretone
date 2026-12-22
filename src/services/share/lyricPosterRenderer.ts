import type { EffectiveLocale } from '@/i18n';
import { resolveSeasonalMoment } from '@/utils/seasonalMoments';

export type PosterThemeId =
  | 'glass'
  | 'vinyl'
  | 'polaroid'
  | 'cinema'
  | 'jewelcase'
  | 'ticket';

export type LegacyPosterThemeId = 'melune' | 'cassette' | 'receipt' | 'editorial';

export const CURATED_POSTER_THEMES: readonly PosterThemeId[] = [
  'glass',
  'vinyl',
  'polaroid',
  'cinema',
  'jewelcase',
  'ticket',
] as const;

export function normalizePosterThemeId(raw?: string | null): PosterThemeId {
  switch (raw) {
    case 'glass':
    case 'vinyl':
    case 'polaroid':
    case 'cinema':
    case 'jewelcase':
    case 'ticket':
      return raw;
    case 'melune':
      return 'glass';
    case 'cassette':
      return 'jewelcase';
    case 'receipt':
      return 'ticket';
    case 'editorial':
      return 'polaroid';
    default:
      return 'glass';
  }
}

export type PosterAspectRatio = '3:4' | '9:16' | '1:1';

export interface PosterLyricItem {
  text: string;
  translation?: string;
}

export interface PosterRenderOptions {
  title: string;
  artist: string;
  album?: string;
  coverUrl?: string;
  lines: PosterLyricItem[];
  theme: PosterThemeId | LegacyPosterThemeId;
  aspectRatio?: PosterAspectRatio;
  showBrandWatermark?: boolean;
  fluidColors: [string, string, string, string];
  showTranslation: boolean;
  showDateStamp: boolean;
  locale: EffectiveLocale;
  brandName: string;
  brandSlogan: string;
  /** Render scale (1.0 = 1080xH HD export, 0.45 = ultra-fast 120fps live preview) */
  scale?: number;
  date?: Date;
}

export function resolvePosterDimensions(ratio: PosterAspectRatio = '3:4'): { width: number; height: number } {
  if (ratio === '9:16') return { width: 1080, height: 1920 };
  if (ratio === '1:1') return { width: 1080, height: 1080 };
  return { width: 1080, height: 1520 };
}

const MELUNE_GLYPH_PATH_108 =
  'M53.16,54.41 L53.16,30.16 C53.16,26.58 56.11,24.05 59.70,24.79 C67.93,26.47 75.31,31.01 79.32,37.44 C81.00,40.18 80.05,43.77 77.21,45.14 C74.78,46.30 71.93,45.46 70.35,43.35 C67.61,39.66 64.34,37.44 61.17,36.49 L61.17,67.92 A15.40,15.40 0 1,1 30.39,67.36 A11.18,11.18 0 1,0 44.55,52.57 A15.40,15.40 0 0,1 53.16,54.41 Z';

const EN_MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

// Module-level caches eliminate repeated cover downloads, 54px CPU blur stalls, and grain loops
const MAX_COVER_CACHE = 16;
const coverImageCache = new Map<string, Promise<HTMLImageElement | null>>();
const blurredBackdropCache = new WeakMap<HTMLImageElement, HTMLCanvasElement>();
let darkGrainTile: HTMLCanvasElement | null = null;
let lightGrainTile: HTMLCanvasElement | null = null;

export function formatPosterDateStamp(date: Date = new Date(), locale: EffectiveLocale = 'zh-CN'): string {
  const m = EN_MONTHS[date.getMonth()] || 'JAN';
  const d = String(date.getDate()).padStart(2, '0');
  const y = date.getFullYear();
  const moment = resolveSeasonalMoment(date, locale);
  if (moment) {
    return `${m} ${d} · ${moment.posterStamp} · ${y}`;
  }
  return `${m} ${d} · ${y}`;
}

function getFontStack(locale: EffectiveLocale): string {
  if (locale === 'zh-TW') {
    return '-apple-system, "PingFang TC", "Noto Sans CJK TC", "Noto Sans TC", sans-serif';
  }
  if (locale === 'en') {
    return '-apple-system, "SF Pro Display", "Inter", "Helvetica Neue", sans-serif';
  }
  return '-apple-system, "PingFang SC", "Noto Sans CJK SC", "Noto Sans SC", sans-serif';
}

function loadCorsImage(url?: string): Promise<HTMLImageElement | null> {
  const clean = (url || '').trim();
  if (!clean) return Promise.resolve(null);
  const resolvedUrl = clean.replace('/240/', '/480/');

  const cached = coverImageCache.get(resolvedUrl);
  if (cached) return cached;

  const task = new Promise<HTMLImageElement | null>((resolve) => {
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.decoding = 'async';
    const timer = setTimeout(() => resolve(null), 3500);
    img.onload = () => {
      clearTimeout(timer);
      resolve(img);
    };
    img.onerror = () => {
      clearTimeout(timer);
      coverImageCache.delete(resolvedUrl);
      resolve(null);
    };
    img.src = resolvedUrl;
  });

  if (coverImageCache.size >= MAX_COVER_CACHE) {
    const oldest = coverImageCache.keys().next().value;
    if (oldest) coverImageCache.delete(oldest);
  }
  coverImageCache.set(resolvedUrl, task);
  return task;
}

function getBlurredCoverBackdrop(img: HTMLImageElement): HTMLCanvasElement | null {
  const existing = blurredBackdropCache.get(img);
  if (existing) return existing;
  if (typeof document === 'undefined' || img.naturalWidth <= 0 || img.naturalHeight <= 0) return null;

  const tiny = document.createElement('canvas');
  tiny.width = 24;
  tiny.height = 34;
  const tCtx = tiny.getContext('2d');
  if (!tCtx) return null;
  tCtx.imageSmoothingEnabled = true;
  tCtx.imageSmoothingQuality = 'high';
  drawCoverImage(tCtx, img, 0, 0, tiny.width, tiny.height);

  const soft = document.createElement('canvas');
  soft.width = 180;
  soft.height = 254;
  const sCtx = soft.getContext('2d');
  if (!sCtx) return null;
  sCtx.imageSmoothingEnabled = true;
  sCtx.imageSmoothingQuality = 'high';
  sCtx.drawImage(tiny, 0, 0, soft.width, soft.height);

  blurredBackdropCache.set(img, soft);
  return soft;
}

function getGrainTile(light: boolean): HTMLCanvasElement | null {
  if (typeof document === 'undefined') return null;
  if (light && lightGrainTile) return lightGrainTile;
  if (!light && darkGrainTile) return darkGrainTile;

  const tile = document.createElement('canvas');
  tile.width = 160;
  tile.height = 160;
  const gCtx = tile.getContext('2d');
  if (!gCtx) return null;

  gCtx.fillStyle = light ? 'rgba(40, 35, 28, 0.030)' : 'rgba(255, 255, 255, 0.030)';
  let seed = light ? 9187 : 4219;
  for (let i = 0; i < 180; i += 1) {
    seed = (seed * 16807) % 2147483647;
    const x = (seed / 2147483647) * 160;
    seed = (seed * 16807) % 2147483647;
    const y = (seed / 2147483647) * 160;
    gCtx.fillRect(x, y, 2, 2);
  }

  if (light) lightGrainTile = tile;
  else darkGrainTile = tile;
  return tile;
}

function drawCachedGrain(ctx: CanvasRenderingContext2D, W: number, H: number, light = false) {
  const tile = getGrainTile(light);
  if (!tile) return;
  const pattern = ctx.createPattern(tile, 'repeat');
  if (!pattern) return;
  ctx.save();
  ctx.fillStyle = pattern;
  ctx.fillRect(0, 0, W, H);
  ctx.restore();
}

function drawRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
) {
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

function drawCoverImage(
  ctx: CanvasRenderingContext2D,
  img: HTMLImageElement | null,
  x: number,
  y: number,
  w: number,
  h: number,
) {
  if (img && img.naturalWidth > 0 && img.naturalHeight > 0) {
    const imgRatio = img.naturalWidth / img.naturalHeight;
    const boxRatio = w / h;
    let sx = 0;
    let sy = 0;
    let sw = img.naturalWidth;
    let sh = img.naturalHeight;
    if (imgRatio > boxRatio) {
      sw = img.naturalHeight * boxRatio;
      sx = (img.naturalWidth - sw) / 2;
    } else {
      sh = img.naturalWidth / boxRatio;
      sy = (img.naturalHeight - sh) / 2;
    }
    ctx.drawImage(img, sx, sy, sw, sh, x, y, w, h);
    return;
  }
  const grad = ctx.createLinearGradient(x, y, x + w, y + h);
  grad.addColorStop(0, '#3456be');
  grad.addColorStop(0.52, '#1a2d70');
  grad.addColorStop(1, '#0b1336');
  ctx.fillStyle = grad;
  ctx.fillRect(x, y, w, h);
  drawMeluneGlyph(ctx, x + w * 0.2, y + h * 0.2, Math.min(w, h) * 0.6, 'rgba(255,255,255,0.88)');
}

function drawMeluneGlyph(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  size: number,
  fillStyle: string,
) {
  ctx.save();
  ctx.translate(x, y);
  const ratio = size / 108;
  ctx.scale(ratio, ratio);
  ctx.fillStyle = fillStyle;
  if (typeof Path2D !== 'undefined') {
    ctx.fill(new Path2D(MELUNE_GLYPH_PATH_108));
  } else {
    ctx.beginPath();
    ctx.arc(54, 54, 24, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.restore();
}

function drawMeluneBadge(ctx: CanvasRenderingContext2D, x: number, y: number, size: number) {
  ctx.save();
  drawRoundedRect(ctx, x, y, size, size, size * 0.24);
  const grad = ctx.createLinearGradient(x, y, x + size, y + size);
  grad.addColorStop(0, '#3456be');
  grad.addColorStop(0.5, '#1a2d70');
  grad.addColorStop(1, '#0b1336');
  ctx.fillStyle = grad;
  ctx.fill();
  ctx.strokeStyle = 'rgba(255,255,255,0.26)';
  ctx.lineWidth = 1.5;
  ctx.stroke();
  drawMeluneGlyph(ctx, x, y, size, '#ffffff');
  ctx.restore();
}

function wrapLines(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string[] {
  const out: string[] = [];
  let line = '';
  for (const ch of text) {
    const test = line + ch;
    if (ctx.measureText(test).width > maxWidth && line) {
      out.push(line);
      line = ch;
    } else {
      line = test;
    }
  }
  if (line) out.push(line);
  return out;
}

function truncateText(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string {
  if (ctx.measureText(text).width <= maxWidth) return text;
  let out = text;
  while (out.length > 1 && ctx.measureText(`${out}…`).width > maxWidth) {
    out = out.slice(0, -1);
  }
  return `${out}…`;
}

function drawPosterBarcode(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  seed: string,
  color: string,
) {
  let hash = 2166136261;
  for (let i = 0; i < seed.length; i += 1) {
    hash ^= seed.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  ctx.save();
  ctx.fillStyle = color;
  let cursor = x;
  let step = 0;
  while (cursor < x + w - 4) {
    hash ^= hash << 13;
    hash ^= hash >>> 17;
    hash ^= hash << 5;
    const barW = ((Math.abs(hash) + step) % 3) * 2 + 2;
    const gapW = ((Math.abs(hash >> 3) + step) % 2) * 2 + 3;
    if (cursor + barW <= x + w) {
      ctx.fillRect(cursor, y, barW, h);
    }
    cursor += barW + gapW;
    step += 1;
  }
  ctx.restore();
}

/**
 * Curated 6-theme studio poster renderer (zero template redundancy, tuned across 3:4 / 9:16 / 1:1).
 */
export async function renderLyricPosterToCanvas(
  canvas: HTMLCanvasElement,
  options: PosterRenderOptions,
): Promise<void> {
  const activeTheme = normalizePosterThemeId(options.theme);
  const ratio: PosterAspectRatio = options.aspectRatio || '3:4';
  const dims = resolvePosterDimensions(ratio);
  const W = dims.width;
  const H = dims.height;
  const isSquare = ratio === '1:1';
  const isTall = ratio === '9:16';
  const showWatermark = options.showBrandWatermark !== false;
  const scale = Math.max(0.3, Math.min(1, options.scale ?? 1));
  const targetW = Math.round(W * scale);
  const targetH = Math.round(H * scale);
  if (canvas.width !== targetW) canvas.width = targetW;
  if (canvas.height !== targetH) canvas.height = targetH;

  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D unavailable');

  const coverImg = await loadCorsImage(options.coverUrl);

  ctx.save();
  ctx.setTransform(scale, 0, 0, scale, 0, 0);
  ctx.clearRect(0, 0, W, H);

  const fontStack = getFontStack(options.locale);
  const quoteItems: PosterLyricItem[] = options.lines.length
    ? options.lines
    : [{ text: options.title }];
  const dateStamp = formatPosterDateStamp(options.date, options.locale);
  const isLight = activeTheme === 'polaroid';
  const fluid = options.fluidColors;

  // ==================== 1. 6 CURATED FLAGSHIP TEMPLATES ====================
  let textStartY = isSquare ? 536 : isTall ? 860 : 736;
  let textAlign: CanvasTextAlign = 'left';
  let textPadX = 104;
  let maxTextW = W - textPadX * 2;
  let mainTextColor = 'rgba(255, 255, 255, 0.96)';
  let subTextColor = 'rgba(255, 255, 255, 0.64)';
  let quoteAccent = 'rgba(182, 212, 255, 0.45)';
  let customFooterY: number | null = null;
  let customFooterPad: number | null = null;

  if (activeTheme === 'glass') {
    // 1. FLUID LIQUID GLASS (流光玻璃)
    const bgGrad = ctx.createLinearGradient(0, 0, W, H);
    bgGrad.addColorStop(0, fluid[0] || '#233b86');
    bgGrad.addColorStop(0.52, fluid[1] || '#16204c');
    bgGrad.addColorStop(1, fluid[2] || '#0b1028');
    ctx.fillStyle = bgGrad;
    ctx.fillRect(0, 0, W, H);

    if (coverImg) {
      const soft = getBlurredCoverBackdrop(coverImg);
      if (soft) {
        ctx.save();
        ctx.globalAlpha = 0.66;
        ctx.imageSmoothingEnabled = true;
        ctx.imageSmoothingQuality = 'high';
        ctx.drawImage(soft, -40, -40, W + 80, H + 80);
        ctx.restore();
      }
    }

    const scrim = ctx.createLinearGradient(0, 0, 0, H);
    scrim.addColorStop(0, 'rgba(10, 14, 30, 0.28)');
    scrim.addColorStop(0.55, 'rgba(10, 14, 30, 0.50)');
    scrim.addColorStop(1, 'rgba(8, 11, 24, 0.78)');
    ctx.fillStyle = scrim;
    ctx.fillRect(0, 0, W, H);

    // Subtle specular liquid-glass panel
    const cardPad = isSquare ? 52 : 64;
    const cardTop = isSquare ? 52 : isTall ? 104 : 72;
    ctx.save();
    drawRoundedRect(ctx, cardPad, cardTop, W - cardPad * 2, H - cardTop * 2, 50);
    const glassFill = ctx.createLinearGradient(cardPad, cardTop, W - cardPad, H - cardTop);
    glassFill.addColorStop(0, 'rgba(255, 255, 255, 0.14)');
    glassFill.addColorStop(0.45, 'rgba(255, 255, 255, 0.06)');
    glassFill.addColorStop(1, 'rgba(255, 255, 255, 0.10)');
    ctx.fillStyle = glassFill;
    ctx.fill();
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.26)';
    ctx.lineWidth = 2;
    ctx.stroke();
    ctx.restore();

    const artSize = isSquare ? 336 : isTall ? 500 : 444;
    const artX = (W - artSize) / 2;
    const artY = isSquare ? 104 : isTall ? 216 : 146;
    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.48)';
    ctx.shadowBlur = 44;
    ctx.shadowOffsetY = 20;
    drawRoundedRect(ctx, artX, artY, artSize, artSize, 38);
    ctx.fillStyle = '#18203a';
    ctx.fill();
    ctx.restore();

    ctx.save();
    drawRoundedRect(ctx, artX, artY, artSize, artSize, 38);
    ctx.clip();
    drawCoverImage(ctx, coverImg, artX, artY, artSize, artSize);
    ctx.restore();

    // Fine top-rim glass reflection on cover
    drawRoundedRect(ctx, artX + 1, artY + 1, artSize - 2, artSize - 2, 37);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.24)';
    ctx.lineWidth = 2;
    ctx.stroke();

    textPadX = 116;
    maxTextW = W - textPadX * 2;
    textStartY = artY + artSize + (isSquare ? 72 : isTall ? 116 : 94);
    customFooterPad = 116;
    customFooterY = H - cardTop - (isSquare ? 148 : 172);
  } else if (activeTheme === 'vinyl') {
    // 2. AUDIOPHILE VINYL TURNTABLE (黑胶唱片)
    const bgGrad = ctx.createLinearGradient(0, 0, W, H);
    bgGrad.addColorStop(0, '#16171f');
    bgGrad.addColorStop(0.55, '#0c0d12');
    bgGrad.addColorStop(1, '#06070a');
    ctx.fillStyle = bgGrad;
    ctx.fillRect(0, 0, W, H);

    const cx = W / 2;
    const cy = isSquare ? 286 : isTall ? 500 : 396;
    const outerR = isSquare ? 192 : isTall ? 286 : 254;
    const labelR = Math.round(outerR * 0.50);

    const halo = ctx.createRadialGradient(cx, cy, 40, cx, cy, outerR * 2.1);
    halo.addColorStop(0, fluid[0] ? `${fluid[0]}40` : 'rgba(104, 146, 255, 0.24)');
    halo.addColorStop(0.58, 'rgba(62, 86, 180, 0.08)');
    halo.addColorStop(1, 'rgba(0, 0, 0, 0)');
    ctx.fillStyle = halo;
    ctx.fillRect(0, 0, W, H);

    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.74)';
    ctx.shadowBlur = 50;
    ctx.shadowOffsetY = 22;
    ctx.beginPath();
    ctx.arc(cx, cy, outerR, 0, Math.PI * 2);
    ctx.fillStyle = '#101116';
    ctx.fill();
    ctx.restore();

    const discGrad = ctx.createLinearGradient(cx - outerR, cy - outerR, cx + outerR, cy + outerR);
    discGrad.addColorStop(0, '#2d2f3a');
    discGrad.addColorStop(0.28, '#111217');
    discGrad.addColorStop(0.50, '#272935');
    discGrad.addColorStop(0.75, '#0e0f14');
    discGrad.addColorStop(1, '#20222c');
    ctx.beginPath();
    ctx.arc(cx, cy, outerR, 0, Math.PI * 2);
    ctx.fillStyle = discGrad;
    ctx.fill();

    ctx.save();
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.068)';
    ctx.lineWidth = 1.2;
    for (let r = labelR + 14; r < outerR - 8; r += 8) {
      ctx.beginPath();
      ctx.arc(cx, cy, r, 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.18)';
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(cx, cy, outerR - 1, 0, Math.PI * 2);
    ctx.stroke();
    ctx.restore();

    ctx.save();
    ctx.beginPath();
    ctx.arc(cx, cy, labelR, 0, Math.PI * 2);
    ctx.clip();
    drawCoverImage(ctx, coverImg, cx - labelR, cy - labelR, labelR * 2, labelR * 2);
    ctx.restore();

    ctx.beginPath();
    ctx.arc(cx, cy, labelR, 0, Math.PI * 2);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.28)';
    ctx.lineWidth = 3;
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(cx, cy, Math.round(outerR * 0.07), 0, Math.PI * 2);
    ctx.fillStyle = '#0e1016';
    ctx.fill();
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.38)';
    ctx.lineWidth = 2;
    ctx.stroke();

    // Brushed metal tonearm
    const armScale = outerR / 254;
    ctx.save();
    ctx.strokeStyle = 'rgba(226, 236, 255, 0.46)';
    ctx.lineWidth = 8 * armScale;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(cx + 262 * armScale, cy - 216 * armScale);
    ctx.lineTo(cx + 226 * armScale, cy - 58 * armScale);
    ctx.lineTo(cx + 164 * armScale, cy + 44 * armScale);
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(cx + 262 * armScale, cy - 216 * armScale, 21 * armScale, 0, Math.PI * 2);
    ctx.fillStyle = '#323646';
    ctx.fill();
    ctx.strokeStyle = 'rgba(255,255,255,0.45)';
    ctx.lineWidth = 3;
    ctx.stroke();
    ctx.restore();

    drawCachedGrain(ctx, W, H, false);
    textStartY = cy + outerR + (isSquare ? 74 : isTall ? 124 : 96);
    quoteAccent = 'rgba(232, 208, 154, 0.45)';
  } else if (activeTheme === 'polaroid') {
    // 3. GALLERY POLAROID INSTANT PRINT (拍立得)
    const bgGrad = ctx.createLinearGradient(0, 0, 0, H);
    bgGrad.addColorStop(0, '#f8f6f0');
    bgGrad.addColorStop(1, '#ece7dc');
    ctx.fillStyle = bgGrad;
    ctx.fillRect(0, 0, W, H);

    drawCachedGrain(ctx, W, H, true);

    const frameW = isSquare ? 416 : isTall ? 656 : 584;
    const frameH = isSquare ? 452 : isTall ? 712 : 632;
    const frameX = (W - frameW) / 2;
    const frameY = isSquare ? 62 : isTall ? 174 : 104;
    ctx.save();
    ctx.shadowColor = 'rgba(25, 22, 18, 0.14)';
    ctx.shadowBlur = 40;
    ctx.shadowOffsetY = 18;
    drawRoundedRect(ctx, frameX, frameY, frameW, frameH, 22);
    ctx.fillStyle = '#ffffff';
    ctx.fill();
    ctx.restore();

    const photoPad = isSquare ? 24 : 34;
    const photoSize = frameW - photoPad * 2;
    ctx.save();
    drawRoundedRect(ctx, frameX + photoPad, frameY + photoPad, photoSize, photoSize, 10);
    ctx.clip();
    drawCoverImage(ctx, coverImg, frameX + photoPad, frameY + photoPad, photoSize, photoSize);
    ctx.restore();

    if (options.showDateStamp) {
      ctx.fillStyle = '#8b857b';
      ctx.font = `600 ${isSquare ? 18 : 22}px ${fontStack}`;
      ctx.textAlign = 'right';
      ctx.textBaseline = 'middle';
      ctx.fillText(dateStamp, frameX + frameW - photoPad, frameY + frameH - (isSquare ? 24 : 36));
    }

    mainTextColor = '#1c1b18';
    subTextColor = '#6f6b63';
    quoteAccent = 'rgba(52, 86, 190, 0.28)';
    textStartY = frameY + frameH + (isSquare ? 70 : isTall ? 114 : 90);
  } else if (activeTheme === 'cinema') {
    // 4. ANAMORPHIC CINEMA STILL (电影剧照)
    const bgGrad = ctx.createLinearGradient(0, 0, 0, H);
    bgGrad.addColorStop(0, '#0a0d16');
    bgGrad.addColorStop(1, '#05060b');
    ctx.fillStyle = bgGrad;
    ctx.fillRect(0, 0, W, H);

    ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
    ctx.lineWidth = 2;
    ctx.strokeRect(48, 48, W - 96, H - 96);

    const stillX = 84;
    const stillY = isSquare ? 96 : isTall ? 216 : 132;
    const stillW = W - 168;
    const stillH = isSquare ? 372 : isTall ? 640 : 556;
    ctx.save();
    drawRoundedRect(ctx, stillX, stillY, stillW, stillH, 18);
    ctx.clip();
    drawCoverImage(ctx, coverImg, stillX, stillY, stillW, stillH);
    const vig = ctx.createLinearGradient(0, stillY, 0, stillY + stillH);
    vig.addColorStop(0, 'rgba(0,0,0,0.20)');
    vig.addColorStop(0.55, 'rgba(0,0,0,0.04)');
    vig.addColorStop(1, 'rgba(5,6,11,0.74)');
    ctx.fillStyle = vig;
    ctx.fillRect(stillX, stillY, stillW, stillH);
    ctx.restore();

    if (options.showDateStamp) {
      ctx.fillStyle = 'rgba(255, 255, 255, 0.48)';
      ctx.font = `600 20px "SF Mono", Consolas, monospace`;
      ctx.textAlign = 'center';
      ctx.textBaseline = 'top';
      ctx.fillText(`SCENE · ${dateStamp}`, W / 2, stillY + stillH + 28);
    }

    drawCachedGrain(ctx, W, H, false);
    textAlign = 'center';
    textPadX = 110;
    maxTextW = W - textPadX * 2;
    textStartY = stillY + stillH + (isSquare ? 78 : isTall ? 124 : 96);
    mainTextColor = '#f7f8fc';
    subTextColor = '#e6d39c';
  } else if (activeTheme === 'jewelcase') {
    // 5. COLLECTOR'S ACRYLIC CD JEWEL CASE (透明 CD 盒)
    const bg = ctx.createRadialGradient(W * 0.5, H * 0.3, 60, W * 0.5, H * 0.5, H * 0.78);
    bg.addColorStop(0, fluid[0] || '#243055');
    bg.addColorStop(0.55, '#111420');
    bg.addColorStop(1, '#07080d');
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, W, H);

    const caseW = isSquare ? 454 : isTall ? 660 : 616;
    const caseH = isSquare ? 398 : isTall ? 580 : 542;
    const caseX = (W - caseW) / 2;
    const caseY = isSquare ? 68 : isTall ? 204 : 118;
    const spineW = Math.round(caseW * 0.115);

    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.65)';
    ctx.shadowBlur = 54;
    ctx.shadowOffsetY = 24;
    drawRoundedRect(ctx, caseX, caseY, caseW, caseH, 16);
    ctx.fillStyle = 'rgba(255, 255, 255, 0.12)';
    ctx.fill();
    ctx.restore();

    ctx.save();
    drawRoundedRect(ctx, caseX, caseY, caseW, caseH, 16);
    ctx.clip();
    ctx.fillStyle = 'rgba(12, 14, 22, 0.68)';
    ctx.fillRect(caseX, caseY, spineW, caseH);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.18)';
    ctx.lineWidth = 2;
    for (let y = caseY + 12; y < caseY + caseH - 12; y += 10) {
      ctx.beginPath();
      ctx.moveTo(caseX + 10, y);
      ctx.lineTo(caseX + spineW - 10, y);
      ctx.stroke();
    }

    const artX = caseX + spineW + 6;
    const artW = caseW - spineW - 14;
    const artH = caseH - 16;
    drawCoverImage(ctx, coverImg, artX, caseY + 8, artW, artH);

    // Crisp diagonal acrylic light sheen
    const sheen = ctx.createLinearGradient(caseX, caseY, caseX + caseW, caseY + caseH);
    sheen.addColorStop(0, 'rgba(255, 255, 255, 0.28)');
    sheen.addColorStop(0.24, 'rgba(255, 255, 255, 0.04)');
    sheen.addColorStop(0.45, 'rgba(255, 255, 255, 0.18)');
    sheen.addColorStop(0.58, 'rgba(255, 255, 255, 0)');
    sheen.addColorStop(1, 'rgba(255, 255, 255, 0.12)');
    ctx.fillStyle = sheen;
    ctx.fillRect(caseX, caseY, caseW, caseH);
    ctx.restore();

    drawRoundedRect(ctx, caseX + 1, caseY + 1, caseW - 2, caseH - 2, 16);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.36)';
    ctx.lineWidth = 2.5;
    ctx.stroke();

    drawCachedGrain(ctx, W, H, false);
    textAlign = 'center';
    textPadX = 112;
    maxTextW = W - textPadX * 2;
    textStartY = caseY + caseH + (isSquare ? 74 : isTall ? 120 : 102);
    quoteAccent = 'rgba(255, 255, 255, 0.30)';
  } else if (activeTheme === 'ticket') {
    // 6. LIVE CONCERT TICKET STUB (演出票根)
    const bg = ctx.createLinearGradient(0, 0, W, H);
    bg.addColorStop(0, '#0f1118');
    bg.addColorStop(1, '#1a1d28');
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, W, H);

    const tx = 80;
    const ty = isSquare ? 56 : isTall ? 132 : 88;
    const tw = W - tx * 2;
    const th = H - ty * 2;
    const notchY = isSquare ? ty + 344 : isTall ? ty + 590 : ty + 506;

    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.56)';
    ctx.shadowBlur = 46;
    ctx.shadowOffsetY = 20;
    ctx.beginPath();
    ctx.moveTo(tx + 34, ty);
    ctx.lineTo(tx + tw - 34, ty);
    ctx.quadraticCurveTo(tx + tw, ty, tx + tw, ty + 34);
    ctx.lineTo(tx + tw, notchY - 26);
    ctx.arc(tx + tw, notchY, 26, -Math.PI / 2, Math.PI / 2, true);
    ctx.lineTo(tx + tw, ty + th - 34);
    ctx.quadraticCurveTo(tx + tw, ty + th, tx + tw - 34, ty + th);
    ctx.lineTo(tx + 34, ty + th);
    ctx.quadraticCurveTo(tx, ty + th, tx, ty + th - 34);
    ctx.lineTo(tx, notchY + 26);
    ctx.arc(tx, notchY, 26, Math.PI / 2, -Math.PI / 2, true);
    ctx.lineTo(tx, ty + 34);
    ctx.quadraticCurveTo(tx, ty, tx + 34, ty);
    ctx.closePath();
    const tGrad = ctx.createLinearGradient(tx, ty, tx + tw, ty + th);
    tGrad.addColorStop(0, fluid[0] || '#2c3d7a');
    tGrad.addColorStop(0.52, '#1a1e2e');
    tGrad.addColorStop(1, '#11131e');
    ctx.fillStyle = tGrad;
    ctx.fill();
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.16)';
    ctx.lineWidth = 2;
    ctx.stroke();
    ctx.restore();

    ctx.fillStyle = 'rgba(255, 255, 255, 0.70)';
    ctx.font = `700 21px "SF Mono", Consolas, monospace`;
    ctx.textAlign = 'left';
    ctx.textBaseline = 'top';
    ctx.fillText('ADMIT ONE · LIVE SESSION', tx + 48, ty + 36);
    ctx.textAlign = 'right';
    ctx.fillText(`NO.${String(options.title.length * 107 + 421).slice(0, 5)}`, tx + tw - 48, ty + 36);

    const artS = isSquare ? 210 : isTall ? 372 : 330;
    const artX = tx + 48;
    const artY = ty + 92;
    ctx.save();
    drawRoundedRect(ctx, artX, artY, artS, artS, 22);
    ctx.clip();
    drawCoverImage(ctx, coverImg, artX, artY, artS, artS);
    ctx.restore();

    const metaX = artX + artS + 36;
    const metaW = tx + tw - 48 - metaX;
    ctx.textAlign = 'left';
    ctx.fillStyle = '#ffffff';
    ctx.font = `800 ${isSquare ? 32 : 38}px ${fontStack}`;
    const wrappedTitle = wrapLines(ctx, options.title, metaW).slice(0, 2);
    wrappedTitle.forEach((ln, idx) => ctx.fillText(ln, metaX, artY + 10 + idx * (isSquare ? 40 : 48)));

    ctx.fillStyle = 'rgba(255, 255, 255, 0.72)';
    ctx.font = `500 ${isSquare ? 22 : 25}px ${fontStack}`;
    ctx.fillText(truncateText(ctx, options.artist, metaW), metaX, artY + (isSquare ? 96 : 122));

    if (options.showDateStamp) {
      ctx.fillStyle = 'rgba(255, 255, 255, 0.56)';
      ctx.font = `600 20px "SF Mono", Consolas, monospace`;
      ctx.fillText(dateStamp, metaX, artY + artS - 76);
    }
    drawPosterBarcode(ctx, metaX, artY + artS - 42, Math.min(250, metaW), 38, options.title + options.artist, 'rgba(255,255,255,0.68)');

    // Perforated tear line
    ctx.save();
    ctx.setLineDash([12, 12]);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.26)';
    ctx.lineWidth = 3;
    ctx.beginPath();
    ctx.moveTo(tx + 36, notchY);
    ctx.lineTo(tx + tw - 36, notchY);
    ctx.stroke();
    ctx.restore();

    textAlign = 'left';
    textPadX = tx + 52;
    maxTextW = tw - 104;
    textStartY = notchY + (isSquare ? 68 : 96);
    quoteAccent = 'rgba(255, 255, 255, 0.28)';
    customFooterPad = tx + 52;
    customFooterY = ty + th - (isSquare ? 150 : 178);
  }

  // ==================== 2. TYPOGRAPHY & LYRICS BLOCK ====================
  const footerY = customFooterY ?? H - (isSquare ? 186 : 226);
  const footerPad = customFooterPad ?? 96;
  const maxFooterLimitY = footerY - 52;
  let cursorY = Math.min(textStartY, footerY - (isSquare ? 240 : 340));
  const anchorX = textAlign === 'center' ? W / 2 : textPadX;

  if (activeTheme !== 'cinema') {
    ctx.save();
    ctx.fillStyle = quoteAccent;
    ctx.font = '700 90px Georgia, serif';
    ctx.textAlign = textAlign;
    ctx.textBaseline = 'top';
    ctx.fillText('“', textAlign === 'center' ? W / 2 : textPadX - 8, cursorY - 60);
    ctx.restore();
  }

  const mainFontSize = isSquare
    ? quoteItems.length >= 3 ? 33 : 37
    : quoteItems.length >= 4 ? 41 : 46;
  const mainLineHeight = mainFontSize + (isSquare ? 14 : 20);

  for (const item of quoteItems) {
    ctx.fillStyle = mainTextColor;
    ctx.font = `700 ${mainFontSize}px ${fontStack}`;
    ctx.textAlign = textAlign;
    ctx.textBaseline = 'top';

    const wrappedMain = wrapLines(ctx, item.text, maxTextW);
    for (const line of wrappedMain) {
      if (cursorY > maxFooterLimitY) break;
      ctx.fillText(line, anchorX, cursorY);
      cursorY += mainLineHeight;
    }

    if (options.showTranslation && item.translation && cursorY <= maxFooterLimitY) {
      ctx.fillStyle = subTextColor;
      ctx.font = `500 ${isSquare ? 24 : 28}px ${fontStack}`;
      const wrappedSub = wrapLines(ctx, item.translation, maxTextW);
      for (const sLine of wrappedSub) {
        if (cursorY > maxFooterLimitY) break;
        ctx.fillText(sLine, anchorX, cursorY - 4);
        cursorY += isSquare ? 34 : 40;
      }
    }
    cursorY += isSquare ? 12 : 18;
  }

  // ==================== 3. FOOTER META & REAL MELUNE CRESCENT WATERMARK ====================
  ctx.strokeStyle = isLight ? 'rgba(28, 27, 24, 0.14)' : 'rgba(255, 255, 255, 0.16)';
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(footerPad, footerY);
  ctx.lineTo(W - footerPad, footerY);
  ctx.stroke();

  const leftMaxW = showWatermark ? W - footerPad * 2 - 330 : W - footerPad * 2;
  ctx.textAlign = 'left';
  ctx.textBaseline = 'top';
  ctx.fillStyle = isLight ? '#1c1b18' : '#ffffff';
  ctx.font = `700 ${isSquare ? 28 : 33}px ${fontStack}`;
  ctx.fillText(truncateText(ctx, options.title, leftMaxW), footerPad, footerY + 28);

  ctx.fillStyle = isLight ? '#6f6b63' : 'rgba(255, 255, 255, 0.68)';
  ctx.font = `500 ${isSquare ? 21 : 24}px ${fontStack}`;
  const artistMeta =
    options.showDateStamp && activeTheme !== 'polaroid' && activeTheme !== 'cinema' && activeTheme !== 'ticket'
      ? `${options.artist} · ${dateStamp}`
      : options.artist;
  ctx.fillText(truncateText(ctx, artistMeta, leftMaxW), footerPad, footerY + (isSquare ? 68 : 78));

  if (showWatermark) {
    const badgeSize = isSquare ? 54 : 64;
    const badgeX = W - footerPad - badgeSize;
    const badgeY = footerY + (isSquare ? 30 : 38);
    drawMeluneBadge(ctx, badgeX, badgeY, badgeSize);

    ctx.textAlign = 'right';
    ctx.fillStyle = isLight ? '#1c1b18' : 'rgba(255, 255, 255, 0.92)';
    ctx.font = `700 ${isSquare ? 21 : 24}px ${fontStack}`;
    ctx.fillText(options.brandName, badgeX - 16, badgeY + 6);

    ctx.fillStyle = isLight ? '#8b857b' : 'rgba(255, 255, 255, 0.56)';
    ctx.font = `500 ${isSquare ? 15 : 17}px ${fontStack}`;
    ctx.fillText(truncateText(ctx, options.brandSlogan, 310), badgeX - 16, badgeY + (isSquare ? 34 : 40));
  }

  ctx.restore();
}

export async function renderLyricPosterToDataUrl(options: PosterRenderOptions): Promise<string> {
  const canvas = document.createElement('canvas');
  await renderLyricPosterToCanvas(canvas, options);
  return canvas.toDataURL('image/png');
}
