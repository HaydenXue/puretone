<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconThumbUp from '@iconify/icons-tabler/thumb-up';
import iconThumbUpFilled from '@iconify/icons-tabler/thumb-up-filled';
import iconMessageCircle from '@iconify/icons-tabler/message-circle';
import iconSend from '@iconify/icons-tabler/send';
import iconMusic from '@iconify/icons-tabler/music';
import iconRefresh from '@iconify/icons-tabler/refresh';
import type {
  CommentHotwordTag,
  SongComment,
} from '@/types/music';
import { formatCompactCount, kugouApi } from '@/services/kugou/kugouEngine';
import {
  extractArtistRefsFromSong,
  navigateToArtistRef,
} from '@/services/playback/artistNavigation';
import { useAccountsStore } from '@/stores/accounts';
import { useNetworkStore } from '@/stores/network';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { echoSystem } from '@/native/echoSystem';
import {
  formatCommentTime,
  parseFloorReplyContent,
  replaceKugouEmoticons,
  type ParsedFloorReply,
} from '@/utils/commentFormat';

type CommentSubMode = 'all' | 'hot' | 'newest' | 'hotword';

interface FloorState {
  open: boolean;
  loading: boolean;
  replies: SongComment[];
  page: number;
  hasMore: boolean;
}

const router = useRouter();
const accounts = useAccountsStore();
const network = useNetworkStore();
const ui = useUiStore();
const { t, effectiveLocale } = useI18n();

const commentsScrollRef = ref<HTMLElement | null>(null);
const subMode = ref<CommentSubMode>('all');
const subModeOptions = computed<Array<{ id: CommentSubMode; label: string }>>(() => [
  { id: 'all', label: t('comments.all') },
  { id: 'hot', label: t('comments.hot') },
  { id: 'newest', label: t('comments.newest') },
  { id: 'hotword', label: t('comments.hotword') },
]);
const loading = ref(false);
const switchingSubMode = ref(false);
const loadingMore = ref(false);
const comments = ref<SongComment[]>([]);
const totalCount = ref(0);
const hasMore = ref(false);
const page = ref(1);
const specialId = ref('');

interface CommentBucketSnapshot {
  comments: SongComment[];
  page: number;
  hasMore: boolean;
}
const commentBuckets = new Map<string, CommentBucketSnapshot>();

function currentBucketKey(mode: CommentSubMode = subMode.value, hotword: string = selectedHotword.value): string {
  return mode === 'hotword' ? `hotword:${hotword}` : mode;
}

function saveCurrentBucket(mode: CommentSubMode = subMode.value, hotword: string = selectedHotword.value) {
  commentBuckets.set(currentBucketKey(mode, hotword), {
    comments: comments.value,
    page: page.value,
    hasMore: hasMore.value,
  });
}

const hotwords = ref<CommentHotwordTag[]>([]);
const selectedHotword = ref('');
const floorStates = ref<Record<string, FloorState>>({});

// Composer state
const composerText = ref('');
const sending = ref(false);
const replyTarget = ref<SongComment | null>(null);
const replyParentCommentId = ref<string | null>(null);

const song = computed(() => ui.commentsSheetSong);
const artistRefs = computed(() => (song.value ? extractArtistRefsFromSong(song.value) : []));
const resolvedAlbumCover = computed(() => song.value?.coverUrl || '');

const dragSheet = useDraggableSheet({
  scrollElRef: commentsScrollRef,
  onDismiss: () => {
    ui.commentsSheetSong = null;
  },
});

async function resolveMixSongId(): Promise<number | null> {
  const s = song.value;
  if (!s) return null;
  if (s.mixSongId && s.mixSongId > 0) return s.mixSongId;
  const found = await kugouApi.searchSongs(`${s.title} ${s.artist}`, 1, 5).catch(() => ({ songs: [], total: 0 }));
  const matched =
    found.songs.find((item) => item.hash && s.hash && item.hash.toLowerCase() === s.hash.toLowerCase()) ||
    found.songs[0];
  return matched?.mixSongId ?? null;
}

let activeMixSongId = 0;
let sheetSessionSeq = 0;

async function fetchComments(reset = true, forceRefresh = false) {
  const s = song.value;
  if (!s) return;
  const reqSeq = sheetSessionSeq;
  const targetMode = subMode.value;
  const targetHotword = selectedHotword.value;
  const bucketKey = currentBucketKey(targetMode, targetHotword);

  if (reset) {
    if (!forceRefresh) {
      const cached = commentBuckets.get(bucketKey);
      if (cached) {
        comments.value = cached.comments;
        page.value = cached.page;
        hasMore.value = cached.hasMore;
        loading.value = false;
        switchingSubMode.value = false;
        return;
      }
    }
    page.value = 1;
    if (comments.value.length > 0) {
      switchingSubMode.value = true;
      loading.value = false;
    } else {
      loading.value = true;
      switchingSubMode.value = false;
    }
  } else {
    if (loadingMore.value || !hasMore.value) return;
    loadingMore.value = true;
    page.value += 1;
  }

  try {
    if (!activeMixSongId) {
      const resolved = await resolveMixSongId();
      if (reqSeq !== sheetSessionSeq || currentBucketKey() !== bucketKey) return;
      if (!resolved) {
        totalCount.value = 0;
        hasMore.value = false;
        if (reset) comments.value = [];
        return;
      }
      activeMixSongId = resolved;
    }

    let res;
    if (targetMode === 'hot') {
      res = await kugouApi.getSongCommentsRanked(activeMixSongId, 'hot', page.value);
    } else if (targetMode === 'newest') {
      res = await kugouApi.getSongCommentsRanked(activeMixSongId, 'newest', page.value);
    } else if (targetMode === 'hotword') {
      if (!targetHotword) {
        comments.value = [];
        hasMore.value = false;
        return;
      }
      res = await kugouApi.getSongCommentsByHotword(activeMixSongId, targetHotword, page.value);
    } else {
      res = await kugouApi.getSongComments(activeMixSongId, page.value);
      if (reset) {
        hotwords.value = res.hotwords;
        if (!selectedHotword.value && res.hotwords.length) {
          selectedHotword.value = res.hotwords[0].word;
        }
      }
    }

    if (reqSeq !== sheetSessionSeq || currentBucketKey() !== bucketKey) return;
    if (res.specialId) specialId.value = res.specialId;
    if (res.total > 0 && (targetMode === 'all' || !totalCount.value)) {
      totalCount.value = res.total;
    }
    hasMore.value = res.hasMore;
    if (reset) {
      comments.value = res.comments;
    } else {
      const existing = new Set(comments.value.map((c) => c.id));
      comments.value = [...comments.value, ...res.comments.filter((c) => !existing.has(c.id))];
    }
    saveCurrentBucket(targetMode, targetHotword);
  } catch {
    if (reqSeq === sheetSessionSeq && currentBucketKey() === bucketKey && reset && !comments.value.length) {
      comments.value = [];
    }
    hasMore.value = false;
  } finally {
    if (reqSeq === sheetSessionSeq && currentBucketKey() === bucketKey) {
      loading.value = false;
      switchingSubMode.value = false;
      loadingMore.value = false;
    }
  }
}

watch(
  () => ui.commentsSheetSong,
  (next) => {
    if (!next) return;
    ++sheetSessionSeq;
    dragSheet.reset();
    commentBuckets.clear();
    comments.value = [];
    floorStates.value = {};
    switchingSubMode.value = false;
    subMode.value = 'all';
    selectedHotword.value = '';
    hotwords.value = [];
    replyTarget.value = null;
    composerText.value = '';
    specialId.value = '';
    activeMixSongId = next.mixSongId || 0;
    totalCount.value = 0;
    if (commentsScrollRef.value) commentsScrollRef.value.scrollTop = 0;
    void fetchComments(true, true);
  },
  { immediate: true },
);

function switchSubMode(next: CommentSubMode) {
  if (subMode.value === next) return;
  echoSystem.haptic('selection');
  subMode.value = next;
  if (next === 'hotword' && !selectedHotword.value && hotwords.value.length) {
    selectedHotword.value = hotwords.value[0].word;
  }
  void fetchComments(true);
}

function selectHotword(word: string) {
  echoSystem.haptic('selection');
  const changed = selectedHotword.value !== word || subMode.value !== 'hotword';
  selectedHotword.value = word;
  subMode.value = 'hotword';
  ui.commentsSheetTab = 'comments';
  if (changed) void fetchComments(true);
}

async function toggleFloorReplies(cmt: SongComment) {
  echoSystem.haptic('selection');
  const existing = floorStates.value[cmt.id];
  if (existing && existing.open) {
    floorStates.value = { ...floorStates.value, [cmt.id]: { ...existing, open: false } };
    return;
  }
  if (existing && existing.replies.length > 0) {
    floorStates.value = { ...floorStates.value, [cmt.id]: { ...existing, open: true } };
    return;
  }
  const spId = cmt.specialId || specialId.value;
  if (!spId) {
    ui.showToast(t('comments.empty'));
    return;
  }

  floorStates.value = {
    ...floorStates.value,
    [cmt.id]: { open: true, loading: true, replies: [], page: 1, hasMore: false },
  };
  try {
    const res = await kugouApi.getCommentFloorReplies({
      specialId: spId,
      tid: cmt.tid,
      mixSongId: activeMixSongId || undefined,
      page: 1,
      pagesize: 15,
    });
    floorStates.value = {
      ...floorStates.value,
      [cmt.id]: { open: true, loading: false, replies: res.replies, page: 1, hasMore: res.hasMore },
    };
  } catch {
    floorStates.value = {
      ...floorStates.value,
      [cmt.id]: { open: true, loading: false, replies: [], page: 1, hasMore: false },
    };
  }
}

async function loadMoreFloorReplies(cmt: SongComment) {
  const st = floorStates.value[cmt.id];
  const spId = cmt.specialId || specialId.value;
  if (!st || st.loading || !st.hasMore || !spId) return;
  floorStates.value = { ...floorStates.value, [cmt.id]: { ...st, loading: true } };
  try {
    const nextPage = st.page + 1;
    const res = await kugouApi.getCommentFloorReplies({
      specialId: spId,
      tid: cmt.tid,
      mixSongId: activeMixSongId || undefined,
      page: nextPage,
      pagesize: 15,
    });
    floorStates.value = {
      ...floorStates.value,
      [cmt.id]: {
        open: true,
        loading: false,
        replies: [...st.replies, ...res.replies],
        page: nextPage,
        hasMore: res.hasMore,
      },
    };
  } catch {
    floorStates.value = { ...floorStates.value, [cmt.id]: { ...st, loading: false } };
  }
}

const likingIds = ref<Record<string, boolean>>({});

async function handleToggleCommentLike(target: SongComment) {
  if (!accounts.isLoggedIn) {
    ui.loginModalOpen = true;
    return;
  }
  const spId = target.specialId || specialId.value;
  if (!spId || likingIds.value[target.id]) return;

  echoSystem.haptic('light');
  const prevLiked = Boolean(target.liked);
  const prevCount = target.likeCount;
  const nextLiked = !prevLiked;

  target.liked = nextLiked;
  target.likeCount = Math.max(0, prevCount + (nextLiked ? 1 : -1));
  likingIds.value = { ...likingIds.value, [target.id]: true };

  try {
    const res = await kugouApi.toggleCommentLike({
      specialId: spId,
      commentId: target.id,
      liked: nextLiked,
    });
    if (!res.ok) {
      target.liked = prevLiked;
      target.likeCount = prevCount;
      ui.showToast(res.message || t('comments.sendFailed'));
    } else {
      if (typeof res.isLiked === 'boolean' && res.isLiked !== target.liked) {
        target.liked = res.isLiked;
        target.likeCount = Math.max(0, prevCount + (res.isLiked ? 1 : -1));
      }
      saveCurrentBucket();
    }
  } catch {
    target.liked = prevLiked;
    target.likeCount = prevCount;
  } finally {
    const nextMap = { ...likingIds.value };
    delete nextMap[target.id];
    likingIds.value = nextMap;
  }
}

function getFormattedFloorReply(rep: SongComment, parent: SongComment): ParsedFloorReply {
  return parseFloorReplyContent(rep.content, {
    pid: rep.pid,
    parentUserName: parent.userName,
    parentContent: parent.content,
    explicitReplyTo: rep.replyToUser,
  });
}

function startReply(target: SongComment, parentCmt?: SongComment) {
  if (!accounts.isLoggedIn) {
    ui.loginModalOpen = true;
    return;
  }
  echoSystem.haptic('selection');
  if (parentCmt) {
    const parsed = getFormattedFloorReply(target, parentCmt);
    replyParentCommentId.value = parentCmt.id;
    replyTarget.value = {
      ...target,
      tid: parentCmt.tid,
      specialId: target.specialId || parentCmt.specialId || specialId.value,
      content: parsed.body || target.content,
    };
  } else {
    replyParentCommentId.value = target.id;
    replyTarget.value = target;
  }
}

async function submitComment() {
  if (!accounts.isLoggedIn) {
    ui.loginModalOpen = true;
    return;
  }
  const text = composerText.value.trim();
  if (!text || sending.value || !song.value) return;
  sending.value = true;
  echoSystem.haptic('medium');
  try {
    const target = replyTarget.value;
    let res: { ok: boolean; message?: string };
    if (target) {
      const spId = target.specialId || specialId.value;
      if (!spId) {
        ui.showToast(t('comments.sendFailed'));
        return;
      }
      res = await kugouApi.sendFloorReply({
        specialId: spId,
        tid: target.tid,
        songName: song.value.title,
        content: text,
        replyUserName: target.userName,
        replyContent: target.content.slice(0, 40),
      });
    } else {
      res = await kugouApi.sendSongComment({
        mixSongId: activeMixSongId || song.value.mixSongId,
        specialId: specialId.value || undefined,
        songName: song.value.title,
        content: text,
      });
    }
    if (res.ok) {
      ui.showToast(t('comments.sentOk'));
      composerText.value = '';
      if (target) {
        const threadKey = replyParentCommentId.value || target.id;
        const isSubReply = Boolean(replyParentCommentId.value && replyParentCommentId.value !== target.id);
        const prev = floorStates.value[threadKey];
        const optimistic: SongComment = {
          id: `local-${Date.now()}`,
          tid: target.tid,
          pid: isSubReply ? target.id : '0',
          specialId: target.specialId || specialId.value,
          userName: accounts.activeAccount?.nickname || 'Me',
          userAvatar: accounts.activeAccount?.avatar || '',
          isVip: Boolean(accounts.activeAccount?.isVip),
          content: text,
          addTime: 'Just now',
          likeCount: 0,
          replyCount: 0,
          replyToUser: isSubReply ? target.userName : undefined,
        };
        floorStates.value = {
          ...floorStates.value,
          [threadKey]: {
            open: true,
            loading: false,
            replies: [optimistic, ...(prev?.replies || [])],
            page: prev?.page || 1,
            hasMore: prev?.hasMore || false,
          },
        };
        replyTarget.value = null;
        replyParentCommentId.value = null;
      } else {
        const optimistic: SongComment = {
          id: `local-${Date.now()}`,
          tid: `local-${Date.now()}`,
          specialId: specialId.value || undefined,
          userName: accounts.activeAccount?.nickname || 'Me',
          userAvatar: accounts.activeAccount?.avatar || '',
          isVip: Boolean(accounts.activeAccount?.isVip),
          content: text,
          addTime: 'Just now',
          likeCount: 0,
          replyCount: 0,
        };
        comments.value = [optimistic, ...comments.value];
        totalCount.value += 1;
        saveCurrentBucket();
      }
    } else {
      ui.showToast(res.message || t('comments.sendFailed'), 3000);
    }
  } catch (e: any) {
    ui.showToast(e?.message || t('comments.sendFailed'), 3000);
  } finally {
    sending.value = false;
  }
}

async function openArtist(idx = 0) {
  const refItem = artistRefs.value[idx];
  if (!refItem) return;
  echoSystem.haptic('light');
  await navigateToArtistRef(refItem, router, ui, {
    resolving: t('artist.resolving'),
    notFound: t('artist.notFound'),
  });
}

watch(
  () => network.lastRecoveredAt,
  (ts) => {
    if (!ts || !song.value || loading.value) return;
    if (!comments.value.length) {
      void fetchComments(true);
    }
  },
);
</script>

<template>
  <Transition name="lg-modal" appear>
    <div
      v-if="song"
      class="fixed inset-0 z-[92] flex flex-col justify-end lg-scrim"
      @click="ui.commentsSheetSong = null"
    >
      <div class="lg-sheet-slide" @click.stop>
        <div
          :ref="dragSheet.setSheetEl"
          class="lg-sheet-panel w-full h-[88vh] max-h-[88vh] rounded-t-[28px] flex flex-col overflow-hidden"
          :style="dragSheet.sheetStyle.value"
          data-song-comments-sheet
        >
          <!-- Draggable Top Hero + Details/Comments Dual Tab -->
          <div
            class="shrink-0 touch-none select-none"
            @touchstart="dragSheet.onHandleTouchStart"
            @touchmove="dragSheet.onHandleTouchMove"
            @touchend="dragSheet.onHandleTouchEnd"
            @touchcancel="dragSheet.onHandleTouchEnd"
          >
            <div class="pt-2.5 pb-1 flex justify-center">
              <div class="w-11 h-1.5 rounded-full bg-[var(--text-tertiary)]/55" />
            </div>

            <!-- Song Header Card (Pure Comments Sheet — zero duplicate Details tab!) -->
            <div class="px-4 pt-1 pb-3 flex items-center gap-3 am-hairline-b">
              <div class="w-12 h-12 rounded-[12px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 shadow-sm flex items-center justify-center">
                <img v-if="resolvedAlbumCover" :src="resolvedAlbumCover" class="w-full h-full object-cover" alt="" />
                <Icon v-else :icon="iconMusic" class="w-5 h-5 text-[var(--text-tertiary)]" />
              </div>
              <div class="min-w-0 flex-1">
                <div class="text-[16px] font-bold text-[var(--text-primary)] truncate">{{ song.title }}</div>
                <div class="mt-0.5 flex items-center gap-1.5 text-[12px] text-[var(--text-secondary)] truncate">
                  <button
                    type="button"
                    class="am-accent-text font-semibold bg-transparent border-0 p-0 truncate am-tap"
                    @click.stop="openArtist(0)"
                  >
                    {{ song.artist }}
                  </button>
                  <span v-if="totalCount > 0" class="shrink-0 opacity-75 tabular-nums">
                    · {{ formatCompactCount(totalCount, effectiveLocale) }} {{ t('comments.tabComments') }}
                  </span>
                </div>
              </div>
              <button
                type="button"
                class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] am-tap shrink-0"
                :aria-label="t('common.close')"
                @click="ui.commentsSheetSong = null"
              >
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
          </div>

          <!-- Pure Single-Stage Zero-Flicker Comments Stream + Composer -->
          <div class="flex-1 min-h-0 flex flex-col overflow-hidden" data-comments-pure-body>
            <div
              ref="commentsScrollRef"
              class="flex-1 am-scroll px-4 pt-3.5 pb-6 space-y-3 overflow-x-hidden"
              @touchstart.passive="dragSheet.onBodyTouchStart"
              @touchmove="dragSheet.onBodyTouchMove"
              @touchend.passive="dragSheet.onBodyTouchEnd"
              @touchcancel.passive="dragSheet.onBodyTouchEnd"
            >
              <!-- Compact Zero-Flicker Sort Filter Pills (NO am-tap opacity dip, NO whole-list dimming!) -->
              <div class="flex items-center gap-2 pb-0.5 am-hscroll" data-comments-submode-bar>
                <button
                  v-for="opt in subModeOptions"
                  :key="opt.id"
                  type="button"
                  class="cmt-filter-pill px-3.5 h-7.5 rounded-full text-[12px] font-semibold shrink-0 inline-flex items-center gap-1"
                  :class="
                    subMode === opt.id
                      ? 'am-accent-bg text-[var(--accent-fg)] border border-transparent shadow-xs'
                      : 'bg-[var(--bg-card)] text-[var(--text-secondary)] border border-[var(--hairline)]'
                  "
                  @click="switchSubMode(opt.id)"
                >
                  <span>{{ opt.label }}</span>
                  <Icon
                    v-if="switchingSubMode && subMode === opt.id"
                    :icon="iconRefresh"
                    class="w-3 h-3 animate-spin shrink-0 opacity-85"
                  />
                </button>
              </div>

              <!-- Real Hotword Chips (from KuGou hot_word_list[].content) -->
              <div v-if="subMode === 'hotword' && hotwords.length" class="flex items-center gap-1.5 am-hscroll pb-0.5">
                <button
                  v-for="hw in hotwords"
                  :key="hw.word"
                  type="button"
                  class="cmt-filter-pill px-3 h-7 rounded-full text-[12px] font-semibold border-0 shrink-0 inline-flex items-center gap-1"
                  :class="
                    selectedHotword === hw.word
                      ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs'
                      : 'bg-[var(--bg-card)] text-[var(--text-secondary)]'
                  "
                  @click="selectHotword(hw.word)"
                >
                  <span># {{ hw.word }}</span>
                  <span v-if="hw.count" class="text-[10.5px] opacity-75 tabular-nums">{{ hw.count }}</span>
                </button>
              </div>

              <!-- Loading Skeleton -->
              <div v-if="loading" class="py-12 text-center text-[13px] text-[var(--text-secondary)]">
                {{ t('comments.loading') }}
              </div>

              <!-- No Hotwords State -->
              <div
                v-else-if="subMode === 'hotword' && !hotwords.length"
                class="py-12 text-center text-[13px] text-[var(--text-secondary)]"
              >
                {{ t('comments.noHotwords') }}
              </div>

              <!-- Empty State -->
              <div v-else-if="!comments.length" class="py-12 text-center text-[13px] text-[var(--text-secondary)]">
                {{ t('comments.empty') }}
              </div>

              <!-- Comment Cards (stays 100% opaque during sort refresh — zero dimming flash!) -->
              <div v-else class="space-y-2.5">
                <article
                  v-for="cmt in comments"
                  :key="cmt.id"
                  class="rounded-[18px] bg-[var(--bg-card)] border border-[var(--hairline)] p-3.5 shadow-xs space-y-2"
                >
                  <div class="flex items-start justify-between gap-2.5">
                    <div class="flex items-center gap-2.5 min-w-0">
                      <div class="w-8 h-8 rounded-full overflow-hidden bg-[var(--bg-subtle)] shrink-0 flex items-center justify-center text-[12px] font-bold text-[var(--text-secondary)]">
                        <img v-if="cmt.userAvatar" :src="cmt.userAvatar" class="w-full h-full object-cover" alt="" />
                        <span v-else>{{ cmt.userName.slice(0, 1) }}</span>
                      </div>
                      <div class="min-w-0">
                        <div class="flex items-center gap-1.5 min-w-0">
                          <span class="text-[13px] font-bold text-[var(--text-primary)] truncate">{{ cmt.userName }}</span>
                          <span
                            v-if="cmt.isVip"
                            class="px-1.5 py-0.5 rounded text-[9px] font-extrabold bg-gradient-to-r from-[#f59e0b] to-[#d97706] text-white leading-none shrink-0"
                          >
                            VIP
                          </span>
                        </div>
                        <div class="text-[10.5px] text-[var(--text-tertiary)] truncate tabular-nums">
                          {{ formatCommentTime(cmt.addTime) }}<template v-if="cmt.location"> · {{ cmt.location }}</template>
                        </div>
                      </div>
                    </div>

                    <button
                      type="button"
                      class="inline-flex items-center gap-1 px-2.5 py-1 rounded-full border-0 text-[11px] font-semibold tabular-nums shrink-0 transition-colors am-tap"
                      :class="
                        cmt.liked
                          ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs'
                          : 'bg-[var(--bg-subtle)]/75 text-[var(--text-secondary)]'
                      "
                      :disabled="Boolean(likingIds[cmt.id])"
                      @click="handleToggleCommentLike(cmt)"
                    >
                      <Icon
                        :icon="cmt.liked ? iconThumbUpFilled : iconThumbUp"
                        class="w-3.5 h-3.5"
                        :class="cmt.liked ? 'text-white' : 'am-accent-text'"
                      />
                      <span>{{ formatCompactCount(cmt.likeCount, effectiveLocale) }}</span>
                    </button>
                  </div>

                  <p class="text-[13.5px] leading-relaxed text-[var(--text-primary)] whitespace-pre-wrap break-words m-0 pl-[42px]">
                    {{ replaceKugouEmoticons(cmt.content) }}
                  </p>

                  <!-- Floor Reply Toggle & Quick Reply -->
                  <div class="pl-[42px] flex items-center gap-4 pt-0.5">
                    <button
                      v-if="cmt.replyCount > 0"
                      type="button"
                      class="inline-flex items-center gap-1 bg-transparent border-0 p-0 text-[12px] font-semibold am-accent-text am-tap"
                      @click="toggleFloorReplies(cmt)"
                    >
                      <Icon :icon="iconMessageCircle" class="w-3.5 h-3.5" />
                      <span>
                        {{
                          floorStates[cmt.id]?.open
                            ? t('comments.hideReplies')
                            : t('comments.viewReplies', { count: cmt.replyCount })
                        }}
                      </span>
                    </button>

                    <button
                      type="button"
                      class="bg-transparent border-0 p-0 text-[12px] font-medium text-[var(--text-secondary)] am-tap"
                      @click="startReply(cmt)"
                    >
                      {{ t('comments.reply') }}
                    </button>
                  </div>

                  <!-- Expanded Inline Floor Replies -->
                  <div
                    v-if="floorStates[cmt.id]?.open"
                    class="ml-[42px] mt-1.5 rounded-2xl bg-[var(--bg-subtle)]/55 p-3 space-y-2.5"
                  >
                    <div
                      v-if="floorStates[cmt.id]?.loading && !floorStates[cmt.id]?.replies.length"
                      class="text-[12px] text-[var(--text-secondary)]"
                    >
                      {{ t('common.loading') }}
                    </div>
                    <div
                      v-else-if="!(floorStates[cmt.id]?.replies?.length)"
                      class="text-[12px] text-[var(--text-tertiary)]"
                    >
                      {{ t('comments.empty') }}
                    </div>
                    <div
                      v-for="rep in floorStates[cmt.id]?.replies || []"
                      :key="rep.id"
                      class="flex items-start gap-2.5 pt-2 first:pt-0 border-t border-[var(--hairline)] first:border-t-0"
                    >
                      <div class="w-6 h-6 rounded-full overflow-hidden bg-[var(--bg-card)] shrink-0 mt-0.5 flex items-center justify-center text-[10px] font-bold text-[var(--text-secondary)]">
                        <img v-if="rep.userAvatar" :src="rep.userAvatar" class="w-full h-full object-cover" alt="" />
                        <span v-else>{{ rep.userName.slice(0, 1) }}</span>
                      </div>
                      <div class="min-w-0 flex-1 space-y-1">
                        <div class="flex items-start justify-between gap-2">
                          <div class="min-w-0 flex-1 leading-snug">
                            <span class="text-[12px] font-bold text-[var(--text-primary)] break-words">{{ rep.userName }}</span>
                            <template v-if="getFormattedFloorReply(rep, cmt).replyToUser">
                              <span class="text-[11px] font-normal text-[var(--text-tertiary)] mx-1">▸</span>
                              <span class="text-[11.5px] font-semibold am-accent-text break-words">@{{ getFormattedFloorReply(rep, cmt).replyToUser }}</span>
                            </template>
                          </div>
                          <button
                            type="button"
                            class="inline-flex items-center gap-0.5 bg-transparent border-0 p-0.5 text-[11px] font-semibold tabular-nums shrink-0 am-tap"
                            :class="rep.liked ? 'am-accent-text' : 'text-[var(--text-tertiary)]'"
                            :disabled="Boolean(likingIds[rep.id])"
                            @click="handleToggleCommentLike(rep)"
                          >
                            <Icon :icon="rep.liked ? iconThumbUpFilled : iconThumbUp" class="w-3.5 h-3.5" />
                            <span v-if="rep.likeCount > 0">{{ formatCompactCount(rep.likeCount, effectiveLocale) }}</span>
                          </button>
                        </div>

                        <p class="text-[12.5px] leading-[1.55] text-[var(--text-primary)]/92 whitespace-pre-wrap break-words m-0">
                          {{ getFormattedFloorReply(rep, cmt).body }}
                        </p>

                        <div
                          v-if="getFormattedFloorReply(rep, cmt).quotedSnippet"
                          class="px-2 py-1 rounded-lg bg-[var(--bg-card)]/75 border-l-2 border-[var(--accent)]/45 text-[11px] text-[var(--text-secondary)] truncate"
                        >
                          {{ getFormattedFloorReply(rep, cmt).replyToUser ? `@${getFormattedFloorReply(rep, cmt).replyToUser}: ` : '' }}{{ getFormattedFloorReply(rep, cmt).quotedSnippet }}
                        </div>

                        <div class="flex items-center gap-3 pt-0.5">
                          <span class="text-[10.5px] text-[var(--text-tertiary)] tabular-nums">
                            {{ formatCommentTime(rep.addTime) }}<template v-if="rep.location"> · {{ rep.location }}</template>
                          </span>
                          <button
                            type="button"
                            class="bg-transparent border-0 p-0 text-[11px] font-medium text-[var(--text-secondary)] am-tap"
                            @click="startReply(rep, cmt)"
                          >
                            {{ t('comments.reply') }}
                          </button>
                        </div>
                      </div>
                    </div>
                    <button
                      v-if="floorStates[cmt.id]?.hasMore"
                      type="button"
                      class="text-[11.5px] font-semibold am-accent-text bg-transparent border-0 p-0 am-tap"
                      :disabled="floorStates[cmt.id]?.loading"
                      @click="loadMoreFloorReplies(cmt)"
                    >
                      {{ floorStates[cmt.id]?.loading ? t('common.loading') : t('common.loadMore') }}
                    </button>
                  </div>
                </article>

                <button
                  v-if="hasMore"
                  type="button"
                  class="w-full h-10 rounded-2xl bg-[var(--bg-subtle)] text-[13px] font-semibold am-accent-text border-0 am-tap"
                  :disabled="loadingMore"
                  @click="fetchComments(false)"
                >
                  {{ loadingMore ? t('common.loading') : t('common.loadMore') }}
                </button>
              </div>
              </div>

              <!-- IME-Aware Bottom Comment / Reply Composer (Solid surface inside Pane B: zero flex jump & zero nested blur!) -->
              <div
                class="shrink-0 px-4 pt-2.5 am-hairline-t bg-[var(--bg-card)] space-y-1.5"
                :style="{ paddingBottom: `calc(max(var(--safe-bottom), var(--ime-height)) + 10px)` }"
              >
            <div v-if="replyTarget" class="flex items-center justify-between gap-2 px-2.5 py-1 rounded-xl bg-[var(--bg-subtle)]/75 text-[11.5px]">
              <span class="text-[var(--text-secondary)] truncate">
                {{ t('comments.replyingTo', { user: replyTarget.userName }) }}
              </span>
              <button
                type="button"
                class="bg-transparent border-0 p-0.5 text-[var(--text-tertiary)]"
                @click="replyTarget = null; replyParentCommentId = null"
              >
                <Icon :icon="iconX" class="w-3.5 h-3.5" />
              </button>
            </div>
            <form class="flex items-center gap-2" @submit.prevent="submitComment">
              <input
                v-model="composerText"
                type="text"
                :placeholder="accounts.isLoggedIn ? t('comments.placeholder') : t('comments.loginPlaceholder')"
                class="flex-1 h-10 px-3.5 rounded-full bg-[var(--bg-subtle)] text-[13.5px] text-[var(--text-primary)] border-0 outline-none"
                @focus="!accounts.isLoggedIn && (ui.loginModalOpen = true)"
              />
              <button
                type="submit"
                class="px-4 h-10 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13px] font-semibold border-0 inline-flex items-center gap-1 am-tap shrink-0 disabled:opacity-45"
                :disabled="sending || !composerText.trim()"
              >
                <Icon :icon="iconSend" class="w-3.5 h-3.5" />
                <span>{{ t('comments.send') }}</span>
              </button>
            </form>
              </div>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
.cmt-filter-pill {
  transform: translateZ(0);
  backface-visibility: hidden;
  -webkit-backface-visibility: hidden;
  -webkit-font-smoothing: antialiased;
  transition:
    background-color 160ms ease,
    color 160ms ease,
    border-color 160ms ease,
    transform 160ms cubic-bezier(0.22, 1, 0.36, 1);
}

.cmt-filter-pill:active {
  transform: translateZ(0) scale(0.97);
}
</style>
