import fs from 'node:fs';
import path from 'node:path';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import { describe, expect, it } from 'vitest';
import { isLocalAudioSong, parseLocalEmbeddedOrPlainLyrics } from '@/services/playback/krcParser';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const rootDir = path.resolve(__dirname, '..');
const readText = (relPath: string) => fs.readFileSync(path.resolve(rootDir, relPath), 'utf8');

function assertValidSfcTemplate(relPath: string) {
  const source = readText(relPath);
  const { descriptor, errors } = parseSfc(source, { filename: relPath });
  expect(errors, `SFC parse errors in ${relPath}`).toHaveLength(0);
  if (descriptor.template) {
    const compiled = compileTemplate({
      source: descriptor.template.content,
      filename: relPath,
      id: relPath,
    });
    expect(compiled.errors, `Template compile errors in ${relPath}`).toHaveLength(0);
  }
}

describe('MELUNE v2.8.6-beta.1 — UI Redesign & 13 Community Issues Closure', () => {
  it('1. Mobile LibraryView uses compact 2-col hero + side-by-side Cloud & Followed Artists utility tiles with full i18n', () => {
    assertValidSfcTemplate('src/views/LibraryView.vue');
    const libSrc = readText('src/views/LibraryView.vue');
    expect(libSrc).toContain('data-library-quick-cards');
    expect(libSrc).toContain('data-library-cloud-entry');
    expect(libSrc).toContain('data-library-followed-artists-entry');
    expect(libSrc).toContain('lib-utility-tile');
    expect(libSrc).toContain("t('library.cloudDisk')");
    expect(libSrc).toContain("t('library.followedArtists')");
    // Old awkward truncated English label in template removed
    expect(libSrc).not.toContain('>Recently Played<');

    const i18nSrc = readText('src/i18n/messages.ts');
    expect(i18nSrc).toContain("'library.cloudDisk':");
    expect(i18nSrc).toContain("'library.followedArtists':");
  });

  it('2. Mobile Lyrics topbar is decluttered to 2 buttons + bottom half-sheet Aa drawer + bottom fade mask + SongActionSheet tools', () => {
    assertValidSfcTemplate('src/components/NowPlayingSheet.vue');
    assertValidSfcTemplate('src/components/LyricAppearancePopover.vue');
    assertValidSfcTemplate('src/components/SongActionSheet.vue');

    const npSrc = readText('src/components/NowPlayingSheet.vue');
    expect(npSrc).toContain('data-np-mini-fav-btn');
    expect(npSrc).toContain('data-np-mini-more-btn');
    // Old crowded topbar buttons moved into SongActionSheet
    expect(npSrc).not.toContain('data-np-lyrics-appearance-btn');
    expect(npSrc).not.toContain('data-np-lyrics-landscape-btn');
    expect(npSrc).toContain('ui.lyricAppearanceOpen');
    expect(npSrc).toContain('is-appearance-open');
    expect(npSrc).toContain('linear-gradient');

    const popSrc = readText('src/components/LyricAppearancePopover.vue');
    expect(popSrc).toContain('data-lyric-appearance-half-sheet');
    expect(popSrc).toContain('max-h-[42vh]');

    const actionSrc = readText('src/components/SongActionSheet.vue');
    expect(actionSrc).toContain('data-song-action-nowplaying-tools');
    expect(actionSrc).toContain('ui.lyricAppearanceOpen');
    expect(actionSrc).toContain('data-song-action-open-profile'); // Issue #43
    expect(actionSrc).toContain('reopenNowPlayingAfterArtistBack'); // Issue #39
  });

  it('3. Lyrics 4-mode anti-mistouch seek (#34), artist back-restore (#39) & landscape vinyl bubble fix (#41)', () => {
    assertValidSfcTemplate('src/components/KrcLyricsView.vue');
    assertValidSfcTemplate('src/components/LandscapeStudioStage.vue');
    assertValidSfcTemplate('src/layouts/AppShell.vue');

    const settingsSrc = readText('src/stores/settings.ts');
    expect(settingsSrc).toContain("export type LyricSeekMode = 'tap' | 'centerline' | 'longpress' | 'off'");
    expect(settingsSrc).toContain('lyricSeekMode');
    expect(settingsSrc).toContain('autoLandscapeNowPlaying');
    expect(settingsSrc).toContain('desktopLowGpuMode');

    const krcViewSrc = readText('src/components/KrcLyricsView.vue');
    expect(krcViewSrc).toContain('data-lyric-centerline-bar');
    expect(krcViewSrc).toContain('centerline');
    expect(krcViewSrc).toContain('longpress');
    expect(krcViewSrc).toContain('350');

    const stageSrc = readText('src/components/LandscapeStudioStage.vue');
    expect(stageSrc).toContain('@touchstart.stop');
    expect(stageSrc).toContain('@pointerdown.stop');

    const shellSrc = readText('src/layouts/AppShell.vue');
    expect(shellSrc).toContain('reopenNowPlayingAfterArtistBack');
  });

  it('4. Mobile Settings uses clean iOS 2-level directory navigation & Desktop Settings adds Low-GPU power saver (#37)', () => {
    assertValidSfcTemplate('src/components/SettingsTabPanel.vue');
    assertValidSfcTemplate('src/desktop/views/DesktopSettingsView.vue');
    assertValidSfcTemplate('src/desktop/DesktopShell.vue');
    assertValidSfcTemplate('src/desktop/components/DesktopSpectrumVisualizer.vue');
    assertValidSfcTemplate('src/components/FluidCoverBackground.vue');

    const mobileSettingsSrc = readText('src/components/SettingsTabPanel.vue');
    expect(mobileSettingsSrc).toContain('data-settings-root-directory');
    expect(mobileSettingsSrc).toContain('data-settings-subpage-header');
    expect(mobileSettingsSrc).toContain('data-settings-cat="appearance"');
    expect(mobileSettingsSrc).toContain('data-settings-cat="sources"');
    expect(mobileSettingsSrc).toContain('data-settings-cat="playback"');
    expect(mobileSettingsSrc).toContain('data-settings-cat="general"');
    expect(mobileSettingsSrc).toContain('data-settings-cat="system"');
    expect(mobileSettingsSrc).toContain('data-settings-cat="about"');
    expect(mobileSettingsSrc).toContain('lyricSeekMode');
    expect(mobileSettingsSrc).toContain('autoLandscapeNowPlaying');

    const dtSettingsSrc = readText('src/desktop/views/DesktopSettingsView.vue');
    expect(dtSettingsSrc).toContain('data-settings-low-gpu-toggle');
    expect(dtSettingsSrc).toContain('desktopLowGpuMode');
    expect(dtSettingsSrc).toContain('data-settings-sidebar-customizer-toggle');

    const dtSpecSrc = readText('src/desktop/components/DesktopSpectrumVisualizer.vue');
    expect(dtSpecSrc).toContain('desktopLowGpuMode');
    expect(dtSpecSrc).toContain('visibilitychange');

    const dtGlassCss = readText('src/desktop/desktop-glass.css');
    expect(dtGlassCss).toContain('.dt-low-gpu');
  });

  it('5. PluginPanelRenderer preserves toggle payload (#45) and supports native local file-picker (#44)', () => {
    assertValidSfcTemplate('src/components/PluginPanelRenderer.vue');
    const rendererSrc = readText('src/components/PluginPanelRenderer.vue');
    expect(rendererSrc).toContain('...(blk.payload || {}), id: blk.id, value: !blk.value');
    expect(rendererSrc).toContain('...(sub.payload || {}), id: sub.id, value: !sub.value');
    expect(rendererSrc).toContain("blk.type === 'file-picker'");
    expect(rendererSrc).toContain('data-plugin-file-picker');

    const typesSrc = readText('src/services/plugins/types.ts');
    expect(typesSrc).toContain("type: 'file-picker'");
  });

  it('6. CarShell embeds Plugins & Account with 10k local scan & zero right-clipping (#44 / D#36), TvShell gates touch focus bounce (D#36 / #38)', () => {
    assertValidSfcTemplate('src/car/CarShell.vue');
    assertValidSfcTemplate('src/tv/TvShell.vue');

    const carSrc = readText('src/car/CarShell.vue');
    expect(carSrc).toContain('data-car-plugins-page');
    expect(carSrc).toContain('data-car-account-page');
    expect(carSrc).toContain('limit: 10000');
    expect(carSrc).toContain('PluginHubTab');

    const carCss = readText('src/car/car-cockpit.css');
    expect(carCss).toContain('grid-template-columns: 76px 420px minmax(0, 1fr);');
    expect(carCss).toContain('justify-content: flex-start;');

    const tvSrc = readText('src/tv/TvShell.vue');
    expect(tvSrc).toContain('isRecentDpadNavigation');
    expect(tvSrc).toContain('data-tv-quick-form-factor');
    expect(tvSrc).toContain('data-tv-switch-car');
    expect(tvSrc).toContain('data-tv-switch-mobile');

    const htmlSrc = readText('index.html');
    expect(htmlSrc).toContain('Object.values');
    expect(htmlSrc).toContain('Object.entries');
  });

  it('7. Android ColorOS 17 lockscreen lyrics preservation (#45), Xiaomi media-card unlock (#40) & offline embedded local lyrics (#46)', () => {
    // Offline-first local lyrics parsing (timed LRC + plain static lyrics)
    expect(
      isLocalAudioSong({
        id: 'loc_1',
        hash: '',
        title: '晴天',
        artist: '周杰伦',
        album: '',
        duration: 269,
        coverUrl: '',
        resolvedUrl: 'content://media/external/audio/media/42',
      }),
    ).toBe(true);
    expect(
      isLocalAudioSong({
        id: 'kg_1',
        hash: 'abc',
        title: '晴天',
        artist: '周杰伦',
        album: '',
        duration: 269,
        coverUrl: '',
      }),
    ).toBe(false);

    const parsedTimed = parseLocalEmbeddedOrPlainLyrics('[00:01.00]窗外的麻雀\n[00:04.50]在电线杆上多嘴', 200);
    expect(parsedTimed?.source).toBe('local-embedded');
    expect(parsedTimed?.lines).toHaveLength(2);
    expect(parsedTimed?.lines[0].text).toBe('窗外的麻雀');

    const parsedPlain = parseLocalEmbeddedOrPlainLyrics('第一行纯文本歌词\n第二行纯文本歌词', 180);
    expect(parsedPlain?.source).toBe('local-embedded');
    expect(parsedPlain?.lines).toHaveLength(2);
    expect(parsedPlain?.lines[1].text).toBe('第二行纯文本歌词');

    const colorOsKt = readText('android/app/src/main/java/com/xhd2005/puretone/player/ColorOsLyricsPublisher.kt');
    expect(colorOsKt).toContain('activeLiveLyric: String = ""');
    expect(colorOsKt).toContain('fun republishIfNeeded()');

    const svcKt = readText('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(svcKt).toContain('ACTION_UNLOCK_DESKTOP_LYRICS');
    expect(svcKt).toContain('CMD_UNLOCK_DESKTOP_LYRICS');
    expect(svcKt).toContain('解锁歌词');
    expect(svcKt).toContain('republishIfNeeded()');

    const overlayKt = readText('android/app/src/main/java/com/xhd2005/puretone/overlay/DesktopLyricsOverlayManager.kt');
    expect(overlayKt).toContain('fun isLockedAndEnabled(context: Context): Boolean');
    expect(overlayKt).toContain('melune_desktop_lyrics_unlock_v2');
    expect(overlayKt).toContain('IMPORTANCE_DEFAULT');

    const tagParserKt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/LocalAudioTagParser.kt');
    expect(tagParserKt).toContain('fun extractEmbeddedLyrics(');
    expect(tagParserKt).toContain('parseFlacEmbeddedLyrics');
    expect(tagParserKt).toContain('parseId3v2EmbeddedLyrics');

    const sysKt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(sysKt).toContain('fun readLocalAudioLyrics(');

    const rustLocalMedia = readText('src-tauri/src/local_media.rs');
    expect(rustLocalMedia).toContain('echo_sys_read_local_audio_lyrics');
  });

  it('8. All 4-platform version descriptors align to 2.8.6-beta.1 / versionCode 85', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.8.6-beta.1');
    const pkg = JSON.parse(readText('package.json'));
    const tauriConf = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargoToml = readText('src-tauri/Cargo.toml');
    const gradle = readText('android/app/build.gradle');
    const iosPbx = readText('ios/App/App.xcodeproj/project.pbxproj');

    expect(pkg.version).toBe('2.8.6-beta.1');
    expect(tauriConf.version).toBe('2.8.6-beta.1');
    expect(cargoToml).toContain('version = "2.8.6-beta.1"');
    expect(gradle).toContain('versionCode 85');
    expect(gradle).toContain('versionName "2.8.6-beta.1"');
    expect(iosPbx).toContain('CURRENT_PROJECT_VERSION = 85;');
    expect(iosPbx).toContain('MARKETING_VERSION = 2.8.6-beta.1;');
  });
});
