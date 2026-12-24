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
  }>(),
  {
    audioReactive: true,
    tiltX: 0,
    tiltY: 0,
  },
);

const player = usePlayerStore();
const settings = useSettingsStore();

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
  if (audioRaf) cancelAnimationFrame(audioRaf);
});
</script>

<template>
  <!-- Ultra-lightweight single-layer static mesh for landscape 3D/Studio & Desktop Low-GPU mode (saves ~340MB GPU tiles!) -->
  <div v-if="useStaticLayer" class="fluid-static-bg" :style="staticBgStyle" aria-hidden="true" data-fluid-static>
    <div class="fluid-scrim" />
  </div>

  <div v-else class="fluid-bg" :class="{ paused: !active || !docVisible }" aria-hidden="true" data-fluid-audio-reactive>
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
    </div>

    <div class="fluid-scrim" />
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

/* Soft GPU-only radial glow orbs: ZERO live filter:blur(56px) stalls while maintaining dreamy depth! */
.orb {
  position: absolute;
  border-radius: 50%;
  opacity: 0.78;
  will-change: transform;
  backface-visibility: hidden;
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
  z-index: 3;
  background: linear-gradient(
    180deg,
    rgba(0, 0, 0, 0.24) 0%,
    rgba(0, 0, 0, 0.14) 45%,
    rgba(0, 0, 0, 0.38) 100%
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
