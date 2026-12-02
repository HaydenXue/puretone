<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconAdjustments from '@iconify/icons-tabler/adjustments';
import iconCheck from '@iconify/icons-tabler/check';
import iconDownload from '@iconify/icons-tabler/download';
import iconHeadphones from '@iconify/icons-tabler/headphones';
import iconMusic from '@iconify/icons-tabler/music';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconTrash from '@iconify/icons-tabler/trash';
import iconUpload from '@iconify/icons-tabler/upload';
import iconX from '@iconify/icons-tabler/x';
import type { AudioQuality } from '@/types/music';
import {
  echoPlayer,
  EQ_BAND_LABELS,
  type EqPresetId,
  type LocalSpatialEffectItem,
} from '@/native/echoPlayer';
import {
  kugouApi,
  type HeadphoneBrandItem,
  type HeadphoneModelItem,
  type SpatialEffectItem,
} from '@/services/kugou/kugouEngine';
import { useSettingsStore } from '@/stores/settings';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { echoSystem } from '@/native/echoSystem';
import SegmentedControl from './SegmentedControl.vue';
import AudioEngineSettingsPanel from './AudioEngineSettingsPanel.vue';

const settings = useSettingsStore();
const player = usePlayerStore();
const ui = useUiStore();
const { t } = useI18n();

type SheetTab = 'basic' | 'eq' | 'spatial';
type SpatialSubTab = 'mine' | 'artist' | 'headphone';

const activeTab = ref<SheetTab>('basic');
const spatialSubTab = ref<SpatialSubTab>('mine');

const tabOptions = computed<Array<{ id: SheetTab; label: string }>>(() => [
  { id: 'basic', label: t('audio.tabBasic') },
  { id: 'eq', label: t('audio.tabEq') },
  { id: 'spatial', label: t('audio.tabSpatial') },
]);

const qualityOptions = computed<Array<{ id: AudioQuality; label: string }>>(() => [
  { id: '128', label: t('settings.quality128') },
  { id: '320', label: t('settings.quality320') },
  { id: 'flac', label: t('settings.qualityFlac') },
  { id: 'high', label: t('settings.qualityHigh') },
]);

const eqPresetOptions = computed<Array<{ id: Exclude<EqPresetId, 'custom'>; label: string }>>(() => [
  { id: 'flat', label: t('settings.eq.flat') },
  { id: 'pop', label: t('settings.eq.pop') },
  { id: 'rock', label: t('settings.eq.rock') },
  { id: 'classical', label: t('settings.eq.classical') },
  { id: 'jazz', label: t('settings.eq.jazz') },
  { id: 'electronic', label: t('settings.eq.electronic') },
  { id: 'metal', label: t('settings.eq.metal') },
  { id: 'folk', label: t('settings.eq.folk') },
]);

const spatialSubOptions = computed<Array<{ id: SpatialSubTab; label: string }>>(() => [
  { id: 'mine', label: t('audio.spatialMine') },
  { id: 'artist', label: t('audio.spatialArtist') },
  { id: 'headphone', label: t('audio.spatialHeadphone') },
]);

const wetMixPct = computed(() => Math.round(Math.max(0, Math.min(1, settings.spatialEffectWetMix)) * 100));

const localEffects = ref<LocalSpatialEffectItem[]>([]);
const artistEffects = ref<SpatialEffectItem[]>([]);
const commonHeadphone = ref<SpatialEffectItem | null>(null);
const headphoneBrands = ref<HeadphoneBrandItem[]>([]);
const selectedBrandId = ref<number>(0);
const headphoneModels = ref<HeadphoneModelItem[]>([]);

const loadingArtist = ref(false);
const artistError = ref(false);
const loadingHeadphone = ref(false);
const headphoneError = ref(false);
const loadingModels = ref(false);
const applyingEffectId = ref('');

function bandFillPct(db: number): number {
  const clamped = Math.max(-12, Math.min(12, Number(db) || 0));
  return Math.round(((clamped + 12) / 24) * 100);
}

function fmtBandDb(db: number): string {
  const n = Math.round((Number(db) || 0) * 10) / 10;
  if (Math.abs(n) < 0.05) return '0';
  return n > 0 ? `+${n}` : `${n}`;
}

function onEqBandInput(idx: number, ev: Event) {
  const input = ev.target as HTMLInputElement | null;
  if (!input) return;
  settings.setEqBandGain(idx, Number(input.value));
}

function onSelectEqPreset(id: Exclude<EqPresetId, 'custom'>) {
  echoSystem.haptic('selection');
  settings.applyEqPreset(id);
}

function onWetMixInput(ev: Event) {
  const input = ev.target as HTMLInputElement | null;
  if (!input) return;
  settings.spatialEffectWetMix = Math.max(0, Math.min(1, Number(input.value) / 100));
}

async function refreshLocalEffects() {
  localEffects.value = await echoPlayer.listLocalSpatialEffects();
}

async function loadArtistEffects(force = false) {
  if (loadingArtist.value || (artistEffects.value.length > 0 && !force)) return;
  loadingArtist.value = true;
  artistError.value = false;
  try {
    artistEffects.value = await kugouApi.getArtistSpatialEffects(1, 30);
    if (!artistEffects.value.length) artistError.value = true;
  } catch {
    artistError.value = true;
  } finally {
    loadingArtist.value = false;
  }
}

async function selectBrand(brandId: number) {
  selectedBrandId.value = brandId;
  loadingModels.value = true;
  try {
    headphoneModels.value = await kugouApi.getHeadphoneModels(brandId, 1, 30);
  } catch {
    headphoneModels.value = [];
  } finally {
    loadingModels.value = false;
  }
}

async function loadHeadphonePlaza(force = false) {
  if (loadingHeadphone.value || (headphoneBrands.value.length > 0 && !force)) return;
  loadingHeadphone.value = true;
  headphoneError.value = false;
  try {
    const [common, brands] = await Promise.all([
      kugouApi.getCommonHeadphoneEffect().catch(() => null),
      kugouApi.getHeadphoneBrands(1, 30),
    ]);
    commonHeadphone.value = common;
    headphoneBrands.value = brands;
    if (brands.length > 0 && !selectedBrandId.value) {
      await selectBrand(brands[0].brandId);
    } else if (!brands.length && !common) {
      headphoneError.value = true;
    }
  } catch {
    headphoneError.value = true;
  } finally {
    loadingHeadphone.value = false;
  }
}

async function applyRemoteOrLocalSpatial(payload: {
  id: string;
  name: string;
  source: 'artist' | 'headphone' | 'local';
  url?: string;
}) {
  if (applyingEffectId.value) return;
  echoSystem.haptic('selection');
  applyingEffectId.value = payload.id;
  try {
    const res = await echoPlayer.applySpatialEffect({
      ...payload,
      wetMix: settings.spatialEffectWetMix,
    });
    if (res.ok) {
      settings.setSpatialEffectState({
        id: res.id || payload.id,
        name: res.name || payload.name,
        source: payload.source,
        url: payload.url,
      });
      await refreshLocalEffects();
      ui.showToast(`${payload.name} 已生效`);
    } else {
      ui.showToast(res.error || '音效文件加载失败');
    }
  } finally {
    applyingEffectId.value = '';
  }
}

async function handleImportLocal() {
  echoSystem.haptic('light');
  const res = await echoPlayer.importLocalSpatialEffect();
  if (!res.ok) {
    if (!res.cancelled && res.error) {
      ui.showToast(res.error);
    }
    return;
  }
  await refreshLocalEffects();
  if (res.id) {
    await applyRemoteOrLocalSpatial({
      id: res.id,
      name: res.name || '本地音效',
      source: 'local',
    });
  }
}

async function handleDeleteLocal(id: string) {
  echoSystem.haptic('medium');
  const removed = await echoPlayer.deleteLocalSpatialEffect(id);
  if (removed) {
    if (settings.spatialEffectId === id) {
      settings.clearSpatialEffectState();
    }
    await refreshLocalEffects();
  }
}

function handleRestoreOriginalSpatial() {
  echoSystem.haptic('selection');
  settings.clearSpatialEffectState();
}

function close() {
  ui.audioEffectSheetOpen = false;
}

const dragSheet = useDraggableSheet({
  onDismiss: close,
});

watch(
  () => ui.audioEffectSheetOpen,
  (open) => {
    if (open) {
      dragSheet.reset();
      void refreshLocalEffects();
    }
  },
);

watch([activeTab, spatialSubTab], ([tab, sub]) => {
  if (tab !== 'spatial') return;
  if (sub === 'mine') void refreshLocalEffects();
  if (sub === 'artist') void loadArtistEffects();
  if (sub === 'headphone') void loadHeadphonePlaza();
});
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
          data-audio-effect-sheet
        >
          <!-- Unified Sheet Header -->
          <div
            class="flex flex-col items-center touch-none select-none cursor-grab active:cursor-grabbing"
            @touchstart="dragSheet.onHandleTouchStart"
            @touchmove="dragSheet.onHandleTouchMove"
            @touchend="dragSheet.onHandleTouchEnd"
            @touchcancel="dragSheet.onHandleTouchEnd"
          >
            <div class="w-10 h-1 rounded-full bg-[var(--text-tertiary)] opacity-45 mb-2.5" />
            <div class="w-full flex items-center justify-between gap-2 px-1">
              <div class="flex items-center gap-2.5 min-w-0">
                <Icon :icon="iconAdjustments" class="w-5 h-5 am-accent-text shrink-0" />
                <div class="min-w-0">
                  <h3 class="text-[17px] font-bold text-[var(--text-primary)] leading-tight truncate m-0">
                    {{ t('audio.sheetTitle') }}
                  </h3>
                  <p class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5 m-0">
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

          <!-- Top 3-Tab Switcher -->
          <SegmentedControl v-model="activeTab" :options="tabOptions" data-audio-effect-tabs />

          <!-- ==================== TAB 1: BASIC QUALITY & ENGINE ==================== -->
          <div
            v-if="activeTab === 'basic'"
            class="rounded-[20px] bg-[var(--bg-card)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs"
            data-audio-tab-basic
          >
            <div class="px-4 py-3.5 space-y-2.5">
              <div class="flex items-center justify-between gap-2">
                <div class="flex items-center gap-1.5 text-[14px] font-semibold text-[var(--text-primary)]">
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

            <AudioEngineSettingsPanel compact />
          </div>

          <!-- ==================== TAB 2: 10-BAND EQ WORKBENCH ==================== -->
          <div
            v-else-if="activeTab === 'eq'"
            class="rounded-[20px] bg-[var(--bg-card)] px-4 py-4 space-y-4 shadow-xs"
            data-audio-tab-eq
          >
            <div class="flex items-center justify-between gap-2">
              <div class="min-w-0">
                <div class="text-[15px] font-bold text-[var(--text-primary)] truncate">
                  {{ t('audio.eqCustomTitle') }}
                </div>
                <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                  {{ t(`settings.eq.${settings.eqPreset}` as any) }}
                </div>
              </div>
              <button
                type="button"
                class="h-8 px-3 rounded-[10px] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12.5px] font-semibold border-0 shrink-0 am-tap"
                data-eq-reset-btn
                @click="echoSystem.haptic('selection'); settings.resetEq()"
              >
                {{ t('audio.eqReset') }}
              </button>
            </div>

            <!-- 10-Band Vertical Sliders (31Hz .. 16kHz, -12 .. +12 dB) -->
            <div class="flex items-stretch justify-between gap-1 pt-1 pb-1" data-eq-sliders-row>
              <div
                v-for="(freqLabel, idx) in EQ_BAND_LABELS"
                :key="freqLabel"
                class="flex-1 min-w-0 flex flex-col items-center gap-1.5"
              >
                <span class="text-[10px] font-medium tabular-nums text-[var(--text-secondary)] h-3.5 leading-none">
                  {{ fmtBandDb(settings.eqBands[idx] ?? 0) }}
                </span>
                <div class="relative w-full h-[126px] flex items-center justify-center">
                  <div class="aes-eq-track">
                    <div
                      class="aes-eq-fill"
                      :style="{ height: `${bandFillPct(settings.eqBands[idx] ?? 0)}%` }"
                    />
                    <div
                      class="aes-eq-thumb"
                      :style="{ bottom: `calc(${bandFillPct(settings.eqBands[idx] ?? 0)}% - 6px)` }"
                    />
                  </div>
                  <input
                    type="range"
                    min="-12"
                    max="12"
                    step="0.5"
                    :value="settings.eqBands[idx] ?? 0"
                    :aria-label="freqLabel"
                    :data-eq-band-slider="idx"
                    class="aes-eq-range"
                    @input="onEqBandInput(idx, $event)"
                  />
                </div>
                <span class="text-[10.5px] font-semibold tabular-nums text-[var(--text-secondary)]">
                  {{ freqLabel }}
                </span>
              </div>
            </div>

            <!-- 3-Column EQ Preset Tiles -->
            <div class="grid grid-cols-3 gap-2.5 pt-1" data-eq-presets-grid>
              <button
                v-for="preset in eqPresetOptions"
                :key="preset.id"
                type="button"
                class="aes-tile am-tap"
                :class="{ 'is-active': settings.eqPreset === preset.id }"
                :data-eq-preset-id="preset.id"
                @click="onSelectEqPreset(preset.id)"
              >
                {{ preset.label }}
              </button>
            </div>
          </div>

          <!-- ==================== TAB 3: SPATIAL EFFECTS & IRS CONVOLVER ==================== -->
          <div v-else class="space-y-3" data-audio-tab-spatial>
            <!-- Active Spatial Status Card -->
            <div class="rounded-[20px] bg-[var(--bg-card)] px-4 py-3.5 flex items-center justify-between gap-3 shadow-xs">
              <div class="min-w-0">
                <div class="text-[11.5px] text-[var(--text-secondary)]">{{ t('audio.spatialTitle') }}</div>
                <div class="text-[15px] font-bold text-[var(--text-primary)] truncate mt-0.5">
                  {{ settings.spatialEffectId ? settings.spatialEffectName : t('audio.spatialOriginal') }}
                </div>
              </div>
              <button
                v-if="settings.spatialEffectId"
                type="button"
                class="h-8.5 px-3 rounded-[10px] aes-active-pill text-[12.5px] font-semibold border-0 shrink-0 am-tap"
                data-spatial-restore-btn
                @click="handleRestoreOriginalSpatial"
              >
                {{ t('audio.spatialRestore') }}
              </button>
            </div>

            <!-- Wet/Dry Mix Slider Card -->
            <div class="rounded-[20px] bg-[var(--bg-card)] px-4 py-3.5 space-y-2 shadow-xs">
              <div class="flex items-center justify-between gap-2">
                <span class="text-[14px] font-semibold text-[var(--text-primary)]">{{ t('audio.spatialStrength') }}</span>
                <span class="text-[11.5px] font-semibold tabular-nums text-[var(--text-secondary)]">
                  {{ settings.spatialEffectId ? `${wetMixPct}%` : t('audio.spatialStrengthHint') }}
                </span>
              </div>
              <input
                type="range"
                min="0"
                max="100"
                step="5"
                :value="wetMixPct"
                :disabled="!settings.spatialEffectId"
                :aria-label="t('audio.spatialStrength')"
                data-spatial-wetmix-slider
                class="w-full h-1.5 accent-[var(--accent)] cursor-pointer disabled:opacity-45"
                @input="onWetMixInput"
              />
              <div class="flex items-center justify-between text-[11px] text-[var(--text-tertiary)]">
                <span>{{ t('audio.spatialOriginalEnd') }}</span>
                <span>{{ t('audio.spatialFullEnd') }}</span>
              </div>
            </div>

            <!-- Spatial Effects Library Card -->
            <div class="rounded-[20px] bg-[var(--bg-card)] px-4 py-3.5 space-y-3 shadow-xs">
              <SegmentedControl v-model="spatialSubTab" :options="spatialSubOptions" size="sm" />

              <!-- Sub-Tab 1: My Cached / Imported Effects -->
              <div v-if="spatialSubTab === 'mine'" class="space-y-2.5">
                <button
                  type="button"
                  class="w-full h-10 rounded-[14px] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap"
                  data-spatial-import-btn
                  @click="handleImportLocal"
                >
                  <Icon :icon="iconUpload" class="w-4 h-4 am-accent-text shrink-0" />
                  <span>{{ t('audio.spatialImport') }}</span>
                </button>

                <div
                  v-if="!localEffects.length"
                  class="rounded-[14px] bg-[var(--bg-subtle)]/55 px-3 py-5 text-center text-[12px] text-[var(--text-secondary)] leading-relaxed"
                >
                  {{ t('audio.spatialEmptyMine') }}
                </div>

                <div v-else class="space-y-2">
                  <div
                    v-for="item in localEffects"
                    :key="item.id"
                    class="rounded-[14px] px-3 py-2.5 flex items-center justify-between gap-2.5 transition-colors"
                    :class="settings.spatialEffectId === item.id ? 'aes-row-active' : 'bg-[var(--bg-subtle)]/55'"
                  >
                    <button
                      type="button"
                      class="flex-1 min-w-0 bg-transparent border-0 text-left flex items-center gap-2.5 am-tap p-0"
                      @click="applyRemoteOrLocalSpatial({ id: item.id, name: item.name, source: 'local' })"
                    >
                      <Icon :icon="iconMusic" class="w-4 h-4 am-accent-text shrink-0" />
                      <div class="min-w-0 flex-1">
                        <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">{{ item.name }}</div>
                        <div class="text-[11px] text-[var(--text-secondary)] tabular-nums">
                          {{ Math.max(1, Math.round(item.sizeBytes / 1024)) }} KB
                        </div>
                      </div>
                      <Icon
                        v-if="settings.spatialEffectId === item.id"
                        :icon="iconCheck"
                        class="w-4 h-4 am-accent-text shrink-0"
                      />
                    </button>
                    <button
                      type="button"
                      class="w-8 h-8 rounded-full bg-transparent border-0 text-[var(--text-tertiary)] flex items-center justify-center shrink-0 am-tap"
                      :aria-label="t('audio.spatialDelete')"
                      @click="handleDeleteLocal(item.id)"
                    >
                      <Icon :icon="iconTrash" class="w-4 h-4" />
                    </button>
                  </div>
                </div>
              </div>

              <!-- Sub-Tab 2: Online Artist Effects -->
              <div v-else-if="spatialSubTab === 'artist'" class="space-y-2">
                <div v-if="loadingArtist" class="py-8 text-center text-[12.5px] text-[var(--text-secondary)]">
                  {{ t('audio.spatialLoading') }}
                </div>
                <button
                  v-else-if="artistError"
                  type="button"
                  class="w-full py-8 rounded-[14px] bg-[var(--bg-subtle)]/55 text-[12.5px] text-[var(--text-secondary)] border-0 am-tap"
                  @click="loadArtistEffects(true)"
                >
                  {{ t('audio.spatialLoadFail') }}
                </button>
                <div v-else class="space-y-2 max-h-[280px] overflow-y-auto pr-0.5">
                  <button
                    v-for="fx in artistEffects"
                    :key="fx.id"
                    type="button"
                    class="w-full rounded-[14px] px-3 py-2.5 border-0 flex items-center justify-between gap-2.5 text-left am-tap"
                    :class="settings.spatialEffectId === fx.id ? 'aes-row-active' : 'bg-[var(--bg-subtle)]/55'"
                    @click="applyRemoteOrLocalSpatial({ id: fx.id, name: fx.name, source: 'artist', url: fx.irsUrl })"
                  >
                    <div class="w-9 h-9 rounded-[10px] bg-[var(--bg-card)] overflow-hidden flex items-center justify-center shrink-0">
                      <img v-if="fx.iconUrl" :src="fx.iconUrl" :alt="fx.name" class="w-full h-full object-cover" />
                      <Icon v-else :icon="iconSparkles" class="w-4 h-4 am-accent-text" />
                    </div>
                    <div class="min-w-0 flex-1">
                      <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">{{ fx.name }}</div>
                      <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
                        {{ fx.userCount > 0 ? `${fx.userCount} 人在用` : fx.creator }}
                      </div>
                    </div>
                    <Icon
                      v-if="applyingEffectId === fx.id"
                      :icon="iconRefresh"
                      class="w-4 h-4 am-accent-text animate-spin shrink-0"
                    />
                    <Icon
                      v-else-if="settings.spatialEffectId === fx.id"
                      :icon="iconCheck"
                      class="w-4 h-4 am-accent-text shrink-0"
                    />
                    <Icon v-else :icon="iconDownload" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
                  </button>
                </div>
              </div>

              <!-- Sub-Tab 3: Headphone Profiles -->
              <div v-else class="space-y-2.5">
                <div v-if="loadingHeadphone" class="py-8 text-center text-[12.5px] text-[var(--text-secondary)]">
                  {{ t('audio.spatialLoading') }}
                </div>
                <button
                  v-else-if="headphoneError"
                  type="button"
                  class="w-full py-8 rounded-[14px] bg-[var(--bg-subtle)]/55 text-[12.5px] text-[var(--text-secondary)] border-0 am-tap"
                  @click="loadHeadphonePlaza(true)"
                >
                  {{ t('audio.spatialLoadFail') }}
                </button>
                <template v-else>
                  <button
                    v-if="commonHeadphone"
                    type="button"
                    class="w-full rounded-[14px] px-3 py-2.5 border-0 flex items-center justify-between gap-2.5 text-left am-tap"
                    :class="settings.spatialEffectId === commonHeadphone.id ? 'aes-row-active' : 'bg-[var(--bg-subtle)]/55'"
                    @click="
                      applyRemoteOrLocalSpatial({
                        id: commonHeadphone.id,
                        name: commonHeadphone.name,
                        source: 'headphone',
                        url: commonHeadphone.irsUrl,
                      })
                    "
                  >
                    <Icon :icon="iconHeadphones" class="w-4.5 h-4.5 am-accent-text shrink-0" />
                    <div class="min-w-0 flex-1">
                      <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">
                        {{ commonHeadphone.name }}
                      </div>
                      <div class="text-[11px] text-[var(--text-secondary)]">{{ t('audio.spatialCommonHp') }}</div>
                    </div>
                    <Icon
                      :icon="settings.spatialEffectId === commonHeadphone.id ? iconCheck : iconDownload"
                      class="w-4 h-4 am-accent-text shrink-0"
                    />
                  </button>

                  <!-- Brand Chips -->
                  <div v-if="headphoneBrands.length" class="flex flex-wrap gap-1.5">
                    <button
                      v-for="b in headphoneBrands.slice(0, 12)"
                      :key="b.brandId"
                      type="button"
                      class="px-3 h-7.5 rounded-full text-[12px] font-semibold border-0 am-tap"
                      :class="
                        selectedBrandId === b.brandId
                          ? 'am-accent-bg text-white'
                          : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                      "
                      @click="selectBrand(b.brandId)"
                    >
                      {{ b.brand }}
                    </button>
                  </div>

                  <!-- Brand Models -->
                  <div v-if="loadingModels" class="py-4 text-center text-[12px] text-[var(--text-secondary)]">
                    {{ t('audio.spatialLoading') }}
                  </div>
                  <div v-else class="grid grid-cols-2 gap-2 max-h-[200px] overflow-y-auto">
                    <button
                      v-for="m in headphoneModels"
                      :key="m.modelId"
                      type="button"
                      :disabled="!m.effect"
                      class="aes-tile am-tap text-left px-3 justify-between"
                      :class="{ 'is-active': m.effect && settings.spatialEffectId === m.effect.id }"
                      @click="
                        m.effect &&
                        applyRemoteOrLocalSpatial({
                          id: m.effect.id,
                          name: `${m.brandName} ${m.model}`.trim(),
                          source: 'headphone',
                          url: m.effect.irsUrl,
                        })
                      "
                    >
                      <span class="truncate">{{ m.model }}</span>
                      <Icon
                        v-if="m.effect && settings.spatialEffectId === m.effect.id"
                        :icon="iconCheck"
                        class="w-3.5 h-3.5 shrink-0 ml-1"
                      />
                    </button>
                  </div>
                </template>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
.aes-eq-track {
  position: relative;
  width: 4px;
  height: 112px;
  border-radius: 999px;
  background: var(--bg-subtle);
}

.aes-eq-fill {
  position: absolute;
  bottom: 0;
  left: 0;
  right: 0;
  border-radius: 999px;
  background: var(--accent);
}

.aes-eq-thumb {
  position: absolute;
  left: 50%;
  width: 12px;
  height: 12px;
  margin-left: -6px;
  border-radius: 50%;
  background: #ffffff;
  border: 2px solid var(--accent);
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.25);
  pointer-events: none;
}

.aes-eq-range {
  position: absolute;
  width: 118px;
  height: 28px;
  opacity: 0.001;
  transform: rotate(-90deg);
  cursor: pointer;
}

.aes-tile {
  height: 44px;
  padding: 0 10px;
  border-radius: 14px;
  background: var(--bg-subtle);
  color: var(--text-primary);
  border: 1px solid transparent;
  font-size: 13px;
  font-weight: 600;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 0;
  cursor: pointer;
}

.aes-tile.is-active {
  background: rgba(52, 86, 190, 0.14);
  color: var(--accent);
  border-color: rgba(52, 86, 190, 0.42);
}

.dark .aes-tile.is-active {
  background: rgba(107, 150, 255, 0.18);
  color: var(--accent);
  border-color: rgba(107, 150, 255, 0.45);
}

.aes-row-active {
  background: rgba(52, 86, 190, 0.12);
}

.dark .aes-row-active {
  background: rgba(107, 150, 255, 0.16);
}

.aes-active-pill {
  background: rgba(52, 86, 190, 0.14);
  color: var(--accent);
}

.dark .aes-active-pill {
  background: rgba(107, 150, 255, 0.18);
  color: var(--accent);
}
</style>
