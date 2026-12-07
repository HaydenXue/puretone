<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconHistory from '@iconify/icons-tabler/history';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconRadio from '@iconify/icons-tabler/radio';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconTrophy from '@iconify/icons-tabler/trophy';
import iconUser from '@iconify/icons-tabler/user';
import type { PlaylistSummary, Song } from '@/types/music';
import { kugouApi, type RankChartSummary } from '@/services/kugou/kugouEngine';
import {
  backfillMissingPlaylistCovers,
  getPlaylistCacheKey,
} from '@/services/playback/playlistCoverResolver';
import {
  readDailyRecommendSnapshot,
  readPlaylistSnapshot,
  readPlaylistSortPref,
  resolveFavoriteQuickPlaySongs,
  sortPlaylistSongs,
  writeDailyRecommendSnapshot,
} from '@/services/playback/playlistSnapshotCache';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useUiStore } from '@/stores/ui';
import { useNetworkStore } from '@/stores/network';
import { useI18n } from '@/i18n';
import { useDesktopStore } from '../desktopState';
import DesktopCoverCard from '../components/DesktopCoverCard.vue';
import DesktopHorizontalShelf from '../components/DesktopHorizontalShelf.vue';

defineOptions({ name: 'DesktopHomeView' });

const router = useRouter();
const accounts = useAccountsStore();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const ui = useUiStore();
const network = useNetworkStore();
const desktop = useDesktopStore();
const { t, effectiveLocale } = useI18n();

const dailySongs = ref<Song[]>([]);
const rankCharts = ref<RankChartSummary[]>([]);
const newSongs = ref<Song[]>([]);
const topPlaylists = ref<PlaylistSummary[]>([]);
const followNewSongs = ref<Song[]>([]);
const playlists = computed(() => playlistsStore.playlists);
const favoritePlaylist = computed(() => playlists.value.find((p) => p.isFavorite) || null);
const loadingDiscovery = ref(false);
const discoveryFailed = ref(false);
const refreshing = ref(false);

const EN_MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
const todayLabel = computed(() => {
  const now = new Date();
  if (effectiveLocale.value === 'en') {
    return `${EN_MONTHS[now.getMonth()]} ${now.getDate()}`;
  }
  return `${now.getMonth() + 1}月${now.getDate()}日`;
});

const greetingText = computed(() => {
  const h = new Date().getHours();
  const base =
    h >= 5 && h < 12
      ? t('home.greetingMorning')
      : h >= 12 && h < 18
        ? t('home.greetingAfternoon')
        : t('home.greetingEvening');
  const nick = accounts.activeAccount?.nickname?.trim();
  return nick ? `${base}，${nick}` : base;
});

const dailyHeroCover = computed(() => dailySongs.value[0]?.coverUrl || newSongs.value[0]?.coverUrl || '');
const fmHeroCover = computed(
  () => dailySongs.value[1]?.coverUrl || player.recentPlays[0]?.coverUrl || newSongs.value[1]?.coverUrl || '',
);
const recentHeroCover = computed(() => player.recentPlays[0]?.coverUrl || newSongs.value[2]?.coverUrl || '');

function qualityTag(song: Song): string {
  if (song.hashHigh) return 'Hi-Res';
  if (song.hashFlac) return 'FLAC';
  if (song.hash320) return 'HQ';
  return '';
}

function formatDuration(sec?: number): string {
  const s = Math.max(0, Math.floor(Number(sec || 0)));
  if (s <= 0) return '--:--';
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

function openPlaylist(pl: PlaylistSummary) {
  void router.push({
    path: `/playlist/${encodeURIComponent(pl.globalCollectionId || pl.id)}`,
    query: {
      name: pl.name,
      cover: pl.coverUrl,
      count: String(pl.trackCount),
      listId: pl.listId || '',
      favorite: pl.isFavorite ? '1' : '0',
      owner: pl.isOwner === false ? '0' : '1',
      intro: pl.description || '',
      createUserId: pl.createUserId || '',
      createListId: pl.createListId || '',
    },
  });
}

async function quickPlayPlaylist(pl: PlaylistSummary) {
  const key = getPlaylistCacheKey(pl);
  const snap = await readPlaylistSnapshot(key).catch(() => null);
  const orderSongs = async (raw: Song[]): Promise<Song[]> => {
    if (pl.isFavorite) return resolveFavoriteQuickPlaySongs(raw);
    const mode = await readPlaylistSortPref(key, false);
    return sortPlaylistSongs(raw, mode);
  };
  if (snap?.songs.length) {
    const ordered = await orderSongs(snap.songs);
    void player.playQueue(ordered, 0);
    return;
  }
  try {
    const res = await kugouApi.getPlaylistTracksPaged({
      globalCollectionId: pl.globalCollectionId || pl.id,
      listId: pl.listId,
      page: 1,
      pagesize: 100,
    });
    if (res.songs.length) {
      const ordered = await orderSongs(res.songs);
      void player.playQueue(ordered, 0);
    } else {
      openPlaylist(pl);
    }
  } catch {
    openPlaylist(pl);
  }
}

function openRank(chart: RankChartSummary) {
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

async function quickPlayRank(chart: RankChartSummary) {
  try {
    const res = await kugouApi.getRankSongs(chart.rankId, 1, 50);
    if (res.songs.length) {
      void player.playQueue(res.songs, 0);
      return;
    }
  } catch {
    // fallback to detail route
  }
  openRank(chart);
}

function onNewSongContextMenu(song: Song, e: MouseEvent) {
  desktop.openContextMenu({
    x: e.clientX,
    y: e.clientY,
    song,
    songs: [song],
    playlistContext: null,
  });
}

async function loadPublicDiscovery(force = false) {
  if (!force && rankCharts.value.length > 0 && newSongs.value.length > 0) return;
  loadingDiscovery.value = true;
  discoveryFailed.value = false;
  try {
    const [ranks, fresh, plaza] = await Promise.all([
      kugouApi.getRankList().catch(() => []),
      kugouApi.getNewSongs(1, 24).catch(() => []),
      kugouApi.getTopPlaylists(1, 12, 0).catch(() => []),
    ]);
    if (ranks.length > 0) rankCharts.value = ranks;
    if (fresh.length > 0) newSongs.value = fresh;
    if (plaza.length > 0) topPlaylists.value = plaza;
    if (!rankCharts.value.length && !newSongs.value.length) {
      discoveryFailed.value = true;
    }
  } finally {
    loadingDiscovery.value = false;
  }
}

async function loadHomeData(force = false) {
  if (force) refreshing.value = true;
  try {
    void loadPublicDiscovery(force);

    if (!accounts.isLoggedIn) {
      dailySongs.value = [];
      playlistsStore.reset();
      return;
    }
    const uid = accounts.activeAccount?.userid || '';

    if (uid && !force) {
      const cachedDaily = await readDailyRecommendSnapshot(uid);
      if (cachedDaily?.length) {
        dailySongs.value = cachedDaily;
      }
    }

    const [daily, pls, followFresh] = await Promise.all([
      kugouApi.getEverydayRecommend().catch(() => []),
      playlistsStore.fetchPlaylists(true).catch(() => playlistsStore.playlists),
      kugouApi.getFollowArtistsNewSongs(16).catch(() => []),
    ]);
    if (daily.length > 0) {
      dailySongs.value = daily;
      if (uid) void writeDailyRecommendSnapshot(uid, daily);
    }
    if (followFresh.length > 0) {
      followNewSongs.value = followFresh;
    }

    void backfillMissingPlaylistCovers(pls);

    const fav = pls.find((p) => p.isFavorite);
    if (fav && fav.listId) {
      const favKey = getPlaylistCacheKey(fav);
      const snap = await readPlaylistSnapshot(favKey);
      if (snap?.songs.length) {
        void player.syncFavoritesFromPlaylist(fav.listId, snap.songs, fav.globalCollectionId);
      } else {
        kugouApi
          .getPlaylistTracksPaged({
            globalCollectionId: fav.globalCollectionId,
            listId: fav.listId,
            page: 1,
            pagesize: 300,
          })
          .then((res) => player.syncFavoritesFromPlaylist(fav.listId!, res.songs, fav.globalCollectionId))
          .catch(() => {});
      }
    }
  } finally {
    refreshing.value = false;
  }
}

onMounted(() => void loadHomeData());
watch(() => accounts.activeAccount?.userid, () => void loadHomeData());
watch(
  () => network.lastRecoveredAt,
  (ts) => {
    if (!ts) return;
    if (!rankCharts.value.length || !newSongs.value.length || (accounts.isLoggedIn && !dailySongs.value.length)) {
      void loadHomeData();
    }
  },
);
</script>

<template>
  <div class="h-full overflow-y-auto dt-scroll px-7 pt-5 pb-28 select-none dt-stage-pad relative" data-desktop-home-view>
    <div class="dt-ambient-top-glow" aria-hidden="true" />
    <div class="dt-stage-container relative z-10">
      <!-- macOS Apple Music Editorial Greeting Header -->
    <header class="flex items-end justify-between gap-4 pb-4 border-b border-[var(--hairline)]">
      <div class="min-w-0">
        <div class="text-[11px] font-bold uppercase tracking-[0.12em] text-[var(--text-tertiary)] mb-1">
          {{ todayLabel }}
        </div>
        <h1 class="dt-apple-title truncate">
          {{ greetingText }}
        </h1>
      </div>

      <div class="flex items-center gap-2 shrink-0 pb-0.5">
        <button
          v-if="!accounts.isLoggedIn"
          type="button"
          class="dt-spring-press h-8.5 px-4 rounded-[10px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] hover:opacity-92 text-[12.5px] font-semibold flex items-center gap-1.5 cursor-pointer shadow-xs"
          @click="ui.loginModalOpen = true"
        >
          <Icon :icon="iconUser" class="w-3.5 h-3.5" />
          <span>{{ t('desktop.home.loginSyncBtn') }}</span>
        </button>

        <button
          type="button"
          class="w-8.5 h-8.5 rounded-full border-0 bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer transition-colors"
          :title="t('desktop.home.refresh')"
          :disabled="refreshing"
          @click="loadHomeData(true)"
        >
          <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': refreshing }" />
        </button>
      </div>
    </header>

    <!-- 1. Apple Music Top Picks Poster Strip (Symmetric 2x2 or 4x1 — Never 3+1 Orphan!) -->
    <section class="dt-home-picks-grid mt-6 grid gap-4" data-desktop-home-quick-picks>
      <!-- Pick 1: Daily Mix -->
      <div
        class="dt-spring-press group relative h-[216px] rounded-[16px] overflow-hidden cursor-pointer shadow-[0_12px_32px_rgba(15,23,42,0.14)] ring-1 ring-inset ring-black/[0.08] dark:ring-white/[0.12] bg-gradient-to-br from-[#e83d5f] via-[#a61c46] to-[#3c0f24]"
        @click="router.push('/daily')"
      >
        <img
          v-if="dailyHeroCover"
          :src="dailyHeroCover"
          alt=""
          class="absolute inset-0 w-full h-full object-cover transition-transform duration-500 ease-out group-hover:scale-[1.045]"
        />
        <div class="absolute inset-0 bg-gradient-to-t from-black/78 via-black/18 to-black/10" />
        <div class="absolute top-3.5 left-3.5 inline-flex items-center gap-1.5 text-[10.5px] font-bold uppercase tracking-[0.12em] text-white/88 drop-shadow">
          <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
          <span>{{ todayLabel }}</span>
        </div>
        <div class="absolute inset-x-0 bottom-0 p-4 flex items-end justify-between gap-2">
          <div class="min-w-0">
            <div class="text-[17px] font-extrabold tracking-tight text-white truncate drop-shadow-sm">
              {{ t('home.dailyCurated') }}
            </div>
            <div class="text-[12px] text-white/78 truncate mt-0.5">
              {{ dailySongs.length ? t('desktop.home.dailyReady', { count: dailySongs.length }) : t('desktop.home.dailyFallback') }}
            </div>
          </div>
          <button
            type="button"
            class="dt-spring-press w-9 h-9 rounded-full border border-white/30 bg-white/20 text-white hover:bg-[var(--accent)] hover:text-[var(--accent-fg)] backdrop-blur-xl flex items-center justify-center opacity-0 translate-y-1 group-hover:opacity-100 group-hover:translate-y-0 transition-all cursor-pointer shrink-0 shadow"
            :title="t('desktop.hero.playAll')"
            @click.stop="dailySongs.length ? player.playQueue(dailySongs, 0) : router.push('/daily')"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[0.5px]" />
          </button>
        </div>
      </div>

      <!-- Pick 2: Personal FM -->
      <div
        class="dt-spring-press group relative h-[216px] rounded-[16px] overflow-hidden cursor-pointer shadow-[0_12px_32px_rgba(15,23,42,0.14)] ring-1 ring-inset ring-black/[0.08] dark:ring-white/[0.12] bg-gradient-to-br from-[#167360] via-[#124559] to-[#0b1f33]"
        @click="router.push('/fm')"
      >
        <img
          v-if="fmHeroCover"
          :src="fmHeroCover"
          alt=""
          class="absolute inset-0 w-full h-full object-cover transition-transform duration-500 ease-out group-hover:scale-[1.045]"
        />
        <div class="absolute inset-0 bg-gradient-to-t from-black/78 via-black/18 to-black/10" />
        <div class="absolute top-3.5 left-3.5 inline-flex items-center gap-1.5 text-[10.5px] font-bold uppercase tracking-[0.12em] text-white/88 drop-shadow">
          <Icon :icon="iconRadio" class="w-3.5 h-3.5" />
          <span>STATION</span>
        </div>
        <div class="absolute inset-x-0 bottom-0 p-4 flex items-end justify-between gap-2">
          <div class="min-w-0">
            <div class="text-[17px] font-extrabold tracking-tight text-white truncate drop-shadow-sm">
              {{ t('home.fmTitle') }}
            </div>
            <div class="text-[12px] text-white/78 truncate mt-0.5">{{ player.fmSummaryLabel }}</div>
          </div>
          <button
            type="button"
            class="dt-spring-press w-9 h-9 rounded-full border border-white/30 bg-white/20 text-white hover:bg-[var(--accent)] hover:text-[var(--accent-fg)] backdrop-blur-xl flex items-center justify-center opacity-0 translate-y-1 group-hover:opacity-100 group-hover:translate-y-0 transition-all cursor-pointer shrink-0 shadow"
            title="开始漫游电台"
            @click.stop="player.playPersonalFm()"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[0.5px]" />
          </button>
        </div>
      </div>

      <!-- Pick 3: Favorite Music (or Official Rankings if guest) -->
      <div
        v-if="favoritePlaylist"
        class="dt-spring-press group relative h-[216px] rounded-[16px] overflow-hidden cursor-pointer shadow-[0_12px_32px_rgba(15,23,42,0.14)] ring-1 ring-inset ring-black/[0.08] dark:ring-white/[0.12] bg-gradient-to-br from-[#ff2d55] via-[#be123c] to-[#4c0519]"
        @click="openPlaylist(favoritePlaylist)"
      >
        <img
          v-if="favoritePlaylist.coverUrl"
          :src="favoritePlaylist.coverUrl"
          alt=""
          class="absolute inset-0 w-full h-full object-cover transition-transform duration-500 ease-out group-hover:scale-[1.045]"
        />
        <div class="absolute inset-0 bg-gradient-to-t from-black/78 via-black/18 to-black/10" />
        <div class="absolute top-3.5 left-3.5 inline-flex items-center gap-1.5 text-[10.5px] font-bold uppercase tracking-[0.12em] text-white/88 drop-shadow">
          <Icon :icon="iconHeartFilled" class="w-3.5 h-3.5 text-[#ff5c7c]" />
          <span>FAVORITES</span>
        </div>
        <div class="absolute inset-x-0 bottom-0 p-4 flex items-end justify-between gap-2">
          <div class="min-w-0">
            <div class="text-[17px] font-extrabold tracking-tight text-white truncate drop-shadow-sm">
              {{ favoritePlaylist.name }}
            </div>
            <div class="text-[12px] text-white/78 truncate mt-0.5">
              {{ t('desktop.home.favCount', { count: favoritePlaylist.trackCount }) }}
            </div>
          </div>
          <button
            type="button"
            class="dt-spring-press w-9 h-9 rounded-full border border-white/30 bg-white/20 text-white hover:bg-[var(--accent)] hover:text-[var(--accent-fg)] backdrop-blur-xl flex items-center justify-center opacity-0 translate-y-1 group-hover:opacity-100 group-hover:translate-y-0 transition-all cursor-pointer shrink-0 shadow"
            :title="t('desktop.hero.playAll')"
            @click.stop="quickPlayPlaylist(favoritePlaylist)"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[0.5px]" />
          </button>
        </div>
      </div>
      <div
        v-else
        class="dt-spring-press group relative h-[216px] rounded-[16px] overflow-hidden cursor-pointer shadow-[0_12px_32px_rgba(15,23,42,0.14)] ring-1 ring-inset ring-black/[0.08] dark:ring-white/[0.12] bg-gradient-to-br from-[#2563eb] via-[#1d4ed8] to-[#172554]"
        @click="router.push('/rankings')"
      >
        <img
          v-if="rankCharts[0]?.coverUrl"
          :src="rankCharts[0].coverUrl"
          alt=""
          class="absolute inset-0 w-full h-full object-cover transition-transform duration-500 ease-out group-hover:scale-[1.045]"
        />
        <div class="absolute inset-0 bg-gradient-to-t from-black/78 via-black/18 to-black/10" />
        <div class="absolute top-3.5 left-3.5 inline-flex items-center gap-1.5 text-[10.5px] font-bold uppercase tracking-[0.12em] text-white/88 drop-shadow">
          <Icon :icon="iconTrophy" class="w-3.5 h-3.5" />
          <span>CHARTS</span>
        </div>
        <div class="absolute inset-x-0 bottom-0 p-4 flex items-end justify-between gap-2">
          <div class="min-w-0">
            <div class="text-[17px] font-extrabold tracking-tight text-white truncate drop-shadow-sm">
              {{ t('desktop.home.chartsTitle') }}
            </div>
            <div class="text-[12px] text-white/78 truncate mt-0.5">
              {{ t('desktop.home.chartsCount', { count: rankCharts.length || 55 }) }}
            </div>
          </div>
          <button
            type="button"
            class="dt-spring-press w-9 h-9 rounded-full border border-white/30 bg-white/20 text-white hover:bg-[var(--accent)] hover:text-[var(--accent-fg)] backdrop-blur-xl flex items-center justify-center opacity-0 translate-y-1 group-hover:opacity-100 group-hover:translate-y-0 transition-all cursor-pointer shrink-0 shadow"
            :title="t('desktop.hero.playAll')"
            @click.stop="rankCharts[0] ? quickPlayRank(rankCharts[0]) : router.push('/rankings')"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[0.5px]" />
          </button>
        </div>
      </div>

      <!-- Pick 4: Recently Played -->
      <div
        class="dt-spring-press group relative h-[216px] rounded-[16px] overflow-hidden cursor-pointer shadow-[0_12px_32px_rgba(15,23,42,0.14)] ring-1 ring-inset ring-black/[0.08] dark:ring-white/[0.12] bg-gradient-to-br from-[#4f46e5] via-[#3730a3] to-[#1e1b4b]"
        @click="router.push('/recent')"
      >
        <img
          v-if="recentHeroCover"
          :src="recentHeroCover"
          alt=""
          class="absolute inset-0 w-full h-full object-cover transition-transform duration-500 ease-out group-hover:scale-[1.045]"
        />
        <div class="absolute inset-0 bg-gradient-to-t from-black/78 via-black/18 to-black/10" />
        <div class="absolute top-3.5 left-3.5 inline-flex items-center gap-1.5 text-[10.5px] font-bold uppercase tracking-[0.12em] text-white/88 drop-shadow">
          <Icon :icon="iconHistory" class="w-3.5 h-3.5" />
          <span>RECENT</span>
        </div>
        <div class="absolute inset-x-0 bottom-0 p-4 flex items-end justify-between gap-2">
          <div class="min-w-0">
            <div class="text-[17px] font-extrabold tracking-tight text-white truncate drop-shadow-sm">
              {{ t('home.recentPlays') }}
            </div>
            <div class="text-[12px] text-white/78 truncate mt-0.5">
              {{ player.recentPlays.length ? t('desktop.home.recentCount', { count: player.recentPlays.length }) : t('desktop.home.recentFallback') }}
            </div>
          </div>
          <button
            type="button"
            class="dt-spring-press w-9 h-9 rounded-full border border-white/30 bg-white/20 text-white hover:bg-[var(--accent)] hover:text-[var(--accent-fg)] backdrop-blur-xl flex items-center justify-center opacity-0 translate-y-1 group-hover:opacity-100 group-hover:translate-y-0 transition-all cursor-pointer shrink-0 shadow"
            :title="t('desktop.hero.playAll')"
            @click.stop="player.recentPlays.length ? player.playQueue(player.recentPlays, 0) : router.push('/recent')"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[0.5px]" />
          </button>
        </div>
      </div>
    </section>

    <!-- Weak Network Retry Banner -->
    <section
      v-if="discoveryFailed && !loadingDiscovery && !rankCharts.length && !newSongs.length"
      class="mt-5 rounded-[14px] bg-[var(--bg-card)] border border-[var(--hairline)] px-4 py-3 flex items-center justify-between gap-3"
    >
      <span class="text-[13px] text-[var(--text-secondary)]">{{ t('desktop.home.discoveryRetry') }}</span>
      <button
        type="button"
        class="h-7.5 px-3.5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12px] font-semibold cursor-pointer"
        @click="loadPublicDiscovery(true)"
      >
        {{ t('common.retry') }}
      </button>
    </section>

    <!-- 2. Your Playlists Gallery (Apple Music Horizontal Shelf) -->
    <div v-if="playlists.length" class="mt-9" data-desktop-home-playlists>
      <DesktopHorizontalShelf
        :title="t('home.yourPlaylists')"
        :action-label="`${t('desktop.home.viewAll')} (${playlists.length})`"
        :clickable-title="true"
        @title-click="router.push('/library')"
        @action-click="router.push('/library')"
      >
        <div v-for="pl in playlists.slice(0, 14)" :key="pl.id" class="w-[178px] shrink-0">
          <DesktopCoverCard
            :title="pl.name"
            :subtitle="t('common.totalSongs', { count: pl.trackCount })"
            :playlist-key="getPlaylistCacheKey(pl)"
            :cover-url="pl.coverUrl"
            @open="openPlaylist(pl)"
            @play="quickPlayPlaylist(pl)"
          />
        </div>
      </DesktopHorizontalShelf>
    </div>

    <!-- 3. Official Rankings Gallery (Apple Music Horizontal Shelf) -->
    <div v-if="rankCharts.length || loadingDiscovery" class="mt-9" data-desktop-home-rankings>
      <DesktopHorizontalShelf
        :title="t('desktop.home.officialCharts')"
        :action-label="t('desktop.home.allCharts', { count: rankCharts.length || 55 })"
        :clickable-title="true"
        @title-click="router.push('/rankings')"
        @action-click="router.push('/rankings')"
      >
        <template v-if="loadingDiscovery && !rankCharts.length">
          <div v-for="i in 6" :key="i" class="w-[178px] shrink-0 space-y-2">
            <div class="aspect-square rounded-[11px] dt-skeleton-shimmer" />
            <div class="h-3.5 w-3/4 rounded dt-skeleton-shimmer" />
          </div>
        </template>
        <template v-else>
          <div v-for="chart in rankCharts.slice(0, 14)" :key="chart.rankId" class="w-[178px] shrink-0">
            <DesktopCoverCard
              :title="chart.name"
              :subtitle="chart.previewSongs[0] ? `1. ${chart.previewSongs[0].title}` : chart.updateFrequency || '官方实时榜'"
              :cover-url="chart.coverUrl"
              :badge="chart.updateFrequency"
              fallback-icon="trophy"
              @open="openRank(chart)"
              @play="quickPlayRank(chart)"
            />
          </div>
        </template>
      </DesktopHorizontalShelf>
    </div>

    <!-- 4. New Song Express — Compact 2-Column PC Track Grid -->
    <section v-if="newSongs.length || loadingDiscovery" class="mt-8" data-desktop-home-new-songs>
      <div class="flex items-center justify-between mb-3.5">
        <button
          type="button"
          class="flex items-center gap-1 bg-transparent border-0 p-0 text-[17px] font-bold tracking-tight text-[var(--text-primary)] hover:am-accent-text cursor-pointer transition-colors"
          @click="router.push('/new-songs')"
        >
          <span>{{ t('desktop.home.newSongs') }}</span>
          <Icon :icon="iconChevronRight" class="w-4.5 h-4.5 text-[var(--text-tertiary)]" />
        </button>
        <div class="flex items-center gap-3">
          <button
            v-if="newSongs.length"
            type="button"
            class="h-7 px-3 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] hover:bg-[var(--dt-hover-row)] text-[12px] font-semibold text-[var(--text-primary)] inline-flex items-center gap-1 cursor-pointer transition-colors"
            @click="player.playQueue(newSongs, 0)"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-3 h-3 am-accent-text" />
            <span>{{ t('desktop.hero.playAll') }}</span>
          </button>
          <button
            type="button"
            class="text-[12.5px] font-semibold am-accent-text hover:underline bg-transparent border-0 p-0 cursor-pointer"
            @click="router.push('/new-songs')"
          >
            {{ t('desktop.home.moreNewSongs') }}
          </button>
        </div>
      </div>

      <div v-if="loadingDiscovery && !newSongs.length" class="grid grid-cols-1 lg:grid-cols-2 gap-2">
        <div v-for="i in 6" :key="i" class="h-[56px] rounded-[12px] dt-skeleton-shimmer" />
      </div>

      <div v-else class="grid grid-cols-1 lg:grid-cols-2 gap-x-4 gap-y-1">
        <div
          v-for="(song, idx) in newSongs.slice(0, 10)"
          :key="song.hash || `${song.id}-${idx}`"
          class="group h-[58px] px-2.5 rounded-[12px] hover:bg-[var(--dt-hover-row)] flex items-center gap-3 cursor-pointer transition-colors"
          @click="player.playQueue(newSongs, idx)"
          @contextmenu.prevent="onNewSongContextMenu(song, $event)"
        >
          <div class="relative w-11 h-11 rounded-[9px] overflow-hidden bg-[var(--bg-subtle)] border border-[var(--hairline)] shrink-0">
            <img v-if="song.coverUrl" :src="song.coverUrl" :alt="song.title" loading="lazy" class="w-full h-full object-cover" />
            <div v-else class="w-full h-full flex items-center justify-center text-[var(--text-tertiary)]">
              <Icon :icon="iconMusic" class="w-4.5 h-4.5" />
            </div>
            <div class="absolute inset-0 bg-black/38 opacity-0 group-hover:opacity-100 flex items-center justify-center transition-opacity">
              <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 text-white" />
            </div>
          </div>

          <div class="min-w-0 flex-1">
            <div class="flex items-center gap-1.5 min-w-0">
              <span class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">
                {{ song.title }}
              </span>
              <span
                v-if="qualityTag(song)"
                class="px-1.5 py-0.5 rounded text-[9px] font-bold leading-none bg-[var(--bg-subtle)] text-[var(--text-secondary)] shrink-0"
              >
                {{ qualityTag(song) }}
              </span>
            </div>
            <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
              {{ song.artist }}<template v-if="song.album"> · {{ song.album }}</template>
            </div>
          </div>

          <span class="text-[11.5px] tabular-nums text-[var(--text-tertiary)] shrink-0 pr-1">
            {{ formatDuration(song.duration) }}
          </span>
        </div>
      </div>
    </section>

    <!-- 5. Recently Played Gallery (Apple Music Horizontal Shelf) -->
    <div v-if="player.recentPlays.length" class="mt-9" data-desktop-home-recent>
      <DesktopHorizontalShelf
        :title="t('home.recentPlays')"
        :action-label="t('desktop.home.viewAll')"
        :clickable-title="true"
        @title-click="router.push('/recent')"
        @action-click="router.push('/recent')"
      >
        <div v-for="(song, idx) in player.recentPlays.slice(0, 12)" :key="`${song.id}-${idx}`" class="w-[178px] shrink-0">
          <DesktopCoverCard
            :title="song.title"
            :subtitle="song.artist"
            :cover-url="song.coverUrl"
            @open="player.playSong(song)"
            @play="player.playSong(song)"
          />
        </div>
      </DesktopHorizontalShelf>
    </div>

    <!-- 6. EchoMusic Curated Top Playlist Plaza (Apple Music Horizontal Shelf) -->
    <div v-if="topPlaylists.length" class="mt-9" data-desktop-home-top-playlists>
      <DesktopHorizontalShelf :title="t('desktop.home.topPlaylistsTitle')">
        <div v-for="pl in topPlaylists.slice(0, 14)" :key="`plaza-${pl.id}`" class="w-[178px] shrink-0">
          <DesktopCoverCard
            :title="pl.name"
            :subtitle="pl.creator || t('common.totalSongs', { count: pl.trackCount })"
            :playlist-key="getPlaylistCacheKey(pl)"
            :cover-url="pl.coverUrl"
            @open="openPlaylist(pl)"
            @play="quickPlayPlaylist(pl)"
          />
        </div>
      </DesktopHorizontalShelf>
    </div>

    <!-- 7. Followed Artists New Releases -->
    <section v-if="accounts.isLoggedIn && followNewSongs.length" class="mt-8" data-desktop-home-follow-new>
      <div class="flex items-center justify-between mb-3.5">
        <h2 class="text-[17px] font-bold tracking-tight text-[var(--text-primary)] m-0">
          {{ t('desktop.home.followNewTitle') }}
        </h2>
        <button
          type="button"
          class="h-7 px-3 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] hover:bg-[var(--dt-hover-row)] text-[12px] font-semibold text-[var(--text-primary)] inline-flex items-center gap-1 cursor-pointer dt-spring-press"
          @click="player.playQueue(followNewSongs, 0)"
        >
          <Icon :icon="iconPlayerPlayFilled" class="w-3 h-3 am-accent-text" />
          <span>{{ t('desktop.hero.playAll') }}</span>
        </button>
      </div>
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-x-4 gap-y-1">
        <div
          v-for="(song, idx) in followNewSongs.slice(0, 8)"
          :key="`fnew-${song.hash || song.id}-${idx}`"
          class="group h-[58px] px-2.5 rounded-[12px] hover:bg-[var(--dt-hover-row)] flex items-center gap-3 cursor-pointer transition-colors"
          @click="player.playQueue(followNewSongs, idx)"
          @contextmenu.prevent="onNewSongContextMenu(song, $event)"
        >
          <div class="relative w-11 h-11 rounded-[9px] overflow-hidden bg-[var(--bg-subtle)] border border-[var(--hairline)] shrink-0">
            <img v-if="song.coverUrl" :src="song.coverUrl" :alt="song.title" loading="lazy" class="w-full h-full object-cover" />
            <div v-else class="w-full h-full flex items-center justify-center text-[var(--text-tertiary)]">
              <Icon :icon="iconMusic" class="w-4.5 h-4.5" />
            </div>
          </div>
          <div class="min-w-0 flex-1">
            <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">{{ song.title }}</div>
            <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">{{ song.artist }}</div>
          </div>
          <span class="text-[11.5px] tabular-nums text-[var(--text-tertiary)] shrink-0 pr-1">
            {{ formatDuration(song.duration) }}
          </span>
        </div>
      </div>
    </section>
    </div>
  </div>
</template>

<style scoped>
.dt-home-picks-grid {
  grid-template-columns: repeat(2, minmax(0, 1fr));
}

@container dtstage (min-width: 860px) {
  .dt-home-picks-grid {
    grid-template-columns: repeat(4, minmax(0, 1fr));
  }
}
</style>
