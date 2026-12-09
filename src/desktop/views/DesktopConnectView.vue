<script setup lang="ts">
import { computed, onMounted, ref } from 'vue';
import { Icon } from '@iconify/vue';
import iconDeviceMobile from '@iconify/icons-tabler/device-mobile';
import iconCloud from '@iconify/icons-tabler/cloud';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconCheck from '@iconify/icons-tabler/check';
import iconShieldCheck from '@iconify/icons-tabler/shield-check';
import iconWifi from '@iconify/icons-tabler/wifi';
import iconCopy from '@iconify/icons-tabler/copy';
import iconFolderOpen from '@iconify/icons-tabler/folder-open';
import iconArrowsExchange from '@iconify/icons-tabler/arrows-exchange';
import iconChartBar from '@iconify/icons-tabler/chart-bar';
import iconHistory from '@iconify/icons-tabler/history';
import iconAdjustments from '@iconify/icons-tabler/adjustments';
import { useConnectStore } from '@/services/sync/meluneConnectService';
import { executeFullWebDavSync } from '@/services/sync/meluneSyncRunner';
import { WEBDAV_PRESETS, type WebDavPresetId } from '@/services/sync/webdavSyncService';
import { useAccountsStore } from '@/stores/accounts';
import { useUiStore } from '@/stores/ui';
import { echoSystem } from '@/native/echoSystem';
import { tauriSystemBridge } from '@/platform/tauriBridges';
import { buildQrSvgPath } from '@/utils/qrSvg';

defineOptions({ name: 'DesktopConnectView' });

const connect = useConnectStore();
const accounts = useAccountsStore();
const ui = useUiStore();

const davStatusMsg = ref('');
const davStatusOk = ref<boolean | null>(null);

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

const syncCapabilities = [
  { icon: iconArrowsExchange, title: '毫秒播放接力', desc: '手机与电脑双向流转队列与精确进度' },
  { icon: iconChartBar, title: '听歌档案合并', desc: '双端 Replay 时长与热曲 CRDT 无损累加' },
  { icon: iconHistory, title: '最近播放与偏移', desc: '跨端同步最近 100 首与逐曲歌词微调' },
  { icon: iconAdjustments, title: '音质与液态玻璃', desc: '统一 EQ 预设、过渡模式与侧边栏布局' },
];

onMounted(async () => {
  await connect.hydrateConfig();
  await connect.refreshPcHostInfo();
});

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
    <div class="dt-stage-container max-w-[1360px] mx-auto relative z-10 space-y-5">
      <!-- Apple Continuity Editorial Header -->
      <header class="dt-page-header">
        <div class="min-w-0">
          <div class="text-[11px] font-bold uppercase tracking-[0.12em] text-[var(--text-tertiary)] mb-1">
            MELUNE CONTINUITY · 官方多端接力扩展
          </div>
          <h1 class="dt-apple-title truncate">弥音接力与多端同步</h1>
          <p class="text-[13px] text-[var(--text-secondary)] mt-1.5 mb-0">
            零自建后端、按需启停 —— 同 Wi-Fi 扫码或同账号免密自动互认，跨网络通过自有 WebDAV 静默合并双端档案
          </p>
        </div>

        <button
          type="button"
          class="dt-ghost-btn !rounded-full dt-glass-pill-control"
          @click="connect.refreshPcHostInfo()"
        >
          <Icon :icon="iconRefresh" class="w-4 h-4" />
          <span>刷新局域网状态</span>
        </button>
      </header>

      <!-- 4-Tile Sync Capability Matrix -->
      <section class="grid grid-cols-2 lg:grid-cols-4 gap-3" data-connect-sync-matrix>
        <div
          v-for="cap in syncCapabilities"
          :key="cap.title"
          class="dt-glass-card rounded-[16px] p-3.5 flex items-start gap-3"
        >
          <span class="w-8.5 h-8.5 rounded-[10px] dt-glass-pill-control am-accent-text flex items-center justify-center shrink-0">
            <Icon :icon="cap.icon" class="w-4.5 h-4.5" />
          </span>
          <div class="min-w-0">
            <div class="text-[13px] font-bold text-[var(--text-primary)] truncate">{{ cap.title }}</div>
            <div class="text-[11px] text-[var(--text-secondary)] mt-0.5 leading-snug">{{ cap.desc }}</div>
          </div>
        </div>
      </section>

      <div class="grid grid-cols-1 xl:grid-cols-2 gap-5 items-start">
        <!-- Left Card: Apple Continuity LAN Pairing & QR Studio -->
        <section
          class="dt-editorial-hero rounded-[22px] p-6 space-y-5"
          style="background: var(--ml-hero-blue-bg); border-color: var(--ml-hero-border);"
        >
          <div class="flex items-start justify-between gap-3">
            <div class="flex items-center gap-3 min-w-0">
              <div class="w-11 h-11 rounded-[14px] bg-[var(--accent)] text-[var(--accent-fg)] flex items-center justify-center shadow-sm shrink-0">
                <Icon :icon="iconWifi" class="w-5.5 h-5.5" />
              </div>
              <div class="min-w-0">
                <h2 class="m-0 text-[17px] font-bold truncate" style="color: var(--ml-hero-title);">
                  局域网「弥音接力」
                </h2>
                <div class="text-[12px] mt-0.5 truncate" style="color: var(--ml-hero-sub);">
                  {{
                    connect.hostInfo.running && connect.hostInfo.discoveryEnabled
                      ? `局域网直连就绪 · ${connect.hostInfo.hostIp}:${connect.hostInfo.port}`
                      : '服务待机中（打开右侧开关即刻广播）'
                  }}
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

          <div
            class="px-3.5 py-2.5 rounded-[12px] flex items-center gap-2.5 text-[12px]"
            style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border); color: var(--ml-hero-title);"
          >
            <Icon :icon="iconShieldCheck" class="w-4.5 h-4.5 text-[#34c759] shrink-0" />
            <span v-if="accounts.isLoggedIn">
              已绑定账号指纹 —— <strong>弥音手机版登录同一账号连上同 Wi-Fi 即自动免密互认！</strong>
            </span>
            <span v-else>
              使用弥音手机版点击「扫一扫连接电脑」扫描下方二维码，配对一次即可永久记住。
            </span>
          </div>

          <!-- High-Contrast White QR Card + Spaced 6-Digit PIN -->
          <div
            class="p-4 rounded-[18px] flex flex-col sm:flex-row items-center gap-5"
            style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
          >
            <div class="w-[152px] h-[152px] rounded-[16px] bg-white p-3 shadow-md shrink-0 ring-1 ring-black/5">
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
                <div class="text-[11px] font-bold uppercase tracking-wider" style="color: var(--ml-hero-muted);">
                  6 位安全配对码 / 扫码配对
                </div>
                <div class="mt-1 flex items-center justify-center sm:justify-start gap-2.5">
                  <span class="text-[26px] font-extrabold font-mono tracking-[0.14em]" style="color: var(--ml-hero-title);">
                    {{ formattedPin }}
                  </span>
                  <button
                    type="button"
                    class="h-7 px-2.5 rounded-full border-0 text-[11px] font-semibold cursor-pointer"
                    style="background: var(--ml-hero-btn-sec-bg); color: var(--ml-hero-btn-sec-fg);"
                    @click="handleRotatePin"
                  >
                    换一个
                  </button>
                </div>
              </div>

              <div class="text-[11.5px] leading-relaxed" style="color: var(--ml-hero-sub);">
                支持弥音手机版内置扫码秒连，亦可使用任意手机浏览器打开网页遥控器控制电脑播放与音量。
              </div>

              <button
                type="button"
                class="dt-spring-press h-8.5 px-4 rounded-full border-0 text-[12px] font-semibold inline-flex items-center gap-1.5 cursor-pointer"
                style="background: var(--ml-hero-btn-primary-bg); color: var(--ml-hero-btn-primary-fg);"
                @click="handleCopyPairingUrl"
              >
                <Icon :icon="iconCopy" class="w-3.5 h-3.5" />
                <span>复制局域网遥控地址</span>
              </button>
            </div>
          </div>

          <!-- Connected Mobile Devices -->
          <div class="space-y-2">
            <div class="text-[11.5px] font-bold uppercase tracking-wider" style="color: var(--ml-hero-muted);">
              已连接移动设备 ({{ connect.hostInfo.connectedClients.length }})
            </div>
            <div v-if="connect.hostInfo.connectedClients.length" class="space-y-2">
              <div
                v-for="client in connect.hostInfo.connectedClients"
                :key="client.deviceId"
                class="px-3.5 py-2.5 rounded-[12px] flex items-center gap-3"
                style="background: var(--ml-hero-tile-bg); border: 1px solid var(--ml-hero-tile-border);"
              >
                <Icon :icon="iconDeviceMobile" class="w-5 h-5 text-[#34c759] shrink-0" />
                <div class="min-w-0 flex-1">
                  <div class="text-[13px] font-bold truncate" style="color: var(--ml-hero-title);">{{ client.deviceName }}</div>
                  <div class="text-[11px] truncate" style="color: var(--ml-hero-sub);">{{ client.hostIp }} · 毫秒接力与无线遥控就绪</div>
                </div>
                <span class="px-2 py-0.5 rounded-full bg-[#34c759]/16 text-[#249c43] dark:text-[#4ade80] text-[10.5px] font-bold">
                  在线
                </span>
              </div>
            </div>
            <div
              v-else
              class="px-3.5 py-3 rounded-[12px] text-[12px]"
              style="background: var(--ml-hero-tile-bg); color: var(--ml-hero-muted);"
            >
              等待同 Wi-Fi 下的弥音手机版自动连接或扫码加入…
            </div>
          </div>

          <div v-if="connect.receivedTracks.length" class="space-y-2 pt-2 border-t border-[var(--hairline)]">
            <div class="text-[11.5px] font-bold uppercase tracking-wider" style="color: var(--ml-hero-muted);">
              局域网刚收到的无损曲目 ({{ connect.receivedTracks.length }})
            </div>
            <div
              v-for="tr in connect.receivedTracks.slice(0, 4)"
              :key="tr.path"
              class="px-3 py-2 rounded-[10px] flex items-center justify-between gap-2"
              style="background: var(--ml-hero-tile-bg);"
            >
              <span class="text-[12px] font-semibold truncate" style="color: var(--ml-hero-title);">{{ tr.fileName }}</span>
              <button
                type="button"
                class="h-6.5 px-2.5 rounded-lg border-0 text-[11px] font-semibold inline-flex items-center gap-1 cursor-pointer"
                style="background: var(--ml-hero-btn-sec-bg); color: var(--ml-hero-btn-sec-fg);"
                @click="tauriSystemBridge.revealInFolder(tr.path)"
              >
                <Icon :icon="iconFolderOpen" class="w-3.5 h-3.5" />
                <span>打开</span>
              </button>
            </div>
          </div>
        </section>

        <!-- Right Card: Cross-Network WebDAV Bidirectional Full Archive Sync -->
        <section class="dt-glass-card rounded-[22px] p-6 space-y-5" data-webdav-sync-panel>
          <div class="flex items-start justify-between gap-3">
            <div class="flex items-center gap-3 min-w-0">
              <div class="w-11 h-11 rounded-[14px] bg-gradient-to-br from-[#3b82f6] to-[#6366f1] text-white flex items-center justify-center shadow-sm shrink-0">
                <Icon :icon="iconCloud" class="w-5.5 h-5.5" />
              </div>
              <div class="min-w-0">
                <h2 class="m-0 text-[17px] font-bold text-[var(--text-primary)] truncate">跨网 WebDAV 自动双向同步</h2>
                <div class="text-[12px] text-[var(--text-secondary)] mt-0.5">
                  全量无损合并 Replay 听歌档案、最近播放、歌词偏移与 EQ 偏好
                </div>
              </div>
            </div>

            <button
              type="button"
              role="switch"
              :aria-checked="connect.webdavConfig.enabled"
              class="dt-switch shrink-0"
              :class="connect.webdavConfig.enabled ? 'is-on' : ''"
              @click="connect.updateWebDavConfig({ enabled: !connect.webdavConfig.enabled })"
            >
              <span class="dt-switch-thumb" />
            </button>
          </div>

          <div class="grid grid-cols-2 sm:grid-cols-4 gap-2">
            <button
              v-for="p in WEBDAV_PRESETS"
              :key="p.id"
              type="button"
              class="h-8.5 px-2.5 rounded-full border text-[12px] font-semibold cursor-pointer transition-colors"
              :class="
                connect.webdavConfig.preset === p.id
                  ? 'border-[var(--accent)] bg-[var(--accent)]/14 am-accent-text'
                  : 'border-[var(--dt-glass-border)] bg-[var(--dt-glass-pill-bg)] hover:bg-[var(--dt-hover-row)] text-[var(--text-primary)]'
              "
              @click="selectPreset(p.id)"
            >
              {{ p.label }}
            </button>
          </div>

          <p class="m-0 text-[11.5px] text-[var(--text-secondary)] leading-relaxed">
            {{ activePresetMeta.hint }}
          </p>

          <div class="space-y-3">
            <div class="space-y-1">
              <label class="text-[12px] font-semibold text-[var(--text-primary)]">WebDAV 目录地址</label>
              <input
                v-model="connect.webdavConfig.endpointUrl"
                type="text"
                class="w-full h-9.5 px-3.5 rounded-[10px] bg-[var(--bg-canvas)] border border-[var(--hairline)] text-[12.5px] text-[var(--text-primary)] outline-none focus:border-[var(--accent)]"
                :placeholder="activePresetMeta.placeholderUrl"
              />
            </div>

            <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div class="space-y-1">
                <label class="text-[12px] font-semibold text-[var(--text-primary)]">账号 / 用户名</label>
                <input
                  v-model="connect.webdavConfig.username"
                  type="text"
                  class="w-full h-9.5 px-3.5 rounded-[10px] bg-[var(--bg-canvas)] border border-[var(--hairline)] text-[12.5px] text-[var(--text-primary)] outline-none focus:border-[var(--accent)]"
                  placeholder="例如：you@example.com"
                />
              </div>
              <div class="space-y-1">
                <label class="text-[12px] font-semibold text-[var(--text-primary)]">应用专用密码</label>
                <input
                  v-model="connect.webdavConfig.password"
                  type="password"
                  class="w-full h-9.5 px-3.5 rounded-[10px] bg-[var(--bg-canvas)] border border-[var(--hairline)] text-[12.5px] text-[var(--text-primary)] outline-none focus:border-[var(--accent)]"
                  placeholder="仅加密保存在本机密钥链"
                />
              </div>
            </div>
          </div>

          <div
            v-if="davStatusMsg || connect.webdavConfig.lastSyncSummary"
            class="px-3.5 py-2.5 rounded-[12px] text-[12px] flex items-center gap-2 border"
            :class="
              davStatusOk === false
                ? 'bg-[#ff3b30]/10 border-[#ff3b30]/25 text-[#d93025] dark:text-[#ff6961]'
                : 'bg-[#34c759]/10 border-[#34c759]/25 text-[#1e8e3e] dark:text-[#4ade80]'
            "
          >
            <Icon :icon="iconCheck" class="w-4 h-4 shrink-0" />
            <span>{{ davStatusMsg || connect.webdavConfig.lastSyncSummary }}</span>
          </div>

          <div class="flex items-center justify-end gap-2.5 pt-1">
            <button
              type="button"
              class="dt-ghost-btn !rounded-full dt-glass-pill-control !px-4"
              :disabled="connect.webdavTesting"
              @click="handleTestWebDav"
            >
              {{ connect.webdavTesting ? '测试中…' : '测试连接' }}
            </button>
            <button
              type="button"
              class="dt-spring-press h-9 px-5 rounded-full border-0 bg-[var(--accent)] text-[var(--accent-fg)] hover:brightness-108 text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer transition-all disabled:opacity-50"
              :disabled="connect.webdavSyncing"
              @click="handleSyncWebDavNow"
            >
              <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': connect.webdavSyncing }" />
              <span>{{ connect.webdavSyncing ? '双向合并中…' : '立即双向同步' }}</span>
            </button>
          </div>
        </section>
      </div>
    </div>
  </div>
</template>
