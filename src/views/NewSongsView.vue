<script setup lang="ts">
import { onMounted, ref } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconFlame from '@iconify/icons-tabler/flame';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import type { Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';
import { useCollapsingTitle } from '@/composables/useCollapsingTitle';
import SongRow from '@/components/SongRow.vue';

const router = useRouter();
const player = usePlayerStore();
const { t } = useI18n();
const { compactTitleOpacity, headerGlassActive, onScroll } = useCollapsingTitle();

const songs = ref<Song[]>([]);
const loading = ref(true);

function shufflePlay() {
  if (!songs.value.length) return;
  const idx = Math.floor(Math.random() * songs.value.length);
  void player.playQueue(songs.value, idx, 'shuffle');
}

onMounted(async () => {
  try {
    songs.value = await kugouApi.getNewSongs(1, 40);
  } catch {
    songs.value = [];
  } finally {
    loading.value = false;
  }
});
</script>

<template>
  <div class="h-full flex flex-col relative bg-[var(--bg-canvas)]">
    <header class="sticky-bar" :class="{ 'sticky-glass': headerGlassActive }">
      <div class="h-11 px-3 flex items-center justify-between gap-2">
        <button
          type="button"
          class="flex items-center gap-0.5 text-[16px] font-medium am-accent-text bg-transparent border-0 p-1 am-tap shrink-0"
          @click="router.back()"
        >
          <Icon :icon="iconChevronLeft" class="w-6 h-6" />
          <span>{{ t('common.back') }}</span>
        </button>
        <span
          class="text-[16px] font-semibold truncate flex-1 text-center text-[var(--text-primary)] pointer-events-none"
          :style="{ opacity: compactTitleOpacity }"
        >
          新歌速递
        </span>
        <span class="w-12 shrink-0" />
      </div>
    </header>

    <div class="flex-1 am-scroll pb-48" @scroll.passive="onScroll">
      <div class="px-5 pt-[calc(var(--safe-top)+56px)] pb-5 text-center">
        <div class="w-40 h-40 mx-auto rounded-[18px] bg-gradient-to-br from-[#ff5e62] to-[#ff9966] shadow-xl flex flex-col items-center justify-center text-white">
          <Icon :icon="iconFlame" class="w-10 h-10 mb-1.5" />
          <span class="text-[22px] font-bold tracking-tight">新歌速递</span>
        </div>
        <p class="text-[13px] text-[var(--text-secondary)] mt-3">
          最新上架华语与全球新歌 · {{ t('common.songsCount', { count: songs.length }) }}
        </p>

        <div class="grid grid-cols-2 gap-3 mt-4 max-w-sm mx-auto">
          <button
            type="button"
            class="h-11 rounded-[14px] am-accent-bg text-white text-[15px] font-semibold border-0 flex items-center justify-center gap-1.5 shadow-xs am-tap"
            :disabled="!songs.length"
            @click="player.playQueue(songs, 0)"
          >
            <Icon :icon="iconPlayerPlayFilled" class="w-4.5 h-4.5" />
            <span>{{ t('common.playAll') }}</span>
          </button>
          <button
            type="button"
            class="h-11 rounded-[14px] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[15px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap"
            :disabled="!songs.length"
            @click="shufflePlay"
          >
            <Icon :icon="iconArrowsShuffle" class="w-4.5 h-4.5 am-accent-text" />
            <span>{{ t('common.shuffle') }}</span>
          </button>
        </div>
      </div>

      <div v-if="loading" class="px-5 space-y-2.5">
        <div v-for="i in 8" :key="i" class="h-14 rounded-xl bg-[var(--bg-subtle)] animate-pulse" />
      </div>

      <div v-else class="divide-y divide-[var(--hairline)] px-2">
        <SongRow
          v-for="(song, idx) in songs"
          :key="song.id"
          :song="song"
          :index="idx"
          :active="player.currentSong?.hash === song.hash"
          @play="player.playQueue(songs, idx)"
        />
      </div>
    </div>
  </div>
</template>
