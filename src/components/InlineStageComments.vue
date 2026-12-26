<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconThumbUp from '@iconify/icons-tabler/thumb-up';
import iconThumbUpFilled from '@iconify/icons-tabler/thumb-up-filled';
import iconMessageCircle from '@iconify/icons-tabler/message-circle';
import iconSend from '@iconify/icons-tabler/send';
import iconRefresh from '@iconify/icons-tabler/refresh';
import type { Song, SongComment } from '@/types/music';
import { formatCompactCount, kugouApi } from '@/services/kugou/kugouEngine';
import { useAccountsStore } from '@/stores/accounts';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';
import { formatCommentTime, replaceKugouEmoticons } from '@/utils/commentFormat';

const props = withDefaults(
  defineProps<{
    song: Song | null;
    active: boolean;
    compact?: boolean;
  }>(),
  {
    compact: false,
  },
);

const accounts = useAccountsStore();
const ui = useUiStore();

const sortMode = ref<'hot' | 'newest'>('hot');
const loading = ref(false);
const loadingMore = ref(false);
const comments = ref<SongComment[]>([]);
const totalCount = ref(0);
const hasMore = ref(false);
const page = ref(1);
const specialId = ref('');
const composerText = ref('');
const sending = ref(false);

let activeMixSongId = 0;
let loadSeq = 0;

const songKey = computed(() => {
  const s = props.song;
  if (!s) return '';
  return `${s.mixSongId || ''}|${s.hash || ''}|${s.id || ''}`;
});

async function resolveMixSongId(s: Song): Promise<number | null> {
  if (s.mixSongId && s.mixSongId > 0) return s.mixSongId;
  const kw = `${s.title || ''} ${(s.artist || '').split(/[/／、,&，]+/)[0] || ''}`.trim();
  if (!kw) return null;
  const found = await kugouApi.searchSongs(kw, 1, 5).catch(() => ({ songs: [], total: 0 }));
  const matched =
    found.songs.find((item) => item.hash && s.hash && item.hash.toLowerCase() === s.hash.toLowerCase()) ||
    found.songs[0];
  return matched?.mixSongId ?? null;
}

async function fetchPage(reset: boolean) {
  const s = props.song;
  if (!s) return;
  const seq = ++loadSeq;
  if (reset) {
    loading.value = true;
    page.value = 1;
    comments.value = [];
    hasMore.value = false;
  } else {
    loadingMore.value = true;
  }
  try {
    if (!activeMixSongId || reset) {
      const id = await resolveMixSongId(s);
      if (seq !== loadSeq) return;
      activeMixSongId = id || 0;
    }
    if (!activeMixSongId) {
      comments.value = [];
      totalCount.value = 0;
      hasMore.value = false;
      return;
    }
    const targetPage = reset ? 1 : page.value + 1;
    const res = await kugouApi.getSongCommentsRanked(
      activeMixSongId,
      sortMode.value === 'hot' ? 'hot' : 'newest',
      targetPage,
    );
    if (seq !== loadSeq) return;
    if (res.specialId) specialId.value = res.specialId;
    if (res.total > 0 || reset) totalCount.value = res.total;
    comments.value = reset ? res.comments : [...comments.value, ...res.comments];
    page.value = targetPage;
    hasMore.value = res.hasMore;
  } catch {
    if (seq === loadSeq && reset) {
      comments.value = [];
      hasMore.value = false;
    }
  } finally {
    if (seq === loadSeq) {
      loading.value = false;
      loadingMore.value = false;
    }
  }
}

function switchSort(next: 'hot' | 'newest') {
  if (sortMode.value === next) return;
  echoSystem.haptic('selection');
  sortMode.value = next;
  void fetchPage(true);
}

async function handleToggleLike(item: SongComment) {
  if (!accounts.isLoggedIn) {
    ui.showToast('登录后即可点赞歌曲评论');
    return;
  }
  echoSystem.haptic('light');
  const nextLiked = !item.liked;
  item.liked = nextLiked;
  item.likeCount = Math.max(0, (item.likeCount || 0) + (nextLiked ? 1 : -1));
  try {
    await kugouApi.toggleCommentLike({
      commentId: item.id,
      specialId: specialId.value || String(activeMixSongId),
      liked: nextLiked,
    });
  } catch {
    item.liked = !nextLiked;
    item.likeCount = Math.max(0, (item.likeCount || 0) + (nextLiked ? -1 : 1));
  }
}

async function handleSendComment() {
  const content = composerText.value.trim();
  if (!content || sending.value) return;
  if (!accounts.isLoggedIn) {
    ui.showToast('请先登录酷狗账号再发表评论');
    return;
  }
  if (!activeMixSongId) {
    ui.showToast('当前歌曲暂未匹配到评论区');
    return;
  }
  sending.value = true;
  echoSystem.haptic('medium');
  try {
    const res = await kugouApi.sendSongComment({
      mixSongId: activeMixSongId,
      specialId: specialId.value || undefined,
      songName: props.song?.title || '',
      content,
    });
    if (res.ok) {
      composerText.value = '';
      ui.showToast('评论已发送');
      sortMode.value = 'newest';
      await fetchPage(true);
    } else {
      ui.showToast(res.message || '评论发送失败，请稍后重试');
    }
  } catch (err: any) {
    ui.showToast(err?.message || '评论发送失败');
  } finally {
    sending.value = false;
  }
}

watch(
  [() => props.active, songKey],
  ([act, nextKey], [, prevKey]) => {
    if (!act) return;
    if (nextKey !== prevKey || comments.value.length === 0) {
      activeMixSongId = 0;
      specialId.value = '';
      void fetchPage(true);
    }
  },
  { immediate: true },
);
</script>

<template>
  <div class="isc-root flex flex-col h-full min-h-0 text-white" data-inline-stage-comments>
    <!-- Coda-Style Translucent Comments Header (`歌曲评论` + `热门 / 最新` glass toggle) -->
    <div class="shrink-0 flex items-center justify-between gap-3 pb-3 px-1">
      <div class="flex items-baseline gap-2 min-w-0">
        <h2 class="text-[17px] font-bold tracking-tight text-white m-0">歌曲评论</h2>
        <span v-if="totalCount > 0" class="text-[12px] font-semibold text-white/58 tabular-nums">
          {{ formatCompactCount(totalCount) }}
        </span>
      </div>

      <div class="isc-seg inline-flex items-center p-0.5 rounded-full bg-white/12 border border-white/14 shrink-0">
        <button
          type="button"
          class="h-7 px-3 rounded-full border-0 text-[12px] font-semibold cursor-pointer transition-all"
          :class="sortMode === 'hot' ? 'bg-white/24 text-white shadow-xs' : 'bg-transparent text-white/65'"
          data-isc-sort-hot
          @click="switchSort('hot')"
        >
          热门
        </button>
        <button
          type="button"
          class="h-7 px-3 rounded-full border-0 text-[12px] font-semibold cursor-pointer transition-all"
          :class="sortMode === 'newest' ? 'bg-white/24 text-white shadow-xs' : 'bg-transparent text-white/65'"
          data-isc-sort-newest
          @click="switchSort('newest')"
        >
          最新
        </button>
      </div>
    </div>

    <!-- Scrollable Translucent Comments Stream over Luminous Cover Mist -->
    <div class="isc-scroll flex-1 min-h-0 overflow-y-auto pr-1 space-y-1">
      <div v-if="loading && !comments.length" class="py-16 flex flex-col items-center justify-center gap-2 text-white/62">
        <Icon :icon="iconRefresh" class="w-5 h-5 animate-spin" />
        <span class="text-[13px] font-medium">正在加载歌曲评论…</span>
      </div>

      <div
        v-else-if="!comments.length"
        class="py-16 flex flex-col items-center justify-center gap-2 text-white/55 text-center"
      >
        <Icon :icon="iconMessageCircle" class="w-8 h-8 opacity-60" />
        <span class="text-[13.5px] font-medium">暂无评论，来写下第一条感受吧</span>
      </div>

      <template v-else>
        <article
          v-for="item in comments"
          :key="item.id"
          class="isc-row px-2.5 py-3 rounded-[16px] flex items-start gap-2.5 transition-colors hover:bg-white/[0.06]"
        >
          <div class="w-8 h-8 rounded-full overflow-hidden bg-white/15 shrink-0 mt-0.5 flex items-center justify-center">
            <img
              v-if="item.userAvatar"
              :src="item.userAvatar"
              alt=""
              loading="lazy"
              referrerpolicy="no-referrer"
              class="w-full h-full object-cover"
            />
            <span v-else class="text-[12px] font-bold text-white/80">
              {{ (item.userName || '乐').slice(0, 1) }}
            </span>
          </div>

          <div class="min-w-0 flex-1">
            <div class="flex items-start justify-between gap-2">
              <div class="min-w-0">
                <div class="text-[13px] font-semibold text-white/92 truncate leading-tight">
                  {{ item.userName || '音乐听友' }}
                </div>
                <div class="text-[11px] text-white/48 mt-0.5 tabular-nums">
                  {{ formatCommentTime(item.addTime) }}
                </div>
              </div>

              <button
                type="button"
                class="bg-transparent border-0 p-1 -mr-1 inline-flex items-center gap-1 text-[11.5px] font-semibold tabular-nums cursor-pointer am-tap shrink-0"
                :class="item.liked ? 'text-[#ff4568]' : 'text-white/58 hover:text-white/88'"
                @click="handleToggleLike(item)"
              >
                <span v-if="item.likeCount > 0">{{ formatCompactCount(item.likeCount) }}</span>
                <Icon :icon="item.liked ? iconThumbUpFilled : iconThumbUp" class="w-3.5 h-3.5" />
              </button>
            </div>

            <p class="m-0 mt-1.5 text-[14px] leading-[1.58] text-white/90 break-words whitespace-pre-wrap">
              {{ replaceKugouEmoticons(item.content) }}
            </p>
          </div>
        </article>

        <div v-if="hasMore" class="pt-2 pb-4 flex justify-center">
          <button
            type="button"
            class="h-8.5 px-4 rounded-full bg-white/12 hover:bg-white/18 border border-white/15 text-white/88 text-[12px] font-semibold cursor-pointer am-tap"
            :disabled="loadingMore"
            @click="fetchPage(false)"
          >
            {{ loadingMore ? '加载中…' : '加载更多评论' }}
          </button>
        </div>
      </template>
    </div>

    <!-- Bottom Translucent Composer Input (Matches Coda 4th Phone!) -->
    <form
      class="shrink-0 pt-2.5 flex items-center gap-2"
      @submit.prevent="handleSendComment"
    >
      <input
        v-model="composerText"
        type="text"
        maxlength="240"
        placeholder="写下你的感受…"
        class="flex-1 min-w-0 h-10 px-4 rounded-full bg-white/12 border border-white/16 text-[13.5px] text-white placeholder:text-white/48 outline-none focus:bg-white/16 transition-colors"
        data-isc-composer-input
      />
      <button
        type="submit"
        class="w-10 h-10 rounded-full border-0 flex items-center justify-center shrink-0 cursor-pointer am-tap transition-all"
        :class="composerText.trim() ? 'bg-white text-[#10131e] shadow-md' : 'bg-white/14 text-white/50'"
        :disabled="!composerText.trim() || sending"
        aria-label="发送评论"
      >
        <Icon :icon="iconSend" class="w-4 h-4" />
      </button>
    </form>
  </div>
</template>

<style scoped>
.isc-scroll {
  -webkit-overflow-scrolling: touch;
  scrollbar-width: none;
  -webkit-mask-image: linear-gradient(180deg, transparent 0%, #000 3%, #000 94%, transparent 100%);
  mask-image: linear-gradient(180deg, transparent 0%, #000 3%, #000 94%, transparent 100%);
}
.isc-scroll::-webkit-scrollbar {
  display: none;
}
.isc-row + .isc-row {
  border-top: 0.5px solid rgba(255, 255, 255, 0.08);
}
</style>
