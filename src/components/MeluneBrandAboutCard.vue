<script setup lang="ts">
import { onMounted, ref } from 'vue';
import { Icon } from '@iconify/vue';
import iconBrandGithub from '@iconify/icons-tabler/brand-github';
import iconCopy from '@iconify/icons-tabler/copy';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import PureToneMark from './PureToneMark.vue';
import {
  APP_AUTHOR,
  APP_QQ_CHAT_GROUP,
  APP_QQ_NOTICE_GROUP,
  APP_REPO_URL,
  checkForAppUpdate,
  FALLBACK_APP_VERSION,
  getCurrentAppVersion,
} from '@/services/update/updateService';
import { useSettingsStore } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';

const props = withDefaults(
  defineProps<{
    variant?: 'tv' | 'car' | 'mobile';
  }>(),
  {
    variant: 'tv',
  },
);

const settings = useSettingsStore();
const ui = useUiStore();
const appVersion = ref(FALLBACK_APP_VERSION);
const checking = ref(false);

onMounted(async () => {
  appVersion.value = await getCurrentAppVersion();
});

async function handleCheckUpdate() {
  if (checking.value) return;
  checking.value = true;
  echoSystem.haptic('light');
  try {
    const info = await checkForAppUpdate({
      silent: false,
      channel: settings.updateChannel,
      mirrorMode: settings.updateMirrorMode,
      customMirror: settings.customUpdateMirror,
    });
    if (info && info.hasUpdate) {
      ui.availableUpdateVersion = info.latestVersion;
      ui.updateReleaseInfo = info;
    } else if (info?.channelEmptyNotice) {
      ui.showToast(info.channelEmptyNotice, 3800);
    } else {
      ui.showToast(`当前已是最新${settings.updateChannel === 'beta' ? '测试版' : '稳定版'} v${appVersion.value}`);
    }
  } catch {
    ui.showToast('检查更新失败，请检查网络后重试');
  } finally {
    checking.value = false;
  }
}

function openCompliance() {
  echoSystem.haptic('light');
  ui.complianceModalOpen = true;
}

function openGithub() {
  echoSystem.haptic('light');
  void echoSystem.openExternalUrl(APP_REPO_URL);
}

function openContributors() {
  echoSystem.haptic('light');
  void echoSystem.openExternalUrl(`${APP_REPO_URL}/graphs/contributors`);
}

function openGoodFirstIssues() {
  echoSystem.haptic('light');
  void echoSystem.openExternalUrl(`${APP_REPO_URL}/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22`);
}

async function copyQqGroup(label: string, groupId: string) {
  echoSystem.haptic('light');
  await echoSystem.copyToClipboard(groupId);
  ui.showToast(`已复制${label}：${groupId}`);
}
</script>

<template>
  <section
    class="ml-brand-card"
    :class="`is-${props.variant}`"
    data-melune-brand-about-card
  >
    <div class="ml-brand-top">
      <PureToneMark :size="props.variant === 'car' ? 46 : 52" class="ml-brand-logo shrink-0" />
      <div class="min-w-0 flex-1">
        <div class="ml-brand-title-row">
          <h3 class="ml-brand-title">弥音 · MELUNE</h3>
          <span class="ml-brand-ver">v{{ appVersion }} · GPL-3.0</span>
        </div>
        <p class="ml-brand-slogan">
          音乐终会停止，余音却可以绵延。 · Where Music Becomes Memory.
        </p>
      </div>
    </div>

    <div class="ml-brand-qq-row" data-about-qq-groups>
      <button
        type="button"
        class="ml-qq-pill"
        :class="props.variant === 'tv' ? 'tv-focusable' : ''"
        :data-tv-focusable="props.variant === 'tv' ? '' : undefined"
        data-copy-qq-chat
        @click="copyQqGroup('官方交流群', APP_QQ_CHAT_GROUP)"
      >
        <span class="ml-qq-label">官方交流群</span>
        <span class="ml-qq-num">{{ APP_QQ_CHAT_GROUP }}</span>
        <Icon :icon="iconCopy" class="w-3.5 h-3.5 shrink-0 opacity-75" />
      </button>
      <button
        type="button"
        class="ml-qq-pill"
        :class="props.variant === 'tv' ? 'tv-focusable' : ''"
        :data-tv-focusable="props.variant === 'tv' ? '' : undefined"
        data-copy-qq-notice
        @click="copyQqGroup('信息通知群', APP_QQ_NOTICE_GROUP)"
      >
        <span class="ml-qq-label">信息通知群</span>
        <span class="ml-qq-num">{{ APP_QQ_NOTICE_GROUP }}</span>
        <Icon :icon="iconCopy" class="w-3.5 h-3.5 shrink-0 opacity-75" />
      </button>
    </div>

    <div class="ml-brand-author" data-melune-brand-author>
      <span class="ml-author-avatar">HX</span>
      <div class="min-w-0 flex-1">
        <div class="ml-author-name-row">
          <span class="ml-author-name">{{ APP_AUTHOR }}</span>
          <span class="ml-author-handle">@HaydenXue</span>
          <span class="ml-author-role">独立作者 · 开源维护</span>
        </div>
        <div class="ml-author-repo">GPL-3.0 永久免费 · 零广告 · 不接受任何商业合作或捐赠</div>
      </div>
    </div>

    <div
      v-if="props.variant !== 'car'"
      class="ml-brand-contrib-bar"
      data-melune-contributors-wall
    >
      <div class="min-w-0 flex-1">
        <div class="ml-contrib-title">开源共建与致谢 · Contributors</div>
        <div class="ml-contrib-sub">
          特别致谢：@heyiWF（安卓原生 DLNA/UPnP 投屏）、@kestrenuke（多语言翻译）· 欢迎提交 PR 共建弥音
        </div>
      </div>
      <div class="ml-contrib-actions">
        <button
          type="button"
          class="ml-contrib-chip"
          :class="props.variant === 'tv' ? 'tv-focusable' : ''"
          :data-tv-focusable="props.variant === 'tv' ? '' : undefined"
          @click="openGoodFirstIssues"
        >
          新手任务
        </button>
        <button
          type="button"
          class="ml-contrib-chip"
          :class="props.variant === 'tv' ? 'tv-focusable' : ''"
          :data-tv-focusable="props.variant === 'tv' ? '' : undefined"
          @click="openContributors"
        >
          贡献者榜
        </button>
      </div>
    </div>

    <div class="ml-brand-actions">
      <button
        type="button"
        class="ml-brand-btn is-primary"
        :class="props.variant === 'tv' ? 'tv-focusable' : ''"
        :data-tv-focusable="props.variant === 'tv' ? '' : undefined"
        :disabled="checking"
        data-brand-check-update
        @click="handleCheckUpdate"
      >
        <Icon :icon="iconRefresh" class="w-4 h-4 shrink-0" :class="{ 'animate-spin': checking }" />
        <span>{{ checking ? '检查中…' : '检查应用更新' }}</span>
      </button>

      <button
        type="button"
        class="ml-brand-btn"
        :class="props.variant === 'tv' ? 'tv-focusable' : ''"
        :data-tv-focusable="props.variant === 'tv' ? '' : undefined"
        data-brand-compliance-btn
        @click="openCompliance"
      >
        <Icon :icon="iconShieldCheck" class="w-4 h-4 shrink-0" />
        <span>开源合规声明</span>
      </button>

      <button
        v-if="props.variant !== 'car'"
        type="button"
        class="ml-brand-btn"
        :class="props.variant === 'tv' ? 'tv-focusable' : ''"
        :data-tv-focusable="props.variant === 'tv' ? '' : undefined"
        @click="openGithub"
      >
        <Icon :icon="iconBrandGithub" class="w-4 h-4 shrink-0" />
        <span>GitHub 仓库</span>
      </button>
    </div>
  </section>
</template>

<style scoped>
.ml-brand-card {
  border-radius: 20px;
  padding: 20px 22px;
  background: linear-gradient(145deg, #223060 0%, #171d33 55%, #111524 100%);
  border: 1px solid rgba(124, 152, 255, 0.28);
  color: #f6f7fb;
  display: flex;
  flex-direction: column;
  gap: 14px;
  box-sizing: border-box;
  box-shadow: 0 14px 36px rgba(0, 0, 0, 0.24);
}

.ml-brand-card.is-car {
  padding: 16px 18px;
  border-radius: 18px;
  gap: 11px;
}

.ml-brand-top {
  display: flex;
  align-items: center;
  gap: 14px;
}

.ml-brand-logo {
  border-radius: 13px;
  box-shadow: 0 10px 26px rgba(52, 86, 190, 0.42);
}

.ml-brand-title-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}

.ml-brand-title {
  margin: 0;
  font-size: 20px;
  font-weight: 800;
  letter-spacing: -0.015em;
  color: #ffffff;
}

.ml-brand-card.is-car .ml-brand-title {
  font-size: 17px;
}

.ml-brand-ver {
  padding: 2px 9px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.14);
  color: rgba(255, 255, 255, 0.92);
  font-size: 11.5px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}

.ml-brand-slogan {
  margin: 4px 0 0;
  font-size: 13px;
  line-height: 1.45;
  color: rgba(246, 247, 251, 0.78);
}

.ml-brand-qq-row {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}

.ml-qq-pill {
  display: inline-flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 9px 12px;
  border-radius: 12px;
  border: 1px solid rgba(255, 255, 255, 0.12);
  background: rgba(255, 255, 255, 0.07);
  color: rgba(246, 247, 251, 0.92);
  font-size: 12.5px;
  cursor: pointer;
}

.ml-qq-label {
  color: rgba(246, 247, 251, 0.72);
  font-weight: 600;
  white-space: nowrap;
}

.ml-qq-num {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-weight: 800;
  font-variant-numeric: tabular-nums;
  margin-left: auto;
}

.ml-brand-author {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 11px 13px;
  border-radius: 14px;
  background: rgba(255, 255, 255, 0.07);
}

.ml-author-avatar {
  width: 38px;
  height: 38px;
  border-radius: 11px;
  background: linear-gradient(135deg, #4b6ee6 0%, #2a47a8 100%);
  color: #ffffff;
  font-size: 13px;
  font-weight: 800;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.ml-author-name-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}

.ml-author-name {
  font-size: 14.5px;
  font-weight: 800;
  color: #ffffff;
}

.ml-author-handle {
  padding: 1px 7px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.12);
  font-size: 11px;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  color: rgba(255, 255, 255, 0.85);
}

.ml-author-role {
  font-size: 11.5px;
  color: rgba(246, 247, 251, 0.65);
}

.ml-author-repo {
  margin-top: 2px;
  font-size: 12px;
  color: rgba(246, 247, 251, 0.65);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.ml-brand-contrib-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 10px 12px;
  border-radius: 14px;
  background: rgba(255, 255, 255, 0.06);
  border: 1px solid rgba(255, 255, 255, 0.1);
}

.ml-contrib-title {
  font-size: 13px;
  font-weight: 700;
  color: #ffffff;
}

.ml-contrib-sub {
  margin-top: 2px;
  font-size: 11.5px;
  line-height: 1.4;
  color: rgba(246, 247, 251, 0.68);
}

.ml-contrib-actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
}

.ml-contrib-chip {
  height: 30px;
  padding: 0 11px;
  border-radius: 999px;
  border: 1px solid rgba(255, 255, 255, 0.18);
  background: rgba(255, 255, 255, 0.12);
  color: #ffffff;
  font-size: 11.5px;
  font-weight: 700;
  cursor: pointer;
}

.ml-brand-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
}

.ml-brand-btn {
  height: 40px;
  padding: 0 16px;
  border-radius: 999px;
  border: 1px solid rgba(255, 255, 255, 0.16);
  background: rgba(255, 255, 255, 0.1);
  color: #ffffff;
  font-size: 13.5px;
  font-weight: 700;
  display: inline-flex;
  align-items: center;
  gap: 7px;
  cursor: pointer;
}

.ml-brand-btn.is-primary {
  background: #ffffff;
  color: #0b0d14;
  border-color: transparent;
}

.ml-brand-btn:disabled {
  opacity: 0.55;
  cursor: default;
}

@media (max-width: 720px) {
  .ml-brand-qq-row {
    grid-template-columns: 1fr;
  }
}
</style>
