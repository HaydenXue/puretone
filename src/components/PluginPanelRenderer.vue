<script setup lang="ts">
import { onMounted, onUnmounted, reactive, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconCopy from '@iconify/icons-tabler/copy';
import iconCheck from '@iconify/icons-tabler/check';
import iconAlertCircle from '@iconify/icons-tabler/alert-circle';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconMusic from '@iconify/icons-tabler/music';
import iconPlayerPlayFilled from '@iconify/icons-tabler/player-play-filled';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import type { MelunePanelBlock, MelunePanelView } from '@/services/plugins/types';
import { echoSystem } from '@/native/echoSystem';
import { useUiStore } from '@/stores/ui';

const props = defineProps<{
  pluginId: string;
}>();

const ui = useUiStore();
const view = ref<MelunePanelView | null>(null);
const loading = ref(false);
const actingKey = ref('');
const inputDrafts = reactive<Record<string, string>>({});
const lastServerInputValues = reactive<Record<string, string>>({});
const collapsibleOpen = reactive<Record<string, boolean>>({});

function syncBlocksState(blocks: MelunePanelBlock[]) {
  for (const blk of blocks) {
    if (blk.type === 'text-input') {
      const incoming = blk.value || '';
      if (!(blk.id in inputDrafts) || lastServerInputValues[blk.id] !== incoming) {
        inputDrafts[blk.id] = incoming;
        lastServerInputValues[blk.id] = incoming;
      }
    } else if (blk.type === 'collapsible') {
      if (!(blk.id in collapsibleOpen)) {
        collapsibleOpen[blk.id] = Boolean(blk.defaultOpen);
      }
      if (Array.isArray(blk.blocks)) {
        syncBlocksState(blk.blocks);
      }
    }
  }
}

async function refresh() {
  loading.value = true;
  try {
    const next = await pluginRuntime.renderPluginPanel(props.pluginId);
    view.value = next;
    if (next) {
      for (const sec of next.sections) {
        syncBlocksState(sec.blocks);
      }
    }
  } finally {
    loading.value = false;
  }
}

async function runAction(
  action: string,
  payload?: Record<string, unknown>,
  key = '',
  allowWhileBusy = false,
) {
  if (actingKey.value && !allowWhileBusy) return;
  echoSystem.haptic('light');
  if (actingKey.value && allowWhileBusy) {
    // Non-blocking control action (e.g. Stop / Cancel during a long import or scan task)
    await pluginRuntime.dispatchPluginAction(props.pluginId, action, payload);
    await refresh();
    return;
  }
  actingKey.value = key || action;
  try {
    await pluginRuntime.dispatchPluginAction(props.pluginId, action, payload);
    await refresh();
  } finally {
    actingKey.value = '';
  }
}

function progressPercent(current: number, total: number): number {
  const safeTotal = Math.max(0, Number(total) || 0);
  const safeCurrent = Math.max(0, Number(current) || 0);
  if (safeTotal <= 0) return 0;
  return Math.max(0, Math.min(100, Math.round((safeCurrent / safeTotal) * 100)));
}

async function submitTextInput(id: string, action: string) {
  const val = String(inputDrafts[id] ?? '').trim();
  await runAction(action, { id, value: val }, `input:${id}`);
}

async function copyCode(code: string) {
  if (!code) return;
  echoSystem.haptic('success');
  await echoSystem.copyToClipboard(code);
  ui.showToast('已复制到剪贴板');
}

function toggleCollapsible(id: string) {
  echoSystem.haptic('selection');
  collapsibleOpen[id] = !collapsibleOpen[id];
}

let unsub: (() => void) | null = null;
onMounted(() => {
  void refresh();
  unsub = pluginRuntime.subscribePanelUpdates((changedId) => {
    if (changedId === props.pluginId) {
      void refresh();
    }
  });
});

watch(
  () => props.pluginId,
  () => {
    for (const k of Object.keys(inputDrafts)) delete inputDrafts[k];
    for (const k of Object.keys(lastServerInputValues)) delete lastServerInputValues[k];
    for (const k of Object.keys(collapsibleOpen)) delete collapsibleOpen[k];
    void refresh();
  },
);

onUnmounted(() => {
  unsub?.();
  unsub = null;
});
</script>

<template>
  <div class="space-y-4" data-plugin-panel-renderer>
    <div
      v-if="loading && !view"
      class="rounded-[22px] bg-[var(--bg-card)] p-6 text-center text-[13px] text-[var(--text-secondary)] shadow-xs"
    >
      正在加载面板…
    </div>

    <div
      v-else-if="!view"
      class="rounded-[22px] bg-[var(--bg-card)] p-5 text-center text-[13px] text-[var(--text-secondary)] shadow-xs"
    >
      该扩展在后台自动生效，无需额外配置。
    </div>

    <template v-else>
      <p v-if="view.subtitle" class="text-[12px] leading-relaxed text-[var(--text-secondary)] px-1.5 m-0">
        {{ view.subtitle }}
      </p>

      <section
        v-for="(sec, si) in view.sections"
        :key="si"
        class="space-y-2"
      >
        <div
          v-if="sec.title"
          class="text-[12px] font-semibold uppercase tracking-wide text-[var(--text-secondary)] px-2"
        >
          {{ sec.title }}
        </div>

        <div class="rounded-[22px] bg-[var(--bg-card)] p-4 shadow-xs space-y-3.5">
          <template v-for="(blk, bi) in sec.blocks" :key="`${si}-${bi}`">
            <!-- Hero Stat -->
            <div v-if="blk.type === 'hero-stat'" class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <div class="text-[12px] font-medium text-[var(--text-secondary)]">{{ blk.label }}</div>
                <div class="flex items-baseline gap-1.5 mt-1">
                  <span class="text-[32px] font-bold tracking-tight tabular-nums text-[var(--text-primary)] leading-none">
                    {{ blk.value }}
                  </span>
                  <span v-if="blk.unit" class="text-[13px] font-semibold text-[var(--text-secondary)]">
                    {{ blk.unit }}
                  </span>
                </div>
                <div v-if="blk.sub" class="text-[12px] text-[var(--text-secondary)] mt-1.5 leading-snug tabular-nums">
                  {{ blk.sub }}
                </div>
              </div>
              <span
                v-if="blk.badge"
                class="px-2.5 py-1 rounded-full bg-[var(--bg-subtle)] text-[11px] font-semibold am-accent-text shrink-0"
              >
                {{ blk.badge }}
              </span>
            </div>

            <!-- Key-Value Grid -->
            <div
              v-else-if="blk.type === 'kv-grid'"
              class="grid gap-2"
              :class="blk.columns === 3 ? 'grid-cols-3' : 'grid-cols-2'"
            >
              <div
                v-for="(item, ii) in blk.items"
                :key="ii"
                class="rounded-2xl bg-[var(--bg-subtle)]/55 px-3 py-2.5 min-w-0"
                :class="item.muted ? 'opacity-70' : ''"
              >
                <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ item.label }}</div>
                <div
                  class="text-[13.5px] font-bold truncate mt-0.5 tabular-nums"
                  :class="item.accent ? 'am-accent-text' : 'text-[var(--text-primary)]'"
                >
                  {{ item.value }}
                </div>
              </div>
            </div>

            <!-- Notice Banner -->
            <div
              v-else-if="blk.type === 'notice'"
              class="rounded-2xl px-3.5 py-2.5 text-[12.5px] leading-relaxed"
              :class="
                blk.tone === 'success'
                  ? 'bg-[#34c759]/12 text-[#239941]'
                  : blk.tone === 'warning'
                    ? 'bg-[#ff9500]/12 text-[#c97200]'
                    : blk.tone === 'error'
                      ? 'bg-[#ff3b30]/12 text-[#d93025]'
                      : 'bg-[var(--bg-subtle)]/60 text-[var(--text-secondary)]'
              "
            >
              <div v-if="blk.title" class="font-bold mb-0.5 text-[var(--text-primary)]">{{ blk.title }}</div>
              <div>{{ blk.text }}</div>
            </div>

            <!-- Copyable Code Box -->
            <div
              v-else-if="blk.type === 'copy-code'"
              class="rounded-2xl bg-[var(--bg-subtle)]/55 px-3.5 py-3 flex items-center justify-between gap-2.5"
            >
              <div class="min-w-0 flex-1">
                <div class="text-[11.5px] text-[var(--text-secondary)]">{{ blk.label }}</div>
                <div class="text-[16px] font-bold tracking-wider tabular-nums text-[var(--text-primary)] truncate mt-0.5">
                  {{ blk.code }}
                </div>
                <div v-if="blk.hint" class="text-[11px] text-[var(--text-tertiary)] mt-0.5 truncate">{{ blk.hint }}</div>
              </div>
              <button
                type="button"
                class="h-8.5 px-3.5 rounded-full am-accent-bg text-white text-[12.5px] font-semibold border-0 inline-flex items-center gap-1 shrink-0 am-tap"
                @click="copyCode(blk.code)"
              >
                <Icon :icon="iconCopy" class="w-3.5 h-3.5" />
                <span>复制</span>
              </button>
            </div>

            <!-- Action Button Row -->
            <div
              v-else-if="blk.type === 'button-row'"
              class="grid gap-2.5"
              :class="blk.buttons.length === 1 ? 'grid-cols-1' : blk.buttons.length === 3 ? 'grid-cols-3' : 'grid-cols-2'"
            >
              <button
                v-for="btn in blk.buttons"
                :key="btn.id"
                type="button"
                class="h-10.5 px-3.5 rounded-full text-[13.5px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap min-w-0"
                :class="
                  btn.variant === 'primary'
                    ? 'am-accent-bg text-white shadow-xs'
                    : btn.variant === 'danger'
                      ? 'bg-[#ff3b30]/12 text-[#ff3b30]'
                      : 'bg-[var(--bg-subtle)] text-[var(--text-primary)]'
                "
                :disabled="btn.disabled || (Boolean(actingKey) && !btn.allowWhileBusy)"
                @click="runAction(btn.action, btn.payload, btn.id, Boolean(btn.allowWhileBusy))"
              >
                <Icon
                  v-if="btn.loading || actingKey === btn.id"
                  :icon="iconRefresh"
                  class="w-3.5 h-3.5 animate-spin shrink-0"
                />
                <span class="truncate">{{ btn.label }}</span>
              </button>
            </div>

            <!-- Toggle Row -->
            <label
              v-else-if="blk.type === 'toggle'"
              class="flex items-center justify-between gap-3 py-1 cursor-pointer"
              :class="bi > 0 ? 'pt-3 am-hairline-t' : ''"
            >
              <div class="min-w-0 flex-1">
                <div class="text-[14.5px] font-medium text-[var(--text-primary)] leading-snug">{{ blk.label }}</div>
                <div v-if="blk.sub" class="text-[11.5px] text-[var(--text-secondary)] mt-0.5 leading-snug">
                  {{ blk.sub }}
                </div>
              </div>
              <input
                :checked="blk.value"
                type="checkbox"
                class="ios-switch shrink-0"
                @change="runAction(blk.action, { id: blk.id, value: !blk.value }, `toggle:${blk.id}`)"
              />
            </label>

            <!-- Text Input + Submit (Single-Line or Multiline Textarea) -->
            <div v-else-if="blk.type === 'text-input'" class="space-y-2">
              <div class="text-[13px] font-semibold text-[var(--text-primary)]">{{ blk.label }}</div>
              <template v-if="blk.multiline">
                <textarea
                  v-model="inputDrafts[blk.id]"
                  :rows="blk.rows || 4"
                  :placeholder="blk.placeholder || ''"
                  data-plugin-multiline-input
                  class="w-full rounded-2xl bg-[var(--bg-subtle)] px-3.5 py-2.5 text-[13px] text-[var(--text-primary)] border-0 outline-none resize-none leading-relaxed"
                />
                <div class="flex items-center justify-end gap-2">
                  <button
                    v-if="blk.clearable && inputDrafts[blk.id]"
                    type="button"
                    class="h-9 px-3.5 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] text-[12.5px] font-semibold border-0 shrink-0 am-tap"
                    :disabled="Boolean(actingKey)"
                    @click="inputDrafts[blk.id] = ''"
                  >
                    清空
                  </button>
                  <button
                    type="button"
                    class="h-9 px-4.5 rounded-full am-accent-bg text-white text-[13px] font-semibold border-0 shrink-0 am-tap"
                    :disabled="Boolean(actingKey)"
                    @click="submitTextInput(blk.id, blk.action)"
                  >
                    {{ blk.submitLabel || '提交' }}
                  </button>
                </div>
              </template>
              <div v-else class="flex items-center gap-2">
                <input
                  v-model="inputDrafts[blk.id]"
                  type="text"
                  :placeholder="blk.placeholder || ''"
                  class="flex-1 min-w-0 h-10 rounded-full bg-[var(--bg-subtle)] px-3.5 text-[13px] text-[var(--text-primary)] border-0 outline-none"
                  @keydown.enter="submitTextInput(blk.id, blk.action)"
                />
                <button
                  type="button"
                  class="h-10 px-4 rounded-full am-accent-bg text-white text-[13px] font-semibold border-0 shrink-0 am-tap"
                  :disabled="Boolean(actingKey)"
                  @click="submitTextInput(blk.id, blk.action)"
                >
                  {{ blk.submitLabel || '保存' }}
                </button>
              </div>
              <div v-if="blk.hint" class="text-[11.5px] text-[var(--text-tertiary)] leading-relaxed px-1">
                {{ blk.hint }}
              </div>
            </div>

            <!-- Step Status Checklist -->
            <div
              v-else-if="blk.type === 'steps'"
              class="rounded-2xl bg-[var(--bg-subtle)]/45 divide-y divide-[var(--hairline)] overflow-hidden"
            >
              <div
                v-for="(st, idx) in blk.items"
                :key="idx"
                class="px-3.5 py-2.5 flex items-center justify-between gap-2 text-[12.5px]"
              >
                <div class="flex items-center gap-2 min-w-0">
                  <Icon
                    v-if="st.status === 'success' || st.status === 'already'"
                    :icon="iconCheck"
                    class="w-4 h-4 text-[#34c759] shrink-0"
                  />
                  <Icon
                    v-else-if="st.status === 'failed'"
                    :icon="iconAlertCircle"
                    class="w-4 h-4 text-[#ff3b30] shrink-0"
                  />
                  <Icon
                    v-else-if="st.status === 'running'"
                    :icon="iconRefresh"
                    class="w-4 h-4 am-accent-text animate-spin shrink-0"
                  />
                  <span v-else class="w-2 h-2 rounded-full bg-[var(--text-tertiary)]/50 mx-1 shrink-0" />
                  <span class="font-medium text-[var(--text-primary)] truncate">{{ st.label }}</span>
                </div>
                <span
                  class="text-[11.5px] truncate max-w-[54%] text-right"
                  :class="
                    st.status === 'failed'
                      ? 'text-[#d93025]'
                      : st.status === 'success' || st.status === 'already'
                        ? 'text-[#239941]'
                        : 'text-[var(--text-secondary)]'
                  "
                >
                  {{ st.detail || (st.status === 'skipped' ? '已跳过' : '') }}
                </span>
              </div>
            </div>

            <!-- Monthly Calendar Grid -->
            <div v-else-if="blk.type === 'calendar'" class="space-y-2.5">
              <div class="flex items-center justify-between gap-2">
                <div class="text-[12.5px] font-semibold text-[var(--text-primary)]">{{ blk.title }}</div>
                <div class="flex items-center gap-2.5 text-[10.5px] text-[var(--text-tertiary)] shrink-0">
                  <span class="inline-flex items-center gap-1">
                    <span class="w-2 h-2 rounded-full am-accent-bg inline-block" />已签
                  </span>
                  <span class="inline-flex items-center gap-1">
                    <span class="w-2 h-2 rounded-full ring-1 ring-[var(--accent)] inline-block" />今日
                  </span>
                </div>
              </div>
              <div class="grid grid-cols-7 gap-1 text-center text-[11px] font-medium text-[var(--text-tertiary)]">
                <span>一</span><span>二</span><span>三</span><span>四</span><span>五</span><span>六</span><span>日</span>
              </div>
              <div class="grid grid-cols-7 gap-1.5">
                <div
                  v-for="cell in blk.cells"
                  :key="cell.key"
                  class="aspect-square flex items-center justify-center rounded-full text-[12px] font-medium tabular-nums"
                  :class="
                    cell.empty
                      ? ''
                      : cell.isClaimed
                        ? 'am-accent-bg text-white font-semibold shadow-xs'
                        : cell.isFailed
                          ? 'bg-[#ff3b30]/14 text-[#d93025]'
                          : cell.isToday
                            ? 'ring-1.5 ring-[var(--accent)] am-accent-text font-bold bg-[var(--bg-subtle)]/50'
                            : cell.isFuture
                              ? 'text-[var(--text-tertiary)]/40'
                              : 'text-[var(--text-secondary)]'
                  "
                >
                  {{ cell.empty ? '' : cell.day }}
                </div>
              </div>
            </div>

            <!-- Interactive Chip / Badge List -->
            <div v-else-if="blk.type === 'badge-list'" class="space-y-2">
              <div v-if="blk.title" class="text-[12px] font-medium text-[var(--text-secondary)]">
                {{ blk.title }}
              </div>
              <div class="flex flex-wrap gap-2">
                <button
                  v-for="(item, bi2) in blk.items"
                  :key="bi2"
                  type="button"
                  class="px-3 py-1.5 rounded-full text-[12px] font-semibold border-0 am-tap"
                  :class="
                    item.active
                      ? 'am-accent-bg text-white'
                      : 'bg-[var(--bg-subtle)] text-[var(--text-primary)]'
                  "
                  @click="item.action && runAction(item.action, item.payload, `badge:${bi2}`)"
                >
                  {{ item.label }}
                </button>
              </div>
            </div>

            <!-- Progress Bar Block (Live Import / Scan / Match Progress) -->
            <div v-else-if="blk.type === 'progress'" class="space-y-2" data-plugin-progress>
              <div class="flex items-center justify-between gap-2 text-[12.5px]">
                <span class="font-semibold text-[var(--text-primary)] truncate">{{ blk.label }}</span>
                <span class="text-[12px] font-bold tabular-nums shrink-0 am-accent-text">
                  {{ blk.current }} / {{ blk.total }} · {{ progressPercent(blk.current, blk.total) }}%
                </span>
              </div>
              <div class="w-full h-2 rounded-full bg-[var(--bg-subtle)] overflow-hidden">
                <div
                  class="h-full rounded-full transition-all duration-200"
                  :class="
                    blk.tone === 'success'
                      ? 'bg-[#34c759]'
                      : blk.tone === 'warning'
                        ? 'bg-[#ff9500]'
                        : 'am-accent-bg'
                  "
                  :style="{ width: `${progressPercent(blk.current, blk.total)}%` }"
                />
              </div>
              <div v-if="blk.detail" class="text-[11.5px] text-[var(--text-secondary)] leading-snug truncate">
                {{ blk.detail }}
              </div>
            </div>

            <!-- Native Track List Block (MELUNE Liquid Glass Song Rows) -->
            <div v-else-if="blk.type === 'track-list'" class="space-y-2" data-plugin-track-list>
              <div v-if="blk.title" class="text-[12px] font-medium text-[var(--text-secondary)]">
                {{ blk.title }}
              </div>
              <div
                v-if="!blk.items.length"
                class="rounded-2xl bg-[var(--bg-subtle)]/45 px-3.5 py-5 text-center text-[12.5px] text-[var(--text-secondary)]"
              >
                {{ blk.emptyText || '暂无曲目' }}
              </div>
              <div
                v-else
                class="rounded-2xl bg-[var(--bg-subtle)]/40 divide-y divide-[var(--hairline)] overflow-hidden"
              >
                <button
                  v-for="(item, ti) in blk.items"
                  :key="item.id || ti"
                  type="button"
                  class="w-full px-3 py-2.5 flex items-center gap-3 bg-transparent border-0 text-left am-tap cursor-pointer"
                  :class="item.active ? 'bg-[var(--bg-subtle)]/80' : ''"
                  @click="runAction(item.action, item.payload, `track:${item.id || ti}`)"
                >
                  <div class="w-10.5 h-10.5 rounded-[10px] overflow-hidden bg-[var(--bg-subtle)] shrink-0 flex items-center justify-center relative">
                    <img
                      v-if="item.coverUrl"
                      :src="item.coverUrl"
                      :alt="item.title"
                      loading="lazy"
                      class="w-full h-full object-cover"
                    />
                    <Icon v-else :icon="iconMusic" class="w-5 h-5 text-[var(--text-tertiary)]" />
                    <span
                      v-if="item.active"
                      class="absolute inset-0 bg-black/38 flex items-center justify-center text-white"
                    >
                      <Icon :icon="iconPlayerPlayFilled" class="w-4 h-4" />
                    </span>
                  </div>
                  <div class="min-w-0 flex-1">
                    <div
                      class="text-[13.5px] font-semibold truncate leading-snug"
                      :class="item.active ? 'am-accent-text' : 'text-[var(--text-primary)]'"
                    >
                      {{ item.title }}
                    </div>
                    <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                      {{ item.artist }}{{ item.album ? ` · ${item.album}` : '' }}
                    </div>
                  </div>
                  <div class="flex items-center gap-1.5 shrink-0">
                    <span
                      v-if="item.badge"
                      class="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[var(--bg-card)] text-[var(--text-secondary)]"
                    >
                      {{ item.badge }}
                    </span>
                    <span
                      v-if="item.durationText"
                      class="text-[11px] text-[var(--text-tertiary)] tabular-nums"
                    >
                      {{ item.durationText }}
                    </span>
                  </div>
                </button>
              </div>
            </div>

            <!-- Collapsible Advanced Section (keeps primary UI clean & effortless!) -->
            <div v-else-if="blk.type === 'collapsible'" class="space-y-3" data-plugin-collapsible>
              <button
                type="button"
                class="w-full flex items-center justify-between gap-2 bg-transparent border-0 p-0 text-left cursor-pointer"
                @click="toggleCollapsible(blk.id)"
              >
                <span class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">{{ blk.title }}</span>
                <span class="inline-flex items-center gap-1.5 shrink-0 text-[12px] text-[var(--text-tertiary)]">
                  <span v-if="blk.summary">{{ blk.summary }}</span>
                  <Icon
                    :icon="iconChevronDown"
                    class="w-4 h-4 transition-transform duration-200"
                    :class="{ 'rotate-180': collapsibleOpen[blk.id] }"
                  />
                </span>
              </button>

              <div v-if="collapsibleOpen[blk.id]" class="pt-3 am-hairline-t space-y-3.5">
                <template v-for="(sub, ci) in blk.blocks" :key="`${blk.id}-${ci}`">
                  <div v-if="sub.type === 'text-input'" class="space-y-2">
                    <div class="text-[12.5px] font-semibold text-[var(--text-primary)]">{{ sub.label }}</div>
                    <template v-if="sub.multiline">
                      <textarea
                        v-model="inputDrafts[sub.id]"
                        :rows="sub.rows || 4"
                        :placeholder="sub.placeholder || ''"
                        data-plugin-multiline-input
                        class="w-full rounded-2xl bg-[var(--bg-subtle)] px-3 py-2 text-[12.5px] text-[var(--text-primary)] border-0 outline-none resize-none leading-relaxed"
                      />
                      <div class="flex items-center justify-end gap-2">
                        <button
                          v-if="sub.clearable && inputDrafts[sub.id]"
                          type="button"
                          class="h-8.5 px-3 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] text-[12px] font-semibold border-0 shrink-0 am-tap"
                          :disabled="Boolean(actingKey)"
                          @click="inputDrafts[sub.id] = ''"
                        >
                          清空
                        </button>
                        <button
                          type="button"
                          class="h-8.5 px-3.5 rounded-full am-accent-bg text-white text-[12.5px] font-semibold border-0 shrink-0 am-tap"
                          :disabled="Boolean(actingKey)"
                          @click="submitTextInput(sub.id, sub.action)"
                        >
                          {{ sub.submitLabel || '提交' }}
                        </button>
                      </div>
                    </template>
                    <div v-else class="flex items-center gap-2">
                      <input
                        v-model="inputDrafts[sub.id]"
                        type="text"
                        :placeholder="sub.placeholder || ''"
                        class="flex-1 min-w-0 h-9.5 rounded-full bg-[var(--bg-subtle)] px-3.5 text-[12.5px] text-[var(--text-primary)] border-0 outline-none"
                        @keydown.enter="submitTextInput(sub.id, sub.action)"
                      />
                      <button
                        type="button"
                        class="h-9.5 px-3.5 rounded-full am-accent-bg text-white text-[12.5px] font-semibold border-0 shrink-0 am-tap"
                        :disabled="Boolean(actingKey)"
                        @click="submitTextInput(sub.id, sub.action)"
                      >
                        {{ sub.submitLabel || '保存' }}
                      </button>
                    </div>
                    <div v-if="sub.hint" class="text-[11px] text-[var(--text-tertiary)] leading-snug px-1">
                      {{ sub.hint }}
                    </div>
                  </div>

                  <div
                    v-else-if="sub.type === 'steps'"
                    class="rounded-2xl bg-[var(--bg-subtle)]/45 divide-y divide-[var(--hairline)] overflow-hidden"
                  >
                    <div
                      v-for="(st, sidx) in sub.items"
                      :key="sidx"
                      class="px-3 py-2 flex items-center justify-between gap-2 text-[12px]"
                    >
                      <div class="flex items-center gap-1.5 min-w-0">
                        <Icon
                          v-if="st.status === 'success' || st.status === 'already'"
                          :icon="iconCheck"
                          class="w-3.5 h-3.5 text-[#34c759] shrink-0"
                        />
                        <Icon
                          v-else-if="st.status === 'failed'"
                          :icon="iconAlertCircle"
                          class="w-3.5 h-3.5 text-[#ff3b30] shrink-0"
                        />
                        <Icon
                          v-else-if="st.status === 'running'"
                          :icon="iconRefresh"
                          class="w-3.5 h-3.5 am-accent-text animate-spin shrink-0"
                        />
                        <span v-else class="w-1.5 h-1.5 rounded-full bg-[var(--text-tertiary)]/50 mx-1 shrink-0" />
                        <span class="font-medium text-[var(--text-primary)] truncate">{{ st.label }}</span>
                      </div>
                      <span class="text-[11px] text-[var(--text-secondary)] truncate max-w-[54%] text-right">
                        {{ st.detail || '' }}
                      </span>
                    </div>
                  </div>

                  <div
                    v-else-if="sub.type === 'button-row'"
                    class="grid gap-2"
                    :class="sub.buttons.length === 1 ? 'grid-cols-1' : 'grid-cols-2'"
                  >
                    <button
                      v-for="btn in sub.buttons"
                      :key="btn.id"
                      type="button"
                      class="h-9.5 px-3 rounded-full text-[12.5px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap"
                      :class="
                        btn.variant === 'primary'
                          ? 'am-accent-bg text-white'
                          : btn.variant === 'danger'
                            ? 'bg-[#ff3b30]/12 text-[#ff3b30]'
                            : 'bg-[var(--bg-subtle)] text-[var(--text-primary)]'
                      "
                      :disabled="btn.disabled || (Boolean(actingKey) && !btn.allowWhileBusy)"
                      @click="runAction(btn.action, btn.payload, btn.id, Boolean(btn.allowWhileBusy))"
                    >
                      <span class="truncate">{{ btn.label }}</span>
                    </button>
                  </div>

                  <div
                    v-else-if="sub.type === 'notice'"
                    class="rounded-2xl bg-[var(--bg-subtle)]/55 px-3 py-2 text-[12px] text-[var(--text-secondary)] leading-relaxed"
                  >
                    {{ sub.text }}
                  </div>
                </template>
              </div>
            </div>
          </template>
        </div>
      </section>
    </template>
  </div>
</template>
