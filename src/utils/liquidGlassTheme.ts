export const DEFAULT_LIQUID_GLASS_INTENSITY = 65;

export function sanitizeLiquidGlassIntensity(raw: unknown): number {
  if (raw === null || raw === undefined || raw === '') return DEFAULT_LIQUID_GLASS_INTENSITY;
  const n = Math.round(Number(raw));
  if (!Number.isFinite(n)) return DEFAULT_LIQUID_GLASS_INTENSITY;
  return Math.max(0, Math.min(100, n));
}

function lerp(start: number, end: number, t: number): number {
  return start + (end - start) * t;
}

function fmt(n: number, digits = 2): string {
  return Number(n.toFixed(digits)).toString();
}

/**
 * Pure Chromium 80+ compatible Liquid Glass CSS token generator.
 * Uses only rgba(), linear-gradient(), blur(), and saturate() — ZERO color-mix(), oklch(), or oklab().
 */
export function computeLiquidGlassVars(intensity: number, isDark: boolean): Record<string, string> {
  const clean = sanitizeLiquidGlassIntensity(intensity);
  const t = clean / 100;
  const blurPx = Math.round(lerp(0, 44, t));
  const satPct = Math.round(lerp(100, 250, t));

  const fluidBtnVars =
    clean === 0
      ? {
          '--lg-fluid-btn-bg': 'linear-gradient(180deg, rgba(28, 30, 38, 0.86) 0%, rgba(18, 20, 28, 0.88) 100%)',
          '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.14)',
          '--lg-fluid-btn-shadow': '0 4px 12px rgba(0, 0, 0, 0.22)',
        }
      : {
          '--lg-fluid-btn-bg': `linear-gradient(180deg, rgba(255, 255, 255, ${fmt(lerp(0.14, 0.28, t))}) 0%, rgba(255, 255, 255, ${fmt(lerp(0.07, 0.12, t))}) 100%)`,
          '--lg-fluid-btn-border': `rgba(255, 255, 255, ${fmt(lerp(0.14, 0.38, t))})`,
          '--lg-fluid-btn-shadow': `inset 0 ${fmt(lerp(0.75, 1.35, t))}px 0 rgba(255, 255, 255, ${fmt(lerp(0.18, 0.48, t))}), 0 6px 18px rgba(0, 0, 0, ${fmt(lerp(0.14, 0.24, t))})`,
        };

  if (isDark) {
    return {
      '--lg-blur': `${blurPx}px`,
      '--lg-sat': `${satPct}%`,
      '--glass-bg': `rgba(28, 28, 34, ${fmt(lerp(0.97, 0.36, t))})`,
      '--glass-border': `rgba(255, 255, 255, ${fmt(lerp(0.09, 0.26, t))})`,
      '--sticky-glass-bg': `rgba(12, 12, 16, ${fmt(lerp(0.98, 0.66, t))})`,
      '--lg-capsule-bg': `linear-gradient(180deg, rgba(48, 50, 60, ${fmt(lerp(0.98, 0.42, t))}) 0%, rgba(22, 23, 29, ${fmt(lerp(0.97, 0.26, t))}) 100%)`,
      '--lg-surface-bg': `linear-gradient(155deg, rgba(46, 48, 58, ${fmt(lerp(0.97, 0.38, t))}) 0%, rgba(22, 23, 29, ${fmt(lerp(0.95, 0.22, t))}) 100%)`,
      '--lg-specular':
        clean === 0
          ? 'none'
          : `inset 0 ${fmt(lerp(0.75, 1.4, t))}px 0 rgba(255, 255, 255, ${fmt(lerp(0.1, 0.38, t))}), inset 0 -0.75px 0 rgba(0, 0, 0, ${fmt(lerp(0.25, 0.55, t))}), inset ${fmt(lerp(0.5, 1.0, t))}px 0 0 rgba(255, 255, 255, ${fmt(lerp(0.05, 0.18, t))})`,
      '--lg-active-pill': `linear-gradient(180deg, rgba(255, 255, 255, ${fmt(lerp(0.14, 0.28, t))}) 0%, rgba(255, 255, 255, ${fmt(lerp(0.08, 0.12, t))}) 100%)`,
      '--lg-active-pill-shadow': `0 4px ${Math.round(lerp(8, 18, t))}px rgba(0, 0, 0, ${fmt(lerp(0.22, 0.44, t))}), inset 0 1px 0 rgba(255, 255, 255, ${fmt(lerp(0.12, 0.38, t))})`,
      '--pill-shadow': `0 ${Math.round(lerp(10, 22, t))}px ${Math.round(lerp(24, 52, t))}px rgba(0, 0, 0, ${fmt(lerp(0.42, 0.68, t))}), 0 4px 14px rgba(0, 0, 0, ${fmt(lerp(0.24, 0.44, t))}), 0 0 0 0.5px rgba(255, 255, 255, ${fmt(lerp(0.08, 0.16, t))})`,
      ...fluidBtnVars,
    };
  }

  return {
    '--lg-blur': `${blurPx}px`,
    '--lg-sat': `${satPct}%`,
    '--glass-bg': `rgba(252, 252, 255, ${fmt(lerp(0.98, 0.42, t))})`,
    '--glass-border': clean === 0 ? 'rgba(15, 23, 42, 0.09)' : `rgba(255, 255, 255, ${fmt(lerp(0.45, 0.9, t))})`,
    '--sticky-glass-bg': `rgba(255, 255, 255, ${fmt(lerp(0.99, 0.7, t))})`,
    '--lg-capsule-bg': `linear-gradient(180deg, rgba(255, 255, 255, ${fmt(lerp(0.99, 0.56, t))}) 0%, rgba(244, 247, 254, ${fmt(lerp(0.98, 0.34, t))}) 100%)`,
    '--lg-surface-bg': `linear-gradient(155deg, rgba(255, 255, 255, ${fmt(lerp(0.98, 0.5, t))}) 0%, rgba(242, 245, 253, ${fmt(lerp(0.96, 0.3, t))}) 100%)`,
    '--lg-specular':
      clean === 0
        ? 'none'
        : `inset 0 ${fmt(lerp(0.75, 1.5, t))}px 0 rgba(255, 255, 255, ${fmt(lerp(0.45, 0.98, t))}), inset 0 -0.75px 0 rgba(15, 23, 42, ${fmt(lerp(0.03, 0.09, t))}), inset ${fmt(lerp(0.5, 1.0, t))}px 0 0 rgba(255, 255, 255, ${fmt(lerp(0.25, 0.72, t))})`,
    '--lg-active-pill': `linear-gradient(180deg, rgba(255, 255, 255, ${fmt(lerp(0.98, 0.68, t))}) 0%, rgba(238, 242, 252, ${fmt(lerp(0.92, 0.44, t))}) 100%)`,
    '--lg-active-pill-shadow': `0 4px ${Math.round(lerp(8, 18, t))}px rgba(15, 23, 42, ${fmt(lerp(0.05, 0.12, t))}), inset 0 1px 0 rgba(255, 255, 255, ${fmt(lerp(0.5, 1.0, t))})`,
    '--pill-shadow': `0 ${Math.round(lerp(8, 18, t))}px ${Math.round(lerp(20, 42, t))}px rgba(15, 23, 42, ${fmt(lerp(0.07, 0.14, t))}), 0 3px 10px rgba(15, 23, 42, ${fmt(lerp(0.04, 0.08, t))}), 0 0 0 0.5px rgba(15, 23, 42, ${fmt(lerp(0.09, 0.06, t))})`,
    ...fluidBtnVars,
  };
}

export function applyLiquidGlassToDocument(intensity: number, isDark: boolean): void {
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  const vars = computeLiquidGlassVars(intensity, isDark);
  for (const [key, value] of Object.entries(vars)) {
    root.style.setProperty(key, value);
  }
}
