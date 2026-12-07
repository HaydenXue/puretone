export type LiquidGlassPreset = 'off' | 'frosted' | 'liquid' | 'crystal';

export const DEFAULT_LIQUID_GLASS_PRESET: LiquidGlassPreset = 'liquid';
export const DEFAULT_LIQUID_GLASS_INTENSITY = 65;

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
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.14)',
      '--lg-fluid-btn-shadow': '0 4px 12px rgba(0, 0, 0, 0.24)',
    };
    if (isDark) {
      return {
        '--lg-blur': '0px',
        '--lg-sat': '100%',
        '--lg-veil-opacity': '1',
        '--lg-border-width': '0.75px',
        '--glass-bg': 'rgba(24, 24, 29, 0.99)',
        '--glass-border': 'rgba(255, 255, 255, 0.11)',
        '--sticky-glass-bg': 'rgba(12, 12, 16, 0.99)',
        '--lg-capsule-bg': 'linear-gradient(180deg, rgba(32, 32, 38, 0.99) 0%, rgba(24, 24, 29, 0.99) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(30, 30, 36, 0.99) 0%, rgba(22, 22, 27, 0.99) 100%)',
        '--lg-specular': 'none',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.14) 0%, rgba(255, 255, 255, 0.10) 100%)',
        '--lg-active-pill-shadow': '0 2px 6px rgba(0, 0, 0, 0.24)',
        '--pill-shadow': '0 10px 26px rgba(0, 0, 0, 0.44), 0 2px 8px rgba(0, 0, 0, 0.28), 0 0 0 0.5px rgba(255, 255, 255, 0.09)',
        ...fluidOff,
      };
    }
    return {
      '--lg-blur': '0px',
      '--lg-sat': '100%',
      '--lg-veil-opacity': '1',
      '--lg-border-width': '0.75px',
      '--glass-bg': 'rgba(255, 255, 255, 0.99)',
      '--glass-border': 'rgba(15, 23, 42, 0.10)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.99)',
      '--lg-capsule-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.99) 0%, rgba(246, 248, 252, 0.99) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.99) 0%, rgba(244, 246, 251, 0.99) 100%)',
      '--lg-specular': 'none',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(235, 239, 248, 0.96) 0%, rgba(228, 233, 245, 0.96) 100%)',
      '--lg-active-pill-shadow': '0 2px 6px rgba(15, 23, 42, 0.06)',
      '--pill-shadow': '0 8px 22px rgba(15, 23, 42, 0.09), 0 2px 6px rgba(15, 23, 42, 0.05), 0 0 0 0.5px rgba(15, 23, 42, 0.09)',
      ...fluidOff,
    };
  }

  if (preset === 'frosted') {
    const fluidFrosted = {
      '--lg-fluid-btn-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.24) 0%, rgba(255, 255, 255, 0.14) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.22)',
      '--lg-fluid-btn-shadow': 'inset 0 1px 0 rgba(255, 255, 255, 0.28), 0 5px 14px rgba(0, 0, 0, 0.18)',
    };
    if (isDark) {
      return {
        '--lg-blur': '24px',
        '--lg-sat': '165%',
        '--lg-veil-opacity': '0.52',
        '--lg-border-width': '0.75px',
        '--glass-bg': 'rgba(32, 33, 40, 0.78)',
        '--glass-border': 'rgba(255, 255, 255, 0.15)',
        '--sticky-glass-bg': 'rgba(14, 14, 18, 0.88)',
        '--lg-capsule-bg': 'linear-gradient(180deg, rgba(46, 48, 56, 0.80) 0%, rgba(24, 25, 31, 0.72) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(44, 46, 54, 0.76) 0%, rgba(24, 25, 31, 0.68) 100%)',
        '--lg-specular': 'inset 0 1px 0 rgba(255, 255, 255, 0.22), inset 0 -0.75px 0 rgba(0, 0, 0, 0.36)',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.18) 0%, rgba(255, 255, 255, 0.10) 100%)',
        '--lg-active-pill-shadow': '0 4px 12px rgba(0, 0, 0, 0.30), inset 0 1px 0 rgba(255, 255, 255, 0.24)',
        '--pill-shadow': '0 14px 36px rgba(0, 0, 0, 0.54), 0 4px 12px rgba(0, 0, 0, 0.32), 0 0 0 0.5px rgba(255, 255, 255, 0.10)',
        ...fluidFrosted,
      };
    }
    return {
      '--lg-blur': '24px',
      '--lg-sat': '165%',
      '--lg-veil-opacity': '0.52',
      '--lg-border-width': '0.75px',
      '--glass-bg': 'rgba(252, 253, 255, 0.78)',
      '--glass-border': 'rgba(255, 255, 255, 0.76)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.88)',
      '--lg-capsule-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.82) 0%, rgba(244, 247, 254, 0.70) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.80) 0%, rgba(242, 245, 253, 0.68) 100%)',
      '--lg-specular': 'inset 0 1px 0 rgba(255, 255, 255, 0.88), inset 0 -0.75px 0 rgba(15, 23, 42, 0.06)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.92) 0%, rgba(238, 242, 252, 0.78) 100%)',
      '--lg-active-pill-shadow': '0 3px 10px rgba(15, 23, 42, 0.08), inset 0 1px 0 rgba(255, 255, 255, 0.92)',
      '--pill-shadow': '0 12px 30px rgba(15, 23, 42, 0.10), 0 3px 10px rgba(15, 23, 42, 0.05), 0 0 0 0.5px rgba(15, 23, 42, 0.07)',
      ...fluidFrosted,
    };
  }

  if (preset === 'crystal') {
    const fluidCrystal = {
      '--lg-fluid-btn-bg': 'linear-gradient(165deg, rgba(255, 255, 255, 0.22) 0%, rgba(255, 255, 255, 0.05) 55%, rgba(255, 255, 255, 0.12) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.54)',
      '--lg-fluid-btn-shadow': 'inset 0 1.75px 0 rgba(255, 255, 255, 0.70), inset 0 -1px 0 rgba(0, 0, 0, 0.22), 0 10px 26px rgba(0, 0, 0, 0.28)',
    };
    if (isDark) {
      return {
        '--lg-blur': '9px',
        '--lg-sat': '290%',
        '--lg-veil-opacity': '0',
        '--lg-border-width': '1.25px',
        '--glass-bg': 'rgba(42, 46, 62, 0.20)',
        '--glass-border': 'rgba(255, 255, 255, 0.36)',
        '--sticky-glass-bg': 'rgba(12, 14, 22, 0.44)',
        '--lg-capsule-bg': 'linear-gradient(160deg, rgba(96, 106, 136, 0.26) 0%, rgba(24, 28, 40, 0.13) 56%, rgba(68, 76, 102, 0.20) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(84, 92, 120, 0.22) 0%, rgba(20, 24, 34, 0.12) 100%)',
        '--lg-specular': 'inset 0 1.75px 0 rgba(255, 255, 255, 0.50), inset 0 -1.25px 0 rgba(0, 0, 0, 0.50), inset 1.25px 0 0 rgba(255, 255, 255, 0.26), inset -1.25px 0 0 rgba(255, 255, 255, 0.18)',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.32) 0%, rgba(255, 255, 255, 0.10) 100%)',
        '--lg-active-pill-shadow': '0 6px 20px rgba(0, 0, 0, 0.44), inset 0 1.5px 0 rgba(255, 255, 255, 0.52)',
        '--pill-shadow': '0 22px 54px rgba(0, 0, 0, 0.64), 0 6px 18px rgba(0, 0, 0, 0.40), 0 0 0 0.5px rgba(255, 255, 255, 0.24)',
        ...fluidCrystal,
      };
    }
    return {
      '--lg-blur': '9px',
      '--lg-sat': '290%',
      '--lg-veil-opacity': '0',
      '--lg-border-width': '1.25px',
      '--glass-bg': 'rgba(255, 255, 255, 0.20)',
      '--glass-border': 'rgba(255, 255, 255, 0.94)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.48)',
      '--lg-capsule-bg': 'linear-gradient(160deg, rgba(255, 255, 255, 0.30) 0%, rgba(236, 244, 255, 0.12) 55%, rgba(255, 255, 255, 0.24) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.26) 0%, rgba(236, 244, 255, 0.11) 100%)',
      '--lg-specular': 'inset 0 2px 0 rgba(255, 255, 255, 0.98), inset 0 -1.25px 0 rgba(52, 86, 190, 0.15), inset 1.5px 0 0 rgba(255, 255, 255, 0.84), inset -1.5px 0 0 rgba(255, 255, 255, 0.64)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.62) 0%, rgba(235, 243, 255, 0.28) 100%)',
      '--lg-active-pill-shadow': '0 6px 18px rgba(15, 23, 42, 0.13), inset 0 1.5px 0 rgba(255, 255, 255, 0.98)',
      '--pill-shadow': '0 18px 46px rgba(15, 23, 42, 0.16), 0 4px 14px rgba(15, 23, 42, 0.08), 0 0 0 0.5px rgba(15, 23, 42, 0.08)',
      ...fluidCrystal,
    };
  }

  // Default: 'liquid' — Apple iOS 26 signature balanced translucent liquid glass
  const fluidLiquid = {
    '--lg-fluid-btn-bg': 'linear-gradient(170deg, rgba(255, 255, 255, 0.26) 0%, rgba(255, 255, 255, 0.09) 100%)',
    '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.38)',
    '--lg-fluid-btn-shadow': 'inset 0 1.35px 0 rgba(255, 255, 255, 0.48), 0 8px 20px rgba(0, 0, 0, 0.22)',
  };
  if (isDark) {
    return {
      '--lg-blur': '15px',
      '--lg-sat': '240%',
      '--lg-veil-opacity': '0.12',
      '--lg-border-width': '1px',
      '--glass-bg': 'rgba(38, 40, 52, 0.40)',
      '--glass-border': 'rgba(255, 255, 255, 0.24)',
      '--sticky-glass-bg': 'rgba(12, 13, 19, 0.64)',
      '--lg-capsule-bg': 'linear-gradient(170deg, rgba(64, 68, 86, 0.46) 0%, rgba(22, 24, 34, 0.28) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(56, 60, 76, 0.42) 0%, rgba(20, 22, 30, 0.26) 100%)',
      '--lg-specular': 'inset 0 1.4px 0 rgba(255, 255, 255, 0.36), inset 0 -1px 0 rgba(0, 0, 0, 0.48), inset 1px 0 0 rgba(255, 255, 255, 0.16), inset -1px 0 0 rgba(255, 255, 255, 0.10)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.25) 0%, rgba(255, 255, 255, 0.11) 100%)',
      '--lg-active-pill-shadow': '0 5px 16px rgba(0, 0, 0, 0.40), inset 0 1.25px 0 rgba(255, 255, 255, 0.38)',
      '--pill-shadow': '0 18px 46px rgba(0, 0, 0, 0.62), 0 4px 14px rgba(0, 0, 0, 0.38), 0 0 0 0.5px rgba(255, 255, 255, 0.16)',
      ...fluidLiquid,
    };
  }
  return {
    '--lg-blur': '15px',
    '--lg-sat': '240%',
    '--lg-veil-opacity': '0.12',
    '--lg-border-width': '1px',
    '--glass-bg': 'rgba(252, 253, 255, 0.42)',
    '--glass-border': 'rgba(255, 255, 255, 0.86)',
    '--sticky-glass-bg': 'rgba(255, 255, 255, 0.68)',
    '--lg-capsule-bg': 'linear-gradient(170deg, rgba(255, 255, 255, 0.48) 0%, rgba(240, 246, 255, 0.28) 100%)',
    '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.44) 0%, rgba(238, 244, 255, 0.26) 100%)',
    '--lg-specular': 'inset 0 1.5px 0 rgba(255, 255, 255, 0.96), inset 0 -1px 0 rgba(15, 23, 42, 0.10), inset 1px 0 0 rgba(255, 255, 255, 0.70), inset -1px 0 0 rgba(255, 255, 255, 0.46)',
    '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.78) 0%, rgba(236, 242, 254, 0.46) 100%)',
    '--lg-active-pill-shadow': '0 5px 16px rgba(15, 23, 42, 0.11), inset 0 1.25px 0 rgba(255, 255, 255, 0.98)',
    '--pill-shadow': '0 16px 40px rgba(15, 23, 42, 0.13), 0 3px 12px rgba(15, 23, 42, 0.07), 0 0 0 0.5px rgba(15, 23, 42, 0.07)',
    ...fluidLiquid,
  };
}

export function applyLiquidGlassToDocument(
  presetOrIntensity: LiquidGlassPreset | number,
  isDark: boolean,
): void {
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  const vars = computeLiquidGlassVars(presetOrIntensity, isDark);
  for (const [key, value] of Object.entries(vars)) {
    root.style.setProperty(key, value);
  }
}
