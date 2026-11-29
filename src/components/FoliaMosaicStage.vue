<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconRepeat from '@iconify/icons-tabler/repeat';
import iconRepeatOnce from '@iconify/icons-tabler/repeat-once';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import {
  buildFoliaMosaicColumns,
  computeActiveLineSweepRatio,
  formatTrackIndexBadge,
} from '@/utils/foliaMosaic';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';

const props = defineProps<{
  active: boolean;
  displayedCoverUrl: string;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();
const { t } = useI18n();

const wallScrollRef = ref<HTMLElement | null>(null);

// ---- Mosaic Wall Columns ----

const mosaicColumns = computed(() =>
  buildFoliaMosaicColumns(player.queue, player.currentIndex, 14, 3),
);

const currentBadge = computed(() => formatTrackIndexBadge(player.currentIndex));

function centerWallScroll(smooth = false) {
  const el = wallScrollRef.value;
  if (!el) return;
  const maxScroll = Math.max(0, el.scrollWidth - el.clientWidth);
  if (maxScroll <= 0) return;
  const target = Math.round(maxScroll * 0.5);
  try {
    el.scrollTo({ left: target, behavior: smooth ? 'smooth' : 'auto' });
  } catch {
    el.scrollLeft = target;
  }
}

watch(
  () => [props.active, player.currentIndex, player.queue.length],
  ([isAct]) => {
    if (!isAct) return;
    void nextTick(() => centerWallScroll(false));
  },
  { immediate: true },
);

// ---- Anti-Misclick Horizontal Drag Guard (>10px locks as browse scroll, NEVER switches track) ----

let wallStartX = 0;
let wallStartY = 0;
let wallDragged = false;
let lastWallDragAt = 0;

function onWallPointerDown(e: PointerEvent) {
  wallStartX = e.clientX;
  wallStartY = e.clientY;
  wallDragged = false;
}

function onWallPointerMove(e: PointerEvent) {
  if (wallDragged) return;
  const dx = e.clientX - wallStartX;
  const dy = e.clientY - wallStartY;
  if (Math.abs(dx) > 10 || Math.abs(dy) > 10) {
    wallDragged = true;
    lastWallDragAt = Date.now();
  }
}

function onWallPointerUp() {
  if (wallDragged) {
    lastWallDragAt = Date.now();
  }
}

function onWallTouchStart(e: TouchEvent) {
  const t0 = e.touches[0];
  if (!t0) return;
  wallStartX = t0.clientX;
  wallStartY = t0.clientY;
  wallDragged = false;
}

function onWallTouchMove(e: TouchEvent) {
  if (wallDragged) return;
  const t0 = e.touches[0];
  if (!t0) return;
  const dx = t0.clientX - wallStartX;
  const dy = t0.clientY - wallStartY;
  if (Math.abs(dx) > 10 || Math.abs(dy) > 10) {
    wallDragged = true;
    lastWallDragAt = Date.now();
  }
}

function onWallTouchEnd() {
  if (wallDragged) {
    lastWallDragAt = Date.now();
  }
}

function onTileClick(queueIndex: number) {
  if (wallDragged || Date.now() - lastWallDragAt < 220) return;
  if (queueIndex < 0 || queueIndex >= player.queue.length) return;
  echoSystem.haptic('light');
  if (queueIndex === player.currentIndex) {
    void player.togglePlay();
  } else {
    void player.playQueue(player.queue, queueIndex);
  }
}

// ---- Dynamic Accent Glow for Hero Card ----

function hexToRgbTuple(hex: string): [number, number, number] {
  const clean = String(hex || '').replace(/^#/, '').trim();
  if (/^[0-9a-fA-F]{6}$/.test(clean)) {
    return [
      parseInt(clean.slice(0, 2), 16),
      parseInt(clean.slice(2, 4), 16),
      parseInt(clean.slice(4, 6), 16),
    ];
  }
  return [250, 45, 72];
}

const accentHex = computed(() => player.palette?.accentDark || '#fa2d48');

const heroCardStyle = computed(() => {
  const [r, g, b] = hexToRgbTuple(accentHex.value);
  return {
    borderColor: `rgba(${r}, ${g}, ${b}, 0.88)`,
    boxShadow: `0 22px 56px rgba(0, 0, 0, 0.72), 0 0 28px rgba(${r}, ${g}, ${b}, 0.34)`,
  };
});

const accentDotStyle = computed(() => {
  const [r, g, b] = hexToRgbTuple(accentHex.value);
  return {
    backgroundColor: accentHex.value,
    boxShadow: `0 0 10px rgba(${r}, ${g}, ${b}, 0.9)`,
  };
});

// ---- Real-Time 2-Line Synced Lyrics with Smooth Word Sweep ----

const currentTrackOffsetKey = computed(() => {
  const s = player.currentSong;
  return s ? (s.hash ? s.hash.toLowerCase() : s.id) : '';
});
const lyricOffsetMs = computed(() => settings.getLyricOffset(currentTrackOffsetKey.value));

const interpolatedMs = ref(player.currentTimeMs);
let rafId = 0;

function stopLyricRaf() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
}

function tickLyricRaf() {
  interpolatedMs.value = player.getInterpolatedTimeMs();
  if (props.active && player.isPlaying) {
    rafId = requestAnimationFrame(tickLyricRaf);
  } else {
    rafId = 0;
  }
}

function syncLyricRafState() {
  interpolatedMs.value = player.getInterpolatedTimeMs();
  if (props.active && player.isPlaying) {
    if (!rafId) rafId = requestAnimationFrame(tickLyricRaf);
  } else {
    stopLyricRaf();
  }
}

watch(
  () => [props.active, player.isPlaying, player.currentTimeMs],
  () => syncLyricRafState(),
  { immediate: true },
);

const lyricPlaybackMs = computed(() => interpolatedMs.value + lyricOffsetMs.value);

const activeLyricIndex = computed(() => {
  const lines = player.lyrics.lines;
  if (!lines.length) return -1;
  const tMs = lyricPlaybackMs.value;
  let lo = 0;
  let hi = lines.length - 1;
  let ans = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].startMs <= tMs + 100) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans >= 0 ? ans : 0;
});

const activeLyricLine = computed(() => {
  const idx = activeLyricIndex.value;
  return idx >= 0 ? player.lyrics.lines[idx] ?? null : null;
});

const secondaryLyricText = computed(() => {
  const idx = activeLyricIndex.value;
  if (idx < 0) return '';
  const cur = player.lyrics.lines[idx];
  if (settings.showTranslation && cur?.translation?.trim()) {
    return cur.translation.trim();
  }
  return player.lyrics.lines[idx + 1]?.text?.trim() || '';
});

const activeSweepPct = computed(() => {
  const ratio = computeActiveLineSweepRatio(activeLyricLine.value, lyricPlaybackMs.value);
  return Math.round(ratio * 1000) / 10;
});

const activeLyricSweepStyle = computed(() => {
  const p = activeSweepPct.value;
  const edge = Math.min(100, p + 4);
  return {
    backgroundImage: `linear-gradient(90deg, #ffffff 0%, #ffffff ${p}%, rgba(255, 255, 255, 0.44) ${edge}%, rgba(255, 255, 255, 0.44) 100%)`,
  };
});

// ---- Minimal Bottom Scrubber & Transport ----

const scrubbing = ref(false);
const scrubRatio = ref(0);
let scrubPointerId: number | null = null;

const progressRatio = computed(() => {
  if (scrubbing.value) return scrubRatio.value;
  if (!player.durationMs) return 0;
  return Math.max(0, Math.min(1, interpolatedMs.value / player.durationMs));
});

const displayElapsedMs = computed(() =>
  scrubbing.value ? Math.round(scrubRatio.value * player.durationMs) : interpolatedMs.value,
);

function fmtMmSs(ms: number): string {
  const sec = Math.max(0, Math.floor(ms / 1000));
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
}

function updateScrub(el: HTMLElement, clientX: number) {
  const rect = el.getBoundingClientRect();
  scrubRatio.value = Math.max(0, Math.min(1, (clientX - rect.left) / Math.max(1, rect.width)));
}

function onScrubDown(e: PointerEvent) {
  e.stopPropagation();
  const el = e.currentTarget as HTMLElement;
  scrubPointerId = e.pointerId;
  try {
    el.setPointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  scrubbing.value = true;
  echoSystem.haptic('selection');
  updateScrub(el, e.clientX);
}

function onScrubMove(e: PointerEvent) {
  if (!scrubbing.value || e.pointerId !== scrubPointerId) return;
  e.stopPropagation();
  updateScrub(e.currentTarget as HTMLElement, e.clientX);
}

function finishScrub(e: PointerEvent, commit: boolean) {
  if (!scrubbing.value || e.pointerId !== scrubPointerId) return;
  e.stopPropagation();
  const el = e.currentTarget as HTMLElement;
  try {
    if (el.hasPointerCapture?.(e.pointerId)) el.releasePointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  scrubPointerId = null;
  scrubbing.value = false;
  if (commit && player.durationMs > 0) {
    echoSystem.haptic('light');
    void player.seek(Math.round(scrubRatio.value * player.durationMs));
  }
}

const playModeIcon = computed(() => {
  if (player.playMode === 'shuffle') return iconArrowsShuffle;
  if (player.playMode === 'repeat-one') return iconRepeatOnce;
  return iconRepeat;
});

onMounted(() => {
  if (props.active) {
    void nextTick(() => centerWallScroll(false));
  }
});

onUnmounted(() => {
  stopLyricRaf();
});
</script>

<template>
  <div v-if="player.currentSong" class="fm-root" data-folia-mosaic-stage>
    <!-- Full-Bleed 3-Row Dimmed Album Cover Mosaic Wall -->
    <div
      ref="wallScrollRef"
      class="fm-wall-scroll"
      data-folia-mosaic-wall
      @pointerdown="onWallPointerDown"
      @pointermove="onWallPointerMove"
      @pointerup="onWallPointerUp"
      @touchstart.passive="onWallTouchStart"
      @touchmove.passive="onWallTouchMove"
      @touchend.passive="onWallTouchEnd"
    >
      <div class="fm-wall-track">
        <div
          v-for="col in mosaicColumns"
          :key="`fm-col-${col.colIndex}`"
          class="fm-col"
        >
          <button
            v-for="tile in col.tiles"
            :key="tile.key"
            type="button"
            class="fm-tile"
            :class="{ 'is-current': tile.isCurrent }"
            :aria-label="tile.song.title"
            @click="onTileClick(tile.queueIndex)"
          >
            <img
              v-if="tile.song.coverUrl"
              :src="tile.song.coverUrl"
              loading="lazy"
              decoding="async"
              alt=""
              class="fm-tile-img"
            />
            <div v-else class="fm-tile-fallback">
              <Icon :icon="iconMusic" class="w-5 h-5 text-white/30" />
            </div>
            <div class="fm-tile-scrim" />
            <span class="fm-tile-badge tabular-nums">{{ tile.badge }}</span>
            <span class="fm-tile-title">{{ tile.song.title }}</span>
          </button>
        </div>
      </div>
    </div>

    <!-- Soft Cinematic Outer Vignette -->
    <div class="fm-vignette" />

    <!-- Centered Glowing Accent-Bordered Hero Card -->
    <div
      class="fm-hero-card"
      :style="heroCardStyle"
      data-folia-hero-card
      @click.stop
    >
      <img
        v-if="displayedCoverUrl"
        :src="displayedCoverUrl"
        decoding="async"
        :alt="player.currentSong.title"
        class="fm-hero-bg"
      />
      <div v-else class="fm-hero-bg fm-hero-bg-empty" />
      <div class="fm-hero-scrim" />

      <div class="fm-hero-content">
        <!-- Top-Left: Now Playing Status + Track Info -->
        <div class="fm-hero-header">
          <div class="fm-status-row">
            <span class="fm-status-dot" :style="accentDotStyle" />
            <span class="fm-status-text tabular-nums">
              {{ t('np.mosaicNowPlaying') }} · #{{ currentBadge }}
            </span>
          </div>
          <div class="fm-track-title">{{ player.currentSong.title }}</div>
          <div class="fm-track-artist">{{ player.currentSong.artist }}</div>
        </div>

        <!-- Center: 2-Line Cinematic Live Synced Lyrics -->
        <div
          class="fm-lyrics-stage"
          data-folia-lyrics
          @click="player.togglePlay()"
        >
          <template v-if="activeLyricLine?.text">
            <div class="fm-lyric-active" :style="activeLyricSweepStyle">
              {{ activeLyricLine.text }}
            </div>
            <div v-if="secondaryLyricText" class="fm-lyric-next">
              {{ secondaryLyricText }}
            </div>
          </template>
          <div v-else class="fm-lyric-empty">
            {{ player.lyricsLoading ? t('common.loading') : t('np.mosaicNoLyrics') }}
          </div>
        </div>

        <!-- Bottom: Minimal 4-Button Transparent Transport + mm:ss Timestamp -->
        <div class="fm-hero-controls">
          <div class="fm-transport-group">
            <button
              type="button"
              class="fm-ctl-btn am-tap"
              :aria-label="player.isPlaying ? 'Pause' : 'Play'"
              data-folia-play-btn
              @click="player.togglePlay()"
            >
              <Icon :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-4 h-4" />
            </button>
            <button
              type="button"
              class="fm-ctl-btn am-tap"
              aria-label="Previous"
              data-folia-prev-btn
              @click="player.previous(true)"
            >
              <Icon :icon="iconPlayerTrackPrevFilled" class="w-3.5 h-3.5" />
            </button>
            <button
              type="button"
              class="fm-ctl-btn am-tap"
              aria-label="Next"
              data-folia-next-btn
              @click="player.next()"
            >
              <Icon :icon="iconPlayerTrackNextFilled" class="w-3.5 h-3.5" />
            </button>
            <button
              type="button"
              class="fm-ctl-btn am-tap"
              aria-label="Play Mode"
              data-folia-mode-btn
              @click="player.cyclePlayMode()"
            >
              <Icon :icon="playModeIcon" class="w-3.5 h-3.5" />
            </button>
          </div>
          <span class="fm-time-readout tabular-nums">
            {{ fmtMmSs(displayElapsedMs) }} / {{ fmtMmSs(player.durationMs) }}
          </span>
        </div>
      </div>

      <!-- Flush Bottom-Edge 2.5px Interactive Scrubber -->
      <div
        class="fm-edge-scrub-hit"
        data-folia-scrubber
        @pointerdown="onScrubDown"
        @pointermove="onScrubMove"
        @pointerup="finishScrub($event, true)"
        @pointercancel="finishScrub($event, false)"
      >
        <div class="fm-edge-scrub-track" :class="{ 'is-scrubbing': scrubbing }">
          <div
            class="fm-edge-scrub-fill"
            :style="{
              width: `${progressRatio * 100}%`,
              backgroundColor: accentHex,
            }"
          />
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fm-root {
  position: relative;
  width: 100%;
  height: 100%;
  background: #07080d;
  overflow: hidden;
  user-select: none;
}

.fm-wall-scroll {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  overflow-x: auto;
  overflow-y: hidden;
  -webkit-overflow-scrolling: touch;
  scrollbar-width: none;
}

.fm-wall-scroll::-webkit-scrollbar {
  display: none;
}

.fm-wall-track {
  display: flex;
  flex-direction: row;
  gap: 4px;
  height: 100%;
  padding: 0 4px;
  width: max-content;
}

.fm-col {
  display: flex;
  flex-direction: column;
  gap: 4px;
  height: 100%;
  width: calc((100vh - 8px) / 3);
  flex-shrink: 0;
}

.fm-tile {
  position: relative;
  flex: 1 1 0;
  width: 100%;
  min-height: 0;
  border: 0;
  padding: 0;
  border-radius: 4px;
  overflow: hidden;
  background: #141722;
  text-align: left;
  cursor: pointer;
}

.fm-tile.is-current {
  box-shadow: inset 0 0 0 1.5px rgba(255, 255, 255, 0.55);
}

.fm-tile-img {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
  filter: brightness(0.68) saturate(0.88);
  transition: transform 220ms ease, filter 220ms ease;
}

.fm-tile:active .fm-tile-img {
  transform: scale(0.96);
  filter: brightness(0.86);
}

.fm-tile-fallback {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  background: linear-gradient(145deg, #1b2030 0%, #10131e 100%);
}

.fm-tile-scrim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  pointer-events: none;
  background: linear-gradient(
    180deg,
    rgba(6, 8, 12, 0.36) 0%,
    rgba(6, 8, 12, 0.08) 40%,
    rgba(6, 8, 12, 0.80) 100%
  );
}

.fm-tile-badge {
  position: absolute;
  top: 5px;
  left: 6px;
  z-index: 2;
  font-size: 9px;
  font-weight: 600;
  letter-spacing: 0.04em;
  color: rgba(255, 255, 255, 0.62);
  padding: 1px 4px;
  border-radius: 3px;
  background: rgba(8, 10, 16, 0.48);
  pointer-events: none;
}

.fm-tile-title {
  position: absolute;
  left: 6px;
  right: 6px;
  bottom: 5px;
  z-index: 2;
  font-size: 10.5px;
  font-weight: 600;
  line-height: 1.2;
  color: rgba(255, 255, 255, 0.88);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  pointer-events: none;
  text-shadow: 0 1px 4px rgba(0, 0, 0, 0.85);
}

.fm-vignette {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 6;
  pointer-events: none;
  background: radial-gradient(
    ellipse at center,
    rgba(6, 8, 14, 0.04) 36%,
    rgba(6, 8, 14, 0.56) 100%
  );
}

/* ==================== Centered Glowing Hero Card ==================== */
.fm-hero-card {
  position: absolute;
  top: 50%;
  left: 50%;
  z-index: 12;
  transform: translate3d(-50%, -50%, 0);
  width: min(50vw, 356px);
  height: min(78vh, 296px);
  min-width: 248px;
  min-height: 220px;
  border-radius: 14px;
  border-width: 1.5px;
  border-style: solid;
  overflow: hidden;
  background: #10131c;
}

.fm-hero-bg {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
  transform: scale(1.03);
}

.fm-hero-bg-empty {
  background: linear-gradient(145deg, #252b42 0%, #111420 100%);
}

.fm-hero-scrim {
  position: absolute;
  top: 0;
  right: 0;
  bottom: 0;
  left: 0;
  pointer-events: none;
  background: linear-gradient(
    180deg,
    rgba(8, 10, 16, 0.64) 0%,
    rgba(8, 10, 16, 0.42) 38%,
    rgba(8, 10, 16, 0.56) 72%,
    rgba(6, 8, 14, 0.90) 100%
  );
}

.fm-hero-content {
  position: relative;
  z-index: 2;
  width: 100%;
  height: 100%;
  padding: 12px 15px 12px;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
}

.fm-hero-header {
  min-width: 0;
}

.fm-status-row {
  display: inline-flex;
  align-items: center;
  gap: 5px;
}

.fm-status-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex-shrink: 0;
}

.fm-status-text {
  font-size: 9.5px;
  font-weight: 700;
  letter-spacing: 0.05em;
  color: rgba(255, 255, 255, 0.78);
}

.fm-track-title {
  margin-top: 3px;
  font-size: 14.5px;
  font-weight: 700;
  line-height: 1.25;
  color: #ffffff;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  text-shadow: 0 2px 10px rgba(0, 0, 0, 0.55);
}

.fm-track-artist {
  font-size: 11px;
  font-weight: 500;
  color: rgba(255, 255, 255, 0.70);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fm-lyrics-stage {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 6px;
  padding: 6px 0;
  cursor: pointer;
}

.fm-lyric-active {
  font-size: 19px;
  font-weight: 800;
  line-height: 1.32;
  letter-spacing: -0.01em;
  color: transparent;
  -webkit-background-clip: text;
  background-clip: text;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
  filter: drop-shadow(0 2px 8px rgba(0, 0, 0, 0.65));
}

.fm-lyric-next {
  font-size: 12.5px;
  font-weight: 500;
  line-height: 1.3;
  color: rgba(255, 255, 255, 0.62);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  text-shadow: 0 1px 6px rgba(0, 0, 0, 0.6);
}

.fm-lyric-empty {
  font-size: 14px;
  font-weight: 600;
  color: rgba(255, 255, 255, 0.58);
}

.fm-hero-controls {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding-bottom: 2px;
}

.fm-transport-group {
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.fm-ctl-btn {
  width: 28px;
  height: 28px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.08);
  color: rgba(255, 255, 255, 0.94);
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.fm-time-readout {
  font-size: 10px;
  font-weight: 600;
  color: rgba(255, 255, 255, 0.72);
  letter-spacing: 0.02em;
  flex-shrink: 0;
}

.fm-edge-scrub-hit {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  z-index: 5;
  height: 14px;
  display: flex;
  align-items: flex-end;
  cursor: pointer;
  touch-action: none;
}

.fm-edge-scrub-track {
  width: 100%;
  height: 2.5px;
  background: rgba(255, 255, 255, 0.20);
  overflow: hidden;
  transition: height 140ms ease;
}

.fm-edge-scrub-track.is-scrubbing {
  height: 5px;
}

.fm-edge-scrub-fill {
  height: 100%;
  border-radius: 0 999px 999px 0;
}
</style>
