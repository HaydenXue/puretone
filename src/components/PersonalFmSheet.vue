<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconHeartOff from '@iconify/icons-tabler/heart-off';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconRadio from '@iconify/icons-tabler/radio';
import iconX from '@iconify/icons-tabler/x';
import {
  kugouApi,
  type FmStationItem,
  type PersonalFmMode,
  type PersonalFmPoolId,
} from '@/services/kugou/kugouEngine';
import { usePlayerStore } from '@/stores/player';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { echoSystem } from '@/native/echoSystem';
import SegmentedControl from './SegmentedControl.vue';

const props = defineProps<{
  open: boolean;
}>();

const emit = defineEmits<{
  close: [];
}>();

const player = usePlayerStore();

const modeOptions: Array<{ id: PersonalFmMode; label: string }> = [
  { id: 'normal', label: '红心' },
  { id: 'small', label: '小众' },
  { id: 'peak', label: '速览' },
  { id: 'radio', label: '电台' },
];

const poolOptions: Array<{ id: PersonalFmPoolId; label: string }> = [
  { id: 0, label: '口味' },
  { id: 1, label: '风格' },
  { id: 2, label: '探索' },
];

const draftMode = ref<PersonalFmMode>(player.fmMode);
const draftPoolId = ref<PersonalFmPoolId>(player.fmPoolId);
const stations = ref<FmStationItem[]>([]);
const loadingStations = ref(false);
const activeStationCat = ref('全部');
const switching = ref(false);

const stationCategories = computed(() => {
  const cats = new Set<string>(['全部']);
  for (const s of stations.value) {
    if (s.category) cats.add(s.category);
  }
  return Array.from(cats);
});

const visibleStations = computed(() => {
  if (activeStationCat.value === '全部') return stations.value;
  return stations.value.filter((s) => s.category === activeStationCat.value);
});

const activeModeHeadline = computed(() => {
  if (draftMode.value === 'radio') {
    return player.fmStation?.name || '风格场景电台';
  }
  if (draftMode.value === 'small') return '小众 Radio';
  if (draftMode.value === 'peak') return '速览 Radio';
  return '红心 Radio';
});

const activeModeSubtitle = computed(() => {
  if (draftMode.value === 'radio') {
    return '44 个官方主题与风格电台，点选即刻畅听';
  }
  const poolDesc =
    draftPoolId.value === 1
      ? '根据风格动态推送'
      : draftPoolId.value === 2
        ? '探索更多新鲜好歌'
        : '根据口味实时推送';
  return player.playMode === 'fm' && player.currentSong
    ? `${poolDesc} · ${player.currentSong.title}`
    : poolDesc;
});

const isFmActivelyPlaying = computed(() => player.playMode === 'fm' && player.isPlaying);

async function loadStations(force = false) {
  if (loadingStations.value || (stations.value.length > 0 && !force)) return;
  loadingStations.value = true;
  try {
    stations.value = await kugouApi.getFmStations();
  } catch {
    stations.value = [];
  } finally {
    loadingStations.value = false;
  }
}

async function applyMode(mode: PersonalFmMode) {
  draftMode.value = mode;
  echoSystem.haptic('selection');
  if (mode === 'radio') {
    void loadStations();
    if (player.fmStation) {
      switching.value = true;
      try {
        await player.playPersonalFm({ mode: 'radio', station: player.fmStation });
      } finally {
        switching.value = false;
      }
    }
    return;
  }
  switching.value = true;
  try {
    await player.playPersonalFm({ mode, poolId: draftPoolId.value });
  } finally {
    switching.value = false;
  }
}

async function applyPool(poolId: PersonalFmPoolId) {
  draftPoolId.value = poolId;
  echoSystem.haptic('selection');
  if (draftMode.value === 'radio') {
    draftMode.value = 'normal';
  }
  switching.value = true;
  try {
    await player.playPersonalFm({ mode: draftMode.value, poolId });
  } finally {
    switching.value = false;
  }
}

async function selectStation(st: FmStationItem) {
  draftMode.value = 'radio';
  echoSystem.haptic('selection');
  switching.value = true;
  try {
    await player.playPersonalFm({
      mode: 'radio',
      station: { fmid: st.fmid, fmtype: st.fmtype, name: st.name },
    });
  } finally {
    switching.value = false;
  }
}

async function handleMainPlayToggle() {
  if (player.playMode === 'fm' && player.currentSong) {
    await player.togglePlay();
    return;
  }
  switching.value = true;
  try {
    await player.playPersonalFm({
      mode: draftMode.value,
      poolId: draftPoolId.value,
      station: draftMode.value === 'radio' ? player.fmStation : undefined,
    });
  } finally {
    switching.value = false;
  }
}

async function handleDislikeSkip() {
  echoSystem.haptic('light');
  await player.dislikeCurrentFmTrack();
}

function close() {
  emit('close');
}

const dragSheet = useDraggableSheet({ onDismiss: close });

watch(
  () => props.open,
  (isOpen) => {
    if (isOpen) {
      dragSheet.reset();
      draftMode.value = player.fmMode;
      draftPoolId.value = player.fmPoolId;
      void loadStations();
    }
  },
);
</script>

<template>
  <Transition name="lg-modal">
    <div
      v-if="open"
      class="fixed top-0 right-0 bottom-0 left-0 z-[96] flex flex-col justify-end lg-scrim"
      @click="close"
    >
      <div class="lg-sheet-slide" @click.stop>
        <div
          class="lg-sheet-panel w-full h-[76vh] max-h-[82vh] flex flex-col overflow-hidden rounded-t-[28px] px-4 pt-2.5 pb-[calc(var(--safe-bottom)+14px)] shadow-2xl"
          :style="dragSheet.sheetStyle.value"
          data-personal-fm-sheet
        >
          <!-- Pinned Header -->
          <div class="shrink-0 pb-3">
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
                  <Icon :icon="iconRadio" class="w-5 h-5 am-accent-text shrink-0" />
                  <div class="min-w-0">
                    <h3 class="text-[17px] font-bold text-[var(--text-primary)] leading-tight truncate m-0">
                      私人 FM
                    </h3>
                    <p class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5 m-0">
                      实时推送契合口味的音乐，随反馈动态更新
                    </p>
                  </div>
                </div>
                <button
                  type="button"
                  class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] flex items-center justify-center border-0 am-tap shrink-0"
                  aria-label="关闭"
                  @touchstart.stop
                  @click="close"
                >
                  <Icon :icon="iconX" class="w-4 h-4" />
                </button>
              </div>
            </div>
          </div>

          <!-- Single Scrollable Content -->
          <div class="flex-1 min-h-0 overflow-y-auto am-scroll space-y-3.5 pb-2">
            <!-- EchoMusic-style Personal FM Hero Card -->
            <div class="fm-hero-card rounded-[22px] p-4 text-white space-y-3.5 shadow-md">
              <!-- 4 Mode Pills: 红心 / 小众 / 速览 / 电台 -->
              <div class="grid grid-cols-4 gap-1.5 p-1 rounded-[14px] bg-black/22">
                <button
                  v-for="opt in modeOptions"
                  :key="opt.id"
                  type="button"
                  class="h-8 rounded-[10px] text-[13px] font-semibold border-0 am-tap transition-colors"
                  :class="draftMode === opt.id ? 'bg-white/24 text-white shadow-xs' : 'bg-transparent text-white/72'"
                  :data-fm-mode="opt.id"
                  @click="applyMode(opt.id)"
                >
                  {{ opt.label }}
                </button>
              </div>

              <!-- Current Radio Title & Controls -->
              <div class="flex items-end justify-between gap-3 pt-1">
                <div class="min-w-0 flex-1">
                  <div class="text-[21px] font-bold tracking-tight leading-tight truncate">
                    {{ activeModeHeadline }}
                  </div>
                  <div class="text-[12.5px] text-white/78 truncate mt-1">
                    {{ switching ? '正在切换推荐流…' : activeModeSubtitle }}
                  </div>
                </div>

                <div class="flex items-center gap-2 shrink-0">
                  <button
                    type="button"
                    class="w-10 h-10 rounded-full bg-white/14 text-white/90 border-0 flex items-center justify-center am-tap"
                    aria-label="不喜欢并切下一首"
                    title="不喜欢并换一首"
                    @click="handleDislikeSkip"
                  >
                    <Icon :icon="iconHeartOff" class="w-4.5 h-4.5" />
                  </button>
                  <button
                    type="button"
                    class="w-11 h-11 rounded-full bg-white text-[#12263f] border-0 flex items-center justify-center shadow-md am-tap"
                    aria-label="播放或暂停私人 FM"
                    @click="handleMainPlayToggle"
                  >
                    <Icon
                      :icon="isFmActivelyPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
                      class="w-5 h-5"
                      :class="isFmActivelyPlaying ? '' : 'translate-x-[1px]'"
                    />
                  </button>
                </div>
              </div>
            </div>

            <!-- 3 Recommendation Pool Pills: 口味 / 风格 / 探索 -->
            <div v-show="draftMode !== 'radio'" class="rounded-[18px] bg-[var(--bg-card)] px-3.5 py-3 space-y-2 shadow-xs">
              <div class="text-[12.5px] font-semibold text-[var(--text-secondary)]">推荐偏好</div>
              <SegmentedControl
                :model-value="draftPoolId"
                :options="poolOptions"
                size="sm"
                data-fm-pool-tabs
                @update:model-value="applyPool($event as PersonalFmPoolId)"
              />
            </div>

            <!-- 44 Official Style & Scene Radio Stations -->
            <div class="rounded-[20px] bg-[var(--bg-card)] px-3.5 py-3.5 space-y-3 shadow-xs">
              <div class="flex items-center justify-between gap-2">
                <div class="text-[14px] font-bold text-[var(--text-primary)]">风格与场景电台</div>
                <span v-if="stations.length" class="text-[11px] text-[var(--text-tertiary)] tabular-nums">
                  {{ stations.length }} 个频道
                </span>
              </div>

              <!-- Category Chips -->
              <div v-if="stationCategories.length > 1" class="flex flex-wrap gap-1.5">
                <button
                  v-for="cat in stationCategories"
                  :key="cat"
                  type="button"
                  class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 am-tap"
                  :class="
                    activeStationCat === cat
                      ? 'am-accent-bg text-white'
                      : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                  "
                  @click="activeStationCat = cat"
                >
                  {{ cat }}
                </button>
              </div>

              <div v-if="loadingStations" class="py-6 text-center text-[12.5px] text-[var(--text-secondary)]">
                加载电台频道…
              </div>
              <div v-else-if="visibleStations.length" class="grid grid-cols-2 gap-2" data-fm-stations-grid>
                <button
                  v-for="st in visibleStations"
                  :key="st.fmid"
                  type="button"
                  class="h-11 px-3 rounded-[13px] border text-left flex items-center justify-between gap-2 am-tap"
                  :class="
                    draftMode === 'radio' && player.fmStation?.fmid === st.fmid
                      ? 'fm-station-active'
                      : 'bg-[var(--bg-subtle)]/75 border-transparent text-[var(--text-primary)]'
                  "
                  @click="selectStation(st)"
                >
                  <span class="text-[13px] font-semibold truncate">{{ st.name }}</span>
                  <span class="text-[10.5px] opacity-65 shrink-0">{{ st.category }}</span>
                </button>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
.fm-hero-card {
  background: linear-gradient(140deg, #1b4d3e 0%, #153554 54%, #10192b 100%);
}

.fm-station-active {
  background: rgba(52, 86, 190, 0.14);
  color: var(--accent);
  border-color: rgba(52, 86, 190, 0.42);
}

.dark .fm-station-active {
  background: rgba(107, 150, 255, 0.18);
  color: var(--accent);
  border-color: rgba(107, 150, 255, 0.45);
}
</style>
