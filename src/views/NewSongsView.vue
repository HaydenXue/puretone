<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconFlame from '@iconify/icons-tabler/flame';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconRefresh from '@iconify/icons-tabler/refresh';
import type { Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { useNetworkStore } from '@/stores/network';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';
import { useCollapsingTitle } from '@/composables/useCollapsingTitle';
import SongRow from '@/components/SongRow.vue';

const router = useRouter();
const network = useNetworkStore();
const player = usePlayerStore();
const { t } = useI18n();
const { compactTitleOpacity, headerGlassActive, onScroll } = useCollapsingTitle();

const songs = ref<Song[]>([]);
const loading = ref(true);
const loadError = ref(false);

const heroCovers = computed(() =>
  songs.value
    .map((s) => s.coverUrl)
    .filter((u): u is string => Boolean(u))
    .slice(0, 3),
);

function shufflePlay() {
  if (!songs.value.length) return;
  const idx = Math.floor(Math.random() * songs.value.length);
  void player.playQueue(songs.value, idx, 'shuffle');
}

async function loadNewSongs() {
  loading.value = true;
  loadError.value = false;
  try {
    songs.value = await kugouApi.getNewSongs(1, 40);
    if (!songs.value.length) loadError.value = true;
  } catch {
    songs.value = [];
    loadError.value = true;
  } finally {
    loading.value = false;
  }
}

onMounted(() => {
  void loadNewSongs();
});

watch(
  () => network.lastRecoveredAt,
  (ts) => {
    if (ts && (loadError.value || !songs.value.length)) {
      void loadNewSongs();
    }
  },
);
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
      <!-- Apple Music Editorial New Releases Stage -->
      <div class="px-4 pt-[calc(var(--safe-top)+52px)] pb-4">
        <section class="ns-hero-stage" data-newsongs-hero>
          <img
            v-if="heroCovers[0]"
            :src="heroCovers[0]"
            class="ns-hero-blur"
            alt=""
            aria-hidden="true"
          />
          <div class="ns-hero-scrim" aria-hidden="true" />

          <div class="relative z-[1] space-y-5">
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0 flex-1 space-y-2">
                <div class="inline-flex items-center gap-1.5 px-2.5 h-6 rounded-full bg-[#ff5e62]/28 text-[#ffd5d0] text-[11px] font-semibold tracking-wide">
                  <Icon :icon="iconFlame" class="w-3.5 h-3.5" />
                  <span>NEW RELEASES</span>
                </div>
                <h1 class="text-[26px] font-extrabold tracking-tight text-white leading-tight m-0">
                  新歌速递
                </h1>
                <p class="text-[12.5px] text-white/75 m-0">
                  最新上架华语与全球新歌 · {{ t('common.songsCount', { count: songs.length }) }}
                </p>
              </div>

              <!-- Staggered 3-Cover Release Deck -->
              <div class="ns-cover-stack shrink-0">
                <div v-if="heroCovers[2]" class="ns-stack-item is-back-2">
                  <img :src="heroCovers[2]" class="w-full h-full object-cover" alt="" />
                </div>
                <div v-if="heroCovers[1]" class="ns-stack-item is-back-1">
                  <img :src="heroCovers[1]" class="w-full h-full object-cover" alt="" />
                </div>
                <div class="ns-stack-item is-front">
                  <img v-if="heroCovers[0]" :src="heroCovers[0]" class="w-full h-full object-cover" alt="" />
                  <div v-else class="w-full h-full flex items-center justify-center bg-gradient-to-br from-[#ff5e62] to-[#ff9966] text-white">
                    <Icon :icon="iconFlame" class="w-8 h-8" />
                  </div>
                </div>
              </div>
            </div>

            <div class="grid grid-cols-2 gap-2.5">
              <button
                type="button"
                class="h-11 rounded-[14px] bg-white text-[#1a1218] text-[14.5px] font-bold border-0 flex items-center justify-center gap-1.5 shadow-sm am-tap disabled:opacity-45"
                :disabled="!songs.length"
                @click="player.playQueue(songs, 0)"
              >
                <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4" />
                <span>{{ t('common.playAll') }}</span>
              </button>
              <button
                type="button"
                class="h-11 rounded-[14px] bg-white/16 text-white text-[14.5px] font-semibold border border-white/18 flex items-center justify-center gap-1.5 am-tap disabled:opacity-45"
                :disabled="!songs.length"
                @click="shufflePlay"
              >
                <Icon :icon="iconArrowsShuffle" class="w-4 h-4" />
                <span>{{ t('common.shuffle') }}</span>
              </button>
            </div>
          </div>
        </section>
      </div>

      <div v-if="loading" class="px-4 space-y-2.5">
        <div v-for="i in 8" :key="i" class="h-14 rounded-2xl bg-[var(--bg-subtle)] animate-pulse" />
      </div>

      <div v-else-if="loadError && !songs.length" class="px-5 py-14 text-center space-y-3">
        <p class="text-[13.5px] text-[var(--text-secondary)] m-0">新歌列表加载失败，请检查网络后重试</p>
        <button
          type="button"
          class="px-4 h-9 rounded-full am-accent-bg text-white text-[13px] font-semibold border-0 inline-flex items-center gap-1.5 am-tap"
          @click="loadNewSongs"
        >
          <Icon :icon="iconRefresh" class="w-4 h-4" />
          <span>重新加载</span>
        </button>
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

<style scoped>
.ns-hero-stage {
  position: relative;
  overflow: hidden;
  border-radius: 26px;
  padding: 20px 18px 18px;
  background: linear-gradient(145deg, #4b1d28 0%, #241326 56%, #12121a 100%);
  box-shadow: 0 16px 36px rgba(15, 23, 42, 0.18);
}

.ns-hero-blur {
  position: absolute;
  top: -22%;
  left: -18%;
  width: 136%;
  height: 144%;
  object-fit: cover;
  opacity: 0.42;
  filter: blur(34px) saturate(1.55);
  pointer-events: none;
}

.ns-hero-scrim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  background: linear-gradient(165deg, rgba(48, 16, 26, 0.36) 0%, rgba(16, 12, 20, 0.76) 100%);
  pointer-events: none;
}

.ns-cover-stack {
  position: relative;
  width: 92px;
  height: 82px;
}

.ns-stack-item {
  position: absolute;
  width: 72px;
  height: 72px;
  border-radius: 14px;
  overflow: hidden;
  border: 1px solid rgba(255, 255, 255, 0.24);
  box-shadow: 0 8px 20px rgba(0, 0, 0, 0.34);
}

.ns-stack-item.is-front {
  right: 0;
  top: 5px;
  z-index: 3;
}

.ns-stack-item.is-back-1 {
  right: 12px;
  top: 2px;
  transform: scale(0.92) rotate(-6deg);
  opacity: 0.82;
  z-index: 2;
}

.ns-stack-item.is-back-2 {
  right: 22px;
  top: 0;
  transform: scale(0.84) rotate(-12deg);
  opacity: 0.56;
  z-index: 1;
}
</style>
