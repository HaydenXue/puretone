import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it, beforeEach } from 'vitest';
import { createPinia, setActivePinia } from 'pinia';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import {
  BUILTIN_CHINA_MIRRORS,
  buildApkDownloadCandidates,
  buildManifestCandidateUrls,
  FALLBACK_APP_VERSION,
  probeUpdateMirrorsLatency,
} from '@/services/update/updateService';
import {
  computeLineDepthBlurPx,
  computeWordLongToneLiftAndGlow,
} from '@/utils/lyricCanvasEngine';
import { computeLiquidGlassVars } from '@/utils/liquidGlassTheme';
import { useStatsStore } from '@/stores/stats';
import type { Song } from '@/types/music';

const ROOT = path.resolve(__dirname, '..');
const readText = (rel: string) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

const V290_TOUCHED_SFCS = [
  'src/layouts/AppShell.vue',
  'src/components/SegmentedControl.vue',
  'src/components/AmbientHorizonGlow.vue',
  'src/components/SourceWorkspacePill.vue',
  'src/components/MiniPlayerPill.vue',
  'src/components/NowPlayingSheet.vue',
  'src/components/KrcLyricsView.vue',
  'src/components/FluidCoverBackground.vue',
  'src/components/LyricAppearancePopover.vue',
  'src/components/PluginPanelRenderer.vue',
  'src/components/PluginHubTab.vue',
  'src/components/SettingsTabPanel.vue',
  'src/components/AccountVipSheet.vue',
  'src/components/ListeningStatsChart.vue',
  'src/views/HomeView.vue',
  'src/views/LibraryView.vue',
  'src/views/PlaylistDetailView.vue',
  'src/desktop/DesktopImmersiveStage.vue',
  'src/desktop/DesktopRightInspector.vue',
  'src/desktop/components/DesktopSegmentedGlider.vue',
  'src/desktop/views/DesktopPluginsView.vue',
  'src/desktop/views/DesktopSettingsView.vue',
  'src/desktop/views/DesktopHomeView.vue',
  'src/desktop/views/DesktopReplayView.vue',
] as const;

describe('MELUNE v2.9.0-beta.1 — Full-Ecosystem Crystal Glass, Zero-Ghosting Lyrics, China OTA, Plugin Batch & Workspaces', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
  });

  it('1. Eliminates lyric ghosting, enables Apple Music scroll-direction HUD & removes mobile volume bar', () => {
    // Zero vertical liftPx offset on long-held notes & zero depth blur on adjacent lines (dist <= 1)
    const held = computeWordLongToneLiftAndGlow({ startMs: 0, durationMs: 1200 }, 600);
    expect(held.liftPx).toBe(0);
    expect(held.glowAlpha).toBeGreaterThan(0);
    expect(computeLineDepthBlurPx(4, 4, false, false)).toBe(0);
    // v2.9.0-beta.3 removes per-frame Canvas blur to eliminate mobile PPT stutter
    expect(computeLineDepthBlurPx(5, 4, false, false)).toBe(0);
    expect(computeLineDepthBlurPx(6, 4, false, false)).toBe(0);

    const krcView = readText('src/components/KrcLyricsView.vue');
    expect(krcView).toContain("emit('userScroll'");

    const nowPlaying = readText('src/components/NowPlayingSheet.vue');
    expect(nowPlaying).not.toContain('data-np-volume-bar');
    expect(nowPlaying).toContain('echoPlayer.setVolume(1)');
    expect(nowPlaying).toContain('data-np-mini-trans-btn');
    expect(nowPlaying).toContain('data-np-mini-roma-btn');
    expect(nowPlaying).toContain('onLyricsUserScroll');

    const stage = readText('src/desktop/DesktopImmersiveStage.vue');
    expect(stage).toContain('data-stage-translation-btn');
    expect(stage).toContain('data-stage-romanization-btn');
    expect(stage).not.toContain('data-stage-lyric-offset-bar');

    const popover = readText('src/components/LyricAppearancePopover.vue');
    expect(popover).toContain('data-lyric-typography-toggle');
    expect(popover).toContain('showTypographyFold = ref(false)');
  });

  it('2. Delivers Ultra-Clear Crystal Liquid Glass tokens & 120fps draggable droplet sliders across mobile & desktop', () => {
    for (const isDark of [false, true]) {
      const crystal = computeLiquidGlassVars('crystal', isDark);
      expect(crystal['--lg-blur']).toBe('16px');
      expect(Number(crystal['--lg-veil-opacity'])).toBeLessThanOrEqual(0.20);
      expect(crystal['--lg-sheet-glass-bg']).toBeTruthy();
      expect(crystal['--lg-stage-sheet-bg']).toBeTruthy();
      for (const [k, v] of Object.entries(crystal)) {
        expect(v, `${k} must avoid Chromium <111 functions`).not.toMatch(/color-mix\(|oklch\(|oklab\(/i);
      }
    }

    expect(fs.existsSync(path.join(ROOT, 'src/composables/useLiquidGlassDragSlider.ts'))).toBe(true);
    const dragSrc = readText('src/composables/useLiquidGlassDragSlider.ts');
    const onDownSlice = dragSrc.slice(dragSrc.indexOf('function onPointerDown'), dragSrc.indexOf('function onPointerMove'));
    expect(onDownSlice).not.toContain('setPointerCapture?.('); // lazy capture only on drag > 5px so normal clicks work!
    expect(readText('src/components/PluginHubTab.vue')).toContain('w-full h-[82vh] max-h-[82vh]');
    expect(readText('src/layouts/AppShell.vue')).toContain('useLiquidGlassDragSlider');
    expect(readText('src/components/SegmentedControl.vue')).toContain('useLiquidGlassDragSlider');
    expect(readText('src/desktop/components/DesktopSegmentedGlider.vue')).toContain('resolveHoveredOption');
    expect(readText('src/components/MiniPlayerPill.vue')).toContain('data-mini-wave');
  });

  it('3. Upgrades China Zero-VPN OTA & native updaters with 7 live mirrors, 4-way racing & 192KB speed probes', () => {
    expect(BUILTIN_CHINA_MIRRORS.length).toBe(7);
    const prefixes = BUILTIN_CHINA_MIRRORS.map((m) => m.prefix);
    expect(prefixes).not.toContain('https://ghfast.top/');
    expect(prefixes).not.toContain('https://github.akams.cn/');
    expect(prefixes[0]).toBe('https://gh-proxy.org/');
    expect(typeof probeUpdateMirrorsLatency).toBe('function');

    const manifests = buildManifestCandidateUrls('auto', '', 'beta', 'android');
    expect(manifests.some((m) => m.url.startsWith('https://gh-proxy.org/'))).toBe(true);

    const dl = buildApkDownloadCandidates(
      'https://github.com/HaydenXue/puretone/releases/download/v2.9.0-beta.1/MELUNE.apk',
      'auto',
    );
    expect(dl.length).toBeGreaterThanOrEqual(8);

    const kt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(kt).toContain('bytes=0-196607');
    const rs = readText('src-tauri/src/updater.rs');
    expect(rs).toContain('bytes=0-196607');
  });

  it('4. Refactors Settings into iOS 26 layered directory, Plugin Hub into crystal sheets + 4 categories + batch mode', () => {
    const mobileSettings = readText('src/components/SettingsTabPanel.vue');
    expect(mobileSettings).toContain('data-settings-category-pills');
    expect(mobileSettings).toContain('data-mobile-settings-search-input');
    expect(mobileSettings).toContain('data-mobile-update-mirror-card');
    expect(mobileSettings).toContain('data-mobile-probe-mirrors-btn');
    expect(mobileSettings).toContain('probeUpdateMirrorsLatency');

    const desktopSettings = readText('src/desktop/views/DesktopSettingsView.vue');
    expect(desktopSettings).toContain('data-desktop-update-mirror-card');
    expect(desktopSettings).toContain('data-desktop-probe-mirrors-btn');
    expect(desktopSettings).toContain('probeUpdateMirrorsLatency');

    const mobileHub = readText('src/components/PluginHubTab.vue');
    expect(mobileHub).toContain('data-plugin-manage-sheet');
    expect(mobileHub).toContain('data-installed-category-group');
    expect(mobileHub).toContain('data-mobile-plugin-batch-toggle');
    expect(mobileHub).toContain('data-mobile-plugin-batch-bar');
    expect(mobileHub).toContain('batchSetPluginsEnabled');
    expect(mobileHub).toContain('batchUninstallPlugins');

    const desktopPlugins = readText('src/desktop/views/DesktopPluginsView.vue');
    expect(desktopPlugins).toContain('data-desktop-plugin-manage-modal');
    expect(desktopPlugins).toContain('data-desktop-installed-category-group');
    expect(desktopPlugins).toContain('data-desktop-plugin-batch-toggle');
    expect(desktopPlugins).toContain('data-desktop-plugin-batch-bar');
  });

  it('5. Supports generic Source Workspaces, scoped stats distribution, and fixes Issues #91 and #97', () => {
    const stats = useStatsStore();
    const builtinSong: Song = {
      id: 'b1',
      hash: 'h1',
      title: '内置测试曲',
      artist: '歌手甲',
      album: '测试专',
      coverUrl: '',
      duration: 210,
    };
    const extSong: Song = {
      id: 'e1',
      hash: 'h2',
      title: '扩展工作区曲',
      artist: '歌手乙',
      album: '扩展专',
      coverUrl: '',
      duration: 240,
      sourcePluginId: 'ext-sample',
      sourcePlatform: 'alpha',
    };
    stats.recordSongPlay(builtinSong);
    for (let i = 0; i < 12; i += 1) stats.addListeningDeltaSec(10, builtinSong);
    stats.recordSongPlay(extSong);
    for (let i = 0; i < 18; i += 1) stats.addListeningDeltaSec(10, extSong);

    const allScoped = stats.getScopedStats('all');
    expect(allScoped.totalPlays).toBe(2);
    expect(allScoped.totalSeconds).toBe(300);

    const extScoped = stats.getScopedStats('ext-sample:alpha');
    expect(extScoped.totalPlays).toBe(1);
    expect(extScoped.totalSeconds).toBe(180);
    expect(extScoped.topArtist?.name).toBe('歌手乙');

    const dist = stats.getSourceDistribution();
    expect(dist.length).toBe(2);
    expect(dist.map((d) => d.key).sort()).toEqual(['builtin', 'ext-sample:alpha']);

    // Issue #91: collected albums (collectionSource === 2) hide redundant collect button in PlaylistDetailView
    const plDetail = readText('src/views/PlaylistDetailView.vue');
    expect(plDetail).toContain('isCollectedAlbum');
    expect(plDetail).toContain('collectionSource === 2');

    // Issue #97: standalone local playlists shelf + sort on Mobile & Desktop Home
    expect(readText('src/views/HomeView.vue')).toContain('data-home-local-playlists');
    expect(readText('src/views/HomeView.vue')).toContain('data-home-local-sort-btn');
    expect(readText('src/desktop/views/DesktopHomeView.vue')).toContain('data-desktop-home-local-playlists');
    expect(readText('src/desktop/views/DesktopHomeView.vue')).toContain('data-desktop-home-local-sort-btn');

    // Zero hardcoded third-party/private plugin identifiers in open-source core
    for (const rel of [
      'src/stores/plugins.ts',
      'src/components/SourceWorkspacePill.vue',
      'src/views/HomeView.vue',
      'src/desktop/views/DesktopHomeView.vue',
      'src/components/AccountVipSheet.vue',
      'src/components/ListeningStatsChart.vue',
    ]) {
      const src = readText(rel);
      expect(src).not.toMatch(/xhd796626|music-ext-lab|melune-omni-sources/i);
    }
  });

  it('6. Compiles all touched Vue SFCs cleanly & aligns all 4 platforms to 2.9.0-beta.1 (versionCode 104)', () => {
    for (const rel of V290_TOUCHED_SFCS) {
      const src = readText(rel);
      expect(src, `${rel} must not use v-html`).not.toContain('v-html');
      const parsed = parseSfc(src, { filename: rel });
      expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
      if (parsed.descriptor.template) {
        const compiled = compileTemplate({
          source: parsed.descriptor.template.content,
          filename: rel,
          id: `v290-${rel.replace(/[^a-z0-9]/gi, '_')}`,
        });
        expect(compiled.errors, `${rel} template compile errors`).toEqual([]);
      }
    }

    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.3');
    const pkg = JSON.parse(readText('package.json'));
    const tauri = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargo = readText('src-tauri/Cargo.toml');
    const cargoLock = readText('src-tauri/Cargo.lock');
    const gradle = readText('android/app/build.gradle');
    const pbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const echoSys = readText('src/native/echoSystem.ts');

    expect(pkg.version).toBe('2.9.0-beta.3');
    expect(tauri.version).toBe('2.9.0-beta.3');
    expect(cargo).toContain('version = "2.9.0-beta.3"');
    expect(cargoLock).toContain('name = "melune-desktop"\nversion = "2.9.0-beta.3"');
    expect(gradle).toContain('versionCode 104');
    expect(gradle).toContain('versionName "2.9.0-beta.3"');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 104;');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0-beta.3;');
    expect(echoSys).toContain("versionName: '2.9.0-beta.3'");
    expect(readText('CHANGELOG.md')).toContain('## v2.9.0-beta.1');
    expect(readText('CHANGELOG-DESKTOP.md')).toContain('## desktop-v2.9.0-beta.1');
  });
});
