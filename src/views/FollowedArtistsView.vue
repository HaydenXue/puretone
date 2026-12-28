<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { safeRouterBack } from '@/utils/navigation';
import { Icon } from '@iconify/vue';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconSearch from '@iconify/icons-tabler/search';
import iconX from '@iconify/icons-tabler/x';
import iconUserHeart from '@iconify/icons-tabler/user-heart';
import iconUserCheck from '@iconify/icons-tabler/user-check';
import iconRefresh from '@iconify/icons-tabler/refresh';
import type { ArtistSummary } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { useAccountsStore } from '@/stores/accounts';
import { useUiStore } from '@/stores/ui';
import { useCollapsingTitle } from '@/composables/useCollapsingTitle';
import { echoSystem } from '@/native/echoSystem';

const router = useRouter();
const accounts = useAccountsStore();
const ui = useUiStore();
const { scrollContainerRef, largeTitleOpacity, compactTitleOpacity, headerGlassActive, onScroll } = useCollapsingTitle();

const loading = ref(false);
const errorText = ref('');
const artists = ref<ArtistSummary[]>([]);
const filterQuery = ref('');
const unfollowingIds = ref<Record<string, boolean>>({});

const filteredArtists = computed(() => {
  const kw = filterQuery.value.trim().toLowerCase();
  if (!kw) return artists.value;
  return artists.value.filter((a) => a.name.toLowerCase().includes(kw));
});

function formatFansCount(n: number): string {
  if (!Number.isFinite(n) || n <= 0) return '';
  if (n >= 100_000_000) return `${(n / 100_000_000).toFixed(1)}亿粉丝`;
  if (n >= 10_000) return `${(n / 10_000).toFixed(1)}万粉丝`;
  return `${n} 粉丝`;
}

async function loadFollowedArtists() {
  if (!accounts.isLoggedIn) {
    artists.value = [];
    errorText.value = '';
    return;
  }
  loading.value = true;
  errorText.value = '';
  try {
    artists.value = await kugouApi.getFollowedArtists();
  } catch (e: any) {
    errorText.value = e?.message || '获取关注歌手列表失败，请下拉或点击刷新重试';
  } finally {
    loading.value = false;
  }
}

function openArtist(artist: ArtistSummary) {
  echoSystem.haptic('light');
  void router.push({
    path: `/artist/${encodeURIComponent(artist.id)}`,
    query: {
      name: artist.name,
      avatar: artist.avatar,
    },
  });
}

async function handleUnfollow(artist: ArtistSummary) {
  if (unfollowingIds.value[artist.id]) return;
  echoSystem.haptic('medium');
  unfollowingIds.value = { ...unfollowingIds.value, [artist.id]: true };
  try {
    const ok = await kugouApi.setArtistFollow(artist.id, false);
    if (ok) {
      artists.value = artists.value.filter((a) => a.id !== artist.id);
      ui.showToast(`已取消关注 ${artist.name}`);
    } else {
      ui.showToast('取消关注失败，请稍后重试');
    }
  } catch {
    ui.showToast('取消关注失败，请检查网络');
  } finally {
    const next = { ...unfollowingIds.value };
    delete next[artist.id];
    unfollowingIds.value = next;
  }
}

onMounted(() => {
  void loadFollowedArtists();
});

watch(
  () => accounts.activeAccount?.userid,
  () => {
    void loadFollowedArtists();
  },
);
</script>

<template>
  <div class="h-full flex flex-col relative" data-followed-artists-view>
    <!-- Translucent Collapsing Top Header -->
    <header
      class="am-header-glass fixed top-0 left-0 right-0 z-20 pt-[var(--safe-top)] transition-colors duration-200"
      :class="headerGlassActive ? 'is-scrolled' : ''"
    >
      <div class="h-12 px-3 flex items-center justify-between gap-2">
        <button
          type="button"
          class="h-9 px-2 rounded-full bg-transparent border-0 inline-flex items-center gap-0.5 am-accent-text text-[15px] font-medium am-tap shrink-0"
          @click="safeRouterBack(router, '/')"
        >
          <Icon :icon="iconChevronLeft" class="w-5 h-5" />
          <span>资料库</span>
        </button>

        <div
          class="text-[16px] font-semibold text-[var(--text-primary)] truncate transition-opacity duration-150"
          :style="{ opacity: compactTitleOpacity }"
        >
          关注的歌手
        </div>

        <button
          type="button"
          class="w-9 h-9 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] am-tap shrink-0"
          :disabled="loading"
          aria-label="刷新"
          @click="echoSystem.haptic('light'); loadFollowedArtists()"
        >
          <Icon :icon="iconRefresh" class="w-4.5 h-4.5" :class="loading ? 'animate-spin' : ''" />
        </button>
      </div>
    </header>

    <div
      ref="scrollContainerRef"
      class="flex-1 am-scroll pt-[calc(var(--safe-top)+52px)] pb-[calc(var(--safe-bottom)+148px)] px-5"
      @scroll="onScroll"
    >
      <div class="mb-4" :style="{ opacity: largeTitleOpacity }">
        <h1 class="text-[30px] font-bold tracking-tight text-[var(--text-primary)] leading-tight m-0">
          关注的歌手
        </h1>
        <p class="text-[13px] text-[var(--text-secondary)] mt-1 mb-0 tabular-nums">
          {{ accounts.isLoggedIn ? `已关注 ${artists.length} 位歌手 · 与酷狗账号同步` : '登录后同步你关注的酷狗歌手' }}
        </p>
      </div>

      <!-- Logged-out state -->
      <div
        v-if="!accounts.isLoggedIn"
        class="mt-8 rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] p-6 text-center space-y-3"
      >
        <div class="w-13 h-13 rounded-2xl bg-[var(--accent)]/12 am-accent-text mx-auto flex items-center justify-center">
          <Icon :icon="iconUserHeart" class="w-7 h-7" />
        </div>
        <div class="text-[16px] font-bold text-[var(--text-primary)]">登录查看已关注的歌手</div>
        <p class="text-[13px] text-[var(--text-secondary)] leading-relaxed m-0">
          登录后自动拉取你在酷狗概念版关注的全部歌手，点击可直达歌手专辑与热门单曲。
        </p>
        <button
          type="button"
          class="h-10.5 px-6 rounded-full am-accent-bg text-[var(--accent-fg)] text-[14px] font-semibold border-0 am-tap"
          @click="ui.loginModalOpen = true"
        >
          立即登录
        </button>
      </div>

      <template v-else>
        <!-- Quick Filter Bar -->
        <div
          v-if="artists.length > 0"
          class="h-10 px-3.5 rounded-[13px] bg-[var(--bg-card)] border border-[var(--hairline)] flex items-center gap-2 mb-4"
        >
          <Icon :icon="iconSearch" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0" />
          <input
            v-model="filterQuery"
            type="text"
            placeholder="筛选已关注歌手"
            class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[14px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
          />
          <button
            v-if="filterQuery"
            type="button"
            class="w-5 h-5 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] am-tap"
            @click="filterQuery = ''"
          >
            <Icon :icon="iconX" class="w-3 h-3" />
          </button>
        </div>

        <!-- Loading Skeleton -->
        <div v-if="loading && !artists.length" class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 gap-3.5">
          <div
            v-for="i in 6"
            :key="i"
            class="rounded-[20px] bg-[var(--bg-card)] border border-[var(--hairline)] p-4 flex flex-col items-center gap-2.5"
          >
            <div class="w-20 h-20 rounded-full bg-[var(--bg-subtle)] animate-pulse" />
            <div class="h-3.5 w-20 rounded bg-[var(--bg-subtle)] animate-pulse" />
            <div class="h-7 w-18 rounded-full bg-[var(--bg-subtle)] animate-pulse" />
          </div>
        </div>

        <!-- Error State -->
        <div
          v-else-if="errorText && !artists.length"
          class="rounded-[20px] bg-[var(--bg-card)] border border-[var(--hairline)] p-6 text-center space-y-3"
        >
          <p class="text-[13.5px] text-[var(--text-secondary)] m-0">{{ errorText }}</p>
          <button
            type="button"
            class="h-9.5 px-5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13.5px] font-semibold border-0 am-tap"
            @click="loadFollowedArtists"
          >
            重新加载
          </button>
        </div>

        <!-- Empty State -->
        <div
          v-else-if="!filteredArtists.length"
          class="mt-6 rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] p-7 text-center space-y-2"
        >
          <div class="w-12 h-12 rounded-2xl bg-[var(--bg-subtle)] text-[var(--text-tertiary)] mx-auto flex items-center justify-center">
            <Icon :icon="iconUserHeart" class="w-6 h-6" />
          </div>
          <div class="text-[15px] font-semibold text-[var(--text-primary)]">
            {{ filterQuery ? '未找到匹配的歌手' : '还没有关注的歌手' }}
          </div>
          <p class="text-[12.5px] text-[var(--text-secondary)] m-0 leading-relaxed">
            {{ filterQuery ? '试试其他关键词' : '在任意歌手详情页点击「关注」后，都会同步展示在这里。' }}
          </p>
        </div>

        <!-- Apple Music Circular Artist Grid -->
        <div v-else class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 gap-3.5" data-followed-artists-grid>
          <div
            v-for="artist in filteredArtists"
            :key="artist.id"
            class="rounded-[20px] bg-[var(--bg-card)] border border-[var(--hairline)] p-3.5 flex flex-col items-center text-center shadow-xs"
            data-followed-artist-card
          >
            <button
              type="button"
              class="w-full bg-transparent border-0 p-0 flex flex-col items-center am-tap"
              @click="openArtist(artist)"
            >
              <div class="w-20 h-20 rounded-full overflow-hidden bg-[var(--bg-subtle)] shadow-sm shrink-0">
                <img
                  v-if="artist.avatar"
                  :src="artist.avatar"
                  :alt="artist.name"
                  class="w-full h-full object-cover"
                  loading="lazy"
                />
                <div v-else class="w-full h-full flex items-center justify-center text-[var(--text-tertiary)]">
                  <Icon :icon="iconUserHeart" class="w-8 h-8" />
                </div>
              </div>
              <div class="mt-2.5 text-[14.5px] font-semibold text-[var(--text-primary)] leading-snug line-clamp-1 w-full">
                {{ artist.name }}
              </div>
              <div
                v-if="formatFansCount(artist.fansCount)"
                class="text-[11px] text-[var(--text-secondary)] mt-0.5 tabular-nums truncate w-full"
              >
                {{ formatFansCount(artist.fansCount) }}
              </div>
            </button>

            <button
              type="button"
              class="mt-2.5 h-7.5 px-3 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 am-tap disabled:opacity-50"
              :disabled="Boolean(unfollowingIds[artist.id])"
              data-followed-artist-unfollow-btn
              @click="handleUnfollow(artist)"
            >
              <Icon :icon="iconUserCheck" class="w-3.5 h-3.5 am-accent-text" />
              <span>{{ unfollowingIds[artist.id] ? '处理中…' : '已关注' }}</span>
            </button>
          </div>
        </div>
      </template>
    </div>
  </div>
</template>
