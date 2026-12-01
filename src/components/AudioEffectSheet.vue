<script setup lang="ts">
import { computed, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconAdjustments from '@iconify/icons-tabler/adjustments';
import iconMicrophone2 from '@iconify/icons-tabler/microphone-2';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconX from '@iconify/icons-tabler/x';
import type { AudioQuality } from '@/types/music';
import type { EqPresetId } from '@/native/echoPlayer';
import type { MeluneKaraokeMode } from '@/services/plugins/types';
import { useSettingsStore } from '@/stores/settings';
import { usePlayerStore } from '@/stores/player';
import { usePluginsStore } from '@/stores/plugins';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { echoSystem } from '@/native/echoSystem';
import SegmentedControl from './SegmentedControl.vue';
import AudioEngineSettingsPanel from './AudioEngineSettingsPanel.vue';

const settings = useSettingsStore();
const player = usePlayerStore();
const plugins = usePluginsStore();
const ui = useUiStore();
const { t } = useI18n();

const karaokeModeOptions = computed<Array<{ id: MeluneKaraokeMode; label: string }>>(() => [
  { id: 'off', label: t('karaoke.modeOff') },
  { id: 'instrumental', label: t('karaoke.modeInstrumental') },
]);

const karaokeModeModel = computed<MeluneKaraokeMode>({
  get: () => (plugins.karaokeState?.mode === 'instrumental' ? 'instrumental' : 'off'),
  set: (mode) => {
    echoSystem.haptic('selection');
    void plugins.setKaraokeMode(mode);
  },
});

const karaokeStrengthPct = computed(() =>
  Math.round(Math.max(10, Math.min(100, (plugins.karaokeState?.strength ?? 1) * 100))),
);

function onAudioEffectStrengthInput(ev: Event) {
  const target = ev.target as HTMLInputElement | null;
  if (!target) return;
  void plugins.setKaraokeStrength(Number(target.value));
}

function openKaraokeFineTune() {
  echoSystem.haptic('light');
  close();
  plugins.openPlugin('melune-karaoke');
}

const qualityOptions = computed<Array<{ id: AudioQuality; label: string }>>(() => [
  { id: '128', label: t('settings.quality128') },
  { id: '320', label: t('settings.quality320') },
  { id: 'flac', label: t('settings.qualityFlac') },
  { id: 'high', label: t('settings.qualityHigh') },
]);

const eqOptions = computed<Array<{ id: EqPresetId; label: string }>>(() => [
  { id: 'flat', label: t('settings.eq.flat') },
  { id: 'vocal', label: t('settings.eq.vocal') },
  { id: 'bass', label: t('settings.eq.bass') },
  { id: 'night', label: t('settings.eq.night') },
  { id: 'live', label: t('settings.eq.live') },
]);

function close() {
  ui.audioEffectSheetOpen = false;
}

const dragSheet = useDraggableSheet({
  onDismiss: close,
});

watch(
  () => ui.audioEffectSheetOpen,
  (open) => {
    if (open) dragSheet.reset();
  },
);
</script>

<template>
  <Transition name="lg-modal">
    <div
      v-if="ui.audioEffectSheetOpen"
      class="fixed top-0 right-0 bottom-0 left-0 z-[96] flex flex-col justify-end lg-scrim"
      @click="close"
    >
      <div class="lg-sheet-slide" @click.stop>
        <div
          class="lg-sheet-panel w-full max-h-[86vh] overflow-y-auto rounded-t-[28px] px-4 pt-2.5 pb-[calc(var(--safe-bottom)+18px)] shadow-2xl space-y-3.5"
          :style="dragSheet.sheetStyle.value"
        >
          <!-- GPU-Draggable Handle & Title -->
          <div
            class="flex flex-col items-center touch-none select-none cursor-grab active:cursor-grabbing"
            @touchstart="dragSheet.onHandleTouchStart"
            @touchmove="dragSheet.onHandleTouchMove"
            @touchend="dragSheet.onHandleTouchEnd"
            @touchcancel="dragSheet.onHandleTouchEnd"
          >
            <div class="w-11 h-1.5 rounded-full bg-[var(--text-tertiary)]/55 mb-2.5" />
            <div class="w-full flex items-center justify-between gap-2 px-1">
              <div class="flex items-center gap-2 min-w-0">
                <Icon :icon="iconAdjustments" class="w-5 h-5 am-accent-text shrink-0" />
                <div class="min-w-0">
                  <h3 class="text-[16px] font-bold text-[var(--text-primary)] leading-tight truncate">
                    {{ t('audio.sheetTitle') }}
                  </h3>
                  <p class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5 m-0">
                    {{ t('audio.sheetSub') }}
                  </p>
                </div>
              </div>
              <button
                type="button"
                class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center border-0 am-tap shrink-0"
                :aria-label="t('common.close')"
                @touchstart.stop
                @click="close"
              >
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
          </div>

          <!-- Grouped Settings Surface -->
          <div class="rounded-[22px] bg-[var(--bg-card)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs">
            <!-- 1. Audio Quality 4-Tier Selector -->
            <div class="px-4 py-3 space-y-2">
              <div class="flex items-center justify-between gap-2">
                <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
                  <Icon :icon="iconSparkles" class="w-4 h-4 am-accent-text shrink-0" />
                  <span>{{ t('settings.quality') }}</span>
                </div>
                <span
                  v-if="player.sourceTag"
                  class="px-2 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[10.5px] font-semibold am-accent-text truncate max-w-[48%]"
                >
                  {{ player.sourceTag }}
                </span>
              </div>
              <SegmentedControl v-model="settings.quality" :options="qualityOptions" />
            </div>

            <!-- 2. 32-bit Float Zero-Pop 5-Band EQ -->
            <div class="px-4 py-3 space-y-2">
              <div class="flex items-center justify-between gap-2">
                <span class="text-[14px] font-medium text-[var(--text-primary)]">{{ t('settings.eqTitle') }}</span>
                <span class="text-[11px] text-[var(--text-secondary)] truncate">{{ t('settings.eqSub') }}</span>
              </div>
              <SegmentedControl v-model="settings.eqPreset" :options="eqOptions" />
            </div>

            <!-- 3. On-Demand Cloud + Time-Domain Karaoke Accompaniment (0px unless melune-karaoke active) -->
            <div v-if="plugins.hasKaraokeCapability" class="px-4 py-3 space-y-2.5" data-karaoke-effect-card>
              <div class="flex items-center justify-between gap-2">
                <div class="flex items-center gap-1.5 text-[14px] font-medium text-[var(--text-primary)]">
                  <Icon :icon="iconMicrophone2" class="w-4 h-4 am-accent-text shrink-0" />
                  <span>{{ t('karaoke.title') }}</span>
                  <span
                    class="px-2 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[10px] font-semibold am-accent-text"
                  >
                    {{
                      plugins.karaokeState?.switching
                        ? t('karaoke.switching')
                        : plugins.karaokeState?.enabled && plugins.karaokeState?.engine === 'cloud'
                          ? (plugins.karaokeState.effectLabel || plugins.karaokeState.modeLabel || t('karaoke.engineCloud'))
                          : t('karaoke.engineLocal')
                    }}
                  </span>
                </div>
                <button
                  type="button"
                  class="px-2.5 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[11.5px] font-semibold am-accent-text border-0 shrink-0 am-tap"
                  data-karaoke-fine-tune-btn
                  @click="openKaraokeFineTune"
                >
                  {{ t('karaoke.fineTune') }}
                </button>
              </div>
              <SegmentedControl v-model="karaokeModeModel" :options="karaokeModeOptions" />
              <div
                v-if="plugins.karaokeState?.enabled && plugins.karaokeState?.engine !== 'cloud'"
                class="flex items-center justify-between gap-3 pt-0.5"
              >
                <span class="text-[11.5px] text-[var(--text-secondary)] shrink-0">{{ t('karaoke.strengthLabel') }}</span>
                <input
                  type="range"
                  min="20"
                  max="100"
                  step="5"
                  :value="karaokeStrengthPct"
                  class="flex-1 h-1.5 accent-[var(--accent)] cursor-pointer"
                  @input="onAudioEffectStrengthInput"
                />
                <span class="text-[11.5px] font-semibold tabular-nums text-[var(--text-primary)] w-9 text-right">
                  {{ karaokeStrengthPct }}%
                </span>
              </div>
            </div>

            <!-- 4. EchoMusic Transition, Beat Sync, Fade-In, LUFS Leveling & Sleep Guard -->
            <AudioEngineSettingsPanel compact />
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>
