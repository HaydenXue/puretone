# Contributing to 弥音 · MELUNE

感谢你对 **弥音 · MELUNE** 的关注与支持！无论你是修复 Bug、优化三端音频引擎、打磨界面细节，还是完善多语言翻译与文档，都非常欢迎参与共建。  
Thank you for your interest in **MELUNE**! Bug fixes, audio engine improvements, UI polish, translations, and documentation PRs are all warmly welcome.

---

## 5 分钟零负担参与共建 / Low-Friction Ways to Contribute

你**完全不需要一次性配齐 Android / iOS / Windows / macOS / Rust 五端编译环境**，可以从最轻量、最有趣的地方直接切入：

1. **写一款弥音插件（零主程序编译，5 分钟上手）**：前往 [`HaydenXue/melune-plugins/templates/starter-plugin`](https://github.com/HaydenXue/melune-plugins/tree/main/templates/starter-plugin)，写一个纯 JavaScript（ES2019）单文件插件，运行 `node pack-local.mjs` 即可打包成 `.melune` 直接拖进电脑或手机实测，欢迎提交 PR 收录到官方纯净扩展商店！
2. **仅用浏览器调试前端 UI（只需 Node.js）**：运行 `pnpm dev` 后访问 `/?desktop=1`（桌面端）、`/?mode=tv`（TV 端）、`/?mode=car`（车机端）或默认移动视图，直接修样式、动画、文案与翻译。
3. **认领 `good first issue` / `help wanted`**：我们会持续把清晰独立的小需求、边界修复与单测补充贴上标签，先在 Issue 下留言即可认领，避免重复劳动。

---

## 🤖 欢迎 AI-Native 开源共建 / AI Coding Agents Welcome

我们**非常欢迎熟练使用 AI Coding Agent（如 Antigravity、Claude Code、Codex、Cursor 等）的开发者参与共建**！你不需要把 Vue3 + Rust + Kotlin + Swift 四端语法全都倒背如流——仓库根目录已内置 [**AGENTS.md**](AGENTS.md)，你的 Agent 克隆项目后会自动读取架构导览、CSS 兼容红线与测试命令。

我们对 AI 辅助 PR 的原则是 **「不卡工具、卡验证」**，发起 PR 前请确保：
1. **范围单一干净**：一个 PR 只解决一个明确问题，不要顺手让 AI 大范围重构或格式化无关文件；
2. **本地实跑通过**：必须自己运行 `pnpm typecheck && pnpm test && pnpm build`（涉及原生的同步跑对应单测），UI 改动在浏览器或真机实测并附浅色/深色截图；
3. **对自己的 Diff 负责**：提交前亲手通读一遍改动，能说清改了哪几个文件、为什么这样改，**不接受未验证的盲交 AI PR**。

> **第三方插件独立免责声明**：弥音仅提供开放的 `melune-ext/v1` 协议与沙盒运行环境；向官方仓库提交的插件须严格合规（不抓取版权内容、不包含自动化权益或破解逻辑）。任何社区第三方插件、自定义源与离线包均由各自开发者独立维护，**与弥音及作者无关**。

---

## 核心设计原则 / Core Design Principles

在提交 PR 或发起功能提案前，请了解 MELUNE 坚守的五条底线：

1. **纯净本地、零遥测零后端（Pure On-Device & Privacy First）**：绝不引入第三方广告、埋点 SDK 或中心化中转服务器。所有网络交互均在设备端直连完成。
2. **苹果克制美学（Apple HIG Restraint）**：坚持高对比度、清晰排版层级与克制的液态玻璃材质。我们认真倾听每一个真实痛点，但界面布局以整体审美自洽为先，不堆砌杂乱控件。
3. **Android 低版本 WebView 强兼容（Chromium 80+ CSS Guard）**：生产 CSS 必须通过 `CSS_GUARD` 检查，禁止未降级的 `@layer`、`:where(`、`.dark *`、`oklch(` / `oklab(`。
4. **双端签名与永久身份不可更改**：严禁改动 Android `applicationId ("com.xhd2005.puretone")`、Tauri `identifier` 与 Windows 凭据服务名，保证全版本无缝覆盖升级。
5. **测试护航（Test-Backed Changes）**：新功能与 Bug 修复须附带对应的 Vitest / Kotlin JUnit / Rust `cargo test` 回归测试。

---

## 开发环境要求 / Prerequisites

| 平台 / Platform | 环境要求 / Requirements |
| --- | --- |
| **Frontend (Shared)** | Node.js `>= 22`, pnpm `9` (`corepack enable`) |
| **Android (Mobile & Tablet)** | JDK `21` (Temurin), Android SDK `35` (Build Tools `35.0.0`) |
| **Windows / Desktop (Tauri v2)** | Rust stable toolchain, Visual Studio Build Tools (MSVC), WebView2 Runtime |

---

## 快速上手 / Quick Start

```bash
# 1. 克隆仓库（含子模块）/ Clone with submodules
git clone --recursive https://github.com/HaydenXue/puretone.git
cd puretone

# 2. 安装前端依赖 / Install dependencies
pnpm install --frozen-lockfile

# 3. 本地 Web 预览调试 / Run dev server
pnpm dev

# 4. 运行类型检查与前端测试 / Typecheck & unit tests
pnpm typecheck
pnpm test
pnpm build
```

### Android 本地构建与测试
```bash
pnpm build
npx cap sync android
cd android
./gradlew :app:testDebugUnitTest :app:assembleDebug
```

### Windows PC (Tauri v2) 本地调试与测试
```bash
# 运行 Rust 音频 / 接力 / 存储单元测试
cargo test --manifest-path src-tauri/Cargo.toml

# 启动桌面端热重载开发窗口
pnpm desktop:dev
```

---

## 提交 PR 流程 / Pull Request Workflow

1. **Fork 本仓库** 并基于 `main` 创建语义化分支（如 `fix/sleep-timer-doze`、`feat/desktop-shortcut`）。
2. 提交信息推荐使用 Conventional Commits：`feat(...)`、`fix(...)`、`perf(...)`、`docs(...)`、`refactor(...)`。
3. 发起 PR 前请确认以下本地校验全部通过：
   - `pnpm typecheck && pnpm test && pnpm build`
   - 若涉及 Android 原生代码：`./gradlew :app:testDebugUnitTest`
   - 若涉及桌面端 Rust 代码：`cargo test --manifest-path src-tauri/Cargo.toml`
4. 在 PR 描述中简要说明**问题背景、改造思路与验证方式**（涉及 UI 改动请附浅色 + 深色模式截图）。

---

## 社区沟通与反馈 / Issues & Discussions

- **明确 Bug**：请前往 [Issues](https://github.com/HaydenXue/puretone/issues) 按模板填写设备型号、系统版本、应用版本号与复现步骤。
- **新想法、路线讨论与桌面/手机晒图**：欢迎前往 [Discussions](https://github.com/HaydenXue/puretone/discussions) 与大家交流！
- **开发者 / 插件共建 QQ 群**：`1057534066`（欢迎熟悉 AI Coding Agent 或任意一端技术栈的开发者加入，入群请填写你的 GitHub 英文 ID 供管理员核验；日常用户交流请移步 `1136216873`）。

## 开源协议 / License

本项目基于 **GPL-3.0-only** 协议开源。提交贡献即表示你同意将代码以同一协议授权给本项目。
