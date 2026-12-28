<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore, type LyricRenderMode } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { formatLyricLineForCopy } from '@/services/playback/multiLyricSources';
import { advanceMonotonicLyricTime, findActiveLyricIndex } from '@/utils/lyricClock';
import { filterLyricCreditLines } from '@/utils/lyricCreditFilter';
import {
  computeCascadeLineOffsetPx,
  computeDesiredScrollY,
  computeEdgeFadeAlpha,
  computeWordLongToneLiftAndGlow,
  getTargetLineAlpha,
  hitTestLyricLine,
  resolveCanvasLyricMetrics,
  resolveLyricFontStack,
  resolveLyricHighlightRgb,
  stepLineAlphas,
  type CanvasLyricDocumentLayout,
  type CanvasLyricLineLayout,
} from '@/utils/lyricCanvasEngine';

const props = withDefaults(
  defineProps<{
    active: boolean;
    centered?: boolean;
    compact?: boolean;
    theme?: 'dark' | 'light';
  }>(),
  {
    centered: false,
    compact: false,
    theme: 'dark',
  },
);

const emit = defineEmits<{
  userScroll: [direction: 'up' | 'down'];
  tapBlank: [];
  lineSeek: [];
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const ui = useUiStore();
const { t } = useI18n();

const displayedLines = computed(() =>
  filterLyricCreditLines(player.lyrics.lines, settings.filterLyricCredits),
);

// Issue #85: Long-press (mobile) / Right-click (desktop) lyric line copy & action menu
const lineMenu = ref<{
  open: boolean;
  index: number;
  x: number;
  y: number;
  text: string;
  hasBilingual: boolean;
  startMs: number;
}>({
  open: false,
  index: -1,
  x: 0,
  y: 0,
  text: '',
  hasBilingual: false,
  startMs: 0,
});
let longPressTimer: ReturnType<typeof setTimeout> | null = null;
let suppressNextTapAfterLongPress = false;
let lineTransitionAt = 0;
let lineTransitionDir = 1;

function clearLongPressTimer() {
  if (longPressTimer) {
    clearTimeout(longPressTimer);
    longPressTimer = null;
  }
}

function closeLineMenu() {
  lineMenu.value.open = false;
}

function openLineMenuAt(clientX: number, clientY: number) {
  const host = viewportRef.value;
  if (!host || !docLayout) return;
  const rect = host.getBoundingClientRect();
  const localY = clientY - rect.top;
  const hit = hitTestLyricLine(docLayout, localY + scrollY, 16);
  if (!hit) return;
  const line = displayedLines.value[hit.index];
  if (!line || !line.text?.trim()) return;
  echoSystem.haptic('medium');
  const menuW = 208;
  const menuH = 160;
  const vw = typeof window !== 'undefined' ? window.innerWidth : 400;
  const vh = typeof window !== 'undefined' ? window.innerHeight : 700;
  const x = Math.max(12, Math.min(vw - menuW - 12, clientX - menuW * 0.5));
  const y = Math.max(12, Math.min(vh - menuH - 12, clientY - menuH - 12 > 16 ? clientY - menuH - 12 : clientY + 12));
  lineMenu.value = {
    open: true,
    index: hit.index,
    x,
    y,
    text: line.text.trim(),
    hasBilingual: Boolean(line.translation?.trim() || line.romanization?.trim()),
    startMs: line.startMs,
  };
}

async function copySelectedLyricLine(includeBilingual: boolean) {
  const line = displayedLines.value[lineMenu.value.index];
  closeLineMenu();
  if (!line) return;
  const text = formatLyricLineForCopy(line, includeBilingual);
  if (!text) return;
  try {
    if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
    } else if (typeof document !== 'undefined') {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      document.body.removeChild(ta);
    }
    echoSystem.haptic('success');
    ui.showToast(includeBilingual ? t('lyrics.copiedBilingual') : t('lyrics.copiedLine'));
  } catch {
    ui.showToast(t('common.copyFailed'));
  }
}

function seekFromLineMenu() {
  const idx = lineMenu.value.index;
  const startMs = lineMenu.value.startMs;
  closeLineMenu();
  if (idx >= 0) seekToLyricLine(idx, startMs);
}

function openPosterFromLineMenu() {
  closeLineMenu();
  if (player.currentSong) {
    ui.lyricPosterSong = player.currentSong;
  }
}

function onCanvasContextMenu(e: MouseEvent) {
  e.preventDefault();
  e.stopPropagation();
  openLineMenuAt(e.clientX, e.clientY);
}

const effectiveRenderMode = computed<LyricRenderMode>(() =>
  settings.lyricRenderMode === 'line' ? 'line' : 'karaoke',
);

const effectiveCentered = computed(() =>
  settings.lyricAlign === 'center' ? true : settings.lyricAlign === 'left' ? false : Boolean(props.centered),
);

const currentTrackOffsetKey = computed(() => {
  const s = player.currentSong;
  return s ? (s.hash ? s.hash.toLowerCase() : s.id) : '';
});
const lyricOffsetMs = computed(() => settings.getLyricOffset(currentTrackOffsetKey.value));

function getRawShiftedTimeMs(): number {
  return Math.max(0, player.getInterpolatedTimeMs() + lyricOffsetMs.value);
}

// Pure GPU Compositor DOM Engine Refs (zero <canvas> -> physically immune to Android Skia FBO eviction!)
const viewportRef = ref<HTMLElement | null>(null);
const trackRef = ref<HTMLElement | null>(null);
const measuredViewportH = ref(640);

const lyricMetrics = computed(() =>
  resolveCanvasLyricMetrics({
    fontSize: settings.lyricFontSize,
    fontFamily: settings.lyricFontFamily,
    lineSpacing: settings.lyricLineSpacing,
    compact: props.compact,
    centered: props.centered,
    viewportHeight: measuredViewportH.value,
    renderMode: effectiveRenderMode.value,
  }),
);

const accentHex = computed(() =>
  settings.accentMode === 'classic-red'
    ? '#fa2d48'
    : settings.accentMode === 'apple-red'
      ? '#6b96ff'
      : props.theme === 'light'
        ? player.palette?.accentLight || '#3456be'
        : player.palette?.accentDark || '#7daeff',
);

const activeInkRgb = computed(() =>
  resolveLyricHighlightRgb(settings.lyricHighlightColor, props.theme, accentHex.value),
);

const trackStyleVars = computed(() => {
  const m = lyricMetrics.value;
  const isLight = props.theme === 'light';
  const inkRgb = isLight ? '15, 23, 42' : '255, 255, 255';
  const transRgb = isLight ? '51, 65, 85' : '255, 255, 255';
  return {
    '--krc-font-family': resolveLyricFontStack(settings.lyricFontFamily),
    '--krc-main-size': `${m.mainFontSize}px`,
    '--krc-main-lh': `${m.mainLineHeight}px`,
    '--krc-roma-size': `${m.romaFontSize}px`,
    '--krc-roma-lh': `${m.romaLineHeight}px`,
    '--krc-roma-gap': `${m.romaGap}px`,
    '--krc-trans-size': `${m.transFontSize}px`,
    '--krc-trans-lh': `${m.transLineHeight}px`,
    '--krc-trans-gap': `${m.transGap}px`,
    '--krc-line-gap': `${m.lineGap}px`,
    '--krc-pad-x': `${m.padX}px`,
    '--krc-pad-top': `${m.topPadding}px`,
    '--krc-pad-bottom': `${m.bottomPadding}px`,
    '--krc-ink': `rgb(${inkRgb})`,
    '--krc-unsung': `rgba(${inkRgb}, ${isLight ? '0.32' : '0.36'})`,
    '--krc-hi': `rgb(${activeInkRgb.value})`,
    '--krc-trans-ink': `rgb(${transRgb})`,
  } as Record<string, string>;
});

const trackRenderKey = computed(() => {
  const lines = displayedLines.value;
  const first = lines[0]?.text || '';
  const last = lines[lines.length - 1]?.text || '';
  return `${currentTrackOffsetKey.value}|${lines.length}|${first.slice(0, 16)}|${last.slice(0, 16)}|${effectiveRenderMode.value}`;
});

// Zero-Vue-Diff Direct-DOM Compositor State
let viewportW = 0;
let viewportH = 0;
let docLayout: CanvasLyricDocumentLayout | null = null;
let lineAlphas = new Float32Array(0);
let lineEls: HTMLElement[] = [];
let wordLitElsByLine: HTMLElement[][] = [];
let lastLineOpacity = new Float32Array(0);
let lastLineCascade = new Float32Array(0);
let lastWordClipRight = new Float32Array(0);
let lastWordGlowOn: Uint8Array = new Uint8Array(0);
let paintedActiveIndex = -2;
let paintedHoverIndex = -2;
let lastPaintedTrackY = Number.NaN;

let activeIndex = -1;
let hoverIndex = -1;
let lastTouchEndAt = 0;

// Desktop hover timestamp seek badge (never rendered on touch!)
const hoverPreview = ref<{ visible: boolean; topPx: number; timeLabel: string }>({
  visible: false,
  topPx: 0,
  timeLabel: '',
});

function formatHoverMs(ms: number): string {
  const s = Math.max(0, Math.floor((ms || 0) / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

function canUseHoverSeekPill(): boolean {
  if (settings.lyricSeekMode === 'off') return false;
  if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return false;
  return window.matchMedia('(hover: hover) and (pointer: fine)').matches;
}

function clearHoverPreview() {
  if (hoverPreview.value.visible) {
    hoverPreview.value = { visible: false, topPx: 0, timeLabel: '' };
  }
  if (hoverIndex !== -1) {
    hoverIndex = -1;
    drawNow();
  }
}

let displayTimeMs = -1;
let userScrolling = false;
let isTouching = false;
let scrollY = 0;

// 120Hz Critically-Damped Apple Music Fluid Spring Scroller + Inertial Momentum
const SPRING_OMEGA = 7.2;
let springActive = false;
let springTargetY = 0;
let springVelocity = 0;
let inertiaVelocity = 0; // px/sec after touch release
let alphasConverging = false;

const LOW_GPU_LYRIC_DRAW_INTERVAL_MS = 100;
let rafId = 0;
let lowGpuRafTimer: ReturnType<typeof setTimeout> | null = null;
let lastRafNow = 0;
let lastDomDrawAt = 0;
let scrollResumeTimer: ReturnType<typeof setTimeout> | null = null;
let resizeObserver: ResizeObserver | null = null;

// Touch tracking
let touchStartY = 0;
let touchStartX = 0;
let lastTouchY = 0;
let lastTouchTime = 0;
let didScrollGesture = false;
let lastEmittedScrollDir: 'up' | 'down' | null = null;
let scrollDirAnchorY = 0;

function getMaxScrollY(): number {
  if (!docLayout) return 0;
  return Math.max(0, docLayout.totalHeight - viewportH);
}

function clampScrollY(y: number): number {
  if (!Number.isFinite(y)) return 0;
  return Math.max(0, Math.min(getMaxScrollY(), y));
}

function sanitizeScrollState() {
  if (!Number.isFinite(scrollY)) scrollY = 0;
  if (!Number.isFinite(springTargetY)) springTargetY = scrollY;
  if (!Number.isFinite(springVelocity)) {
    springVelocity = 0;
    springActive = false;
  }
  if (!Number.isFinite(inertiaVelocity)) inertiaVelocity = 0;
}

function cancelMotion() {
  springActive = false;
  springVelocity = 0;
  inertiaVelocity = 0;
}

function resetWordSweepsForLine(idx: number) {
  const wordEls = wordLitElsByLine[idx];
  if (!wordEls || !wordEls.length) return;
  for (let i = 0; i < wordEls.length; i += 1) {
    const el = wordEls[i];
    el.style.setProperty('--kr', '100%');
    el.style.textShadow = '';
  }
}

function collectDomLinesAndMeasure(snapToActive = false) {
  const host = viewportRef.value;
  const track = trackRef.value;
  const lines = displayedLines.value;
  if (!host || !track || !lines.length) {
    docLayout = null;
    lineEls = [];
    wordLitElsByLine = [];
    return;
  }

  const rect = host.getBoundingClientRect();
  const nextW = Math.round(rect.width);
  const nextH = Math.round(rect.height);
  if (nextW < 20 || nextH < 20) return;

  viewportW = nextW;
  viewportH = nextH;
  if (Math.abs(measuredViewportH.value - nextH) > 4) {
    measuredViewportH.value = nextH;
  }

  const nodes = Array.from(track.querySelectorAll<HTMLElement>('[data-krc-line-idx]'));
  lineEls = nodes;
  wordLitElsByLine = nodes.map((el) => Array.from(el.querySelectorAll<HTMLElement>('.krc-word-lit')));

  const metrics = lyricMetrics.value;
  const laidOut: CanvasLyricLineLayout[] = [];
  for (let i = 0; i < nodes.length && i < lines.length; i += 1) {
    const el = nodes[i];
    const y = el.offsetTop;
    const height = Math.max(metrics.mainLineHeight, el.offsetHeight || metrics.mainLineHeight);
    laidOut.push({
      index: i,
      startMs: lines[i].startMs,
      y,
      height,
      centerY: y + height * 0.5,
      mainRows: [],
      romaRows: [],
      transRows: [],
      hasWords: Boolean(lines[i].words && lines[i].words!.length > 0),
      duetRight: false,
    });
  }

  const totalHeight = Math.max(
    track.scrollHeight || 0,
    laidOut.length > 0 ? laidOut[laidOut.length - 1].y + laidOut[laidOut.length - 1].height + metrics.bottomPadding : viewportH,
  );

  docLayout = {
    lines: laidOut,
    totalHeight,
    metrics,
  };

  if (lineAlphas.length !== lines.length) {
    lineAlphas = new Float32Array(lines.length);
  }
  if (lastLineOpacity.length !== lines.length) {
    lastLineOpacity = new Float32Array(lines.length).fill(-1);
    lastLineCascade = new Float32Array(lines.length).fill(Number.NaN);
  }
  if (lineAlphas.length > 0 && (snapToActive || !player.isPlaying)) {
    stepLineAlphas(lineAlphas, activeIndex, userScrolling, 0.016, true);
  }

  if (snapToActive && !userScrolling) {
    scrollY = computeDesiredScrollY(docLayout, activeIndex, viewportH);
    springTargetY = scrollY;
    cancelMotion();
  } else {
    scrollY = clampScrollY(scrollY);
  }

  // Force clean visual sync after layout measurement
  paintedActiveIndex = -2;
  paintedHoverIndex = -2;
  lastPaintedTrackY = Number.NaN;
  lastLineOpacity.fill(-1);
  lastLineCascade.fill(Number.NaN);
}

function drawNow() {
  const track = trackRef.value;
  if (!track || !docLayout || viewportW < 20 || viewportH < 20) return;
  if (lineEls.length !== docLayout.lines.length) {
    collectDomLinesAndMeasure(!userScrolling);
    if (!docLayout || !lineEls.length) return;
  }

  sanitizeScrollState();
  const safeScrollY = Number.isFinite(scrollY) ? scrollY : 0;
  const roundedY = Math.round(safeScrollY * 100) / 100;
  if (roundedY !== lastPaintedTrackY) {
    track.style.transform = `translate3d(0, ${(-roundedY).toFixed(2)}px, 0)`;
    lastPaintedTrackY = roundedY;
  }

  const nowPerf = typeof performance !== 'undefined' ? performance.now() : Date.now();
  lastDomDrawAt = nowPerf;
  const transitionElapsed = lineTransitionAt > 0 ? nowPerf - lineTransitionAt : 9999;
  const isLight = props.theme === 'light';
  const mode = effectiveRenderMode.value;

  // Toggle active / hover classes strictly on change (0 unnecessary classList churn!)
  if (paintedActiveIndex !== activeIndex) {
    if (paintedActiveIndex >= 0 && lineEls[paintedActiveIndex]) {
      lineEls[paintedActiveIndex].classList.remove('is-active');
      resetWordSweepsForLine(paintedActiveIndex);
    }
    if (activeIndex >= 0 && lineEls[activeIndex]) {
      lineEls[activeIndex].classList.add('is-active');
      const wordCount = wordLitElsByLine[activeIndex]?.length || 0;
      lastWordClipRight = new Float32Array(wordCount).fill(-1);
      lastWordGlowOn = new Uint8Array(wordCount);
    }
    paintedActiveIndex = activeIndex;
  }

  if (paintedHoverIndex !== hoverIndex) {
    if (paintedHoverIndex >= 0 && lineEls[paintedHoverIndex]) {
      lineEls[paintedHoverIndex].classList.remove('is-hovered');
    }
    if (hoverIndex >= 0 && lineEls[hoverIndex]) {
      lineEls[hoverIndex].classList.add('is-hovered');
    }
    paintedHoverIndex = hoverIndex;
  }

  const cullTop = safeScrollY - 140;
  const cullBottom = safeScrollY + viewportH + 140;
  const lines = docLayout.lines;

  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    const el = lineEls[i];
    if (!el) continue;

    if (line.y + line.height < cullTop || line.y > cullBottom) {
      if (lastLineOpacity[i] !== 0) {
        el.style.opacity = '0';
        lastLineOpacity[i] = 0;
      }
      if (lastLineCascade[i] !== 0) {
        el.style.transform = '';
        lastLineCascade[i] = 0;
      }
      continue;
    }

    const cascadeY =
      !userScrolling && !settings.desktopLowGpuMode && transitionElapsed <= 560
        ? computeCascadeLineOffsetPx(i, activeIndex, transitionElapsed, lineTransitionDir || 1)
        : 0;
    const screenY = line.y - safeScrollY + cascadeY;
    const isActive = i === activeIndex;
    const isHovered = i === hoverIndex;
    const rawEdge = computeEdgeFadeAlpha(screenY, line.height, viewportH);
    const edgeFade = isActive ? Math.max(0.35, rawEdge) : rawEdge;
    const rawAlpha = i < lineAlphas.length ? lineAlphas[i] : getTargetLineAlpha(i, activeIndex, userScrolling);
    const baseAlpha =
      (isHovered ? Math.max(rawAlpha, 0.88) : isLight ? Math.max(0.28, rawAlpha) : rawAlpha) * edgeFade;
    const qAlpha = Math.round(Math.max(0, Math.min(1, baseAlpha)) * 1000) / 1000;

    if (Math.abs(qAlpha - lastLineOpacity[i]) >= 0.004) {
      el.style.opacity = qAlpha <= 0.01 ? '0' : qAlpha.toFixed(3);
      lastLineOpacity[i] = qAlpha;
    }

    const qCascade = Math.round(cascadeY * 10) / 10;
    if (qCascade !== lastLineCascade[i]) {
      el.style.transform = Math.abs(qCascade) >= 0.15 ? `translate3d(0, ${qCascade.toFixed(1)}px, 0)` : '';
      lastLineCascade[i] = qCascade;
    }
  }

  // Single-Line GPU Vector Karaoke Sweep (updates ONLY the 1 active singing syllable per frame!)
  if (mode === 'karaoke' && activeIndex >= 0 && activeIndex < displayedLines.value.length) {
    const activeLine = displayedLines.value[activeIndex];
    const words = activeLine?.words;
    const wordEls = wordLitElsByLine[activeIndex];
    if (words?.length && wordEls?.length) {
      const nowMs = Math.max(0, displayTimeMs);
      const enableLongTone = !settings.desktopLowGpuMode && !isLight;
      const hiRgb = activeInkRgb.value;
      const len = Math.min(words.length, wordEls.length);
      if (lastWordClipRight.length !== len) {
        lastWordClipRight = new Float32Array(len).fill(-1);
        lastWordGlowOn = new Uint8Array(len);
      }
      for (let wi = 0; wi < len; wi += 1) {
        const w = words[wi];
        const dur = Math.max(1, w.durationMs || 0);
        let rightPct = 100;
        if (nowMs >= w.startMs + dur) {
          rightPct = 0;
        } else if (nowMs > w.startMs) {
          const prog = Math.max(0, Math.min(1, (nowMs - w.startMs) / dur));
          rightPct = Math.round((1 - prog) * 1000) / 10;
        }
        if (lastWordClipRight[wi] !== rightPct) {
          wordEls[wi].style.setProperty('--kr', rightPct <= 0 ? '0%' : rightPct >= 100 ? '100%' : `${rightPct.toFixed(1)}%`);
          lastWordClipRight[wi] = rightPct;
        }
        if (enableLongTone && dur >= 650) {
          const lt = computeWordLongToneLiftAndGlow(w, nowMs);
          if (lt.glowAlpha > 0.02) {
            wordEls[wi].style.textShadow = `0 0 11px rgba(${hiRgb}, ${(lt.glowAlpha * 0.85).toFixed(3)})`;
            lastWordGlowOn[wi] = 1;
          } else if (lastWordGlowOn[wi]) {
            wordEls[wi].style.textShadow = '';
            lastWordGlowOn[wi] = 0;
          }
        } else if (lastWordGlowOn[wi]) {
          wordEls[wi].style.textShadow = '';
          lastWordGlowOn[wi] = 0;
        }
      }
    }
  }
}

function scrollToActive(smooth = true) {
  if (userScrolling || !docLayout || viewportH < 20) return;
  const target = computeDesiredScrollY(docLayout, activeIndex, viewportH);
  if (!smooth || !props.active) {
    cancelMotion();
    scrollY = target;
    springTargetY = target;
    drawNow();
    return;
  }
  inertiaVelocity = 0;
  springTargetY = target;
  if (Math.abs(scrollY - target) < 0.6) {
    scrollY = target;
    springActive = false;
    springVelocity = 0;
    drawNow();
    return;
  }
  springActive = true;
  ensureRafRunning();
}

function syncClock(forceSnap = false): boolean {
  const rawMs = getRawShiftedTimeMs();
  displayTimeMs = forceSnap ? rawMs : advanceMonotonicLyricTime(displayTimeMs, rawMs, player.isPlaying);
  const nextIdx = findActiveLyricIndex(displayedLines.value, displayTimeMs, 90);
  if (nextIdx !== activeIndex) {
    lineTransitionDir = nextIdx > activeIndex ? 1 : -1;
    lineTransitionAt = forceSnap ? 0 : typeof performance !== 'undefined' ? performance.now() : Date.now();
    activeIndex = nextIdx;
    alphasConverging = true;
    scrollToActive(!forceSnap);
    return true;
  }
  return false;
}

function stepPhysics(dtSec: number) {
  sanitizeScrollState();
  const safeDtSec = Number.isFinite(dtSec) ? dtSec : 1 / 120;
  const maxDt = settings.liquidGlassPreset === 'off' ? 0.12 : 0.05;
  const dt = Math.max(0.001, Math.min(maxDt, safeDtSec));

  if (springActive && !userScrolling && !isTouching) {
    const x = scrollY - springTargetY;
    const f = 1 + 2 * dt * SPRING_OMEGA;
    const oo = SPRING_OMEGA * SPRING_OMEGA;
    const hoo = dt * oo;
    const hhoo = dt * hoo;
    const detInv = 1 / (f + hhoo);
    const nextX = (f * x + dt * springVelocity) * detInv;
    springVelocity = (springVelocity - hoo * x) * detInv;
    scrollY = springTargetY + nextX;
    if (Math.abs(nextX) < 0.45 && Math.abs(springVelocity) < 8) {
      scrollY = springTargetY;
      springActive = false;
      springVelocity = 0;
    }
  } else if (!isTouching && Math.abs(inertiaVelocity) > 12) {
    scrollY += inertiaVelocity * dt;
    const maxY = getMaxScrollY();
    if (scrollY < 0) {
      scrollY = 0;
      inertiaVelocity = 0;
    } else if (scrollY > maxY) {
      scrollY = maxY;
      inertiaVelocity = 0;
    } else {
      inertiaVelocity *= Math.exp(-5.4 * dt);
      if (Math.abs(inertiaVelocity) <= 12) inertiaVelocity = 0;
    }
  }

  if (lineAlphas.length) {
    alphasConverging = stepLineAlphas(lineAlphas, activeIndex, userScrolling, dt, false);
  } else {
    alphasConverging = false;
  }
}

function isDocumentHidden(): boolean {
  return typeof document !== 'undefined' && Boolean(document.hidden);
}

function needsRaf(): boolean {
  if (!props.active || !displayedLines.value.length || isDocumentHidden()) return false;
  const nowPerf = typeof performance !== 'undefined' ? performance.now() : Date.now();
  const cascadeActive = !userScrolling && !settings.desktopLowGpuMode && lineTransitionAt > 0 && nowPerf - lineTransitionAt < 580;
  const activeLineHasWords =
    activeIndex >= 0 && Boolean(displayedLines.value[activeIndex]?.words?.length);
  const mode = effectiveRenderMode.value;
  const needsLiveKaraoke = player.isPlaying && mode === 'karaoke' && activeLineHasWords;
  return (
    needsLiveKaraoke ||
    player.isPlaying ||
    springActive ||
    Math.abs(inertiaVelocity) > 12 ||
    alphasConverging ||
    cascadeActive
  );
}

function stopRaf() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
  if (lowGpuRafTimer !== null) {
    clearTimeout(lowGpuRafTimer);
    lowGpuRafTimer = null;
  }
  lastRafNow = 0;
}

function scheduleNextRaf() {
  if (!needsRaf()) {
    stopRaf();
    return;
  }
  if (settings.liquidGlassPreset === 'off') {
    if (lowGpuRafTimer === null) {
      lowGpuRafTimer = setTimeout(() => {
        lowGpuRafTimer = null;
        if (!rafId && needsRaf()) {
          rafId = requestAnimationFrame(tick);
        }
      }, LOW_GPU_LYRIC_DRAW_INTERVAL_MS);
    }
    return;
  }
  rafId = requestAnimationFrame(tick);
}

function tick(now: number) {
  rafId = 0;
  if (!needsRaf()) {
    stopRaf();
    return;
  }
  const dtSec = lastRafNow > 0 ? (now - lastRafNow) / 1000 : 1 / 120;
  lastRafNow = now;

  let lineChanged = false;
  if (player.isPlaying) {
    lineChanged = syncClock(false);
  }
  const cascadeActive = !userScrolling && !settings.desktopLowGpuMode && lineTransitionAt > 0 && now - lineTransitionAt < 580;
  const wasMoving = springActive || Math.abs(inertiaVelocity) > 12 || alphasConverging || cascadeActive;
  stepPhysics(dtSec);
  const activeHasWords = activeIndex >= 0 && Boolean(displayedLines.value[activeIndex]?.words?.length);
  const curMode = effectiveRenderMode.value;
  const needsLiveKaraoke = player.isPlaying && curMode === 'karaoke' && activeHasWords;
  const shouldDraw = needsLiveKaraoke || lineChanged || wasMoving || springActive || alphasConverging;
  if (shouldDraw) {
    const isLowGpu = settings.liquidGlassPreset === 'off';
    if (!isLowGpu || lineChanged || lastDomDrawAt === 0 || now - lastDomDrawAt >= LOW_GPU_LYRIC_DRAW_INTERVAL_MS - 12) {
      drawNow();
    }
  }

  scheduleNextRaf();
}

function ensureRafRunning() {
  if (rafId || lowGpuRafTimer !== null || !needsRaf()) return;
  lastRafNow = typeof performance !== 'undefined' ? performance.now() : 0;
  rafId = requestAnimationFrame(tick);
}

function snapToActiveNow() {
  sanitizeScrollState();
  userScrolling = false;
  if (scrollResumeTimer) {
    clearTimeout(scrollResumeTimer);
    scrollResumeTimer = null;
  }
  cancelMotion();
  displayTimeMs = -1;
  syncClock(true);
  void nextTick(() => {
    collectDomLinesAndMeasure(true);
    if (lineAlphas.length) {
      stepLineAlphas(lineAlphas, activeIndex, false, 0.016, true);
    }
    scrollToActive(false);
    drawNow();
    if (typeof requestAnimationFrame === 'function') {
      requestAnimationFrame(() => {
        collectDomLinesAndMeasure(true);
        drawNow();
        ensureRafRunning();
      });
    } else {
      ensureRafRunning();
    }
  });
}

function onDocumentVisibilityChange() {
  if (isDocumentHidden()) {
    stopRaf();
    return;
  }
  if (props.active) {
    snapToActiveNow();
  }
}

function scheduleAutoResume() {
  if (scrollResumeTimer) clearTimeout(scrollResumeTimer);
  scrollResumeTimer = setTimeout(() => {
    scrollResumeTimer = null;
    userScrolling = false;
    alphasConverging = true;
    scrollToActive(true);
    ensureRafRunning();
  }, 3000);
}

// Anti-accidental-tap shield (350ms post-scroll + 28px bottom safe zone)
let lastScrollGestureEndAt = 0;

function onTouchStart(e: TouchEvent) {
  const t0 = e.touches[0];
  if (!t0) return;
  closeLineMenu();
  clearHoverPreview();
  clearLongPressTimer();
  suppressNextTapAfterLongPress = false;
  isTouching = true;
  cancelMotion();
  touchStartY = t0.clientY;
  touchStartX = t0.clientX;
  lastTouchY = t0.clientY;
  scrollDirAnchorY = t0.clientY;
  lastEmittedScrollDir = null;
  lastTouchTime = typeof performance !== 'undefined' ? performance.now() : Date.now();
  didScrollGesture = false;
  const startClientX = t0.clientX;
  const startClientY = t0.clientY;
  longPressTimer = setTimeout(() => {
    longPressTimer = null;
    if (!isTouching || didScrollGesture) return;
    suppressNextTapAfterLongPress = true;
    openLineMenuAt(startClientX, startClientY);
  }, 460);
}

function onTouchMove(e: TouchEvent) {
  const t0 = e.touches[0];
  if (!t0 || !docLayout) return;
  const dyTotal = t0.clientY - touchStartY;
  const dxTotal = t0.clientX - touchStartX;
  if (Math.hypot(dxTotal, dyTotal) > 8) {
    clearLongPressTimer();
  }
  if (!didScrollGesture && Math.abs(dyTotal) > 6 && Math.abs(dyTotal) >= Math.abs(dxTotal) * 0.75) {
    didScrollGesture = true;
    userScrolling = true;
    alphasConverging = true;
    const initialDir: 'up' | 'down' = dyTotal < 0 ? 'up' : 'down';
    lastEmittedScrollDir = initialDir;
    scrollDirAnchorY = t0.clientY;
    emit('userScroll', initialDir);
    scheduleAutoResume();
  }
  if (!didScrollGesture) return;

  if (lastEmittedScrollDir === 'up') {
    if (t0.clientY < scrollDirAnchorY) {
      scrollDirAnchorY = t0.clientY;
    } else if (t0.clientY - scrollDirAnchorY > 14) {
      lastEmittedScrollDir = 'down';
      scrollDirAnchorY = t0.clientY;
      emit('userScroll', 'down');
      scheduleAutoResume();
    }
  } else if (lastEmittedScrollDir === 'down') {
    if (t0.clientY > scrollDirAnchorY) {
      scrollDirAnchorY = t0.clientY;
    } else if (scrollDirAnchorY - t0.clientY > 14) {
      lastEmittedScrollDir = 'up';
      scrollDirAnchorY = t0.clientY;
      emit('userScroll', 'up');
      scheduleAutoResume();
    }
  }

  const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
  const dtMs = Math.max(4, now - lastTouchTime);
  const deltaY = lastTouchY - t0.clientY;
  lastTouchY = t0.clientY;
  lastTouchTime = now;

  const maxY = getMaxScrollY();
  let nextY = scrollY + deltaY;
  if (nextY < 0) nextY = scrollY + deltaY * 0.28;
  else if (nextY > maxY) nextY = scrollY + deltaY * 0.28;
  scrollY = Math.max(-72, Math.min(maxY + 72, nextY));
  inertiaVelocity = (deltaY / dtMs) * 1000;
  drawNow();
  ensureRafRunning();
}

function onTouchEnd(e: TouchEvent) {
  clearLongPressTimer();
  lastTouchEndAt = Date.now();
  clearHoverPreview();
  isTouching = false;
  if (suppressNextTapAfterLongPress) {
    suppressNextTapAfterLongPress = false;
    return;
  }
  const maxY = getMaxScrollY();
  if (scrollY < 0 || scrollY > maxY) {
    lastScrollGestureEndAt = Date.now();
    inertiaVelocity = 0;
    springTargetY = clampScrollY(scrollY);
    springActive = true;
    userScrolling = false;
    scheduleAutoResume();
    ensureRafRunning();
    return;
  }

  if (didScrollGesture) {
    didScrollGesture = false;
    lastEmittedScrollDir = null;
    lastScrollGestureEndAt = Date.now();
    inertiaVelocity = Math.max(-2400, Math.min(2400, inertiaVelocity));
    scheduleAutoResume();
    ensureRafRunning();
    return;
  }

  lastEmittedScrollDir = null;

  const t0 = e.changedTouches[0];
  if (!t0 || !viewportRef.value || !docLayout) {
    emit('tapBlank');
    return;
  }
  handlePointTap(t0.clientY);
}

function onTouchCancel() {
  clearLongPressTimer();
  isTouching = false;
  didScrollGesture = false;
  lastEmittedScrollDir = null;
  scrollY = clampScrollY(scrollY);
  inertiaVelocity = 0;
  drawNow();
}

function onCanvasClick(e: MouseEvent) {
  if (Date.now() - lastTouchEndAt < 450) return;
  handlePointTap(e.clientY);
}

function onCanvasMouseMove(e: MouseEvent) {
  if (!canUseHoverSeekPill() || Date.now() - lastTouchEndAt < 1200) {
    clearHoverPreview();
    return;
  }
  const host = viewportRef.value;
  if (!host || !docLayout) return;
  const rect = host.getBoundingClientRect();
  const localY = e.clientY - rect.top;
  const hit = hitTestLyricLine(docLayout, localY + scrollY, 10);
  const nextHover = hit ? hit.index : -1;
  if (hit && displayedLines.value[hit.index]) {
    const lineMs = Math.max(0, displayedLines.value[hit.index].startMs - lyricOffsetMs.value);
    const centerY = hit.y - scrollY + Math.min(hit.height * 0.5, 20);
    hoverPreview.value = {
      visible: centerY > 24 && centerY < viewportH - 24,
      topPx: Math.round(centerY),
      timeLabel: formatHoverMs(lineMs),
    };
  } else if (hoverPreview.value.visible) {
    hoverPreview.value = { visible: false, topPx: 0, timeLabel: '' };
  }
  if (nextHover !== hoverIndex) {
    hoverIndex = nextHover;
    drawNow();
  }
}

function onCanvasMouseLeave() {
  clearHoverPreview();
}

let tapGuardUntilPerf = 0;
let tapPulseTimer: ReturnType<typeof setTimeout> | null = null;

function seekToLyricLine(index: number, startMs: number) {
  echoSystem.haptic('selection');
  userScrolling = false;
  if (scrollResumeTimer) {
    clearTimeout(scrollResumeTimer);
    scrollResumeTimer = null;
  }
  tapGuardUntilPerf = (typeof performance !== 'undefined' ? performance.now() : Date.now()) + 1200;
  displayTimeMs = startMs;
  const targetAudioMs = Math.max(0, startMs - lyricOffsetMs.value);
  void player.seek(targetAudioMs, { autoResume: true });
  activeIndex = index;
  hoverIndex = index;
  if (tapPulseTimer) clearTimeout(tapPulseTimer);
  tapPulseTimer = setTimeout(() => {
    tapPulseTimer = null;
    if (hoverIndex === index) {
      hoverIndex = -1;
      drawNow();
    }
  }, 220);
  alphasConverging = true;
  scrollToActive(true);
  drawNow();
  ensureRafRunning();
  emit('lineSeek');
}

function handlePointTap(clientY: number) {
  if (settings.lyricSeekMode === 'off') {
    emit('tapBlank');
    return;
  }
  if (Date.now() - lastScrollGestureEndAt < 350) {
    return;
  }
  const host = viewportRef.value;
  if (!host || !docLayout) {
    emit('tapBlank');
    return;
  }
  const rect = host.getBoundingClientRect();
  const localY = clientY - rect.top;
  if (rect.height > 120 && localY > rect.height - 28) {
    return;
  }

  const hit = hitTestLyricLine(docLayout, localY + scrollY, 14);
  if (!hit) {
    emit('tapBlank');
    return;
  }
  const line = displayedLines.value[hit.index];
  if (!line) {
    emit('tapBlank');
    return;
  }
  seekToLyricLine(hit.index, line.startMs);
}

function onWheel(e: WheelEvent) {
  if (!docLayout || e.deltaY === 0) return;
  cancelMotion();
  userScrolling = true;
  alphasConverging = true;
  emit('userScroll', e.deltaY > 0 ? 'up' : 'down');
  scrollY = clampScrollY(scrollY + e.deltaY * 0.85);
  scheduleAutoResume();
  drawNow();
  ensureRafRunning();
}

watch(
  () => [props.active, player.isPlaying],
  ([isActive]) => {
    if (isActive) {
      syncClock(!player.isPlaying);
      void nextTick(() => {
        collectDomLinesAndMeasure(false);
        drawNow();
        ensureRafRunning();
      });
    } else {
      cancelMotion();
      stopRaf();
    }
  },
  { immediate: true },
);

watch(
  () => player.currentTimeMs,
  () => {
    if (!props.active) return;
    const nowPerf = typeof performance !== 'undefined' ? performance.now() : Date.now();
    const rawMs = getRawShiftedTimeMs();
    if (nowPerf < tapGuardUntilPerf && Math.abs(rawMs - displayTimeMs) > 1500) {
      return;
    }
    if (!player.isPlaying) {
      syncClock(true);
      drawNow();
      return;
    }
    if (displayTimeMs < 0 || Math.abs(rawMs - displayTimeMs) > 450) {
      syncClock(true);
      drawNow();
    }
  },
);

watch(lyricOffsetMs, () => {
  displayTimeMs = -1;
  syncClock(true);
  if (props.active) {
    userScrolling = false;
    scrollToActive(true);
    drawNow();
    ensureRafRunning();
  }
});

watch(
  () => [
    displayedLines.value,
    settings.lyricFontSize,
    settings.lyricFontFamily,
    settings.lyricHighlightColor,
    settings.lyricLineSpacing,
    settings.lyricAlign,
    settings.lyricDepthBlur,
    settings.filterLyricCredits,
    settings.desktopLowGpuMode,
    settings.showTranslation,
    settings.showRomanization,
    effectiveRenderMode.value,
    props.compact,
    props.centered,
    props.theme,
  ],
  () => {
    cancelMotion();
    displayTimeMs = -1;
    void nextTick(() => {
      collectDomLinesAndMeasure(true);
      if (props.active) {
        snapToActiveNow();
        drawNow();
      }
    });
  },
);

watch(
  () => settings.liquidGlassPreset,
  () => {
    lastDomDrawAt = 0;
    if (props.active) {
      stopRaf();
      drawNow();
      ensureRafRunning();
    }
  },
);

watch(
  () => settings.lyricSeekMode,
  (mode) => {
    if (mode === 'off') clearHoverPreview();
  },
);

watch(
  () => player.lyricsLoading,
  (loading) => {
    if (!loading && props.active) {
      void nextTick(() => {
        collectDomLinesAndMeasure(true);
        drawNow();
        requestAnimationFrame(() => {
          collectDomLinesAndMeasure(true);
          drawNow();
          ensureRafRunning();
        });
      });
    }
  },
);

watch(
  () => props.active,
  (isActive) => {
    if (isActive) snapToActiveNow();
    else clearHoverPreview();
  },
  { immediate: true },
);

onMounted(() => {
  if (props.active) {
    snapToActiveNow();
  }
  if (typeof document !== 'undefined') {
    document.addEventListener('visibilitychange', onDocumentVisibilityChange);
  }
  if (typeof ResizeObserver !== 'undefined' && viewportRef.value) {
    resizeObserver = new ResizeObserver(() => {
      if (props.active) {
        collectDomLinesAndMeasure(!userScrolling);
        drawNow();
      }
    });
    resizeObserver.observe(viewportRef.value);
  }
});

onUnmounted(() => {
  cancelMotion();
  stopRaf();
  clearLongPressTimer();
  if (scrollResumeTimer) clearTimeout(scrollResumeTimer);
  if (tapPulseTimer) clearTimeout(tapPulseTimer);
  if (typeof document !== 'undefined') {
    document.removeEventListener('visibilitychange', onDocumentVisibilityChange);
  }
  resizeObserver?.disconnect();
  resizeObserver = null;
});
</script>

<template>
  <!-- Pure GPU Compositor DOM 120Hz Zero-Disappearance Lyric Viewport -->
  <div
    ref="viewportRef"
    class="krc-viewport"
    :class="[
      props.theme === 'light' ? 'is-theme-light' : 'is-theme-dark',
      effectiveCentered ? 'is-centered' : 'is-left',
    ]"
    data-canvas-lyrics
    data-gpu-dom-lyrics
    @touchstart.passive="onTouchStart"
    @touchmove.passive="onTouchMove"
    @touchend.passive="onTouchEnd"
    @touchcancel.passive="onTouchCancel"
    @wheel.passive="onWheel"
    @mousemove="onCanvasMouseMove"
    @mouseleave="onCanvasMouseLeave"
    @click="onCanvasClick"
    @contextmenu="onCanvasContextMenu"
  >
    <div v-if="player.lyricsLoading && !displayedLines.length" class="krc-empty">
      <div class="krc-dots">
        <span /><span /><span />
      </div>
    </div>

    <div v-else-if="!displayedLines.length" class="krc-empty" @click.stop="emit('tapBlank')">
      <p
        class="text-[20px] font-bold tracking-tight"
        :class="props.theme === 'light' ? 'text-[var(--text-primary)]/80' : 'text-white/78'"
      >
        {{ player.lyrics.source === 'unsupported' ? '暂未适配歌词' : t('lyrics.none') }}
      </p>
      <p
        class="text-[13.5px] mt-2 max-w-[280px] text-center leading-relaxed"
        :class="props.theme === 'light' ? 'text-[var(--text-secondary)]' : 'text-white/46'"
      >
        {{ player.lyrics.unsupportedReason || t('lyrics.noneSub') }}
      </p>
    </div>

    <div
      v-else
      :key="trackRenderKey"
      ref="trackRef"
      class="krc-dom-track"
      :style="trackStyleVars"
    >
      <div
        v-for="(line, idx) in displayedLines"
        :key="`${idx}_${line.startMs}`"
        :data-krc-line-idx="idx"
        class="krc-line"
      >
        <div
          v-if="effectiveRenderMode === 'karaoke' && line.words?.length"
          class="krc-main krc-main-karaoke"
        >
          <span
            v-for="(w, wi) in line.words"
            :key="wi"
            class="krc-word"
          >
            <span class="krc-word-base">{{ w.text }}</span>
            <span class="krc-word-lit" aria-hidden="true">{{ w.text }}</span>
          </span>
        </div>
        <div v-else class="krc-main krc-main-plain">{{ line.text }}</div>

        <div
          v-if="settings.showRomanization !== false && line.romanization?.trim()"
          class="krc-roma"
        >
          {{ line.romanization.trim() }}
        </div>

        <div
          v-if="settings.showTranslation && line.translation?.trim()"
          class="krc-trans"
        >
          {{ line.translation.trim() }}
        </div>
      </div>
    </div>

    <!-- Issue #85: Long-press / Right-click Single & Bilingual Lyric Copy Menu -->
    <Teleport to="body">
      <div
        v-if="lineMenu.open"
        class="fixed inset-0 z-[270]"
        @click="closeLineMenu"
        @contextmenu.prevent="closeLineMenu"
      >
        <div
          class="fixed w-[208px] rounded-[18px] p-1.5 border border-white/18 bg-[#151824]/92 text-white shadow-2xl space-y-0.5 lg-specular-rim"
          :style="{
            left: `${lineMenu.x}px`,
            top: `${lineMenu.y}px`,
            WebkitBackdropFilter: 'blur(28px) saturate(180%)',
            backdropFilter: 'blur(28px) saturate(180%)',
          }"
          data-lyric-line-copy-menu
          @click.stop
        >
          <div class="px-2.5 py-1 text-[11px] text-white/55 truncate border-b border-white/10 mb-1">
            {{ lineMenu.text }}
          </div>
          <button
            type="button"
            class="w-full h-8.5 px-2.5 rounded-xl border-0 bg-transparent hover:bg-white/12 text-left text-[12.5px] font-medium text-white cursor-pointer flex items-center justify-between"
            data-lyric-copy-single-btn
            @click="copySelectedLyricLine(false)"
          >
            <span>{{ t('lyrics.copySingle') }}</span>
          </button>
          <button
            v-if="lineMenu.hasBilingual"
            type="button"
            class="w-full h-8.5 px-2.5 rounded-xl border-0 bg-transparent hover:bg-white/12 text-left text-[12.5px] font-medium text-white cursor-pointer flex items-center justify-between"
            data-lyric-copy-bilingual-btn
            @click="copySelectedLyricLine(true)"
          >
            <span>{{ t('lyrics.copyBilingual') }}</span>
          </button>
          <button
            type="button"
            class="w-full h-8.5 px-2.5 rounded-xl border-0 bg-transparent hover:bg-white/12 text-left text-[12.5px] font-medium text-white/88 cursor-pointer flex items-center justify-between"
            @click="seekFromLineMenu"
          >
            <span>{{ t('lyrics.playFromLine') }}</span>
          </button>
          <button
            type="button"
            class="w-full h-8.5 px-2.5 rounded-xl border-0 bg-transparent hover:bg-white/12 text-left text-[12.5px] font-medium text-white/88 cursor-pointer flex items-center justify-between"
            @click="openPosterFromLineMenu"
          >
            <span>{{ t('lyrics.makePoster') }}</span>
          </button>
        </div>
      </div>
    </Teleport>

    <!-- Desktop Hover Timestamp Seek Indicator Pill (strictly fine-pointer mouse & seek enabled) -->
    <div
      v-if="hoverPreview.visible && settings.lyricSeekMode !== 'off'"
      class="krc-hover-seek-pill pointer-events-none"
      :class="props.theme === 'light' ? 'is-light' : 'is-dark'"
      :style="{ top: `${hoverPreview.topPx}px` }"
      data-lyric-hover-seek-pill
    >
      <span class="krc-hover-seek-dot">▶</span>
      <span class="tabular-nums">{{ hoverPreview.timeLabel }}</span>
    </div>
  </div>
</template>

<style scoped>
.krc-viewport {
  position: relative;
  width: 100%;
  height: 100%;
  overflow: hidden;
  user-select: none;
  touch-action: none;
  cursor: pointer;
}

.krc-dom-track {
  position: relative;
  width: 100%;
  padding-top: var(--krc-pad-top, 180px);
  padding-bottom: var(--krc-pad-bottom, 260px);
  padding-left: var(--krc-pad-x, 24px);
  padding-right: var(--krc-pad-x, 24px);
  font-family: var(--krc-font-family);
  backface-visibility: hidden;
  -webkit-backface-visibility: hidden;
}

.krc-line {
  position: relative;
  border-radius: 12px;
  padding: 7px 10px;
  margin-left: -10px;
  margin-right: -10px;
  margin-bottom: var(--krc-line-gap, 24px);
  transform: translateZ(0);
  backface-visibility: hidden;
  -webkit-backface-visibility: hidden;
}

.krc-viewport.is-centered .krc-line {
  text-align: center;
}

.krc-viewport.is-theme-dark .krc-line.is-hovered {
  background-color: rgba(255, 255, 255, 0.09);
}

.krc-viewport.is-theme-light .krc-line.is-hovered {
  background-color: rgba(15, 23, 42, 0.055);
}

.krc-main {
  font-size: var(--krc-main-size, 24px);
  line-height: var(--krc-main-lh, 32px);
  font-weight: 700;
  color: var(--krc-ink);
  word-break: break-word;
  overflow-wrap: break-word;
}

.krc-line.is-active .krc-main-plain {
  color: var(--krc-hi);
}

.krc-main-karaoke {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: flex-start;
}

.krc-viewport.is-centered .krc-main-karaoke {
  justify-content: center;
}

.krc-word {
  position: relative;
  white-space: pre-wrap;
  max-width: 100%;
}

.krc-word-base {
  color: var(--krc-ink);
}

.krc-line.is-active .krc-word-base {
  color: var(--krc-unsung);
}

.krc-word-lit {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  color: var(--krc-hi);
  pointer-events: none;
  opacity: 0;
  white-space: pre-wrap;
  clip-path: inset(0 var(--kr, 100%) 0 0);
}

.krc-line.is-active .krc-word-lit {
  opacity: 1;
}

.krc-roma {
  margin-top: var(--krc-roma-gap, 4px);
  font-size: var(--krc-roma-size, 12.5px);
  line-height: var(--krc-roma-lh, 17px);
  font-weight: 500;
  color: var(--krc-trans-ink);
  opacity: 0.62;
  word-break: break-word;
}

.krc-line.is-active .krc-roma {
  opacity: 0.72;
}

.krc-trans {
  margin-top: var(--krc-trans-gap, 6px);
  font-size: var(--krc-trans-size, 14px);
  line-height: var(--krc-trans-lh, 20px);
  font-weight: 500;
  color: var(--krc-trans-ink);
  opacity: 0.76;
  word-break: break-word;
}

.krc-line.is-active .krc-trans {
  opacity: 0.84;
}

.krc-empty {
  height: 100%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  text-align: center;
  padding: 0 28px;
}

.krc-dots {
  display: flex;
  gap: 8px;
}

.krc-dots span {
  width: 9px;
  height: 9px;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.6);
  animation: krc-pulse 1.2s ease-in-out infinite;
}

.krc-dots span:nth-child(2) {
  animation-delay: 0.2s;
}

.krc-dots span:nth-child(3) {
  animation-delay: 0.4s;
}

.krc-hover-seek-pill {
  position: absolute;
  right: 12px;
  transform: translateY(-50%);
  height: 24px;
  padding: 0 9px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 700;
  display: inline-flex;
  align-items: center;
  gap: 5px;
  -webkit-backdrop-filter: blur(12px);
  backdrop-filter: blur(12px);
  transition: top 110ms cubic-bezier(0.22, 1, 0.36, 1), opacity 140ms ease;
  z-index: 4;
}

.krc-hover-seek-pill.is-dark {
  background: rgba(255, 255, 255, 0.16);
  border: 1px solid rgba(255, 255, 255, 0.22);
  color: rgba(255, 255, 255, 0.94);
}

.krc-hover-seek-pill.is-light {
  background: rgba(15, 23, 42, 0.08);
  border: 1px solid rgba(15, 23, 42, 0.12);
  color: var(--text-primary);
}

.krc-hover-seek-dot {
  font-size: 8.5px;
  opacity: 0.85;
}

@keyframes krc-pulse {
  0%, 80%, 100% { opacity: 0.3; transform: scale(0.82); }
  40% { opacity: 1; transform: scale(1.1); }
}
</style>
