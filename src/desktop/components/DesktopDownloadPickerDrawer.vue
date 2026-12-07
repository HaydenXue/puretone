<script setup lang="ts">
import { computed, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconSearch from '@iconify/icons-tabler/search';
import iconCheck from '@iconify/icons-tabler/check';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlaylist from '@iconify/icons-tabler/playlist';
import iconDownload from '@iconify/icons-tabler/download';
import iconPlayerPause from '@iconify/icons-tabler/player-pause';
import type { PlaylistSummary, Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { getPlaylistCacheKey } from '@/services/playback/playlistCoverResolver';
import { readPlaylistSnapshot } from '@/services/playback/playlistSnapshotCache';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useI18n } from '@/i18n';
import DesktopSegmentedGlider from './DesktopSegmentedGlider.vue';
import { useDesktopDownloadStore } from '../desktopDownloadStore';

const props = defineProps<{
  open: boolean;
  initialSource?: 'playlists' | 'queue';
}>();

const emit = defineEmits<{
  (e: 'close'): void;
}>();

const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const downloads = useDesktopDownloadStore();
const { t } = useI18n();

type PickerSource = 'playlists' | 'queue';

const sourceMode = ref<PickerSource>('playlists');
const selectedPlaylistId = ref<string>('');
const playlistSongs = ref<Song[]>([]);
const loadingTracks = ref(false);
const searchQuery = ref('');
const selectedKeys = ref<Set<string>>(new Set());

const sourceOptions = computed(() => [
  { id: 'playlists', label: t('desktop.downloads.pickerMyPlaylists') },
  { id: 'queue', label: `${t('desktop.downloads.pickerQueue')} (${player.queue.length})` },
]);

const activePlaylist = computed<PlaylistSummary | null>(
  () => playlistsStore.playlists.find((p) => p.id === selectedPlaylistId.value) || null,
);

function songKey(song: Song, idx: number): string {
  return (song.hash || song.id || `idx_${idx}`).toLowerCase();
}

const rawSongs = computed<Song[]>(() =>
  sourceMode.value === 'queue' ? player.queue : playlistSongs.value,
);

const filteredSongs = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  return rawSongs.value
    .map((song, idx) => ({ song, key: songKey(song, idx) }))
    .filter(({ song }) => {
      if (!q) return true;
      return (
        song.title.toLowerCase().includes(q) ||
        song.artist.toLowerCase().includes(q) ||
        song.album.toLowerCase().includes(q)
      );
    });
});

const selectedSummary = computed(() => {
  const chosen: Song[] = [];
  let skippedDone = 0;
  for (let i = 0; i < rawSongs.value.length; i += 1) {
    const s = rawSongs.value[i];
    if (!selectedKeys.value.has(songKey(s, i))) continue;
    chosen.push(s);
    if (downloads.skipExisting && downloads.isSongAlreadyDownloaded(s)) {
      skippedDone += 1;
    }
  }
  return {
    chosen,
    total: chosen.length,
    skippedDone,
    actual: Math.max(0, chosen.length - skippedDone),
  };
});

async function loadPlaylistTracks(pl: PlaylistSummary) {
  selectedPlaylistId.value = pl.id;
  selectedKeys.value = new Set();
  loadingTracks.value = true;
  try {
    const cacheKey = getPlaylistCacheKey(pl);
    const snap = await readPlaylistSnapshot(cacheKey).catch(() => null);
    if (snap?.songs?.length) {
      playlistSongs.value = snap.songs;
      loadingTracks.value = false;
      return;
    }
    const res = await kugouApi.getPlaylistTracksPaged({
      globalCollectionId: pl.globalCollectionId || pl.id,
      listId: pl.listId,
      page: 1,
      pagesize: 200,
    });
    playlistSongs.value = res.songs || [];
  } catch {
    playlistSongs.value = [];
  } finally {
    loadingTracks.value = false;
  }
}

function toggleSelectKey(key: string) {
  const next = new Set(selectedKeys.value);
  if (next.has(key)) next.delete(key);
  else next.add(key);
  selectedKeys.value = next;
}

function selectAllVisible() {
  const next = new Set(selectedKeys.value);
  for (const item of filteredSongs.value) {
    next.add(item.key);
  }
  selectedKeys.value = next;
}

function clearSelection() {
  selectedKeys.value = new Set();
}

async function submitEnqueue(startPaused: boolean) {
  const list = selectedSummary.value.chosen;
  if (!list.length) return;
  const subfolder =
    sourceMode.value === 'playlists' && downloads.playlistSubfolder && activePlaylist.value
      ? activePlaylist.value.name
      : undefined;
  await downloads.enqueueSongs(list, {
    subfolder,
    startPaused,
    skipExisting: downloads.skipExisting,
  });
  emit('close');
}

watch(
  () => props.open,
  async (isOpen) => {
    if (!isOpen) return;
    searchQuery.value = '';
    selectedKeys.value = new Set();
    sourceMode.value = props.initialSource || (playlistsStore.playlists.length ? 'playlists' : 'queue');
    if (sourceMode.value === 'playlists') {
      if (!playlistsStore.playlists.length) {
        await playlistsStore.fetchPlaylists(false).catch(() => {});
      }
      if (playlistsStore.playlists.length) {
        const target =
          playlistsStore.playlists.find((p) => p.id === selectedPlaylistId.value) || playlistsStore.playlists[0];
        void loadPlaylistTracks(target);
      }
    }
  },
);

watch(sourceMode, (mode) => {
  selectedKeys.value = new Set();
  searchQuery.value = '';
  if (mode === 'playlists' && !playlistSongs.value.length && playlistsStore.playlists.length) {
    void loadPlaylistTracks(playlistsStore.playlists[0]);
  }
});

function onDrawerKeydown(e: KeyboardEvent) {
  if (e.key === 'Escape' && props.open) {
    e.preventDefault();
    emit('close');
  }
}

watch(
  () => props.open,
  (isOpen) => {
    if (typeof window === 'undefined') return;
    if (isOpen) window.addEventListener('keydown', onDrawerKeydown);
    else window.removeEventListener('keydown', onDrawerKeydown);
  },
  { immediate: true },
);

onUnmounted(() => {
  if (typeof window !== 'undefined') {
    window.removeEventListener('keydown', onDrawerKeydown);
  }
});
</script>

<template>
  <Teleport to="body">
    <Transition name="dt-popover">
      <div
        v-if="open"
        class="fixed inset-0 z-[130] bg-black/38 backdrop-blur-xs flex justify-end select-none"
        data-download-picker-drawer
        @mousedown.self="emit('close')"
      >
        <aside
          class="dt-popover w-[min(480px,92vw)] h-full rounded-l-[16px] border-l border-[var(--dt-panel-border)] flex flex-col overflow-hidden"
        >
          <!-- Drawer Header -->
          <header class="px-5 py-4 border-b border-[var(--dt-hairline)] flex items-center justify-between gap-3 shrink-0">
            <div>
              <h2 class="text-[16px] font-bold text-[var(--text-primary)] m-0">
                {{ t('desktop.downloads.pickerTitle') }}
              </h2>
              <p class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 mb-0">
                {{ t('desktop.downloads.pickerSubtitle') }}
              </p>
            </div>
            <button
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              @click="emit('close')"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </header>

          <!-- Source Switch + Playlist Selector + Search -->
          <div class="px-5 py-3 space-y-2.5 border-b border-[var(--dt-hairline)] shrink-0">
            <DesktopSegmentedGlider
              :model-value="sourceMode"
              :options="sourceOptions"
              :full-width="true"
              @update:model-value="(v) => (sourceMode = v as PickerSource)"
            />

            <!-- Playlist horizontal chips when in playlists mode -->
            <div v-if="sourceMode === 'playlists' && playlistsStore.playlists.length" class="flex items-center gap-1.5 overflow-x-auto dt-no-scrollbar pb-0.5">
              <button
                v-for="pl in playlistsStore.playlists"
                :key="pl.id"
                type="button"
                class="h-7 px-3 rounded-full border text-[11.5px] font-medium whitespace-nowrap cursor-pointer transition-colors shrink-0"
                :class="
                  selectedPlaylistId === pl.id
                    ? 'bg-[var(--accent)] text-[var(--accent-fg)] border-transparent font-semibold'
                    : 'bg-[var(--dt-glass-pill-bg)] border-[var(--dt-hairline)] text-[var(--text-secondary)] hover:text-[var(--text-primary)]'
                "
                @click="loadPlaylistTracks(pl)"
              >
                {{ pl.name }}
              </button>
            </div>

            <!-- Search + Select All Controls -->
            <div class="flex items-center gap-2">
              <div class="flex-1 h-8.5 px-3 rounded-full bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-panel-border)] focus-within:border-[var(--accent)] flex items-center gap-2">
                <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
                <input
                  v-model="searchQuery"
                  type="text"
                  :placeholder="t('playlist.searchPlaceholder')"
                  class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[12px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
                />
              </div>
              <button
                type="button"
                class="h-8 px-3 rounded-full border-0 bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] text-[11.5px] font-medium text-[var(--text-primary)] cursor-pointer shrink-0"
                @click="selectedKeys.size === filteredSongs.length && filteredSongs.length > 0 ? clearSelection() : selectAllVisible()"
              >
                {{ selectedKeys.size === filteredSongs.length && filteredSongs.length > 0 ? t('common.clear') : t('desktop.downloads.selectAll') }}
              </button>
            </div>

            <!-- Two Native Apple Switches: Playlist Subfolder + Skip Downloaded -->
            <div class="flex flex-wrap items-center justify-between gap-3 pt-0.5">
              <label v-if="sourceMode === 'playlists'" class="inline-flex items-center gap-2 text-[11.5px] text-[var(--text-secondary)] cursor-pointer">
                <span>{{ t('desktop.downloads.optPlaylistSubfolder') }}</span>
                <button
                  type="button"
                  role="switch"
                  :aria-checked="downloads.playlistSubfolder"
                  class="dt-switch scale-[0.8]"
                  :class="downloads.playlistSubfolder ? 'is-on' : ''"
                  @click="downloads.setPlaylistSubfolder(!downloads.playlistSubfolder)"
                >
                  <span class="dt-switch-thumb" />
                </button>
              </label>

              <label class="inline-flex items-center gap-2 text-[11.5px] text-[var(--text-secondary)] cursor-pointer">
                <span>{{ t('desktop.downloads.optSkipExisting') }}</span>
                <button
                  type="button"
                  role="switch"
                  :aria-checked="downloads.skipExisting"
                  class="dt-switch scale-[0.8]"
                  :class="downloads.skipExisting ? 'is-on' : ''"
                  @click="downloads.setSkipExisting(!downloads.skipExisting)"
                >
                  <span class="dt-switch-thumb" />
                </button>
              </label>
            </div>
          </div>

          <!-- Selectable Songs List (Clicking Row ONLY Toggles Checkmark!) -->
          <div class="flex-1 min-h-0 overflow-y-auto dt-scroll p-3 space-y-1">
            <div v-if="loadingTracks" class="space-y-2 p-2">
              <div v-for="i in 6" :key="i" class="h-12 rounded-[10px] dt-skeleton-shimmer" />
            </div>

            <div
              v-else-if="!filteredSongs.length"
              class="py-16 text-center text-[12.5px] text-[var(--text-secondary)] space-y-2"
            >
              <Icon :icon="iconPlaylist" class="w-8 h-8 mx-auto opacity-45" />
              <p class="m-0">{{ t('desktop.downloads.pickerEmpty') }}</p>
            </div>

            <button
              v-for="item in filteredSongs"
              :key="item.key"
              type="button"
              class="w-full px-2.5 py-2 rounded-[10px] border-0 flex items-center gap-2.5 text-left cursor-pointer transition-colors"
              :class="
                selectedKeys.has(item.key)
                  ? 'bg-[var(--dt-selected-row)]'
                  : 'bg-transparent hover:bg-[var(--dt-hover-row)]'
              "
              @click="toggleSelectKey(item.key)"
            >
              <span
                class="w-5 h-5 rounded-full border flex items-center justify-center shrink-0 transition-colors"
                :class="
                  selectedKeys.has(item.key)
                    ? 'bg-[var(--accent)] border-transparent text-[var(--accent-fg)]'
                    : 'border-[var(--dt-panel-border)] bg-transparent'
                "
              >
                <Icon v-if="selectedKeys.has(item.key)" :icon="iconCheck" class="w-3 h-3" />
              </span>

              <div class="w-9 h-9 rounded-[8px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 flex items-center justify-center">
                <img v-if="item.song.coverUrl" :src="item.song.coverUrl" alt="" loading="lazy" class="w-full h-full object-cover" />
                <Icon v-else :icon="iconMusic" class="w-4 h-4 text-[var(--text-tertiary)]" />
              </div>

              <div class="flex-1 min-w-0">
                <div class="text-[13px] font-medium text-[var(--text-primary)] truncate">{{ item.song.title }}</div>
                <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ item.song.artist }}</div>
              </div>

              <span
                v-if="downloads.isSongAlreadyDownloaded(item.song)"
                class="px-2 py-0.5 rounded-full text-[10px] font-semibold bg-emerald-500/14 text-emerald-500 shrink-0"
              >
                {{ t('desktop.downloads.alreadyDoneBadge') }}
              </span>
            </button>
          </div>

          <!-- Sticky Summary & Dual Enqueue Actions -->
          <footer class="px-5 py-3.5 border-t border-[var(--dt-hairline)] space-y-2.5 shrink-0">
            <div class="text-[12px] text-[var(--text-secondary)] tabular-nums" data-picker-selection-summary>
              {{
                t('desktop.downloads.pickerSummary', {
                  selected: selectedSummary.total,
                  skipped: selectedSummary.skippedDone,
                  actual: selectedSummary.actual,
                })
              }}
            </div>
            <div class="flex items-center justify-end gap-2">
              <button
                type="button"
                :disabled="selectedSummary.actual === 0"
                class="h-9 px-3.5 rounded-full border border-[var(--dt-panel-border)] bg-transparent hover:bg-[var(--dt-hover-row)] text-[12px] font-semibold text-[var(--text-primary)] inline-flex items-center gap-1.5 cursor-pointer disabled:opacity-40"
                @click="submitEnqueue(true)"
              >
                <Icon :icon="iconPlayerPause" class="w-3.5 h-3.5" />
                <span>{{ t('desktop.downloads.addPausedBtn') }}</span>
              </button>
              <button
                type="button"
                :disabled="selectedSummary.actual === 0"
                class="dt-spring-press h-9 px-4.5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer disabled:opacity-40"
                @click="submitEnqueue(false)"
              >
                <Icon :icon="iconDownload" class="w-3.5 h-3.5" />
                <span>{{ t('desktop.downloads.startDownloadBtn', { count: selectedSummary.actual }) }}</span>
              </button>
            </div>
          </footer>
        </aside>
      </div>
    </Transition>
  </Teleport>
</template>
