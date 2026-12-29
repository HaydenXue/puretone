# 鸿蒙 Web 层接入说明

`harmony/` 是 HarmonyOS 侧的工程（DevEco Studio，Stage 模型，ArkTS + ArkWeb）。它运行的仍是本仓库的 Web 层，只是构建时多了下面这一层「鸿蒙壳适配」。本目录存放这部分适配源码，方便对照与复现。

## 一、文件对应关系

| 本目录 | Web 仓库中的目标位置 | 作用 |
| --- | --- | --- |
| `capacitor-core-shim.ts` | `src/harmony/capacitor-core-shim.ts` | `@capacitor/core` 的鸿蒙替身：把 `registerPlugin` 的调用转到 `window.meluneBridge.invoke(JSON)`（ArkTS 侧 `javaScriptProxy` 同步入口），并打上 `globalThis.__meluneHarmonyOs = true` 标记 |
| `harmony-glass.ts` | `src/harmony/harmony-glass.ts` | 光感玻璃主题：在 `html` 上挂 `hos-immersive` 等类名，驱动 `--hos-*` 变量族 |
| `anim-guard.ts` | `src/harmony/anim-guard.ts` | 低端机/后台态的动画降级守卫，避免 ArkWeb 上帧率崩掉 |
| `harmony-immersive.css` | `src/styles/harmony-immersive.css` | 鸿蒙沉浸主题样式（玻璃层、安全区、底栏、舞台等） |
| `vite.config.harmony.ts` | 仓库根 `vite.config.harmony.ts` | 鸿蒙构建配置：别名把 `@capacitor/core` 指向上面的 shim，单产物输出（不使用 legacy 双份） |
| `perf-probe.js` | 可选，调试用 | 帧率探针，仅用于真机调优，不进正式包 |

## 二、Web 层需要的三处接线

1) `src/main.ts` —— 引入样式并初始化两个模块（放在其它样式/平台判断之后即可）：

```ts
import './styles/harmony-immersive.css';
import { initAnimGuard } from '@/harmony/anim-guard';
import { initHarmonyGlass } from '@/harmony/harmony-glass';

initAnimGuard();
initHarmonyGlass();
```

2) `src/platform/runtime.ts` —— 暴露鸿蒙运行时判断（各平台分支都读它，不要到处硬编码 UA）：

```ts
export function isHarmonyRuntime(): boolean {
  const marker = (globalThis as Record<string, unknown>).__meluneHarmonyOs;
  return marker === true;
}
```

3) 构建：`vite build --config vite.config.harmony.ts`，把产物整目录拷进
`harmony/entry/src/main/resources/rawfile/web/`（本仓库不提交这份构建产物）。

## 三、构建与安装

```
# 1. Web 层（在本仓库根目录）
pnpm install
npx vite build --config vite.config.harmony.ts     # 输出 dist-harmony

# 2. 放入鸿蒙工程
copy dist-harmony\*  harmony\entry\src\main\resources\rawfile\web

# 3. ArkTS 侧（harmony 目录，DevEco Studio 或命令行）
hvigorw.bat --mode module -p module=entry@default -p product=default assembleHap
```

签名需要使用自己的 AGC Profile 与证书：`harmony/scripts/sign-hap.ps1` 里有签名流程，但证书、`.p12`、`sign-config.json5` 一律不入库。

## 四、这个壳做了什么

- ArkWeb 承载 Web 层，`MeluneBridge` 通过 `javaScriptProxy` 暴露 `invoke()`，按 Android 版插件的语义分发（`EchoSystem` / `EchoPlayer` / `EchoHttp` / `EchoWebAuth` 等），所以 Web 层不需要为鸿蒙写第二套调用代码。
- 桌面服务卡片（1×2 / 2×2 / 2×4 / 4×4）、锁屏与实况窗歌词、后台保活、原生音频后处理（EQ / 卷积 / 空间音效，离线渲染后换源）都在 ArkTS / native 侧实现。
- 横屏歌词舞台（含随包 `.melune` 插件）走 WebGL，避免 ArkWeb 上 Canvas 掉帧。
