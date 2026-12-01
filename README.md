# 弥音 · MELUNE

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/hero-banner.webp" width="100%" alt="弥音 · MELUNE Banner">
  </a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <strong>弥音 · MELUNE</strong> —— 一个专为 Android 打造的简约、精致、纯端侧无广告第三方音乐播放器。<em>音乐终会停止，余音却可以绵延。</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>官方网站（melune.eu.cc）</strong></a> ·
  📦 <a href="https://github.com/xhd2005/puretone/releases/latest">下载最新版 APK</a> ·
  🧩 <a href="https://github.com/xhd2005/melune-plugins">官方扩展插件源</a> ·
  💬 <a href="https://github.com/xhd2005/puretone/issues">反馈与建议</a>
</p>

<p align="center">
  <a href="https://melune.eu.cc/"><img src="https://img.shields.io/badge/Website-melune.eu.cc-3456be?logo=googlechrome&logoColor=white" alt="Official Website"></a>
  <a href="https://github.com/xhd2005/puretone/releases/latest"><img src="https://img.shields.io/github/v/release/xhd2005/puretone?label=Release&color=3456be" alt="Latest Release"></a>
  <a href="https://github.com/xhd2005/puretone/actions/workflows/android-build.yml"><img src="https://img.shields.io/github/actions/workflow/status/xhd2005/puretone/android-build.yml?branch=main&label=Android%20CI" alt="Android CI"></a>
  <img src="https://img.shields.io/badge/Capacitor-7.6-119eff?logo=capacitor" alt="Capacitor">
  <img src="https://img.shields.io/badge/Vue-3.5-brightgreen?logo=vue.js" alt="Vue 3">
  <img src="https://img.shields.io/badge/TypeScript-5.8-blue?logo=typescript" alt="TypeScript">
  <img src="https://img.shields.io/badge/Kotlin-Media3%201.5-7f52ff?logo=kotlin" alt="Kotlin Media3">
  <img src="https://img.shields.io/badge/Platform-Android%2010%20~%2017-brightgreen?logo=android" alt="Android 10 to 17">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-orange" alt="License GPLv3"></a>
</p>

---

## 📱 界面预览

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-light.webp" alt="浅色液态玻璃主页" /><br />
      <sub><strong>浅色液态玻璃主页</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-dark.webp" alt="深色 OLED 主页" /><br />
      <sub><strong>深色 OLED 主页</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/np-moonsea.webp" alt="封面流体播放页" /><br />
      <sub><strong>封面流体播放页</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/lyrics-krc.webp" alt="120Hz 逐字歌词" /><br />
      <sub><strong>120Hz 逐字歌词</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/library.webp" alt="资料库与歌单快照" /><br />
      <sub><strong>资料库与歌单快照</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/plugins-hub.webp" alt="沙箱扩展插件商店" /><br />
      <sub><strong>沙箱扩展插件商店</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/stats-7d.webp" alt="听歌洞察统计" /><br />
      <sub><strong>听歌洞察统计</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/poster-melune.webp" alt="1080P 歌词海报工坊" /><br />
      <sub><strong>1080P 歌词海报工坊</strong></sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-vinyl.webp" alt="横屏黑胶沉浸台" /><br />
      <sub><strong>横屏黑胶沉浸台 · 原生零白屏流光翻转</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-coverflow.webp" alt="横屏 3D 封面墙" /><br />
      <sub><strong>横屏 3D 封面墙 · 120Hz 阻尼惯性滑动</strong></sub>
    </td>
  </tr>
</table>

<p align="center">
  <sub>更多界面主题与功能亮点，欢迎访问 <a href="https://melune.eu.cc/">弥音官方网站（melune.eu.cc）</a> 体验。</sub>
</p>

## ✨ 核心特性

- **极致美学与交互细节**：采用 iOS 26 Liquid Glass 质感设计，支持浅色 / 深色 / 跟随系统自适应（配备自动化 `.dark` 根节点可见性门禁）、专辑封面动态流体取色、时段问候首页、资料库双列毛玻璃快捷卡片（一键开播）、底部迷你条跟手阻尼横滑切歌、零闪屏月夜开屏与简/繁/英三语界面。
- **数据路径透明**：100% 纯端侧直连，所有协议请求与本地数据均由设备直接完成；不架设任何音频中转服务器，不提供云端账号托管，永久无广告。
- **音乐推荐**：支持每日推荐、精选歌单与个性化发现，首页内容支持本地 SQLite 快照秒开。
- **多维探索**：支持歌曲、歌手、专辑、歌单 4 页签全库搜索与多分类热搜榜，快速触达心仪曲目。
- **歌手与专辑档案**：提供高清歌手主页（作品/专辑/粉丝统计、简介弹窗、关注/取关、热门与最新筛选、合唱多歌手选择器）与完整专辑详情页。
- **进阶播放**：基于 Jetpack Media3 原生 2 曲前瞻队列，支持队列置顶/移除、播放模式切换、倍速播放、余弦淡入淡出切歌（关闭 / `1.5s` / `3s` / `5s`），并在 seek 短暂缓冲期保持播放态稳定，彻底消除封面缩放抽搐与进度条回弹。
- **零中断自愈与试听拦截**：每首曲目独立绑定 HTTP 请求头，彻底隔离预加载下一首报错；全链路拦截 30s / 60s 试听片段与提前 EOF 截断流，异常时按多级原地精确秒数续播，绝不中途自动切歌。
- **全局竖屏锁定 & 零闪屏插件化横屏舞台**：日常使用全局锁死竖屏绝不误旋转；主程序保持纯粹竖屏，由「封面视界 v3.1.0」按需注册 **「居中词轴沉浸台」「2D 自由平铺 Folia 封面矩阵」「2-Layer GPU 零闪烁 3D 封面墙」** 三档横屏模式与时间预算高帧率竖版封面视界（记忆上次模式、独立开关与自动释放显存）。
- **原生 Kotlin 旗舰桌面悬浮歌词**：零 WebView `TYPE_APPLICATION_OVERLAY` 悬浮窗适配 Android 11–17 `WindowContext` 挂载与原生歌词时间轴直驱引擎，息屏/后台丝滑滚动不丢句；支持 **液态玻璃（Liquid Glass）/ 极简悬浮** 双主题、可选「应用内显示」、3.5s/5s 实时预览、双行/译文、3 档字号、4 档配色、垂直拖动记忆与 `FLAG_NOT_TOUCHABLE` 触摸穿透锁定 + 通知栏一键解锁。
- **原创 `melune-ext/v1` 沙箱扩展生态**：主程序核心保持 100% 纯净合规，坚持 **「UI 100% 弥音原生统一 · 能做成插件的尽量做成插件」** 原则；预置官方精选扩展源 [`xhd2005/melune-plugins`](https://github.com/xhd2005/melune-plugins)（冷启动零请求、按需同步、绝不自动安装），提供 **普通模式 / 开发者模式** 双视图、App Store 级「精选推荐」大卡、4 字极简短名与实时状态徽章、**独立于 App 本体的单插件/批量热更新**（实时防缓存通道 + SHA-256 校验 + 无损保留数据）、首页快捷胶囊直达及 `melune://ext/install` 深链安装。
- **私人 FM**：智能推荐个性化电台，并在播放接近队列尾部时提前续载，息屏不断流。
- **云端歌单与 0ms 乐观秒开快照**：自建/编辑歌单统一采用 iOS 26 底部液态玻璃抽屉；支持 0ms 乐观建单、加歌/首曲封面即时同步与 25s 防云端缓存滞后覆盖守卫；本地 SQLite 快照通过云端版本号 `totalVer` 校验，未变动时 0 网络请求秒开「我喜欢」与千首大歌单。
- **本地智能缓存与离线直放**：基于 `DynamicLruCacheEvictor` + Media3 `SimpleCache`，支持 `500 MB / 1 GB / 2 GB（默认）/ 4 GB / 无上限` 五档热调，按「曲目 + 音质 + 音源」分桶隔离（试听片段不落盘），弱网与飞行模式自动本地直放，音频缓存与歌单快照独立透明清理。
- **歌曲详情与评论**：支持查看多音质规格档案，以及推荐 / 最热 / 最新 / 热词 4 模式评论、楼中楼清洗去重、百余种原生 Emoji 映射、实时点赞与回复。
- **120Hz 硬件 Canvas 零闪烁逐字歌词与海报工坊**：内置「酷狗 KRC 逐字 + 译文 → 网易云双语 LRC → LRCLIB」三级回退引擎，采用单 `<canvas>` 硬件 2D 直绘引擎彻底杜绝 WebView 逐字与切行闪烁，支持「逐字扫光 / 极简行级」双样式、120Hz 弹簧滚动、3 档字号、单曲记忆词轴微调、副歌高潮标记跳转与 5 模板 1080P 歌词海报工坊。
- **音频增强**：内置 32-bit Float 自研 `PureToneDspAudioProcessor`（5 档零爆音切档均衡器 + 响度提升与透明软限幅器）及真实 Hi-Res / FLAC / OGG 320 解析。
- **全端 5 键播控与桌面小组件**：全端统一「点上一曲直接切歌」（原生 15 首播放历史栈保障息屏零延迟回切）；系统媒体卡片与锁屏媒体控升级 5 键完整布局（动态播放模式 + 上一曲 + 播放/暂停 + 下一曲 + 红心）并兼容 Android 16/17 官方 Live Updates 实时词条，配套 4×2 封面动态取色桌面小组件。
- **多账号与听歌洞察**：支持 Android Keystore AES-256-GCM 硬件加密存储会话、多账号切换以及 iOS 屏幕时间风格的本地听歌统计图表。
- **持久化与迁移备份**：全量偏好、队列、历史与快照由原生 SQLite 持久化存储；支持导出/恢复纯文本 JSON 备份（严格排除所有登录 Cookie 与 Token）。
- **全机型兼容**：内置构建期 CSS 兼容降级插件，自动为 Android 11 / Chromium 80+ 旧版 WebView 展开现代语法，老机型与旗舰机同样流畅。
- **应用内双渠道自动更新（稳定版 / Beta 尝鲜）**：冷启动静默检测新版本（区分「稍后提醒」与「忽略此版本」），支持自由切换 **稳定版（`latest.json`）** 与 **Beta 尝鲜（`beta.json`）** 双渠道与完整 SemVer 2.0 预发布排序，内置多路国内加速镜像、jsDelivr CDN、自定义镜像前缀与端侧 APK SHA-256 强制校验。
- **持续集成**：完善的 GitHub Actions 流水线，自动完成类型检查、双端单元测试、永久签名构建、Release 发布与 `updates` 分支清单同步。

## 🧩 扩展插件生态（`melune-ext/v1`）

弥音主程序保持极简与合规，不内置签到脚本、自动组队或第三方音源爬虫。所有可选进阶能力均通过原创的 **`melune-ext/v1`** 沙箱扩展体系承载：

- **默认官方精选源**：[`xhd2005/melune-plugins`](https://github.com/xhd2005/melune-plugins)（精选 10 款 4 字短名官方扩展：**「每日签到」「自动组队」「音源解灰 v1.3.0」「歌单导入 v2.0.1」「本地音乐 v2.3.1」「助眠定时」「歌词净化」「封面视界 v3.1.0」「歌曲下载 v1.1.0」「伴唱消音 v2.0.0」**；支持 **2048 点实时频域 STFT + 端侧 ONNX Runtime AI 超清双引擎纯伴奏**、千首大歌单导入、SAF 系统文件管理器目录扫描、横/竖屏视觉舞台解耦以及 MP3/FLAC 流式标签下载，全屏/抽屉/功能挂载按需统一调度）。冷启动零额外请求，仅在打开 **我的 → 扩展插件** 时按需拉取，插件独立于软件本身随时热更新，**绝不自动安装**。
- **普通/开发者双模式与硬核安全**：普通用户零技术噪音，一键开关即用并可「放到首页快捷直达」；开启「开发者模式」可解锁自定义源、安全模式、20 条沙箱日志与权限审计。底层强制 UTF-8 SHA-256 校验、零明文 Token 暴露、`ext.data.<id>:*` 隔离存储与声明式原生 Liquid Glass UI（零 `v-html`）。
- **插件开发与演进文档**：详见 👉 **[`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md)** 与 **[`docs/ROADMAP.md`](docs/ROADMAP.md)**（含 Pad 适配、本地识曲/下载与无头多音源路线图）。

## 🛠️ 技术栈

- **Mobile Runtime**: [Capacitor](https://capacitorjs.com/) 7.6
- **Frontend**: [Vue 3.5](https://vuejs.org/) + [TypeScript 5.8](https://www.typescriptlang.org/)
- **Build Tool**: [Vite](https://vite.dev/) 6（含自研旧版 WebView CSS 兼容插件）
- **State Management**: [Pinia](https://pinia.vuejs.org/) 3 + 原生 SQLite KV 持久化
- **CSS**: [Tailwind CSS](https://tailwindcss.com/) v4.1
- **Routing**: [Vue Router](https://router.vuejs.org/) 4
- **Package Manager**: [pnpm](https://pnpm.io/) 9+
- **Native Audio Engine**: [Android Jetpack Media3](https://github.com/androidx/media) 1.5.1（`ExoPlayer` + `MediaSessionService` + `SimpleCache`）
- **Native Network & System**: [Kotlin](https://kotlinlang.org/) + [OkHttp](https://square.github.io/okhttp/) 4.12 + `kotlinx.coroutines` 1.9 + Android AppWidget
- **Protocol Engine**: [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)（`server` 子模块，端侧零中转直连）
- **Testing**: [Vitest](https://vitest.dev/) 3（195 项前端测试）+ JUnit 4（Android 原生单测）

## 🚀 快速开始

### 前置要求

- [Node.js](https://nodejs.org/) 22+
- [pnpm](https://pnpm.io/) 9+
- [JDK 21](https://adoptium.net/)（Temurin 推荐，Android 工程指定 `JavaVersion.VERSION_21`）
- Android SDK 35（`platforms;android-35`、`build-tools;35.0.0`）

请确保当前终端已配置 `JAVA_HOME` 与 `ANDROID_HOME`（或 `ANDROID_SDK_ROOT`）：

**macOS / Linux（Bash）：**

```bash
export JAVA_HOME="/path/to/jdk-21"
export ANDROID_HOME="$HOME/Android/Sdk"
```

**Windows（PowerShell）：**

```powershell
$env:JAVA_HOME = "C:\Android\jdk-21"
$env:ANDROID_HOME = "C:\Android\Sdk"
$env:ANDROID_SDK_ROOT = "C:\Android\Sdk"
```

### 本地开发

1. **克隆仓库（含 `server` 子模块）**

   ```bash
   git clone https://github.com/xhd2005/puretone.git
   cd puretone
   git submodule update --init --recursive
   ```

2. **安装依赖**

   ```bash
   pnpm install
   ```

3. **前端开发、类型检查与全量单元测试**

   ```bash
   pnpm dev
   pnpm typecheck
   pnpm test
   ```

4. **原生 Kotlin 模块一览**

   Android 原生层位于 `android/app/src/main/java/com/xhd2005/puretone/`，负责音频播放、磁盘缓存、零 CORS 网络与系统集成：

   | 模块文件 | 用途 |
   | --- | --- |
   | `player/EchoPlaybackService.kt` | Media3 `ExoPlayer` 前台播放服务、每曲独立请求头、2 曲前瞻队列、预加载错误隔离、60s 试听/提前 EOF 检测、`DynamicLruCacheEvictor`（默认 2 GB）、余弦淡入淡出、无削波减法 EQ、响度均衡与 Live Updates |
   | `plugins/EchoPlayerPlugin.kt` | Capacitor 播放控制桥接插件（加载、续播定位、`syncUpcomingTracks`、`playbackRecovery` 事件与单曲/全局缓存管理） |
   | `plugins/EchoHttpPlugin.kt` | 基于 OkHttp 4.12 的零 CORS 原生 HTTP 插件（完整保留多条 `Set-Cookie` 与二进制流） |
   | `plugins/EchoSystemPlugin.kt` | SQLite KV 存储、多路镜像 SHA-256 校验更新下载与安装、安全区、触感反馈与相册存图/系统分享 |
   | `ui/FluidTransitionCurtainView.kt` | 原生 `DecorView` 专辑动态流光幕布（与 `WindowManager` 旋转同帧重绘，彻底消除横竖屏切换半边白屏） |
   | `overlay/DesktopLyricsOverlayManager.kt` | 原生 `TYPE_APPLICATION_OVERLAY` 桌面悬浮歌词（前台自动避让、5s 预览、双行/译文、4 档配色、拖动记忆与穿透锁定通知解锁） |
   | `plugins/AudioTagWriter.kt` | 流式 64 KB MP3 ID3v2.3 / FLAC Vorbis 元数据、专辑封面与逐字歌词内嵌写入器（零大文件 OOM，兼容 `melune-song-download`） |
   | `widget/PureToneWidgetProvider.kt` | 4×2 封面动态取色桌面播控小组件（播放/切歌/红心联动） |

5. **构建前端、同步 Android 并运行原生单测与调试打包**

   ```bash
   pnpm build
   npx cap sync android
   cd android
   ./gradlew :app:testDebugUnitTest :app:assembleDebug
   ```

   **常见问题：**
   - **`server/` 目录为空导致构建报错**：在仓库根目录执行 `git submodule update --init --recursive` 拉取 `KuGouMusicApi` 子模块。
   - **Gradle 报 JVM 版本不匹配**：确认 `JAVA_HOME` 指向 JDK 21，且 `java -version` 输出 21.x。
   - **本地编译 Release 正式签名包**：在 `android/keystore.properties` 中配置 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`；未配置时可正常编译临时签名的 Debug 包，但无法直接覆盖安装正式 Release 包。
   - **修改前端或原生代码后生效**：前端改动需重新执行 `pnpm build && npx cap sync android` 后再打包 APK。

## 🏗️ 编译发布

项目使用 GitHub Actions（[android-build.yml](.github/workflows/android-build.yml)）进行自动化构建。每次推送 `main` 或手动触发 `workflow_dispatch` 时会自动运行类型检查、195 项前端测试、Android 原生单元测试并上传 APK CI 产物；每当推送 `v*` 格式的 Tag 时，还会自动区分正式版与预发布（`v*-beta*` / `v*-rc*`），使用永久发布证书签名构建、校验指纹、分别维护 `latest.json` 与 `beta.json`、创建 GitHub Release 并同步刷新 `updates` 分支与 jsDelivr CDN 缓存。

**手动编译正式包：**

```bash
pnpm typecheck && pnpm test && pnpm build
npx cap sync android
cd android && ./gradlew :app:testDebugUnitTest :app:assembleRelease --no-daemon
```

## 📦 打包产物

- **正式安装包**：`MELUNE-vX.Y.Z-release.apk`（位于 GitHub Releases 与 CI Artifact `MELUNE-Release-APK`）
- **调试安装包**：`app-debug.apk`（位于 CI Artifact `MELUNE-Debug-APK`）
- **更新清单**：`latest.json`（随 Release 及 `updates` 分支同步发布，包含版本号、体积与 APK SHA-256 摘要）

### 🔐 永久签名与无损升级

弥音永久固定应用包名 `com.xhd2005.puretone` 与 50 年期正式发布签名证书（SHA-256：`89c6ca074542578f6faf341ad1a8f57cbac72f1c89e954fbd3f15756d203a723`）。任意旧版本弥音 / PureTone 均可直接覆盖安装新版本，账号登录态、歌单快照、听歌统计、EQ 与本地音频缓存 100% 无损保留。

## 💬 反馈与作者

- **官方网站**：[melune.eu.cc](https://melune.eu.cc/)
- **问题反馈与建议**：[GitHub Issues](https://github.com/xhd2005/puretone/issues)
- **正式版下载与日志**：[GitHub Releases](https://github.com/xhd2005/puretone/releases/latest)
- **作者**：Hayden Xue（[@xhd2005](https://github.com/xhd2005)）

## 🙏 鸣谢

感谢以下开源项目及其贡献者与实测伙伴提供的支持（完整许可清单见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）：

- [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) - 酷狗概念版端侧接口协议与加密签名技术参考
- [Android Jetpack Media3](https://github.com/androidx/media) - 原生 ExoPlayer、MediaSessionService 与 SimpleCache 音视频基础设施
- [Capacitor](https://github.com/ionic-team/capacitor) - 现代 Web-to-Native 跨端容器与 Kotlin 原生桥接框架
- [OkHttp](https://github.com/square/okhttp) - 高性能零 CORS 原生 HTTP 客户端与下载器引擎
- [Kotlin](https://github.com/JetBrains/kotlin) & [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) - Android 原生服务与异步协程支撑
- [AndroidX](https://github.com/androidx/androidx) & [Google Guava](https://github.com/google/guava) - 系统兼容性、SplashScreen 与 MediaSession 异步原语
- [Vue 3](https://github.com/vuejs/core)、[Vue Router](https://github.com/vuejs/router) & [Pinia](https://github.com/vuejs/pinia) - 前端响应式视图、路由与状态管理生态
- [Tailwind CSS](https://github.com/tailwindlabs/tailwindcss) & [TypeScript](https://github.com/microsoft/TypeScript) - 原子化 Liquid Glass 样式系统与静态类型保障
- [Vite](https://github.com/vitejs/vite) & [Vitest](https://github.com/vitest-dev/vitest) - 生产构建管线、自定义 CSS 门禁插件与自动化回归测试
- [Iconify](https://github.com/iconify/iconify) & [Tabler Icons](https://github.com/tabler/tabler-icons) - 统一按需打包的线性图标体系
- [LRCLIB](https://github.com/tranxuanthang/lrclib) - 开放免费的社区同步歌词兜底数据源
- [pako](https://github.com/nodeca/pako)、[crypto-js](https://github.com/brix/crypto-js)、[node-forge](https://github.com/digitalbazaar/forge)、[node-qrcode](https://github.com/soldair/node-qrcode)、[big-integer](https://github.com/peterolson/BigInteger.js) & [Axios](https://github.com/axios/axios) - KRC 歌词解压、加解密运算、二维码生成与 HTTP 适配
- [GitHub Actions](https://github.com/features/actions)、[jsDelivr](https://github.com/jsdelivr/jsdelivr) 与开源镜像节点 - 自动化签名发布与大陆多路加速更新分发
- 所有在 **Android 11 / ColorOS 11.1**、**vivo OriginOS**、**小米 HyperOS** 等真机上反复实测并反馈体验细节的社区伙伴

## 💡 灵感来源

本项目的设计、交互与工程文档结构受到以下开源项目的启发：

- [EchoMusic](https://github.com/hoowhoami/EchoMusic) - 一个简约、精致、功能强大的跨平台第三方音乐播放器
- [UnblockNeteaseMusic](https://github.com/UnblockNeteaseMusic/server) - 多源并发候选评分与无感换源匹配思路启发
- [SPlayer](https://github.com/imsyy/SPlayer) - 一个简约的开源音乐播放器
- [MoeKoeMusic](https://github.com/MoeKoeMusic/MoeKoeMusic) - 一款开源简洁高颜值的酷狗第三方客户端

## 📄 免责声明

本项目是基于公开 API 接口开发的纯端侧第三方音乐客户端，仅供个人学习和技术研究使用，完整 8 条声明与应用内 `ComplianceDisclaimerModal` 保持严格一致：

1. **开源学习与永久免费定位**：弥音 · MELUNE 由独立开发者 Hayden Xue (@xhd2005) 基于 GNU GPL-3.0 协议开源发布，仅面向跨平台移动端音频架构、Jetpack Media3 与 Liquid Glass 交互美学技术学习交流。本软件永久免费、无广告、无付费墙或商业变现。
2. **严禁倒卖、收费分发与商业利用**：严禁任何个人或组织将弥音安装包、源码、定制修改版、插件源或下载教程打包倒卖、付费解锁、会员代购或用于任何商业引流与盈利活动。官方仅通过 GitHub 免费开源发布，任何收费渠道均为盗卖欺诈。
3. **纯端侧直连与零资源托管声明**：本软件为完全运行于本地设备的纯客户端工具，开发者不架设、不运营任何音乐中转或资源服务器，亦不存储、上传、分发或提供任何受著作权保护的音频、歌词或封面文件，所有网络请求均由您的设备直接发起。
4. **知识产权归属与支持正版原则**：软件内检索、展示与播放的曲目音频、歌词文本、专辑封面、评论及平台权益，全部知识产权均归属于原音乐平台、唱片公司及合法著作权人所有。请尊重创作者并支持正版音乐服务，评估产物请于 24 小时内从个人设备中清除。
5. **扩展生态（`melune-ext/v1`）独立性与用户自主免责**：弥音主程序核心保持纯净合规，不内置第三方音源抓取、下载或自动化脚本；所有扩展均运行于受限的 `melune-ext/v1` 沙盒中，且仅在您手动安装与主动启用后按需运行。无论使用官方示例源或任意第三方社区插件，引发的账号风险、版权争议与合规责任均由用户与对应插件作者自行承担，与弥音作者无涉。
6. **隐私保护与本地数据边界**：本软件不收集、不上报任何个人信息与行为日志，账号会话通过 Android Keystore 硬件加密隔离于本机沙盒中；JSON 备份严格排除所有登录 Cookie 与 Token。
7. **GPL-3.0 开源许可与“按原样提供”责任限制**：本软件按 GNU GPL-3.0 许可证“按原样（AS-IS）”提供，不附带任何明示或默示担保；在适用法律允许的最大范围内，作者及贡献者不对使用本软件或任何扩展产生的直接、间接、附带或衍生损害承担责任。
8. **版权权利人通知与 24 小时快速下架通道**：若任何版权方认为本项目侵犯其合法权益，请携带权属证明通过 [GitHub Issues](https://github.com/xhd2005/puretone/issues) 联系，我们将在核实后 **24 小时内** 立即删除或下架相关内容。

**本项目不接受任何商业合作、广告或捐赠。**

## ⚖️ 开源协议

基于 [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html) 协议发布，完整协议文本见 [LICENSE](LICENSE)。

第三方依赖与授权说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
