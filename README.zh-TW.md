# 彌音 · MELUNE

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/hero-banner.webp" width="100%" alt="彌音 · MELUNE v2.7.3 Banner">
  </a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.en.md">English</a> · <strong>繁體中文</strong>
</p>

<p align="center">
  <strong>彌音 · MELUNE</strong> —— 專為 Android 手機與平板打造的簡約、精緻、純端側無廣告<strong>開源酷狗第三方音樂客戶端</strong>（相容酷狗概念版曲庫與多帳號生態）。<em>音樂終會停止，餘音卻可以綿延。</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>官方網站（melune.eu.cc）</strong></a> ·
  📦 <a href="https://github.com/xhd2005/puretone/releases/latest">下載最新版 APK</a> ·
  🧩 <a href="https://github.com/xhd2005/melune-plugins">官方擴充外掛源</a> ·
  💬 <a href="https://github.com/xhd2005/puretone/issues">回饋與建議</a>
</p>

<p align="center">
  <a href="https://melune.eu.cc/"><img src="https://img.shields.io/badge/Website-melune.eu.cc-3456be?logo=googlechrome&logoColor=white" alt="Official Website"></a>
  <a href="https://github.com/xhd2005/puretone/releases/latest"><img src="https://img.shields.io/github/v/release/xhd2005/puretone?label=Release&color=3456be" alt="Latest Release"></a>
  <a href="https://github.com/xhd2005/puretone/actions/workflows/android-build.yml"><img src="https://img.shields.io/github/actions/workflow/status/xhd2005/puretone/android-build.yml?branch=main&label=Android%20CI" alt="Android CI"></a>
  <img src="https://img.shields.io/badge/Device-Phone%20%26%20Tablet-3456be" alt="Android Phone & Tablet">
  <img src="https://img.shields.io/badge/Platform-Android%2010%20~%2017-brightgreen?logo=android" alt="Android 10 to 17">
  <img src="https://img.shields.io/badge/Capacitor-7.6-119eff?logo=capacitor" alt="Capacitor">
  <img src="https://img.shields.io/badge/Vue-3.5-brightgreen?logo=vue.js" alt="Vue 3">
  <img src="https://img.shields.io/badge/TypeScript-5.8-blue?logo=typescript" alt="TypeScript">
  <img src="https://img.shields.io/badge/Kotlin-Media3%201.5-7f52ff?logo=kotlin" alt="Kotlin Media3">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-orange" alt="License GPLv3"></a>
</p>

---

## 📱 介面預覽

### 手機端核心體驗

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-light.webp" alt="淺色液態玻璃主頁" /><br />
      <sub><strong>淺色液態玻璃主頁</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-dark.webp" alt="深色 OLED 主頁" /><br />
      <sub><strong>深色 OLED 主頁</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/np-moonsea.webp" alt="封面流體播放頁" /><br />
      <sub><strong>封面流體播放頁</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/audio-workbench.webp" alt="4 標籤音訊與空間音效工作台" /><br />
      <sub><strong>4 標籤音訊工作台</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/fm-light.webp" alt="淺彩黑膠私人 FM" /><br />
      <sub><strong>淺彩黑膠私人 FM</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/stats-7d.webp" alt="Replay 淺彩檔案卡與聽歌洞察" /><br />
      <sub><strong>Replay 檔案與聽歌洞察</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/plugins-hub.webp" alt="melune-ext/v1 擴充外掛商店" /><br />
      <sub><strong>沙盒擴充外掛商店</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/folia-honeycomb.webp" alt="封面視界球面蜂巢歌手牆" /><br />
      <sub><strong>封面視界 · 球面蜂巢牆</strong></sub>
    </td>
  </tr>
</table>

### 平板適配與橫螢幕沉浸舞台

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/tablet-nowplaying.webp" alt="平板橫螢幕雙欄播放舞台" /><br />
      <sub><strong>平板橫螢幕雙欄播放舞台 · 左控台 + 右常駐 120Hz 歌詞/佇列</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/tablet-home.webp" alt="平板液態玻璃側邊欄主頁" /><br />
      <sub><strong>平板液態玻璃側邊欄 · 寬螢幕多欄柵格主頁</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-vinyl.webp" alt="橫螢幕沉浸台" /><br />
      <sub><strong>橫螢幕沉浸台 · 120Hz 雙語逐字歌詞與零白屏流光翻轉</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-coverflow.webp" alt="橫螢幕 3D 封面牆" /><br />
      <sub><strong>橫螢幕 3D 封面牆 · 2-Layer GPU 零閃爍慣性滑動</strong></sub>
    </td>
  </tr>
</table>

<p align="center">
  <sub>更多介面主題與功能亮點，歡迎造訪 <a href="https://melune.eu.cc/">彌音官方網站（melune.eu.cc）</a> 體驗。</sub>
</p>

## ✨ 核心特性

- **開源酷狗第三方用戶端 · 100% 純端側透明**：原生相容酷狗概念版曲庫、雲端歌單與多帳號體系，所有介面請求與本機資料儲存均由裝置直接完成；不架設任何音訊中轉或代理伺服器，不託管帳號憑證，永久免費無廣告。
- **日/夜雙態淺彩玻璃視覺體系**：以 iOS 26 Liquid Glass 美學為核心，支援淺色 / 深色 / 跟隨系統自適應（配備自動化 `.dark` 根節點可見性門禁）；檔案統計、最近播放、私人 FM、每日推薦與新歌速遞 5 大核心頁面全面採用白色模式淺彩玻璃 / 深色模式暗夜氛圍雙態設計，搭配專輯封面動態流體取色、底部迷你條阻尼橫滑切歌與簡/繁/英三語介面。
- **完整 Android 平板與摺疊螢幕適配**：基於原生 `TabletOrientationPolicy`，手機（`sw < 600dp`）維持預設直向防誤轉，平板與展開摺疊螢幕（`sw >= 600dp`）自動解鎖自由橫直螢幕旋轉；配備左側液態玻璃快速直達側邊欄、置中限寬底部抽屜、寬螢幕多欄柵格，以及 Apple Music 風格平板橫螢幕雙欄播放舞台（左封面控台 + 右常駐 120Hz 歌詞 / 待播佇列切換）。
- **4 標籤音訊與空間捲積工作台**：
  - **誠實音質校驗條**：直連校驗標準 / 高品 / 無損 FLAC / 真實 Hi-Res 實際落盤音質，拒絕虛假角標。
  - **內建 7 大雲端歌曲音效**：支援 **伴奏 / 人聲 / 鋼琴 / 骨笛 / 尤克里里 / 嗩吶 / DJ**，伴奏與人聲共享雲端 MKV 雙音軌原地零緩衝秒切，效果跨曲持久化。
  - **原生空間捲積引擎（`ConvolverDsp`）**：支援歌手音效、54 品牌耳機廣場、1200+ 創作者預設市場以及本機 `.irs` / `.wav` 脈衝響應匯入。
  - **響度過渡與 10 段精準 EQ**：內建 32-bit Float 自研 `PureToneDspAudioProcessor`，支援餘弦淡入淡出切歌（`1.5s / 3s / 5s`）、響度提升與 512 點頻響淨空保護、乾聲側鏈防抽吸及夜聽護耳自動旁路。
- **全站零閃爍架構 & 舊版 WebView 全相容**：全站抽屜升級 Direct-DOM 固定高度零重排拖曳架構（徹底消除音效/評論/個人中心上下拖動與放手回彈閃爍），並納入 CI 自動化防閃爍門禁；建置期自研 CSS 降級外掛自動展開現代語法並剝離 Tailwind v4 `in oklab` 漸層，確保 Android 10–11 / Chromium 80+ 老機型圖示與毛玻璃同樣流暢完整。
- **弱網自癒、試聽攔截與息屏連播加固**：基於 Jetpack Media3 原生 2 曲前瞻佇列與每曲獨立 HTTP 請求標頭隔離；全鏈路攔截 30s / 60s 試聽片段與提前 EOF 截斷流，異常原地精確秒數續播；搭配 OkHttp / JS / 原生服務綁定逾時看門狗、斷網重連全頁面自癒與 Doze 息屏連播防卡死保護。
- **多維音樂探索與私人 FM 漫遊**：涵蓋每日精選、55 官方即時排行榜、新歌速遞、歌曲/歌手/專輯/歌單 4 頁籤全庫搜尋，以及升級版 **私人 FM**（紅心 / 小眾 / 速覽 3 態黑膠漫遊 + 口味/風格/探索偏好 + 44 個官方場景風格電台，尾曲提前續載不斷流）。
- **120Hz 硬體 Canvas 逐字歌詞與海報工坊**：內建「酷狗 KRC 逐字 + 譯文 → 網易雲雙語 LRC → LRCLIB」三級回退引擎，單 `<canvas>` 硬體 2D 直繪零閃爍，支援「逐字掃光 / 極簡行級」雙樣式、120Hz 彈簧捲動、單曲記憶詞軸微調、副歌高潮標記一鍵跳轉與 5 模板 1080P 歌詞海報工坊。
- **原生 Kotlin 旗艦桌面懸浮歌詞**：零 WebView `TYPE_APPLICATION_OVERLAY` 懸浮窗適配 Android 11–17 `WindowContext` 掛載與原生歌詞時間軸直驅，背景/息屏絲滑不漏句；支援液態玻璃 / 極簡懸浮雙主題、可選應用內顯示、雙行/譯文、3 檔字號、4 檔配色、垂直拖動記憶與觸控穿透鎖定（通知欄一鍵解鎖）。
- **雲端歌單 0ms 快照與可調本機快取**：支援 0ms 樂觀建單、25s 防雲端快取滯後覆蓋守衛與 `totalVer` 校驗 SQLite 秒開千首大歌單；基於 `DynamicLruCacheEvictor` + Media3 `SimpleCache` 提供 `500 MB / 1 GB / 2 GB（預設）/ 4 GB / 無上限` 五檔熱調快取（試聽片段不落盤），飛航模式與弱網自動離線直放。
- **全端 5 鍵播控、評論區與桌面小工具**：全端統一「點上一首直接切歌」（原生 15 首播放歷程堆疊保障息屏零延遲回切）；系統與鎖屏媒體卡片提供 5 鍵完整佈局（動態播放模式 + 上一首 + 播放/暫停 + 下一首 + 紅心）並相容 Android 16/17 Live Updates 即時詞條，搭配 4×2 動態取色桌面小工具；評論頁支援推薦/最熱/最新/熱詞 4 模式、樓中樓去重、原生 Emoji 映射與按讚回覆。
- **多帳號硬體加密、Replay 洞察與雙頻道更新**：Android Keystore AES-256-GCM 加密工作階段與多帳號無縫切換、Replay 風格本機聽歌洞察 Bento 統計、純文字 JSON 遷移備份（嚴格排除所有 Cookie 與 Token）；應用內自由切換 **穩定版（`latest.json`）** 與 **Beta 搶先版（`beta.json`）** 雙頻道自動更新，多路加速鏡像 + 端側 APK SHA-256 強制校驗。

## 🧩 擴充外掛生態（`melune-ext/v1`）

彌音主程式保持極簡與合規，不內建簽到腳本、自動組隊或第三方音源爬蟲。所有可選進階能力均透過原創的 **`melune-ext/v1`** 沙盒擴充體系承載，堅持 **「UI 100% 彌音原生統一 · 能做成外掛的盡量做成外掛」**：

- **預設官方精選源**：[`xhd2005/melune-plugins`](https://github.com/xhd2005/melune-plugins)（精選 **9 款 4 字短名官方擴充**，冷啟動零額外請求，僅在開啟 **個人中心 → 擴充外掛** 時按需同步，**絕不自動安裝**，且獨立於 App 本體隨時 OTA 熱更新）：
  - **聽歌識曲 v2.0.1**：常駐可控背景識曲懸浮球（單擊即識 / 雙擊回應用 / 長按防誤關），適配多端音訊擷取。
  - **封面視界 v3.1.0**：按需掛載直版球面蜂巢歌手牆 + 橫螢幕 3 檔沉浸視覺舞台（置中詞軸沉浸台 / 2D 封面矩陣 / 2-Layer GPU 零閃爍 3D 封面牆）。
  - **本機音樂 v2.5.0**：本機無損離線掃描播放、內嵌封面讀取、SAF 選目錄與主流 Android ROM 全鏈路通話/語音錄音強過濾。
  - **歌單匯入 v2.0.1**：三步極簡外部歌單遷移、千首核對預覽與批次入庫。
  - **歌曲下載 v1.1.0**：64 KB 串流 MP3 ID3v2.3 / FLAC Vorbis 中繼資料、專輯封面與逐字歌詞內嵌寫入（零大檔 OOM）。
  - **音源解灰 v1.3.0** · **歌詞淨化 v1.2.0** · **每日簽到 v1.2.0** · **自動組隊 v1.2.0**。
- **一般/開發者雙模式與硬核安全**：一般使用者零技術噪音，一鍵開關即用並可「放到主頁快捷膠囊直達」；開啟「開發者模式」可解鎖自訂源、安全模式、20 條沙盒日誌與權限審計。底層強制 UTF-8 SHA-256 校驗、零明文 Token 暴露、`ext.data.<id>:*` 隔離儲存與宣告式原生 Liquid Glass UI（零 `v-html`）。
- **外掛開發與演進文件**：詳見 👉 **[`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md)** 與 **[`docs/ROADMAP.md`](docs/ROADMAP.md)**。

## 🛠️ 技術棧

- **Mobile Runtime**: [Capacitor](https://capacitorjs.com/) 7.6
- **Frontend**: [Vue 3.5](https://vuejs.org/) + [TypeScript 5.8](https://www.typescriptlang.org/)
- **Build Tool**: [Vite](https://vite.dev/) 6（含自研舊版 WebView CSS 相容與 `in oklab` 降級外掛）
- **State Management**: [Pinia](https://pinia.vuejs.org/) 3 + 原生 SQLite KV 持久化
- **CSS**: [Tailwind CSS](https://tailwindcss.com/) v4.1
- **Routing**: [Vue Router](https://router.vuejs.org/) 4
- **Package Manager**: [pnpm](https://pnpm.io/) 9+
- **Native Audio Engine**: [Android Jetpack Media3](https://github.com/androidx/media) 1.5.1（`ExoPlayer` + `MediaSessionService` + `SimpleCache` + 自研 32-bit DSP / 空間捲積管線）
- **Native Network & System**: [Kotlin](https://kotlinlang.org/) + [OkHttp](https://square.github.io/okhttp/) 4.12 + `kotlinx.coroutines` 1.9 + Android AppWidget
- **Protocol Engine**: [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)（`server` 子模組，端側零中轉直連）
- **Testing**: [Vitest](https://vitest.dev/) 3（256 項前端單測 · 45 套件）+ JUnit 4（Android 原生單測）

## 🚀 快速開始

### 前置需求

- [Node.js](https://nodejs.org/) 22+
- [pnpm](https://pnpm.io/) 9+
- [JDK 21](https://adoptium.net/)（建議 Temurin，Android 專案指定 `JavaVersion.VERSION_21`）
- Android SDK 35（`platforms;android-35`、`build-tools;35.0.0`）

請確認目前終端機已設定 `JAVA_HOME` 與 `ANDROID_HOME`（或 `ANDROID_SDK_ROOT`）：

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

### 本機開發

1. **複製倉庫（含 `server` 子模組）**

   ```bash
   git clone https://github.com/xhd2005/puretone.git
   cd puretone
   git submodule update --init --recursive
   ```

2. **安裝相依套件**

   ```bash
   pnpm install
   ```

3. **前端開發、型別檢查與全量單元測試**

   ```bash
   pnpm dev
   pnpm typecheck
   pnpm test
   ```

4. **原生 Kotlin 模組一覽**

   Android 原生層位於 `android/app/src/main/java/com/xhd2005/puretone/`，負責音訊播放、DSP/捲積音效、平板方向策略、磁碟快取、零 CORS 網路與系統整合：

   | 模組檔案 | 用途 |
   | --- | --- |
   | `player/EchoPlaybackService.kt` | Media3 `ExoPlayer` 前景播放服務、每曲獨立請求標頭、2 曲前瞻佇列、預載錯誤隔離、60s 試聽/提前 EOF 偵測、`DynamicLruCacheEvictor`（預設 2 GB）、餘弦淡入淡出、息屏連播看門狗與 Live Updates |
   | `player/PureToneDspAudioProcessor.kt` | 32-bit Float 自研音訊處理器（10 段 EQ、512 點頻響淨空防削波、乾聲側鏈響度提升與夜聽自動旁路） |
   | `player/ConvolverDsp.kt` / `SpatialEffectRepository.kt` | 原生空間捲積 DSP 引擎與脈衝響應管理（歌手/耳機廣場/創作者預設及本機 `.irs`/`.wav` 匯入） |
   | `plugins/TabletOrientationPolicy.kt` | 手機直向鎖定（`sw < 600dp`）與平板/摺疊螢幕自由橫直旋轉（`sw >= 600dp`）統一策略引擎 |
   | `plugins/EchoPlayerPlugin.kt` | Capacitor 播放控制橋接外掛（載入、續播定位、雲端 MKV 雙音軌秒切、`syncUpcomingTracks`、`playbackRecovery` 與快取管理） |
   | `plugins/EchoHttpPlugin.kt` | 基於 OkHttp 4.12 的零 CORS 原生 HTTP 外掛（完整保留多條 `Set-Cookie`、逾時看門狗與二進位串流） |
   | `plugins/EchoSystemPlugin.kt` | SQLite KV 儲存、多路鏡像 SHA-256 校驗更新下載與安裝、本機音訊掃描與錄音過濾、安全區與系統分享 |
   | `audio/AudioMatchForegroundService.kt` / `AudioMatchOrbManager.kt` | 常駐可控背景聽歌識曲前景服務與桌面懸浮球互動管理器 |
   | `ui/FluidTransitionCurtainView.kt` | 原生 `DecorView` 專輯動態流光幕布（與 `WindowManager` 旋轉同幀重繪，徹底消除橫直螢幕切換半邊白屏） |
   | `overlay/DesktopLyricsOverlayManager.kt` | 原生 `TYPE_APPLICATION_OVERLAY` 桌面懸浮歌詞（前景自動避讓、雙主題、雙行/譯文、4 檔配色、拖動記憶與穿透鎖定） |
   | `plugins/AudioTagWriter.kt` | 串流 64 KB MP3 ID3v2.3 / FLAC Vorbis 中繼資料、專輯封面與逐字歌詞內嵌寫入器（零大檔 OOM，支援 `melune-song-download`） |
   | `widget/PureToneWidgetProvider.kt` | 4×2 封面動態取色桌面播控小工具（播放/切歌/紅心聯動） |

5. **建置前端、同步 Android 並執行原生單測與除錯打包**

   ```bash
   pnpm build
   npx cap sync android
   cd android
   ./gradlew :app:testDebugUnitTest :app:assembleDebug
   ```

   **常見問題：**
   - **`server/` 目錄為空導致建置失敗**：於倉庫根目錄執行 `git submodule update --init --recursive` 拉取 `KuGouMusicApi` 子模組。
   - **Gradle 報 JVM 版本不符**：確認 `JAVA_HOME` 指向 JDK 21，且 `java -version` 輸出 21.x。
   - **本機編譯 Release 正式簽章包**：於 `android/keystore.properties` 設定 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`；未設定時可正常編譯臨時簽章的 Debug 包，但無法直接覆蓋安裝正式 Release 包。
   - **修改前端或原生程式碼後生效**：前端改動需重新執行 `pnpm build && npx cap sync android` 後再打包 APK。

## 🏗️ 編譯發布

專案使用 GitHub Actions（[android-build.yml](.github/workflows/android-build.yml)）進行自動化建置。每次推送 `main` 或手動觸發 `workflow_dispatch` 時會自動執行型別檢查、256 項前端單元測試（45 套件）、Android 原生單元測試並上傳 APK CI 產物；每當推送 `v*` 格式的 Tag 時，還會自動區分正式版與預發布（`v*-beta*` / `v*-rc*`），使用永久發布憑證簽章建置、校驗指紋、分別維護 `latest.json` 與 `beta.json`、建立 GitHub Release 並同步更新 `updates` 分支與 jsDelivr CDN 快取。

**手動編譯正式包：**

```bash
pnpm typecheck && pnpm test && pnpm build
npx cap sync android
cd android && ./gradlew :app:testDebugUnitTest :app:assembleRelease --no-daemon
```

## 📦 打包產物

- **正式安裝包**：`MELUNE-vX.Y.Z-release.apk`（位於 GitHub Releases 與 CI Artifact `MELUNE-Release-APK`）
- **除錯安裝包**：`app-debug.apk`（位於 CI Artifact `MELUNE-Debug-APK`）
- **更新清單**：`latest.json` / `beta.json`（隨 Release 及 `updates` 分支同步發布，包含版本號、檔案大小與 APK SHA-256 摘要）

### 🔐 永久簽章與無損升級

彌音永久固定應用套件名稱 `com.xhd2005.puretone` 與 50 年期正式發布簽章憑證（SHA-256：`89c6ca074542578f6faf341ad1a8f57cbac72f1c89e954fbd3f15756d203a723`）。任意舊版本彌音 / PureTone 均可直接覆蓋安裝新版本，帳號登入態、歌單快照、聽歌統計、EQ/捲積預設與本機音訊快取 100% 無損保留。

## 💬 回饋與作者

- **官方網站**：[melune.eu.cc](https://melune.eu.cc/)
- **問題回饋與建議**：[GitHub Issues](https://github.com/xhd2005/puretone/issues)
- **正式版下載與日誌**：[GitHub Releases](https://github.com/xhd2005/puretone/releases/latest)
- **作者**：Hayden Xue（[@xhd2005](https://github.com/xhd2005)）

## 🙏 鳴謝

感謝以下開源專案及其貢獻者與實測夥伴提供的支持（完整授權清單見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）：

- [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) - 酷狗概念版端側介面協定與加密簽章技術參考
- [Android Jetpack Media3](https://github.com/androidx/media) - 原生 ExoPlayer、MediaSessionService 與 SimpleCache 音視訊基礎設施
- [Capacitor](https://capacitorjs.com/) - 現代 Web-to-Native 跨端容器與 Kotlin 原生橋接框架
- [OkHttp](https://square.github.io/okhttp/) - 高效能零 CORS 原生 HTTP 用戶端與下載器引擎
- [Kotlin](https://kotlinlang.org/) & [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) - Android 原生服務與非同步協程支撐
- [AndroidX](https://github.com/androidx/androidx) & [Google Guava](https://github.com/google/guava) - 系統相容性、SplashScreen 與 MediaSession 非同步原語
- [Vue 3](https://github.com/vuejs/core)、[Vue Router](https://github.com/vuejs/router) & [Pinia](https://github.com/vuejs/pinia) - 前端響應式檢視、路由與狀態管理生態
- [Tailwind CSS](https://github.com/tailwindlabs/tailwindcss) & [TypeScript](https://github.com/microsoft/TypeScript) - 原子化 Liquid Glass 樣式系統與靜態型別保障
- [Vite](https://github.com/vitejs/vite) & [Vitest](https://github.com/vitest-dev/vitest) - 生產建置管線、自訂 CSS 門禁外掛與自動化回歸測試
- [Iconify](https://github.com/iconify/iconify) & [Tabler Icons](https://github.com/tabler/tabler-icons) - 統一按需打包的線性圖示體系
- [LRCLIB](https://github.com/tranxuanthang/lrclib) - 開放免費的社群同步歌詞兜底資料來源
- [pako](https://github.com/nodeca/pako)、[crypto-js](https://github.com/brix/crypto-js)、[node-forge](https://github.com/digitalbazaar/forge)、[node-qrcode](https://github.com/soldair/node-qrcode)、[big-integer](https://github.com/peterolson/BigInteger.js) & [Axios](https://github.com/axios/axios) - KRC 歌詞解壓、加解密運算、QR Code 產生與 HTTP 適配
- [GitHub Actions](https://github.com/features/actions)、[jsDelivr](https://github.com/jsdelivr/jsdelivr) 與開源鏡像節點 - 自動化簽章發布與多路加速更新分發
- 所有在 **Android 11 / ColorOS 11.1**、**vivo OriginOS**、**小米 HyperOS** 及各品牌 Android 平板上反覆實測並回饋體驗細節的社群夥伴

## 💡 靈感來源

本專案的設計、互動與工程文件結構受到以下開源專案的啟發：

- [EchoMusic](https://github.com/hoowhoami/EchoMusic) - 一個簡約、精緻、功能強大的跨平台酷狗第三方音樂客戶端
- [UnblockNeteaseMusic](https://github.com/UnblockNeteaseMusic/server) - 多源併發候選評分與無感換源配對思路啟發
- [SPlayer](https://github.com/imsyy/SPlayer) - 一個簡約的開源音樂播放器
- [MoeKoeMusic](https://github.com/MoeKoeMusic/MoeKoeMusic) - 一款開源簡潔高顏值的酷狗第三方用戶端

## 📄 免責聲明

> **非官方聲明**：本專案為獨立開發者開源維護的酷狗第三方音樂客戶端，**與酷狗音樂官方無任何隸屬、授權或合作關係**，僅基於公開 API 介面進行純端側個人學習與技術研究，完整 8 條聲明與應用內 `ComplianceDisclaimerModal` 保持嚴格一致：

1. **開源學習與永久免費定位**：彌音 · MELUNE 由獨立開發者 Hayden Xue (@xhd2005) 基於 GNU GPL-3.0 協議開源發布，僅供跨平台行動端音訊架構、Jetpack Media3 與 Liquid Glass 互動美學技術學習交流。本軟體永久免費、無廣告、無付費牆或商業變現。
2. **嚴禁倒賣、收費分發與商業利用**：嚴禁任何個人或組織將彌音安裝包、原始碼、客製修改版、外掛源或下載教學打包倒賣、付費解鎖、會員代購或用於任何商業引流與營利活動。官方僅透過 GitHub 免費開源發布，任何收費管道均為盜賣詐欺。
3. **純端側直連與零資源託管聲明**：本軟體為完全執行於本機裝置的純用戶端工具，開發者不架設、不營運任何音樂中轉或資源伺服器，亦不儲存、上傳、分發或提供任何受著作權保護的音訊、歌詞或封面檔案，所有網路請求均由您的裝置直接發起。
4. **智慧財產權歸屬與支持正版原則**：軟體內檢索、展示與播放的曲目音訊、歌詞文本、專輯封面、評論及平台權益，全部智慧財產權均歸屬於原音樂平台、唱片公司及合法著作權人所有。請尊重創作者並支持正版音樂服務，評估產物請於 24 小時內從個人裝置中清除。
5. **擴充生態（`melune-ext/v1`）獨立性與使用者自主免責**：彌音主程式核心保持純淨合規，不內建第三方音源抓取、下載或自動化腳本；所有擴充均執行於受限的 `melune-ext/v1` 沙盒中，且僅在您手動安裝與主動啟用後按需執行。無論使用官方範例源或任意第三方社群外掛，引發的帳號風險、版權爭議與合規責任均由使用者與對應外掛作者自行承擔，與彌音作者無涉。
6. **隱私保護與本機資料邊界**：本軟體不蒐集、不上報任何個人資訊與行為日誌，帳號工作階段透過 Android Keystore 硬體加密隔離於本機沙盒中；JSON 備份嚴格排除所有登入 Cookie 與 Token。
7. **GPL-3.0 開源授權與「按原樣提供」責任限制**：本軟體按 GNU GPL-3.0 授權條款「按原樣（AS-IS）」提供，不附帶任何明示或默示擔保；在適用法律允許的最大範圍內，作者及貢獻者不對使用本軟體或任何擴充產生的直接、間接、附帶或衍生損害承擔責任。
8. **版權權利人通知與 24 小時快速下架通道**：若任何版權方認為本專案侵犯其合法權益，請攜帶權屬證明透過 [GitHub Issues](https://github.com/xhd2005/puretone/issues) 聯繫，我們將在核實後 **24 小時內** 立即刪除或下架相關內容。

**本專案不接受任何商業合作、廣告或捐贈。**

## ⚖️ 開源協議

基於 [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html) 協議發布，完整協議文本見 [LICENSE](LICENSE)。

第三方相依套件與授權說明見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
