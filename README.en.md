# MELUNE · 弥音

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/hero-banner.webp" width="100%" alt="MELUNE Banner">
  </a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong> · <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <strong>MELUNE (弥音)</strong> — A minimalist, refined, ad-free, pure on-device third-party music player for Android. <em>Music fades in time, yet echoes linger on.</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>Official Website (melune.eu.cc)</strong></a> ·
  📦 <a href="https://github.com/xhd2005/puretone/releases/latest">Download Latest APK</a> ·
  🧩 <a href="https://github.com/xhd2005/melune-plugins">Official Plugins Registry</a> ·
  💬 <a href="https://github.com/xhd2005/puretone/issues">Issues &amp; Feedback</a>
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

## 📱 Screenshots

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-light.webp" alt="Liquid Glass Light Home" /><br />
      <sub><strong>Liquid Glass Light Home</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-dark.webp" alt="OLED Dark Home" /><br />
      <sub><strong>OLED Dark Home</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/np-moonsea.webp" alt="Fluid Cover Now Playing" /><br />
      <sub><strong>Fluid Cover Now Playing</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/lyrics-krc.webp" alt="120Hz Word-by-Word Lyrics" /><br />
      <sub><strong>120Hz Word-by-Word Lyrics</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/library.webp" alt="Library & Instant Snapshots" /><br />
      <sub><strong>Library &amp; Instant Snapshots</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/plugins-hub.webp" alt="Sandboxed Extension Store" /><br />
      <sub><strong>Sandboxed Extension Store</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/stats-7d.webp" alt="Listening Insights" /><br />
      <sub><strong>Listening Insights</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/poster-melune.webp" alt="1080p Lyric Poster Studio" /><br />
      <sub><strong>1080p Lyric Poster Studio</strong></sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-vinyl.webp" alt="Landscape Vinyl Studio" /><br />
      <sub><strong>Landscape Vinyl Studio · Zero-Flash Native Fluid Curtain</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-coverflow.webp" alt="3D Cover Flow" /><br />
      <sub><strong>Landscape 3D Cover Flow · 120Hz Spring Physics</strong></sub>
    </td>
  </tr>
</table>

<p align="center">
  <sub>Explore more themes and interactive previews on the <a href="https://melune.eu.cc/">MELUNE Official Website (melune.eu.cc)</a>.</sub>
</p>

## ✨ Core Features

- **Refined Aesthetics & Tactile Craft**: Crafted with iOS 26 Liquid Glass styling, adaptive Light / Dark / System theming (guarded by an automated `.dark` root visibility check), dynamic cover fluid palettes, time-of-day editorial Home greeting, 2-column Liquid Glass Library quick cards with 1-tap play, physical damped MiniPlayer swipe-to-skip, zero-flash moonlit splash, and Simplified Chinese / Traditional Chinese / English localization.
- **Transparent Data Path**: 100% pure on-device direct client — all API calls and storage stay on your phone with zero developer relay servers, zero cloud credential hosting, and zero ads.
- **Music Discovery**: Personalized Daily Mix recommendations, curated playlists, and instant home hydration backed by local SQLite snapshots.
- **Multi-Dimensional Search**: 4-tab search across tracks, artists, albums, and playlists paired with multi-category Trending Charts.
- **Artist & Album Profiles**: Rich artist pages (track/album/follower stats, full bio modal, follow/unfollow, hot/latest filters, multi-artist picker) and complete paginated album views.
- **Advanced Playback**: Jetpack Media3 native 2-track lookahead queue with queue pinning/removal, play modes, playback speed, cosine-eased fade transitions (`Off` / `1.5s` / `3s` / `5s`), and seek-buffering state stability that prevents play-button flashes, cover scale twitch, and scrubber bounce.
- **Zero-Skip Self-Healing & Trial Guard**: Per-track isolated HTTP headers prevent cross-source pre-buffering collisions; full-pipeline 30s/60s trial snippet detection and premature EOF protection drive in-place timestamp recovery without ever auto-skipping mid-song.
- **Global Portrait Lock & Plugin-Decoupled Visual Stages**: Normal browsing stays locked to portrait with zero accidental rotation. Optional *Cover World v3.0.0* dynamically registers 3 switchable Landscape Stages (*Centered Studio Lyrics*, *2D Free-Pan Folia Mosaic*, and *Zero-Flicker 2-Layer GPU 3D Cover Flow*) alongside a time-budgeted high-FPS Portrait Cover Wall — clean core stays lean when disabled.
- **Native Kotlin Floating Desktop Lyrics**: Zero-WebView `TYPE_APPLICATION_OVERLAY` engineered with Android 11–17 `WindowContext` mounting and an in-service native lyric timeline driver that keeps ticking when the WebView sleeps in background. Offers **Liquid Glass** & **Minimal Clean** dual themes, optional *Show Inside App* toggle, 3.5s/5s preview, dual-line/translation support, 3 font sizes, 4 color themes, vertical drag memory, and `FLAG_NOT_TOUCHABLE` touch-through lock with one-tap notification unlock.
- **Original `melune-ext/v1` Sandboxed Extension Ecosystem**: MELUNE core stays 100% pure under the principle *"100% Native MELUNE Liquid Glass UI · Plugin-First Modularity"*. Pre-configured on-demand with [`xhd2005/melune-plugins`](https://github.com/xhd2005/melune-plugins) (zero cold-start requests, zero auto-install), offering **Consumer vs. Developer dual modes**, an App Store-style Featured Spotlight carousel, crisp 4-character plugin names with live status badges, **independent OTA hot-updates decoupled from App APK releases**, Home quick-launch capsules, `melune://ext/install` deep links, mandatory SHA-256 verification, and zero-plaintext-token host proxying.
- **Personal FM**: Personalized radio queue with automatic lookahead replenishment for uninterrupted screen-off listening.
- **Cloud Playlists & 0ms Optimistic Snapshots**: Unified iOS 26 Liquid Glass bottom sheets for playlist creation/editing, backed by 0ms optimistic creation, instant track-count & first-cover updates with 25s anti-stale cloud replication guards, and `totalVer`-verified SQLite snapshots for 0ms opens.
- **Configurable Audio Cache & Offline Playback**: `DynamicLruCacheEvictor` + Media3 `SimpleCache` offering 5 live-adjustable limits (`500 MB / 1 GB / 2 GB (Default) / 4 GB / Unlimited`), quality- and source-scoped cache keys (trial clips never persisted), seamless offline/weak-network local playback, and independent audio vs. snapshot clearing.
- **Track Details & Comments**: Multi-quality audio metadata specs alongside Featured / Top / Latest / Hotword comments, deduplicated floor-reply threads, 100+ native emoji mappings, real-time likes, and signed-in replies.
- **120Hz Hardware Canvas Zero-Flicker Lyrics & Poster Studio**: 3-tier fallback engine (*KuGou KRC + Translation → NetEase Bilingual LRC → LRCLIB*) powered by a single-`<canvas>` hardware 2D renderer that eliminates WebView DOM flicker completely, offering *Word Sweep* and *Clean Line* styles, 120Hz spring scrolling, 3 font sizes, per-track sync offsets, scrub-bar chorus climax markers, and a 5-template 1080p Lyric Poster Studio.
- **Audio Enhancement**: Custom 32-bit Float `PureToneDspAudioProcessor` (5 pop-free EQ presets + transparent loudness & soft limiter) with genuine Hi-Res / FLAC / OGG 320 playback.
- **5-Button System Media Controls & Home Widget**: Single-tapping Previous always jumps directly to the previous track across lock screen, Bluetooth, widget, and in-app controls (backed by a native 15-track history stack for 0ms screen-off skip-back). System & lock-screen media cards feature a full 5-button layout (dynamic Play Mode + Prev + Play/Pause + Next + Heart) with Android 16/17 Live Updates synced lyrics, paired with a 4×2 dynamic album-colored home widget.
- **Multi-Account & Listening Insights**: Android Keystore AES-256-GCM hardware-encrypted session storage, multi-account switcher, and iOS Screen-Time-style local listening statistics charts.
- **Persistence & Safe Backup**: All preferences, queues, history, and snapshots persist in local SQLite; plain JSON export/restore migrates stats and settings while strictly excluding all login cookies and tokens.
- **Broad Device Compatibility**: Build-time CSS downlevel plugin automatically unwraps modern CSS for Android 11 / Chromium 80+ legacy WebViews so older phones render as cleanly as flagships.
- **Dual-Channel In-App Auto-Update (Stable / Beta)**: Silent cold-start version check (with *Remind Later* vs. *Ignore Version*), switchable between **Stable (`latest.json`)** and **Beta Early (`beta.json`)** channels with full SemVer 2.0 pre-release comparison, multi-mirror failover, jsDelivr CDN, custom mirror prefixes, and mandatory on-device APK SHA-256 verification.
- **Continuous Integration**: Automated GitHub Actions workflow covering typechecking, dual-platform unit tests, permanent release signing, GitHub Releases, and `updates` manifest publishing.

## 🧩 Extension Ecosystem (`melune-ext/v1`)

MELUNE core contains zero built-in check-in scripts, auto-team bots, or external audio scrapers. Optional community extensions run strictly inside the original **`melune-ext/v1`** sandbox:

- **Curated Official Registry**: [`xhd2005/melune-plugins`](https://github.com/xhd2005/melune-plugins) ships 10 curated extensions (*Daily Check-in, Auto Team, Smart Unblock v1.3.0, Playlist Import v2.0.1, Local Music v2.3.1 [SAF folder picker + MediaStore scan], Sleep Timer, Lyric Cleaner, Cover World v3.1.0, Song Download v1.1.0 [streaming MP3 ID3v2.3 / FLAC Vorbis tagging], Karaoke Vocal Removal v2.0.0 [real-time 2048-pt STFT DSP + on-device ONNX Runtime UVR MDX-Net AI]*) — with unified page/sheet presentation, on-demand Library capsules, lazy fetching, independent OTA hot updates outside App releases, and zero auto-installation.
- **Consumer / Developer Modes & Hardened Sandbox**: Default Consumer Mode hides technical clutter and lets you pin live capsules to Home; Developer Mode unlocks custom registries, Safe Mode, 20-entry sandbox logs, and permission audits. Enforces UTF-8 SHA-256 checksums, zero raw token exposure, `ext.data.<id>:*` isolated KV storage, and declarative Liquid Glass UI (zero `v-html`).
- **Specs & Roadmap**: See 👉 **[`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md)** and **[`docs/ROADMAP.md`](docs/ROADMAP.md)** (Pad adaptation, pluggable local scan/download & headless multi-source plan).

## 🛠️ Tech Stack

- **Mobile Runtime**: [Capacitor](https://capacitorjs.com/) 7.6
- **Frontend**: [Vue 3.5](https://vuejs.org/) + [TypeScript 5.8](https://www.typescriptlang.org/)
- **Build Tool**: [Vite](https://vite.dev/) 6 (with custom legacy WebView CSS compatibility plugin)
- **State Management**: [Pinia](https://pinia.vuejs.org/) 3 + Native SQLite KV persistence
- **CSS**: [Tailwind CSS](https://tailwindcss.com/) v4.1
- **Routing**: [Vue Router](https://router.vuejs.org/) 4
- **Package Manager**: [pnpm](https://pnpm.io/) 9+
- **Native Audio Engine**: [Android Jetpack Media3](https://github.com/androidx/media) 1.5.1 (`ExoPlayer` + `MediaSessionService` + `SimpleCache`)
- **Native Network & System**: [Kotlin](https://kotlinlang.org/) + [OkHttp](https://square.github.io/okhttp/) 4.12 + `kotlinx.coroutines` 1.9 + Android AppWidget
- **Protocol Engine**: [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) (`server` submodule, direct on-device execution)
- **Testing**: [Vitest](https://vitest.dev/) 3 (195 frontend tests) + JUnit 4 (Android native unit tests)

## 🚀 Quick Start

### Prerequisites

- [Node.js](https://nodejs.org/) 22+
- [pnpm](https://pnpm.io/) 9+
- [JDK 21](https://adoptium.net/) (Temurin recommended; Android build targets `JavaVersion.VERSION_21`)
- Android SDK 35 (`platforms;android-35`, `build-tools;35.0.0`)

Ensure `JAVA_HOME` and `ANDROID_HOME` (or `ANDROID_SDK_ROOT`) are set in your shell:

**macOS / Linux (Bash):**

```bash
export JAVA_HOME="/path/to/jdk-21"
export ANDROID_HOME="$HOME/Android/Sdk"
```

**Windows (PowerShell):**

```powershell
$env:JAVA_HOME = "C:\Android\jdk-21"
$env:ANDROID_HOME = "C:\Android\Sdk"
$env:ANDROID_SDK_ROOT = "C:\Android\Sdk"
```

### Local Development

1. **Clone the repository (including the `server` submodule)**

   ```bash
   git clone https://github.com/xhd2005/puretone.git
   cd puretone
   git submodule update --init --recursive
   ```

2. **Install dependencies**

   ```bash
   pnpm install
   ```

3. **Run dev server, typecheck, and full unit test suite**

   ```bash
   pnpm dev
   pnpm typecheck
   pnpm test
   ```

4. **Native Kotlin Modules Overview**

   All Android native modules live under `android/app/src/main/java/com/xhd2005/puretone/`:

   | Module | Responsibility |
   | --- | --- |
   | `player/EchoPlaybackService.kt` | Media3 `ExoPlayer` foreground service, per-track HTTP headers, 2-track lookahead queue, preload error isolation, 60s trial & premature EOF guard, `DynamicLruCacheEvictor` (2 GB default), cosine track fade, subtractive EQ, loudness leveling, and Live Updates |
   | `plugins/EchoPlayerPlugin.kt` | Capacitor playback bridge (`load` with `startPositionMs`, `syncUpcomingTracks`, `playbackRecovery` events, and per-track/global audio cache controls) |
   | `plugins/EchoHttpPlugin.kt` | Zero-CORS native HTTP client powered by OkHttp 4.12 (preserves multi-cookie headers and binary streams) |
   | `plugins/EchoSystemPlugin.kt` | SQLite KV store, multi-mirror SHA-256 verified APK updater & installer, edge-to-edge safe insets, haptics, and gallery export / native share |
   | `ui/FluidTransitionCurtainView.kt` | Synchronous native `DecorView` fluid cover curtain that masks async WebView resize for zero-flash portrait/landscape transitions |
   | `overlay/DesktopLyricsOverlayManager.kt` | Native `TYPE_APPLICATION_OVERLAY` floating desktop lyrics (foreground auto-hide, 5s preview, dual-line/translation, 4 color themes, drag memory & touch-through lock with notification unlock) |
   | `plugins/AudioTagWriter.kt` | Streaming 64 KB MP3 ID3v2.3 / FLAC Vorbis metadata, cover art & synced-lyric tag writer (zero OOM, powers `melune-song-download`) |
   | `widget/PureToneWidgetProvider.kt` | 4×2 dynamic album-colored home screen playback widget with heart synchronization |

5. **Build web bundle, sync Android, and run native tests & debug APK build**

   ```bash
   pnpm build
   npx cap sync android
   cd android
   ./gradlew :app:testDebugUnitTest :app:assembleDebug
   ```

   **Troubleshooting:**
   - **Empty `server/` directory**: Run `git submodule update --init --recursive` from the repo root to populate `KuGouMusicApi`.
   - **Gradle JVM version mismatch**: Verify `JAVA_HOME` points to JDK 21 (`java -version` outputs 21.x).
   - **Local signed Release builds**: Provide `storeFile`, `storePassword`, `keyAlias`, and `keyPassword` in `android/keystore.properties`. Without it, Debug APKs still build using an ephemeral debug key (cannot overwrite-install over official Release APKs).
   - **Applying web changes to Android**: Re-run `pnpm build && npx cap sync android` before rebuilding the APK.

## 🏗️ Build & Release

Automated builds run via GitHub Actions ([android-build.yml](.github/workflows/android-build.yml)). Pushes to `main` and manual `workflow_dispatch` triggers execute typechecking, all 195 frontend unit tests, Android native unit tests, and upload CI APK artifacts. Pushing a `v*` tag automatically distinguishes Stable vs. Pre-release (`v*-beta*` / `v*-rc*`), signs the Release APK with the permanent keystore, verifies its certificate fingerprint, independently maintains `latest.json` and `beta.json`, publishes the GitHub Release, and purges the `updates` branch + jsDelivr CDN cache.

**Manual Release Build:**

```bash
pnpm typecheck && pnpm test && pnpm build
npx cap sync android
cd android && ./gradlew :app:testDebugUnitTest :app:assembleRelease --no-daemon
```

## 📦 Build Artifacts

- **Release APK**: `MELUNE-vX.Y.Z-release.apk` (GitHub Releases & CI artifact `MELUNE-Release-APK`)
- **Debug APK**: `app-debug.apk` (CI artifact `MELUNE-Debug-APK`)
- **Update Manifest**: `latest.json` (published to GitHub Releases & the `updates` branch with version metadata, byte size, and APK SHA-256 digest)

### 🔐 Permanent Signing & Lossless Upgrades

MELUNE permanently preserves its package ID (`com.xhd2005.puretone`) and 50-year release certificate (SHA-256: `89c6ca074542578f6faf341ad1a8f57cbac72f1c89e954fbd3f15756d203a723`). Any earlier MELUNE / PureTone build can overwrite-upgrade directly with 100% preservation of login sessions, snapshots, stats, EQ, and audio caches.

## 💬 Feedback & Author

- **Official Website**: [melune.eu.cc](https://melune.eu.cc/)
- **Issues & Feature Requests**: [GitHub Issues](https://github.com/xhd2005/puretone/issues)
- **Releases & Changelogs**: [GitHub Releases](https://github.com/xhd2005/puretone/releases/latest)
- **Author**: Hayden Xue ([@xhd2005](https://github.com/xhd2005))

## 🙏 Acknowledgements

Deep thanks to the open-source projects, maintainers, and testers that make MELUNE possible (full license details in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)):

- [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) - Client-side KuGou Concept API protocol & signing reference
- [Android Jetpack Media3](https://github.com/androidx/media) - Native ExoPlayer, MediaSessionService, and SimpleCache media foundation
- [Capacitor](https://github.com/ionic-team/capacitor) - Modern Web-to-Native runtime and Kotlin plugin bridge
- [OkHttp](https://github.com/square/okhttp) - Zero-CORS native HTTP client and streaming/download engine
- [Kotlin](https://github.com/JetBrains/kotlin) & [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) - Android native services and structured concurrency
- [AndroidX](https://github.com/androidx/androidx) & [Google Guava](https://github.com/google/guava) - Platform compatibility, SplashScreen, and MediaSession async primitives
- [Vue 3](https://github.com/vuejs/core), [Vue Router](https://github.com/vuejs/router) & [Pinia](https://github.com/vuejs/pinia) - Reactive UI, routing, and state management ecosystem
- [Tailwind CSS](https://github.com/tailwindlabs/tailwindcss) & [TypeScript](https://github.com/microsoft/TypeScript) - Utility Liquid Glass design system and static type safety
- [Vite](https://github.com/vitejs/vite) & [Vitest](https://github.com/vitest-dev/vitest) - Production bundler, build-time CSS compatibility gates, and automated regression tests
- [Iconify](https://github.com/iconify/iconify) & [Tabler Icons](https://github.com/tabler/tabler-icons) - Crisp, tree-shaken stroke iconography
- [LRCLIB](https://github.com/tranxuanthang/lrclib) - Open community synced-lyrics fallback database
- [pako](https://github.com/nodeca/pako), [crypto-js](https://github.com/brix/crypto-js), [node-forge](https://github.com/digitalbazaar/forge), [node-qrcode](https://github.com/soldair/node-qrcode), [big-integer](https://github.com/peterolson/BigInteger.js) & [Axios](https://github.com/axios/axios) - KRC decompression, cryptography, QR generation, and HTTP adapter primitives
- [GitHub Actions](https://github.com/features/actions), [jsDelivr](https://github.com/jsdelivr/jsdelivr) & open-source mirror networks - Automated signed releases and multi-mirror manifest/APK delivery
- Real-device community testers on **Android 11 / ColorOS 11.1**, **vivo OriginOS**, and **Xiaomi HyperOS**

## 💡 Inspiration

MELUNE's design, ergonomics, and documentation draw inspiration from:

- [EchoMusic](https://github.com/hoowhoami/EchoMusic) - A minimalist, refined, feature-rich cross-platform third-party music player
- [UnblockNeteaseMusic](https://github.com/UnblockNeteaseMusic/server) - Multi-source concurrent candidate scoring and fallback matching concepts
- [SPlayer](https://github.com/imsyy/SPlayer) - A clean, minimalist open-source music player
- [MoeKoeMusic](https://github.com/MoeKoeMusic/MoeKoeMusic) - A clean, aesthetic open-source KuGou third-party client

## 📄 Disclaimer

MELUNE is a pure on-device third-party music client built atop public APIs strictly for personal study and technical research. The 8 clauses below match the in-app `ComplianceDisclaimerModal`:

1. **Educational & Strictly Non-Commercial Purpose**: Open-sourced free of charge by Hayden Xue (@xhd2005) under GNU GPL-3.0 solely for studying mobile audio architecture, Jetpack Media3, and Liquid Glass UI engineering. Permanently free and ad-free with zero monetization.
2. **Strict Prohibition on Resale & Paid Distribution**: Selling, reselling, repackaging, gating behind paid memberships, or commercially exploiting MELUNE APKs, source code, modded builds, plugin registries, or tutorials is strictly prohibited. Official builds are released free on GitHub only; any paid channel is unauthorized fraud.
3. **Pure On-Device Client & Zero Content Hosting**: Runs exclusively on your device. The author operates no relay or media servers and never stores, uploads, distributes, or provides copyrighted audio, lyrics, or artwork; all requests originate directly from your device.
4. **Intellectual Property & Support Official Platforms**: All audio streams, lyrics, artwork, comments, and platform entitlements belong to their respective music platforms, record labels, and copyright holders. Please support official services and delete evaluation files within 24 hours.
5. **Extension Ecosystem (`melune-ext/v1`) Independence & Liability**: Core remains pure with zero built-in unblocker, downloader, or scraper scripts. Extensions execute strictly inside the `melune-ext/v1` sandbox solely after manual installation and opt-in; users and respective plugin authors bear sole responsibility for any account, copyright, or compliance risks arising from official sample or community plugins.
6. **Privacy & Local Data Boundary**: Zero telemetry, analytics, or credential collection. Sessions are encrypted via Android Keystore inside the app sandbox, and JSON backups exclude all cookies and tokens.
7. **GNU GPL-3.0 & "AS-IS" Limitation of Liability**: Provided "AS-IS" without warranties of any kind. To the maximum extent permitted by law, the author and contributors are not liable for any direct, indirect, incidental, or consequential damages arising from the app or any extensions.
8. **Copyright Takedown & 24-Hour Response Channel**: If any rights holder believes this project infringes legitimate rights, please submit proof of ownership via [GitHub Issues](https://github.com/xhd2005/puretone/issues) and we will remove the material within **24 hours**.

**This project does not accept any commercial partnerships, advertisements, or donations.**

## ⚖️ License

Released under the [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html). See [LICENSE](LICENSE) for the full license text.

Third-party dependencies and license notices are documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
