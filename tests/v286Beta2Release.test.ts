import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import { describe, expect, it } from 'vitest';
import { parseLrcText } from '../src/services/playback/krcParser';
import { useSettingsStore } from '../src/stores/settings';
import { FALLBACK_APP_VERSION } from '../src/services/update/updateService';

const ROOT = process.cwd();
const readText = (rel: string) => fs.readFileSync(path.resolve(ROOT, rel), 'utf8');

function assertValidSfc(rel: string) {
  const src = readText(rel);
  const parsed = parseSfc(src, { filename: rel });
  expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
  if (parsed.descriptor.template) {
    const compiled = compileTemplate({
      source: parsed.descriptor.template.content,
      filename: rel,
      id: `v286b2-${rel.replace(/[^a-z0-9]/gi, '_')}`,
    });
    expect(compiled.errors, `${rel} template compile errors`).toEqual([]);
  }
  expect(src, `${rel} must not use v-html`).not.toContain('v-html');
  expect(src, `${rel} must not use :global(.dark)`).not.toContain(':global(.dark)');
  expect(src, `${rel} must not use color-mix(`).not.toContain('color-mix(');
  expect(src, `${rel} must not use oklch(`).not.toContain('oklch(');
}

describe('MELUNE v2.8.6-beta.5 — Community Fixes, Speed-Raced Updaters, Flat Settings, Bloat Pruning & Folia Vinyl Gallery', () => {
  it('1. Parses inline word-timed LRC without 6x duplicate lines (#46) while preserving multi-timestamp chorus LRC', () => {
    const wordTimedLrc = [
      '[00:12.00]窗[00:12.40]外[00:12.80]的[00:13.20]麻[00:13.60]雀[00:14.20]',
      '[00:15.00]在[00:15.30]电[00:15.60]线[00:15.90]杆[00:16.20]上[00:16.50]多[00:16.90]嘴',
      '[00:20.00]你<00:20.40>说<00:20.80>这<00:21.20>一<00:21.60>句',
    ].join('\n');

    const parsed = parseLrcText(wordTimedLrc);
    expect(parsed.hasWordTiming).toBe(true);
    expect(parsed.lines).toHaveLength(3);
    expect(parsed.lines[0].text).toBe('窗外的麻雀');
    expect(parsed.lines[0].words?.map((w) => w.text).join('')).toBe('窗外的麻雀');
    expect(parsed.lines[0].words?.length).toBe(5);
    expect(parsed.lines[0].startMs).toBe(12000);
    expect(parsed.lines[0].endMs).toBe(14200);
    expect(parsed.lines[1].text).toBe('在电线杆上多嘴');
    expect(parsed.lines[2].text).toBe('你说这一句');
    expect(parsed.lines[2].words?.length).toBe(5);

    // Classic chorus LRC with multiple leading timestamps MUST still expand to separate lines
    const chorusLrc = '[00:10.00][01:20.00]副歌重复的一整句\n[00:14.00]下一句歌词';
    const chorusParsed = parseLrcText(chorusLrc);
    expect(chorusParsed.hasWordTiming).toBe(false);
    expect(chorusParsed.lines).toHaveLength(3);
    expect(chorusParsed.lines.map((l) => l.startMs)).toEqual([10000, 14000, 80000]);
    expect(chorusParsed.lines[0].text).toBe('副歌重复的一整句');
    expect(chorusParsed.lines[2].text).toBe('副歌重复的一整句');

    // Android pure-Kotlin APIC / FLAC METADATA_BLOCK_PICTURE binary cover fallback + upgraded cache budget
    const tagParserKt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/LocalAudioTagParser.kt');
    expect(tagParserKt).toContain('fun extractEmbeddedCoverBytes(');
    expect(tagParserKt).toContain('fun parseId3v2EmbeddedCover(');
    expect(tagParserKt).toContain('fun parseFlacEmbeddedCover(');
    const sysKt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(sysKt).toContain('extractEmbeddedCoverBytesFromUri');
    expect(sysKt).toContain('.none2');
    expect(sysKt).toContain('12_000L');
  });

  it('2. Fixes Car plugins inline panel (#49), PC plugin list collapse (#48), TV 960px & focus (#51), Win11 ClearType & menu flip (#50), Car hardware keys (#44) & ColorOS rawLyric (#45)', () => {
    assertValidSfc('src/car/CarShell.vue');
    assertValidSfc('src/desktop/views/DesktopPluginsView.vue');
    assertValidSfc('src/desktop/DesktopSidebar.vue');
    assertValidSfc('src/desktop/DesktopContextMenu.vue');

    const carSrc = readText('src/car/CarShell.vue');
    expect(carSrc).toContain('plugins.carActivePluginId');
    expect(carSrc).toContain('<PluginPanelRenderer');
    expect(carSrc).toContain('返回扩展中心');

    const pluginsStore = readText('src/stores/plugins.ts');
    expect(pluginsStore).toContain('carActivePluginId');

    const dtSidebar = readText('src/desktop/DesktopSidebar.vue');
    expect(dtSidebar).toContain('focus: \'1\'');
    const dtPlugins = readText('src/desktop/views/DesktopPluginsView.vue');
    expect(dtPlugins).toContain('listCollapsed');
    expect(dtPlugins).toContain('listCollapsed = !listCollapsed');

    const tvCss = readText('src/tv/tv-stage.css');
    expect(tvCss).toContain('@media (max-width: 1120px)');
    const tvNav = readText('src/tv/useSpatialNav.ts');
    expect(tvNav).toContain('rect.left >= vw - 2');
    expect(tvNav).toContain('data-tv-zone');

    const dtGlassCss = readText('src/desktop/desktop-glass.css');
    expect(dtGlassCss).toContain('subpixel-antialiased');
    expect(dtGlassCss).toContain('body.is-desktop-mode.is-macos-desktop');
    const ctxMenu = readText('src/desktop/DesktopContextMenu.vue');
    expect(ctxMenu).toContain('menuRef');
    expect(ctxMenu).toContain('offsetWidth');

    const mainAct = readText('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    expect(mainAct).toContain('KEYCODE_MEDIA_NEXT');
    expect(mainAct).toContain('KEYCODE_MEDIA_PLAY_PAUSE');
    const svcKt = readText('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(svcKt).toContain('com.android.music.musicservicecommand');
    expect(svcKt).toContain('700L');

    const colorOsKt = readText('android/app/src/main/java/com/xhd2005/puretone/player/ColorOsLyricsPublisher.kt');
    expect(colorOsKt).toContain('rawLyric');
  });

  it('3. Ships speed-raced system-proxy-aware Desktop & Android updaters plus redesigned pinned-footer update modals', () => {
    assertValidSfc('src/components/UpdateModal.vue');
    assertValidSfc('src/desktop/components/DesktopUpdateModal.vue');
    assertValidSfc('src/components/ChangelogCardView.vue');

    const rustUpdater = readText('src-tauri/src/updater.rs');
    expect(rustUpdater).toContain('detect_system_http_proxy');
    expect(rustUpdater).toContain('build_raced_route_plan');
    expect(rustUpdater).toContain('skip_labels');
    expect(rustUpdater).toContain('CREATE_NO_WINDOW');
    expect(rustUpdater).toContain('scutil');

    const rustHttp = readText('src-tauri/src/http.rs');
    expect(rustHttp).toContain('detect_system_http_proxy');

    const androidUpdater = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(androidUpdater).toContain('bytes=0-1023');
    expect(androidUpdater).toContain('skipLabels');
    expect(androidUpdater).toContain('Range');
    expect(androidUpdater).toContain('0x50'); // PK zip magic check

    const mobileModal = readText('src/components/UpdateModal.vue');
    expect(mobileModal).toContain('data-mobile-update-switch-node');
    expect(mobileModal).toContain('换线路');
    expect(mobileModal).toContain('collapse-details');

    const dtModal = readText('src/desktop/components/DesktopUpdateModal.vue');
    expect(dtModal).toContain('data-desktop-update-progress-bar');
    expect(dtModal).toContain('data-desktop-update-switch-route');
    expect(dtModal).toContain('collapse-details');

    const clView = readText('src/components/ChangelogCardView.vue');
    expect(clView).toContain('collapseDetails');
    expect(clView).toContain('data-changelog-expand-btn');
  });

  it('4. Flattens Mobile Settings to 4 clean Apple cards, merges PC Low-GPU into Liquid Glass Off, and prunes redundant bloat', () => {
    assertValidSfc('src/components/SettingsTabPanel.vue');
    assertValidSfc('src/components/AudioEngineSettingsPanel.vue');
    assertValidSfc('src/desktop/views/DesktopSettingsView.vue');
    assertValidSfc('src/desktop/DesktopShell.vue');
    assertValidSfc('src/components/KrcLyricsView.vue');

    setActivePinia(createPinia());
    const settings = useSettingsStore();
    expect(settings.transitionMode).toBe('gapless');
    expect(settings.sleepComfortEnabled).toBe(false);
    expect(settings.playbackFadeInEnabled).toBe(false);

    const mobileSettings = readText('src/components/SettingsTabPanel.vue');
    expect(mobileSettings).toContain('data-settings-flat-page');
    expect(mobileSettings).not.toContain('activeSubPage');
    expect(mobileSettings).not.toContain('data-settings-subpage-header');
    expect(mobileSettings).not.toContain('replaySplash');
    expect(mobileSettings).not.toContain('data-bg-diag-panel');
    expect(mobileSettings).not.toContain('data-backup-json-textarea');
    expect(mobileSettings).toContain('data-about-author-card');

    const dtShell = readText('src/desktop/DesktopShell.vue');
    expect(dtShell).toContain("settings.liquidGlassPreset === 'off'");
    expect(dtShell).toContain("classList.toggle('dt-low-gpu'");
    const dtSettings = readText('src/desktop/views/DesktopSettingsView.vue');
    expect(dtSettings).not.toContain('data-settings-low-gpu-toggle');
    expect(dtSettings).not.toContain('data-settings-sidebar-customizer');
    expect(dtSettings).not.toContain('data-settings-immersive-motion-toggle');
  });

  it('5. Upgrades Folia Cover World to Aurora Vinyl Gallery with zero Canvas shadowBlur overhead', () => {
    assertValidSfc('src/components/FoliaPortraitWallStage.vue');
    assertValidSfc('src/components/FoliaCanvasMosaicStage.vue');
    assertValidSfc('src/components/CoverFlowStage.vue');

    const portrait = readText('src/components/FoliaPortraitWallStage.vue');
    expect(portrait).toContain('Dynamic Album Aurora Gallery');
    expect(portrait).toContain('lensScale');
    expect(portrait).not.toContain('shadowBlur');

    const mosaic = readText('src/components/FoliaCanvasMosaicStage.vue');
    expect(mosaic).toContain('drawVinylDiscHalfExposed');
    expect(mosaic).toContain('data-folia-vinyl-dock');
    expect(mosaic).toContain('showVinylSleeve = !showVinylSleeve');
    expect(mosaic).not.toContain('shadowBlur');

    const cf = readText('src/components/CoverFlowStage.vue');
    expect(cf).toContain('data-coverflow-reflection');
    expect(cf).toContain('data-coverflow-vinyl');
    expect(cf).toContain('data-coverflow-vinyl-toggle');
    expect(cf).not.toContain('shadowBlur');
  });

  it('6. Aligns all 4-platform version metadata & changelogs to 2.8.6-beta.5 (versionCode 89)', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.8.6-beta.5');
    const pkg = JSON.parse(readText('package.json'));
    const tauriConf = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargoToml = readText('src-tauri/Cargo.toml');
    const gradle = readText('android/app/build.gradle');
    const iosPbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const clMobile = readText('CHANGELOG.md');
    const clDesktop = readText('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.8.6-beta.5');
    expect(tauriConf.version).toBe('2.8.6-beta.5');
    expect(cargoToml).toContain('version = "2.8.6-beta.5"');
    expect(gradle).toContain('versionCode 89');
    expect(gradle).toContain('versionName "2.8.6-beta.5"');
    expect(iosPbx).toContain('CURRENT_PROJECT_VERSION = 89;');
    expect(iosPbx).toContain('MARKETING_VERSION = 2.8.6-beta.5;');
    expect(clMobile).toContain('## v2.8.6-beta.5');
    expect(clDesktop).toContain('## desktop-v2.8.6-beta.5');
  });
});
