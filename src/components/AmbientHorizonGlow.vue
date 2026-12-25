<script setup lang="ts">
import { computed } from 'vue';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';

const props = withDefaults(
  defineProps<{
    /** Optional workspace or page override accent hex (e.g. when switched to a third-party source workspace) */
    accentOverride?: string;
    /** Compact height variant for bottom sheets / modals */
    compact?: boolean;
  }>(),
  {
    accentOverride: '',
    compact: false,
  },
);

const player = usePlayerStore();
const settings = useSettingsStore();

const isEnabled = computed(
  () => settings.liquidGlassPreset !== 'off' && !settings.desktopLowGpuMode,
);

const primaryGlow = computed(() => {
  if (props.accentOverride) return props.accentOverride;
  return (
    player.palette?.fluidColors?.[0] ||
    (settings.isDark ? player.palette?.accentDark : player.palette?.accentLight) ||
    '#3456be'
  );
});

const secondaryGlow = computed(() => {
  if (props.accentOverride) return props.accentOverride;
  return player.palette?.fluidColors?.[1] || '#6b96ff';
});

const glowStyle = computed(() => ({
  '--ahg-c1': primaryGlow.value,
  '--ahg-c2': secondaryGlow.value,
}));
</script>

<template>
  <div
    v-if="isEnabled"
    class="ambient-horizon-glow pointer-events-none"
    :class="{ 'is-compact': compact }"
    :style="glowStyle"
    aria-hidden="true"
    data-ambient-horizon-glow
  />
</template>

<style scoped>
.ambient-horizon-glow {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  height: 260px;
  z-index: 0;
  pointer-events: none;
  opacity: 0.22;
  background:
    radial-gradient(72% 100% at 16% -12%, var(--ahg-c1, #3456be) 0%, transparent 72%),
    radial-gradient(64% 90% at 86% -8%, var(--ahg-c2, #6b96ff) 0%, transparent 70%);
  transition: opacity 420ms ease;
}

.dark .ambient-horizon-glow {
  opacity: 0.30;
}

.ambient-horizon-glow.is-compact {
  height: 180px;
  opacity: 0.18;
}

.dark .ambient-horizon-glow.is-compact {
  opacity: 0.26;
}
</style>
