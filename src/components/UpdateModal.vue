<script setup lang="ts">
import { computed, onUnmounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconDownload from '@iconify/icons-tabler/download';
import iconCopy from '@iconify/icons-tabler/copy';
import iconExternalLink from '@iconify/icons-tabler/external-link';
import iconX from '@iconify/icons-tabler/x';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { isIosUiMode } from '@/platform/runtime';
import {
  DEFAULT_IOS_ALTSTORE_SOURCE_URL,
  formatBytes,
  resolveFastestBrowserDownloadUrl,
  skipUpdateVersion,
} from '@/services/update/updateService';
import PureToneMark from './PureToneMark.vue';
import ChangelogCardView from './ChangelogCardView.vue';

const ui = useUiStore();
const { t } = useI18n();
const info = computed(() => ui.updateReleaseInfo);
const isIos = computed(() => isIosUiMode());

const downloading = ref(false);
const cancelling = ref(false);
const progressPct = ref(0);
const downloadedText = ref('');
const speedText = ref('');
const activeNodeLabel = ref('');
const skippedNodeLabels = ref<string[]>([]);
const switchingNode = ref(false);
const errorText = ref('');
let unsubProgress: (() => void) | null = null;
let listenerSetupPromise: Promise<void> | null = null;

async function ensureProgressListener(): Promise<void> {
  if (unsubProgress) return;
  if (!listenerSetupPromise) {
    listenerSetupPromise = echoSystem
      .onUpdateDownloadProgress((ev) => {
        if (ev.sourceLabel) activeNodeLabel.value = ev.sourceLabel;
        if (ev.cancelled) {
          if (switchingNode.value) return;
          downloading.value = false;
          cancelling.value = false;
          progressPct.value = 0;
          downloadedText.value = '';
          speedText.value = '';
          errorText.value = '';
          ui.showToast(t('update.cancelledToast'));
          return;
        }
        if (ev.error) {
          downloading.value = false;
          cancelling.value = false;
          speedText.value = '';
          errorText.value = ev.error;
          return;
        }
        progressPct.value = Math.max(0, Math.min(100, Number(ev.percent || 0)));
        if (ev.totalBytes > 0) {
          downloadedText.value = `${formatBytes(ev.downloadedBytes)} / ${formatBytes(ev.totalBytes)}`;
        } else if (ev.downloadedBytes > 0) {
          downloadedText.value = formatBytes(ev.downloadedBytes);
        }
        if (ev.speedBytesPerSec && ev.speedBytesPerSec > 0 && !ev.done) {
          speedText.value = `${formatBytes(ev.speedBytesPerSec)}/s`;
        } else if (ev.done) {
          speedText.value = '';
        }
        if (ev.done) {
          downloading.value = false;
          cancelling.value = false;
          ui.showToast('安装包校验通过，请在系统弹窗中确认安装');
        }
      })
      .then((unsub) => {
        unsubProgress = unsub;
      })
      .finally(() => {
        listenerSetupPromise = null;
      });
  }
  await listenerSetupPromise;
}

watch(
  info,
  async (val) => {
    errorText.value = '';
    progressPct.value = 0;
    downloadedText.value = '';
    speedText.value = '';
    activeNodeLabel.value = '';
    skippedNodeLabels.value = [];
    switchingNode.value = false;
    downloading.value = false;
    cancelling.value = false;
    if (val) {
      await ensureProgressListener();
    }
  },
  { immediate: true },
);

onUnmounted(() => {
  unsubProgress?.();
  unsubProgress = null;
  listenerSetupPromise = null;
});

function close() {
  if (downloading.value) return;
  ui.updateReleaseInfo = null;
}

async function handleDownloadInstall(skipOverride?: string[]) {
  if (!info.value || (downloading.value && !skipOverride)) return;
  echoSystem.haptic('medium');
  errorText.value = '';

  // iOS prohibits in-app .ipa self-installation: open the verified CDN / GitHub Release link cleanly in Safari
  if (isIos.value || info.value.platform === 'ios') {
    const targetUrl = info.value.downloadCandidates?.[0]?.url || info.value.apkUrl || info.value.htmlUrl;
    await echoSystem.openExternalUrl(targetUrl);
    ui.showToast('已在 Safari 打开最新 iOS .ipa，可用巨魔 / AltStore / SideStore 安装', 3400);
    return;
  }

  const candidates = info.value.downloadCandidates?.length
    ? info.value.downloadCandidates
    : info.value.apkUrl
      ? [{ url: info.value.apkUrl, label: 'GitHub 直连' }]
      : [];

  if (!candidates.length) {
    await echoSystem.openExternalUrl(info.value.htmlUrl);
    return;
  }

  const activeSkips = skipOverride ?? skippedNodeLabels.value;
  await ensureProgressListener();
  downloading.value = true;
  cancelling.value = false;
  progressPct.value = 1;
  downloadedText.value = '';
  speedText.value = '';
  activeNodeLabel.value = '正在测速优选最快线路…';
  const res = await echoSystem.downloadAndInstallApk({
    url: candidates[0].url,
    candidates,
    fileName: info.value.apkFileName,
    expectedSha256: info.value.apkSha256,
    expectedSizeBytes: info.value.apkSizeBytes || 0,
    skipLabels: activeSkips.length ? activeSkips : undefined,
  });
  if (!res.started) {
    downloading.value = false;
    cancelling.value = false;
    if (res.message) {
      errorText.value = res.message;
      ui.showToast(res.message, 3200);
    }
  }
}

async function handleSwitchNode() {
  if (!info.value || !downloading.value || switchingNode.value) return;
  echoSystem.haptic('selection');
  switchingNode.value = true;
  const cur = activeNodeLabel.value.trim();
  const nextSkips = [...skippedNodeLabels.value];
  if (cur && !cur.includes('测速') && !nextSkips.includes(cur)) {
    nextSkips.push(cur);
  }
  const totalNodes = info.value.downloadCandidates?.length || 1;
  if (nextSkips.length >= totalNodes) {
    nextSkips.length = 0;
  }
  skippedNodeLabels.value = nextSkips;
  await echoSystem.cancelUpdateDownload();
  setTimeout(() => {
    switchingNode.value = false;
    void handleDownloadInstall(nextSkips);
  }, 220);
}

async function handleCancelDownload() {
  if (!downloading.value || cancelling.value) return;
  echoSystem.haptic('light');
  cancelling.value = true;
  await echoSystem.cancelUpdateDownload();
  downloading.value = false;
  cancelling.value = false;
  progressPct.value = 0;
  downloadedText.value = '';
  speedText.value = '';
}

async function handleOpenBrowser() {
  if (!info.value) return;
  echoSystem.haptic('light');
  ui.showToast('正在优选当前网络最快的国内加速下载线路…', 1800);
  const picked = await resolveFastestBrowserDownloadUrl(
    info.value.downloadCandidates || [],
    info.value.apkUrl || info.value.htmlUrl,
  );
  await echoSystem.openExternalUrl(picked.url);
  if (picked.probed) {
    ui.showToast(`已通过「${picked.label}」在浏览器打开下载`, 2400);
  }
}

async function handleCopyIosSource() {
  echoSystem.haptic('success');
  const sourceUrl = info.value?.altstoreSourceUrl || DEFAULT_IOS_ALTSTORE_SOURCE_URL;
  await echoSystem.copyToClipboard(sourceUrl);
  ui.showToast('已复制 SideStore / AltStore 官方源地址，打开侧载工具即可刷新更新', 3400);
}

async function handleSkip() {
  if (!info.value) return;
  echoSystem.haptic('selection');
  await skipUpdateVersion(info.value.latestVersion);
  ui.updateReleaseInfo = null;
  ui.showToast(`已暂忽略 v${info.value.latestVersion}`);
}
</script>

<template>
  <Transition name="lg-modal" appear>
    <div
      v-if="info"
      class="fixed inset-0 z-[95] flex flex-col justify-end lg-scrim"
      data-tv-scope="global-modal"
      data-update-modal
      @click="close"
    >
      <div class="lg-sheet-slide" @click.stop>
        <div
          class="lg-sheet-panel rounded-t-[28px] w-full px-5 pt-4 pb-[calc(var(--safe-bottom)+20px)] max-h-[84vh] flex flex-col"
        >
        <div class="flex items-start justify-between pb-3.5 am-hairline-b shrink-0">
          <div class="flex items-center min-w-0 mr-3">
            <PureToneMark :size="44" />
            <div class="min-w-0 ml-3">
              <div class="flex items-center flex-wrap">
                <span class="text-[19px] font-bold tracking-tight text-[var(--text-primary)] mr-1.5">{{ t('update.found') }}</span>
                <span class="px-2 py-0.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[11px] font-bold mr-1.5">
                  v{{ info.latestVersion }}
                </span>
                <span
                  v-if="info.isPrerelease"
                  class="px-2 py-0.5 rounded-full bg-[#ff9500]/18 text-[#d97706] text-[10px] font-extrabold tracking-wide uppercase"
                  data-update-beta-badge
                >
                  BETA
                </span>
              </div>
              <div class="text-[12px] text-[var(--text-secondary)] mt-0.5 tabular-nums truncate">
                {{ t('update.current', { ver: info.currentVersion }) }}
                <template v-if="info.apkSizeBytes"> · {{ formatBytes(info.apkSizeBytes) }}</template>
                <template v-if="info.publishedAt"> · {{ info.publishedAt }}</template>
              </div>
              <div
                v-if="info.checkedVia"
                class="mt-1 inline-flex items-center text-[10.5px] font-semibold am-accent-text"
              >
                <Icon :icon="iconShieldCheck" class="w-3 h-3 shrink-0 mr-1" />
                <span class="truncate">{{ t('update.checkedVia', { node: info.checkedVia }) }}</span>
              </div>
            </div>
          </div>

          <button
            v-if="!downloading"
            type="button"
            class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-primary)] am-tap shrink-0"
            data-tv-focusable
            data-tv-modal-close
            @click="close"
          >
            <Icon :icon="iconX" class="w-4 h-4" />
          </button>
        </div>

        <!-- Release Notes Changelog (Plain-Chinese Highlights first, full details collapsible) -->
        <div class="flex-1 am-scroll py-3.5 space-y-2.5 min-h-0">
          <div class="flex items-center text-[12px] font-semibold uppercase tracking-wider text-[var(--text-secondary)]">
            <Icon :icon="iconSparkles" class="w-3.5 h-3.5 am-accent-text mr-1.5" />
            <span>{{ t('update.changelog') }}</span>
          </div>

          <ChangelogCardView :markdown="info.releaseNotes || ''" collapse-details />
        </div>

        <!-- Pinned Bottom Download Progress Card (Always visible without scrolling + 1-Tap Switch Route) -->
        <div
          v-if="downloading || progressPct > 0 || errorText"
          class="pt-2.5 pb-1 shrink-0 space-y-2"
          data-mobile-update-progress-pinned
        >
          <div
            v-if="downloading || progressPct > 0"
            class="rounded-[16px] bg-[var(--bg-card)] border border-[var(--hairline)] p-3.5 space-y-2"
          >
            <div class="flex items-center justify-between gap-2 text-[12.5px] font-semibold">
              <span class="text-[var(--text-primary)] truncate">
                {{ progressPct >= 100 ? '校验通过，正在拉起安装…' : activeNodeLabel || '正在测速优选线路…' }}
              </span>
              <div class="flex items-center gap-2 shrink-0">
                <span class="am-accent-text tabular-nums">
                  {{ progressPct }}%
                  <template v-if="speedText"> · {{ speedText }}</template>
                </span>
                <button
                  v-if="downloading && (info.downloadCandidates?.length || 0) > 1"
                  type="button"
                  class="h-6 px-2.5 rounded-full bg-[var(--bg-subtle)] text-[11px] font-semibold am-accent-text border-0 am-tap"
                  data-mobile-update-switch-node
                  data-tv-focusable
                  @click="handleSwitchNode"
                >
                  换线路
                </button>
              </div>
            </div>
            <div class="h-2 rounded-full bg-[var(--bg-subtle)] overflow-hidden">
              <div
                class="h-full rounded-full am-accent-bg transition-all duration-200"
                :style="{ width: `${Math.max(3, progressPct)}%` }"
              />
            </div>
            <div v-if="downloadedText" class="text-[11px] text-[var(--text-secondary)] tabular-nums">
              {{ downloadedText }}
            </div>
          </div>

          <p v-if="errorText" class="text-[12px] text-[#ff3b30] px-1 m-0">{{ errorText }}</p>
        </div>

        <!-- Actions -->
        <div class="pt-3 am-hairline-t space-y-2 shrink-0">
          <button
            type="button"
            class="w-full h-12 rounded-[15px] am-accent-bg text-[var(--accent-fg)] text-[15px] font-semibold border-0 flex items-center justify-center am-tap"
            :disabled="downloading"
            data-tv-focusable
            data-tv-autofocus
            data-update-primary-btn
            @click="handleDownloadInstall()"
          >
            <Icon :icon="iconDownload" class="w-4.5 h-4.5 mr-2" />
            <span>
              {{
                isIos || info.platform === 'ios'
                  ? '在 Safari 获取最新 iOS .ipa（巨魔 / 自签）'
                  : downloading
                    ? t('update.downloading', { pct: progressPct })
                    : t('update.downloadNow')
              }}
            </span>
          </button>

          <div class="grid grid-cols-2 gap-2">
            <button
              v-if="isIos || info.platform === 'ios'"
              type="button"
              class="h-10 rounded-[12px] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold border-0 flex items-center justify-center am-tap px-2"
              data-ios-copy-altstore-source-btn
              @click="handleCopyIosSource"
            >
              <Icon :icon="iconCopy" class="w-4 h-4 shrink-0 mr-1.5" />
              <span class="truncate">复制 SideStore 源</span>
            </button>
            <button
              v-else
              type="button"
              class="h-10 rounded-[12px] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold border-0 flex items-center justify-center am-tap"
              data-tv-focusable
              @click="handleOpenBrowser"
            >
              <Icon :icon="iconExternalLink" class="w-4 h-4 shrink-0 mr-1.5" />
              <span class="truncate">{{ t('update.browserDownload') }}</span>
            </button>
            <button
              v-if="downloading"
              type="button"
              class="h-10 rounded-[12px] bg-[var(--bg-subtle)] text-[#ff3b30] text-[13px] font-semibold border-0 am-tap"
              :disabled="cancelling"
              data-update-cancel-btn
              data-tv-focusable
              @click="handleCancelDownload"
            >
              {{ t('update.cancelDownload') }}
            </button>
            <button
              v-else
              type="button"
              class="h-10 rounded-[12px] bg-[var(--bg-subtle)] text-[var(--text-secondary)] text-[13px] font-semibold border-0 am-tap"
              data-tv-focusable
              @click="close"
            >
              {{ t('update.later') }}
            </button>
          </div>

          <button
            v-if="!downloading"
            type="button"
            class="w-full py-1.5 text-[12px] font-medium text-[var(--text-tertiary)] bg-transparent border-0 text-center am-tap"
            data-tv-focusable
            @click="handleSkip"
          >
            {{ t('update.ignoreVersion', { ver: info.latestVersion }) }}
          </button>
        </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
[data-tv-scope="global-modal"] [data-tv-focusable].is-tv-focused,
[data-tv-scope="global-modal"] [data-tv-focusable]:focus-visible {
  outline: 3px solid #ffffff;
  outline-offset: 2px;
  box-shadow: 0 0 0 5px rgba(250, 36, 60, 0.55);
  transform: scale(1.02);
  transition: transform 0.14s ease, box-shadow 0.14s ease;
}
</style>
