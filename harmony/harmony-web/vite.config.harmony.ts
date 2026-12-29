/**
 * MELUNE → HarmonyOS 专用构建配置。
 *
 * 与原 vite.config.ts 的差别只有三处：
 *   1. base 改成 './'，产物用相对路径引用，才能在 resource://rawfile 下加载；
 *   2. @capacitor/core 别名指向本地 shim，把 Capacitor 调用改道到 ArkTS 桥；
 *   3. 去掉 @vitejs/plugin-legacy —— ArkWeb 内核是 Chromium 114+，不需要 ES5 降级，
 *      省掉约一半产物体积和一次全量转译。
 *
 * 用法（放在 puretone 仓库根目录）：
 *   npx vite build --config vite.config.harmony.ts
 */
import { defineConfig } from 'vite';
import vue from '@vitejs/plugin-vue';
import tailwindcss from '@tailwindcss/vite';
import { resolve } from 'path';
import { kugouDevCommonjsPlugin } from './scripts/kugouDevCommonjsPlugin';

export default defineConfig({
  base: './',
  plugins: [
    vue(),
    tailwindcss(),
    kugouDevCommonjsPlugin(),
  ],
  define: {
    'process.env.platform': JSON.stringify('lite'),
    'process.env.KUGOU_API_DEV': JSON.stringify('EchoMusic'),
  },
  clearScreen: false,
  resolve: {
    alias: [
      // 关键改动：把 Capacitor 契约换成本地实现
      { find: /^@capacitor\/core$/, replacement: resolve(__dirname, 'src/harmony/capacitor-core-shim.ts') },
      { find: '@', replacement: resolve(__dirname, 'src') },
      { find: '@kugou', replacement: resolve(__dirname, 'server') },
      { find: /^axios$/, replacement: resolve(__dirname, 'src/services/kugou/axiosShim.ts') },
      { find: 'crypto', replacement: resolve(__dirname, 'src/polyfills/nodeCryptoShim.ts') },
      { find: 'zlib', replacement: resolve(__dirname, 'src/polyfills/nodeZlibShim.ts') },
      { find: 'net', replacement: resolve(__dirname, 'src/polyfills/nodeNetShim.ts') },
      { find: 'url', replacement: resolve(__dirname, 'src/polyfills/nodeUrlShim.ts') },
      { find: 'buffer', replacement: 'buffer' },
    ],
  },
  optimizeDeps: {
    include: ['buffer', 'crypto-js', 'node-forge', 'pako', 'big-integer', 'qrcode'],
  },
  build: {
    outDir: 'dist-harmony',
    target: 'es2020',
    cssTarget: 'chrome100',
    commonjsOptions: {
      include: [/node_modules/, /server[\\/]/],
      transformMixedEsModules: true,
    },
    rollupOptions: {
      output: {
        manualChunks: {
          vendor: ['vue', 'vue-router', 'pinia'],
          crypto: ['crypto-js', 'node-forge', 'pako', 'big-integer', 'buffer'],
        },
      },
    },
  },
});
