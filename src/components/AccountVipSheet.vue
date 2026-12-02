<script setup lang="ts">
import { computed, nextTick, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconCheck from '@iconify/icons-tabler/check';
import iconPlus from '@iconify/icons-tabler/plus';
import iconTrash from '@iconify/icons-tabler/trash';
import iconCrown from '@iconify/icons-tabler/crown';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import { useAccountsStore } from '@/stores/accounts';
import { usePluginsStore } from '@/stores/plugins';
import { useUiStore } from '@/stores/ui';
import { useI18n } from '@/i18n';
import { useDraggableSheet } from '@/composables/useDraggableSheet';
import { echoSystem } from '@/native/echoSystem';
import { resolvePluginVisual } from '@/services/plugins/pluginUiMeta';
import ListeningStatsChart from './ListeningStatsChart.vue';
import PluginHubTab from './PluginHubTab.vue';
import SettingsTabPanel from './SettingsTabPanel.vue';

type ProfileSectionTab = 'profile' | 'plugins' | 'settings';

const accounts = useAccountsStore();
const plugins = usePluginsStore();
const ui = useUiStore();
const { t } = useI18n();

const profileScrollRef = ref<HTMLElement | null>(null);
const pluginsScrollRef = ref<HTMLElement | null>(null);
const settingsScrollRef = ref<HTMLElement | null>(null);
const activeTab = ref<ProfileSectionTab>('profile');
const activeScrollRef = computed(() => {
  if (activeTab.value === 'plugins') return pluginsScrollRef.value;
  if (activeTab.value === 'settings') return settingsScrollRef.value;
  return profileScrollRef.value;
});
const showAccountSwitcher = ref(false);

const dragSheet = useDraggableSheet({
  detents: [0.60, 0.92],
  initialDetentIndex: 1,
  scrollElRef: activeScrollRef,
  onDismiss: () => {
    ui.accountSheetOpen = false;
  },
});

const sectionTabs = computed<Array<{ id: ProfileSectionTab; label: string }>>(() => [
  { id: 'profile', label: t('profile.tab.profile') },
  { id: 'plugins', label: t('profile.tab.plugins') },
  { id: 'settings', label: t('profile.tab.settings') },
]);

const activeTabIndex = computed(() => {
  const idx = sectionTabs.value.findIndex((item) => item.id === activeTab.value);
  return idx >= 0 ? idx : 0;
});

const tabThumbStyle = computed(() => {
  const idx = activeTabIndex.value;
  const leftPct = ((idx * 100) / 3).toFixed(4);
  const leftOffset = 4 - (idx * 8) / 3;
  const leftExpr =
    leftOffset >= 0
      ? `calc(${leftPct}% + ${leftOffset.toFixed(3)}px)`
      : `calc(${leftPct}% - ${Math.abs(leftOffset).toFixed(3)}px)`;
  return {
    width: 'calc(33.3333% - 2.667px)',
    left: leftExpr,
  };
});

function onPluginsScroll(e: Event) {
  const el = e.target as HTMLElement | null;
  if (el) plugins.saveHubScrollTop(el.scrollTop);
}

function switchTab(next: ProfileSectionTab) {
  if (activeTab.value === next) return;
  echoSystem.haptic('selection');
  activeTab.value = next;
  ui.accountSheetTab = next;
}

watch(
  () => ui.accountSheetTab,
  (nextTab) => {
    if (nextTab && activeTab.value !== nextTab) {
      activeTab.value = nextTab;
    }
  },
  { immediate: true },
);

watch(
  () => ui.accountSheetOpen,
  (open) => {
    if (open) {
      activeTab.value = ui.accountSheetTab || 'profile';
      dragSheet.reset();
      echoSystem.haptic('light');
      if (activeTab.value === 'plugins' && plugins.hubScrollTop > 0) {
        void nextTick(() => {
          if (pluginsScrollRef.value) {
            pluginsScrollRef.value.scrollTop = plugins.hubScrollTop;
          }
        });
      }
      if (accounts.activeAccount) {
        void accounts.refreshAccountProfile(accounts.activeAccount.userid);
      }
    }
  },
  { immediate: true },
);

const activeAcc = computed(() => accounts.activeAccount);

const genderLabel = computed(() => {
  const g = activeAcc.value?.gender;
  if (g === 1) return t('profile.genderMale');
  if (g === 0 || g === 2) return t('profile.genderFemale');
  return t('profile.genderSecret');
});

const regionLabel = computed(() => {
  const p = activeAcc.value?.province?.trim() || '';
  const c = activeAcc.value?.city?.trim() || '';
  if (p && c && p !== c) return `${p.replace(/[省市自治区]+$/, '')} · ${c.replace(/市$/, '')}`;
  return (p || c || '--').replace(/[省市自治区]+$/, '');
});

const shortRegionTag = computed(() => {
  const p = activeAcc.value?.province?.trim() || '';
  return p.replace(/[省市自治区特别行政区]+$/g, '');
});

const musicAgeLabel = computed(() => {
  const rt = activeAcc.value?.registerTime;
  if (!rt || rt <= 0) return '--';
  const start = new Date(rt > 1e11 ? rt : rt * 1000);
  const now = new Date();
  let years = now.getFullYear() - start.getFullYear();
  let months = now.getMonth() - start.getMonth();
  let days = now.getDate() - start.getDate();
  if (days < 0) {
    months -= 1;
    days += 30;
  }
  if (months < 0) {
    years -= 1;
    months += 12;
  }
  if (years < 0) return '--';
  if (years > 0) return t('profile.ageYM', { y: years, m: months });
  return t('profile.ageMD', { m: months, d: days });
});

const kugouListenDurationLabel = computed(() => {
  const mins = activeAcc.value?.listenDurationMin;
  if (!mins || mins <= 0) return '--';
  const days = Math.floor(mins / 1440);
  const hours = Math.floor((mins % 1440) / 60);
  const remMin = Math.floor(mins % 60);
  if (days > 0) return t('profile.durDH', { d: days, h: hours });
  if (hours > 0) return t('profile.durHM', { h: hours, m: remMin });
  return t('profile.durM', { m: remMin });
});
</script>

<template>
  <Transition name="lg-modal" appear>
    <div
      v-if="ui.accountSheetOpen"
      class="fixed inset-0 z-[75] flex flex-col justify-end lg-scrim"
      @click="ui.accountSheetOpen = false"
    >
      <div class="lg-sheet-slide" @click.stop>
        <div
          class="lg-sheet-panel rounded-t-[28px] flex flex-col overflow-hidden"
          :style="dragSheet.sheetStyle.value"
        >
          <!-- 120fps GPU-Draggable Handle, Header & iOS 3-Segment Tabs -->
          <div
            class="shrink-0 touch-none select-none cursor-grab active:cursor-grabbing"
            @touchstart="dragSheet.onHandleTouchStart"
            @touchmove="dragSheet.onHandleTouchMove"
            @touchend="dragSheet.onHandleTouchEnd"
            @touchcancel="dragSheet.onHandleTouchEnd"
          >
            <div class="pt-2.5 pb-1 flex justify-center">
              <div class="w-11 h-1.5 rounded-full bg-[var(--text-tertiary)]/55" />
            </div>

            <div class="flex items-center justify-between px-5 pt-0.5 pb-2.5">
              <span class="text-[20px] font-bold tracking-tight text-[var(--text-primary)]">{{ t('profile.header') }}</span>
              <button
                type="button"
                class="text-[16px] font-semibold am-accent-text bg-transparent border-0 px-1 py-1 am-tap"
                @click="ui.accountSheetOpen = false"
              >
                {{ t('common.done') }}
              </button>
            </div>

            <!-- iOS 26 Segmented Navigation Control with Flicker-Free Sliding Pill Thumb -->
            <div class="px-4 pb-3 am-hairline-b" @touchstart.stop>
              <div class="pt-seg-group grid-cols-3 !p-1 !rounded-[15px]">
                <div
                  class="pt-seg-thumb !top-1 !bottom-1 !rounded-[11px]"
                  :style="tabThumbStyle"
                />
                <button
                  v-for="tab in sectionTabs"
                  :key="tab.id"
                  type="button"
                  class="relative z-[1] h-8 rounded-[11px] text-[13px] font-semibold border-0 bg-transparent transition-colors duration-200"
                  :class="
                    activeTab === tab.id
                      ? 'text-[var(--text-primary)]'
                      : 'text-[var(--text-secondary)]'
                  "
                  @click="switchTab(tab.id)"
                >
                  {{ tab.label }}
                </button>
              </div>
            </div>
          </div>

          <!-- Persistent 3-Pane GPU Stage: ZERO unmount, ZERO blank gap, independent scroll -->
          <div class="pt-pane-stage">
              <!-- ==================== TAB 1: 档案统计 ==================== -->
              <div
                ref="profileScrollRef"
                class="pt-pane am-scroll px-4 pt-4 pb-[calc(var(--safe-bottom)+32px)] space-y-4"
                :class="activeTabIndex === 0 ? 'is-active' : 'is-before'"
                :aria-hidden="activeTabIndex !== 0"
                @touchstart.passive="dragSheet.onBodyTouchStart"
                @touchmove="dragSheet.onBodyTouchMove"
                @touchend.passive="dragSheet.onBodyTouchEnd"
                @touchcancel.passive="dragSheet.onBodyTouchEnd"
              >
              <section class="rounded-[22px] bg-[var(--bg-card)] overflow-hidden shadow-xs">
                <div v-if="!accounts.isLoggedIn" class="p-5 text-center">
                  <div class="w-14 h-14 rounded-full bg-[var(--bg-subtle)] mx-auto flex items-center justify-center am-accent-text mb-3">
                    <Icon :icon="iconCrown" class="w-7 h-7" />
                  </div>
                  <div class="text-[17px] font-semibold text-[var(--text-primary)]">{{ t('home.loginCardTitle') }}</div>
                  <p class="text-[13px] text-[var(--text-secondary)] mt-1">
                    {{ t('home.loginCardDesc') }}
                  </p>
                  <button
                    type="button"
                    class="mt-4 w-full h-11 rounded-[14px] am-accent-bg text-white text-[15px] font-semibold border-0 am-tap"
                    @click="ui.loginModalOpen = true"
                  >
                    {{ t('home.loginNow') }}
                  </button>
                </div>

                <div v-else-if="activeAcc" class="p-4 space-y-3.5">
                  <div class="flex items-center gap-3">
                    <div class="w-14 h-14 rounded-full overflow-hidden bg-[var(--bg-subtle)] shrink-0 ring-2 ring-[var(--accent)]/20 shadow-xs">
                      <img v-if="activeAcc.avatar" :src="activeAcc.avatar" class="w-full h-full object-cover" alt="" />
                      <div v-else class="w-full h-full flex items-center justify-center text-[18px] font-bold text-[var(--text-secondary)]">
                        {{ activeAcc.nickname.slice(0, 1) }}
                      </div>
                    </div>

                    <div class="min-w-0 flex-1">
                      <div class="flex items-center gap-1.5 min-w-0">
                        <span class="text-[18px] font-bold text-[var(--text-primary)] truncate">{{ activeAcc.nickname }}</span>
                        <span
                          v-if="activeAcc.isVip || activeAcc.tvipEndTime"
                          class="px-1.5 py-0.5 rounded-md text-[10px] font-extrabold bg-gradient-to-r from-[#fa243c] to-[#ff6b4a] text-white shrink-0 leading-none"
                        >
                          VIP
                        </span>
                        <span
                          v-if="shortRegionTag"
                          class="px-1.5 py-0.5 rounded-md text-[10px] font-medium bg-[var(--bg-subtle)] text-[var(--text-secondary)] shrink-0 leading-none"
                        >
                          {{ shortRegionTag }}
                        </span>
                      </div>

                      <div class="mt-1 flex items-center gap-2 whitespace-nowrap overflow-hidden">
                        <span class="text-[12px] text-[var(--text-secondary)] tabular-nums truncate">
                          UID {{ activeAcc.userid }}
                        </span>
                        <span
                          v-if="activeAcc.tvipEndTime"
                          class="text-[11px] text-[var(--text-tertiary)] tabular-nums truncate"
                        >
                          · {{ activeAcc.tvipEndTime.slice(0, 10) }}
                        </span>
                      </div>
                    </div>

                    <button
                      type="button"
                      class="px-2.5 h-8 rounded-full bg-[var(--bg-subtle)] text-[12px] font-semibold text-[var(--text-secondary)] border-0 inline-flex items-center gap-0.5 am-tap shrink-0"
                      @click="showAccountSwitcher = !showAccountSwitcher"
                    >
                      <span>{{ t('profile.switch') }}</span>
                      <Icon
                        :icon="iconChevronDown"
                        class="w-3.5 h-3.5 transition-transform"
                        :class="{ 'rotate-180': showAccountSwitcher }"
                      />
                    </button>
                  </div>

                  <div v-if="showAccountSwitcher" class="rounded-2xl bg-[var(--bg-subtle)]/70 divide-y divide-[var(--hairline)] overflow-hidden">
                    <div
                      v-for="acc in accounts.accounts"
                      :key="acc.userid"
                      class="flex items-center gap-2.5 px-3 py-2.5 cursor-pointer"
                      @click="echoSystem.haptic('selection'); accounts.switchAccount(acc.userid); showAccountSwitcher = false"
                    >
                      <div class="w-8 h-8 rounded-full overflow-hidden bg-[var(--bg-card)] shrink-0">
                        <img v-if="acc.avatar" :src="acc.avatar" class="w-full h-full object-cover" alt="" />
                      </div>
                      <div class="min-w-0 flex-1">
                        <div class="text-[14px] font-semibold text-[var(--text-primary)] truncate">{{ acc.nickname }}</div>
                        <div class="text-[11px] text-[var(--text-secondary)] truncate">
                          {{ acc.tvipEndTime ? `VIP ${acc.tvipEndTime.slice(0, 10)}` : `UID ${acc.userid}` }}
                        </div>
                      </div>
                      <Icon v-if="acc.userid === activeAcc.userid" :icon="iconCheck" class="w-4 h-4 am-accent-text shrink-0" />
                      <button
                        type="button"
                        class="w-7 h-7 rounded-full bg-transparent border-0 flex items-center justify-center text-[var(--text-tertiary)]"
                        @click.stop="accounts.removeAccount(acc.userid)"
                      >
                        <Icon :icon="iconTrash" class="w-3.5 h-3.5" />
                      </button>
                    </div>
                    <button
                      type="button"
                      class="w-full h-10 px-3 flex items-center justify-center gap-1.5 bg-transparent border-0 text-[13px] font-semibold am-accent-text am-tap"
                      @click="ui.loginModalOpen = true"
                    >
                      <Icon :icon="iconPlus" class="w-4 h-4" />
                      <span>{{ t('profile.addAccount') }}</span>
                    </button>
                  </div>

                  <div class="grid grid-cols-5 divide-x divide-[var(--hairline)] py-2.5 rounded-2xl bg-[var(--bg-subtle)]/55 text-center">
                    <div>
                      <div class="text-[14px] font-bold text-[var(--text-primary)] tabular-nums">Lv.{{ activeAcc.pGrade ?? '--' }}</div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.level') }}</div>
                    </div>
                    <div>
                      <div class="text-[14px] font-bold text-[var(--text-primary)] tabular-nums">{{ activeAcc.friends ?? '--' }}</div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.friends') }}</div>
                    </div>
                    <div>
                      <div class="text-[14px] font-bold text-[var(--text-primary)] tabular-nums">{{ activeAcc.follows ?? '--' }}</div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.follows') }}</div>
                    </div>
                    <div>
                      <div class="text-[14px] font-bold text-[var(--text-primary)] tabular-nums">{{ activeAcc.fans ?? '--' }}</div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.fans') }}</div>
                    </div>
                    <div>
                      <div class="text-[14px] font-bold text-[var(--text-primary)] tabular-nums">{{ activeAcc.visitors ?? '--' }}</div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.visitors') }}</div>
                    </div>
                  </div>

                  <div class="grid grid-cols-3 gap-2 text-center">
                    <div class="rounded-xl bg-[var(--bg-subtle)]/40 py-2 px-1.5">
                      <div class="text-[12.5px] font-bold text-[var(--text-primary)] truncate">
                        {{ genderLabel }} · {{ regionLabel }}
                      </div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.region') }}</div>
                    </div>
                    <div class="rounded-xl bg-[var(--bg-subtle)]/40 py-2 px-1.5">
                      <div class="text-[12.5px] font-bold text-[var(--text-primary)] tabular-nums truncate">
                        {{ musicAgeLabel }}
                      </div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.musicAge') }}</div>
                    </div>
                    <div class="rounded-xl bg-[var(--bg-subtle)]/40 py-2 px-1.5">
                      <div class="text-[12.5px] font-bold text-[var(--text-primary)] tabular-nums truncate">
                        {{ kugouListenDurationLabel }}
                      </div>
                      <div class="text-[10px] text-[var(--text-secondary)] mt-0.5">{{ t('profile.accountListen') }}</div>
                    </div>
                  </div>
                </div>
              </section>

              <!-- Pinned Extension Quick-Launch Capsules (zero space when none pinned) -->
              <section v-if="plugins.pinnedPanelPlugins.length" class="space-y-1.5" data-pinned-plugin-bar>
                <div class="text-[11.5px] font-semibold uppercase tracking-wide text-[var(--text-secondary)] px-2">
                  {{ t('plugins.pinnedQuickBar') }}
                </div>
                <div class="am-hscroll flex items-center gap-2 pb-0.5">
                  <button
                    v-for="item in plugins.pinnedPanelPlugins"
                    :key="item.manifest.id"
                    type="button"
                    class="h-10 pl-2 pr-3.5 rounded-full bg-[var(--bg-card)] shadow-xs border-0 inline-flex items-center gap-2 shrink-0 am-tap"
                    @click="echoSystem.haptic('light'); plugins.openPluginDetail(item.manifest.id)"
                  >
                    <span
                      class="w-6.5 h-6.5 rounded-full bg-gradient-to-br flex items-center justify-center text-white shrink-0"
                      :class="resolvePluginVisual(item.manifest).gradientClass"
                    >
                      <Icon :icon="resolvePluginVisual(item.manifest).icon" class="w-3.5 h-3.5" />
                    </span>
                    <span class="text-[13px] font-semibold text-[var(--text-primary)] whitespace-nowrap">
                      {{ item.manifest.name }}
                    </span>
                    <span
                      v-if="plugins.getBadge(item.manifest.id)"
                      class="px-1.5 py-0.5 rounded-full text-[10px] font-semibold whitespace-nowrap"
                      :class="
                        plugins.getBadge(item.manifest.id)?.tone === 'success'
                          ? 'bg-[#34c759]/14 text-[#239941]'
                          : plugins.getBadge(item.manifest.id)?.tone === 'warning'
                            ? 'bg-[#ff9500]/14 text-[#c97200]'
                            : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                      "
                    >
                      {{ plugins.getBadge(item.manifest.id)?.text }}
                    </span>
                  </button>
                </div>
              </section>

              <ListeningStatsChart />
              </div>

              <!-- ==================== TAB 2: 扩展插件 (melune-ext/v1) ==================== -->
              <div
                ref="pluginsScrollRef"
                class="pt-pane am-scroll px-4 pt-4 pb-[calc(var(--safe-bottom)+32px)] space-y-4"
                :class="activeTabIndex === 1 ? 'is-active' : activeTabIndex > 1 ? 'is-before' : 'is-after'"
                :aria-hidden="activeTabIndex !== 1"
                @scroll.passive="onPluginsScroll"
                @touchstart.passive="dragSheet.onBodyTouchStart"
                @touchmove="dragSheet.onBodyTouchMove"
                @touchend.passive="dragSheet.onBodyTouchEnd"
                @touchcancel.passive="dragSheet.onBodyTouchEnd"
              >
                <PluginHubTab :visible="ui.accountSheetOpen && activeTab === 'plugins'" />
              </div>

              <!-- ==================== TAB 3: 偏好设置 ==================== -->
              <div
                ref="settingsScrollRef"
                class="pt-pane am-scroll px-4 pt-4 pb-[calc(var(--safe-bottom)+32px)] space-y-4"
                :class="activeTabIndex === 2 ? 'is-active' : 'is-after'"
                :aria-hidden="activeTabIndex !== 2"
                @touchstart.passive="dragSheet.onBodyTouchStart"
                @touchmove="dragSheet.onBodyTouchMove"
                @touchend.passive="dragSheet.onBodyTouchEnd"
                @touchcancel.passive="dragSheet.onBodyTouchEnd"
              >
                <SettingsTabPanel
                  :active="ui.accountSheetOpen && activeTab === 'settings'"
                  @switch-to-plugins="switchTab('plugins')"
                />
              </div>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>
