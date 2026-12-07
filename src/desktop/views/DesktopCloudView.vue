<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconSearch from '@iconify/icons-tabler/search';
import iconX from '@iconify/icons-tabler/x';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerTrackNext from '@iconify/icons-tabler/player-track-next';
import iconDownload from '@iconify/icons-tabler/download';
import iconTrash from '@iconify/icons-tabler/trash';
import iconMusic from '@iconify/icons-tabler/music';
import type { CloudSongItem } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { formatBytes } from '@/services/update/updateService';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import DesktopEmptyState from '../components/DesktopEmptyState.vue';
import { hydrateCloudSongCovers } from '../desktopCoverHydrator';
import { useDesktopDownloadStore } from '../desktopDownloadStore';

defineOptions({ name: 'DesktopCloudView' });

const accounts = useAccountsStore();
const player = usePlayerStore();
const ui = useUiStore();
const desktopDownloads = useDesktopDownloadStore();
const { t } = useI18n();

const songs = ref<CloudSongItem[]>([]);
const totalCount = ref(0);
const usedBytes = ref(0);
const maxBytes = ref(0);
const loading = ref(false);
const searchQuery = ref('');

let coverAbort = { aborted: false };

const filteredSongs = computed(() => {
  const kw = searchQuery.value.trim().toLowerCase();
  if (!kw) return songs.value;
  return songs.value.filter(
    (s) =>
      s.title.toLowerCase().includes(kw) ||
      s.artist.toLowerCase().includes(kw) ||
      s.album.toLowerCase().includes(kw),
  );
});

const storagePercent = computed(() => {
  if (!maxBytes.value || maxBytes.value <= 0) return 0;
  return Math.max(0, Math.min(100, (usedBytes.value / maxBytes.value) * 100));
});

function patchCloudCover(songKey: string, coverUrl: string) {
  const idx = songs.value.findIndex((s) => (s.hash || s.kvId || s.id).toLowerCase() === songKey);
  if (idx >= 0) {
    songs.value[idx] = {
      ...songs.value[idx],
      coverUrl,
    };
  }
}

async function loadCloudSongs() {
  coverAbort.aborted = true;
  if (!accounts.isLoggedIn) {
    songs.value = [];
    totalCount.value = 0;
    return;
  }
  loading.value = true;
  try {
    const res = await kugouApi.getCloudSongs(1, 100);
    songs.value = res.songs;
    totalCount.value = res.total;
    if (res.usedSizeBytes) usedBytes.value = res.usedSizeBytes;
    if (res.maxSizeBytes) maxBytes.value = res.maxSizeBytes;

    const sig = { aborted: false };
    coverAbort = sig;
    void hydrateCloudSongCovers(songs.value, patchCloudCover, sig);
  } catch {
    ui.showToast(t('playlist.actionFailed'));
  } finally {
    loading.value = false;
  }
}

function playAllCloud() {
  if (!filteredSongs.value.length) return;
  void playCloudItem(filteredSongs.value[0], 0);
}

async function playCloudItem(item: CloudSongItem, idx: number) {
  if (!item.hash) return;
  try {
    const url = await kugouApi.getCloudSongUrl(item.hash, {
      albumAudioId: item.mixSongId,
      name: item.title,
    });
    if (url) {
      void player.playSong({ ...item, resolvedUrl: url });
      return;
    }
  } catch {
    // fallback to standard player resolution
  }
  void player.playQueue(filteredSongs.value, idx);
}

async function deleteCloudItem(item: CloudSongItem) {
  const fid = item.kvId || item.fileId;
  if (!fid) return;
  try {
    const ok = await kugouApi.deleteCloudSongs([fid], item.mixSongId ? [item.mixSongId] : []);
    if (ok) {
      songs.value = songs.value.filter((s) => (s.kvId || s.fileId) !== fid);
      totalCount.value = Math.max(0, totalCount.value - 1);
      ui.showToast(t('common.done'));
    } else {
      ui.showToast(t('playlist.actionFailed'));
    }
  } catch {
    ui.showToast(t('playlist.actionFailed'));
  }
}

function formatDur(sec?: number): string {
  const s = Math.max(0, Math.floor(Number(sec || 0)));
  if (s <= 0) return '--:--';
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

onMounted(() => void loadCloudSongs());
watch(() => accounts.activeUserId, () => void loadCloudSongs());
onUnmounted(() => {
  coverAbort.aborted = true;
});
</script>

<template>
  <div
    class="h-full overflow-y-auto dt-scroll px-8 pt-6 pb-28 select-none dt-stage-pad relative"
    data-desktop-cloud-view
  >
    <div class="dt-ambient-top-glow" aria-hidden="true" />
    <div class="dt-stage-container max-w-[1320px] mx-auto space-y-6 relative z-10">
      <!-- Unified Editorial Cloud Header -->
      <header class="dt-page-header">
        <div class="min-w-0">
          <h1 class="dt-apple-title">
            {{ t('desktop.cloud.title') }}
          </h1>
          <div class="mt-1.5 flex flex-wrap items-center gap-3 text-[13px] text-[var(--text-secondary)]">
            <span>{{ t('desktop.cloud.subtitle', { count: totalCount }) }}</span>
            <div v-if="maxBytes > 0" class="flex items-center gap-2">
              <div class="w-28 h-1.5 rounded-full bg-[var(--dt-glass-pill-bg)] overflow-hidden">
                <div
                  class="h-full rounded-full bg-[var(--accent)] transition-all duration-300"
                  :style="{ width: `${storagePercent.toFixed(1)}%` }"
                />
              </div>
              <span class="text-[11.5px] font-mono text-[var(--text-tertiary)]">
                {{ formatBytes(usedBytes) }} / {{ formatBytes(maxBytes) }}
              </span>
            </div>
          </div>
        </div>

        <div class="flex flex-wrap items-center gap-2 shrink-0">
          <button
            v-if="filteredSongs.length"
            type="button"
            class="dt-spring-press h-8.5 px-4 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
            @click="playAllCloud"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-3.5 h-3.5" />
            <span>{{ t('desktop.hero.playAll') }}</span>
          </button>

          <div class="h-8.5 px-3 rounded-lg bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-panel-border)] focus-within:border-[var(--accent)] flex items-center gap-2 min-w-[210px] transition-colors">
            <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
            <input
              v-model="searchQuery"
              type="text"
              :placeholder="t('desktop.cloud.searchPlaceholder')"
              class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[12.5px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
            />
            <button
              v-if="searchQuery"
              type="button"
              class="w-4 h-4 border-0 bg-transparent text-[var(--text-secondary)] flex items-center justify-center cursor-pointer p-0"
              @click="searchQuery = ''"
            >
              <Icon :icon="iconX" class="w-3.5 h-3.5" />
            </button>
          </div>

          <button type="button" class="dt-ghost-btn" :disabled="loading" @click="loadCloudSongs()">
            <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': loading }" />
            <span>{{ t('desktop.sidebar.refreshPlaylists') }}</span>
          </button>
        </div>
      </header>

      <!-- Content -->
      <DesktopEmptyState
        v-if="!accounts.isLoggedIn"
        :icon="iconCloud"
        :title="t('desktop.cloud.loginRequired')"
        :description="t('desktop.account.notLoggedInHint')"
      >
        <template #actions>
          <button
            type="button"
            class="dt-spring-press h-9 px-5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold cursor-pointer"
            @click="ui.loginModalOpen = true"
          >
            {{ t('desktop.titlebar.login') }}
          </button>
        </template>
      </DesktopEmptyState>

      <div v-else-if="loading && !songs.length" class="space-y-2">
        <div v-for="i in 8" :key="i" class="h-[56px] rounded-[12px] dt-skeleton-shimmer" />
      </div>

      <DesktopEmptyState v-else-if="!filteredSongs.length" :icon="iconCloud" :title="t('desktop.cloud.empty')" />

      <div
        v-else
        class="rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] p-1.5 divide-y divide-[var(--dt-hairline)]"
        data-cloud-song-list
      >
        <div
          v-for="(item, idx) in filteredSongs"
          :key="item.kvId || item.id"
          class="group flex items-center gap-3 px-3 py-2.5 rounded-[10px] hover:bg-[var(--dt-hover-row)] transition-colors cursor-pointer"
          @dblclick="playCloudItem(item, idx)"
        >
          <!-- Real Album Cover + Hover Play Overlay -->
          <button
            type="button"
            class="dt-spring-press relative w-10 h-10 rounded-[8px] overflow-hidden bg-[var(--bg-subtle)] border border-[var(--dt-hairline)] flex items-center justify-center p-0 cursor-pointer shrink-0 shadow-2xs"
            data-cloud-item-cover
            @click.stop="playCloudItem(item, idx)"
          >
            <img
              v-if="item.coverUrl"
              :src="item.coverUrl"
              alt=""
              loading="lazy"
              class="w-full h-full object-cover"
            />
            <Icon v-else :icon="iconMusic" class="w-4 h-4 text-[var(--text-tertiary)]" />
            <span
              class="absolute inset-0 bg-black/48 text-white flex items-center justify-center opacity-0 group-hover:opacity-100 transition-opacity"
            >
              <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4 translate-x-[0.5px]" />
            </span>
          </button>

          <div class="flex-1 min-w-0">
            <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">{{ item.title }}</div>
            <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
              {{ item.artist }}<span v-if="item.album"> · {{ item.album }}</span>
            </div>
          </div>

          <span v-if="item.fileSizeBytes" class="text-[11px] font-mono text-[var(--text-tertiary)] hidden sm:inline">
            {{ formatBytes(item.fileSizeBytes) }}
          </span>
          <span class="w-12 text-right text-[11.5px] font-medium tabular-nums text-[var(--text-tertiary)]">
            {{ formatDur(item.duration) }}
          </span>

          <!-- Hover Quick Actions: Play Next / Native Download / Delete -->
          <div class="flex items-center gap-1 opacity-0 group-hover:opacity-100 transition-opacity">
            <button
              type="button"
              class="w-7.5 h-7.5 rounded-lg border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              :title="t('desktop.context.playNext')"
              @click.stop="
                player.addToQueueNext(item);
                ui.showToast(t('desktop.context.addedNext'));
              "
            >
              <Icon :icon="iconPlayerTrackNext" class="w-4 h-4" />
            </button>

            <button
              type="button"
              class="w-7.5 h-7.5 rounded-lg border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-secondary)] hover:am-accent-text flex items-center justify-center cursor-pointer"
              :title="t('desktop.context.download')"
              @click.stop="desktopDownloads.enqueueSongs([item])"
            >
              <Icon :icon="iconDownload" class="w-4 h-4" />
            </button>

            <button
              type="button"
              class="w-7.5 h-7.5 rounded-lg border-0 bg-transparent hover:bg-rose-500/15 text-[var(--text-tertiary)] hover:text-rose-500 flex items-center justify-center cursor-pointer"
              :title="t('common.delete')"
              @click.stop="deleteCloudItem(item)"
            >
              <Icon :icon="iconTrash" class="w-4 h-4" />
            </button>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>
