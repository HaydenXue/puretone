<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconSearch from '@iconify/icons-tabler/search';
import iconX from '@iconify/icons-tabler/x';
import iconFlame from '@iconify/icons-tabler/flame';
import iconClock from '@iconify/icons-tabler/clock';
import iconPlaylist from '@iconify/icons-tabler/playlist';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconCornerDownLeft from '@iconify/icons-tabler/corner-down-left';
import type { HotSearchItem, PlaylistSummary, Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { echoSystem } from '@/native/echoSystem';
import { buildDesktopSuggestEntries, type DesktopSuggestEntry } from '@/utils/multiSourceSearch';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';
import { isMacDesktopRuntime } from '@/platform/runtime';
import { useDesktopStore } from './desktopState';

const SEARCH_HISTORY_KEY = 'search.history.v1';

const route = useRoute();
const router = useRouter();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const settings = useSettingsStore();
const desktop = useDesktopStore();
const { t } = useI18n();
const isMac = computed(() => desktop.windowState.platform === 'macos' || isMacDesktopRuntime());

const inputRef = ref<HTMLInputElement | null>(null);
const containerRef = ref<HTMLElement | null>(null);
const query = ref('');
const open = ref(false);
const history = ref<string[]>([]);
const hotItems = ref<HotSearchItem[]>([]);
const loadedHot = ref(false);

const suggestions = ref<string[]>([]);
const quickSongs = ref<Song[]>([]);
const loadingSuggest = ref(false);
const activeIdx = ref(-1);
let suggestTimer: ReturnType<typeof setTimeout> | null = null;
let suggestSeq = 0;

const matchingPlaylists = computed<PlaylistSummary[]>(() => {
  const q = query.value.trim().toLowerCase();
  if (!q) return [];
  return playlistsStore.playlists
    .filter((pl) => pl.name.toLowerCase().includes(q))
    .slice(0, 4);
});

const filteredHistory = computed(() => {
  const q = query.value.trim().toLowerCase();
  if (!q) return history.value.slice(0, 6);
  return history.value.filter((h) => h.toLowerCase().includes(q)).slice(0, 5);
});

const suggestEntries = computed<DesktopSuggestEntry[]>(() =>
  buildDesktopSuggestEntries({
    query: query.value,
    suggestions: suggestions.value,
    quickSongs: quickSongs.value,
    playlists: matchingPlaylists.value,
    history: filteredHistory.value,
  }),
);

function splitHighlight(text: string, kw: string): Array<{ text: string; hit: boolean }> {
  const cleanKw = kw.trim();
  if (!cleanKw) return [{ text, hit: false }];
  const lower = text.toLowerCase();
  const target = cleanKw.toLowerCase();
  const idx = lower.indexOf(target);
  if (idx < 0) return [{ text, hit: false }];
  const out: Array<{ text: string; hit: boolean }> = [];
  if (idx > 0) out.push({ text: text.slice(0, idx), hit: false });
  out.push({ text: text.slice(idx, idx + cleanKw.length), hit: true });
  if (idx + cleanKw.length < text.length) out.push({ text: text.slice(idx + cleanKw.length), hit: false });
  return out;
}

async function fetchLiveSuggestions(raw: string) {
  const kw = raw.trim();
  if (!kw) {
    suggestions.value = [];
    quickSongs.value = [];
    loadingSuggest.value = false;
    return;
  }
  const seq = ++suggestSeq;
  loadingSuggest.value = true;
  try {
    const [sugList, songRes] = await Promise.all([
      kugouApi.getSearchSuggest(kw).catch(() => []),
      kugouApi.searchSongs(kw, 1, 3).catch(() => ({ songs: [], total: 0 })),
    ]);
    if (seq !== suggestSeq) return;
    suggestions.value = Array.isArray(sugList) ? sugList.slice(0, 7) : [];
    quickSongs.value = Array.isArray(songRes?.songs) ? songRes.songs.slice(0, 3) : [];
  } finally {
    if (seq === suggestSeq) loadingSuggest.value = false;
  }
}

watch(query, (val) => {
  activeIdx.value = -1;
  if (suggestTimer) clearTimeout(suggestTimer);
  const trimmed = val.trim();
  if (!trimmed) {
    suggestSeq += 1;
    suggestions.value = [];
    quickSongs.value = [];
    loadingSuggest.value = false;
    return;
  }
  if (!open.value) return;
  suggestTimer = setTimeout(() => {
    void fetchLiveSuggestions(trimmed);
  }, 210);
});

async function loadDropdownData() {
  const saved = await echoSystem.kvGetJson<string[]>(SEARCH_HISTORY_KEY, []);
  history.value = Array.isArray(saved) ? saved.slice(0, 12) : [];
  if (!loadedHot.value) {
    loadedHot.value = true;
    const tabs = await kugouApi.getHotSearchTabs().catch(() => []);
    hotItems.value = (tabs[0]?.items || []).slice(0, 8);
  }
  if (query.value.trim()) {
    void fetchLiveSuggestions(query.value);
  }
}

function saveHistoryKeyword(kw: string) {
  const clean = kw.trim();
  if (!clean) return;
  const next = [clean, ...history.value.filter((h) => h !== clean)].slice(0, 12);
  history.value = next;
  void echoSystem.kvSetJson(SEARCH_HISTORY_KEY, next);
}

function submitSearch(raw?: string) {
  const kw = String(raw ?? query.value).trim();
  open.value = false;
  activeIdx.value = -1;
  inputRef.value?.blur();
  if (!kw) {
    void router.push({ path: '/search' });
    return;
  }
  query.value = kw;
  saveHistoryKeyword(kw);
  void router.push({ path: '/search', query: { q: kw } });
}

function playQuickSong(song: Song) {
  open.value = false;
  activeIdx.value = -1;
  inputRef.value?.blur();
  const list = quickSongs.value.length ? [...quickSongs.value] : [song];
  const idx = Math.max(0, list.findIndex((s) => (s.hash && s.hash === song.hash) || s.id === song.id));
  void player.playQueue(list, idx);
}

function jumpPlaylist(pl: PlaylistSummary) {
  open.value = false;
  activeIdx.value = -1;
  inputRef.value?.blur();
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

function activateEntry(entry: DesktopSuggestEntry) {
  if (entry.kind === 'song' && entry.song) {
    playQuickSong(entry.song);
    return;
  }
  if (entry.kind === 'playlist' && entry.playlist) {
    jumpPlaylist(entry.playlist);
    return;
  }
  submitSearch(entry.keyword || entry.label);
}

function onInputKeydown(e: KeyboardEvent) {
  if (!open.value) {
    if (e.key === 'ArrowDown') {
      open.value = true;
      void loadDropdownData();
      e.preventDefault();
    }
    return;
  }
  const list = suggestEntries.value;
  if (e.key === 'ArrowDown') {
    if (!list.length) return;
    e.preventDefault();
    e.stopPropagation();
    activeIdx.value = (activeIdx.value + 1) % list.length;
    return;
  }
  if (e.key === 'ArrowUp') {
    if (!list.length) return;
    e.preventDefault();
    e.stopPropagation();
    activeIdx.value = activeIdx.value <= 0 ? list.length - 1 : activeIdx.value - 1;
    return;
  }
  if (e.key === 'Tab') {
    const picked = activeIdx.value >= 0 ? list[activeIdx.value] : list.find((it) => it.kind === 'suggest');
    if (picked && (picked.kind === 'suggest' || picked.kind === 'history') && picked.keyword) {
      e.preventDefault();
      e.stopPropagation();
      query.value = picked.keyword;
      void fetchLiveSuggestions(picked.keyword);
    }
    return;
  }
  if (e.key === 'Enter') {
    e.preventDefault();
    if (activeIdx.value >= 0 && list[activeIdx.value]) {
      activateEntry(list[activeIdx.value]);
    } else {
      submitSearch();
    }
    return;
  }
  if (e.key === 'Escape') {
    e.stopPropagation();
    closePopover();
  }
}

function onFocus() {
  open.value = true;
  activeIdx.value = -1;
  void loadDropdownData();
}

function onDocumentClick(e: MouseEvent) {
  if (!open.value) return;
  const target = e.target as Node | null;
  if (containerRef.value && target && !containerRef.value.contains(target)) {
    open.value = false;
    activeIdx.value = -1;
  }
}

function clearInput() {
  query.value = '';
  suggestions.value = [];
  quickSongs.value = [];
  activeIdx.value = -1;
  inputRef.value?.focus();
  if (route.name === 'search' && route.query.q) {
    void router.replace({ path: '/search' });
  }
}

function removeHistoryKeyword(kw: string) {
  const next = history.value.filter((h) => h !== kw);
  history.value = next;
  void echoSystem.kvSetJson(SEARCH_HISTORY_KEY, next);
}

function clearAllHistory() {
  history.value = [];
  void echoSystem.kvSetJson(SEARCH_HISTORY_KEY, []);
}

function closePopover() {
  open.value = false;
  activeIdx.value = -1;
  inputRef.value?.blur();
}

function entryIndexByKey(key: string): number {
  return suggestEntries.value.findIndex((e) => e.key === key);
}

watch(
  () => [route.name, String(route.query.q || '')] as const,
  ([name, q]) => {
    if (name === 'search') {
      query.value = q;
    }
  },
  { immediate: true },
);

watch(
  () => desktop.searchInputFocusedSeq,
  () => {
    open.value = true;
    activeIdx.value = -1;
    void loadDropdownData();
    inputRef.value?.focus();
    inputRef.value?.select();
  },
);

onMounted(() => {
  document.addEventListener('mousedown', onDocumentClick);
});

onUnmounted(() => {
  if (suggestTimer) clearTimeout(suggestTimer);
  document.removeEventListener('mousedown', onDocumentClick);
});
</script>

<template>
  <div
    ref="containerRef"
    class="relative"
    style="width: clamp(200px, 30vw, 420px);"
    data-desktop-search
    data-desktop-inline-search
  >
    <div
      class="dt-glass-pill-control h-[30px] px-3 rounded-full flex items-center gap-2 transition-all"
      :class="
        open
          ? 'ring-2 ring-[var(--accent)]/30 bg-[var(--bg-card)]/95'
          : 'hover:bg-[var(--dt-hover-row)]'
      "
    >
      <Icon
        :icon="iconSearch"
        class="w-3.5 h-3.5 shrink-0 transition-colors"
        :class="open ? 'am-accent-text' : 'text-[var(--text-tertiary)]'"
      />
      <input
        ref="inputRef"
        v-model="query"
        type="text"
        :placeholder="t('desktop.search.placeholder')"
        class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[12px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
        @focus="onFocus"
        @keydown="onInputKeydown"
      />
      <button
        v-if="query"
        type="button"
        class="w-4 h-4 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer shrink-0"
        :aria-label="t('desktop.search.clear')"
        @click="clearInput"
      >
        <Icon :icon="iconX" class="w-3 h-3" />
      </button>
      <kbd
        v-else
        class="px-1.5 py-0.5 rounded-full text-[10px] font-mono font-medium text-[var(--text-tertiary)] bg-[var(--dt-canvas-solid)]/65 border border-[var(--dt-hairline)] leading-none select-none shrink-0"
      >
        {{ isMac ? '⌘ K' : 'Ctrl K' }}
      </kbd>
    </div>

    <!-- Floating Tahoe Liquid Glass Instant Search Autocomplete Popover -->
    <Transition name="dt-popover">
      <div
        v-if="open"
        class="dt-popover dt-popover-origin-top absolute left-0 right-0 top-[38px] rounded-[18px] p-3 z-[90] max-h-[460px] dt-scroll"
        data-desktop-search-autocomplete
      >
        <button
          v-if="query.trim()"
          type="button"
          class="w-full px-2.5 py-2 rounded-xl flex items-center gap-2.5 border-0 text-left text-[13px] font-medium text-[var(--text-primary)] cursor-pointer mb-1 transition-colors"
          :class="activeIdx === entryIndexByKey(`query:${query.trim()}`) ? 'bg-[var(--dt-selected-row)]' : 'bg-transparent hover:bg-[var(--dt-hover-row)]'"
          @mouseenter="activeIdx = entryIndexByKey(`query:${query.trim()}`)"
          @click="submitSearch()"
        >
          <Icon :icon="iconSearch" class="w-4 h-4 am-accent-text shrink-0" />
          <span class="truncate flex-1">{{ t('desktop.search.searchAll', { query: query.trim() }) }}</span>
          <Icon :icon="iconCornerDownLeft" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
        </button>

        <!-- Live Search Autocomplete Suggestions -->
        <div v-if="query.trim() && (suggestions.length > 0 || loadingSuggest)" class="mb-2" data-desktop-suggest-list>
          <div class="px-2 pb-1 flex items-center justify-between text-[11px] font-semibold text-[var(--text-tertiary)]">
            <span>{{ t('desktop.search.suggestions') }}</span>
            <span v-if="loadingSuggest" class="text-[10px] opacity-75">…</span>
          </div>
          <button
            v-for="sug in suggestions"
            :key="sug"
            type="button"
            class="w-full px-2.5 py-1.5 rounded-xl flex items-center gap-2.5 border-0 text-left text-[12.5px] cursor-pointer transition-colors"
            :class="activeIdx === entryIndexByKey(`suggest:${sug}`) ? 'bg-[var(--dt-selected-row)]' : 'bg-transparent hover:bg-[var(--dt-hover-row)]'"
            data-desktop-suggest-item
            @mouseenter="activeIdx = entryIndexByKey(`suggest:${sug}`)"
            @click="submitSearch(sug)"
          >
            <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
            <span class="truncate flex-1 text-[var(--text-primary)]">
              <template v-for="(seg, sIdx) in splitHighlight(sug, query)" :key="sIdx">
                <strong v-if="seg.hit" class="am-accent-text font-semibold">{{ seg.text }}</strong>
                <span v-else>{{ seg.text }}</span>
              </template>
            </span>
            <span class="text-[10px] text-[var(--text-tertiary)] shrink-0">Tab</span>
          </button>
        </div>

        <!-- Quick Play Song Previews while typing -->
        <div v-if="query.trim() && quickSongs.length > 0" class="mb-2" data-desktop-suggest-songs>
          <div class="px-2 pb-1 text-[11px] font-semibold text-[var(--text-tertiary)]">{{ t('desktop.search.quickSongs') }}</div>
          <button
            v-for="song in quickSongs"
            :key="song.hash || song.id"
            type="button"
            class="w-full px-2 py-1.5 rounded-xl flex items-center gap-2.5 border-0 text-left cursor-pointer transition-colors group"
            :class="activeIdx === entryIndexByKey(`song:${song.hash || song.id}`) ? 'bg-[var(--dt-selected-row)]' : 'bg-transparent hover:bg-[var(--dt-hover-row)]'"
            @mouseenter="activeIdx = entryIndexByKey(`song:${song.hash || song.id}`)"
            @click="playQuickSong(song)"
          >
            <div class="relative w-8 h-8 rounded-lg overflow-hidden bg-[var(--bg-subtle)] shrink-0">
              <img v-if="song.coverUrl" :src="song.coverUrl" alt="" class="w-full h-full object-cover" />
              <div class="absolute inset-0 bg-black/35 opacity-0 group-hover:opacity-100 flex items-center justify-center transition-opacity">
                <Icon :icon="iconPlayerPlayFilled" class="w-3.5 h-3.5 text-white" />
              </div>
            </div>
            <div class="min-w-0 flex-1">
              <div class="text-[12.5px] font-semibold text-[var(--text-primary)] truncate">{{ song.title }}</div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ song.artist }}</div>
            </div>
            <span class="text-[10.5px] font-medium am-accent-text opacity-0 group-hover:opacity-100 transition-opacity shrink-0">
              {{ t('common.play') }}
            </span>
          </button>
        </div>

        <!-- Instant local playlist jump -->
        <div v-if="matchingPlaylists.length > 0" class="mb-2.5">
          <div class="px-2 pb-1 text-[11px] font-semibold text-[var(--text-tertiary)]">{{ t('desktop.search.playlistJump') }}</div>
          <button
            v-for="pl in matchingPlaylists"
            :key="pl.id"
            type="button"
            class="w-full px-2.5 py-1.5 rounded-xl flex items-center gap-2.5 border-0 text-left cursor-pointer transition-colors"
            :class="activeIdx === entryIndexByKey(`pl:${pl.id}`) ? 'bg-[var(--dt-selected-row)]' : 'bg-transparent hover:bg-[var(--dt-hover-row)]'"
            @mouseenter="activeIdx = entryIndexByKey(`pl:${pl.id}`)"
            @click="jumpPlaylist(pl)"
          >
            <Icon :icon="iconPlaylist" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="text-[12.5px] font-medium text-[var(--text-primary)] truncate flex-1">{{ pl.name }}</span>
            <span class="text-[11px] text-[var(--text-tertiary)] shrink-0">{{ t('common.totalSongs', { count: pl.trackCount }) }}</span>
          </button>
        </div>

        <!-- Recent search history -->
        <div v-if="filteredHistory.length > 0" class="mb-2.5">
          <div class="px-2 pb-1.5 flex items-center justify-between gap-2 text-[11px] font-semibold text-[var(--text-tertiary)]">
            <span class="inline-flex items-center gap-1.5">
              <Icon :icon="iconClock" class="w-3.5 h-3.5" />
              <span>{{ t('desktop.search.recent') }}</span>
            </span>
            <button
              type="button"
              class="border-0 bg-transparent text-[11px] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] cursor-pointer px-1"
              @click="clearAllHistory"
            >
              {{ t('search.clear') }}
            </button>
          </div>
          <div class="flex flex-wrap gap-1.5 px-1">
            <span
              v-for="item in filteredHistory"
              :key="item"
              class="inline-flex items-center rounded-full transition-colors group"
              :class="activeIdx === entryIndexByKey(`hist:${item}`) ? 'bg-[var(--dt-selected-row)]' : 'bg-[var(--bg-subtle)] hover:bg-[var(--dt-selected-row)]'"
            >
              <button
                type="button"
                class="pl-2.5 pr-1.5 py-1 border-0 bg-transparent text-[12px] font-medium text-[var(--text-primary)] cursor-pointer"
                @click="submitSearch(item)"
              >
                {{ item }}
              </button>
              <button
                type="button"
                class="pr-1.5 py-1 border-0 bg-transparent text-[var(--text-tertiary)] hover:text-[var(--text-primary)] cursor-pointer flex items-center opacity-70 group-hover:opacity-100"
                :aria-label="`移除 ${item}`"
                @click.stop="removeHistoryKeyword(item)"
              >
                <Icon :icon="iconX" class="w-3 h-3" />
              </button>
            </span>
          </div>
        </div>

        <!-- Trending / hot search (respects desktopShowSearchHotwords preference) -->
        <div v-if="!query.trim() && settings.desktopShowSearchHotwords && hotItems.length > 0">
          <div class="px-2 pb-1.5 flex items-center gap-1.5 text-[11px] font-semibold text-[var(--text-tertiary)]">
            <Icon :icon="iconFlame" class="w-3.5 h-3.5 text-[#ff5e3a]" />
            <span>{{ t('desktop.search.trending') }}</span>
          </div>
          <div class="grid grid-cols-2 gap-1">
            <button
              v-for="(hot, idx) in hotItems"
              :key="hot.keyword"
              type="button"
              class="px-2.5 py-1.5 rounded-xl flex items-center gap-2 border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-left cursor-pointer min-w-0"
              @click="submitSearch(hot.keyword)"
            >
              <span
                class="w-4 text-[11px] font-bold shrink-0 text-center"
                :class="idx < 3 ? 'am-accent-text' : 'text-[var(--text-tertiary)]'"
              >
                {{ idx + 1 }}
              </span>
              <span class="text-[12.5px] font-medium text-[var(--text-primary)] truncate">{{ hot.keyword }}</span>
            </button>
          </div>
        </div>
      </div>
    </Transition>
  </div>
</template>
