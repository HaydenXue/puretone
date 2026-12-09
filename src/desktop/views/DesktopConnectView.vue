<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { Icon } from '@iconify/vue';
import iconDeviceMobile from '@iconify/icons-tabler/device-mobile';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconCheck from '@iconify/icons-tabler/check';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconWifi from '@iconify/icons-tabler/wifi';
import iconCopy from '@iconify/icons-tabler/copy';
import iconFolderOpen from '@iconify/icons-tabler/folder-open';
import iconServer from '@iconify/icons-tabler/server';
import iconDisc from '@iconify/icons-tabler/disc';
import iconArrowRight from '@iconify/icons-tabler/arrow-right';
import iconPlugOff from '@iconify/icons-tabler/plug-off';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { executeFullWebDavSync } from '@/services/sync/meluneSyncRunner';
import { WEBDAV_PRESETS, type WebDavPresetId } from '@/services/sync/webdavSyncService';
import { useAccountsStore } from '@/stores/accounts';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';
import { tauriSystemBridge } from '@/platform/tauriBridges';
import { buildQrSvgPath } from '@/utils/qrSvg';
import DesktopSegmentedGlider from '../components/DesktopSegmentedGlider.vue';

defineOptions({ name: 'DesktopConnectView' });

type ConnectTab = 'lan' | 'cloud';

const router = useRouter();
const connect = useConnectStore();
const accounts = useAccountsStore();
const ui = useUiStore();

const activeTab = ref<ConnectTab>('lan');
const tabDirection = ref<'forward' | 'backward'>('forward');
const syncingNas = ref(false);
const davStatusMsg = ref('');
const davStatusOk = ref<boolean | null>(null);

const tabOptions = [
  { id: 'lan', label: '局域网接力 · 无损 NAS' },
  { id: 'cloud', label: '跨网 WebDAV 云同步' },
];

watch(activeTab, (next, prev) => {
  const prevIdx = tabOptions.findIndex((o) => o.id === prev);
  const nextIdx = tabOptions.findIndex((o) => o.id === next);
  tabDirection.value = nextIdx >= prevIdx ? 'forward' : 'backward';
});

const tabTransitionName = computed(() =>
  tabDirection.value === 'forward' ? 'pt-tab-forward' : 'pt-tab-backward',
);

const onlineClientsCount = computed(
  () => connect.hostInfo.connectedClients.filter((c) => c.online !== false).length,
);

async function handleDisconnectClient(deviceId: string, deviceName: string) {
  await connect.disconnectPcClient(deviceId);
  ui.showToast(`已移除「${deviceName}」的连接授权`);
}

const qr = computed(() =>
  buildQrSvgPath(connect.hostInfo.pairingUrl || `http://${connect.hostInfo.hostIp}:${connect.hostInfo.port}/`),
);

const formattedPin = computed(() => {
  const raw = String(connect.hostInfo.pin || '').trim();
  if (raw.length === 6) return `${raw.slice(0, 3)} · ${raw.slice(3)}`;
  return raw || '--- · ---';
});

const activePresetMeta = computed(
  () => WEBDAV_PRESETS.find((p) => p.id === connect.webdavConfig.preset) || WEBDAV_PRESETS[0],
);

const nasTotalTracks = computed(() => connect.hostInfo.nasTrackCount || 0);
const nasLosslessTracks = computed(() => connect.hostInfo.nasLosslessCount || 0);

onMounted(async () => {
  await connect.hydrateConfig();
  await connect.refreshPcHostInfo();
  if (nasTotalTracks.value === 0) {
    void handleRefreshNasIndex(true);
  }
});

async function handleRefreshNasIndex(silent = false) {
  if (syncingNas.value) return;
  syncingNas.value = true;
  try {
    await connect.syncPcLocalLibraryToNas();
    if (!silent) {
      ui.showToast(`家庭无损 NAS 索引已更新（${connect.hostInfo.nasTrackCount || 0} 首本地曲目）`);
    }
  } finally {
    syncingNas.value = false;
  }
}

function selectPreset(id: WebDavPresetId) {
  const meta = WEBDAV_PRESETS.find((p) => p.id === id);
  void connect.updateWebDavConfig({
    preset: id,
    endpointUrl: meta?.placeholderUrl || connect.webdavConfig.endpointUrl,
  });
}

async function handleCopyPairingUrl() {
  if (!connect.hostInfo.pairingUrl) return;
  await echoSystem.copyToClipboard(connect.hostInfo.pairingUrl);
  ui.showToast('已复制局域网遥控链接');
}

async function handleRotatePin() {
  await connect.rotatePin();
  ui.showToast('已刷新 6 位安全配对码');
}

async function handleTestWebDav() {
  davStatusMsg.value = '';
  davStatusOk.value = null;
  await connect.updateWebDavConfig({ ...connect.webdavConfig });
  const res = await connect.testWebDav();
  davStatusOk.value = res.ok;
  davStatusMsg.value = res.message;
  ui.showToast(res.message);
}

async function handleSyncWebDavNow() {
  davStatusMsg.value = '';
  davStatusOk.value = null;
  await connect.updateWebDavConfig({ ...connect.webdavConfig });
  const res = await executeFullWebDavSync();
  davStatusOk.value = res.ok;
  davStatusMsg.value = res.message;
  ui.showToast(res.message);
}
</script>

<template>
  <div class="h-full overflow-y-auto dt-scroll px-8 pt-6 pb-32 select-none relative dt-stage-pad" data-desktop-connect-view>
    <div class="dt-ambient-top-glow" aria-hidden="true" />
    <div class="dt-stage-container max-w-[1280px] mx-auto relative z-10 space-y-6">
      <!-- Apple Continuity Minimal Header + 2-Tab Segmented Control -->
      <header class="dt-page-header">
        <div class="min-w-0">
          <div class="text-[11px] font-bold uppercase tracking-[0.12em] text-[var(--text-tertiary)] mb-1">
            MELUNE CONTINUITY
          </div>
          <h1 class="dt-apple-title truncate">弥音接力</h1>
          <p class="text-[13px] text-[var(--text-secondary)] mt-1.5 mb-0">
            零后端局域网直连 —— 毫秒精准播放接力、手机免下载直听电脑无损 NAS 曲库（FLAC / Hi-Res / DSD）
          </p>
        </div>

        <div class="flex items-center gap-3 flex-wrap">
          <DesktopSegmentedGlider
            v-model="activeTab"
            :options="tabOptions"
            data-desktop-connect-tabs
          />
          <button
            type="button"
            class="dt-ghost-btn !rounded-full dt-glass-pill-control"
            @click="connect.refreshPcHostInfo()"
          >
            <Icon :icon="iconRefresh" class="w-4 h-4" />
            <span>刷新状态</span>
          </button>
        </div>
      </header>

      <!-- Apple Directional Spring Tab Transition -->
      <Transition :name="tabTransitionName" mode="out-in">
      <!-- ================= TAB 1: LAN CONTINUITY + PC LOSSLESS NAS ================= -->
      <div v-if="activeTab === 'lan'" key="lan" class="dt-connect-main-grid">
        <!-- Left / Top Hero: Apple AirDrop / Continuity QR Studio -->
        <section
          class="dt-editorial-hero rounded-[24px] p-6 space-y-5 min-w-0"
          style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
        >
          <div class="flex items-start justify-between gap-3">
            <div class="flex items-center gap-3.5 min-w-0">
              <div
                class="w-12 h-12 rounded-[15px] text-white flex items-center justify-center shadow-md shrink-0"
                style="background: linear-gradient(135deg, #4f7cff 0%, #6d5dfc 55%, #38bdf8 100%);"
              >
                <Icon :icon="iconWifi" class="w-6 h-6" />
              </div>
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <h2 class="m-0 text-[18px] font-bold truncate" style="color: var(--ml-hero-title);">
                    局域网互联主机
                  </h2>
                  <span
                    class="px-2.5 py-0.5 rounded-full text-[11px] font-bold shrink-0"
                    :class="connect.hostInfo.running && connect.hostInfo.discoveryEnabled ? 'pt-tone-success' : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'"
                  >
                    {{ connect.hostInfo.running && connect.hostInfo.discoveryEnabled ? '在线广播中' : '待机' }}
                  </span>
                </div>
                <div class="text-[12.5px] font-mono mt-0.5 truncate" style="color: var(--ml-hero-sub);">
                  {{ connect.hostInfo.deviceName }} · {{ connect.hostInfo.hostIp }}:{{ connect.hostInfo.port }}
                </div>
              </div>
            </div>

            <button
              type="button"
              role="switch"
              :aria-checked="connect.hostInfo.discoveryEnabled"
              class="dt-switch shrink-0"
              :class="connect.hostInfo.discoveryEnabled ? 'is-on' : ''"
              title="开启/关闭同 Wi-Fi 自动发现广播"
              @click="connect.setDiscoveryEnabled(!connect.hostInfo.discoveryEnabled)"
            >
              <span class="dt-switch-thumb" />
            </button>
          </div>

          <!-- High-Contrast Crisp White QR + Spaced 6-Digit PIN -->
          <div
            class="p-5 rounded-[20px] flex flex-col sm:flex-row items-center gap-6"
            style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
          >
            <div class="w-[164px] h-[164px] rounded-[18px] bg-white p-3.5 shadow-md shrink-0 ring-1 ring-black/5">
              <svg
                :viewBox="`0 0 ${qr.viewBoxSize} ${qr.viewBoxSize}`"
                class="w-full h-full block"
                shape-rendering="crispEdges"
                data-connect-qr-svg
              >
                <path :d="qr.path" fill="#0b0d14" />
              </svg>
            </div>

            <div class="flex-1 min-w-0 space-y-3 text-center sm:text-left">
              <div>
                <div class="text-[11px] font-bold uppercase tracking-[0.1em]" style="color: var(--ml-hero-muted);">
                  手机端「扫一扫」或输入 6 位安全配对码
                </div>
                <div class="mt-1.5 flex items-center justify-center sm:justify-start gap-2.5 flex-wrap">
                  <span
                    class="text-[26px] font-extrabold font-mono tracking-[0.12em] whitespace-nowrap shrink-0"
                    style="color: var(--ml-hero-title);"
                  >
                    {{ formattedPin }}
                  </span>
                  <button
                    type="button"
                    class="h-8 px-3.5 rounded-full text-[12px] font-semibold border-0 dt-spring-press cursor-pointer whitespace-nowrap shrink-0"
                    style="background: var(--ml-hero-btn-sec-bg); color: var(--ml-hero-btn-sec-fg);"
                    @click="handleRotatePin"
                  >
                    刷新码
                  </button>
                </div>
              </div>

              <p class="m-0 text-[12.5px] leading-relaxed" style="color: var(--ml-hero-sub);">
                打开弥音手机版「扩展中心 → 弥音接力」抽屉扫码即可永久配对；也可直接用手机浏览器扫码打开免安装网页遥控器。
              </p>

              <div class="flex items-center justify-center sm:justify-start gap-2.5 flex-wrap pt-0.5">
                <button
                  type="button"
                  class="h-9 px-4 rounded-full border-0 text-[12.5px] font-semibold inline-flex items-center gap-1.5 dt-spring-press cursor-pointer"
                  style="background: var(--accent); color: var(--accent-fg);"
                  @click="handleCopyPairingUrl"
                >
                  <Icon :icon="iconCopy" class="w-4 h-4" />
                  <span>复制遥控链接</span>
                </button>
              </div>
            </div>
          </div>

          <!-- Account Auto-Handshake Indicator -->
          <div
            class="px-4 py-3 rounded-[14px] flex items-center gap-2.5 text-[12.5px]"
            style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border); color: var(--ml-hero-title);"
          >
            <Icon :icon="iconShieldCheck" class="w-4.5 h-4.5 shrink-0" style="color: var(--tone-success-fg);" />
            <span v-if="accounts.isLoggedIn">
              已启用同账号 HMAC 自动指纹 —— <strong>手机登录同一账号接入同 Wi-Fi 自动免密互认</strong>
            </span>
            <span v-else>
              使用弥音手机版扫码一次即可永久记住本台电脑，所有通信仅在家庭局域网内完成。
            </span>
          </div>
        </section>

        <!-- Right / Bottom Stack: Family Lossless Music NAS + Connected Devices -->
        <div class="dt-connect-side-grid min-w-0">
          <!-- PC Lossless Music NAS Status Card -->
          <section class="dt-glass-card rounded-[22px] p-5 space-y-4 min-w-0" data-desktop-connect-nas-card>
            <div class="flex items-start justify-between gap-3">
              <div class="flex items-center gap-3 min-w-0">
                <div
                  class="w-10.5 h-10.5 rounded-[13px] text-white flex items-center justify-center shrink-0 shadow-sm"
                  style="background: linear-gradient(135deg, #10b981 0%, #059669 55%, #06b6d4 100%);"
                >
                  <Icon :icon="iconServer" class="w-5.5 h-5.5" />
                </div>
                <div class="min-w-0">
                  <h3 class="m-0 text-[15.5px] font-bold text-[var(--text-primary)] truncate">
                    家庭无损音乐 NAS
                  </h3>
                  <div class="text-[12px] text-[var(--text-secondary)] mt-0.5">
                    手机直连串流电脑本地曲库 · 支持 FLAC / Hi-Res / DSD
                  </div>
                </div>
              </div>
              <span class="px-2.5 py-0.5 rounded-full text-[11px] font-bold pt-tone-success shrink-0">
                已就绪
              </span>
            </div>

            <div class="grid grid-cols-2 gap-3">
              <div class="rounded-[14px] p-3.5 bg-[var(--bg-subtle)]">
                <div class="text-[11px] font-semibold text-[var(--text-secondary)]">已索引共享曲目</div>
                <div class="text-[24px] font-extrabold text-[var(--text-primary)] tabular-nums mt-1">
                  {{ nasTotalTracks }}
                  <span class="text-[12px] font-medium text-[var(--text-secondary)]">首</span>
                </div>
              </div>
              <div class="rounded-[14px] p-3.5 bg-[var(--bg-subtle)]">
                <div class="text-[11px] font-semibold text-[var(--text-secondary)]">无损 / DSD 母带</div>
                <div class="text-[24px] font-extrabold am-accent-text tabular-nums mt-1">
                  {{ nasLosslessTracks }}
                  <span class="text-[12px] font-medium text-[var(--text-secondary)]">首</span>
                </div>
              </div>
            </div>

            <div class="flex items-center gap-2.5 flex-wrap pt-0.5">
              <button
                type="button"
                class="flex-1 min-w-[132px] h-9.5 px-4 rounded-[12px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[12.5px] font-semibold inline-flex items-center justify-center gap-1.5 dt-spring-press cursor-pointer whitespace-nowrap"
                :disabled="syncingNas"
                @click="handleRefreshNasIndex(false)"
              >
                <Icon :icon="iconRefresh" class="w-4 h-4 shrink-0" :class="{ 'animate-spin': syncingNas }" />
                <span>{{ syncingNas ? '索引同步中…' : '刷新 NAS 曲库' }}</span>
              </button>
              <button
                type="button"
                class="h-9.5 px-3.5 rounded-[12px] border-0 bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[12.5px] font-semibold inline-flex items-center justify-center gap-1.5 dt-spring-press cursor-pointer hover:bg-[var(--dt-hover-row)] whitespace-nowrap shrink-0"
                @click="router.push('/desktop/local')"
              >
                <Icon :icon="iconDisc" class="w-4 h-4 shrink-0" />
                <span>本地音乐</span>
                <Icon :icon="iconArrowRight" class="w-3.5 h-3.5 opacity-70 shrink-0" />
              </button>
            </div>
          </section>

          <!-- Connected Mobile Devices Card -->
          <section class="dt-glass-card rounded-[22px] p-5 space-y-3.5">
            <div class="flex items-center justify-between gap-2">
              <div class="text-[14px] font-bold text-[var(--text-primary)]">
                已配对移动设备 ({{ connect.hostInfo.connectedClients.length }})
              </div>
              <span
                class="px-2 py-0.5 rounded-full text-[11px] font-bold"
                :class="onlineClientsCount > 0 ? 'pt-tone-success' : 'bg-[var(--bg-subtle)] text-[var(--text-tertiary)]'"
              >
                {{ onlineClientsCount > 0 ? `${onlineClientsCount} 台在线` : '暂无在线' }}
              </span>
            </div>

            <div v-if="connect.hostInfo.connectedClients.length" class="space-y-2">
              <div
                v-for="client in connect.hostInfo.connectedClients"
                :key="client.deviceId"
                class="px-3.5 py-2.5 rounded-[14px] bg-[var(--bg-subtle)] flex items-center justify-between gap-2.5"
              >
                <div class="flex items-center gap-2.5 min-w-0">
                  <div
                    class="w-8.5 h-8.5 rounded-[10px] text-white flex items-center justify-center shrink-0 shadow-xs"
                    :style="
                      client.online !== false
                        ? 'background: linear-gradient(135deg, #22c55e 0%, #10b981 100%);'
                        : 'background: linear-gradient(135deg, #64748b 0%, #94a3b8 100%);'
                    "
                  >
                    <Icon :icon="iconDeviceMobile" class="w-4.5 h-4.5" />
                  </div>
                  <div class="min-w-0">
                    <div class="text-[13.5px] font-semibold text-[var(--text-primary)] truncate">
                      {{ client.deviceName }}
                    </div>
                    <div class="text-[11px] font-mono text-[var(--text-secondary)]">
                      {{ client.hostIp }} · {{ client.platform }}
                    </div>
                  </div>
                </div>
                <div class="flex items-center gap-1.5 shrink-0">
                  <span
                    class="px-2 py-0.5 rounded-full text-[10.5px] font-bold shrink-0"
                    :class="client.online !== false ? 'pt-tone-success' : 'pt-tone-warning'"
                  >
                    {{ client.online !== false ? '实时在线' : '已离线' }}
                  </span>
                  <button
                    type="button"
                    class="w-7 h-7 rounded-full border-0 pt-tone-danger flex items-center justify-center cursor-pointer dt-spring-press"
                    title="断开并移除此设备授权"
                    @click="handleDisconnectClient(client.deviceId, client.deviceName)"
                  >
                    <Icon :icon="iconPlugOff" class="w-3.5 h-3.5" />
                  </button>
                </div>
              </div>
            </div>

            <div v-else class="py-5 text-center space-y-1.5 rounded-[14px] bg-[var(--bg-subtle)]">
              <div class="text-[13px] font-semibold text-[var(--text-primary)]">等待手机端扫码连接</div>
              <div class="text-[11.5px] text-[var(--text-secondary)]">
                连接后可双向精准接力播放，或在手机端免下载直听左侧无损 NAS 曲库
              </div>
            </div>

            <!-- Received LAN Audio Files (if any) -->
            <div v-if="connect.receivedTracks.length" class="pt-2 border-t border-[var(--dt-hairline)] space-y-1.5">
              <div class="text-[11.5px] font-bold text-[var(--text-secondary)]">最近局域网接收曲目</div>
              <button
                v-for="item in connect.receivedTracks.slice(0, 3)"
                :key="item.path"
                type="button"
                class="w-full px-3 py-2 rounded-[11px] border-0 bg-[var(--bg-subtle)] hover:bg-[var(--dt-hover-row)] flex items-center justify-between gap-2 text-left cursor-pointer"
                @click="tauriSystemBridge.revealInFolder(item.path)"
              >
                <span class="text-[12.5px] font-medium text-[var(--text-primary)] truncate">{{ item.fileName }}</span>
                <Icon :icon="iconFolderOpen" class="w-4 h-4 text-[var(--text-secondary)] shrink-0" />
              </button>
            </div>
          </section>
        </div>
      </div>

      <!-- ================= TAB 2: CROSS-NETWORK WEBDAV CLOUD SYNC ================= -->
      <section v-else key="cloud" class="max-w-[780px] dt-glass-card rounded-[24px] p-6 space-y-5" data-desktop-connect-cloud-panel>
        <div class="flex items-start justify-between gap-4">
          <div class="flex items-center gap-3.5 min-w-0">
            <div
              class="w-11 h-11 rounded-[14px] text-white flex items-center justify-center shrink-0 shadow-sm"
              style="background: linear-gradient(135deg, #3b82f6 0%, #06b6d4 100%);"
            >
              <Icon :icon="iconCloud" class="w-5.5 h-5.5" />
            </div>
            <div class="min-w-0">
              <h2 class="m-0 text-[17px] font-bold text-[var(--text-primary)] truncate">
                跨网络 WebDAV 双向同步
              </h2>
              <p class="m-0 mt-0.5 text-[12.5px] text-[var(--text-secondary)]">
                外出不在同一局域网时，通过坚果云 / Nextcloud / Alist / 自建 NAS 自动无损合并 Replay 听歌档案、最近播放与音效偏好
              </p>
            </div>
          </div>

          <button
            type="button"
            role="switch"
            :aria-checked="connect.webdavConfig.enabled"
            class="dt-switch shrink-0"
            :class="connect.webdavConfig.enabled ? 'is-on' : ''"
            title="启用/关闭跨网 WebDAV 同步"
            @click="connect.updateWebDavConfig({ enabled: !connect.webdavConfig.enabled })"
          >
            <span class="dt-switch-thumb" />
          </button>
        </div>

        <!-- Provider Preset Pills -->
        <div class="flex flex-wrap gap-2">
          <button
            v-for="p in WEBDAV_PRESETS"
            :key="p.id"
            type="button"
            class="h-8.5 px-3.5 rounded-full text-[12.5px] font-semibold border-0 dt-spring-press cursor-pointer"
            :class="
              connect.webdavConfig.preset === p.id
                ? 'bg-[var(--accent)] text-[var(--accent-fg)]'
                : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)] hover:text-[var(--text-primary)]'
            "
            @click="selectPreset(p.id)"
          >
            {{ p.label }}
          </button>
        </div>

        <!-- Clean Apple Inset Form -->
        <div class="space-y-3.5">
          <div>
            <label class="block text-[11.5px] font-semibold text-[var(--text-secondary)] mb-1.5">
              WebDAV 服务器地址
            </label>
            <input
              v-model="connect.webdavConfig.endpointUrl"
              type="url"
              :placeholder="activePresetMeta.placeholderUrl"
              class="w-full h-10 px-3.5 rounded-[12px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none focus:border-[var(--accent)]"
            />
          </div>

          <div class="grid grid-cols-1 sm:grid-cols-2 gap-3.5">
            <div>
              <label class="block text-[11.5px] font-semibold text-[var(--text-secondary)] mb-1.5">账号 / 邮箱</label>
              <input
                v-model="connect.webdavConfig.username"
                type="text"
                placeholder="WebDAV 用户名"
                class="w-full h-10 px-3.5 rounded-[12px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none focus:border-[var(--accent)]"
              />
            </div>
            <div>
              <label class="block text-[11.5px] font-semibold text-[var(--text-secondary)] mb-1.5">应用专用密码</label>
              <input
                v-model="connect.webdavConfig.password"
                type="password"
                placeholder="应用密码 / Token"
                class="w-full h-10 px-3.5 rounded-[12px] bg-[var(--bg-subtle)] border border-[var(--hairline)] text-[13px] text-[var(--text-primary)] outline-none focus:border-[var(--accent)]"
              />
            </div>
          </div>

          <div class="flex items-center justify-between gap-3 px-3.5 py-2.5 rounded-[12px] bg-[var(--bg-subtle)]">
            <div class="text-[12.5px] font-medium text-[var(--text-primary)]">启动弥音时自动静默同步双端档案</div>
            <button
              type="button"
              role="switch"
              :aria-checked="connect.webdavConfig.autoSyncOnLaunch"
              class="dt-switch shrink-0"
              :class="connect.webdavConfig.autoSyncOnLaunch ? 'is-on' : ''"
              @click="connect.updateWebDavConfig({ autoSyncOnLaunch: !connect.webdavConfig.autoSyncOnLaunch })"
            >
              <span class="dt-switch-thumb" />
            </button>
          </div>
        </div>

        <div
          v-if="davStatusMsg || connect.webdavConfig.lastSyncSummary"
          class="px-4 py-2.5 rounded-[12px] text-[12.5px] font-medium"
          :class="
            davStatusOk === false
              ? 'pt-tone-danger'
              : davStatusOk === true
                ? 'pt-tone-success'
                : 'bg-[var(--bg-subtle)] text-[var(--text-secondary)]'
          "
        >
          {{ davStatusMsg || `上次同步：${connect.webdavConfig.lastSyncSummary}` }}
        </div>

        <div class="flex items-center gap-3 pt-1">
          <button
            type="button"
            class="h-10 px-5 rounded-[12px] border-0 bg-[var(--accent)] text-[var(--accent-fg)] text-[13px] font-semibold inline-flex items-center gap-2 dt-spring-press cursor-pointer"
            :disabled="connect.webdavSyncing"
            @click="handleSyncWebDavNow"
          >
            <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': connect.webdavSyncing }" />
            <span>{{ connect.webdavSyncing ? '双向同步中…' : '立即双向合并同步' }}</span>
          </button>
          <button
            type="button"
            class="h-10 px-4 rounded-[12px] border-0 bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold inline-flex items-center gap-1.5 dt-spring-press cursor-pointer hover:bg-[var(--dt-hover-row)]"
            :disabled="connect.webdavTesting"
            @click="handleTestWebDav"
          >
            <Icon :icon="iconCheck" class="w-4 h-4" />
            <span>{{ connect.webdavTesting ? '测试中…' : '测试连通性' }}</span>
          </button>
        </div>
      </section>
      </Transition>
    </div>
  </div>
</template>
