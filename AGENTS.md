# AGENTS.md — 弥音 · MELUNE (`HaydenXue/puretone`)

This guide helps AI coding agents (**Antigravity, Claude Code, Codex, Cursor**, etc.) and human contributors make clean, verified, zero-regression contributions to **MELUNE**.

---

## 1. Architecture at a Glance

MELUNE is a GPL-3.0, pure on-device, cross-platform third-party KuGou Concept Edition music client sharing one Vue 3 + TypeScript UI layer across 4 native shells:

| Directory | Stack | Responsibility |
| --- | --- | --- |
| `src/` | Vue 3, TypeScript, Pinia, Tailwind CSS | Shared UI, state, KuGou protocol client, playback orchestration, `melune-ext/v1` plugin runtime |
| `src/desktop/` | Vue 3 + Tauri bridges | Windows & macOS desktop shell, MiniPlayer, sidebar/inspector, plugin workbench |
| `src/tv/` & `src/car/` | Vue 3 | D-pad TV 10-foot UI (`/?mode=tv`) and landscape Car UI (`/?mode=car`) |
| `src-tauri/` | Tauri v2, Rust (`symphonia`, `cpal`, `souvlaki`, `windows`) | Native audio engine (WASAPI/CoreAudio exclusive, gapless/crossfade), Windows taskbar toolbar (`taskbar.rs`), tray & secure storage |
| `android/` | Capacitor + Kotlin (Jetpack Media3, OkHttp) | Foreground playback service, USB DAC / spatial / lyrics / car media keys, LAN quick transfer & Connect server |
| `ios/` | Capacitor + Swift (`AVAudioEngine`, `MPNowPlayingInfoCenter`) | Native iOS audio playback & media controls |
| `tests/` | Vitest | Unit & regression test suites (95+ suites) |

### Instant Web Preview Modes (No Native SDK Needed)
Run `pnpm dev` and inspect any form factor directly in the browser:
- Mobile: `http://localhost:5173/`
- Desktop: `http://localhost:5173/?desktop=1`
- TV (1920×1080): `http://localhost:5173/?mode=tv`
- Car: `http://localhost:5173/?mode=car`

---

## 2. Hard Guardrails (Must Not Violate)

1. **Android WebView CSS Compatibility (`Chromium 80+`)**:
   - Never use `oklch()`, `oklab()`, `color-mix()`, `:where()`, or `@layer` in mobile/car/TV stylesheets or components.
   - Always place `-webkit-backdrop-filter` immediately before `backdrop-filter`.
   - Modal cards must include `.lg-sheet-panel` alongside `.lg-dialog-card` so dialog surfaces remain opaque with zero text bleed-through.
   - Never reference undefined CSS variables (e.g., `--bg-base`, `--accent-soft`).
2. **Immutable App Identities**:
   - Never alter Android `applicationId` (`com.xhd2005.puretone`), Tauri `identifier`, or OS credential service names.
3. **Pure On-Device & Compliance Boundary**:
   - Zero telemetry, zero ads, zero third-party analytics, zero donation/commercial links.
   - Do not add built-in copyright-bypassing scrapers, DRM workarounds, automated VIP/check-in scripts, or hardcoded third-party piracy sources to the core app.
4. **Plugin Sandbox Compatibility (`melune-ext/v1`)**:
   - Plugin bundles live in the companion repo [`HaydenXue/melune-plugins`](https://github.com/HaydenXue/melune-plugins) and must adhere to strict ES2019 (no `?.`, `??`, or `\p{...}`).
5. **Cross-Platform Rust Compilation**:
   - Any Windows-only Win32 API code (such as `src-tauri/src/taskbar.rs`) must remain gated behind `#[cfg(target_os = "windows")]` with zero-cost no-op stubs for macOS/Linux.

---

## 3. Verification Gate (Required Before Opening Any PR)

Run and confirm every applicable check passes with zero errors:

```bash
# Shared frontend (always required)
pnpm typecheck
pnpm test
pnpm build

# If touching Android Kotlin/Java code
cd android && ./gradlew :app:testDebugUnitTest

# If touching Tauri / Rust code
cargo test --manifest-path src-tauri/Cargo.toml
```

---

## 4. AI-Assisted PR Discipline (No AI Slop)

Contributions authored with AI coding agents are warmly welcomed — we judge PRs by **verification and clarity**, not by which editor wrote the lines:

1. **One PR, one clear scope**: Keep diffs focused on a single bug or feature. Do not opportunistically reformat or refactor unrelated files.
2. **Test-backed changes**: Add or update Vitest / JUnit / Cargo tests covering the changed behavior.
3. **Real visual verification**: For UI changes, verify both **Light and Dark** modes in the relevant viewport(s) and attach before/after screenshots to the PR.
4. **Human ownership**: Review your own diff carefully before submitting and be ready to explain what changed and why.
