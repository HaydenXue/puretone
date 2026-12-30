# 弥音 · MELUNE

> [!IMPORTANT]
> **分支开发公告**：弥音 **v3.0（Flutter 原生 + 真 GLSL 液态玻璃架构）** 正在 [`v3` 分支](https://github.com/HaydenXue/puretone/tree/v3) 积极迭代开发中。当前 `main` 分支已冻结为 v2.9.1 历史稳定版与在线更新清单（`updates/`），**不再合入旧版 WebView/Vue 改动**；待 v3.0.0 正式版稳定后将切出 `v2-legacy` 留档并由 `v3` 正式接管 `main`。欢迎所有新 PR 直接面向 `v3` 分支提交！

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/promo/v286-00-hero-wide.webp" width="100%" alt="弥音 · MELUNE v2.9.0 七块屏，同一个播放器（Windows · macOS · iOS / iPadOS · Android 手机/平板/车机 · 独立 Android TV）" />
  </a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <strong>七块屏，同一个播放器。</strong>专为 <strong>Windows / macOS PC</strong>、<strong>iOS / iPadOS</strong> 与 <strong>Android 手机 / 平板 / 车机 / TV</strong>（单一通用 APK 自动适配）打造的液态玻璃开源音乐客户端，纯端侧无广告、独立原生音频引擎与纯净插件沙箱。<em>音乐终会停止，余音却可以绵延。</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>官方网站</strong></a> ·
  📱 <a href="https://github.com/HaydenXue/puretone/releases/tag/v2.9.0"><strong>下载 Android（手机 / 平板 / 车机 &amp; 独立 TV APK）</strong></a> ·
  💻 <a href="https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.9.0"><strong>下载 Windows PC</strong></a> ·
  🍎 <a href="https://github.com/HaydenXue/puretone/releases/tag/macos-v2.9.0"><strong>下载 macOS</strong></a> ·
  📲 <a href="https://github.com/HaydenXue/puretone/releases/tag/ios-v2.9.0"><strong>下载 iOS / iPadOS</strong></a> ·
  📖 <a href="docs/IOS_INSTALL_GUIDE.md"><strong>iOS 自签与 macOS 保姆级教程</strong></a> ·
  🧩 <a href="https://github.com/HaydenXue/melune-plugins">官方插件源</a> ·
  💬 <a href="https://github.com/HaydenXue/puretone/discussions">社区讨论</a> ·
  🐛 <a href="https://github.com/HaydenXue/puretone/issues">反馈建议</a>
</p>

<p align="center">
  <a href="https://github.com/HaydenXue/puretone/stargazers"><img src="https://img.shields.io/github/stars/HaydenXue/puretone?style=flat&logo=github&color=f59e0b&label=Stars" alt="GitHub Stars" /></a>
  <a href="https://github.com/HaydenXue/puretone/releases/tag/v2.9.0"><img src="https://img.shields.io/badge/Android-v2.9.0-3456be?logo=android" alt="Android v2.9.0 Release" /></a>
  <a href="https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.9.0"><img src="https://img.shields.io/badge/Windows-v2.9.0-3456be?logo=windows" alt="Windows Desktop v2.9.0 Release" /></a>
  <a href="https://github.com/HaydenXue/puretone/releases/tag/macos-v2.9.0"><img src="https://img.shields.io/badge/macOS-v2.9.0-0f172a?logo=apple" alt="macOS v2.9.0 Release" /></a>
  <a href="https://github.com/HaydenXue/puretone/releases/tag/ios-v2.9.0"><img src="https://img.shields.io/badge/iOS%20%2F%20iPadOS-v2.9.0-0f172a?logo=apple" alt="iOS & iPadOS v2.9.0 Release" /></a>
  <a href="https://github.com/HaydenXue/puretone/actions/workflows/android-build.yml"><img src="https://img.shields.io/github/actions/workflow/status/HaydenXue/puretone/android-build.yml?branch=main&label=Android%20CI" alt="Android CI" /></a>
  <a href="https://github.com/HaydenXue/puretone/actions/workflows/desktop-build.yml"><img src="https://img.shields.io/github/actions/workflow/status/HaydenXue/puretone/desktop-build.yml?branch=main&label=Desktop%20CI" alt="Desktop CI" /></a>
  <img src="https://img.shields.io/badge/Screens-7%20Platforms-brightgreen" alt="7 Platforms" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-orange" alt="License GPLv3" /></a>
</p>

> [!TIP]
> ### 🎉 `v2.9.0` 七块屏全平台正式版现已发布（GPL-3.0 开源免费 · 纯端侧零广告）
>
> - 📱 **Android 手机 / 平板 / 车机（`MELUNE-v2.9.0-release.apk`）& 纯净独立 Android TV 版（`MELUNE-v2.9.0-TV.apk`，32/64 位纯 DEX 通用）**：[下载 `v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/v2.9.0)（纯 GPU 合成 DOM 逐字歌词彻底根治消失、双通道真水滴折射液态玻璃、0ms 零闪烁切页与冷启动返回根治、竖屏副歌/封面墙/长按存图、Apple Studio 3D 重力画廊、DLNA 投放、以及内置弥音接力与遥控直达音效的独立 TV 版）
> - 💻 **Windows PC（NSIS 安装包 / 绿色便携版）**：[下载 `desktop-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.9.0)（macOS Tahoe 双通道水滴底栏防透字、右侧检查器脱卡零闪烁 4 标签常驻、后台挂机 CPU `< 0.5%`、中文名「弥音」统一、异步外链防卡死与 WASAPI 硬件独占直通）
> - 🍎 **macOS（Apple Silicon M 系列 + Intel 双架构 DMG）**：[下载 `macos-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/macos-v2.9.0)（CoreAudio Hog Mode 独占输出、顶部状态栏实时歌词、纯 GPU 合成 DOM 逐字歌词与 `.melune` 文件关联；首次打开如遇提示请在终端执行 `xattr -cr /Applications/MELUNE.app`）
> - 📲 **iOS & iPadOS（iPhone & iPad 15.0+ 通用 IPA）**：[下载 `ios-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/ios-v2.9.0) · [**📖 小白保姆级自签全攻略**](docs/IOS_INSTALL_GUIDE.md) · [**🌐 Safari 一键安装中心**](docs/ios-install.html) · **官方软件源**：`https://cdn.jsdelivr.net/gh/HaydenXue/puretone@updates/altstore-source.json`
>
> <sub>💬 **官方 QQ 交流群**：`1136216873`（问题反馈 / 插件交流 / 自签互助） · **官方信息通知群**：`1140527028`（仅发版与重要公告）</sub>

---

## 📲 苹果设备（iOS / iPadOS / macOS）快速选型与自签直达

未越狱 iPhone / iPad 只需 3 分钟即可免费自签畅听，**零风险、覆盖升级不丢歌单与登录态**；详细图文步骤、Windows 驱动避坑与 8 大报错排查请直接查看 [**📖 保姆级 iOS / iPadOS 自签与 macOS 安装全攻略**](docs/IOS_INSTALL_GUIDE.md)：

| 你的设备 / 场景 | 推荐安装方式 | 特点与续签体验 | 快捷入口 |
| --- | --- | --- | --- |
| **绝大多数 iPhone / iPad（iOS 15–26）** | **SideStore + StosVPN** | 仅首次连电脑 3 分钟；以后**纯手机 Wi-Fi 无线续签**，配系统「快捷指令」每 5 天全自动续签无感永久用 | [完整 SideStore 步骤](docs/IOS_INSTALL_GUIDE.md#三方案一最推荐sidestore--stosvpn-手机端无线自动续签) |
| **常用 Windows / Mac 电脑直装** | **Sideloadly** | 拖入 `.ipa` 点 Start 直装，开启 **Wi-Fi Auto Refresh** 后同局域网自动续签免插线 | [完整 Sideloadly 步骤](docs/IOS_INSTALL_GUIDE.md#四方案二sideloadly-电脑直装不用装任何第三方商店) |
| **突破免费号 3 应用限制** | **LiveContainer + SideStore** | 在容器内无限运行多个侧载 IPA，彻底摆脱免费 Apple ID 3 应用与 10 App ID 上限 | [LiveContainer 方案](docs/IOS_INSTALL_GUIDE.md#五方案三突破-3-应用上限--livecontainer--sidestore) |
| **iOS 14.0 – 17.0 已装巨魔** | **TrollStore 巨魔商店** | 零电脑、永久有效、永不过期 | [Safari 一键安装页](docs/ios-install.html) |
| **已有个人 `.p12` 证书 / 轻松签** | **Feather / ESign / KSign** | 粘贴官方源 `altstore-source.json` 一键签名与在线检测新版更新 | [自签源地址](docs/IOS_INSTALL_GUIDE.md#二官方软件源与安装包直链) |
| **macOS（M1–M4 / Intel）** | **DMG 拖入应用程序** | 若提示「已损坏，无法打开」，在终端执行 `xattr -cr /Applications/MELUNE.app` 即可正常启动 | [macOS 详细排障](docs/IOS_INSTALL_GUIDE.md#八-macos-安装与已损坏无法打开解决教程) |

---

## ⚡ 为什么选择弥音 · MELUNE？

| 维度 | 弥音 · MELUNE（Rust / Swift / Media3） | 常见 Electron / 套壳音乐客户端 |
| --- | --- | --- |
| **七端全平台覆盖** | **Windows / macOS PC** + **iOS / iPadOS** + **单一通用 Android APK** 自动识别**手机 / 平板 / 车机驾驶舱 / Android TV**，不收车机/电视超会 | 多端割裂、车机电视常强弹会员或开屏广告 |
| **硬件独占音频引擎** | **Windows WASAPI 独占** · **macOS CoreAudio Hog** · **Android 14+ USB DAC 位精确直通** · 原生 **DSD64–256** · 10 段 32-bit EQ · FFT 空间卷积 · **真实信号链与诚实音质上限** | 浏览器 `<audio>` 软混重采样，音质档位虚标 |
| **全厂商灵动岛歌词** | 零 Root 智能分级适配 **vivo 原子岛/原子随身听**、**ColorOS 流体云**、**HyperOS 4 超级岛**、**Flyme**、**iOS 画中画 PiP** 与 **macOS 状态栏歌词**，进度条零跳动 | 仅支持少数白名单机型，或强行覆写导致进度条闪烁 |
| **一起听与创意分享** | 官方可选 **「弥音一起听 · 众乐房」**（不装零入口）；内置 **6 款高定歌词海报工坊**、**复古热敏听歌小票**、**120Hz 纯画布 3D 封面流**与**黑胶时钟屏保** | 社交入口强行堆砌无法关闭，或无分享创作能力 |
| **零后端跨端协同** | **「弥音接力 2.0」**：手机 ↔ 平板 ↔ PC ↔ TV 局域网免密互控、续播提醒、**局域网无损直传 & 家庭 NAS 串流** | 依赖第三方云服或无多端接力 |
| **液态玻璃 & 纯净开源** | **光学折射液态玻璃** · 系统级零闪烁交互 · **`melune-ext/v1` 纯净沙箱（8 款官方扩展）& `.melune` 离线包** · 硬件加密 · **GPL-3.0 永久免费 0 广告** | 闭源黑盒、闪烁卡顿或广告弹窗堆砌 |

> 💡 **喜欢弥音？** 点击右上角 ⭐ **Star** 支持迭代，欢迎加入官方 QQ 交流群 `1136216873` 或 [GitHub Discussions](https://github.com/HaydenXue/puretone/discussions) 一起决定下个版本特性！

---

## 🎨 v2.8.6 七块屏旗舰画报

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-01-seven-screens.webp" alt="弥音 v2.8.6 七块屏，同一个播放器" />
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-02-apple-native.webp" alt="苹果全生态原生加入：macOS 与 iOS / iPadOS" />
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-03-exclusive-audio.webp" alt="三端硬件独占直通：WASAPI / CoreAudio Hog / USB DAC" />
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-04-live-island.webp" alt="全厂商灵动岛与锁屏实时歌词" />
    </td>
  </tr>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-05-listen-together.webp" alt="弥音一起听 · 众乐房液态玻璃舞台" />
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-06-folia-vinyl.webp" alt="封面视界 3.3 纯画布 120Hz 3D 封面流与黑胶时钟" />
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-07-poster-receipt.webp" alt="6 款高定歌词海报工坊与复古热敏听歌小票" />
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/promo/v286-08-sandbox-opensource.webp" alt="弥音接力 2.0、纯净沙箱与 GPL-3.0 永久开源" />
    </td>
  </tr>
</table>

<details>
  <summary>📸 点击展开 v2.8.6 全端纯净实机界面原图（PC 桌面 · 歌词海报 & 小票 · 手机 · 平板 · 车机 · Android TV）</summary>
  <br />

  **Windows / macOS PC 桌面端（v2.8.6 液态玻璃三栏 & 创意工坊）**
  <table>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-light.webp" alt="PC 浅色空气玻璃三栏主页" /><br /><sub>浅色空气玻璃三栏主页 · 侧栏实时歌词</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-dark.webp" alt="PC OLED 深色三栏主页" /><br /><sub>OLED 深色三栏主页 · Hi-Res 标识</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/v286-lyric-poster.webp" alt="6 款高定歌词海报工坊" /><br /><sub>6 款高定歌词海报工坊 · 可视化微缩选卡</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-vinyl.webp" alt="PC 沉浸黑胶唱片舞台" /><br /><sub>全屏沉浸黑胶唱片舞台</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/v286-exclusive-audio.webp" alt="纯 Rust 音频引擎与硬件独占设置" /><br /><sub>纯 Rust 音频引擎与硬件独占直通配置</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-connect.webp" alt="PC 纯净扩展中心与 .melune 离线包" /><br /><sub>纯净扩展中心 · 侧栏固定与 .melune 离线导出</sub></td>
    </tr>
  </table>

  **Android & iOS 手机端（v2.8.6 液态玻璃 · 听歌小票 · 接力 · 封面视界）**
  <table>
    <tr>
      <td align="center" width="25%"><img src="docs/screenshots/home-light.webp" alt="浅色液态玻璃主页" /><br /><sub>浅色液态玻璃主页</sub></td>
      <td align="center" width="25%"><img src="docs/screenshots/home-dark.webp" alt="深色 OLED 主页" /><br /><sub>深色 OLED 主页</sub></td>
      <td align="center" width="25%"><img src="docs/screenshots/np-moonsea.webp" alt="封面流体播放页" /><br /><sub>封面流体播放页</sub></td>
      <td align="center" width="25%"><img src="docs/screenshots/v286-receipt.webp" alt="复古热敏听歌小票" /><br /><sub>复古热敏听歌小票</sub></td>
    </tr>
    <tr>
      <td align="center" width="25%"><img src="docs/screenshots/audio-workbench.webp" alt="4 标签音频工作台" /><br /><sub>4 标签声学与诚实音质台</sub></td>
      <td align="center" width="25%"><img src="docs/screenshots/mobile-connect.webp" alt="弥音接力遥控抽屉" /><br /><sub>弥音接力 2.0 遥控抽屉</sub></td>
      <td align="center" width="25%"><img src="docs/screenshots/folia-honeycomb.webp" alt="封面视界蜂窝歌手墙" /><br /><sub>封面视界 · 蜂窝歌手墙</sub></td>
      <td align="center" width="25%"><img src="docs/screenshots/plugins-hub.webp" alt="纯净沙箱扩展商店" /><br /><sub>纯净沙箱扩展商店</sub></td>
    </tr>
  </table>

  **Android 车机驾驶舱 & 客厅 Android TV**
  <table>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/car-dark.webp" alt="车机暗夜防眩光驾驶舱" /><br /><sub>车机暗夜防眩光驾驶舱 · 驾驶场景电台</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/car-light.webp" alt="车机日间防眩光驾驶舱" /><br /><sub>车机日间防眩光驾驶舱 · 方向盘媒体键</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/tv-home.webp" alt="Android TV 客厅主页" /><br /><sub>Android TV 客厅电影感主页 · 遥控器顺滑导航</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/tv-ktv.webp" alt="Android TV KTV 逐字大屏歌词" /><br /><sub>客厅 KTV 逐字大屏歌词 · 手机同网点歌</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/tv-poster.webp" alt="Android TV OLED 防烧屏画报屏保" /><br /><sub>TV 空闲 OLED 防烧屏画报屏保</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/landscape-coverflow.webp" alt="纯画布 120Hz 3D 封面流" /><br /><sub>纯 GPU 120Hz 3D 封面流</sub></td>
    </tr>
  </table>

  **iPad / Android 平板双栏与横屏沉浸舞台**
  <table>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/tablet-nowplaying.webp" alt="平板双栏播放舞台" /><br /><sub>平板横屏双栏播放舞台</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/tablet-home.webp" alt="平板边栏主页" /><br /><sub>平板液态玻璃边栏主页</sub></td>
    </tr>
  </table>
</details>

---

## ✨ 核心特性一览

### 💻 Windows & macOS 桌面端（`v2.8.6` · Tauri v2 + Rust）
- **纯 Rust 双卡座引擎 + 硬件独占直通**：`Symphonia` + 原生 **DSD64–256** + `cpal` 声卡直出；支持 **Windows WASAPI 事件驱动独占模式** 与 **macOS CoreAudio Hog Mode**（44.1–384 kHz 自动匹配采样率并旁路软件 DSP），内置 10 段 32-bit EQ、FFT 卷积空间音效（支持本地 `.irs/.wav`）、BS.1770 响度均衡与 4.0s 弱网环形缓冲。
- **macOS 原生细节 & Windows 托盘精修**：macOS 提供 Apple Silicon + Intel 双架构 DMG、状态栏实时歌词与原生红黄绿交通灯融合顶栏；Windows 修复最小化到任务栏后左键单击托盘呼出、非 100% 界面缩放下悬浮滚动条精准贴边，并支持 `.melune` 离线插件包双击或拖入窗口直装。
- **代理感知竞速更新器 & 全量配置持久化**：自动识别 Windows / macOS 系统代理并行择优下载更新包；音量、侧边栏固定扩展、悬浮窗坐标与非敏感插件配置均可持久保存与导出备份。
- **液态玻璃三栏 & 私人云盘 & 弥音接力 2.0**：支持单曲/整文件夹云盘上传、登录设备管理、2,000+ 曲目虚拟滚动、沉浸黑胶舞台、底栏原生一起听呼吸胶囊，以及手机 ↔ 平板 ↔ PC ↔ TV 局域网无损直传与家庭 NAS 串流。

### 📲 iOS & iPadOS 通用端（`v2.8.6` · 纯 Swift 原生内核）
- **双 Deck `AVAudioEngine` 无损引擎**：原生流畅播放、AirPlay 2 隔空投屏、锁屏与控制中心媒体控制、后台稳定续播与画中画悬浮歌词（PiP）。
- **iPhone & iPad 一包通用**：单一 `.ipa` 自动适配 iPhone 单手液态玻璃与 iPad 横屏/分屏原生双栏，支持外接妙控键盘快捷键（`Space` / `⌘F` / `⌘←→` / `Esc`）。
- **零门槛自签生态**：提供官方 AltStore / SideStore / Feather / ESign 软件源（`altstore-source.json`）、Safari 一键安装中心及完整保姆级自动化续签指南。

### 📱 Android 四端通用 APK（`v2.8.6` · Capacitor 7 + Media3）
- **一包通吃手机 · 平板 · 车机 · Android TV**：单一 32 + 64 位通用 APK 自动识别比亚迪 DiLink / 8155 / 8295 / 亿咖通 / 德赛西威 / 深蓝 / 阿维塔 / 领克等车机与主流 Android TV / 投影盒子；车机提供日夜防眩光座舱与方向盘媒体键，TV 提供 10-Foot 遥控器焦点导航、KTV 大屏歌词与 OLED 防烧屏屏保。
- **Android 14+ USB DAC 位精确直通**：插入 USB 解码耳放/小尾巴自动调用官方 `MIXER_BEHAVIOR_BIT_PERFECT` 位精确混音并旁路软件 DSP，设置页实时呈现源格式 → 硬件采样率/位深信号链。
- **零 Root 全厂商灵动岛与锁屏实时歌词**：vivo OriginOS 原子岛/原子随身听满血适配进度条·红心·三大列表·整段 LRC；ColorOS 流体云与 Flyme 走原生滚动协议；HyperOS 4 / MagicOS / One UI 在播放时实时同步至超级岛展开卡与锁屏媒体卡（进度条零跳动、暂停自动恢复歌手名，并兼容 SuperLyric 模块）。
- **真机级稳定性打磨**：显式放行 `TRANSPORT_VPN` 根治开关代理后无网络横幅卡死；锁定冷启动与闪屏退场状态栏图标色；修复外语歌曲缺失中文翻译、120Hz 歌词页浮层撕裂与「我喜欢」封面实时同步。

### 🧩 纯净沙箱扩展生态（`melune-ext/v1` · 9 款官方合规扩展）
主程序与官方商店严格遵守开源合规原则，不托管、不分发任何第三方平台版权抓取、自动化权益或下载插件；官方源 [**`HaydenXue/melune-plugins`**](https://github.com/HaydenXue/melune-plugins) 仅收录纯工具、视觉与中性协议扩展（强制 SHA-256 校验、零明文 Token 暴露）：
- **9 款官方纯净扩展**：
  1. **弥音接力 2.1**：局域网跨端免密互控、无损直传、双向插件互传与家庭 NAS 串流
  2. **弥音一起听 · 众乐房 1.0**：封面流光液态玻璃房间、顶部/底栏同步胶囊、实时弹幕与酷狗概念版/EchoMusic 房号互通（可选安装，未装零入口）
  3. **私有媒体库 1.0**：原生接入自建 Navidrome / Subsonic / Jellyfin 私有无损服务器，与独占直通完美配合
  4. **封面视界 3.3**：纯 GPU 120Hz 单画布 3D 封面流、蜂窝歌手墙与 StandBy 黑胶时钟屏保
  5. **本地音乐 2.6**：SAF / MediaStore 无损扫描、内嵌封面歌词解析与 6 项高频排序
  6. **听歌识曲 2.0**：毫秒级环境与哼唱声纹识曲悬浮球
  7. **歌词净化 1.2**：智能过滤作词作曲冗余信息与广告行
  8. **歌单导入 2.1**：跨平台纯文本 / 链接快速迁移歌单
  9. **自定音源 1.0.4（纯空壳协议适配层）**：零内置第三方脚本，完整兼容标准 LX v2 `_types` 多音质协议，支持单曲锁源与链接导入脚本一键热更新，需用户确认免责声明后自主导入
- **多源扩展商店与 `.melune` 离线包**：全端默认开放「扩展源管理」，支持添加任意社区 `melune-registry/v1` 第三方插件源（支持 `owner/repo` 简写、HTTPS 链接、手机扫码添源与按源筛选），官方与第三方来源清晰角标隔离；同时支持 `.melune` 离线包单包/合集导入导出。
- **第三方插件独立免责声明**：弥音主程序仅提供开放的 `melune-ext/v1` 协议与沙箱运行环境。任何社区开发者编写的第三方插件、外部扩展源或离线 `.melune` 包均由其各自作者独立开发和维护，**与弥音 · MELUNE 及作者无任何关联、背书或从属关系**；使用第三方扩展所产生的一切风险与责任均由使用者及对应插件作者自行承担。
- **15 分钟参与共建 / 3 分钟自建插件源**：无需一次性配齐五端环境——你可以只改 1 个 Vue 文件认领 [`good first issue`](https://github.com/HaydenXue/puretone/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22)（承诺 24 小时内 Review 合并并在发版日志置顶 `@致谢`），或用 [`templates/third-party-registry`](https://github.com/HaydenXue/melune-plugins/tree/main/templates/third-party-registry) 3 分钟发布自己的社区插件源 👉 [`melune-plugins`](https://github.com/HaydenXue/melune-plugins) · [`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md) · [`CONTRIBUTING.md`](CONTRIBUTING.md)

---

<details>
  <summary>🛠️ 技术栈、本地开发与源码构建指南（开发者点击展开）</summary>
  <br />

  - **核心栈**：Tauri v2 + Rust（`Symphonia` / `cpal` / `lofty` / `souvlaki` / `rusqlite` / `keyring`）｜Pure Swift（`AVAudioEngine` / `AVPictureInPictureController`）｜Capacitor 7.6 + Kotlin + Jetpack Media3 1.5 + OkHttp 4.12｜Vue 3.5 + TypeScript 5.8 + Pinia 3 + Tailwind CSS v4 + Vite 6｜Vitest 3（**560 项单测 · 91 套件**）+ Rust `cargo test` + Kotlin JUnit 4。
  - **前置环境**：Node.js 22+ & pnpm 9+；桌面端需 Rust stable + WebView2 / Xcode CLT；Android 端需 JDK 21 + Android SDK 35。

  ```bash
  # 1. 克隆仓库与安装依赖
  git clone https://github.com/HaydenXue/puretone.git && cd puretone
  pnpm install

  # 2. 前端开发（?desktop=1 / ?mode=car / ?mode=tv 预览各形态）与全量单测
  pnpm dev
  pnpm typecheck && pnpm test

  # 3. Windows / macOS PC 桌面端开发、Rust 单测与打包
  cargo test --manifest-path src-tauri/Cargo.toml
  pnpm desktop:dev
  pnpm desktop:package

  # 4. Android 构建、同步与调试包
  pnpm build && npx cap sync android
  cd android && ./gradlew :app:testDebugUnitTest :app:assembleDebug
  ```

  - **四端隔离 CI/CD**：推送 `v*` 触发 [android-build.yml](.github/workflows/android-build.yml) 发布永久签名 APK 并更新 `updates` 分支 `latest.json / beta.json`；推送 `desktop-v*`、`macos-v*`、`ios-v*` 分别独立构建并仅刷新对应平台清单（`desktop-latest.json`、`macos-latest.json`、`ios-latest.json` & `altstore-source.json`），四端互不串推。
  - **永久签名与无损升级**：Android 固定包名 `com.xhd2005.puretone` 与 50 年发布证书（SHA-256 `89c6ca074542578f6faf341ad1a8f57cbac72f1c89e954fbd3f15756d203a723`），任意历史版本均可直接无损覆盖升级。
  - **完整架构导览与 PR 贡献流程**：请查看 [**CONTRIBUTING.md**](CONTRIBUTING.md)。
</details>

<details>
  <summary>🙏 鸣谢与灵感来源（点击展开）</summary>
  <br />

  - **灵感启发**：[EchoMusic](https://github.com/hoowhoami/EchoMusic) · [md3Music](https://github.com/zzyoxml/md3Music) · [SPlayer](https://github.com/imsyy/SPlayer) · [MoeKoeMusic](https://github.com/MoeKoeMusic/MoeKoeMusic)
  - **底层开源基石**：[KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) · [Tauri v2](https://v2.tauri.app/) & [Rust](https://www.rust-lang.org/)（Symphonia / cpal / lofty / souvlaki）· [Jetpack Media3](https://github.com/androidx/media) · [Capacitor](https://capacitorjs.com/) · [OkHttp](https://square.github.io/okhttp/) · [Vue 3](https://github.com/vuejs/core) · [Tailwind CSS](https://github.com/tailwindlabs/tailwindcss) · [Vite](https://github.com/vitejs/vite) & [Vitest](https://github.com/vitest-dev/vitest) · [Tabler Icons](https://github.com/tabler/tabler-icons) · [LRCLIB](https://github.com/tranxuanthang/lrclib) · 以及所有参与真机实测的社区伙伴（完整清单见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）。
</details>

---

## 💬 下载、社区与支持

- **官方网站**：[melune.eu.cc](https://melune.eu.cc/) · **作者**：Hayden Xue（[@HaydenXue](https://github.com/HaydenXue)）
- **官方 QQ 群**：
  - **官方交流群**：`1136216873`（日常交流、功能建议、iOS 自签互助、真机适配反馈）
  - **信息通知群**：`1140527028`（版本更新播报与公告，专注推送免打扰）
  - <sub>⚠️ 弥音永久免费开源，任何以群名义收费或倒卖安装包/插件源的行为均为欺诈。</sub>
- **全平台正式版下载（`v2.8.6`）**：
  - 📱 Android（手机/平板/车机/TV）：[v2.8.6](https://github.com/HaydenXue/puretone/releases/tag/v2.8.6) · [更新日志](CHANGELOG.md)
  - 💻 Windows PC：[desktop-v2.8.6](https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.8.6) · [桌面端更新日志](CHANGELOG-DESKTOP.md)
  - 🍎 macOS（Apple Silicon + Intel）：[macos-v2.8.6](https://github.com/HaydenXue/puretone/releases/tag/macos-v2.8.6)
  - 📲 iOS & iPadOS：[ios-v2.8.6](https://github.com/HaydenXue/puretone/releases/tag/ios-v2.8.6) · [保姆级自签教程](docs/IOS_INSTALL_GUIDE.md)
- **参与贡献 & 交流**：[GitHub Discussions](https://github.com/HaydenXue/puretone/discussions) · [GitHub Issues](https://github.com/HaydenXue/puretone/issues) · [贡献指南](CONTRIBUTING.md)

## 📄 合规与免责声明

> **非官方开源声明**：本项目由独立开发者基于 GPL-3.0 开源维护，与酷狗音乐官方无任何隶属或合作关系；纯端侧直连、零资源服务器托管、永久免费无广告。**严禁任何个人或组织倒卖、收费分发或用于商业引流**，本项目亦不接受任何商业合作、广告或捐赠。

<details>
  <summary>展开完整 8 条合规免责声明（与应用内 <code>ComplianceDisclaimerModal</code> 严格一致）</summary>
  <br />

1. **开源学习与永久免费定位**：弥音 · MELUNE 由独立开发者 Hayden Xue (@HaydenXue) 基于 GNU GPL-3.0 协议开源发布，仅面向跨平台音频架构、Jetpack Media3 与 Liquid Glass 交互美学技术学习交流。本软件永久免费、无广告、无付费墙或商业变现。
2. **严禁倒卖、收费分发与商业利用**：严禁任何个人或组织将弥音安装包、源码、定制修改版、插件源或下载教程打包倒卖、付费解锁、会员代购或用于任何商业引流与盈利活动。官方仅通过 GitHub 免费开源发布，任何收费渠道均为盗卖欺诈。
3. **纯端侧直连与零资源托管声明**：本软件为完全运行于本地设备的纯客户端工具，开发者不架设、不运营任何音乐中转或资源服务器，亦不存储、上传、分发或提供任何受著作权保护的音频、歌词或封面文件，所有网络请求均由您的设备直接发起。
4. **知识产权归属与支持正版原则**：软件内检索、展示与播放的曲目音频、歌词文本、专辑封面、评论及平台权益，全部知识产权均归属于原音乐平台、唱片公司及合法著作权人所有。请尊重创作者并支持正版音乐服务，评估产物请于 24 小时内从个人设备中清除。
5. **扩展生态（`melune-ext/v1`）独立性与用户自主免责**：弥音主程序核心保持纯净合规，不内置第三方音源抓取、下载或自动化脚本；所有扩展均运行于受限的 `melune-ext/v1` 沙盒中，且仅在您手动安装与主动启用后按需运行。无论使用官方示例源或任意第三方社区插件，引发的账号风险、版权争议与合规责任均由用户与对应插件作者自行承担，与弥音作者无涉。
6. **隐私保护与本地数据边界**：本软件不收集、不上报任何个人信息与行为日志，账号会话通过 Android Keystore / Windows 凭据管理器（Credential Manager）/ macOS Keychain + AES-256-GCM 硬件级加密隔离于本机沙盒中；JSON 备份严格排除所有登录 Cookie 与 Token。
7. **GPL-3.0 开源许可与“按原样提供”责任限制**：本软件按 GNU GPL-3.0 许可证“按原样（AS-IS）”提供，不附带任何明示或默示担保；在适用法律允许的最大范围内，作者及贡献者不对使用本软件或任何扩展产生的直接、间接、附带或衍生损害承担责任。
8. **版权权利人通知与 24 小时快速下架通道**：若任何版权方认为本项目侵犯其合法权益，请携带权属证明通过 [GitHub Issues](https://github.com/HaydenXue/puretone/issues) 联系，我们将在核实后 **24 小时内** 立即删除或下架相关内容。
</details>

## 🙏 开源贡献者 / Contributors

感谢每一位提交 PR、开发插件与参与真机反馈的社区伙伴！认领任意 [`good first issue`](https://github.com/HaydenXue/puretone/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22) 即可在 15 分钟内加入共建：

- **开发者 / 插件共建 QQ 群**：`1057534066`（仅面向提交代码 PR、参与多端调试或编写 `melune-ext/v1` 纯净插件的开发者；**入群需填写你的 GitHub ID 及熟悉的技术栈/参与方向并由管理员核验**。日常使用交流、排障反馈或求资源请移步用户交流群 `1136216873`）

### 🌟 社区代码贡献致谢 / Community PR Highlights

| 贡献者 | PR | 核心贡献 |
| --- | --- | --- |
| [<img src="https://avatars.githubusercontent.com/u/45261950?v=4&s=48" width="24" height="24" alt="@heyiWF" /> **@heyiWF**](https://github.com/heyiWF) | [#102](https://github.com/HaydenXue/puretone/pull/102) | Android 端局域网原生 UPnP/DLNA 音频投放、渲染器状态同步与回归测试（Issue `#84`） |
| [<img src="https://avatars.githubusercontent.com/u/373158973?v=4&s=48" width="24" height="24" alt="@kestrenuke" /> **@kestrenuke**](https://github.com/kestrenuke) | [#99](https://github.com/HaydenXue/puretone/pull/99) | 移动端网络音质设置面板简/繁/英三语本地化补全（Issue `#87`） |

### 👥 全量代码贡献者（GitHub Actions 自动同步）

<!-- CONTRIBUTORS:START -->
<table>
  <tr>
    <td align="center" valign="top" width="118">
      <a href="https://github.com/HaydenXue">
        <img src="https://avatars.githubusercontent.com/u/66865050?v=4&s=128" width="60" height="60" alt="@HaydenXue" /><br />
        <sub><b>@HaydenXue</b></sub>
      </a><br />
      <sub>142 commits</sub>
    </td>
    <td align="center" valign="top" width="118">
      <a href="https://github.com/heyiWF">
        <img src="https://avatars.githubusercontent.com/u/45261950?v=4&s=128" width="60" height="60" alt="@heyiWF" /><br />
        <sub><b>@heyiWF</b></sub>
      </a><br />
      <sub>2 commits</sub>
    </td>
    <td align="center" valign="top" width="118">
      <a href="https://github.com/CandiceLuo123">
        <img src="https://avatars.githubusercontent.com/u/275019566?v=4&s=128" width="60" height="60" alt="@CandiceLuo123" /><br />
        <sub><b>@CandiceLuo123</b></sub>
      </a><br />
      <sub>1 commit</sub>
    </td>
    <td align="center" valign="top" width="118">
      <a href="https://github.com/kestrenuke">
        <img src="https://avatars.githubusercontent.com/u/373158973?v=4&s=128" width="60" height="60" alt="@kestrenuke" /><br />
        <sub><b>@kestrenuke</b></sub>
      </a><br />
      <sub>1 commit</sub>
    </td>
    <td align="center" valign="top" width="118">
      <a href="https://github.com/angting-ai">
        <img src="https://avatars.githubusercontent.com/u/364003922?v=4&s=128" width="60" height="60" alt="@angting-ai" /><br />
        <sub><b>@angting-ai</b></sub>
      </a><br />
      <sub>1 commit</sub>
    </td>
  </tr>
</table>
<!-- CONTRIBUTORS:END -->

## 📈 Star History & ⚖️ License

<a href="https://star-history.com/#HaydenXue/puretone&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date" />
  </picture>
</a>

