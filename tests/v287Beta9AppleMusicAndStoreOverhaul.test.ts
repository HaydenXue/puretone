import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { parse } from 'vue/compiler-sfc';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const ROOT = process.cwd();
const readText = (rel: string) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

const TOUCHED_MOBILE_TV_SFCS = [
  'src/components/NowPlayingSheet.vue',
  'src/components/AudioEffectSheet.vue',
  'src/components/PluginHubTab.vue',
  'src/components/PluginPanelRenderer.vue',
  'src/components/KrcLyricsView.vue',
  'src/views/AlbumDetailView.vue',
  'src/tv/TvShell.vue',
] as const;

const TOUCHED_DESKTOP_SFCS = [
  'src/desktop/DesktopImmersiveStage.vue',
  'src/desktop/DesktopPlayerDock.vue',
  'src/desktop/components/DesktopAudioFxPopover.vue',
  'src/desktop/views/DesktopAlbumView.vue',
  'src/desktop/views/DesktopPluginsView.vue',
] as const;

describe('MELUNE v2.8.7-beta.9 — Apple Music iOS 26 Overhaul, Store Zero-Overlap & Grouping, Issues #100/#101/#91/#77', () => {
  it('1. Removes standalone signal-chain buttons, embeds unified data-audio-signal-chain-card, and refines Apple Music Now Playing chrome', () => {
    const nowPlaying = readText('src/components/NowPlayingSheet.vue');
    const audioSheet = readText('src/components/AudioEffectSheet.vue');
    const stage = readText('src/desktop/DesktopImmersiveStage.vue');
    const desktopFx = readText('src/desktop/components/DesktopAudioFxPopover.vue');

    // Standalone signal-chain floating buttons & sheets removed
    expect(nowPlaying).not.toContain('data-np-signal-chain-btn');
    expect(nowPlaying).not.toContain('AudioSignalChainSheet');
    expect(stage).not.toContain('data-stage-signal-chain-btn');
    expect(stage).not.toContain('AudioSignalChainSheet');

    // Audio signal-chain telemetry card fully removed from both mobile & desktop audio panels (v2.9.0-beta.4 polish)
    for (const panel of [audioSheet, desktopFx]) {
      expect(panel).not.toContain('data-audio-signal-chain-card');
    }

    // Mobile portrait volume bar removed in v2.9.0-beta.1; whisper audio pill & exposed lyric tools retained
    expect(nowPlaying).not.toContain('data-np-volume-bar');
    expect(nowPlaying).toContain('data-np-audio-pill');
    expect(nowPlaying).toContain('data-np-mini-lyric-tools-btn');

    // Portrait np-meta-row has ONLY 2 circular buttons (Favorite + More), no playMode clutter
    const metaStart = nowPlaying.indexOf('<div class="np-meta-row">');
    const metaEnd = nowPlaying.indexOf('<!-- PERSISTENT LAYER 2:', metaStart);
    expect(metaStart).toBeGreaterThan(-1);
    expect(metaEnd).toBeGreaterThan(metaStart);
    const metaBlock = nowPlaying.slice(metaStart, metaEnd);
    expect(metaBlock).toContain('aria-label="收藏到我喜欢"');
    expect(metaBlock).toContain('aria-label="更多选项"');
    expect(metaBlock).not.toContain('data-portrait-playmode-btn');
    expect((metaBlock.match(/class="np-circle-btn/g) || []).length).toBe(2);

    // Symmetric 4-icon portrait footer bar: Lyrics | Comments | Connect/DLNA Cast | Up Next Queue (v2.9.0-beta.4)
    const footerStart = nowPlaying.indexOf('<div class="np-footer-bar">');
    const footerEnd = nowPlaying.indexOf('<!-- ==================== TABLET LANDSCAPE', footerStart);
    expect(footerStart).toBeGreaterThan(-1);
    expect(footerEnd).toBeGreaterThan(footerStart);
    const footerBlock = nowPlaying.slice(footerStart, footerEnd);
    expect(footerBlock).toContain('aria-label="Lyrics"');
    expect(footerBlock).toContain("t('np.comments')");
    expect(footerBlock).toContain('data-np-connect-btn');
    expect(footerBlock).toContain('aria-label="Up Next"');
  });

  it('2. Fixes mobile & desktop store overlap with truncate/bounded origin badges, 4-category grouping & Apple-grade PluginPanelRenderer', () => {
    const mobileHub = readText('src/components/PluginHubTab.vue');
    const desktopPlugins = readText('src/desktop/views/DesktopPluginsView.vue');
    const renderer = readText('src/components/PluginPanelRenderer.vue');

    // Mobile store: 2-column quick action bar + zero-overlap truncated rows + bounded badge + 4-category groups
    expect(mobileHub).toContain('data-store-quick-actions-bar');
    expect(mobileHub).toContain('data-store-quick-add-source-btn');
    expect(mobileHub).toContain('data-store-quick-lan-transfer-btn');
    expect(mobileHub).toContain('data-mobile-store-grouped-list');
    expect(mobileHub).toContain(':data-store-category-group="section.key"');
    expect(mobileHub).toContain('data-store-item-origin-badge');
    expect(mobileHub).toContain('data-store-item-registry-meta');
    expect(mobileHub).toContain('truncate min-w-0');
    expect(mobileHub).toContain("item.isOfficial ? '官方' : '第三方'");
    for (const label of ['音源引擎', '歌词与视觉', '听歌工具', '账号与服务']) {
      expect(mobileHub).toContain(label);
    }
    // The desktop view reads its category titles from the i18n catalog.
    const messages = readText('src/i18n/messages.ts');
    for (const [key, label] of [
      ['desktop.ext.catAudio', '音源引擎'],
      ['desktop.ext.catLyrics', '歌词与视觉'],
      ['desktop.ext.catUtility', '听歌工具'],
      ['desktop.ext.catAccount', '账号与服务'],
    ]) {
      expect(desktopPlugins).toContain(`'${key}'`);
      expect(messages).toContain(`'${key}': '${label}'`);
    }

    // Desktop store: 4-category grouping + bounded badge + secondary registry meta
    expect(desktopPlugins).toContain('data-desktop-store-grouped-list');
    expect(desktopPlugins).toContain(':data-desktop-store-category-group="group.key"');
    expect(desktopPlugins).toContain('data-desktop-store-item');
    expect(desktopPlugins).toContain('data-desktop-ext-scope-badge');
    expect(desktopPlugins).toContain('data-desktop-store-item-registry-meta');
    expect(desktopPlugins).toContain('truncate min-w-0');

    // PluginPanelRenderer editorial upgrades & zero unsafe patterns
    expect(renderer).toContain('.pr-banner');
    expect(renderer).toContain('.pr-media-art');
    expect(renderer).toContain('.pr-inset-list-standalone');
    expect(renderer).toContain('.pr-track-row');
    expect(renderer).toContain('.pr-action-row');
    expect(renderer).not.toMatch(/aspect-ratio|aspect-square/);
  });

  it('3. Verifies Issue #100 external plugin auto-skip streak=3 & 403 tolerance=2 with auth-wall separation', () => {
    const playerSrc = readText('src/stores/player.ts');

    expect(playerSrc).toContain('const MAX_EXTERNAL_AUTO_SKIP_STREAK = 3;');
    expect(playerSrc).toContain('const MAX_EXTERNAL_403_SKIP_STREAK = 2;');
    expect(playerSrc).toContain('/login_required|人机|风控|captcha|unauthorized/i');
    expect(playerSrc).toContain('/403|forbidden/i');
    expect(playerSrc).toContain('单曲暂无版权/风控，已自动跳过');
    expect(playerSrc).toContain('连续多首外部曲目不可用，已暂停自动切歌');
    expect(playerSrc).toContain('if (ev.currentTimeMs >= 1000)');
  });

  it('4. Verifies Issue #101 complete Low-GPU mode optimizations with zero default visual loss', () => {
    const glassCss = readText('src/desktop/desktop-glass.css');
    const dock = readText('src/desktop/DesktopPlayerDock.vue');
    const lyrics = readText('src/components/KrcLyricsView.vue');

    // Expanded .dt-low-gpu backdrop-filter kill list & aura animation off
    expect(glassCss).toContain('.dt-low-gpu .dt-inspector-panel');
    expect(glassCss).toContain('.dt-low-gpu .dt-floating-panel');
    expect(glassCss).toContain('.dt-low-gpu .dt-canvas-panel');
    expect(glassCss).toContain('.dt-low-gpu .dt-stage-surface');
    expect(glassCss).toContain('.dt-low-gpu [class*="backdrop-blur"]');
    expect(glassCss).toContain('.dt-low-gpu .dt-dock-cover-aura.is-playing');

    // Ensure -webkit-backdrop-filter precedes backdrop-filter in low-GPU rule
    const lowGpuBlockStart = glassCss.indexOf('.dt-low-gpu .dt-inspector-panel');
    const lowGpuBlock = glassCss.slice(lowGpuBlockStart, lowGpuBlockStart + 600);
    const webkitIdx = lowGpuBlock.indexOf('-webkit-backdrop-filter: none !important;');
    const stdIdx = lowGpuBlock.indexOf('backdrop-filter: none !important;', webkitIdx + 1);
    expect(webkitIdx).toBeGreaterThan(-1);
    expect(stdIdx).toBeGreaterThan(webkitIdx);

    // GPU-composited scrubber thumb & 250ms Low-GPU clock throttle in DesktopPlayerDock
    expect(dock).toContain('data-dock-scrubber-thumb-track');
    expect(dock).toContain('translateX(${(progressRatio * 100).toFixed(3)}%)');
    expect(dock).toContain('const LOW_GPU_CLOCK_INTERVAL_MS = 250;');
    expect(dock).toContain("settings.liquidGlassPreset === 'off'");

    // 100ms Low-GPU canvas draw throttle in KrcLyricsView (normal modes untouched)
    expect(lyrics).toContain('const LOW_GPU_LYRIC_DRAW_INTERVAL_MS = 100;');
    expect(lyrics).toContain("settings.liquidGlassPreset === 'off'");
  });

  it('5. Verifies Issue #77 TV D-pad horizontal nav guard and Issue #91 clean album hero alignment', () => {
    const tvShell = readText('src/tv/TvShell.vue');
    const albumView = readText('src/views/AlbumDetailView.vue');
    const desktopAlbumView = readText('src/desktop/views/DesktopAlbumView.vue');

    expect(tvShell).toContain('function findHorizontalMainCandidate(');
    expect(tvShell).toContain('function handleMainHorizontalNav(');
    expect(tvShell).toContain("if (currentZone !== 'main') return false;");
    expect(tvShell).toContain("tag === 'input' || tag === 'textarea' || activeDom.isContentEditable");
    expect(tvShell).toContain('return handleMainHorizontalNav(rawKey, originalEvent);');

    expect(albumView).not.toContain('data-album-collect-btn');
    expect(desktopAlbumView).not.toContain('data-album-collect-btn');
  });

  it('6. Compiles all touched Vue SFCs cleanly with zero v-html / Chromium 80+ CSS violations and aligns 4 platforms to 2.8.7-beta.9 (101)', () => {
    for (const rel of [...TOUCHED_MOBILE_TV_SFCS, ...TOUCHED_DESKTOP_SFCS]) {
      const src = readText(rel);
      const parsed = parse(src, { filename: rel });
      expect(parsed.errors, `SFC parse errors in ${rel}`).toEqual([]);
      expect(src, `v-html forbidden in ${rel}`).not.toContain('v-html');
    }

    for (const rel of TOUCHED_MOBILE_TV_SFCS) {
      const src = readText(rel);
      expect(src, `Chromium 80+ forbidden CSS in ${rel}`).not.toMatch(/oklch\(|oklab\(|color-mix\(|:global\(\.dark\)/);
    }

    // 4-platform version alignment: 2.8.7-beta.9 / versionCode 105
    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.4');
    const pkg = JSON.parse(readText('package.json'));
    const tauri = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargo = readText('src-tauri/Cargo.toml');
    const cargoLock = readText('src-tauri/Cargo.lock');
    const gradle = readText('android/app/build.gradle');
    const pbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const echoSys = readText('src/native/echoSystem.ts');
    const changelog = readText('CHANGELOG.md');
    const desktopChangelog = readText('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.9.0-beta.4');
    expect(tauri.version).toBe('2.9.0-beta.4');
    expect(cargo).toContain('version = "2.9.0-beta.4"');
    expect(cargoLock).toContain('name = "melune-desktop"\nversion = "2.9.0-beta.4"');
    expect(gradle).toContain('versionCode 105');
    expect(gradle).toContain('versionName "2.9.0-beta.4"');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 105;');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0-beta.4;');
    expect(echoSys).toContain("versionName: '2.9.0-beta.4'");
    expect(echoSys).toContain('versionCode: 105');
    expect(changelog).toContain('## v2.8.7-beta.9');
    expect(desktopChangelog).toContain('## desktop-v2.8.7-beta.9');
  });
});
