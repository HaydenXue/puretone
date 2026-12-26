import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import { parse as parseSfc, compileTemplate } from 'vue/compiler-sfc';
import { getOpticalProfile } from '@/utils/liquidGlassLens';
import { computeLiquidGlassVars } from '@/utils/liquidGlassTheme';
import { resolveActiveShellMode } from '@/platform/runtime';

const ROOT = process.cwd();
const read = (rel: string) => fs.readFileSync(path.resolve(ROOT, rel), 'utf8');

describe('MELUNE v2.9.0-beta.3 Real-Device Polish Suite (12 Items)', () => {
  it('1. Restores crystal water-droplet optical refraction on mobile (preBlur 2.5px) & macOS Tahoe frosted water-droplet on PC dock (preBlur 14px)', () => {
    for (const variant of ['capsule', 'pill'] as const) {
      const profile = getOpticalProfile('crystal', variant);
      expect(profile).not.toBeNull();
      expect(profile!.preBlur).toBeLessThanOrEqual(3.0);
      expect(profile!.strength).toBeGreaterThanOrEqual(2.2);
      expect(profile!.dispersion).toBeGreaterThanOrEqual(0.95);
    }

    const dockProfile = getOpticalProfile('crystal', 'dock');
    expect(dockProfile).not.toBeNull();
    expect(dockProfile!.preBlur).toBeGreaterThanOrEqual(12.0);
    expect(dockProfile!.strength).toBeGreaterThanOrEqual(2.2);
    expect(dockProfile!.dispersion).toBeGreaterThanOrEqual(0.9);

    const dtGlassCss = read('src/desktop/desktop-glass.css');
    expect(dtGlassCss).toContain('rgba(255, 255, 255, 0.78)');
    expect(dtGlassCss).toContain('opacity: 0.90');
    // Guard against ::before collision with .lg-spotlight-surface::before (idle opacity: 0)
    expect(dtGlassCss).not.toContain('.dt-player-dock[data-optical-lens="1"]::before');

    for (const isDark of [false, true]) {
      const vars = computeLiquidGlassVars('crystal', isDark);
      expect(vars['--lg-blur']).toBe('16px');
      expect(Number(vars['--lg-veil-opacity'])).toBeLessThanOrEqual(0.15);
      expect(Number(vars['--lg-refract-veil-opacity'])).toBeLessThanOrEqual(0.12);
    }

    const settingsSrc = read('src/stores/settings.ts');
    expect(settingsSrc).toContain('enableOpticalGlassRefraction: true');
    expect(settingsSrc).toContain('opticalGlassRefractionMigratedV290');
  });

  it('2. Eliminates Android Skia 256x256 tile cutouts and multi-tab sheet flicker', () => {
    const css = read('src/styles/apple-music.css');
    const sheetPanelBlock = css.match(/\.lg-sheet-panel\s*\{[^}]*\}/)?.[0] || '';
    const scrimBlock = css.match(/\.lg-scrim\s*\{[^}]*\}/)?.[0] || '';
    expect(sheetPanelBlock).toContain('background-color: var(--lg-sheet-bg)');
    expect(sheetPanelBlock).not.toContain('contain: layout paint');
    expect(scrimBlock).not.toContain('contain: layout paint');

    // .lg-modal uses scrim background-color fade (never parent opacity fade over opaque panels)
    const modalBlock = css.slice(
      css.indexOf('.lg-modal-enter-active'),
      css.indexOf('/* Centered Dialog Modal Transition'),
    );
    expect(modalBlock).toContain('background-color: transparent !important');

    // .pt-pane uses opaque backing so outgoing & incoming panes never ghost-blend
    const ptPaneBlock = css.match(/\.pt-pane\s*\{[^}]*\}/)?.[0] || '';
    expect(ptPaneBlock).toContain('background-color: var(--lg-sheet-bg)');

    // AccountVipSheet uses lazy v-show tabs without SourceWorkspacePill clutter
    const accountSrc = read('src/components/AccountVipSheet.vue');
    expect(accountSrc).toContain('visitedTabs');
    expect(accountSrc).not.toContain('SourceWorkspacePill');
    expect(accountSrc).not.toContain('useApplePaneTransition');
  });

  it('3. Decouples pure Comments sheet, adds metadata strip to SongActionSheet & removes Audio Signal Chain cards', () => {
    const commentsSrc = read('src/components/SongCommentsSheet.vue');
    expect(commentsSrc).toContain('data-comments-pure-body');
    expect(commentsSrc).not.toContain('data-comments-main-tabs');
    expect(commentsSrc).not.toContain('detailsScrollRef');

    const actionSrc = read('src/components/SongActionSheet.vue');
    expect(actionSrc).toContain('data-song-action-meta-strip');
    expect(actionSrc).toContain('songPeakQualityText');

    const audioSheetSrc = read('src/components/AudioEffectSheet.vue');
    expect(audioSheetSrc).not.toContain('data-audio-signal-chain-card');
    expect(audioSheetSrc).toContain('data-audio-dlna-entry');

    const desktopFxSrc = read('src/desktop/components/DesktopAudioFxPopover.vue');
    expect(desktopFxSrc).not.toContain('data-audio-signal-chain-card');
  });

  it('4. Refines NowPlayingSheet (removes top-left lock, centers 2-line lyrics, consolidates DLNA & pauses fluid bg)', () => {
    const npSrc = read('src/components/NowPlayingSheet.vue');
    expect(npSrc).not.toContain('data-np-side-lying-lock-btn');
    expect(npSrc).not.toContain('toggleSideLyingLock');
    expect(npSrc).toContain('np-cover-lyrics-line w-full text-center');
    expect(npSrc).toContain('np-cover-lyrics-sub w-full text-center');
    expect(npSrc).toContain('ui.connectSheetOpen ||');
    // Footer connect button no longer hijacks non-connect mode into direct DLNA Cast
    const handlerStart = npSrc.indexOf('function handleFooterConnectAction()');
    const handlerEnd = npSrc.indexOf('function toggleLyricsAppearanceDrawer()', handlerStart);
    const handlerBody = npSrc.slice(handlerStart, handlerEnd);
    expect(handlerBody).not.toContain('dlnaSupported.value && !plugins.hasDeviceConnectCapability');
  });

  it('5. Redesigns 3D Cover Flow & Cover Wall in Apple Studio Minimal Gallery style with auto-hiding HUD', () => {
    const cfSrc = read('src/components/CoverFlowStage.vue');
    expect(cfSrc).not.toContain('cf-top-title');
    expect(cfSrc).toContain('resolveTargetStudioColors');
    expect(cfSrc).toContain('tracePerspectiveRoundedQuad');

    const mosaicSrc = read('src/components/FoliaCanvasMosaicStage.vue');
    expect(mosaicSrc).toContain('buildUniqueMosaicArtworkPool');
    expect(mosaicSrc).toContain('deduplicateMosaicGridLayout');
    expect(mosaicSrc).toContain('HUD_AUTO_HIDE_MS');

    const landscapeSrc = read('src/components/LandscapeStudioStage.vue');
    expect(landscapeSrc).toContain("mode === 'studio' || mode === 'mosaic'");
  });

  it('6. Compiles all touched SFCs cleanly with zero forbidden WebView CSS and verifies 10-plugin official registry', () => {
    const sfcs = [
      'src/components/AccountVipSheet.vue',
      'src/components/SongCommentsSheet.vue',
      'src/components/SongActionSheet.vue',
      'src/components/AudioEffectSheet.vue',
      'src/desktop/components/DesktopAudioFxPopover.vue',
      'src/components/NowPlayingSheet.vue',
      'src/components/CoverFlowStage.vue',
      'src/components/FoliaCanvasMosaicStage.vue',
      'src/components/LandscapeStudioStage.vue',
    ];
    for (const rel of sfcs) {
      const src = read(rel);
      expect(src, `${rel} must not contain v-html`).not.toContain('v-html');
      expect(src, `${rel} must not leak private repo names`).not.toMatch(/xhd796626|music-ext-lab|audio-sources-v2/i);
      const parsed = parseSfc(src, { filename: rel });
      expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
      if (parsed.descriptor.template) {
        const tpl = compileTemplate({
          source: parsed.descriptor.template.content,
          filename: rel,
          id: `v290b3p-${rel.replace(/[^a-z0-9]/gi, '_')}`,
        });
        expect(tpl.errors, `${rel} template compile errors`).toEqual([]);
      }
    }

    const regPath = path.resolve(ROOT, '../melune-plugins/melune-registry.json');
    if (fs.existsSync(regPath)) {
      const reg = JSON.parse(fs.readFileSync(regPath, 'utf8'));
      const ids = reg.plugins.map((p: any) => p.id);
      expect(ids).toHaveLength(10);
      expect(ids).not.toContain('melune-folia');
      const lyricCleaner = reg.plugins.find((p: any) => p.id === 'melune-lyric-cleaner');
      expect(lyricCleaner?.version).toBe('2.1.0');
    }
  });

  it('7. Round 2 real-device fixes: hides redundant stats cards, gates Connect footer icon, eliminates font/tab flicker & hardens standalone TV edition', () => {
    // 1. ListeningStatsChart hides official duration sync strip & soundscape source bar while player.ts retains silent sync
    const statsChartSrc = read('src/components/ListeningStatsChart.vue');
    expect(statsChartSrc).not.toContain('data-official-kugou-duration-sync');
    expect(statsChartSrc).not.toContain('data-stats-soundscape-card');
    expect(read('src/stores/player.ts')).toContain('syncOfficialKugouDuration');

    // 2. NowPlayingSheet hides footer Connect icon when melune-connect is not installed and not casting
    const npSrc = read('src/components/NowPlayingSheet.vue');
    expect(npSrc).toContain('v-if="plugins.hasDeviceConnectCapability || player.isCasting || isIosAirPlayAvailable"');

    // 3. Zero-flicker font & tab transitions across SegmentedControl, AudioEffectSheet, SongCommentsSheet, AccountVipSheet, AppShell
    const css = read('src/styles/apple-music.css');
    const segBtnBlock = css.match(/\.pt-seg-btn\s*\{[^}]*\}/)?.[0] || '';
    expect(segBtnBlock).toContain('transform: translateZ(0)');
    expect(css).toContain('opacity: 1 !important');

    const audioSrc = read('src/components/AudioEffectSheet.vue');
    expect(audioSrc).toContain('translate3d(${idx * 100}%, 0, 0)');
    expect(audioSrc).not.toContain('font-weight: 700;');

    const cmtSrc = read('src/components/SongCommentsSheet.vue');
    expect(cmtSrc).toContain('cmt-filter-pill');
    expect(cmtSrc).not.toContain('opacity-55');

    const accSrc = read('src/components/AccountVipSheet.vue');
    expect(accSrc).toContain('accPaneReveal');
    expect(accSrc).toContain('leavingTab');

    // 4. Standalone TV edition hard-locked, zero plugins/form-factor, built-in Connect, 5% overscan & D-Pad OTA modal
    expect(
      resolveActiveShellMode({
        override: 'mobile',
        detected: 'phone',
        edition: 'tv',
      }),
    ).toBe('tv');

    const settingsSrc = read('src/components/SettingsTabPanel.vue');
    const ffBlock = settingsSrc.slice(
      settingsSrc.indexOf('const formFactorOptions'),
      settingsSrc.indexOf('const currentChangelogBody'),
    );
    expect(ffBlock).not.toContain("id: 'tv'");

    const appSrc = read('src/App.vue');
    expect(appSrc).toContain('nativeEdition');
    expect(appSrc).toContain('<UpdateModal v-else-if="mountedOverlays.update && !tvMode" />');

    const tvSrc = read('src/tv/TvShell.vue');
    expect(tvSrc).not.toContain('data-tv-plugins-tab');
    expect(tvSrc).not.toContain('selectTvFormFactor');
    expect(tvSrc).not.toContain('界面形态切换');
    expect(tvSrc).toContain('data-tv-connect-card');
    expect(tvSrc).toContain('data-tv-update-modal');

    const tvCss = read('src/tv/tv-stage.css');
    expect(tvCss).toContain('clamp(32px, 4.8vw, 56px)');
    expect(tvCss).toContain('scale(1.032)');
  });
});
