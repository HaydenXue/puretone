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
 * Pure Chromium 80+ compatible 5-layer iOS 26 Liquid Glass optical token generator.
 * Uses ONLY rgba(), linear-gradient(), blur(), saturate(), brightness(), and contrast() —
 * ZERO color-mix(), oklch(), or oklab() so Android 8–15 WebViews render identically.
 *
 * 5-layer physical glass formula (never vanishes on pure #ffffff light OR #000000 OLED dark!):
 * 1. Optical backdrop lens: blur + high saturation + subtle brightness/contrast lift
 * 2. 3-stop convex meniscus body gradient (brighter top/bottom bevel, clearer middle lens)
 * 3. 1px specular refraction border + top/bottom inner glass bevel highlights
 * 4. Outer micro-contour ring (`--lg-outer-ring`) so capsules stand out crisply even on flat white/black
 * 5. Sculpted floating droplet active tab lens (`--lg-active-pill` + `--lg-active-pill-border`)
 */
export function computeLiquidGlassVars(
  presetOrIntensity: LiquidGlassPreset | number,
  isDark: boolean,
): Record<string, string> {
  const preset = sanitizeLiquidGlassPreset(presetOrIntensity);

  if (preset === 'off') {
    const fluidOff = {
      '--lg-fluid-btn-bg': 'linear-gradient(180deg, rgba(28, 30, 38, 0.90) 0%, rgba(18, 20, 28, 0.92) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.12)',
      '--lg-fluid-btn-shadow': '0 4px 12px rgba(0, 0, 0, 0.24)',
    };
    if (isDark) {
      return {
        '--lg-blur': '0px',
        '--lg-sat': '100%',
        '--lg-bright': '1',
        '--lg-contrast': '1',
        '--lg-veil-opacity': '1',
        '--lg-border-width': '0.5px',
        '--lg-outer-ring': '0 0 0 0.5px rgba(255, 255, 255, 0.08)',
        '--glass-bg': 'rgba(24, 24, 29, 0.99)',
        '--glass-border': 'rgba(255, 255, 255, 0.10)',
        '--sticky-glass-bg': 'rgba(12, 12, 16, 0.99)',
        '--lg-capsule-bg': 'linear-gradient(180deg, rgba(30, 31, 37, 0.99) 0%, rgba(24, 25, 30, 0.99) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(28, 29, 35, 0.99) 0%, rgba(22, 23, 28, 0.99) 100%)',
        '--lg-specular': 'none',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.13) 0%, rgba(255, 255, 255, 0.09) 100%)',
        '--lg-active-pill-border': 'rgba(255, 255, 255, 0.10)',
        '--lg-active-pill-shadow': '0 2px 6px rgba(0, 0, 0, 0.24)',
        '--pill-shadow': '0 10px 26px rgba(0, 0, 0, 0.44), 0 2px 8px rgba(0, 0, 0, 0.28)',
        ...fluidOff,
      };
    }
    return {
      '--lg-blur': '0px',
      '--lg-sat': '100%',
      '--lg-bright': '1',
      '--lg-contrast': '1',
      '--lg-veil-opacity': '1',
      '--lg-border-width': '0.5px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.09)',
      '--glass-bg': 'rgba(255, 255, 255, 0.99)',
      '--glass-border': 'rgba(15, 23, 42, 0.10)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.99)',
      '--lg-capsule-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.99) 0%, rgba(247, 249, 252, 0.99) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.99) 0%, rgba(245, 247, 252, 0.99) 100%)',
      '--lg-specular': 'none',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(235, 239, 248, 0.96) 0%, rgba(228, 233, 245, 0.96) 100%)',
      '--lg-active-pill-border': 'rgba(15, 23, 42, 0.08)',
      '--lg-active-pill-shadow': '0 1px 4px rgba(15, 23, 42, 0.05)',
      '--pill-shadow': '0 8px 22px rgba(15, 23, 42, 0.08), 0 2px 6px rgba(15, 23, 42, 0.04)',
      ...fluidOff,
    };
  }

  if (preset === 'frosted') {
    const fluidFrosted = {
      '--lg-fluid-btn-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.20) 0%, rgba(255, 255, 255, 0.12) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.16)',
      '--lg-fluid-btn-shadow': 'inset 0 1px 0 rgba(255, 255, 255, 0.20), 0 5px 14px rgba(0, 0, 0, 0.20)',
    };
    if (isDark) {
      return {
        '--lg-blur': '28px',
        '--lg-sat': '160%',
        '--lg-bright': '1.04',
        '--lg-contrast': '1.02',
        '--lg-veil-opacity': '0.52',
        '--lg-border-width': '1px',
        '--lg-outer-ring': '0 0 0 0.5px rgba(255, 255, 255, 0.10)',
        '--glass-bg': 'rgba(32, 34, 42, 0.80)',
        '--glass-border': 'rgba(255, 255, 255, 0.14)',
        '--sticky-glass-bg': 'rgba(14, 15, 20, 0.88)',
        '--lg-capsule-bg': 'linear-gradient(180deg, rgba(44, 46, 56, 0.82) 0%, rgba(26, 28, 36, 0.74) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(40, 42, 52, 0.78) 0%, rgba(24, 26, 34, 0.70) 100%)',
        '--lg-specular': 'inset 0 1px 0 rgba(255, 255, 255, 0.16), inset 0 -0.5px 0 rgba(0, 0, 0, 0.26)',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.18) 0%, rgba(255, 255, 255, 0.10) 100%)',
        '--lg-active-pill-border': 'rgba(255, 255, 255, 0.16)',
        '--lg-active-pill-shadow': '0 3px 10px rgba(0, 0, 0, 0.30), inset 0 1px 0 rgba(255, 255, 255, 0.18)',
        '--pill-shadow': '0 14px 34px rgba(0, 0, 0, 0.52), 0 3px 10px rgba(0, 0, 0, 0.30)',
        ...fluidFrosted,
      };
    }
    return {
      '--lg-blur': '28px',
      '--lg-sat': '165%',
      '--lg-bright': '1.02',
      '--lg-contrast': '1.01',
      '--lg-veil-opacity': '0.52',
      '--lg-border-width': '1px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.11)',
      '--glass-bg': 'rgba(252, 253, 255, 0.82)',
      '--glass-border': 'rgba(255, 255, 255, 0.78)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.88)',
      '--lg-capsule-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.86) 0%, rgba(244, 247, 254, 0.78) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.84) 0%, rgba(242, 246, 253, 0.74) 100%)',
      '--lg-specular': 'inset 0 1px 0 rgba(255, 255, 255, 0.85), inset 0 -1px 0 rgba(15, 23, 42, 0.05)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.90) 0%, rgba(238, 243, 253, 0.78) 100%)',
      '--lg-active-pill-border': 'rgba(15, 23, 42, 0.08)',
      '--lg-active-pill-shadow': '0 2px 8px rgba(15, 23, 42, 0.08), inset 0 1px 0 rgba(255, 255, 255, 0.92)',
      '--pill-shadow': '0 11px 28px rgba(15, 23, 42, 0.10), 0 3px 9px rgba(15, 23, 42, 0.05)',
      ...fluidFrosted,
    };
  }

  if (preset === 'crystal') {
    // Flagship iOS 26 Crystal Optical Lens: vivid refraction + sculpted 1px specular rim + outer micro-contour
    const fluidCrystal = {
      '--lg-fluid-btn-bg':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.22) 0%, rgba(255, 255, 255, 0.09) 50%, rgba(255, 255, 255, 0.15) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.34)',
      '--lg-fluid-btn-shadow':
        'inset 0 1.25px 0 rgba(255, 255, 255, 0.44), inset 0 -1px 0 rgba(145, 190, 255, 0.22), 0 8px 24px rgba(0, 0, 0, 0.28)',
    };
    if (isDark) {
      return {
        '--lg-blur': '16px',
        '--lg-sat': '240%',
        '--lg-bright': '1.18',
        '--lg-contrast': '1.06',
        '--lg-veil-opacity': '0.06',
        '--lg-border-width': '1px',
        '--lg-outer-ring': '0 0 0 0.5px rgba(0, 0, 0, 0.65)',
        '--glass-bg': 'rgba(34, 40, 56, 0.34)',
        '--glass-border': 'rgba(220, 235, 255, 0.30)',
        '--sticky-glass-bg': 'rgba(14, 16, 26, 0.58)',
        '--lg-capsule-bg':
          'linear-gradient(180deg, rgba(84, 94, 122, 0.44) 0%, rgba(24, 28, 42, 0.24) 48%, rgba(46, 54, 78, 0.36) 100%)',
        '--lg-surface-bg':
          'linear-gradient(160deg, rgba(78, 88, 114, 0.40) 0%, rgba(22, 26, 38, 0.22) 50%, rgba(42, 50, 72, 0.32) 100%)',
        '--lg-specular':
          'inset 0 1.25px 0 rgba(255, 255, 255, 0.44), inset 0 -1px 0 rgba(145, 190, 255, 0.22), inset 0 0 14px rgba(255, 255, 255, 0.06)',
        '--lg-active-pill':
          'linear-gradient(180deg, rgba(255, 255, 255, 0.30) 0%, rgba(205, 224, 255, 0.14) 52%, rgba(255, 255, 255, 0.20) 100%)',
        '--lg-active-pill-border': 'rgba(255, 255, 255, 0.34)',
        '--lg-active-pill-shadow':
          '0 6px 18px rgba(0, 0, 0, 0.42), inset 0 1.25px 0 rgba(255, 255, 255, 0.48), inset 0 -1px 0 rgba(145, 190, 255, 0.22)',
        '--pill-shadow': '0 18px 46px rgba(0, 0, 0, 0.64), 0 4px 14px rgba(0, 0, 0, 0.36)',
        ...fluidCrystal,
      };
    }
    return {
      '--lg-blur': '16px',
      '--lg-sat': '245%',
      '--lg-bright': '1.07',
      '--lg-contrast': '1.06',
      '--lg-veil-opacity': '0.06',
      '--lg-border-width': '1px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.14)',
      '--glass-bg': 'rgba(250, 252, 255, 0.42)',
      '--glass-border': 'rgba(255, 255, 255, 0.92)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.62)',
      '--lg-capsule-bg':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.62) 0%, rgba(235, 243, 255, 0.34) 46%, rgba(246, 250, 255, 0.50) 100%)',
      '--lg-surface-bg':
        'linear-gradient(160deg, rgba(255, 255, 255, 0.58) 0%, rgba(234, 242, 255, 0.30) 48%, rgba(245, 249, 255, 0.46) 100%)',
      '--lg-specular':
        'inset 0 1.5px 0 rgba(255, 255, 255, 0.96), inset 0 -1px 0 rgba(120, 148, 210, 0.20), inset 0 0 12px rgba(255, 255, 255, 0.28)',
      '--lg-active-pill':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.88) 0%, rgba(238, 245, 255, 0.56) 52%, rgba(255, 255, 255, 0.76) 100%)',
      '--lg-active-pill-border': 'rgba(255, 255, 255, 0.94)',
      '--lg-active-pill-shadow':
        '0 4px 14px rgba(15, 23, 42, 0.13), 0 0 0 0.5px rgba(15, 23, 42, 0.08), inset 0 1.5px 0 rgba(255, 255, 255, 0.98)',
      '--pill-shadow': '0 16px 40px rgba(15, 23, 42, 0.16), 0 4px 12px rgba(15, 23, 42, 0.08)',
      ...fluidCrystal,
    };
  }

  // 'liquid' — Apple iOS 26 Standard Sculpted Translucent Glass (rich body + luminous rim + legible on all pages)
  const fluidLiquid = {
    '--lg-fluid-btn-bg':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.20) 0%, rgba(255, 255, 255, 0.10) 52%, rgba(255, 255, 255, 0.14) 100%)',
    '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.26)',
    '--lg-fluid-btn-shadow':
      'inset 0 1px 0 rgba(255, 255, 255, 0.34), inset 0 -1px 0 rgba(145, 190, 255, 0.14), 0 6px 20px rgba(0, 0, 0, 0.24)',
  };
  if (isDark) {
    return {
      '--lg-blur': '24px',
      '--lg-sat': '210%',
      '--lg-bright': '1.12',
      '--lg-contrast': '1.05',
      '--lg-veil-opacity': '0.16',
      '--lg-border-width': '1px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(0, 0, 0, 0.58)',
      '--glass-bg': 'rgba(38, 42, 56, 0.54)',
      '--glass-border': 'rgba(255, 255, 255, 0.22)',
      '--sticky-glass-bg': 'rgba(14, 15, 23, 0.72)',
      '--lg-capsule-bg':
        'linear-gradient(180deg, rgba(68, 74, 96, 0.60) 0%, rgba(28, 31, 44, 0.42) 48%, rgba(44, 48, 66, 0.52) 100%)',
      '--lg-surface-bg':
        'linear-gradient(160deg, rgba(62, 68, 88, 0.56) 0%, rgba(26, 29, 40, 0.38) 50%, rgba(40, 44, 60, 0.48) 100%)',
      '--lg-specular':
        'inset 0 1px 0 rgba(255, 255, 255, 0.34), inset 0 -1px 0 rgba(145, 190, 255, 0.14), inset 0 0 10px rgba(255, 255, 255, 0.04)',
      '--lg-active-pill':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.25) 0%, rgba(210, 224, 255, 0.12) 54%, rgba(255, 255, 255, 0.17) 100%)',
      '--lg-active-pill-border': 'rgba(255, 255, 255, 0.26)',
      '--lg-active-pill-shadow':
        '0 4px 14px rgba(0, 0, 0, 0.38), inset 0 1px 0 rgba(255, 255, 255, 0.36)',
      '--pill-shadow': '0 16px 42px rgba(0, 0, 0, 0.58), 0 4px 12px rgba(0, 0, 0, 0.34)',
      ...fluidLiquid,
    };
  }
  return {
    '--lg-blur': '24px',
    '--lg-sat': '215%',
    '--lg-bright': '1.04',
    '--lg-contrast': '1.03',
    '--lg-veil-opacity': '0.16',
    '--lg-border-width': '1px',
    '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.12)',
    '--glass-bg': 'rgba(252, 253, 255, 0.62)',
    '--glass-border': 'rgba(255, 255, 255, 0.88)',
    '--sticky-glass-bg': 'rgba(255, 255, 255, 0.76)',
    '--lg-capsule-bg':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.74) 0%, rgba(240, 245, 255, 0.56) 48%, rgba(248, 251, 255, 0.66) 100%)',
    '--lg-surface-bg':
      'linear-gradient(160deg, rgba(255, 255, 255, 0.70) 0%, rgba(238, 244, 255, 0.52) 48%, rgba(247, 250, 255, 0.62) 100%)',
    '--lg-specular':
      'inset 0 1.25px 0 rgba(255, 255, 255, 0.94), inset 0 -1px 0 rgba(120, 148, 210, 0.15), inset 0 0 10px rgba(255, 255, 255, 0.22)',
    '--lg-active-pill':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.92) 0%, rgba(240, 246, 255, 0.68) 54%, rgba(255, 255, 255, 0.82) 100%)',
    '--lg-active-pill-border': 'rgba(255, 255, 255, 0.92)',
    '--lg-active-pill-shadow':
      '0 3px 12px rgba(15, 23, 42, 0.11), 0 0 0 0.5px rgba(15, 23, 42, 0.07), inset 0 1.25px 0 rgba(255, 255, 255, 0.96)',
    '--pill-shadow': '0 14px 36px rgba(15, 23, 42, 0.13), 0 3px 10px rgba(15, 23, 42, 0.06)',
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
