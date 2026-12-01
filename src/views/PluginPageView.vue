<script setup lang="ts">
import { computed, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconDots from '@iconify/icons-tabler/dots';
import iconPuzzle from '@iconify/icons-tabler/puzzle';
import { usePluginsStore } from '@/stores/plugins';
import { useI18n } from '@/i18n';
import { useCollapsingTitle } from '@/composables/useCollapsingTitle';
import { echoSystem } from '@/native/echoSystem';
import PluginPanelRenderer from '@/components/PluginPanelRenderer.vue';

const route = useRoute();
const router = useRouter();
const plugins = usePluginsStore();
const { t } = useI18n();
const { headerGlassActive, onScroll } = useCollapsingTitle();

const pluginId = computed(() => decodeURIComponent(String(route.params.id || '')).trim());
const installedPlugin = computed(() => plugins.getInstalledPlugin(pluginId.value));
const isActivePlugin = computed(() => plugins.isPluginActive(pluginId.value));
const pageTitle = computed(() => installedPlugin.value?.manifest.name || pluginId.value || '扩展');

watch(
  pluginId,
  (id) => {
    if (id && plugins.isPluginActive(id)) {
      plugins.activePanelPluginId = id;
    }
  },
  { immediate: true },
);

function handleBack() {
  echoSystem.haptic('light');
  if (typeof window !== 'undefined' && window.history.length > 1) {
    router.back();
  } else {
    void router.replace('/library');
  }
}

function openManageSheet() {
  if (!pluginId.value) return;
  echoSystem.haptic('light');
  plugins.openPluginManage(pluginId.value);
}
</script>

<template>
  <div class="h-full flex flex-col relative" data-plugin-full-page>
    <header class="sticky-bar" :class="{ 'sticky-glass': headerGlassActive }">
      <div class="h-11 px-3 flex items-center justify-between gap-2">
        <button
          type="button"
          class="min-h-[44px] min-w-[68px] flex items-center gap-0.5 text-[16px] font-medium am-accent-text bg-transparent border-0 px-1 am-tap shrink-0"
          data-plugin-page-back-btn
          @click="handleBack"
        >
          <Icon :icon="iconChevronLeft" class="w-6 h-6 shrink-0" />
          <span>{{ t('common.back') }}</span>
        </button>

        <span
          class="flex-1 text-center text-[16.5px] font-semibold text-[var(--text-primary)] truncate pointer-events-none"
          data-plugin-page-title
        >
          {{ pageTitle }}
        </span>

        <button
          v-if="installedPlugin"
          type="button"
          class="min-w-[44px] min-h-[44px] rounded-full flex items-center justify-end bg-transparent border-0 pr-1 text-[var(--text-secondary)] am-tap shrink-0"
          aria-label="管理扩展"
          data-plugin-page-manage-btn
          @click="openManageSheet"
        >
          <Icon :icon="iconDots" class="w-5 h-5" />
        </button>
        <div v-else class="min-w-[44px] shrink-0" />
      </div>
    </header>

    <div class="flex-1 am-scroll px-4 pt-[calc(var(--safe-top)+52px)] pb-48" @scroll.passive="onScroll">
      <PluginPanelRenderer v-if="isActivePlugin" :plugin-id="pluginId" :full-page="true" />

      <div
        v-else
        class="rounded-[22px] bg-[var(--bg-card)] p-6 text-center space-y-3 shadow-xs mt-4"
      >
        <Icon :icon="iconPuzzle" class="w-10 h-10 text-[var(--text-tertiary)] mx-auto" />
        <div class="text-[15px] font-semibold text-[var(--text-primary)]">扩展未启用或未安装</div>
        <button
          type="button"
          class="h-9.5 px-4.5 rounded-full am-accent-bg text-white text-[13px] font-semibold border-0 am-tap"
          @click="handleBack"
        >
          {{ t('common.back') }}
        </button>
      </div>
    </div>
  </div>
</template>
