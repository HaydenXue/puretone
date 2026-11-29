<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconHeart from '@iconify/icons-tabler/heart';
import iconHeartFilled from '@iconify/icons-tabler/heart-filled';
import iconRepeat from '@iconify/icons-tabler/repeat';
import iconRepeatOnce from '@iconify/icons-tabler/repeat-once';
import iconArrowsShuffle from '@iconify/icons-tabler/arrows-shuffle';
import { computeCoverFlowCardTransform, stepCriticallyDampedSpring } from '@/utils/heroMorph';
import { usePlayerStore } from '@/stores/player';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';

const props = defineProps<{
  active: boolean;
}>();

const player = usePlayerStore();
const { t } = useI18n();

const playModeIcon = computed(() => {
  if (player.playMode === 'shuffle') return iconArrowsShuffle;
  if (player.playMode === 'repeat-one') return iconRepeatOnce;
  return iconRepeat;
});

const playModeLabel = computed(() => {
  if (player.playMode === 'shuffle') return t('np.mode.shuffle');
  if (player.playMode === 'repeat-one') return t('np.mode.repeatOne');
  if (player.playMode === 'fm') return t('np.mode.fm');
  return t('np.mode.sequence');
});

const stageRef = ref<HTMLElement | null>(null);
const cardSizePx = ref(148);
// Integer detent ONLY updates Vue when focus crosses an album boundary (0 Vue diff during 120Hz swipe!)
const centerIndex = ref(Math.max(0, player.currentIndex));

let scrollPos = Math.max(0, player.currentIndex);
let isDragging = false;
let rafId = 0;
let lastRafNow = 0;
let animTarget: number | null = null;
let velocity = 0;
let dragStartX = 0;
let dragStartScroll = 0;
let lastDragX = 0;
let lastDragTime = 0;
let didDragMove = false;
let lastReleaseAt = 0;
let lastHapticIdx = Math.max(0, player.currentIndex);

const cardElMap = new Map<number, HTMLElement>();

function setCardEl(index: number, el: unknown) {
  if (el instanceof HTMLElement) {
    cardElMap.set(index, el);
    const tf = computeCoverFlowCardTransform(index - scrollPos, cardSizePx.value);
    el.style.transform = tf.transform;
    el.style.opacity = String(tf.opacity);
    el.style.zIndex = String(tf.zIndex);
  } else {
    cardElMap.delete(index);
  }
}

const maxIndex = computed(() => Math.max(0, player.queue.length - 1));

const focusedSong = computed(() => {
  const idx = centerIndex.value;
  return idx >= 0 && idx < player.queue.length ? player.queue[idx] : null;
});

const isFocusedCurrent = computed(() => centerIndex.value === player.currentIndex);

// Stable integer-window cards (~9 nodes max); transforms updated 100% via Direct-DOM in rAF!
const visibleSlots = computed(() => {
  const total = player.queue.length;
  if (!total) return [];
  const center = centerIndex.value;
  const start = Math.max(0, center - 4);
  const end = Math.min(total - 1, center + 4);
  const items = [];
  for (let i = start; i <= end; i += 1) {
    const song = player.queue[i];
    if (!song) continue;
    items.push({
      index: i,
      song,
      isCenter: i === center,
      isPlayingThis: i === player.currentIndex,
    });
  }
  return items;
});

function applyAllCardTransformsDirect() {
  const size = cardSizePx.value;
  for (const [idx, el] of cardElMap.entries()) {
    const tf = computeCoverFlowCardTransform(idx - scrollPos, size);
    el.style.transform = tf.transform;
    el.style.opacity = String(tf.opacity);
    el.style.zIndex = String(tf.zIndex);
  }
}

function syncCenterDetentIfNeeded() {
  const rounded = Math.max(0, Math.min(maxIndex.value, Math.round(scrollPos)));
  if (rounded !== centerIndex.value) {
    centerIndex.value = rounded;
    if (rounded !== lastHapticIdx) {
      lastHapticIdx = rounded;
      echoSystem.haptic('selection');
    }
    void nextTick(() => applyAllCardTransformsDirect());
  }
}

function measureCardSize() {
  const el = stageRef.value;
  if (!el) return;
  const h = el.clientHeight;
  const w = el.clientWidth;
  if (h < 80 || w < 160) return;
  // Mathematically clip-free card sizing with generous top & bottom clearance on 320dp–430dp phones
  const nextSize = Math.round(Math.max(96, Math.min(182, (h - 20) * 0.78, w * 0.25)));
  if (nextSize !== cardSizePx.value) {
    cardSizePx.value = nextSize;
    void nextTick(() => applyAllCardTransformsDirect());
  }
}

function stopAnim() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
  lastRafNow = 0;
  animTarget = null;
  velocity = 0;
}

function stepAnimation(now: number) {
  const dt = lastRafNow > 0 ? Math.min(0.05, (now - lastRafNow) / 1000) : 1 / 120;
  lastRafNow = now;

  if (animTarget !== null) {
    const step = stepCriticallyDampedSpring(scrollPos, animTarget, velocity, dt, 13.5, 0.004, 0.04);
    scrollPos = step.position;
    velocity = step.velocity;
    syncCenterDetentIfNeeded();
    applyAllCardTransformsDirect();

    if (step.settled) {
      scrollPos = animTarget;
      syncCenterDetentIfNeeded();
      applyAllCardTransformsDirect();
      stopAnim();
      return;
    }
    rafId = requestAnimationFrame(stepAnimation);
    return;
  }

  stopAnim();
}

function springToIndex(targetIdx: number, initialVelocity = 0) {
  const clamped = Math.max(0, Math.min(maxIndex.value, Math.round(targetIdx)));
  animTarget = clamped;
  velocity = initialVelocity;
  if (!rafId) {
    lastRafNow = typeof performance !== 'undefined' ? performance.now() : 0;
    rafId = requestAnimationFrame(stepAnimation);
  }
}

// ---- Isolated Native Touch + Mouse Gesture Handlers (touch-action: none -> ZERO WebView hijack / stuck!) ----

function beginDrag(clientX: number) {
  if (!player.queue.length) return;
  stopAnim();
  isDragging = true;
  didDragMove = false;
  dragStartX = clientX;
  dragStartScroll = scrollPos;
  lastDragX = clientX;
  lastDragTime = typeof performance !== 'undefined' ? performance.now() : Date.now();
}

function moveDrag(clientX: number) {
  if (!isDragging) return;
  const dx = clientX - dragStartX;
  if (Math.abs(dx) > 8) didDragMove = true;

  const stepPx = Math.max(88, cardSizePx.value * 0.76);
  let nextScroll = dragStartScroll - dx / stepPx;
  if (nextScroll < 0) nextScroll = nextScroll * 0.26;
  else if (nextScroll > maxIndex.value) nextScroll = maxIndex.value + (nextScroll - maxIndex.value) * 0.26;

  const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
  const dtMs = Math.max(4, now - lastDragTime);
  const deltaCards = -(clientX - lastDragX) / stepPx;
  velocity = (deltaCards / dtMs) * 1000;
  lastDragX = clientX;
  lastDragTime = now;

  scrollPos = nextScroll;
  syncCenterDetentIfNeeded();
  applyAllCardTransformsDirect();
}

function endDrag() {
  if (!isDragging) return;
  isDragging = false;
  if (didDragMove) {
    lastReleaseAt = Date.now();
  }
  const projected = scrollPos + Math.max(-5, Math.min(5, velocity * 0.24));
  springToIndex(projected, Math.max(-16, Math.min(16, velocity * 0.5)));
}

function onTouchStart(e: TouchEvent) {
  if (e.touches.length !== 1) return;
  e.stopPropagation();
  beginDrag(e.touches[0].clientX);
}

function onTouchMove(e: TouchEvent) {
  if (!isDragging || !e.touches.length) return;
  e.stopPropagation();
  e.preventDefault();
  moveDrag(e.touches[0].clientX);
}

function onTouchEnd(e: TouchEvent) {
  if (!isDragging) return;
  e.stopPropagation();
  endDrag();
}

function onMouseDown(e: MouseEvent) {
  if (e.button !== 0) return;
  e.stopPropagation();
  beginDrag(e.clientX);
  window.addEventListener('mousemove', onWindowMouseMove);
  window.addEventListener('mouseup', onWindowMouseUp);
}

function onWindowMouseMove(e: MouseEvent) {
  moveDrag(e.clientX);
}

function onWindowMouseUp() {
  window.removeEventListener('mousemove', onWindowMouseMove);
  window.removeEventListener('mouseup', onWindowMouseUp);
  endDrag();
}

function onWheel(e: WheelEvent) {
  if (!player.queue.length) return;
  const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
  if (Math.abs(delta) < 4) return;
  springToIndex(Math.round(scrollPos) + (delta > 0 ? 1 : -1));
}

function onCardTap(index: number) {
  if (didDragMove || Date.now() - lastReleaseAt < 200) {
    didDragMove = false;
    return;
  }
  if (Math.abs(index - scrollPos) > 0.35) {
    echoSystem.haptic('selection');
    springToIndex(index);
    return;
  }
  if (index === player.currentIndex) {
    void player.togglePlay();
  } else {
    echoSystem.haptic('medium');
    void player.playQueue(player.queue, index);
  }
}

function playFocusedTrack() {
  const idx = centerIndex.value;
  if (idx < 0 || idx >= player.queue.length) return;
  if (idx === player.currentIndex) {
    void player.togglePlay();
  } else {
    echoSystem.haptic('medium');
    void player.playQueue(player.queue, idx);
  }
}

watch(
  () => player.currentIndex,
  (nextIdx) => {
    if (nextIdx >= 0 && !isDragging) {
      springToIndex(nextIdx);
    }
  },
);

watch(
  () => props.active,
  (isActive) => {
    if (isActive) {
      void nextTick(() => {
        measureCardSize();
        requestAnimationFrame(() => {
          measureCardSize();
          if (player.currentIndex >= 0) {
            stopAnim();
            scrollPos = player.currentIndex;
            centerIndex.value = player.currentIndex;
            lastHapticIdx = player.currentIndex;
            applyAllCardTransformsDirect();
          }
        });
      });
    } else {
      stopAnim();
    }
  },
  { immediate: true },
);

let resizeObs: ResizeObserver | null = null;
onMounted(() => {
  measureCardSize();
  void nextTick(() => applyAllCardTransformsDirect());
  if (typeof ResizeObserver !== 'undefined' && stageRef.value) {
    resizeObs = new ResizeObserver(() => measureCardSize());
    resizeObs.observe(stageRef.value);
  }
});

onUnmounted(() => {
  stopAnim();
  resizeObs?.disconnect();
  resizeObs = null;
  window.removeEventListener('mousemove', onWindowMouseMove);
  window.removeEventListener('mouseup', onWindowMouseUp);
});
</script>

<template>
  <div class="cf-root" data-coverflow-stage>
    <!-- 3D Perspective Album Stage (Direct-DOM 120Hz, touch-action: none, clip-free sizing) -->
    <div
      ref="stageRef"
      class="cf-stage"
      @touchstart="onTouchStart"
      @touchmove="onTouchMove"
      @touchend="onTouchEnd"
      @touchcancel="onTouchEnd"
      @mousedown="onMouseDown"
      @wheel.passive="onWheel"
    >
      <div
        v-for="slot in visibleSlots"
        :key="`${slot.song.id}-${slot.index}`"
        :ref="(el) => setCardEl(slot.index, el)"
        class="cf-card"
        :class="{ 'is-center': slot.isCenter, 'is-playing': slot.isPlayingThis }"
        :style="{
          width: `${cardSizePx}px`,
          height: `${cardSizePx}px`,
          marginLeft: `${(-cardSizePx / 2).toFixed(1)}px`,
          marginTop: `${(-cardSizePx / 2).toFixed(1)}px`,
        }"
        @click.stop="onCardTap(slot.index)"
      >
        <div class="cf-card-frame">
          <img
            v-if="slot.song.coverUrl"
            :src="slot.song.coverUrl"
            decoding="async"
            draggable="false"
            :alt="slot.song.title"
            class="w-full h-full object-cover select-none pointer-events-none"
          />
          <div
            v-else
            class="w-full h-full flex items-center justify-center bg-white/10 text-white/40"
          >
            <Icon :icon="iconMusic" class="w-10 h-10" />
          </div>

          <div
            v-if="slot.isPlayingThis"
            class="cf-playing-pill"
          >
            <span class="cf-eq-bars" :class="{ 'is-paused': !player.isPlaying }">
              <i /><i /><i />
            </span>
          </div>
        </div>
        <div class="cf-floor-glow" />
      </div>
    </div>

    <!-- Compact Centered Track Metadata + Floating Glass Controls -->
    <div v-if="focusedSong" class="cf-bottom-bar" @touchstart.stop>
      <div class="cf-meta-block">
        <div class="flex items-center justify-center gap-2 min-w-0">
          <span class="text-[15px] font-bold text-white truncate max-w-[48vw] leading-tight">
            {{ focusedSong.title }}
          </span>
          <span
            v-if="isFocusedCurrent && player.sourceTag"
            class="px-1.5 py-0.5 rounded-[5px] bg-white/15 text-white/90 text-[9.5px] font-semibold shrink-0"
          >
            {{ player.sourceTag }}
          </span>
        </div>
        <div class="text-[11.5px] text-white/65 truncate mt-0.5 leading-tight">
          {{ focusedSong.artist }}
          <span v-if="focusedSong.album" class="opacity-65"> · {{ focusedSong.album }}</span>
          <span class="opacity-55 ml-1.5 tabular-nums">{{ centerIndex + 1 }} / {{ player.queue.length }}</span>
        </div>
      </div>

      <div class="cf-controls-row">
        <button
          type="button"
          class="cf-icon-btn am-tap"
          :aria-label="t('song.favorite')"
          @click="player.currentSong && player.toggleFavorite(player.currentSong)"
        >
          <Icon
            :icon="player.isCurrentFavorite ? iconHeartFilled : iconHeart"
            class="w-4.5 h-4.5"
            :class="player.isCurrentFavorite ? 'text-[#ff375f]' : 'text-white/85'"
          />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          aria-label="上一首"
          @click="player.previous(true)"
        >
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-5.5 h-5.5 text-white" />
        </button>

        <button
          type="button"
          class="cf-primary-btn am-tap"
          @click="playFocusedTrack"
        >
          <Icon
            :icon="isFocusedCurrent && player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled"
            class="w-5.5 h-5.5"
          />
          <span v-if="!isFocusedCurrent" class="text-[11.5px] font-semibold pr-1">
            {{ t('common.play') }}
          </span>
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          aria-label="下一首"
          @click="player.next()"
        >
          <Icon :icon="iconPlayerTrackNextFilled" class="w-5.5 h-5.5 text-white" />
        </button>

        <button
          type="button"
          class="cf-icon-btn am-tap"
          :aria-label="playModeLabel"
          data-coverflow-playmode-btn
          @click="player.cyclePlayMode()"
        >
          <Icon :icon="playModeIcon" class="w-4.5 h-4.5 text-white/85" />
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.cf-root {
  position: relative;
  width: 100%;
  height: 100%;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  padding: max(var(--safe-top), 44px) max(var(--safe-right), 18px) max(var(--safe-bottom), 8px) max(var(--safe-left), 18px);
  overflow: hidden;
  user-select: none;
}

.cf-stage {
  position: relative;
  flex: 1;
  min-height: 0;
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: center;
  touch-action: none;
  cursor: grab;
}

.cf-stage:active {
  cursor: grabbing;
}

.cf-card {
  position: absolute;
  top: 50%;
  left: 50%;
  transform-origin: center center;
  will-change: transform, opacity;
  backface-visibility: hidden;
  cursor: pointer;
}

.cf-card-frame {
  position: relative;
  width: 100%;
  height: 100%;
  border-radius: 16px;
  overflow: hidden;
  background: rgba(255, 255, 255, 0.08);
  border: 0.75px solid rgba(255, 255, 255, 0.22);
  box-shadow: 0 18px 38px rgba(0, 0, 0, 0.48), 0 4px 12px rgba(0, 0, 0, 0.26);
}

.cf-card.is-center .cf-card-frame {
  border-color: rgba(255, 255, 255, 0.46);
  box-shadow: 0 22px 48px rgba(0, 0, 0, 0.56), 0 0 0 1px rgba(255, 255, 255, 0.16);
}

.cf-floor-glow {
  position: absolute;
  left: 12%;
  right: 12%;
  bottom: -6px;
  height: 8px;
  border-radius: 999px;
  background: radial-gradient(ellipse at center, rgba(255, 255, 255, 0.16) 0%, transparent 72%);
  pointer-events: none;
}

.cf-playing-pill {
  position: absolute;
  right: 8px;
  bottom: 8px;
  padding: 4px 7px;
  border-radius: 999px;
  background: rgba(12, 16, 28, 0.64);
  border: 0.5px solid rgba(255, 255, 255, 0.24);
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.cf-eq-bars {
  display: inline-flex;
  align-items: flex-end;
  gap: 2.5px;
  height: 10px;
}

.cf-eq-bars i {
  display: block;
  width: 2.5px;
  border-radius: 999px;
  background: #ffffff;
  animation: cf-eq 0.9s ease-in-out infinite alternate;
}

.cf-eq-bars i:nth-child(1) { height: 5px; animation-delay: 0s; }
.cf-eq-bars i:nth-child(2) { height: 10px; animation-delay: 0.25s; }
.cf-eq-bars i:nth-child(3) { height: 7px; animation-delay: 0.45s; }

.cf-eq-bars.is-paused i {
  animation-play-state: paused;
  height: 4px;
}

@keyframes cf-eq {
  0% { transform: scaleY(0.35); }
  100% { transform: scaleY(1); }
}

.cf-bottom-bar {
  flex-shrink: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 4px;
  padding: 2px 12px 0;
}

.cf-meta-block {
  text-align: center;
  max-width: 78vw;
}

.cf-controls-row {
  display: inline-flex;
  align-items: center;
  gap: 12px;
  padding: 4px 12px;
  border-radius: 999px;
  background: linear-gradient(180deg, rgba(255, 255, 255, 0.16) 0%, rgba(255, 255, 255, 0.08) 100%);
  border: 0.5px solid rgba(255, 255, 255, 0.20);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.24), 0 8px 22px rgba(0, 0, 0, 0.24);
}

.cf-icon-btn {
  width: 32px;
  height: 32px;
  border-radius: 50%;
  border: 0;
  background: transparent;
  display: flex;
  align-items: center;
  justify-content: center;
}

.cf-primary-btn {
  min-width: 38px;
  height: 38px;
  padding: 0 10px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.94);
  color: #111116;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.28);
}
</style>
