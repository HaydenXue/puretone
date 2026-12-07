<script setup lang="ts">
import { Icon } from '@iconify/vue';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconMusic from '@iconify/icons-tabler/music';
import iconDisc from '@iconify/icons-tabler/disc';
import iconTrophy from '@iconify/icons-tabler/trophy';
import iconUser from '@iconify/icons-tabler/user';
import PlaylistCover from '@/components/PlaylistCover.vue';

withDefaults(
  defineProps<{
    title: string;
    subtitle?: string;
    coverUrl?: string;
    playlistKey?: string;
    fallbackCovers?: string[];
    badge?: string;
    circle?: boolean;
    showPlay?: boolean;
    fallbackIcon?: 'music' | 'disc' | 'trophy' | 'user';
  }>(),
  {
    subtitle: '',
    coverUrl: '',
    playlistKey: '',
    fallbackCovers: undefined,
    badge: '',
    circle: false,
    showPlay: true,
    fallbackIcon: 'music',
  },
);

const emit = defineEmits<{
  open: [];
  play: [];
}>();
</script>

<template>
  <div
    class="group min-w-0 flex flex-col cursor-pointer select-none dt-spring-press"
    role="button"
    tabindex="0"
    data-desktop-cover-card
    @click="emit('open')"
    @keydown.enter.prevent="emit('open')"
  >
    <div
      class="relative aspect-square w-full overflow-hidden bg-[var(--bg-subtle)] shadow-[0_6px_20px_rgba(15,23,42,0.10)] group-hover:shadow-[0_14px_32px_rgba(15,23,42,0.18)] transition-all duration-300"
      :class="circle ? 'rounded-full' : 'rounded-[11px]'"
    >
      <PlaylistCover
        v-if="playlistKey && !circle"
        :playlist-key="playlistKey"
        :cover-url="coverUrl"
        :fallback-covers="fallbackCovers"
        :alt="title"
        class="w-full h-full transition-transform duration-500 ease-out group-hover:scale-[1.045]"
      />
      <img
        v-else-if="coverUrl"
        :src="coverUrl"
        :alt="title"
        loading="lazy"
        class="w-full h-full object-cover transition-transform duration-500 ease-out group-hover:scale-[1.045]"
      />
      <div
        v-else
        class="w-full h-full flex items-center justify-center text-[var(--text-tertiary)] bg-gradient-to-br from-[var(--bg-subtle)] to-[var(--bg-card)]"
      >
        <Icon
          :icon="
            fallbackIcon === 'user'
              ? iconUser
              : fallbackIcon === 'disc'
                ? iconDisc
                : fallbackIcon === 'trophy'
                  ? iconTrophy
                  : iconMusic
          "
          class="w-9 h-9 opacity-70"
        />
      </div>

      <!-- Subtle top-left badge -->
      <span
        v-if="badge && !circle"
        class="absolute top-2 left-2 px-2 py-0.5 rounded-full text-[10px] font-semibold text-white bg-black/52 backdrop-blur-md border border-white/20 max-w-[calc(100%-16px)] truncate shadow-xs"
      >
        {{ badge }}
      </span>

      <!-- Subtle optical hairline rim (Apple Music borderless cover feel) -->
      <div
        v-if="!circle"
        class="pointer-events-none absolute inset-0 rounded-[11px] ring-1 ring-inset ring-black/[0.06] dark:ring-white/[0.10]"
      />
      <!-- Hover subtle bottom vignette + translucent Apple Music floating play button -->
      <div
        v-if="showPlay && !circle"
        class="absolute inset-0 bg-gradient-to-t from-black/32 via-transparent to-transparent opacity-0 group-hover:opacity-100 transition-opacity duration-200 pointer-events-none"
      />
      <button
        v-if="showPlay && !circle"
        type="button"
        class="dt-spring-press absolute right-2.5 bottom-2.5 w-8.5 h-8.5 rounded-full border border-white/30 bg-black/42 text-white hover:bg-[var(--accent)] hover:text-[var(--accent-fg)] backdrop-blur-xl shadow-[0_6px_18px_rgba(0,0,0,0.28)] flex items-center justify-center opacity-0 translate-y-1.5 scale-95 group-hover:opacity-100 group-hover:translate-y-0 group-hover:scale-100 transition-all duration-200 cursor-pointer"
        aria-label="立即播放"
        @click.stop="emit('play')"
      >
        <Icon :icon="iconPlayerPlayFilled" class="w-3.5 h-3.5 translate-x-[0.5px]" />
      </button>
    </div>

    <div
      class="mt-2 min-w-0"
      :class="circle ? 'text-center px-1' : 'px-0.5'"
    >
      <div
        class="text-[13px] font-semibold text-[var(--text-primary)] truncate leading-snug group-hover:am-accent-text transition-colors"
      >
        {{ title }}
      </div>
      <div
        v-if="subtitle"
        class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5 leading-snug"
      >
        {{ subtitle }}
      </div>
    </div>
  </div>
</template>
