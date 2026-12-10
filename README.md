# 弥音 · MELUNE

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/hero-banner.webp" width="100%" alt="弥音 · MELUNE v2.8 Windows PC × Android 手机 × 平板三端旗舰海报">
  </a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <strong>弥音 · MELUNE</strong> —— 专为 <strong>Android 手机 / 平板</strong> 与 <strong>Windows PC 桌面</strong> 打造的简约、精致、纯端侧无广告<strong>开源酷狗第三方音乐客户端</strong>（兼容酷狗概念版曲库与多账号生态，双端共享核心、原生独立音频引擎）。<em>音乐终会停止，余音却可以绵延。</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>官方网站（melune.eu.cc）</strong></a> ·
  📱 <a href="https://github.com/HaydenXue/puretone/releases/latest"><strong>下载 Android 版（APK）</strong></a> ·
  💻 <a href="https://github.com/HaydenXue/puretone/releases"><strong>下载 Windows PC 版（~5 MB）</strong></a> ·
  🧩 <a href="https://github.com/HaydenXue/melune-plugins">官方扩展插件源</a> ·
  💬 <a href="https://github.com/HaydenXue/puretone/discussions">社区讨论</a> ·
  🐛 <a href="https://github.com/HaydenXue/puretone/issues">反馈与建议</a>
</p>

<p align="center">
  <a href="https://github.com/HaydenXue/puretone/stargazers"><img src="https://img.shields.io/github/stars/HaydenXue/puretone?style=flat&logo=github&color=f59e0b&label=Stars" alt="GitHub Stars"></a>
  <a href="https://melune.eu.cc/"><img src="https://img.shields.io/badge/Website-melune.eu.cc-3456be?logo=googlechrome&logoColor=white" alt="Official Website"></a>
  <a href="https://github.com/HaydenXue/puretone/releases/latest"><img src="https://img.shields.io/github/v/release/HaydenXue/puretone?label=Android%20Release&color=3456be" alt="Android Latest Release"></a>
  <a href="https://github.com/HaydenXue/puretone/releases"><img src="https://img.shields.io/badge/Desktop%20Release-v2.8-3456be?logo=windows" alt="Desktop v2.8 Release"></a>
  <a href="https://github.com/HaydenXue/puretone/actions/workflows/android-build.yml"><img src="https://img.shields.io/github/actions/workflow/status/HaydenXue/puretone/android-build.yml?branch=main&label=Android%20CI" alt="Android CI"></a>
  <a href="https://github.com/HaydenXue/puretone/actions/workflows/desktop-build.yml"><img src="https://img.shields.io/github/actions/workflow/status/HaydenXue/puretone/desktop-build.yml?label=Desktop%20CI" alt="Desktop CI"></a>
  <img src="https://img.shields.io/badge/Platform-Android%2010~17%20%7C%20Windows%20x64-brightgreen" alt="Android & Windows x64">
  <img src="https://img.shields.io/badge/Tauri-2.x%20%2B%20Rust-ffc131?logo=tauri&logoColor=black" alt="Tauri 2 + Rust">
  <img src="https://img.shields.io/badge/Capacitor-7.6-119eff?logo=capacitor" alt="Capacitor">
  <img src="https://img.shields.io/badge/Vue-3.5-brightgreen?logo=vue.js" alt="Vue 3">
  <img src="https://img.shields.io/badge/Kotlin-Media3%201.5-7f52ff?logo=kotlin" alt="Kotlin Media3">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-orange" alt="License GPLv3"></a>
</p>

---

## ⚡ 为什么选择弥音 · MELUNE？

| 维度 | 弥音 · MELUNE（Tauri v2 + Rust / Media3） | 常见 Electron 音乐客户端 |
| --- | --- | --- |
| **Windows 安装包体积** | **~5 MB**（系统原生 WebView2 + 静态 Rust 音频引擎） | 120 – 260 MB（内嵌完整 Chromium + Node.js） |
| **原生音频引擎** | 纯 Rust **双卡座无缝混音** · Symphonia + `cpal` + 原生 DSD64–256 + 10 段 EQ + FFT 空间卷积 + ITU-R BS.1770 响度均衡 | 浏览器 `<audio>` 标签或 JS 软混 |
| **弱网 & 蓝牙稳定性** | **4.0 秒大缓冲 + 2.2 秒滞回防抖 + HTTP Range 断点续传**；蓝牙热插拔自动切换 A2DP / 规避免提 HFP | 弱网高频卡顿、切蓝牙常需重启 |
| **多端协同（零后端）** | **三端对称「弥音接力 2.0」**：手机 ↔ 平板 ↔ 电脑互控、推给对方下一首、自动独占播放、续播提醒胶囊、**家庭无损音乐 NAS 直连串流** | 需第三方服务器或无多端接力 |
| **视觉与动效** | **Apple HIG 16px 同心圆角 + iOS 26 / macOS Tahoe 五层光学液态玻璃** + 苹果液态玻璃托盘控制台 + 零白边悬浮滚动条 | 通用 Web 页面或厚重皮肤 |
| **扩展与隐私** | **`melune-ext/v1` 沙箱插件生态** · 硬件级凭据加密 · 零后端中转 · 永久开源免费无广告 | 闭源黑盒或广告堆砌 |

> 💡 **喜欢弥音？** 点击右上角 ⭐ **Star** 支持持续迭代，或在 [Discussions](https://github.com/HaydenXue/puretone/discussions) 与社区一起讨论下一代特性！

---

## 🖼️ 全端界面预览

### Windows PC 桌面端（Tauri v2 · Apple HIG 同心圆角与液态玻璃）

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-dark.webp" alt="PC 桌面端 OLED 深色三栏液态玻璃主页" /><br />
      <sub><strong>OLED 深色三栏主页 · 16px 悬浮玻璃底栏 + 零白边滚动条</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-light.webp" alt="PC 桌面端浅色空气玻璃三栏主页" /><br />
      <sub><strong>浅色空气玻璃主页 · 实时解码规格徽章 + 120Hz 侧栏词轴</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-vinyl.webp" alt="PC 沉浸全屏黑胶唱片舞台" /><br />
      <sub><strong>沉浸黑胶唱片舞台 · 金属唱臂联动 + 词轴偏移微调与高潮直跳</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-connect.webp" alt="PC 弥音接力 2.0 局域网协同工作台" /><br />
      <sub><strong>弥音接力 2.0 · 三端免密互联 / 待播队列遥控 / FLAC·DSD 无线传歌</strong></sub>
    </td>
  </tr>
</table>

### Android 手机端核心体验

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-light.webp" alt="浅色晶透液态玻璃主页" /><br />
      <sub><strong>浅色晶透玻璃主页</strong></sub>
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
      <img src="docs/screenshots/mobile-connect.webp" alt="弥音接力 2.0 极简遥控抽屉" /><br />
      <sub><strong>弥音接力 2.0 遥控抽屉</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/audio-workbench.webp" alt="4 标签音频与空间音效工作台" /><br />
      <sub><strong>4 标签音频工作台</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/fm-light.webp" alt="浅彩黑胶私人 FM" /><br />
      <sub><strong>浅彩黑胶私人 FM</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/stats-7d.webp" alt="Replay 浅彩档案卡与听歌洞察" /><br />
      <sub><strong>Replay 档案与洞察</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/plugins-hub.webp" alt="melune-ext/v1 扩展插件商店" /><br />
      <sub><strong>沙箱扩展插件商店</strong></sub>
    </td>
  </tr>
</table>

### 平板适配与横屏沉浸舞台

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/tablet-nowplaying.webp" alt="平板横屏双栏播放舞台" /><br />
      <sub><strong>平板横屏双栏播放舞台 · 左控台 + 右常驻 120Hz 歌词/队列</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/tablet-home.webp" alt="平板液态玻璃边栏主页" /><br />
      <sub><strong>平板液态玻璃边栏 · 宽屏多列栅格主页</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-vinyl.webp" alt="横屏沉浸台" /><br />
      <sub><strong>横屏沉浸台 · 120Hz 双语逐字歌词与零白屏流光翻转</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-coverflow.webp" alt="横屏 3D 封面墙" /><br />
      <sub><strong>横屏 3D 封面墙 · 2-Layer GPU 零闪烁惯性滑动</strong></sub>
    </td>
  </tr>
</table>

<p align="center">
  <sub>更多界面主题与功能亮点，欢迎访问 <a href="https://melune.eu.cc/">弥音官方网站（melune.eu.cc）</a> 体验。</sub>
</p>

## ✨ 核心特性

### 💻 Windows PC 桌面端（`v2.8` · Tauri v2 + 纯 Rust 双卡座音频引擎）
- **纯 Rust 双卡座无缝音频引擎（~5 MB 极轻安装）**：基于 `Symphonia`（FLAC / MP3 / OGG / WAV / M4A / Matroska）+ 原生 **DSD64–256 解码** + `cpal` 声卡直出 + 10 段 32-bit DSP EQ + FFT 空间卷积 + ITU-R BS.1770 响度均衡；内置 **4.0 秒弱网环形缓冲 + 2.2 秒滞回防抖 + HTTP Range 断点续传** 与蓝牙 A2DP 热插拔自动切换（规避 HFP 单声道低音质）。
- **Apple HIG 液态玻璃三栏与沉浸黑胶舞台**：全局 16px 同心圆角与底部实时解码规格（`FLAC · 96k/24b` / `DSD128`）悬浮玻璃底栏，零白边原生滚动条；支持 **双栏沉浸 / 纯享居中 / 黑胶唱片舞台（金属唱臂联动）**、单曲词轴偏移微调（`±0.5s`）、歌词悬停时间戳直跳、一体化声卡/EQ/音效快捷面板、液态玻璃托盘右键控制台，以及支持双行歌词与展开待播队列的置顶迷你悬浮窗。
- **高效歌单管理与批处理工作台**：支持列头点击排序记忆、**曲目表格批量多选浮条**（全选 / 反选 / 下一首播 / 批量入歌单 / 批量下载 / 推给设备 / 批量移出）、**歌单重复曲目智能扫描与一键清理**、`Ctrl+K` Spotlight 命令面板、拖拽入歌单、2,000+ 曲目虚拟滚动与高并发本地下载管理器。
- **三端对称「弥音接力 2.0」与家庭无损 NAS**：零后端局域网直连手机 / 平板 / 电脑，支持同账号 HMAC 免密互认、远端待播队列秒切、**FLAC / DSD 无线直传手机曲库**、15 分钟内暂停也可触发的智能续播提醒胶囊（手机顶部灵动岛胶囊 / PC 底部玻璃胶囊）、自动独占播放与家庭无损 NAS 零占用直连串流。

### 📱 Android 手机 & 平板端（Capacitor 7 + Jetpack Media3）

- **开源酷狗第三方客户端 · 100% 纯端侧透明**：原生兼容酷狗概念版曲库、云端歌单与多账号体系，所有接口请求与本地存储均由设备直接完成；不架设任何音频中转或代理服务器，不托管账号凭证，永久免费无广告。
- **日/夜双态浅彩玻璃视觉体系**：以 iOS 26 Liquid Glass 美学为核心，支持浅色 / 深色 / 跟随系统自适应（配备自动化 `.dark` 根节点可见性门禁）；档案统计、最近播放、私人 FM、每日推荐与新歌速递 5 大核心页面全面采用白色模式浅彩玻璃 / 深色模式暗夜氛围双态设计，配合专辑封面动态流体取色、底部迷你条阻尼横滑切歌与简/繁/英三语界面。
- **完整 Android 平板与折叠屏适配**：基于原生 `TabletOrientationPolicy`，手机（`sw < 600dp`）保持默认竖屏防误转，平板与展开折叠屏（`sw >= 600dp`）自动解锁自由横竖屏旋转；提供左侧液态玻璃快速直达边栏、居中限宽底部抽屉、宽屏多列栅格，以及 Apple Music 风格的平板横屏双栏播放舞台（左封面控台 + 右常驻 120Hz 歌词 / 待播队列切换）。
- **4 标签音频与空间卷积工作台**：
  - **诚实音质校验条**：直连校验标准 / 高品 / 无损 FLAC / 真实 Hi-Res 实际落盘音质，拒绝虚假角标。
  - **内置 7 大云端歌曲音效**：支持 **伴奏 / 人声 / 钢琴 / 骨笛 / 尤克里里 / 唢呐 / DJ**，伴奏与人声共享云端 MKV 双音轨原地零缓冲秒切，效果跨曲持久化。
  - **原生空间卷积引擎（`ConvolverDsp`）**：支持歌手音效、54 品牌耳机广场、1200+ 创作者预设市场以及本地 `.irs` / `.wav` 脉冲响应导入。
  - **响度过渡与 10 段精准 EQ**：内置 32-bit Float 自研 `PureToneDspAudioProcessor`，支持余弦淡入淡出切歌（`1.5s / 3s / 5s`）、响度提升与 512 点频响净空保护、干声侧链防抽吸及夜听护耳自动旁路。
- **全站零闪烁架构 & 旧版 WebView 全兼容**：全站抽屉升级 Direct-DOM 固定高度零重排拖拽架构（彻底消除音效/评论/个人中心上下拖动与松手回弹闪烁），并纳入 CI 自动化防闪烁门禁；构建期自研 CSS 降级插件自动展开现代语法并剥离 Tailwind v4 `in oklab` 渐变，确保 Android 10–11 / Chromium 80+ 老机型图标与毛玻璃同样丝滑完整。
- **弱网自愈、试听拦截与息屏连播加固**：基于 Jetpack Media3 原生 2 曲前瞻队列与每曲独立 HTTP 请求头隔离；全链路拦截 30s / 60s 试听片段与提前 EOF 截断流，异常原地精确秒数续播；配套 OkHttp / JS / 原生服务绑定超时看门狗、断网重连全页面自愈与 Doze 息屏连播防卡死保护。
- **多维音乐发现与私人 FM 漫游**：覆盖每日精选、55 官方实时排行榜、新歌速递、歌曲/歌手/专辑/歌单 4 页签全库搜索，以及升级版 **私人 FM**（红心 / 小众 / 速览 3 态黑胶漫游 + 口味/风格/探索偏好 + 44 个官方场景风格电台，尾曲提前续载不断流）。
- **120Hz 硬件 Canvas 逐字歌词与海报工坊**：内置「酷狗 KRC 逐字 + 译文 → 网易云双语 LRC → LRCLIB」三级回退引擎，单 `<canvas>` 硬件 2D 直绘零闪烁，支持「逐字扫光 / 极简行级」双样式、120Hz 弹簧滚动、单曲记忆词轴微调、副歌高潮标记一键跳转与 5 模板 1080P 歌词海报工坊。
- **原生 Kotlin 旗舰桌面悬浮歌词**：零 WebView `TYPE_APPLICATION_OVERLAY` 悬浮窗适配 Android 11–17 `WindowContext` 挂载与原生歌词时间轴直驱，后台/息屏丝滑不丢句；支持液态玻璃 / 极简悬浮双主题、可选应用内显示、双行/译文、3 档字号、4 档配色、垂直拖动记忆与触摸穿透锁定（通知栏一键解锁）。
- **云端歌单 0ms 快照与可调本地缓存**：支持 0ms 乐观建单、25s 防云端缓存滞后覆盖守卫与 `totalVer` 校验 SQLite 秒开千首大歌单；基于 `DynamicLruCacheEvictor` + Media3 `SimpleCache` 提供 `500 MB / 1 GB / 2 GB（默认）/ 4 GB / 无上限` 五档热调缓存（试听片段不落盘），飞行模式与弱网自动离线直放。
- **全端 5 键播控、评论区与桌面小组件**：全端统一「点上一曲直接切歌」（原生 15 首播放历史栈保障息屏零延迟回切）；系统与锁屏媒体卡片提供 5 键完整布局（动态播放模式 + 上一曲 + 播放/暂停 + 下一曲 + 红心）并兼容 Android 16/17 Live Updates 实时词条，配套 4×2 动态取色桌面小组件；评论页支持推荐/最热/最新/热词 4 模式、楼中楼去重、原生 Emoji 映射与点赞回复。
- **多账号硬件加密、Replay 洞察与双渠道更新**：Android Keystore AES-256-GCM 加密会话与多账号无缝切换、Replay 风格本地听歌洞察 Bento 统计、纯文本 JSON 迁移备份（严格排除所有 Cookie 与 Token）；应用内自由切换 **稳定版（`latest.json`）** 与 **Beta 尝鲜（`beta.json`）** 双渠道自动更新，多路加速镜像 + 端侧 APK SHA-256 强制校验。

## 🧩 扩展插件生态（`melune-ext/v1`）

弥音主程序保持极简与合规，不内置签到脚本、自动组队或第三方音源爬虫。所有可选进阶能力均通过原创的 **`melune-ext/v1`** 沙箱扩展体系承载，坚持 **「UI 100% 弥音原生统一 · 能做成插件的尽量做成插件」**：

- **默认官方精选源（双端零冲突分流）**：[`HaydenXue/melune-plugins`](https://github.com/HaydenXue/melune-plugins) 同仓维护两份独立清单——Android 端拉取 `melune-registry.json`（9 款官方扩展），**PC 桌面端拉取专属 `melune-desktop-registry.json`**（精选 **音源解灰 / 歌词净化 / 每日签到 / 自动组队** 4 款纯跨平台扩展，本地音乐与高并发下载已在 PC 端作为纯 Rust 原生能力内置）；冷启动零额外请求，仅按需同步，**绝不自动安装**，且独立于主程序随时 OTA 热更新：
  - **听歌识曲 v2.0.1**：常驻可控后台识曲悬浮球（单击即识 / 双击回应用 / 长按防误关），适配多端音频采集。
  - **封面视界 v3.1.0**：按需挂载竖版球面蜂窝歌手墙 + 横屏 3 档沉浸视觉舞台（居中词轴沉浸台 / 2D 封面矩阵 / 2-Layer GPU 零闪烁 3D 封面墙）。
  - **本地音乐 v2.5.0**：本机无损离线扫描播放、内嵌封面读取、SAF 选目录与国产 ROM 全链路通话/语音录音强过滤。
  - **歌单导入 v2.0.1**：三步极简外部歌单迁移、千首核对预览与批量入库。
  - **歌曲下载 v1.1.0**：64 KB 流式 MP3 ID3v2.3 / FLAC Vorbis 元数据、专辑封面与逐字歌词内嵌写入（零大文件 OOM）。
  - **音源解灰 v1.3.0** · **歌词净化 v1.2.0** · **每日签到 v1.2.0** · **自动组队 v1.2.0**。
- **普通/开发者双模式与硬核安全**：普通用户零技术噪音，一键开关即用并可「放到首页快捷胶囊直达」；开启「开发者模式」可解锁自定义源、安全模式、20 条沙箱日志与权限审计。底层强制 UTF-8 SHA-256 校验、零明文 Token 暴露、`ext.data.<id>:*` 隔离存储与声明式原生 Liquid Glass UI（零 `v-html`）。
- **插件开发与演进文档**：详见 👉 **[`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md)** 与 **[`docs/ROADMAP.md`](docs/ROADMAP.md)**。

## 🛠️ 技术栈

- **Desktop Runtime & Native Engine**: [Tauri v2](https://v2.tauri.app/) + [Rust](https://www.rust-lang.org/)（`Symphonia` 0.5 解码 + `cpal` 0.15 直出 + `lofty` 0.22 标签/封面 + `souvlaki` SMTC + `rusqlite` 加密 KV + `keyring` 系统密钥链）
- **Mobile Runtime & Native Engine**: [Capacitor](https://capacitorjs.com/) 7.6 + [Kotlin](https://kotlinlang.org/) + [Android Jetpack Media3](https://github.com/androidx/media) 1.5.1（`ExoPlayer` + `MediaSessionService` + `SimpleCache` + 自研 32-bit DSP / 空间卷积管线）+ [OkHttp](https://square.github.io/okhttp/) 4.12
- **Shared Frontend**: [Vue 3.5](https://vuejs.org/) + [TypeScript 5.8](https://www.typescriptlang.org/) + [Pinia](https://pinia.vuejs.org/) 3 + [Vue Router](https://router.vuejs.org/) 4 + [Tailwind CSS](https://tailwindcss.com/) v4.1 + [Vite](https://vite.dev/) 6
- **Package Manager**: [pnpm](https://pnpm.io/) 9+
- **Protocol Engine**: [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)（`server` 子模块，端侧零中转直连）
- **Testing**: [Vitest](https://vitest.dev/) 3（398 项前端与跨端单测 · 67 套件）+ Rust `cargo test`（41 项桌面原生引擎单测）+ JUnit 4（Android 原生单测）

## 🚀 快速开始

### 前置要求

- [Node.js](https://nodejs.org/) 22+ & [pnpm](https://pnpm.io/) 9+
- **构建 Windows PC 桌面端**：[Rust](https://rustup.rs/)（stable 工具链）+ 系统内置 Microsoft Edge WebView2 运行时
- **构建 Android 手机/平板端**：[JDK 21](https://adoptium.net/)（Temurin 推荐）+ Android SDK 35（`platforms;android-35`、`build-tools;35.0.0`）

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
   git clone https://github.com/HaydenXue/puretone.git
   cd puretone
   git submodule update --init --recursive
   ```

2. **安装依赖**

   ```bash
   pnpm install
   ```

3. **前端开发、类型检查与全量单元测试（含 PC 预览 `?desktop=1`）**

   ```bash
   pnpm dev          # 浏览器访问 http://localhost:5173/?desktop=1 可预览 PC 桌面端界面
   pnpm typecheck
   pnpm test
   ```

4. **Windows PC 桌面端开发、Rust 单测与一键本地打包**

   PC 原生层位于 `src-tauri/src/`（`audio/{mod,decoder,dsp,cache,smtc}.rs`、`http.rs`、`storage.rs`、`local_media.rs`、`lib.rs`）：

   ```powershell
   # 运行纯 Rust 原生音频、缓存与加密存储单元测试
   cargo test --manifest-path src-tauri/Cargo.toml

   # 启动 PC 桌面端开发窗口
   pnpm desktop:dev

   # 本地一键打包 Windows x64 安装包（NSIS）与绿色便携版
   pnpm desktop:package
   ```

5. **原生 Kotlin 模块一览**

   Android 原生层位于 `android/app/src/main/java/com/HaydenXue/puretone/`，负责音频播放、DSP/卷积音效、平板方向策略、磁盘缓存、零 CORS 网络与系统集成：

   | 模块文件 | 用途 |
   | --- | --- |
   | `player/EchoPlaybackService.kt` | Media3 `ExoPlayer` 前台播放服务、每曲独立请求头、2 曲前瞻队列、预加载错误隔离、60s 试听/提前 EOF 检测、`DynamicLruCacheEvictor`（默认 2 GB）、余弦淡入淡出、息屏连播看门狗与 Live Updates |
   | `player/PureToneDspAudioProcessor.kt` | 32-bit Float 自研音频处理器（10 段 EQ、512 点频响净空防削波、干声侧链响度提升与夜听自动旁路） |
   | `player/ConvolverDsp.kt` / `SpatialEffectRepository.kt` | 原生空间卷积 DSP 引擎与脉冲响应管理（歌手/耳机广场/创作者预设及本地 `.irs`/`.wav` 导入） |
   | `plugins/TabletOrientationPolicy.kt` | 手机竖屏锁定（`sw < 600dp`）与平板/折叠屏自由横竖屏旋转（`sw >= 600dp`）统一策略引擎 |
   | `plugins/EchoPlayerPlugin.kt` | Capacitor 播放控制桥接插件（加载、续播定位、云端 MKV 双音轨秒切、`syncUpcomingTracks`、`playbackRecovery` 与缓存管理） |
   | `plugins/EchoHttpPlugin.kt` | 基于 OkHttp 4.12 的零 CORS 原生 HTTP 插件（完整保留多条 `Set-Cookie`、超时看门狗与二进制流） |
   | `plugins/EchoSystemPlugin.kt` | SQLite KV 存储、多路镜像 SHA-256 校验更新下载与安装、本地音频扫描与国产 ROM 录音过滤、安全区与系统分享 |
   | `audio/AudioMatchForegroundService.kt` / `AudioMatchOrbManager.kt` | 常驻可控后台听歌识曲前台服务与桌面悬浮球交互管理器 |
   | `ui/FluidTransitionCurtainView.kt` | 原生 `DecorView` 专辑动态流光幕布（与 `WindowManager` 旋转同帧重绘，彻底消除横竖屏切换半边白屏） |
   | `overlay/DesktopLyricsOverlayManager.kt` | 原生 `TYPE_APPLICATION_OVERLAY` 桌面悬浮歌词（前台自动避让、双主题、双行/译文、4 档配色、拖动记忆与穿透锁定） |
   | `plugins/AudioTagWriter.kt` | 流式 64 KB MP3 ID3v2.3 / FLAC Vorbis 元数据、专辑封面与逐字歌词内嵌写入器（零大文件 OOM，兼容 `melune-song-download`） |
   | `widget/PureToneWidgetProvider.kt` | 4×2 封面动态取色桌面播控小组件（播放/切歌/红心联动） |

6. **构建前端、同步 Android 并运行原生单测与调试打包**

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

## 🏗️ 编译发布（双端物理隔离流水线）

项目在同一个 Monorepo 中通过两条完全隔离的 GitHub Actions 流水线分别自动化构建发布两端：

- **Windows PC 桌面端（[desktop-build.yml](.github/workflows/desktop-build.yml)）**：推送 `desktop-v*` 标签（如正式版 `desktop-v2.7.4` 或测试版 `desktop-v2.7.4-beta.x`）时自动在 `windows-latest` 上运行全量前端 + Rust 单测、构建 NSIS 安装包与绿色便携版 ZIP、生成 `SHA256SUMS.txt`、发布独立 GitHub Release（配置 `make_latest: false` 不干扰手机端 `/releases/latest`），并仅更新 `updates` 分支中的 `desktop-latest.json` / `desktop-beta.json` 与 jsDelivr 缓存。
- **Android 手机 & 平板端（[android-build.yml](.github/workflows/android-build.yml)）**：推送 `main` 运行全量回归（355 项前端单测 · 61 套件 + Android 单测）；推送 `v*` 标签时使用永久证书签名发布 Release APK，并仅维护 `updates` 分支中的 `latest.json` / `beta.json`。

**手动编译正式包：**

```bash
# Windows PC 桌面端（NSIS 安装包 + 绿色便携版）
pnpm desktop:package

# Android 正式签名 APK
pnpm typecheck && pnpm test && pnpm build
npx cap sync android
cd android && ./gradlew :app:testDebugUnitTest :app:assembleRelease --no-daemon
```

## 📦 打包产物

- **Windows PC 安装版**：`MELUNE-vX.Y.Z-x64-setup.exe`（位于 GitHub Releases `desktop-v*` 与 CI Artifact `MELUNE-Desktop-Windows-x64`）
- **Windows PC 绿色便携版**：`MELUNE-vX.Y.Z-Windows-x64-Portable.zip`（解压双击 `MELUNE.exe` 即用）
- **Android 正式安装包**：`MELUNE-vX.Y.Z-release.apk`（位于 GitHub Releases `v*` 与 CI Artifact `MELUNE-Release-APK`）
- **双端隔离更新清单**：手机端 `latest.json` / `beta.json`；PC 桌面端 `desktop-latest.json` / `desktop-beta.json`（均附带 SHA-256 摘要，互不串推）

### 🔐 永久签名与无损升级

弥音永久固定应用包名 `com.xhd2005.puretone` 与 50 年期正式发布签名证书（SHA-256：`89c6ca074542578f6faf341ad1a8f57cbac72f1c89e954fbd3f15756d203a723`）。任意旧版本弥音 / PureTone 均可直接覆盖安装新版本，账号登录态、歌单快照、听歌统计、EQ/卷积预设与本地音频缓存 100% 无损保留。

## 💬 反馈与作者

- **官方网站**：[melune.eu.cc](https://melune.eu.cc/)
- **问题反馈与建议**：[GitHub Issues](https://github.com/HaydenXue/puretone/issues)
- **Android 正式版下载**：[GitHub Releases (Latest)](https://github.com/HaydenXue/puretone/releases/latest)
- **Windows PC 正式版下载与日志**：[desktop-v2.7.4](https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.7.4) · [桌面端更新日志](CHANGELOG-DESKTOP.md)
- **作者**：Hayden Xue（[@HaydenXue](https://github.com/HaydenXue)）

## 🙏 鸣谢

感谢以下开源项目及其贡献者与实测伙伴提供的支持（完整许可清单见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）：

- [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) - 酷狗概念版端侧接口协议与加密签名技术参考
- [Tauri v2](https://v2.tauri.app/) & [Rust](https://www.rust-lang.org/)（[Symphonia](https://github.com/pdeljanov/Symphonia)、[cpal](https://github.com/RustAudio/cpal)、[lofty](https://github.com/Serial-ATA/lofty-rs)、[souvlaki](https://github.com/Sinono3/souvlaki)）- 轻量级跨平台 PC 桌面框架与纯 Rust 原生音频解码、直出、标签写入及 SMTC 集成
- [Android Jetpack Media3](https://github.com/androidx/media) - 原生 ExoPlayer、MediaSessionService 与 SimpleCache 音视频基础设施
- [Capacitor](https://capacitorjs.com/) - 现代 Web-to-Native 跨端容器与 Kotlin 原生桥接框架
- [OkHttp](https://square.github.io/okhttp/) - 高性能零 CORS 原生 HTTP 客户端与下载器引擎
- [Kotlin](https://kotlinlang.org/) & [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) - Android 原生服务与异步协程支撑
- [AndroidX](https://github.com/androidx/androidx) & [Google Guava](https://github.com/google/guava) - 系统兼容性、SplashScreen 与 MediaSession 异步原语
- [Vue 3](https://github.com/vuejs/core)、[Vue Router](https://github.com/vuejs/router) & [Pinia](https://github.com/vuejs/pinia) - 前端响应式视图、路由与状态管理生态
- [Tailwind CSS](https://github.com/tailwindlabs/tailwindcss) & [TypeScript](https://github.com/microsoft/TypeScript) - 原子化 Liquid Glass 样式系统与静态类型保障
- [Vite](https://github.com/vitejs/vite) & [Vitest](https://github.com/vitest-dev/vitest) - 生产构建管线、自定义 CSS 门禁插件与自动化回归测试
- [Iconify](https://github.com/iconify/iconify) & [Tabler Icons](https://github.com/tabler/tabler-icons) - 统一按需打包的线性图标体系
- [LRCLIB](https://github.com/tranxuanthang/lrclib) - 开放免费的社区同步歌词兜底数据源
- [pako](https://github.com/nodeca/pako)、[crypto-js](https://github.com/brix/crypto-js)、[node-forge](https://github.com/digitalbazaar/forge)、[node-qrcode](https://github.com/soldair/node-qrcode)、[big-integer](https://github.com/peterolson/BigInteger.js) & [Axios](https://github.com/axios/axios) - KRC 歌词解压、加解密运算、二维码生成与 HTTP 适配
- [GitHub Actions](https://github.com/features/actions)、[jsDelivr](https://github.com/jsdelivr/jsdelivr) 与开源镜像节点 - 自动化签名发布与大陆多路加速更新分发
- 所有在 **Android 11 / ColorOS 11.1**、**vivo OriginOS**、**小米 HyperOS** 及各品牌 Android 平板上反复实测并反馈体验细节的社区伙伴

## 💡 灵感来源

本项目的设计、交互与工程文档结构受到以下开源项目的启发：

- [EchoMusic](https://github.com/hoowhoami/EchoMusic) - 一个简约、精致、功能强大的跨平台酷狗第三方音乐客户端
- [UnblockNeteaseMusic](https://github.com/UnblockNeteaseMusic/server) - 多源并发候选评分与无感换源匹配思路启发
- [SPlayer](https://github.com/imsyy/SPlayer) - 一个简约的开源音乐播放器
- [MoeKoeMusic](https://github.com/MoeKoeMusic/MoeKoeMusic) - 一款开源简洁高颜值的酷狗第三方客户端

## 📄 免责声明

> **非官方声明**：本项目为独立开发者开源维护的酷狗第三方音乐客户端，**与酷狗音乐官方无任何隶属、授权或合作关系**，仅基于公开 API 接口进行纯端侧个人学习与技术研究，完整 8 条声明与应用内 `ComplianceDisclaimerModal` 保持严格一致：

1. **开源学习与永久免费定位**：弥音 · MELUNE 由独立开发者 Hayden Xue (@HaydenXue) 基于 GNU GPL-3.0 协议开源发布，仅面向跨平台移动端音频架构、Jetpack Media3 与 Liquid Glass 交互美学技术学习交流。本软件永久免费、无广告、无付费墙或商业变现。
2. **严禁倒卖、收费分发与商业利用**：严禁任何个人或组织将弥音安装包、源码、定制修改版、插件源或下载教程打包倒卖、付费解锁、会员代购或用于任何商业引流与盈利活动。官方仅通过 GitHub 免费开源发布，任何收费渠道均为盗卖欺诈。
3. **纯端侧直连与零资源托管声明**：本软件为完全运行于本地设备的纯客户端工具，开发者不架设、不运营任何音乐中转或资源服务器，亦不存储、上传、分发或提供任何受著作权保护的音频、歌词或封面文件，所有网络请求均由您的设备直接发起。
4. **知识产权归属与支持正版原则**：软件内检索、展示与播放的曲目音频、歌词文本、专辑封面、评论及平台权益，全部知识产权均归属于原音乐平台、唱片公司及合法著作权人所有。请尊重创作者并支持正版音乐服务，评估产物请于 24 小时内从个人设备中清除。
5. **扩展生态（`melune-ext/v1`）独立性与用户自主免责**：弥音主程序核心保持纯净合规，不内置第三方音源抓取、下载或自动化脚本；所有扩展均运行于受限的 `melune-ext/v1` 沙盒中，且仅在您手动安装与主动启用后按需运行。无论使用官方示例源或任意第三方社区插件，引发的账号风险、版权争议与合规责任均由用户与对应插件作者自行承担，与弥音作者无涉。
6. **隐私保护与本地数据边界**：本软件不收集、不上报任何个人信息与行为日志，账号会话通过 Android Keystore / Windows 凭据管理器（Credential Manager）+ AES-256-GCM 硬件级加密隔离于本机沙盒中；JSON 备份严格排除所有登录 Cookie 与 Token。
7. **GPL-3.0 开源许可与“按原样提供”责任限制**：本软件按 GNU GPL-3.0 许可证“按原样（AS-IS）”提供，不附带任何明示或默示担保；在适用法律允许的最大范围内，作者及贡献者不对使用本软件或任何扩展产生的直接、间接、附带或衍生损害承担责任。
8. **版权权利人通知与 24 小时快速下架通道**：若任何版权方认为本项目侵犯其合法权益，请携带权属证明通过 [GitHub Issues](https://github.com/HaydenXue/puretone/issues) 联系，我们将在核实后 **24 小时内** 立即删除或下架相关内容。

**本项目不接受任何商业合作、广告或捐赠。**

## 📈 Star History

<a href="https://star-history.com/#HaydenXue/puretone&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date" />
  </picture>
</a>

## ⚖️ 开源协议

基于 [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html) 协议发布，完整协议文本见 [LICENSE](LICENSE)。

第三方依赖与授权说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
