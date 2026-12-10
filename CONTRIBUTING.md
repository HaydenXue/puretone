# 参与贡献 · Contributing to MELUNE (弥音)

感谢你对 **弥音 · MELUNE** 的关注与支持！无论你是修复一个细微的音频/界面缺陷、优化 Rust / Kotlin 原生引擎、补充翻译，还是为 [`melune-plugins`](https://github.com/HaydenXue/melune-plugins) 生态编写全新的 `melune-ext/v1` 沙箱扩展，我们都非常欢迎。

## 开发环境准备

- **Node.js 22+** 与 **pnpm 9+**
- **Android 端**：JDK 21 + Android SDK 35（配置 `JAVA_HOME` 与 `ANDROID_HOME`）
- **Windows PC 桌面端**：Rust stable 工具链 + Windows 内置 WebView2 Runtime

```bash
pnpm install
pnpm dev              # Web 预览（访问 /?desktop=1 可实时预览 PC 桌面壳）
pnpm test             # 运行前端 & 跨端 Vitest 全量回归套件
pnpm exec vue-tsc --noEmit
```

### 原生单测校验

```bash
# Rust 桌面音频 / 局域网接力 / 托盘单测
cd src-tauri && cargo test --lib

# Android Kotlin 蓝牙路由 / 局域网主机单测
cd android && ./gradlew :app:testReleaseUnitTest
```

## 架构铁律（提交 PR 前请务必自检）

1. **100% 纯端侧透明与 GPLv3 合规**：不内置音频中转服务器、不托管用户凭证、不向主程序合入违规抓取脚本。可选进阶能力请以 [`melune-ext/v1`](docs/PLUGIN_SPEC.md) 沙箱插件形式发布。
2. **Android WebView 零闪烁 & Chromium 80+ 兼容**：
   - 严禁在 `.vue` `<style scoped>` 中使用 `:global(.dark)`（请使用组件根类或全局 CSS 变量）。
   - 生产构建 `dist/assets/*.css` 中禁止残留 `.dark *`、`:where(` 或 `@layer`。
   - 禁止对高刷新率拖拽手势使用全量响应式 `style` 绑定或永久 `backface-visibility: hidden`。
3. **永久包名与签名兼容**：`android/app/build.gradle` 中的 `applicationId` 与 `src-tauri/tauri.conf.json` 中的 `identifier` 属于升级覆盖安装与系统凭据链锚点，切勿更改。
4. **插件开发指南**：想为弥音开发新插件？请阅读 [`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md) 并向 [`HaydenXue/melune-plugins`](https://github.com/HaydenXue/melune-plugins) 提交 PR！

## 提交规范

- 优先保持 PR 职责聚焦，附上修改前后的截图或测试结果。
- 提交前确保 `pnpm exec vue-tsc --noEmit`、`pnpm test` 与对应平台原生单元测试全部通过。
