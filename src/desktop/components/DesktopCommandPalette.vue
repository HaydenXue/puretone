<script setup lang="ts">
import { computed, nextTick, onUnmounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconSearch from '@iconify/icons-tabler/search';
import iconX from '@iconify/icons-tabler/x';
import iconHome from '@iconify/icons-tabler/home';
import iconBooks from '@iconify/icons-tabler/books';
import iconFileMusic from '@iconify/icons-tabler/file-music';
import iconDownload from '@iconify/icons-tabler/download';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconPuzzle from '@iconify/icons-tabler/puzzle';
import iconSettings from '@iconify/icons-tabler/settings';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerTrackNext from '@iconify/icons-tabler/player-track-next';
import iconSun from '@iconify/icons-tabler/sun';
import iconMoon from '@iconify/icons-tabler/moon';
import iconBadgeCc from '@iconify/icons-tabler/badge-cc';
import iconArrowsMaximize from '@iconify/icons-tabler/arrows-maximize';
import iconPictureInPictureOn from '@iconify/icons-tabler/picture-in-picture-on';
import iconPlaylist from '@iconify/icons-tabler/playlist';
import iconClock from '@iconify/icons-tabler/clock';
import iconMusic from '@iconify/icons-tabler/music';
import iconCornerDownLeft from '@iconify/icons-tabler/corner-down-left';
import type { Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { echoSystem } from '@/native/echoSystem';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';
import { useDesktopStore } from '../desktopState';

const SEARCH_HISTORY_KEY = 'search.history.v1';

interface PaletteItem {
  id: string;
  group: 'songs' | 'playlists' | 'navigate' | 'actions' | 'history';
  title: string;
  subtitle?: string;
  coverUrl?: string;
  icon?: any;
  shortcut?: string;
  run: () => void;
}

const router = useRouter();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const settings = useSettingsStore();
const desktop = useDesktopStore();
const { t } = useI18n();

const inputRef = ref<HTMLInputElement | null>(null);
const query = ref('');
const selectedIndex = ref(0);
const history = ref<string[]>([]);
const songResults = ref<Song[]>([]);
const searchingSongs = ref(false);

let searchTimer: ReturnType<typeof setTimeout> | null = null;
let searchSeq = 0;

function close() {
  desktop.closeCommandPalette();
}

function saveHistory(kw: string) {
  const clean = kw.trim();
  if (!clean) return;
  const next = [clean, ...history.value.filter((h) => h !== clean)].slice(0, 8);
  history.value = next;
  void echoSystem.kvSetJson(SEARCH_HISTORY_KEY, next);
}

function submitFullSearch(raw?: string) {
  const kw = String(raw ?? query.value).trim();
  close();
  if (!kw) {
    void router.push('/search');
    return;
  }
  saveHistory(kw);
  void router.push({ path: '/search', query: { q: kw } });
}

const navItems = computed<PaletteItem[]>(() => [
  { id: 'nav-home', group: 'navigate', title: t('desktop.nav.home'), subtitle: '/home', icon: iconHome, run: () => void router.push('/home') },
  { id: 'nav-library', group: 'navigate', title: t('desktop.nav.library'), subtitle: '/library', icon: iconBooks, run: () => void router.push('/library') },
  { id: 'nav-local', group: 'navigate', title: t('desktop.nav.local'), subtitle: '/desktop/local', icon: iconFileMusic, run: () => void router.push('/desktop/local') },
  { id: 'nav-downloads', group: 'navigate', title: t('desktop.nav.downloads'), subtitle: '/desktop/downloads', icon: iconDownload, run: () => void router.push('/desktop/downloads') },
  { id: 'nav-cloud', group: 'navigate', title: t('desktop.nav.cloud'), subtitle: '/desktop/cloud', icon: iconCloud, run: () => void router.push('/desktop/cloud') },
  { id: 'nav-plugins', group: 'navigate', title: t('desktop.nav.plugins'), subtitle: '/desktop/plugins', icon: iconPuzzle, run: () => void router.push('/desktop/plugins') },
  { id: 'nav-settings', group: 'navigate', title: t('desktop.nav.settings'), subtitle: '/desktop/settings', icon: iconSettings, run: () => void router.push('/desktop/settings') },
]);

const actionItems = computed<PaletteItem[]>(() => [
  {
    id: 'act-play',
    group: 'actions',
    title: player.isPlaying ? t('desktop.cmdk.pausePlayback') : t('desktop.cmdk.resumePlayback'),
    subtitle: player.currentSong ? `${player.currentSong.title} · ${player.currentSong.artist}` : undefined,
    icon: iconPlayerPlayFilled,
    shortcut: 'Space',
    run: () => void player.togglePlay(),
  },
  {
    id: 'act-next',
    group: 'actions',
    title: t('desktop.dock.next'),
    icon: iconPlayerTrackNext,
    shortcut: 'Ctrl →',
    run: () => void player.next(),
  },
  {
    id: 'act-theme',
    group: 'actions',
    title: settings.isDark ? t('desktop.titlebar.switchToLight') : t('desktop.titlebar.switchToDark'),
    icon: settings.isDark ? iconSun : iconMoon,
    run: () => {
      settings.appearance = settings.isDark ? 'light' : 'dark';
    },
  },
  {
    id: 'act-stage',
    group: 'actions',
    title: t('desktop.dock.expandStage'),
    icon: iconArrowsMaximize,
    run: () => {
      if (player.currentSong) desktop.openImmersive();
    },
  },
  {
    id: 'act-lyrics',
    group: 'actions',
    title: t('desktop.dock.floatingLyrics'),
    icon: iconBadgeCc,
    shortcut: 'Ctrl D',
    run: () => void desktop.toggleDesktopLyrics(),
  },
  {
    id: 'act-mini',
    group: 'actions',
    title: t('desktop.titlebar.miniMode'),
    icon: iconPictureInPictureOn,
    run: () => void desktop.toggleMiniMode(),
  },
]);

const visibleItems = computed<PaletteItem[]>(() => {
  const q = query.value.trim().toLowerCase();
  const list: PaletteItem[] = [];

  if (!q) {
    for (const h of history.value.slice(0, 4)) {
      list.push({
        id: `hist-${h}`,
        group: 'history',
        title: h,
        subtitle: t('desktop.cmdk.searchHistory'),
        icon: iconClock,
        run: () => submitFullSearch(h),
      });
    }
    list.push(...navItems.value);
    list.push(...actionItems.value);
    return list;
  }

  // Primary direct search action at top
  list.push({
    id: 'search-all',
    group: 'songs',
    title: t('desktop.cmdk.searchFor', { query: query.value.trim() }),
    subtitle: t('desktop.cmdk.searchEnterHint'),
    icon: iconSearch,
    shortcut: 'Enter',
    run: () => submitFullSearch(query.value),
  });

  // Live KuGou song suggestions
  for (const s of songResults.value.slice(0, 5)) {
    list.push({
      id: `song-${s.hash || s.id}`,
      group: 'songs',
      title: s.title,
      subtitle: `${s.artist}${s.album ? ` · ${s.album}` : ''}`,
      coverUrl: s.coverUrl,
      icon: iconMusic,
      run: () => {
        saveHistory(query.value);
        void player.playSong(s);
      },
    });
  }

  // Matching user playlists
  for (const pl of playlistsStore.playlists.filter((p) => p.name.toLowerCase().includes(q)).slice(0, 3)) {
    list.push({
      id: `pl-${pl.id}`,
      group: 'playlists',
      title: pl.name,
      subtitle: t('common.totalSongs', { count: pl.trackCount }),
      coverUrl: pl.coverUrl,
      icon: iconPlaylist,
      run: () =>
        void router.push({
          path: `/playlist/${encodeURIComponent(pl.globalCollectionId || pl.id)}`,
          query: {
            name: pl.name,
            cover: pl.coverUrl,
            count: String(pl.trackCount),
            listId: pl.listId || '',
            favorite: pl.isFavorite ? '1' : '0',
            owner: pl.isOwner === false ? '0' : '1',
          },
        }),
    });
  }

  // Filtered navigation & actions
  for (const item of [...navItems.value, ...actionItems.value]) {
    if (
      item.title.toLowerCase().includes(q) ||
      (item.subtitle && item.subtitle.toLowerCase().includes(q))
    ) {
      list.push(item);
    }
  }

  return list;
});

function executeItem(item: PaletteItem | undefined) {
  if (!item) return;
  close();
  item.run();
}

function onInputKeydown(e: KeyboardEvent) {
  const total = visibleItems.value.length;
  if (e.key === 'ArrowDown') {
    e.preventDefault();
    if (total > 0) selectedIndex.value = (selectedIndex.value + 1) % total;
  } else if (e.key === 'ArrowUp') {
    e.preventDefault();
    if (total > 0) selectedIndex.value = (selectedIndex.value - 1 + total) % total;
  } else if (e.key === 'Enter') {
    e.preventDefault();
    executeItem(visibleItems.value[selectedIndex.value]);
  } else if (e.key === 'Escape') {
    e.preventDefault();
    close();
  }
}

watch(
  () => query.value,
  (raw) => {
    selectedIndex.value = 0;
    if (searchTimer) {
      clearTimeout(searchTimer);
      searchTimer = null;
    }
    const clean = raw.trim();
    if (clean.length < 1) {
      songResults.value = [];
      searchingSongs.value = false;
      return;
    }
    const seq = ++searchSeq;
    searchingSongs.value = true;
    searchTimer = setTimeout(async () => {
      try {
        const res = await kugouApi.searchSongs(clean, 1, 5);
        if (seq === searchSeq) {
          songResults.value = res.songs || [];
        }
      } catch {
        if (seq === searchSeq) songResults.value = [];
      } finally {
        if (seq === searchSeq) searchingSongs.value = false;
      }
    }, 180);
  },
);

watch(
  () => desktop.commandPaletteOpen,
  async (open) => {
    if (open) {
      query.value = '';
      selectedIndex.value = 0;
      songResults.value = [];
      const saved = await echoSystem.kvGetJson<string[]>(SEARCH_HISTORY_KEY, []).catch(() => []);
      history.value = Array.isArray(saved) ? saved.slice(0, 8) : [];
      await nextTick();
      inputRef.value?.focus();
    } else if (searchTimer) {
      clearTimeout(searchTimer);
      searchTimer = null;
    }
  },
);

onUnmounted(() => {
  if (searchTimer) clearTimeout(searchTimer);
});
</script>

<template>
  <Transition name="dt-popover">
    <div
      v-if="desktop.commandPaletteOpen"
      class="fixed inset-0 z-[155] bg-black/38 backdrop-blur-sm flex items-start justify-center pt-[12vh] px-4 select-none"
      data-desktop-command-palette
      @mousedown.self="close"
    >
      <div
        class="dt-popover w-full max-w-[600px] rounded-[18px] overflow-hidden shadow-2xl flex flex-col max-h-[68vh]"
        @mousedown.stop
      >
        <!-- Spotlight Search Input -->
        <div class="h-[52px] px-4 border-b border-[var(--dt-hairline)] flex items-center gap-3 shrink-0">
          <Icon :icon="iconSearch" class="w-4.5 h-4.5 text-[var(--text-tertiary)] shrink-0" />
          <input
            ref="inputRef"
            v-model="query"
            type="text"
            :placeholder="t('desktop.cmdk.inputPlaceholder')"
            class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[14.5px] font-medium text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
            data-cmdk-input
            @keydown="onInputKeydown"
          />
          <button
            v-if="query"
            type="button"
            class="w-6 h-6 rounded-full border-0 bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] flex items-center justify-center cursor-pointer shrink-0"
            @click="query = ''"
          >
            <Icon :icon="iconX" class="w-3.5 h-3.5" />
          </button>
          <kbd
            v-else
            class="px-1.5 py-0.5 rounded text-[10px] font-mono text-[var(--text-tertiary)] bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] shrink-0"
          >
            ESC
          </kbd>
        </div>

        <!-- Dynamic Command & Live Song Results -->
        <div class="flex-1 min-h-0 overflow-y-auto dt-scroll p-2 space-y-0.5">
          <div
            v-if="searchingSongs && query.trim() && !songResults.length"
            class="px-3 py-2 text-[11.5px] text-[var(--text-tertiary)]"
          >
            {{ t('common.loading') }}
          </div>

          <button
            v-for="(item, idx) in visibleItems"
            :key="item.id"
            type="button"
            class="w-full px-3 py-2 rounded-[10px] border-0 flex items-center gap-3 text-left cursor-pointer transition-colors"
            :class="
              idx === selectedIndex
                ? 'bg-[var(--dt-selected-row)] text-[var(--text-primary)]'
                : 'bg-transparent text-[var(--text-primary)] hover:bg-[var(--dt-hover-row)]'
            "
            data-cmdk-item
            @mouseenter="selectedIndex = idx"
            @click="executeItem(item)"
          >
            <img
              v-if="item.coverUrl"
              :src="item.coverUrl"
              alt=""
              class="w-8 h-8 rounded-[7px] object-cover shrink-0 bg-[var(--bg-subtle)]"
            />
            <div
              v-else
              class="w-8 h-8 rounded-[7px] bg-[var(--dt-glass-pill-bg)] flex items-center justify-center shrink-0"
              :class="idx === selectedIndex ? 'am-accent-text' : 'text-[var(--text-secondary)]'"
            >
              <Icon :icon="item.icon || iconSearch" class="w-4 h-4" />
            </div>

            <div class="flex-1 min-w-0">
              <div class="text-[13px] font-medium truncate">{{ item.title }}</div>
              <div v-if="item.subtitle" class="text-[11px] text-[var(--text-tertiary)] truncate">
                {{ item.subtitle }}
              </div>
            </div>

            <kbd
              v-if="item.shortcut"
              class="px-1.5 py-0.5 rounded text-[10px] font-mono text-[var(--text-tertiary)] bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] shrink-0"
            >
              {{ item.shortcut }}
            </kbd>
            <Icon
              v-else-if="idx === selectedIndex"
              :icon="iconCornerDownLeft"
              class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0"
            />
          </button>
        </div>

        <!-- Subtle Footer Key Legend -->
        <div
          class="h-8 px-4 border-t border-[var(--dt-hairline)] flex items-center justify-between text-[11px] text-[var(--text-tertiary)] shrink-0"
        >
          <span>{{ t('desktop.cmdk.footerNav') }}</span>
          <span>{{ t('desktop.cmdk.footerEsc') }}</span>
        </div>
      </div>
    </div>
  </Transition>
</template>
