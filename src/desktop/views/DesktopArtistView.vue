<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconCopy from '@iconify/icons-tabler/copy';
import iconSearch from '@iconify/icons-tabler/search';
import iconX from '@iconify/icons-tabler/x';
import iconUser from '@iconify/icons-tabler/user';
import iconCake from '@iconify/icons-tabler/cake';
import type { AlbumSummary, ArtistDetail, Song } from '@/types/music';
import { formatCompactCount, kugouApi } from '@/services/kugou/kugouEngine';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { useDesktopStore } from '../desktopState';
import DesktopSongTable from '../DesktopSongTable.vue';
import DesktopCoverCard from '../components/DesktopCoverCard.vue';
import DesktopSmartImage from '../components/DesktopSmartImage.vue';

defineOptions({ name: 'DesktopArtistView' });

const route = useRoute();
const router = useRouter();
const accounts = useAccountsStore();
const player = usePlayerStore();
const ui = useUiStore();
const desktop = useDesktopStore();
const { t, effectiveLocale } = useI18n();

const scrollRef = ref<HTMLElement | null>(null);
const filterInputRef = ref<HTMLInputElement | null>(null);

const artistId = computed(() => decodeURIComponent(String(route.params.id || '')));
const fallbackName = computed(() => String(route.query.name || ''));
const fallbackAvatar = computed(() => String(route.query.avatar || ''));

const detail = ref<ArtistDetail | null>(null);
const loadingMeta = ref(true);
const activeTab = ref<'songs' | 'albums'>('songs');

const songSort = ref<'hot' | 'new'>('hot');
const songLayoutMode = ref<'grid' | 'table'>('grid');
const songs = ref<Song[]>([]);

function formatTrackDuration(sec?: number): string {
  const s = Math.max(0, Math.round(Number(sec || 0)));
  const m = Math.floor(s / 60);
  const r = s % 60;
  return `${m}:${r < 10 ? '0' : ''}${r}`;
}

function openTrackContextMenu(song: Song, ev: MouseEvent) {
  desktop.openContextMenu({
    x: ev.clientX,
    y: ev.clientY,
    song,
    songs: [song],
    playlistContext: null,
  });
}
const songsPage = ref(1);
const songsHasMore = ref(false);
const loadingSongs = ref(false);
const filterQuery = ref('');

const albums = ref<AlbumSummary[]>([]);
const albumsPage = ref(1);
const albumsHasMore = ref(false);
const loadingAlbums = ref(false);
const albumsLoaded = ref(false);

const isFollowed = ref(false);
const togglingFollow = ref(false);
const bioModalOpen = ref(false);

const displayName = computed(() => detail.value?.name || fallbackName.value || 'Artist');
const displayAvatar = computed(() => detail.value?.avatar || fallbackAvatar.value || '');

const bioSections = computed(() => {
  const secs = detail.value?.bioSections;
  if (Array.isArray(secs) && secs.length > 0) return secs;
  const fallback = detail.value?.longIntro || detail.value?.intro || '';
  return fallback ? [{ title: t('artist.bioModalTitle'), content: fallback }] : [];
});

const filteredSongs = computed(() => {
  const kw = filterQuery.value.trim().toLowerCase();
  if (!kw) return songs.value;
  return songs.value.filter(
    (s) => s.title.toLowerCase().includes(kw) || s.album.toLowerCase().includes(kw),
  );
});

async function loadArtistMeta() {
  loadingMeta.value = true;
  try {
    const d = await kugouApi.getArtistDetail(artistId.value);
    detail.value = d;
    isFollowed.value = Boolean(d?.isFollow);
  } catch {
    detail.value = null;
  } finally {
    loadingMeta.value = false;
  }
}

async function loadSongs(reset = true) {
  if (loadingSongs.value) return;
  if (!reset && !songsHasMore.value) return;
  loadingSongs.value = true;
  const targetPage = reset ? 1 : songsPage.value + 1;
  try {
    const res = await kugouApi.getArtistSongs(artistId.value, songSort.value, targetPage, 40);
    songsPage.value = targetPage;
    songsHasMore.value = res.hasMore;
    if (reset) {
      songs.value = res.songs;
    } else {
      const seen = new Set(songs.value.map((s) => s.hash || s.id));
      songs.value = [...songs.value, ...res.songs.filter((s) => !seen.has(s.hash || s.id))];
    }
  } finally {
    loadingSongs.value = false;
  }
}

async function loadAlbums(reset = true) {
  if (loadingAlbums.value) return;
  if (!reset && !albumsHasMore.value) return;
  loadingAlbums.value = true;
  const targetPage = reset ? 1 : albumsPage.value + 1;
  try {
    const res = await kugouApi.getArtistAlbums(artistId.value, targetPage, 30);
    albumsPage.value = targetPage;
    albumsHasMore.value = res.hasMore;
    albumsLoaded.value = true;
    if (reset) {
      albums.value = res.albums;
    } else {
      const seen = new Set(albums.value.map((a) => a.id));
      albums.value = [...albums.value, ...res.albums.filter((a) => !seen.has(a.id))];
    }
  } finally {
    loadingAlbums.value = false;
  }
}

function switchTab(next: 'songs' | 'albums') {
  activeTab.value = next;
  if (next === 'albums' && !albumsLoaded.value) {
    void loadAlbums(true);
  }
}

function switchSort(next: 'hot' | 'new') {
  if (songSort.value === next) return;
  songSort.value = next;
  void loadSongs(true);
}

async function toggleFollow() {
  if (!accounts.isLoggedIn) {
    ui.showToast(t('artist.followNeedLogin'));
    ui.loginModalOpen = true;
    return;
  }
  if (togglingFollow.value) return;
  togglingFollow.value = true;
  const next = !isFollowed.value;
  isFollowed.value = next;
  try {
    const ok = await kugouApi.setArtistFollow(artistId.value, next);
    if (ok) {
      ui.showToast(next ? t('artist.followSuccess') : t('artist.unfollowSuccess'));
    } else {
      isFollowed.value = !next;
    }
  } catch {
    isFollowed.value = !next;
  } finally {
    togglingFollow.value = false;
  }
}

async function copyBio() {
  const txt = detail.value?.longIntro || detail.value?.intro || displayName.value;
  await echoSystem.copyToClipboard(`${displayName.value}\n${txt}`);
  ui.showToast(t('common.copied'));
}

function openAlbum(al: AlbumSummary) {
  void router.push({
    path: `/album/${encodeURIComponent(al.id)}`,
    query: {
      name: al.name,
      cover: al.coverUrl,
      artist: al.artist || displayName.value,
      artistId: artistId.value,
    },
  });
}

async function bootstrap() {
  detail.value = null;
  songs.value = [];
  albums.value = [];
  albumsLoaded.value = false;
  activeTab.value = 'songs';
  songSort.value = 'hot';
  filterQuery.value = '';
  await Promise.all([loadArtistMeta(), loadSongs(true)]);
}

onMounted(() => void bootstrap());
watch(artistId, () => void bootstrap());
watch(
  () => desktop.pageFilterFocusSeq,
  (seq) => {
    if (seq > 0) filterInputRef.value?.focus();
  },
);
</script>

<template>
  <div ref="scrollRef" class="h-full overflow-y-auto dt-scroll pb-28 select-none relative" data-desktop-artist-view>
    <!-- Subtle Ambient Artist Halo (True Alpha Mask — Zero Horizontal Seam) -->
    <div
      v-if="displayAvatar"
      class="absolute inset-x-0 top-0 h-[340px] overflow-hidden pointer-events-none z-0"
      style="-webkit-mask-image: linear-gradient(180deg, #000 0%, rgba(0, 0, 0, 0.45) 56%, transparent 100%); mask-image: linear-gradient(180deg, #000 0%, rgba(0, 0, 0, 0.45) 56%, transparent 100%);"
    >
      <img :src="displayAvatar" alt="" referrerpolicy="no-referrer" class="w-full h-full object-cover scale-125 blur-3xl opacity-18" />
    </div>

    <div class="dt-stage-container relative z-10">

    <!-- Apple Music Desktop Wide Artist Banner -->
    <section class="dt-artist-hero relative z-10 px-8 pt-7 pb-6 flex items-end gap-7 dt-stage-pad">
      <div
        class="dt-artist-avatar w-[180px] h-[180px] rounded-full overflow-hidden bg-[var(--bg-subtle)] shrink-0 border-2 border-white/25 shadow-[0_20px_48px_rgba(15,23,42,0.24)] flex items-center justify-center"
      >
        <img v-if="displayAvatar" :src="displayAvatar" :alt="displayName" class="w-full h-full object-cover" />
        <Icon v-else :icon="iconUser" class="w-14 h-14 text-[var(--text-tertiary)]" />
      </div>

      <div class="flex-1 min-w-0 pb-1 space-y-2">
        <div class="flex items-center gap-2">
          <span class="px-2 py-0.5 rounded-full text-[10.5px] font-bold bg-[var(--bg-subtle)] am-accent-text">
            {{ t('artist.badge') }}
          </span>
          <span
            v-if="detail?.birthday"
            class="inline-flex items-center gap-1 text-[11.5px] text-[var(--text-secondary)] tabular-nums"
          >
            <Icon :icon="iconCake" class="w-3.5 h-3.5 opacity-75" />
            <span>{{ detail.birthday }}</span>
          </span>
        </div>

        <h1 class="text-[34px] font-extrabold tracking-tight text-[var(--text-primary)] leading-tight truncate m-0">
          {{ displayName }}
        </h1>

        <div
          v-if="detail"
          class="flex flex-wrap items-center gap-2 text-[13px] font-semibold text-[var(--text-secondary)] tabular-nums"
        >
          <span v-if="detail.songCount > 0">{{ t('artist.songsUnit', { count: formatCompactCount(detail.songCount, effectiveLocale) }) }}</span>
          <span v-if="detail.albumCount > 0">· {{ t('artist.albumsUnit', { count: formatCompactCount(detail.albumCount, effectiveLocale) }) }}</span>
          <span v-if="detail.fansCount > 0">· {{ t('artist.fansUnit', { count: formatCompactCount(detail.fansCount, effectiveLocale) }) }}</span>
        </div>

        <p
          v-if="detail?.intro || detail?.longIntro"
          class="text-[12.5px] leading-relaxed text-[var(--text-secondary)] line-clamp-2 max-w-[780px] m-0 cursor-pointer hover:text-[var(--text-primary)] transition-colors"
          @click="bioModalOpen = true"
        >
          {{ detail.intro || detail.longIntro }}
          <span class="am-accent-text font-semibold ml-1">{{ t('artist.bioModalTitle') }} ›</span>
        </p>

        <div class="pt-2 flex flex-wrap items-center gap-2.5">
          <button
            type="button"
            class="h-9 px-5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] hover:opacity-92 text-[13px] font-semibold inline-flex items-center gap-2 cursor-pointer shadow-sm disabled:opacity-45"
            :disabled="!filteredSongs.length"
            @click="player.playQueue(filteredSongs, 0)"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4" />
            <span>{{ t('artist.playHot') }}</span>
          </button>

          <button
            type="button"
            class="h-9 px-4 rounded-full border text-[13px] font-semibold inline-flex items-center gap-1.5 cursor-pointer transition-colors"
            :class="
              isFollowed
                ? 'bg-[var(--accent)]/14 am-accent-text border-[var(--accent)]/30'
                : 'bg-[var(--bg-card)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] border-[var(--hairline)]'
            "
            :disabled="togglingFollow"
            @click="toggleFollow"
          >
            <Icon :icon="isFollowed ? iconHeartFilled : iconHeart" class="w-4 h-4" />
            <span>{{ isFollowed ? t('artist.followed') : t('artist.follow') }}</span>
          </button>

          <button
            type="button"
            class="h-9 px-3.5 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] hover:bg-[var(--dt-hover-row)] text-[12.5px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] inline-flex items-center gap-1.5 cursor-pointer transition-colors"
            @click="copyBio"
          >
            <Icon :icon="iconCopy" class="w-4 h-4" />
            <span>{{ t('artist.copyBio') }}</span>
          </button>
        </div>
      </div>
    </section>

    <!-- Tab Bar + Songs Toolbar -->
    <div class="relative z-10 px-8 pb-3 flex flex-wrap items-center justify-between gap-3 border-b border-[var(--hairline)]">
      <div class="flex items-center gap-2">
        <button
          type="button"
          class="h-8.5 px-4 rounded-full text-[13px] font-semibold border transition-colors cursor-pointer"
          :class="
            activeTab === 'songs'
              ? 'bg-[var(--accent)] text-[var(--accent-fg)] border-transparent shadow-xs'
              : 'bg-[var(--bg-card)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] border-[var(--hairline)]'
          "
          @click="switchTab('songs')"
        >
          {{ t('artist.tabSongs') }}<template v-if="detail?.songCount"> ({{ formatCompactCount(detail.songCount, effectiveLocale) }})</template>
        </button>

        <button
          type="button"
          class="h-8.5 px-4 rounded-full text-[13px] font-semibold border transition-colors cursor-pointer"
          :class="
            activeTab === 'albums'
              ? 'bg-[var(--accent)] text-[var(--accent-fg)] border-transparent shadow-xs'
              : 'bg-[var(--bg-card)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] border-[var(--hairline)]'
          "
          @click="switchTab('albums')"
        >
          {{ t('artist.tabAlbums') }}<template v-if="detail?.albumCount"> ({{ formatCompactCount(detail.albumCount, effectiveLocale) }})</template>
        </button>
      </div>

      <div v-if="activeTab === 'songs'" class="flex items-center gap-2">
        <div
          class="dt-liquid-pill h-8 w-[210px] px-3 rounded-full flex items-center gap-2 focus-within:border-[var(--accent)]"
        >
          <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
          <input
            ref="filterInputRef"
            v-model="filterQuery"
            type="text"
            :placeholder="t('artist.searchPlaceholder')"
            class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[12px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
          />
          <button
            v-if="filterQuery"
            type="button"
            class="bg-transparent border-0 p-0 text-[var(--text-tertiary)] cursor-pointer"
            @click="filterQuery = ''"
          >
            <Icon :icon="iconX" class="w-3.5 h-3.5" />
          </button>
        </div>

        <div class="inline-flex p-[3px] rounded-full bg-[var(--bg-subtle)] border border-[var(--hairline)]">
          <button
            type="button"
            class="px-3 h-7 rounded-full text-[11.5px] font-semibold border-0 cursor-pointer transition-colors"
            :class="songSort === 'hot' ? 'bg-[var(--bg-card)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
            @click="switchSort('hot')"
          >
            {{ t('artist.sortHot') }}
          </button>
          <button
            type="button"
            class="px-3 h-7 rounded-full text-[11.5px] font-semibold border-0 cursor-pointer transition-colors"
            :class="songSort === 'new' ? 'bg-[var(--bg-card)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
            @click="switchSort('new')"
          >
            {{ t('artist.sortNew') }}
          </button>
        </div>

        <div class="inline-flex p-[3px] rounded-full bg-[var(--bg-subtle)] border border-[var(--hairline)]" data-artist-layout-toggle>
          <button
            type="button"
            class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 cursor-pointer transition-colors"
            :class="songLayoutMode === 'grid' ? 'bg-[var(--bg-card)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
            @click="songLayoutMode = 'grid'"
          >
            双列
          </button>
          <button
            type="button"
            class="px-2.5 h-7 rounded-full text-[11.5px] font-semibold border-0 cursor-pointer transition-colors"
            :class="songLayoutMode === 'table' ? 'bg-[var(--bg-card)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
            @click="songLayoutMode = 'table'"
          >
            列表
          </button>
        </div>
      </div>
    </div>

    <!-- Tab 1: Artist Songs (Coda-Inspired 2-Column Compact Track Grid OR Full Table) -->
    <section v-if="activeTab === 'songs'" class="relative z-10 pt-3">
      <div v-if="(loadingSongs || loadingMeta) && !songs.length" class="px-8 space-y-2 py-4 dt-stage-pad">
        <div v-for="i in 8" :key="i" class="h-12 rounded-[12px] dt-skeleton-shimmer" />
      </div>
      <template v-else>
        <div
          v-if="songLayoutMode === 'grid'"
          class="px-8 pt-1 pb-4 grid grid-cols-1 lg:grid-cols-2 gap-x-5 gap-y-1 dt-stage-pad"
          data-artist-dual-column-grid
        >
          <div
            v-if="!filteredSongs.length"
            class="col-span-full py-16 text-center text-[13.5px] text-[var(--text-tertiary)]"
          >
            {{ t('search.noResults') }}
          </div>
          <div
            v-for="(song, idx) in filteredSongs"
            :key="song.hash || `${song.id}-${idx}`"
            class="group h-[60px] px-2.5 rounded-[12px] hover:bg-[var(--dt-hover-row)] flex items-center gap-3 cursor-pointer transition-colors duration-120 border-b border-[var(--dt-hairline)]/45"
            :class="player.currentSong?.id === song.id ? 'bg-[var(--dt-selected-row)]' : ''"
            @click="player.playQueue(filteredSongs, idx)"
            @contextmenu.prevent="openTrackContextMenu(song, $event)"
          >
            <div class="relative w-11 h-11 rounded-[9px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 shadow-xs">
              <DesktopSmartImage :src="song.coverUrl" :alt="song.title" />
              <div class="absolute inset-0 bg-black/38 opacity-0 group-hover:opacity-100 flex items-center justify-center transition-opacity duration-120">
                <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 text-white" />
              </div>
            </div>
            <div class="min-w-0 flex-1">
              <div
                class="text-[13.5px] font-semibold truncate"
                :class="player.currentSong?.id === song.id ? 'am-accent-text' : 'text-[var(--text-primary)]'"
              >
                {{ song.title }}
              </div>
              <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                {{ song.artist }}<template v-if="song.album"> · {{ song.album }}</template>
              </div>
            </div>
            <span class="text-[11.5px] tabular-nums text-[var(--text-tertiary)] shrink-0 pr-1">
              {{ formatTrackDuration(song.duration) }}
            </span>
          </div>
        </div>
        <DesktopSongTable
          v-else
          :songs="filteredSongs"
          :scroll-container="scrollRef"
          :empty-text="t('search.noResults')"
          @play="(_, idx) => player.playQueue(filteredSongs, idx)"
        />
        <div v-if="songsHasMore && !filterQuery" class="px-8 pb-6 flex justify-center">
          <button
            type="button"
            class="h-9 px-6 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] hover:bg-[var(--dt-hover-row)] text-[12.5px] font-semibold am-accent-text cursor-pointer"
            :disabled="loadingSongs"
            @click="loadSongs(false)"
          >
            {{ loadingSongs ? t('common.loading') : t('common.loadMore') }}
          </button>
        </div>
      </template>
    </section>

    <!-- Tab 2: Artist Albums (Adaptive Cover Grid) -->
    <section v-else class="relative z-10 px-8 pt-5 space-y-5 dt-stage-pad">
      <div v-if="loadingAlbums && !albums.length" class="dt-cover-grid">
        <div v-for="i in 6" :key="i" class="space-y-2">
          <div class="aspect-square rounded-[18px] dt-skeleton-shimmer" />
          <div class="h-3.5 w-3/4 rounded dt-skeleton-shimmer" />
        </div>
      </div>
      <div v-else-if="!albums.length" class="py-16 text-center text-[13.5px] text-[var(--text-tertiary)]">
        {{ t('album.empty') }}
      </div>
      <template v-else>
        <div class="dt-cover-grid">
          <DesktopCoverCard
            v-for="al in albums"
            :key="al.id"
            :title="al.name"
            :subtitle="al.publishDate || displayName"
            :cover-url="al.coverUrl"
            fallback-icon="disc"
            @open="openAlbum(al)"
            @play="openAlbum(al)"
          />
        </div>

        <div v-if="albumsHasMore" class="flex justify-center pt-2">
          <button
            type="button"
            class="h-9 px-6 rounded-full border border-[var(--hairline)] bg-[var(--bg-card)] hover:bg-[var(--dt-hover-row)] text-[12.5px] font-semibold am-accent-text cursor-pointer"
            :disabled="loadingAlbums"
            @click="loadAlbums(false)"
          >
            {{ loadingAlbums ? t('common.loading') : t('common.loadMore') }}
          </button>
        </div>
      </template>
    </section>

    <!-- Centered Desktop Artist Bio Modal -->
    <Transition name="lg-modal" appear>
      <div
        v-if="bioModalOpen"
        class="fixed inset-0 z-[95] flex items-center justify-center p-6 lg-scrim"
        @click="bioModalOpen = false"
      >
        <div
          class="dt-popover w-full max-w-[620px] max-h-[78vh] rounded-[22px] flex flex-col overflow-hidden"
          @click.stop
        >
          <div class="px-5 py-3.5 border-b border-[var(--hairline)] flex items-center justify-between gap-3 shrink-0">
            <div>
              <div class="text-[16px] font-bold text-[var(--text-primary)]">{{ displayName }}</div>
              <div class="text-[11.5px] text-[var(--text-secondary)]">
                {{ t('artist.bioModalTitle') }}<template v-if="detail?.birthday"> · {{ detail.birthday }}</template>
              </div>
            </div>
            <button
              type="button"
              class="w-7.5 h-7.5 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
              @click="bioModalOpen = false"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </div>
          <div class="flex-1 dt-scroll p-5 space-y-4">
            <section
              v-for="(sec, idx) in bioSections"
              :key="`bio-${idx}`"
              class="rounded-[14px] bg-[var(--bg-card)] border border-[var(--hairline)] p-4 space-y-1.5"
            >
              <h3 v-if="bioSections.length > 1" class="text-[14px] font-bold text-[var(--text-primary)] m-0">
                {{ sec.title }}
              </h3>
              <p class="text-[13px] leading-[1.7] text-[var(--text-secondary)] whitespace-pre-wrap break-words m-0">
                {{ sec.content }}
              </p>
            </section>
          </div>
        </div>
      </div>
    </Transition>
    </div>
  </div>
</template>

<style scoped>
@container dtstage (max-width: 640px) {
  .dt-artist-hero {
    flex-direction: column;
    align-items: flex-start;
    gap: 16px;
  }

  .dt-artist-avatar {
    width: 124px;
    height: 124px;
  }
}
</style>
