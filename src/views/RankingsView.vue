<script setup lang="ts">
import { computed, onMounted, ref } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconTrophy from '@iconify/icons-tabler/trophy';
import { kugouApi, type RankChartSummary } from '@/services/kugou/kugouEngine';
import { useI18n } from '@/i18n';
import { useCollapsingTitle } from '@/composables/useCollapsingTitle';
import { echoSystem } from '@/native/echoSystem';

const router = useRouter();
const { t } = useI18n();
const { largeTitleOpacity, compactTitleOpacity, headerGlassActive, onScroll } = useCollapsingTitle();

const charts = ref<RankChartSummary[]>([]);
const loading = ref(true);
const activeZone = ref('全部');

const ZONE_ORDER = ['热门榜', '地区榜', '特色榜', '全球榜', '曲风榜', '其他'];

const zones = computed(() => {
  const present = new Set<string>();
  for (const c of charts.value) {
    if (c.zone) present.add(c.zone);
  }
  const ordered = ZONE_ORDER.filter((z) => present.has(z));
  for (const z of present) {
    if (!ordered.includes(z)) ordered.push(z);
  }
  return ['全部', ...ordered];
});

const visibleCharts = computed(() => {
  if (activeZone.value === '全部') return charts.value;
  return charts.value.filter((c) => c.zone === activeZone.value);
});

function openRank(chart: RankChartSummary) {
  echoSystem.haptic('light');
  void router.push({
    path: `/rank/${chart.rankId}`,
    query: {
      name: chart.name,
      cover: chart.coverUrl,
      intro: chart.intro,
      freq: chart.updateFrequency,
    },
  });
}

onMounted(async () => {
  try {
    charts.value = await kugouApi.getRankList();
  } catch {
    charts.value = [];
  } finally {
    loading.value = false;
  }
});
</script>

<template>
  <div class="h-full flex flex-col relative bg-[var(--bg-canvas)]">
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
          音乐排行榜
        </span>
        <span class="w-12 shrink-0" />
      </div>
    </header>

    <div class="flex-1 am-scroll pb-48" @scroll.passive="onScroll">
      <div class="px-5 pt-[calc(var(--safe-top)+48px)] pb-3" :style="{ opacity: largeTitleOpacity }">
        <h1 class="text-[30px] font-bold tracking-tight text-[var(--text-primary)] m-0">音乐排行榜</h1>
        <p class="text-[13px] text-[var(--text-secondary)] mt-1 m-0">
          精选 {{ charts.length || 55 }} 个官方实时音乐榜单
        </p>
      </div>

      <!-- Zone Filter Chips (Single-Row Horizontal Scroll) -->
      <div v-if="zones.length > 1" class="px-5 pb-3 am-hscroll flex items-center gap-1.5">
        <button
          v-for="z in zones"
          :key="z"
          type="button"
          class="px-3.5 h-8 rounded-full text-[12.5px] font-semibold border-0 shrink-0 am-tap"
          :class="activeZone === z ? 'am-accent-bg text-white' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
          @click="activeZone = z"
        >
          {{ z }}
        </button>
      </div>

      <div v-if="loading" class="px-5 space-y-3">
        <div v-for="i in 6" :key="i" class="h-24 rounded-[18px] bg-[var(--bg-subtle)] animate-pulse" />
      </div>

      <div v-else-if="!visibleCharts.length" class="px-5 py-16 text-center text-[14px] text-[var(--text-secondary)]">
        暂无榜单数据，请检查网络后重试
      </div>

      <div v-else class="px-5 space-y-3">
        <button
          v-for="chart in visibleCharts"
          :key="chart.rankId"
          type="button"
          class="w-full rounded-[18px] bg-[var(--bg-card)] p-3 border-0 shadow-xs flex items-center gap-3.5 text-left am-tap"
          @click="openRank(chart)"
        >
          <div class="w-20 h-20 rounded-[13px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 relative">
            <img
              v-if="chart.coverUrl"
              :src="chart.coverUrl"
              :alt="chart.name"
              loading="lazy"
              class="w-full h-full object-cover"
            />
            <div v-else class="w-full h-full flex items-center justify-center am-accent-text">
              <Icon :icon="iconTrophy" class="w-7 h-7" />
            </div>
          </div>

          <div class="min-w-0 flex-1 space-y-1">
            <div class="flex items-center justify-between gap-2">
              <div class="text-[15.5px] font-bold text-[var(--text-primary)] truncate">{{ chart.name }}</div>
              <span
                v-if="chart.updateFrequency"
                class="text-[10.5px] text-[var(--text-tertiary)] shrink-0"
              >
                {{ chart.updateFrequency }}
              </span>
            </div>
            <div v-if="chart.previewSongs.length" class="space-y-0.5">
              <div
                v-for="(s, idx) in chart.previewSongs"
                :key="idx"
                class="text-[12px] text-[var(--text-secondary)] truncate"
              >
                <span class="font-semibold text-[var(--text-primary)] mr-1">{{ idx + 1 }}.</span>
                <span>{{ s.title }}</span>
                <span class="opacity-70"> - {{ s.artist }}</span>
              </div>
            </div>
            <div v-else-if="chart.intro" class="text-[12px] text-[var(--text-secondary)] truncate">
              {{ chart.intro }}
            </div>
          </div>

          <Icon :icon="iconChevronRight" class="w-4.5 h-4.5 text-[var(--text-tertiary)] shrink-0" />
        </button>
      </div>
    </div>
  </div>
</template>
