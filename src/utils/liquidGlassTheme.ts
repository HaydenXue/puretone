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
        '--lg-blur-control': '0px',
        '--lg-blur-panel': '0px',
        '--lg-blur-surface': '0px',
        '--lg-sat': '100%',
        '--lg-bright': '1',
        '--lg-contrast': '1',
        '--lg-veil-opacity': '1',
        '--lg-refract-veil-opacity': '1',
        '--lg-refract-sat': '100%',
        '--lg-refract-bg': 'linear-gradient(180deg, rgba(30, 31, 37, 0.99) 0%, rgba(24, 25, 30, 0.99) 100%)',
        '--lg-refract-droplet-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.13) 0%, rgba(255, 255, 255, 0.09) 100%)',
        '--lg-refract-shadow': '0 0 0 0.5px rgba(255, 255, 255, 0.08), 0 10px 26px rgba(0, 0, 0, 0.44)',
        '--lg-border-width': '0.5px',
        '--lg-outer-ring': '0 0 0 0.5px rgba(255, 255, 255, 0.08)',
        '--lg-prism-rim': 'none',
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
      '--lg-blur-control': '0px',
      '--lg-blur-panel': '0px',
      '--lg-blur-surface': '0px',
      '--lg-sat': '100%',
      '--lg-bright': '1',
      '--lg-contrast': '1',
      '--lg-veil-opacity': '1',
      '--lg-refract-veil-opacity': '1',
      '--lg-refract-sat': '100%',
      '--lg-refract-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.99) 0%, rgba(247, 249, 252, 0.99) 100%)',
      '--lg-refract-droplet-bg': 'linear-gradient(180deg, rgba(235, 239, 248, 0.96) 0%, rgba(228, 233, 245, 0.96) 100%)',
      '--lg-refract-shadow': '0 0 0 0.5px rgba(15, 23, 42, 0.09), 0 8px 22px rgba(15, 23, 42, 0.08)',
      '--lg-border-width': '0.5px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.09)',
      '--lg-prism-rim': 'none',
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
        '--lg-blur': '32px',
        '--lg-blur-control': '26px',
        '--lg-blur-panel': '32px',
        '--lg-blur-surface': '44px',
        '--lg-sat': '175%',
        '--lg-bright': '1.02',
        '--lg-contrast': '1.01',
        '--lg-veil-opacity': '0.90',
        '--lg-refract-veil-opacity': '0.90',
        '--lg-refract-sat': '175%',
        '--lg-refract-bg': 'linear-gradient(180deg, rgba(42, 44, 54, 0.90) 0%, rgba(24, 26, 34, 0.86) 100%)',
        '--lg-refract-droplet-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.18) 0%, rgba(255, 255, 255, 0.10) 100%)',
        '--lg-refract-shadow': '0 0 0 0.5px rgba(255, 255, 255, 0.10), 0 14px 34px rgba(0, 0, 0, 0.52)',
        '--lg-border-width': '1px',
        '--lg-outer-ring': '0 0 0 0.5px rgba(255, 255, 255, 0.10)',
        '--lg-prism-rim': 'inset 0 1px 0 rgba(255, 255, 255, 0.14)',
        '--glass-bg': 'rgba(30, 32, 40, 0.88)',
        '--glass-border': 'rgba(255, 255, 255, 0.14)',
        '--sticky-glass-bg': 'rgba(14, 15, 20, 0.92)',
        '--lg-capsule-bg': 'linear-gradient(180deg, rgba(42, 44, 54, 0.90) 0%, rgba(24, 26, 34, 0.86) 100%)',
        '--lg-surface-bg': 'linear-gradient(155deg, rgba(38, 40, 50, 0.88) 0%, rgba(22, 24, 32, 0.84) 100%)',
        '--lg-specular': 'inset 0 1px 0 rgba(255, 255, 255, 0.16), inset 0 -0.5px 0 rgba(0, 0, 0, 0.26)',
        '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.18) 0%, rgba(255, 255, 255, 0.10) 100%)',
        '--lg-active-pill-border': 'rgba(255, 255, 255, 0.16)',
        '--lg-active-pill-shadow': '0 3px 10px rgba(0, 0, 0, 0.30), inset 0 1px 0 rgba(255, 255, 255, 0.18)',
        '--pill-shadow': '0 14px 34px rgba(0, 0, 0, 0.52), 0 3px 10px rgba(0, 0, 0, 0.30)',
        ...fluidFrosted,
      };
    }
    return {
      '--lg-blur': '32px',
      '--lg-blur-control': '26px',
      '--lg-blur-panel': '32px',
      '--lg-blur-surface': '44px',
      '--lg-sat': '175%',
      '--lg-bright': '1.01',
      '--lg-contrast': '1.01',
      '--lg-veil-opacity': '0.90',
      '--lg-refract-veil-opacity': '0.90',
      '--lg-refract-sat': '175%',
      '--lg-refract-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.92) 0%, rgba(246, 248, 253, 0.88) 100%)',
      '--lg-refract-droplet-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.96) 0%, rgba(238, 243, 253, 0.88) 100%)',
      '--lg-refract-shadow': '0 0 0 0.5px rgba(15, 23, 42, 0.11), 0 11px 28px rgba(15, 23, 42, 0.11)',
      '--lg-border-width': '1px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.11)',
      '--lg-prism-rim': 'inset 0 1px 0 rgba(255, 255, 255, 0.90)',
      '--glass-bg': 'rgba(252, 253, 255, 0.90)',
      '--glass-border': 'rgba(255, 255, 255, 0.86)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.92)',
      '--lg-capsule-bg': 'linear-gradient(180deg, rgba(255, 255, 255, 0.92) 0%, rgba(246, 248, 253, 0.88) 100%)',
      '--lg-surface-bg': 'linear-gradient(155deg, rgba(255, 255, 255, 0.90) 0%, rgba(244, 247, 253, 0.86) 100%)',
      '--lg-specular': 'inset 0 1px 0 rgba(255, 255, 255, 0.92), inset 0 -1px 0 rgba(15, 23, 42, 0.05)',
      '--lg-active-pill': 'linear-gradient(180deg, rgba(255, 255, 255, 0.96) 0%, rgba(238, 243, 253, 0.88) 100%)',
      '--lg-active-pill-border': 'rgba(15, 23, 42, 0.08)',
      '--lg-active-pill-shadow': '0 2px 8px rgba(15, 23, 42, 0.08), inset 0 1px 0 rgba(255, 255, 255, 0.95)',
      '--pill-shadow': '0 11px 28px rgba(15, 23, 42, 0.11), 0 3px 9px rgba(15, 23, 42, 0.05)',
      ...fluidFrosted,
    };
  }

  if (preset === 'crystal') {
    // True Apple iOS 26 Ultra-Clear Water-Droplet Crystal Liquid Glass:
    // Ultra-transparent meniscus water body (12%-28% light / 14%-28% dark) + whisper-soft 14px CSS
    // fallback (or 2.5px preBlur Snell optical refraction when optical lens is active) lets vibrant
    // album art and light refract crisply through floating capsules like clear water droplets on glass.
    const fluidCrystal = {
      '--lg-fluid-btn-bg':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.24) 0%, rgba(255, 255, 255, 0.07) 48%, rgba(255, 255, 255, 0.14) 100%)',
      '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.36)',
      '--lg-fluid-btn-shadow':
        'inset 0 1.5px 0 rgba(255, 255, 255, 0.54), inset 0 -1px 0 rgba(145, 200, 255, 0.26), 0 8px 24px rgba(0, 0, 0, 0.24)',
    };
    if (isDark) {
      return {
        '--lg-blur': '16px',
        '--lg-blur-control': '14px',
        '--lg-blur-panel': '20px',
        '--lg-blur-surface': '28px',
        '--lg-sat': '230%',
        '--lg-bright': '1.10',
        '--lg-contrast': '1.05',
        '--lg-veil-opacity': '0.12',
        '--lg-refract-veil-opacity': '0.10',
        '--lg-refract-sat': '225%',
        '--lg-refract-bg':
          'linear-gradient(180deg, rgba(255, 255, 255, 0.14) 0%, rgba(16, 20, 32, 0.16) 44%, rgba(28, 36, 56, 0.24) 100%)',
        '--lg-refract-droplet-bg':
          'linear-gradient(180deg, rgba(255, 255, 255, 0.28) 0%, rgba(205, 232, 255, 0.12) 52%, rgba(255, 255, 255, 0.22) 100%)',
        '--lg-refract-shadow':
          'inset 0 1.5px 1px rgba(235, 246, 255, 0.46), inset 0 -1.25px 1px rgba(170, 215, 255, 0.24), inset 0 0 18px rgba(190, 224, 255, 0.08), 0 0 0 0.5px rgba(255, 255, 255, 0.18), 0 14px 36px rgba(0, 0, 0, 0.44), 0 4px 12px rgba(0, 0, 0, 0.22)',
        '--lg-border-width': '1px',
        '--lg-outer-ring': '0 0 0 0.5px rgba(255, 255, 255, 0.16)',
        '--lg-prism-rim':
          'inset 0 1.5px 0 rgba(225, 242, 255, 0.44), inset 0 -1px 0 rgba(255, 198, 228, 0.20)',
        '--glass-bg': 'rgba(22, 26, 40, 0.26)',
        '--glass-border': 'rgba(255, 255, 255, 0.28)',
        '--sticky-glass-bg': 'rgba(12, 14, 22, 0.50)',
        '--lg-capsule-bg':
          'linear-gradient(180deg, rgba(255, 255, 255, 0.16) 0%, rgba(18, 22, 36, 0.20) 46%, rgba(32, 40, 62, 0.28) 100%)',
        '--lg-surface-bg':
          'linear-gradient(160deg, rgba(36, 42, 60, 0.42) 0%, rgba(18, 21, 32, 0.34) 52%, rgba(28, 34, 50, 0.38) 100%)',
        '--lg-sheet-glass-bg':
          'linear-gradient(180deg, rgba(24, 27, 38, 0.80) 0%, rgba(15, 17, 25, 0.86) 100%)',
        '--lg-stage-sheet-bg':
          'linear-gradient(180deg, rgba(24, 29, 44, 0.72) 0%, rgba(14, 17, 28, 0.80) 100%)',
        '--lg-specular':
          'inset 0 1.5px 0 rgba(230, 244, 255, 0.46), inset 0 -1px 0 rgba(255, 196, 224, 0.20), inset 0 0 16px rgba(175, 215, 255, 0.10)',
        '--lg-active-pill':
          'linear-gradient(180deg, rgba(255, 255, 255, 0.28) 0%, rgba(215, 236, 255, 0.13) 52%, rgba(255, 255, 255, 0.22) 100%)',
        '--lg-active-pill-border': 'rgba(255, 255, 255, 0.32)',
        '--lg-active-pill-shadow':
          '0 4px 14px rgba(0, 0, 0, 0.28), inset 0 1.5px 0 rgba(255, 255, 255, 0.44)',
        '--lg-text-halo': '0 1px 6px rgba(0, 0, 0, 0.46)',
        '--pill-shadow': '0 14px 36px rgba(0, 0, 0, 0.44), 0 4px 12px rgba(0, 0, 0, 0.22)',
        ...fluidCrystal,
      };
    }
    return {
      '--lg-blur': '16px',
      '--lg-blur-control': '14px',
      '--lg-blur-panel': '20px',
      '--lg-blur-surface': '28px',
      '--lg-sat': '235%',
      '--lg-bright': '1.06',
      '--lg-contrast': '1.04',
      '--lg-veil-opacity': '0.12',
      '--lg-refract-veil-opacity': '0.10',
      '--lg-refract-sat': '225%',
      '--lg-refract-bg':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.28) 0%, rgba(240, 248, 255, 0.12) 48%, rgba(255, 255, 255, 0.22) 100%)',
      '--lg-refract-droplet-bg':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.56) 0%, rgba(236, 246, 255, 0.28) 52%, rgba(255, 255, 255, 0.46) 100%)',
      '--lg-refract-shadow':
        'inset 0 1.5px 1px rgba(255, 255, 255, 0.98), inset 0 -1.25px 1px rgba(120, 175, 255, 0.28), inset 0 0 18px rgba(255, 255, 255, 0.24), 0 0 0 0.5px rgba(15, 23, 42, 0.10), 0 12px 32px rgba(15, 23, 42, 0.11), 0 3px 10px rgba(15, 23, 42, 0.05)',
      '--lg-border-width': '1px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.10)',
      '--lg-prism-rim':
        'inset 0 1.5px 0 rgba(255, 255, 255, 0.98), inset 0 -1px 0 rgba(120, 175, 255, 0.24)',
      '--glass-bg': 'rgba(255, 255, 255, 0.26)',
      '--glass-border': 'rgba(255, 255, 255, 0.84)',
      '--sticky-glass-bg': 'rgba(255, 255, 255, 0.52)',
      '--lg-capsule-bg':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.32) 0%, rgba(242, 248, 255, 0.16) 50%, rgba(252, 254, 255, 0.26) 100%)',
      '--lg-surface-bg':
        'linear-gradient(160deg, rgba(255, 255, 255, 0.44) 0%, rgba(244, 248, 255, 0.30) 52%, rgba(250, 252, 255, 0.38) 100%)',
      '--lg-sheet-glass-bg':
        'linear-gradient(180deg, rgba(252, 253, 255, 0.80) 0%, rgba(244, 246, 252, 0.86) 100%)',
      '--lg-stage-sheet-bg':
        'linear-gradient(180deg, rgba(24, 29, 44, 0.72) 0%, rgba(14, 17, 28, 0.80) 100%)',
      '--lg-specular':
        'inset 0 1.5px 0 rgba(255, 255, 255, 0.98), inset 0 -1px 0 rgba(110, 168, 245, 0.24), inset 0 0 16px rgba(255, 255, 255, 0.26)',
      '--lg-active-pill':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.60) 0%, rgba(240, 248, 255, 0.34) 52%, rgba(255, 255, 255, 0.50) 100%)',
      '--lg-active-pill-border': 'rgba(255, 255, 255, 0.90)',
      '--lg-active-pill-shadow':
        '0 3px 12px rgba(15, 23, 42, 0.09), inset 0 1.5px 0 rgba(255, 255, 255, 0.98)',
      '--lg-text-halo': '0 1px 6px rgba(255, 255, 255, 0.72)',
      '--pill-shadow': '0 12px 32px rgba(15, 23, 42, 0.11), 0 3px 10px rgba(15, 23, 42, 0.05)',
      ...fluidCrystal,
    };
  }

  // 'liquid' — Apple iOS 26 Balanced Translucent Glass (~45% translucency)
  const fluidLiquid = {
    '--lg-fluid-btn-bg':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.20) 0%, rgba(255, 255, 255, 0.10) 52%, rgba(255, 255, 255, 0.14) 100%)',
    '--lg-fluid-btn-border': 'rgba(255, 255, 255, 0.26)',
    '--lg-fluid-btn-shadow':
      'inset 0 1px 0 rgba(255, 255, 255, 0.34), inset 0 -1px 0 rgba(145, 190, 255, 0.14), 0 6px 20px rgba(0, 0, 0, 0.24)',
  };
  if (isDark) {
    return {
      '--lg-blur': '26px',
      '--lg-blur-control': '22px',
      '--lg-blur-panel': '26px',
      '--lg-blur-surface': '40px',
      '--lg-sat': '195%',
      '--lg-bright': '1.06',
      '--lg-contrast': '1.03',
      '--lg-veil-opacity': '0.42',
      '--lg-refract-veil-opacity': '0.32',
      '--lg-refract-sat': '180%',
      '--lg-refract-bg':
        'linear-gradient(180deg, rgba(46, 50, 66, 0.50) 0%, rgba(22, 24, 34, 0.40) 52%, rgba(34, 38, 52, 0.46) 100%)',
      '--lg-refract-droplet-bg':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.22) 0%, rgba(210, 224, 255, 0.12) 54%, rgba(255, 255, 255, 0.16) 100%)',
      '--lg-refract-shadow':
        'inset 0 1px 0 rgba(255, 255, 255, 0.24), inset 0 -1px 0 rgba(145, 190, 255, 0.12), 0 0 0 0.5px rgba(0, 0, 0, 0.54), 0 14px 36px rgba(0, 0, 0, 0.50), 0 4px 12px rgba(0, 0, 0, 0.28)',
      '--lg-border-width': '1px',
      '--lg-outer-ring': '0 0 0 0.5px rgba(255, 255, 255, 0.10)',
      '--lg-prism-rim':
        'inset 0 1px 0 rgba(195, 224, 255, 0.30), inset 0 -1px 0 rgba(255, 190, 218, 0.14)',
      '--glass-bg': 'rgba(30, 34, 46, 0.52)',
      '--glass-border': 'rgba(255, 255, 255, 0.20)',
      '--sticky-glass-bg': 'rgba(14, 15, 23, 0.72)',
      '--lg-capsule-bg':
        'linear-gradient(180deg, rgba(50, 54, 70, 0.56) 0%, rgba(24, 26, 38, 0.46) 52%, rgba(36, 40, 54, 0.52) 100%)',
      '--lg-surface-bg':
        'linear-gradient(160deg, rgba(44, 48, 62, 0.62) 0%, rgba(22, 24, 34, 0.54) 52%, rgba(32, 36, 48, 0.58) 100%)',
      '--lg-sheet-glass-bg':
        'linear-gradient(180deg, rgba(24, 26, 36, 0.86) 0%, rgba(16, 18, 25, 0.90) 100%)',
      '--lg-stage-sheet-bg':
        'linear-gradient(180deg, rgba(22, 26, 40, 0.78) 0%, rgba(13, 16, 26, 0.86) 100%)',
      '--lg-specular':
        'inset 0 1px 0 rgba(255, 255, 255, 0.28), inset 0 -1px 0 rgba(145, 190, 255, 0.12), inset 0 0 10px rgba(255, 255, 255, 0.04)',
      '--lg-active-pill':
        'linear-gradient(180deg, rgba(255, 255, 255, 0.22) 0%, rgba(210, 224, 255, 0.12) 54%, rgba(255, 255, 255, 0.16) 100%)',
      '--lg-active-pill-border': 'rgba(255, 255, 255, 0.22)',
      '--lg-active-pill-shadow':
        '0 4px 14px rgba(0, 0, 0, 0.34), inset 0 1px 0 rgba(255, 255, 255, 0.30)',
      '--lg-text-halo': '0 1px 4px rgba(0, 0, 0, 0.32)',
      '--pill-shadow': '0 14px 36px rgba(0, 0, 0, 0.52), 0 4px 12px rgba(0, 0, 0, 0.28)',
      ...fluidLiquid,
    };
  }
  return {
    '--lg-blur': '26px',
    '--lg-blur-control': '22px',
    '--lg-blur-panel': '26px',
    '--lg-blur-surface': '40px',
    '--lg-sat': '195%',
    '--lg-bright': '1.03',
    '--lg-contrast': '1.02',
    '--lg-veil-opacity': '0.44',
    '--lg-refract-veil-opacity': '0.32',
    '--lg-refract-sat': '180%',
    '--lg-refract-bg':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.54) 0%, rgba(244, 248, 255, 0.40) 52%, rgba(252, 253, 255, 0.48) 100%)',
    '--lg-refract-droplet-bg':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.76) 0%, rgba(240, 246, 255, 0.54) 54%, rgba(255, 255, 255, 0.68) 100%)',
    '--lg-refract-shadow':
      'inset 0 1px 0 rgba(255, 255, 255, 0.88), inset 0 -1px 0 rgba(120, 148, 210, 0.14), 0 0 0 0.5px rgba(15, 23, 42, 0.11), 0 12px 32px rgba(15, 23, 42, 0.12), 0 3px 10px rgba(15, 23, 42, 0.06)',
    '--lg-border-width': '1px',
    '--lg-outer-ring': '0 0 0 0.5px rgba(15, 23, 42, 0.11)',
    '--lg-prism-rim':
      'inset 0 1.25px 0 rgba(255, 255, 255, 0.94), inset 0 -1px 0 rgba(120, 155, 225, 0.16)',
    '--glass-bg': 'rgba(252, 253, 255, 0.54)',
    '--glass-border': 'rgba(255, 255, 255, 0.84)',
    '--sticky-glass-bg': 'rgba(255, 255, 255, 0.74)',
    '--lg-capsule-bg':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.58) 0%, rgba(244, 248, 255, 0.46) 52%, rgba(250, 252, 255, 0.52) 100%)',
    '--lg-surface-bg':
      'linear-gradient(160deg, rgba(255, 255, 255, 0.64) 0%, rgba(242, 246, 255, 0.54) 52%, rgba(248, 251, 255, 0.60) 100%)',
    '--lg-sheet-glass-bg':
      'linear-gradient(180deg, rgba(252, 253, 255, 0.86) 0%, rgba(245, 247, 252, 0.90) 100%)',
    '--lg-stage-sheet-bg':
      'linear-gradient(180deg, rgba(22, 26, 40, 0.78) 0%, rgba(13, 16, 26, 0.86) 100%)',
    '--lg-specular':
      'inset 0 1.25px 0 rgba(255, 255, 255, 0.94), inset 0 -1px 0 rgba(120, 148, 210, 0.14), inset 0 0 10px rgba(255, 255, 255, 0.22)',
    '--lg-active-pill':
      'linear-gradient(180deg, rgba(255, 255, 255, 0.82) 0%, rgba(240, 246, 255, 0.66) 54%, rgba(255, 255, 255, 0.76) 100%)',
    '--lg-active-pill-border': 'rgba(15, 23, 42, 0.08)',
    '--lg-active-pill-shadow':
      '0 3px 10px rgba(15, 23, 42, 0.10), inset 0 1.25px 0 rgba(255, 255, 255, 0.96)',
    '--lg-text-halo': '0 1px 4px rgba(255, 255, 255, 0.50)',
    '--pill-shadow': '0 12px 32px rgba(15, 23, 42, 0.12), 0 3px 10px rgba(15, 23, 42, 0.06)',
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
