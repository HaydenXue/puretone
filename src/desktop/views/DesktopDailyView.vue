<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconRefresh from '@iconify/icons-tabler/refresh';
import type { PlaylistActionContext, Song } from '@/types/music';
import { buildDailySongCanonicalKey, deduplicateDailySongs, kugouApi } from '@/services/kugou/kugouEngine';
import {
  readDailyRecommendSnapshot,
  writeDailyRecommendSnapshot,
} from '@/services/playback/playlistSnapshotCache';
import { useAccountsStore } from '@/stores/accounts';
import { useNetworkStore } from '@/stores/network';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { useDailyDislike } from '@/composables/useDailyDislike';
import DesktopPlaylistHero from '../DesktopPlaylistHero.vue';
import DesktopSongTable from '../DesktopSongTable.vue';

defineOptions({ name: 'DesktopDailyView' });

const accounts = useAccountsStore();
const network = useNetworkStore();
const player = usePlayerStore();
const ui = useUiStore();
const { t, effectiveLocale } = useI18n();
const dailyDislike = useDailyDislike();

const scrollRef = ref<HTMLElement | null>(null);
const songs = ref<Song[]>([]);
const loading = ref(true);
const refreshingBatch = ref(false);
const loadError = ref(false);
const batchIndex = ref(0);
const seenBatchKeys = new Set<string>();

function rememberBatchSongs(list: readonly Song[]) {
  for (const s of list) {
    const h = String(s.hash || s.id || '').trim().toLowerCase();
    if (h) seenBatchKeys.add(h);
    const c = buildDailySongCanonicalKey(s);
    if (c) seenBatchKeys.add(c);
  }
}

function getRecentHashes(): string[] {
  return player.recentPlays
    .slice(0, 48)
    .map((s) => String(s.hash || s.id || '').trim().toLowerCase())
    .filter(Boolean);
}

const now = new Date();
const weekdayLabels = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
const enWeekdays = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];
const dateBadge = computed(() =>
  effectiveLocale.value === 'en'
    ? `DAILY MIX · ${now.getMonth() + 1}/${now.getDate()} ${enWeekdays[now.getDay()] || ''}`
    : `DAILY MIX · ${now.getMonth() + 1}月${now.getDate()}日 ${weekdayLabels[now.getDay()] || ''}`,
);

const heroCovers = computed(() =>
  songs.value
    .map((s) => s.coverUrl)
    .filter((u): u is string => Boolean(u))
    .slice(0, 4),
);

async function loadDaily(forceRefresh = false) {
  await dailyDislike.ensureDislikedLoaded();
  const uid = accounts.activeAccount?.userid || '';
  const recentHashes = getRecentHashes();
  loadError.value = false;
  if (!forceRefresh && uid && !songs.value.length) {
    const cached = await readDailyRecommendSnapshot(uid);
    if (cached?.length) {
      const dedupCached = deduplicateDailySongs(dailyDislike.filterDailySongs(cached), { recentHashes });
      songs.value = dedupCached;
      rememberBatchSongs(dedupCached);
      loading.value = false;
    }
  }
  if (!songs.value.length) loading.value = true;
  try {
    if (forceRefresh && songs.value.length > 0) {
      refreshingBatch.value = true;
      rememberBatchSongs(songs.value);
      const freshBatch = await kugouApi.getFreshDailyBatch({
        seedSongs: [...player.recentPlays.slice(0, 12), ...songs.value.slice(0, 12)],
        recentHashes,
        excludeKeys: seenBatchKeys,
        batchIndex: batchIndex.value,
        limit: 30,
      });
      batchIndex.value += 1;
      const filteredBatch = dailyDislike.filterDailySongs(freshBatch);
      if (filteredBatch.length > 0) {
        songs.value = filteredBatch;
        rememberBatchSongs(filteredBatch);
        ui.showToast(`已为你换一批 ${filteredBatch.length} 首新精选`);
        return;
      }
    }
    const fresh = await kugouApi.getEverydayRecommend({ recentHashes });
    if (fresh.length > 0) {
      const filtered = dailyDislike.filterDailySongs(fresh);
      songs.value = filtered;
      rememberBatchSongs(filtered);
      if (uid) void writeDailyRecommendSnapshot(uid, fresh);
    } else if (!songs.value.length) {
      loadError.value = true;
    }
  } catch {
    if (!songs.value.length) loadError.value = true;
  } finally {
    loading.value = false;
    refreshingBatch.value = false;
  }
}

async function onDislikeSong(song: Song) {
  const removedIdx = songs.value.findIndex((s) => s.id === song.id && s.hash === song.hash);
  if (removedIdx < 0) return;
  songs.value = songs.value.filter((_, i) => i !== removedIdx);
  await dailyDislike.markNotInterested(song, {
    onRestore: (restored) => {
      if (songs.value.some((s) => s.id === restored.id && s.hash === restored.hash)) return;
      const copy = [...songs.value];
      copy.splice(Math.min(removedIdx, copy.length), 0, restored);
      songs.value = copy;
    },
  });
}

const dailyPlaylistContext = computed<PlaylistActionContext>(() => ({
  listId: '',
  globalCollectionId: 'daily-recommend',
  name: t('daily.title'),
  isOwner: false,
  isFavorite: false,
  isDailyRecommend: true,
  onDislike: (song) => void onDislikeSong(song),
}));

function shufflePlay() {
  if (!songs.value.length) return;
  const idx = Math.floor(Math.random() * songs.value.length);
  void player.playQueue(songs.value, idx, 'shuffle');
}

onMounted(() => void loadDaily(false));
watch(
  () => network.lastRecoveredAt,
  (ts) => {
    if (ts && (loadError.value || !songs.value.length)) {
      void loadDaily(true);
    }
  },
);
</script>

<template>
  <div ref="scrollRef" class="h-full overflow-y-auto dt-scroll pb-28 select-none" data-desktop-daily-view>
    <div class="dt-stage-container">
      <DesktopPlaylistHero
      playlist-key="desktop-daily-recommend"
      :title="t('daily.title')"
      :subtitle="t('daily.subtitle')"
      :description="t('desktop.home.dailyFallback')"
      :cover-url="heroCovers[0] || ''"
      :fallback-covers="heroCovers"
      :badge-text="dateBadge"
      :track-count="songs.length"
      :syncing="loading || refreshingBatch"
      :show-sync="true"
      @play-all="songs.length && player.playQueue(songs, 0)"
      @shuffle-all="shufflePlay"
      @manual-sync="loadDaily(true)"
    />

    <div v-if="loading && !songs.length" class="px-8 space-y-2 dt-stage-pad">
      <div v-for="i in 8" :key="i" class="h-12 rounded-[12px] dt-skeleton-shimmer" />
    </div>

    <div v-else-if="loadError && !songs.length" class="py-16 text-center space-y-3">
      <p class="text-[13.5px] text-[var(--text-secondary)] m-0">{{ t('desktop.home.discoveryRetry') }}</p>
      <button
        type="button"
        class="h-8.5 px-4 rounded-full bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold border-0 inline-flex items-center gap-1.5 cursor-pointer"
        @click="loadDaily(true)"
      >
        <Icon :icon="iconRefresh" class="w-4 h-4" />
        <span>{{ t('common.retry') }}</span>
      </button>
    </div>

      <DesktopSongTable
        v-else
        :songs="songs"
        :scroll-container="scrollRef"
        :playlist-context="dailyPlaylistContext"
        :empty-text="t('desktop.table.empty')"
        @play="(_, idx) => player.playQueue(songs, idx)"
      />
    </div>
  </div>
</template>
