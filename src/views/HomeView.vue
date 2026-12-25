<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconArrowsSort from '@iconify/icons-tabler/arrows-sort';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlus from '@iconify/icons-tabler/plus';
import iconRadio from '@iconify/icons-tabler/radio';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconTrophy from '@iconify/icons-tabler/trophy';
import type { PlaylistSummary, Song } from '@/types/music';
import { kugouApi, type RankChartSummary } from '@/services/kugou/kugouEngine';
import {
  backfillMissingPlaylistCovers,
  getPlaylistCacheKey,
} from '@/services/playback/playlistCoverResolver';
import {
  readDailyRecommendSnapshot,
  readPlaylistSnapshot,
  writeDailyRecommendSnapshot,
} from '@/services/playback/playlistSnapshotCache';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { usePluginsStore } from '@/stores/plugins';
import { useUiStore } from '@/stores/ui';
import { useNetworkStore } from '@/stores/network';
import { useI18n } from '@/i18n';
import { resolveSeasonalMoment } from '@/utils/seasonalMoments';
import { useCollapsingTitle } from '@/composables/useCollapsingTitle';
import { echoSystem } from '@/native/echoSystem';
import { pluginVisualSurfaceStyle, resolvePluginVisual } from '@/services/plugins/pluginUiMeta';
import type { MelunePanelBadge } from '@/services/plugins/types';
import AvatarButton from '@/components/AvatarButton.vue';
import PlaylistCover from '@/components/PlaylistCover.vue';
import PureToneMark from '@/components/PureToneMark.vue';
import AmbientHorizonGlow from '@/components/AmbientHorizonGlow.vue';
import SourceWorkspacePill from '@/components/SourceWorkspacePill.vue';

const router = useRouter();
const accounts = useAccountsStore();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const plugins = usePluginsStore();
const ui = useUiStore();
const network = useNetworkStore();
const { t, effectiveLocale } = useI18n();
const { scrollContainerRef, largeTitleOpacity, compactTitleOpacity, headerGlassActive, onScroll } = useCollapsingTitle();

const dailySongs = ref<Song[]>([]);
const rankCharts = ref<RankChartSummary[]>([]);
const newSongs = ref<Song[]>([]);
const playlists = computed(() => playlistsStore.playlists);
const localPlaylists = computed(() => playlistsStore.localCustomSummaries);
const loadingDiscovery = ref(false);
const discoveryFailed = ref(false);
const creatingLocalOpen = ref(false);
const newLocalName = ref('');

const LOCAL_SORT_LABELS: Record<'updated' | 'created' | 'name' | 'tracks', string> = {
  updated: '最近更新',
  created: '创建时间',
  name: '歌单名',
  tracks: '曲目数',
};

function cycleLocalPlaylistSort() {
  echoSystem.haptic('selection');
  const order: Array<'updated' | 'created' | 'name' | 'tracks'> = ['updated', 'created', 'name', 'tracks'];
  const idx = order.indexOf(playlistsStore.localPlaylistSortMode);
  playlistsStore.localPlaylistSortMode = order[(idx + 1) % order.length];
  ui.showToast(`本地歌单排序：${LOCAL_SORT_LABELS[playlistsStore.localPlaylistSortMode]}`);
}

async function submitQuickLocalPlaylist() {
  const clean = newLocalName.value.trim();
  if (!clean) return;
  echoSystem.haptic('medium');
  await playlistsStore.createPlaylist({ name: clean, localOnly: true });
  newLocalName.value = '';
  creatingLocalOpen.value = false;
  ui.showToast(`已创建本地全源歌单「${clean}」`);
}

const EN_MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
const seasonalMoment = computed(() => resolveSeasonalMoment(new Date(), effectiveLocale.value));

const todayLabel = computed(() => {
  const now = new Date();
  const base =
    effectiveLocale.value === 'en'
      ? `${EN_MONTHS[now.getMonth()]} ${now.getDate()}`
      : `${now.getMonth() + 1}月${now.getDate()}日`;
  return seasonalMoment.value ? `${base} · ${seasonalMoment.value.badge}` : base;
});

const greetingText = computed(() => {
  const h = new Date().getHours();
  const base =
    seasonalMoment.value?.greeting ||
    (h >= 5 && h < 12
      ? t('home.greetingMorning')
      : h >= 12 && h < 18
        ? t('home.greetingAfternoon')
        : t('home.greetingEvening'));
  const nick = accounts.activeAccount?.nickname?.trim();
  return nick ? `${base} · ${nick}` : base;
});

function pluginBadgeClass(tone?: MelunePanelBadge['tone']): string {
  if (tone === 'success') return 'pt-tone-success';
  if (tone === 'warning') return 'pt-tone-warning';
  if (tone === 'accent') return 'bg-[var(--bg-subtle)] am-accent-text';
  return 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]';
}

const dailyHeroCover = computed(() => dailySongs.value[0]?.coverUrl || newSongs.value[0]?.coverUrl || '');
const fmHeroCover = computed(() => {
  if (player.playMode === 'fm' && player.currentSong?.coverUrl) {
    return player.currentSong.coverUrl;
  }
  if (player.fmMode === 'radio' && player.fmStation?.coverUrl) {
    return player.fmStation.coverUrl;
  }
  if (player.lastFmSong?.coverUrl) {
    return player.lastFmSong.coverUrl;
  }
  const pool = [
    ...player.recentPlays.filter((s) => Boolean(s.coverUrl)),
    ...dailySongs.value.slice(1).filter((s) => Boolean(s.coverUrl)),
    ...newSongs.value.filter((s) => Boolean(s.coverUrl)),
  ];
  if (!pool.length) return '';
  const seed = `${player.fmMode}:${player.fmPoolId}:${player.fmStation?.fmid || ''}`;
  let hash = 0;
  for (let i = 0; i < seed.length; i += 1) {
    hash = (hash * 31 + seed.charCodeAt(i)) >>> 0;
  }
  return pool[hash % pool.length]?.coverUrl || '';
});
const fmHeroSubtitle = computed(() => {
  if (player.playMode === 'fm' && player.currentSong) {
    return `${player.currentSong.title} · ${player.currentSong.artist}`;
  }
  return player.fmSummaryLabel;
});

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

async function loadPublicDiscovery(force = false) {
  if (!force && rankCharts.value.length > 0 && newSongs.value.length > 0) return;
  loadingDiscovery.value = true;
  discoveryFailed.value = false;
  try {
    const [ranks, fresh] = await Promise.all([
      kugouApi.getRankList().catch(() => []),
      kugouApi.getNewSongs(1, 20).catch(() => []),
    ]);
    if (ranks.length > 0) rankCharts.value = ranks;
    if (fresh.length > 0) newSongs.value = fresh;
    if (!rankCharts.value.length && !newSongs.value.length) {
      discoveryFailed.value = true;
    }
  } finally {
    loadingDiscovery.value = false;
  }
}

async function loadHomeData() {
  void loadPublicDiscovery();

  if (!accounts.isLoggedIn) {
    dailySongs.value = [];
    playlistsStore.reset();
    return;
  }
  const uid = accounts.activeAccount?.userid || '';

  if (uid) {
    const cachedDaily = await readDailyRecommendSnapshot(uid);
    if (cachedDaily?.length) {
      dailySongs.value = cachedDaily;
    }
  }

  try {
    const [daily, pls] = await Promise.all([
      kugouApi.getEverydayRecommend({ recentHashes: player.recentPlays.slice(0, 48).map((s) => s.hash) }).catch(() => []),
      playlistsStore.fetchPlaylists(true).catch(() => playlistsStore.playlists),
    ]);
    if (daily.length > 0) {
      dailySongs.value = daily;
      if (uid) void writeDailyRecommendSnapshot(uid, daily);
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
  } catch {
    // non-fatal
  }
}

onMounted(() => {
  void loadHomeData();
  if (plugins.activeWorkspace) {
    void plugins.refreshActiveWorkspace(false);
  }
});
watch(() => accounts.activeAccount?.userid, () => void loadHomeData());
watch(
  () => plugins.activeWorkspaceKey,
  (key) => {
    if (key !== 'builtin') {
      void plugins.refreshActiveWorkspace(false);
    }
  },
);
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
  <div class="h-full flex flex-col relative">
    <AmbientHorizonGlow :accent-override="plugins.activeWorkspace?.accentColor || ''" />
    <!-- Zero-Overlap Collapsing Sticky Header -->
    <header class="sticky-bar" :class="{ 'sticky-glass': headerGlassActive }">
      <div class="flex items-center justify-between h-11 px-5">
        <span
          class="text-[17px] font-bold tracking-tight text-[var(--text-primary)] pointer-events-none"
          :style="{ opacity: compactTitleOpacity }"
        >
          {{ plugins.activeWorkspace?.shortLabel || t('home.title') }}
        </span>
        <AvatarButton class="md:hidden" />
      </div>
    </header>

    <div ref="scrollContainerRef" class="flex-1 am-scroll pb-48 md:pb-24 relative z-[1]" @scroll.passive="onScroll">
      <!-- iOS Large Title + Time-of-Day Editorial Greeting + Source Workspace Pill -->
      <div class="px-5 md:px-7 pt-[calc(var(--safe-top)+44px)] pb-3 max-w-[1380px] mx-auto w-full" :style="{ opacity: largeTitleOpacity }">
        <div class="text-[13px] font-semibold text-[var(--text-secondary)] truncate mb-1" data-home-greeting>
          {{ plugins.activeWorkspace ? (plugins.workspaceHomeFeed?.greeting || `${plugins.activeWorkspace.label} · 专属工作区`) : greetingText }}
        </div>
        <div class="flex items-center justify-between gap-3">
          <h1 class="text-[34px] font-bold tracking-[-0.025em] leading-none text-[var(--text-primary)] m-0 truncate">
            {{ plugins.activeWorkspace?.shortLabel || t('home.title') }}
          </h1>
          <SourceWorkspacePill align="right" class="shrink-0" />
        </div>
      </div>

      <!-- ==================== ACTIVE PLUGIN SOURCE WORKSPACE HOME ==================== -->
      <template v-if="plugins.activeWorkspace">
        <section class="px-5 md:px-7 mt-2 space-y-5 max-w-[1380px] mx-auto w-full" data-mobile-workspace-home>
          <!-- Workspace Action Header Banner -->
          <div class="rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] p-4 shadow-xs flex items-center justify-between gap-3">
            <div class="min-w-0 flex-1">
              <div class="text-[15.5px] font-bold text-[var(--text-primary)] truncate">
                {{ plugins.workspaceHomeFeed?.title || plugins.activeWorkspace.label }}
              </div>
              <div class="text-[12px] text-[var(--text-secondary)] truncate mt-0.5">
                {{ plugins.workspaceHomeFeed?.subtitle || '实时同步该数据源精选与个人曲库' }}
              </div>
            </div>
            <div class="flex items-center gap-1.5 shrink-0">
              <button
                v-if="plugins.workspaceHomeFeed?.loginAction"
                type="button"
                class="h-8.5 px-3.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12px] font-semibold border-0 am-tap"
                @click="
                  plugins.dispatchActiveWorkspaceAction(
                    plugins.workspaceHomeFeed.loginAction.action,
                    plugins.workspaceHomeFeed.loginAction.payload,
                  )
                "
              >
                {{ plugins.workspaceHomeFeed.loginAction.label }}
              </button>
              <button
                type="button"
                class="w-8.5 h-8.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 flex items-center justify-center am-tap"
                :disabled="plugins.workspaceLoading"
                @click="plugins.refreshActiveWorkspace(true)"
              >
                <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': plugins.workspaceLoading }" />
              </button>
            </div>
          </div>

          <!-- Loading Skeleton -->
          <div v-if="plugins.workspaceLoading && !plugins.workspaceHomeFeed?.shelves?.length" class="grid grid-cols-2 gap-3.5">
            <div v-for="i in 4" :key="i" class="h-[156px] rounded-[20px] bg-[var(--bg-subtle)] animate-pulse" />
          </div>

          <!-- Workspace Shelves -->
          <template v-else-if="plugins.workspaceHomeFeed">
            <div
              v-for="shelf in plugins.workspaceHomeFeed.shelves"
              :key="shelf.id"
              class="space-y-2.5"
            >
              <div class="flex items-baseline justify-between gap-2">
                <h2 class="text-[19px] font-bold tracking-tight text-[var(--text-primary)] m-0 truncate">
                  {{ shelf.title }}
                </h2>
                <span v-if="shelf.subtitle" class="text-[11.5px] text-[var(--text-tertiary)] truncate">
                  {{ shelf.subtitle }}
                </span>
              </div>

              <div
                :class="
                  shelf.layout === 'grid'
                    ? 'grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 gap-3'
                    : 'am-hscroll flex gap-3 pb-1 -mx-5 px-5'
                "
              >
                <button
                  v-for="item in shelf.items"
                  :key="item.id"
                  type="button"
                  class="text-left bg-transparent border-0 p-0 cursor-pointer am-tap min-w-0"
                  :class="shelf.layout === 'grid' ? 'w-full' : 'w-[140px] shrink-0'"
                  @click="plugins.dispatchActiveWorkspaceAction(item.action, item.payload)"
                >
                  <div
                    class="w-full aspect-square rounded-[16px] overflow-hidden bg-[var(--bg-subtle)] shadow-xs relative flex items-center justify-center"
                    :style="!item.coverUrl && item.placeholderColor ? { backgroundColor: item.placeholderColor } : undefined"
                  >
                    <img v-if="item.coverUrl" :src="item.coverUrl" loading="lazy" class="w-full h-full object-cover" alt="" />
                    <Icon v-else :icon="iconMusic" class="w-7 h-7 text-white/80" />
                    <span
                      v-if="item.badge"
                      class="absolute top-2 left-2 px-2 py-0.5 rounded-full bg-black/58 text-white text-[10px] font-semibold backdrop-blur-sm"
                    >
                      {{ item.badge }}
                    </span>
                  </div>
                  <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate mt-1.5 leading-snug">
                    {{ item.title }}
                  </div>
                  <div v-if="item.subtitle" class="text-[11.5px] text-[var(--text-secondary)] truncate">
                    {{ item.subtitle }}
                  </div>
                </button>
              </div>
            </div>

            <!-- Workspace Tracks -->
            <div v-if="plugins.workspaceHomeFeed.tracks?.length" class="space-y-2">
              <div class="flex items-center justify-between">
                <h2 class="text-[19px] font-bold tracking-tight text-[var(--text-primary)] m-0">
                  {{ plugins.workspaceHomeFeed.tracksTitle || '精选曲目' }}
                </h2>
                <button
                  type="button"
                  class="text-[13px] font-semibold am-accent-text bg-transparent border-0 p-0 am-tap"
                  @click="player.playQueue(plugins.workspaceHomeFeed.tracks!, 0)"
                >
                  {{ t('common.playAll') }}
                </button>
              </div>
              <div class="rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] divide-y divide-[var(--hairline)] overflow-hidden shadow-xs">
                <button
                  v-for="(song, idx) in plugins.workspaceHomeFeed.tracks.slice(0, 15)"
                  :key="song.id || idx"
                  type="button"
                  class="w-full px-3.5 py-2.5 bg-transparent border-0 flex items-center gap-3 text-left am-row-press"
                  @click="player.playQueue(plugins.workspaceHomeFeed.tracks!, idx)"
                >
                  <div class="w-10.5 h-10.5 rounded-[10px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 flex items-center justify-center">
                    <img v-if="song.coverUrl" :src="song.coverUrl" loading="lazy" class="w-full h-full object-cover" alt="" />
                    <Icon v-else :icon="iconMusic" class="w-4 h-4 text-[var(--text-tertiary)]" />
                  </div>
                  <div class="min-w-0 flex-1">
                    <div class="text-[14px] font-semibold text-[var(--text-primary)] truncate">{{ song.title }}</div>
                    <div class="text-[12px] text-[var(--text-secondary)] truncate">{{ song.artist }}</div>
                  </div>
                  <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
                </button>
              </div>
            </div>

            <div
              v-else-if="!plugins.workspaceHomeFeed.shelves?.length"
              class="rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] px-5 py-8 text-center text-[13px] text-[var(--text-secondary)]"
            >
              {{ plugins.workspaceHomeFeed.emptyHint || '暂无内容，点击右上角刷新试试' }}
            </div>
          </template>
        </section>
      </template>

      <!-- ==================== DEFAULT BUILT-IN HOME ==================== -->
      <template v-else>
      <!-- Compact Guest Login Banner (Discovery Rankings & New Songs still load right below!) -->
      <div v-if="!accounts.isLoggedIn" class="px-5 md:px-7 mt-2 mb-3 max-w-[1380px] mx-auto w-full">
        <div class="rounded-[20px] p-4 bg-[var(--bg-grouped)] flex items-center justify-between gap-3">
          <div class="flex items-center gap-3 min-w-0">
            <PureToneMark :size="36" />
            <div class="min-w-0">
              <div class="text-[15.5px] font-bold tracking-tight text-[var(--text-primary)] truncate">
                {{ t('home.loginCardTitle') }}
              </div>
              <div class="text-[12px] text-[var(--text-secondary)] truncate mt-0.5">
                登录同步每日推荐与我的歌单
              </div>
            </div>
          </div>
          <button
            type="button"
            class="px-4 h-9 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13.5px] font-semibold border-0 shrink-0 am-tap"
            @click="ui.loginModalOpen = true"
          >
            {{ t('home.loginNow') }}
          </button>
        </div>
      </div>

      <!-- 1. Apple Music 2-Column Editorial Poster Duo (Full-Width Tablet Spread) -->
      <section class="px-5 md:px-7 mt-2 max-w-[1380px] mx-auto w-full">
        <div class="grid grid-cols-2 gap-3.5 md:gap-5">
          <!-- Poster A: Daily Mix (Single Unified Entry — no redundant expanded list below) -->
          <div
            class="editorial-poster poster-daily am-tap"
            role="button"
            tabindex="0"
            data-home-daily-poster
            @click="router.push('/daily')"
          >
            <img v-if="dailyHeroCover" :src="dailyHeroCover" alt="" class="poster-bg-img" />
            <div class="poster-scrim scrim-daily" />
            <div class="poster-body">
              <div class="inline-flex items-center gap-1 text-[10px] font-bold uppercase tracking-wider text-white/85 whitespace-nowrap">
                <Icon :icon="iconSparkles" class="w-3 h-3 shrink-0" />
                <span class="truncate">{{ todayLabel }}</span>
              </div>
              <div class="mt-auto">
                <div class="text-[17px] font-bold text-white tracking-tight leading-tight truncate">{{ t('home.dailyCurated') }}</div>
                <div class="flex items-center justify-between gap-2 mt-1.5">
                  <span class="text-[12px] text-white/75 truncate">
                    {{ dailySongs.length ? t('common.songsCount', { count: dailySongs.length }) : t('home.dailySubtitle') }}
                  </span>
                  <button
                    type="button"
                    class="poster-play-btn lg-fluid-btn am-tap shrink-0"
                    :aria-label="t('common.play')"
                    @click.stop="dailySongs.length ? player.playQueue(dailySongs, 0) : router.push('/daily')"
                  >
                    <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[1px] text-white" />
                  </button>
                </div>
              </div>
            </div>
          </div>

          <!-- Poster B: Personal FM Station (Symmetric with Daily Mix: tap card -> /fm, tap play -> start FM) -->
          <div
            class="editorial-poster poster-fm am-tap"
            role="button"
            tabindex="0"
            data-home-fm-poster
            @click="router.push('/fm')"
          >
            <Transition name="fm-cover-fade">
              <img v-if="fmHeroCover" :key="fmHeroCover" :src="fmHeroCover" alt="" class="poster-bg-img" />
            </Transition>
            <div class="poster-scrim scrim-fm" />
            <div class="poster-body">
              <div class="inline-flex items-center gap-1 text-[10px] font-bold uppercase tracking-wider text-white/85 whitespace-nowrap">
                <Icon :icon="iconRadio" class="w-3 h-3 shrink-0" />
                <span class="truncate">{{ t('home.fmLabel') }}</span>
              </div>
              <div class="mt-auto">
                <div class="text-[17px] font-bold text-white tracking-tight leading-tight truncate">{{ t('home.fmTitle') }}</div>
                <div class="flex items-center justify-between gap-2 mt-1.5">
                  <span class="text-[12px] text-white/80 truncate">{{ fmHeroSubtitle }}</span>
                  <button
                    type="button"
                    class="poster-play-btn lg-fluid-btn am-tap shrink-0 border-0"
                    :aria-label="t('common.play')"
                    data-home-fm-play-btn
                    @click.stop="player.playPersonalFm()"
                  >
                    <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[1px] text-white" />
                  </button>
                </div>
              </div>
            </div>
          </div>
        </div>
      </section>

      <!-- 1.5 Pinned Extension Quick-Launch Capsules -->
      <section v-if="plugins.pinnedPanelPlugins.length" class="mt-4" data-home-pinned-plugins>
        <div class="am-hscroll flex items-center gap-2.5 px-5 pb-0.5">
          <button
            v-for="item in plugins.pinnedPanelPlugins"
            :key="item.manifest.id"
            type="button"
            class="h-10.5 pl-2 pr-3.5 rounded-full bg-[var(--bg-card)] shadow-xs border-0 inline-flex items-center gap-2 shrink-0 am-tap"
            @click="echoSystem.haptic('light'); plugins.openPlugin(item.manifest.id)"
          >
            <span
              class="w-7 h-7 rounded-full flex items-center justify-center text-white shrink-0"
              :style="pluginVisualSurfaceStyle(resolvePluginVisual(item.manifest))"
            >
              <Icon :icon="resolvePluginVisual(item.manifest).icon" class="w-3.5 h-3.5" />
            </span>
            <span class="text-[13.5px] font-semibold text-[var(--text-primary)] whitespace-nowrap">
              {{ item.manifest.name }}
            </span>
            <span
              v-if="plugins.getBadge(item.manifest.id)"
              class="px-2 py-0.5 rounded-full text-[10.5px] font-semibold whitespace-nowrap"
              :class="pluginBadgeClass(plugins.getBadge(item.manifest.id)?.tone)"
            >
              {{ plugins.getBadge(item.manifest.id)?.text }}
            </span>
          </button>
        </div>
      </section>

      <!-- Lightweight Weak-Network Retry Prompt (only when discovery returned empty after failure) -->
      <section v-if="discoveryFailed && !loadingDiscovery && !rankCharts.length && !newSongs.length" class="px-5 mt-5">
        <button
          type="button"
          class="w-full rounded-[16px] bg-[var(--bg-card)] px-4 py-3 shadow-xs border-0 flex items-center justify-between gap-2 text-left am-tap"
          @click="loadPublicDiscovery(true)"
        >
          <span class="text-[13px] text-[var(--text-secondary)]">网络较慢，发现页暂未加载完成</span>
          <span class="px-3 h-7 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12px] font-semibold inline-flex items-center shrink-0">
            点击重试
          </span>
        </button>
      </section>

      <!-- 2. Official Music Rankings (55 Charts, Available Logged-Out Too!) -->
      <section v-if="rankCharts.length || loadingDiscovery" class="mt-7 max-w-[1380px] mx-auto w-full" data-home-rankings>
        <div class="px-5 md:px-7 flex items-center justify-between mb-3">
          <button
            type="button"
            class="flex items-center gap-1 bg-transparent border-0 p-0 text-[21px] font-bold tracking-tight text-[var(--text-primary)] am-tap"
            @click="router.push('/rankings')"
          >
            <span>排行榜</span>
            <Icon :icon="iconChevronRight" class="w-5 h-5 text-[var(--text-tertiary)]" />
          </button>
          <button
            type="button"
            class="text-[13.5px] font-semibold am-accent-text bg-transparent border-0 p-0 am-tap"
            @click="router.push('/rankings')"
          >
            全部 {{ rankCharts.length || 55 }} 榜
          </button>
        </div>

        <div v-if="loadingDiscovery && !rankCharts.length" class="px-5 md:px-7 flex gap-3.5 overflow-hidden">
          <div v-for="i in 3" :key="i" class="w-[248px] h-[112px] rounded-[18px] bg-[var(--bg-subtle)] shrink-0 animate-pulse" />
        </div>

        <div v-else class="am-hscroll flex md:grid md:grid-cols-2 lg:grid-cols-3 gap-3 md:gap-3.5 px-5 md:px-7 pb-2 md:overflow-visible">
          <button
            v-for="chart in rankCharts.slice(0, 9)"
            :key="chart.rankId"
            type="button"
            class="w-[264px] md:w-full shrink-0 rounded-[18px] bg-[var(--rank-card-bg)] border border-[var(--rank-card-border)] p-3 flex items-center gap-3 text-left am-tap"
            style="box-shadow: var(--rank-card-shadow);"
            data-home-rank-card
            @click="openRank(chart)"
          >
            <div class="w-[74px] h-[74px] rounded-[12px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 flex items-center justify-center">
              <img
                v-if="chart.coverUrl"
                :src="chart.coverUrl"
                :alt="chart.name"
                loading="lazy"
                class="w-full h-full object-cover"
              />
              <Icon v-else :icon="iconTrophy" class="w-7 h-7 am-accent-text" />
            </div>
            <div class="min-w-0 flex-1 space-y-1">
              <div class="text-[14.5px] font-bold text-[var(--text-primary)] truncate">{{ chart.name }}</div>
              <div v-if="chart.previewSongs.length" class="space-y-0.5">
                <div
                  v-for="(s, sIdx) in chart.previewSongs.slice(0, 3)"
                  :key="sIdx"
                  class="text-[11.5px] text-[var(--text-secondary)] truncate"
                >
                  <span class="font-semibold text-[var(--text-primary)] mr-1 tabular-nums">{{ sIdx + 1 }}</span>
                  <span>{{ s.title }}</span>
                </div>
              </div>
              <div v-else class="text-[11.5px] text-[var(--text-secondary)] truncate">
                {{ chart.updateFrequency || '官方实时榜' }}
              </div>
            </div>
          </button>
        </div>
      </section>

      <!-- 3. New Song Express -->
      <section v-if="newSongs.length || loadingDiscovery" class="mt-7 max-w-[1380px] mx-auto w-full" data-home-new-songs>
        <div class="px-5 md:px-7 flex items-center justify-between mb-3">
          <button
            type="button"
            class="flex items-center gap-1 bg-transparent border-0 p-0 text-[21px] font-bold tracking-tight text-[var(--text-primary)] am-tap"
            @click="router.push('/new-songs')"
          >
            <span>新歌速递</span>
            <Icon :icon="iconChevronRight" class="w-5 h-5 text-[var(--text-tertiary)]" />
          </button>
          <button
            v-if="newSongs.length"
            type="button"
            class="text-[13.5px] font-semibold am-accent-text bg-transparent border-0 p-0 am-tap"
            @click="player.playQueue(newSongs, 0)"
          >
            {{ t('common.playAll') }}
          </button>
        </div>

        <div v-if="loadingDiscovery && !newSongs.length" class="px-5 md:px-7 flex gap-3.5 overflow-hidden">
          <div v-for="i in 3" :key="i" class="w-[140px] shrink-0">
            <div class="w-[140px] h-[140px] rounded-[14px] bg-[var(--bg-subtle)] animate-pulse" />
            <div class="h-3.5 w-24 rounded bg-[var(--bg-subtle)] mt-2 animate-pulse" />
          </div>
        </div>

        <div v-else class="am-hscroll flex md:grid md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6 gap-3.5 md:gap-4 px-5 md:px-7 md:overflow-visible">
          <div
            v-for="(song, idx) in newSongs.slice(0, 12)"
            :key="song.id"
            class="w-[140px] md:w-full shrink-0 cursor-pointer am-tap min-w-0"
            @click="player.playQueue(newSongs, idx)"
          >
            <div class="w-[140px] h-[140px] md:w-full md:h-auto md:aspect-square rounded-[14px] overflow-hidden bg-[var(--bg-subtle)] shadow-sm">
              <img
                v-if="song.coverUrl"
                :src="song.coverUrl"
                :alt="song.title"
                loading="lazy"
                class="w-full h-full object-cover"
              />
              <div v-else class="w-full h-full flex items-center justify-center text-[var(--text-tertiary)]">
                <Icon :icon="iconMusic" class="w-8 h-8" />
              </div>
            </div>
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate mt-2 leading-snug">
              {{ song.title }}
            </div>
            <div class="text-[12.5px] text-[var(--text-secondary)] truncate leading-snug">
              {{ song.artist }}
            </div>
          </div>
        </div>
      </section>

      <!-- 4. Recently Played -->
      <section v-if="player.recentPlays.length" class="mt-7">
        <div class="px-5 flex items-center justify-between mb-3">
          <button
            type="button"
            class="flex items-center gap-1 bg-transparent border-0 p-0 text-[21px] font-bold tracking-tight text-[var(--text-primary)] am-tap"
            @click="router.push('/recent')"
          >
            <span>{{ t('home.recentPlays') }}</span>
            <Icon :icon="iconChevronRight" class="w-5 h-5 text-[var(--text-tertiary)]" />
          </button>
        </div>

        <div class="am-hscroll flex gap-3.5 px-5">
          <div
            v-for="(song, idx) in player.recentPlays.slice(0, 14)"
            :key="`${song.id}-${idx}`"
            class="w-[130px] shrink-0 cursor-pointer am-tap"
            @click="player.playSong(song)"
          >
            <div class="w-[130px] h-[130px] rounded-[12px] overflow-hidden bg-[var(--bg-subtle)] shadow-sm">
              <img v-if="song.coverUrl" :src="song.coverUrl" loading="lazy" class="w-full h-full object-cover" alt="" />
              <div v-else class="w-full h-full flex items-center justify-center text-[var(--text-tertiary)]">
                <Icon :icon="iconMusic" class="w-8 h-8" />
              </div>
            </div>
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate mt-1.5">{{ song.title }}</div>
            <div class="text-[12px] text-[var(--text-secondary)] truncate">{{ song.artist }}</div>
          </div>
        </div>
      </section>

      <!-- 5. Your Playlists -->
      <section v-if="playlists.length" class="mt-7">
        <div class="px-5 flex items-center justify-between mb-3">
          <button
            type="button"
            class="flex items-center gap-1 bg-transparent border-0 p-0 text-[21px] font-bold tracking-tight text-[var(--text-primary)] am-tap"
            @click="router.push('/library')"
          >
            <span>{{ t('home.yourPlaylists') }}</span>
            <Icon :icon="iconChevronRight" class="w-5 h-5 text-[var(--text-tertiary)]" />
          </button>
        </div>

        <div class="am-hscroll flex gap-3.5 px-5">
          <div
            v-for="pl in playlists.slice(0, 12)"
            :key="pl.id"
            class="w-[144px] shrink-0 cursor-pointer am-tap"
            @click="openPlaylist(pl)"
          >
            <div class="w-[144px] h-[144px] rounded-[14px] overflow-hidden shadow-sm">
              <PlaylistCover
                :playlist-key="getPlaylistCacheKey(pl)"
                :cover-url="pl.coverUrl"
                :alt="pl.name"
              />
            </div>
            <div class="text-[14px] font-medium text-[var(--text-primary)] truncate mt-2">{{ pl.name }}</div>
            <div class="text-[12px] text-[var(--text-secondary)]">{{ t('common.songsCount', { count: pl.trackCount }) }}</div>
          </div>
        </div>
      </section>
      </template>

      <!-- 6. Standalone Local Multi-Source Playlists Shelf (Issue #97 — always visible when created, with Sort & Quick Create) -->
      <section v-if="localPlaylists.length || creatingLocalOpen" class="mt-7 max-w-[1380px] mx-auto w-full" data-home-local-playlists>
        <div class="px-5 md:px-7 flex items-center justify-between gap-2 mb-3">
          <button
            type="button"
            class="flex items-center gap-1 bg-transparent border-0 p-0 text-[21px] font-bold tracking-tight text-[var(--text-primary)] am-tap"
            @click="router.push('/library')"
          >
            <span>本地多源歌单</span>
            <Icon :icon="iconChevronRight" class="w-5 h-5 text-[var(--text-tertiary)]" />
          </button>
          <div class="flex items-center gap-1.5 shrink-0">
            <button
              v-if="localPlaylists.length > 1"
              type="button"
              class="h-7.5 px-2.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 am-tap"
              data-home-local-sort-btn
              @click="cycleLocalPlaylistSort"
            >
              <Icon :icon="iconArrowsSort" class="w-3.5 h-3.5" />
              <span>{{ LOCAL_SORT_LABELS[playlistsStore.localPlaylistSortMode] }}</span>
            </button>
            <button
              type="button"
              class="h-7.5 px-2.5 rounded-full bg-[var(--bg-subtle)] am-accent-text text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 am-tap"
              data-home-local-create-btn
              @click="echoSystem.haptic('selection'); creatingLocalOpen = !creatingLocalOpen"
            >
              <Icon :icon="iconPlus" class="w-3.5 h-3.5" />
              <span>新建</span>
            </button>
          </div>
        </div>

        <form
          v-if="creatingLocalOpen"
          class="px-5 md:px-7 mb-3 flex items-center gap-2"
          @submit.prevent="submitQuickLocalPlaylist"
        >
          <input
            v-model="newLocalName"
            type="text"
            maxlength="40"
            placeholder="输入新的本地全源歌单名称…"
            class="flex-1 min-w-0 h-9.5 px-3.5 rounded-full bg-[var(--bg-card)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
          />
          <button
            type="submit"
            class="h-9.5 px-4 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12.5px] font-semibold border-0 shrink-0 am-tap disabled:opacity-45"
            :disabled="!newLocalName.trim()"
          >
            创建
          </button>
        </form>

        <div class="am-hscroll flex gap-3.5 px-5 md:px-7">
          <div
            v-for="pl in localPlaylists"
            :key="`local-${pl.id}`"
            class="w-[144px] shrink-0 cursor-pointer am-tap"
            @click="openPlaylist(pl)"
          >
            <div class="relative w-[144px] h-[144px] rounded-[16px] overflow-hidden shadow-sm border border-[var(--hairline)]">
              <PlaylistCover
                :playlist-key="getPlaylistCacheKey(pl)"
                :cover-url="pl.coverUrl"
                :alt="pl.name"
              />
              <span class="absolute top-2 left-2 px-1.5 py-0.5 rounded-full bg-black/58 text-white text-[9.5px] font-semibold">
                本地全源
              </span>
            </div>
            <div class="text-[14px] font-semibold text-[var(--text-primary)] truncate mt-2">{{ pl.name }}</div>
            <div class="text-[12px] text-[var(--text-secondary)] tabular-nums">{{ t('common.songsCount', { count: pl.trackCount }) }}</div>
          </div>
        </div>
      </section>
    </div>
  </div>
</template>

<style scoped>
.editorial-poster {
  position: relative;
  height: 142px;
  border-radius: 20px;
  overflow: hidden;
  cursor: pointer;
  box-shadow: 0 10px 24px rgba(15, 23, 42, 0.11), inset 0 1px 0 rgba(255, 255, 255, 0.28);
}

@media (min-width: 768px) {
  .editorial-poster {
    height: 164px;
  }
}

.dark .editorial-poster {
  box-shadow: 0 14px 32px rgba(0, 0, 0, 0.45), inset 0 1px 0 rgba(255, 255, 255, 0.16);
}

.poster-daily {
  background: linear-gradient(150deg, #ff4b6a 0%, #c81d48 58%, #3a0f24 100%);
}

.poster-fm {
  background: linear-gradient(150deg, #1b4d3e 0%, #153554 56%, #0c101c 100%);
}

.poster-bg-img {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
  transform: scale(1.08);
  filter: blur(1px) saturate(1.18);
}

.poster-scrim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
}

.scrim-daily {
  background: linear-gradient(
    180deg,
    rgba(250, 35, 59, 0.30) 0%,
    rgba(16, 12, 20, 0.25) 45%,
    rgba(14, 10, 18, 0.84) 100%
  );
}

.scrim-fm {
  background: linear-gradient(
    180deg,
    rgba(22, 86, 68, 0.34) 0%,
    rgba(12, 16, 28, 0.30) 45%,
    rgba(10, 13, 22, 0.86) 100%
  );
}

.poster-body {
  position: relative;
  z-index: 1;
  height: 100%;
  padding: 12px 13px;
  display: flex;
  flex-direction: column;
}

.poster-play-btn {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: flex;
  align-items: center;
  justify-content: center;
}
</style>
