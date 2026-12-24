<script setup lang="ts">
import { computed, defineAsyncComponent, onMounted, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import iconDisc from '@iconify/icons-tabler/disc';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconPlaylistAdd from '@iconify/icons-tabler/playlist-add';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconSearch from '@iconify/icons-tabler/search';
import iconX from '@iconify/icons-tabler/x';
import type { AlbumDetail, Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { navigateToArtistRef } from '@/services/playback/artistNavigation';
import {
  buildCoverAuraGradient,
  extractPaletteFromCoverUrl,
} from '@/services/playback/coverPalette';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { isDesktopUiMode } from '@/platform/runtime';
import SongRow from '@/components/SongRow.vue';
const DesktopPlaylistHero = defineAsyncComponent(() => import('@/desktop/DesktopPlaylistHero.vue'));
const DesktopSongTable = defineAsyncComponent(() => import('@/desktop/DesktopSongTable.vue'));

const route = useRoute();
const router = useRouter();
const accounts = useAccountsStore();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const ui = useUiStore();
const { t } = useI18n();
const isDesktop = computed(() => isDesktopUiMode());
const collectBusy = ref(false);

const albumId = computed(() => decodeURIComponent(String(route.params.id || '')));
const fallbackName = computed(() => String(route.query.name || ''));
const fallbackCover = computed(() => String(route.query.cover || ''));
const fallbackArtist = computed(() => String(route.query.artist || ''));
const fallbackArtistId = computed(() => String(route.query.artistId || ''));

const album = ref<AlbumDetail | null>(null);
const loading = ref(true);
const introExpanded = ref(false);
const scrollTop = ref(0);
const searchQuery = ref('');
const coverAuraBg = ref('none');

const displayTitle = computed(() => album.value?.name || fallbackName.value || 'Album');
const displayCover = computed(() => album.value?.coverUrl || fallbackCover.value || '');
const displayArtist = computed(() => album.value?.artist || fallbackArtist.value || '');
const displayArtistId = computed(() => album.value?.artistId || fallbackArtistId.value || '');
const songs = computed(() => album.value?.songs || []);
const collectedAlbumEntry = computed(() =>
  playlistsStore.isCollected(album.value?.globalCollectionId || '', albumId.value),
);

async function toggleCollectAlbum() {
  if (!accounts.isLoggedIn) {
    ui.loginModalOpen = true;
    return;
  }
  if (collectBusy.value || !albumId.value) return;
  echoSystem.haptic('medium');
  collectBusy.value = true;
  try {
    const existing = collectedAlbumEntry.value;
    if (existing) {
      await playlistsStore.deletePlaylist(existing);
      echoSystem.haptic('success');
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
      echoSystem.haptic('success');
      ui.showToast(t('playlist.collectedToast', { name: displayTitle.value }));
    }
  } catch (e: any) {
    ui.showToast(e?.message || t('playlist.actionFailed'), 3000);
  } finally {
    collectBusy.value = false;
  }
}
const filteredSongs = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  if (!q) return songs.value;
  return songs.value.filter(
    (s) => s.title.toLowerCase().includes(q) || s.artist.toLowerCase().includes(q),
  );
});

watch(
  displayCover,
  async (url) => {
    if (!url) {
      coverAuraBg.value = 'none';
      return;
    }
    const pal = await extractPaletteFromCoverUrl(url).catch(() => null);
    coverAuraBg.value = pal ? buildCoverAuraGradient(pal.fluidColors[0] || pal.accentLight, 'rich') : 'none';
  },
  { immediate: true },
);

const compactTitleOpacity = computed(() => Number(Math.max(0, Math.min(1, (scrollTop.value - 200) / 40)).toFixed(3)));
const headerGlassActive = computed(() => scrollTop.value > 180);

function onScroll(e: Event) {
  scrollTop.value = (e.target as HTMLElement)?.scrollTop ?? 0;
}

async function loadAlbum() {
  loading.value = true;
  introExpanded.value = false;
  try {
    album.value = await kugouApi.getAlbumDetail(albumId.value);
  } catch {
    album.value = null;
  } finally {
    loading.value = false;
  }
}

function playAll() {
  if (!songs.value.length) return;
  echoSystem.haptic('medium');
  void player.playQueue(songs.value, 0);
}

function shufflePlay() {
  if (!songs.value.length) return;
  echoSystem.haptic('medium');
  const idx = Math.floor(Math.random() * songs.value.length);
  void player.playQueue(songs.value, idx, 'shuffle');
}

function playSong(song: Song) {
  const idx = songs.value.findIndex((s) => s.id === song.id && s.hash === song.hash);
  void player.playQueue(songs.value, idx >= 0 ? idx : 0);
}

async function openArtist() {
  if (!displayArtist.value) return;
  echoSystem.haptic('light');
  await navigateToArtistRef(
    { id: displayArtistId.value, name: displayArtist.value },
    router,
    ui,
    { resolving: t('artist.resolving'), notFound: t('artist.notFound') },
  );
}

onMounted(() => void loadAlbum());
watch(albumId, () => void loadAlbum());
</script>

<template>
  <div class="h-full flex flex-col relative bg-[var(--bg-canvas)]">
    <header v-if="!isDesktop" class="sticky-bar" :class="{ 'sticky-glass': headerGlassActive }">
      <div class="h-11 px-3 flex items-center justify-between gap-2">
        <button
          type="button"
          class="flex items-center gap-0.5 text-[15.5px] font-medium am-accent-text bg-transparent border-0 p-1 am-tap shrink-0"
          @click="router.back()"
        >
          <Icon :icon="iconChevronLeft" class="w-6 h-6" />
          <span>{{ t('common.back') }}</span>
        </button>
        <span
          class="text-[16px] font-bold truncate flex-1 text-center text-[var(--text-primary)] pointer-events-none"
          :style="{ opacity: compactTitleOpacity }"
        >
          {{ displayTitle }}
        </span>
        <div class="w-14 flex items-center justify-end shrink-0">
          <button
            v-if="songs.length"
            type="button"
            class="w-9 h-9 rounded-full bg-transparent border-0 flex items-center justify-center am-accent-text am-tap"
            :aria-label="t('song.addToPlaylist')"
            @click="ui.openAddToPlaylist(songs)"
          >
            <Icon :icon="iconPlaylistAdd" class="w-5 h-5" />
          </button>
        </div>
      </div>
    </header>

    <div class="flex-1 am-scroll pb-48 relative" @scroll.passive="onScroll">
      <!-- Coda-Inspired Full-Bleed Cover-Tinted Mood Backdrop -->
      <div
        v-if="coverAuraBg !== 'none'"
        class="pointer-events-none absolute inset-x-0 top-0 h-[430px] z-0"
        :style="{ background: coverAuraBg }"
        data-album-cover-aura
      />

      <!-- Apple Music Desktop Left-Cover Hero -->
      <DesktopPlaylistHero
        v-if="isDesktop"
        class="relative z-10"
        :playlist-key="`album_${albumId}`"
        :title="displayTitle"
        :subtitle="[displayArtist, album?.publishDate, album?.language].filter(Boolean).join(' · ')"
        :description="album?.intro"
        :cover-url="displayCover"
        :badge-text="t('album.badge')"
        :track-count="filteredSongs.length"
        @play-all="playAll"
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

      <!-- Apple Music / Coda Album Hero: Centered on Phone, Horizontal Split on Tablet (>= 768px) -->
      <section
        v-else
        class="relative z-10 px-5 md:px-7 pt-[calc(var(--safe-top)+56px)] pb-5 max-w-[1380px] mx-auto w-full space-y-3"
        data-album-hero
      >
        <!-- Coda-Style In-Album Search Pill -->
        <div
          v-if="songs.length > 4"
          class="h-9 rounded-full bg-[var(--bg-subtle)]/85 px-3.5 flex items-center gap-2 border border-[var(--hairline)]"
          data-album-inline-search
        >
          <Icon :icon="iconSearch" class="w-4 h-4 text-[var(--text-secondary)] shrink-0" />
          <input
            v-model="searchQuery"
            type="search"
            placeholder="在专辑中搜索…"
            class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[13.5px] text-[var(--text-primary)] placeholder:text-[var(--text-secondary)]"
          />
          <button
            v-if="searchQuery"
            type="button"
            class="w-4.5 h-4.5 rounded-full bg-[var(--text-tertiary)] text-[var(--bg-canvas)] border-0 flex items-center justify-center shrink-0"
            @click="searchQuery = ''"
          >
            <Icon :icon="iconX" class="w-3 h-3" />
          </button>
        </div>
        <div class="flex flex-col md:flex-row items-center md:items-end text-center md:text-left gap-3.5 md:gap-7">
          <div class="w-[200px] h-[200px] md:w-[196px] md:h-[196px] rounded-[18px] overflow-hidden bg-[var(--bg-subtle)] shadow-2xl flex items-center justify-center shrink-0">
            <img v-if="displayCover" :src="displayCover" :alt="displayTitle" class="w-full h-full object-cover" />
            <Icon v-else :icon="iconDisc" class="w-14 h-14 text-[var(--text-tertiary)]" />
          </div>

          <div class="space-y-2 min-w-0 flex-1 w-full">
            <div class="space-y-1 max-w-full px-2 md:px-0">
              <span class="inline-block px-2 py-0.5 rounded-md bg-[var(--bg-subtle)] text-[10px] font-extrabold am-accent-text tracking-wider">
                {{ t('album.badge') }}
              </span>
              <h1 class="text-[22px] md:text-[28px] font-bold tracking-tight text-[var(--text-primary)] leading-snug m-0">
                {{ displayTitle }}
              </h1>
              <button
                v-if="displayArtist"
                type="button"
                class="inline-flex items-center gap-0.5 bg-transparent border-0 p-0 text-[15px] font-semibold am-accent-text am-tap"
                @click="openArtist"
              >
                <span>{{ displayArtist }}</span>
                <Icon :icon="iconChevronRight" class="w-4 h-4 opacity-70" />
              </button>
              <div class="text-[12px] text-[var(--text-secondary)] tabular-nums">
                <template v-if="album?.publishDate">{{ album.publishDate }}</template>
                <template v-if="album?.language"> · {{ album.language }}</template>
                <template v-if="songs.length"> · {{ t('common.songsCount', { count: songs.length }) }}</template>
              </div>
            </div>

            <!-- Play / Shuffle / Collect Buttons -->
            <div class="w-full max-w-sm md:max-w-[370px] mx-auto md:mx-0 flex items-center gap-2.5 pt-1">
              <button
                type="button"
                class="flex-1 h-11 rounded-[14px] am-accent-bg text-[var(--accent-fg)] text-[14.5px] font-semibold border-0 inline-flex items-center justify-center gap-1.5 shadow-xs am-tap"
                :disabled="!songs.length"
                @click="playAll"
              >
                <Icon :icon="iconPlayerPlayFilled" class="w-4.5 h-4.5" />
                <span>{{ t('common.play') }}</span>
              </button>
              <button
                type="button"
                class="flex-1 h-11 rounded-[14px] bg-[var(--bg-subtle)] am-accent-text text-[14.5px] font-semibold border-0 inline-flex items-center justify-center gap-1.5 am-tap"
                :disabled="!songs.length"
                @click="shufflePlay"
              >
                <Icon :icon="iconArrowsShuffle" class="w-4.5 h-4.5" />
                <span>{{ t('common.shuffle') }}</span>
              </button>
              <button
                type="button"
                class="h-11 w-11 shrink-0 rounded-[14px] bg-[var(--bg-subtle)] border-0 inline-flex items-center justify-center am-tap transition-colors"
                :class="collectedAlbumEntry ? 'am-accent-text' : 'text-[var(--text-secondary)]'"
                :disabled="collectBusy"
                :aria-label="collectedAlbumEntry ? t('playlist.collectedBtn') : t('playlist.collectBtn')"
                data-album-collect-btn
                @click="toggleCollectAlbum"
              >
                <Icon :icon="collectedAlbumEntry ? iconHeartFilled : iconHeart" class="w-5 h-5" />
              </button>
            </div>
          </div>
        </div>

        <!-- Expandable Album Intro -->
        <div
          v-if="album?.intro"
          class="w-full text-left rounded-[18px] bg-[var(--bg-card)] px-4 py-3 shadow-xs space-y-1 cursor-pointer"
          @click="introExpanded = !introExpanded"
        >
          <div class="text-[12px] font-bold text-[var(--text-primary)]">{{ t('album.introTitle') }}</div>
          <p
            class="text-[12.5px] leading-relaxed text-[var(--text-secondary)] m-0"
            :class="{ 'line-clamp-2': !introExpanded }"
          >
            {{ album.intro }}
          </p>
          <div class="text-right text-[11.5px] font-semibold am-accent-text">
            {{ introExpanded ? t('album.collapseIntro') : t('album.expandIntro') }}
          </div>
        </div>
      </section>

      <!-- Tracklist -->
      <section class="relative z-10">
        <div v-if="loading" class="py-12 text-center text-[13.5px] text-[var(--text-secondary)]">
          {{ t('common.loading') }}
        </div>
        <div v-else-if="!filteredSongs.length" class="py-12 text-center text-[13.5px] text-[var(--text-secondary)]">
          {{ t('album.empty') }}
        </div>
        <DesktopSongTable
          v-else-if="isDesktop"
          :songs="filteredSongs"
          :empty-text="t('album.empty')"
          @play="(song) => playSong(song)"
        />
        <div v-else>
          <SongRow
            v-for="(song, idx) in filteredSongs"
            :key="`${song.hash || song.id}-${idx}`"
            :song="song"
            :index="idx"
            :show-cover="false"
            show-index
            @play="playSong(song)"
          />
        </div>
      </section>
    </div>
  </div>
</template>
