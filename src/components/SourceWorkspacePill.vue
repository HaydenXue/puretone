<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref } from 'vue';
import { Icon } from '@iconify/vue';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconCheck from '@iconify/icons-tabler/check';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconMusic from '@iconify/icons-tabler/music';
import iconX from '@iconify/icons-tabler/x';
import { usePluginsStore } from '@/stores/plugins';
import { echoSystem } from '@/native/echoSystem';

const props = withDefaults(
  defineProps<{
    /**
     * - 'title': Editorial page title itself acts as a clean tap switcher (Home / Desktop Home)
     * - 'embedded': Sleek translucent badge embedded inside the Profile Hero Card header
     * - 'pill': Compact inline pill fallback
     */
    variant?: 'title' | 'embedded' | 'pill';
    /** Display text when variant === 'title' (defaults to active workspace or fallback title) */
    titleText?: string;
    compact?: boolean;
    align?: 'left' | 'right';
    /** Extra classes applied to the heading when variant === 'title' */
    titleClass?: string;
  }>(),
  {
    variant: 'pill',
    titleText: '',
    compact: false,
    align: 'left',
    titleClass: '',
  },
);

const plugins = usePluginsStore();
const open = ref(false);
const triggerRef = ref<HTMLElement | null>(null);
const isDesktopViewport = ref(typeof window !== 'undefined' ? window.innerWidth >= 768 : false);
const popoverStyle = ref<Record<string, string>>({});

const hasWorkspaces = computed(() => plugins.availableSourceWorkspaces.length > 0);
const activeLabel = computed(() => plugins.activeWorkspace?.shortLabel || plugins.activeWorkspace?.label || '默认曲库');
const activeAccent = computed(() => plugins.activeWorkspace?.accentColor || 'var(--accent)');
const headingDisplay = computed(() => props.titleText || activeLabel.value);

function syncViewportMode() {
  if (typeof window === 'undefined') return;
  isDesktopViewport.value = window.innerWidth >= 768;
}

function positionDesktopPopover() {
  if (!triggerRef.value || typeof window === 'undefined') return;
  const rect = triggerRef.value.getBoundingClientRect();
  const menuW = 268;
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  let left = props.align === 'right' ? rect.right - menuW : rect.left;
  left = Math.max(12, Math.min(vw - menuW - 12, left));
  const top = Math.min(vh - 280, rect.bottom + 8);
  popoverStyle.value = {
    top: `${Math.max(12, top)}px`,
    left: `${left}px`,
    width: `${menuW}px`,
  };
}

function toggleMenu() {
  if (!hasWorkspaces.value) return;
  echoSystem.haptic('selection');
  syncViewportMode();
  if (!open.value) {
    open.value = true;
    if (isDesktopViewport.value) {
      void nextTick(positionDesktopPopover);
    }
  } else {
    open.value = false;
  }
}

function closeMenu() {
  open.value = false;
}

async function selectWorkspace(key: string) {
  open.value = false;
  if (key === plugins.activeWorkspaceKey) return;
  echoSystem.haptic('selection');
  await plugins.setActiveWorkspace(key);
}

function onKeydown(e: KeyboardEvent) {
  if (open.value && e.key === 'Escape') {
    open.value = false;
  }
}

onMounted(() => {
  syncViewportMode();
  if (typeof window !== 'undefined') {
    window.addEventListener('resize', syncViewportMode, { passive: true });
    window.addEventListener('keydown', onKeydown);
  }
});

onBeforeUnmount(() => {
  if (typeof window !== 'undefined') {
    window.removeEventListener('resize', syncViewportMode);
    window.removeEventListener('keydown', onKeydown);
  }
});
</script>

<template>
  <!-- Title-Integrated Editorial Switcher (replaces awkward floating white pill next to page title!) -->
  <div v-if="variant === 'title'" class="inline-flex items-center min-w-0 max-w-full" data-source-workspace-pill>
    <button
      v-if="hasWorkspaces"
      ref="triggerRef"
      type="button"
      class="group inline-flex items-center gap-2 min-w-0 max-w-full bg-transparent border-0 p-0 text-left cursor-pointer am-tap"
      :aria-expanded="open"
      aria-label="切换数据源工作区"
      data-source-workspace-trigger
      @click.stop="toggleMenu"
    >
      <span :class="titleClass || 'text-[34px] font-bold tracking-[-0.025em] leading-none text-[var(--text-primary)] truncate'">
        {{ headingDisplay }}
      </span>
      <span
        class="ws-title-chevron inline-flex items-center justify-center w-6.5 h-6.5 rounded-full shrink-0 transition-colors"
      >
        <span
          v-if="plugins.activeWorkspace"
          class="w-1.5 h-1.5 rounded-full mr-0.5 shrink-0"
          :style="{ backgroundColor: activeAccent }"
        />
        <Icon
          :icon="iconChevronDown"
          class="w-3.5 h-3.5 text-[var(--text-secondary)] transition-transform duration-200"
          :class="{ 'rotate-180': open }"
        />
      </span>
    </button>
    <span
      v-else
      :class="titleClass || 'text-[34px] font-bold tracking-[-0.025em] leading-none text-[var(--text-primary)] truncate'"
    >
      {{ headingDisplay }}
    </span>
  </div>

  <!-- Embedded Profile Card Switcher (lives cleanly inside Profile Hero Card, NEVER collides with sheet header!) -->
  <div v-else-if="variant === 'embedded' && hasWorkspaces" class="inline-flex" data-source-workspace-pill>
    <button
      ref="triggerRef"
      type="button"
      class="ws-embedded-btn h-7.5 pl-2.5 pr-2 rounded-full inline-flex items-center gap-1.5 text-[11.5px] font-semibold cursor-pointer am-tap shrink-0"
      :aria-expanded="open"
      data-source-workspace-trigger
      @click.stop="toggleMenu"
    >
      <span class="w-1.5 h-1.5 rounded-full shrink-0" :style="{ backgroundColor: activeAccent }" />
      <span class="truncate max-w-[104px]">{{ activeLabel }}</span>
      <Icon
        :icon="iconChevronDown"
        class="w-3.5 h-3.5 opacity-75 shrink-0 transition-transform duration-200"
        :class="{ 'rotate-180': open }"
      />
    </button>
  </div>

  <!-- Compact Inline Pill Fallback -->
  <div v-else-if="hasWorkspaces" class="inline-flex" data-source-workspace-pill>
    <button
      ref="triggerRef"
      type="button"
      class="ws-compact-btn inline-flex items-center gap-1.5 rounded-full font-semibold text-[var(--text-primary)] cursor-pointer am-tap"
      :class="compact ? 'h-7.5 px-2.5 text-[11.5px]' : 'h-8 px-3 text-[12px]'"
      :aria-expanded="open"
      data-source-workspace-trigger
      @click.stop="toggleMenu"
    >
      <span class="w-2 h-2 rounded-full shrink-0" :style="{ backgroundColor: activeAccent }" />
      <span class="truncate max-w-[120px]">{{ activeLabel }}</span>
      <Icon
        :icon="iconChevronDown"
        class="w-3.5 h-3.5 opacity-70 shrink-0 transition-transform duration-200"
        :class="{ 'rotate-180': open }"
      />
    </button>
  </div>

  <!-- Clean Teleported Overlay: Rounded Bottom Sheet on Mobile, Crisp Anchored Popover on Desktop -->
  <Teleport to="body">
    <!-- Mobile Bottom Sheet (< 768px) -->
    <Transition name="lg-modal" appear>
      <div
        v-if="open && !isDesktopViewport"
        class="fixed inset-0 z-[120] flex flex-col justify-end lg-scrim"
        data-source-workspace-sheet
        @click="closeMenu"
      >
        <div class="lg-sheet-slide" @click.stop>
          <div
            class="lg-sheet-panel w-full rounded-t-[28px] px-4 pt-2.5 pb-[calc(var(--safe-bottom)+20px)] space-y-3"
            data-source-workspace-menu
          >
            <div class="flex justify-center pb-0.5">
              <div class="w-10 h-1 rounded-full bg-[var(--text-tertiary)]/45" />
            </div>

            <div class="flex items-center justify-between px-1">
              <div>
                <div class="text-[17px] font-bold tracking-tight text-[var(--text-primary)]">切换数据源工作区</div>
                <div class="text-[11.5px] text-[var(--text-secondary)] mt-0.5">
                  切换后主页精选、资料统计与云歌单将同步联动
                </div>
              </div>
              <button
                type="button"
                class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] border-0 flex items-center justify-center am-tap"
                aria-label="关闭"
                @click="closeMenu"
              >
                <Icon :icon="iconX" class="w-4 h-4" />
              </button>
            </div>

            <div class="rounded-[20px] bg-[var(--bg-card)] border border-[var(--hairline)] overflow-hidden divide-y divide-[var(--hairline)]">
              <button
                type="button"
                class="w-full px-3.5 py-3 border-0 bg-transparent flex items-center gap-3 text-left cursor-pointer am-row-press"
                :class="plugins.activeWorkspaceKey === 'builtin' ? 'bg-[var(--bg-subtle)]/55' : ''"
                data-workspace-opt="builtin"
                @click="selectWorkspace('builtin')"
              >
                <span class="w-9 h-9 rounded-[12px] am-accent-bg text-[var(--accent-fg)] inline-flex items-center justify-center shrink-0 shadow-xs">
                  <Icon :icon="iconMusic" class="w-4.5 h-4.5" />
                </span>
                <div class="min-w-0 flex-1">
                  <div class="text-[14.5px] font-semibold text-[var(--text-primary)] truncate">默认曲库</div>
                  <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">弥音原生主页、酷狗曲库与红心云盘</div>
                </div>
                <span
                  v-if="plugins.activeWorkspaceKey === 'builtin'"
                  class="w-6 h-6 rounded-full am-accent-bg text-[var(--accent-fg)] inline-flex items-center justify-center shrink-0"
                >
                  <Icon :icon="iconCheck" class="w-3.5 h-3.5" />
                </span>
              </button>

              <button
                v-for="ws in plugins.availableSourceWorkspaces"
                :key="ws.key"
                type="button"
                class="w-full px-3.5 py-3 border-0 bg-transparent flex items-center gap-3 text-left cursor-pointer am-row-press"
                :class="plugins.activeWorkspaceKey === ws.key ? 'bg-[var(--bg-subtle)]/55' : ''"
                :data-workspace-opt="ws.key"
                @click="selectWorkspace(ws.key)"
              >
                <span
                  class="w-9 h-9 rounded-[12px] text-white inline-flex items-center justify-center shrink-0 shadow-xs"
                  :style="{ backgroundColor: ws.accentColor || '#3456be' }"
                >
                  <Icon :icon="iconSparkles" class="w-4.5 h-4.5" />
                </span>
                <div class="min-w-0 flex-1">
                  <div class="text-[14.5px] font-semibold text-[var(--text-primary)] truncate">{{ ws.label }}</div>
                  <div class="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                    {{ ws.badge || ws.pluginName }}
                  </div>
                </div>
                <span
                  v-if="plugins.activeWorkspaceKey === ws.key"
                  class="w-6 h-6 rounded-full am-accent-bg text-[var(--accent-fg)] inline-flex items-center justify-center shrink-0"
                >
                  <Icon :icon="iconCheck" class="w-3.5 h-3.5" />
                </span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </Transition>

    <!-- Desktop Anchored Solid-Frosted Popover (>= 768px) -->
    <Transition name="ws-pop">
      <div
        v-if="open && isDesktopViewport"
        class="fixed inset-0 z-[120]"
        @click="closeMenu"
      >
        <div
          class="ws-desktop-popover fixed rounded-[20px] p-2 shadow-2xl border border-[var(--hairline)]"
          :style="popoverStyle"
          data-source-workspace-menu
          @click.stop
        >
          <div class="px-2.5 pt-1 pb-2 text-[10.5px] font-bold uppercase tracking-wider text-[var(--text-tertiary)]">
            切换数据源工作区
          </div>

          <button
            type="button"
            class="w-full px-2.5 py-2 rounded-[13px] border-0 bg-transparent flex items-center gap-2.5 text-left transition-colors hover:bg-[var(--bg-subtle)] cursor-pointer"
            :class="plugins.activeWorkspaceKey === 'builtin' ? 'bg-[var(--bg-subtle)]/80' : ''"
            data-workspace-opt="builtin"
            @click="selectWorkspace('builtin')"
          >
            <span class="w-8 h-8 rounded-[10px] am-accent-bg text-[var(--accent-fg)] inline-flex items-center justify-center shrink-0">
              <Icon :icon="iconMusic" class="w-4 h-4" />
            </span>
            <div class="min-w-0 flex-1">
              <div class="text-[13px] font-semibold text-[var(--text-primary)] truncate">默认曲库</div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate">弥音原生主页与曲库</div>
            </div>
            <Icon
              v-if="plugins.activeWorkspaceKey === 'builtin'"
              :icon="iconCheck"
              class="w-4 h-4 am-accent-text shrink-0"
            />
          </button>

          <div class="my-1.5 mx-2 h-[0.5px] bg-[var(--hairline)]" />

          <button
            v-for="ws in plugins.availableSourceWorkspaces"
            :key="ws.key"
            type="button"
            class="w-full px-2.5 py-2 rounded-[13px] border-0 bg-transparent flex items-center gap-2.5 text-left transition-colors hover:bg-[var(--bg-subtle)] cursor-pointer"
            :class="plugins.activeWorkspaceKey === ws.key ? 'bg-[var(--bg-subtle)]/80' : ''"
            :data-workspace-opt="ws.key"
            @click="selectWorkspace(ws.key)"
          >
            <span
              class="w-8 h-8 rounded-[10px] text-white inline-flex items-center justify-center shrink-0 shadow-2xs"
              :style="{ backgroundColor: ws.accentColor || '#3456be' }"
            >
              <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
            </span>
            <div class="min-w-0 flex-1">
              <div class="text-[13px] font-semibold text-[var(--text-primary)] truncate">{{ ws.label }}</div>
              <div class="text-[11px] text-[var(--text-secondary)] truncate">{{ ws.badge || ws.pluginName }}</div>
            </div>
            <Icon
              v-if="plugins.activeWorkspaceKey === ws.key"
              :icon="iconCheck"
              class="w-4 h-4 am-accent-text shrink-0"
            />
          </button>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
.ws-title-chevron {
  background: var(--bg-subtle);
  border: 0.5px solid var(--hairline);
}

.ws-embedded-btn {
  background: var(--ml-hero-btn-sec-bg, var(--bg-subtle));
  color: var(--ml-hero-btn-sec-fg, var(--text-primary));
  border: 0.5px solid var(--ml-hero-btn-sec-border, var(--hairline));
}

.ws-compact-btn {
  background: var(--bg-subtle);
  border: 0.5px solid var(--hairline);
}

.ws-desktop-popover {
  background: var(--bg-card);
  -webkit-backdrop-filter: blur(28px) saturate(1.7);
  backdrop-filter: blur(28px) saturate(1.7);
  box-shadow: 0 20px 52px rgba(15, 23, 42, 0.18), 0 4px 14px rgba(15, 23, 42, 0.08);
}

.dark .ws-desktop-popover {
  background: rgba(24, 26, 36, 0.96);
  box-shadow: 0 24px 60px rgba(0, 0, 0, 0.62), inset 0 1px 0 rgba(255, 255, 255, 0.1);
}

.ws-pop-enter-active {
  transition: opacity 160ms ease, transform 220ms var(--spring-coda, cubic-bezier(0.22, 1.08, 0.36, 1));
}
.ws-pop-leave-active {
  transition: opacity 120ms ease, transform 140ms ease;
}
.ws-pop-enter-from,
.ws-pop-leave-to {
  opacity: 0;
  transform: translate3d(0, -6px, 0) scale(0.97);
}
</style>
