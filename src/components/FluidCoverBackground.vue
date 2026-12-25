<script lang="ts">
const MIST_LRU_MAX = 12;
const MIST_PASS1_SIZE = 32;
const MIST_PASS2_SIZE = 96;

const coverMistLru = new Map<string, string>();
const coverMistInflight = new Map<string, Promise<string | null>>();

function readCoverMistCache(url: string): string | undefined {
  const hit = coverMistLru.get(url);
  if (hit !== undefined) {
    coverMistLru.delete(url);
    coverMistLru.set(url, hit);
  }
  return hit;
}

function writeCoverMistCache(url: string, dataUrl: string) {
  if (coverMistLru.has(url)) coverMistLru.delete(url);
  coverMistLru.set(url, dataUrl);
  while (coverMistLru.size > MIST_LRU_MAX) {
    const oldest = coverMistLru.keys().next().value;
    if (oldest === undefined) break;
    coverMistLru.delete(oldest);
  }
}

/**
 * Generates a deeply pre-blurred 96x96 atmospheric mist texture from album art via two soft
 * offscreen canvas passes (zero per-frame GPU blur!). Gracefully returns null if CORS blocks
 * canvas readback or in headless environments.
 */
function buildBlurredCoverMistDataUrl(url: string): Promise<string | null> {
  const cleanUrl = String(url || '').trim();
  if (!cleanUrl || typeof document === 'undefined' || typeof Image === 'undefined') {
    return Promise.resolve(null);
  }

  const cached = readCoverMistCache(cleanUrl);
  if (cached) return Promise.resolve(cached);

  const pending = coverMistInflight.get(cleanUrl);
  if (pending) return pending;

  const task = new Promise<string | null>((resolve) => {
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.decoding = 'async';

    img.onload = () => {
      try {
        const c1 = document.createElement('canvas');
        c1.width = MIST_PASS1_SIZE;
        c1.height = MIST_PASS1_SIZE;
        const ctx1 = c1.getContext('2d');
        if (!ctx1) {
          resolve(null);
          return;
        }
        ctx1.imageSmoothingEnabled = true;
        ctx1.imageSmoothingQuality = 'high';
        if (typeof ctx1.filter === 'string') {
          ctx1.filter = 'blur(3px) saturate(1.42) brightness(0.92)';
        }
        ctx1.drawImage(img, 0, 0, MIST_PASS1_SIZE, MIST_PASS1_SIZE);

        const c2 = document.createElement('canvas');
        c2.width = MIST_PASS2_SIZE;
        c2.height = MIST_PASS2_SIZE;
        const ctx2 = c2.getContext('2d');
        if (!ctx2) {
          resolve(null);
          return;
        }
        ctx2.imageSmoothingEnabled = true;
        ctx2.imageSmoothingQuality = 'high';
        const hasCanvasFilter = typeof ctx2.filter === 'string';
        if (hasCanvasFilter) {
          ctx2.filter = 'blur(11px) saturate(1.24)';
          ctx2.drawImage(c1, -8, -8, MIST_PASS2_SIZE + 16, MIST_PASS2_SIZE + 16);
        } else {
          // Soft multi-tap fallback when ctx.filter is unavailable
          ctx2.globalAlpha = 1;
          ctx2.drawImage(c1, -6, -6, MIST_PASS2_SIZE + 12, MIST_PASS2_SIZE + 12);
          ctx2.globalAlpha = 0.28;
          ctx2.drawImage(c1, -12, -6, MIST_PASS2_SIZE + 18, MIST_PASS2_SIZE + 12);
          ctx2.drawImage(c1, 0, -12, MIST_PASS2_SIZE + 12, MIST_PASS2_SIZE + 18);
          ctx2.globalAlpha = 1;
        }

        const dataUrl = c2.toDataURL('image/jpeg', 0.74);
        if (dataUrl && dataUrl.startsWith('data:image/')) {
          writeCoverMistCache(cleanUrl, dataUrl);
          resolve(dataUrl);
          return;
        }
        resolve(null);
      } catch {
        // CORS taint or canvas readback unavailable -> gracefully fall back to fluid orbs only
        resolve(null);
      }
    };

    img.onerror = () => resolve(null);
    img.src = cleanUrl;
  }).finally(() => {
    coverMistInflight.delete(cleanUrl);
  });

  coverMistInflight.set(cleanUrl, task);
  return task;
}
</script>

<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import type { CoverPalette } from '@/types/music';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';

type FluidQuad = [string, string, string, string];

const DEFAULT_QUAD: FluidQuad = ['#233b86', '#192458', '#0e1638', '#241948'];

const props = withDefaults(
  defineProps<{
    active?: boolean;
    colors?: FluidQuad;
    palette?: CoverPalette;
    staticMode?: boolean;
    audioReactive?: boolean;
    tiltX?: number;
    tiltY?: number;
    coverUrl?: string;
    mistIntensity?: 'normal' | 'lyrics';
  }>(),
  {
    audioReactive: true,
    tiltX: 0,
    tiltY: 0,
    coverUrl: '',
    mistIntensity: 'normal',
  },
);

const player = usePlayerStore();
const settings = useSettingsStore();

const isLyricsMist = computed(() => props.mistIntensity === 'lyrics');

const targetColors = computed<FluidQuad>(() => {
  if (Array.isArray(props.colors) && props.colors.length === 4) {
    return props.colors;
  }
  if (Array.isArray(props.palette?.fluidColors) && props.palette.fluidColors.length === 4) {
    return props.palette.fluidColors;
  }
  return DEFAULT_QUAD;
});

const staticBgStyle = computed(() => {
  const c = targetColors.value;
  return {
    background: [
      `radial-gradient(circle at 22% 20%, ${c[0]} 0%, transparent 56%)`,
      `radial-gradient(circle at 82% 26%, ${c[1]} 0%, transparent 54%)`,
      `radial-gradient(circle at 26% 84%, ${c[2]} 0%, transparent 58%)`,
      `radial-gradient(circle at 80% 82%, ${c[3]} 0%, transparent 54%)`,
      '#0b0b0e',
    ].join(', '),
  };
});

const useStaticLayer = computed(() => Boolean(props.staticMode || settings.desktopLowGpuMode));
const docVisible = ref(typeof document === 'undefined' ? true : !document.hidden);

// Dual-buffer crossfading palette layers (A / B) so track changes NEVER hard-snap
// CSS variables inside radial-gradient() — works smoothly even on Android 8-11 Chrome 80+!
const layerAColors = ref<FluidQuad>([...targetColors.value] as FluidQuad);
const layerBColors = ref<FluidQuad>([...targetColors.value] as FluidQuad);
const activeSlot = ref<'a' | 'b'>('a');
let swapRaf = 0;

// Dual-buffer crossfading pre-blurred cover mist (A / B) synchronized with coverUrl
const mistLayerAUrl = ref('');
const mistLayerBUrl = ref('');
const activeMistSlot = ref<'a' | 'b'>('a');
let mistSwapRaf = 0;
let mistReqSeq = 0;

function commitMistUrl(nextDataUrl: string) {
  const currentVisible = activeMistSlot.value === 'a' ? mistLayerAUrl.value : mistLayerBUrl.value;
  if (nextDataUrl === currentVisible) return;

  if (mistSwapRaf) cancelAnimationFrame(mistSwapRaf);

  const flip = (target: 'a' | 'b') => {
    if (typeof requestAnimationFrame === 'function') {
      mistSwapRaf = requestAnimationFrame(() => {
        mistSwapRaf = 0;
        activeMistSlot.value = target;
      });
    } else {
      activeMistSlot.value = target;
    }
  };

  if (activeMistSlot.value === 'a') {
    mistLayerBUrl.value = nextDataUrl;
    flip('b');
  } else {
    mistLayerAUrl.value = nextDataUrl;
    flip('a');
  }
}

watch(
  () => [props.coverUrl, useStaticLayer.value] as const,
  ([nextUrl, isStatic]) => {
    const seq = ++mistReqSeq;
    const clean = String(nextUrl || '').trim();
    if (!clean || isStatic) {
      commitMistUrl('');
      return;
    }
    const cached = readCoverMistCache(clean);
    if (cached) {
      commitMistUrl(cached);
      return;
    }
    void buildBlurredCoverMistDataUrl(clean).then((dataUrl) => {
      if (seq !== mistReqSeq || useStaticLayer.value) return;
      commitMistUrl(dataUrl || '');
    });
  },
  { immediate: true },
);

// Coda FluidBackgroundMotion-inspired two-pole audio envelope (fast attack, smooth settle)
// Drives gentle optical breathing on the background orbs; settles cleanly to rest when paused (0% idle GPU).
const bassPulse = ref(0);
const melodyGlow = ref(0);
let envBass = 0;
let envMelody = 0;
let audioRaf = 0;
let lastAudioTs = 0;

function sampleAudioLevels(): { bass: number; melody: number } {
  const bins = player.audioSpectrum;
  if (!Array.isArray(bins) || !bins.length || !player.isPlaying) {
    return { bass: 0, melody: 0 };
  }
  const b0 = Number(bins[0] || 0);
  const b1 = Number(bins[1] || 0);
  const b2 = Number(bins[2] || 0);
  const rawBass = Math.max(0, Math.min(1, (b0 * 0.45 + b1 * 0.35 + b2 * 0.2)));
  let melSum = 0;
  let melCnt = 0;
  for (let i = 3; i < Math.min(9, bins.length); i += 1) {
    melSum += Number(bins[i] || 0);
    melCnt += 1;
  }
  const rawMel = melCnt > 0 ? Math.max(0, Math.min(1, melSum / melCnt)) : 0;
  // Noise floor 0.12 so quiet passages never shimmer
  const bass = Math.max(0, rawBass - 0.12) / 0.88;
  const melody = Math.max(0, rawMel - 0.12) / 0.88;
  return { bass, melody };
}

function tickAudioMotion(now: number) {
  audioRaf = 0;
  const dt = lastAudioTs > 0 ? Math.min(0.1, Math.max(0.004, (now - lastAudioTs) / 1000)) : 0.016;
  lastAudioTs = now;

  const running = Boolean(props.active && props.audioReactive && docVisible.value && !useStaticLayer.value);
  const sample = running ? sampleAudioLevels() : { bass: 0, melody: 0 };

  const bassTau = sample.bass > envBass ? 0.065 : 0.34;
  const melTau = sample.melody > envMelody ? 0.12 : 0.48;
  envBass += (sample.bass - envBass) * (1 - Math.exp(-dt / bassTau));
  envMelody += (sample.melody - envMelody) * (1 - Math.exp(-dt / melTau));

  if (envBass < 0.002 && sample.bass === 0) envBass = 0;
  if (envMelody < 0.002 && sample.melody === 0) envMelody = 0;

  bassPulse.value = envBass;
  melodyGlow.value = envMelody;

  const atRest = envBass === 0 && envMelody === 0;
  if (running && player.isPlaying) {
    audioRaf = requestAnimationFrame(tickAudioMotion);
  } else if (!atRest) {
    audioRaf = requestAnimationFrame(tickAudioMotion);
  } else {
    lastAudioTs = 0;
  }
}

function ensureAudioLoop() {
  if (audioRaf || typeof requestAnimationFrame === 'undefined') return;
  if (!props.audioReactive || useStaticLayer.value) return;
  lastAudioTs = performance.now();
  audioRaf = requestAnimationFrame(tickAudioMotion);
}

watch(
  () => [props.active, props.audioReactive, player.isPlaying, docVisible.value, useStaticLayer.value] as const,
  ([act, reactive, playing, vis, isStatic]) => {
    if (act && reactive && playing && vis && !isStatic) {
      ensureAudioLoop();
    } else if (envBass > 0 || envMelody > 0) {
      ensureAudioLoop();
    }
  },
  { immediate: true },
);

const motionWrapStyle = computed(() => {
  const px = -(Number(props.tiltX) || 0) * 18;
  const py = -(Number(props.tiltY) || 0) * 14;
  const breathScale = 1 + bassPulse.value * 0.075 + melodyGlow.value * 0.03;
  const brightOpacity = Math.min(1, 0.86 + melodyGlow.value * 0.14 + bassPulse.value * 0.08);
  return {
    transform: `translate3d(${px.toFixed(1)}px, ${py.toFixed(1)}px, 0) scale(${breathScale.toFixed(4)})`,
    opacity: brightOpacity.toFixed(3),
  };
});

function quadKey(q?: FluidQuad): string {
  return (q || DEFAULT_QUAD).join('|');
}

watch(
  targetColors,
  (next) => {
    const incoming: FluidQuad = [...next] as FluidQuad;
    const currentVisible = activeSlot.value === 'a' ? layerAColors.value : layerBColors.value;
    if (quadKey(incoming) === quadKey(currentVisible)) return;

    if (swapRaf) cancelAnimationFrame(swapRaf);

    if (activeSlot.value === 'a') {
      layerBColors.value = incoming;
      swapRaf = requestAnimationFrame(() => {
        swapRaf = 0;
        activeSlot.value = 'b';
      });
    } else {
      layerAColors.value = incoming;
      swapRaf = requestAnimationFrame(() => {
        swapRaf = 0;
        activeSlot.value = 'a';
      });
    }
  },
  { immediate: true, deep: true },
);

function onVisibility() {
  docVisible.value = !document.hidden;
}

onMounted(() => document.addEventListener('visibilitychange', onVisibility));
onUnmounted(() => {
  document.removeEventListener('visibilitychange', onVisibility);
  if (swapRaf) cancelAnimationFrame(swapRaf);
  if (mistSwapRaf) cancelAnimationFrame(mistSwapRaf);
  if (audioRaf) cancelAnimationFrame(audioRaf);
});
</script>

<template>
  <!-- Ultra-lightweight single-layer static mesh for landscape 3D/Studio & Desktop Low-GPU mode (saves ~340MB GPU tiles!) -->
  <div
    v-if="useStaticLayer"
    class="fluid-static-bg"
    :class="{ 'is-lyrics-mist': isLyricsMist }"
    :style="staticBgStyle"
    aria-hidden="true"
    data-fluid-static
    :data-fluid-mist-intensity="props.mistIntensity"
  >
    <div class="fluid-scrim" :class="{ 'is-lyrics-mist': isLyricsMist }" />
  </div>

  <div
    v-else
    class="fluid-bg"
    :class="{ paused: !active || !docVisible, 'is-lyrics-mist': isLyricsMist }"
    aria-hidden="true"
    data-fluid-audio-reactive
    :data-fluid-mist-intensity="props.mistIntensity"
  >
    <div class="fluid-motion-stage" :style="motionWrapStyle">
      <!-- Buffer Layer A -->
      <div class="fluid-layer" :class="{ 'is-front': activeSlot === 'a' }">
        <div
          class="fluid-base"
          :style="{ background: `radial-gradient(circle at 20% 20%, ${layerAColors[0]}, #0b0b0e 78%)` }"
        />
        <div
          class="orb orb-1"
          :style="{ background: `radial-gradient(circle at center, ${layerAColors[0]} 0%, transparent 66%)` }"
        />
        <div
          class="orb orb-2"
          :style="{ background: `radial-gradient(circle at center, ${layerAColors[1]} 0%, transparent 66%)` }"
        />
        <div
          class="orb orb-3"
          :style="{ background: `radial-gradient(circle at center, ${layerAColors[2]} 0%, transparent 68%)` }"
        />
        <div
          class="orb orb-4"
          :style="{ background: `radial-gradient(circle at center, ${layerAColors[3]} 0%, transparent 66%)` }"
        />
      </div>

      <!-- Buffer Layer B -->
      <div class="fluid-layer" :class="{ 'is-front': activeSlot === 'b' }">
        <div
          class="fluid-base"
          :style="{ background: `radial-gradient(circle at 20% 20%, ${layerBColors[0]}, #0b0b0e 78%)` }"
        />
        <div
          class="orb orb-1"
          :style="{ background: `radial-gradient(circle at center, ${layerBColors[0]} 0%, transparent 66%)` }"
        />
        <div
          class="orb orb-2"
          :style="{ background: `radial-gradient(circle at center, ${layerBColors[1]} 0%, transparent 66%)` }"
        />
        <div
          class="orb orb-3"
          :style="{ background: `radial-gradient(circle at center, ${layerBColors[2]} 0%, transparent 68%)` }"
        />
        <div
          class="orb orb-4"
          :style="{ background: `radial-gradient(circle at center, ${layerBColors[3]} 0%, transparent 66%)` }"
        />
      </div>

      <!-- Dual-Buffer Deep Pre-Blurred Cover Mist (96x96 cached dataURL, zero per-frame GPU blur!) -->
      <div class="fluid-mist-wrap" :class="{ 'is-lyrics-mist': isLyricsMist }" data-fluid-cover-mist>
        <div
          class="fluid-mist-layer"
          :class="{ 'is-front': activeMistSlot === 'a' && Boolean(mistLayerAUrl) }"
          :style="mistLayerAUrl ? { backgroundImage: `url(${mistLayerAUrl})` } : undefined"
        />
        <div
          class="fluid-mist-layer"
          :class="{ 'is-front': activeMistSlot === 'b' && Boolean(mistLayerBUrl) }"
          :style="mistLayerBUrl ? { backgroundImage: `url(${mistLayerBUrl})` } : undefined"
        />
      </div>
    </div>

    <div class="fluid-scrim" :class="{ 'is-lyrics-mist': isLyricsMist }" />
  </div>
</template>

<style scoped>
.fluid-static-bg {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  overflow: hidden;
  background: #0d0d10;
  z-index: 0;
}

.fluid-bg {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  overflow: hidden;
  background: #0d0d10;
  z-index: 0;
  contain: strict;
}

.fluid-motion-stage {
  position: absolute;
  top: -24px;
  right: -24px;
  bottom: -24px;
  left: -24px;
  will-change: transform, opacity;
  backface-visibility: hidden;
}

.fluid-layer {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  opacity: 0;
  z-index: 1;
  transition: opacity 780ms ease;
}

.fluid-layer.is-front {
  opacity: 1;
  z-index: 2;
}

.fluid-base {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
}

.fluid-mist-wrap {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 3;
  pointer-events: none;
  opacity: 0.34;
  transition: opacity 520ms ease;
}

.fluid-mist-wrap.is-lyrics-mist {
  opacity: 0.48;
}

.fluid-mist-layer {
  position: absolute;
  top: -8%;
  right: -8%;
  bottom: -8%;
  left: -8%;
  background-size: cover;
  background-position: center;
  background-repeat: no-repeat;
  opacity: 0;
  transition: opacity 820ms ease;
  backface-visibility: hidden;
}

.fluid-mist-layer.is-front {
  opacity: 1;
}

/* Soft GPU-only radial glow orbs: ZERO live filter:blur(56px) stalls while maintaining dreamy depth! */
.orb {
  position: absolute;
  border-radius: 50%;
  opacity: 0.78;
  will-change: transform;
  backface-visibility: hidden;
  transition: opacity 480ms ease;
}

.fluid-bg.is-lyrics-mist .orb {
  opacity: 0.64;
}

.orb-1 {
  width: 118vmin;
  height: 118vmin;
  top: -32%;
  left: -34%;
  animation: drift-a 20s ease-in-out infinite alternate;
}

.orb-2 {
  width: 112vmin;
  height: 112vmin;
  top: 12%;
  right: -40%;
  animation: drift-b 24s ease-in-out infinite alternate;
}

.orb-3 {
  width: 124vmin;
  height: 124vmin;
  bottom: -36%;
  left: -26%;
  animation: drift-c 27s ease-in-out infinite alternate;
}

.orb-4 {
  width: 102vmin;
  height: 102vmin;
  bottom: -6%;
  right: -28%;
  animation: drift-d 22s ease-in-out infinite alternate;
}

.fluid-scrim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 4;
  background: linear-gradient(
    180deg,
    rgba(0, 0, 0, 0.24) 0%,
    rgba(0, 0, 0, 0.14) 45%,
    rgba(0, 0, 0, 0.38) 100%
  );
  transition: background 420ms ease;
}

.fluid-scrim.is-lyrics-mist {
  background:
    radial-gradient(ellipse at 50% 38%, rgba(12, 15, 26, 0.22) 0%, rgba(7, 9, 18, 0.56) 100%),
    linear-gradient(
      180deg,
      rgba(8, 10, 18, 0.44) 0%,
      rgba(10, 13, 24, 0.32) 44%,
      rgba(6, 8, 15, 0.62) 100%
    );
}

/* Keep GPU layers intact while paused so opening sheets over NowPlaying never triggers a texture-teardown flash */
.fluid-bg.paused .orb {
  animation-play-state: paused;
}

.fluid-layer:not(.is-front) .orb {
  animation-play-state: paused;
  will-change: auto;
}

@keyframes drift-a {
  0% { transform: translate3d(0, 0, 0) scale(1); }
  100% { transform: translate3d(14%, 11%, 0) scale(1.14); }
}
@keyframes drift-b {
  0% { transform: translate3d(0, 0, 0) scale(1.04); }
  100% { transform: translate3d(-15%, -10%, 0) scale(0.94); }
}
@keyframes drift-c {
  0% { transform: translate3d(0, 0, 0) scale(1); }
  100% { transform: translate3d(12%, -12%, 0) scale(1.12); }
}
@keyframes drift-d {
  0% { transform: translate3d(0, 0, 0) scale(0.96); }
  100% { transform: translate3d(-12%, 11%, 0) scale(1.12); }
}
</style>
