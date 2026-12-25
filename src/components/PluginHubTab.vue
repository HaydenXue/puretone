<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconTrash from '@iconify/icons-tabler/trash';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconShare from '@iconify/icons-tabler/share-2';
import iconDots from '@iconify/icons-tabler/dots';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';
import iconAlertTriangle from '@iconify/icons-tabler/alert-triangle';
import iconPuzzle from '@iconify/icons-tabler/puzzle';
import iconDownload from '@iconify/icons-tabler/download';
import iconSettings from '@iconify/icons-tabler/settings';
import iconX from '@iconify/icons-tabler/x';
import iconCode from '@iconify/icons-tabler/code';
import iconFileImport from '@iconify/icons-tabler/file-import';
import iconFileExport from '@iconify/icons-tabler/file-export';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconQrcode from '@iconify/icons-tabler/qrcode';
import iconPlus from '@iconify/icons-tabler/plus';
import iconCheck from '@iconify/icons-tabler/check';
import { isDefaultRegistryEntry, usePluginsStore } from '@/stores/plugins';
import SegmentedControl from './SegmentedControl.vue';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { echoSystem } from '@/native/echoSystem';
import { isIosUiMode } from '@/platform/runtime';
import { parseMeluneExtensionDeepLink } from '@/services/plugins/deepLink';
import { PLUGIN_CATEGORIES, pluginVisualSurfaceStyle, resolvePluginVisual } from '@/services/plugins/pluginUiMeta';
import {
  DEFAULT_PLUGIN_REGISTRY_REPO,
  type MelunePanelBadge,
  type MelunePluginCategory,
  type MelunePluginManifest,
} from '@/services/plugins/types';

const props = withDefaults(
  defineProps<{
    visible?: boolean;
  }>(),
  { visible: true },
);

const plugins = usePluginsStore();
const ui = useUiStore();
const { t } = useI18n();

type HubSubTab = 'installed' | 'store';
const activeSubTab = computed<HubSubTab>({
  get: () => plugins.hubSubTab,
  set: (v) => {
    plugins.hubSubTab = v;
  },
});
const selectedCategory = ref<'all' | MelunePluginCategory>('all');
const selectedRegistryUrl = ref<string>('all');
const showMenuPanel = ref(false);
const batchMode = ref(false);
const selectedBatchIds = ref<string[]>([]);
const batchConfirmUninstall = ref(false);
const batchBusy = ref(false);
const sourceInput = ref('');
const adding = ref(false);
const scanningQr = ref(false);
const checkingAll = ref(false);
const localBundleInputRef = ref<HTMLInputElement | null>(null);
const exportingAll = ref(false);
const importingBundle = ref(false);

const hubTabOptions = computed(() => [
  {
    id: 'installed' as HubSubTab,
    label: plugins.installed.length ? `${t('plugins.tabInstalled')} ${plugins.installed.length}` : t('plugins.tabInstalled'),
  },
  { id: 'store' as HubSubTab, label: t('plugins.tabStore') },
]);

const groupedInstalledSections = computed(() => {
  const buckets: Record<StoreCategoryGroupKey, typeof plugins.installed> = {
    audio: [],
    lyrics: [],
    utility: [],
    account: [],
  };
  for (const item of plugins.installed) {
    buckets[resolveStoreCategoryGroup(item.manifest.category)].push(item);
  }
  return STORE_CATEGORY_GROUPS
    .map((group) => ({
      key: group.key,
      title: group.title,
      items: buckets[group.key],
    }))
    .filter((sec) => sec.items.length > 0);
});

const allInstalledSelected = computed(
  () => plugins.installed.length > 0 && selectedBatchIds.value.length === plugins.installed.length,
);

function toggleBatchMode() {
  echoSystem.haptic('selection');
  batchMode.value = !batchMode.value;
  selectedBatchIds.value = [];
  batchConfirmUninstall.value = false;
}

function toggleBatchSelect(pluginId: string) {
  echoSystem.haptic('selection');
  batchConfirmUninstall.value = false;
  if (selectedBatchIds.value.includes(pluginId)) {
    selectedBatchIds.value = selectedBatchIds.value.filter((id) => id !== pluginId);
  } else {
    selectedBatchIds.value = [...selectedBatchIds.value, pluginId];
  }
}

function toggleBatchSelectAll() {
  echoSystem.haptic('selection');
  batchConfirmUninstall.value = false;
  if (allInstalledSelected.value) {
    selectedBatchIds.value = [];
  } else {
    selectedBatchIds.value = plugins.installed.map((p) => p.manifest.id);
  }
}

async function handleBatchSetEnabled(enabled: boolean) {
  if (!selectedBatchIds.value.length || batchBusy.value) return;
  echoSystem.haptic('light');
  batchBusy.value = true;
  batchConfirmUninstall.value = false;
  try {
    const count = await plugins.batchSetPluginsEnabled(selectedBatchIds.value, enabled);
    ui.showToast(count > 0 ? `已${enabled ? '启用' : '停用'} ${count} 款插件` : '所选插件已是目标状态');
  } finally {
    batchBusy.value = false;
  }
}

async function handleBatchExport() {
  if (!selectedBatchIds.value.length || batchBusy.value) return;
  echoSystem.haptic('light');
  batchBusy.value = true;
  batchConfirmUninstall.value = false;
  try {
    await plugins.exportAllInstalledPlugins([...selectedBatchIds.value]);
  } finally {
    batchBusy.value = false;
  }
}

async function handleBatchUninstall() {
  if (!selectedBatchIds.value.length || batchBusy.value) return;
  if (!batchConfirmUninstall.value) {
    echoSystem.haptic('medium');
    batchConfirmUninstall.value = true;
    return;
  }
  echoSystem.haptic('medium');
  batchBusy.value = true;
  try {
    const count = await plugins.batchUninstallPlugins(selectedBatchIds.value);
    selectedBatchIds.value = [];
    batchConfirmUninstall.value = false;
    if (plugins.installed.length === 0) batchMode.value = false;
    ui.showToast(`已卸载 ${count} 款插件`);
  } finally {
    batchBusy.value = false;
  }
}

async function handleScanSourceQr() {
  if (scanningQr.value) return;
  echoSystem.haptic('light');
  scanningQr.value = true;
  try {
    const res = await echoSystem.scanQrCode();
    if (res.cancelled || !res.content) return;
    const raw = String(res.content).trim();
    if (parseMeluneExtensionDeepLink(raw)) {
      const ok = await plugins.handleDeepLinkUri(raw);
      if (ok) showMenuPanel.value = false;
      return;
    }
    const saved = await plugins.addOrRefreshRegistry(raw);
    echoSystem.haptic('success');
    ui.showToast(`扫码导入扩展源「${saved.name}」（${saved.plugins.length} 款）`, 3200);
    activeSubTab.value = 'store';
    selectedRegistryUrl.value = saved.url;
    showMenuPanel.value = false;
  } catch (err: any) {
    ui.showToast(err?.message || '二维码不是有效的弥音扩展源链接', 3200);
  } finally {
    scanningQr.value = false;
  }
}

function openLanQuickTransfer() {
  echoSystem.haptic('light');
  ui.lanTransferModalOpen = true;
}

function triggerLocalBundlePick() {
  echoSystem.haptic('light');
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
      activeSubTab.value = 'installed';
      showMenuPanel.value = false;
    }
  } finally {
    importingBundle.value = false;
    if (input) input.value = '';
  }
}

interface StoreItem {
  manifest: MelunePluginManifest;
  registryUrl: string;
  registryName: string;
  isOfficial: boolean;
}

type StoreCategoryGroupKey = 'audio' | 'lyrics' | 'utility' | 'account';

interface StoreCategorySection {
  key: string;
  title: string;
  showHeader: boolean;
  items: StoreItem[];
}

const STORE_CATEGORY_GROUPS: ReadonlyArray<{
  key: StoreCategoryGroupKey;
  title: string;
}> = [
  { key: 'audio', title: '音源引擎' },
  { key: 'lyrics', title: '歌词与视觉' },
  { key: 'utility', title: '听歌工具' },
  { key: 'account', title: '账号与服务' },
];

function resolveStoreCategoryGroup(rawCategory?: string): StoreCategoryGroupKey {
  const key = String(rawCategory || '').trim().toLowerCase();
  if (key === 'audio' || key === 'source') return 'audio';
  if (key === 'lyrics' || key === 'visual' || key === 'ui') return 'lyrics';
  if (key === 'tool' || key === 'utility' || !key) return 'utility';
  if (key === 'account' || key === 'other') return 'account';
  return 'account';
}

const isIosPlatform = computed(() => isIosUiMode());
const thirdPartyRegistries = computed(() => plugins.registries.filter((r) => !isDefaultRegistryEntry(r)));

const allStoreItems = computed<StoreItem[]>(() => {
  const seen = new Map<string, StoreItem>();
  const filterUrl = selectedRegistryUrl.value;
  for (const reg of plugins.registries) {
    const official = isDefaultRegistryEntry(reg);
    if (filterUrl === 'official') {
      if (!official) continue;
    } else if (filterUrl !== 'all' && reg.url !== filterUrl) {
      continue;
    }
    for (const plg of reg.plugins) {
      if (isIosPlatform.value && Array.isArray(plg.platforms) && plg.platforms.length > 0 && !plg.platforms.includes('ios')) {
        continue;
      }
      if ((filterUrl !== 'all' && filterUrl !== 'official') || !seen.has(plg.id)) {
        seen.set(`${reg.url}::${plg.id}`, {
          manifest: plg,
          registryUrl: reg.url,
          registryName: reg.name,
          isOfficial: official,
        });
      }
    }
  }
  if (filterUrl === 'all' || filterUrl === 'official') {
    const dedup = new Map<string, StoreItem>();
    for (const item of seen.values()) {
      if (!dedup.has(item.manifest.id)) dedup.set(item.manifest.id, item);
    }
    return Array.from(dedup.values());
  }
  return Array.from(seen.values());
});

const featuredCatalog = computed<StoreItem[]>(() => {
  const explicit = allStoreItems.value.filter((item) => item.manifest.featured);
  return explicit.length ? explicit : allStoreItems.value.slice(0, 3);
});

const storeCatalog = computed<StoreItem[]>(() => {
  if (selectedCategory.value === 'all') return allStoreItems.value;
  const targetGroup = resolveStoreCategoryGroup(selectedCategory.value);
  return allStoreItems.value.filter(
    (item) => resolveStoreCategoryGroup(item.manifest.category) === targetGroup,
  );
});

const groupedStoreSections = computed<StoreCategorySection[]>(() => {
  const buckets: Record<StoreCategoryGroupKey, StoreItem[]> = {
    audio: [],
    lyrics: [],
    utility: [],
    account: [],
  };
  for (const item of storeCatalog.value) {
    buckets[resolveStoreCategoryGroup(item.manifest.category)].push(item);
  }
  return STORE_CATEGORY_GROUPS
    .map((group) => ({
      key: group.key,
      title: group.title,
      showHeader: true,
      items: buckets[group.key],
    }))
    .filter((section) => section.items.length > 0);
});

const displayStoreSections = computed<StoreCategorySection[]>(() => {
  if (selectedCategory.value === 'all') return groupedStoreSections.value;
  if (!storeCatalog.value.length) return [];
  return [
    {
      key: selectedCategory.value,
      title: '',
      showHeader: false,
      items: storeCatalog.value,
    },
  ];
});

function syncInitialTab() {
  if (!plugins.installed.length && activeSubTab.value === 'installed') {
    activeSubTab.value = 'store';
  }
}

watch(
  () => props.visible,
  (isVis) => {
    if (isVis) {
      syncInitialTab();
      void plugins.syncRegistriesIfStale();
    }
  },
);

onMounted(() => {
  if (props.visible) {
    syncInitialTab();
    void plugins.syncRegistriesIfStale();
  }
});

function switchSubTab(next: HubSubTab) {
  if (activeSubTab.value === next) return;
  echoSystem.haptic('selection');
  activeSubTab.value = next;
  if (next === 'store') {
    batchMode.value = false;
    selectedBatchIds.value = [];
    batchConfirmUninstall.value = false;
    void plugins.syncRegistriesIfStale();
  }
}

async function handleExportAllBundles() {
  if (exportingAll.value || !plugins.installed.length) return;
  echoSystem.haptic('light');
  exportingAll.value = true;
  try {
    await plugins.exportAllInstalledPlugins();
  } finally {
    exportingAll.value = false;
  }
}

async function handleCheckAllUpdates() {
  if (checkingAll.value) return;
  echoSystem.haptic('light');
  checkingAll.value = true;
  try {
    const res = await plugins.refreshAllRegistries();
    if (res.updatesCount > 0) {
      ui.showToast(`发现 ${res.updatesCount} 款插件可独立热更新`);
    } else if (res.syncedCount > 0) {
      ui.showToast('全部插件已是最新版本');
    } else {
      ui.showToast('暂无可同步的扩展源');
    }
  } finally {
    checkingAll.value = false;
  }
}

async function handleUpdateAll() {
  echoSystem.haptic('light');
  await plugins.updateAllAvailablePlugins();
}

async function handleImportSource() {
  const raw = sourceInput.value.trim();
  if (!raw || adding.value) return;
  echoSystem.haptic('light');
  adding.value = true;
  try {
    if (parseMeluneExtensionDeepLink(raw)) {
      const ok = await plugins.handleDeepLinkUri(raw);
      if (ok) {
        sourceInput.value = '';
        showMenuPanel.value = false;
      }
      return;
    }
    const saved = await plugins.addOrRefreshRegistry(raw);
    sourceInput.value = '';
    echoSystem.haptic('success');
    ui.showToast(`已导入源「${saved.name}」（${saved.plugins.length} 款）`);
    activeSubTab.value = 'store';
  } catch (err: any) {
    ui.showToast(err?.message || '导入插件源失败', 3200);
  } finally {
    adding.value = false;
  }
}

async function handleRestoreDefault() {
  echoSystem.haptic('light');
  try {
    const saved = await plugins.restoreDefaultRegistry();
    echoSystem.haptic('success');
    ui.showToast(`已恢复官方精选源（${saved.plugins.length} 款）`);
    activeSubTab.value = 'store';
  } catch (err: any) {
    ui.showToast(err?.message || '恢复官方源失败', 3000);
  }
}

async function handleRefreshRegistry(url: string) {
  echoSystem.haptic('light');
  try {
    const saved = await plugins.addOrRefreshRegistry(url);
    ui.showToast(`已同步「${saved.name}」`);
  } catch (err: any) {
    ui.showToast(err?.message || '同步失败', 3000);
  }
}

function handleStoreAction(item: StoreItem) {
  echoSystem.haptic('light');
  const local = plugins.getInstalledPlugin(item.manifest.id);
  const update = plugins.getAvailableUpdate(item.manifest.id);
  if (local && !update) {
    plugins.openPluginDetail(local.manifest.id);
    return;
  }
  plugins.requestInstallReview(item.manifest, item.registryUrl, item.registryName);
}

function handleQuickUpdate(pluginId: string) {
  echoSystem.haptic('light');
  const up = plugins.getAvailableUpdate(pluginId);
  if (up) {
    plugins.requestInstallReview(up.manifest, up.registryUrl, up.registryName);
  }
}

function badgeClass(tone?: MelunePanelBadge['tone']): string {
  if (tone === 'success') return 'pt-tone-success';
  if (tone === 'warning') return 'pt-tone-warning';
  if (tone === 'accent') return 'bg-[var(--bg-subtle)] am-accent-text';
  return 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]';
}

function openPluginDevGuide() {
  echoSystem.haptic('light');
  void echoSystem.openExternalUrl('https://github.com/HaydenXue/melune-plugins#readme');
}

function fallbackSubtitle(id: string, enabled: boolean): string {
  if (plugins.safeMode) return t('plugins.pausedSafeMode');
  if (!enabled) return t('plugins.disabledState');
  const st = plugins.getStatus(id);
  if (st.lastError) return st.lastError;
  if (st.hasPanel) return t('plugins.tapToOpenPanel');
  return t('plugins.activeBackground');
}
</script>

<template>
  <div class="space-y-4" data-plugin-hub>
    <!-- Ultra-Clean App Store Top Bar (Draggable Liquid Glass Pill) -->
    <div class="flex items-center gap-2">
      <SegmentedControl
        :model-value="activeSubTab"
        :options="hubTabOptions"
        variant="pill"
        size="md"
        class="flex-1 min-w-0"
        data-plugin-hub-tab-control
        @update:model-value="(v) => switchSubTab(v as HubSubTab)"
      />

      <button
        type="button"
        class="w-10 h-10 rounded-full bg-[var(--bg-card)] shadow-xs border-0 flex items-center justify-center text-[var(--text-primary)] relative shrink-0 am-tap"
        :disabled="checkingAll || plugins.defaultLoading"
        :aria-label="t('plugins.checkUpdates')"
        @click="handleCheckAllUpdates"
      >
        <Icon
          :icon="iconRefresh"
          class="w-4.5 h-4.5"
          :class="{ 'animate-spin': checkingAll || plugins.defaultLoading }"
        />
        <span
          v-if="plugins.availableUpdatesCount > 0"
          class="absolute top-1.5 right-1.5 w-2 h-2 rounded-full bg-[#ff3b30]"
        />
      </button>

      <button
        type="button"
        class="w-10 h-10 rounded-full shadow-xs border-0 flex items-center justify-center shrink-0 am-tap"
        :class="
          showMenuPanel
            ? 'am-accent-bg text-[var(--accent-fg)]'
            : 'bg-[var(--bg-card)] text-[var(--text-primary)]'
        "
        :aria-label="t('plugins.hubSettings')"
        data-plugin-hub-settings-btn
        @click="echoSystem.haptic('selection'); showMenuPanel = !showMenuPanel"
      >
        <Icon :icon="showMenuPanel ? iconX : iconSettings" class="w-4.5 h-4.5" />
      </button>
    </div>

    <!-- Safe Mode Warning Banner (only when active) -->
    <div
      v-if="plugins.safeMode"
      class="rounded-[18px] bg-[#ff9500]/12 px-3.5 py-2.5 flex items-center justify-between gap-2.5"
    >
      <div class="flex items-center gap-2 min-w-0 text-[12.5px] font-medium text-[var(--tone-warning-fg)]">
        <Icon :icon="iconShieldCheck" class="w-4 h-4 shrink-0" />
        <span class="truncate">{{ t('plugins.safeModeActiveBanner') }}</span>
      </div>
      <button
        type="button"
        class="h-7 px-3 rounded-full bg-[#ff9500] text-white text-[11.5px] font-semibold border-0 shrink-0 am-tap"
        @click="echoSystem.haptic('selection'); plugins.setSafeMode(false)"
      >
        {{ t('plugins.exitSafeMode') }}
      </button>
    </div>

    <!-- Dedicated iOS 26 Adaptive Crystal Bottom Sheet: 扩展管理与源 (3 Clean Grouped Cards) -->
    <Teleport to="body">
      <Transition name="lg-modal" appear>
        <div
          v-if="showMenuPanel"
          class="fixed inset-0 z-[94] flex flex-col justify-end lg-scrim"
          data-plugin-manage-sheet
          @click="showMenuPanel = false"
        >
          <div class="lg-sheet-slide" @click.stop>
            <div
              class="lg-sheet-panel lg-sheet-wide w-full h-[82vh] max-h-[82vh] rounded-t-[28px] shadow-2xl flex flex-col overflow-hidden"
              data-plugin-sources-panel
            >
              <div class="pt-2.5 pb-1 flex justify-center shrink-0">
                <div class="w-11 h-1.5 rounded-full bg-[var(--text-tertiary)]/55" />
              </div>

              <div class="flex items-center justify-between px-5 pt-0.5 pb-3 am-hairline-b shrink-0">
                <div>
                  <h3 class="text-[18px] font-bold tracking-tight text-[var(--text-primary)] m-0">
                    扩展管理与源
                  </h3>
                  <p class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 mb-0">
                    管理订阅源、离线包备份与安全选项
                  </p>
                </div>
                <button
                  type="button"
                  class="w-8.5 h-8.5 rounded-full bg-[var(--bg-subtle)] border-0 flex items-center justify-center text-[var(--text-secondary)] am-tap shrink-0"
                  :aria-label="t('common.close')"
                  @click="showMenuPanel = false"
                >
                  <Icon :icon="iconX" class="w-4.5 h-4.5" />
                </button>
              </div>

              <div class="flex-1 min-h-0 overflow-y-auto am-scroll px-4 pt-4 pb-[calc(max(var(--safe-bottom),var(--ime-height))+24px)] space-y-4">
                <!-- Card 1: 已订阅扩展源 -->
                <section class="space-y-1.5" data-multi-source-manager>
                  <div class="flex items-center justify-between px-2">
                    <span class="text-[12px] font-bold tracking-wide text-[var(--text-secondary)]">
                      {{ t('plugins.manageSources') }} ({{ plugins.registries.length }})
                    </span>
                    <button
                      type="button"
                      class="h-7 px-2.5 rounded-full bg-[var(--bg-card)] text-[var(--text-primary)] text-[11px] font-semibold border-0 inline-flex items-center gap-1 shadow-2xs am-tap"
                      :disabled="scanningQr"
                      data-scan-source-qr-btn
                      @click="handleScanSourceQr"
                    >
                      <Icon :icon="iconQrcode" class="w-3.5 h-3.5 am-accent-text" />
                      <span>{{ scanningQr ? '识别中…' : '扫码添源' }}</span>
                    </button>
                  </div>

                  <div class="rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] p-3.5 shadow-xs space-y-3">
                    <div class="flex items-center gap-2">
                      <input
                        v-model="sourceInput"
                        type="text"
                        :placeholder="t('plugins.sourcePlaceholder')"
                        class="flex-1 min-w-0 h-9.5 rounded-full bg-[var(--bg-subtle)] px-3.5 text-[12.5px] text-[var(--text-primary)] border-0 outline-none"
                        data-mobile-add-source-input
                        @keydown.enter="handleImportSource"
                      />
                      <button
                        type="button"
                        class="h-9.5 px-3.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12.5px] font-semibold border-0 shrink-0 am-tap"
                        :disabled="adding || !sourceInput.trim()"
                        data-mobile-add-source-submit
                        @click="handleImportSource"
                      >
                        {{ adding ? '…' : t('plugins.addSource') }}
                      </button>
                    </div>

                    <div
                      v-if="plugins.registries.length"
                      class="rounded-[16px] bg-[var(--bg-subtle)]/55 divide-y divide-[var(--hairline)] overflow-hidden"
                    >
                      <div
                        v-for="reg in plugins.registries"
                        :key="reg.url"
                        class="px-3.5 py-2.5 flex items-center justify-between gap-2"
                      >
                        <div class="min-w-0 flex-1">
                          <div class="flex items-center gap-1.5 min-w-0">
                            <span class="text-[13px] font-semibold text-[var(--text-primary)] truncate">{{ reg.name }}</span>
                            <span
                              class="px-1.5 py-0.5 rounded-full text-[9.5px] font-bold shrink-0"
                              :class="isDefaultRegistryEntry(reg) ? 'pt-tone-info' : 'pt-tone-warning'"
                            >
                              {{ isDefaultRegistryEntry(reg) ? '官方' : '第三方' }}
                            </span>
                          </div>
                          <div class="text-[11px] text-[var(--text-tertiary)] truncate">
                            {{ reg.plugins.length }} 款 · {{ reg.id }}
                          </div>
                        </div>
                        <div class="flex items-center gap-1 shrink-0">
                          <button
                            type="button"
                            class="w-8 h-8 rounded-full bg-[var(--bg-card)] border-0 flex items-center justify-center text-[var(--text-primary)] am-tap"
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
                            class="w-8 h-8 rounded-full bg-[var(--bg-card)] border-0 flex items-center justify-center text-[var(--text-secondary)] am-tap"
                            @click="plugins.copyShareLink(reg.url)"
                          >
                            <Icon :icon="iconShare" class="w-3.5 h-3.5" />
                          </button>
                          <button
                            type="button"
                            class="w-8 h-8 rounded-full bg-[var(--bg-card)] border-0 flex items-center justify-center text-[#ff3b30] am-tap"
                            @click="echoSystem.haptic('light'); plugins.removeRegistry(reg.url)"
                          >
                            <Icon :icon="iconTrash" class="w-3.5 h-3.5" />
                          </button>
                        </div>
                      </div>
                    </div>

                    <button
                      v-if="!plugins.hasDefaultRegistry"
                      type="button"
                      class="w-full h-9.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12.5px] font-semibold border-0 inline-flex items-center justify-center gap-1.5 am-tap"
                      @click="handleRestoreDefault"
                    >
                      <Icon :icon="iconDownload" class="w-4 h-4 am-accent-text" />
                      <span>{{ t('plugins.restoreDefaultSource') }} ({{ DEFAULT_PLUGIN_REGISTRY_REPO }})</span>
                    </button>

                    <p class="text-[11px] text-[var(--text-tertiary)] leading-relaxed m-0" data-third-party-plugin-disclaimer>
                      免责声明：弥音仅提供开放协议与沙箱运行环境，第三方插件及外部扩展源均由对应开发者独立维护，与弥音及作者无关，请仅添加可信源。
                    </p>
                  </div>
                </section>

                <!-- Card 2: 本地离线包与扫码传输 -->
                <section class="space-y-1.5">
                  <div class="px-2 text-[12px] font-bold tracking-wide text-[var(--text-secondary)]">
                    本地离线包与扫码传输
                  </div>
                  <div class="rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] divide-y divide-[var(--hairline)] shadow-xs overflow-hidden">
                    <div class="px-4 py-3 flex items-center justify-between gap-3">
                      <div class="flex items-center gap-2.5 min-w-0">
                        <div class="w-8 h-8 rounded-xl bg-[var(--bg-subtle)] flex items-center justify-center am-accent-text shrink-0">
                          <Icon :icon="iconFileImport" class="w-4.5 h-4.5" />
                        </div>
                        <div class="min-w-0">
                          <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">导入本地插件包</div>
                          <div class="text-[11px] text-[var(--text-secondary)] leading-snug">支持 .melune 单包/合集与兼容 .json</div>
                        </div>
                      </div>
                      <input
                        ref="localBundleInputRef"
                        type="file"
                        class="hidden"
                        @change="handleLocalBundleFileChange"
                      />
                      <button
                        type="button"
                        class="h-8.5 px-3.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 shrink-0 am-tap"
                        :disabled="importingBundle"
                        data-mobile-import-local-plugin
                        @click="triggerLocalBundlePick"
                      >
                        {{ importingBundle ? '导入中…' : '选择文件' }}
                      </button>
                    </div>

                    <div class="px-4 py-3 flex items-center justify-between gap-3">
                      <div class="flex items-center gap-2.5 min-w-0">
                        <div class="w-8 h-8 rounded-xl bg-[var(--bg-subtle)] flex items-center justify-center am-accent-text shrink-0">
                          <Icon :icon="iconQrcode" class="w-4.5 h-4.5" />
                        </div>
                        <div class="min-w-0">
                          <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">手机扫码传源 / 传文件</div>
                          <div class="text-[11px] text-[var(--text-secondary)] leading-snug">同 Wi-Fi 零输入直传扩展源或 .melune 包</div>
                        </div>
                      </div>
                      <button
                        type="button"
                        class="h-8.5 px-3.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 shrink-0 am-tap"
                        data-open-lan-transfer-btn
                        @click="showMenuPanel = false; openLanQuickTransfer()"
                      >
                        弹出二维码
                      </button>
                    </div>

                    <div v-if="plugins.installed.length > 0" class="px-4 py-3 flex items-center justify-between gap-3">
                      <div class="flex items-center gap-2.5 min-w-0">
                        <div class="w-8 h-8 rounded-xl bg-[var(--bg-subtle)] flex items-center justify-center am-accent-text shrink-0">
                          <Icon :icon="iconFileExport" class="w-4.5 h-4.5" />
                        </div>
                        <div class="min-w-0">
                          <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">备份全部已装插件</div>
                          <div class="text-[11px] text-[var(--text-secondary)] leading-snug">打包导出 {{ plugins.installed.length }} 款扩展 (.melune)</div>
                        </div>
                      </div>
                      <button
                        type="button"
                        class="h-8.5 px-3.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 shrink-0 am-tap"
                        :disabled="exportingAll"
                        data-mobile-export-all-plugins
                        @click="handleExportAllBundles"
                      >
                        {{ exportingAll ? '导出中…' : '导出备份' }}
                      </button>
                    </div>
                  </div>
                </section>

                <!-- Card 3: 开发者与安全选项 -->
                <section class="space-y-1.5">
                  <div class="px-2 text-[12px] font-bold tracking-wide text-[var(--text-secondary)]">
                    开发者与安全选项
                  </div>
                  <div class="rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] divide-y divide-[var(--hairline)] shadow-xs overflow-hidden">
                    <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer" data-dev-mode-toggle>
                      <div class="flex items-center gap-2.5 min-w-0">
                        <div class="w-8 h-8 rounded-xl bg-[var(--bg-subtle)] flex items-center justify-center am-accent-text shrink-0">
                          <Icon :icon="iconCode" class="w-4.5 h-4.5" />
                        </div>
                        <div class="min-w-0">
                          <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">{{ t('plugins.devMode') }}</div>
                          <div class="text-[11px] text-[var(--text-secondary)] leading-snug">{{ t('plugins.devModeSub') }}</div>
                        </div>
                      </div>
                      <input
                        :checked="plugins.developerMode"
                        type="checkbox"
                        class="ios-switch shrink-0"
                        @change="echoSystem.haptic('selection'); plugins.setDeveloperMode(!plugins.developerMode)"
                      />
                    </label>

                    <label class="px-4 py-3 flex items-center justify-between gap-3 cursor-pointer">
                      <div class="flex items-center gap-2.5 min-w-0">
                        <div class="w-8 h-8 rounded-xl bg-[var(--bg-subtle)] flex items-center justify-center text-[#ff9500] shrink-0">
                          <Icon :icon="iconShieldCheck" class="w-4.5 h-4.5" />
                        </div>
                        <div class="min-w-0">
                          <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">{{ t('plugins.safeMode') }}</div>
                          <div class="text-[11px] text-[var(--text-secondary)] leading-snug">{{ t('plugins.safeModeSub') }}</div>
                        </div>
                      </div>
                      <input
                        :checked="plugins.safeMode"
                        type="checkbox"
                        class="ios-switch shrink-0"
                        @change="echoSystem.haptic('selection'); plugins.setSafeMode(!plugins.safeMode)"
                      />
                    </label>

                    <div class="px-4 py-3 flex items-center justify-between gap-3">
                      <div class="flex items-center gap-2.5 min-w-0">
                        <div class="w-8 h-8 rounded-xl bg-[var(--bg-subtle)] flex items-center justify-center am-accent-text shrink-0">
                          <Icon :icon="iconSparkles" class="w-4.5 h-4.5" />
                        </div>
                        <div class="min-w-0">
                          <div class="text-[13.5px] font-semibold text-[var(--text-primary)]">开发插件</div>
                          <div class="text-[11px] text-[var(--text-secondary)] leading-snug">查看 melune-ext/v1 协议与起手模板</div>
                        </div>
                      </div>
                      <button
                        type="button"
                        class="h-8.5 px-3.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 shrink-0 am-tap"
                        data-mobile-plugin-dev-link
                        @click="openPluginDevGuide"
                      >
                        查看文档
                      </button>
                    </div>
                  </div>
                </section>
              </div>
            </div>
          </div>
        </div>
      </Transition>
    </Teleport>

    <!-- ==================== TAB A: 已安装 ==================== -->
    <template v-if="activeSubTab === 'installed'">
      <!-- Independent OTA Batch Update Banner -->
      <div
        v-if="plugins.availableUpdatesCount > 0"
        class="rounded-[20px] bg-[var(--bg-card)] px-4 py-3 shadow-xs flex items-center justify-between gap-3"
      >
        <div class="min-w-0">
          <div class="text-[13.5px] font-bold text-[var(--text-primary)]">
            发现 {{ plugins.availableUpdatesCount }} 款插件可独立更新
          </div>
          <div class="text-[11.5px] text-[var(--text-secondary)] truncate">
            无需更新弥音软件，数据 100% 无损保留
          </div>
        </div>
        <button
          type="button"
          class="h-8.5 px-3.5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12.5px] font-semibold border-0 shrink-0 inline-flex items-center gap-1 am-tap"
          :disabled="plugins.updatingAll"
          @click="handleUpdateAll"
        >
          <Icon v-if="plugins.updatingAll" :icon="iconRefresh" class="w-3.5 h-3.5 animate-spin" />
          <span>{{ plugins.updatingAll ? '更新中…' : t('plugins.updateAllBtn') }}</span>
        </button>
      </div>

      <section v-if="plugins.installed.length" class="space-y-3.5">
        <!-- Installed Summary + Batch Multi-Select Toggle -->
        <div class="flex items-center justify-between gap-2 px-1">
          <span class="text-[12px] font-semibold text-[var(--text-secondary)] tabular-nums">
            已安装 {{ plugins.installed.length }} 款 · 运行中 {{ plugins.enabledCount }} 款
          </span>
          <button
            type="button"
            class="h-7.5 px-3 rounded-full text-[12px] font-semibold border-0 am-tap"
            :class="
              batchMode
                ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs'
                : 'bg-[var(--bg-card)] text-[var(--text-primary)] shadow-2xs'
            "
            data-mobile-plugin-batch-toggle
            @click="toggleBatchMode"
          >
            {{ batchMode ? '完成' : '批量管理' }}
          </button>
        </div>

        <!-- Unified 4-Category Grouped Installed Cards -->
        <div
          v-for="section in groupedInstalledSections"
          :key="`inst-${section.key}`"
          class="space-y-1.5"
          :data-installed-category-group="section.key"
        >
          <div class="flex items-center justify-between gap-2 px-2">
            <span class="text-[12px] font-semibold tracking-wide text-[var(--text-secondary)]">
              {{ section.title }}
            </span>
            <span class="text-[11px] font-medium text-[var(--text-tertiary)] tabular-nums">
              {{ section.items.length }}
            </span>
          </div>

          <div class="rounded-[22px] bg-[var(--bg-card)] border border-[var(--hairline)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs">
            <div
              v-for="item in section.items"
              :key="item.manifest.id"
              class="px-3.5 py-3 flex items-center gap-3 cursor-pointer active:bg-[var(--bg-subtle)]/45 transition-colors"
              @click="
                batchMode
                  ? toggleBatchSelect(item.manifest.id)
                  : (echoSystem.haptic('light'), plugins.openPlugin(item.manifest.id))
              "
            >
              <!-- Batch Selection Check Circle -->
              <span
                v-if="batchMode"
                class="w-5.5 h-5.5 rounded-full flex items-center justify-center shrink-0 transition-colors"
                :class="
                  selectedBatchIds.includes(item.manifest.id)
                    ? 'am-accent-bg text-[var(--accent-fg)]'
                    : 'border-2 border-[var(--text-tertiary)]/55 bg-transparent'
                "
              >
                <Icon v-if="selectedBatchIds.includes(item.manifest.id)" :icon="iconCheck" class="w-3.5 h-3.5" />
              </span>

              <!-- Unified Gradient Icon -->
              <div
                class="w-11 h-11 rounded-[14px] flex items-center justify-center text-white shadow-xs shrink-0"
                :style="pluginVisualSurfaceStyle(resolvePluginVisual(item.manifest))"
              >
                <Icon :icon="resolvePluginVisual(item.manifest).icon" class="w-5.5 h-5.5" />
              </div>

              <!-- Spacious 2-Row Info -->
              <div class="min-w-0 flex-1 overflow-hidden">
                <div class="flex items-center gap-1.5 min-w-0">
                  <span class="text-[15px] font-semibold text-[var(--text-primary)] truncate min-w-0">
                    {{ item.manifest.name }}
                  </span>
                  <span
                    v-if="plugins.developerMode"
                    class="text-[11px] text-[var(--text-tertiary)] shrink-0 tabular-nums"
                  >
                    v{{ item.manifest.version }}
                  </span>
                </div>

                <div class="mt-1 flex items-center gap-1.5 min-w-0">
                  <span
                    v-if="plugins.getStatus(item.manifest.id).lastError"
                    class="text-[12px] text-[#d93025] truncate inline-flex items-center gap-1"
                  >
                    <Icon :icon="iconAlertTriangle" class="w-3.5 h-3.5 shrink-0" />
                    <span class="truncate">{{ plugins.getStatus(item.manifest.id).lastError }}</span>
                  </span>
                  <span
                    v-else-if="item.enabled && !plugins.safeMode && plugins.getBadge(item.manifest.id)"
                    class="px-2 py-0.5 rounded-full text-[11px] font-semibold truncate max-w-full"
                    :class="badgeClass(plugins.getBadge(item.manifest.id)?.tone)"
                  >
                    {{ plugins.getBadge(item.manifest.id)?.text }}
                  </span>
                  <span v-else class="text-[12px] text-[var(--text-secondary)] truncate">
                    {{ fallbackSubtitle(item.manifest.id, item.enabled) }}
                  </span>
                </div>
              </div>

              <!-- Simplified Right Controls (hidden in batch mode) -->
              <div v-if="!batchMode" class="flex items-center gap-2 shrink-0" @click.stop>
                <button
                  v-if="plugins.getAvailableUpdate(item.manifest.id)"
                  type="button"
                  class="h-8 px-3 rounded-full am-accent-bg text-[var(--accent-fg)] text-[12px] font-semibold border-0 am-tap"
                  @click="handleQuickUpdate(item.manifest.id)"
                >
                  {{ t('plugins.btnUpdate') }}
                </button>
                <input
                  v-else
                  :checked="item.enabled && !plugins.safeMode"
                  :disabled="plugins.safeMode"
                  type="checkbox"
                  class="ios-switch"
                  @change="echoSystem.haptic('selection'); plugins.togglePluginEnabled(item.manifest.id)"
                />
                <button
                  type="button"
                  class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] border-0 inline-flex items-center justify-center shrink-0 am-tap"
                  aria-label="管理插件"
                  data-plugin-hub-manage-btn
                  @click="echoSystem.haptic('light'); plugins.openPluginManage(item.manifest.id, false)"
                >
                  <Icon :icon="iconDots" class="w-4 h-4" />
                </button>
              </div>
            </div>
          </div>
        </div>

        <!-- Sticky Floating Batch Action Crystal Bar -->
        <div
          v-if="batchMode"
          class="sticky bottom-2 z-20 rounded-[22px] lg-surface p-3 shadow-lg space-y-2.5"
          data-mobile-plugin-batch-bar
        >
          <div class="flex items-center justify-between gap-2 px-1">
            <button
              type="button"
              class="text-[12.5px] font-semibold am-accent-text bg-transparent border-0 p-0 am-tap"
              data-mobile-plugin-batch-select-all
              @click="toggleBatchSelectAll"
            >
              {{ allInstalledSelected ? '取消全选' : '全选全部' }}
            </button>
            <span class="text-[12px] font-semibold text-[var(--text-secondary)] tabular-nums">
              已选 {{ selectedBatchIds.length }} / {{ plugins.installed.length }} 款
            </span>
          </div>
          <div class="grid grid-cols-4 gap-1.5">
            <button
              type="button"
              class="h-8.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 disabled:opacity-40 am-tap"
              :disabled="!selectedBatchIds.length || batchBusy"
              data-mobile-batch-enable-btn
              @click="handleBatchSetEnabled(true)"
            >
              启用
            </button>
            <button
              type="button"
              class="h-8.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 disabled:opacity-40 am-tap"
              :disabled="!selectedBatchIds.length || batchBusy"
              data-mobile-batch-disable-btn
              @click="handleBatchSetEnabled(false)"
            >
              停用
            </button>
            <button
              type="button"
              class="h-8.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12px] font-semibold border-0 disabled:opacity-40 am-tap"
              :disabled="!selectedBatchIds.length || batchBusy"
              data-mobile-batch-export-btn
              @click="handleBatchExport"
            >
              导出
            </button>
            <button
              type="button"
              class="h-8.5 rounded-full text-[12px] font-semibold border-0 disabled:opacity-40 am-tap"
              :class="batchConfirmUninstall ? 'bg-[#ff3b30] text-white' : 'bg-[#ff3b30]/14 text-[#ff3b30]'"
              :disabled="!selectedBatchIds.length || batchBusy"
              data-mobile-batch-uninstall-btn
              @click="handleBatchUninstall"
            >
              {{ batchConfirmUninstall ? '确认卸载' : '卸载' }}
            </button>
          </div>
        </div>

        <button
          v-if="!batchMode"
          type="button"
          class="w-full h-10 rounded-[16px] bg-[var(--bg-card)] border-0 shadow-xs px-4 flex items-center justify-between text-[12.5px] font-semibold text-[var(--text-secondary)] am-row-press"
          :disabled="exportingAll"
          data-mobile-installed-backup-bar
          @click="handleExportAllBundles"
        >
          <span class="inline-flex items-center gap-2 min-w-0 truncate">
            <Icon :icon="iconFileExport" class="w-4 h-4 am-accent-text shrink-0" />
            <span class="truncate">{{ exportingAll ? '正在打包导出全部插件…' : `一键导出全部 ${plugins.installed.length} 款插件离线备份` }}</span>
          </span>
          <span class="text-[11px] am-accent-text shrink-0">.melune</span>
        </button>
      </section>

      <!-- Clean Minimal Empty State -->
      <div
        v-else
        class="rounded-[22px] bg-[var(--bg-card)] px-5 py-8 text-center shadow-xs space-y-3"
      >
        <div class="w-12 h-12 rounded-2xl bg-[var(--bg-subtle)] mx-auto flex items-center justify-center am-accent-text">
          <Icon :icon="iconPuzzle" class="w-6 h-6" />
        </div>
        <div class="text-[15.5px] font-bold text-[var(--text-primary)]">{{ t('plugins.emptyTitle') }}</div>
        <p class="text-[12.5px] text-[var(--text-secondary)] leading-relaxed m-0 max-w-xs mx-auto">
          {{ t('plugins.emptyInstalledDesc') }}
        </p>
        <button
          type="button"
          class="h-10 px-5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13.5px] font-semibold border-0 am-tap"
          @click="switchSubTab('store')"
        >
          {{ t('plugins.browseStore') }}
        </button>
      </div>
    </template>

    <!-- ==================== TAB B: 扩展商店（精选推荐 + 极简列表） ==================== -->
    <template v-else>
      <!-- App Store "精选推荐" Editorial Spotlight Carousel -->
      <section v-if="featuredCatalog.length" class="space-y-2" data-plugin-spotlight>
        <div class="flex items-center gap-1.5 px-2">
          <Icon :icon="iconSparkles" class="w-3.5 h-3.5 am-accent-text" />
          <span class="text-[12px] font-semibold uppercase tracking-wide text-[var(--text-secondary)]">
            {{ t('plugins.featuredTitle') }}
          </span>
        </div>

        <div class="am-hscroll flex gap-3 pb-1">
          <div
            v-for="item in featuredCatalog"
            :key="`feat-${item.manifest.id}`"
            class="w-[244px] shrink-0 rounded-[24px] p-4 text-white shadow-sm flex flex-col justify-between min-h-[138px] relative overflow-hidden"
            :style="pluginVisualSurfaceStyle(resolvePluginVisual(item.manifest))"
          >
            <div class="flex items-start justify-between gap-2">
              <div class="w-10 h-10 rounded-[13px] bg-white/20 flex items-center justify-center shrink-0">
                <Icon :icon="resolvePluginVisual(item.manifest).icon" class="w-5.5 h-5.5 text-white" />
              </div>
              <button
                type="button"
                class="h-7.5 px-3.5 rounded-full bg-white text-[#111827] text-[12px] font-bold border-0 shrink-0 am-tap shadow-xs"
                @click="handleStoreAction(item)"
              >
                {{
                  plugins.getAvailableUpdate(item.manifest.id)
                    ? t('plugins.btnUpdate')
                    : plugins.getInstalledPlugin(item.manifest.id)
                      ? t('plugins.btnOpen')
                      : t('plugins.btnGet')
                }}
              </button>
            </div>

            <div class="mt-3 min-w-0">
              <div class="text-[17px] font-bold tracking-tight leading-tight text-white truncate">
                {{ item.manifest.name }}
              </div>
              <p class="text-[12px] text-white/85 mt-1 m-0 line-clamp-2 leading-snug">
                {{ item.manifest.tagline || item.manifest.description }}
              </p>
            </div>
          </div>
        </div>
      </section>

      <!-- Store Management Compact 2-Column Action Bar + Separated Source Filter Rail -->
      <div class="space-y-2" data-mobile-store-sources-bar>
        <div class="grid grid-cols-2 gap-2" data-store-quick-actions-bar>
          <button
            type="button"
            class="h-9.5 px-3 rounded-[14px] text-[12.5px] font-semibold border border-[var(--hairline)] min-w-0 inline-flex items-center justify-center gap-1.5 am-tap bg-[var(--bg-card)] text-[var(--text-primary)] shadow-xs"
            data-store-quick-add-source-btn
            @click="echoSystem.haptic('selection'); showMenuPanel = true"
          >
            <Icon :icon="iconPlus" class="w-3.5 h-3.5 am-accent-text shrink-0" />
            <span class="truncate">添加扩展源</span>
          </button>
          <button
            type="button"
            class="h-9.5 px-3 rounded-[14px] text-[12.5px] font-semibold border border-[var(--hairline)] min-w-0 inline-flex items-center justify-center gap-1.5 am-tap bg-[var(--bg-card)] text-[var(--text-primary)] shadow-xs"
            data-store-quick-lan-transfer-btn
            @click="openLanQuickTransfer"
          >
            <Icon :icon="iconQrcode" class="w-3.5 h-3.5 am-accent-text shrink-0" />
            <span class="truncate">扫码传源/文件</span>
          </button>
        </div>

        <div
          v-if="thirdPartyRegistries.length > 0"
          class="am-hscroll flex items-center gap-1.5 pb-0.5"
          data-mobile-store-source-filter
        >
          <button
            type="button"
            class="h-8 px-3 rounded-full text-[12px] font-semibold border-0 shrink-0 am-tap transition-colors"
            :class="
              selectedRegistryUrl === 'all'
                ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs'
                : 'bg-[var(--bg-card)] text-[var(--text-secondary)] shadow-xs'
            "
            @click="echoSystem.haptic('selection'); selectedRegistryUrl = 'all'"
          >
            全部源
          </button>
          <button
            type="button"
            class="h-8 px-3 rounded-full text-[12px] font-semibold border-0 shrink-0 am-tap transition-colors"
            :class="
              selectedRegistryUrl === 'official'
                ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs'
                : 'bg-[var(--bg-card)] text-[var(--text-secondary)] shadow-xs'
            "
            @click="echoSystem.haptic('selection'); selectedRegistryUrl = 'official'"
          >
            官方精选
          </button>
          <button
            v-for="reg in thirdPartyRegistries"
            :key="`src-pill-${reg.url}`"
            type="button"
            class="h-8 px-3 rounded-full text-[12px] font-semibold border-0 shrink-0 max-w-[164px] truncate am-tap transition-colors"
            :class="
              selectedRegistryUrl === reg.url
                ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs'
                : 'bg-[var(--bg-card)] text-[var(--text-secondary)] shadow-xs'
            "
            @click="echoSystem.haptic('selection'); selectedRegistryUrl = reg.url"
          >
            {{ reg.name }}
          </button>
        </div>
      </div>

      <!-- Horizontal Category Pills -->
      <div class="am-hscroll flex items-center gap-2 pb-0.5">
        <button
          v-for="cat in PLUGIN_CATEGORIES"
          :key="cat.id"
          type="button"
          class="h-8 px-3.5 rounded-full text-[12.5px] font-semibold border-0 shrink-0 am-tap transition-colors"
          :class="
            selectedCategory === cat.id
              ? 'am-accent-bg text-[var(--accent-fg)] shadow-xs'
              : 'bg-[var(--bg-card)] text-[var(--text-secondary)] shadow-xs'
          "
          @click="echoSystem.haptic('selection'); selectedCategory = cat.id"
        >
          {{ t(cat.labelKey) }}
        </button>
      </div>

      <!-- Loading Skeleton -->
      <div
        v-if="plugins.defaultLoading && !storeCatalog.length"
        class="rounded-[22px] bg-[var(--bg-card)] divide-y divide-[var(--hairline)] overflow-hidden shadow-xs"
      >
        <div v-for="n in 3" :key="n" class="px-4 py-3.5 flex items-center gap-3 animate-pulse">
          <div class="w-11 h-11 rounded-[14px] bg-[var(--bg-subtle)] shrink-0" />
          <div class="flex-1 space-y-2">
            <div class="h-3.5 w-20 rounded-full bg-[var(--bg-subtle)]" />
            <div class="h-3 w-44 rounded-full bg-[var(--bg-subtle)]/70" />
          </div>
          <div class="w-14 h-8 rounded-full bg-[var(--bg-subtle)] shrink-0" />
        </div>
      </div>

      <!-- Error + Retry -->
      <div
        v-else-if="plugins.defaultLoadError && !storeCatalog.length"
        class="rounded-[22px] bg-[var(--bg-card)] px-5 py-7 text-center shadow-xs space-y-3"
      >
        <div class="text-[14.5px] font-bold text-[var(--text-primary)]">{{ t('plugins.storeLoadFailed') }}</div>
        <p class="text-[12px] text-[var(--text-secondary)] m-0">{{ plugins.defaultLoadError }}</p>
        <button
          type="button"
          class="h-9.5 px-5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13px] font-semibold border-0 am-tap"
          @click="plugins.ensureDefaultRegistryLoaded()"
        >
          {{ t('plugins.retrySync') }}
        </button>
      </div>

      <!-- Curated Apple Inset Grouped Store List -->
      <div
        v-else-if="displayStoreSections.length"
        class="space-y-4"
        data-mobile-store-grouped-list
      >
        <section
          v-for="section in displayStoreSections"
          :key="section.key"
          class="space-y-1.5"
          :data-store-category-group="section.key"
        >
          <div v-if="section.showHeader" class="flex items-center justify-between gap-2 px-2">
            <span class="text-[12px] font-semibold tracking-wide text-[var(--text-secondary)]">
              {{ section.title }}
            </span>
            <span class="text-[11px] font-medium text-[var(--text-tertiary)] tabular-nums">
              {{ section.items.length }}
            </span>
          </div>

          <div class="rounded-[22px] bg-[var(--bg-card)] overflow-hidden divide-y divide-[var(--hairline)] shadow-xs">
            <div
              v-for="item in section.items"
              :key="item.manifest.id"
              class="px-3.5 py-3.5 flex items-center gap-3"
              data-mobile-store-item
            >
              <div
                class="w-11 h-11 rounded-[14px] flex items-center justify-center text-white shadow-xs shrink-0"
                :style="pluginVisualSurfaceStyle(resolvePluginVisual(item.manifest))"
              >
                <Icon :icon="resolvePluginVisual(item.manifest).icon" class="w-5.5 h-5.5" />
              </div>

              <div class="min-w-0 flex-1 overflow-hidden">
                <div class="flex items-center gap-1.5 min-w-0">
                  <span class="text-[15px] font-semibold text-[var(--text-primary)] truncate min-w-0">
                    {{ item.manifest.name }}
                  </span>
                  <span
                    class="px-1.5 py-[1px] rounded-full text-[9.5px] font-bold shrink-0 leading-tight"
                    :class="
                      item.isOfficial
                        ? 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                        : 'pt-tone-warning'
                    "
                    data-store-item-origin-badge
                  >
                    {{ item.isOfficial ? '官方' : '第三方' }}
                  </span>
                  <span
                    v-if="plugins.developerMode"
                    class="text-[10.5px] text-[var(--text-tertiary)] shrink-0 tabular-nums"
                  >
                    v{{ item.manifest.version }}
                  </span>
                </div>
                <p class="text-[12px] text-[var(--text-secondary)] mt-0.5 m-0 line-clamp-2 leading-snug">
                  {{ item.manifest.tagline || item.manifest.description }}
                </p>
                <div
                  v-if="!item.isOfficial && item.registryName"
                  class="mt-1 text-[10.5px] text-[var(--text-tertiary)] truncate leading-tight"
                  data-store-item-registry-meta
                >
                  来源 · {{ item.registryName }}
                </div>
              </div>

              <button
                type="button"
                class="h-8.5 px-3.5 rounded-full text-[12.5px] font-semibold border-0 shrink-0 whitespace-nowrap am-tap"
                :class="
                  plugins.getAvailableUpdate(item.manifest.id)
                    ? 'bg-[#ff9500] text-white'
                    : plugins.getInstalledPlugin(item.manifest.id)
                      ? 'bg-[var(--bg-subtle)] text-[var(--text-primary)]'
                      : 'am-accent-bg text-[var(--accent-fg)]'
                "
                @click="handleStoreAction(item)"
              >
                {{
                  plugins.getAvailableUpdate(item.manifest.id)
                    ? t('plugins.btnUpdate')
                    : plugins.getInstalledPlugin(item.manifest.id)
                      ? t('plugins.btnOpen')
                      : t('plugins.btnGet')
                }}
              </button>
            </div>
          </div>
        </section>
      </div>

      <!-- Empty Store -->
      <div
        v-else
        class="rounded-[22px] bg-[var(--bg-card)] px-5 py-7 text-center shadow-xs space-y-3"
      >
        <div class="text-[14.5px] font-bold text-[var(--text-primary)]">
          {{ plugins.registries.length ? t('plugins.noCategoryPlugins') : t('plugins.noRegistriesTitle') }}
        </div>
        <button
          v-if="!plugins.hasDefaultRegistry"
          type="button"
          class="h-9.5 px-5 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13px] font-semibold border-0 am-tap"
          @click="handleRestoreDefault"
        >
          {{ t('plugins.restoreDefaultSource') }}
        </button>
      </div>
    </template>
  </div>
</template>
