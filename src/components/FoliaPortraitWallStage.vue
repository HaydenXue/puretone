<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconCrosshair from '@iconify/icons-tabler/crosshair';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconPlaylist from '@iconify/icons-tabler/playlist';
import iconDisc from '@iconify/icons-tabler/disc';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { usePluginsStore } from '@/stores/plugins';
import { useStatsStore } from '@/stores/stats';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';
import {
  computeVisiblePortraitWallCells,
  hitTestPortraitWallCell,
  resolvePortraitWallGridSpec,
  type PortraitWallTab,
  type PortraitWallTileItem,
  type PortraitWallVisibleCell,
} from '@/utils/portraitWallLayout';

const router = useRouter();
const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const plugins = usePluginsStore();
const stats = useStatsStore();
const ui = useUiStore();

const stageRef = ref<HTMLElement | null>(null);
const canvasRef = ref<HTMLCanvasElement | null>(null);

const activeTab = computed<PortraitWallTab>({
  get: () => ui.portraitCoverWallTab,
  set: (val) => {
    ui.portraitCoverWallTab = val;
  },
});

const activeMosaicPreset = computed(() =>
  plugins.registeredLandscapeStages.find((s) => s.id === 'mosaic' || s.engine === 'folia-canvas-mosaic') || null,
);
const stageGapPx = computed(() => {
  const g = activeMosaicPreset.value?.options?.gap;
  if (g === 0) return 2;
  if (g === 6) return 12;
  return 8;
});

const wallItems = computed<PortraitWallTileItem[]>(() => {
  const tab = activeTab.value;
  if (tab === 'queue') {
    const seen = new Set<string>();
    const list: PortraitWallTileItem[] = [];
    player.queue.forEach((song, idx) => {
      const key = `${song.hash || song.id}`;
      if (seen.has(key)) return;
      seen.add(key);
      list.push({
        id: `q-${key}`,
        title: song.title,
        subtitle: song.artist,
        coverUrl: song.coverUrl || '',
        kind: 'queue',
        queueIndex: idx,
        active: idx === player.currentIndex,
      });
    });
    if (list.length < 12) {
      for (const s of player.recentPlays) {
        const key = `${s.hash || s.id}`;
        if (seen.has(key)) continue;
        seen.add(key);
        list.push({
          id: `rec-${key}`,
          title: s.title,
          subtitle: s.artist,
          coverUrl: s.coverUrl || '',
          kind: 'queue',
          active: player.currentSong?.hash === s.hash,
        });
      }
    }
    return list;
  }

  if (tab === 'albums') {
    const albumMap = new Map<string, PortraitWallTileItem>();
    const registerTrack = (song: {
      id: string;
      hash: string;
      title: string;
      artist: string;
      album?: string;
      albumId?: string;
      coverUrl?: string;
    }, qIdx?: number) => {
      const albumTitle = String(song.album || '').trim() || song.title;
      const key = (song.albumId || `${albumTitle}::${song.artist}`).toLowerCase();
      if (albumMap.has(key)) {
        const existing = albumMap.get(key)!;
        if (!existing.coverUrl && song.coverUrl) existing.coverUrl = song.coverUrl;
        return;
      }
      albumMap.set(key, {
        id: `alb-${key}`,
        title: albumTitle,
        subtitle: song.artist,
        coverUrl: song.coverUrl || '',
        kind: 'albums',
        albumId: song.albumId,
        albumName: albumTitle,
        songIndex: qIdx,
        active:
          Boolean(player.currentSong) &&
          (player.currentSong?.albumId
            ? player.currentSong.albumId === song.albumId
            : (player.currentSong?.album || player.currentSong?.title) === albumTitle),
      });
    };
    player.queue.forEach((s, idx) => registerTrack(s, idx));
    player.recentPlays.forEach((s) => registerTrack(s));
    for (const st of stats.topSongs) {
      registerTrack({
        id: st.key,
        hash: st.key,
        title: st.title,
        artist: st.artist,
        album: st.title,
        coverUrl: st.coverUrl,
      });
    }
    return Array.from(albumMap.values());
  }

  return playlistsStore.playlists.map((pl) => ({
    id: `pl-${pl.id}`,
    title: pl.name,
    subtitle: `${pl.trackCount || 0} 首`,
    coverUrl: pl.coverUrl || '',
    kind: 'playlists',
    playlistId: pl.id,
  }));
});

// ---- Bounded Non-CORS LRU Cover Cache ----
interface CachedCover {
  img: HTMLImageElement;
  status: 'loading' | 'ready' | 'error';
  lastUsed: number;
}
const MAX_CACHE = 120;
const coverCache = new Map<string, CachedCover>();
const loadQueue: string[] = [];
let inFlightLoads = 0;

function pumpCoverQueue() {
  if (!ui.portraitCoverWallOpen) return;
  while (inFlightLoads < 6 && loadQueue.length > 0) {
    const url = loadQueue.shift();
    if (!url) continue;
    const entry = coverCache.get(url);
    if (!entry || entry.status !== 'loading') continue;
    inFlightLoads += 1;
    entry.img.onload = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'ready';
      markDirty();
      pumpCoverQueue();
    };
    entry.img.onerror = () => {
      inFlightLoads = Math.max(0, inFlightLoads - 1);
      entry.status = 'error';
      pumpCoverQueue();
    };
    entry.img.src = url;
  }
}

function getCoverImg(url: string): HTMLImageElement | null {
  const clean = String(url || '').trim();
  if (!clean) return null;
  const now = performance.now();
  const cached = coverCache.get(clean);
  if (cached) {
    cached.lastUsed = now;
    return cached.status === 'ready' ? cached.img : null;
  }
  const img = new Image();
  img.decoding = 'async';
  img.referrerPolicy = 'no-referrer';
  coverCache.set(clean, { img, status: 'loading', lastUsed: now });
  if (coverCache.size > MAX_CACHE) {
    const oldest = Array.from(coverCache.entries()).sort((a, b) => a[1].lastUsed - b[1].lastUsed);
    for (let i = 0; i < oldest.length - MAX_CACHE; i += 1) {
      coverCache.delete(oldest[i][0]);
    }
  }
  loadQueue.push(clean);
  pumpCoverQueue();
  return null;
}

const FALLBACK_COLORS = ['#1d243b', '#33203d', '#1c3430', '#3a2229', '#252a45', '#342c20'];

// ---- Single-Canvas 120Hz 2D Pan & Momentum Physics ----
let viewW = 390;
let viewH = 844;
let panX = 12;
let panY = 92;
let velX = 0;
let velY = 0;
let isDragging = false;
let didMove = false;
let activePointerId = -1;
let downX = 0;
let downY = 0;
let startPanX = 0;
let startPanY = 0;
let lastMoveX = 0;
let lastMoveY = 0;
let lastMoveAt = 0;
let rafId = 0;
let lastRafTs = 0;
let dirty = true;
let lastCanvasW = 0;
let lastCanvasH = 0;
let lastDpr = 1;
let lastVisibleCells: PortraitWallVisibleCell[] = [];
let lastCellSize = 112;

function traceRoundBox(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) {
  const rad = Math.max(0, Math.min(r, Math.min(w, h) / 2));
  ctx.beginPath();
  if (rad <= 0.25) {
    ctx.rect(x, y, w, h);
    return;
  }
  ctx.moveTo(x + rad, y);
  ctx.lineTo(x + w - rad, y);
  ctx.quadraticCurveTo(x + w, y, x + w, y + rad);
  ctx.lineTo(x + w, y + h - rad);
  ctx.quadraticCurveTo(x + w, y + h, x + w - rad, y + h);
  ctx.lineTo(x + rad, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - rad);
  ctx.lineTo(x, y + rad);
  ctx.quadraticCurveTo(x, y, x + rad, y);
  ctx.closePath();
}

function drawCoverFit(ctx: CanvasRenderingContext2D, img: HTMLImageElement, x: number, y: number, s: number) {
  const iw = img.naturalWidth || img.width || 1;
  const ih = img.naturalHeight || img.height || 1;
  if (iw >= ih) {
    const sw = ih;
    ctx.drawImage(img, (iw - sw) * 0.5, 0, sw, ih, x, y, s, s);
  } else {
    const sh = iw;
    ctx.drawImage(img, 0, (ih - sh) * 0.5, iw, sh, x, y, s, s);
  }
}

function renderWall(nowMs: number) {
  const canvas = canvasRef.value;
  if (!canvas || viewW <= 0 || viewH <= 0) return;

  const dpr = Math.min(2.5, Math.max(1, window.devicePixelRatio || 1));
  const pxW = Math.round(viewW * dpr);
  const pxH = Math.round(viewH * dpr);
  if (lastCanvasW !== pxW || lastCanvasH !== pxH || lastDpr !== dpr) {
    canvas.width = pxW;
    canvas.height = pxH;
    lastCanvasW = pxW;
    lastCanvasH = pxH;
    lastDpr = dpr;
  }

  const ctx = canvas.getContext('2d');
  if (!ctx) return;

  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.fillStyle = '#07080d';
  ctx.fillRect(0, 0, viewW, viewH);

  const items = wallItems.value;
  const spec = resolvePortraitWallGridSpec(viewW, stageGapPx.value, items.length);
  lastCellSize = spec.cellSize;

  if (!items.length) {
    lastVisibleCells = [];
    ctx.fillStyle = 'rgba(255, 255, 255, 0.48)';
    ctx.font = '600 14px -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('暂无封面内容，播放或收藏歌曲后即可呈现视界墙', viewW * 0.5, viewH * 0.5);
    return;
  }

  const cells = computeVisiblePortraitWallCells(items, spec, panX, panY, viewW, viewH);
  lastVisibleCells = cells;
  const showCaptions = Boolean(activeMosaicPreset.value?.options?.showTileCaptions) || activeTab.value === 'playlists';

  for (let i = 0; i < cells.length; i += 1) {
    const cell = cells[i];
    const s = spec.cellSize;
    ctx.save();
    traceRoundBox(ctx, cell.x, cell.y, s, s, spec.radius);
    ctx.clip();

    ctx.fillStyle = FALLBACK_COLORS[(cell.itemIndex + cell.col) % FALLBACK_COLORS.length];
    ctx.fillRect(cell.x, cell.y, s, s);

    const img = getCoverImg(cell.item.coverUrl);
    if (img) {
      drawCoverFit(ctx, img, cell.x, cell.y, s);
    } else {
      ctx.fillStyle = 'rgba(255, 255, 255, 0.25)';
      ctx.font = '700 22px sans-serif';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText('♪', cell.x + s * 0.5, cell.y + s * 0.5);
    }

    if (showCaptions) {
      const grad = ctx.createLinearGradient(0, cell.y + s * 0.55, 0, cell.y + s);
      grad.addColorStop(0, 'rgba(0, 0, 0, 0)');
      grad.addColorStop(1, 'rgba(5, 6, 12, 0.82)');
      ctx.fillStyle = grad;
      ctx.fillRect(cell.x, cell.y + s * 0.55, s, s * 0.45);
      ctx.fillStyle = '#ffffff';
      ctx.font = '600 10.5px -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif';
      ctx.textAlign = 'left';
      ctx.textBaseline = 'bottom';
      const maxChars = Math.max(4, Math.floor((s - 12) / 10.5));
      const label = cell.item.title.length > maxChars ? `${cell.item.title.slice(0, maxChars - 1)}…` : cell.item.title;
      ctx.fillText(label, cell.x + 6, cell.y + s - 6);
    }

    if (cell.item.active) {
      const badgeW = 22;
      const badgeH = 16;
      const bx = cell.x + s - badgeW - 6;
      const by = cell.y + 6;
      traceRoundBox(ctx, bx, by, badgeW, badgeH, 8);
      ctx.fillStyle = 'rgba(8, 10, 18, 0.72)';
      ctx.fill();
      ctx.fillStyle = '#ffffff';
      for (let b = 0; b < 3; b += 1) {
        const bh = player.isPlaying ? 3.5 + 5 * (0.5 + 0.5 * Math.sin(nowMs * 0.008 + b * 1.4)) : 4;
        ctx.fillRect(bx + 5 + b * 4.5, by + badgeH - 4 - bh, 2, bh);
      }
    }
    ctx.restore();

    if (cell.item.active) {
      ctx.save();
      ctx.strokeStyle = player.palette.accentLight || '#ff5d7d';
      ctx.lineWidth = 2.2;
      traceRoundBox(ctx, cell.x + 1, cell.y + 1, s - 2, s - 2, spec.radius);
      ctx.stroke();
      ctx.restore();
    } else if (spec.gap > 0) {
      ctx.save();
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
      ctx.lineWidth = 0.75;
      traceRoundBox(ctx, cell.x + 0.5, cell.y + 0.5, s - 1, s - 1, spec.radius);
      ctx.stroke();
      ctx.restore();
    }
  }
}

function stopRaf() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
  lastRafTs = 0;
}

function markDirty() {
  dirty = true;
  if (!rafId && ui.portraitCoverWallOpen) {
    lastRafTs = performance.now();
    rafId = requestAnimationFrame(stepFrame);
  }
}

function stepFrame(now: number) {
  rafId = 0;
  if (!ui.portraitCoverWallOpen) return;

  const dt = Math.min(0.05, Math.max(0.001, (now - lastRafTs) / 1000));
  lastRafTs = now;
  let needMore = false;

  if (!isDragging && (Math.abs(velX) > 6 || Math.abs(velY) > 6)) {
    panX += velX * dt;
    panY += velY * dt;
    const damp = Math.exp(-3.8 * dt);
    velX *= damp;
    velY *= damp;
    dirty = true;
    needMore = true;
  } else if (!isDragging) {
    velX = 0;
    velY = 0;
  }

  if (player.isPlaying) {
    dirty = true;
    needMore = true;
  }

  if (dirty) {
    renderWall(now);
    dirty = false;
  }

  if (needMore) {
    rafId = requestAnimationFrame(stepFrame);
  }
}

function recenterWall() {
  echoSystem.haptic('selection');
  velX = 0;
  velY = 0;
  panX = 12;
  panY = 92;
  markDirty();
}

function onPointerDown(e: PointerEvent) {
  if (e.button !== 0 && e.pointerType === 'mouse') return;
  activePointerId = e.pointerId;
  isDragging = true;
  didMove = false;
  velX = 0;
  velY = 0;
  downX = e.clientX;
  downY = e.clientY;
  startPanX = panX;
  startPanY = panY;
  lastMoveX = e.clientX;
  lastMoveY = e.clientY;
  lastMoveAt = performance.now();
  try {
    canvasRef.value?.setPointerCapture(e.pointerId);
  } catch {
    // ignore
  }
}

function onPointerMove(e: PointerEvent) {
  if (!isDragging || e.pointerId !== activePointerId) return;
  const dx = e.clientX - downX;
  const dy = e.clientY - downY;
  if (Math.hypot(dx, dy) > 7) didMove = true;
  panX = startPanX + dx;
  panY = startPanY + dy;

  const now = performance.now();
  const dtSec = Math.max(0.005, (now - lastMoveAt) / 1000);
  velX = (e.clientX - lastMoveX) / dtSec;
  velY = (e.clientY - lastMoveY) / dtSec;
  lastMoveX = e.clientX;
  lastMoveY = e.clientY;
  lastMoveAt = now;
  markDirty();
}

function onPointerUp(e: PointerEvent) {
  if (e.pointerId !== activePointerId) return;
  isDragging = false;
  activePointerId = -1;
  try {
    canvasRef.value?.releasePointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  if (didMove) {
    velX = Math.max(-2200, Math.min(2200, velX));
    velY = Math.max(-2200, Math.min(2200, velY));
    markDirty();
    return;
  }

  const el = stageRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  const hit = hitTestPortraitWallCell(lastVisibleCells, lastCellSize, e.clientX - rect.left, e.clientY - rect.top);
  if (!hit) return;

  const item = hit.item;
  if (item.kind === 'playlists' && item.playlistId) {
    echoSystem.haptic('light');
    ui.portraitCoverWallOpen = false;
    void router.push(`/playlist/${encodeURIComponent(item.playlistId)}`);
    return;
  }
  if (item.kind === 'albums') {
    echoSystem.haptic('light');
    if (item.albumId) {
      ui.portraitCoverWallOpen = false;
      void router.push(`/album/${encodeURIComponent(item.albumId)}`);
      return;
    }
    if (typeof item.songIndex === 'number' && item.songIndex >= 0 && item.songIndex < player.queue.length) {
      void player.playQueue(player.queue, item.songIndex);
      return;
    }
  }
  if (typeof item.queueIndex === 'number' && item.queueIndex >= 0 && item.queueIndex < player.queue.length) {
    echoSystem.haptic('medium');
    if (item.queueIndex === player.currentIndex) {
      void player.togglePlay();
    } else {
      void player.playQueue(player.queue, item.queueIndex);
    }
    return;
  }
  const recentMatch = player.recentPlays.find((s) => `rec-${s.hash || s.id}` === item.id);
  if (recentMatch) {
    echoSystem.haptic('medium');
    void player.playQueue([recentMatch, ...player.queue.filter((q) => q.hash !== recentMatch.hash)], 0);
  }
}

function measureWall() {
  const el = stageRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  if (rect.width > 40 && rect.height > 40) {
    viewW = Math.round(rect.width);
    viewH = Math.round(rect.height);
    markDirty();
  }
}

function switchTab(tab: PortraitWallTab) {
  echoSystem.haptic('selection');
  activeTab.value = tab;
  if (tab === 'playlists' && !playlistsStore.playlists.length) {
    void playlistsStore.fetchPlaylists(false);
  }
  markDirty();
}

function openNowPlayingFromPill() {
  echoSystem.haptic('light');
  ui.portraitCoverWallOpen = false;
  if (player.currentSong) {
    ui.openNowPlaying('cover');
  } else {
    void router.push('/library');
  }
}

function openLandscapeFromWall() {
  echoSystem.haptic('light');
  if (!player.currentSong) {
    ui.showToast('请先点选一首歌曲再进入横屏矩阵');
    return;
  }
  ui.portraitCoverWallOpen = false;
  ui.openNowPlayingLandscape('mosaic');
}

watch(
  () => [ui.portraitCoverWallOpen, activeTab.value, wallItems.value.length, player.currentIndex, stageGapPx.value],
  ([open]) => {
    if (open) {
      if (playlistsStore.playlists.length === 0) {
        void playlistsStore.fetchPlaylists(false);
      }
      measureWall();
      pumpCoverQueue();
      markDirty();
    } else {
      stopRaf();
    }
  },
  { immediate: true },
);

let resizeObs: ResizeObserver | null = null;
onMounted(() => {
  measureWall();
  if (typeof ResizeObserver !== 'undefined' && stageRef.value) {
    resizeObs = new ResizeObserver(() => measureWall());
    resizeObs.observe(stageRef.value);
  }
});

onUnmounted(() => {
  stopRaf();
  resizeObs?.disconnect();
  resizeObs = null;
});
</script>

<template>
  <Transition name="am-sheet">
    <div
      v-if="ui.portraitCoverWallOpen"
      ref="stageRef"
      class="pw-root"
      data-folia-portrait-wall
    >
      <!-- Single-Canvas Infinite Brick Cover Wall -->
      <canvas
        ref="canvasRef"
        class="pw-canvas"
        @pointerdown="onPointerDown"
        @pointermove="onPointerMove"
        @pointerup="onPointerUp"
        @pointercancel="onPointerUp"
      />

      <!-- Top & bottom soft optical edge feathering so floating pills pop cleanly -->
      <div class="pw-top-vignette" />
      <div class="pw-bottom-vignette" />

      <!-- Floating Translucent Header + Segmented Filter Capsule (Screenshot-Matched Layout) -->
      <header class="pw-header">
        <div class="flex items-center justify-between gap-3">
          <div class="pw-brand-pill px-3.5 py-1.5 rounded-full inline-flex items-center gap-2">
            <span class="text-[17px] font-bold tracking-tight text-white">封面视界</span>
            <span class="text-[11px] font-semibold text-white/65 tabular-nums">{{ wallItems.length }}</span>
          </div>

          <div class="flex items-center gap-2">
            <button
              type="button"
              class="pw-circle-btn am-tap"
              aria-label="视图回中"
              @click="recenterWall"
            >
              <Icon :icon="iconCrosshair" class="w-4.5 h-4.5 text-white/90" />
            </button>
            <button
              type="button"
              class="pw-circle-btn am-tap"
              aria-label="退出封面视界"
              data-portrait-wall-close
              @click="ui.portraitCoverWallOpen = false"
            >
              <Icon :icon="iconX" class="w-4.5 h-4.5 text-white" />
            </button>
          </div>
        </div>

        <div class="mt-2.5 flex justify-center">
          <div class="pw-seg-pill" data-portrait-wall-tabs>
            <button
              type="button"
              class="pw-seg-btn am-tap"
              :class="{ 'is-active': activeTab === 'queue' }"
              @click="switchTab('queue')"
            >
              队列
            </button>
            <button
              type="button"
              class="pw-seg-btn am-tap"
              :class="{ 'is-active': activeTab === 'albums' }"
              @click="switchTab('albums')"
            >
              专辑
            </button>
            <button
              type="button"
              class="pw-seg-btn am-tap"
              :class="{ 'is-active': activeTab === 'playlists' }"
              @click="switchTab('playlists')"
            >
              歌单
            </button>
          </div>
        </div>
      </header>

      <!-- Floating Bottom Frosted Mini-Player Bar (Screenshot-Matched Dock) -->
      <footer class="pw-footer">
        <button
          type="button"
          class="pw-dock-circle am-tap"
          aria-label="横屏封面矩阵"
          @click="openLandscapeFromWall"
        >
          <Icon :icon="iconDisc" class="w-5 h-5 text-white/92" />
        </button>

        <div
          class="pw-mini-pill am-tap"
          role="button"
          tabindex="0"
          data-portrait-wall-mini
          @click="openNowPlayingFromPill"
        >
          <div class="pw-mini-thumb">
            <img
              v-if="player.currentSong?.coverUrl"
              :src="player.currentSong.coverUrl"
              alt=""
              class="w-full h-full object-cover"
            />
            <Icon v-else :icon="iconPlaylist" class="w-4 h-4 text-white/65" />
          </div>
          <div class="min-w-0 flex-1">
            <div class="text-[13px] font-semibold text-white truncate leading-tight">
              {{ player.currentSong?.title || '点选封面开始聆听' }}
            </div>
            <div class="text-[11px] text-white/65 truncate leading-tight mt-0.5">
              {{ player.currentSong?.artist || '弥音 · Folia 封面视界' }}
            </div>
          </div>
          <button
            type="button"
            class="pw-mini-play am-tap"
            aria-label="播放/暂停"
            @click.stop="player.togglePlay()"
          >
            <Icon
              :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
              class="w-4 h-4 text-white"
            />
          </button>
        </div>

        <button
          type="button"
          class="pw-dock-circle pw-dock-accent am-tap"
          aria-label="下一首"
          @click="player.next()"
        >
          <Icon :icon="iconPlayerTrackNextFilled" class="w-4.5 h-4.5 text-white" />
        </button>
      </footer>
    </div>
  </Transition>
</template>

<style scoped>
.pw-root {
  position: fixed;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 66;
  background: #07080d;
  overflow: hidden;
  user-select: none;
}

.pw-canvas {
  display: block;
  width: 100%;
  height: 100%;
  touch-action: none;
  cursor: grab;
}

.pw-canvas:active {
  cursor: grabbing;
}

.pw-top-vignette {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  height: 144px;
  pointer-events: none;
  background: linear-gradient(180deg, rgba(7, 8, 13, 0.84) 0%, rgba(7, 8, 13, 0.42) 56%, rgba(7, 8, 13, 0) 100%);
}

.pw-bottom-vignette {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 112px;
  pointer-events: none;
  background: linear-gradient(0deg, rgba(7, 8, 13, 0.86) 0%, rgba(7, 8, 13, 0.36) 62%, rgba(7, 8, 13, 0) 100%);
}

.pw-header {
  position: absolute;
  top: max(var(--safe-top), 12px);
  left: 14px;
  right: 14px;
  z-index: 12;
  pointer-events: none;
}

.pw-brand-pill,
.pw-circle-btn,
.pw-seg-pill,
.pw-dock-circle,
.pw-mini-pill {
  pointer-events: auto;
  background: rgba(16, 18, 28, 0.76);
  border: 0.5px solid rgba(255, 255, 255, 0.22);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.18), 0 10px 26px rgba(0, 0, 0, 0.42);
}

.pw-circle-btn {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.pw-seg-pill {
  display: inline-flex;
  align-items: center;
  padding: 3px;
  border-radius: 999px;
  gap: 2px;
}

.pw-seg-btn {
  border: 0;
  border-radius: 999px;
  height: 30px;
  padding: 0 18px;
  background: transparent;
  color: rgba(255, 255, 255, 0.72);
  font-size: 13px;
  font-weight: 600;
  cursor: pointer;
}

.pw-seg-btn.is-active {
  background: rgba(255, 255, 255, 0.92);
  color: #101218;
}

.pw-footer {
  position: absolute;
  left: 14px;
  right: 14px;
  bottom: max(var(--safe-bottom), 16px);
  z-index: 12;
  display: flex;
  align-items: center;
  gap: 10px;
  pointer-events: none;
}

.pw-dock-circle {
  width: 46px;
  height: 46px;
  border-radius: 50%;
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.pw-dock-accent {
  background: linear-gradient(135deg, rgba(250, 36, 60, 0.86), rgba(255, 102, 74, 0.86));
  border-color: rgba(255, 255, 255, 0.28);
}

.pw-mini-pill {
  flex: 1;
  min-width: 0;
  height: 48px;
  padding: 0 8px 0 6px;
  border-radius: 999px;
  display: flex;
  align-items: center;
  gap: 10px;
  cursor: pointer;
}

.pw-mini-thumb {
  width: 36px;
  height: 36px;
  border-radius: 50%;
  overflow: hidden;
  background: rgba(255, 255, 255, 0.12);
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.pw-mini-play {
  width: 32px;
  height: 32px;
  border-radius: 50%;
  border: 0;
  background: rgba(255, 255, 255, 0.16);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}
</style>
