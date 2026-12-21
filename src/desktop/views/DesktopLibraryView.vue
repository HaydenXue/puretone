<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconPlus from '@iconify/icons-tabler/plus';
import iconDots from '@iconify/icons-tabler/dots';
import iconEdit from '@iconify/icons-tabler/edit';
import iconTrash from '@iconify/icons-tabler/trash';
import iconX from '@iconify/icons-tabler/x';
import iconSearch from '@iconify/icons-tabler/search';
import iconUser from '@iconify/icons-tabler/user';
import iconUserHeart from '@iconify/icons-tabler/user-heart';
import iconUserCheck from '@iconify/icons-tabler/user-check';
import iconRefresh from '@iconify/icons-tabler/refresh';
import type { ArtistSummary, PlaylistSummary } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { getPlaylistCacheKey } from '@/services/playback/playlistCoverResolver';
import { readPlaylistSnapshot } from '@/services/playback/playlistSnapshotCache';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import PlaylistCover from '@/components/PlaylistCover.vue';
import DesktopEmptyState from '../components/DesktopEmptyState.vue';
import DesktopCreatePlaylistPopover, { type AnchorBox } from '../components/DesktopCreatePlaylistPopover.vue';
import DesktopSegmentedGlider from '../components/DesktopSegmentedGlider.vue';
import { useDesktopStore } from '../desktopState';
import DesktopCoverCard from '../components/DesktopCoverCard.vue';

defineOptions({ name: 'DesktopLibraryView' });

const router = useRouter();
const accounts = useAccountsStore();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const ui = useUiStore();
const desktop = useDesktopStore();
const { t } = useI18n();

const activeLibraryTab = ref<'playlists' | 'artists'>('playlists');
const filterText = ref('');
const filterInputRef = ref<HTMLInputElement | null>(null);

const followedArtists = ref<ArtistSummary[]>([]);
const loadingArtists = ref(false);
const artistsLoaded = ref(false);
const artistsError = ref('');
const unfollowingArtistIds = ref<Record<string, boolean>>({});

function matchesFilter(pl: PlaylistSummary): boolean {
  const q = filterText.value.trim().toLowerCase();
  if (!q) return true;
  return pl.name.toLowerCase().includes(q) || (pl.description || '').toLowerCase().includes(q);
}

const filteredCreated = computed(() => playlistsStore.createdPlaylists.filter(matchesFilter));
const filteredCollected = computed(() => playlistsStore.collectedPlaylists.filter(matchesFilter));
const filteredFollowedArtists = computed(() => {
  const q = filterText.value.trim().toLowerCase();
  if (!q) return followedArtists.value;
  return followedArtists.value.filter((a) => a.name.toLowerCase().includes(q));
});

function formatArtistFans(n: number): string {
  if (!Number.isFinite(n) || n <= 0) return '';
  if (n >= 100_000_000) return `${(n / 100_000_000).toFixed(1)}亿粉丝`;
  if (n >= 10_000) return `${(n / 10_000).toFixed(1)}万粉丝`;
  return `${n} 粉丝`;
}

async function fetchFollowedArtists(force = false) {
  if (!accounts.isLoggedIn) {
    followedArtists.value = [];
    artistsLoaded.value = false;
    artistsError.value = '';
    return;
  }
  if (loadingArtists.value || (!force && artistsLoaded.value)) return;
  loadingArtists.value = true;
  artistsError.value = '';
  try {
    followedArtists.value = await kugouApi.getFollowedArtists();
    artistsLoaded.value = true;
  } catch (e: any) {
    artistsError.value = e?.message || '拉取已关注歌手失败，请稍后重试';
  } finally {
    loadingArtists.value = false;
  }
}

function openArtistDetail(artist: ArtistSummary) {
  void router.push({
    path: `/artist/${encodeURIComponent(artist.id)}`,
    query: { name: artist.name, avatar: artist.avatar },
  });
}

async function handleUnfollowArtist(artist: ArtistSummary) {
  if (unfollowingArtistIds.value[artist.id]) return;
  unfollowingArtistIds.value = { ...unfollowingArtistIds.value, [artist.id]: true };
  try {
    const ok = await kugouApi.setArtistFollow(artist.id, false);
    if (ok) {
      followedArtists.value = followedArtists.value.filter((a) => a.id !== artist.id);
      ui.showToast(`已取消关注 ${artist.name}`);
    } else {
      ui.showToast('取消关注失败，请稍后重试');
    }
  } catch {
    ui.showToast('取消关注失败，请检查网络');
  } finally {
    const next = { ...unfollowingArtistIds.value };
    delete next[artist.id];
    unfollowingArtistIds.value = next;
  }
}

// Non-blocking macOS anchored Create Playlist popover state
const createPopoverOpen = ref(false);
const createAnchorRect = ref<AnchorBox | null>(null);

// Edit Playlist modal state (Teleported cleanly to body)
const editorOpen = ref(false);
const editingPlaylist = ref<PlaylistSummary | null>(null);
const editorName = ref('');
const editorIntro = ref('');
const editorSubmitting = ref(false);

// Per-playlist manage modal state
const managingPlaylist = ref<PlaylistSummary | null>(null);
const confirmingDelete = ref(false);
const deleting = ref(false);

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
  if (pl.isLocalCustom || pl.id.startsWith('localpl_')) {
    await playlistsStore.hydrateLocalCustomPlaylists();
    const localTracks = playlistsStore.getLocalPlaylistTracks(pl.id);
    if (localTracks.length) {
      void player.playQueue(localTracks, 0);
      return;
    }
    openPlaylist(pl);
    return;
  }
  const cacheKey = getPlaylistCacheKey(pl);
  const snap = await readPlaylistSnapshot(cacheKey).catch(() => null);
  if (snap?.songs.length) {
    void player.playQueue(snap.songs, 0);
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
      void player.playQueue(res.songs, 0);
      return;
    }
  } catch {
    // fallback to detail route
  }
  openPlaylist(pl);
}

function openCreateModal(ev?: MouseEvent) {
  if (createPopoverOpen.value) {
    createPopoverOpen.value = false;
    return;
  }
  const el = ev?.currentTarget as HTMLElement | null;
  if (el) {
    const r = el.getBoundingClientRect();
    createAnchorRect.value = { top: r.top, left: r.left, right: r.right, bottom: r.bottom, width: r.width, height: r.height };
  } else {
    createAnchorRect.value = null;
  }
  createPopoverOpen.value = true;
}

function openManageModal(pl: PlaylistSummary) {
  confirmingDelete.value = false;
  managingPlaylist.value = pl;
}

function openEditFromManage() {
  const pl = managingPlaylist.value;
  if (!pl) return;
  managingPlaylist.value = null;
  editingPlaylist.value = pl;
  editorName.value = pl.name;
  editorIntro.value = pl.description || '';
  editorOpen.value = true;
}

async function submitEditor() {
  const cleanName = editorName.value.trim();
  if (!cleanName || editorSubmitting.value || !editingPlaylist.value) return;
  editorSubmitting.value = true;
  try {
    const target = editingPlaylist.value;
    await playlistsStore.updatePlaylist({
      listId: target.listId || target.id,
      name: cleanName,
      intro: editorIntro.value.trim(),
      totalVer: target.totalVer,
    });
    ui.showToast(t('playlist.updatedToast'));
    editorOpen.value = false;
  } catch (e: any) {
    ui.showToast(e?.message || t('playlist.actionFailed'), 3000);
  } finally {
    editorSubmitting.value = false;
  }
}

async function confirmDeletePlaylist() {
  const pl = managingPlaylist.value;
  if (!pl || deleting.value) return;
  deleting.value = true;
  try {
    await playlistsStore.deletePlaylist(pl);
    const toastKey = pl.isOwner === false ? 'playlist.uncollectedToast' : 'playlist.deletedToast';
    ui.showToast(t(toastKey, { name: pl.name }));
    managingPlaylist.value = null;
    confirmingDelete.value = false;
  } catch (e: any) {
    ui.showToast(e?.message || t('playlist.actionFailed'), 3000);
  } finally {
    deleting.value = false;
  }
}

onMounted(() => {
  void playlistsStore.fetchPlaylists(true);
  if (activeLibraryTab.value === 'artists') void fetchFollowedArtists(false);
});
watch(() => accounts.activeAccount?.userid, () => {
  artistsLoaded.value = false;
  followedArtists.value = [];
  void playlistsStore.fetchPlaylists(true);
  if (activeLibraryTab.value === 'artists') void fetchFollowedArtists(true);
});
watch(activeLibraryTab, (tab) => {
  if (tab === 'artists') void fetchFollowedArtists(false);
});
watch(
  () => desktop.pageFilterFocusSeq,
  (seq) => {
    if (seq > 0) filterInputRef.value?.focus();
  },
);
</script>

<template>
  <div class="h-full overflow-y-auto dt-scroll px-7 pt-5 pb-28 select-none" data-desktop-library-view>
    <div class="dt-stage-container">
      <!-- Apple Music Frameless Library Header -->
    <header class="dt-page-header">
      <div class="flex items-center gap-3 min-w-0 flex-wrap">
        <div class="flex items-baseline gap-3 min-w-0">
          <h1 class="dt-apple-title">
            {{ t('library.title') }}
          </h1>
          <span
            v-if="accounts.isLoggedIn"
            class="text-[13px] font-medium text-[var(--text-secondary)] tabular-nums"
          >
            {{
              activeLibraryTab === 'artists'
                ? `${followedArtists.length} 位歌手`
                : t('desktop.library.playlistCount', { count: playlistsStore.playlists.length })
            }}
          </span>
        </div>

        <DesktopSegmentedGlider
          v-if="accounts.isLoggedIn"
          :model-value="activeLibraryTab"
          :options="[
            { id: 'playlists', label: '歌单' },
            { id: 'artists', label: '关注的歌手' },
          ]"
          data-desktop-library-tab
          @update:model-value="(val) => (activeLibraryTab = val === 'artists' ? 'artists' : 'playlists')"
        />
      </div>

      <div class="flex items-center gap-2 shrink-0">
        <div
          v-if="accounts.isLoggedIn"
          class="h-8.5 w-[210px] px-3 rounded-lg bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] focus-within:border-[var(--accent)] flex items-center gap-2 transition-colors"
        >
          <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
          <input
            ref="filterInputRef"
            v-model="filterText"
            type="text"
            :placeholder="t('desktop.library.filterPlaceholder')"
            class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[12.5px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
          />
          <button
            v-if="filterText"
            type="button"
            class="w-4 h-4 rounded-full bg-transparent border-0 text-[var(--text-tertiary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
            @click="filterText = ''"
          >
            <Icon :icon="iconX" class="w-3 h-3" />
          </button>
        </div>

        <button
          v-if="accounts.isLoggedIn && activeLibraryTab === 'artists'"
          type="button"
          class="dt-ghost-btn !h-8.5 !px-3.5 !rounded-lg !text-[12.5px] cursor-pointer"
          :disabled="loadingArtists"
          @click="fetchFollowedArtists(true)"
        >
          <Icon :icon="iconRefresh" class="w-3.5 h-3.5" :class="loadingArtists ? 'animate-spin' : ''" />
          <span>刷新列表</span>
        </button>

        <button
          v-else-if="accounts.isLoggedIn"
          type="button"
          class="dt-spring-press h-8.5 px-3.5 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] hover:opacity-92 text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
          data-library-new-playlist-btn
          @mousedown.stop
          @click="openCreateModal($event)"
        >
          <Icon :icon="iconPlus" class="w-4 h-4" />
          <span>{{ t('playlist.newBtn') }}</span>
        </button>

        <button
          v-else
          type="button"
          class="dt-spring-press h-8.5 px-4 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] hover:opacity-92 text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
          @click="ui.loginModalOpen = true"
        >
          <Icon :icon="iconUser" class="w-3.5 h-3.5" />
          <span>{{ t('home.loginNow') }}</span>
        </button>
      </div>
    </header>

    <!-- Logged-Out Empty State (still allows creating & browsing local custom playlists!) -->
    <DesktopEmptyState
      v-if="!accounts.isLoggedIn && !filteredCreated.length"
      class="mt-10"
      :icon="iconUser"
      :title="t('desktop.library.loginTitle')"
      :description="t('library.loginPrompt')"
    >
      <template #actions>
        <div class="flex items-center justify-center gap-2.5">
          <button
            type="button"
            class="dt-spring-press h-9 px-6 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-semibold cursor-pointer shadow-xs"
            @click="ui.loginModalOpen = true"
          >
            {{ t('home.loginNow') }}
          </button>
          <button
            type="button"
            class="dt-spring-press h-9 px-5 rounded-full border border-[var(--hairline)] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold cursor-pointer"
            @mousedown.stop
            @click="openCreateModal($event)"
          >
            + 新建本地全源歌单
          </button>
        </div>
      </template>
    </DesktopEmptyState>

    <template v-else-if="activeLibraryTab === 'artists'">
      <section class="mt-7" data-desktop-library-followed-artists>
        <div
          v-if="loadingArtists && !followedArtists.length"
          class="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 xl:grid-cols-6 gap-5"
        >
          <div v-for="i in 6" :key="i" class="flex flex-col items-center gap-2.5 p-4 rounded-[18px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-hairline)]">
            <div class="w-24 h-24 rounded-full dt-skeleton-shimmer" />
            <div class="h-3.5 w-20 rounded dt-skeleton-shimmer" />
          </div>
        </div>

        <div
          v-else-if="artistsError && !followedArtists.length"
          class="dt-liquid-card rounded-[16px] px-5 py-10 text-center space-y-3"
        >
          <div class="text-[13.5px] text-[var(--text-secondary)]">{{ artistsError }}</div>
          <button
            type="button"
            class="dt-spring-press h-8.5 px-4 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold cursor-pointer"
            @click="fetchFollowedArtists(true)"
          >
            重新加载
          </button>
        </div>

        <DesktopEmptyState
          v-else-if="!filteredFollowedArtists.length"
          class="mt-6"
          :icon="iconUserHeart"
          :title="filterText ? '未找到匹配的已关注歌手' : '还没有关注的歌手'"
          :description="filterText ? '请尝试更换关键词检索' : '在任意歌手主页点击「关注」，即可在此统一浏览并快速跳转。'"
        />

        <div
          v-else
          class="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 xl:grid-cols-6 gap-4"
        >
          <div
            v-for="artist in filteredFollowedArtists"
            :key="artist.id"
            class="group/artist rounded-[20px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-hairline)] hover:border-[var(--accent)]/40 p-4 flex flex-col items-center text-center transition-colors"
            data-desktop-followed-artist-card
          >
            <button
              type="button"
              class="w-full bg-transparent border-0 p-0 flex flex-col items-center cursor-pointer"
              @click="openArtistDetail(artist)"
            >
              <div class="w-24 h-24 rounded-full overflow-hidden bg-[var(--bg-subtle)] shadow-sm">
                <img
                  v-if="artist.avatar"
                  :src="artist.avatar"
                  :alt="artist.name"
                  class="w-full h-full object-cover transition-transform duration-300 group-hover/artist:scale-105"
                  loading="lazy"
                />
                <div v-else class="w-full h-full flex items-center justify-center text-[var(--text-tertiary)]">
                  <Icon :icon="iconUserHeart" class="w-9 h-9" />
                </div>
              </div>
              <div class="mt-3 text-[14px] font-semibold text-[var(--text-primary)] truncate w-full">
                {{ artist.name }}
              </div>
              <div
                v-if="formatArtistFans(artist.fansCount)"
                class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 tabular-nums truncate w-full"
              >
                {{ formatArtistFans(artist.fansCount) }}
              </div>
            </button>

            <button
              type="button"
              class="mt-3 h-7 px-3 rounded-full bg-[var(--bg-subtle)] hover:bg-[#ff3b30]/12 hover:text-[#ff3b30] text-[11.5px] font-semibold text-[var(--text-secondary)] border-0 inline-flex items-center gap-1 cursor-pointer transition-colors disabled:opacity-50"
              :disabled="Boolean(unfollowingArtistIds[artist.id])"
              @click.stop="handleUnfollowArtist(artist)"
            >
              <Icon :icon="iconUserCheck" class="w-3.5 h-3.5" />
              <span>{{ unfollowingArtistIds[artist.id] ? '处理中…' : '已关注' }}</span>
            </button>
          </div>
        </div>
      </section>
    </template>

    <template v-else>
      <!-- Created Playlists 5-6 Column Grid -->
      <section class="mt-7" data-desktop-library-created>
        <div class="flex items-center justify-between mb-3.5">
          <h2 class="text-[17px] font-bold tracking-tight text-[var(--text-primary)] m-0">
            {{ t('playlist.createdSection') }}
            <span class="text-[12.5px] font-medium text-[var(--text-tertiary)] ml-1.5 tabular-nums">
              {{ filteredCreated.length }}
            </span>
          </h2>
        </div>

        <div
          v-if="playlistsStore.loading && !playlistsStore.playlists.length"
          class="dt-cover-grid"
        >
          <div v-for="i in 6" :key="i" class="space-y-2">
            <div class="aspect-square rounded-[18px] dt-skeleton-shimmer" />
            <div class="h-3.5 w-3/4 rounded dt-skeleton-shimmer" />
          </div>
        </div>

        <div
          v-else-if="filteredCreated.length"
          class="dt-cover-grid"
        >
          <div v-for="pl in filteredCreated" :key="pl.id" class="relative group/card">
            <DesktopCoverCard
              :title="pl.name"
              :subtitle="t('common.totalSongs', { count: pl.trackCount })"
              :playlist-key="getPlaylistCacheKey(pl)"
              :cover-url="pl.coverUrl"
              :badge="pl.isLocalCustom ? '本地全源' : pl.isPrivate ? t('playlist.privateBadge') : ''"
              @open="openPlaylist(pl)"
              @play="quickPlayPlaylist(pl)"
            />
            <button
              type="button"
              class="absolute top-2 right-2 w-7 h-7 rounded-full bg-black/58 backdrop-blur-md border border-white/15 text-white flex items-center justify-center opacity-0 group-hover/card:opacity-100 hover:bg-black/78 transition-opacity cursor-pointer"
              :title="t('desktop.library.managePlaylist')"
              @click.stop="openManageModal(pl)"
            >
              <Icon :icon="iconDots" class="w-4 h-4" />
            </button>
          </div>
        </div>

        <div
          v-else
          class="dt-liquid-card rounded-[16px] px-5 py-8 text-center text-[13px] text-[var(--text-secondary)]"
        >
          {{ filterText ? t('playlist.notFound', { query: filterText }) : t('playlist.createTitle') }}
        </div>
      </section>

      <!-- Collected Playlists Adaptive Cover Grid -->
      <section v-if="filteredCollected.length" class="mt-8" data-desktop-library-collected>
        <div class="flex items-center justify-between mb-3.5">
          <h2 class="text-[17px] font-bold tracking-tight text-[var(--text-primary)] m-0">
            {{ t('playlist.collectedSection') }}
            <span class="text-[12.5px] font-medium text-[var(--text-tertiary)] ml-1.5 tabular-nums">
              {{ filteredCollected.length }}
            </span>
          </h2>
        </div>

        <div class="dt-cover-grid">
          <div v-for="pl in filteredCollected" :key="pl.id" class="relative group/card">
            <DesktopCoverCard
              :title="pl.name"
              :subtitle="t('common.totalSongs', { count: pl.trackCount })"
              :playlist-key="getPlaylistCacheKey(pl)"
              :cover-url="pl.coverUrl"
              @open="openPlaylist(pl)"
              @play="quickPlayPlaylist(pl)"
            />
            <button
              type="button"
              class="absolute top-2 right-2 w-7 h-7 rounded-full bg-black/58 backdrop-blur-md border border-white/15 text-white flex items-center justify-center opacity-0 group-hover/card:opacity-100 hover:bg-black/78 transition-opacity cursor-pointer"
              :title="t('desktop.library.managePlaylist')"
              @click.stop="openManageModal(pl)"
            >
              <Icon :icon="iconDots" class="w-4 h-4" />
            </button>
          </div>
        </div>
      </section>
    </template>

    <!-- Non-Blocking macOS Anchored Create Playlist Popover (Zero page blur, zero dock overlap!) -->
    <DesktopCreatePlaylistPopover
      :open="createPopoverOpen"
      :anchor-rect="createAnchorRect"
      align="right"
      @close="createPopoverOpen = false"
    />

    <!-- Desktop Teleported Edit Playlist Modal -->
    <Teleport to="body">
    <Transition name="lg-modal" appear>
      <div
        v-if="editorOpen"
        class="fixed inset-0 z-[136] flex items-center justify-center p-6 lg-scrim"
        @click="!editorSubmitting && (editorOpen = false)"
      >
        <div
          class="dt-popover w-full max-w-[420px] rounded-[22px] p-5 space-y-4"
          @click.stop
        >
          <div class="flex items-center justify-between pb-2.5 border-b border-[var(--hairline)]">
            <h3 class="text-[16px] font-bold text-[var(--text-primary)] m-0">
              {{ t('playlist.editTitle') }}
            </h3>
            <button
              type="button"
              class="w-7 h-7 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
              @click="!editorSubmitting && (editorOpen = false)"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </div>

          <form class="space-y-3.5" @submit.prevent="submitEditor">
            <input
              v-model="editorName"
              type="text"
              maxlength="40"
              :placeholder="t('playlist.namePlaceholder')"
              class="w-full h-10 px-3.5 rounded-[12px] bg-[var(--bg-subtle)] text-[13.5px] text-[var(--text-primary)] border border-[var(--hairline)] focus:border-[var(--accent)] outline-none"
            />

            <textarea
              v-model="editorIntro"
              rows="3"
              maxlength="200"
              :placeholder="t('playlist.introPlaceholder')"
              class="w-full p-3 rounded-[12px] bg-[var(--bg-subtle)] text-[13px] text-[var(--text-primary)] border border-[var(--hairline)] focus:border-[var(--accent)] outline-none resize-none"
            />

            <div class="flex justify-end gap-2 pt-1">
              <button
                type="button"
                class="h-9 px-4 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold border-0 cursor-pointer"
                :disabled="editorSubmitting"
                @click="editorOpen = false"
              >
                {{ t('common.cancel') }}
              </button>
              <button
                type="submit"
                class="h-9 px-5 rounded-full bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-semibold border-0 cursor-pointer disabled:opacity-45"
                :disabled="editorSubmitting || !editorName.trim()"
              >
                {{ editorSubmitting ? t('common.loading') : t('playlist.saveConfirm') }}
              </button>
            </div>
          </form>
        </div>
      </div>
    </Transition>
    </Teleport>

    <!-- Desktop Teleported Manage Playlist Modal -->
    <Teleport to="body">
    <Transition name="lg-modal" appear>
      <div
        v-if="managingPlaylist"
        class="fixed inset-0 z-[136] flex items-center justify-center p-6 lg-scrim"
        @click="!deleting && (managingPlaylist = null)"
      >
        <div class="dt-popover w-full max-w-[380px] rounded-[22px] p-5 space-y-4" @click.stop>
          <div class="flex items-center gap-3 pb-3 border-b border-[var(--hairline)]">
            <div class="w-11 h-11 rounded-[10px] overflow-hidden shrink-0 border border-[var(--hairline)]">
              <PlaylistCover
                :playlist-key="getPlaylistCacheKey(managingPlaylist)"
                :cover-url="managingPlaylist.coverUrl"
                :alt="managingPlaylist.name"
              />
            </div>
            <div class="min-w-0 flex-1">
              <div class="text-[14.5px] font-bold text-[var(--text-primary)] truncate">{{ managingPlaylist.name }}</div>
              <div class="text-[11.5px] text-[var(--text-secondary)] tabular-nums">
                {{ t('common.totalSongs', { count: managingPlaylist.trackCount }) }}
              </div>
            </div>
            <button
              type="button"
              class="w-7 h-7 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] cursor-pointer"
              @click="!deleting && (managingPlaylist = null)"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </div>

          <div v-if="!confirmingDelete" class="space-y-1.5">
            <button
              v-if="managingPlaylist.isOwner !== false"
              type="button"
              class="w-full h-10 px-3.5 rounded-[12px] bg-[var(--bg-card)] hover:bg-[var(--dt-hover-row)] border border-[var(--hairline)] flex items-center justify-between text-[13.5px] font-medium text-[var(--text-primary)] cursor-pointer transition-colors"
              @click="openEditFromManage"
            >
              <span>{{ t('playlist.renameBtn') }}</span>
              <Icon :icon="iconEdit" class="w-4 h-4 text-[var(--text-secondary)]" />
            </button>
            <button
              type="button"
              class="w-full h-10 px-3.5 rounded-[12px] bg-[var(--bg-card)] hover:bg-[#ff3b30]/10 border border-[var(--hairline)] flex items-center justify-between text-[13.5px] font-semibold text-[#ff3b30] cursor-pointer transition-colors"
              @click="confirmingDelete = true"
            >
              <span>{{ managingPlaylist.isOwner === false ? t('playlist.uncollectBtn') : t('playlist.deleteBtn') }}</span>
              <Icon :icon="iconTrash" class="w-4 h-4" />
            </button>
          </div>

          <div v-else class="space-y-3">
            <p class="text-[13px] text-[var(--text-primary)] leading-relaxed m-0">
              {{
                managingPlaylist.isOwner === false
                  ? t('playlist.uncollectConfirm', { name: managingPlaylist.name })
                  : t('playlist.deleteConfirm', { name: managingPlaylist.name })
              }}
            </p>
            <div class="flex justify-end gap-2">
              <button
                type="button"
                class="h-9 px-4 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold border-0 cursor-pointer"
                :disabled="deleting"
                @click="confirmingDelete = false"
              >
                {{ t('common.cancel') }}
              </button>
              <button
                type="button"
                class="h-9 px-4 rounded-full bg-[#ff3b30] text-white text-[13px] font-semibold border-0 cursor-pointer disabled:opacity-50"
                :disabled="deleting"
                @click="confirmDeletePlaylist"
              >
                {{
                  deleting
                    ? t('common.loading')
                    : managingPlaylist.isOwner === false
                      ? t('playlist.uncollectBtn')
                      : t('playlist.deleteBtn')
                }}
              </button>
            </div>
          </div>
        </div>
      </div>
    </Transition>
    </Teleport>
    </div>
  </div>
</template>
