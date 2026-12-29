/**
 * 转场期间的 UI 更新闸门（HarmonyOS WebView 专用）
 *
 * 背景：真机（HarmonyOS 7 / ArkWeb）实测，播放页切入那 0.6s 里，来自原生播放器的
 * `timeUpdate` 事件（约每 100ms 一次）会把 currentTime / spectrum 写进 store，
 * 触发播放页这一整棵巨型模板重渲染 + 重排；它和"整屏位移"撞在一起时，
 * 单帧会掉到 50-99ms（实测 6-9 次/次转场），肉眼看就是明显掉帧。
 *
 * 做法：在转场窗口内（<1s）临时丢掉纯"装饰性"的逐帧更新（进度采样、频谱、歌词高亮）；
 * 转场结束后立即恢复，进度条会从原生下一条 tick 直接追上，肉眼无感。
 * 用硬超时兜底，任何情况下最多静默 1s，绝不会把进度条永久冻住。
 */

let until = 0;

const GUARD_MS: Record<string, number> = {
  'np-overlay': 1000,
  'page-layer': 760,
};

export function isUiAnimating(): boolean {
  return until > Date.now();
}

export function initAnimGuard(): void {
  if (typeof document === 'undefined' || typeof document.addEventListener !== 'function') return;

  const arm = (target: EventTarget | null) => {
    const el = target as HTMLElement | null;
    if (!el || !el.classList) return;
    for (const cls of Object.keys(GUARD_MS)) {
      if (el.classList.contains(cls)) {
        until = Math.max(until, Date.now() + GUARD_MS[cls]);
        return;
      }
    }
  };

  document.addEventListener('transitionrun', (e) => arm(e.target), true);
  document.addEventListener('transitionstart', (e) => arm(e.target), true);
}
