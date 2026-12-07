<script setup lang="ts">
import { computed } from 'vue';
import { Icon } from '@iconify/vue';
import iconCheck from '@iconify/icons-tabler/check';
import type { AudioQuality, SleepTimerMode } from '@/types/music';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';

defineProps<{
  open: boolean;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const { t } = useI18n();

const qualityOptions = computed<Array<{ id: AudioQuality; label: string; tag: string }>>(() => [
  { id: 'high', label: t('settings.qualityHigh'), tag: 'Hi-Res' },
  { id: 'flac', label: t('settings.qualityFlac'), tag: 'FLAC' },
  { id: '320', label: t('settings.quality320'), tag: '320k' },
  { id: '128', label: t('settings.quality128'), tag: '128k' },
]);

const speedOptions = [0.75, 1.0, 1.25, 1.5, 2.0];

const sleepPresets = computed<Array<{ id: SleepTimerMode; label: string }>>(() => [
  { id: 'off', label: t('desktop.playback.sleepOff') },
  { id: 'track', label: t('desktop.playback.sleepTrack') },
  { id: '15', label: '15m' },
  { id: '30', label: '30m' },
  { id: '60', label: '60m' },
]);

function isQualityAvailable(q: AudioQuality): boolean {
  const avail = player.availableQualities;
  if (!avail || avail.length === 0) return true;
  return avail.includes(q);
}

function selectSleepTimer(mode: SleepTimerMode) {
  player.setSleepTimer(mode);
}
</script>

<template>
  <Transition name="dt-popover">
    <div
      v-if="open"
      class="dt-popover w-[312px] rounded-[20px] p-3.5 space-y-3.5 select-none"
      data-desktop-playback-options-popover
      @mousedown.stop
      @click.stop
    >
      <!-- 1. Streaming Quality -->
      <div class="space-y-2">
        <div class="text-[11px] font-bold uppercase tracking-wider text-[var(--text-tertiary)] px-0.5">
          {{ t('desktop.playback.qualityTitle') }}
        </div>
        <div class="grid grid-cols-2 gap-1.5">
          <button
            v-for="q in qualityOptions"
            :key="q.id"
            type="button"
            class="dt-spring-press h-9 px-2.5 rounded-[11px] border text-[12px] font-semibold flex items-center justify-between gap-1.5 cursor-pointer transition-all disabled:opacity-40 disabled:cursor-not-allowed"
            :class="
              settings.quality === q.id
                ? 'border-[var(--accent)] bg-[var(--accent)]/14 am-accent-text'
                : 'border-[var(--hairline)] bg-[var(--bg-subtle)]/70 hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)]'
            "
            :disabled="!isQualityAvailable(q.id)"
            @click="settings.quality = q.id"
          >
            <span class="truncate">{{ q.label }}</span>
            <Icon v-if="settings.quality === q.id" :icon="iconCheck" class="w-3.5 h-3.5 shrink-0" />
          </button>
        </div>
      </div>

      <!-- 2. Playback Speed -->
      <div class="space-y-2 pt-2.5 border-t border-[var(--hairline)]">
        <div class="flex items-center justify-between text-[11px] font-bold uppercase tracking-wider text-[var(--text-tertiary)] px-0.5">
          <span>{{ t('desktop.playback.speedTitle') }}</span>
          <span class="tabular-nums am-accent-text">{{ player.playbackSpeed }}x</span>
        </div>
        <div class="grid grid-cols-5 gap-1">
          <button
            v-for="spd in speedOptions"
            :key="spd"
            type="button"
            class="dt-spring-press h-7.5 rounded-[9px] border text-[11.5px] font-semibold tabular-nums cursor-pointer transition-all"
            :class="
              Math.abs(player.playbackSpeed - spd) < 0.01
                ? 'border-[var(--accent)] bg-[var(--accent)] text-[var(--accent-fg)]'
                : 'border-[var(--hairline)] bg-[var(--bg-subtle)]/70 hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)]'
            "
            @click="player.setPlaybackSpeed(spd)"
          >
            {{ spd }}x
          </button>
        </div>
      </div>

      <!-- 3. Sleep Timer -->
      <div class="space-y-2 pt-2.5 border-t border-[var(--hairline)]">
        <div class="flex items-center justify-between text-[11px] font-bold uppercase tracking-wider text-[var(--text-tertiary)] px-0.5">
          <span>{{ t('desktop.playback.sleepTitle') }}</span>
          <span v-if="player.sleepTimerBadge" class="tabular-nums am-accent-text">{{ player.sleepTimerBadge }}</span>
        </div>
        <div class="flex flex-wrap gap-1.5">
          <button
            v-for="item in sleepPresets"
            :key="item.id"
            type="button"
            class="dt-spring-press h-7 px-2.5 rounded-full border text-[11px] font-semibold cursor-pointer transition-all"
            :class="
              player.sleepTimerMode === item.id
                ? 'border-[var(--accent)] bg-[var(--accent)] text-[var(--accent-fg)]'
                : 'border-[var(--hairline)] bg-[var(--bg-subtle)]/70 hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)]'
            "
            @click="selectSleepTimer(item.id)"
          >
            {{ item.label }}
          </button>
        </div>
      </div>
    </div>
  </Transition>
</template>
