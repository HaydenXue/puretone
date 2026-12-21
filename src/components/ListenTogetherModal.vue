<script setup lang="ts">
import { computed, nextTick, ref, watch } from 'vue';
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
import iconMinus from '@iconify/icons-tabler/minus';
import type { Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { useListenTogetherStore, type ListenTogetherRoom } from '@/stores/listenTogether';
import { usePlayerStore } from '@/stores/player';
import { useAccountsStore } from '@/stores/accounts';
import { useUiStore } from '@/stores/ui';
import { renderListenTogetherInviteDataUrl } from '@/services/share/listenTogetherInvitePoster';
import { echoSystem } from '@/native/echoSystem';

const listen = useListenTogetherStore();
const player = usePlayerStore();
const accounts = useAccountsStore();
const ui = useUiStore();

const lobbyTab = ref<'discover' | 'history'>('discover');
const roomFilter = ref('');
const directRoomId = ref('');
const activeMobileTab = ref<'stage' | 'chat' | 'members'>('stage');
const chatInput = ref('');
const chatListRef = ref<HTMLElement | null>(null);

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

const isDesktopViewport = ref(false);
function syncViewport() {
  if (typeof document === 'undefined' || typeof window === 'undefined') {
    isDesktopViewport.value = false;
    return;
  }
  isDesktopViewport.value =
    document.body.classList.contains('is-desktop-mode') && window.innerWidth >= 820;
}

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
    if (!open) return;
    syncViewport();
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

async function handleSendChat() {
  const txt = chatInput.value.trim();
  if (!txt) return;
  const ok = await listen.sendMessage(txt);
  if (ok) chatInput.value = '';
  else if (listen.lastError) ui.showToast(listen.lastError);
}

async function handleLeave(dismiss = false) {
  echoSystem.haptic('medium');
  await listen.leaveRoom(dismiss);
  ui.showToast(dismiss ? '房间已解散' : '已离开一起听房间');
}
</script>

<template>
  <Teleport to="body">
    <!-- Global Background Sync Mini Capsule (when joined & minimized!) -->
    <button
      v-if="listen.joined && !ui.listenTogetherOpen"
      type="button"
      class="lt-floating-pill am-tap"
      data-listen-together-floating-pill
      @click="echoSystem.haptic('light'); ui.listenTogetherOpen = true"
    >
      <span class="lt-live-dot" />
      <span class="truncate max-w-[160px] font-semibold">{{ listen.activeRoom?.name || '一起听' }}</span>
      <span class="opacity-70 text-[11px] shrink-0">{{ listen.activeRoom?.memberCount || 1 }}人</span>
    </button>

    <Transition name="lg-modal" appear>
      <div
        v-if="ui.listenTogetherOpen"
        class="fixed inset-0 z-[142] flex lg-scrim"
        :class="isDesktopViewport ? 'items-center justify-center p-6' : 'flex-col justify-end'"
        data-listen-together-modal
        @click="ui.listenTogetherOpen = false"
      >
        <div
          class="lg-sheet-panel w-full flex flex-col overflow-hidden select-none"
          :class="
            isDesktopViewport
              ? 'dt-popover max-w-[980px] h-[84vh] max-h-[780px] rounded-[26px] shadow-2xl'
              : 'h-[90vh] max-h-[90vh] rounded-t-[28px]'
          "
          @click.stop
        >
          <!-- Top Bar -->
          <div class="flex items-center justify-between gap-3 px-5 py-3.5 border-b border-[var(--hairline)] shrink-0">
            <div class="flex items-center gap-2.5 min-w-0">
              <span class="w-8 h-8 rounded-xl am-accent-bg text-[var(--accent-fg)] flex items-center justify-center shrink-0">
                <Icon :icon="iconHeadphones" class="w-4.5 h-4.5" />
              </span>
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <h2 class="text-[16px] font-bold text-[var(--text-primary)] truncate m-0">
                    {{ listen.joined ? listen.activeRoom?.name : '弥音一起听 · 众乐房' }}
                  </h2>
                  <span
                    v-if="listen.joined"
                    class="px-2 py-0.5 rounded-full bg-emerald-500/15 text-emerald-500 text-[10.5px] font-bold inline-flex items-center gap-1 shrink-0"
                  >
                    <span class="lt-live-dot" />
                    {{ listen.activeRoom?.memberCount || 1 }} 人同频
                  </span>
                </div>
                <p class="text-[11px] text-[var(--text-secondary)] truncate m-0">
                  {{
                    listen.joined
                      ? `房号 ${listen.activeRoom?.id} · 房主 ${listen.activeRoom?.ownerName || '房主'}`
                      : '与酷狗概念版 / EchoMusic 房间互通，实时同步听歌、点歌、聊天'
                  }}
                </p>
              </div>
            </div>

            <div class="flex items-center gap-1.5 shrink-0">
              <template v-if="listen.joined">
                <button
                  type="button"
                  class="px-2.5 h-8 rounded-full bg-[var(--accent)]/14 am-accent-text text-[12px] font-semibold border-0 inline-flex items-center gap-1 cursor-pointer"
                  data-lt-invite-poster-btn
                  @click="openInvitePoster"
                >
                  <Icon :icon="iconPhoto" class="w-3.5 h-3.5" />
                  <span>邀请海报</span>
                </button>
                <button
                  type="button"
                  class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 flex items-center justify-center cursor-pointer"
                  title="复制房号"
                  @click="handleCopyRoomId"
                >
                  <Icon :icon="iconCopy" class="w-4 h-4" />
                </button>
                <button
                  type="button"
                  class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 flex items-center justify-center cursor-pointer"
                  title="最小化到后台保持同步"
                  @click="ui.listenTogetherOpen = false"
                >
                  <Icon :icon="iconMinus" class="w-4 h-4" />
                </button>
              </template>
              <button
                type="button"
                class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 flex items-center justify-center cursor-pointer"
                aria-label="关闭"
                @click="ui.listenTogetherOpen = false"
              >
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
          </div>

          <!-- ==================== VIEW A: ROOM LOBBY ==================== -->
          <div v-if="!listen.joined" class="flex-1 min-h-0 overflow-y-auto am-scroll p-5 space-y-4">
            <!-- Hero + Direct Join Bar -->
            <div class="rounded-[22px] p-5 bg-gradient-to-br from-[#233b86] via-[#2d1e4f] to-[#121626] text-white space-y-3.5 shadow-lg">
              <div class="flex flex-wrap items-center justify-between gap-3">
                <div>
                  <div class="text-[11px] font-bold tracking-widest uppercase text-white/65">LISTEN TOGETHER</div>
                  <h3 class="text-[21px] font-extrabold tracking-tight mt-0.5 mb-0">此刻，和同频的人一起听</h3>
                </div>
                <button
                  type="button"
                  class="px-4 h-9 rounded-full bg-white text-[#101322] text-[13px] font-bold border-0 inline-flex items-center gap-1.5 cursor-pointer shadow-md"
                  data-lt-create-room-btn
                  @click="createOpen = true"
                >
                  <Icon :icon="iconPlus" class="w-4 h-4" />
                  <span>创建众乐房</span>
                </button>
              </div>

              <!-- Direct Room ID Join Input -->
              <div class="flex items-center gap-2">
                <input
                  v-model="directRoomId"
                  type="text"
                  placeholder="输入房间号直达（支持弥音 / EchoMusic / 酷狗概念版房号）"
                  class="flex-1 h-9 px-3.5 rounded-full bg-white/14 border border-white/20 text-[13px] text-white placeholder:text-white/55 outline-none"
                  data-lt-direct-room-input
                  @keydown.enter="handleJoinDirect"
                />
                <button
                  type="button"
                  class="px-4 h-9 rounded-full bg-white/22 hover:bg-white/30 text-white text-[12.5px] font-semibold border-0 cursor-pointer shrink-0"
                  :disabled="listen.phase === 'joining'"
                  @click="handleJoinDirect"
                >
                  {{ listen.phase === 'joining' ? '进入中…' : '直达进房' }}
                </button>
              </div>
            </div>

            <!-- Lobby Tabs + Filter + Refresh -->
            <div class="flex flex-wrap items-center justify-between gap-2">
              <div class="flex p-0.5 rounded-xl bg-[var(--bg-subtle)]">
                <button
                  type="button"
                  class="px-3 h-7 rounded-[9px] text-[12px] font-semibold border-0 cursor-pointer"
                  :class="lobbyTab === 'discover' ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
                  @click="lobbyTab = 'discover'; if (!listen.rooms.length) listen.loadRooms(true)"
                >
                  发现广场
                </button>
                <button
                  type="button"
                  class="px-3 h-7 rounded-[9px] text-[12px] font-semibold border-0 cursor-pointer"
                  :class="lobbyTab === 'history' ? 'bg-[var(--seg-thumb-bg)] text-[var(--text-primary)] shadow-xs' : 'bg-transparent text-[var(--text-secondary)]'"
                  @click="lobbyTab = 'history'; listen.loadHistoryRooms()"
                >
                  历史房间
                </button>
              </div>

              <div class="flex items-center gap-2 flex-1 max-w-[300px]">
                <div class="flex items-center gap-1.5 flex-1 h-8 px-3 rounded-full bg-[var(--bg-subtle)]">
                  <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
                  <input
                    v-model="roomFilter"
                    type="text"
                    placeholder="筛选房间或正在听的歌"
                    class="w-full bg-transparent border-0 outline-none text-[12px] text-[var(--text-primary)]"
                  />
                </div>
                <button
                  type="button"
                  class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] cursor-pointer shrink-0"
                  @click="listen.loadRooms(true)"
                >
                  <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': listen.loadingRooms }" />
                </button>
              </div>
            </div>

            <div
              v-if="listen.lastError"
              class="rounded-2xl px-3.5 py-2.5 bg-amber-500/12 text-amber-500 text-[12px] font-medium"
            >
              {{ listen.lastError }}
            </div>

            <!-- Room Cards Grid -->
            <div v-if="displayedLobbyRooms.length" class="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <button
                v-for="room in displayedLobbyRooms"
                :key="room.id"
                type="button"
                class="p-3.5 rounded-[18px] bg-[var(--bg-card)] border border-[var(--hairline)] text-left flex items-center gap-3 hover:border-[var(--accent)]/45 transition-colors cursor-pointer am-tap"
                @click="handleEnterRoom(room)"
              >
                <div class="w-14 h-14 rounded-[14px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 flex items-center justify-center">
                  <img v-if="room.coverUrl" :src="room.coverUrl" alt="" class="w-full h-full object-cover" />
                  <Icon v-else :icon="iconHeadphones" class="w-6 h-6 text-[var(--text-tertiary)]" />
                </div>
                <div class="min-w-0 flex-1 space-y-1">
                  <div class="flex items-center justify-between gap-2">
                    <span class="text-[14px] font-bold text-[var(--text-primary)] truncate">{{ room.name }}</span>
                    <span class="text-[11px] font-semibold text-emerald-500 shrink-0">{{ room.memberCount }} 人</span>
                  </div>
                  <div class="text-[12px] text-[var(--text-secondary)] truncate">
                    {{ room.currentSongName ? `♫ ${room.currentSongName}${room.currentArtistName ? ` · ${room.currentArtistName}` : ''}` : `房主：${room.ownerName}` }}
                  </div>
                  <div class="flex items-center gap-1.5 flex-wrap">
                    <span class="px-1.5 py-0.5 rounded-md bg-[var(--bg-subtle)] text-[10px] text-[var(--text-tertiary)]">
                      #{{ room.id }}
                    </span>
                    <span
                      v-for="tag in room.tags.slice(0, 2)"
                      :key="tag.id"
                      class="px-1.5 py-0.5 rounded-md bg-[var(--accent)]/10 am-accent-text text-[10px] font-semibold"
                    >
                      {{ tag.name }}
                    </span>
                  </div>
                </div>
              </button>
            </div>

            <div v-else-if="!listen.loadingRooms" class="py-12 text-center space-y-2 text-[var(--text-secondary)]">
              <Icon :icon="iconHeadphones" class="w-10 h-10 mx-auto opacity-45" />
              <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">
                {{ accounts.activeAccount ? '暂时没有可展示的房间' : '请先登录酷狗概念版账号' }}
              </div>
              <p class="text-[12px] opacity-75">你可以直接点上方「创建众乐房」，或输入朋友分享的房间号直达</p>
            </div>

            <div v-if="lobbyTab === 'discover' && listen.rooms.length && !listen.roomsEnded && !roomFilter" class="flex justify-center pt-1">
              <button
                type="button"
                class="px-5 h-9 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12.5px] font-semibold border-0 cursor-pointer"
                :disabled="listen.loadingRooms"
                @click="listen.loadRooms(false)"
              >
                {{ listen.loadingRooms ? '加载中…' : '加载更多众乐房' }}
              </button>
            </div>
          </div>

          <!-- ==================== VIEW B: ACTIVE ROOM SESSION ==================== -->
          <div v-else class="flex-1 min-h-0 flex flex-col overflow-hidden">
            <!-- Mobile Sub-Tab Switcher -->
            <div v-if="!isDesktopViewport" class="flex items-center gap-1 px-4 pt-2.5 pb-1 shrink-0">
              <button
                v-for="tb in [
                  { id: 'stage', label: `歌单 (${listen.roomSongs.length})` },
                  { id: 'chat', label: `聊天 (${listen.messages.length})` },
                  { id: 'members', label: `成员 (${listen.activeRoom?.memberCount || listen.members.length})` },
                ] as const"
                :key="tb.id"
                type="button"
                class="flex-1 h-8 rounded-xl text-[12px] font-semibold border-0"
                :class="activeMobileTab === tb.id ? 'am-accent-bg text-[var(--accent-fg)]' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                @click="activeMobileTab = tb.id"
              >
                {{ tb.label }}
              </button>
            </div>

            <div class="flex-1 min-h-0 grid grid-cols-1 lg:grid-cols-12 overflow-hidden">
              <!-- Left Column: Now Playing + Room Queue -->
              <div
                v-show="isDesktopViewport || activeMobileTab === 'stage'"
                class="lg:col-span-7 flex flex-col min-h-0 p-4 gap-3 overflow-hidden border-r border-[var(--hairline)]"
              >
                <!-- Current Track Stage Card -->
                <div class="rounded-[20px] p-4 bg-gradient-to-br from-[#1f2c5c] to-[#121420] text-white flex items-center gap-3.5 shrink-0">
                  <div class="w-16 h-16 rounded-[14px] overflow-hidden bg-white/10 shrink-0 flex items-center justify-center">
                    <img
                      v-if="listen.currentRoomSong?.coverUrl || player.currentSong?.coverUrl"
                      :src="listen.currentRoomSong?.coverUrl || player.currentSong?.coverUrl"
                      alt=""
                      class="w-full h-full object-cover"
                    />
                    <Icon v-else :icon="iconMusic" class="w-7 h-7 text-white/50" />
                  </div>
                  <div class="min-w-0 flex-1">
                    <div class="text-[15px] font-bold truncate">
                      {{ listen.currentRoomSong?.title || listen.activeRoom?.currentSongName || '正在同步曲目…' }}
                    </div>
                    <div class="text-[12px] text-white/70 truncate mt-0.5">
                      {{ listen.currentRoomSong?.artist || listen.activeRoom?.currentArtistName || '众乐房同步中' }}
                    </div>
                    <div class="flex flex-wrap items-center gap-2 mt-2">
                      <button
                        v-if="listen.isOwner"
                        type="button"
                        class="px-3 h-7 rounded-full bg-white text-[#101322] text-[11.5px] font-bold border-0 inline-flex items-center gap-1 cursor-pointer"
                        @click="listen.ownerTogglePlay()"
                      >
                        <Icon :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-3.5 h-3.5" />
                        <span>{{ player.isPlaying ? '暂停全房' : '同步播放' }}</span>
                      </button>
                      <button
                        v-else
                        type="button"
                        class="px-3 h-7 rounded-full text-[11.5px] font-semibold border-0 cursor-pointer"
                        :class="listen.playbackDetached ? 'bg-amber-400 text-black' : 'bg-white/18 text-white'"
                        @click="listen.toggleDetached()"
                      >
                        {{ listen.playbackDetached ? '已脱离 · 点此追上房间' : '实时跟随房主中' }}
                      </button>

                      <button
                        type="button"
                        class="px-3 h-7 rounded-full bg-white/14 text-white text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 cursor-pointer"
                        @click="songPickerOpen = true"
                      >
                        <Icon :icon="iconPlus" class="w-3.5 h-3.5" />
                        <span>{{ listen.isOwner ? '加歌' : '点歌' }}</span>
                      </button>

                      <button
                        v-if="listen.isOwner && listen.songOrders.length"
                        type="button"
                        class="px-3 h-7 rounded-full bg-rose-500 text-white text-[11.5px] font-bold border-0 cursor-pointer"
                        @click="pendingOrdersOpen = !pendingOrdersOpen"
                      >
                        点歌申请 ({{ listen.songOrders.length }})
                      </button>
                    </div>
                  </div>
                </div>

                <!-- Owner Pending Song Orders Drawer -->
                <div
                  v-if="listen.isOwner && pendingOrdersOpen && listen.songOrders.length"
                  class="rounded-[16px] p-3 bg-[var(--bg-card)] border border-[var(--accent)]/35 space-y-2 shrink-0 max-h-[160px] overflow-y-auto am-scroll"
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
                      class="px-2.5 h-7 rounded-lg am-accent-bg text-[var(--accent-fg)] border-0 text-[11px] font-semibold cursor-pointer"
                      @click="listen.approveSongOrder(ord)"
                    >
                      同意
                    </button>
                    <button
                      type="button"
                      class="px-2 h-7 rounded-lg bg-[var(--bg-subtle)] text-[var(--text-secondary)] border-0 text-[11px] cursor-pointer"
                      @click="listen.rejectSongOrder(ord)"
                    >
                      忽略
                    </button>
                  </div>
                </div>

                <!-- Room Song Queue -->
                <div class="flex-1 min-h-0 flex flex-col overflow-hidden">
                  <div class="flex items-center justify-between px-1 pb-2 shrink-0">
                    <span class="text-[12.5px] font-bold text-[var(--text-primary)]">房间歌单 ({{ listen.roomSongs.length }})</span>
                    <div class="flex items-center gap-2">
                      <button
                        type="button"
                        class="px-2.5 h-7 rounded-full bg-rose-500/12 text-rose-500 text-[11.5px] font-semibold border-0 inline-flex items-center gap-1 cursor-pointer"
                        @click="handleLeave(listen.isOwner)"
                      >
                        <Icon :icon="iconDoorExit" class="w-3.5 h-3.5" />
                        <span>{{ listen.isOwner ? '解散房间' : '离开房间' }}</span>
                      </button>
                    </div>
                  </div>
                  <div class="flex-1 min-h-0 overflow-y-auto am-scroll space-y-1 pr-1">
                    <button
                      v-for="(s, idx) in listen.roomSongs"
                      :key="`${s.hash}-${idx}`"
                      type="button"
                      class="w-full p-2 rounded-xl border-0 text-left flex items-center gap-2.5 transition-colors"
                      :class="
                        listen.currentRoomSong?.hash === s.hash
                          ? 'bg-[var(--accent)]/14 text-[var(--text-primary)]'
                          : 'bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-primary)]'
                      "
                      @click="listen.isOwner ? listen.ownerPlaySong(s) : undefined"
                    >
                      <span class="w-5 text-center text-[11px] text-[var(--text-tertiary)] tabular-nums shrink-0">{{ idx + 1 }}</span>
                      <div class="w-9 h-9 rounded-lg overflow-hidden bg-[var(--bg-subtle)] shrink-0">
                        <img v-if="s.coverUrl" :src="s.coverUrl" alt="" class="w-full h-full object-cover" />
                      </div>
                      <div class="min-w-0 flex-1">
                        <div class="text-[13px] font-semibold truncate">{{ s.title }}</div>
                        <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ s.artist }}</div>
                      </div>
                      <span
                        v-if="listen.currentRoomSong?.hash === s.hash"
                        class="text-[10.5px] font-bold am-accent-text shrink-0"
                      >
                        播放中
                      </span>
                    </button>
                  </div>
                </div>
              </div>

              <!-- Right Column: Live Chat + Members -->
              <div
                v-show="isDesktopViewport || activeMobileTab === 'chat' || activeMobileTab === 'members'"
                class="lg:col-span-5 flex flex-col min-h-0 p-4 gap-3 overflow-hidden"
              >
                <!-- Members Strip (always visible on desktop, dedicated tab on mobile) -->
                <div
                  v-show="isDesktopViewport || activeMobileTab === 'members'"
                  class="rounded-[16px] p-3 bg-[var(--bg-card)] border border-[var(--hairline)] shrink-0"
                >
                  <div class="flex items-center justify-between mb-2">
                    <span class="text-[12px] font-bold text-[var(--text-primary)] inline-flex items-center gap-1.5">
                      <Icon :icon="iconUsers" class="w-3.5 h-3.5 am-accent-text" />
                      在线听友 ({{ listen.activeRoom?.memberCount || listen.members.length }})
                    </span>
                  </div>
                  <div class="flex items-center gap-2 overflow-x-auto no-scrollbar pb-0.5">
                    <div
                      v-for="m in listen.members.slice(0, 16)"
                      :key="m.userId"
                      class="flex flex-col items-center gap-1 shrink-0 w-12"
                    >
                      <div class="w-9 h-9 rounded-full overflow-hidden bg-[var(--bg-subtle)] border border-[var(--hairline)] flex items-center justify-center">
                        <img v-if="m.avatarUrl" :src="m.avatarUrl" alt="" class="w-full h-full object-cover" />
                        <span v-else class="text-[11px] font-bold text-[var(--text-secondary)]">{{ m.nickname.slice(0, 1) }}</span>
                      </div>
                      <span class="text-[10px] text-[var(--text-secondary)] truncate max-w-full">{{ m.nickname }}</span>
                    </div>
                  </div>
                </div>

                <!-- Live Chat Messages -->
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
                      class="rounded-[14px] px-3 py-2 text-[12.5px]"
                      :class="msg.system ? 'bg-[var(--bg-subtle)]/70 text-[var(--text-tertiary)] text-center text-[11px]' : 'bg-[var(--bg-card)] border border-[var(--hairline)]'"
                    >
                      <div v-if="!msg.system" class="text-[11px] font-semibold text-[var(--text-secondary)] mb-0.5">
                        {{ msg.nickname }}
                      </div>
                      <div class="text-[var(--text-primary)] break-words">{{ msg.text }}</div>
                    </div>
                  </div>

                  <div class="flex items-center gap-2 pt-3 shrink-0 pb-[calc(var(--safe-bottom))]">
                    <input
                      v-model="chatInput"
                      type="text"
                      maxlength="200"
                      placeholder="聊点什么…"
                      class="flex-1 h-9 px-3.5 rounded-full bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
                      @keydown.enter="handleSendChat"
                    />
                    <button
                      type="button"
                      class="w-9 h-9 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 flex items-center justify-center cursor-pointer shrink-0"
                      :disabled="listen.sendingMessage || !chatInput.trim()"
                      @click="handleSendChat"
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
          class="fixed inset-0 z-[150] bg-black/55 flex items-center justify-center p-5"
          @click.stop="createOpen = false"
        >
          <div class="w-full max-w-[400px] rounded-[24px] bg-[var(--bg-card)] border border-[var(--hairline)] p-5 space-y-4 shadow-2xl" @click.stop>
            <h3 class="text-[16px] font-bold text-[var(--text-primary)] m-0">创建众乐房</h3>
            <div class="space-y-2">
              <label class="text-[12px] font-semibold text-[var(--text-secondary)]">房间名称</label>
              <input
                v-model="createName"
                type="text"
                maxlength="28"
                placeholder="例如：深夜听点温柔的歌"
                class="w-full h-10 px-3.5 rounded-xl bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13.5px] text-[var(--text-primary)] outline-none"
              />
            </div>
            <div class="space-y-2">
              <label class="text-[12px] font-semibold text-[var(--text-secondary)]">房间权限</label>
              <div class="grid grid-cols-2 gap-2">
                <button
                  type="button"
                  class="h-10 rounded-xl text-[12.5px] font-semibold border cursor-pointer"
                  :class="createPrivacy === 1 ? 'am-accent-bg text-[var(--accent-fg)] border-transparent' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)] border-[var(--hairline)]'"
                  @click="createPrivacy = 1"
                >
                  公开广场房
                </button>
                <button
                  type="button"
                  class="h-10 rounded-xl text-[12.5px] font-semibold border cursor-pointer"
                  :class="createPrivacy === 2 ? 'am-accent-bg text-[var(--accent-fg)] border-transparent' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)] border-[var(--hairline)]'"
                  @click="createPrivacy = 2"
                >
                  好友私密房
                </button>
              </div>
              <p class="text-[11px] text-[var(--text-tertiary)] m-0">将自动导入你当前播放队列的前 30 首曲目作为初始房间歌单。</p>
            </div>
            <div class="grid grid-cols-2 gap-2 pt-1">
              <button type="button" class="h-9 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 text-[13px] font-semibold cursor-pointer" @click="createOpen = false">
                取消
              </button>
              <button
                type="button"
                class="h-9 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 text-[13px] font-semibold cursor-pointer"
                :disabled="listen.phase === 'creating'"
                @click="handleCreateRoom"
              >
                {{ listen.phase === 'creating' ? '创建中…' : '立即开房' }}
              </button>
            </div>
          </div>
        </div>

        <!-- Nested Song Search Picker (Add / Request Song) -->
        <div
          v-if="songPickerOpen"
          class="fixed inset-0 z-[150] bg-black/55 flex items-center justify-center p-5"
          @click.stop="songPickerOpen = false"
        >
          <div class="w-full max-w-[460px] max-h-[75vh] rounded-[24px] bg-[var(--bg-card)] border border-[var(--hairline)] p-4 flex flex-col gap-3 shadow-2xl" @click.stop>
            <div class="flex items-center justify-between">
              <h3 class="text-[15px] font-bold text-[var(--text-primary)] m-0">{{ listen.isOwner ? '搜索加歌到房间' : '搜索向房主点歌' }}</h3>
              <button type="button" class="w-7 h-7 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] cursor-pointer" @click="songPickerOpen = false">
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
            <div class="flex items-center gap-2">
              <input
                v-model="songSearchQuery"
                type="text"
                placeholder="输入歌名或歌手回车搜索…"
                class="flex-1 h-9 px-3.5 rounded-full bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none"
                @keydown.enter="runSongSearch"
              />
              <button type="button" class="px-4 h-9 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12.5px] font-semibold border-0 cursor-pointer" @click="runSongSearch">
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
          class="fixed inset-0 z-[152] bg-black/65 flex items-center justify-center p-5"
          @click.stop="invitePosterOpen = false"
        >
          <div class="w-full max-w-[380px] rounded-[24px] bg-[var(--bg-card)] border border-[var(--hairline)] p-4 space-y-3.5 shadow-2xl" @click.stop>
            <div class="flex items-center justify-between">
              <h3 class="text-[15px] font-bold text-[var(--text-primary)] m-0">一起听邀请海报卡</h3>
              <button type="button" class="w-7 h-7 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] cursor-pointer" @click="invitePosterOpen = false">
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>
            <div class="w-full aspect-[1080/1440] rounded-[18px] overflow-hidden bg-[#101322] flex items-center justify-center">
              <img v-if="invitePosterUrl" :src="invitePosterUrl" alt="一起听邀请海报" class="w-full h-full object-cover" />
              <span v-else class="text-[12px] text-white/60">{{ invitePosterBusy ? '正在绘制邀请卡…' : '暂无预览' }}</span>
            </div>
            <div class="grid grid-cols-2 gap-2">
              <button type="button" class="h-9 rounded-full am-accent-bg text-[var(--accent-fg)] border-0 text-[12.5px] font-semibold inline-flex items-center justify-center gap-1.5 cursor-pointer" @click="saveInvitePoster">
                <Icon :icon="iconDownload" class="w-4 h-4" />
                <span>保存邀请卡</span>
              </button>
              <button type="button" class="h-9 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] border-0 text-[12.5px] font-semibold inline-flex items-center justify-center gap-1.5 cursor-pointer" @click="shareInvitePoster">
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
.lt-floating-pill {
  position: fixed;
  right: 16px;
  bottom: calc(var(--safe-bottom) + 126px);
  z-index: 90;
  height: 36px;
  padding: 0 13px;
  border-radius: 999px;
  border: 0.5px solid rgba(52, 211, 153, 0.45);
  background: rgba(14, 19, 32, 0.86);
  color: #ffffff;
  font-size: 12px;
  display: inline-flex;
  align-items: center;
  gap: 7px;
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.42);
  cursor: pointer;
}

.lt-live-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: #34d399;
  box-shadow: 0 0 8px rgba(52, 211, 153, 0.85);
  display: inline-block;
  flex-shrink: 0;
}
</style>
