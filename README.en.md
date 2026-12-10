# MELUNE · 弥音

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/hero-banner.webp" width="100%" alt="MELUNE v2.8 Windows PC × Android Phone × Tablet Hero Banner">
  </a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong> · <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <strong>MELUNE (弥音)</strong> — A minimalist, refined, ad-free, pure on-device <strong>open-source third-party KuGou music client</strong> for <strong>Android phones / tablets</strong> &amp; <strong>Windows PC Desktop</strong> (shared Vue core, independent native audio engines). <em>Music fades in time, yet echoes linger on.</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>Official Website (melune.eu.cc)</strong></a> ·
  📱 <a href="https://github.com/HaydenXue/puretone/releases/latest"><strong>Download Android (APK)</strong></a> ·
  💻 <a href="https://github.com/HaydenXue/puretone/releases"><strong>Download Windows PC (~5 MB)</strong></a> ·
  🧩 <a href="https://github.com/HaydenXue/melune-plugins">Official Plugins Registry</a> ·
  💬 <a href="https://github.com/HaydenXue/puretone/discussions">Discussions</a> ·
  🐛 <a href="https://github.com/HaydenXue/puretone/issues">Issues &amp; Feedback</a>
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

## ⚡ Why MELUNE?

| Aspect | MELUNE (Tauri v2 + Rust / Media3) | Typical Electron Music Clients |
| --- | --- | --- |
| **Windows Installer Size** | **~5 MB** (System WebView2 + Native Rust Audio Engine) | 120 – 260 MB (Bundled Chromium + Node.js) |
| **Native Audio Engine** | Pure Rust **Dual-Deck Gapless Mixer** · Symphonia + `cpal` + Native DSD64–256 + 10-Band EQ + FFT Convolver + ITU-R BS.1770 Loudness | HTML `<audio>` or JS WebAudio |
| **Weak-Network & Bluetooth** | **4.0s Ring Buffer + 2.2s Re-buffer Hysteresis + HTTP Range Resume**; Automatic BT A2DP routing (avoids HFP mono) | Frequent stutter; requires restart on BT switch |
| **Zero-Backend Continuity** | **3-Device Symmetric MELUNE Connect 2.0** (Phone ↔ Tablet ↔ PC remote, Push-Next, Exclusive Playback, Continue-Playing Capsule, **Lossless LAN Music NAS**) | Requires cloud backend or unsupported |
| **Design Language** | **Apple HIG 16px Concentric Radii + 5-Layer Liquid Glass** + Custom Liquid Glass Tray Console + Zero-Gutter Overlay Scrollbars | Generic web wrapper |
| **Privacy & Ecosystem** | **`melune-ext/v1` Sandboxed Plugins** · Hardware Keystore Encryption · Zero Relay Server · Free & GPLv3 | Closed-source / ads |

---

## 🖼️ Cross-Platform Screenshots

### Windows PC Desktop (Tauri v2 · Apple HIG Liquid Glass)

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-dark.webp" alt="PC Desktop OLED Dark 3-Column Liquid Glass Home" /><br />
      <sub><strong>OLED Dark 3-Column Home · 16px Floating Frosted Dock &amp; Zero-Gutter Scroll</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-light.webp" alt="PC Desktop Light Air Glass Home" /><br />
      <sub><strong>Light Air Glass Home · Live Decoded Audio Spec Badge &amp; 120Hz Lyrics Rail</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-vinyl.webp" alt="PC Immersive Spinning Vinyl Turntable Stage" /><br />
      <sub><strong>Immersive Vinyl Turntable Stage · Animated Tonearm, ±0.5s Lyric Offset &amp; Climax Jump</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop-connect.webp" alt="PC MELUNE Connect 2.0 Continuity Workbench" /><br />
      <sub><strong>MELUNE Connect 2.0 · Remote Queue Control, Wireless FLAC/DSD Transfer &amp; Lossless NAS</strong></sub>
    </td>
  </tr>
</table>

### Android Phone Core Experience

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/home-light.webp" alt="Liquid Glass Light Home" /><br />
      <sub><strong>Crystal Glass Light Home</strong></sub>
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
      <img src="docs/screenshots/mobile-connect.webp" alt="MELUNE Connect 2.0 AirPlay Remote Drawer" /><br />
      <sub><strong>Connect 2.0 Remote Drawer</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/audio-workbench.webp" alt="4-Tab Audio & Spatial Workbench" /><br />
      <sub><strong>4-Tab Audio Workbench</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/fm-light.webp" alt="Pastel Vinyl Personal FM" /><br />
      <sub><strong>Pastel Vinyl Personal FM</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/stats-7d.webp" alt="Replay Profile & Listening Insights" /><br />
      <sub><strong>Replay Profile &amp; Insights</strong></sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/plugins-hub.webp" alt="melune-ext/v1 Extension Store" /><br />
      <sub><strong>Sandboxed Extension Store</strong></sub>
    </td>
  </tr>
</table>

### Tablet Adaptation & Landscape Stages

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/tablet-nowplaying.webp" alt="Tablet Split-Stage Now Playing" /><br />
      <sub><strong>Tablet Dual-Column Stage · Left Deck + Right 120Hz Lyrics / Queue</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/tablet-home.webp" alt="Tablet Liquid Glass Sidebar Home" /><br />
      <sub><strong>Tablet Liquid Glass Sidebar · Multi-Column Responsive Home</strong></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-vinyl.webp" alt="Landscape Studio Lyrics" /><br />
      <sub><strong>Landscape Studio · 120Hz Bilingual Lyrics &amp; Zero-Flash Fluid Curtain</strong></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/landscape-coverflow.webp" alt="Landscape 3D Cover Flow" /><br />
      <sub><strong>Landscape 3D Cover Flow · 2-Layer GPU Zero-Flicker Physics</strong></sub>
    </td>
  </tr>
</table>

<p align="center">
  <sub>Explore more themes and interactive previews on the <a href="https://melune.eu.cc/">MELUNE Official Website (melune.eu.cc)</a>.</sub>
</p>

## ✨ Core Features

### 💻 Windows PC Desktop (`v2.8` · Tauri v2 + Pure-Rust Dual-Deck Engine)
- **Pure-Rust Dual-Deck Gapless Audio Engine (~5 MB Installer)**: Powered by `Symphonia` + native **DSD64–256 decoding** + `cpal` direct audio output + 10-band 32-bit EQ + FFT spatial convolver + ITU-R BS.1770 loudness leveling, backed by a **4.0s weak-network ring buffer with 2.2s rebuffer hysteresis & HTTP Range resume** plus automatic Bluetooth A2DP hot-plug routing.
- **Apple HIG Liquid Glass 3-Column & Immersive Vinyl Stage**: Unified 16px concentric radii, real decoded spec badge (`FLAC · 96k/24b` / `DSD128`) with unified Audio/EQ/Output popover, zero-gutter scrollbars, **Studio / Centered / Spinning Vinyl Turntable Stage (animated tonearm)**, single-track `±0.5s` lyric offset tuner, hover timestamp seek pills, custom Liquid Glass tray console, and an expandable MiniPlayer with dual-line lyrics & Up-Next queue.
- **Power-User Playlist & Table Workbench**: Persistent column header sorting, **multi-select floating batch action dock** (Select All / Invert / Play Next / Batch Add to Playlist / Batch Download / Push to Device / Batch Remove), **one-click playlist duplicate scanner & cleaner**, `Ctrl+K` Spotlight palette, drag-to-playlist, and 2,000+ track virtualized tables.
- **3-Device Symmetric MELUNE Connect 2.0 & Lossless Music NAS**: Zero-backend LAN sync across Phone, Tablet & PC with same-account HMAC auto-pairing, live remote Up-Next queue control, **one-click wireless FLAC/DSD track transfer to Android**, smart Continue-Playing capsules (even within 15 min of pausing), Exclusive Playback, and direct lossless NAS streaming.

### 📱 Android Phone & Tablet (Capacitor 7 + Jetpack Media3)

- **Open-Source Third-Party KuGou Client · 100% Pure On-Device**: Natively compatible with the KuGou Concept catalog, cloud playlists, and multi-account ecosystem. All protocol requests and storage stay strictly on your device with zero developer relay servers, zero cloud credential hosting, and permanently zero ads.
- **Light/Dark Pastel Glass Editorial Visual System**: Built around iOS 26 Liquid Glass styling with adaptive Light / Dark / System theming (guarded by an automated `.dark` root visibility check). Five flagship views — Profile Stats, Recent Plays, Personal FM, Daily Mix, and New Songs — adopt harmonious pastel frosted glass in Light Mode and atmospheric night gradients in Dark Mode, paired with dynamic album fluid palettes, damped MiniPlayer swipe-to-skip, and Simplified Chinese / Traditional Chinese / English localization.
- **Complete Android Tablet & Foldable Adaptation**: Powered by native `TabletOrientationPolicy`, phones (`sw < 600dp`) remain safely locked to portrait while tablets and unfolded foldables (`sw >= 600dp`) automatically unlock free rotation. Features a Liquid Glass left navigation sidebar, centered max-width bottom sheets, multi-column responsive grids, and an Apple Music-inspired dual-column landscape Now Playing split stage (left cover & controls, right persistent 120Hz lyrics/queue switcher).
- **4-Tab Audio & Spatial Convolver Workbench**:
  - **Honest Quality Strip**: Verifies real delivered audio formats across Standard / High / Lossless FLAC / True Hi-Res with zero fake badges.
  - **7 Built-In KuGou Cloud Song Effects**: Includes *Accompaniment / Vocals / Piano / Bone Flute / Ukulele / Suona / DJ* — Accompaniment and Vocals share dual-track cloud MKV streams for zero-buffer instant toggling that persists across tracks.
  - **Native Spatial Convolver (`ConvolverDsp`)**: Supports Artist presets, a 54-Brand Headphone Plaza, 1200+ Creator Market impulse profiles, and local `.irs` / `.wav` impulse response imports.
  - **Loudness, Transitions & 10-Band Precision EQ**: Powered by custom 32-bit Float `PureToneDspAudioProcessor` with cosine track fade (`1.5s / 3s / 5s`), 512-point frequency-response anti-clipping headroom, dry-sidechain pumping protection, and automatic late-night ear-care bypass.
- **Zero-Flicker Sheet Architecture & Legacy WebView Compatibility**: All bottom sheets use a fixed-height Direct-DOM downward-dismiss architecture that eliminates layout thrashing and dismiss snap-back flicker across Audio Effects, Comments, and Account sheets (enforced by automated CI guardrails). A custom Vite CSS downlevel plugin strips Tailwind v4 `in oklab` gradients and unwraps modern syntax for flawless rendering on Android 10–11 / Chromium 80+ devices.
- **Weak-Network Resilience, Trial Guard & Doze Protection**: Jetpack Media3 native 2-track lookahead queue with per-track isolated HTTP headers, full-pipeline 30s/60s trial snippet & premature EOF detection with exact-timestamp in-place recovery, OkHttp/JS/Service timeout watchdogs, automatic reconnect hydration, and screen-off Doze continuous playback protection.
- **Music Discovery & Upgraded Personal FM**: Daily Mix, 55 official real-time Charts, New Songs Express, 4-tab global search (tracks / artists / albums / playlists), plus redesigned **Personal FM** (Heart / Niche / Quick-Browse 3-mode vinyl roam + Taste / Style / Explore tuning + 44 official mood & genre radio stations with lookahead replenishment).
- **120Hz Hardware Canvas Lyrics & Poster Studio**: 3-tier fallback engine (*KuGou KRC + Translation → NetEase Bilingual LRC → LRCLIB*) rendered on a single hardware 2D `<canvas>` with zero DOM flicker — featuring *Word Sweep* and *Clean Line* modes, 120Hz spring scrolling, per-track sync offsets, scrub-bar chorus jump markers, and a 5-template 1080p Lyric Poster Studio.
- **Native Kotlin Floating Desktop Lyrics**: Zero-WebView `TYPE_APPLICATION_OVERLAY` engineered with Android 11–17 `WindowContext` mounting and an in-service native timeline driver that keeps scrolling cleanly in background. Offers Liquid Glass & Minimal dual themes, optional *Show Inside App* toggle, dual-line/translation display, 3 font sizes, 4 color palettes, vertical drag memory, and touch-through lock with one-tap notification unlock.
- **0ms Cloud Playlist Snapshots & Live-Adjustable Audio Cache**: 0ms optimistic playlist creation, 25s anti-stale replication guards, and `totalVer`-verified SQLite snapshots for instant opens of 1,000+ track libraries; `DynamicLruCacheEvictor` + Media3 `SimpleCache` supports `500 MB / 1 GB / 2 GB (Default) / 4 GB / Unlimited` hot limits (trial clips never persisted) with automatic offline/airplane-mode local playback.
- **5-Button Media Controls, Comments & Home Widget**: Consistent single-tap Previous track skip backed by a native 15-track history stack; 5-button system & lock-screen media controls (dynamic Play Mode + Prev + Play/Pause + Next + Heart) with Android 16/17 Live Updates synced lyrics, paired with a 4×2 dynamic album-colored home widget; Comments support Featured / Top / Latest / Hotword tabs, deduplicated replies, 100+ native emojis, likes, and signed-in replies.
- **Multi-Account Encryption, Replay Insights & Dual-Channel Updates**: Android Keystore AES-256-GCM hardware-encrypted session vault, multi-account switcher, Replay-style local listening insights Bento charts, token-free JSON backup/restore, and switchable **Stable (`latest.json`)** vs. **Beta (`beta.json`)** OTA updates with multi-mirror failover and mandatory APK SHA-256 verification.

## 🧩 Extension Ecosystem (`melune-ext/v1`)

MELUNE core stays minimal and compliant with zero built-in check-in scripts, auto-team bots, or external scrapers. Optional modular features live inside the original **`melune-ext/v1`** sandbox under the principle *"100% Native MELUNE Liquid Glass UI · Plugin-First Modularity"*:

- **Curated Official Registry (Dual-Registry Platform Split)**: [`HaydenXue/melune-plugins`](https://github.com/HaydenXue/melune-plugins) maintains two conflict-free registries in one repository — Android fetches `melune-registry.json` (9 official extensions), while **PC Desktop fetches `melune-desktop-registry.json`** (4 curated cross-platform extensions — *Smart Unblock*, *Lyric Cleaner*, *Daily Check-in*, *Auto Team* — since local music and concurrent downloads are built natively in Rust on PC); zero cold-start requests, lazy on-demand sync, zero auto-installation, and independent OTA hot updates:
  - **Audio Match v2.0.1**: Persistent floating song-recognition orb (single-tap recognize / double-tap return to app / long-press safety close).
  - **Cover World v3.1.0**: Portrait spherical honeycomb artist wall + 3 switchable Landscape Stages (*Centered Studio Lyrics*, *2D Folia Mosaic*, *Zero-Flicker 2-Layer GPU 3D Cover Flow*).
  - **Local Music v2.5.0**: Lossless offline scanner, embedded artwork reader, SAF folder picker, and full-pipeline call/voice-recorder exclusion filters for major Android OEMs.
  - **Playlist Import v2.0.1**: 3-step external playlist migration with 1,000+ track preview and batch import.
  - **Song Download v1.1.0**: Streaming 64 KB MP3 ID3v2.3 / FLAC Vorbis metadata, cover art & synced-lyric tag writer (zero large-file OOM).
  - **Smart Unblock v1.3.0** · **Lyric Cleaner v1.2.0** · **Daily Check-in v1.2.0** · **Auto Team v1.2.0**.
- **Consumer / Developer Modes & Hardened Sandbox**: Consumer Mode hides technical clutter and lets you pin live capsules to Home; Developer Mode unlocks custom registries, Safe Mode, 20-entry sandbox logs, and permission audits. Enforces UTF-8 SHA-256 checksums, zero plaintext token exposure, `ext.data.<id>:*` isolated KV storage, and declarative Liquid Glass UI (zero `v-html`).
- **Specs & Roadmap**: See 👉 **[`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md)** and **[`docs/ROADMAP.md`](docs/ROADMAP.md)**.

## 🛠️ Tech Stack

- **Desktop Runtime & Native Engine**: [Tauri v2](https://v2.tauri.app/) + [Rust](https://www.rust-lang.org/) (`Symphonia` 0.5 decoder + `cpal` 0.15 output + `lofty` 0.22 tags/covers + `souvlaki` SMTC + `rusqlite` encrypted KV + `keyring` OS keychain)
- **Mobile Runtime & Native Engine**: [Capacitor](https://capacitorjs.com/) 7.6 + [Kotlin](https://kotlinlang.org/) + [Android Jetpack Media3](https://github.com/androidx/media) 1.5.1 (`ExoPlayer` + `MediaSessionService` + `SimpleCache` + custom 32-bit DSP & Spatial Convolver pipeline) + [OkHttp](https://square.github.io/okhttp/) 4.12
- **Shared Frontend**: [Vue 3.5](https://vuejs.org/) + [TypeScript 5.8](https://www.typescriptlang.org/) + [Pinia](https://pinia.vuejs.org/) 3 + [Vue Router](https://router.vuejs.org/) 4 + [Tailwind CSS](https://tailwindcss.com/) v4.1 + [Vite](https://vite.dev/) 6
- **Package Manager**: [pnpm](https://pnpm.io/) 9+
- **Protocol Engine**: [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) (`server` submodule, direct on-device execution)
- **Testing**: [Vitest](https://vitest.dev/) 3 (355 frontend & desktop unit tests across 61 suites) + Rust `cargo test` (14 native desktop engine tests) + JUnit 4 (Android native unit tests)

## 🚀 Quick Start

### Prerequisites

- [Node.js](https://nodejs.org/) 22+ & [pnpm](https://pnpm.io/) 9+
- **For Windows PC Desktop**: [Rust](https://rustup.rs/) (`stable` toolchain) + built-in Microsoft Edge WebView2 Runtime
- **For Android Phone/Tablet**: [JDK 21](https://adoptium.net/) (Temurin recommended) + Android SDK 35 (`platforms;android-35`, `build-tools;35.0.0`)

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
   git clone https://github.com/HaydenXue/puretone.git
   cd puretone
   git submodule update --init --recursive
   ```

2. **Install dependencies**

   ```bash
   pnpm install
   ```

3. **Run dev server, typecheck, and full unit test suite (including PC preview `?desktop=1`)**

   ```bash
   pnpm dev          # Open http://localhost:5173/?desktop=1 to preview Desktop UI in browser
   pnpm typecheck
   pnpm test
   ```

4. **Windows PC Desktop Development, Rust Tests & One-Command Local Packaging**

   Desktop native Rust code lives under `src-tauri/src/` (`audio/{mod,decoder,dsp,cache,smtc}.rs`, `http.rs`, `storage.rs`, `local_media.rs`, `lib.rs`):

   ```powershell
   # Run pure-Rust audio, cache & encrypted storage unit tests
   cargo test --manifest-path src-tauri/Cargo.toml

   # Launch Desktop Tauri dev window
   pnpm desktop:dev

   # Build Windows x64 NSIS Setup installer & Portable package locally
   pnpm desktop:package
   ```

5. **Native Kotlin Modules Overview**

   All Android native modules live under `android/app/src/main/java/com/HaydenXue/puretone/`:

   | Module | Responsibility |
   | --- | --- |
   | `player/EchoPlaybackService.kt` | Media3 `ExoPlayer` foreground service, per-track HTTP headers, 2-track lookahead queue, preload error isolation, 60s trial & premature EOF guard, `DynamicLruCacheEvictor` (2 GB default), cosine track fade, Doze auto-next watchdog, and Live Updates |
   | `player/PureToneDspAudioProcessor.kt` | Custom 32-bit Float DSP audio processor (10-band EQ, 512-point anti-clipping headroom, dry-sidechain loudness leveling, and night-mode bypass) |
   | `player/ConvolverDsp.kt` / `SpatialEffectRepository.kt` | Native spatial convolver DSP engine and impulse response repository (Artist / Headphone / Creator presets + local `.irs`/`.wav` import) |
   | `plugins/TabletOrientationPolicy.kt` | Unified orientation policy locking phones (`sw < 600dp`) to portrait while unlocking free rotation on tablets and unfolded foldables (`sw >= 600dp`) |
   | `plugins/EchoPlayerPlugin.kt` | Capacitor playback bridge (`load` with `startPositionMs`, cloud MKV dual-track switching, `syncUpcomingTracks`, `playbackRecovery`, and cache controls) |
   | `plugins/EchoHttpPlugin.kt` | Zero-CORS native HTTP client powered by OkHttp 4.12 (preserves multi-cookie headers, timeout watchdogs, and binary streams) |
   | `plugins/EchoSystemPlugin.kt` | SQLite KV store, multi-mirror SHA-256 verified APK updater & installer, local audio scanner with OEM recording filters, safe insets, and share/export |
   | `audio/AudioMatchForegroundService.kt` / `AudioMatchOrbManager.kt` | Persistent foreground audio-recognition service and floating desktop orb interaction manager |
   | `ui/FluidTransitionCurtainView.kt` | Synchronous native `DecorView` fluid cover curtain that masks async WebView resize for zero-flash portrait/landscape transitions |
   | `overlay/DesktopLyricsOverlayManager.kt` | Native `TYPE_APPLICATION_OVERLAY` floating desktop lyrics (foreground auto-hide, dual themes, dual-line/translation, 4 palettes, drag memory & touch-through lock) |
   | `plugins/AudioTagWriter.kt` | Streaming 64 KB MP3 ID3v2.3 / FLAC Vorbis metadata, cover art & synced-lyric tag writer (zero OOM, powers `melune-song-download`) |
   | `widget/PureToneWidgetProvider.kt` | 4×2 dynamic album-colored home screen playback widget with heart synchronization |

6. **Build web bundle, sync Android, and run native tests & debug APK build**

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

## 🏗️ Build & Release (Physically Isolated Dual-Platform Pipelines)

Both platforms share one Monorepo while building and shipping via strictly isolated GitHub Actions pipelines:

- **Windows PC Desktop ([desktop-build.yml](.github/workflows/desktop-build.yml))**: Pushing a `desktop-v*` tag (e.g. Stable `desktop-v2.7.4` or Beta `desktop-v2.7.4-beta.x`) executes all frontend & Rust tests on `windows-latest`, builds the NSIS installer & Portable ZIP with `SHA256SUMS.txt`, creates an independent GitHub Release (`make_latest: false` so Android's `/releases/latest` APK link stays protected), and publishes only `desktop-latest.json` / `desktop-beta.json` to the `updates` branch + jsDelivr CDN.
- **Android Phone & Tablet ([android-build.yml](.github/workflows/android-build.yml))**: Pushes to `main` verify all 355 frontend unit tests (61 suites) and Android native unit tests; pushing a `v*` tag signs the permanent Release APK and maintains only `latest.json` / `beta.json` on the `updates` branch.

**Manual Release Build:**

```bash
# Windows PC Desktop (NSIS Setup + Portable ZIP)
pnpm desktop:package

# Android Signed Release APK
pnpm typecheck && pnpm test && pnpm build
npx cap sync android
cd android && ./gradlew :app:testDebugUnitTest :app:assembleRelease --no-daemon
```

## 📦 Build Artifacts

- **Windows PC Installer**: `MELUNE-vX.Y.Z-x64-setup.exe` (GitHub Releases `desktop-v*` & CI artifact `MELUNE-Desktop-Windows-x64`)
- **Windows PC Portable**: `MELUNE-vX.Y.Z-Windows-x64-Portable.zip` (unzip and launch `MELUNE.exe`)
- **Android Release APK**: `MELUNE-vX.Y.Z-release.apk` (GitHub Releases `v*` & CI artifact `MELUNE-Release-APK`)
- **Isolated Update Manifests**: Android `latest.json` / `beta.json`; Desktop `desktop-latest.json` / `desktop-beta.json` (each with SHA-256 digests and zero cross-platform bleed)

### 🔐 Permanent Signing & Lossless Upgrades

MELUNE permanently preserves its package ID (`com.xhd2005.puretone`) and 50-year release certificate (SHA-256: `89c6ca074542578f6faf341ad1a8f57cbac72f1c89e954fbd3f15756d203a723`). Any earlier MELUNE / PureTone build can overwrite-upgrade directly with 100% preservation of login sessions, snapshots, stats, EQ/convolver presets, and audio caches.

## 💬 Feedback & Author

- **Official Website**: [melune.eu.cc](https://melune.eu.cc/)
- **Issues & Feature Requests**: [GitHub Issues](https://github.com/HaydenXue/puretone/issues)
- **Android Releases**: [GitHub Releases (Latest)](https://github.com/HaydenXue/puretone/releases/latest)
- **Windows PC Release & Changelog**: [desktop-v2.7.4](https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.7.4) · [Desktop Changelog](CHANGELOG-DESKTOP.md)
- **Author**: Hayden Xue ([@HaydenXue](https://github.com/HaydenXue))

## 🙏 Acknowledgements

Deep thanks to the open-source projects, maintainers, and testers that make MELUNE possible (full license details in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)):

- [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) - Client-side KuGou Concept API protocol & signing reference
- [Tauri v2](https://v2.tauri.app/) & [Rust](https://www.rust-lang.org/) ([Symphonia](https://github.com/pdeljanov/Symphonia), [cpal](https://github.com/RustAudio/cpal), [lofty](https://github.com/Serial-ATA/lofty-rs), [souvlaki](https://github.com/Sinono3/souvlaki)) - Lightweight desktop runtime and pure-Rust audio decoding, output, metadata tagging, and SMTC media integration
- [Android Jetpack Media3](https://github.com/androidx/media) - Native ExoPlayer, MediaSessionService, and SimpleCache media foundation
- [Capacitor](https://capacitorjs.com/) - Modern Web-to-Native runtime and Kotlin plugin bridge
- [OkHttp](https://square.github.io/okhttp/) - Zero-CORS native HTTP client and streaming/download engine
- [Kotlin](https://kotlinlang.org/) & [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) - Android native services and structured concurrency
- [AndroidX](https://github.com/androidx/androidx) & [Google Guava](https://github.com/google/guava) - Platform compatibility, SplashScreen, and MediaSession async primitives
- [Vue 3](https://github.com/vuejs/core), [Vue Router](https://github.com/vuejs/router) & [Pinia](https://github.com/vuejs/pinia) - Reactive UI, routing, and state management ecosystem
- [Tailwind CSS](https://github.com/tailwindlabs/tailwindcss) & [TypeScript](https://github.com/microsoft/TypeScript) - Utility Liquid Glass design system and static type safety
- [Vite](https://github.com/vitejs/vite) & [Vitest](https://github.com/vitest-dev/vitest) - Production bundler, build-time CSS compatibility gates, and automated regression tests
- [Iconify](https://github.com/iconify/iconify) & [Tabler Icons](https://github.com/tabler/tabler-icons) - Crisp, tree-shaken stroke iconography
- [LRCLIB](https://github.com/tranxuanthang/lrclib) - Open community synced-lyrics fallback database
- [pako](https://github.com/nodeca/pako), [crypto-js](https://github.com/brix/crypto-js), [node-forge](https://github.com/digitalbazaar/forge), [node-qrcode](https://github.com/soldair/node-qrcode), [big-integer](https://github.com/peterolson/BigInteger.js) & [Axios](https://github.com/axios/axios) - KRC decompression, cryptography, QR generation, and HTTP adapter primitives
- [GitHub Actions](https://github.com/features/actions), [jsDelivr](https://github.com/jsdelivr/jsdelivr) & open-source mirror networks - Automated signed releases and multi-mirror manifest/APK delivery
- Real-device community testers across **Android 11 / ColorOS 11.1**, **vivo OriginOS**, **Xiaomi HyperOS**, and Android tablets

## 💡 Inspiration

MELUNE's design, ergonomics, and documentation draw inspiration from:

- [EchoMusic](https://github.com/hoowhoami/EchoMusic) - A minimalist, refined, feature-rich cross-platform third-party KuGou music client
- [UnblockNeteaseMusic](https://github.com/UnblockNeteaseMusic/server) - Multi-source concurrent candidate scoring and fallback matching concepts
- [SPlayer](https://github.com/imsyy/SPlayer) - A clean, minimalist open-source music player
- [MoeKoeMusic](https://github.com/MoeKoeMusic/MoeKoeMusic) - A clean, aesthetic open-source KuGou third-party client

## 📄 Disclaimer

> **Non-Affiliation Notice**: MELUNE is an independent open-source third-party KuGou music client and has **no affiliation, endorsement, authorization, or partnership with official KuGou Music**. Built atop public APIs strictly for personal study and technical research, the 8 clauses below match the in-app `ComplianceDisclaimerModal`:

1. **Educational & Strictly Non-Commercial Purpose**: Open-sourced free of charge by Hayden Xue (@HaydenXue) under GNU GPL-3.0 solely for studying mobile audio architecture, Jetpack Media3, and Liquid Glass UI engineering. Permanently free and ad-free with zero monetization.
2. **Strict Prohibition on Resale & Paid Distribution**: Selling, reselling, repackaging, gating behind paid memberships, or commercially exploiting MELUNE APKs, source code, modded builds, plugin registries, or tutorials is strictly prohibited. Official builds are released free on GitHub only; any paid channel is unauthorized fraud.
3. **Pure On-Device Client & Zero Content Hosting**: Runs exclusively on your device. The author operates no relay or media servers and never stores, uploads, distributes, or provides copyrighted audio, lyrics, or artwork; all requests originate directly from your device.
4. **Intellectual Property & Support Official Platforms**: All audio streams, lyrics, artwork, comments, and platform entitlements belong to their respective music platforms, record labels, and copyright holders. Please support official services and delete evaluation files within 24 hours.
5. **Extension Ecosystem (`melune-ext/v1`) Independence & Liability**: Core remains pure with zero built-in unblocker, downloader, or scraper scripts. Extensions execute strictly inside the `melune-ext/v1` sandbox solely after manual installation and opt-in; users and respective plugin authors bear sole responsibility for any account, copyright, or compliance risks arising from official sample or community plugins.
6. **Privacy & Local Data Boundary**: Zero telemetry, analytics, or credential collection. Sessions are encrypted via Android Keystore / Windows Credential Manager + AES-256-GCM inside your local device sandbox, and JSON backups exclude all cookies and tokens.
7. **GNU GPL-3.0 & "AS-IS" Limitation of Liability**: Provided "AS-IS" without warranties of any kind. To the maximum extent permitted by law, the author and contributors are not liable for any direct, indirect, incidental, or consequential damages arising from the app or any extensions.
8. **Copyright Takedown & 24-Hour Response Channel**: If any rights holder believes this project infringes legitimate rights, please submit proof of ownership via [GitHub Issues](https://github.com/HaydenXue/puretone/issues) and we will remove the material within **24 hours**.

**This project does not accept any commercial partnerships, advertisements, or donations.**

## 📈 Star History

<a href="https://star-history.com/#HaydenXue/puretone&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=HaydenXue/puretone&type=Date" />
  </picture>
</a>

## ⚖️ License

Released under the [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html). See [LICENSE](LICENSE) for the full license text.

Third-party dependencies and license notices are documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
