<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconSearch from '@iconify/icons-tabler/search';
import iconX from '@iconify/icons-tabler/x';
import type { AlbumDetail, Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { navigateToArtistRef } from '@/services/playback/artistNavigation';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import DesktopPlaylistHero from '../DesktopPlaylistHero.vue';
import DesktopSongTable from '../DesktopSongTable.vue';
import { useDesktopStore } from '../desktopState';

defineOptions({ name: 'DesktopAlbumView' });

const route = useRoute();
const router = useRouter();
const accounts = useAccountsStore();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const ui = useUiStore();
const desktop = useDesktopStore();
const { t } = useI18n();
const collectBusy = ref(false);

const scrollRef = ref<HTMLElement | null>(null);
const filterInputRef = ref<HTMLInputElement | null>(null);
const albumId = computed(() => decodeURIComponent(String(route.params.id || '')));
const fallbackName = computed(() => String(route.query.name || ''));
const fallbackCover = computed(() => String(route.query.cover || ''));
const fallbackArtist = computed(() => String(route.query.artist || ''));
const fallbackArtistId = computed(() => String(route.query.artistId || ''));

const album = ref<AlbumDetail | null>(null);
const dynamicCoverVideoUrl = ref('');
const loading = ref(true);
const filterQuery = ref('');

const displayTitle = computed(() => album.value?.name || fallbackName.value || 'Album');
const displayCover = computed(() => album.value?.coverUrl || fallbackCover.value || '');
const displayArtist = computed(() => album.value?.artist || fallbackArtist.value || '');
const displayArtistId = computed(() => album.value?.artistId || fallbackArtistId.value || '');
const songs = computed<Song[]>(() => album.value?.songs || []);
const collectedAlbumEntry = computed(() =>
  playlistsStore.isCollected(album.value?.globalCollectionId || '', albumId.value),
);

async function toggleCollectAlbum() {
  if (!accounts.isLoggedIn) {
    ui.loginModalOpen = true;
    return;
  }
  if (collectBusy.value || !albumId.value) return;
  collectBusy.value = true;
  try {
    const existing = collectedAlbumEntry.value;
    if (existing) {
      await playlistsStore.deletePlaylist(existing);
      ui.showToast(t('playlist.uncollectedToast', { name: displayTitle.value }));
    } else {
      await playlistsStore.collectPlaylist({
        name: displayTitle.value,
        globalCollectionId: album.value?.globalCollectionId || '',
        createListId: albumId.value,
        source: 2,
        coverUrl: displayCover.value || undefined,
        trackCount: songs.value.length || album.value?.songCount || 0,
        creator: displayArtist.value || undefined,
      });
      ui.showToast(t('playlist.collectedToast', { name: displayTitle.value }));
    }
  } catch (e: any) {
    ui.showToast(e?.message || t('playlist.actionFailed'), 3000);
  } finally {
    collectBusy.value = false;
  }
}

const filteredSongs = computed(() => {
  const kw = filterQuery.value.trim().toLowerCase();
  if (!kw) return songs.value;
  return songs.value.filter(
    (s) => s.title.toLowerCase().includes(kw) || s.artist.toLowerCase().includes(kw),
  );
});

const subtitleMeta = computed(() => {
  const parts: string[] = [];
  if (displayArtist.value) parts.push(displayArtist.value);
  if (album.value?.publishDate) parts.push(album.value.publishDate);
  if (album.value?.language) parts.push(album.value.language);
  return parts.join(' · ');
});

async function loadAlbum() {
  loading.value = true;
  filterQuery.value = '';
  dynamicCoverVideoUrl.value = '';
  try {
    album.value = await kugouApi.getAlbumDetail(albumId.value);
    const firstTrack = album.value?.songs?.[0];
    if (firstTrack?.mixSongId) {
      void kugouApi
        .getAlbumDynamicCover(firstTrack.mixSongId, albumId.value)
        .then((dc) => {
          if (dc?.videoUrl) dynamicCoverVideoUrl.value = dc.videoUrl;
        })
        .catch(() => {});
    }
  } catch {
    album.value = null;
  } finally {
    loading.value = false;
  }
}

function shufflePlay() {
  const list = filteredSongs.value;
  if (!list.length) return;
  const idx = Math.floor(Math.random() * list.length);
  void player.playQueue(list, idx, 'shuffle');
}

async function openArtist() {
  if (!displayArtist.value) return;
  await navigateToArtistRef(
    { id: displayArtistId.value, name: displayArtist.value },
    router,
    ui,
    { resolving: t('artist.resolving'), notFound: t('artist.notFound') },
  );
}

watch(albumId, () => void loadAlbum());
watch(
  () => desktop.pageFilterFocusSeq,
  (seq) => {
    if (seq > 0) filterInputRef.value?.focus();
  },
);
onMounted(() => void loadAlbum());
</script>

<template>
  <div ref="scrollRef" class="h-full overflow-y-auto dt-scroll select-none relative" data-desktop-album-view>
    <div v-if="displayCover" class="absolute inset-x-0 top-0 h-[280px] overflow-hidden pointer-events-none z-0">
      <img :src="displayCover" alt="" class="w-full h-full object-cover scale-125 blur-3xl opacity-[0.14]" />
      <div
        class="absolute inset-0"
        style="background: linear-gradient(180deg, transparent 0%, var(--dt-canvas-solid) 95%);"
      />
    </div>

    <div class="dt-stage-container relative z-10">
      <DesktopPlaylistHero
        :playlist-key="`album-${albumId}`"
        :title="displayTitle"
        :subtitle="subtitleMeta"
        :description="album?.intro || ''"
        :cover-url="displayCover"
        :dynamic-cover-video-url="dynamicCoverVideoUrl"
        badge-text="ALBUM"
        :track-count="filteredSongs.length"
        @play-all="filteredSongs.length && player.playQueue(filteredSongs, 0)"
        @shuffle-all="shufflePlay"
      >
        <template #extra-actions>
          <button
            type="button"
            class="dt-spring-press h-9 px-3.5 rounded-[10px] border-0 bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] text-[13px] font-semibold flex items-center gap-1.5 cursor-pointer transition-colors"
            :class="collectedAlbumEntry ? 'am-accent-text' : 'text-[var(--text-primary)]'"
            :disabled="collectBusy"
            data-album-collect-btn
            @click="toggleCollectAlbum"
          >
            <Icon :icon="collectedAlbumEntry ? iconHeartFilled : iconHeart" class="w-4 h-4" />
            <span>{{ collectedAlbumEntry ? t('playlist.collectedBtn') : t('playlist.collectBtn') }}</span>
          </button>
        </template>
      </DesktopPlaylistHero>

      <div class="px-8 pb-3 flex flex-wrap items-center justify-between gap-3">
        <button
          v-if="displayArtist"
          type="button"
          class="dt-liquid-pill h-8.5 px-3.5 rounded-full text-[12.5px] font-semibold am-accent-text hover:underline cursor-pointer"
          @click="openArtist"
        >
          {{ displayArtist }} →
        </button>

        <div
          class="dt-liquid-pill h-8.5 w-[260px] px-3 rounded-full flex items-center gap-2 focus-within:border-[var(--accent)]"
        >
          <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
          <input
            ref="filterInputRef"
            v-model="filterQuery"
            type="text"
            :placeholder="t('playlist.searchPlaceholder')"
            class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[12px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
          />
          <button
            v-if="filterQuery"
            type="button"
            class="w-4 h-4 rounded-full border-0 bg-transparent text-[var(--text-tertiary)] cursor-pointer"
            @click="filterQuery = ''"
          >
            <Icon :icon="iconX" class="w-3 h-3" />
          </button>
        </div>
      </div>

      <div v-if="loading && !songs.length" class="px-8 space-y-2 pb-28 dt-stage-pad">
        <div v-for="i in 8" :key="i" class="h-[52px] rounded-[12px] dt-skeleton-shimmer" />
      </div>

      <DesktopSongTable
        v-else
        :songs="filteredSongs"
        :scroll-container="scrollRef"
        :empty-text="t('desktop.table.empty')"
        @play="(_, idx) => player.playQueue(filteredSongs, idx)"
      />
    </div>
  </div>
</template>
