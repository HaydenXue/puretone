<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconPuzzle from '@iconify/icons-tabler/puzzle';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconPlus from '@iconify/icons-tabler/plus';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconDownload from '@iconify/icons-tabler/download';
import iconTrash from '@iconify/icons-tabler/trash';
import iconCheck from '@iconify/icons-tabler/check';
import iconTerminal2 from '@iconify/icons-tabler/terminal-2';
import iconInfoCircle from '@iconify/icons-tabler/info-circle';
import iconX from '@iconify/icons-tabler/x';
import iconPin from '@iconify/icons-tabler/pin';
import iconPinnedOff from '@iconify/icons-tabler/pinned-off';
import iconFileImport from '@iconify/icons-tabler/file-import';
import iconFileExport from '@iconify/icons-tabler/file-export';
import iconExternalLink from '@iconify/icons-tabler/external-link';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconMenu2 from '@iconify/icons-tabler/menu-2';
import iconArrowUpCircle from '@iconify/icons-tabler/arrow-up-circle';
import iconShare from '@iconify/icons-tabler/share-2';
import { pluginVisualSurfaceStyle, resolvePluginVisual } from '@/services/plugins/pluginUiMeta';
import { echoSystem } from '@/native/echoSystem';
import { isDefaultRegistryEntry, usePluginsStore } from '@/stores/plugins';
import { useSettingsStore } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import PluginPanelRenderer from '@/components/PluginPanelRenderer.vue';
import DesktopSegmentedGlider from '../components/DesktopSegmentedGlider.vue';
import {
  ensureDesktopRegistryLoaded,
  getDesktopAvailableUpdates,
  getDesktopHiddenMobileCount,
  getDesktopPluginPlatformScope,
  getDesktopVisibleInstalledPlugins,
  getDesktopVisibleRegistryPlugins,
  type DesktopRegistryPluginEntry,
} from '../desktopPlugins';

const route = useRoute();
const router = useRouter();
const plugins = usePluginsStore();
const settings = useSettingsStore();
const ui = useUiStore();
const { t } = useI18n();

type HubTab = 'installed' | 'store';
type InspectorMode = 'panel' | 'info';

const activeTab = ref<HubTab>('installed');
const selectedPluginId = ref<string>('');
const selectedSourceUrl = ref<string>('all');
const listCollapsed = ref(false);
const inspectorMode = ref<InspectorMode>('panel');
const addRepoOpen = ref(false);
const repoUrlInput = ref('');
const addingRepo = ref(false);
const localBundleInputRef = ref<HTMLInputElement | null>(null);
const importingBundle = ref(false);
const exportingSingle = ref(false);
const exportingAll = ref(false);

const visibleInstalled = computed(() => getDesktopVisibleInstalledPlugins(plugins.installed));
const visibleStore = computed(() => getDesktopVisibleRegistryPlugins(plugins.registries, selectedSourceUrl.value));

type DesktopStoreCategoryGroupKey = 'audio' | 'lyrics' | 'utility' | 'account';

const DESKTOP_STORE_CATEGORY_GROUPS: ReadonlyArray<{
  key: DesktopStoreCategoryGroupKey;
  title: string;
}> = [
  { key: 'audio', title: '音源引擎' },
  { key: 'lyrics', title: '歌词与视觉' },
  { key: 'utility', title: '听歌工具' },
  { key: 'account', title: '账号与服务' },
];

function resolveDesktopStoreCategoryGroup(rawCategory?: string): DesktopStoreCategoryGroupKey {
  const key = String(rawCategory || '').trim().toLowerCase();
  if (key === 'audio' || key === 'source') return 'audio';
  if (key === 'lyrics' || key === 'visual' || key === 'ui') return 'lyrics';
  if (key === 'tool' || key === 'utility' || !key) return 'utility';
  if (key === 'account' || key === 'other') return 'account';
  return 'account';
}

const groupedDesktopStoreSections = computed<
  Array<{ key: DesktopStoreCategoryGroupKey; title: string; items: DesktopRegistryPluginEntry[] }>
>(() => {
  const buckets: Record<DesktopStoreCategoryGroupKey, DesktopRegistryPluginEntry[]> = {
    audio: [],
    lyrics: [],
    utility: [],
    account: [],
  };
  for (const entry of visibleStore.value) {
    buckets[resolveDesktopStoreCategoryGroup(entry.manifest.category)].push(entry);
  }
  return DESKTOP_STORE_CATEGORY_GROUPS
    .map((group) => ({
      key: group.key,
      title: group.title,
      items: buckets[group.key],
    }))
    .filter((section) => section.items.length > 0);
});
const thirdPartyRegistries = computed(() => plugins.registries.filter((r) => !isDefaultRegistryEntry(r)));
const hiddenMobileCount = computed(() => getDesktopHiddenMobileCount(plugins.registries));
const desktopUpdates = computed(() => getDesktopAvailableUpdates(plugins.installed, plugins.getAvailableUpdate));
const desktopUpdatesCount = computed(() => desktopUpdates.value.length);

const tabOptions = computed(() => [
  { id: 'installed', label: `${t('desktop.ext.tabInstalled')} (${visibleInstalled.value.length})` },
  { id: 'store', label: `${t('desktop.ext.tabStore')} (${visibleStore.value.length})` },
]);

const selectedInstalled = computed(
  () => visibleInstalled.value.find((item) => item.manifest.id === selectedPluginId.value) || null,
);

const selectedInstalledUpdate = computed(() =>
  selectedInstalled.value ? plugins.getAvailableUpdate(selectedInstalled.value.manifest.id) : null,
);

const selectedStoreEntry = computed<DesktopRegistryPluginEntry | null>(
  () => visibleStore.value.find((entry) => entry.manifest.id === selectedPluginId.value) || null,
);

const selectedStoreUpdate = computed(() =>
  selectedStoreEntry.value ? plugins.getAvailableUpdate(selectedStoreEntry.value.manifest.id) : null,
);

const selectedStatus = computed(() =>
  selectedInstalled.value ? plugins.getStatus(selectedInstalled.value.manifest.id) : null,
);

const selectedDiagnostics = computed(() =>
  selectedInstalled.value ? plugins.getDiagnostics(selectedInstalled.value.manifest.id) : null,
);

const canShowLivePanel = computed(() =>
  Boolean(selectedInstalled.value?.enabled && !plugins.safeMode && selectedStatus.value?.hasPanel),
);

const selectedWorkbenchRoute = computed(() =>
  selectedInstalled.value?.enabled && !plugins.safeMode
    ? plugins.getPluginWorkbenchRoute(selectedInstalled.value.manifest.id)
    : null,
);

function triggerLocalBundlePick() {
  localBundleInputRef.value?.click();
}

async function handleLocalBundleFileChange(ev: Event) {
  const input = ev.target as HTMLInputElement | null;
  const file = input?.files?.[0];
  if (!file) return;
  importingBundle.value = true;
  try {
    const text = await file.text();
    const ok = plugins.requestLocalPluginImportReview(text, file.name);
    if (ok) {
      activeTab.value = 'installed';
    }
  } finally {
    importingBundle.value = false;
    if (input) input.value = '';
  }
}

watch(
  () => [route.query.select, route.query.focus],
  ([sel, focus]) => {
    const id = String(sel || '').trim();
    const shouldFocus = String(focus || '') === '1';
    if (id && visibleInstalled.value.some((p) => p.manifest.id === id)) {
      activeTab.value = 'installed';
      selectedPluginId.value = id;
      listCollapsed.value = shouldFocus;
    } else if (!shouldFocus) {
      listCollapsed.value = false;
    }
  },
  { immediate: true },
);

watch(activeTab, (tab) => {
  if (tab === 'store') {
    listCollapsed.value = false;
  }
});

watch(
  [activeTab, visibleInstalled, visibleStore],
  () => {
    if (activeTab.value === 'installed') {
      if (!selectedInstalled.value && visibleInstalled.value.length) {
        selectedPluginId.value = visibleInstalled.value[0].manifest.id;
      }
    } else if (!selectedStoreEntry.value && visibleStore.value.length) {
      selectedPluginId.value =
        groupedDesktopStoreSections.value[0]?.items[0]?.manifest.id || visibleStore.value[0].manifest.id;
    }
  },
  { immediate: true },
);

watch(selectedInstalled, (inst) => {
  if (!inst) return;
  const st = plugins.getStatus(inst.manifest.id);
  inspectorMode.value = inst.enabled && st?.hasPanel && !plugins.safeMode ? 'panel' : 'info';
});

function isInstalledId(id: string): boolean {
  return Boolean(plugins.getInstalledPlugin(id));
}

async function handleRefresh() {
  await plugins.refreshAllRegistries().catch(() => {});
  if (desktopUpdatesCount.value > 0) {
    ui.showToast(`发现 ${desktopUpdatesCount.value} 款扩展插件可无损热更新`, 3200);
  } else {
    ui.showToast('扩展源已刷新，当前全部为最新版本');
  }
}

async function handleUpdateAllDesktopPlugins() {
  if (plugins.updatingAll || desktopUpdatesCount.value === 0) return;
  const ids = desktopUpdates.value.map((entry) => entry.installed.manifest.id);
  await plugins.updateAllAvailablePlugins(ids);
}

async function handleUpdateSingle(pluginId: string) {
  if (plugins.installingId === pluginId) return;
  await plugins.updateSinglePlugin(pluginId);
}

async function handleCheckSingleUpdate(pluginId: string) {
  if (plugins.checkingSinglePluginId === pluginId) return;
  const res = await plugins.checkSinglePluginUpdate(pluginId);
  if (res.hasUpdate && res.update) {
    ui.showToast(`发现新版本 v${res.update.manifest.version}，点击「更新」即可无损升级`, 3200);
  } else {
    ui.showToast(`当前已是最新版本 (v${res.latestVersion || '最新'})`);
  }
}

async function submitAddRegistry() {
  const url = repoUrlInput.value.trim();
  if (!url || addingRepo.value) return;
  addingRepo.value = true;
  try {
    const saved = await plugins.addOrRefreshRegistry(url);
    repoUrlInput.value = '';
    activeTab.value = 'store';
    selectedSourceUrl.value = saved.url;
    ui.showToast(`已订阅扩展源「${saved.name}」（${saved.plugins.length} 款）`, 3200);
  } catch (err: any) {
    ui.showToast(err?.message || t('playlist.actionFailed'));
  } finally {
    addingRepo.value = false;
  }
}

async function handleRefreshRegistry(url: string) {
  try {
    const saved = await plugins.addOrRefreshRegistry(url);
    ui.showToast(`已同步「${saved.name}」`);
  } catch (err: any) {
    ui.showToast(err?.message || '同步失败', 3000);
  }
}

async function handleRemoveRegistry(url: string) {
  if (selectedSourceUrl.value === url) {
    selectedSourceUrl.value = 'all';
  }
  await plugins.removeRegistry(url);
  ui.showToast('已移除扩展源');
}

async function handleRestoreDefaultRegistry() {
  try {
    await ensureDesktopRegistryLoaded(plugins);
    ui.showToast('已恢复官方扩展源');
  } catch (err: any) {
    ui.showToast(err?.message || '恢复官方源失败');
  }
}

async function handleExportSingle(id: string) {
  if (exportingSingle.value) return;
  exportingSingle.value = true;
  try {
    await plugins.exportPluginBundle(id);
  } finally {
    exportingSingle.value = false;
  }
}

async function handleExportAll() {
  if (exportingAll.value || !visibleInstalled.value.length) return;
  exportingAll.value = true;
  try {
    await plugins.exportAllInstalledPlugins(visibleInstalled.value.map((p) => p.manifest.id));
  } finally {
    exportingAll.value = false;
  }
}

async function handleUninstall(id: string) {
  await plugins.uninstallPlugin(id);
  if (selectedPluginId.value === id) {
    selectedPluginId.value = visibleInstalled.value[0]?.manifest.id || '';
  }
  ui.showToast(t('common.done'));
}

function openPluginDevGuide() {
  void echoSystem.openExternalUrl('https://github.com/HaydenXue/melune-plugins#readme');
}

onMounted(() => {
  void ensureDesktopRegistryLoaded(plugins);
});
</script>

<template>
  <div class="h-full flex flex-col overflow-hidden select-none relative" data-desktop-plugins-view>
    <div class="dt-ambient-top-glow" aria-hidden="true" />
    <!-- Frameless Editorial Header -->
    <div class="px-8 pt-6 shrink-0 relative z-10">
      <div class="max-w-[1320px] mx-auto">
        <header class="dt-page-header">
          <div class="min-w-0">
            <h1 class="dt-apple-title">{{ t('desktop.ext.title') }}</h1>
            <p class="text-[13px] text-[var(--text-secondary)] mt-1.5 mb-0">
              {{ t('desktop.ext.subtitle') }}
              <span v-if="hiddenMobileCount > 0" class="text-[var(--text-tertiary)]">
                · {{ t('desktop.ext.mobileFiltered', { count: hiddenMobileCount }) }}
              </span>
            </p>
          </div>

          <div class="flex items-center flex-wrap gap-1.5 min-w-0 max-w-full">
            <button
              v-if="activeTab === 'installed' && visibleInstalled.length > 0"
              type="button"
              class="dt-ghost-btn"
              data-desktop-ext-collapse-btn
              @click="listCollapsed = !listCollapsed"
            >
              <Icon :icon="listCollapsed ? iconMenu2 : iconChevronLeft" class="w-4 h-4" />
              <span>{{ listCollapsed ? '展开列表' : '收起列表' }}</span>
            </button>

            <DesktopSegmentedGlider
              :model-value="activeTab"
              :options="tabOptions"
              @update:model-value="(val) => (activeTab = val as HubTab)"
            />

            <button
              type="button"
              class="dt-ghost-btn"
              data-desktop-manage-sources-btn
              @click="addRepoOpen = !addRepoOpen"
            >
              <Icon :icon="iconPlus" class="w-4 h-4" />
              <span>扩展源 ({{ plugins.registries.length }})</span>
            </button>

            <input
              ref="localBundleInputRef"
              type="file"
              accept=".melune,.json,.melune-ext.json,.melune-pack.json,application/json"
              class="hidden"
              @change="handleLocalBundleFileChange"
            />
            <button
              type="button"
              class="dt-ghost-btn"
              :disabled="importingBundle"
              data-desktop-import-local-plugin
              @click="triggerLocalBundlePick"
            >
              <Icon :icon="iconFileImport" class="w-4 h-4" />
              <span>{{ importingBundle ? '导入中…' : '导入本地包' }}</span>
            </button>

            <button
              v-if="visibleInstalled.length > 0"
              type="button"
              class="dt-ghost-btn"
              :disabled="exportingAll"
              data-desktop-export-all-plugins
              @click="handleExportAll"
            >
              <Icon :icon="iconFileExport" class="w-4 h-4" />
              <span>{{ exportingAll ? '导出中…' : '导出全部' }}</span>
            </button>

            <button
              v-if="desktopUpdatesCount > 0"
              type="button"
              class="dt-spring-press h-8.5 px-3.5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
              :disabled="plugins.updatingAll"
              data-desktop-ext-update-all-btn
              @click="handleUpdateAllDesktopPlugins"
            >
              <Icon :icon="iconArrowUpCircle" class="w-4 h-4" :class="{ 'animate-pulse': plugins.updatingAll }" />
              <span>{{ plugins.updatingAll ? '正在热更新…' : `一键更新全部 (${desktopUpdatesCount})` }}</span>
            </button>

            <button type="button" class="dt-ghost-btn" :disabled="plugins.busy" @click="handleRefresh">
              <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': plugins.busy }" />
              <span>{{ t('desktop.ext.refresh') }}</span>
            </button>

            <button
              type="button"
              class="dt-ghost-btn"
              title="查看 5 分钟插件开发指南与起手模板"
              data-desktop-plugin-dev-link
              @click="openPluginDevGuide"
            >
              <Icon :icon="iconExternalLink" class="w-4 h-4" />
              <span>开发插件</span>
            </button>

            <button
              type="button"
              class="dt-ghost-btn"
              :class="plugins.safeMode ? '!text-amber-500' : ''"
              @click="plugins.setSafeMode(!plugins.safeMode)"
            >
              <Icon :icon="iconShieldCheck" class="w-4 h-4" />
              <span>{{ plugins.safeMode ? t('desktop.ext.safeModeOn') : t('desktop.ext.safeMode') }}</span>
            </button>
          </div>
        </header>

        <!-- Multi-Source Custom Registry Manager Drawer -->
        <div
          v-if="addRepoOpen"
          class="py-3.5 border-b border-[var(--dt-hairline)] space-y-3"
          data-desktop-multi-source-panel
        >
          <form class="flex items-center gap-2" @submit.prevent="submitAddRegistry">
            <input
              v-model="repoUrlInput"
              type="text"
              :placeholder="t('desktop.ext.addSourcePlaceholder')"
              class="flex-1 min-w-0 h-8.5 px-3 rounded-lg bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] focus:border-[var(--accent)] text-[12.5px] text-[var(--text-primary)] outline-none"
              data-desktop-add-source-input
            />
            <button
              type="submit"
              :disabled="addingRepo || !repoUrlInput.trim()"
              class="h-8.5 px-4 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold cursor-pointer disabled:opacity-45"
              data-desktop-add-source-confirm
            >
              {{ addingRepo ? '同步中…' : t('desktop.ext.addConfirm') }}
            </button>
            <button type="button" class="dt-ghost-btn !px-2" @click="addRepoOpen = false">
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </form>

          <div
            v-if="plugins.registries.length"
            class="grid grid-cols-1 md:grid-cols-2 gap-2"
            data-desktop-registry-list
          >
            <div
              v-for="reg in plugins.registries"
              :key="reg.url"
              class="px-3 py-2 rounded-xl bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] flex items-center justify-between gap-2.5"
            >
              <div class="min-w-0 flex-1">
                <div class="flex items-center gap-1.5 min-w-0">
                  <span class="text-[12.5px] font-semibold text-[var(--text-primary)] truncate">{{ reg.name }}</span>
                  <span
                    class="px-1.5 py-[1px] rounded text-[9.5px] font-bold shrink-0"
                    :class="
                      isDefaultRegistryEntry(reg)
                        ? 'pt-tone-info'
                        : 'pt-tone-warning'
                    "
                  >
                    {{ isDefaultRegistryEntry(reg) ? '官方' : '第三方' }}
                  </span>
                </div>
                <div class="text-[11px] text-[var(--text-tertiary)] truncate">
                  {{ reg.plugins.length }} 款扩展 · {{ reg.id }}
                </div>
              </div>
              <div class="flex items-center gap-1 shrink-0">
                <button
                  type="button"
                  class="w-7 h-7 rounded-lg border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] flex items-center justify-center cursor-pointer"
                  title="刷新该扩展源"
                  :disabled="plugins.syncingRegistryUrl === reg.url"
                  @click="handleRefreshRegistry(reg.url)"
                >
                  <Icon
                    :icon="iconRefresh"
                    class="w-3.5 h-3.5"
                    :class="{ 'animate-spin': plugins.syncingRegistryUrl === reg.url }"
                  />
                </button>
                <button
                  type="button"
                  class="w-7 h-7 rounded-lg border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] flex items-center justify-center cursor-pointer"
                  title="复制一键订阅链接 (melune://)"
                  @click="plugins.copyShareLink(reg.url)"
                >
                  <Icon :icon="iconShare" class="w-3.5 h-3.5" />
                </button>
                <button
                  v-if="!isDefaultRegistryEntry(reg)"
                  type="button"
                  class="w-7 h-7 rounded-lg border-0 bg-transparent hover:bg-red-500/12 text-red-500 flex items-center justify-center cursor-pointer"
                  title="移除此第三方源"
                  @click="handleRemoveRegistry(reg.url)"
                >
                  <Icon :icon="iconTrash" class="w-3.5 h-3.5" />
                </button>
              </div>
            </div>
          </div>

          <div class="flex items-center justify-between gap-2 flex-wrap">
            <p class="text-[11px] text-[var(--text-tertiary)] m-0 leading-relaxed" data-third-party-plugin-disclaimer>
              免责声明：弥音仅提供开放协议与沙箱运行环境，第三方插件源及其中扩展均由各自作者独立维护，与弥音及作者无关。支持输入 owner/repo 或 HTTPS 源地址。
            </p>
            <button
              v-if="!plugins.hasDefaultRegistry"
              type="button"
              class="dt-ghost-btn !h-7 !text-[11px]"
              @click="handleRestoreDefaultRegistry"
            >
              恢复官方扩展源
            </button>
          </div>
        </div>
      </div>
    </div>

    <!-- Native 2-Pane Desktop Extension Workbench (Zero Mobile Bottom-Sheet Shell!) -->
    <div class="flex-1 min-h-0 flex overflow-hidden max-w-[1384px] w-full mx-auto px-8 pt-4 pb-6 gap-6">
      <!-- Left Master List (Collapsible for full-width pinned plugin focus, Issue #48) -->
      <aside
        v-if="!listCollapsed"
        class="w-[300px] xl:w-[336px] shrink-0 h-full overflow-y-auto dt-scroll pr-3 border-r border-[var(--dt-hairline)] space-y-1.5"
        data-desktop-ext-list
      >
        <!-- Installed Desktop Extensions -->
        <template v-if="activeTab === 'installed'">
          <div
            v-if="!visibleInstalled.length"
            class="py-16 px-4 text-center space-y-3 text-[var(--text-secondary)]"
          >
            <Icon :icon="iconPuzzle" class="w-8 h-8 mx-auto opacity-45" />
            <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">
              {{ t('desktop.ext.emptyInstalled') }}
            </div>
            <p class="text-[12px] m-0 leading-relaxed">{{ t('desktop.ext.emptyInstalledDesc') }}</p>
            <button
              type="button"
              class="h-8 px-4 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12px] font-semibold cursor-pointer"
              @click="activeTab = 'store'"
            >
              {{ t('desktop.ext.browseStore') }}
            </button>
          </div>

          <div
            v-for="item in visibleInstalled"
            :key="item.manifest.id"
            class="p-2.5 rounded-xl flex items-center gap-3 cursor-pointer transition-colors"
            :class="
              selectedPluginId === item.manifest.id
                ? 'dt-nav-active'
                : 'hover:bg-[var(--dt-hover-row)]'
            "
            data-desktop-ext-item
            @click="selectedPluginId = item.manifest.id"
          >
            <span
              class="w-9 h-9 rounded-[10px] flex items-center justify-center text-white shrink-0"
              :style="pluginVisualSurfaceStyle(resolvePluginVisual(item.manifest))"
            >
              <Icon :icon="resolvePluginVisual(item.manifest).icon" class="w-4.5 h-4.5" />
            </span>
            <div class="flex-1 min-w-0">
              <div class="flex items-center gap-1.5 min-w-0">
                <span class="text-[13px] font-semibold text-[var(--text-primary)] truncate">
                  {{ item.manifest.name }}
                </span>
                <span
                  v-if="plugins.getAvailableUpdate(item.manifest.id)"
                  class="px-1.5 py-[1px] rounded-full bg-[var(--accent)] text-[var(--accent-fg)] text-[9.5px] font-bold shrink-0"
                  data-desktop-ext-item-update-badge
                >
                  {{
                    plugins.getAvailableUpdate(item.manifest.id)?.isHotfixSameVersion
                      ? '热修'
                      : `v${plugins.getAvailableUpdate(item.manifest.id)?.manifest.version}`
                  }}
                </span>
              </div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate">
                v{{ item.manifest.version }} · {{ item.manifest.tagline || item.manifest.description }}
              </div>
            </div>
            <button
              type="button"
              class="w-7 h-7 rounded-full border-0 flex items-center justify-center cursor-pointer transition-colors shrink-0"
              :class="
                settings.isDesktopPluginPinnedToSidebar(item.manifest)
                  ? 'bg-[var(--dt-selected-row)] am-accent-text'
                  : 'bg-transparent text-[var(--text-tertiary)] hover:bg-[var(--dt-hover-row)] hover:text-[var(--text-primary)]'
              "
              :title="settings.isDesktopPluginPinnedToSidebar(item.manifest) ? '从侧边栏取消固定' : '固定到侧边栏'"
              data-desktop-ext-pin-btn
              @click.stop="settings.toggleDesktopPluginSidebarPin(item.manifest)"
            >
              <Icon
                :icon="settings.isDesktopPluginPinnedToSidebar(item.manifest) ? iconPin : iconPinnedOff"
                class="w-3.5 h-3.5"
              />
            </button>
            <button
              type="button"
              class="dt-switch shrink-0"
              :class="item.enabled ? 'is-on' : ''"
              @click.stop="plugins.togglePluginEnabled(item.manifest.id)"
            >
              <span class="dt-switch-thumb" />
            </button>
          </div>
        </template>

        <!-- Filtered Desktop-Compatible Store -->
        <template v-else>
          <div
            v-if="thirdPartyRegistries.length > 0"
            class="flex items-center gap-1.5 flex-wrap pb-2 mb-1 border-b border-[var(--dt-hairline)]"
            data-desktop-store-source-filter
          >
            <button
              type="button"
              class="h-6.5 px-2.5 rounded-full text-[11px] font-semibold border-0 cursor-pointer transition-colors"
              :class="
                selectedSourceUrl === 'all'
                  ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
                  : 'bg-[var(--dt-glass-pill-bg)] text-[var(--text-secondary)] hover:text-[var(--text-primary)]'
              "
              @click="selectedSourceUrl = 'all'"
            >
              全部源
            </button>
            <button
              type="button"
              class="h-6.5 px-2.5 rounded-full text-[11px] font-semibold border-0 cursor-pointer transition-colors"
              :class="
                selectedSourceUrl === 'official'
                  ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
                  : 'bg-[var(--dt-glass-pill-bg)] text-[var(--text-secondary)] hover:text-[var(--text-primary)]'
              "
              @click="selectedSourceUrl = 'official'"
            >
              官方精选
            </button>
            <button
              v-for="reg in thirdPartyRegistries"
              :key="`dt-src-${reg.url}`"
              type="button"
              class="h-6.5 px-2.5 rounded-full text-[11px] font-semibold border-0 cursor-pointer transition-colors max-w-[140px] truncate"
              :class="
                selectedSourceUrl === reg.url
                  ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
                  : 'bg-[var(--dt-glass-pill-bg)] text-[var(--text-secondary)] hover:text-[var(--text-primary)]'
              "
              @click="selectedSourceUrl = reg.url"
            >
              {{ reg.name }}
            </button>
          </div>

          <div v-if="plugins.defaultLoading && !visibleStore.length" class="space-y-2">
            <div v-for="i in 4" :key="i" class="h-14 rounded-xl dt-skeleton-shimmer" />
          </div>

          <div
            v-else-if="!visibleStore.length"
            class="py-16 px-4 text-center text-[12.5px] text-[var(--text-secondary)] space-y-2"
          >
            <p class="m-0">{{ t('desktop.ext.emptyStore') }}</p>
            <button type="button" class="dt-ghost-btn" @click="handleRefresh">
              <Icon :icon="iconRefresh" class="w-4 h-4" />
              <span>{{ t('desktop.ext.refresh') }}</span>
            </button>
          </div>

          <div v-else class="space-y-3" data-desktop-store-grouped-list>
            <div
              v-for="group in groupedDesktopStoreSections"
              :key="group.key"
              class="space-y-1"
              :data-desktop-store-category-group="group.key"
            >
              <div class="px-2 pt-1 pb-0.5 flex items-center justify-between gap-2">
                <span class="text-[11px] font-semibold tracking-wider text-[var(--text-tertiary)]">
                  {{ group.title }}
                </span>
                <span class="text-[10.5px] font-medium text-[var(--text-tertiary)] tabular-nums opacity-80">
                  {{ group.items.length }}
                </span>
              </div>

              <div
                v-for="entry in group.items"
                :key="entry.manifest.id"
                class="p-2.5 rounded-xl flex items-center gap-2.5 cursor-pointer transition-colors"
                :class="
                  selectedPluginId === entry.manifest.id
                    ? 'bg-[var(--dt-selected-row)]'
                    : 'hover:bg-[var(--dt-hover-row)]'
                "
                data-desktop-store-item
                @click="selectedPluginId = entry.manifest.id"
              >
                <span
                  class="w-9 h-9 rounded-[10px] flex items-center justify-center text-white shrink-0 shadow-2xs"
                  :style="pluginVisualSurfaceStyle(resolvePluginVisual(entry.manifest))"
                >
                  <Icon :icon="resolvePluginVisual(entry.manifest).icon" class="w-4.5 h-4.5" />
                </span>
                <div class="flex-1 min-w-0 overflow-hidden">
                  <div class="flex items-center gap-1.5 min-w-0">
                    <span class="text-[13px] font-semibold text-[var(--text-primary)] truncate min-w-0">
                      {{ entry.manifest.name }}
                    </span>
                    <span
                      class="px-1.5 py-[1px] rounded text-[9.5px] font-semibold shrink-0 max-w-[68px] truncate leading-tight"
                      :class="
                        entry.isOfficial
                          ? getDesktopPluginPlatformScope(entry.manifest) === 'desktop-only'
                            ? 'pt-tone-info'
                            : 'bg-[var(--dt-glass-pill-bg)] text-[var(--text-tertiary)]'
                          : 'pt-tone-warning'
                      "
                      data-desktop-ext-scope-badge
                    >
                      {{
                        !entry.isOfficial
                          ? '第三方'
                          : getDesktopPluginPlatformScope(entry.manifest) === 'desktop-only'
                            ? t('desktop.ext.scopeDesktopOnly')
                            : t('desktop.ext.scopeCrossPlatform')
                      }}
                    </span>
                  </div>
                  <div class="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
                    {{ entry.manifest.tagline || entry.manifest.description }}
                  </div>
                  <div
                    v-if="!entry.isOfficial && entry.registryName"
                    class="text-[10px] text-[var(--text-tertiary)] truncate mt-0.5 leading-tight"
                    data-desktop-store-item-registry-meta
                  >
                    来源 · {{ entry.registryName }}
                  </div>
                </div>
                <button
                  v-if="plugins.getAvailableUpdate(entry.manifest.id)"
                  type="button"
                  class="h-7 px-2.5 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-semibold cursor-pointer shrink-0 whitespace-nowrap inline-flex items-center gap-1"
                  :disabled="plugins.installingId === entry.manifest.id"
                  data-desktop-store-update-btn
                  @click.stop="handleUpdateSingle(entry.manifest.id)"
                >
                  <Icon :icon="iconArrowUpCircle" class="w-3.5 h-3.5 shrink-0" />
                  <span>{{ plugins.installingId === entry.manifest.id ? '更新中…' : `更新 v${entry.manifest.version}` }}</span>
                </button>
                <span
                  v-else-if="isInstalledId(entry.manifest.id)"
                  class="px-2 py-0.5 rounded-md text-[10.5px] font-semibold bg-[var(--dt-glass-pill-bg)] text-[var(--text-secondary)] shrink-0 whitespace-nowrap"
                >
                  {{ t('desktop.ext.installedBadge') }}
                </span>
                <button
                  v-else
                  type="button"
                  class="h-7 px-2.5 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[11.5px] font-semibold cursor-pointer shrink-0 whitespace-nowrap"
                  @click.stop="plugins.requestInstallReview(entry.manifest, entry.registryUrl, entry.registryName)"
                >
                  {{ t('desktop.ext.install') }}
                </button>
              </div>
            </div>
          </div>
        </template>
      </aside>

      <!-- Right Native Detail & Live Extension Surface -->
      <section class="flex-1 min-w-0 h-full overflow-y-auto dt-scroll pb-10" data-desktop-ext-detail>
        <!-- Installed Selected Detail -->
        <template v-if="activeTab === 'installed' && selectedInstalled">
          <div class="flex flex-wrap items-center justify-between gap-4 pb-4 border-b border-[var(--dt-hairline)]">
            <div class="flex items-center gap-3.5 min-w-0">
              <span
                class="w-12 h-12 rounded-[14px] flex items-center justify-center text-white shrink-0 shadow-sm"
                :style="pluginVisualSurfaceStyle(resolvePluginVisual(selectedInstalled.manifest))"
              >
                <Icon :icon="resolvePluginVisual(selectedInstalled.manifest).icon" class="w-6 h-6" />
              </span>
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <h2 class="text-[19px] font-bold text-[var(--text-primary)] m-0 truncate">
                    {{ selectedInstalled.manifest.name }}
                  </h2>
                  <span class="text-[11.5px] font-mono text-[var(--text-tertiary)]">
                    v{{ selectedInstalled.manifest.version }}
                  </span>
                </div>
                <p class="text-[12.5px] text-[var(--text-secondary)] mt-0.5 mb-0 truncate">
                  {{ selectedInstalled.manifest.author }} · {{ selectedInstalled.manifest.id }}
                </p>
              </div>
            </div>

            <div class="flex items-center flex-wrap gap-1.5">
              <button
                v-if="selectedInstalledUpdate"
                type="button"
                class="dt-spring-press h-8 px-3.5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
                :disabled="plugins.installingId === selectedInstalled.manifest.id"
                data-desktop-ext-update-single-btn
                @click="handleUpdateSingle(selectedInstalled.manifest.id)"
              >
                <Icon :icon="iconArrowUpCircle" class="w-3.5 h-3.5" />
                <span>
                  {{
                    plugins.installingId === selectedInstalled.manifest.id
                      ? '正在热更新…'
                      : selectedInstalledUpdate.isHotfixSameVersion
                        ? '应用热修复'
                        : `更新至 v${selectedInstalledUpdate.manifest.version}`
                  }}
                </span>
              </button>
              <button
                v-if="selectedWorkbenchRoute"
                type="button"
                class="dt-spring-press h-8 px-3.5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
                data-desktop-ext-open-workbench
                @click="router.push(selectedWorkbenchRoute)"
              >
                <Icon :icon="iconExternalLink" class="w-3.5 h-3.5" />
                <span>打开独立工作台</span>
              </button>
              <button
                type="button"
                class="dt-ghost-btn"
                :class="settings.isDesktopPluginPinnedToSidebar(selectedInstalled.manifest) ? '!bg-[var(--dt-selected-row)] !am-accent-text' : ''"
                @click="settings.toggleDesktopPluginSidebarPin(selectedInstalled.manifest)"
              >
                <Icon :icon="iconPin" class="w-4 h-4" />
                <span>{{ settings.isDesktopPluginPinnedToSidebar(selectedInstalled.manifest) ? '已固定侧边栏' : '固定到侧边栏' }}</span>
              </button>
              <button
                v-if="canShowLivePanel"
                type="button"
                class="dt-ghost-btn"
                :class="inspectorMode === 'panel' ? '!bg-[var(--dt-selected-row)] !am-accent-text' : ''"
                @click="inspectorMode = 'panel'"
              >
                <Icon :icon="iconTerminal2" class="w-4 h-4" />
                <span>{{ t('desktop.ext.panelView') }}</span>
              </button>
              <button
                type="button"
                class="dt-ghost-btn"
                :class="inspectorMode === 'info' ? '!bg-[var(--dt-selected-row)] !am-accent-text' : ''"
                @click="inspectorMode = 'info'"
              >
                <Icon :icon="iconInfoCircle" class="w-4 h-4" />
                <span>{{ t('desktop.ext.detailsView') }}</span>
              </button>
              <button
                type="button"
                class="dt-ghost-btn"
                :disabled="plugins.checkingSinglePluginId === selectedInstalled.manifest.id"
                data-desktop-ext-check-single-btn
                @click="handleCheckSingleUpdate(selectedInstalled.manifest.id)"
              >
                <Icon
                  :icon="iconRefresh"
                  class="w-4 h-4"
                  :class="{ 'animate-spin': plugins.checkingSinglePluginId === selectedInstalled.manifest.id }"
                />
                <span>{{ plugins.checkingSinglePluginId === selectedInstalled.manifest.id ? '检查中…' : '检查更新' }}</span>
              </button>
              <button
                type="button"
                class="dt-ghost-btn"
                :disabled="exportingSingle"
                data-desktop-export-plugin-btn
                @click="handleExportSingle(selectedInstalled.manifest.id)"
              >
                <Icon :icon="iconFileExport" class="w-4 h-4" />
                <span>{{ exportingSingle ? '导出中…' : '导出离线包' }}</span>
              </button>
              <button
                type="button"
                class="dt-ghost-btn hover:!text-[#ff3b30]"
                @click="handleUninstall(selectedInstalled.manifest.id)"
              >
                <Icon :icon="iconTrash" class="w-4 h-4" />
                <span>{{ t('desktop.ext.uninstall') }}</span>
              </button>
            </div>
          </div>

          <div v-if="inspectorMode === 'panel' && canShowLivePanel" class="pt-5">
            <PluginPanelRenderer :plugin-id="selectedInstalled.manifest.id" :full-page="false" />
          </div>

          <div v-else class="pt-5 space-y-6">
            <p class="text-[13.5px] leading-relaxed text-[var(--text-primary)] m-0">
              {{ selectedInstalled.manifest.description }}
            </p>

            <div class="space-y-2">
              <div class="text-[11.5px] font-bold uppercase tracking-wider text-[var(--text-tertiary)]">
                {{ t('desktop.ext.permissionsTitle') }}
              </div>
              <div class="flex flex-wrap gap-1.5">
                <span
                  v-for="perm in selectedInstalled.manifest.permissions"
                  :key="perm"
                  class="px-2.5 py-1 rounded-lg bg-[var(--dt-glass-pill-bg)] text-[11.5px] font-mono text-[var(--text-secondary)]"
                >
                  {{ perm }}
                </span>
              </div>
            </div>

            <div v-if="selectedDiagnostics?.logs?.length" class="space-y-2">
              <div class="text-[11.5px] font-bold uppercase tracking-wider text-[var(--text-tertiary)]">
                {{ t('desktop.ext.logsTitle') }}
              </div>
              <div class="rounded-xl bg-[var(--dt-glass-card-bg)] border border-[var(--dt-hairline)] p-3 font-mono text-[11.5px] space-y-1 max-h-[240px] overflow-y-auto dt-scroll">
                <div v-for="(log, idx) in selectedDiagnostics.logs.slice(-20)" :key="idx" class="text-[var(--text-secondary)]">
                  <span class="opacity-55 mr-2">[{{ log.level }}]</span>{{ log.message }}
                </div>
              </div>
            </div>
          </div>
        </template>

        <!-- Store Selected Preview -->
        <template v-else-if="activeTab === 'store' && selectedStoreEntry">
          <div class="flex flex-wrap items-center justify-between gap-4 pb-4 border-b border-[var(--dt-hairline)]">
            <div class="flex items-center gap-3.5 min-w-0">
              <span
                class="w-12 h-12 rounded-[14px] flex items-center justify-center text-white shrink-0 shadow-sm"
                :style="pluginVisualSurfaceStyle(resolvePluginVisual(selectedStoreEntry.manifest))"
              >
                <Icon :icon="resolvePluginVisual(selectedStoreEntry.manifest).icon" class="w-6 h-6" />
              </span>
              <div class="min-w-0 flex-1 overflow-hidden">
                <div class="flex items-center gap-2 min-w-0">
                  <h2 class="text-[19px] font-bold text-[var(--text-primary)] m-0 truncate min-w-0">
                    {{ selectedStoreEntry.manifest.name }}
                  </h2>
                  <span
                    class="px-1.5 py-[1px] rounded text-[10px] font-bold shrink-0"
                    :class="selectedStoreEntry.isOfficial ? 'pt-tone-info' : 'pt-tone-warning'"
                  >
                    {{ selectedStoreEntry.isOfficial ? '官方' : '第三方' }}
                  </span>
                  <span class="text-[11.5px] font-mono text-[var(--text-tertiary)] shrink-0">
                    v{{ selectedStoreEntry.manifest.version }}
                  </span>
                </div>
                <p class="text-[12.5px] text-[var(--text-secondary)] mt-0.5 mb-0 truncate">
                  {{ selectedStoreEntry.manifest.author }} · {{ selectedStoreEntry.registryName }}
                </p>
              </div>
            </div>

            <button
              v-if="selectedStoreUpdate"
              type="button"
              class="dt-spring-press h-9 px-4.5 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
              :disabled="plugins.installingId === selectedStoreEntry.manifest.id"
              data-desktop-store-detail-update-btn
              @click="handleUpdateSingle(selectedStoreEntry.manifest.id)"
            >
              <Icon :icon="iconArrowUpCircle" class="w-4 h-4" />
              <span>
                {{
                  plugins.installingId === selectedStoreEntry.manifest.id
                    ? '正在热更新…'
                    : `更新至 v${selectedStoreUpdate.manifest.version}`
                }}
              </span>
            </button>
            <button
              v-else-if="!isInstalledId(selectedStoreEntry.manifest.id)"
              type="button"
              class="dt-spring-press h-9 px-4.5 rounded-lg border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
              @click="
                plugins.requestInstallReview(
                  selectedStoreEntry.manifest,
                  selectedStoreEntry.registryUrl,
                  selectedStoreEntry.registryName,
                )
              "
            >
              <Icon :icon="iconDownload" class="w-4 h-4" />
              <span>{{ t('desktop.ext.install') }}</span>
            </button>
            <span
              v-else
              class="h-9 px-3.5 rounded-lg bg-[var(--dt-glass-pill-bg)] text-[12.5px] font-semibold text-[var(--text-secondary)] inline-flex items-center gap-1.5"
            >
              <Icon :icon="iconCheck" class="w-4 h-4 text-emerald-500" />
              <span>{{ t('desktop.ext.installedBadge') }}</span>
            </span>
          </div>

          <div class="pt-5 space-y-5">
            <p class="text-[14px] leading-relaxed text-[var(--text-primary)] m-0">
              {{ selectedStoreEntry.manifest.description }}
            </p>
            <div class="space-y-2">
              <div class="text-[11.5px] font-bold uppercase tracking-wider text-[var(--text-tertiary)]">
                {{ t('desktop.ext.permissionsTitle') }}
              </div>
              <div class="flex flex-wrap gap-1.5">
                <span
                  v-for="perm in selectedStoreEntry.manifest.permissions"
                  :key="perm"
                  class="px-2.5 py-1 rounded-lg bg-[var(--dt-glass-pill-bg)] text-[11.5px] font-mono text-[var(--text-secondary)]"
                >
                  {{ perm }}
                </span>
              </div>
            </div>
          </div>
        </template>

        <!-- Empty Right Pane -->
        <div
          v-else
          class="h-full flex flex-col items-center justify-center text-center text-[var(--text-tertiary)] gap-2"
        >
          <Icon :icon="iconPuzzle" class="w-9 h-9 opacity-40" />
          <p class="text-[13px] m-0">{{ t('desktop.ext.selectHint') }}</p>
        </div>
      </section>
    </div>
  </div>
</template>
