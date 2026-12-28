<script setup lang="ts">
import { computed } from 'vue';
import { Icon } from '@iconify/vue';
import iconAdjustments from '@iconify/icons-tabler/adjustments-horizontal';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconUsb from '@iconify/icons-tabler/usb';
import type { TransitionModeId, OutputGainDb } from '@/native/echoPlayer';
import { resolveNetworkAwareQuality, useSettingsStore, type CellularQualityMode } from '@/stores/settings';
import { useNetworkStore } from '@/stores/network';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';
import { isDesktopRuntime, isMacDesktopRuntime } from '@/platform/runtime';
import { echoSystem } from '@/native/echoSystem';
import SegmentedControl, { type SegmentedOption } from './SegmentedControl.vue';

withDefaults(
  defineProps<{
    compact?: boolean;
  }>(),
  {
    compact: false,
  },
);

export type LevelingPresetId = 'off' | 'balanced' | 'night';

const settings = useSettingsStore();
const network = useNetworkStore();
const player = usePlayerStore();
const { t } = useI18n();
const showCellularQualityControl = computed(() => !isDesktopRuntime());

const cellularQualityOptions = computed<ReadonlyArray<SegmentedOption<CellularQualityMode>>>(() => [
  { id: 'same', label: t('settings.cellularQuality.followDefault') },
  { id: '128', label: t('settings.cellularQuality.standard') },
  { id: '320', label: t('settings.cellularQuality.high') },
  { id: 'flac', label: t('settings.cellularQuality.lossless') },
  { id: 'high', label: t('settings.cellularQuality.master') },
]);

const cellularQualityModel = computed<CellularQualityMode>({
  get: () => settings.cellularQuality ?? 'same',
  set: (val) => {
    settings.cellularQuality = val;
  },
});

const activeNetworkQualityHint = computed(() => {
  const effective = resolveNetworkAwareQuality(settings.quality, settings.cellularQuality, network.isCellular);
  const labelMap: Record<string, string> = {
    '128': t('settings.cellularQuality.standard128'),
    '320': t('settings.cellularQuality.high320'),
    flac: t('settings.cellularQuality.losslessFlac'),
    high: t('settings.cellularQuality.hiresMaster'),
  };
  const activeText = labelMap[effective] || effective.toUpperCase();
  if (network.isCellular) {
    return t('settings.cellularQuality.hintCellular', { quality: activeText });
  }
  return settings.cellularQuality === 'same'
    ? t('settings.cellularQuality.hintFollow', { quality: activeText })
    : t('settings.cellularQuality.hintWifi', {
        wifi: labelMap[settings.quality] || settings.quality,
        cellular: labelMap[settings.cellularQuality] || settings.cellularQuality,
      });
});

const exclusiveTitle = computed(() => {
  if (isMacDesktopRuntime()) return t('settings.audioEngine.exclusiveTitleMac');
  if (isDesktopRuntime()) return t('settings.audioEngine.exclusiveTitleWindows');
  return t('settings.audioEngine.exclusiveTitleAndroid');
});

const exclusiveSubtitle = computed(() => {
  if (isMacDesktopRuntime()) return t('settings.audioEngine.exclusiveSubtitleMac');
  if (isDesktopRuntime()) return t('settings.audioEngine.exclusiveSubtitleWindows');
  return t('settings.audioEngine.exclusiveSubtitleAndroid');
});

const exclusiveModeBadge = computed(() => {
  const st = player.exclusiveAudioStatus;
  if (!settings.exclusiveAudioMode) return t('settings.audioEngine.exclusiveBadgeOff');
  if (st.active) {
    if (st.mode === 'wasapi-exclusive') return t('settings.audioEngine.exclusiveBadgeWasapi');
    if (st.mode === 'coreaudio-hog') return t('settings.audioEngine.exclusiveBadgeCoreAudio');
    if (st.mode === 'android-bit-perfect') return t('settings.audioEngine.exclusiveBadgeBitPerfect');
    if (st.mode === 'android-usb-direct') return t('settings.audioEngine.exclusiveBadgeUsbDirect');
  }
  return st.isUsbDevice
    ? t('settings.audioEngine.exclusiveBadgeNegotiating')
    : t('settings.audioEngine.exclusiveBadgeWaiting');
});

const exclusiveSignalPathText = computed(() => {
  const st = player.exclusiveAudioStatus;
  const spec = player.activeAudioSpec;
  const srcParts: string[] = [];
  if (spec?.codec) srcParts.push(spec.codec);
  if (spec?.sampleRate) srcParts.push(`${(spec.sampleRate / 1000).toFixed(spec.sampleRate % 1000 === 0 ? 0 : 1)}kHz`);
  if (spec?.bitDepth) srcParts.push(`${spec.bitDepth}-bit`);
  const srcLabel = srcParts.length ? srcParts.join(' · ') : t('settings.audioEngine.signalSourceFallback');

  const outSr = st.sampleRate > 0 ? `${(st.sampleRate / 1000).toFixed(st.sampleRate % 1000 === 0 ? 0 : 1)}kHz` : '48kHz';
  const outBits = st.bitDepth > 0 ? `${st.bitDepth}-bit` : '24-bit';
  const dev = st.deviceName || (st.isUsbDevice ? 'USB DAC' : t('settings.audioEngine.outputDefault'));
  return `${srcLabel} → ${dev} (${outSr} / ${outBits})`;
});

function toggleExclusiveMode() {
  echoSystem.haptic('selection');
  settings.exclusiveAudioMode = !settings.exclusiveAudioMode;
}

const transitionOptions = computed<ReadonlyArray<SegmentedOption<TransitionModeId>>>(() => [
  { id: 'off', label: t('settings.transitionMode.off') },
  { id: 'gapless', label: t('settings.transitionMode.gapless') },
  { id: 'fade', label: t('settings.transitionMode.fade') },
]);

const transitionModel = computed<TransitionModeId>({
  get: () => {
    const raw = settings.transitionMode;
    if (raw === 'off' || raw === 'fade') return raw;
    return 'gapless';
  },
  set: (id) => {
    settings.transitionMode = id;
    settings.transitionFadeMs = id === 'off' ? 0 : id === 'fade' ? 3000 : 1500;
    settings.transitionDurationMs = id === 'off' ? 0 : id === 'fade' ? 3000 : 1500;
  },
});

const activeTransitionHint = computed(() => {
  const mode = transitionModel.value;
  if (mode === 'gapless') return t('settings.transitionDesc.gapless');
  if (mode === 'fade') return t('settings.transitionDesc.fade');
  return t('settings.transitionDesc.off');
});

const levelingOptions = computed<ReadonlyArray<SegmentedOption<LevelingPresetId>>>(() => [
  { id: 'off', label: t('settings.levelingPreset.off') },
  { id: 'balanced', label: t('settings.levelingPreset.balanced') },
  { id: 'night', label: t('settings.levelingPreset.night') },
]);

const levelingModel = computed<LevelingPresetId>({
  get: () => {
    if (!settings.volumeLeveling) return 'off';
    return settings.volumeTargetLufs <= -15 ? 'night' : 'balanced';
  },
  set: (preset) => {
    if (preset === 'off') {
      settings.volumeLeveling = false;
      return;
    }
    settings.volumeLeveling = true;
    settings.volumeTargetLufs = preset === 'night' ? -18 : -11;
  },
});

const activeLevelingHint = computed(() => t(`settings.levelingDesc.${levelingModel.value}`));

const outputGainOptions = computed<ReadonlyArray<SegmentedOption<string>>>(() => [
  { id: '0', label: t('settings.outputGain.0') },
  { id: '2.5', label: t('settings.outputGain.2_5') },
  { id: '4.5', label: t('settings.outputGain.4_5') },
  { id: '6', label: t('settings.outputGain.6') },
]);

const outputGainModel = computed<string>({
  get: () => String(settings.outputGainDb ?? 2.5),
  set: (val) => {
    const n = Number(val);
    settings.outputGainDb = (n === 0 || n === 2.5 || n === 4.5 || n === 6 ? n : 2.5) as OutputGainDb;
  },
});

const activeOutputGainHint = computed(() => {
  const v = settings.outputGainDb;
  if (v === 0) return t('settings.outputGainDesc.0');
  if (v === 4.5) return t('settings.outputGainDesc.4_5');
  if (v === 6) return t('settings.outputGainDesc.6');
  return t('settings.outputGainDesc.2_5');
});
</script>

<template>
  <div class="divide-y divide-[var(--hairline)]" data-audio-engine-panel>
    <!-- 0. Hardware Exclusive / USB DAC Bit-Perfect Output -->
    <div :class="compact ? 'px-4 py-2.5' : 'px-4 py-3'" class="space-y-2" data-exclusive-audio-control>
      <div class="flex items-center justify-between gap-3">
        <div class="min-w-0 flex-1">
          <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
            <Icon :icon="iconUsb" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="truncate">{{ exclusiveTitle }}</span>
            <span
              class="px-1.5 py-0.5 rounded-full text-[10px] font-bold shrink-0"
              :class="
                player.exclusiveAudioStatus.active
                  ? 'bg-emerald-500/15 text-emerald-500'
                  : settings.exclusiveAudioMode
                    ? 'bg-amber-500/15 text-amber-500'
                    : 'bg-[var(--bg-subtle)] text-[var(--text-tertiary)]'
              "
            >
              {{ exclusiveModeBadge }}
            </span>
          </div>
          <p class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
            {{ exclusiveSubtitle }}
          </p>
        </div>
        <button
          type="button"
          role="switch"
          :aria-checked="settings.exclusiveAudioMode"
          class="w-11 h-6.5 rounded-full p-0.5 transition-colors border-0 shrink-0 cursor-pointer"
          :class="settings.exclusiveAudioMode ? 'am-accent-bg' : 'bg-[var(--text-tertiary)]/30'"
          data-exclusive-audio-toggle
          @click="toggleExclusiveMode"
        >
          <span
            class="block w-5.5 h-5.5 rounded-full bg-white shadow-sm transition-transform"
            :class="settings.exclusiveAudioMode ? 'translate-x-[18px]' : 'translate-x-0'"
          />
        </button>
      </div>

      <!-- Live Signal Path Telemetry Pill -->
      <div
        v-if="settings.exclusiveAudioMode || player.exclusiveAudioStatus.active"
        class="rounded-[12px] px-3 py-2 text-[11px] leading-relaxed bg-[var(--bg-subtle)] border border-[var(--hairline)] space-y-1"
        data-exclusive-signal-path
      >
        <div class="flex items-center justify-between gap-2 font-medium text-[var(--text-primary)]">
          <span class="truncate">{{ exclusiveSignalPathText }}</span>
          <span v-if="player.exclusiveAudioStatus.dspBypassed" class="text-[10px] text-emerald-500 font-semibold shrink-0">
            {{ t('settings.audioEngine.dspBypassed') }}
          </span>
        </div>
        <p
          v-if="player.exclusiveAudioStatus.fallbackReason"
          class="text-[10.5px] text-amber-500/90 leading-snug m-0"
        >
          {{ player.exclusiveAudioStatus.fallbackReason }}
        </p>
      </div>
    </div>

    <!-- 0b. Mobile / Cellular Separate Default Audio Quality (#78) -->
    <div
      v-if="showCellularQualityControl"
      :class="compact ? 'px-4 py-2.5' : 'px-4 py-3'"
      class="space-y-2"
      data-cellular-quality-control
    >
      <div class="flex items-center justify-between gap-2">
        <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
          <Icon :icon="iconAdjustments" class="w-4 h-4 am-accent-text shrink-0" />
          <span class="truncate">{{ t('settings.cellularQuality.mobileTitle') }}</span>
        </div>
        <span
          class="px-2 py-0.5 rounded-full text-[10.5px] font-semibold shrink-0"
          :class="
            network.isCellular
              ? 'bg-amber-500/15 text-amber-600 dark:text-amber-300'
              : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
          "
        >
          {{ network.isCellular ? t('settings.cellularQuality.badgeCellular') : t('settings.cellularQuality.badgeWifi') }}
        </span>
      </div>
      <SegmentedControl v-model="cellularQualityModel" :options="cellularQualityOptions" />
      <p class="text-[11px] text-[var(--text-secondary)] leading-snug m-0">
        {{ activeNetworkQualityHint }}
      </p>
    </div>

    <!-- 1. Track Transition Mode (4 Clean Segmented Pills) -->
    <div :class="compact ? 'px-4 py-2.5' : 'px-4 py-3'" class="space-y-2" data-transition-mode-control>
      <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
        <Icon :icon="iconAdjustments" class="w-4 h-4 am-accent-text shrink-0" />
        <span class="truncate">{{ t('settings.transitionTitle') }}</span>
      </div>
      <SegmentedControl v-model="transitionModel" :options="transitionOptions" />
      <p class="text-[11px] text-[var(--text-secondary)] leading-snug truncate">
        {{ activeTransitionHint }}
      </p>
    </div>

    <!-- 2. Output Loudness Gain Compensation (Bit-Perfect 0dB / +2.5dB / +4.5dB / +6dB) -->
    <div :class="compact ? 'px-4 py-2.5' : 'px-4 py-3'" class="space-y-2" data-output-gain-control>
      <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
        <Icon :icon="iconAdjustments" class="w-4 h-4 am-accent-text shrink-0" />
        <span class="truncate">{{ t('settings.outputGainTitle') }}</span>
      </div>
      <SegmentedControl v-model="outputGainModel" :options="outputGainOptions" />
      <p class="text-[11px] text-[var(--text-secondary)] leading-snug truncate">
        {{ activeOutputGainHint }}
      </p>
    </div>

    <!-- 3. Bidirectional Loudness Protection (3 Everyday Presets: Off / Balanced / Night Soft) -->
    <div :class="compact ? 'px-4 py-2.5' : 'px-4 py-3'" class="space-y-2" data-leveling-preset-control>
      <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
        <Icon :icon="iconShieldCheck" class="w-4 h-4 am-accent-text shrink-0" />
        <span class="truncate">{{ t('settings.levelingPresetTitle') }}</span>
      </div>
      <SegmentedControl v-model="levelingModel" :options="levelingOptions" />
      <p class="text-[11px] text-[var(--text-secondary)] leading-snug truncate">
        {{ activeLevelingHint }}
      </p>
    </div>
  </div>
</template>
