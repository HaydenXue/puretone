<script setup lang="ts">
import { useAccountsStore } from '@/stores/accounts';
import { Icon } from '@iconify/vue';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';

const accounts = useAccountsStore();
</script>

<template>
  <Transition name="lg-dialog" appear>
    <div
      v-if="accounts.pendingChallenge"
      class="fixed inset-0 z-[95] flex items-center justify-center px-6 lg-scrim"
    >
      <div
        class="w-full max-w-sm rounded-[24px] lg-sheet-panel lg-dialog-card p-5 shadow-2xl overflow-hidden min-w-0"
        data-verification-modal-card
      >
        <div class="w-12 h-12 rounded-full bg-[var(--bg-subtle)] flex items-center justify-center am-accent-text mx-auto mb-3">
          <Icon :icon="iconShieldCheck" class="w-6 h-6" />
        </div>
        <h3 class="text-[18px] font-bold text-center text-[var(--text-primary)]">酷狗安全验证</h3>
        <div
          v-if="accounts.pendingChallenge.sourceLabel || accounts.pendingChallenge.route"
          class="mt-2 flex justify-center min-w-0"
        >
          <span
            class="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full bg-[var(--bg-subtle)] text-[11.5px] font-medium text-[var(--text-secondary)] max-w-full overflow-hidden"
            data-verification-source
          >
            <span class="truncate">触发来源：{{ accounts.pendingChallenge.sourceLabel || '酷狗接口' }}</span>
            <span
              v-if="accounts.pendingChallenge.route"
              class="font-mono text-[10.5px] opacity-75 shrink-0"
            >
              ({{ accounts.pendingChallenge.route }})
            </span>
          </span>
        </div>
        <div
          v-if="accounts.pendingChallenge.eventId"
          class="mt-2.5 px-2.5 py-1.5 rounded-[10px] bg-[var(--bg-subtle)] text-center overflow-hidden"
          data-verification-event-pill
        >
          <div class="text-[10.5px] text-[var(--text-tertiary)] leading-tight">风控事件编号</div>
          <div
            class="font-mono text-[11px] text-[var(--text-secondary)] mt-0.5 leading-snug break-all"
            style="overflow-wrap: anywhere; word-break: break-all;"
          >
            {{ accounts.pendingChallenge.eventId }}
          </div>
        </div>
        <p class="text-[13px] text-[var(--text-secondary)] text-center mt-2.5 leading-relaxed">
          酷狗风控要求完成安全校验。请在酷狗概念版完成一次验证后点击「重试请求」；点「取消」后 60 秒内不再重复弹出。
        </p>

        <div class="grid grid-cols-2 gap-2.5 mt-5">
          <button
            type="button"
            class="h-11 rounded-[12px] bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[15px] font-semibold border-0 am-tap"
            @click="accounts.resolveVerification(false)"
          >
            取消
          </button>
          <button
            type="button"
            class="h-11 rounded-[12px] am-accent-bg text-[var(--accent-fg)] text-[15px] font-semibold border-0 am-tap"
            @click="accounts.resolveVerification(true)"
          >
            重试请求
          </button>
        </div>
      </div>
    </div>
  </Transition>
</template>
