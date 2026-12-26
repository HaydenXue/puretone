import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { parse, compileScript, compileTemplate } from 'vue/compiler-sfc';
import { resolveSeasonalMoment } from '@/utils/seasonalMoments';
import { formatPosterDateStamp } from '@/services/share/lyricPosterRenderer';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const ROOT = path.resolve(__dirname, '..');
const readRel = (rel: string) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

describe('MELUNE v2.8.7-beta.4 — Progress Flicker Fix, True PC Gapless (#75), MiniPlayer (#76), TV Remote UX (#77), Seasonal Moments & Disclaimer', () => {
  it('1. Freezes & re-anchors playback clock on pause/resume and prevents gapless from triggering crossfade (#75)', () => {
    const playerTs = readRel('src/stores/player.ts');
    expect(playerTs).toContain('playPauseClockGuardUntil');
    expect(playerTs).toContain("settingsStore.transitionMode === 'fade'");
    expect(playerTs).toContain("settingsStore.transitionMode === 'rhythm'");
    expect(playerTs).not.toContain("settingsStore.transitionMode !== 'off'");

    const audioModRs = readRel('src-tauri/src/audio/mod.rs');
    expect(audioModRs).toContain('TransitionMode::Off | TransitionMode::Gapless => 0');
    expect(audioModRs).toContain('DeckEnvelope::unity()');
    expect(audioModRs).toMatch(/pub fn play\(&self\)[\s\S]{0,1200}echo-player:\/\/time-update/);
    expect(audioModRs).toMatch(/pub fn pause\(&self\)[\s\S]{0,1200}echo-player:\/\/time-update/);

    const dockVue = readRel('src/desktop/DesktopPlayerDock.vue');
    expect(dockVue).toContain('onDockContextMenu');
    expect(dockVue).not.toContain('v-if="settings.desktopSpectrumEnabled && player.isPlaying && song"');
    expect(dockVue).toContain('transition-[height]');

    const popoverVue = readRel('src/desktop/components/DesktopPlaybackOptionsPopover.vue');
    expect(popoverVue).toContain('柔和混音');
    expect(popoverVue).toContain('智能节奏');
    expect(popoverVue).toContain('settings.pushTransitionConfigToNative()');

    const settingsVue = readRel('src/desktop/views/DesktopSettingsView.vue');
    expect(settingsVue).toContain('柔和混音');
    expect(settingsVue).toContain('智能节奏');
  });

  it('2. Suppresses native WebView2 HTML context menu globally while keeping text selection/input & glass song menu (#75)', () => {
    const shellVue = readRel('src/desktop/DesktopShell.vue');
    expect(shellVue).toContain('onGlobalDesktopContextMenu');
    expect(shellVue).toContain("window.addEventListener('contextmenu', onGlobalDesktopContextMenu)");
    expect(shellVue).toContain("window.removeEventListener('contextmenu', onGlobalDesktopContextMenu)");

    const stageVue = readRel('src/desktop/DesktopImmersiveStage.vue');
    expect(stageVue).toContain('openStageSongContextMenu');
    expect(stageVue).toContain('@contextmenu.prevent.stop="openStageSongContextMenu"');

    const inspectorVue = readRel('src/desktop/DesktopRightInspector.vue');
    expect(inspectorVue).toContain('openInspectorSongContextMenu');
    expect(inspectorVue).toContain('data-desktop-inspector-lyrics');
  });

  it('3. Persists PC mini-window exit state in Rust and adds time readout, play mode & compact Audio FX drawer (#76)', () => {
    const libRs = readRel('src-tauri/src/lib.rs');
    expect(libRs).toContain('desktop.mini_mode_on_exit');
    expect(libRs).toContain('load_persisted_mini_mode');
    expect(libRs).toContain('save_persisted_mini_mode');
    expect(libRs).toContain('parse_persisted_mini_mode');

    const miniVue = readRel('src/desktop/DesktopMiniPlayer.vue');
    expect(miniVue).toContain('data-mini-current-time');
    expect(miniVue).toContain('data-mini-total-time');
    expect(miniVue).toContain('data-mini-playmode-btn');
    expect(miniVue).toContain('data-mini-audiofx-btn');
    expect(miniVue).toContain('data-mini-audiofx-drawer');
    expect(miniVue).toContain('player.cyclePlayMode()');
    expect(miniVue).toContain('settings.applyEqPreset');
  });

  it('4. Overhauls TV remote UX: playlist focus, instant fullscreen stage, topbar now-playing pill & direct remote keys (#77)', () => {
    const tvShell = readRel('src/tv/TvShell.vue');
    expect(tvShell).toContain('data-tv-topbar-nowplaying');
    expect(tvShell).toContain('playAndEnterStage');
    expect(tvShell).not.toContain('<footer class="tv-dock"');
    expect(tvShell).not.toContain(':disabled="!activePlaylistSongs.length"');
    expect(tvShell).not.toContain(':disabled="!activeChartSongs.length"');

    const tvStage = readRel('src/tv/TvNowPlayingStage.vue');
    expect(tvStage).toContain('handleRemoteKey');
    expect(tvStage).toContain('handleBack');
    expect(tvStage).toContain('data-tv-stage-hud');
    expect(tvStage).toContain('data-tv-stage-remote-hint');
    expect(tvStage).toContain('data-tv-ktv-rew10');
    expect(tvStage).toContain('data-tv-ktv-fwd10');
    expect(tvStage).toContain('data-tv-ktv-favorite');

    const spatialNav = readRel('src/tv/useSpatialNav.ts');
    expect(spatialNav).toContain('onKeyIntercept');

    // Enforce Android WebView CSS Guard on updated TV CSS
    const tvCss = readRel('src/tv/tv-stage.css');
    expect(tvCss).not.toMatch(/\boklch\(|\boklab\(|\bcolor-mix\(|:where\(|@layer\b/);
    const lines = tvCss.split(/\r?\n/);
    for (let i = 0; i < lines.length; i += 1) {
      if (/^\s*backdrop-filter\s*:/.test(lines[i])) {
        expect(lines[i - 1] || '', `tv-stage.css:${i + 1} missing -webkit-backdrop-filter`).toMatch(
          /-webkit-backdrop-filter\s*:/,
        );
      }
    }
  });

  it('5. Includes in-app third-party plugin independent disclaimer & developer guide links', () => {
    const installModal = readRel('src/components/PluginInstallModal.vue');
    const desktopPlugins = readRel('src/desktop/views/DesktopPluginsView.vue');
    const mobileHub = readRel('src/components/PluginHubTab.vue');

    expect(installModal).toContain('data-third-party-plugin-disclaimer');
    expect(installModal).toContain('与弥音及作者无关');
    expect(desktopPlugins).toContain('data-third-party-plugin-disclaimer');
    expect(desktopPlugins).toContain('data-desktop-plugin-dev-link');
    expect(mobileHub).toContain('data-third-party-plugin-disclaimer');
    expect(mobileHub).toContain('data-mobile-plugin-dev-link');
  });

  it('6. Computes restrained seasonal & solar-term moments accurately (including Winter Solstice 2026-12-22) with zero noise on ordinary days', () => {
    // Today: Winter Solstice 2026-12-22
    const solstice2026 = new Date(2026, 11, 22, 14, 0, 0);
    const zhSolstice = resolveSeasonalMoment(solstice2026, 'zh-CN');
    expect(zhSolstice?.id).toBe('winter-solstice');
    expect(zhSolstice?.badge).toBe('冬至');
    expect(zhSolstice?.greeting).toBe('冬至安康');
    expect(formatPosterDateStamp(solstice2026, 'zh-CN')).toBe('DEC 22 · 冬至 · 2026');
    expect(formatPosterDateStamp(solstice2026, 'en')).toBe('DEC 22 · WINTER SOLSTICE · 2026');

    // Winter Solstice 2025 (Dec 21) & 2028 (Dec 21)
    expect(resolveSeasonalMoment(new Date(2025, 11, 21, 12, 0, 0), 'zh-CN')?.id).toBe('winter-solstice');
    expect(resolveSeasonalMoment(new Date(2028, 11, 21, 12, 0, 0), 'zh-CN')?.id).toBe('winter-solstice');

    // Major Lunar festivals in 2026 (Chuxi 2/16, Spring Festival 2/17, Lantern 3/3, Duanwu 6/19, Qixi 8/19, Mid-Autumn 9/25)
    expect(resolveSeasonalMoment(new Date(2026, 1, 16, 12, 0, 0), 'zh-CN')?.id).toBe('lunar-eve');
    expect(resolveSeasonalMoment(new Date(2026, 1, 17, 12, 0, 0), 'zh-CN')?.id).toBe('spring-festival');
    expect(resolveSeasonalMoment(new Date(2026, 2, 3, 12, 0, 0), 'zh-CN')?.id).toBe('lantern-festival');
    expect(resolveSeasonalMoment(new Date(2026, 5, 19, 12, 0, 0), 'zh-CN')?.id).toBe('duanwu');
    expect(resolveSeasonalMoment(new Date(2026, 7, 19, 12, 0, 0), 'zh-CN')?.id).toBe('qixi');
    expect(resolveSeasonalMoment(new Date(2026, 8, 25, 12, 0, 0), 'zh-CN')?.id).toBe('mid-autumn');

    // Ordinary days return null and keep standard poster date format unchanged
    const normalDay = new Date(2026, 10, 27, 12, 0, 0);
    expect(resolveSeasonalMoment(normalDay, 'zh-CN')).toBeNull();
    expect(formatPosterDateStamp(normalDay, 'zh-CN')).toBe('NOV 27 · 2026');
  });

  it('7. Compiles all modified Vue SFCs cleanly & aligns v2.8.7-beta.4 (versionCode 98) across all platforms', () => {
    const sfcs = [
      'src/desktop/DesktopShell.vue',
      'src/desktop/DesktopPlayerDock.vue',
      'src/desktop/DesktopImmersiveStage.vue',
      'src/desktop/DesktopRightInspector.vue',
      'src/desktop/DesktopMiniPlayer.vue',
      'src/desktop/components/DesktopPlaybackOptionsPopover.vue',
      'src/desktop/views/DesktopSettingsView.vue',
      'src/desktop/views/DesktopPluginsView.vue',
      'src/desktop/views/DesktopHomeView.vue',
      'src/views/HomeView.vue',
      'src/components/PluginInstallModal.vue',
      'src/components/PluginHubTab.vue',
      'src/tv/TvShell.vue',
      'src/tv/TvNowPlayingStage.vue',
    ];
    for (const rel of sfcs) {
      const code = readRel(rel);
      const { descriptor, errors } = parse(code, { filename: rel });
      expect(errors, `${rel} SFC parse errors`).toHaveLength(0);
      const script = compileScript(descriptor, { id: rel });
      if (descriptor.template) {
        const tmpl = compileTemplate({
          source: descriptor.template.content,
          filename: rel,
          id: rel,
          compilerOptions: { bindingMetadata: script.bindings },
        });
        expect(tmpl.errors, `${rel} template compile errors`).toHaveLength(0);
      }
    }

    const pkg = JSON.parse(readRel('package.json'));
    const tauri = JSON.parse(readRel('src-tauri/tauri.conf.json'));
    const gradle = readRel('android/app/build.gradle');
    const cargo = readRel('src-tauri/Cargo.toml');
    const pbx = readRel('ios/App/App.xcodeproj/project.pbxproj');

    expect(pkg.version).toBe('2.9.0-beta.2');
    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.2');
    expect(tauri.version).toBe('2.9.0-beta.2');
    expect(cargo).toContain('version = "2.9.0-beta.2"');
    expect(gradle).toContain('versionCode 103');
    expect(gradle).toContain('versionName "2.9.0-beta.2"');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 103;');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0-beta.2;');
  });
});
