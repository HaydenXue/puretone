<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconHeadphones from '@iconify/icons-tabler/headphones';
import iconPlus from '@iconify/icons-tabler/plus';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconSearch from '@iconify/icons-tabler/search';
import iconSend from '@iconify/icons-tabler/send';
import iconShare from '@iconify/icons-tabler/share';
import iconCopy from '@iconify/icons-tabler/copy';
import iconX from '@iconify/icons-tabler/x';
import iconUsers from '@iconify/icons-tabler/users';
import iconMusic from '@iconify/icons-tabler/music';
import iconCheck from '@iconify/icons-tabler/check';
import iconDoorExit from '@iconify/icons-tabler/door-exit';
import iconPhoto from '@iconify/icons-tabler/photo';
import iconDownload from '@iconify/icons-tabler/download';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import type { Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { useListenTogetherStore, type ListenTogetherRoom } from '@/stores/listenTogether';
import { usePlayerStore } from '@/stores/player';
import { useAccountsStore } from '@/stores/accounts';
import { useUiStore } from '@/stores/ui';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { renderListenTogetherInviteDataUrl } from '@/services/share/listenTogetherInvitePoster';
import { echoSystem } from '@/native/echoSystem';

const listen = useListenTogetherStore();
const player = usePlayerStore();
const accounts = useAccountsStore();
const ui = useUiStore();

const lobbyScrollRef = ref<HTMLElement | null>(null);
const lobbyTab = ref<'discover' | 'history'>('discover');
const roomFilter = ref('');
const directRoomId = ref('');
const activeMobileTab = ref<'stage' | 'chat' | 'members'>('stage');
const chatInput = ref('');
const chatListRef = ref<HTMLElement | null>(null);
const copiedToastTick = ref(false);

// Create room dialog
const createOpen = ref(false);
const createName = ref('');
const createPrivacy = ref<1 | 2>(1);

// Song picker for owner add / guest request
const songPickerOpen = ref(false);
const songSearchQuery = ref('');
const songSearchLoading = ref(false);
const songSearchResults = ref<Song[]>([]);
const pendingOrdersOpen = ref(false);

// Invite poster card preview
const invitePosterOpen = ref(false);
const invitePosterUrl = ref('');
const invitePosterBusy = ref(false);

const quickReactions = ['🎵 好听', '👏 绝了', '❤️ 单曲循环', '✨ 深夜氛围'];

const dragSheet = useDraggableSheet({
  scrollElRef: lobbyScrollRef,
  onDismiss: () => {
    ui.listenTogetherOpen = false;
  },
});

const isDesktopViewport = ref(false);
function syncViewport() {
  if (typeof document === 'undefined' || typeof window === 'undefined') {
    isDesktopViewport.value = false;
    return;
  }
  isDesktopViewport.value =
    document.body.classList.contains('is-desktop-mode') && window.innerWidth >= 820;
}

onMounted(() => {
  syncViewport();
  if (typeof window !== 'undefined') {
    window.addEventListener('resize', syncViewport, { passive: true });
  }
});

onUnmounted(() => {
  if (typeof window !== 'undefined') {
    window.removeEventListener('resize', syncViewport);
  }
});

/**
 * Mobile Dynamic-Island Top Pill:
 * - Never renders on Desktop (Desktop integrates natively into DesktopPlayerDock!)
 * - Auto-retreats gracefully when any full-screen overlay / sheet / NowPlaying opens.
 */
const showMobileIsland = computed(
  () =>
    listen.joined &&
    !isDesktopViewport.value &&
    !ui.listenTogetherOpen &&
    !ui.nowPlayingOpen &&
    !ui.accountSheetOpen &&
    !ui.lyricPosterSong &&
    !ui.listeningReceiptOpen &&
    !ui.loginModalOpen,
);

const stageCoverUrl = computed(
  () =>
    listen.currentRoomSong?.coverUrl ||
    listen.activeRoom?.coverUrl ||
    player.currentSong?.coverUrl ||
    '',
);

const displayedLobbyRooms = computed<ListenTogetherRoom[]>(() => {
  const source = lobbyTab.value === 'history' ? listen.historyRooms : listen.rooms;
  const q = roomFilter.value.trim().toLowerCase();
  if (!q) return source;
  return source.filter((r) =>
    `${r.name} ${r.ownerName} ${r.currentSongName} ${r.currentArtistName} ${r.id}`.toLowerCase().includes(q),
  );
});

watch(
  () => ui.listenTogetherOpen,
  (open) => {
    syncViewport();
    if (!open) return;
    dragSheet.reset();
    if (!listen.joined && listen.rooms.length === 0) {
      void listen.loadRooms(true);
      void listen.loadHistoryRooms();
    }
  },
  { immediate: true },
);

watch(
  () => listen.messages.length,
  async () => {
    await nextTick();
    if (chatListRef.value) {
      chatListRef.value.scrollTop = chatListRef.value.scrollHeight;
    }
  },
);

async function handleJoinDirect() {
  const id = directRoomId.value.trim();
  if (!id) {
    ui.showToast('请输入房间号');
    return;
  }
  echoSystem.haptic('medium');
  const ok = await listen.joinRoomById(id);
  if (ok) {
    directRoomId.value = '';
    ui.showToast('已进入众乐房，正在同步播放');
  } else if (listen.lastError) {
    ui.showToast(listen.lastError);
  }
}

async function handleEnterRoom(room: ListenTogetherRoom) {
  echoSystem.haptic('medium');
  const ok = await listen.joinRoomById(room.id, room);
  if (!ok && listen.lastError) {
    ui.showToast(listen.lastError);
  }
}

async function handleCreateRoom() {
  echoSystem.haptic('medium');
  const ok = await listen.createMusicRoom({
    name: createName.value.trim() || `${accounts.activeAccount?.nickname || '弥音'}的众乐房`,
    privacy: createPrivacy.value,
    capacity: createPrivacy.value === 2 ? 8 : 30,
  });
  if (ok) {
    createOpen.value = false;
    createName.value = '';
    ui.showToast('众乐房已创建，快发邀请卡拉朋友一起听吧');
  } else if (listen.lastError) {
    ui.showToast(listen.lastError);
  }
}

async function handleCopyRoomId() {
  if (!listen.activeRoom) return;
  echoSystem.haptic('light');
  await echoSystem.copyToClipboard(listen.activeRoom.id);
  copiedToastTick.value = true;
  setTimeout(() => {
    copiedToastTick.value = false;
  }, 1500);
  ui.showToast(`房间号 ${listen.activeRoom.id} 已复制`);
}

async function openInvitePoster() {
  if (!listen.activeRoom) return;
  echoSystem.haptic('light');
  invitePosterOpen.value = true;
  invitePosterBusy.value = true;
  try {
    const room = listen.activeRoom;
    const song = listen.currentRoomSong;
    invitePosterUrl.value = await renderListenTogetherInviteDataUrl({
      roomId: room.id,
      roomName: room.name,
      ownerName: room.ownerName,
      memberCount: room.memberCount,
      songTitle: song?.title || room.currentSongName,
      songArtist: song?.artist || room.currentArtistName,
      coverUrl: song?.coverUrl || room.coverUrl || player.currentSong?.coverUrl,
      fluidColors: player.palette.fluidColors,
      scale: 0.65,
    });
  } catch {
    ui.showToast('生成邀请海报失败');
  } finally {
    invitePosterBusy.value = false;
  }
}

async function saveInvitePoster() {
  if (!listen.activeRoom) return;
  echoSystem.haptic('medium');
  const room = listen.activeRoom;
  const song = listen.currentRoomSong;
  const hd = await renderListenTogetherInviteDataUrl({
    roomId: room.id,
    roomName: room.name,
    ownerName: room.ownerName,
    memberCount: room.memberCount,
    songTitle: song?.title || room.currentSongName,
    songArtist: song?.artist || room.currentArtistName,
    coverUrl: song?.coverUrl || room.coverUrl || player.currentSong?.coverUrl,
    fluidColors: player.palette.fluidColors,
    scale: 1,
  });
  const ok = await echoSystem.saveImageToGallery(hd, `MELUNE_ROOM_${room.id}.png`);
  ui.showToast(ok ? '一起听邀请海报已保存到相册' : '保存失败');
}

async function shareInvitePoster() {
  if (!listen.activeRoom) return;
  echoSystem.haptic('light');
  const room = listen.activeRoom;
  const song = listen.currentRoomSong;
  const hd = await renderListenTogetherInviteDataUrl({
    roomId: room.id,
    roomName: room.name,
    ownerName: room.ownerName,
    memberCount: room.memberCount,
    songTitle: song?.title || room.currentSongName,
    songArtist: song?.artist || room.currentArtistName,
    coverUrl: song?.coverUrl || room.coverUrl || player.currentSong?.coverUrl,
    fluidColors: player.palette.fluidColors,
    scale: 1,
  });
  const res = await echoSystem.shareImage(hd, `来弥音一起听「${room.name}」房号 ${room.id}`);
  if (!res.launched && res.message) ui.showToast(res.message);
}

async function runSongSearch() {
  const kw = songSearchQuery.value.trim();
  if (!kw || songSearchLoading.value) return;
  songSearchLoading.value = true;
  try {
    const res = await kugouApi.searchSongs(kw, 1, 20);
    songSearchResults.value = res.songs || [];
  } catch {
    songSearchResults.value = [];
  } finally {
    songSearchLoading.value = false;
  }
}

async function pickSongForRoom(song: Song) {
  echoSystem.haptic('light');
  const ok = await listen.requestSong(song);
  ui.showToast(
    ok
      ? listen.isOwner
        ? `已将《${song.title}》加入房间歌单`
        : `已向房主点播《${song.title}》`
      : listen.lastError || '操作失败',
  );
}

async function handleSendChat(overrideText?: string) {
  const txt = (overrideText ?? chatInput.value).trim();
  if (!txt) return;
  const ok = await listen.sendMessage(txt);
  if (ok && !overrideText) chatInput.value = '';
  else if (!ok && listen.lastError) ui.showToast(listen.lastError);
}

async function handleLeave(dismiss = false) {
  echoSystem.haptic('medium');
  await listen.leaveRoom(dismiss);
  ui.showToast(dismiss ? '房间已解散' : '已离开一起听房间');
}
</script>

<template>
  <Teleport to="body">
    <!-- Mobile Top-Centered Dynamic-Island Liquid Glass Pill (Zero bottom-right collision!) -->
    <Transition name="lt-island">
      <button
        v-if="showMobileIsland"
        type="button"
        class="lt-mobile-island am-tap"
        data-listen-together-floating-pill
        @click="echoSystem.haptic('light'); ui.listenTogetherOpen = true"
      >
        <span class="lt-island-cover" :class="{ 'lt-spin-slow': player.isPlaying }">
          <img v-if="stageCoverUrl" :src="stageCoverUrl" alt="" class="w-full h-full object-cover" />
          <Icon v-else :icon="iconHeadphones" class="w-3 h-3 am-accent-text" />
        </span>
        <span class="lt-eq-bars" :class="{ 'is-playing': player.isPlaying }" aria-hidden="true">
          <i />
          <i />
          <i />
        </span>
        <span class="text-[12px] font-semibold text-[var(--text-primary)] truncate max-w-[128px]">
          {{ listen.activeRoom?.name || '一起听' }}
        </span>
        <span class="text-[10.5px] font-semibold text-[var(--text-secondary)] tabular-nums shrink-0">
          {{ listen.activeRoom?.memberCount || 1 }}人
        </span>
      </button>
    </Transition>

    <Transition name="lg-modal" appear>
      <div
        v-if="ui.listenTogetherOpen"
        class="fixed inset-0 z-[142] flex lg-scrim"
        :class="isDesktopViewport ? 'items-center justify-center p-6' : 'flex-col justify-end'"
        data-listen-together-modal
        @click="ui.listenTogetherOpen = false"
      >
        <div
          :ref="!isDesktopViewport ? dragSheet.setSheetEl : undefined"
          class="lg-sheet-panel lt-shell relative w-full flex flex-col overflow-hidden select-none"
          :class="
            isDesktopViewport
              ? 'dt-popover max-w-[960px] h-[84vh] max-h-[760px] rounded-[28px] shadow-2xl'
              : 'h-[90vh] max-h-[90vh] rounded-t-[28px]'
          "
          :style="!isDesktopViewport ? dragSheet.sheetStyle.value : undefined"
          @click.stop
        >
          <!-- Ambient Cover-Blurred Atmospheric Wash (Apple Music Liquid Glass Depth) -->
          <div class="lt-ambient-layer" aria-hidden="true">
            <img
              v-if="stageCoverUrl"
              :src="stageCoverUrl"
              alt=""
              class="lt-ambient-img"
            />
            <div class="lt-ambient-wash" />
          </div>

          <!-- Draggable Handle (Mobile) + Clean Uncluttered Header -->
          <div
            class="relative z-10 shrink-0 touch-none select-none"
            @touchstart="!isDesktopViewport ? dragSheet.onHandleTouchStart($event) : undefined"
            @touchmove="!isDesktopViewport ? dragSheet.onHandleTouchMove($event) : undefined"
            @touchend="!isDesktopViewport ? dragSheet.onHandleTouchEnd() : undefined"
            @touchcancel="!isDesktopViewport ? dragSheet.onHandleTouchEnd() : undefined"
          >
            <div v-if="!isDesktopViewport" class="pt-2.5 pb-0.5 flex justify-center">
              <div class="w-11 h-1.5 rounded-full bg-[var(--text-tertiary)]/55" />
            </div>

            <div class="flex items-center justify-between gap-3 px-5 py-3.5 border-b border-[var(--hairline)]">
              <div class="flex items-center gap-3 min-w-0">
                <span class="w-9 h-9 rounded-[12px] bg-[var(--accent-dim)] am-accent-text flex items-center justify-center shrink-0">
                  <Icon :icon="iconHeadphones" class="w-4.5 h-4.5" />
                </span>
                <div class="min-w-0">
                  <div class="flex items-center gap-2 min-w-0">
                    <h2 class="text-[16.5px] font-bold tracking-tight text-[var(--text-primary)] truncate m-0">
                      {{ listen.joined ? listen.activeRoom?.name : '一起听 · 众乐房' }}
                    </h2>
                    <span
                      v-if="listen.joined"
                      class="px-2 py-0.5 rounded-full bg-[#34c759]/14 text-[#2fb350] text-[10.5px] font-bold inline-flex items-center gap-1 shrink-0 whitespace-nowrap"
                    >
                      <span class="lt-live-dot" />
                      {{ listen.activeRoom?.memberCount || 1 }} 人
                    </span>
                  </div>

                  <!-- Tappable Room ID Copy Chip when joined, clean tagline in Lobby -->
                  <div v-if="listen.joined" class="flex items-center gap-2 mt-0.5">
                    <button
                      type="button"
                      class="px-2 py-0.5 rounded-md bg-[var(--bg-subtle)] text-[10.5px] font-semibold text-[var(--text-secondary)] border-0 inline-flex items-center gap-1 cursor-pointer hover:text-[var(--text-primary)]"
                      @click="handleCopyRoomId"
                    >
                      <span>房号 {{ listen.activeRoom?.id }}</span>
                      <Icon :icon="copiedToastTick ? iconCheck : iconCopy" class="w-3 h-3" />
                    </button>
                    <span class="text-[11px] text-[var(--text-tertiary)] truncate">
                      房主 {{ listen.activeRoom?.ownerName || '房主' }}
                    </span>
                  </div>
                  <p v-else class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5 mb-0">
                    实时同步曲目与进度 · 与好友同频听歌聊天
                  </p>
                </div>
              </div>

              <div class="flex items-center gap-1.5 shrink-0">
                <button
                  v-if="listen.joined"
                  type="button"
                  class="px-3 h-8 rounded-full bg-[var(--accent-dim)] am-accent-text text-[12px] font-semibold border-0 inline-flex items-center gap-1.5 cursor-pointer am-tap"
                  data-lt-invite-poster-btn
                  @click="openInvitePoster"
                >
                  <Icon :icon="iconPhoto" class="w-3.5 h-3.5" />
                  <span>邀请卡</span>
                </button>
                <button
                  type="button"
                  class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] border-0 flex items-center justify-center cursor-pointer transition-colors"
                  :title="listen.joined ? '收起到后台保持同步' : '关闭'"
                  aria-label="关闭"
                  @click="ui.listenTogetherOpen = false"
                >
                  <Icon :icon="iconX" class="w-4 h-4" />
                </button>
              </div>
            </div>
          </div>

          <!-- ==================== VIEW A: AIRY LIQUID GLASS ROOM LOBBY ==================== -->
          <div
            v-if="!listen.joined"
            ref="lobbyScrollRef"
            class="relative z-10 flex-1 min-h-0 overflow-y-auto am-scroll p-5 space-y-4"
            @touchstart.passive="!isDesktopViewport ? dragSheet.onBodyTouchStart($event) : undefined"
            @touchmove="!isDesktopViewport ? dragSheet.onBodyTouchMove($event) : undefined"
            @touchend.passive="!isDesktopViewport ? dragSheet.onBodyTouchEnd() : undefined"
            @touchcancel.passive="!isDesktopViewport ? dragSheet.onBodyTouchEnd() : undefined"
          >
            <!-- Airy Frosted Glass Hero Card (Adapts cleanly to BOTH Light & Dark!) -->
            <div class="lt-glass-hero rounded-[24px] p-5 space-y-4">
              <div class="flex flex-wrap items-start justify-between gap-3">
                <div class="space-y-1">
                  <div class="inline-flex items-center gap-1.5 text-[10.5px] font-bold tracking-[0.14em] uppercase am-accent-text">
                    <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
                    <span>LISTEN TOGETHER</span>
                  </div>
                  <h3 class="text-[20px] font-extrabold tracking-tight text-[var(--text-primary)] m-0 leading-snug">
                    此刻，和同频的人一起听
                  </h3>
                </div>

                <button
                  type="button"
                  class="px-4 h-9.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13px] font-bold border-0 inline-flex items-center gap-1.5 cursor-pointer shadow-sm am-tap shrink-0"
                  data-lt-create-room-btn
                  @click="createOpen = true"
                >
                  <Icon :icon="iconPlus" class="w-4 h-4" />
                  <span>创建众乐房</span>
                </button>
              </div>

              <!-- Sleek Unified Direct Room ID Pill Input -->
              <div class="flex items-center gap-1.5 p-1 rounded-full bg-[var(--bg-card)]/85 border border-[var(--hairline)] shadow-2xs">
                <input
                  v-model="directRoomId"
                  type="text"
                  placeholder="输入房间号直达（支持弥音 / EchoMusic / 概念版）"
                  class="flex-1 h-8.5 pl-3.5 pr-2 bg-transparent border-0 text-[12.5px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] outline-none min-w-0"
                  data-lt-direct-room-input
                  @keydown.enter="handleJoinDirect"
                />
                <button
                  type="button"
                  class="px-4 h-8.5 rounded-full bg-[var(--text-primary)] text-[var(--bg-canvas)] text-[12px] font-bold border-0 cursor-pointer shrink-0 am-tap transition-opacity disabled:opacity-50"
                  :disabled="listen.phase === 'joining'"
                  @click="handleJoinDirect"
                >
                  {{ listen.phase === 'joining' ? '进入中…' : '直达进房' }}
                </button>
              </div>
            </div>

            <!-- Lobby Tabs + Filter + Refresh -->
            <div class="flex flex-wrap items-center justify-between gap-2.5">
              <div class="grid grid-cols-2 p-1 rounded-[12px] bg-[var(--bg-subtle)] shrink-0">
                <button
                  type="button"
                  class="px-3.5 h-7 rounded-[9px] text-[12px] font-semibold border-0 cursor-pointer transition-colors"
                  :class="lobbyTab === 'discover' ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
                  @click="lobbyTab = 'discover'; if (!listen.rooms.length) listen.loadRooms(true)"
                >
                  发现广场
                </button>
                <button
                  type="button"
                  class="px-3.5 h-7 rounded-[9px] text-[12px] font-semibold border-0 cursor-pointer transition-colors"
                  :class="lobbyTab === 'history' ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
                  @click="lobbyTab = 'history'; listen.loadHistoryRooms()"
                >
                  历史房间
                </button>
              </div>

              <div class="flex items-center gap-2 flex-1 min-w-[180px] max-w-[300px]">
                <div class="flex items-center gap-1.5 flex-1 h-9 px-3 rounded-full bg-[var(--bg-subtle)] border border-[var(--hairline)]">
                  <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
                  <input
                    v-model="roomFilter"
                    type="text"
                    placeholder="筛选房间或正在听的歌"
                    class="w-full bg-transparent border-0 outline-none text-[12px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
                  />
                </div>
                <button
                  type="button"
                  class="w-9 h-9 rounded-full bg-[var(--bg-subtle)] border border-[var(--hairline)] flex items-center justify-center text-[var(--text-primary)] cursor-pointer shrink-0 am-tap"
                  aria-label="刷新房间"
                  @click="listen.loadRooms(true)"
                >
                  <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': listen.loadingRooms }" />
                </button>
              </div>
            </div>

            <div
              v-if="listen.lastError"
              class="rounded-2xl px-3.5 py-2.5 bg-amber-500/12 text-amber-600 text-[12px] font-medium"
            >
              {{ listen.lastError }}
            </div>

            <!-- Room Cards Grid -->
            <div v-if="displayedLobbyRooms.length" class="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <button
                v-for="room in displayedLobbyRooms"
                :key="room.id"
                type="button"
                class="lt-room-card group p-3 rounded-[20px] text-left flex items-center gap-3.5 cursor-pointer am-tap"
                @click="handleEnterRoom(room)"
              >
                <div class="relative w-14 h-14 rounded-[14px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 flex items-center justify-center shadow-xs">
                  <img v-if="room.coverUrl" :src="room.coverUrl" alt="" class="w-full h-full object-cover" />
                  <Icon v-else :icon="iconHeadphones" class="w-6 h-6 text-[var(--text-tertiary)]" />
                  <span class="absolute bottom-1 right-1 px-1.5 py-0.5 rounded-full bg-black/60 text-white text-[9px] font-bold inline-flex items-center gap-1">
                    <span class="w-1.5 h-1.5 rounded-full bg-[#34c759]" />
                    {{ room.memberCount }}
                  </span>
                </div>
                <div class="min-w-0 flex-1 space-y-1">
                  <div class="flex items-center justify-between gap-2">
                    <span class="text-[14px] font-bold text-[var(--text-primary)] truncate">{{ room.name }}</span>
                    <Icon :icon="iconChevronRight" class="w-4 h-4 text-[var(--text-tertiary)] shrink-0 opacity-60 group-hover:opacity-100 transition-opacity" />
                  </div>
                  <div class="text-[12px] text-[var(--text-secondary)] truncate">
                    {{ room.currentSongName ? `♫ ${room.currentSongName}${room.currentArtistName ? ` · ${room.currentArtistName}` : ''}` : `房主：${room.ownerName}` }}
                  </div>
                  <div class="flex items-center gap-1.5 flex-wrap">
                    <span class="px-1.5 py-0.5 rounded-md bg-[var(--bg-subtle)] text-[10px] font-medium text-[var(--text-tertiary)] tabular-nums">
                      #{{ room.id }}
                    </span>
                    <span
                      v-for="tag in room.tags.slice(0, 2)"
                      :key="tag.id"
                      class="px-1.5 py-0.5 rounded-md bg-[var(--accent-dim)] am-accent-text text-[10px] font-semibold"
                    >
                      {{ tag.name }}
                    </span>
                  </div>
                </div>
              </button>
            </div>

            <div v-else-if="!listen.loadingRooms" class="py-12 text-center space-y-2.5 text-[var(--text-secondary)]">
              <div class="w-14 h-14 rounded-2xl bg-[var(--bg-subtle)] mx-auto flex items-center justify-center">
                <Icon :icon="iconHeadphones" class="w-7 h-7 text-[var(--text-tertiary)]" />
              </div>
              <div class="text-[14px] font-bold text-[var(--text-primary)]">
                {{ accounts.activeAccount ? '暂时没有可展示的房间' : '请先登录酷狗概念版账号' }}
              </div>
              <p class="text-[12px] text-[var(--text-tertiary)] m-0 max-w-[280px] mx-auto leading-relaxed">
                你可以直接点上方「创建众乐房」，或输入朋友分享的房间号直达同频
              </p>
            </div>

            <div v-if="lobbyTab === 'discover' && listen.rooms.length && !listen.roomsEnded && !roomFilter" class="flex justify-center pt-1 pb-2">
              <button
                type="button"
                class="px-5 h-9 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12.5px] font-semibold border-0 cursor-pointer am-tap"
                :disabled="listen.loadingRooms"
                @click="listen.loadRooms(false)"
              >
                {{ listen.loadingRooms ? '加载中…' : '加载更多众乐房' }}
              </button>
            </div>
          </div>

          <!-- ==================== VIEW B: IMMERSIVE ACTIVE ROOM SESSION ==================== -->
          <div v-else class="relative z-10 flex-1 min-h-0 flex flex-col overflow-hidden">
            <!-- Mobile iOS Segmented Sub-Tabs -->
            <div v-if="!isDesktopViewport" class="px-4 pt-2.5 pb-1 shrink-0">
              <div class="grid grid-cols-3 p-1 rounded-[12px] bg-[var(--bg-subtle)]">
                <button
                  v-for="tb in [
                    { id: 'stage', label: `歌单 ${listen.roomSongs.length}` },
                    { id: 'chat', label: `聊天 ${listen.messages.length}` },
                    { id: 'members', label: `听友 ${listen.activeRoom?.memberCount || listen.members.length}` },
                  ] as const"
                  :key="tb.id"
                  type="button"
                  class="h-7.5 rounded-[9px] text-[12px] font-semibold border-0 transition-colors"
                  :class="activeMobileTab === tb.id ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
                  @click="echoSystem.haptic('selection'); activeMobileTab = tb.id"
                >
                  {{ tb.label }}
                </button>
              </div>
            </div>

            <div class="flex-1 min-h-0 grid grid-cols-1 lg:grid-cols-12 overflow-hidden">
              <!-- Left Column: Cover-Blur Now Playing Stage + Room Queue -->
              <div
                v-show="isDesktopViewport || activeMobileTab === 'stage'"
                class="lg:col-span-7 flex flex-col min-h-0 p-4 gap-3.5 overflow-hidden"
                :class="isDesktopViewport ? 'border-r border-[var(--hairline)]' : ''"
              >
                <!-- Apple Music Cover-Blur Stage Hero Card -->
                <div class="lt-stage-card relative rounded-[22px] p-4 overflow-hidden shrink-0 shadow-lg">
                  <img
                    v-if="stageCoverUrl"
                    :src="stageCoverUrl"
                    alt=""
                    aria-hidden="true"
                    class="lt-stage-card-bg"
                  />
                  <div class="lt-stage-card-scrim" aria-hidden="true" />

                  <div class="relative z-10 flex items-center gap-3.5">
                    <div class="relative w-[74px] h-[74px] rounded-[16px] overflow-hidden bg-white/12 shrink-0 shadow-xl ring-1 ring-white/20 flex items-center justify-center">
                      <img v-if="stageCoverUrl" :src="stageCoverUrl" alt="" class="w-full h-full object-cover" />
                      <Icon v-else :icon="iconMusic" class="w-8 h-8 text-white/60" />
                    </div>

                    <div class="min-w-0 flex-1 space-y-1">
                      <div class="flex items-center gap-2">
                        <span class="lt-eq-bars is-light" :class="{ 'is-playing': player.isPlaying }" aria-hidden="true">
                          <i />
                          <i />
                          <i />
                        </span>
                        <span class="text-[10.5px] font-semibold tracking-wide text-white/75 uppercase">
                          {{ listen.isOwner ? '房主控场同步' : listen.playbackDetached ? '已暂离房间同步' : '实时同频播放中' }}
                        </span>
                      </div>
                      <div class="text-[16px] font-extrabold text-white truncate leading-tight">
                        {{ listen.currentRoomSong?.title || listen.activeRoom?.currentSongName || '正在同步曲目…' }}
                      </div>
                      <div class="text-[12px] text-white/72 truncate">
                        {{ listen.currentRoomSong?.artist || listen.activeRoom?.currentArtistName || '等待房主切歌' }}
                      </div>
                    </div>
                  </div>

                  <!-- Clean Action Bar inside Stage Card -->
                  <div class="relative z-10 flex flex-wrap items-center gap-2 mt-3.5 pt-3 border-t border-white/14">
                    <button
                      v-if="listen.isOwner"
                      type="button"
                      class="px-3.5 h-8 rounded-full bg-white text-[#11131a] text-[12px] font-bold border-0 inline-flex items-center gap-1.5 cursor-pointer shadow-sm am-tap"
                      @click="listen.ownerTogglePlay()"
                    >
                      <Icon :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-3.5 h-3.5" />
                      <span>{{ player.isPlaying ? '暂停全房' : '同步播放' }}</span>
                    </button>
                    <button
                      v-else
                      type="button"
                      class="px-3.5 h-8 rounded-full text-[12px] font-bold border-0 cursor-pointer am-tap"
                      :class="listen.playbackDetached ? 'bg-amber-300 text-[#14120c]' : 'bg-white/20 text-white hover:bg-white/28'"
                      @click="listen.toggleDetached()"
                    >
                      {{ listen.playbackDetached ? '追上房间进度' : '跟随房主中' }}
                    </button>

                    <button
                      type="button"
                      class="px-3.5 h-8 rounded-full bg-white/16 hover:bg-white/24 text-white text-[12px] font-semibold border-0 inline-flex items-center gap-1 cursor-pointer am-tap"
                      @click="songPickerOpen = true"
                    >
                      <Icon :icon="iconPlus" class="w-3.5 h-3.5" />
                      <span>{{ listen.isOwner ? '加歌' : '点歌' }}</span>
                    </button>

                    <button
                      v-if="listen.isOwner && listen.songOrders.length"
                      type="button"
                      class="px-3 h-8 rounded-full bg-rose-500 text-white text-[12px] font-bold border-0 cursor-pointer am-tap"
                      @click="pendingOrdersOpen = !pendingOrdersOpen"
                    >
                      审批 ({{ listen.songOrders.length }})
                    </button>

                    <!-- Stacked Mini Member Avatars on right of stage footer -->
                    <div v-if="listen.members.length" class="ml-auto flex items-center -space-x-2">
                      <div
                        v-for="m in listen.members.slice(0, 4)"
                        :key="m.userId"
                        class="w-6.5 h-6.5 rounded-full overflow-hidden bg-white/20 ring-2 ring-[#161a28] flex items-center justify-center text-[9px] font-bold text-white"
                        :title="m.nickname"
                      >
                        <img v-if="m.avatarUrl" :src="m.avatarUrl" alt="" class="w-full h-full object-cover" />
                        <span v-else>{{ m.nickname.slice(0, 1) }}</span>
                      </div>
                      <span
                        v-if="(listen.activeRoom?.memberCount || listen.members.length) > 4"
                        class="w-6.5 h-6.5 rounded-full bg-black/50 ring-2 ring-[#161a28] text-[9px] font-bold text-white/90 inline-flex items-center justify-center tabular-nums"
                      >
                        +{{ (listen.activeRoom?.memberCount || listen.members.length) - 4 }}
                      </span>
                    </div>
                  </div>
                </div>

                <!-- Owner Pending Song Orders Drawer -->
                <div
                  v-if="listen.isOwner && pendingOrdersOpen && listen.songOrders.length"
                  class="rounded-[18px] p-3 bg-[var(--bg-card)]/90 border border-[var(--accent)]/35 space-y-2 shrink-0 max-h-[155px] overflow-y-auto am-scroll"
                >
                  <div class="text-[12px] font-bold text-[var(--text-primary)]">听众点播审批</div>
                  <div
                    v-for="ord in listen.songOrders"
                    :key="ord.id"
                    class="flex items-center justify-between gap-2 text-[12px]"
                  >
                    <div class="min-w-0 flex-1">
                      <div class="font-semibold text-[var(--text-primary)] truncate">{{ ord.song.title }}</div>
                      <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ ord.requesterName }} 点播</div>
                    </div>
                    <button
                      type="button"
                      class="px-2.5 h-7 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 text-[11px] font-semibold cursor-pointer"
                      @click="listen.approveSongOrder(ord)"
                    >
                      同意
                    </button>
                    <button
                      type="button"
                      class="px-2.5 h-7 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] border-0 text-[11px] cursor-pointer"
                      @click="listen.rejectSongOrder(ord)"
                    >
                      忽略
                    </button>
                  </div>
                </div>

                <!-- Room Song Queue -->
                <div class="flex-1 min-h-0 flex flex-col overflow-hidden">
                  <div class="flex items-center justify-between px-1 pb-2 shrink-0">
                    <span class="text-[12.5px] font-bold text-[var(--text-primary)]">
                      房间歌单 · {{ listen.roomSongs.length }} 首
                    </span>
                    <button
                      type="button"
                      class="px-2.5 h-7 rounded-full bg-rose-500/12 text-rose-500 text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 cursor-pointer am-tap"
                      @click="handleLeave(listen.isOwner)"
                    >
                      <Icon :icon="iconDoorExit" class="w-3.5 h-3.5" />
                      <span>{{ listen.isOwner ? '解散房间' : '离开房间' }}</span>
                    </button>
                  </div>
                  <div class="flex-1 min-h-0 overflow-y-auto am-scroll space-y-1 pr-1">
                    <button
                      v-for="(s, idx) in listen.roomSongs"
                      :key="`${s.hash}-${idx}`"
                      type="button"
                      class="w-full p-2 rounded-[14px] border-0 text-left flex items-center gap-2.5 transition-colors cursor-pointer"
                      :class="
                        listen.currentRoomSong?.hash === s.hash
                          ? 'bg-[var(--accent-dim)] text-[var(--text-primary)]'
                          : 'bg-transparent hover:bg-[var(--bg-subtle)]/75 text-[var(--text-primary)]'
                      "
                      @click="listen.isOwner ? listen.ownerPlaySong(s) : undefined"
                    >
                      <span class="w-5 text-center text-[11px] text-[var(--text-tertiary)] tabular-nums shrink-0">{{ idx + 1 }}</span>
                      <div class="w-9.5 h-9.5 rounded-[10px] overflow-hidden bg-[var(--bg-subtle)] shrink-0">
                        <img v-if="s.coverUrl" :src="s.coverUrl" alt="" class="w-full h-full object-cover" />
                      </div>
                      <div class="min-w-0 flex-1">
                        <div class="text-[13px] font-semibold truncate" :class="listen.currentRoomSong?.hash === s.hash ? 'am-accent-text' : ''">
                          {{ s.title }}
                        </div>
                        <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ s.artist }}</div>
                      </div>
                      <span
                        v-if="listen.currentRoomSong?.hash === s.hash"
                        class="px-2 py-0.5 rounded-full bg-[var(--accent-dim)] am-accent-text text-[10px] font-bold shrink-0"
                      >
                        播放中
                      </span>
                    </button>
                  </div>
                </div>
              </div>

              <!-- Right Column: Online Members + Translucent Glass Chat -->
              <div
                v-show="isDesktopViewport || activeMobileTab === 'chat' || activeMobileTab === 'members'"
                class="lg:col-span-5 flex flex-col min-h-0 p-4 gap-3 overflow-hidden"
              >
                <!-- Members Strip -->
                <div
                  v-show="isDesktopViewport || activeMobileTab === 'members'"
                  class="rounded-[18px] p-3 bg-[var(--bg-card)]/78 border border-[var(--hairline)] shrink-0"
                >
                  <div class="flex items-center justify-between mb-2">
                    <span class="text-[12px] font-bold text-[var(--text-primary)] inline-flex items-center gap-1.5">
                      <Icon :icon="iconUsers" class="w-3.5 h-3.5 am-accent-text" />
                      在线听友 ({{ listen.activeRoom?.memberCount || listen.members.length }})
                    </span>
                  </div>
                  <div class="flex items-center gap-2.5 overflow-x-auto no-scrollbar pb-0.5">
                    <div
                      v-for="m in listen.members.slice(0, 16)"
                      :key="m.userId"
                      class="flex flex-col items-center gap-1 shrink-0 w-12"
                    >
                      <div class="relative w-9.5 h-9.5 rounded-full overflow-hidden bg-[var(--bg-subtle)] border border-[var(--hairline)] flex items-center justify-center shadow-2xs" :class="{ 'ring-2 ring-[var(--accent)]': m.isOwner }">
                        <img v-if="m.avatarUrl" :src="m.avatarUrl" alt="" class="w-full h-full object-cover" />
                        <span v-else class="text-[11px] font-bold text-[var(--text-secondary)]">{{ m.nickname.slice(0, 1) }}</span>
                      </div>
                      <span class="text-[10px] truncate max-w-full" :class="m.isOwner ? 'am-accent-text font-bold' : 'text-[var(--text-secondary)]'">
                        {{ m.isOwner ? `👑 ${m.nickname}` : m.nickname }}
                      </span>
                    </div>
                  </div>
                </div>

                <!-- Live Chat Stream + Quick Reaction Pills -->
                <div
                  v-show="isDesktopViewport || activeMobileTab === 'chat'"
                  class="flex-1 min-h-0 flex flex-col overflow-hidden"
                >
                  <div ref="chatListRef" class="flex-1 min-h-0 overflow-y-auto am-scroll space-y-2.5 pr-1">
                    <div
                      v-if="!listen.messages.length"
                      class="py-10 text-center text-[12px] text-[var(--text-tertiary)]"
                    >
                      房间很安静，发一句打个招呼吧
                    </div>
                    <div
                      v-for="msg in listen.messages"
                      :key="msg.id"
                      :class="msg.system ? 'flex justify-center' : 'flex flex-col items-start'"
                    >
                      <span
                        v-if="msg.system"
                        class="px-3 py-1 rounded-full bg-[var(--bg-subtle)]/80 text-[10.5px] text-[var(--text-tertiary)]"
                      >
                        {{ msg.text }}
                      </span>
                      <div
                        v-else
                        class="max-w-[90%] rounded-[16px] rounded-tl-[6px] px-3.5 py-2 bg-[var(--bg-card)]/86 border border-[var(--hairline)] shadow-2xs"
                      >
                        <div class="text-[10.5px] font-semibold am-accent-text mb-0.5">
                          {{ msg.nickname }}
                        </div>
                        <div class="text-[12.5px] text-[var(--text-primary)] break-words leading-relaxed">
                          {{ msg.text }}
                        </div>
                      </div>
                    </div>
                  </div>

                  <!-- Quick Reaction Chips -->
                  <div class="flex items-center gap-1.5 overflow-x-auto no-scrollbar pt-2.5 pb-1.5 shrink-0">
                    <button
                      v-for="qr in quickReactions"
                      :key="qr"
                      type="button"
                      class="px-2.5 h-6.5 rounded-full bg-[var(--bg-subtle)] hover:bg-[var(--accent-dim)] text-[11px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] border-0 shrink-0 cursor-pointer transition-colors am-tap"
                      :disabled="listen.sendingMessage"
                      @click="handleSendChat(qr)"
                    >
                      {{ qr }}
                    </button>
                  </div>

                  <div class="flex items-center gap-2 pt-1 shrink-0 pb-[calc(var(--safe-bottom))]">
                    <input
                      v-model="chatInput"
                      type="text"
                      maxlength="200"
                      placeholder="聊点什么…"
                      class="flex-1 h-9.5 px-3.5 rounded-full bg-[var(--bg-card)]/88 border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] outline-none"
                      @keydown.enter="handleSendChat()"
                    />
                    <button
                      type="button"
                      class="w-9.5 h-9.5 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 flex items-center justify-center cursor-pointer shrink-0 am-tap disabled:opacity-45"
                      :disabled="listen.sendingMessage || !chatInput.trim()"
                      @click="handleSendChat()"
                    >
                      <Icon :icon="iconSend" class="w-4 h-4" />
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>

        <!-- Nested Create Room Sub-Dialog -->
        <div
          v-if="createOpen"
          class="fixed inset-0 z-[150] bg-black/50 flex items-center justify-center p-5"
          @click.stop="createOpen = false"
        >
          <div class="lg-sheet-panel w-full max-w-[400px] rounded-[24px] p-5 space-y-4 shadow-2xl" @click.stop>
            <h3 class="text-[16.5px] font-bold text-[var(--text-primary)] m-0">创建众乐房</h3>
            <div class="space-y-1.5">
              <label class="text-[12px] font-semibold text-[var(--text-secondary)]">房间名称</label>
              <input
                v-model="createName"
                type="text"
                maxlength="28"
                placeholder="例如：深夜听点温柔的歌"
                class="w-full h-10 px-3.5 rounded-xl bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13.5px] text-[var(--text-primary)] outline-none"
              />
            </div>
            <div class="space-y-1.5">
              <label class="text-[12px] font-semibold text-[var(--text-secondary)]">房间权限</label>
              <div class="grid grid-cols-2 p-1 rounded-[12px] bg-[var(--bg-subtle)]">
                <button
                  type="button"
                  class="h-8.5 rounded-[9px] text-[12.5px] font-semibold border-0 cursor-pointer transition-colors"
                  :class="createPrivacy === 1 ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
                  @click="createPrivacy = 1"
                >
                  公开广场房
                </button>
                <button
                  type="button"
                  class="h-8.5 rounded-[9px] text-[12.5px] font-semibold border-0 cursor-pointer transition-colors"
                  :class="createPrivacy === 2 ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
                  @click="createPrivacy = 2"
                >
                  好友私密房
                </button>
              </div>
              <p class="text-[11px] text-[var(--text-tertiary)] m-0">将自动导入当前播放队列前 30 首曲目作为初始歌单。</p>
            </div>
            <div class="grid grid-cols-2 gap-2.5 pt-1">
              <button type="button" class="h-10 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 text-[13px] font-semibold cursor-pointer" @click="createOpen = false">
                取消
              </button>
              <button
                type="button"
                class="h-10 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 text-[13px] font-semibold cursor-pointer"
                :disabled="listen.phase === 'creating'"
                @click="handleCreateRoom"
              >
                {{ listen.phase === 'creating' ? '创建中…' : '立即开房' }}
              </button>
            </div>
          </div>
        </div>

        <!-- Nested Song Search Picker -->
        <div
          v-if="songPickerOpen"
          class="fixed inset-0 z-[150] bg-black/50 flex items-center justify-center p-5"
          @click.stop="songPickerOpen = false"
        >
          <div class="lg-sheet-panel w-full max-w-[460px] max-h-[75vh] rounded-[24px] p-4 flex flex-col gap-3 shadow-2xl" @click.stop>
            <div class="flex items-center justify-between">
              <h3 class="text-[15.5px] font-bold text-[var(--text-primary)] m-0">{{ listen.isOwner ? '搜索加歌到房间' : '搜索向房主点歌' }}</h3>
              <button type="button" class="w-7.5 h-7.5 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] cursor-pointer" @click="songPickerOpen = false">
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
            <div class="flex items-center gap-2">
              <input
                v-model="songSearchQuery"
                type="text"
                placeholder="输入歌名或歌手回车搜索…"
                class="flex-1 h-9.5 px-3.5 rounded-full bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
                @keydown.enter="runSongSearch"
              />
              <button type="button" class="px-4 h-9.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12.5px] font-semibold border-0 cursor-pointer" @click="runSongSearch">
                搜索
              </button>
            </div>
            <div class="flex-1 min-h-0 overflow-y-auto am-scroll space-y-1">
              <div v-if="songSearchLoading" class="py-8 text-center text-[12px] text-[var(--text-secondary)]">搜索中…</div>
              <div
                v-for="s in songSearchResults"
                :key="s.hash"
                class="flex items-center justify-between gap-2 p-2 rounded-xl hover:bg-[var(--bg-subtle)]"
              >
                <div class="min-w-0 flex-1">
                  <div class="text-[13px] font-semibold text-[var(--text-primary)] truncate">{{ s.title }}</div>
                  <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ s.artist }}</div>
                </div>
                <button
                  type="button"
                  class="px-3 h-7 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 text-[11.5px] font-semibold cursor-pointer shrink-0"
                  @click="pickSongForRoom(s)"
                >
                  {{ listen.isOwner ? '加入' : '点播' }}
                </button>
              </div>
            </div>
          </div>
        </div>

        <!-- Nested Invite Poster Preview Modal -->
        <div
          v-if="invitePosterOpen"
          class="fixed inset-0 z-[152] bg-black/60 flex items-center justify-center p-5"
          @click.stop="invitePosterOpen = false"
        >
          <div class="lg-sheet-panel w-full max-w-[380px] rounded-[24px] p-4 space-y-3.5 shadow-2xl" @click.stop>
            <div class="flex items-center justify-between">
              <h3 class="text-[15.5px] font-bold text-[var(--text-primary)] m-0">一起听邀请海报卡</h3>
              <button type="button" class="w-7.5 h-7.5 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] cursor-pointer" @click="invitePosterOpen = false">
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
            <div class="w-full aspect-[1080/1440] rounded-[18px] overflow-hidden bg-[#101322] flex items-center justify-center shadow-lg">
              <img v-if="invitePosterUrl" :src="invitePosterUrl" alt="一起听邀请海报" class="w-full h-full object-contain" />
              <span v-else class="text-[12px] text-white/60">{{ invitePosterBusy ? '正在绘制邀请卡…' : '暂无预览' }}</span>
            </div>
            <div class="grid grid-cols-2 gap-2.5">
              <button type="button" class="h-10 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 text-[13px] font-semibold inline-flex items-center justify-center gap-1.5 cursor-pointer" @click="saveInvitePoster">
                <Icon :icon="iconDownload" class="w-4 h-4" />
                <span>保存邀请卡</span>
              </button>
              <button type="button" class="h-10 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 text-[13px] font-semibold inline-flex items-center justify-center gap-1.5 cursor-pointer" @click="shareInvitePoster">
                <Icon :icon="iconShare" class="w-4 h-4" />
                <span>分享拉人</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
/* Mobile Top-Centered Dynamic-Island Liquid Glass Pill */
.lt-mobile-island {
  position: fixed;
  top: calc(var(--safe-top) + 8px);
  left: 50%;
  transform: translateX(-50%);
  z-index: 64;
  height: 36px;
  padding: 0 12px 0 6px;
  border-radius: 999px;
  border: 0.5px solid var(--hairline);
  background: var(--lg-sheet-bg);
  backdrop-filter: blur(24px) saturate(180%);
  -webkit-backdrop-filter: blur(24px) saturate(180%);
  display: inline-flex;
  align-items: center;
  gap: 7px;
  box-shadow: 0 8px 26px rgba(0, 0, 0, 0.16), inset 0 1px 0 rgba(255, 255, 255, 0.24);
  cursor: pointer;
}

.lt-island-cover {
  width: 24px;
  height: 24px;
  border-radius: 999px;
  overflow: hidden;
  background: var(--bg-subtle);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  box-shadow: 0 0 0 1px var(--hairline);
}

.lt-island-enter-active,
.lt-island-leave-active {
  transition: opacity 220ms ease, transform 260ms var(--spring-pop, cubic-bezier(0.22, 1, 0.36, 1));
}
.lt-island-enter-from,
.lt-island-leave-to {
  opacity: 0;
  transform: translateX(-50%) translateY(-10px) scale(0.92);
}

/* Ambient blurred cover backdrop inside modal */
.lt-ambient-layer {
  position: absolute;
  inset: 0;
  z-index: 0;
  pointer-events: none;
  overflow: hidden;
}

.lt-ambient-img {
  position: absolute;
  inset: -16%;
  width: 132%;
  height: 132%;
  object-fit: cover;
  filter: blur(52px) saturate(150%);
  opacity: 0.16;
  transform: translateZ(0);
}

.lt-ambient-wash {
  position: absolute;
  inset: 0;
  background: radial-gradient(circle at 82% 8%, var(--accent-dim) 0%, transparent 56%);
}

/* Airy frosted glass hero card in Lobby */
.lt-glass-hero {
  background: var(--bg-card);
  border: 1px solid var(--hairline);
  box-shadow: 0 10px 30px rgba(0, 0, 0, 0.06), inset 0 1px 0 rgba(255, 255, 255, 0.18);
}

/* Airy room card */
.lt-room-card {
  background: var(--bg-card);
  border: 1px solid var(--hairline);
  transition: border-color 180ms ease, transform 180ms ease, box-shadow 180ms ease;
}

.lt-room-card:hover {
  border-color: var(--accent);
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.07);
}

/* Active room Now-Playing cover-blur stage card */
.lt-stage-card {
  background: #14192b;
  border: 1px solid rgba(255, 255, 255, 0.14);
}

.lt-stage-card-bg {
  position: absolute;
  inset: -24%;
  width: 148%;
  height: 148%;
  object-fit: cover;
  filter: blur(34px) saturate(155%);
  opacity: 0.68;
  transform: translateZ(0);
}

.lt-stage-card-scrim {
  position: absolute;
  inset: 0;
  background: linear-gradient(135deg, rgba(14, 18, 32, 0.62) 0%, rgba(10, 12, 22, 0.82) 100%);
}

.lt-live-dot {
  width: 6.5px;
  height: 6.5px;
  border-radius: 50%;
  background: #34c759;
  box-shadow: 0 0 8px rgba(52, 199, 89, 0.78);
  display: inline-block;
  flex-shrink: 0;
}

.lt-spin-slow {
  animation: ltSpinSlow 14s linear infinite;
}

.lt-eq-bars {
  display: inline-flex;
  align-items: flex-end;
  gap: 2px;
  height: 11px;
  flex-shrink: 0;
}

.lt-eq-bars i {
  display: block;
  width: 2px;
  height: 4px;
  border-radius: 99px;
  background: #34c759;
}

.lt-eq-bars.is-light i {
  background: #6ee7b7;
}

.lt-eq-bars.is-playing i:nth-child(1) {
  animation: ltEqPulse 0.92s ease-in-out infinite;
}
.lt-eq-bars.is-playing i:nth-child(2) {
  animation: ltEqPulse 0.72s ease-in-out 0.16s infinite;
}
.lt-eq-bars.is-playing i:nth-child(3) {
  animation: ltEqPulse 0.84s ease-in-out 0.30s infinite;
}

@keyframes ltSpinSlow {
  from { transform: rotate(0deg); }
  to { transform: rotate(360deg); }
}

@keyframes ltEqPulse {
  0%, 100% { height: 3px; }
  50% { height: 11px; }
}
</style>
