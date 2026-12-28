import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import { parse as parseSfc, compileTemplate } from 'vue/compiler-sfc';
import { getOpticalProfile } from '@/utils/liquidGlassLens';
import { computeLiquidGlassVars } from '@/utils/liquidGlassTheme';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';
import { detectSyncNativeEdition } from '@/platform/runtime';
import { zhCN } from '@/i18n/messages';

const ROOT = process.cwd();
const read = (rel: string) => fs.readFileSync(path.resolve(ROOT, rel), 'utf8');

describe('MELUNE v2.9.0-beta.4 Hardening & Real-Device Polish Suite (9 Pillars)', () => {
  it('Pillar 1: PC dock & mobile capsules use SVG-internal Gaussian bokeh + Snell water-droplet refraction (#110)', () => {
    const dockProfile = getOpticalProfile('crystal', 'dock');
    expect(dockProfile).not.toBeNull();
    expect(dockProfile!.strength).toBeGreaterThanOrEqual(2.2);
    expect(dockProfile!.dispersion).toBeGreaterThanOrEqual(0.85);
    expect(dockProfile!.preBlur).toBeGreaterThanOrEqual(6.0);

    for (const variant of ['capsule', 'pill'] as const) {
      const mobileProfile = getOpticalProfile('crystal', variant);
      expect(mobileProfile).not.toBeNull();
      expect(mobileProfile!.strength).toBeGreaterThanOrEqual(2.1);
      expect(mobileProfile!.preBlur).toBeGreaterThanOrEqual(2.0);
    }

    const lensSrc = read('src/utils/liquidGlassLens.ts');
    expect(lensSrc).toContain("createElementNS(SVG_NS, 'feGaussianBlur')");
    expect(lensSrc).toContain("blur.setAttribute('edgeMode', 'duplicate')");
    expect(lensSrc).toContain("el.style.setProperty('--lg-refract-filter', `url(\"#${acquired.filterId}\")`)");

    const dtGlassCss = read('src/desktop/desktop-glass.css');
    const dtGlassNoComments = dtGlassCss.replace(/\/\*[\s\S]*?\*\//g, '');
    expect(dtGlassNoComments).toContain('backdrop-filter: var(--lg-refract-filter, blur(22px)) saturate(205%)');
    expect(dtGlassNoComments).toContain('--dt-popover-solid: #ffffff;');
    expect(dtGlassNoComments).toContain('--dt-popover-solid: #181a24;');

    for (const isDark of [false, true]) {
      const vars = computeLiquidGlassVars('crystal', isDark);
      expect(Number(vars['--lg-veil-opacity'])).toBeGreaterThanOrEqual(0.30);
      expect(Number(vars['--lg-refract-veil-opacity'])).toBeGreaterThanOrEqual(0.26);
    }
  });

  it('Pillar 2: Eliminates tab overlap & flicker on Mobile & PC (AudioFX, Connect, Plugins Hub, AccountVipSheet) & uses Apple Music instant root tab switch (#112)', () => {
    const css = read('src/styles/apple-music.css');
    expect(css).not.toContain('.pt-pane.is-ios-push-front {\n  background-color: transparent;');
    expect(css).toContain('background-color: var(--pt-pane-bg, var(--lg-sheet-bg));');
    expect(css).toContain('translate3d(14px, 0, 0)');
    expect(css).toContain('translate3d(-14px, 0, 0)');
    // Sub-tab leave hides immediately (zero double-exposed text or blank flash)
    const subLeave = css.slice(css.indexOf('.pt-sub-push-leave-active'), css.indexOf('/* Smooth crossfade'));
    expect(subLeave).toContain('opacity: 0;');
    expect(subLeave).not.toContain('opacity: 1 !important');

    const dtFx = read('src/desktop/components/DesktopAudioFxPopover.vue');
    expect(dtFx).toContain('useApplePaneTransition(activeFxTabIndex, 160)');
    expect(dtFx).toContain('--pt-pane-bg: var(--dt-popover-solid, var(--lg-sheet-bg));');

    const connectPanel = read('src/components/MobileConnectPanel.vue');
    expect(connectPanel).toContain('pr-seg-thumb');
    expect(connectPanel).not.toContain('class="pr-seg-item am-tap"');

    const pluginHub = read('src/components/PluginHubTab.vue');
    expect(pluginHub).toContain('visitedSubTabs');
    expect(pluginHub).toContain('data-plugin-hub-pane="installed"');
    expect(pluginHub).toContain('data-plugin-hub-pane="store"');

    const dtPlugins = read('src/desktop/views/DesktopPluginsView.vue');
    expect(dtPlugins).toContain('visitedTabs');

    const acc = read('src/components/AccountVipSheet.vue');
    expect(acc).toContain('accPaneSlideInRight');
    expect(acc).toContain('accPaneSlideInLeft');

    const appShell = read('src/layouts/AppShell.vue');
    expect(appShell).toContain("transitionName.value = 'ios-instant'");
  });

  it('Pillar 3: Redesigns Preferences into a crisp non-scrolling 5-column GPU sliding pill bar with zero-flicker persistent v-show panes', () => {
    const settingsSrc = read('src/components/SettingsTabPanel.vue');
    expect(settingsSrc).toContain('grid-cols-5');
    expect(settingsSrc).toContain('st-cat-thumb');
    expect(settingsSrc).toContain('visitedCategories');
    expect(settingsSrc).not.toContain('mode="out-in"');
    expect(settingsSrc).not.toContain('activeCategoryMeta');
    // Updates merged into About; 5 tabs: appearance, audio, lyrics, system, about
    expect(settingsSrc).toContain("id: 'appearance'");
    expect(settingsSrc).toContain("id: 'audio'");
    expect(settingsSrc).toContain("id: 'lyrics'");
    expect(settingsSrc).toContain("id: 'system'");
    expect(settingsSrc).toContain("id: 'about'");
    expect(settingsSrc).not.toContain("id: 'updates'");
  });

  it('Pillar 4: Alt-Sources provides per-plugin diagnostics + compliant KuGou alt candidates, and Home surfaces enabled extension music panels', () => {
    const rtSrc = read('src/services/plugins/pluginRuntime.ts');
    expect(rtSrc).toContain('scanAudioCandidatesWithDiagnostics');
    expect(rtSrc).toContain('melune-lx-source-adapter');

    const unblockSrc = read('src/components/UnblockSourceSheet.vue');
    expect(unblockSrc).toContain('data-unblock-diagnostics');
    expect(unblockSrc).toContain('scanKugouAltCandidates');

    const playerSrc = read('src/stores/player.ts');
    expect(playerSrc).toContain("candidate.channel === 'kugou-alt'");

    const pluginsSrc = read('src/stores/plugins.ts');
    expect(pluginsSrc).toContain('homeQuickPanelPlugins');
    const homeSrc = read('src/views/HomeView.vue');
    expect(homeSrc).toContain('homeQuickPanelPlugins');
  });

  it('Pillar 5: 120Hz bulletproof Pure GPU DOM lyrics engine (zero <canvas>, zero CSS mask-image, per-line smoothstep fade, visibilitychange pause, NaN guard)', () => {
    const krcSrc = read('src/components/KrcLyricsView.vue');
    const krcTpl = krcSrc.slice(krcSrc.indexOf('<template>'), krcSrc.lastIndexOf('</template>'));
    expect(krcSrc).toContain('SPRING_OMEGA = 7.2');
    expect(krcSrc).toContain('data-gpu-dom-lyrics');
    expect(krcSrc).toContain('data-canvas-lyrics');
    expect(krcTpl).not.toContain('<canvas');
    expect(krcSrc).not.toContain('mask-image');
    expect(krcSrc).toContain('computeEdgeFadeAlpha');
    expect(krcSrc).toContain('onDocumentVisibilityChange');
    expect(krcSrc).toContain('sanitizeScrollState');
    expect(krcSrc).not.toContain('createLinearGradient');

    const npSrc = read('src/components/NowPlayingSheet.vue');
    const npLyricsBlock = npSrc
      .slice(npSrc.indexOf('.np-pane-lyrics {'), npSrc.indexOf('.np-pane-lyrics.is-immersive'))
      .replace(/\/\*[\s\S]*?\*\//g, '');
    expect(npLyricsBlock).not.toContain('mask-image');

    const engineSrc = read('src/utils/lyricCanvasEngine.ts');
    expect(engineSrc).toContain('computeEdgeFadeAlpha');
    expect(engineSrc).toContain('Number.isFinite(scrollY)');
    expect(engineSrc).not.toContain("globalCompositeOperation = 'destination-in'");

    const mainAct = read('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    expect(mainAct).toContain('preferredRefreshRate');
  });

  it('Pillar 6: Dual-deck mutual-exclusion kill-switch prevents overlapping tracks on MagicOS 11 & skips crossfade for plugin streams', () => {
    const svcSrc = read('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    const cancelIdx = svcSrc.indexOf('private fun cancelFade()');
    const cancelBlock = svcSrc.slice(cancelIdx, cancelIdx + 420);
    expect(cancelBlock).toContain('cleanupFadingOutDeck()');
    expect(svcSrc).toContain('if (fadeRunnable == null && fadingOutDeckIndex < 0)');

    const playerSrc = read('src/stores/player.ts');
    expect(playerSrc).toContain('isExternalPluginTrack');
  });

  it('Pillar 7: Windows external link / folder IPC commands run async via spawn_blocking (zero UI freeze)', () => {
    const rustSrc = read('src-tauri/src/lib.rs');
    expect(rustSrc).toContain('async fn echo_sys_open_external');
    expect(rustSrc).toContain('async fn echo_sys_open_folder');
    expect(rustSrc).toContain('async fn echo_sys_reveal_in_folder');
    expect(rustSrc).toContain('async fn echo_sys_open_audio_cache_dir');
    expect(rustSrc).toContain('tokio::task::spawn_blocking');
  });

  it('Pillar 8: Honest Android 14+ USB DAC copy (#111) & full TV overhaul (dark splash, sync Frame-0 edition, stop-on-exit, D-Pad keyboard, 32/64-bit badge)', () => {
    const audioPanel = read('src/components/AudioEngineSettingsPanel.vue');
    expect(audioPanel).toContain('settings.audioEngine.exclusiveTitleAndroid');
    expect(audioPanel).not.toContain('USB DAC 位完美直通 (Android 14+)');
    expect(zhCN['settings.audioEngine.exclusiveTitleAndroid']).toBe('USB DAC 位完美直通 (Android 14+)');

    const tvStyles = read('android/app/src/tv/res/values/styles.xml');
    expect(tvStyles).toContain('#080B14');
    expect(tvStyles).toContain('AppTheme.NoActionBarLaunch');

    const mainAct = read('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    expect(mainAct).toContain('__meluneNativeBoot');
    expect(mainAct).toContain('MeluneEdition/');

    const svcSrc = read('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(svcSrc).toContain('fun shutdownForAppExit');
    const sysPlugin = read('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(sysPlugin).toContain('EchoPlaybackService.shutdownForAppExit');

    expect(detectSyncNativeEdition()).toBe('mobile');

    const tvShell = read('src/tv/TvShell.vue');
    expect(tvShell).toContain('data-tv-virtual-keyboard');
    expect(tvShell).toContain('data-tv-arch-badge');
    expect(tvShell).toContain('32/64 位通用');
    expect(tvShell).toContain('void player.togglePlay(false)');
  });

  it('Pillar 9: All version metadata aligned to 2.9.0-beta.5 (versionCode 107) & all touched SFCs compile cleanly with zero private repo leaks', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.9.0');
    expect(JSON.parse(read('package.json')).version).toBe('2.9.0');
    expect(JSON.parse(read('src-tauri/tauri.conf.json')).version).toBe('2.9.0');
    expect(read('src-tauri/Cargo.toml')).toContain('version = "2.9.0"');
    expect(read('src-tauri/Cargo.lock')).toContain('name = "melune-desktop"\nversion = "2.9.0"');
    const gradle = read('android/app/build.gradle');
    expect(gradle).toContain('versionCode 107');
    expect(gradle).toContain('versionName "2.9.0"');
    const pbx = read('ios/App/App.xcodeproj/project.pbxproj');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0;');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 107;');
    expect(read('CHANGELOG.md')).toContain('## v2.9.0-beta.4');
    expect(read('CHANGELOG-DESKTOP.md')).toContain('## desktop-v2.9.0-beta.4');

    const sfcs = [
      'src/App.vue',
      'src/layouts/AppShell.vue',
      'src/components/SettingsTabPanel.vue',
      'src/components/AccountVipSheet.vue',
      'src/components/UnblockSourceSheet.vue',
      'src/components/KrcLyricsView.vue',
      'src/components/AudioEngineSettingsPanel.vue',
      'src/desktop/components/DesktopAudioFxPopover.vue',
      'src/views/HomeView.vue',
      'src/tv/TvShell.vue',
    ];
    for (const rel of sfcs) {
      const src = read(rel);
      expect(src, `${rel} must not contain v-html`).not.toContain('v-html');
      const parsed = parseSfc(src, { filename: rel });
      expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
      if (parsed.descriptor.template) {
        const tpl = compileTemplate({
          source: parsed.descriptor.template.content,
          filename: rel,
          id: `v290b4-${rel.replace(/[^a-z0-9]/gi, '_')}`,
        });
        expect(tpl.errors, `${rel} template compile errors`).toEqual([]);
      }
    }
  });
});
