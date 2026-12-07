<script setup lang="ts">
import { ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconMovie from '@iconify/icons-tabler/movie';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import type { MvVideoInfo } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';
import { useDesktopStore } from '../desktopState';

const desktop = useDesktopStore();
const player = usePlayerStore();
const { t } = useI18n();

const loading = ref(false);
const mvInfo = ref<MvVideoInfo | null>(null);
const selectedStreamUrl = ref('');
const errorText = ref('');

watch(
  () => desktop.mvModalSong,
  async (song) => {
    mvInfo.value = null;
    selectedStreamUrl.value = '';
    errorText.value = '';
    if (!song) return;

    loading.value = true;
    try {
      const info = await kugouApi.resolveSongMvVideo(song);
      if (!info || !info.streamUrls.length) {
        errorText.value = t('desktop.mv.notFound');
        return;
      }
      mvInfo.value = info;
      selectedStreamUrl.value = info.streamUrls[0].url;
      if (player.isPlaying) {
        await player.togglePlay();
      }
    } catch {
      errorText.value = t('desktop.mv.loadFailed');
    } finally {
      loading.value = false;
    }
  },
);
</script>

<template>
  <Transition name="dt-popover">
    <div
      v-if="desktop.mvModalSong"
      class="fixed inset-0 z-[150] bg-black/68 backdrop-blur-xl flex items-center justify-center p-6 select-none"
      data-desktop-mv-modal
      @click="desktop.closeMvModal()"
    >
      <div
        class="dt-popover w-full max-w-[880px] rounded-[26px] overflow-hidden shadow-2xl border border-white/15 flex flex-col"
        @click.stop
      >
        <header class="px-5 py-3.5 flex items-center justify-between gap-4 border-b border-[var(--hairline)]">
          <div class="flex items-center gap-2.5 min-w-0">
            <span class="dt-icon-badge" style="background: linear-gradient(135deg, #fa2d48 0%, #f97316 100%)">
              <Icon :icon="iconMovie" class="w-4 h-4" />
            </span>
            <div class="min-w-0">
              <h3 class="text-[14.5px] font-bold text-[var(--text-primary)] truncate m-0">
                {{ mvInfo?.title || desktop.mvModalSong.title }}
              </h3>
              <p class="text-[11.5px] text-[var(--text-secondary)] truncate m-0">
                {{ mvInfo?.artist || desktop.mvModalSong.artist }}
              </p>
            </div>
          </div>

          <div class="flex items-center gap-2 shrink-0">
            <div v-if="mvInfo?.streamUrls.length" class="dt-seg-group p-0.5 rounded-full flex items-center gap-0.5">
              <button
                v-for="opt in mvInfo.streamUrls"
                :key="opt.url"
                type="button"
                class="h-6.5 px-2.5 rounded-full border-0 text-[11px] font-semibold cursor-pointer transition-all"
                :class="
                  selectedStreamUrl === opt.url
                    ? 'dt-seg-active am-accent-text'
                    : 'bg-transparent text-[var(--text-secondary)]'
                "
                @click="selectedStreamUrl = opt.url"
              >
                {{ opt.label }}
              </button>
            </div>

            <button
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              @click="desktop.closeMvModal()"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </div>
        </header>

        <div class="relative aspect-video w-full bg-black flex items-center justify-center">
          <div v-if="loading" class="text-white/75 text-[13px] flex flex-col items-center gap-2">
            <Icon :icon="iconPlayerPlayFilled" class="w-8 h-8 animate-pulse" />
            <span>{{ t('common.loading') }}</span>
          </div>
          <div v-else-if="errorText" class="text-white/70 text-[13.5px] px-6 text-center">
            {{ errorText }}
          </div>
          <video
            v-else-if="selectedStreamUrl"
            :key="selectedStreamUrl"
            :src="selectedStreamUrl"
            :poster="mvInfo?.coverUrl || desktop.mvModalSong.coverUrl"
            controls
            autoplay
            playsinline
            class="w-full h-full object-contain bg-black"
          />
        </div>
      </div>
    </div>
  </Transition>
</template>
