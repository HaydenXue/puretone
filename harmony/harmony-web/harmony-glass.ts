/**
 * 弥音 · 鸿蒙玻璃材质运行时补充（2026-12-26）
 *
 * 只做一件 CSS 干不了的事：让底部播控条的镜面高光跟着手指走。
 *
 * 为什么不在每个组件里挂事件：播控条会被路由切换重建、也存在于多个页面，
 * 逐个绑定容易漏、也容易重复绑定。这里用一次事件委托，写到根节点的 CSS 变量上，
 * 样式侧（harmony-immersive.css 的 .mini-pill::after）只读变量，零重排。
 *
 * 成本：touchstart/touchmove 里只做一次 getBoundingClientRect + 两次 setProperty，
 * 不触发样式重算以外的任何工作；抬手后回到默认的左上高光。
 */
const SPEC_HOLD_MS = 720;

/* ---------------------------------------------------------------- 通透度三档
 * 底栏 / 迷你条 / 播控 dock 的玻璃通透度，由 <html> 上的 class 切换，
 * 具体数值全部在 harmony-immersive.css 的 v9 段里（--g-white / --g-blur / …）。
 * 存 localStorage 而不是走设置 store：这是"材质皮肤"，跟平台外观无关，
 * 换设备/清设置也不应该丢，且读写只在这一处。
 */
export type HosGlassLevel = 'crystal' | 'clear' | 'balanced' | 'milk';

const GLASS_KEY = 'hos.glassLevel';
const GLASS_CLASSES = ['hos-glass-crystal', 'hos-glass-clear', 'hos-glass-balanced', 'hos-glass-milk'];

export function getHosGlassLevel(): HosGlassLevel {
  try {
    const saved = localStorage.getItem(GLASS_KEY);
    if (saved === 'crystal' || saved === 'clear' || saved === 'balanced' || saved === 'milk') return saved;
  } catch {
    /* 隐私模式读不到就当默认 */
  }
  return 'crystal';
}

export function applyHosGlassLevel(level: HosGlassLevel): void {
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  root.classList.remove(...GLASS_CLASSES);
  root.classList.add(`hos-glass-${level}`);
  try {
    localStorage.setItem(GLASS_KEY, level);
  } catch {
    /* 存不了也不影响当前会话 */
  }
}

export function initHarmonyGlass(): void {
  if (typeof window === 'undefined' || typeof document === 'undefined') return;

  const root = document.documentElement;
  let holdTimer = 0;

  /* 只在鸿蒙沉浸材质生效时装档位 class，其它平台不引入额外合成层。
   * 注意时序：hos-immersive 是 shim 里加的，可能晚于本函数执行，
   * 所以这里先试一次、再在首帧和启动后各补一次（幂等，重复应用无副作用）。 */
  const applySavedLevel = () => {
    if (root.classList.contains('hos-immersive')) applyHosGlassLevel(getHosGlassLevel());
  };
  applySavedLevel();
  if (typeof requestAnimationFrame === 'function') requestAnimationFrame(applySavedLevel);
  window.setTimeout(applySavedLevel, 600);

  /* v15：镜面高光从"只给播控条"扩到标签栏 —— 光感档的底栏也有一层方向性折光。
   * 变量写在元素自己身上（不是写根节点），否则手指按底栏时播控条的高光会一起跑，
   * 两块玻璃同屏可见时会"串位"。 */
  const SURFACE_SELECTOR = '.mini-pill, .lg-tabbar, .np-dock';
  let specSurface: HTMLElement | null = null;

  const findSurface = (target: EventTarget | null): HTMLElement | null => {
    if (!(target instanceof Element)) return null;
    const el = target.closest(SURFACE_SELECTOR);
    return el instanceof HTMLElement ? el : null;
  };

  const resetSpecular = () => {
    if (!specSurface) return;
    specSurface.style.removeProperty('--hos-spec-x');
    specSurface.style.removeProperty('--hos-spec-y');
    specSurface = null;
  };

  const moveSpecular = (surface: HTMLElement, clientX: number, clientY: number) => {
    const rect = surface.getBoundingClientRect();
    if (!rect.width || !rect.height) return;
    if (specSurface && specSurface !== surface) resetSpecular();
    specSurface = surface;
    const x = ((clientX - rect.left) / rect.width) * 100;
    const y = ((clientY - rect.top) / rect.height) * 100;
    surface.style.setProperty('--hos-spec-x', `${Math.max(-12, Math.min(112, x)).toFixed(1)}%`);
    surface.style.setProperty('--hos-spec-y', `${Math.max(-12, Math.min(112, y)).toFixed(1)}%`);
  };

  const onTouch = (event: TouchEvent) => {
    const touch = event.touches[0] || event.changedTouches[0];
    if (!touch) return;
    const surface = findSurface(event.target);
    if (!surface) return;
    moveSpecular(surface, touch.clientX, touch.clientY);
    if (holdTimer) window.clearTimeout(holdTimer);
    holdTimer = window.setTimeout(resetSpecular, SPEC_HOLD_MS);
  };

  document.addEventListener('touchstart', onTouch, { passive: true, capture: true });
  document.addEventListener('touchmove', onTouch, { passive: true, capture: true });
  document.addEventListener(
    'touchend',
    () => {
      if (holdTimer) window.clearTimeout(holdTimer);
      holdTimer = window.setTimeout(resetSpecular, SPEC_HOLD_MS);
    },
    { passive: true, capture: true },
  );

  /* 桌面/ArkWeb 调试环境下鼠标划过也能看到同一道高光 */
  document.addEventListener(
    'pointermove',
    (event) => {
      if (event.pointerType === 'touch') return;
      const surface = findSurface(event.target);
      if (!surface) return;
      moveSpecular(surface, event.clientX, event.clientY);
    },
    { passive: true, capture: true },
  );
}
