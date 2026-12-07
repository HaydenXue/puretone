<script setup lang="ts">
import { computed, onMounted, ref } from 'vue';
import { Icon } from '@iconify/vue';
import iconPlus from '@iconify/icons-tabler/plus';
import iconFolderOpen from '@iconify/icons-tabler/folder-open';
import iconSettings from '@iconify/icons-tabler/settings';
import iconSearch from '@iconify/icons-tabler/search';
import iconTrash from '@iconify/icons-tabler/trash';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import iconPlayerPause from '@iconify/icons-tabler/player-pause';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconX from '@iconify/icons-tabler/x';
import iconCheck from '@iconify/icons-tabler/check';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlaylist from '@iconify/icons-tabler/playlist';
import iconListCheck from '@iconify/icons-tabler/list-check';
import iconDownload from '@iconify/icons-tabler/download';
import { usePlayerStore } from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useI18n } from '@/i18n';
import DesktopSegmentedGlider from '../components/DesktopSegmentedGlider.vue';
import DesktopDownloadPickerDrawer from '../components/DesktopDownloadPickerDrawer.vue';
import DesktopDownloadSettingsDrawer from '../components/DesktopDownloadSettingsDrawer.vue';
import { useDesktopDownloadStore, type DesktopDownloadTask } from '../desktopDownloadStore';
import { formatFileSize } from '../localAudioHelper';

const player = usePlayerStore();
const playlistsStore = usePlaylistsStore();
const downloads = useDesktopDownloadStore();
const { t } = useI18n();

type DownloadTab = 'active' | 'done';

const activeTab = ref<DownloadTab>('active');
const searchQuery = ref('');
const batchManageMode = ref(false);
const selectedTaskIds = ref<Set<string>>(new Set());

const pickerOpen = ref(false);
const pickerSource = ref<'playlists' | 'queue'>('playlists');
const settingsDrawerOpen = ref(false);
const confirmDialog = ref<{ kind: 'cancelAll' | 'clearDone'; title: string; desc: string } | null>(null);

const tabOptions = computed(() => [
  { id: 'active', label: `${t('desktop.downloads.tabActive')} (${downloads.activeTabCount})` },
  { id: 'done', label: `${t('desktop.downloads.tabDone')} (${downloads.completedTasks.length})` },
]);

const visibleTasks = computed<DesktopDownloadTask[]>(() => {
  const base = activeTab.value === 'done' ? downloads.completedTasks : downloads.activeTasks;
  const kw = searchQuery.value.trim().toLowerCase();
  if (!kw) return base;
  return base.filter(
    (task) =>
      task.song.title.toLowerCase().includes(kw) ||
      task.song.artist.toLowerCase().includes(kw) ||
      task.song.album.toLowerCase().includes(kw),
  );
});

const nameFormatShort = computed(() => {
  if (downloads.fileNameFormat === 'title-artist') return t('desktop.downloads.fmtTitleArtist');
  if (downloads.fileNameFormat === 'title') return t('desktop.downloads.fmtTitleOnly');
  return t('desktop.downloads.fmtArtistTitle');
});

const shortDirLabel = computed(() => {
  const raw = downloads.downloadDir.trim();
  if (!raw) return 'Music / MELUNE';
  const parts = raw.replace(/\\/g, '/').split('/').filter(Boolean);
  return parts.length > 2 ? `…/${parts.slice(-2).join('/')}` : raw;
});

function openPicker(src: 'playlists' | 'queue') {
  pickerSource.value = src;
  pickerOpen.value = true;
}

function toggleBatchMode() {
  batchManageMode.value = !batchManageMode.value;
  if (!batchManageMode.value) {
    selectedTaskIds.value = new Set();
  }
}

function toggleSelectTask(id: string) {
  const next = new Set(selectedTaskIds.value);
  if (next.has(id)) next.delete(id);
  else next.add(id);
  selectedTaskIds.value = next;
}

function selectAllVisibleTasks() {
  if (selectedTaskIds.value.size === visibleTasks.value.length && visibleTasks.value.length > 0) {
    selectedTaskIds.value = new Set();
    return;
  }
  selectedTaskIds.value = new Set(visibleTasks.value.map((t) => t.id));
}

function statusText(task: DesktopDownloadTask): string {
  if (task.status === 'queued') return task.stageDetail || t('desktop.downloads.statusQueued');
  if (task.status === 'resolving') return task.stageDetail || t('desktop.downloads.statusResolving');
  if (task.status === 'tagging') return task.stageDetail || t('desktop.downloads.statusTagging');
  if (task.status === 'paused') return t('desktop.downloads.statusPaused');
  if (task.status === 'downloading') {
    const spd = task.speedBytesPerSec > 0 ? ` · ${formatFileSize(task.speedBytesPerSec)}/s` : '';
    return `${task.stageDetail || t('desktop.downloads.tabActive')} ${task.progress}%${spd}`;
  }
  if (task.status === 'done') {
    const extras: string[] = [formatFileSize(task.totalBytes || task.receivedBytes)];
    if (task.lrcWritten) extras.push('.LRC');
    if (task.unblocked) extras.push(t('desktop.downloads.unblockedBadge'));
    return extras.join(' · ');
  }
  if (task.status === 'cancelled') return t('desktop.downloads.statusCancelled');
  return task.errorMessage || t('desktop.downloads.statusError');
}

function requestConfirmCancelAll() {
  confirmDialog.value = {
    kind: 'cancelAll',
    title: t('desktop.downloads.confirmCancelAllTitle'),
    desc: t('desktop.downloads.confirmCancelAllDesc'),
  };
}

function requestConfirmClearDone() {
  confirmDialog.value = {
    kind: 'clearDone',
    title: t('desktop.downloads.confirmClearDoneTitle'),
    desc: t('desktop.downloads.confirmClearDoneDesc'),
  };
}

async function executeConfirmDialog() {
  const dlg = confirmDialog.value;
  confirmDialog.value = null;
  if (!dlg) return;
  if (dlg.kind === 'cancelAll') {
    await downloads.cancelAllActive();
  } else {
    downloads.clearFinished();
  }
}

async function runBatchPause() {
  await downloads.batchPause(Array.from(selectedTaskIds.value));
  selectedTaskIds.value = new Set();
}

function runBatchResume() {
  downloads.batchResume(Array.from(selectedTaskIds.value));
  selectedTaskIds.value = new Set();
}

async function runBatchCancel() {
  await downloads.batchCancel(Array.from(selectedTaskIds.value));
  selectedTaskIds.value = new Set();
}

function runBatchRemove() {
  downloads.batchRemove(Array.from(selectedTaskIds.value));
  selectedTaskIds.value = new Set();
}

onMounted(() => {
  void downloads.ensureInitialized();
  if (downloads.activeTabCount === 0 && downloads.completedTasks.length > 0) {
    activeTab.value = 'done';
  }
});
</script>

<template>
  <div
    class="h-full overflow-y-auto dt-scroll px-8 pt-6 pb-28 select-none dt-stage-pad relative"
    data-desktop-downloads-view
  >
    <div class="dt-ambient-top-glow" aria-hidden="true" />
    <div class="dt-stage-container max-w-[1260px] mx-auto space-y-5 relative z-10">
      <!-- EchoMusic x Apple HIG Editorial Header -->
      <header class="dt-page-header">
        <div class="min-w-0">
          <h1 class="dt-apple-title">{{ t('desktop.downloads.title') }}</h1>
          <p class="text-[13px] text-[var(--text-secondary)] mt-1.5 mb-0 truncate">
            {{ t('desktop.downloads.heroSub') }}
          </p>
        </div>

        <div class="flex items-center flex-wrap gap-2 shrink-0">
          <button
            type="button"
            class="dt-spring-press h-8.5 px-4 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
            data-downloads-add-from-playlist-btn
            @click="openPicker('playlists')"
          >
            <Icon :icon="iconPlus" class="w-4 h-4" />
            <span>{{ t('desktop.downloads.addFromPlaylist') }}</span>
          </button>

          <button type="button" class="dt-ghost-btn !rounded-full" @click="downloads.openDownloadDir()">
            <Icon :icon="iconFolderOpen" class="w-4 h-4" />
            <span>{{ t('desktop.downloads.openDir') }}</span>
          </button>

          <button
            type="button"
            class="dt-ghost-btn !rounded-full"
            data-downloads-open-settings-btn
            @click="settingsDrawerOpen = true"
          >
            <Icon :icon="iconSettings" class="w-4 h-4" />
            <span>{{ t('desktop.downloads.settingsBtn') }}</span>
          </button>
        </div>
      </header>

      <!-- 4-Tile Compact Overview Strip (echo-music-download v2.4.2+ Signature) -->
      <section class="grid grid-cols-2 lg:grid-cols-4 gap-3" data-downloads-overview-strip>
        <div class="p-3.5 rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)]">
          <div class="text-[11px] font-medium text-[var(--text-tertiary)]">{{ t('desktop.downloads.cardDoneLabel') }}</div>
          <div class="text-[19px] font-bold tracking-tight am-accent-text mt-1 tabular-nums">
            {{ downloads.completedTasks.length }} {{ t('stats.songUnit') }}
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] mt-0.5 tabular-nums">
            {{ formatFileSize(downloads.totalCompletedBytes) }}
          </div>
        </div>

        <div class="p-3.5 rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)]">
          <div class="text-[11px] font-medium text-[var(--text-tertiary)]">{{ t('desktop.downloads.cardActiveLabel') }}</div>
          <div class="text-[19px] font-bold tracking-tight text-[var(--text-primary)] mt-1 tabular-nums">
            {{ downloads.activeCount }}
            <span v-if="downloads.pausedCount > 0" class="text-[12px] font-medium text-[var(--text-secondary)]">
              ({{ downloads.pausedCount }} {{ t('desktop.downloads.statusPaused') }})
            </span>
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] mt-0.5 tabular-nums">
            {{
              downloads.currentTotalSpeedBytesPerSec > 0
                ? `${formatFileSize(downloads.currentTotalSpeedBytesPerSec)}/s`
                : t('desktop.downloads.idleSpeed')
            }}
          </div>
        </div>

        <button
          type="button"
          class="dt-card-lift p-3.5 rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] text-left cursor-pointer"
          data-downloads-prefs-bar
          @click="settingsDrawerOpen = true"
        >
          <div class="text-[11px] font-medium text-[var(--text-tertiary)]">{{ t('desktop.downloads.cardConfigLabel') }}</div>
          <div class="text-[15px] font-bold text-[var(--text-primary)] mt-1.5 uppercase truncate">
            {{ downloads.preferredQuality }} · {{ downloads.maxConcurrency }}×
          </div>
          <div class="text-[11px] text-[var(--text-secondary)] mt-0.5 truncate">
            {{ nameFormatShort }} · {{ downloads.writeLrc ? '.LRC' : 'Audio' }}
          </div>
        </button>

        <button
          type="button"
          class="dt-card-lift p-3.5 rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] text-left cursor-pointer"
          @click="downloads.openDownloadDir()"
        >
          <div class="text-[11px] font-medium text-[var(--text-tertiary)]">{{ t('desktop.downloads.cardDirLabel') }}</div>
          <div class="text-[14px] font-bold text-[var(--text-primary)] mt-1.5 truncate">{{ shortDirLabel }}</div>
          <div class="text-[11px] am-accent-text mt-0.5">{{ t('desktop.downloads.openDir') }} →</div>
        </button>
      </section>

      <!-- Dual Tabs (正在下载 / 已下载) + Inline Search + Batch Manage Toggle -->
      <div class="flex flex-wrap items-center justify-between gap-3 pt-1">
        <DesktopSegmentedGlider
          :model-value="activeTab"
          :options="tabOptions"
          data-downloads-tabs
          @update:model-value="(val) => { activeTab = val as DownloadTab; selectedTaskIds = new Set(); }"
        />

        <div class="flex items-center gap-2 flex-wrap">
          <div class="h-8.5 w-[210px] px-3 rounded-full bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-panel-border)] focus-within:border-[var(--accent)] flex items-center gap-2">
            <Icon :icon="iconSearch" class="w-3.5 h-3.5 text-[var(--text-tertiary)] shrink-0" />
            <input
              v-model="searchQuery"
              type="text"
              :placeholder="t('playlist.searchPlaceholder')"
              class="flex-1 min-w-0 bg-transparent border-0 outline-none text-[12px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)]"
            />
          </div>

          <button
            type="button"
            class="h-8.5 px-3.5 rounded-full border text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer transition-colors"
            :class="
              batchManageMode
                ? 'bg-[var(--accent)] text-[var(--accent-fg)] border-transparent'
                : 'bg-transparent border-[var(--dt-panel-border)] text-[var(--text-primary)] hover:bg-[var(--dt-hover-row)]'
            "
            data-downloads-batch-toggle
            @click="toggleBatchMode"
          >
            <Icon :icon="iconListCheck" class="w-3.5 h-3.5" />
            <span>{{ batchManageMode ? t('desktop.downloads.doneBatch') : t('desktop.downloads.batchManage') }}</span>
          </button>
        </div>
      </div>

      <!-- Queue Action Bar (Active Tab Global Pause / Resume / Retry / Cancel, Done Tab Clear) -->
      <div
        v-if="visibleTasks.length > 0"
        class="flex flex-wrap items-center justify-between gap-2 px-1 text-[12px]"
      >
        <div class="flex items-center gap-2">
          <button
            v-if="batchManageMode"
            type="button"
            class="dt-ghost-btn !h-7 !px-2.5 !rounded-full !text-[12px]"
            @click="selectAllVisibleTasks"
          >
            {{ selectedTaskIds.size === visibleTasks.length ? t('common.clear') : t('desktop.downloads.selectAll') }}
          </button>
          <span v-if="activeTab === 'active' && downloads.currentTotalSpeedBytesPerSec > 0" class="am-accent-text font-semibold tabular-nums">
            ● {{ formatFileSize(downloads.currentTotalSpeedBytesPerSec) }}/s
          </span>
        </div>

        <div class="flex items-center flex-wrap gap-1.5">
          <template v-if="activeTab === 'active'">
            <button
              v-if="downloads.activeCount > 0"
              type="button"
              class="dt-ghost-btn !h-7.5 !px-3 !rounded-full !text-[12px]"
              data-downloads-pause-all-btn
              @click="downloads.pauseAll()"
            >
              <Icon :icon="iconPlayerPause" class="w-3.5 h-3.5" />
              <span>{{ t('desktop.downloads.pauseAll') }}</span>
            </button>
            <button
              v-if="downloads.pausedCount > 0"
              type="button"
              class="dt-ghost-btn !h-7.5 !px-3 !rounded-full !text-[12px]"
              data-downloads-resume-all-btn
              @click="downloads.resumeAll()"
            >
              <Icon :icon="iconPlayerPlayFilled" class="w-3.5 h-3.5" />
              <span>{{ t('desktop.downloads.resumeAll') }}</span>
            </button>
            <button
              v-if="downloads.failedCount > 0"
              type="button"
              class="dt-ghost-btn !h-7.5 !px-3 !rounded-full !text-[12px]"
              data-downloads-retry-all-btn
              @click="downloads.retryAllFailed()"
            >
              <Icon :icon="iconRefresh" class="w-3.5 h-3.5" />
              <span>{{ t('desktop.downloads.retryAll') }}</span>
            </button>
            <button
              v-if="downloads.activeCount > 0 || downloads.pausedCount > 0"
              type="button"
              class="dt-ghost-btn !h-7.5 !px-3 !rounded-full !text-[12px] hover:!text-rose-500"
              @click="requestConfirmCancelAll"
            >
              <Icon :icon="iconX" class="w-3.5 h-3.5" />
              <span>{{ t('desktop.downloads.cancelAll') }}</span>
            </button>
          </template>
          <template v-else>
            <button
              type="button"
              class="dt-ghost-btn !h-7.5 !px-3 !rounded-full !text-[12px] hover:!text-rose-500"
              @click="requestConfirmClearDone"
            >
              <Icon :icon="iconTrash" class="w-3.5 h-3.5" />
              <span>{{ t('desktop.downloads.clearDone') }}</span>
            </button>
          </template>
        </div>
      </div>

      <!-- Empty State: 3 Quick-Import Action Cards (echo-music-download v2.4.2+) -->
      <section v-if="!visibleTasks.length" class="space-y-4 pt-2" data-downloads-quick-import-cards>
        <div class="grid grid-cols-1 md:grid-cols-3 gap-3.5">
          <button
            type="button"
            class="dt-card-lift p-5 rounded-[16px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] text-left space-y-2.5 cursor-pointer"
            @click="openPicker('queue')"
          >
            <span class="w-10 h-10 rounded-full bg-[var(--accent)]/12 am-accent-text flex items-center justify-center">
              <Icon :icon="iconMusic" class="w-5 h-5" />
            </span>
            <div class="text-[14.5px] font-bold text-[var(--text-primary)]">{{ t('desktop.downloads.quickQueueTitle') }}</div>
            <p class="text-[12px] text-[var(--text-secondary)] m-0 leading-relaxed">
              {{ t('desktop.downloads.quickQueueDesc', { count: player.queue.length }) }}
            </p>
          </button>

          <button
            type="button"
            class="dt-card-lift p-5 rounded-[16px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] text-left space-y-2.5 cursor-pointer"
            @click="openPicker('playlists')"
          >
            <span class="w-10 h-10 rounded-full bg-[var(--accent)]/12 am-accent-text flex items-center justify-center">
              <Icon :icon="iconPlaylist" class="w-5 h-5" />
            </span>
            <div class="text-[14.5px] font-bold text-[var(--text-primary)]">{{ t('desktop.downloads.quickPlaylistTitle') }}</div>
            <p class="text-[12px] text-[var(--text-secondary)] m-0 leading-relaxed">
              {{ t('desktop.downloads.quickPlaylistDesc', { count: playlistsStore.playlists.length }) }}
            </p>
          </button>

          <button
            type="button"
            class="dt-card-lift p-5 rounded-[16px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] text-left space-y-2.5 cursor-pointer"
            @click="settingsDrawerOpen = true"
          >
            <span class="w-10 h-10 rounded-full bg-[var(--accent)]/12 am-accent-text flex items-center justify-center">
              <Icon :icon="iconSettings" class="w-5 h-5" />
            </span>
            <div class="text-[14.5px] font-bold text-[var(--text-primary)]">{{ t('desktop.downloads.quickSettingsTitle') }}</div>
            <p class="text-[12px] text-[var(--text-secondary)] m-0 leading-relaxed">
              {{ t('desktop.downloads.quickSettingsDesc') }}
            </p>
          </button>
        </div>
      </section>

      <!-- Clean Borderless Task Rows -->
      <section v-else class="divide-y divide-[var(--dt-hairline)]">
        <div
          v-for="task in visibleTasks"
          :key="task.id"
          class="group flex items-center gap-3.5 px-3 py-2.5 rounded-[12px] hover:bg-[var(--dt-hover-row)] transition-colors"
          :class="selectedTaskIds.has(task.id) ? 'bg-[var(--dt-selected-row)]' : ''"
          data-desktop-download-row
          @click="batchManageMode && toggleSelectTask(task.id)"
          @dblclick="!batchManageMode && task.status === 'done' && downloads.playDownloadedTask(task)"
        >
          <button
            v-if="batchManageMode"
            type="button"
            class="w-5 h-5 rounded-full border flex items-center justify-center shrink-0 cursor-pointer"
            :class="
              selectedTaskIds.has(task.id)
                ? 'bg-[var(--accent)] border-transparent text-[var(--accent-fg)]'
                : 'border-[var(--dt-panel-border)] bg-transparent'
            "
            @click.stop="toggleSelectTask(task.id)"
          >
            <Icon v-if="selectedTaskIds.has(task.id)" :icon="iconCheck" class="w-3 h-3" />
          </button>

          <div class="w-11 h-11 rounded-[10px] overflow-hidden bg-[var(--bg-subtle)] border border-[var(--dt-hairline)] shrink-0 flex items-center justify-center">
            <img v-if="task.song.coverUrl" :src="task.song.coverUrl" alt="" class="w-full h-full object-cover" />
            <Icon v-else :icon="iconMusic" class="w-4.5 h-4.5 text-[var(--text-tertiary)]" />
          </div>

          <div class="flex-1 min-w-0 space-y-1">
            <div class="flex items-center gap-2 min-w-0">
              <span class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">
                {{ task.song.title }}
              </span>
              <span class="px-2 py-[1px] rounded-full text-[10px] font-bold uppercase bg-[var(--dt-glass-pill-bg)] text-[var(--text-secondary)] shrink-0">
                {{ task.quality }}
              </span>
              <span v-if="task.status === 'done'" class="inline-flex items-center text-emerald-500 shrink-0">
                <Icon :icon="iconCheck" class="w-3.5 h-3.5" />
              </span>
            </div>

            <div
              class="text-[11.5px] truncate"
              :class="task.status === 'error' ? 'text-rose-500' : 'text-[var(--text-secondary)]'"
            >
              {{ task.song.artist }} · {{ statusText(task) }}
            </div>

            <div
              v-if="task.status === 'queued' || task.status === 'resolving' || task.status === 'downloading' || task.status === 'tagging'"
              class="h-1.5 w-full max-w-[380px] rounded-full bg-[var(--bg-subtle)] overflow-hidden"
            >
              <div
                class="h-full rounded-full bg-[var(--accent)] transition-all duration-200"
                :style="{ width: `${Math.max(4, task.progress)}%` }"
              />
            </div>
          </div>

          <div v-if="!batchManageMode" class="flex items-center gap-1 shrink-0">
            <!-- Done actions -->
            <button
              v-if="task.status === 'done'"
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              :title="t('desktop.table.play')"
              @click.stop="downloads.playDownloadedTask(task)"
            >
              <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4" />
            </button>

            <button
              v-if="task.status === 'done' && (task.savedPath || task.contentUri)"
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              :title="t('desktop.downloads.revealFile')"
              data-download-reveal-btn
              @click.stop="downloads.revealTaskFile(task)"
            >
              <Icon :icon="iconFolderOpen" class="w-4 h-4" />
            </button>

            <!-- Active pause / cancel -->
            <button
              v-if="task.status === 'queued' || task.status === 'resolving' || task.status === 'downloading'"
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              :title="t('desktop.downloads.pauseOne')"
              @click.stop="downloads.pauseTask(task.id)"
            >
              <Icon :icon="iconPlayerPause" class="w-4 h-4" />
            </button>

            <!-- Paused / Error / Cancelled resume & unblock-retry -->
            <button
              v-if="task.status === 'paused'"
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--bg-subtle)] am-accent-text flex items-center justify-center cursor-pointer"
              :title="t('desktop.downloads.resumeOne')"
              @click.stop="downloads.resumeTask(task.id)"
            >
              <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4" />
            </button>

            <button
              v-if="task.status === 'error' || task.status === 'cancelled'"
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              :title="t('desktop.downloads.retry')"
              @click.stop="downloads.retryTask(task.id)"
            >
              <Icon :icon="iconRefresh" class="w-4 h-4" />
            </button>

            <button
              v-if="task.status === 'error' || task.status === 'paused'"
              type="button"
              class="h-7 px-2.5 rounded-full border border-[var(--dt-panel-border)] bg-transparent hover:bg-[var(--dt-hover-row)] text-[11px] font-semibold am-accent-text inline-flex items-center gap-1 cursor-pointer"
              :title="t('desktop.downloads.retryUnblock')"
              data-download-unblock-retry-btn
              @click.stop="downloads.retryWithUnblock(task.id)"
            >
              <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
              <span>{{ t('desktop.downloads.retryUnblock') }}</span>
            </button>

            <button
              v-if="task.status === 'queued' || task.status === 'resolving' || task.status === 'downloading'"
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-secondary)] hover:text-rose-500 flex items-center justify-center cursor-pointer"
              :title="t('common.cancel')"
              @click.stop="downloads.cancelTask(task.id)"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>

            <button
              v-else
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--bg-subtle)] text-[var(--text-tertiary)] hover:text-rose-500 flex items-center justify-center cursor-pointer opacity-0 group-hover:opacity-100 transition-opacity"
              :title="t('common.delete')"
              @click.stop="downloads.removeTask(task.id)"
            >
              <Icon :icon="iconTrash" class="w-4 h-4" />
            </button>
          </div>
        </div>
      </section>
    </div>

    <!-- Floating Batch Management Pill -->
    <Transition name="dt-popover">
      <div
        v-if="batchManageMode && selectedTaskIds.size > 0"
        class="dt-popover fixed left-1/2 -translate-x-1/2 bottom-[104px] z-[90] px-4 py-2 rounded-full flex items-center gap-2.5 text-[12px]"
        data-downloads-batch-bar
      >
        <span class="font-bold am-accent-text tabular-nums">{{ selectedTaskIds.size }}</span>
        <span class="w-px h-3.5 bg-[var(--dt-hairline)]" />
        <button
          v-if="activeTab === 'active'"
          type="button"
          class="h-7 px-2.5 rounded-full border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] font-semibold cursor-pointer"
          @click="runBatchPause"
        >
          {{ t('desktop.downloads.pauseOne') }}
        </button>
        <button
          v-if="activeTab === 'active'"
          type="button"
          class="h-7 px-2.5 rounded-full border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] font-semibold cursor-pointer"
          @click="runBatchResume"
        >
          {{ t('desktop.downloads.resumeOne') }}
        </button>
        <button
          v-if="activeTab === 'active'"
          type="button"
          class="h-7 px-2.5 rounded-full border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-rose-500 font-semibold cursor-pointer"
          @click="runBatchCancel"
        >
          {{ t('common.cancel') }}
        </button>
        <button
          type="button"
          class="h-7 px-2.5 rounded-full border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-rose-500 font-semibold cursor-pointer"
          @click="runBatchRemove"
        >
          {{ t('common.delete') }}
        </button>
      </div>
    </Transition>

    <!-- Apple Confirmation Dialog -->
    <Teleport to="body">
      <Transition name="dt-popover">
        <div
          v-if="confirmDialog"
          class="fixed inset-0 z-[140] bg-black/42 backdrop-blur-xs flex items-center justify-center p-6 select-none"
          @mousedown.self="confirmDialog = null"
        >
          <div class="dt-popover w-full max-w-[380px] rounded-[16px] p-5 space-y-4">
            <div class="flex items-start gap-3">
              <span class="w-9 h-9 rounded-full bg-rose-500/14 text-rose-500 flex items-center justify-center shrink-0">
                <Icon :icon="iconDownload" class="w-4.5 h-4.5" />
              </span>
              <div>
                <h3 class="text-[15px] font-bold text-[var(--text-primary)] m-0">{{ confirmDialog.title }}</h3>
                <p class="text-[12.5px] text-[var(--text-secondary)] mt-1 mb-0 leading-relaxed">{{ confirmDialog.desc }}</p>
              </div>
            </div>
            <div class="flex items-center justify-end gap-2">
              <button
                type="button"
                class="h-8.5 px-4 rounded-full border border-[var(--dt-panel-border)] bg-transparent hover:bg-[var(--dt-hover-row)] text-[12.5px] font-semibold text-[var(--text-primary)] cursor-pointer"
                @click="confirmDialog = null"
              >
                {{ t('common.cancel') }}
              </button>
              <button
                type="button"
                class="h-8.5 px-4 rounded-full border-0 bg-rose-500 text-white text-[12.5px] font-semibold cursor-pointer"
                @click="executeConfirmDialog"
              >
                {{ t('common.done') }}
              </button>
            </div>
          </div>
        </div>
      </Transition>
    </Teleport>

    <!-- Slide-Over Drawers -->
    <DesktopDownloadPickerDrawer
      :open="pickerOpen"
      :initial-source="pickerSource"
      @close="pickerOpen = false"
    />
    <DesktopDownloadSettingsDrawer
      :open="settingsDrawerOpen"
      @close="settingsDrawerOpen = false"
    />
  </div>
</template>
