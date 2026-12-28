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
import iconSettings from '@iconify/icons-tabler/settings';
import { pluginVisualSurfaceStyle, resolvePluginVisual } from '@/services/plugins/pluginUiMeta';
import { echoSystem } from '@/native/echoSystem';
import { isDefaultRegistryEntry, usePluginsStore } from '@/stores/plugins';
import { useSettingsStore } from '@/stores/settings';
import { useUiStore } from '@/stores/ui';
import { useI18n, type I18nKey } from '@/i18n';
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
const batchMode = ref(false);
const selectedBatchIds = ref<string[]>([]);
const batchConfirmUninstall = ref(false);
const batchBusy = ref(false);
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
  titleKey: I18nKey;
}> = [
  { key: 'audio', titleKey: 'desktop.ext.catAudio' },
  { key: 'lyrics', titleKey: 'desktop.ext.catLyrics' },
  { key: 'utility', titleKey: 'desktop.ext.catUtility' },
  { key: 'account', titleKey: 'desktop.ext.catAccount' },
];

function resolveDesktopStoreCategoryGroup(rawCategory?: string): DesktopStoreCategoryGroupKey {
  const key = String(rawCategory || '').trim().toLowerCase();
  if (key === 'audio' || key === 'source') return 'audio';
  if (key === 'lyrics' || key === 'visual' || key === 'ui') return 'lyrics';
  if (key === 'tool' || key === 'utility' || !key) return 'utility';
  if (key === 'account' || key === 'other') return 'account';
  return 'account';
}

const groupedDesktopInstalledSections = computed(() => {
  const buckets: Record<DesktopStoreCategoryGroupKey, typeof visibleInstalled.value> = {
    audio: [],
    lyrics: [],
    utility: [],
    account: [],
  };
  for (const item of visibleInstalled.value) {
    buckets[resolveDesktopStoreCategoryGroup(item.manifest.category)].push(item);
  }
  return DESKTOP_STORE_CATEGORY_GROUPS
    .map((group) => ({
      key: group.key,
      title: t(group.titleKey),
      items: buckets[group.key],
    }))
    .filter((section) => section.items.length > 0);
});

const allDesktopInstalledSelected = computed(
  () => visibleInstalled.value.length > 0 && selectedBatchIds.value.length === visibleInstalled.value.length,
);

function toggleDesktopBatchMode() {
  batchMode.value = !batchMode.value;
  selectedBatchIds.value = [];
  batchConfirmUninstall.value = false;
}

function toggleDesktopBatchSelect(pluginId: string) {
  batchConfirmUninstall.value = false;
  if (selectedBatchIds.value.includes(pluginId)) {
    selectedBatchIds.value = selectedBatchIds.value.filter((id) => id !== pluginId);
  } else {
    selectedBatchIds.value = [...selectedBatchIds.value, pluginId];
  }
}

function toggleDesktopBatchSelectAll() {
  batchConfirmUninstall.value = false;
  if (allDesktopInstalledSelected.value) {
    selectedBatchIds.value = [];
  } else {
    selectedBatchIds.value = visibleInstalled.value.map((p) => p.manifest.id);
  }
}

async function handleDesktopBatchSetEnabled(enabled: boolean) {
  if (!selectedBatchIds.value.length || batchBusy.value) return;
  batchBusy.value = true;
  batchConfirmUninstall.value = false;
  try {
    const count = await plugins.batchSetPluginsEnabled(selectedBatchIds.value, enabled);
    ui.showToast(
      count > 0
        ? t(enabled ? 'desktop.ext.batchEnabledToast' : 'desktop.ext.batchDisabledToast', { count })
        : t('desktop.ext.batchNoChange'),
    );
  } finally {
    batchBusy.value = false;
  }
}

async function handleDesktopBatchExport() {
  if (!selectedBatchIds.value.length || batchBusy.value) return;
  batchBusy.value = true;
  batchConfirmUninstall.value = false;
  try {
    await plugins.exportAllInstalledPlugins([...selectedBatchIds.value]);
  } finally {
    batchBusy.value = false;
  }
}

async function handleDesktopBatchUninstall() {
  if (!selectedBatchIds.value.length || batchBusy.value) return;
  if (!batchConfirmUninstall.value) {
    batchConfirmUninstall.value = true;
    return;
  }
  batchBusy.value = true;
  try {
    const count = await plugins.batchUninstallPlugins(selectedBatchIds.value);
    selectedBatchIds.value = [];
    batchConfirmUninstall.value = false;
    if (!visibleInstalled.value.some((p) => p.manifest.id === selectedPluginId.value)) {
      selectedPluginId.value = visibleInstalled.value[0]?.manifest.id || '';
    }
    if (!visibleInstalled.value.length) batchMode.value = false;
    ui.showToast(t('desktop.ext.batchUninstalledToast', { count }));
  } finally {
    batchBusy.value = false;
  }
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
      title: t(group.titleKey),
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

const visitedTabs = ref<Record<'installed' | 'store', boolean>>({
  installed: activeTab.value === 'installed',
  store: activeTab.value === 'store',
});

watch(
  activeTab,
  (tab) => {
    visitedTabs.value[tab] = true;
    if (tab === 'store') {
      listCollapsed.value = false;
      batchMode.value = false;
      selectedBatchIds.value = [];
      batchConfirmUninstall.value = false;
    }
  },
  { immediate: true },
);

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
    ui.showToast(t('desktop.ext.updatesFoundToast', { count: desktopUpdatesCount.value }), 3200);
  } else {
    ui.showToast(t('desktop.ext.allUpToDateToast'));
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
    ui.showToast(t('desktop.ext.newVersionToast', { version: res.update.manifest.version }), 3200);
  } else {
    ui.showToast(t('desktop.ext.alreadyLatestToast', { version: res.latestVersion || t('desktop.ext.latestFallback') }));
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
    ui.showToast(t('desktop.ext.subscribedToast', { name: saved.name, count: saved.plugins.length }), 3200);
  } catch (err: any) {
    ui.showToast(err?.message || t('playlist.actionFailed'));
  } finally {
    addingRepo.value = false;
  }
}

async function handleRefreshRegistry(url: string) {
  try {
    const saved = await plugins.addOrRefreshRegistry(url);
    ui.showToast(t('desktop.ext.syncedToast', { name: saved.name }));
  } catch (err: any) {
    ui.showToast(err?.message || t('desktop.ext.syncFailed'), 3000);
  }
}

async function handleRemoveRegistry(url: string) {
  if (selectedSourceUrl.value === url) {
    selectedSourceUrl.value = 'all';
  }
  await plugins.removeRegistry(url);
  ui.showToast(t('desktop.ext.registryRemovedToast'));
}

async function handleRestoreDefaultRegistry() {
  try {
    await ensureDesktopRegistryLoaded(plugins);
    ui.showToast(t('desktop.ext.officialRestoredToast'));
  } catch (err: any) {
    ui.showToast(err?.message || t('desktop.ext.restoreOfficialFailed'));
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

          <div class="flex items-center flex-wrap gap-2 min-w-0 max-w-full">
            <button
              v-if="activeTab === 'installed' && visibleInstalled.length > 0"
              type="button"
              class="dt-ghost-btn"
              data-desktop-ext-collapse-btn
              @click="listCollapsed = !listCollapsed"
            >
              <Icon :icon="listCollapsed ? iconMenu2 : iconChevronLeft" class="w-4 h-4" />
              <span>{{ listCollapsed ? t('desktop.ext.expandList') : t('desktop.ext.collapseList') }}</span>
            </button>

            <DesktopSegmentedGlider
              :model-value="activeTab"
              :options="tabOptions"
              @update:model-value="(val) => (activeTab = val as HubTab)"
            />

            <input
              ref="localBundleInputRef"
              type="file"
              accept=".melune,.json,.melune-ext.json,.melune-pack.json,application/json"
              class="hidden"
              @change="handleLocalBundleFileChange"
            />

            <button
              v-if="desktopUpdatesCount > 0"
              type="button"
              class="dt-spring-press h-8.5 px-3.5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
              :disabled="plugins.updatingAll"
              data-desktop-ext-update-all-btn
              @click="handleUpdateAllDesktopPlugins"
            >
              <Icon :icon="iconArrowUpCircle" class="w-4 h-4" :class="{ 'animate-pulse': plugins.updatingAll }" />
              <span>{{ plugins.updatingAll ? t('desktop.ext.hotUpdating') : t('desktop.ext.updateAllCount', { count: desktopUpdatesCount }) }}</span>
            </button>

            <button
              type="button"
              class="dt-ghost-btn"
              :class="addRepoOpen ? '!bg-[var(--dt-selected-row)] !am-accent-text' : ''"
              data-desktop-manage-sources-btn
              @click="addRepoOpen = !addRepoOpen"
            >
              <Icon :icon="iconSettings" class="w-4 h-4" />
              <span>{{ t('desktop.ext.manageSourcesCount', { count: plugins.registries.length }) }}</span>
              <span v-if="plugins.safeMode" class="w-2 h-2 rounded-full bg-amber-500 shrink-0" />
            </button>

            <button type="button" class="dt-ghost-btn" :disabled="plugins.busy" @click="handleRefresh">
              <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': plugins.busy }" />
              <span>{{ t('desktop.ext.refresh') }}</span>
            </button>
          </div>
        </header>

        <!-- Dedicated macOS 26 Tahoe Crystal Modal: 扩展管理与源 -->
        <Teleport to="body">
          <Transition name="lg-modal" appear>
            <div
              v-if="addRepoOpen"
              class="fixed inset-0 z-[105] flex items-center justify-center p-6 lg-scrim"
              data-desktop-plugin-manage-modal
              @click="addRepoOpen = false"
            >
              <div
                class="lg-sheet-panel w-full max-w-[660px] max-h-[82vh] rounded-[24px] flex flex-col overflow-hidden shadow-2xl"
                data-desktop-multi-source-panel
                @click.stop
              >
                <div class="px-6 py-4 border-b border-[var(--dt-hairline)] flex items-center justify-between gap-3 shrink-0">
                  <div>
                    <h2 class="text-[17px] font-bold text-[var(--text-primary)] m-0">{{ t('desktop.ext.manageTitle') }}</h2>
                    <p class="text-[12px] text-[var(--text-secondary)] mt-0.5 mb-0">
                      {{ t('desktop.ext.manageSubtitle') }}
                    </p>
                  </div>
                  <button
                    type="button"
                    class="w-8 h-8 rounded-full border-0 bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] flex items-center justify-center cursor-pointer"
                    @click="addRepoOpen = false"
                  >
                    <Icon :icon="iconX" class="w-4 h-4" />
                  </button>
                </div>

                <div class="flex-1 overflow-y-auto dt-scroll p-6 space-y-5">
                  <!-- Section 1: 订阅扩展源 -->
                  <section class="space-y-3">
                    <div class="flex items-center justify-between">
                      <span class="text-[12px] font-bold uppercase tracking-wider text-[var(--text-secondary)]">
                        {{ t('desktop.ext.subscribedRegistries', { count: plugins.registries.length }) }}
                      </span>
                      <button
                        v-if="!plugins.hasDefaultRegistry"
                        type="button"
                        class="dt-ghost-btn !h-7 !text-[11.5px]"
                        @click="handleRestoreDefaultRegistry"
                      >
                        {{ t('desktop.ext.restoreOfficial') }}
                      </button>
                    </div>

                    <form class="flex items-center gap-2" @submit.prevent="submitAddRegistry">
                      <input
                        v-model="repoUrlInput"
                        type="text"
                        :placeholder="t('desktop.ext.addSourcePlaceholder')"
                        class="flex-1 min-w-0 h-9 px-3.5 rounded-full bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] focus:border-[var(--accent)] text-[12.5px] text-[var(--text-primary)] outline-none"
                        data-desktop-add-source-input
                      />
                      <button
                        type="submit"
                        :disabled="addingRepo || !repoUrlInput.trim()"
                        class="h-9 px-4 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold cursor-pointer disabled:opacity-45 shrink-0"
                        data-desktop-add-source-confirm
                      >
                        {{ addingRepo ? t('desktop.ext.syncing') : t('desktop.ext.addConfirm') }}
                      </button>
                    </form>

                    <div
                      v-if="plugins.registries.length"
                      class="grid grid-cols-1 sm:grid-cols-2 gap-2"
                      data-desktop-registry-list
                    >
                      <div
                        v-for="reg in plugins.registries"
                        :key="reg.url"
                        class="px-3.5 py-2.5 rounded-[14px] bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] flex items-center justify-between gap-2.5"
                      >
                        <div class="min-w-0 flex-1">
                          <div class="flex items-center gap-1.5 min-w-0">
                            <span class="text-[12.5px] font-semibold text-[var(--text-primary)] truncate">{{ reg.name }}</span>
                            <span
                              class="px-1.5 py-[1px] rounded text-[9.5px] font-bold shrink-0"
                              :class="isDefaultRegistryEntry(reg) ? 'pt-tone-info' : 'pt-tone-warning'"
                            >
                              {{ isDefaultRegistryEntry(reg) ? t('desktop.ext.badgeOfficial') : t('desktop.ext.badgeThirdParty') }}
                            </span>
                          </div>
                          <div class="text-[11px] text-[var(--text-tertiary)] truncate">
                            {{ t('desktop.ext.registryPluginCount', { count: reg.plugins.length }) }} · {{ reg.id }}
                          </div>
                        </div>
                        <div class="flex items-center gap-1 shrink-0">
                          <button
                            type="button"
                            class="w-7 h-7 rounded-lg border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] flex items-center justify-center cursor-pointer"
                            :title="t('desktop.ext.refreshRegistry')"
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
                            :title="t('desktop.ext.copySubscribeLink')"
                            @click="plugins.copyShareLink(reg.url)"
                          >
                            <Icon :icon="iconShare" class="w-3.5 h-3.5" />
                          </button>
                          <button
                            v-if="!isDefaultRegistryEntry(reg)"
                            type="button"
                            class="w-7 h-7 rounded-lg border-0 bg-transparent hover:bg-red-500/12 text-red-500 flex items-center justify-center cursor-pointer"
                            :title="t('desktop.ext.removeRegistry')"
                            @click="handleRemoveRegistry(reg.url)"
                          >
                            <Icon :icon="iconTrash" class="w-3.5 h-3.5" />
                          </button>
                        </div>
                      </div>
                    </div>

                    <p class="text-[11px] text-[var(--text-tertiary)] m-0 leading-relaxed" data-third-party-plugin-disclaimer>
                      {{ t('desktop.ext.registryDisclaimer') }}
                    </p>
                  </section>

                  <!-- Section 2: 离线插件包与备份 -->
                  <section class="space-y-2 pt-3 border-t border-[var(--dt-hairline)]">
                    <div class="text-[12px] font-bold uppercase tracking-wider text-[var(--text-secondary)]">
                      {{ t('desktop.ext.offlineBundles') }}
                    </div>
                    <div class="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                      <button
                        type="button"
                        class="p-3 rounded-[14px] bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] border border-[var(--dt-hairline)] flex items-center gap-3 text-left cursor-pointer transition-colors"
                        :disabled="importingBundle"
                        data-desktop-import-local-plugin
                        @click="triggerLocalBundlePick"
                      >
                        <span class="w-9 h-9 rounded-[11px] bg-[var(--accent)]/14 am-accent-text flex items-center justify-center shrink-0">
                          <Icon :icon="iconFileImport" class="w-4.5 h-4.5" />
                        </span>
                        <div class="min-w-0">
                          <div class="text-[13px] font-semibold text-[var(--text-primary)]">
                            {{ importingBundle ? t('desktop.ext.importing') : t('desktop.ext.importLocalBundle') }}
                          </div>
                          <div class="text-[11px] text-[var(--text-secondary)] truncate">
                            {{ t('desktop.ext.importBundleHint') }}
                          </div>
                        </div>
                      </button>

                      <button
                        type="button"
                        class="p-3 rounded-[14px] bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] border border-[var(--dt-hairline)] flex items-center gap-3 text-left cursor-pointer transition-colors disabled:opacity-45"
                        :disabled="exportingAll || !visibleInstalled.length"
                        data-desktop-export-all-plugins
                        @click="handleExportAll"
                      >
                        <span class="w-9 h-9 rounded-[11px] bg-[var(--accent)]/14 am-accent-text flex items-center justify-center shrink-0">
                          <Icon :icon="iconFileExport" class="w-4.5 h-4.5" />
                        </span>
                        <div class="min-w-0">
                          <div class="text-[13px] font-semibold text-[var(--text-primary)]">
                            {{ exportingAll ? t('desktop.ext.exporting') : t('desktop.ext.exportAllCount', { count: visibleInstalled.length }) }}
                          </div>
                          <div class="text-[11px] text-[var(--text-secondary)] truncate">
                            {{ t('desktop.ext.exportAllHint') }}
                          </div>
                        </div>
                      </button>
                    </div>
                  </section>

                  <!-- Section 3: 安全与开发者选项 -->
                  <section class="space-y-2 pt-3 border-t border-[var(--dt-hairline)]">
                    <div class="text-[12px] font-bold uppercase tracking-wider text-[var(--text-secondary)]">
                      {{ t('desktop.ext.securityDevTitle') }}
                    </div>
                    <div class="rounded-[14px] bg-[var(--dt-glass-pill-bg)] border border-[var(--dt-hairline)] divide-y divide-[var(--dt-hairline)]">
                      <div class="px-3.5 py-2.5 flex items-center justify-between gap-3">
                        <div class="flex items-center gap-2.5 min-w-0">
                          <Icon :icon="iconShieldCheck" class="w-4.5 h-4.5 text-amber-500 shrink-0" />
                          <div class="min-w-0">
                            <div class="text-[13px] font-semibold text-[var(--text-primary)]">
                              {{ plugins.safeMode ? t('desktop.ext.safeModeOn') : t('desktop.ext.safeMode') }}
                            </div>
                            <div class="text-[11px] text-[var(--text-secondary)] truncate">
                              {{ t('desktop.ext.safeModeHint') }}
                            </div>
                          </div>
                        </div>
                        <button
                          type="button"
                          class="dt-switch shrink-0"
                          :class="plugins.safeMode ? 'is-on' : ''"
                          @click="plugins.setSafeMode(!plugins.safeMode)"
                        >
                          <span class="dt-switch-thumb" />
                        </button>
                      </div>

                      <div class="px-3.5 py-2.5 flex items-center justify-between gap-3">
                        <div class="min-w-0">
                          <div class="text-[13px] font-semibold text-[var(--text-primary)]">{{ t('desktop.ext.devDocsTitle') }}</div>
                          <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ t('desktop.ext.devDocsSubtitle') }}</div>
                        </div>
                        <button
                          type="button"
                          class="dt-ghost-btn !h-8 !text-[12px] shrink-0"
                          data-desktop-plugin-dev-link
                          @click="openPluginDevGuide"
                        >
                          <Icon :icon="iconExternalLink" class="w-3.5 h-3.5" />
                          <span>{{ t('desktop.ext.viewDocs') }}</span>
                        </button>
                      </div>
                    </div>
                  </section>
                </div>
              </div>
            </div>
          </Transition>
        </Teleport>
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
        <!-- Installed Desktop Extensions (Persistent Lazy v-show — Zero DOM Rebuild Flash!) -->
        <div v-if="visitedTabs.installed" v-show="activeTab === 'installed'" class="space-y-1.5">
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

          <template v-else>
            <div class="flex items-center justify-between gap-2 px-1 pb-2 mb-1 border-b border-[var(--dt-hairline)]">
              <span class="text-[11.5px] font-semibold text-[var(--text-secondary)] tabular-nums">
                {{ t('desktop.ext.installedCount', { count: visibleInstalled.length }) }}
              </span>
              <button
                type="button"
                class="h-6.5 px-2.5 rounded-full text-[11px] font-semibold border-0 cursor-pointer transition-colors"
                :class="
                  batchMode
                    ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
                    : 'bg-[var(--dt-glass-pill-bg)] text-[var(--text-primary)] hover:bg-[var(--dt-hover-row)]'
                "
                data-desktop-plugin-batch-toggle
                @click="toggleDesktopBatchMode"
              >
                {{ batchMode ? t('common.done') : t('desktop.ext.batchManage') }}
              </button>
            </div>

            <div class="space-y-3 pb-16" data-desktop-installed-grouped-list>
              <div
                v-for="group in groupedDesktopInstalledSections"
                :key="`dt-inst-${group.key}`"
                class="space-y-1"
                :data-desktop-installed-category-group="group.key"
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
                  v-for="item in group.items"
                  :key="item.manifest.id"
                  class="p-2.5 rounded-xl flex items-center gap-2.5 cursor-pointer transition-colors"
                  :class="
                    batchMode && selectedBatchIds.includes(item.manifest.id)
                      ? 'bg-[var(--dt-selected-row)]'
                      : selectedPluginId === item.manifest.id && !batchMode
                        ? 'dt-nav-active'
                        : 'hover:bg-[var(--dt-hover-row)]'
                  "
                  data-desktop-ext-item
                  @click="batchMode ? toggleDesktopBatchSelect(item.manifest.id) : (selectedPluginId = item.manifest.id)"
                >
                  <span
                    v-if="batchMode"
                    class="w-4.5 h-4.5 rounded-full flex items-center justify-center shrink-0 transition-colors"
                    :class="
                      selectedBatchIds.includes(item.manifest.id)
                        ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
                        : 'border-[1.5px] border-[var(--text-tertiary)]/55 bg-transparent'
                    "
                  >
                    <Icon v-if="selectedBatchIds.includes(item.manifest.id)" :icon="iconCheck" class="w-3 h-3" />
                  </span>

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
                            ? t('desktop.ext.hotfixBadge')
                            : `v${plugins.getAvailableUpdate(item.manifest.id)?.manifest.version}`
                        }}
                      </span>
                    </div>
                    <div class="text-[11px] text-[var(--text-secondary)] truncate">
                      v{{ item.manifest.version }} · {{ item.manifest.tagline || item.manifest.description }}
                    </div>
                  </div>
                  <template v-if="!batchMode">
                    <button
                      type="button"
                      class="w-7 h-7 rounded-full border-0 flex items-center justify-center cursor-pointer transition-colors shrink-0"
                      :class="
                        settings.isDesktopPluginPinnedToSidebar(item.manifest)
                          ? 'bg-[var(--dt-selected-row)] am-accent-text'
                          : 'bg-transparent text-[var(--text-tertiary)] hover:bg-[var(--dt-hover-row)] hover:text-[var(--text-primary)]'
                      "
                      :title="settings.isDesktopPluginPinnedToSidebar(item.manifest) ? t('desktop.ext.unpinFromSidebar') : t('desktop.ext.pinToSidebar')"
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
                  </template>
                </div>
              </div>
            </div>

            <!-- Sticky Desktop Batch Toolbar -->
            <div
              v-if="batchMode"
              class="sticky bottom-1 z-20 rounded-[16px] lg-surface p-2.5 shadow-xl space-y-2"
              data-desktop-plugin-batch-bar
            >
              <div class="flex items-center justify-between px-1 text-[11.5px]">
                <button
                  type="button"
                  class="font-semibold am-accent-text bg-transparent border-0 p-0 cursor-pointer"
                  data-desktop-plugin-batch-select-all
                  @click="toggleDesktopBatchSelectAll"
                >
                  {{ allDesktopInstalledSelected ? t('desktop.ext.deselectAll') : t('desktop.ext.selectAll') }}
                </button>
                <span class="text-[var(--text-secondary)] font-semibold tabular-nums">
                  {{ t('desktop.ext.selectedCount', { selected: selectedBatchIds.length, total: visibleInstalled.length }) }}
                </span>
              </div>
              <div class="grid grid-cols-4 gap-1">
                <button
                  type="button"
                  class="h-7.5 rounded-full bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] text-[11px] font-semibold border-0 cursor-pointer disabled:opacity-40"
                  :disabled="!selectedBatchIds.length || batchBusy"
                  data-desktop-batch-enable-btn
                  @click="handleDesktopBatchSetEnabled(true)"
                >
                  {{ t('desktop.ext.enable') }}
                </button>
                <button
                  type="button"
                  class="h-7.5 rounded-full bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] text-[11px] font-semibold border-0 cursor-pointer disabled:opacity-40"
                  :disabled="!selectedBatchIds.length || batchBusy"
                  data-desktop-batch-disable-btn
                  @click="handleDesktopBatchSetEnabled(false)"
                >
                  {{ t('desktop.ext.disable') }}
                </button>
                <button
                  type="button"
                  class="h-7.5 rounded-full bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)] text-[11px] font-semibold border-0 cursor-pointer disabled:opacity-40"
                  :disabled="!selectedBatchIds.length || batchBusy"
                  data-desktop-batch-export-btn
                  @click="handleDesktopBatchExport"
                >
                  {{ t('desktop.ext.export') }}
                </button>
                <button
                  type="button"
                  class="h-7.5 rounded-full text-[11px] font-semibold border-0 cursor-pointer disabled:opacity-40"
                  :class="batchConfirmUninstall ? 'bg-red-500 text-white' : 'bg-red-500/14 text-red-500'"
                  :disabled="!selectedBatchIds.length || batchBusy"
                  data-desktop-batch-uninstall-btn
                  @click="handleDesktopBatchUninstall"
                >
                  {{ batchConfirmUninstall ? t('desktop.ext.confirm') : t('desktop.ext.uninstall') }}
                </button>
              </div>
            </div>
          </template>
        </div>

        <!-- Filtered Desktop-Compatible Store (Persistent Lazy v-show — Zero DOM Rebuild Flash!) -->
        <div v-if="visitedTabs.store" v-show="activeTab === 'store'" class="space-y-1.5">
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
              {{ t('desktop.ext.allSources') }}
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
              {{ t('desktop.ext.officialPicks') }}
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
                          ? t('desktop.ext.badgeThirdParty')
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
                    {{ t('desktop.ext.sourceFrom', { name: entry.registryName }) }}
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
                  <span>{{ plugins.installingId === entry.manifest.id ? t('desktop.ext.updating') : t('desktop.ext.updateVersionShort', { version: entry.manifest.version }) }}</span>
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
        </div>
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
                      ? t('desktop.ext.hotUpdating')
                      : selectedInstalledUpdate.isHotfixSameVersion
                        ? t('desktop.ext.applyHotfix')
                        : t('desktop.ext.updateToVersion', { version: selectedInstalledUpdate.manifest.version })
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
                <span>{{ t('desktop.ext.openWorkbench') }}</span>
              </button>
              <button
                type="button"
                class="dt-ghost-btn"
                :class="settings.isDesktopPluginPinnedToSidebar(selectedInstalled.manifest) ? '!bg-[var(--dt-selected-row)] !am-accent-text' : ''"
                @click="settings.toggleDesktopPluginSidebarPin(selectedInstalled.manifest)"
              >
                <Icon :icon="iconPin" class="w-4 h-4" />
                <span>{{ settings.isDesktopPluginPinnedToSidebar(selectedInstalled.manifest) ? t('desktop.ext.pinnedToSidebar') : t('desktop.ext.pinToSidebar') }}</span>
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
                <span>{{ plugins.checkingSinglePluginId === selectedInstalled.manifest.id ? t('desktop.ext.checking') : t('desktop.ext.checkUpdate') }}</span>
              </button>
              <button
                type="button"
                class="dt-ghost-btn"
                :disabled="exportingSingle"
                data-desktop-export-plugin-btn
                @click="handleExportSingle(selectedInstalled.manifest.id)"
              >
                <Icon :icon="iconFileExport" class="w-4 h-4" />
                <span>{{ exportingSingle ? t('desktop.ext.exportingShort') : t('desktop.ext.exportBundle') }}</span>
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
                    {{ selectedStoreEntry.isOfficial ? t('desktop.ext.badgeOfficial') : t('desktop.ext.badgeThirdParty') }}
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
                    ? t('desktop.ext.hotUpdating')
                    : t('desktop.ext.updateToVersion', { version: selectedStoreUpdate.manifest.version })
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
