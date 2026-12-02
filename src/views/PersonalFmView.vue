<script setup lang="ts">
import { computed, onMounted, ref } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartOff from '@iconify/icons-tabler/heart-off';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconRadio from '@iconify/icons-tabler/radio';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconWaveSine from '@iconify/icons-tabler/wave-sine';
import {
  kugouApi,
  type FmStationItem,
  type PersonalFmMode,
  type PersonalFmPoolId,
} from '@/services/kugou/kugouEngine';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';
import { useCollapsingTitle } from '@/composables/useCollapsingTitle';
import { echoSystem } from '@/native/echoSystem';
import SegmentedControl from '@/components/SegmentedControl.vue';

const router = useRouter();
const player = usePlayerStore();
const { t } = useI18n();
const { largeTitleOpacity, compactTitleOpacity, headerGlassActive, onScroll } = useCollapsingTitle();

type FmSectionTab = 'roam' | 'stations';
type RoamModeId = 'normal' | 'small' | 'peak';

const activeTab = ref<FmSectionTab>(player.fmMode === 'radio' ? 'stations' : 'roam');
const selectedMode = ref<RoamModeId>(
  player.fmMode === 'small' ? 'small' : player.fmMode === 'peak' ? 'peak' : 'normal',
);
const selectedPoolId = ref<PersonalFmPoolId>(player.fmPoolId);

const stations = ref<FmStationItem[]>([]);
const loadingStations = ref(true);
const activeStationCat = ref('全部');
const startingPlayback = ref(false);

const sectionTabs: Array<{ id: FmSectionTab; label: string }> = [
  { id: 'roam', label: '个性漫游' },
  { id: 'stations', label: '风格电台' },
];

const roamModeCards: Array<{
  id: RoamModeId;
  title: string;
  desc: string;
  icon: typeof iconHeart;
  tint: string;
}> = [
  {
    id: 'normal',
    title: '红心 Radio',
    desc: '基于日常收听与红心偏爱推送',
    icon: iconHeart,
    tint: 'rgba(250, 45, 72, 0.14)',
  },
  {
    id: 'small',
    title: '小众 Radio',
    desc: '挖掘冷门宝藏与独立精选佳作',
    icon: iconSparkles,
    tint: 'rgba(99, 102, 241, 0.15)',
  },
  {
    id: 'peak',
    title: '速览 Radio',
    desc: '快速邂逅高潮抓耳的风格好歌',
    icon: iconWaveSine,
    tint: 'rgba(16, 185, 129, 0.15)',
  },
];

const poolOptions: Array<{ id: PersonalFmPoolId; label: string }> = [
  { id: 0, label: '口味' },
  { id: 1, label: '风格' },
  { id: 2, label: '探索' },
];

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

const selectedRoamTitle = computed(() => {
  const found = roamModeCards.find((m) => m.id === selectedMode.value);
  return found?.title || '红心 Radio';
});

const selectedPoolLabel = computed(() => {
  return selectedPoolId.value === 1 ? '风格' : selectedPoolId.value === 2 ? '探索' : '口味';
});

const isPlayingSelectedRoam = computed(
  () =>
    player.playMode === 'fm' &&
    player.fmMode === selectedMode.value &&
    player.fmPoolId === selectedPoolId.value &&
    Boolean(player.currentSong),
);

function selectRoamMode(mode: RoamModeId) {
  echoSystem.haptic('selection');
  selectedMode.value = mode;
  // Preview & persist preference ONLY — never auto-play before user taps Play!
  player.setPersonalFmPreferences({ mode, poolId: selectedPoolId.value });
}

function selectRoamPool(poolId: PersonalFmPoolId) {
  echoSystem.haptic('selection');
  selectedPoolId.value = poolId;
  // Preview & persist preference ONLY — never auto-play before user taps Play!
  player.setPersonalFmPreferences({ mode: selectedMode.value, poolId });
}

async function handlePrimaryRoamPlay() {
  echoSystem.haptic('light');
  if (isPlayingSelectedRoam.value) {
    await player.togglePlay();
    return;
  }
  startingPlayback.value = true;
  try {
    await player.playPersonalFm({
      mode: selectedMode.value as PersonalFmMode,
      poolId: selectedPoolId.value,
    });
  } finally {
    startingPlayback.value = false;
  }
}

async function handleDislikeSkip() {
  echoSystem.haptic('light');
  await player.dislikeCurrentFmTrack();
}

async function playStation(st: FmStationItem) {
  echoSystem.haptic('selection');
  startingPlayback.value = true;
  try {
    await player.playPersonalFm({
      mode: 'radio',
      station: { fmid: st.fmid, fmtype: st.fmtype, name: st.name },
    });
  } finally {
    startingPlayback.value = false;
  }
}

const STATION_TINTS = [
  'rgba(250, 45, 72, 0.14)',
  'rgba(52, 86, 190, 0.14)',
  'rgba(16, 185, 129, 0.15)',
  'rgba(245, 158, 11, 0.15)',
  'rgba(139, 92, 246, 0.15)',
];

function stationTint(idx: number): string {
  return STATION_TINTS[idx % STATION_TINTS.length];
}

onMounted(async () => {
  try {
    stations.value = await kugouApi.getFmStations();
  } catch {
    stations.value = [];
  } finally {
    loadingStations.value = false;
  }
});
</script>

<template>
  <div class="h-full flex flex-col relative bg-[var(--bg-canvas)]" data-personal-fm-page>
    <!-- Collapsing Sticky Header (Symmetric with DailyRecommendView / RankingsView) -->
    <header class="sticky-bar" :class="{ 'sticky-glass': headerGlassActive }">
      <div class="h-11 px-3 flex items-center justify-between gap-2">
        <button
          type="button"
          class="flex items-center gap-0.5 text-[16px] font-medium am-accent-text bg-transparent border-0 p-1 am-tap shrink-0"
          @click="router.back()"
        >
          <Icon :icon="iconChevronLeft" class="w-6 h-6" />
          <span>{{ t('common.back') }}</span>
        </button>
        <span
          class="text-[16px] font-semibold truncate flex-1 text-center text-[var(--text-primary)] pointer-events-none"
          :style="{ opacity: compactTitleOpacity }"
        >
          私人 FM
        </span>
        <span class="w-12 shrink-0" />
      </div>
    </header>

    <div class="flex-1 am-scroll pb-48" @scroll.passive="onScroll">
      <!-- Large Title -->
      <div class="px-5 pt-[calc(var(--safe-top)+48px)] pb-3" :style="{ opacity: largeTitleOpacity }">
        <h1 class="text-[30px] font-bold tracking-tight text-[var(--text-primary)] m-0">私人 FM</h1>
        <p class="text-[13px] text-[var(--text-secondary)] mt-1 m-0">
          自由选择漫游模式与偏好，或探索 {{ stations.length || 44 }} 个风格场景电台
        </p>
      </div>

      <!-- Clean 2-Tab Section Switcher: Roam | Stations -->
      <div class="px-5 pb-4">
        <SegmentedControl v-model="activeTab" :options="sectionTabs" data-fm-section-tabs />
      </div>

      <!-- ==================== TAB 1: PERSONALIZED ROAM ==================== -->
      <div v-show="activeTab === 'roam'" class="px-5 space-y-4" data-fm-tab-roam>
        <!-- Explicit Action Banner (Play ONLY when user taps this button) -->
        <div class="fm-action-banner rounded-[22px] p-4 text-white shadow-md flex items-center justify-between gap-3">
          <div class="min-w-0 flex-1">
            <div class="inline-flex items-center gap-1.5 text-[11px] font-semibold text-white/80">
              <Icon :icon="iconRadio" class="w-3.5 h-3.5 shrink-0" />
              <span>{{ isPlayingSelectedRoam && player.isPlaying ? '正在播放' : '已选方案' }}</span>
            </div>
            <div class="text-[20px] font-bold tracking-tight truncate mt-1">
              {{ selectedRoamTitle }} · {{ selectedPoolLabel }}
            </div>
            <div class="text-[12px] text-white/75 truncate mt-0.5">
              {{
                startingPlayback
                  ? '正在加载推荐曲目…'
                  : isPlayingSelectedRoam && player.currentSong
                    ? `${player.currentSong.title} - ${player.currentSong.artist}`
                    : '调整下方模式或偏好后，点击右侧按钮开始播放'
              }}
            </div>
          </div>

          <div class="flex items-center gap-2 shrink-0">
            <button
              v-if="player.playMode === 'fm' && player.currentSong"
              type="button"
              class="w-10 h-10 rounded-full bg-white/16 text-white border-0 flex items-center justify-center am-tap"
              aria-label="不喜欢并换一首"
              title="不喜欢并换一首"
              data-fm-dislike-btn
              @click="handleDislikeSkip"
            >
              <Icon :icon="iconHeartOff" class="w-4.5 h-4.5" />
            </button>
            <button
              type="button"
              class="h-11 px-4 rounded-full bg-white text-[#12263f] text-[13.5px] font-bold border-0 inline-flex items-center gap-1.5 shadow-md am-tap"
              data-fm-primary-play-btn
              @click="handlePrimaryRoamPlay"
            >
              <Icon
                :icon="isPlayingSelectedRoam && player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
                class="w-4 h-4 shrink-0"
              />
              <span>{{ isPlayingSelectedRoam && player.isPlaying ? '暂停' : '开始播放' }}</span>
            </button>
          </div>
        </div>

        <!-- 3 Roam Mode Cards (Select Only, Zero Auto-Play) -->
        <div class="space-y-2">
          <div class="text-[12.5px] font-semibold text-[var(--text-secondary)] px-1">漫游模式</div>
          <div class="space-y-2">
            <button
              v-for="item in roamModeCards"
              :key="item.id"
              type="button"
              class="w-full rounded-[18px] p-3.5 border text-left flex items-center gap-3.5 am-tap transition-colors"
              :class="selectedMode === item.id ? 'fm-card-selected' : 'bg-[var(--bg-card)] border-transparent shadow-xs'"
              :data-fm-mode="item.id"
              @click="selectRoamMode(item.id)"
            >
              <div
                class="w-10 h-10 rounded-[12px] flex items-center justify-center shrink-0"
                :style="{ background: item.tint }"
              >
                <Icon :icon="item.icon" class="w-5 h-5 am-accent-text" />
              </div>
              <div class="min-w-0 flex-1">
                <div class="text-[15px] font-bold text-[var(--text-primary)] leading-tight">{{ item.title }}</div>
                <div class="text-[12px] text-[var(--text-secondary)] mt-0.5 truncate">{{ item.desc }}</div>
              </div>
              <span
                class="w-5 h-5 rounded-full border-2 flex items-center justify-center shrink-0"
                :class="selectedMode === item.id ? 'border-[var(--accent)]' : 'border-[var(--hairline)]'"
              >
                <span v-if="selectedMode === item.id" class="w-2.5 h-2.5 rounded-full am-accent-bg" />
              </span>
            </button>
          </div>
        </div>

        <!-- Recommendation Pool Selector (Select Only, Zero Auto-Play) -->
        <div class="rounded-[20px] bg-[var(--bg-card)] p-4 space-y-2.5 shadow-xs">
          <div class="flex items-center justify-between gap-2">
            <span class="text-[14px] font-bold text-[var(--text-primary)]">推荐偏好</span>
            <span class="text-[11.5px] text-[var(--text-secondary)]">
              {{
                selectedPoolId === 1
                  ? '偏向相近曲风'
                  : selectedPoolId === 2
                    ? '拓展新鲜未知曲目'
                    : '贴合历史听歌口味'
              }}
            </span>
          </div>
          <SegmentedControl
            :model-value="selectedPoolId"
            :options="poolOptions"
            data-fm-pool-control
            @update:model-value="selectRoamPool($event as PersonalFmPoolId)"
          />
        </div>
      </div>

      <!-- ==================== TAB 2: 44 OFFICIAL STYLE STATIONS ==================== -->
      <div v-show="activeTab === 'stations'" class="space-y-3" data-fm-tab-stations>
        <!-- Single-Row Horizontal Category Chips -->
        <div v-if="stationCategories.length > 1" class="px-5 am-hscroll flex items-center gap-1.5">
          <button
            v-for="cat in stationCategories"
            :key="cat"
            type="button"
            class="px-3.5 h-8 rounded-full text-[12.5px] font-semibold border-0 shrink-0 am-tap"
            :class="activeStationCat === cat ? 'am-accent-bg text-white' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
            @click="activeStationCat = cat"
          >
            {{ cat }}
          </button>
        </div>

        <div v-if="loadingStations" class="px-5 grid grid-cols-2 gap-2.5">
          <div v-for="i in 8" :key="i" class="h-18 rounded-[16px] bg-[var(--bg-subtle)] animate-pulse" />
        </div>

        <div v-else-if="!visibleStations.length" class="px-5 py-16 text-center text-[13px] text-[var(--text-secondary)]">
          暂无风格电台数据，请检查网络后重试
        </div>

        <div v-else class="px-5 grid grid-cols-2 gap-2.5">
          <button
            v-for="(st, idx) in visibleStations"
            :key="`${st.fmid}-${st.fmtype}`"
            type="button"
            class="rounded-[16px] px-3 py-3 border text-left flex items-center gap-2.5 am-tap transition-colors"
            :class="
              player.playMode === 'fm' && player.fmMode === 'radio' && player.fmStation?.fmid === st.fmid
                ? 'fm-card-selected'
                : 'bg-[var(--bg-card)] border-transparent shadow-xs'
            "
            @click="playStation(st)"
          >
            <div
              class="w-9 h-9 rounded-[11px] flex items-center justify-center shrink-0"
              :style="{ background: stationTint(idx) }"
            >
              <Icon :icon="iconRadio" class="w-4.5 h-4.5 am-accent-text" />
            </div>
            <div class="min-w-0 flex-1">
              <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">{{ st.name }}</div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">{{ st.category || '风格电台' }}</div>
            </div>
            <Icon :icon="iconPlayerPlayFilled" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
          </button>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fm-action-banner {
  background: linear-gradient(135deg, #1b5946 0%, #173a5e 58%, #10192b 100%);
}

.fm-card-selected {
  background: rgba(52, 86, 190, 0.10);
  border-color: rgba(52, 86, 190, 0.42);
}

.dark .fm-card-selected {
  background: rgba(107, 150, 255, 0.14);
  border-color: rgba(107, 150, 255, 0.45);
}
</style>
