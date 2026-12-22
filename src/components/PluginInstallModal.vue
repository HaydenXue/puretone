<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { Icon } from '@iconify/vue';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconPuzzle from '@iconify/icons-tabler/puzzle';
import iconPackage from '@iconify/icons-tabler/package';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconChevronDown from '@iconify/icons-tabler/chevron-down';
import iconFileCode from '@iconify/icons-tabler/file-code';
import { usePluginsStore } from '@/stores/plugins';
import { useI18n } from '@/i18n';
import { PLUGIN_PERMISSION_META, pluginVisualSurfaceStyle, resolvePluginVisual } from '@/services/plugins/pluginUiMeta';

const plugins = usePluginsStore();
const { t } = useI18n();

const review = computed(() => plugins.pendingReview);
const localImport = computed(() => plugins.pendingLocalImport);
const isInstalling = computed(() => Boolean(plugins.installingId));
const visual = computed(() => (review.value ? resolvePluginVisual(review.value.manifest) : null));
const singleLocal = computed(() =>
  localImport.value && localImport.value.bundles.length === 1 ? localImport.value.bundles[0] : null,
);
const singleLocalVisual = computed(() =>
  singleLocal.value ? resolvePluginVisual(singleLocal.value.manifest) : null,
);
const compatibleLocalCount = computed(
  () => localImport.value?.bundles.filter((b) => b.compatible).length || 0,
);
const showTechDetails = ref(false);
const showLocalSha = ref(false);
const PERM_LABELS = PLUGIN_PERMISSION_META;

watch(
  () => plugins.pendingReview,
  () => {
    showTechDetails.value = plugins.developerMode;
  },
  { immediate: true },
);

watch(
  () => plugins.pendingLocalImport,
  () => {
    showLocalSha.value = plugins.developerMode;
  },
  { immediate: true },
);
</script>

<template>
  <!-- Online Registry Install Review Modal -->
  <Transition name="lg-dialog" appear>
    <div
      v-if="review && !localImport"
      class="fixed inset-0 z-[102] flex items-center justify-center p-4 lg-scrim"
      @click="!isInstalling && plugins.cancelInstallReview()"
    >
      <div
        class="lg-sheet-panel lg-dialog-card w-full max-w-md rounded-[26px] p-5 shadow-2xl space-y-4"
        @click.stop
      >
        <div class="flex items-center gap-3.5">
          <div
            class="w-12 h-12 rounded-[16px] flex items-center justify-center text-white shadow-sm shrink-0"
            :style="pluginVisualSurfaceStyle(visual)"
          >
            <Icon :icon="visual?.icon || iconPuzzle" class="w-6 h-6" />
          </div>
          <div class="min-w-0 flex-1">
            <h3 class="text-[18px] font-bold text-[var(--text-primary)] truncate m-0">
              {{ review.manifest.name }}
            </h3>
            <div class="text-[12.5px] text-[var(--text-secondary)] mt-0.5 truncate">
              {{ review.isUpdate ? t('plugins.confirmUpdate') : t('plugins.confirmInstall') }}
              <span v-if="plugins.developerMode"> · v{{ review.manifest.version }}</span>
            </div>
          </div>
        </div>

        <p class="text-[13px] leading-relaxed text-[var(--text-secondary)] m-0">
          {{ review.manifest.tagline || review.manifest.description }}
        </p>

        <!-- Clean Verified Safety Badge (always friendly for normal users) -->
        <div class="rounded-2xl bg-[#34c759]/10 px-3.5 py-2.5 flex items-center justify-between gap-2">
          <div class="flex items-center gap-2 min-w-0">
            <Icon :icon="iconShieldCheck" class="w-4.5 h-4.5 text-[var(--tone-success-fg)] shrink-0" />
            <span class="text-[12.5px] font-semibold text-[var(--tone-success-fg)] truncate">
              {{ t('plugins.safeVerifiedPill') }}
            </span>
          </div>
          <button
            v-if="!plugins.developerMode"
            type="button"
            class="text-[11.5px] font-medium text-[var(--text-secondary)] bg-transparent border-0 inline-flex items-center gap-0.5 shrink-0"
            @click="showTechDetails = !showTechDetails"
          >
            <span>{{ showTechDetails ? '收起' : '详情' }}</span>
            <Icon
              :icon="iconChevronDown"
              class="w-3.5 h-3.5 transition-transform"
              :class="{ 'rotate-180': showTechDetails }"
            />
          </button>
        </div>

        <!-- Technical Audit (auto-shown in Developer Mode or on-demand in Consumer Mode) -->
        <div v-if="showTechDetails || plugins.developerMode" class="space-y-2.5">
          <div class="rounded-2xl bg-[var(--bg-card)] px-3.5 py-2.5">
            <div class="text-[11px] font-semibold text-[var(--text-primary)]">{{ t('plugins.sha256Verify') }}</div>
            <div class="text-[10.5px] font-mono text-[var(--text-tertiary)] truncate mt-0.5">
              {{ review.manifest.sha256 }}
            </div>
          </div>

          <div class="rounded-2xl bg-[var(--bg-card)] divide-y divide-[var(--hairline)] max-h-[26vh] am-scroll overflow-hidden">
            <div v-for="perm in review.manifest.permissions" :key="perm" class="px-3.5 py-2">
              <div class="text-[12.5px] font-semibold text-[var(--text-primary)]">
                {{ PERM_LABELS[perm]?.label || perm }}
              </div>
              <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
                {{ PERM_LABELS[perm]?.desc || perm }}
              </div>
            </div>
          </div>
        </div>

        <p
          class="text-[11px] leading-relaxed text-[var(--text-tertiary)] bg-[var(--bg-subtle)]/65 rounded-xl px-3 py-2 m-0"
          data-third-party-plugin-disclaimer
        >
          免责声明：弥音仅提供开放协议与沙箱运行环境，第三方插件及外部扩展源均与弥音及作者无关，请仅安装来自可信开发者的扩展。
        </p>

        <div class="grid grid-cols-2 gap-2.5 pt-1">
          <button
            type="button"
            class="h-11 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[14px] font-semibold border-0 am-tap"
            :disabled="isInstalling"
            @click="plugins.cancelInstallReview()"
          >
            {{ t('common.cancel') }}
          </button>
          <button
            type="button"
            class="h-11 rounded-full am-accent-bg text-[var(--accent-fg)] text-[14px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap"
            :disabled="isInstalling"
            @click="plugins.confirmPendingInstall()"
          >
            <Icon v-if="isInstalling" :icon="iconRefresh" class="w-4 h-4 animate-spin" />
            <span>{{ isInstalling ? t('plugins.verifying') : review.isUpdate ? t('plugins.updateNow') : t('plugins.installNow') }}</span>
          </button>
        </div>
      </div>
    </div>
  </Transition>

  <!-- Local Offline .melune Bundle / Pack Confirmation Modal -->
  <Transition name="lg-dialog" appear>
    <div
      v-if="localImport"
      class="fixed inset-0 z-[104] flex items-center justify-center p-4 lg-scrim"
      data-local-plugin-import-modal
      @click="!isInstalling && plugins.cancelLocalImportReview()"
    >
      <div
        class="lg-sheet-panel lg-dialog-card melune-import-card w-full max-w-md max-h-[84vh] rounded-[26px] p-5 shadow-2xl flex flex-col gap-3.5 overflow-hidden border border-[var(--hairline)]"
        @click.stop
      >
        <!-- Single .melune Plugin Header -->
        <template v-if="singleLocal">
          <div class="flex items-center gap-3.5">
            <div
              class="w-12 h-12 rounded-[16px] flex items-center justify-center text-white shadow-sm shrink-0"
              :style="pluginVisualSurfaceStyle(singleLocalVisual)"
            >
              <Icon :icon="singleLocalVisual?.icon || iconPuzzle" class="w-6 h-6" />
            </div>
            <div class="min-w-0 flex-1">
              <div class="flex items-center gap-2 min-w-0">
                <h3 class="text-[18px] font-bold text-[var(--text-primary)] truncate m-0">
                  {{ singleLocal.manifest.name }}
                </h3>
                <span class="px-2 py-0.5 rounded-full bg-[var(--bg-subtle)] text-[11px] font-mono font-semibold text-[var(--text-secondary)] shrink-0">
                  v{{ singleLocal.manifest.version }}
                </span>
              </div>
              <div class="text-[12px] text-[var(--text-secondary)] mt-0.5 truncate">
                {{ singleLocal.isUpdate ? '覆盖更新已安装的本地插件' : '安装本地离线插件' }} · {{ singleLocal.manifest.author }}
              </div>
            </div>
          </div>

          <div class="flex items-center gap-1.5 px-3 py-1.5 rounded-xl bg-[var(--bg-subtle)] text-[11.5px] text-[var(--text-secondary)] min-w-0">
            <Icon :icon="iconFileCode" class="w-3.5 h-3.5 am-accent-text shrink-0" />
            <span class="font-mono truncate">{{ localImport.fileName }}</span>
          </div>

          <p class="text-[13px] leading-relaxed text-[var(--text-secondary)] m-0">
            {{ singleLocal.manifest.tagline || singleLocal.manifest.description }}
          </p>

          <div class="rounded-2xl bg-[#34c759]/10 px-3.5 py-2.5 flex items-center justify-between gap-2">
            <div class="flex items-center gap-2 min-w-0">
              <Icon :icon="iconShieldCheck" class="w-4.5 h-4.5 text-[var(--tone-success-fg)] shrink-0" />
              <span class="text-[12px] font-semibold text-[var(--tone-success-fg)] truncate">
                SHA-256 校验通过 · 纯本地离线包
              </span>
            </div>
            <button
              type="button"
              class="text-[11px] font-medium text-[var(--text-secondary)] bg-transparent border-0 inline-flex items-center gap-0.5 shrink-0"
              @click="showLocalSha = !showLocalSha"
            >
              <span>{{ showLocalSha ? '收起摘要' : '校验摘要' }}</span>
              <Icon
                :icon="iconChevronDown"
                class="w-3.5 h-3.5 transition-transform"
                :class="{ 'rotate-180': showLocalSha }"
              />
            </button>
          </div>

          <div v-if="showLocalSha" class="rounded-2xl bg-[var(--bg-card)] px-3.5 py-2">
            <div class="text-[10.5px] font-semibold text-[var(--text-secondary)]">SHA-256</div>
            <div class="text-[10.5px] font-mono text-[var(--text-tertiary)] break-all mt-0.5">
              {{ singleLocal.sha256 }}
            </div>
          </div>

          <div
            v-if="!singleLocal.compatible"
            class="rounded-2xl px-3.5 py-2.5 text-[12px] font-medium pt-tone-warning"
          >
            当前弥音版本过低，该插件需要 v{{ singleLocal.manifest.minAppVersion }} 及以上版本。
          </div>

          <!-- Always display declared permissions for security review -->
          <div class="space-y-1.5 min-h-0 flex flex-col">
            <div class="text-[11.5px] font-semibold text-[var(--text-secondary)] px-0.5">
              声明权限（{{ singleLocal.manifest.permissions.length }} 项）
            </div>
            <div class="rounded-2xl bg-[var(--bg-card)] divide-y divide-[var(--hairline)] max-h-[26vh] am-scroll melune-modal-scroll overflow-y-auto">
              <div v-for="perm in singleLocal.manifest.permissions" :key="perm" class="px-3.5 py-2">
                <div class="text-[12.5px] font-semibold text-[var(--text-primary)]">
                  {{ PERM_LABELS[perm]?.label || perm }}
                </div>
                <div class="text-[11px] text-[var(--text-secondary)] leading-snug mt-0.5">
                  {{ PERM_LABELS[perm]?.desc || perm }}
                </div>
              </div>
              <div
                v-if="!singleLocal.manifest.permissions.length"
                class="px-3.5 py-2.5 text-[12px] text-[var(--text-secondary)]"
              >
                该插件未申请额外敏感权限
              </div>
            </div>
          </div>
        </template>

        <!-- Multi-Plugin .melune Pack Header & List -->
        <template v-else>
          <div class="flex items-center gap-3.5">
            <div class="w-12 h-12 rounded-[16px] am-accent-bg text-[var(--accent-fg)] flex items-center justify-center shadow-sm shrink-0">
              <Icon :icon="iconPackage" class="w-6 h-6" />
            </div>
            <div class="min-w-0 flex-1">
              <h3 class="text-[18px] font-bold text-[var(--text-primary)] truncate m-0">
                导入离线插件合集
              </h3>
              <div class="text-[12.5px] text-[var(--text-secondary)] mt-0.5 truncate">
                共包含 {{ localImport.bundles.length }} 款插件 · 纯本地离线安装
              </div>
            </div>
          </div>

          <div class="flex items-center gap-1.5 px-3 py-1.5 rounded-xl bg-[var(--bg-subtle)] text-[11.5px] text-[var(--text-secondary)] min-w-0">
            <Icon :icon="iconFileCode" class="w-3.5 h-3.5 am-accent-text shrink-0" />
            <span class="font-mono truncate">{{ localImport.fileName }}</span>
          </div>

          <div class="rounded-2xl bg-[#34c759]/10 px-3.5 py-2 flex items-center gap-2">
            <Icon :icon="iconShieldCheck" class="w-4.5 h-4.5 text-[var(--tone-success-fg)] shrink-0" />
            <span class="text-[12px] font-semibold text-[var(--tone-success-fg)] truncate">
              全部 {{ localImport.bundles.length }} 款已通过 SHA-256 完整性校验
            </span>
          </div>

          <div class="rounded-2xl bg-[var(--bg-card)] divide-y divide-[var(--hairline)] max-h-[38vh] am-scroll melune-modal-scroll overflow-y-auto">
            <div
              v-for="item in localImport.bundles"
              :key="item.manifest.id"
              class="px-3.5 py-2.5 space-y-1.5"
            >
              <div class="flex items-center gap-2.5 min-w-0">
                <div
                  class="w-8 h-8 rounded-[10px] flex items-center justify-center text-white shrink-0"
                  :style="pluginVisualSurfaceStyle(resolvePluginVisual(item.manifest))"
                >
                  <Icon :icon="resolvePluginVisual(item.manifest).icon" class="w-4 h-4" />
                </div>
                <div class="min-w-0 flex-1">
                  <div class="flex items-center gap-1.5 min-w-0">
                    <span class="text-[13px] font-semibold text-[var(--text-primary)] truncate">
                      {{ item.manifest.name }}
                    </span>
                    <span class="text-[10.5px] font-mono text-[var(--text-tertiary)] shrink-0">
                      v{{ item.manifest.version }}
                    </span>
                  </div>
                  <div class="text-[11px] text-[var(--text-secondary)] truncate">
                    {{ item.manifest.tagline || item.manifest.description }}
                  </div>
                </div>
                <span
                  class="px-2 py-0.5 rounded-full text-[10px] font-semibold shrink-0"
                  :class="
                    !item.compatible
                      ? 'pt-tone-warning'
                      : item.isUpdate
                        ? 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
                        : 'pt-tone-success'
                  "
                >
                  {{ !item.compatible ? '需升级弥音' : item.isUpdate ? '覆盖更新' : '新安装' }}
                </span>
              </div>
              <div v-if="item.manifest.permissions.length" class="flex flex-wrap gap-1 pl-10">
                <span
                  v-for="perm in item.manifest.permissions"
                  :key="perm"
                  class="px-1.5 py-0.5 rounded-md bg-[var(--bg-subtle)] text-[10px] text-[var(--text-secondary)]"
                >
                  {{ PERM_LABELS[perm]?.label || perm }}
                </span>
              </div>
            </div>
          </div>
        </template>

        <p
          class="text-[11px] leading-relaxed text-[var(--text-tertiary)] bg-[var(--bg-subtle)]/65 rounded-xl px-3 py-2 m-0 shrink-0"
          data-third-party-plugin-disclaimer
        >
          免责声明：弥音仅提供开放协议与沙箱运行环境，第三方插件及离线包均由对应开发者独立提供，与弥音及作者无关，请仅安装可信来源。
        </p>

        <!-- Action Buttons -->
        <div class="grid grid-cols-2 gap-2.5 pt-1 shrink-0">
          <button
            type="button"
            class="h-11 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[14px] font-semibold border-0 am-tap"
            :disabled="isInstalling"
            data-local-plugin-cancel-btn
            @click="plugins.cancelLocalImportReview()"
          >
            {{ t('common.cancel') }}
          </button>
          <button
            type="button"
            class="h-11 rounded-full am-accent-bg text-[var(--accent-fg)] text-[14px] font-semibold border-0 flex items-center justify-center gap-1.5 am-tap disabled:opacity-45"
            :disabled="isInstalling || compatibleLocalCount === 0"
            data-local-plugin-confirm-btn
            @click="plugins.confirmLocalPluginImport()"
          >
            <Icon v-if="isInstalling" :icon="iconRefresh" class="w-4 h-4 animate-spin" />
            <span v-if="isInstalling">正在安装…</span>
            <span v-else-if="singleLocal">{{ singleLocal.isUpdate ? '确认覆盖更新' : '确认安装' }}</span>
            <span v-else>确认导入 {{ compatibleLocalCount }} 款</span>
          </button>
        </div>
      </div>
    </div>
  </Transition>
</template>

<style scoped>
.melune-import-card {
  background: var(--bg-elevated, var(--lg-sheet-bg));
  -webkit-backdrop-filter: blur(24px);
  backdrop-filter: blur(24px);
}
.melune-modal-scroll {
  scrollbar-width: none;
  -ms-overflow-style: none;
}
.melune-modal-scroll::-webkit-scrollbar {
  display: none;
  width: 0;
  height: 0;
}
</style>
