<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { Icon } from '@iconify/vue';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconCheck from '@iconify/icons-tabler/check';
import iconSparkles from '@iconify/icons-tabler/sparkles';
import iconMusic from '@iconify/icons-tabler/music';
import { usePluginsStore } from '@/stores/plugins';
import { echoSystem } from '@/native/echoSystem';

const props = withDefaults(
  defineProps<{
    compact?: boolean;
    align?: 'left' | 'right';
  }>(),
  {
    compact: false,
    align: 'left',
  },
);

const plugins = usePluginsStore();
const open = ref(false);
const rootRef = ref<HTMLElement | null>(null);

const hasWorkspaces = computed(() => plugins.availableSourceWorkspaces.length > 0);
const activeLabel = computed(() => plugins.activeWorkspace?.shortLabel || plugins.activeWorkspace?.label || '默认曲库');
const activeAccent = computed(() => plugins.activeWorkspace?.accentColor || 'var(--accent)');

function toggleMenu() {
  echoSystem.haptic('selection');
  open.value = !open.value;
}

async function selectWorkspace(key: string) {
  open.value = false;
  if (key === plugins.activeWorkspaceKey) return;
  echoSystem.haptic('selection');
  await plugins.setActiveWorkspace(key);
}

function onDocPointerDown(e: Event) {
  if (!open.value) return;
  const target = e.target as Node | null;
  if (rootRef.value && target && !rootRef.value.contains(target)) {
    open.value = false;
  }
}

onMounted(() => {
  if (typeof document !== 'undefined') {
    document.addEventListener('pointerdown', onDocPointerDown, true);
  }
});

onBeforeUnmount(() => {
  if (typeof document !== 'undefined') {
    document.removeEventListener('pointerdown', onDocPointerDown, true);
  }
});
</script>

<template>
  <div
    v-if="hasWorkspaces"
    ref="rootRef"
    class="relative inline-flex"
    data-source-workspace-pill
  >
    <button
      type="button"
      class="ws-trigger lg-capsule inline-flex items-center gap-1.5 rounded-full border-0 font-semibold text-[var(--text-primary)] cursor-pointer am-tap"
      :class="compact ? 'h-7.5 px-2.5 text-[11.5px]' : 'h-8.5 px-3 text-[12.5px]'"
      :aria-expanded="open"
      data-source-workspace-trigger
      @click.stop="toggleMenu"
    >
      <span
        class="w-2 h-2 rounded-full shrink-0"
        :style="{ backgroundColor: activeAccent }"
      />
      <span class="truncate max-w-[128px]">{{ activeLabel }}</span>
      <Icon
        :icon="iconChevronDown"
        class="w-3.5 h-3.5 opacity-70 shrink-0 transition-transform duration-200"
        :class="{ 'rotate-180': open }"
      />
    </button>

    <Transition name="ws-pop">
      <div
        v-if="open"
        class="ws-menu lg-surface absolute top-[calc(100%+8px)] z-[65] w-[236px] rounded-[20px] p-1.5 shadow-xl"
        :class="align === 'right' ? 'right-0' : 'left-0'"
        data-source-workspace-menu
        @click.stop
      >
        <div class="px-2.5 pt-1 pb-1.5 text-[10.5px] font-bold uppercase tracking-wider text-[var(--text-tertiary)]">
          切换数据源工作区
        </div>

        <button
          type="button"
          class="w-full px-2.5 py-2 rounded-[13px] border-0 bg-transparent flex items-center gap-2.5 text-left transition-colors hover:bg-[var(--bg-subtle)] cursor-pointer"
          :class="plugins.activeWorkspaceKey === 'builtin' ? 'bg-[var(--bg-subtle)]/80' : ''"
          data-workspace-opt="builtin"
          @click="selectWorkspace('builtin')"
        >
          <span class="w-7 h-7 rounded-[10px] bg-[var(--bg-subtle)] am-accent-text inline-flex items-center justify-center shrink-0">
            <Icon :icon="iconMusic" class="w-4 h-4" />
          </span>
          <div class="min-w-0 flex-1">
            <div class="text-[13px] font-semibold text-[var(--text-primary)] truncate">默认曲库</div>
            <div class="text-[10.5px] text-[var(--text-secondary)] truncate">弥音原生主页与曲库</div>
          </div>
          <Icon
            v-if="plugins.activeWorkspaceKey === 'builtin'"
            :icon="iconCheck"
            class="w-4 h-4 am-accent-text shrink-0"
          />
        </button>

        <div class="my-1 mx-2 h-[0.5px] bg-[var(--hairline)]" />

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
            class="w-7 h-7 rounded-[10px] text-white inline-flex items-center justify-center shrink-0 shadow-2xs"
            :style="{ backgroundColor: ws.accentColor || '#3456be' }"
          >
            <Icon :icon="iconSparkles" class="w-3.5 h-3.5" />
          </span>
          <div class="min-w-0 flex-1">
            <div class="flex items-center gap-1.5 min-w-0">
              <span class="text-[13px] font-semibold text-[var(--text-primary)] truncate">{{ ws.label }}</span>
            </div>
            <div class="text-[10.5px] text-[var(--text-secondary)] truncate">
              {{ ws.badge || ws.pluginName }}
            </div>
          </div>
          <Icon
            v-if="plugins.activeWorkspaceKey === ws.key"
            :icon="iconCheck"
            class="w-4 h-4 am-accent-text shrink-0"
          />
        </button>
      </div>
    </Transition>
  </div>
</template>

<style scoped>
.ws-trigger {
  box-shadow: var(--lg-specular), 0 4px 14px rgba(15, 23, 42, 0.08);
}

.ws-pop-enter-active {
  transition: opacity 180ms ease, transform 220ms var(--spring-pop, cubic-bezier(0.34, 1.34, 0.64, 1));
}
.ws-pop-leave-active {
  transition: opacity 130ms ease, transform 150ms ease;
}
.ws-pop-enter-from,
.ws-pop-leave-to {
  opacity: 0;
  transform: translate3d(0, -6px, 0) scale(0.96);
}
</style>
