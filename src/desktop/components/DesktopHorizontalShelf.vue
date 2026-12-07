<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue';
import { Icon } from '@iconify/vue';
import iconChevronLeft from '@iconify/icons-tabler/chevron-left';
import iconChevronRight from '@iconify/icons-tabler/chevron-right';

withDefaults(
  defineProps<{
    title: string;
    actionLabel?: string;
    clickableTitle?: boolean;
  }>(),
  {
    actionLabel: '',
    clickableTitle: false,
  },
);

const emit = defineEmits<{
  'title-click': [];
  'action-click': [];
}>();

const scrollerRef = ref<HTMLElement | null>(null);
const canScrollLeft = ref(false);
const canScrollRight = ref(false);
let resizeObserver: ResizeObserver | null = null;

function updateScrollBounds() {
  const el = scrollerRef.value;
  if (!el) return;
  canScrollLeft.value = el.scrollLeft > 6;
  canScrollRight.value = el.scrollLeft + el.clientWidth < el.scrollWidth - 6;
}

function scrollByPage(direction: -1 | 1) {
  const el = scrollerRef.value;
  if (!el) return;
  const delta = Math.max(260, Math.round(el.clientWidth * 0.78)) * direction;
  el.scrollBy({ left: delta, behavior: 'smooth' });
}

onMounted(() => {
  updateScrollBounds();
  if (typeof ResizeObserver !== 'undefined' && scrollerRef.value) {
    resizeObserver = new ResizeObserver(() => updateScrollBounds());
    resizeObserver.observe(scrollerRef.value);
  }
});

onUnmounted(() => {
  resizeObserver?.disconnect();
  resizeObserver = null;
});
</script>

<template>
  <section class="group/shelf relative" data-desktop-horizontal-shelf>
    <div class="flex items-baseline justify-between gap-3 mb-3.5">
      <button
        v-if="clickableTitle"
        type="button"
        class="dt-apple-section-title inline-flex items-center gap-1 bg-transparent border-0 p-0 hover:am-accent-text cursor-pointer transition-colors"
        @click="emit('title-click')"
      >
        <span>{{ title }}</span>
        <Icon :icon="iconChevronRight" class="w-4.5 h-4.5 text-[var(--text-tertiary)] translate-y-[0.5px]" />
      </button>
      <h2 v-else class="dt-apple-section-title">
        {{ title }}
      </h2>

      <div class="flex items-center gap-2 shrink-0">
        <slot name="header-extra" />
        <button
          v-if="actionLabel"
          type="button"
          class="text-[12.5px] font-semibold am-accent-text hover:underline bg-transparent border-0 p-0 cursor-pointer"
          @click="emit('action-click')"
        >
          {{ actionLabel }}
        </button>
      </div>
    </div>

    <div class="relative">
      <button
        v-if="canScrollLeft"
        type="button"
        class="dt-popover dt-spring-press absolute -left-3 top-[42%] -translate-y-1/2 z-20 w-8 h-8 rounded-full flex items-center justify-center text-[var(--text-primary)] opacity-0 group-hover/shelf:opacity-100 transition-opacity cursor-pointer"
        aria-label="向左滚动"
        @click="scrollByPage(-1)"
      >
        <Icon :icon="iconChevronLeft" class="w-4.5 h-4.5" />
      </button>

      <div
        ref="scrollerRef"
        class="dt-no-scrollbar flex gap-4 overflow-x-auto scroll-smooth pb-1"
        @scroll.passive="updateScrollBounds"
      >
        <slot />
      </div>

      <button
        v-if="canScrollRight"
        type="button"
        class="dt-popover dt-spring-press absolute -right-3 top-[42%] -translate-y-1/2 z-20 w-8 h-8 rounded-full flex items-center justify-center text-[var(--text-primary)] opacity-0 group-hover/shelf:opacity-100 transition-opacity cursor-pointer"
        aria-label="向右滚动"
        @click="scrollByPage(1)"
      >
        <Icon :icon="iconChevronRight" class="w-4.5 h-4.5" />
      </button>
    </div>
  </section>
</template>
