<script setup lang="ts">
import { computed } from 'vue';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconWaveSine from '@iconify/icons-tabler/wave-sine';
import iconCpu from '@iconify/icons-tabler/cpu';
import iconAdjustments from '@iconify/icons-tabler/adjustments';
import iconHeadphones from '@iconify/icons-tabler/headphones';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';
import { isDesktopUiMode, isIosRuntime, isMacDesktopRuntime } from '@/platform/runtime';

defineProps<{
  open: boolean;
}>();

const emit = defineEmits<{
  close: [];
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const { t } = useI18n();

const spec = computed(() => player.activeAudioSpec);

const codecText = computed(() => {
  if (spec.value?.codec) return String(spec.value.codec).toUpperCase();
  const tag = String(player.sourceTag || '').toUpperCase();
  if (tag.includes('FLAC') || tag.includes('无损')) return 'FLAC';
  if (tag.includes('AAC') || tag.includes('M4A')) return 'AAC';
  return 'PCM / MP3';
});

const formatDetail = computed(() => {
  const sr = spec.value?.sampleRate || 44100;
  const bd = spec.value?.bitDepth || 16;
  const br = spec.value?.bitrateKbps || 0;
  const khz = sr >= 1000 ? `${(sr / 1000).toFixed(sr % 1000 === 0 ? 0 : 1)} kHz` : `${sr} Hz`;
  return [codecText.value, khz, `${bd}-bit`, br > 0 ? `${br} kbps` : ''].filter(Boolean).join(' · ');
});

const isExclusiveActive = computed(() => Boolean(settings.exclusiveAudioMode));

const dspSummary = computed(() => {
  if (isExclusiveActive.value) return t('signalChain.dspBypassed');
  const active: string[] = [];
  if (settings.eqPreset && settings.eqPreset !== 'flat') active.push(`EQ (${settings.eqPreset})`);
  if (settings.volumeLeveling) active.push(`LUFS ${settings.volumeTargetLufs}`);
  if (settings.songEffectId && settings.songEffectId !== 'off') active.push(settings.songEffectId);
  return active.length ? active.join(' + ') : t('signalChain.dspDirect');
});

const outputBackendLabel = computed(() => {
  const modeTag = isExclusiveActive.value ? t('signalChain.exclusive') : t('signalChain.shared');
  if (isMacDesktopRuntime()) return `CoreAudio (${modeTag})`;
  if (isDesktopUiMode()) return `WASAPI (${modeTag})`;
  if (isIosRuntime()) return 'AVAudioEngine / CoreAudio';
  return isExclusiveActive.value ? `USB DAC Direct (${modeTag})` : `Android Media3 / AudioTrack (${modeTag})`;
});

const qualityTierLabel = computed(() => {
  const sr = spec.value?.sampleRate || 0;
  const bd = spec.value?.bitDepth || 0;
  if (bd >= 24 || sr >= 88200) return 'Hi-Res Lossless';
  if (codecText.value === 'FLAC' || codecText.value === 'ALAC' || codecText.value === 'WAV') return 'Lossless';
  return player.sourceTag || 'High Quality';
});
</script>

<template>
  <Teleport to="body">
    <Transition name="fade">
      <div
        v-if="open"
        class="fixed inset-0 z-[260] flex items-end sm:items-center justify-center p-4 bg-black/55"
        data-audio-signal-chain-sheet
        @click.self="emit('close')"
      >
        <div
          class="w-full max-w-[390px] rounded-[24px] p-5 border border-white/15 bg-[#151822]/94 text-white shadow-2xl lg-specular-rim"
          style="-webkit-backdrop-filter: blur(32px) saturate(190%); backdrop-filter: blur(32px) saturate(190%);"
        >
          <div class="flex items-center justify-between gap-3 mb-4">
            <div>
              <div class="text-[11px] font-semibold uppercase tracking-wider text-white/55">
                {{ t('signalChain.subtitle') }}
              </div>
              <h3 class="text-[17px] font-bold text-white m-0 mt-0.5">
                {{ t('signalChain.title') }}
              </h3>
            </div>
            <span class="px-2.5 py-1 rounded-full text-[11px] font-bold bg-[#fa2d48]/22 text-[#ff7385] border border-[#fa2d48]/35">
              {{ qualityTierLabel }}
            </span>
            <button
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-white/10 hover:bg-white/18 text-white flex items-center justify-center cursor-pointer"
              @click="emit('close')"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </div>

          <div class="space-y-2.5">
            <div class="flex items-center gap-3 p-3 rounded-[16px] bg-white/[0.06] border border-white/[0.09]">
              <span class="w-8 h-8 rounded-xl bg-[#0ea5e9]/20 text-[#38bdf8] flex items-center justify-center shrink-0">
                <Icon :icon="iconWaveSine" class="w-4.5 h-4.5" />
              </span>
              <div class="min-w-0 flex-1">
                <div class="text-[11px] text-white/55">{{ t('signalChain.nodeSource') }}</div>
                <div class="text-[13.5px] font-semibold text-white truncate">
                  {{ player.sourceTag || player.currentSong?.sourceTag || 'MELUNE Stream' }}
                </div>
              </div>
            </div>

            <div class="flex items-center gap-3 p-3 rounded-[16px] bg-white/[0.06] border border-white/[0.09]">
              <span class="w-8 h-8 rounded-xl bg-[#a855f7]/20 text-[#c084fc] flex items-center justify-center shrink-0">
                <Icon :icon="iconCpu" class="w-4.5 h-4.5" />
              </span>
              <div class="min-w-0 flex-1">
                <div class="text-[11px] text-white/55">{{ t('signalChain.nodeDecode') }}</div>
                <div class="text-[13.5px] font-semibold text-white tabular-nums truncate">
                  {{ formatDetail }}
                </div>
              </div>
            </div>

            <div class="flex items-center gap-3 p-3 rounded-[16px] bg-white/[0.06] border border-white/[0.09]">
              <span class="w-8 h-8 rounded-xl bg-[#f59e0b]/20 text-[#fbbf24] flex items-center justify-center shrink-0">
                <Icon :icon="iconAdjustments" class="w-4.5 h-4.5" />
              </span>
              <div class="min-w-0 flex-1">
                <div class="text-[11px] text-white/55">{{ t('signalChain.nodeDsp') }}</div>
                <div class="text-[13.5px] font-semibold text-white truncate">
                  {{ dspSummary }}
                </div>
              </div>
            </div>

            <div class="flex items-center gap-3 p-3 rounded-[16px] bg-white/[0.06] border border-white/[0.09]">
              <span class="w-8 h-8 rounded-xl bg-[#10b981]/20 text-[#34d399] flex items-center justify-center shrink-0">
                <Icon :icon="iconHeadphones" class="w-4.5 h-4.5" />
              </span>
              <div class="min-w-0 flex-1">
                <div class="text-[11px] text-white/55">{{ t('signalChain.nodeOutput') }}</div>
                <div class="text-[13.5px] font-semibold text-white truncate">
                  {{ outputBackendLabel }}
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>
