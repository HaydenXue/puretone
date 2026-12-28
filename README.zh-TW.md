# 彌音 · MELUNE

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/promo/v286-00-hero-wide.webp" width="100%" alt="彌音 · MELUNE v2.9.0 七塊螢幕，同一個播放器（Windows · macOS · iOS / iPadOS · Android 手機/平板/車機與獨立 Android TV）" />
  </a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.en.md">English</a> · <strong>繁體中文</strong>
</p>

<p align="center">
  <strong>七塊螢幕，同一個播放器。</strong>專為 <strong>Windows / macOS PC</strong>、<strong>iOS / iPadOS</strong> 與 <strong>Android 手機 / 平板 / 車機 / TV</strong>（單一通用 APK 自動適配）打造的液態玻璃開源音樂客戶端，純端側無廣告、獨立原生音訊引擎與純淨外掛沙盒。<em>音樂終會停止，餘音卻可以綿延。</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>官方網站</strong></a> ·
  📱 <a href="https://github.com/HaydenXue/puretone/releases/tag/v2.9.0"><strong>下載 Android（手機通用 &amp; 獨立 TV APK）</strong></a> ·
  💻 <a href="https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.9.0"><strong>下載 Windows PC</strong></a> ·
  🍎 <a href="https://github.com/HaydenXue/puretone/releases/tag/macos-v2.9.0"><strong>下載 macOS</strong></a> ·
  📲 <a href="https://github.com/HaydenXue/puretone/releases/tag/ios-v2.9.0"><strong>下載 iOS / iPadOS</strong></a> ·
  📖 <a href="docs/IOS_INSTALL_GUIDE.md"><strong>iOS 自簽與 macOS 詳細教學</strong></a> ·
  🧩 <a href="https://github.com/HaydenXue/melune-plugins">官方外掛源</a> ·
  💬 <a href="https://github.com/HaydenXue/puretone/discussions">社群討論</a> ·
  🐛 <a href="https://github.com/HaydenXue/puretone/issues">回饋建議</a>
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
> ### 🎉 `v2.9.0` 七塊螢幕全平台正式版現已發佈（GPL-3.0 永久免費開源 · 純端側無廣告）
>
> - 📱 **Android 手機 / 平板 / 車機（`MELUNE-v2.9.0-release.apk`）＆ 純淨獨立 TV 版（`MELUNE-v2.9.0-TV.apk`，32/64 位元純 DEX 通用）**：[下載 `v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/v2.9.0)（純 GPU 合成 DOM 逐字歌詞根治消失、雙通道真水滴液態玻璃、0ms 零閃爍切頁與冷啟動返回修復、直式副歌/封面牆/長按存圖、DLNA 投放與內建接力的獨立 TV 版）
> - 💻 **Windows PC（安裝包 / 綠色便攜版）**：[下載 `desktop-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.9.0)（Tahoe 雙通道水滴底欄防透字、右側欄脫卡零閃爍 4 分頁常駐、背景待機 CPU `< 0.5%`、非同步外鏈防當機與完整繁體中文化）
> - 🍎 **macOS（Apple Silicon + Intel 雙架構 DMG）**：[下載 `macos-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/macos-v2.9.0)（CoreAudio Hog Mode 獨佔輸出、狀態列即時歌詞與純 GPU DOM 歌詞；首次開啟若遇提示請於終端機執行 `xattr -cr /Applications/MELUNE.app`）
> - 📲 **iOS & iPadOS（iPhone & iPad 15.0+ 通用 IPA）**：[下載 `ios-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/ios-v2.9.0) · [**📖 保姆級自簽安裝教學**](docs/IOS_INSTALL_GUIDE.md) · [**🌐 一鍵安裝中心**](docs/ios-install.html) · **官方軟體源**：`https://cdn.jsdelivr.net/gh/HaydenXue/puretone@updates/altstore-source.json`
>
> <sub>💬 **官方 QQ 交流群**：`1136216873` · **官方資訊通知群**：`1140527028`</sub>

---

## ⚡ 為什麼選擇彌音 · MELUNE？

| 維度 | 彌音 · MELUNE（Rust / Swift / Media3） | 常見 Electron / 套殼音樂客戶端 |
| --- | --- | --- |
| **七端全平台覆蓋** | **Windows / macOS PC** + **iOS / iPadOS** + **單一通用 Android APK** 自動辨識**手機 / 平板 / 車機座艙 / Android TV**，不收車機/電視會員 | 多端割裂、車機電視常彈會員或開屏廣告 |
| **硬體獨佔音訊引擎** | **Windows WASAPI 獨佔** · **macOS CoreAudio Hog** · **Android 14+ USB DAC 位元精確直通** · 原生 **DSD64–256** · 10 段 32-bit EQ · FFT 空間捲積 | 瀏覽器 `<audio>` 軟混重採樣、音質虛標 |
| **全廠商靈動島歌詞** | 零 Root 智慧分級適配 **vivo 原子島/原子隨身聽**、**ColorOS 流體雲**、**HyperOS 4 超級島**、**Flyme**、**iOS 畫中畫 PiP** 與 **macOS 狀態列歌詞** | 僅支援白名單或導致進度條跳動 |
| **一起聽與創意分享** | 官方可選 **「彌音一起聽 · 眾樂房」**（未裝零入口）；內建 **6 款高定歌詞海報工坊**、**復古熱敏聽歌小票**、**120Hz 純畫布 3D 封面流**與**黑膠時鐘屏保** | 社交入口強行堆砌或缺乏創作分享 |
| **零後端跨端協同** | **「彌音接力 2.0」**：手機 ↔ 平板 ↔ PC ↔ TV 區網免密互控、續播提醒、**區網無損直傳 & 家庭 NAS 串流** | 依賴第三方雲服或無多端接力 |
| **液態玻璃 & 純淨開源** | **光學折射液態玻璃** · 零閃爍互動 · **8 款官方合規 `melune-ext/v1` 外掛與 `.melune` 離線包** · 硬體加密 · **GPL-3.0 永久免費 0 廣告** | 閉源黑盒、閃爍卡頓或廣告堆砌 |

---

## 🎨 v2.8.6 七塊螢幕旗艦畫報

<table>
  <tr>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-01-seven-screens.webp" alt="七塊螢幕，同一個播放器" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-02-apple-native.webp" alt="蘋果全生態原生加入" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-03-exclusive-audio.webp" alt="三端硬體獨佔直通" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-04-live-island.webp" alt="全廠商靈動島即時歌詞" /></td>
  </tr>
  <tr>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-05-listen-together.webp" alt="彌音一起聽 · 眾樂房" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-06-folia-vinyl.webp" alt="封面視界 3.3 與黑膠時鐘" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-07-poster-receipt.webp" alt="6 款高定歌詞海報與聽歌小票" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-08-sandbox-opensource.webp" alt="彌音接力 2.0 與純淨沙盒" /></td>
  </tr>
</table>

<details>
  <summary>📸 點擊展開 v2.8.6 全端純淨實機原圖（桌面 · 歌詞海報與小票 · 手機 · 平板 · 車機 · TV）</summary>
  <br />

  <table>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-light.webp" alt="PC 淺色三欄主頁" /><br /><sub>PC 淺色空氣玻璃主頁</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-dark.webp" alt="PC 深色三欄主頁" /><br /><sub>PC OLED 深色三欄主頁</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/v286-lyric-poster.webp" alt="6 款高定歌詞海報工坊" /><br /><sub>6 款高定歌詞海報工坊</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/v286-exclusive-audio.webp" alt="純 Rust 音訊引擎與獨佔直通" /><br /><sub>純 Rust 音訊引擎與硬體獨佔</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/car-dark.webp" alt="車機暗夜駕駛艙" /><br /><sub>車機暗夜防眩光駕駛艙</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/tv-home.webp" alt="Android TV 客廳主頁" /><br /><sub>Android TV 客廳電影感主頁</sub></td>
    </tr>
  </table>
</details>

---

## ✨ 核心亮點與生態（`v2.8.6`）

- **9 款官方純淨合規外掛（[`HaydenXue/melune-plugins`](https://github.com/HaydenXue/melune-plugins)）**：**彌音接力 2.1**（局域網接力與外掛雙向互傳）、**彌音一起聽 1.0**、**私有媒體庫 1.0**（Navidrome / Subsonic / Jellyfin）、**封面視界 3.3**、**本機音樂 2.6**、**聽歌識曲 2.0**、**歌詞淨化 1.2**、**歌單匯入 2.1**、**自定音源 1.0.3**（純空殼協議適配層，零內建源），全端支援專屬 `.melune` 離線包雙擊/拖入安裝與強制 SHA-256 校驗。
- **第三方外掛獨立免責聲明**：彌音僅提供開放協議與沙盒執行環境，任何第三方外掛、外部擴充源及離線 `.melune` 套件均與彌音及作者無關，使用者需自行承擔使用第三方擴充之風險。
- **開發者與 5 分鐘外掛起手**：[`melune-plugins`](https://github.com/HaydenXue/melune-plugins) · [`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md) · [`CONTRIBUTING.md`](CONTRIBUTING.md)
- **工程品質與社群**：全倉通過 **560 項自動化測試（91 套件）**，嚴格遵守 **GNU GPL-3.0** 永久免費零廣告；完整 iOS / iPadOS 自簽教學（SideStore + StosVPN + 捷徑自動續簽 / Sideloadly / LiveContainer / 巨魔商店）與 macOS 排障請參閱 [**docs/IOS_INSTALL_GUIDE.md**](docs/IOS_INSTALL_GUIDE.md)。
- **官方管道與合規聲明**：網站 [melune.eu.cc](https://melune.eu.cc/) · QQ 交流群 `1136216873` · 資訊通知群 `1140527028` · 本專案純端側直連、零伺服器託管，**嚴禁倒賣、收費分發或用於商業引流**，所有音訊/歌詞/封面智慧財產權歸原權利人所有，完整 8 條免責聲明詳見 [README.md](README.md)。
