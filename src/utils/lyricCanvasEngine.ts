import type { LyricLine } from '@/types/music';
import type {
  LyricAlignMode,
  LyricFontFamily,
  LyricFontSize,
  LyricHighlightColor,
  LyricLineSpacing,
  LyricRenderMode,
} from '@/stores/settings';

export interface CanvasLyricToken {
  text: string;
  x: number;
  width: number;
  startMs: number;
  durationMs: number;
}

export interface CanvasWrappedRow {
  text: string;
  x: number;
  y: number; // relative to line top
  width: number;
  lineHeight: number;
  tokens: CanvasLyricToken[];
}

export interface CanvasLyricLineLayout {
  index: number;
  startMs: number;
  y: number;
  height: number;
  centerY: number;
  mainRows: CanvasWrappedRow[];
  romaRows: CanvasWrappedRow[];
  transRows: CanvasWrappedRow[];
  hasWords: boolean;
  duetRight?: boolean;
}

export interface CanvasLyricMetrics {
  mainFontSize: number;
  mainLineHeight: number;
  mainFont: string;
  romaFontSize: number;
  romaLineHeight: number;
  romaFont: string;
  romaGap: number;
  transFontSize: number;
  transLineHeight: number;
  transFont: string;
  transGap: number;
  lineGap: number;
  padX: number;
  topPadding: number;
  bottomPadding: number;
  anchorRatio: number;
}

export interface CanvasLyricDocumentLayout {
  lines: CanvasLyricLineLayout[];
  totalHeight: number;
  metrics: CanvasLyricMetrics;
}

export type TextWidthMeasurer = (text: string, font: string) => number;

const SYSTEM_FONT_FAMILY =
  '-apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "HarmonyOS Sans SC", "MiSans", "Noto Sans CJK SC", "Noto Sans SC", sans-serif';

const LYRIC_FONT_STACKS: Record<LyricFontFamily, string> = {
  system: SYSTEM_FONT_FAMILY,
  pingfang: '"SF Pro Display", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei UI", sans-serif',
  'source-han': '"Noto Sans CJK SC", "Source Han Sans SC", "Microsoft YaHei UI", sans-serif',
  lxgw: '"LXGW WenKai", "Kaiti SC", "STKaiti", "Songti SC", Georgia, serif',
};

export function resolveLyricFontStack(family: LyricFontFamily = 'system'): string {
  return LYRIC_FONT_STACKS[family] || SYSTEM_FONT_FAMILY;
}

export function resolveLyricHighlightRgb(
  color: LyricHighlightColor = 'white',
  theme: 'dark' | 'light' = 'dark',
  accentHex?: string,
): string {
  const isLight = theme === 'light';
  if (color === 'gold') return isLight ? '180, 118, 0' : '255, 214, 10';
  if (color === 'cyan') return isLight ? '8, 145, 178' : '100, 210, 255';
  if (color === 'accent') {
    const clean = String(accentHex || '').trim().replace(/^#/, '');
    if (/^[0-9a-fA-F]{6}$/.test(clean)) {
      const r = parseInt(clean.slice(0, 2), 16);
      const g = parseInt(clean.slice(2, 4), 16);
      const b = parseInt(clean.slice(4, 6), 16);
      return `${r}, ${g}, ${b}`;
    }
    return isLight ? '52, 86, 190' : '125, 174, 255';
  }
  return isLight ? '15, 23, 42' : '255, 255, 255';
}

export function resolveCanvasLyricMetrics(options: {
  fontSize: LyricFontSize;
  fontFamily?: LyricFontFamily;
  lineSpacing?: LyricLineSpacing;
  compact?: boolean;
  centered?: boolean;
  viewportHeight: number;
  renderMode?: LyricRenderMode;
}): CanvasLyricMetrics {
  const vh = Math.max(240, options.viewportHeight || 640);
  const fontStack = resolveLyricFontStack(options.fontFamily);
  const spacingMode = options.lineSpacing || 'normal';
  const gapMult = spacingMode === 'compact' ? 0.72 : spacingMode === 'relaxed' ? 1.42 : 1;
  const lineHeightRatio = spacingMode === 'compact' ? 1.24 : spacingMode === 'relaxed' ? 1.44 : 1.32;
  let mainFontSize = 25;
  let transFontSize = 14.5;

  if (options.compact) {
    mainFontSize = options.fontSize === 'xlarge' ? 25 : options.fontSize === 'large' ? 22.5 : 20;
    transFontSize = options.fontSize === 'xlarge' ? 14 : options.fontSize === 'large' ? 13.5 : 12.5;
  } else if (options.centered) {
    const base = Math.max(22, Math.min(34, Math.round(vh * 0.058)));
    mainFontSize = options.fontSize === 'xlarge' ? base + 4 : options.fontSize === 'large' ? base + 2 : base;
    transFontSize = Math.max(13, Math.round(mainFontSize * 0.56));
  } else {
    mainFontSize = options.fontSize === 'xlarge' ? 32 : options.fontSize === 'large' ? 28 : 24.5;
    transFontSize = options.fontSize === 'xlarge' ? 17 : options.fontSize === 'large' ? 15.5 : 14;
  }

  const mainLineHeight = Math.round(mainFontSize * lineHeightRatio);
  const romaFontSize = Math.max(11.5, Math.round((transFontSize - 1) * 10) / 10);
  const romaLineHeight = Math.round(romaFontSize * 1.38);
  const transLineHeight = Math.round(transFontSize * 1.42);
  const lineGap = Math.round((options.compact ? 20 : 28) * gapMult);
  const padX = options.compact ? (options.centered ? 20 : 18) : options.centered ? 32 : 26;
  const anchorRatio = options.compact && options.centered ? 0.44 : options.centered ? 0.42 : options.compact ? 0.38 : 0.32;

  return {
    mainFontSize,
    mainLineHeight,
    mainFont: `700 ${mainFontSize}px ${fontStack}`,
    romaFontSize,
    romaLineHeight,
    romaFont: `500 ${romaFontSize}px ${fontStack}`,
    romaGap: 4,
    transFontSize,
    transLineHeight,
    transFont: `500 ${transFontSize}px ${fontStack}`,
    transGap: 6,
    lineGap,
    padX,
    topPadding: Math.round(vh * anchorRatio),
    bottomPadding: Math.round(vh * 0.52),
    anchorRatio,
  };
}

function tokenizePlainText(text: string): string[] {
  if (!text) return [];
  return text.match(/[A-Za-z0-9'’-]+|\s+|./gu) || [text];
}

const DUET_RIGHT_PREFIX_RE = /^(?:女\s*[:：]|B\s*[:：]|\[v2\]|和声\s*[:：]|合声\s*[:：]|Vocal\s*2\s*[:：])/i;

/**
 * Detects whether a lyric line belongs to the secondary duet vocal part (right-aligned in Apple Music / Coda).
 */
export function detectDuetVoiceSide(text: string): 'left' | 'right' {
  return DUET_RIGHT_PREFIX_RE.test(String(text || '').trim()) ? 'right' : 'left';
}

function wrapTokensToRows(
  rawTokens: Array<{ text: string; startMs: number; durationMs: number }>,
  maxWidth: number,
  font: string,
  lineHeight: number,
  padX: number,
  centered: boolean,
  viewportWidth: number,
  measure: TextWidthMeasurer,
  rightAligned = false,
): CanvasWrappedRow[] {
  const safeMaxW = Math.max(80, maxWidth);
  const rows: Array<{ tokens: Array<{ text: string; width: number; startMs: number; durationMs: number }>; width: number }> = [];
  let curTokens: Array<{ text: string; width: number; startMs: number; durationMs: number }> = [];
  let curWidth = 0;

  const flushRow = () => {
    if (!curTokens.length) return;
    // Trim trailing whitespace width on wrapped line ends
    while (curTokens.length > 1 && /^\s+$/.test(curTokens[curTokens.length - 1].text)) {
      const popped = curTokens.pop()!;
      curWidth = Math.max(0, curWidth - popped.width);
    }
    rows.push({ tokens: curTokens, width: curWidth });
    curTokens = [];
    curWidth = 0;
  };

  for (const tok of rawTokens) {
    if (!tok.text) continue;
    const isSpace = /^\s+$/.test(tok.text);
    if (isSpace && curTokens.length === 0) continue;

    const tokW = measure(tok.text, font);

    // If a single token itself exceeds maxWidth, split by character proportionally
    if (tokW > safeMaxW && tok.text.length > 1) {
      if (curTokens.length > 0) flushRow();
      const chars = Array.from(tok.text);
      const perCharDur = tok.durationMs / Math.max(1, chars.length);
      for (let ci = 0; ci < chars.length; ci += 1) {
        const ch = chars[ci];
        const cw = measure(ch, font);
        if (curWidth + cw > safeMaxW && curTokens.length > 0) {
          flushRow();
        }
        curTokens.push({
          text: ch,
          width: cw,
          startMs: tok.startMs + Math.round(ci * perCharDur),
          durationMs: Math.max(1, Math.round(perCharDur)),
        });
        curWidth += cw;
      }
      continue;
    }

    if (curWidth + tokW > safeMaxW && curTokens.length > 0) {
      flushRow();
      if (isSpace) continue;
    }

    curTokens.push({
      text: tok.text,
      width: tokW,
      startMs: tok.startMs,
      durationMs: tok.durationMs,
    });
    curWidth += tokW;
  }

  flushRow();

  return rows.map((r, rIdx) => {
    const startX = centered
      ? Math.max(padX, (viewportWidth - r.width) / 2)
      : rightAligned
        ? Math.max(padX, viewportWidth - padX - r.width)
        : padX;
    let cursorX = startX;
    const positioned: CanvasLyricToken[] = r.tokens.map((t) => {
      const item: CanvasLyricToken = {
        text: t.text,
        x: cursorX,
        width: t.width,
        startMs: t.startMs,
        durationMs: t.durationMs,
      };
      cursorX += t.width;
      return item;
    });
    return {
      text: positioned.map((t) => t.text).join(''),
      x: startX,
      y: rIdx * lineHeight,
      width: r.width,
      lineHeight,
      tokens: positioned,
    };
  });
}

export function layoutLyricLines(
  lines: readonly LyricLine[],
  options: {
    viewportWidth: number;
    viewportHeight: number;
    fontSize: LyricFontSize;
    fontFamily?: LyricFontFamily;
    lineSpacing?: LyricLineSpacing;
    align?: LyricAlignMode;
    showTranslation: boolean;
    showRomanization?: boolean;
    compact?: boolean;
    centered?: boolean;
    renderMode?: LyricRenderMode;
  },
  measure: TextWidthMeasurer,
): CanvasLyricDocumentLayout {
  const effectiveCentered =
    options.align === 'center' ? true : options.align === 'left' ? false : Boolean(options.centered);
  // Keep font metrics governed strictly by stage geometry (`options.centered` = landscape/TV stage),
  // NEVER by horizontal text alignment (`align: 'center'`) — prevents mobile portrait centered lyrics
  // from ballooning when bottom controls auto-hide and viewportHeight grows after 5s idle (Issue #54).
  const metrics = resolveCanvasLyricMetrics(options);
  const maxWidth = Math.max(100, options.viewportWidth - metrics.padX * 2);
  const centered = effectiveCentered;
  const laidOut: CanvasLyricLineLayout[] = [];
  let cursorY = metrics.topPadding;

  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    const duetRight = !centered && detectDuetVoiceSide(line.text) === 'right';
    const hasWords = Boolean(line.words && line.words.length > 0);
    const mainRawTokens = hasWords
      ? line.words!.map((w) => ({ text: w.text, startMs: w.startMs, durationMs: w.durationMs }))
      : tokenizePlainText(line.text).map((text) => ({ text, startMs: line.startMs, durationMs: 0 }));

    const mainRows = wrapTokensToRows(
      mainRawTokens,
      maxWidth,
      metrics.mainFont,
      metrics.mainLineHeight,
      metrics.padX,
      centered,
      options.viewportWidth,
      measure,
      duetRight,
    );

    const mainHeight = Math.max(metrics.mainLineHeight, mainRows.length * metrics.mainLineHeight);
    let romaRows: CanvasWrappedRow[] = [];
    let romaHeight = 0;

    if (options.showRomanization !== false && line.romanization?.trim()) {
      const romaTokens = tokenizePlainText(line.romanization.trim()).map((text) => ({
        text,
        startMs: line.startMs,
        durationMs: 0,
      }));
      romaRows = wrapTokensToRows(
        romaTokens,
        maxWidth,
        metrics.romaFont,
        metrics.romaLineHeight,
        metrics.padX,
        centered,
        options.viewportWidth,
        measure,
        duetRight,
      );
      romaHeight = romaRows.length > 0 ? metrics.romaGap + romaRows.length * metrics.romaLineHeight : 0;
    }

    let transRows: CanvasWrappedRow[] = [];
    let transHeight = 0;

    if (options.showTranslation && line.translation?.trim()) {
      const transTokens = tokenizePlainText(line.translation.trim()).map((text) => ({
        text,
        startMs: line.startMs,
        durationMs: 0,
      }));
      transRows = wrapTokensToRows(
        transTokens,
        maxWidth,
        metrics.transFont,
        metrics.transLineHeight,
        metrics.padX,
        centered,
        options.viewportWidth,
        measure,
        duetRight,
      );
      transHeight = transRows.length > 0 ? metrics.transGap + transRows.length * metrics.transLineHeight : 0;
    }

    const totalLineHeight = mainHeight + romaHeight + transHeight;
    laidOut.push({
      index: i,
      startMs: line.startMs,
      y: cursorY,
      height: totalLineHeight,
      centerY: cursorY + mainHeight * 0.5,
      mainRows,
      romaRows,
      transRows,
      hasWords,
      duetRight,
    });

    cursorY += totalLineHeight + metrics.lineGap;
  }

  return {
    lines: laidOut,
    totalHeight: cursorY + metrics.bottomPadding,
    metrics,
  };
}

/**
 * Computes the horizontal lit pixel width from `row.x` for smooth left-to-right karaoke fill.
 */
export function computeRowKaraokeSweepWidth(row: CanvasWrappedRow, nowMs: number): number {
  if (!row.tokens.length) return 0;
  let litEnd = row.x;
  for (let i = 0; i < row.tokens.length; i += 1) {
    const tok = row.tokens[i];
    const dur = Math.max(1, tok.durationMs);
    if (nowMs >= tok.startMs + dur) {
      litEnd = tok.x + tok.width;
    } else if (nowMs > tok.startMs) {
      const progress = Math.max(0, Math.min(1, (nowMs - tok.startMs) / dur));
      litEnd = tok.x + tok.width * progress;
      break;
    } else {
      break;
    }
  }
  return Math.max(0, Math.min(row.width, litEnd - row.x));
}

export function getTargetLineAlpha(
  index: number,
  activeIndex: number,
  userScrolling: boolean,
): number {
  if (index === activeIndex) return 1;
  if (userScrolling) return 0.72;
  const diff = Math.abs(index - activeIndex);
  if (diff === 1) return 0.48;
  if (diff === 2) return 0.28;
  return 0.16;
}

/**
 * Smoothly converges per-line opacities so line transitions NEVER produce a 1-frame dark flash.
 * Returns `true` if any line opacity is still converging.
 */
export function stepLineAlphas(
  alphas: Float32Array,
  activeIndex: number,
  userScrolling: boolean,
  dtSec: number,
  snap = false,
): boolean {
  const blend = snap ? 1 : 1 - Math.exp(-10.5 * Math.max(0.001, Math.min(0.05, dtSec)));
  let moving = false;
  for (let i = 0; i < alphas.length; i += 1) {
    const target = getTargetLineAlpha(i, activeIndex, userScrolling);
    const cur = alphas[i];
    const diff = target - cur;
    if (snap || Math.abs(diff) < 0.004) {
      alphas[i] = target;
    } else {
      alphas[i] = cur + diff * blend;
      moving = true;
    }
  }
  return moving;
}

/**
 * Hit-tests a document-space Y coordinate (`tapY + scrollY`) against laid-out lyric lines.
 */
export function hitTestLyricLine(
  doc: CanvasLyricDocumentLayout,
  docY: number,
  hitPaddingY = 14,
): CanvasLyricLineLayout | null {
  for (let i = 0; i < doc.lines.length; i += 1) {
    const line = doc.lines[i];
    if (docY >= line.y - hitPaddingY && docY <= line.y + line.height + hitPaddingY) {
      return line;
    }
  }
  return null;
}

export function computeDesiredScrollY(
  doc: CanvasLyricDocumentLayout,
  activeIndex: number,
  viewportHeight: number,
): number {
  const maxScroll = Math.max(0, doc.totalHeight - viewportHeight);
  if (activeIndex < 0 || activeIndex >= doc.lines.length) {
    return 0;
  }
  const line = doc.lines[activeIndex];
  const anchorY = viewportHeight * doc.metrics.anchorRatio;
  return Math.max(0, Math.min(maxScroll, line.y - anchorY));
}

export interface CanvasRenderParams {
  ctx: CanvasRenderingContext2D;
  doc: CanvasLyricDocumentLayout;
  viewportWidth: number;
  viewportHeight: number;
  scrollY: number;
  activeIndex: number;
  hoverIndex?: number;
  theme?: 'dark' | 'light';
  userScrolling?: boolean;
  nowMs: number;
  alphas: Float32Array;
  renderMode: LyricRenderMode;
  highlightColor?: LyricHighlightColor;
  accentHex?: string;
  edgeMaskGradient?: CanvasGradient | null;
  depthBlur?: boolean;
  /** Elapsed milliseconds since the active lyric line changed (drives Coda cascade wave settle). */
  lineTransitionElapsedMs?: number;
  /** Direction of line change (+1 forward, -1 backward). */
  lineTransitionDir?: number;
  /** Enables subtle word-level lift & soft glow on sustained long-tone syllables (>=650ms). */
  longToneEmphasis?: boolean;
}

/**
 * Subtle long-tone luminous glow envelope for sustained karaoke syllables (>= 650ms).
 * Vertical displacement is strictly 0px (`liftPx: 0`) so characters are always rendered at
 * one exact pixel position — physically preventing double-image vertical ghosting.
 */
export function computeWordLongToneLiftAndGlow(
  token: Pick<CanvasLyricToken, 'startMs' | 'durationMs'>,
  nowMs: number,
): { liftPx: number; glowAlpha: number } {
  const dur = Number(token.durationMs || 0);
  if (dur < 650) return { liftPx: 0, glowAlpha: 0 };
  const elapsed = nowMs - token.startMs;
  if (elapsed <= 0 || elapsed >= dur + 220) return { liftPx: 0, glowAlpha: 0 };
  const p = Math.max(0, Math.min(1, elapsed / dur));
  const sustainWave = elapsed <= dur ? Math.sin(Math.min(1, p) * Math.PI) : Math.max(0, 1 - (elapsed - dur) / 220) * 0.25;
  const strength = Math.min(1, (dur - 500) / 900);
  return {
    liftPx: 0,
    glowAlpha: Number((0.42 * sustainWave * strength).toFixed(3)),
  };
}

/**
 * Coda AppleMusicLyricsColumn-inspired staggered spring cascade offset (px) on line transitions.
 * Lines further from the active line lag slightly (~18ms per step) creating a liquid ripple wave.
 */
export function computeCascadeLineOffsetPx(
  lineIndex: number,
  activeIndex: number,
  elapsedMs: number,
  direction = 1,
): number {
  if (activeIndex < 0 || !Number.isFinite(elapsedMs) || elapsedMs < 0 || elapsedMs > 560) return 0;
  const dist = Math.min(6, Math.abs(lineIndex - activeIndex));
  if (dist === 0) return 0;
  const delayMs = dist * 18;
  const localMs = elapsedMs - delayMs;
  if (localMs <= 0) {
    return Number((direction * Math.min(11, dist * 2.1)).toFixed(2));
  }
  const t = Math.min(1, localMs / 340);
  // Critically damped ease-out cubic
  const remain = Math.pow(1 - t, 3);
  return Number((direction * Math.min(11, dist * 2.1) * remain).toFixed(2));
}

/**
 * Coda-inspired silky progressive depth-of-field blur (px) by line distance from activeIndex.
 * Active line is strictly 0px razor-sharp; inactive lines gently melt into the luminous fluid
 * cover mist, and snap cleanly to 0px whenever the user manually scrolls or hovers.
 */
export function computeLineDepthBlurPx(
  index: number,
  activeIndex: number,
  userScrolling = false,
  isHovered = false,
): number {
  if (userScrolling || isHovered || activeIndex < 0) return 0;
  const dist = Math.abs(index - activeIndex);
  if (dist === 0) return 0;
  if (dist === 1) return 1.1;
  if (dist === 2) return 2.3;
  return 3.5;
}

function formatLyricTimestamp(ms: number): string {
  const sec = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(sec / 60)}:${String(sec % 60).padStart(2, '0')}`;
}

function drawRoundedRectPath(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
): void {
  const radius = Math.min(r, w * 0.5, h * 0.5);
  ctx.beginPath();
  ctx.moveTo(x + radius, y);
  ctx.lineTo(x + w - radius, y);
  ctx.quadraticCurveTo(x + w, y, x + w, y + radius);
  ctx.lineTo(x + w, y + h - radius);
  ctx.quadraticCurveTo(x + w, y + h, x + w - radius, y + h);
  ctx.lineTo(x + radius, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - radius);
  ctx.lineTo(x, y + radius);
  ctx.quadraticCurveTo(x, y, x + radius, y);
  ctx.closePath();
}

/**
 * Single-pass hardware 2D Canvas lyric renderer:
 * - Zero DOM mutations per frame, zero CSS scale glyph re-rasterization, zero Skia layer thrash.
 * - True left-to-right horizontal clip sweep for KRC word-by-word karaoke.
 * - Supports both dark (immersion/OLED) and light (Apple macOS frosted glass) ink themes + desktop hover timestamp pill.
 * - Built-in soft vertical fade edges via single destination-in pass.
 */
export function renderLyricCanvas(params: CanvasRenderParams): void {
  const {
    ctx,
    doc,
    viewportWidth,
    viewportHeight,
    scrollY,
    activeIndex,
    hoverIndex = -1,
    theme = 'dark',
    nowMs,
    alphas,
    renderMode,
    highlightColor = 'white',
    accentHex,
  } = params;
  ctx.clearRect(0, 0, viewportWidth, viewportHeight);
  if (!doc.lines.length) return;

  const isLight = theme === 'light';
  const inkRgb = isLight ? '15, 23, 42' : '255, 255, 255';
  const activeInkRgb = resolveLyricHighlightRgb(highlightColor, theme, accentHex);
  const transRgb = isLight ? '51, 65, 85' : '255, 255, 255';

  const { metrics } = doc;
  ctx.textBaseline = 'top';
  ctx.textAlign = 'left';

  const cullTop = scrollY - 96;
  const cullBottom = scrollY + viewportHeight + 96;

  for (let i = 0; i < doc.lines.length; i += 1) {
    const line = doc.lines[i];
    if (line.y + line.height < cullTop) continue;
    if (line.y > cullBottom) break;

    const cascadeY =
      !params.userScrolling && typeof params.lineTransitionElapsedMs === 'number'
        ? computeCascadeLineOffsetPx(
            i,
            activeIndex,
            params.lineTransitionElapsedMs,
            params.lineTransitionDir || 1,
          )
        : 0;
    const screenY = line.y - scrollY + cascadeY;
    const isActive = i === activeIndex;
    const isHovered = i === hoverIndex;
    const rawAlpha = i < alphas.length ? alphas[i] : getTargetLineAlpha(i, activeIndex, false);
    const baseAlpha = isHovered ? Math.max(rawAlpha, 0.88) : isLight ? Math.max(0.28, rawAlpha) : rawAlpha;
    const useKaraoke = renderMode === 'karaoke' && isActive && line.hasWords;
    const depthBlurPx =
      params.depthBlur !== false
        ? computeLineDepthBlurPx(i, activeIndex, Boolean(params.userScrolling), isHovered)
        : 0;
    const applyBlur = depthBlurPx > 0.05 && typeof ctx.filter === 'string';
    if (applyBlur) {
      ctx.save();
      ctx.filter = `blur(${depthBlurPx.toFixed(2)}px)`;
    }

    // Subtle Apple macOS hover highlight pill + seek timestamp hint
    if (isHovered) {
      const boxPadX = Math.max(8, metrics.padX - 10);
      const boxY = screenY - 7;
      const boxW = Math.max(40, viewportWidth - boxPadX * 2);
      const boxH = line.height + 14;
      ctx.save();
      drawRoundedRectPath(ctx, boxPadX, boxY, boxW, boxH, 12);
      ctx.fillStyle = isLight ? 'rgba(15, 23, 42, 0.055)' : 'rgba(255, 255, 255, 0.09)';
      ctx.fill();

      const stamp = formatLyricTimestamp(line.startMs);
      ctx.font = `600 10.5px ${SYSTEM_FONT_FAMILY}`;
      const stampW = ctx.measureText(stamp).width;
      const pillW = stampW + 12;
      const pillH = 18;
      const pillX = boxPadX + boxW - pillW - 8;
      const pillY = boxY + 8;
      drawRoundedRectPath(ctx, pillX, pillY, pillW, pillH, 9);
      ctx.fillStyle = isLight ? 'rgba(52, 86, 190, 0.12)' : 'rgba(255, 255, 255, 0.16)';
      ctx.fill();
      ctx.fillStyle = isLight ? 'rgba(37, 70, 178, 0.95)' : 'rgba(255, 255, 255, 0.92)';
      ctx.fillText(stamp, pillX + 6, pillY + 3.5);
      ctx.restore();
    }

    ctx.font = metrics.mainFont;

    if (useKaraoke) {
      // Pass 1: Soft translucent base text for unsung syllables
      const unsungAlpha = Math.max(0.28, baseAlpha * 0.36);
      ctx.fillStyle = `rgba(${inkRgb}, ${unsungAlpha.toFixed(3)})`;
      for (let r = 0; r < line.mainRows.length; r += 1) {
        const row = line.mainRows[r];
        ctx.fillText(row.text, row.x, screenY + row.y);
      }

      // Pass 2: Pure crisp left-to-right clipped sweep per wrapped row — zero extra text pass so every
      // glyph renders at ONE exact pixel position (100% physically impossible to vertically ghost).
      const enableLongTone = params.longToneEmphasis !== false && !isLight;
      ctx.fillStyle = `rgba(${activeInkRgb}, ${Math.min(1, baseAlpha).toFixed(3)})`;
      for (let r = 0; r < line.mainRows.length; r += 1) {
        const row = line.mainRows[r];
        const sweepW = computeRowKaraokeSweepWidth(row, nowMs);
        if (sweepW <= 0.25) continue;

        let rowGlowAlpha = 0;
        if (enableLongTone) {
          for (let ti = 0; ti < row.tokens.length; ti += 1) {
            const tok = row.tokens[ti];
            if (tok.durationMs < 650) continue;
            const lt = computeWordLongToneLiftAndGlow(tok, nowMs);
            if (lt.glowAlpha > rowGlowAlpha) rowGlowAlpha = lt.glowAlpha;
          }
        }

        const hasGlow = rowGlowAlpha > 0.02;
        if (sweepW >= row.width - 0.25) {
          ctx.save();
          if (hasGlow) {
            ctx.shadowColor = `rgba(${activeInkRgb}, ${(rowGlowAlpha * 0.85).toFixed(3)})`;
            ctx.shadowBlur = 10;
          } else if (!isLight) {
            ctx.shadowColor = 'rgba(0, 0, 0, 0.24)';
            ctx.shadowBlur = 8;
          }
          ctx.shadowOffsetX = 0;
          ctx.shadowOffsetY = 0;
          ctx.fillText(row.text, row.x, screenY + row.y);
          ctx.restore();
        } else {
          ctx.save();
          ctx.beginPath();
          ctx.rect(row.x - 1, screenY + row.y - 4, sweepW + 1, row.lineHeight + 8);
          ctx.clip();
          if (hasGlow) {
            ctx.shadowColor = `rgba(${activeInkRgb}, ${(rowGlowAlpha * 0.85).toFixed(3)})`;
            ctx.shadowBlur = 10;
          } else if (!isLight) {
            ctx.shadowColor = 'rgba(0, 0, 0, 0.22)';
            ctx.shadowBlur = 7;
          }
          ctx.shadowOffsetX = 0;
          ctx.shadowOffsetY = 0;
          ctx.fillText(row.text, row.x, screenY + row.y);
          ctx.restore();
        }
      }
    } else {
      ctx.save();
      if (isActive && !isLight) {
        ctx.shadowColor = 'rgba(0, 0, 0, 0.24)';
        ctx.shadowBlur = 8;
        ctx.shadowOffsetX = 0;
        ctx.shadowOffsetY = 0;
      }
      ctx.fillStyle = `rgba(${isActive ? activeInkRgb : inkRgb}, ${baseAlpha.toFixed(3)})`;
      for (let r = 0; r < line.mainRows.length; r += 1) {
        const row = line.mainRows[r];
        ctx.fillText(row.text, row.x, screenY + row.y);
      }
      ctx.restore();
    }

    const mainHeightPx = Math.max(metrics.mainLineHeight, line.mainRows.length * metrics.mainLineHeight);
    let secondaryOffsetY = mainHeightPx;

    if (line.romaRows.length > 0) {
      secondaryOffsetY += metrics.romaGap;
      const romaAlpha = Math.max(isLight ? 0.22 : 0.10, baseAlpha * (isActive ? 0.68 : 0.56));
      ctx.font = metrics.romaFont;
      ctx.fillStyle = `rgba(${transRgb}, ${romaAlpha.toFixed(3)})`;
      for (let r = 0; r < line.romaRows.length; r += 1) {
        const row = line.romaRows[r];
        ctx.fillText(row.text, row.x, screenY + secondaryOffsetY + row.y);
      }
      secondaryOffsetY += line.romaRows.length * metrics.romaLineHeight;
    }

    if (line.transRows.length > 0) {
      secondaryOffsetY += metrics.transGap;
      const transAlpha = Math.max(isLight ? 0.24 : 0.10, baseAlpha * (isActive ? 0.78 : 0.72));
      ctx.font = metrics.transFont;
      ctx.fillStyle = `rgba(${transRgb}, ${transAlpha.toFixed(3)})`;
      for (let r = 0; r < line.transRows.length; r += 1) {
        const row = line.transRows[r];
        ctx.fillText(row.text, row.x, screenY + secondaryOffsetY + row.y);
      }
    }
    if (applyBlur) {
      ctx.filter = 'none';
      ctx.restore();
    }
  }

  // Soft Apple Music top/bottom feathered fade right inside the single Canvas (zero CSS mask flicker!)
  if (params.edgeMaskGradient) {
    ctx.save();
    ctx.globalCompositeOperation = 'destination-in';
    ctx.fillStyle = params.edgeMaskGradient;
    ctx.fillRect(0, 0, viewportWidth, viewportHeight);
    ctx.restore();
  }
}
