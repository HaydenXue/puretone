<script setup lang="ts">
import { computed, ref } from 'vue';
import { Icon } from '@iconify/vue';
import iconWaveSine from '@iconify/icons-tabler/wave-sine';
import iconVolume from '@iconify/icons-tabler/volume';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconMoon from '@iconify/icons-tabler/moon';
import iconCheck from '@iconify/icons-tabler/check';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import type { TransitionModeId } from '@/native/echoPlayer';
import { useSettingsStore } from '@/stores/settings';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';

withDefaults(
  defineProps<{
    compact?: boolean;
  }>(),
  {
    compact: false,
  },
);

const settings = useSettingsStore();
const player = usePlayerStore();
const { t } = useI18n();

const modeMenuOpen = ref(false);

const transitionModes = computed<Array<{ id: TransitionModeId; label: string; desc: string }>>(() => [
  { id: 'rhythm', label: t('settings.transitionMode.rhythm'), desc: t('settings.transitionDesc.rhythm') },
  { id: 'natural', label: t('settings.transitionMode.natural'), desc: t('settings.transitionDesc.natural') },
  { id: 'fade', label: t('settings.transitionMode.fade'), desc: t('settings.transitionDesc.fade') },
  { id: 'gapless', label: t('settings.transitionMode.gapless'), desc: t('settings.transitionDesc.gapless') },
  { id: 'off', label: t('settings.transitionMode.off'), desc: t('settings.transitionDesc.off') },
]);

const activeTransitionMeta = computed(
  () => transitionModes.value.find((m) => m.id === settings.transitionMode) || transitionModes.value[0],
);

const isDualOverlapMode = computed(
  () =>
    settings.transitionMode === 'rhythm' ||
    settings.transitionMode === 'natural' ||
    settings.transitionMode === 'fade',
);

const fadeInPercent = computed(() => {
  const min = 200;
  const max = 3000;
  return Math.max(0, Math.min(100, ((settings.playbackFadeInMs - min) / (max - min)) * 100));
});

const lufsPercent = computed(() => {
  const min = -24;
  const max = -8;
  return Math.max(0, Math.min(100, ((settings.volumeTargetLufs - min) / (max - min)) * 100));
});

const telemetryStatusText = computed(() => {
  const stats = player.loudnessTelemetry;
  const measured = Number(stats.measuredLufs);
  if (!Number.isFinite(measured) || measured <= -58) {
    return t('settings.lufsPending');
  }
  const effectiveTarget = player.sleepGuardActive
    ? Math.min(settings.volumeTargetLufs, -18)
    : settings.volumeTargetLufs;
  const delta = Math.max(-15.9, Math.min(11.0, effectiveTarget - measured));
  const absDelta = Math.abs(delta).toFixed(1);
  const measuredStr = measured.toFixed(1);
  if (delta < -0.1) {
    return t('settings.lufsTelemetryAtten', { measured: measuredStr, delta: absDelta });
  }
  return t('settings.lufsTelemetryBoost', { measured: measuredStr, delta: absDelta });
});

function selectTransitionMode(id: TransitionModeId) {
  settings.transitionMode = id;
  if (id !== 'off' && settings.transitionDurationMs <= 0) {
    settings.transitionDurationMs = 4500;
  }
  modeMenuOpen.value = false;
}
</script>

<template>
  <div class="divide-y divide-[var(--hairline)]">
    <!-- 1. Track Transition Mode Dropdown (EchoMusic 5-mode) -->
    <div class="px-4 py-3 space-y-2.5">
      <div class="flex items-center justify-between gap-3">
        <div class="min-w-0 flex-1">
          <div
            class="flex items-center gap-1.5 font-medium text-[var(--text-primary)] leading-snug"
            :class="compact ? 'text-[14px]' : 'text-[14.5px]'"
          >
            <Icon :icon="iconWaveSine" class="w-4 h-4 am-accent-text shrink-0" />
            <span>{{ t('settings.transitionTitle') }}</span>
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
            {{ activeTransitionMeta.desc }}
          </div>
        </div>
        <button
          type="button"
          data-transition-dropdown-btn
          class="echo-select-pill shrink-0 flex items-center gap-2 px-3 py-1.5 rounded-[11px] bg-[var(--bg-subtle)] text-[12.5px] font-medium text-[var(--text-primary)] am-tap"
          @click="modeMenuOpen = !modeMenuOpen"
        >
          <span>{{ activeTransitionMeta.label }}</span>
          <Icon
            :icon="iconChevronDown"
            class="w-3.5 h-3.5 text-[var(--text-secondary)] transition-transform duration-200"
            :class="modeMenuOpen ? 'rotate-180' : ''"
          />
        </button>
      </div>

      <!-- Inline Expandable EchoMusic Mode Card -->
      <div
        v-if="modeMenuOpen"
        data-transition-menu
        class="rounded-[16px] bg-[var(--bg-subtle)] p-1.5 space-y-1 border border-[var(--hairline)]"
      >
        <button
          v-for="mode in transitionModes"
          :key="mode.id"
          type="button"
          :data-transition-mode-option="mode.id"
          class="w-full px-3 py-2 rounded-[11px] flex items-center justify-between gap-2 text-left transition-colors am-tap"
          :class="
            settings.transitionMode === mode.id
              ? 'bg-[var(--bg-card)] am-accent-text font-semibold shadow-xs'
              : 'text-[var(--text-primary)] hover:bg-[var(--bg-card)]/60'
          "
          @click="selectTransitionMode(mode.id)"
        >
          <div class="min-w-0">
            <div class="text-[13px] leading-snug">{{ mode.label }}</div>
            <div class="text-[10.5px] text-[var(--text-secondary)] truncate mt-0.5">{{ mode.desc }}</div>
          </div>
          <Icon v-if="settings.transitionMode === mode.id" :icon="iconCheck" class="w-4 h-4 am-accent-text shrink-0" />
        </button>
      </div>
    </div>

    <!-- 2. Beat Sync Toggle (active when Rhythm Blend is selected) -->
    <label
      class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer transition-opacity"
      :class="settings.transitionMode === 'rhythm' ? '' : 'opacity-55'"
    >
      <div class="min-w-0">
        <div
          class="font-medium text-[var(--text-primary)] leading-snug"
          :class="compact ? 'text-[14px]' : 'text-[14.5px]'"
        >
          {{ t('settings.beatSyncTitle') }}
        </div>
        <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
          {{ t('settings.beatSyncSub') }}
        </div>
      </div>
      <input
        v-model="settings.transitionBeatSync"
        data-beat-sync-toggle
        type="checkbox"
        class="ios-switch shrink-0"
      />
    </label>

    <!-- 3. Fade In on Start Toggle & Duration Slider -->
    <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
      <div class="min-w-0">
        <div
          class="font-medium text-[var(--text-primary)] leading-snug"
          :class="compact ? 'text-[14px]' : 'text-[14.5px]'"
        >
          {{ t('settings.fadeInTitle') }}
        </div>
        <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
          {{ t('settings.fadeInSub') }}
        </div>
      </div>
      <input
        v-model="settings.playbackFadeInEnabled"
        data-fadein-toggle
        type="checkbox"
        class="ios-switch shrink-0"
      />
    </label>

    <div
      class="px-4 py-3 space-y-2 transition-opacity"
      :class="settings.playbackFadeInEnabled ? '' : 'opacity-45 pointer-events-none'"
    >
      <div class="flex items-center justify-between gap-3">
        <div class="min-w-0">
          <div
            class="font-medium text-[var(--text-primary)] leading-snug"
            :class="compact ? 'text-[14px]' : 'text-[14.5px]'"
          >
            {{ t('settings.fadeInDurationTitle') }}
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
            {{ t('settings.fadeInDurationSub') }}
          </div>
        </div>
        <span
          class="px-2.5 py-0.5 rounded-[9px] bg-[var(--bg-subtle)] text-[12px] font-semibold tabular-nums text-[var(--text-primary)] shrink-0"
        >
          {{ settings.playbackFadeInMs }}ms
        </span>
      </div>
      <input
        v-model.number="settings.playbackFadeInMs"
        data-fadein-ms-slider
        type="range"
        min="200"
        max="3000"
        step="100"
        class="echo-range-slider w-full"
        :style="{
          background: `linear-gradient(to right, var(--am-accent, #fa233b) 0%, var(--am-accent, #fa233b) ${fadeInPercent}%, rgba(128,128,136,0.22) ${fadeInPercent}%, rgba(128,128,136,0.22) 100%)`,
        }"
      />
    </div>

    <!-- 4. ITU-R BS.1770 Bidirectional Volume Leveling & Reference LUFS -->
    <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
      <div class="flex items-center gap-2 min-w-0">
        <Icon :icon="iconVolume" class="w-4 h-4 am-accent-text shrink-0" />
        <div class="min-w-0">
          <div
            class="font-medium text-[var(--text-primary)] leading-snug"
            :class="compact ? 'text-[14px]' : 'text-[14.5px]'"
          >
            {{ t('settings.volumeLeveling') }}
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
            {{ t('settings.volumeLevelingSub') }}
          </div>
        </div>
      </div>
      <input
        v-model="settings.volumeLeveling"
        data-leveling-toggle
        type="checkbox"
        class="ios-switch shrink-0"
      />
    </label>

    <div
      class="px-4 py-3 space-y-2 transition-opacity"
      :class="settings.volumeLeveling || player.sleepGuardActive ? '' : 'opacity-65'"
    >
      <div class="flex items-center justify-between gap-3">
        <div class="min-w-0 flex-1">
          <div
            class="flex items-center gap-1.5 font-medium text-[var(--text-primary)] leading-snug"
            :class="compact ? 'text-[14px]' : 'text-[14.5px]'"
          >
            <Icon :icon="iconSparkles" class="w-3.5 h-3.5 am-accent-text shrink-0" />
            <span>{{ t('settings.targetLufsTitle') }}</span>
            <span
              v-if="player.sleepGuardActive"
              class="px-1.5 py-0.5 rounded-md bg-[var(--bg-subtle)] text-[10px] font-semibold am-accent-text"
            >
              -18 LUFS
            </span>
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
            {{ t('settings.targetLufsSub') }}
          </div>
        </div>
        <span
          class="px-2.5 py-0.5 rounded-[9px] bg-[var(--bg-subtle)] text-[12px] font-semibold tabular-nums text-[var(--text-primary)] shrink-0"
        >
          {{ settings.volumeTargetLufs }} LUFS
        </span>
      </div>
      <input
        v-model.number="settings.volumeTargetLufs"
        data-lufs-slider
        type="range"
        min="-24"
        max="-8"
        step="1"
        class="echo-range-slider w-full"
        :style="{
          background: `linear-gradient(to right, var(--am-accent, #fa233b) 0%, var(--am-accent, #fa233b) ${lufsPercent}%, rgba(128,128,136,0.22) ${lufsPercent}%, rgba(128,128,136,0.22) 100%)`,
        }"
      />
      <div class="text-[11.5px] leading-snug am-accent-text font-medium tabular-nums" data-lufs-telemetry>
        {{ player.sleepGuardActive ? `${t('settings.lufsSleepActive')} · ` : '' }}{{ telemetryStatusText }}
      </div>
      <div v-if="isDualOverlapMode && !compact" class="text-[10.5px] text-[var(--text-tertiary)]">
        {{ t('settings.transitionDurationTitle') }}: {{ (settings.transitionDurationMs / 1000).toFixed(1) }}s
      </div>
    </div>

    <!-- 5. Night Sleep Comfort Guard -->
    <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
      <div class="flex items-center gap-2 min-w-0">
        <Icon :icon="iconMoon" class="w-4 h-4 am-accent-text shrink-0" />
        <div class="min-w-0">
          <div
            class="font-medium text-[var(--text-primary)] leading-snug"
            :class="compact ? 'text-[14px]' : 'text-[14.5px]'"
          >
            {{ t('settings.sleepComfortTitle') }}
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
            {{ t('settings.sleepComfortSub') }}
          </div>
        </div>
      </div>
      <input
        v-model="settings.sleepComfortEnabled"
        data-sleep-comfort-toggle
        type="checkbox"
        class="ios-switch shrink-0"
      />
    </label>
  </div>
</template>

<style scoped>
.echo-range-slider {
  -webkit-appearance: none;
  appearance: none;
  height: 4px;
  border-radius: 9999px;
  outline: none;
  cursor: pointer;
}

.echo-range-slider::-webkit-slider-thumb {
  -webkit-appearance: none;
  appearance: none;
  width: 18px;
  height: 18px;
  border-radius: 50%;
  background: #ffffff;
  border: 2px solid var(--am-accent, #fa233b);
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.25);
  cursor: pointer;
}
</style>
