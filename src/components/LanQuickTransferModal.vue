<script setup lang="ts">
import { ref, watch } from 'vue';
import QRCode from 'qrcode';
import { Icon } from '@iconify/vue';
import iconQrcode from '@iconify/icons-tabler/qrcode';
import iconRefresh from '@iconify/icons-tabler/refresh';
import iconCopy from '@iconify/icons-tabler/copy';
import iconX from '@iconify/icons-tabler/x';
import iconWifi from '@iconify/icons-tabler/wifi';
import { echoSystem } from '@/native/echoSystem';
import { useUiStore } from '@/stores/ui';

const ui = useUiStore();
const loading = ref(false);
const qrDataUrl = ref('');
const transferUrl = ref('');
const token = ref('');
const errorMsg = ref('');

async function initTransferSession() {
  loading.value = true;
  errorMsg.value = '';
  try {
    const res = await echoSystem.startLanQuickTransfer();
    if (!res || !res.running || !res.transferUrl) {
      errorMsg.value = '未获取到本机局域网 IP，请先将设备连接到 Wi-Fi 或手机热点后再试。';
      transferUrl.value = '';
      qrDataUrl.value = '';
      token.value = '';
      return;
    }
    transferUrl.value = res.transferUrl;
    token.value = res.token || '';
    qrDataUrl.value = await QRCode.toDataURL(res.transferUrl, {
      width: 240,
      margin: 1,
      color: { dark: '#0f172a', light: '#ffffff' },
    });
  } catch (err: any) {
    errorMsg.value = err?.message || '启动局域网接收服务失败，请稍后重试';
  } finally {
    loading.value = false;
  }
}

async function copyUrl() {
  if (!transferUrl.value) return;
  echoSystem.haptic('light');
  await echoSystem.copyToClipboard(transferUrl.value);
  ui.showToast('已复制局域网快传地址');
}

function closeModal() {
  echoSystem.haptic('selection');
  ui.lanTransferModalOpen = false;
}

watch(
  () => ui.lanTransferModalOpen,
  (open) => {
    if (open) {
      void initTransferSession();
    }
  },
  { immediate: true },
);
</script>

<template>
  <Transition name="lg-dialog" appear>
    <div
      v-if="ui.lanTransferModalOpen"
      class="fixed inset-0 z-[118] flex items-center justify-center p-4"
      style="background: rgba(0, 0, 0, 0.54);"
      data-lan-quick-transfer-modal
      @click="closeModal"
    >
      <div
        class="lg-sheet-panel lg-dialog-card w-full max-w-[380px] rounded-[26px] p-5 space-y-4 border border-[var(--hairline)] shadow-2xl"
        @click.stop
      >
        <div class="flex items-start justify-between gap-3">
          <div class="flex items-center gap-2.5 min-w-0">
            <div class="w-9 h-9 rounded-2xl bg-[var(--bg-subtle)] flex items-center justify-center am-accent-text shrink-0">
              <Icon :icon="iconQrcode" class="w-5 h-5" />
            </div>
            <div class="min-w-0">
              <h3 class="text-[16px] font-bold text-[var(--text-primary)] m-0 truncate">手机扫码传源 / 传文件</h3>
              <p class="text-[11.5px] text-[var(--text-secondary)] m-0 mt-0.5">
                免车机手打长 URL · 支持微信/浏览器直扫
              </p>
            </div>
          </div>
          <button
            type="button"
            class="w-8 h-8 rounded-full bg-[var(--bg-subtle)] text-[var(--text-secondary)] border-0 flex items-center justify-center shrink-0 am-tap"
            aria-label="关闭"
            @click="closeModal"
          >
            <Icon :icon="iconX" class="w-4 h-4" />
          </button>
        </div>

        <!-- QR Code Canvas -->
        <div class="rounded-[20px] bg-[var(--bg-subtle)]/70 p-4 flex flex-col items-center gap-3">
          <div
            v-if="loading"
            class="w-[208px] h-[208px] rounded-2xl bg-[var(--bg-card)] flex flex-col items-center justify-center gap-2 text-[12px] text-[var(--text-secondary)]"
          >
            <Icon :icon="iconRefresh" class="w-6 h-6 animate-spin am-accent-text" />
            <span>正在开启局域网快传通道…</span>
          </div>

          <div
            v-else-if="qrDataUrl"
            class="w-[208px] h-[208px] rounded-2xl bg-white p-2.5 shadow-sm flex items-center justify-center"
            data-lan-transfer-qr
          >
            <img :src="qrDataUrl" alt="弥音局域网扫码快传二维码" class="w-full h-full object-contain" />
          </div>

          <div
            v-else
            class="w-full py-6 px-3 text-center space-y-2 text-[12.5px] text-[var(--text-secondary)]"
            data-lan-transfer-error
          >
            <Icon :icon="iconWifi" class="w-7 h-7 mx-auto opacity-55" />
            <p class="m-0 leading-relaxed">{{ errorMsg || '当前环境不支持本机局域网快传服务' }}</p>
          </div>

          <div v-if="transferUrl" class="w-full space-y-1.5 text-center">
            <div class="text-[11px] font-mono text-[var(--text-secondary)] break-all px-2 py-1 rounded-xl bg-[var(--bg-card)]">
              {{ transferUrl }}
            </div>
            <div class="text-[11px] text-[var(--text-tertiary)]">
              一次性口令：<span class="font-mono font-bold text-[var(--text-primary)]">{{ token }}</span> · 30 分钟内有效
            </div>
          </div>
        </div>

        <p class="text-[12px] text-[var(--text-secondary)] leading-relaxed m-0">
          手机与本机连在同一 Wi-Fi / 车机热点后，用手机扫码即可直接粘贴插件源（如 <code class="font-mono">owner/repo</code>）、自定义音源脚本链接，或直接上传 <code class="font-mono">.melune</code> / <code class="font-mono">.js</code> 文件秒传导入。
        </p>

        <div class="flex items-center gap-2">
          <button
            type="button"
            class="flex-1 h-10 rounded-full bg-[var(--bg-subtle)] text-[var(--text-primary)] text-[13px] font-semibold border-0 inline-flex items-center justify-center gap-1.5 am-tap"
            :disabled="loading"
            @click="initTransferSession"
          >
            <Icon :icon="iconRefresh" class="w-4 h-4" :class="{ 'animate-spin': loading }" />
            <span>刷新二维码</span>
          </button>
          <button
            v-if="transferUrl"
            type="button"
            class="flex-1 h-10 rounded-full am-accent-bg text-[var(--accent-fg)] text-[13px] font-semibold border-0 inline-flex items-center justify-center gap-1.5 am-tap"
            @click="copyUrl"
          >
            <Icon :icon="iconCopy" class="w-4 h-4" />
            <span>复制地址</span>
          </button>
        </div>
      </div>
    </div>
  </Transition>
</template>
