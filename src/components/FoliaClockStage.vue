<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPauseFilled from '@iconify/icons-tabler/player-pause-filled';
import iconPlayerTrackNextFilled from '@iconify/icons-tabler/player-track-next-filled';
import iconPlayerTrackPrevFilled from '@iconify/icons-tabler/player-track-prev-filled';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconMusic from '@iconify/icons-tabler/music';
import type { MeluneLandscapeStageOptions } from '@/services/plugins/types';
import { usePlayerStore } from '@/stores/player';
import { useSettingsStore } from '@/stores/settings';
import { echoSystem } from '@/native/echoSystem';

const props = defineProps<{
  active: boolean;
  displayedCoverUrl: string;
  stageOptions?: MeluneLandscapeStageOptions;
}>();

const player = usePlayerStore();
const settings = useSettingsStore();

type ClockVisualStyle = 'vinyl-desk' | 'standby' | 'minimal';
const CLOCK_STYLES: readonly ClockVisualStyle[] = ['vinyl-desk', 'standby', 'minimal'];
const styleLabels: Record<ClockVisualStyle, string> = {
  'vinyl-desk': '黑胶音箱',
  standby: '夜灯时钟',
  minimal: '极简画廊',
};

const activeStyle = ref<ClockVisualStyle>(
  props.stageOptions?.clockStyle === 'standby' || props.stageOptions?.clockStyle === 'minimal'
    ? props.stageOptions.clockStyle
    : 'vinyl-desk',
);
const showSeconds = computed(() => Boolean(props.stageOptions?.clockShowSeconds));
const controlsVisible = ref(true);

const nowDate = ref(new Date());
const burnInShift = ref<{ x: number; y: number }>({ x: 0, y: 0 });
const activeLyricLine = ref<{ text: string; translation?: string }>({ text: '' });

let clockTimer: ReturnType<typeof setInterval> | null = null;
let lyricTimer: ReturnType<typeof setInterval> | null = null;
let hideControlsTimer: ReturnType<typeof setTimeout> | null = null;
let burnInStep = 0;

const hoursText = computed(() => String(nowDate.value.getHours()).padStart(2, '0'));
const minutesText = computed(() => String(nowDate.value.getMinutes()).padStart(2, '0'));
const secondsText = computed(() => String(nowDate.value.getSeconds()).padStart(2, '0'));
const colonDim = computed(() => nowDate.value.getSeconds() % 2 === 1);

const WEEKDAYS_ZH = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
const dateBannerText = computed(() => {
  const d = nowDate.value;
  return `${d.getMonth() + 1}月${d.getDate()}日 · ${WEEKDAYS_ZH[d.getDay()] || ''}`;
});

const progressPct = computed(() => {
  if (!player.durationMs) return 0;
  return Math.max(0, Math.min(100, (player.currentTimeMs / player.durationMs) * 100));
});

const backdropStyle = computed(() => {
  const colors = player.palette.fluidColors || ['#24345e', '#341e44', '#10182d', '#1c122a'];
  if (activeStyle.value === 'standby') {
    return {
      background: `radial-gradient(ellipse 75% 65% at 50% 45%, ${colors[0]}55 0%, #05060a 78%)`,
    };
  }
  return {
    background: [
      `radial-gradient(ellipse 68% 60% at 24% 38%, ${colors[0]}66 0%, transparent 66%)`,
      `radial-gradient(ellipse 62% 56% at 78% 64%, ${colors[1]}52 0%, transparent 68%)`,
      '#06070c',
    ].join(', '),
  };
});

const burnInStyle = computed(() => ({
  transform: `translate3d(${burnInShift.value.x}px, ${burnInShift.value.y}px, 0)`,
}));

function syncLyricNow() {
  const lines = player.lyrics.lines;
  if (!lines.length) {
    activeLyricLine.value = { text: '' };
    return;
  }
  const ms = player.getInterpolatedTimeMs();
  let idx = 0;
  for (let i = 0; i < lines.length; i += 1) {
    if (lines[i].startMs <= ms + 120) idx = i;
    else break;
  }
  const cur = lines[idx];
  activeLyricLine.value = {
    text: cur?.text || '',
    translation: settings.showTranslation ? cur?.translation : undefined,
  };
}

function scheduleHideControls() {
  if (hideControlsTimer) clearTimeout(hideControlsTimer);
  hideControlsTimer = setTimeout(() => {
    controlsVisible.value = false;
  }, 4200);
}

function wakeControls() {
  controlsVisible.value = true;
  scheduleHideControls();
}

function cycleClockStyle() {
  echoSystem.haptic('selection');
  const idx = CLOCK_STYLES.indexOf(activeStyle.value);
  activeStyle.value = CLOCK_STYLES[(idx + 1) % CLOCK_STYLES.length];
  wakeControls();
}

function startTimers() {
  stopTimers();
  nowDate.value = new Date();
  syncLyricNow();
  clockTimer = setInterval(() => {
    const next = new Date();
    nowDate.value = next;
    // Gentle OLED burn-in protection micro-orbit every minute
    if (next.getSeconds() === 0) {
      burnInStep = (burnInStep + 1) % 8;
      const angle = (burnInStep / 8) * Math.PI * 2;
      burnInShift.value = {
        x: Math.round(Math.cos(angle) * 3),
        y: Math.round(Math.sin(angle) * 2),
      };
    }
  }, 1000);
  lyricTimer = setInterval(() => {
    syncLyricNow();
  }, 220);
}

function stopTimers() {
  if (clockTimer) {
    clearInterval(clockTimer);
    clockTimer = null;
  }
  if (lyricTimer) {
    clearInterval(lyricTimer);
    lyricTimer = null;
  }
  if (hideControlsTimer) {
    clearTimeout(hideControlsTimer);
    hideControlsTimer = null;
  }
}

watch(
  () => props.stageOptions?.clockStyle,
  (val) => {
    if (val === 'vinyl-desk' || val === 'standby' || val === 'minimal') {
      activeStyle.value = val;
    }
  },
);

watch(
  () => props.active,
  (act) => {
    if (act) {
      wakeControls();
      startTimers();
    } else {
      stopTimers();
    }
  },
  { immediate: true },
);

onMounted(() => {
  if (props.active) {
    wakeControls();
    startTimers();
  }
});

onUnmounted(() => {
  stopTimers();
});
</script>

<template>
  <div
    class="fclk-root"
    :class="`is-style-${activeStyle}`"
    :style="backdropStyle"
    data-folia-clock-stage
    @click="wakeControls"
  >
    <div class="fclk-stage" :style="burnInStyle">
      <!-- Style A: Vinyl Desk Speaker (Left Spinning Vinyl Sleeve + Right Crisp Oversized Clock & Lyric) -->
      <template v-if="activeStyle === 'vinyl-desk'">
        <div class="fclk-vinyl-col">
          <div class="fclk-vinyl-assembly">
            <div class="fclk-disc" :class="{ 'is-spinning': player.isPlaying }">
              <div class="fclk-disc-grooves" />
              <div class="fclk-disc-label">
                <img v-if="displayedCoverUrl" :src="displayedCoverUrl" alt="" class="w-full h-full object-cover" />
                <div class="fclk-spindle" />
              </div>
            </div>
            <div class="fclk-sleeve">
              <img v-if="displayedCoverUrl" :src="displayedCoverUrl" alt="" class="w-full h-full object-cover" />
              <div v-else class="w-full h-full flex items-center justify-center bg-white/10 text-white/40">
                <Icon :icon="iconMusic" class="w-10 h-10" />
              </div>
            </div>
          </div>
        </div>

        <div class="fclk-clock-col">
          <div class="fclk-date">{{ dateBannerText }}</div>
          <div class="fclk-digits tabular-nums" data-folia-clock-digits>
            <span>{{ hoursText }}</span>
            <span class="fclk-colon" :class="{ 'is-dim': colonDim }">:</span>
            <span>{{ minutesText }}</span>
            <span v-if="showSeconds" class="fclk-sec">{{ secondsText }}</span>
          </div>
          <div v-if="player.currentSong" class="fclk-track-meta">
            <div class="fclk-track-title truncate">{{ player.currentSong.title }}</div>
            <div class="fclk-track-artist truncate">{{ player.currentSong.artist }}</div>
          </div>
          <div v-if="activeLyricLine.text" class="fclk-lyric-box">
            <div class="fclk-lyric-main">{{ activeLyricLine.text }}</div>
            <div v-if="activeLyricLine.translation" class="fclk-lyric-sub">
              {{ activeLyricLine.translation }}
            </div>
          </div>
        </div>
      </template>

      <!-- Style B: Luminous Nightstand StandBy Clock -->
      <template v-else-if="activeStyle === 'standby'">
        <div class="fclk-standby-wrap">
          <div class="fclk-date is-centered">{{ dateBannerText }}</div>
          <div class="fclk-digits is-giant tabular-nums" data-folia-clock-digits>
            <span>{{ hoursText }}</span>
            <span class="fclk-colon" :class="{ 'is-dim': colonDim }">:</span>
            <span>{{ minutesText }}</span>
            <span v-if="showSeconds" class="fclk-sec">{{ secondsText }}</span>
          </div>
          <div v-if="activeLyricLine.text" class="fclk-standby-lyric">
            {{ activeLyricLine.text }}
          </div>
          <div v-if="player.currentSong" class="fclk-standby-pill">
            <img v-if="displayedCoverUrl" :src="displayedCoverUrl" alt="" class="w-7 h-7 rounded-lg object-cover shrink-0" />
            <span class="font-semibold text-white truncate">{{ player.currentSong.title }}</span>
            <span class="text-white/60 truncate">· {{ player.currentSong.artist }}</span>
          </div>
        </div>
      </template>

      <!-- Style C: Minimal Gallery Editorial Clock -->
      <template v-else>
        <div class="fclk-minimal-wrap">
          <div class="fclk-minimal-cover">
            <img v-if="displayedCoverUrl" :src="displayedCoverUrl" alt="" class="w-full h-full object-cover" />
            <div v-else class="w-full h-full flex items-center justify-center bg-white/10 text-white/40">
              <Icon :icon="iconMusic" class="w-10 h-10" />
            </div>
          </div>
          <div class="fclk-minimal-info">
            <div class="fclk-date">{{ dateBannerText }}</div>
            <div class="fclk-digits is-thin tabular-nums" data-folia-clock-digits>
              <span>{{ hoursText }}</span>
              <span class="fclk-colon" :class="{ 'is-dim': colonDim }">:</span>
              <span>{{ minutesText }}</span>
            </div>
            <div v-if="player.currentSong" class="fclk-track-meta">
              <div class="fclk-track-title truncate">{{ player.currentSong.title }}</div>
              <div class="fclk-track-artist truncate">{{ player.currentSong.artist }}</div>
            </div>
            <div v-if="activeLyricLine.text" class="fclk-lyric-main mt-2">
              {{ activeLyricLine.text }}
            </div>
          </div>
        </div>
      </template>
    </div>

    <!-- Auto-Hiding Subtle Floating Desk Controls -->
    <div
      class="fclk-controls"
      :class="{ 'is-idle': !controlsVisible }"
      @click.stop
    >
      <button
        type="button"
        class="fclk-ctrl-pill am-tap"
        data-folia-clock-style-btn
        @click="cycleClockStyle"
      >
        <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
        <span>{{ styleLabels[activeStyle] }}</span>
      </button>

      <div class="fclk-ctrl-transport">
        <button type="button" class="fclk-ctrl-icon am-tap" aria-label="上一首" @click="player.previous(true); wakeControls()">
          <Icon :icon="iconPlayerTrackPrevFilled" class="w-4 h-4" />
        </button>
        <button type="button" class="fclk-ctrl-play am-tap" aria-label="播放暂停" @click="player.togglePlay(); wakeControls()">
          <Icon :icon="player.isPlaying ? iconPlayerPauseFilled : iconPlayerPlayFilled" class="w-4.5 h-4.5" />
        </button>
        <button type="button" class="fclk-ctrl-icon am-tap" aria-label="下一首" @click="player.next(); wakeControls()">
          <Icon :icon="iconPlayerTrackNextFilled" class="w-4 h-4" />
        </button>
      </div>
    </div>

    <!-- Razor-thin bottom timeline whisper -->
    <div class="fclk-progress-track">
      <div class="fclk-progress-fill" :style="{ width: `${progressPct}%` }" />
    </div>
  </div>
</template>

<style scoped>
.fclk-root {
  position: relative;
  width: 100%;
  height: 100%;
  overflow: hidden;
  display: flex;
  align-items: center;
  justify-content: center;
  color: #ffffff;
  user-select: none;
  padding: max(var(--safe-top), 18px) max(var(--safe-right), 28px) max(var(--safe-bottom), 22px) max(var(--safe-left), 28px);
}

.fclk-stage {
  width: 100%;
  max-width: 1040px;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: clamp(24px, 5vw, 72px);
  transition: transform 1.6s ease;
}

.fclk-vinyl-col {
  flex: 0 0 auto;
  display: flex;
  align-items: center;
  justify-content: center;
}

.fclk-vinyl-assembly {
  position: relative;
  width: clamp(180px, 28vw, 310px);
  height: clamp(180px, 28vw, 310px);
  margin-right: clamp(46px, 8vw, 96px);
}

.fclk-disc {
  position: absolute;
  top: 4%;
  right: -34%;
  width: 92%;
  height: 92%;
  border-radius: 50%;
  background: radial-gradient(circle at center, #181a22 0%, #090a0f 52%, #151722 86%, #07080d 100%);
  box-shadow: 0 22px 52px rgba(0, 0, 0, 0.56), inset 0 0 0 1px rgba(255, 255, 255, 0.14);
  display: flex;
  align-items: center;
  justify-content: center;
  animation: fclk-spin 22s linear infinite;
  animation-play-state: paused;
}

.fclk-disc.is-spinning {
  animation-play-state: running;
}

.fclk-disc-grooves {
  position: absolute;
  inset: 6%;
  border-radius: 50%;
  background: repeating-radial-gradient(
    circle at center,
    rgba(255, 255, 255, 0.05) 0 1px,
    transparent 1px 6px
  );
}

.fclk-disc-label {
  position: relative;
  width: 34%;
  height: 34%;
  border-radius: 50%;
  overflow: hidden;
  border: 1.5px solid rgba(255, 255, 255, 0.25);
}

.fclk-spindle {
  position: absolute;
  left: 50%;
  top: 50%;
  width: 10px;
  height: 10px;
  transform: translate(-50%, -50%);
  border-radius: 50%;
  background: #090a10;
  border: 1.5px solid rgba(255, 255, 255, 0.45);
}

.fclk-sleeve {
  position: relative;
  z-index: 2;
  width: 100%;
  height: 100%;
  border-radius: 20px;
  overflow: hidden;
  box-shadow: 0 26px 56px rgba(0, 0, 0, 0.55), inset 0 1px 0 rgba(255, 255, 255, 0.22);
  border: 0.5px solid rgba(255, 255, 255, 0.18);
}

.fclk-clock-col {
  min-width: 0;
  flex: 1;
  max-width: 520px;
}

.fclk-date {
  font-size: clamp(12px, 1.4vw, 15px);
  font-weight: 600;
  letter-spacing: 0.12em;
  text-transform: uppercase;
  color: rgba(255, 255, 255, 0.58);
}

.fclk-date.is-centered {
  text-align: center;
}

.fclk-digits {
  margin-top: 4px;
  font-size: clamp(62px, 11vw, 134px);
  font-weight: 800;
  line-height: 0.98;
  letter-spacing: -0.04em;
  color: rgba(255, 255, 255, 0.96);
  display: inline-flex;
  align-items: baseline;
  text-shadow: 0 12px 38px rgba(0, 0, 0, 0.36);
}

.fclk-digits.is-giant {
  font-size: clamp(84px, 18vw, 200px);
}

.fclk-digits.is-thin {
  font-weight: 300;
  letter-spacing: -0.03em;
}

.fclk-colon {
  margin: 0 2px;
  transition: opacity 420ms ease;
}

.fclk-colon.is-dim {
  opacity: 0.36;
}

.fclk-sec {
  margin-left: 8px;
  font-size: 0.32em;
  font-weight: 600;
  color: rgba(255, 255, 255, 0.55);
}

.fclk-track-meta {
  margin-top: 14px;
}

.fclk-track-title {
  font-size: clamp(15px, 1.8vw, 21px);
  font-weight: 700;
  color: rgba(255, 255, 255, 0.94);
}

.fclk-track-artist {
  margin-top: 2px;
  font-size: clamp(12px, 1.3vw, 14px);
  color: rgba(255, 255, 255, 0.6);
}

.fclk-lyric-box {
  margin-top: 14px;
  padding-top: 12px;
  border-top: 0.5px solid rgba(255, 255, 255, 0.14);
}

.fclk-lyric-main {
  font-size: clamp(14px, 1.6vw, 18px);
  font-weight: 600;
  line-height: 1.45;
  color: rgba(255, 255, 255, 0.88);
}

.fclk-lyric-sub {
  margin-top: 3px;
  font-size: clamp(12px, 1.25vw, 14px);
  color: rgba(255, 255, 255, 0.56);
}

.fclk-standby-wrap {
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
  gap: 10px;
}

.fclk-standby-lyric {
  max-width: min(680px, 84vw);
  font-size: clamp(15px, 2vw, 21px);
  font-weight: 600;
  color: rgba(255, 255, 255, 0.86);
}

.fclk-standby-pill {
  margin-top: 6px;
  max-width: min(460px, 84vw);
  padding: 6px 14px 6px 7px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.1);
  border: 0.5px solid rgba(255, 255, 255, 0.16);
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 13px;
}

.fclk-minimal-wrap {
  display: flex;
  align-items: center;
  gap: clamp(20px, 4.5vw, 56px);
}

.fclk-minimal-cover {
  width: clamp(150px, 24vw, 270px);
  height: clamp(150px, 24vw, 270px);
  border-radius: 16px;
  overflow: hidden;
  flex-shrink: 0;
  box-shadow: 0 24px 48px rgba(0, 0, 0, 0.48);
  border: 0.5px solid rgba(255, 255, 255, 0.16);
}

.fclk-minimal-info {
  min-width: 0;
  max-width: 460px;
}

.fclk-controls {
  position: absolute;
  left: 50%;
  bottom: max(var(--safe-bottom), 14px);
  transform: translate3d(-50%, 0, 0);
  z-index: 15;
  display: inline-flex;
  align-items: center;
  gap: 10px;
  padding: 6px 10px 6px 12px;
  border-radius: 999px;
  background: rgba(14, 16, 26, 0.66);
  border: 0.5px solid rgba(255, 255, 255, 0.18);
  -webkit-backdrop-filter: blur(18px);
  backdrop-filter: blur(18px);
  transition: opacity 320ms ease;
}

.fclk-controls.is-idle {
  opacity: 0;
  pointer-events: none;
}

.fclk-ctrl-pill {
  height: 28px;
  padding: 0 10px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.12);
  color: rgba(255, 255, 255, 0.9);
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
}

.fclk-ctrl-transport {
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.fclk-ctrl-icon {
  width: 28px;
  height: 28px;
  border-radius: 999px;
  border: 0;
  background: transparent;
  color: rgba(255, 255, 255, 0.85);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}

.fclk-ctrl-play {
  width: 32px;
  height: 32px;
  border-radius: 999px;
  border: 0;
  background: rgba(255, 255, 255, 0.94);
  color: #0e1018;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}

.fclk-progress-track {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 2px;
  background: rgba(255, 255, 255, 0.1);
}

.fclk-progress-fill {
  height: 100%;
  background: var(--accent, #fa2d48);
  transition: width 350ms linear;
}

@keyframes fclk-spin {
  from {
    transform: rotate(0deg);
  }
  to {
    transform: rotate(360deg);
  }
}

@media (max-height: 460px) {
  .fclk-vinyl-assembly {
    width: 170px;
    height: 170px;
    margin-right: 48px;
  }

  .fclk-digits {
    font-size: 64px;
  }

  .fclk-digits.is-giant {
    font-size: 92px;
  }

  .fclk-track-meta {
    margin-top: 8px;
  }

  .fclk-lyric-box {
    margin-top: 8px;
    padding-top: 8px;
  }
}
</style>
