import { defineStore } from 'pinia';
import { computed, ref } from 'vue';
import type { Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';

function fixCoverUrl(raw: unknown, size = 400): string {
  const s = String(raw || '').trim();
  if (!s) return '';
  return s.replace(/\{size\}/gi, String(size)).replace(/^http:\/\//i, 'https://');
}

export const LISTEN_TOGETHER_MUSIC_BIZ = '1009';
const FAST_POLL_MS = 5_000;
const SLOW_POLL_MS = 15_000;
const HEARTBEAT_MS = 55_000;
const DRIFT_TOLERANCE_SEC = 8;
const KUGOU_PRIVATE_AUDIO_RE = /\.(?:kgs|kgm|kgma|kgg|vpr)(?=$|[/?#&])/i;

export type ListenTogetherPhase = 'idle' | 'joining' | 'creating' | 'joined' | 'leaving' | 'error';

export interface ListenTogetherTag {
  id: string;
  name: string;
}

export interface ListenTogetherMember {
  userId: string;
  nickname: string;
  avatarUrl: string;
}

export interface ListenTogetherRoom {
  id: string;
  name: string;
  ownerId: string;
  ownerName: string;
  ownerAvatarUrl: string;
  memberCount: number;
  memberLimit?: number;
  allowChat: boolean;
  currentSongName: string;
  currentArtistName: string;
  coverUrl: string;
  notice: string;
  tags: ListenTogetherTag[];
  closed: boolean;
}

export interface ListenTogetherMessage {
  id: string;
  userId: string;
  nickname: string;
  avatarUrl: string;
  text: string;
  sentAt: number;
  system: boolean;
}

export interface ListenTogetherSongOrder {
  id: string;
  song: Song;
  requesterId: string;
  requesterName: string;
  requesterAvatarUrl: string;
}

export interface ListenTogetherRemotePlayback {
  hash: string;
  mixSongId: string | number;
  positionSec: number;
  playing: boolean;
  updatedAt: number;
}

export function isKugouPrivateAudioUrl(url: string): boolean {
  const clean = String(url || '').trim();
  if (!clean) return false;
  if (KUGOU_PRIVATE_AUDIO_RE.test(clean)) return true;
  try {
    return KUGOU_PRIVATE_AUDIO_RE.test(decodeURIComponent(clean));
  } catch {
    return false;
  }
}

function asRecord(v: unknown): Record<string, any> | null {
  return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, any>) : null;
}

function readStr(rec: Record<string, any> | null | undefined, ...keys: string[]): string {
  if (!rec) return '';
  for (const k of keys) {
    const val = rec[k];
    if (typeof val === 'string' && val.trim()) return val.trim();
    if (typeof val === 'number' && Number.isFinite(val) && val !== 0) return String(val);
  }
  return '';
}

function readNum(rec: Record<string, any> | null | undefined, ...keys: string[]): number {
  if (!rec) return 0;
  for (const k of keys) {
    const val = Number(rec[k]);
    if (Number.isFinite(val)) return val;
  }
  return 0;
}

function unwrapData(payload: unknown): any {
  const r = asRecord(payload);
  if (!r) return payload;
  if (r.body && typeof r.body === 'object') return unwrapData(r.body);
  if (r.data && typeof r.data === 'object') return r.data;
  return r;
}

function extractList(payload: unknown): any[] {
  const root = unwrapData(payload);
  if (Array.isArray(root)) return root;
  const r = asRecord(root);
  if (!r) return [];
  for (const k of ['lists', 'list', 'rooms', 'infos', 'info', 'songs', 'audios', 'members', 'messages', 'msgs', 'data']) {
    if (Array.isArray(r[k])) return r[k];
  }
  return [];
}

function assertKugouOk(res: any, fallbackMsg: string): any {
  const body = asRecord(res?.body) || asRecord(res) || {};
  const errCode = Number(body.errcode ?? body.error_code ?? body.code ?? 0);
  const status = body.status;
  if ((status === 0 || (errCode !== 0 && errCode !== 200)) && body.error_msg !== '') {
    const rawMsg = String(body.error_msg ?? body.errmsg ?? body.msg ?? body.error ?? '').trim();
    if (errCode === 51002) throw new Error('请先登录酷狗概念版账号后再使用一起听');
    if (errCode === 55006 || errCode === 20005) throw new Error('房间不存在或已解散');
    if (errCode === 20006) throw new Error('当前账号已有进行中的众乐房，请先离开或解散旧房间');
    throw new Error(rawMsg || `${fallbackMsg} (${errCode || 'API'})`);
  }
  return body;
}

export function extractListenTogetherRoomId(payload: unknown, depth = 0): string {
  if (depth > 6) return '';
  if (depth === 0 && (typeof payload === 'string' || typeof payload === 'number')) {
    return String(payload).trim();
  }
  const rec = asRecord(payload);
  if (!rec) return '';
  const direct = readStr(rec, 'groupid', 'group_id', 'room_id', 'roomid');
  if (direct) return direct;
  for (const v of Object.values(rec)) {
    if (v && typeof v === 'object') {
      const nested = extractListenTogetherRoomId(v, depth + 1);
      if (nested) return nested;
    }
  }
  return '';
}

export function mapListenTogetherSong(raw: unknown): Song | null {
  const rec = asRecord(raw);
  if (!rec) return null;
  const base = asRecord(rec.base) || {};
  const audioInfo = asRecord(rec.audio_info) || {};
  const albumInfo = asRecord(rec.album_info) || {};
  const transParam = asRecord(rec.trans_param) || {};
  const merged = { ...albumInfo, ...audioInfo, ...base, ...rec };

  const hash = readStr(merged, 'hash', 'file_hash', 'audio_hash', 'hash_128', 'hash_320', 'hash_flac');
  if (!hash) return null;

  const fullName = readStr(merged, 'audio_name', 'songname', 'song_name', 'name', 'filename');
  let title = readStr(merged, 'song_name', 'songname', 'title', 'name');
  let artist = readStr(merged, 'author_name', 'singer_name', 'singername', 'artist');
  if (!title && fullName) {
    const parts = fullName.split(/\s+-\s+/);
    if (parts.length >= 2) {
      artist = artist || parts[0].trim();
      title = parts.slice(1).join(' - ').trim();
    } else {
      title = fullName;
    }
  }

  let durSec = readNum(merged, 'timelength', 'duration', 'time_length');
  if (durSec > 10_000) durSec = Math.round(durSec / 1000);
  const mixSongId = readNum(merged, 'album_audio_id', 'mixsongid', 'mix_song_id', 'audio_id');
  const rawCover = readStr(merged, 'sizable_cover', 'union_cover', 'img', 'pic', 'cover', 'album_pic')
    || readStr(transParam, 'union_cover');

  return {
    id: `lt_${hash.toLowerCase()}`,
    hash,
    hash320: readStr(merged, 'hash_320') || undefined,
    hashFlac: readStr(merged, 'hash_flac') || undefined,
    hashHigh: readStr(merged, 'hash_high') || undefined,
    mixSongId: mixSongId || undefined,
    albumId: readStr(merged, 'album_id') || undefined,
    title: title || '歌曲同步中',
    artist: artist || '未知歌手',
    album: readStr(merged, 'album_name', 'album') || '',
    duration: Math.max(0, Math.round(durSec)),
    coverUrl: fixCoverUrl(rawCover, 240),
  };
}

export function mapListenTogetherRoom(raw: unknown): ListenTogetherRoom | null {
  const rec = asRecord(raw);
  if (!rec) return null;
  const info = asRecord(rec.room_info) || asRecord(rec.group_info) || {};
  const owner = asRecord(rec.owner_info) || asRecord(rec.user_info) || asRecord(rec.creator) || {};
  const curSong = asRecord(rec.cur_song) || asRecord(rec.current_audio) || asRecord(rec.song_info) || {};
  const merged = { ...info, ...rec };

  const id = readStr(merged, 'roomid', 'room_id', 'groupid', 'group_id', 'id');
  if (!id) return null;

  const rawTags = Array.isArray(merged.tags) ? merged.tags : Array.isArray(merged.room_tags) ? merged.room_tags : [];
  const tags: ListenTogetherTag[] = rawTags
    .map((t: any, i: number) => {
      if (typeof t === 'string') return { id: `${i}`, name: t.trim() };
      const tr = asRecord(t);
      const name = readStr(tr, 'name', 'tag_name', 'title');
      return name ? { id: readStr(tr, 'id', 'tag_id') || `${i}`, name } : null;
    })
    .filter((x: ListenTogetherTag | null): x is ListenTogetherTag => Boolean(x));

  const coverRaw = readStr(merged, 'room_bg', 'bg_img', 'cover', 'img', 'pic')
    || readStr(curSong, 'sizable_cover', 'img', 'cover')
    || readStr(owner, 'user_pic', 'pic', 'avatar');

  const songName = readStr(merged, 'cur_song_name', 'song_name', 'audio_name')
    || readStr(curSong, 'audio_name', 'song_name', 'name');
  const artistName = readStr(merged, 'cur_singer_name', 'author_name', 'singer_name')
    || readStr(curSong, 'author_name', 'singer_name');

  const statusNum = readNum(merged, 'status', 'room_status');
  const closed = Boolean(merged.closed) || statusNum === 2 || statusNum === 3;

  return {
    id,
    name: readStr(merged, 'room_name', 'name', 'introduction', 'title') || `一起听房间 #${id.slice(-4)}`,
    ownerId: readStr(merged, 'owner_userid', 'owner_id', 'userid', 'create_userid') || readStr(owner, 'userid', 'user_id', 'uid'),
    ownerName: readStr(merged, 'owner_name', 'owner_nickname') || readStr(owner, 'nickname', 'nick_name', 'name') || '房主',
    ownerAvatarUrl: fixCoverUrl(readStr(merged, 'owner_pic', 'owner_avatar') || readStr(owner, 'pic', 'user_pic', 'avatar'), 160),
    memberCount: Math.max(1, readNum(merged, 'member_count', 'online_num', 'people_num', 'count', 'user_num')),
    memberLimit: readNum(merged, 'capacity', 'member_limit') || undefined,
    allowChat: merged.allow_chat === undefined ? true : Number(merged.allow_chat) !== 0 && Number(merged.allow_chat) !== 2,
    currentSongName: songName,
    currentArtistName: artistName,
    coverUrl: fixCoverUrl(coverRaw, 240),
    notice: readStr(merged, 'notice', 'room_notice', 'introduction'),
    tags,
    closed,
  };
}

export function mapRemotePlayback(payload: unknown): ListenTogetherRemotePlayback | null {
  const root = unwrapData(payload);
  const stack: any[] = [root];
  let best: Record<string, any> | null = null;
  let guard = 0;
  while (stack.length && guard < 24) {
    guard += 1;
    const cur = asRecord(stack.shift());
    if (!cur) continue;
    const hash = readStr(cur, 'hash', 'file_hash', 'audio_hash', 'cur_song');
    if (hash) {
      best = cur;
      break;
    }
    for (const k of ['player', 'play_info', 'progress_info', 'current_audio', 'audio', 'song', 'info', 'data']) {
      if (cur[k] && typeof cur[k] === 'object') stack.push(cur[k]);
    }
  }
  if (!best) return null;
  const hash = readStr(best, 'hash', 'file_hash', 'audio_hash', 'cur_song');
  if (!hash) return null;
  let pos = readNum(best, 'progress', 'play_progress', 'current_time', 'position', 'play_pos', 'offset');
  if (pos > 10_000) pos /= 1000;
  const pauseCode = best.pause !== undefined ? Number(best.pause) : undefined;
  const stateStr = readStr(best, 'play_status', 'state', 'status').toLowerCase();
  const playing =
    pauseCode !== undefined
      ? pauseCode === 1
      : stateStr === 'pause' || stateStr === 'paused' || stateStr === '0'
        ? false
        : true;
  return {
    hash,
    mixSongId: readStr(best, 'mixsongid', 'mix_song_id', 'album_audio_id', 'audio_id'),
    positionSec: Math.max(0, pos),
    playing,
    updatedAt: Date.now(),
  };
}

export const useListenTogetherStore = defineStore('listenTogether', () => {
  const accounts = useAccountsStore();
  const player = usePlayerStore();

  const phase = ref<ListenTogetherPhase>('idle');
  const lastError = ref('');
  const rooms = ref<ListenTogetherRoom[]>([]);
  const historyRooms = ref<ListenTogetherRoom[]>([]);
  const loadingRooms = ref(false);
  const roomsPage = ref(1);
  const roomsEnded = ref(false);

  const activeRoom = ref<ListenTogetherRoom | null>(null);
  const roomSongs = ref<Song[]>([]);
  const members = ref<ListenTogetherMember[]>([]);
  const messages = ref<ListenTogetherMessage[]>([]);
  const songOrders = ref<ListenTogetherSongOrder[]>([]);
  const remotePlayback = ref<ListenTogetherRemotePlayback | null>(null);
  const playbackDetached = ref(false);
  const sendingMessage = ref(false);
  const listVersion = ref('');

  let fastTimer: ReturnType<typeof setInterval> | null = null;
  let slowTimer: ReturnType<typeof setInterval> | null = null;
  let heartbeatTimer: ReturnType<typeof setInterval> | null = null;
  let lastChatMaxId = '0';
  let lastSyncedHash = '';

  const joined = computed(() => phase.value === 'joined' && Boolean(activeRoom.value));
  const currentUserId = computed(() => String(accounts.activeAccount?.userid || '').trim());
  const isOwner = computed(() =>
    Boolean(joined.value && activeRoom.value?.ownerId && currentUserId.value && activeRoom.value.ownerId === currentUserId.value),
  );
  const currentRoomSong = computed<Song | null>(() => {
    const hash = remotePlayback.value?.hash?.toLowerCase();
    if (hash) {
      const matched = roomSongs.value.find((s) => s.hash.toLowerCase() === hash);
      if (matched) return matched;
    }
    return player.currentSong || roomSongs.value[0] || null;
  });

  function clearTimers() {
    if (fastTimer) {
      clearInterval(fastTimer);
      fastTimer = null;
    }
    if (slowTimer) {
      clearInterval(slowTimer);
      slowTimer = null;
    }
    if (heartbeatTimer) {
      clearInterval(heartbeatTimer);
      heartbeatTimer = null;
    }
  }

  function ensureLoggedIn() {
    if (!accounts.activeAccount?.token || !accounts.activeAccount?.userid) {
      throw new Error('请先登录酷狗概念版账号后再使用一起听');
    }
  }

  async function loadRooms(reset = true): Promise<void> {
    if (loadingRooms.value) return;
    loadingRooms.value = true;
    lastError.value = '';
    try {
      ensureLoggedIn();
      const targetPage = reset ? 1 : roomsPage.value + 1;
      const res = await kugouApi.listenTogetherCall('music', 'list', {
        page: targetPage,
        pagesize: 20,
      });
      const body = assertKugouOk(res, '加载一起听广场失败');
      const mapped = extractList(body)
        .map(mapListenTogetherRoom)
        .filter((r): r is ListenTogetherRoom => Boolean(r && !r.closed));
      if (reset) {
        rooms.value = mapped;
        roomsPage.value = 1;
      } else {
        const seen = new Set(rooms.value.map((r) => r.id));
        rooms.value = [...rooms.value, ...mapped.filter((r) => !seen.has(r.id))];
        roomsPage.value = targetPage;
      }
      roomsEnded.value = mapped.length < 12;
    } catch (err: any) {
      lastError.value = err?.message || '加载一起听房间失败';
    } finally {
      loadingRooms.value = false;
    }
  }

  async function loadHistoryRooms(): Promise<void> {
    try {
      ensureLoggedIn();
      const res = await kugouApi.listenTogetherCall('music', 'history', { last_id: 0 });
      const body = assertKugouOk(res, '加载历史房间失败');
      historyRooms.value = extractList(body)
        .map(mapListenTogetherRoom)
        .filter((r): r is ListenTogetherRoom => Boolean(r && !r.closed));
    } catch {
      // non-fatal
    }
  }

  async function refreshRoomDetail(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('music', 'detail', {
        roomid: roomId,
        biz: LISTEN_TOGETHER_MUSIC_BIZ,
      });
      const body = assertKugouOk(res, '刷新房间详情失败');
      const mapped = mapListenTogetherRoom(unwrapData(body));
      if (mapped && activeRoom.value?.id === roomId) {
        activeRoom.value = { ...activeRoom.value, ...mapped };
      }
    } catch {
      // ignore transient error
    }
  }

  async function refreshRoomPlaylist(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('music', 'playlist', {
        roomid: roomId,
        pagesize: 50,
      });
      const body = assertKugouOk(res, '加载房间歌单失败');
      const data = asRecord(unwrapData(body));
      if (data?.list_version) listVersion.value = String(data.list_version);
      const list = extractList(body)
        .map(mapListenTogetherSong)
        .filter((s): s is Song => Boolean(s));
      if (list.length) {
        roomSongs.value = list;
      }
    } catch {
      // non-fatal
    }
  }

  async function refreshRoomMembers(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('music', 'members', {
        roomid: roomId,
        page: 1,
        pagesize: 60,
      });
      const body = assertKugouOk(res, '加载成员列表失败');
      members.value = extractList(body)
        .map((m) => {
          const r = asRecord(m);
          if (!r) return null;
          const uid = readStr(r, 'userid', 'user_id', 'uid');
          return {
            userId: uid || `m_${Math.random().toString(36).slice(2, 7)}`,
            nickname: readStr(r, 'nickname', 'nick_name', 'name') || '听众',
            avatarUrl: fixCoverUrl(readStr(r, 'pic', 'user_pic', 'avatar', 'img'), 120),
          };
        })
        .filter((x): x is ListenTogetherMember => Boolean(x));
      if (activeRoom.value && members.value.length > 0) {
        activeRoom.value = { ...activeRoom.value, memberCount: Math.max(activeRoom.value.memberCount, members.value.length) };
      }
    } catch {
      // non-fatal
    }
  }

  async function refreshMessages(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('chat', 'history', {
        room_id: roomId,
        biz: LISTEN_TOGETHER_MUSIC_BIZ,
        maxid: lastChatMaxId,
        pagesize: '25',
      });
      const body = assertKugouOk(res, '加载消息失败');
      const incoming: ListenTogetherMessage[] = extractList(body)
        .map((item) => {
          const r = asRecord(item);
          if (!r) return null;
          const msgObj = asRecord(r.message) || r;
          const text = readStr(msgObj, 'alert', 'content', 'text', 'msg');
          if (!text) return null;
          const id = readStr(r, 'msgid', 'msg_id', 'id') || `${readNum(r, 'time', 'timestamp')}_${text.slice(0, 12)}`;
          const rawTs = readNum(r, 'time', 'timestamp', 'send_time', 'created_at');
          const sentAt = rawTs > 0 && rawTs < 10_000_000_000 ? rawTs * 1000 : rawTs || Date.now();
          const msgType = readNum(msgObj, 'msgtype', 'type');
          return {
            id,
            userId: readStr(r, 'userid', 'user_id', 'sender_id'),
            nickname: readStr(msgObj, 'nickname', 'nick_name') || readStr(r, 'nickname') || '听友',
            avatarUrl: fixCoverUrl(readStr(msgObj, 'img', 'avatar', 'user_pic'), 96),
            text,
            sentAt,
            system: msgType !== 0 && msgType !== 801,
          };
        })
        .filter((x): x is ListenTogetherMessage => Boolean(x));

      if (!incoming.length) return;
      const seen = new Set(messages.value.map((m) => m.id));
      const merged = [...messages.value, ...incoming.filter((m) => !seen.has(m.id))]
        .sort((a, b) => a.sentAt - b.sentAt)
        .slice(-120);
      messages.value = merged;
      const latestId = incoming[incoming.length - 1]?.id;
      if (latestId && /^\d+$/.test(latestId)) {
        lastChatMaxId = latestId;
      }
    } catch {
      // non-fatal
    }
  }

  async function refreshSongOrders(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('music', 'song_order_list', { roomid: roomId });
      const body = assertKugouOk(res, '加载点歌列表失败');
      songOrders.value = extractList(body)
        .map((row) => {
          const r = asRecord(row);
          const s = mapListenTogetherSong(r?.song_info || r);
          if (!r || !s) return null;
          const u = asRecord(r.user_info) || {};
          const requesterId = readStr(u, 'userid', 'user_id', 'uid');
          return {
            id: `${requesterId}:${s.hash.toLowerCase()}`,
            song: s,
            requesterId,
            requesterName: readStr(u, 'nick_name', 'nickname', 'name') || '听众',
            requesterAvatarUrl: fixCoverUrl(readStr(u, 'user_pic', 'avatar', 'pic'), 96),
          };
        })
        .filter((x): x is ListenTogetherSongOrder => Boolean(x));
    } catch {
      // non-fatal
    }
  }

  async function applyGuestRemotePlayback(snap: ListenTogetherRemotePlayback): Promise<void> {
    if (isOwner.value || playbackDetached.value || !snap.hash) return;
    const hashLower = snap.hash.toLowerCase();
    const curHash = player.currentSong?.hash?.toLowerCase() || '';
    const elapsedSec = snap.playing ? Math.max(0, (Date.now() - snap.updatedAt) / 1000) : 0;
    const targetSec = Math.max(0, snap.positionSec + elapsedSec);

    if (curHash !== hashLower && lastSyncedHash !== hashLower) {
      lastSyncedHash = hashLower;
      let targetSong = roomSongs.value.find((s) => s.hash.toLowerCase() === hashLower);
      if (!targetSong) {
        targetSong = {
          id: `lt_${hashLower}`,
          hash: snap.hash,
          mixSongId: Number(snap.mixSongId || 0) || undefined,
          title: activeRoom.value?.currentSongName || '一起听同步曲目',
          artist: activeRoom.value?.currentArtistName || '众乐房',
          album: '',
          duration: 0,
          coverUrl: activeRoom.value?.coverUrl || '',
        };
      }
      const q = roomSongs.value.length ? roomSongs.value : [targetSong];
      const idx = Math.max(0, q.findIndex((s) => s.hash.toLowerCase() === hashLower));
      await player.playQueue(q, idx);
      if (targetSec > 2) {
        setTimeout(() => {
          void player.seek(Math.round(targetSec * 1000));
        }, 420);
      }
      if (!snap.playing && player.isPlaying) {
        await player.togglePlay(false);
      }
      return;
    }

    // Same track: sync play/pause state & catch up if drift > 8s
    if (!snap.playing && player.isPlaying) {
      await player.togglePlay(false);
    } else if (snap.playing && !player.isPlaying) {
      await player.togglePlay(true);
    }
    const localSec = (player.currentTimeMs || 0) / 1000;
    if (Math.abs(localSec - targetSec) > DRIFT_TOLERANCE_SEC) {
      await player.seek(Math.round(targetSec * 1000));
    }
  }

  async function syncPlaybackNow(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('music', 'sync_player', {
        roomid: roomId,
        frm: 2,
      });
      const body = assertKugouOk(res, '同步播放状态失败');
      const snap = mapRemotePlayback(body);
      if (snap) {
        remotePlayback.value = snap;
        await applyGuestRemotePlayback(snap);
      }
    } catch {
      // non-fatal
    }
  }

  function startSessionLoops(roomId: string) {
    clearTimers();
    fastTimer = setInterval(() => {
      if (!joined.value || activeRoom.value?.id !== roomId) return;
      void syncPlaybackNow(roomId);
      void refreshMessages(roomId);
      if (isOwner.value) void refreshSongOrders(roomId);
    }, FAST_POLL_MS);

    slowTimer = setInterval(() => {
      if (!joined.value || activeRoom.value?.id !== roomId) return;
      void refreshRoomDetail(roomId);
      void refreshRoomMembers(roomId);
      void refreshRoomPlaylist(roomId);
    }, SLOW_POLL_MS);

    heartbeatTimer = setInterval(() => {
      if (!joined.value || activeRoom.value?.id !== roomId) return;
      void kugouApi
        .listenTogetherCall('room', 'heartbeat', {
          groupid: roomId,
          biz: LISTEN_TOGETHER_MUSIC_BIZ,
        })
        .catch(() => {});
    }, HEARTBEAT_MS);
  }

  async function joinRoomById(rawRoomId: string, preview?: Partial<ListenTogetherRoom>): Promise<boolean> {
    const roomId = String(rawRoomId || '').trim();
    if (!roomId) {
      lastError.value = '请输入有效的房间号';
      return false;
    }
    if (joined.value && activeRoom.value?.id === roomId) return true;
    if (joined.value) await leaveRoom(false);

    phase.value = 'joining';
    lastError.value = '';
    lastChatMaxId = '0';
    lastSyncedHash = '';
    playbackDetached.value = false;
    messages.value = [];
    members.value = [];
    songOrders.value = [];
    roomSongs.value = [];

    try {
      ensureLoggedIn();
      const joinRes = await kugouApi.listenTogetherCall('room', 'join', {
        groupid: roomId,
        biz: LISTEN_TOGETHER_MUSIC_BIZ,
      });
      assertKugouOk(joinRes, '加入房间失败');

      activeRoom.value = {
        id: roomId,
        name: preview?.name || `众乐房 #${roomId.slice(-4)}`,
        ownerId: preview?.ownerId || '',
        ownerName: preview?.ownerName || '房主',
        ownerAvatarUrl: preview?.ownerAvatarUrl || '',
        memberCount: preview?.memberCount || 1,
        allowChat: preview?.allowChat ?? true,
        currentSongName: preview?.currentSongName || '',
        currentArtistName: preview?.currentArtistName || '',
        coverUrl: preview?.coverUrl || '',
        notice: preview?.notice || '',
        tags: preview?.tags || [],
        closed: false,
      };
      phase.value = 'joined';

      await Promise.allSettled([
        refreshRoomDetail(roomId),
        refreshRoomPlaylist(roomId),
        refreshRoomMembers(roomId),
        refreshMessages(roomId),
      ]);
      await syncPlaybackNow(roomId);
      if (isOwner.value) void refreshSongOrders(roomId);
      startSessionLoops(roomId);
      return true;
    } catch (err: any) {
      phase.value = 'error';
      activeRoom.value = null;
      lastError.value = err?.message || '加入房间失败';
      return false;
    }
  }

  async function createMusicRoom(opts: {
    name: string;
    privacy: 1 | 2;
    capacity?: number;
    songs?: Song[];
  }): Promise<boolean> {
    if (joined.value) await leaveRoom(false);
    phase.value = 'creating';
    lastError.value = '';
    try {
      ensureLoggedIn();
      const roomName = opts.name.trim() || `${accounts.activeAccount?.nickname || '弥音'}的听歌房`;
      const createRes = await kugouApi.listenTogetherCall('room', 'create', {
        biz: LISTEN_TOGETHER_MUSIC_BIZ,
        room_privacy: opts.privacy,
        introduction: roomName,
        room_name: roomName,
        capacity: opts.capacity || 20,
      });
      const createBody = assertKugouOk(createRes, '创建众乐房失败');
      const roomId = extractListenTogetherRoomId(createBody);
      if (!roomId) throw new Error('未能获取新建房间号，请稍后重试');

      const seedSongs = (opts.songs?.length ? opts.songs : player.queue).filter((s) => Boolean(s.hash)).slice(0, 30);
      if (seedSongs.length) {
        const first = seedSongs[0];
        await kugouApi
          .listenTogetherCall('music', 'initialize', {
            roomid: roomId,
            sendall: 1,
            audios: seedSongs.map((s) => ({ hash: s.hash, mixsongid: s.mixSongId ?? '' })),
            progress_info: {
              hash: first.hash,
              album_audio_id: first.mixSongId ?? '',
              progress: Math.floor((player.currentTimeMs || 0) / 1000),
              pause: player.isPlaying ? 1 : 2,
              play_mode: '1',
            },
          })
          .catch(() => {});
      }

      return await joinRoomById(roomId, {
        name: roomName,
        ownerId: currentUserId.value,
        ownerName: accounts.activeAccount?.nickname || '房主',
        ownerAvatarUrl: accounts.activeAccount?.avatar || '',
        memberCount: 1,
        coverUrl: seedSongs[0]?.coverUrl || player.currentSong?.coverUrl || '',
        currentSongName: seedSongs[0]?.title || player.currentSong?.title || '',
        currentArtistName: seedSongs[0]?.artist || player.currentSong?.artist || '',
      });
    } catch (err: any) {
      phase.value = 'error';
      lastError.value = err?.message || '创建众乐房失败';
      return false;
    }
  }

  async function leaveRoom(dismiss = false): Promise<void> {
    const roomId = activeRoom.value?.id;
    clearTimers();
    phase.value = 'leaving';
    if (roomId) {
      try {
        await kugouApi.listenTogetherCall('room', dismiss && isOwner.value ? 'dismiss' : 'leave', {
          groupid: roomId,
          biz: LISTEN_TOGETHER_MUSIC_BIZ,
        });
      } catch {
        // non-fatal
      }
    }
    activeRoom.value = null;
    roomSongs.value = [];
    members.value = [];
    messages.value = [];
    songOrders.value = [];
    remotePlayback.value = null;
    playbackDetached.value = false;
    lastSyncedHash = '';
    lastChatMaxId = '0';
    phase.value = 'idle';
  }

  async function ownerPlaySong(song: Song): Promise<boolean> {
    if (!activeRoom.value || !isOwner.value || !song.hash) return false;
    try {
      await kugouApi.listenTogetherCall('music', 'switch_song', {
        roomid: activeRoom.value.id,
        act_type: 1,
        list_version: listVersion.value,
        is_auto: 0,
        hash: song.hash,
        mixsongid: song.mixSongId ?? '',
      });
      const q = roomSongs.value.length ? roomSongs.value : [song];
      const idx = Math.max(0, q.findIndex((s) => s.hash.toLowerCase() === song.hash.toLowerCase()));
      await player.playQueue(q, idx);
      remotePlayback.value = {
        hash: song.hash,
        mixSongId: song.mixSongId ?? '',
        positionSec: 0,
        playing: true,
        updatedAt: Date.now(),
      };
      return true;
    } catch (err: any) {
      lastError.value = err?.message || '切换房间歌曲失败';
      return false;
    }
  }

  async function ownerTogglePlay(): Promise<void> {
    if (!activeRoom.value || !isOwner.value) return;
    const willPlay = !player.isPlaying;
    await player.togglePlay();
    await kugouApi
      .listenTogetherCall('music', 'player_operation', {
        roomid: activeRoom.value.id,
        action: 3,
        pause: willPlay ? 1 : 2,
      })
      .catch(() => {});
  }

  async function ownerAddSongs(songs: Song[]): Promise<boolean> {
    if (!activeRoom.value || !isOwner.value || !songs.length) return false;
    try {
      const valid = songs.filter((s) => Boolean(s.hash)).slice(0, 20);
      await kugouApi.listenTogetherCall('music', 'music_add', {
        roomid: activeRoom.value.id,
        action: 4,
        list_version: listVersion.value,
        sendall: 1,
        audios: valid.map((s) => ({ hash: s.hash, mixsongid: s.mixSongId ?? '' })),
      });
      await refreshRoomPlaylist(activeRoom.value.id);
      return true;
    } catch (err: any) {
      lastError.value = err?.message || '添加房间歌曲失败';
      return false;
    }
  }

  async function requestSong(song: Song): Promise<boolean> {
    if (!activeRoom.value || !song.hash) return false;
    if (isOwner.value) return ownerAddSongs([song]);
    try {
      const res = await kugouApi.listenTogetherCall('music', 'order_song', {
        roomid: activeRoom.value.id,
        hash: song.hash,
        mixsongid: song.mixSongId ?? '',
      });
      assertKugouOk(res, '点歌失败');
      return true;
    } catch (err: any) {
      lastError.value = err?.message || '点歌失败';
      return false;
    }
  }

  async function approveSongOrder(order: ListenTogetherSongOrder): Promise<boolean> {
    if (!activeRoom.value || !isOwner.value) return false;
    try {
      await kugouApi.listenTogetherCall('music', 'music_add', {
        roomid: activeRoom.value.id,
        action: 4,
        order_userid: order.requesterId,
        source: 1,
        list_version: listVersion.value,
        sendall: 1,
        audios: [{ hash: order.song.hash, mixsongid: order.song.mixSongId ?? '' }],
      });
      songOrders.value = songOrders.value.filter((o) => o.id !== order.id);
      await refreshRoomPlaylist(activeRoom.value.id);
      return true;
    } catch {
      return false;
    }
  }

  async function rejectSongOrder(order: ListenTogetherSongOrder): Promise<boolean> {
    if (!activeRoom.value || !isOwner.value) return false;
    try {
      await kugouApi.listenTogetherCall('music', 'remove_song', {
        roomid: activeRoom.value.id,
        hash: order.song.hash,
        mixsongid: order.song.mixSongId ?? '',
        order_userid: order.requesterId,
      });
      songOrders.value = songOrders.value.filter((o) => o.id !== order.id);
      return true;
    } catch {
      return false;
    }
  }

  async function sendMessage(rawText: string): Promise<boolean> {
    const text = rawText.trim().slice(0, 200);
    if (!activeRoom.value || !text || sendingMessage.value) return false;
    sendingMessage.value = true;
    try {
      const res = await kugouApi.listenTogetherCall('chat', 'send', {
        room_id: activeRoom.value.id,
        biz: LISTEN_TOGETHER_MUSIC_BIZ,
        msgtype: 801,
        nickname: accounts.activeAccount?.nickname || '听友',
        img: accounts.activeAccount?.avatar || '',
        alert: text,
        message: text,
      });
      assertKugouOk(res, '发送消息失败');
      messages.value = [
        ...messages.value,
        {
          id: `local_${Date.now()}`,
          userId: currentUserId.value,
          nickname: accounts.activeAccount?.nickname || '我',
          avatarUrl: accounts.activeAccount?.avatar || '',
          text,
          sentAt: Date.now(),
          system: false,
        },
      ].slice(-120);
      return true;
    } catch (err: any) {
      lastError.value = err?.message || '发送消息失败';
      return false;
    } finally {
      sendingMessage.value = false;
    }
  }

  async function toggleDetached(): Promise<void> {
    playbackDetached.value = !playbackDetached.value;
    if (!playbackDetached.value && activeRoom.value) {
      lastSyncedHash = '';
      await syncPlaybackNow(activeRoom.value.id);
    }
  }

  function getStatusSummary() {
    return {
      joined: joined.value,
      roomId: activeRoom.value?.id || '',
      roomName: activeRoom.value?.name || '',
      memberCount: activeRoom.value?.memberCount || 0,
      isOwner: isOwner.value,
      currentSongTitle: currentRoomSong.value?.title || activeRoom.value?.currentSongName || '',
    };
  }

  return {
    phase,
    lastError,
    rooms,
    historyRooms,
    loadingRooms,
    roomsEnded,
    activeRoom,
    roomSongs,
    members,
    messages,
    songOrders,
    remotePlayback,
    playbackDetached,
    sendingMessage,
    joined,
    isOwner,
    currentRoomSong,
    loadRooms,
    loadHistoryRooms,
    joinRoomById,
    createMusicRoom,
    leaveRoom,
    refreshRoomPlaylist,
    refreshRoomMembers,
    refreshSongOrders,
    ownerPlaySong,
    ownerTogglePlay,
    ownerAddSongs,
    requestSong,
    approveSongOrder,
    rejectSongOrder,
    sendMessage,
    toggleDetached,
    getStatusSummary,
  };
});
