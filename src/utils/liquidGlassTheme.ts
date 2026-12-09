export type LiquidGlassPreset = 'off' | 'frosted' | 'liquid' | 'crystal';

export const DEFAULT_LIQUID_GLASS_PRESET: LiquidGlassPreset = 'crystal';
export const DEFAULT_LIQUID_GLASS_INTENSITY = 100;

export const LIQUID_GLASS_PRESETS: ReadonlyArray<LiquidGlassPreset> = [
  'off',
  'frosted',
  'liquid',
  'crystal',
];

/**
 * Normalizes either a discrete preset name OR a legacy numeric 0..100 slider value
 * into one of the 4 hand-tuned optical Liquid Glass presets.
 */
export function sanitizeLiquidGlassPreset(raw: unknown): LiquidGlassPreset {
  if (raw === 'off' || raw === 'frosted' || raw === 'liquid' || raw === 'crystal') {
    return raw;
  }
  if (typeof raw === 'number' || (typeof raw === 'string' && raw.trim() !== '' && Number.isFinite(Number(raw)))) {
    const n = Math.round(Number(raw));
    if (!Number.isFinite(n)) return DEFAULT_LIQUID_GLASS_PRESET;
    if (n <= 0) return 'off';
    if (n < 45) return 'frosted';
    if (n <= 80) return 'liquid';
    return 'crystal';
  }
  return DEFAULT_LIQUID_GLASS_PRESET;
}

export function sanitizeLiquidGlassIntensity(raw: unknown): number {
  if (raw === 'off') return 0;
  if (raw === 'frosted') return 35;
  if (raw === 'liquid') return 65;
  if (raw === 'crystal') return 100;
  if (raw === null || raw === undefined || raw === '') return DEFAULT_LIQUID_GLASS_INTENSITY;
  const n = Math.round(Number(raw));
  if (!Number.isFinite(n)) return DEFAULT_LIQUID_GLASS_INTENSITY;
  return Math.max(0, Math.min(100, n));
}

export function presetToLegacyIntensity(preset: LiquidGlassPreset): number {
  switch (preset) {
    case 'off':
      return 0;
    case 'frosted':
      return 35;
    case 'crystal':
      return 100;
    case 'liquid':
    default:
      return 65;
  }
}

/**
 * Pure Chromium 80+ compatible Liquid Glass optical preset token generator.
 * Uses ONLY rgba(), linear-gradient(), blur(), and saturate() — ZERO color-mix(), oklch(), or oklab().
 *
 * Each preset is hand-calibrated across fill opacity, optical blur radius, color saturation,
 * specular double-edge rim, and bottom-veil opacity so switching tiers produces an unmistakable
 * visual contrast on both Light and OLED Dark themes.
 */
export function computeLiquidGlassVars(
  presetOrIntensity: LiquidGlassPreset | number,
  isDark: boolean,
): Record<string, string> {
  const preset = sanitizeLiquidGlassPreset(presetOrIntensity);

  if (preset === 'off') {
    const fluidOff = {
      '--lg-fluid-btn-bg': 'linear-gradient(180deg, rgba(28, 30, 38, 0.90) 0%, rgba(18, 20, 28, 0.92) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.10)',
      '--lg-fluid-btn-shadow': '0 4px 12px rgba(0, 0, 0, 0.24)',
    };
    if (isDark) {
      return {
        '--lg-blur': '0px',
        '--lg-sat': '100%',
        '--lg-veil-opacity': '1',
        '--lg-border-width': '0.5px',
        '--glass-bg': 'rgba(24, 24, 29, 0.99)',
        '--glass-border': 'rgba(255, 255, 255, 0.09)',
        '--sticky-glass-bg': 'rgba(12, 12, 16, 0.99)',
        '--lg-capsule-bg': 'linear-gradient(180deg, rgba(30, 31, 37, 0.99) 0%, rgba(24, 25, 30, 0.99) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(28, 29, 35, 0.99) 0%, rgba(22, 23, 28, 0.99) 100%)',
        '--lg-specular': 'none',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.12) 0%, rgba(255, 255, 255, 0.09) 100%)',
        '--lg-active-pill-shadow': '0 2px 6px rgba(0, 0, 0, 0.24)',
        '--pill-shadow': '0 10px 26px rgba(0, 0, 0, 0.44), 0 2px 8px rgba(0, 0, 0, 0.28)',
        ...fluidOff,
      };
    }
    return {
      '--lg-blur': '0px',
      '--lg-sat': '100%',
      '--lg-veil-opacity': '1',
      '--lg-border-width': '0.5px',
      '--glass-bg': 'rgba(255, 255, 255, 0.99)',
      '--glass-border': 'rgba(15, 23, 42, 0.09)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.99)',
      '--lg-capsule-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.99) 0%, rgba(247, 249, 252, 0.99) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.99) 0%, rgba(245, 247, 252, 0.99) 100%)',
      '--lg-specular': 'none',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(235, 239, 248, 0.96) 0%, rgba(228, 233, 245, 0.96) 100%)',
      '--lg-active-pill-shadow': '0 1px 4px rgba(15, 23, 42, 0.05)',
      '--pill-shadow': '0 8px 22px rgba(15, 23, 42, 0.08), 0 2px 6px rgba(15, 23, 42, 0.04)',
      ...fluidOff,
    };
  }

  if (preset === 'frosted') {
    const fluidFrosted = {
      '--lg-fluid-btn-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.19) 0%, rgba(255, 255, 255, 0.12) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.14)',
      '--lg-fluid-btn-shadow': 'inset 0 0.5px 1.5px rgba(255, 255, 255, 0.16), 0 5px 14px rgba(0, 0, 0, 0.18)',
    };
    if (isDark) {
      return {
        '--lg-blur': '28px',
        '--lg-sat': '155%',
        '--lg-veil-opacity': '0.58',
        '--lg-border-width': '0.5px',
        '--glass-bg': 'rgba(32, 33, 40, 0.78)',
        '--glass-border': 'rgba(255, 255, 255, 0.10)',
        '--sticky-glass-bg': 'rgba(14, 14, 18, 0.88)',
        '--lg-capsule-bg': 'linear-gradient(180deg, rgba(40, 42, 50, 0.78) 0%, rgba(24, 25, 32, 0.72) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(38, 40, 48, 0.74) 0%, rgba(22, 24, 30, 0.68) 100%)',
        '--lg-specular': 'inset 0 0.5px 1.5px rgba(255, 255, 255, 0.10), inset 0 -0.5px 1px rgba(0, 0, 0, 0.24)',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.15) 0%, rgba(255, 255, 255, 0.09) 100%)',
        '--lg-active-pill-shadow': '0 3px 10px rgba(0, 0, 0, 0.28)',
        '--pill-shadow': '0 14px 34px rgba(0, 0, 0, 0.50), 0 3px 10px rgba(0, 0, 0, 0.28)',
        ...fluidFrosted,
      };
    }
    return {
      '--lg-blur': '28px',
      '--lg-sat': '155%',
      '--lg-veil-opacity': '0.58',
      '--lg-border-width': '0.5px',
      '--glass-bg': 'rgba(252, 253, 255, 0.80)',
      '--glass-border': 'rgba(15, 23, 42, 0.08)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.88)',
      '--lg-capsule-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.82) 0%, rgba(246, 248, 253, 0.74) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.80) 0%, rgba(244, 247, 253, 0.70) 100%)',
      '--lg-specular': 'inset 0 1px 1.5px rgba(255, 255, 255, 0.42)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.84) 0%, rgba(242, 245, 252, 0.72) 100%)',
      '--lg-active-pill-shadow': '0 2px 8px rgba(15, 23, 42, 0.07)',
      '--pill-shadow': '0 11px 28px rgba(15, 23, 42, 0.09), 0 3px 9px rgba(15, 23, 42, 0.04)',
      ...fluidFrosted,
    };
  }

  if (preset === 'crystal') {
    const fluidCrystal = {
      '--lg-fluid-btn-bg': 'linear-gradient(165deg, rgba(255, 255, 255, 0.11) 0%, rgba(255, 255, 255, 0.05) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.20)',
      '--lg-fluid-btn-shadow': 'inset 0 0.5px 2px rgba(255, 255, 255, 0.26), 0 8px 22px rgba(0, 0, 0, 0.24)',
    };
    if (isDark) {
      return {
        '--lg-blur': '18px',
        '--lg-sat': '230%',
        '--lg-veil-opacity': '0',
        '--lg-border-width': '0.5px',
        '--glass-bg': 'rgba(34, 38, 52, 0.26)',
        '--glass-border': 'rgba(255, 255, 255, 0.14)',
        '--sticky-glass-bg': 'rgba(12, 14, 22, 0.52)',
        '--lg-capsule-bg': 'linear-gradient(165deg, rgba(54, 60, 78, 0.30) 0%, rgba(20, 23, 33, 0.19) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(48, 54, 70, 0.26) 0%, rgba(18, 21, 30, 0.17) 100%)',
        '--lg-specular': 'inset 0 0.5px 2px rgba(255, 255, 255, 0.17), inset 0 -0.5px 1px rgba(0, 0, 0, 0.30)',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.21) 0%, rgba(255, 255, 255, 0.09) 100%)',
        '--lg-active-pill-shadow': '0 5px 16px rgba(0, 0, 0, 0.38), inset 0 0.5px 2px rgba(255, 255, 255, 0.20)',
        '--pill-shadow': '0 18px 46px rgba(0, 0, 0, 0.58), 0 4px 14px rgba(0, 0, 0, 0.34)',
        ...fluidCrystal,
      };
    }
    return {
      '--lg-blur': '18px',
      '--lg-sat': '230%',
      '--lg-veil-opacity': '0',
      '--lg-border-width': '0.5px',
      '--glass-bg': 'rgba(252, 253, 255, 0.28)',
      '--glass-border': 'rgba(15, 23, 42, 0.085)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.56)',
      '--lg-capsule-bg': 'linear-gradient(165deg, rgba(255, 255, 255, 0.34) 0%, rgba(238, 245, 255, 0.22) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.30) 0%, rgba(238, 245, 255, 0.19) 100%)',
      '--lg-specular': 'inset 0 1px 2.5px rgba(255, 255, 255, 0.52), inset 0 -0.5px 1px rgba(15, 23, 42, 0.05)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.48) 0%, rgba(236, 243, 255, 0.26) 100%)',
      '--lg-active-pill-shadow': '0 4px 14px rgba(15, 23, 42, 0.10), inset 0 0.5px 2px rgba(255, 255, 255, 0.50)',
      '--pill-shadow': '0 16px 40px rgba(15, 23, 42, 0.13), 0 4px 12px rgba(15, 23, 42, 0.06)',
      ...fluidCrystal,
    };
  }

  // Default: 'liquid' — Apple iOS 26 signature clean soft-focus translucent glass (zero white border halo!)
  const fluidLiquid = {
    '--lg-fluid-btn-bg': 'linear-gradient(170deg, rgba(255, 255, 255, 0.15) 0%, rgba(255, 255, 255, 0.08) 100%)',
    '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.17)',
    '--lg-fluid-btn-shadow': 'inset 0 0.5px 2px rgba(255, 255, 255, 0.22), 0 6px 18px rgba(0, 0, 0, 0.20)',
  };
  if (isDark) {
    return {
      '--lg-blur': '22px',
      '--lg-sat': '205%',
      '--lg-veil-opacity': '0.18',
      '--lg-border-width': '0.5px',
      '--glass-bg': 'rgba(34, 37, 48, 0.46)',
      '--glass-border': 'rgba(255, 255, 255, 0.12)',
      '--sticky-glass-bg': 'rgba(12, 13, 19, 0.68)',
      '--lg-capsule-bg': 'linear-gradient(170deg, rgba(48, 52, 66, 0.50) 0%, rgba(22, 24, 34, 0.38) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(44, 48, 60, 0.46) 0%, rgba(20, 22, 30, 0.34) 100%)',
      '--lg-specular': 'inset 0 0.5px 1.5px rgba(255, 255, 255, 0.14), inset 0 -0.5px 1px rgba(0, 0, 0, 0.28)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.18) 0%, rgba(255, 255, 255, 0.09) 100%)',
      '--lg-active-pill-shadow': '0 4px 14px rgba(0, 0, 0, 0.34), inset 0 0.5px 1.5px rgba(255, 255, 255, 0.16)',
      '--pill-shadow': '0 16px 40px rgba(0, 0, 0, 0.55), 0 4px 12px rgba(0, 0, 0, 0.32)',
      ...fluidLiquid,
    };
  }
  return {
    '--lg-blur': '22px',
    '--lg-sat': '205%',
    '--lg-veil-opacity': '0.18',
    '--lg-border-width': '0.5px',
    '--glass-bg': 'rgba(252, 253, 255, 0.52)',
    '--glass-border': 'rgba(15, 23, 42, 0.075)',
    '--sticky-glass-bg': 'rgba(255, 255, 255, 0.72)',
    '--lg-capsule-bg': 'linear-gradient(170deg, rgba(255, 255, 255, 0.58) 0%, rgba(242, 246, 255, 0.44) 100%)',
    '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.54) 0%, rgba(240, 245, 255, 0.40) 100%)',
    '--lg-specular': 'inset 0 1px 2px rgba(255, 255, 255, 0.48), inset 0 -0.5px 1px rgba(15, 23, 42, 0.04)',
    '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.66) 0%, rgba(240, 245, 255, 0.44) 100%)',
    '--lg-active-pill-shadow': '0 3px 12px rgba(15, 23, 42, 0.09), inset 0 0.5px 1.5px rgba(255, 255, 255, 0.52)',
    '--pill-shadow': '0 14px 36px rgba(15, 23, 42, 0.11), 0 3px 10px rgba(15, 23, 42, 0.05)',
    ...fluidLiquid,
  };
}

export function applyLiquidGlassToDocument(
  presetOrIntensity: LiquidGlassPreset | number,
  isDark: boolean,
): void {
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  const preset = sanitizeLiquidGlassPreset(presetOrIntensity);
  root.setAttribute('data-liquid-glass', preset);
  const vars = computeLiquidGlassVars(preset, isDark);
  for (const [key, value] of Object.entries(vars)) {
    root.style.setProperty(key, value);
  }
}
