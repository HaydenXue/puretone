# MELUNE · 弥音

<p align="center">
  <a href="https://melune.eu.cc/">
    <img src="docs/screenshots/promo/v286-00-hero-wide.webp" width="100%" alt="MELUNE v2.9.0 Seven Screens, One Player (Windows · macOS · iOS / iPadOS · Android Phone / Tablet / Car & Standalone Android TV)" />
  </a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong> · <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <strong>Seven screens, one player.</strong> A minimalist, Liquid Glass open-source music client for <strong>Windows / macOS</strong>, <strong>iOS / iPadOS</strong>, and <strong>Android phones / tablets / car head units / Android TV</strong> (single universal APK). Pure on-device, ad-free, bit-perfect native audio engines &amp; compliant plugin sandbox. <em>Music fades in time, yet echoes linger on.</em>
</p>

<p align="center">
  🌐 <a href="https://melune.eu.cc/"><strong>Website</strong></a> ·
  📱 <a href="https://github.com/HaydenXue/puretone/releases/tag/v2.9.0"><strong>Android (Mobile + Standalone TV APK)</strong></a> ·
  💻 <a href="https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.9.0"><strong>Windows PC</strong></a> ·
  🍎 <a href="https://github.com/HaydenXue/puretone/releases/tag/macos-v2.9.0"><strong>macOS</strong></a> ·
  📲 <a href="https://github.com/HaydenXue/puretone/releases/tag/ios-v2.9.0"><strong>iOS / iPadOS</strong></a> ·
  📖 <a href="docs/IOS_INSTALL_GUIDE.md"><strong>iOS Sideload &amp; macOS Guide</strong></a> ·
  🧩 <a href="https://github.com/HaydenXue/melune-plugins">Plugins Registry</a> ·
  💬 <a href="https://github.com/HaydenXue/puretone/discussions">Discussions</a> ·
  🐛 <a href="https://github.com/HaydenXue/puretone/issues">Issues</a>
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
> ### 🎉 `v2.9.0` Formal 7-Screen Release (GPL-3.0 Open Source · Pure On-Device)
>
> - 📱 **Android Mobile/Tablet/Car (`MELUNE-v2.9.0-release.apk`) & Standalone Pure-DEX Android TV (`MELUNE-v2.9.0-TV.apk`, 32/64-bit)**: [Download `v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/v2.9.0) — Pure GPU Compositor DOM word-by-word lyrics (zero disappearing), dual-channel water-droplet Liquid Glass, 0ms zero-flicker navigation & cold-start Back fix, portrait Chorus Jump / Cover Wall / long-press artwork save, DLNA casting & zero-plugin TV Edition with built-in Connect.
> - 💻 **Windows PC (NSIS / Portable)**: [Download `desktop-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/desktop-v2.9.0) — Dual-channel water-droplet Tahoe floating dock, zero-blur right inspector with persistent 4 tabs, `< 0.5%` background idle CPU, async non-blocking external links & WASAPI Exclusive mode.
> - 🍎 **macOS (Apple Silicon + Intel DMG)**: [Download `macos-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/macos-v2.9.0) — CoreAudio Hog Mode, menu-bar live lyrics, Pure GPU DOM lyrics & `.melune` file association (run `xattr -cr /Applications/MELUNE.app` on first launch if Gatekeeper prompts).
> - 📲 **iOS & iPadOS 15.0+ Universal IPA**: [Download `ios-v2.9.0`](https://github.com/HaydenXue/puretone/releases/tag/ios-v2.9.0) · [📖 Complete Sideloading Guide](docs/IOS_INSTALL_GUIDE.md) · [🌐 One-Tap Install Center](docs/ios-install.html) · **AltStore / SideStore Source**: `https://cdn.jsdelivr.net/gh/HaydenXue/puretone@updates/altstore-source.json`

---

## ⚡ Why MELUNE?

| Aspect | MELUNE (Rust / Swift / Media3) | Typical Electron / Wrapper Clients |
| --- | --- | --- |
| **7-Screen Coverage** | **Windows / macOS** + **iOS / iPadOS** + **Single Universal Android APK** auto-adapting to **Phone / Tablet / Car Cockpit / Android TV** | Fragmented apps, paywalled car/TV modes, splash ads |
| **Bit-Perfect Audio** | **Windows WASAPI Exclusive** · **macOS CoreAudio Hog Mode** · **Android 14+ USB DAC Bit-Perfect** · Native **DSD64–256** · 10-Band 32-bit EQ · FFT Convolver · Live Signal Path | Browser `<audio>` resampling, misleading quality labels |
| **OEM Live Island Lyrics** | Zero-root tiered adaptation for **vivo Atomic Island**, **ColorOS Fluid Cloud**, **HyperOS 4 Super Island**, **Flyme**, **iOS PiP**, and **macOS menu-bar lyrics** with zero seek-bar jitter | Only works on whitelisted apps or causes seek-bar flicker |
| **Listen Together & Creation** | Optional **Listen Together** Liquid Glass rooms (zero UI clutter if uninstalled), **6 curated Lyric Poster templates**, **retro thermal Listening Receipt**, **120Hz Canvas 3D CoverFlow** & **StandBy Vinyl Clock** | Bloated unremovable social tabs, no sharing craft |
| **Zero-Backend Continuity** | **MELUNE Connect 2.0**: Phone ↔ Tablet ↔ PC ↔ TV LAN handoff, Continue-Playing, **Wireless FLAC/DSD & Home NAS streaming** | Requires cloud backend or unsupported |
| **Liquid Glass & Open Source** | **Optical Liquid Glass** · Zero-flicker UI · **8 Official Compliant `melune-ext/v1` Plugins & `.melune` offline bundles** · Hardware encryption · **GPL-3.0 Free Forever, 0 Ads** | Closed-source, flicker-prone, or ad clutter |

---

## 🎨 v2.8.6 Flagship Gallery

<table>
  <tr>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-01-seven-screens.webp" alt="Seven Screens, One Player" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-02-apple-native.webp" alt="Native macOS & iOS / iPadOS" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-03-exclusive-audio.webp" alt="3-Platform Hardware Exclusive Audio" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-04-live-island.webp" alt="OEM Live Island & Lock-Screen Lyrics" /></td>
  </tr>
  <tr>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-05-listen-together.webp" alt="Listen Together Liquid Glass Room" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-06-folia-vinyl.webp" alt="Folia 3.3 120Hz 3D CoverFlow & Vinyl Clock" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-07-poster-receipt.webp" alt="6 Curated Lyric Posters & Thermal Receipt" /></td>
    <td align="center" width="25%"><img src="docs/screenshots/promo/v286-08-sandbox-opensource.webp" alt="MELUNE Connect 2.0, Sandbox & GPL-3.0" /></td>
  </tr>
</table>

<details>
  <summary>📸 Expand Clean v2.8.6 Real UI Screenshots (Desktop · Posters &amp; Receipt · Mobile · Tablet · Car · TV)</summary>
  <br />

  <table>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-light.webp" alt="Desktop Light" /><br /><sub>Desktop Light Liquid Glass</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/desktop-dark.webp" alt="Desktop Dark" /><br /><sub>Desktop OLED Dark</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/v286-lyric-poster.webp" alt="Lyric Poster Workshop" /><br /><sub>6 Curated Lyric Poster Workshop</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/v286-exclusive-audio.webp" alt="Rust Audio Engine" /><br /><sub>Pure Rust Audio Engine &amp; Exclusive Mode</sub></td>
    </tr>
    <tr>
      <td align="center" width="50%"><img src="docs/screenshots/car-dark.webp" alt="Car Cockpit Dark" /><br /><sub>Car Cockpit Night Mode</sub></td>
      <td align="center" width="50%"><img src="docs/screenshots/tv-home.webp" alt="Android TV Home" /><br /><sub>Android TV 10-Foot Cinema Home</sub></td>
    </tr>
  </table>
</details>

---

## ✨ Key Highlights (`v2.8.6`)

- **Windows & macOS Desktop (`Tauri v2 + Rust`)**: Pure Rust dual-deck Symphonia + DSD64–256 + `cpal` engine with WASAPI Exclusive & CoreAudio Hog Mode, macOS menu-bar lyrics, `.melune` offline bundle double-click/drag install, proxy-aware racing updater, private cloud upload, and MELUNE Connect 2.0 LAN NAS streaming.
- **iOS & iPadOS (`Pure Swift`)**: Single universal IPA for iPhone & iPad 15.0+, dual-deck `AVAudioEngine`, AirPlay 2, Picture-in-Picture floating lyrics, iPad split-pane layout with Magic Keyboard shortcuts, and official AltStore / SideStore source with automated wireless refresh guide ([`docs/IOS_INSTALL_GUIDE.md`](docs/IOS_INSTALL_GUIDE.md)).
- **Android Universal APK (`Capacitor 7 + Media3`)**: Auto-adapts across Phone, Tablet, Car Head Units, and Android TV; Android 14+ USB DAC bit-perfect direct mode; zero-root tiered OEM Live Island lyrics (OriginOS / ColorOS / HyperOS 4 / Flyme); VPN-aware networking (`TRANSPORT_VPN`); 120Hz KRC word-by-word lyrics & dual-language translation.
- **9 Official Compliant Plugins ([`HaydenXue/melune-plugins`](https://github.com/HaydenXue/melune-plugins))**: **MELUNE Connect 2.1** (LAN handoff + plugin sync), **Listen Together 1.0**, **Private Media Server 1.0** (Navidrome / Subsonic / Jellyfin), **Folia 3.3** (120Hz Canvas 3D CoverFlow + StandBy Vinyl Clock), **Local Music 2.6**, **Audio Match 2.0**, **Lyric Cleaner 1.2**, **Playlist Import 2.1**, and **Custom Source Shell Adapter 1.0.3** (zero built-in sources, standard LX v2 `_types` support). All verified with mandatory SHA-256.
- **Third-Party Plugin Independence Disclaimer**: MELUNE only provides the open `melune-ext/v1` protocol and sandbox runtime. All third-party plugins, external registries, and offline `.melune` bundles are independently authored and completely unaffiliated with MELUNE or its author.
- **5-Minute Contributor & Plugin Starter**: Start with [`melune-plugins/templates/starter-plugin`](https://github.com/HaydenXue/melune-plugins/tree/main/templates/starter-plugin), [`docs/PLUGIN_SPEC.md`](docs/PLUGIN_SPEC.md), or [`CONTRIBUTING.md`](CONTRIBUTING.md) (`good first issue` welcome!).

---

## 💬 Community, Compliance & License

- **Website**: [melune.eu.cc](https://melune.eu.cc/) · **Author**: Hayden Xue ([@HaydenXue](https://github.com/HaydenXue))
- **Official QQ Groups**: Chat `1136216873` · Announcements `1140527028`
- **Compliance & Disclaimer**:
  - **Strict Prohibition on Resale, Paid Distribution, and Commercial Exploitation**: MELUNE is strictly open-source under **GNU GPL-3.0**, free forever, with zero ads, zero paywalls, zero hosted media servers, and zero commercial distribution or reselling.
  - **Pure On-Device & Copyright Respect**: All audio, lyrics, artwork, and metadata rights belong exclusively to their respective copyright holders. All extensions run inside the isolated `melune-ext/v1` sandbox only when explicitly installed by the user. Rights holders may contact via [GitHub Issues](https://github.com/HaydenXue/puretone/issues) for 24-hour takedown. See [README.md](README.md) for the complete 8-clause notice.
