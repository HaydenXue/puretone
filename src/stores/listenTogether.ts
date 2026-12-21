import { defineStore } from 'pinia';
import { computed, ref } from 'vue';
import type { Song } from '@/types/music';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { useAccountsStore } from '@/stores/accounts';
import { usePlayerStore } from '@/stores/player';

function fixCoverUrl(raw: unknown, size = 400): string {
  const s = String(raw || '').trim();
  if (!s) return '';
  return s
    .replace(/\{size\}/gi, String(size))
    .replace(/^http:\/\//i, 'https://')
    .replace('c1.kgimg.com', 'imge.kugou.com');
}

export const LISTEN_TOGETHER_MUSIC_BIZ = '1009';
const FAST_POLL_MS = 5_000;
const SLOW_POLL_MS = 15_000;
const HEARTBEAT_MS = 55_000;
const DRIFT_TOLERANCE_SEC = 8;
const KUGOU_PRIVATE_AUDIO_RE = /\.(?:kgs|kgm|kgma|kgg|vpr)(?=$|[/?#&])/i;
const AUDIO_EXT_RE = /\.(mp3|flac|wav|ape|m4a|ogg|aac|wma|opus)$/i;

export type ListenTogetherPhase = 'idle' | 'joining' | 'creating' | 'joined' | 'leaving' | 'error';

export interface ListenTogetherTag {
  id: string;
  name: string;
}

export interface ListenTogetherMember {
  userId: string;
  nickname: string;
  avatarUrl: string;
  isOwner?: boolean;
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
  originalHash?: string;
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

function parseJsonValue(v: unknown): unknown {
  if (typeof v !== 'string') return v;
  const s = v.trim();
  if (!s || (!s.startsWith('{') && !s.startsWith('['))) return v;
  try {
    return JSON.parse(s);
  } catch {
    return v;
  }
}

function asRecord(v: unknown): Record<string, any> | null {
  const parsed = parseJsonValue(v);
  return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
    ? (parsed as Record<string, any>)
    : null;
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
    const raw = rec[k];
    if (raw === undefined || raw === null || raw === '') continue;
    const val = Number(raw);
    if (Number.isFinite(val)) return val;
  }
  return 0;
}

function readOptionalInt(rec: Record<string, any> | null | undefined, ...keys: string[]): number | null {
  if (!rec) return null;
  for (const k of keys) {
    if (!(k in rec)) continue;
    const raw = rec[k];
    if (raw === undefined || raw === null || raw === '') continue;
    const val = Number(raw);
    if (Number.isFinite(val)) return Math.trunc(val);
  }
  return null;
}

function unwrapData(payload: unknown, depth = 0): any {
  if (depth > 5) return payload;
  const parsed = parseJsonValue(payload);
  const r = asRecord(parsed);
  if (!r) return parsed;
  if (r.body && typeof r.body === 'object') return unwrapData(r.body, depth + 1);
  if (r.data !== undefined && r.data !== null) {
    const unwrapped = parseJsonValue(r.data);
    if (unwrapped && typeof unwrapped === 'object') {
      return unwrapData(unwrapped, depth + 1);
    }
  }
  return r;
}

export function extractListenTogetherList(payload: unknown, depth = 0): any[] {
  if (depth > 4) return [];
  const root = depth === 0 ? unwrapData(payload) : parseJsonValue(payload);
  if (Array.isArray(root)) return root;
  const r = asRecord(root);
  if (!r) return [];
  for (const k of [
    'lists',
    'list',
    'member_list',
    'user_list',
    'members',
    'songs',
    'song_info',
    'song_infos',
    'songs_info',
    'audios',
    'audio_list',
    'music_list',
    'rooms',
    'room_list',
    'messages',
    'msg_list',
    'msgs',
    'items',
    'infos',
    'data',
  ]) {
    const val = parseJsonValue(r[k]);
    if (Array.isArray(val)) return val;
  }
  for (const k of ['info', 'room_info', 'member_info']) {
    if (r[k] !== undefined && r[k] !== null) {
      const nested = extractListenTogetherList(r[k], depth + 1);
      if (nested.length) return nested;
    }
  }
  return [];
}

function extractErrorCode(res: any): number {
  const body = asRecord(res?.body) || asRecord(res) || {};
  return Number(body.errcode ?? body.error_code ?? body.err_code ?? body.code ?? 0) || 0;
}

function assertKugouOk(res: any, fallbackMsg: string): any {
  const body = asRecord(res?.body) || asRecord(res) || {};
  const errCode = Number(body.errcode ?? body.error_code ?? body.err_code ?? body.code ?? 0);
  const status = body.status;
  if ((status === 0 || (errCode !== 0 && errCode !== 200)) && body.error_msg !== '') {
    const rawMsg = String(body.error_msg ?? body.errmsg ?? body.msg ?? body.error ?? '').trim();
    if (errCode === 51002) throw new Error('请先登录酷狗概念版账号后再使用一起听');
    if (errCode === 55006 || errCode === 20005) throw new Error('房间不存在或已解散');
    if (errCode === 20006) throw new Error('当前账号已有进行中的众乐房，请稍候自动重连或重试');
    if (errCode === 20028 || /tx_event|verify|验证|风控/i.test(rawMsg)) {
      throw new Error('酷狗众乐房触发临时风控，请在酷狗概念版打开一次任意房间后重试');
    }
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

export function mapListenTogetherMember(raw: unknown): ListenTogetherMember | null {
  const rec = asRecord(raw);
  if (!rec) return null;
  const userInfo = asRecord(rec.user_info) || {};
  const memberInfo = asRecord(rec.member_info) || {};
  const merged = { ...userInfo, ...memberInfo, ...rec };
  const uid = readStr(merged, 'userid', 'user_id', 'uid', 'id');
  if (!uid) return null;
  const nickname = readStr(merged, 'nick_name', 'nickname', 'username', 'user_name', 'name') || '听众';
  const avatarUrl = fixCoverUrl(
    readStr(merged, 'user_pic', 'userpic', 'avatar', 'headimg', 'head_img', 'img', 'pic'),
    120,
  );
  return {
    userId: uid,
    nickname,
    avatarUrl,
  };
}

/**
 * KuGou's `/youth/v1/genting/get_musicroom_member` ONLY returns ordinary listeners and NEVER
 * includes the room owner (and may lag for a few seconds right after self joins).
 * Always ensure both the room owner and current logged-in user are present & deduplicated,
 * and backfill owner avatar once room detail resolves.
 */
export function ensureSelfAndOwnerInMembers(
  rawMembers: ListenTogetherMember[],
  opts: {
    selfUserId?: string;
    selfNickname?: string;
    selfAvatar?: string;
    ownerId?: string;
    ownerName?: string;
    ownerAvatar?: string;
  },
): ListenTogetherMember[] {
  const byId = new Map<string, ListenTogetherMember>();
  const ownerId = String(opts.ownerId || '').trim();
  const selfUserId = String(opts.selfUserId || '').trim();

  // 1. Place owner first when known
  if (ownerId) {
    byId.set(ownerId, {
      userId: ownerId,
      nickname: opts.ownerName?.trim() || '房主',
      avatarUrl: opts.ownerAvatar ? fixCoverUrl(opts.ownerAvatar, 120) : '',
      isOwner: true,
    });
  }

  // 2. Merge API listeners (prefer non-empty nickname/avatar from either side)
  for (const m of rawMembers) {
    const uid = String(m.userId || '').trim();
    if (!uid) continue;
    const prev = byId.get(uid);
    if (prev) {
      byId.set(uid, {
        userId: uid,
        nickname: (prev.nickname && prev.nickname !== '房主' && prev.nickname !== '听众') ? prev.nickname : m.nickname,
        avatarUrl: prev.avatarUrl || m.avatarUrl,
        isOwner: prev.isOwner || uid === ownerId,
      });
    } else {
      byId.set(uid, {
        ...m,
        isOwner: uid === ownerId,
      });
    }
  }

  // 3. Ensure local logged-in user is present
  if (selfUserId) {
    const prev = byId.get(selfUserId);
    const selfAvatar = opts.selfAvatar ? fixCoverUrl(opts.selfAvatar, 120) : '';
    if (prev) {
      byId.set(selfUserId, {
        userId: selfUserId,
        nickname: prev.nickname && prev.nickname !== '听众' && prev.nickname !== '房主'
          ? prev.nickname
          : opts.selfNickname?.trim() || '我',
        avatarUrl: prev.avatarUrl || selfAvatar,
        isOwner: prev.isOwner || selfUserId === ownerId,
      });
    } else {
      byId.set(selfUserId, {
        userId: selfUserId,
        nickname: opts.selfNickname?.trim() || '我',
        avatarUrl: selfAvatar,
        isOwner: selfUserId === ownerId,
      });
    }
  }

  return Array.from(byId.values());
}

export function mapListenTogetherSong(raw: unknown): (Song & { originalHash?: string }) | null {
  const rec = asRecord(raw);
  if (!rec) return null;
  const base = asRecord(rec.base) || {};
  const audioInfo = asRecord(rec.audio_info) || {};
  const albumInfo = asRecord(rec.album_info) || {};
  const transParam = asRecord(rec.trans_param) || {};
  const merged = { ...albumInfo, ...audioInfo, ...base, ...rec };

  const primaryHash = readStr(merged, 'hash', 'file_hash', 'audio_hash', 'hash_128', 'hash_320', 'hash_flac');
  const originalHash = readStr(merged, 'genting_hash', 'original_hash');
  const hash = primaryHash || originalHash;
  if (!hash) return null;

  const fullName = readStr(merged, 'audio_name', 'filename', 'songname', 'song_name', 'name');
  let title = readStr(merged, 'song_name', 'songname', 'title', 'name').replace(AUDIO_EXT_RE, '').trim();
  let artist = readStr(merged, 'author_name', 'singer_name', 'singername', 'singername_str', 'artist');
  if ((!title || !artist) && fullName) {
    const cleanedFull = fullName.replace(AUDIO_EXT_RE, '').trim();
    const parts = cleanedFull.split(/\s+-\s+/);
    if (parts.length >= 2) {
      if (!artist) artist = parts[0].trim();
      if (!title) title = parts.slice(1).join(' - ').trim();
    } else if (!title) {
      title = cleanedFull;
    }
  }

  let durSec = readNum(merged, 'timelength', 'duration', 'time_length');
  if (durSec > 10_000) durSec = Math.round(durSec / 1000);
  const mixSongId = readNum(
    merged,
    'album_audio_id',
    'mixsongid',
    'mix_song_id',
    'genting_album_audio_id',
    'audio_id',
  );
  const rawCover =
    readStr(albumInfo, 'sizable_cover', 'album_sizable_cover', 'cover', 'img') ||
    readStr(merged, 'sizable_cover', 'album_sizable_cover', 'union_cover', 'album_img', 'img', 'pic', 'cover', 'cover_url') ||
    readStr(transParam, 'union_cover');

  return {
    id: `lt_${hash.toLowerCase()}`,
    hash,
    originalHash: originalHash || undefined,
    hash320: readStr(merged, 'hash_320') || undefined,
    hashFlac: readStr(merged, 'hash_flac') || undefined,
    hashHigh: readStr(merged, 'hash_high') || undefined,
    mixSongId: mixSongId || undefined,
    albumId: readStr(merged, 'album_id', 'albumid') || undefined,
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
  const baseInfo = asRecord(rec.base_info) || {};
  const merged = { ...baseInfo, ...info, ...rec };
  const owner = {
    ...(asRecord(merged.creator) || {}),
    ...(asRecord(merged.user_info) || {}),
    ...(asRecord(merged.owner_info) || {}),
  };
  const curSong = {
    ...(asRecord(merged.song_info) || {}),
    ...(asRecord(merged.audio) || {}),
    ...(asRecord(merged.current_audio) || {}),
    ...(asRecord(merged.cur_song) || {}),
  };
  const curAlbum = {
    ...(asRecord(curSong.album) || {}),
    ...(asRecord(curSong.album_info) || {}),
  };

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

  const coverRaw =
    readStr(curAlbum, 'sizable_cover', 'album_sizable_cover', 'cover', 'img') ||
    readStr(curSong, 'sizable_cover', 'album_sizable_cover', 'img', 'cover', 'cover_url') ||
    readStr(merged, 'room_bg', 'bg_img', 'background_url', 'cover', 'img', 'pic') ||
    readStr(owner, 'user_pic', 'userpic', 'pic', 'avatar', 'headimg');

  const songName =
    readStr(merged, 'cur_song_name', 'song_name', 'audio_name') ||
    readStr(curSong, 'song_name', 'songname', 'audio_name', 'name');
  const artistName =
    readStr(merged, 'cur_singer_name', 'author_name', 'singer_name') ||
    readStr(curSong, 'author_name', 'singer_name', 'singername');

  const hidden = readOptionalInt(merged, 'is_hide');
  const roomStatus = readOptionalInt(merged, 'room_status');
  const statusNum = readOptionalInt(merged, 'status');
  const closed =
    Boolean(merged.closed) ||
    (hidden !== null ? hidden === 1 : false) ||
    (roomStatus !== null ? roomStatus === 0 || roomStatus === 2 || roomStatus === 3 : false) ||
    (statusNum !== null ? statusNum === 2 || statusNum === 3 : false);

  const ownerName =
    readStr(owner, 'nick_name', 'nickname', 'owner_name', 'name') ||
    readStr(merged, 'owner_name', 'owner_nickname', 'nick_name', 'nickname') ||
    '房主';
  const ownerId =
    readStr(owner, 'userid', 'user_id', 'owner_id', 'uid') ||
    readStr(merged, 'owner_userid', 'owner_id', 'ownerid', 'userid', 'create_userid');
  const ownerAvatar =
    readStr(owner, 'user_pic', 'userpic', 'owner_pic', 'avatar', 'headimg', 'pic', 'img') ||
    readStr(merged, 'user_pic', 'userpic', 'owner_pic', 'owner_avatar', 'headimg');

  const rawName = readStr(merged, 'room_name', 'room_theme', 'name', 'introduction', 'title');
  const fallbackName = ownerName !== '房主' ? `${ownerName}的众乐房` : `众乐房 #${id.slice(-4)}`;

  const parsedCount = readOptionalInt(
    merged,
    'member_count',
    'online_count',
    'online_user_count',
    'all_user_count',
    'member_num',
    'online_num',
    'people_num',
    'user_num',
    'count',
  );
  const allowChatRaw = readOptionalInt(merged, 'allow_chat', 'allowchat');

  return {
    id,
    name: rawName || fallbackName,
    ownerId,
    ownerName,
    ownerAvatarUrl: fixCoverUrl(ownerAvatar, 160),
    memberCount: Math.max(1, parsedCount ?? 0),
    memberLimit: readOptionalInt(merged, 'capacity', 'member_limit') || undefined,
    allowChat: allowChatRaw === null ? true : allowChatRaw !== 0 && allowChatRaw !== 2,
    currentSongName: songName.replace(AUDIO_EXT_RE, '').trim(),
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
    const hash = readStr(cur, 'hash', 'file_hash', 'audio_hash', 'cur_song', 'genting_hash');
    if (hash) {
      best = cur;
      break;
    }
    for (const k of ['progress_info', 'player', 'play_info', 'current_audio', 'audio', 'song', 'info', 'data']) {
      const child = asRecord(cur[k]);
      if (child) stack.push(child);
    }
  }
  if (!best) return null;
  const hash = readStr(best, 'hash', 'file_hash', 'audio_hash', 'cur_song');
  const originalHash = readStr(best, 'genting_hash', 'original_hash');
  const finalHash = hash || originalHash;
  if (!finalHash) return null;
  let pos = readNum(best, 'progress', 'play_progress', 'current_time', 'current_position', 'position', 'play_pos', 'pos', 'offset');
  if (pos > 10_000) pos /= 1000;

  const rootRec = asRecord(root) || {};
  const pauseRaw = rootRec.pause !== undefined ? rootRec.pause : best.pause;
  const pauseCode = pauseRaw !== undefined && pauseRaw !== '' ? Number(pauseRaw) : undefined;
  const stateStr = readStr(best, 'play_status', 'playstate', 'state', 'status').toLowerCase();
  const playing =
    pauseCode !== undefined && Number.isFinite(pauseCode)
      ? pauseCode === 1
      : stateStr === 'pause' || stateStr === 'paused' || stateStr === '0'
        ? false
        : true;
  return {
    hash: finalHash,
    originalHash: originalHash || undefined,
    mixSongId: readStr(best, 'mixsongid', 'mix_song_id', 'album_audio_id', 'genting_album_audio_id', 'audio_id'),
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
  const roomSongs = ref<Array<Song & { originalHash?: string }>>([]);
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
  let lastSyncedKey = '';
  let latestApiMemberCount = 0;
  let rawApiMembers: ListenTogetherMember[] = [];
  const enrichedSongCache = new Map<string, Song>();

  const joined = computed(() => phase.value === 'joined' && Boolean(activeRoom.value));
  const currentUserId = computed(() => String(accounts.activeAccount?.userid || '').trim());
  const isOwner = computed(() =>
    Boolean(joined.value && activeRoom.value?.ownerId && currentUserId.value && activeRoom.value.ownerId === currentUserId.value),
  );

  function findSongMatchingRemote(
    snap: ListenTogetherRemotePlayback | null,
  ): (Song & { originalHash?: string }) | null {
    if (!snap) return null;
    const h1 = snap.hash.toLowerCase();
    const h2 = snap.originalHash?.toLowerCase() || '';
    const mid = String(snap.mixSongId || '').trim();
    for (const s of roomSongs.value) {
      const sh = s.hash.toLowerCase();
      const oh = s.originalHash?.toLowerCase() || '';
      if (h1 && (sh === h1 || (oh && oh === h1))) return s;
      if (h2 && (sh === h2 || (oh && oh === h2))) return s;
      if (mid && mid !== '0' && s.mixSongId && String(s.mixSongId) === mid) return s;
    }
    return null;
  }

  const currentRoomSong = computed<Song | null>(() => {
    const matched = findSongMatchingRemote(remotePlayback.value);
    if (matched) return matched;
    const h = remotePlayback.value?.hash?.toLowerCase();
    if (h && enrichedSongCache.has(h)) return enrichedSongCache.get(h)!;
    return player.currentSong || roomSongs.value[0] || null;
  });

  function reconcileMembersAndCount() {
    const room = activeRoom.value;
    if (!room) return;
    const mergedMembers = ensureSelfAndOwnerInMembers(rawApiMembers, {
      selfUserId: currentUserId.value,
      selfNickname: accounts.activeAccount?.nickname || '我',
      selfAvatar: accounts.activeAccount?.avatar || '',
      ownerId: room.ownerId,
      ownerName: room.ownerName,
      ownerAvatar: room.ownerAvatarUrl,
    });
    members.value = mergedMembers;
    const accurateCount = Math.max(1, latestApiMemberCount, mergedMembers.length);
    if (room.memberCount !== accurateCount) {
      activeRoom.value = { ...room, memberCount: accurateCount };
    }
  }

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

      // Primary: KuGou Concept live genting_square (contains accurate online_count & cover metadata)
      let mapped: ListenTogetherRoom[] = [];
      try {
        const sqRes = await kugouApi.listenTogetherCall('discovery', 'genting_square', {
          page: targetPage,
          pagesize: 20,
          order_type: 1,
        });
        const sqBody = assertKugouOk(sqRes, '加载众乐房广场失败');
        mapped = extractListenTogetherList(sqBody)
          .map(mapListenTogetherRoom)
          .filter((r): r is ListenTogetherRoom => Boolean(r && !r.closed));
      } catch {
        // fallback to recommend list below
      }

      if (!mapped.length) {
        const res = await kugouApi.listenTogetherCall('music', 'list', {
          page: targetPage,
          pagesize: 20,
          loop_pick: 0,
          tags: '',
        });
        const body = assertKugouOk(res, '加载一起听广场失败');
        mapped = extractListenTogetherList(body)
          .map(mapListenTogetherRoom)
          .filter((r): r is ListenTogetherRoom => Boolean(r && !r.closed));
      }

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
      historyRooms.value = extractListenTogetherList(body)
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
        room_id: roomId,
        biz: LISTEN_TOGETHER_MUSIC_BIZ,
      });
      const body = assertKugouOk(res, '刷新房间详情失败');
      const unwrapped = unwrapData(body);
      const mapped = mapListenTogetherRoom(unwrapped);
      if (mapped && activeRoom.value?.id === roomId) {
        const detailRec = asRecord(unwrapped) || {};
        const rawCount = readOptionalInt(
          detailRec,
          'member_count',
          'online_count',
          'online_user_count',
          'all_user_count',
          'member_num',
          'online_num',
          'people_num',
          'user_num',
        );
        if (rawCount !== null && rawCount > 0) {
          latestApiMemberCount = rawCount;
        }
        const prev = activeRoom.value;
        activeRoom.value = {
          ...prev,
          ...mapped,
          ownerId: mapped.ownerId || prev.ownerId,
          ownerName: mapped.ownerName !== '房主' ? mapped.ownerName : prev.ownerName,
          ownerAvatarUrl: mapped.ownerAvatarUrl || prev.ownerAvatarUrl,
          coverUrl: mapped.coverUrl || prev.coverUrl,
          currentSongName: mapped.currentSongName || prev.currentSongName,
          currentArtistName: mapped.currentArtistName || prev.currentArtistName,
          memberCount: Math.max(1, latestApiMemberCount, members.value.length),
        };
        reconcileMembersAndCount();
      }
    } catch {
      // ignore transient error
    }
  }

  async function refreshRoomPlaylist(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('music', 'playlist', {
        roomid: roomId,
        room_id: roomId,
        pagesize: 50,
      });
      const body = assertKugouOk(res, '加载房间歌单失败');
      const data = asRecord(unwrapData(body));
      if (data?.list_version) listVersion.value = String(data.list_version);
      let list = extractListenTogetherList(body)
        .map(mapListenTogetherSong)
        .filter((s): s is Song & { originalHash?: string } => Boolean(s));

      // Guest fallback: some KuGou rooms only expose recent_playlist to listeners
      if (!list.length) {
        const recentRes = await kugouApi
          .listenTogetherCall('music', 'recent_playlist', { roomid: roomId, room_id: roomId })
          .catch(() => null);
        if (recentRes) {
          list = extractListenTogetherList(recentRes?.body ?? recentRes)
            .map(mapListenTogetherSong)
            .filter((s): s is Song & { originalHash?: string } => Boolean(s));
        }
      }

      if (list.length) {
        // Preserve already-enriched covers/titles when refreshing
        roomSongs.value = list.map((s) => {
          const cached = enrichedSongCache.get(s.hash.toLowerCase());
          if (!cached) return s;
          return {
            ...s,
            title: s.title === '歌曲同步中' ? cached.title : s.title,
            artist: s.artist === '未知歌手' ? cached.artist : s.artist,
            coverUrl: s.coverUrl || cached.coverUrl,
            album: s.album || cached.album,
            duration: s.duration || cached.duration,
          };
        });
      }
    } catch {
      // non-fatal
    }
  }

  async function refreshRoomMembers(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('music', 'members', {
        roomid: roomId,
        room_id: roomId,
        page: 1,
        pagesize: 100,
      });
      const body = assertKugouOk(res, '加载成员列表失败');
      const dataRec = asRecord(unwrapData(body)) || {};
      const reportedTotal = readOptionalInt(
        dataRec,
        'total',
        'member_count',
        'online_count',
        'online_user_count',
        'all_user_count',
        'count',
      );
      rawApiMembers = extractListenTogetherList(body)
        .map(mapListenTogetherMember)
        .filter((x): x is ListenTogetherMember => Boolean(x));

      if (reportedTotal !== null && reportedTotal > 0) {
        latestApiMemberCount = Math.max(reportedTotal, rawApiMembers.length);
      } else {
        latestApiMemberCount = rawApiMembers.length;
      }
      reconcileMembersAndCount();
    } catch {
      // Even if member API transiently fails, keep self + owner visible
      reconcileMembersAndCount();
    }
  }

  async function refreshMessages(roomId: string): Promise<void> {
    try {
      const res = await kugouApi.listenTogetherCall('chat', 'history', {
        room_id: roomId,
        biz: LISTEN_TOGETHER_MUSIC_BIZ,
        maxid: lastChatMaxId,
        pagesize: '30',
      });
      const body = assertKugouOk(res, '加载消息失败');
      const incoming: ListenTogetherMessage[] = extractListenTogetherList(body)
        .map((item) => {
          const r = asRecord(item);
          if (!r) return null;
          // Filter out cross-room messages if upstream attaches room tag (e.g. rm_1009:<roomId>)
          const tag = readStr(r, 'tag', 'room_tag');
          if (tag) {
            const colon = tag.lastIndexOf(':');
            const tagRoomId = colon >= 0 ? tag.slice(colon + 1).trim() : tag;
            if (tagRoomId && tagRoomId !== roomId) return null;
          }
          const msgObj = asRecord(r.message ?? r.msg ?? r.content) || r;
          const text = readStr(msgObj, 'alert', 'content', 'text', 'msg');
          if (!text) return null;
          const id = readStr(r, 'msgid', 'msg_id', 'id') || `${readNum(r, 'addtime', 'time', 'timestamp')}_${text.slice(0, 12)}`;
          const rawTs = readNum(r, 'addtime', 'time', 'timestamp', 'send_time', 'created_at');
          const sentAt = rawTs > 0 && rawTs < 10_000_000_000 ? rawTs * 1000 : rawTs || Date.now();
          const msgType = readNum(msgObj, 'msgtype', 'msg_type', 'type');
          return {
            id,
            userId: readStr(msgObj, 'userid', 'uid') || readStr(r, 'userid', 'user_id', 'sender_id'),
            nickname: readStr(msgObj, 'nickname', 'nick_name') || readStr(r, 'nickname', 'nick_name') || '听友',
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
      const res = await kugouApi.listenTogetherCall('music', 'song_order_list', {
        roomid: roomId,
        room_id: roomId,
      });
      const body = assertKugouOk(res, '加载点歌列表失败');
      songOrders.value = extractListenTogetherList(body)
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

  async function enrichTargetSongIfNeeded(song: Song & { originalHash?: string }): Promise<Song> {
    const key = song.hash.toLowerCase();
    const needsMeta =
      !song.coverUrl ||
      !song.title ||
      song.title === '歌曲同步中' ||
      song.title === '一起听同步曲目' ||
      song.artist === '众乐房' ||
      song.artist === '未知歌手';
    if (!needsMeta) return song;

    const cached = enrichedSongCache.get(key);
    if (cached) return { ...song, ...cached };

    const resolved = await kugouApi.resolveSongMetaByHash(song.hash, song.mixSongId);
    if (!resolved) return song;

    const next: Song = {
      ...song,
      title: resolved.title || song.title,
      artist: resolved.artist || song.artist,
      album: resolved.album || song.album,
      albumId: resolved.albumId || song.albumId,
      duration: resolved.duration || song.duration,
      coverUrl: resolved.coverUrl || song.coverUrl,
    };
    enrichedSongCache.set(key, next);
    // Also backfill roomSongs entry & room banner if matching
    const idx = roomSongs.value.findIndex((s) => s.hash.toLowerCase() === key);
    if (idx >= 0) {
      const updated = roomSongs.value.slice();
      updated[idx] = { ...updated[idx], ...next };
      roomSongs.value = updated;
    }
    if (activeRoom.value && (!activeRoom.value.coverUrl || !activeRoom.value.currentSongName)) {
      activeRoom.value = {
        ...activeRoom.value,
        coverUrl: activeRoom.value.coverUrl || next.coverUrl,
        currentSongName: activeRoom.value.currentSongName || next.title,
        currentArtistName: activeRoom.value.currentArtistName || next.artist,
      };
    }
    return next;
  }

  async function applyGuestRemotePlayback(snap: ListenTogetherRemotePlayback): Promise<void> {
    if (isOwner.value || playbackDetached.value || !snap.hash) return;
    const hashLower = snap.hash.toLowerCase();
    const curHash = player.currentSong?.hash?.toLowerCase() || '';
    const syncKey = `${hashLower}:${snap.mixSongId || ''}`;
    const elapsedSec = snap.playing ? Math.max(0, (Date.now() - snap.updatedAt) / 1000) : 0;
    const targetSec = Math.max(0, snap.positionSec + elapsedSec);

    let matched = findSongMatchingRemote(snap);
    const sameTrack =
      curHash === hashLower ||
      (matched && curHash === matched.hash.toLowerCase()) ||
      lastSyncedKey === syncKey;

    if (!sameTrack) {
      lastSyncedKey = syncKey;
      let targetSong: Song & { originalHash?: string } = matched || {
        id: `lt_${hashLower}`,
        hash: snap.hash,
        originalHash: snap.originalHash,
        mixSongId: Number(snap.mixSongId || 0) || undefined,
        title: activeRoom.value?.currentSongName || '歌曲同步中',
        artist: activeRoom.value?.currentArtistName || '未知歌手',
        album: '',
        duration: 0,
        coverUrl: activeRoom.value?.coverUrl || '',
      };

      // Enrich title / artist / cover before starting playback so MiniPlayer never shows placeholder text!
      targetSong = await enrichTargetSongIfNeeded(targetSong);

      const q = roomSongs.value.length ? roomSongs.value.slice() : [targetSong];
      let idx = q.findIndex(
        (s) =>
          s.hash.toLowerCase() === targetSong.hash.toLowerCase() ||
          (s.originalHash && s.originalHash.toLowerCase() === hashLower) ||
          (snap.mixSongId && s.mixSongId && String(s.mixSongId) === String(snap.mixSongId)),
      );
      if (idx < 0) {
        q.unshift(targetSong);
        idx = 0;
      } else {
        q[idx] = { ...q[idx], ...targetSong };
      }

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
        room_id: roomId,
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
        .listenTogetherCall(
          'room',
          'heartbeat',
          {
            groupid: roomId,
            room_id: roomId,
            biz: 1009,
          },
          { skipVerification: true },
        )
        .catch(() => {});
    }, HEARTBEAT_MS);
  }

  async function cleanupStaleSessionIfAny(): Promise<void> {
    try {
      const stRes = await kugouApi.listenTogetherCall('room', 'status', {
        room_id: '',
        biz: 1009,
      });
      const existingId = extractListenTogetherRoomId(stRes?.body ?? stRes);
      if (existingId) {
        await kugouApi
          .listenTogetherCall('room', 'leave', {
            groupid: existingId,
            room_id: existingId,
            biz: 1009,
          })
          .catch(() => {});
      }
    } catch {
      // non-fatal
    }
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
    lastSyncedKey = '';
    latestApiMemberCount = preview?.memberCount || 0;
    rawApiMembers = [];
    playbackDetached.value = false;
    messages.value = [];
    members.value = [];
    songOrders.value = [];
    roomSongs.value = [];

    try {
      ensureLoggedIn();
      let joinRes = await kugouApi.listenTogetherCall('room', 'join', {
        groupid: roomId,
        room_id: roomId,
        biz: 1009,
      });
      // Auto-recover 20006 stale session conflict cleanly once
      if (extractErrorCode(joinRes) === 20006) {
        await cleanupStaleSessionIfAny();
        joinRes = await kugouApi.listenTogetherCall('room', 'join', {
          groupid: roomId,
          room_id: roomId,
          biz: 1009,
        });
      }
      assertKugouOk(joinRes, '加入房间失败');

      activeRoom.value = {
        id: roomId,
        name: preview?.name || `众乐房 #${roomId.slice(-4)}`,
        ownerId: preview?.ownerId || '',
        ownerName: preview?.ownerName || '房主',
        ownerAvatarUrl: preview?.ownerAvatarUrl || '',
        memberCount: Math.max(1, preview?.memberCount || 1),
        allowChat: preview?.allowChat ?? true,
        currentSongName: preview?.currentSongName || '',
        currentArtistName: preview?.currentArtistName || '',
        coverUrl: preview?.coverUrl || '',
        notice: preview?.notice || '',
        tags: preview?.tags || [],
        closed: false,
      };
      phase.value = 'joined';
      // Immediately include owner + self before first network roundtrip completes
      reconcileMembersAndCount();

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
      const roomName = opts.name.trim() || `${accounts.activeAccount?.nickname || '弥音'}的众乐房`;
      let createRes = await kugouApi.listenTogetherCall('room', 'create', {
        biz: 1009,
        room_privacy: opts.privacy,
        introduction: roomName,
        room_name: roomName,
        capacity: opts.capacity || 20,
      });
      if (extractErrorCode(createRes) === 20006) {
        await cleanupStaleSessionIfAny();
        createRes = await kugouApi.listenTogetherCall('room', 'create', {
          biz: 1009,
          room_privacy: opts.privacy,
          introduction: roomName,
          room_name: roomName,
          capacity: opts.capacity || 20,
        });
      }
      const createBody = assertKugouOk(createRes, '创建众乐房失败');
      const roomId = extractListenTogetherRoomId(createBody);
      if (!roomId) throw new Error('未能获取新建房间号，请稍后重试');

      const seedSongs = (opts.songs?.length ? opts.songs : player.queue).filter((s) => Boolean(s.hash)).slice(0, 30);
      if (seedSongs.length) {
        const first = seedSongs[0];
        await kugouApi
          .listenTogetherCall('music', 'initialize', {
            roomid: roomId,
            room_id: roomId,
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
          room_id: roomId,
          biz: 1009,
        });
      } catch {
        // non-fatal
      }
    }
    activeRoom.value = null;
    roomSongs.value = [];
    members.value = [];
    rawApiMembers = [];
    latestApiMemberCount = 0;
    messages.value = [];
    songOrders.value = [];
    remotePlayback.value = null;
    playbackDetached.value = false;
    lastSyncedKey = '';
    lastChatMaxId = '0';
    phase.value = 'idle';
  }

  async function ownerPlaySong(song: Song): Promise<boolean> {
    if (!activeRoom.value || !isOwner.value || !song.hash) return false;
    try {
      await kugouApi.listenTogetherCall('music', 'switch_song', {
        roomid: activeRoom.value.id,
        room_id: activeRoom.value.id,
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
        room_id: activeRoom.value.id,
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
        room_id: activeRoom.value.id,
        action: 1,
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
        room_id: activeRoom.value.id,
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
        room_id: activeRoom.value.id,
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
        room_id: activeRoom.value.id,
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
        biz: 1009,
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
      lastSyncedKey = '';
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
