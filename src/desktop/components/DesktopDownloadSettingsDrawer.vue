<script setup lang="ts">
import { computed, onUnmounted, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconX from '@iconify/icons-tabler/x';
import iconFolderOpen from '@iconify/icons-tabler/folder-open';
import iconFolderPlus from '@iconify/icons-tabler/folder-plus';
import iconLink from '@iconify/icons-tabler/link';
import type { AudioQuality } from '@/types/music';
import { useI18n } from '@/i18n';
import DesktopSegmentedGlider from './DesktopSegmentedGlider.vue';
import { useDesktopDownloadStore, type DownloadFileNameFormat } from '../desktopDownloadStore';

const props = defineProps<{
  open: boolean;
}>();

const emit = defineEmits<{
  (e: 'close'): void;
}>();

function onDrawerKeydown(e: KeyboardEvent) {
  if (e.key === 'Escape' && props.open) {
    e.preventDefault();
    emit('close');
  }
}

watch(
  () => props.open,
  (isOpen) => {
    if (typeof window === 'undefined') return;
    if (isOpen) window.addEventListener('keydown', onDrawerKeydown);
    else window.removeEventListener('keydown', onDrawerKeydown);
  },
  { immediate: true },
);

onUnmounted(() => {
  if (typeof window !== 'undefined') {
    window.removeEventListener('keydown', onDrawerKeydown);
  }
});

const downloads = useDesktopDownloadStore();
const { t } = useI18n();

const qualityOptions = computed(() => [
  { id: 'flac', label: 'FLAC' },
  { id: '320', label: '320k' },
  { id: '128', label: '128k' },
]);

const nameFormatOptions = computed(() => [
  { id: 'artist-title', label: t('desktop.downloads.fmtArtistTitle') },
  { id: 'title-artist', label: t('desktop.downloads.fmtTitleArtist') },
  { id: 'title', label: t('desktop.downloads.fmtTitleOnly') },
]);

const concurrencyOptions = [
  { id: '1', label: '1' },
  { id: '2', label: '2' },
  { id: '3', label: '3' },
  { id: '4', label: '4' },
];
</script>

<template>
  <Teleport to="body">
    <Transition name="dt-popover">
      <div
        v-if="open"
        class="fixed inset-0 z-[130] bg-black/38 backdrop-blur-xs flex justify-end select-none"
        data-download-settings-drawer
        @mousedown.self="emit('close')"
      >
        <aside
          class="dt-popover w-[min(440px,92vw)] h-full rounded-l-[16px] border-l border-[var(--dt-panel-border)] flex flex-col overflow-hidden"
        >
          <header class="px-5 py-4 border-b border-[var(--dt-hairline)] flex items-center justify-between gap-3 shrink-0">
            <div>
              <h2 class="text-[16px] font-bold text-[var(--text-primary)] m-0">
                {{ t('desktop.downloads.settingsDrawerTitle') }}
              </h2>
              <p class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 mb-0">
                {{ t('desktop.downloads.settingsDrawerSub') }}
              </p>
            </div>
            <button
              type="button"
              class="w-8 h-8 rounded-full border-0 bg-transparent hover:bg-[var(--dt-hover-row)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] flex items-center justify-center cursor-pointer"
              @click="emit('close')"
            >
              <Icon :icon="iconX" class="w-4 h-4" />
            </button>
          </header>

          <div class="flex-1 min-h-0 overflow-y-auto dt-scroll p-5 space-y-5">
            <!-- Group 1: Quality, Naming & Concurrency -->
            <section class="space-y-2">
              <div class="text-[11px] font-semibold uppercase tracking-[0.06em] text-[var(--text-tertiary)] px-1">
                {{ t('desktop.downloads.groupEngine') }}
              </div>
              <div class="rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] divide-y divide-[var(--dt-hairline)]">
                <div class="px-4 py-3 flex items-center justify-between gap-3">
                  <span class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.prefQuality') }}</span>
                  <DesktopSegmentedGlider
                    :model-value="downloads.preferredQuality"
                    :options="qualityOptions"
                    :compact="true"
                    data-downloads-quality-selector
                    @update:model-value="(v) => downloads.setPreferredQuality(v as AudioQuality)"
                  />
                </div>

                <div class="px-4 py-3 space-y-2">
                  <div class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.prefNameFormat') }}</div>
                  <DesktopSegmentedGlider
                    :model-value="downloads.fileNameFormat"
                    :options="nameFormatOptions"
                    :compact="true"
                    :full-width="true"
                    @update:model-value="(v) => downloads.setFileNameFormat(v as DownloadFileNameFormat)"
                  />
                </div>

                <div class="px-4 py-3 flex items-center justify-between gap-3">
                  <span class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.prefConcurrency') }}</span>
                  <DesktopSegmentedGlider
                    :model-value="String(downloads.maxConcurrency)"
                    :options="concurrencyOptions"
                    :compact="true"
                    @update:model-value="(v) => downloads.setMaxConcurrency(Number(v))"
                  />
                </div>
              </div>
            </section>

            <!-- Group 2: Metadata, Cover & Bilingual .LRC -->
            <section class="space-y-2">
              <div class="text-[11px] font-semibold uppercase tracking-[0.06em] text-[var(--text-tertiary)] px-1">
                {{ t('desktop.downloads.groupMetadata') }}
              </div>
              <div class="rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] divide-y divide-[var(--dt-hairline)]">
                <div class="px-4 py-3 flex items-center justify-between gap-3">
                  <div>
                    <div class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.prefEmbedTags') }}</div>
                    <div class="text-[11px] text-[var(--text-secondary)] mt-0.5">{{ t('desktop.downloads.prefEmbedTagsSub') }}</div>
                  </div>
                  <button
                    type="button"
                    role="switch"
                    :aria-checked="downloads.embedTags"
                    class="dt-switch"
                    :class="downloads.embedTags ? 'is-on' : ''"
                    data-downloads-embed-tags-toggle
                    @click="downloads.setEmbedTags(!downloads.embedTags)"
                  >
                    <span class="dt-switch-thumb" />
                  </button>
                </div>

                <div class="px-4 py-3 flex items-center justify-between gap-3">
                  <div>
                    <div class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.prefWriteLrc') }}</div>
                    <div class="text-[11px] text-[var(--text-secondary)] mt-0.5">{{ t('desktop.downloads.prefWriteLrcSub') }}</div>
                  </div>
                  <button
                    type="button"
                    role="switch"
                    :aria-checked="downloads.writeLrc"
                    class="dt-switch"
                    :class="downloads.writeLrc ? 'is-on' : ''"
                    data-downloads-write-lrc-toggle
                    @click="downloads.setWriteLrc(!downloads.writeLrc)"
                  >
                    <span class="dt-switch-thumb" />
                  </button>
                </div>

                <div class="px-4 py-3 flex items-center justify-between gap-3">
                  <span class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.prefBilingualLrc') }}</span>
                  <button
                    type="button"
                    role="switch"
                    :aria-checked="downloads.preferBilingualLrc"
                    class="dt-switch"
                    :class="downloads.preferBilingualLrc ? 'is-on' : ''"
                    @click="downloads.setPreferBilingualLrc(!downloads.preferBilingualLrc)"
                  >
                    <span class="dt-switch-thumb" />
                  </button>
                </div>

                <div class="px-4 py-3 flex items-center justify-between gap-3">
                  <div>
                    <div class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.prefUnblockFallback') }}</div>
                    <div class="text-[11px] text-[var(--text-secondary)] mt-0.5">{{ t('desktop.downloads.prefUnblockFallbackSub') }}</div>
                  </div>
                  <button
                    type="button"
                    role="switch"
                    :aria-checked="downloads.useUnblockFallback"
                    class="dt-switch"
                    :class="downloads.useUnblockFallback ? 'is-on' : ''"
                    @click="downloads.setUseUnblockFallback(!downloads.useUnblockFallback)"
                  >
                    <span class="dt-switch-thumb" />
                  </button>
                </div>

                <div class="px-4 py-3 flex items-center justify-between gap-3">
                  <span class="text-[13px] font-medium text-[var(--text-primary)]">{{ t('desktop.downloads.optSkipExisting') }}</span>
                  <button
                    type="button"
                    role="switch"
                    :aria-checked="downloads.skipExisting"
                    class="dt-switch"
                    :class="downloads.skipExisting ? 'is-on' : ''"
                    @click="downloads.setSkipExisting(!downloads.skipExisting)"
                  >
                    <span class="dt-switch-thumb" />
                  </button>
                </div>
              </div>
            </section>

            <!-- Group 3: Directory & Local Music Link -->
            <section class="space-y-2">
              <div class="text-[11px] font-semibold uppercase tracking-[0.06em] text-[var(--text-tertiary)] px-1">
                {{ t('desktop.downloads.groupStorage') }}
              </div>
              <div class="rounded-[12px] bg-[var(--dt-glass-card-bg)] border border-[var(--dt-panel-border)] p-4 space-y-3">
                <div class="text-[12px] text-[var(--text-secondary)] break-all">
                  {{ downloads.downloadDir || t('desktop.downloads.defaultDirHint') }}
                </div>
                <div class="flex flex-wrap items-center gap-2">
                  <button
                    type="button"
                    class="h-8 px-3 rounded-full border border-[var(--dt-panel-border)] bg-[var(--dt-panel-bg)] hover:bg-[var(--dt-hover-row)] text-[12px] font-medium text-[var(--text-primary)] inline-flex items-center gap-1.5 cursor-pointer"
                    @click="downloads.pickDownloadDir()"
                  >
                    <Icon :icon="iconFolderPlus" class="w-3.5 h-3.5" />
                    <span>{{ t('desktop.downloads.changeDir') }}</span>
                  </button>
                  <button
                    type="button"
                    class="h-8 px-3 rounded-full border border-[var(--dt-panel-border)] bg-[var(--dt-panel-bg)] hover:bg-[var(--dt-hover-row)] text-[12px] font-medium text-[var(--text-primary)] inline-flex items-center gap-1.5 cursor-pointer"
                    @click="downloads.openDownloadDir()"
                  >
                    <Icon :icon="iconFolderOpen" class="w-3.5 h-3.5" />
                    <span>{{ t('desktop.downloads.openDir') }}</span>
                  </button>
                  <button
                    type="button"
                    class="h-8 px-3 rounded-full border border-[var(--dt-panel-border)] bg-[var(--dt-panel-bg)] hover:bg-[var(--dt-hover-row)] text-[12px] font-medium am-accent-text inline-flex items-center gap-1.5 cursor-pointer"
                    data-downloads-link-local-btn
                    @click="downloads.linkDownloadDirToLocalLibrary()"
                  >
                    <Icon :icon="iconLink" class="w-3.5 h-3.5" />
                    <span>{{ t('desktop.downloads.linkLocal') }}</span>
                  </button>
                </div>
              </div>
            </section>
          </div>
        </aside>
      </div>
    </Transition>
  </Teleport>
</template>
