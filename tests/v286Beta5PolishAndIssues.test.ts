import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { layoutLyricLines } from '@/utils/lyricCanvasEngine';
import { pickLatestFavoriteCover } from '@/stores/playlists';
import {
  APP_QQ_CHAT_GROUP,
  APP_QQ_NOTICE_GROUP,
  FALLBACK_APP_VERSION,
} from '@/services/update/updateService';
import type { LyricLine, Song } from '@/types/music';

const ROOT = path.resolve(__dirname, '..');

function readRel(relPath: string): string {
  return fs.readFileSync(path.join(ROOT, relPath), 'utf8');
}

describe('MELUNE v2.8.6-beta.5 — 3D CoverFlow Zero-Flicker, 6 Issue Fixes, Slim About & Official QQ Groups', () => {
  it('1. Locks 3D CoverFlow compositor layers and persistent vinyl anchor to prevent center-crossing flicker', () => {
    const cf = readRel('src/components/CoverFlowStage.vue');
    expect(cf).toContain('cf-center-vinyl-anchor');
    expect(cf).toContain('bindSlotElement');
    // No transform: none toggling at center crossing (prevents GPU RenderSurface re-creation flash)
    expect(cf).not.toMatch(/style\.transform\s*=\s*['"]none['"]/);
    expect(cf).toContain('translate3d(0, 0, 0)');
    expect(cf).toContain('Math.round(Math.abs(offset) * 4)');
  });

  it('2. Fixes Issue #34 (desktop-only hover seek pill + clean hide when off) and Issue #54 (centered mobile lyric font stability)', () => {
    const krc = readRel('src/components/KrcLyricsView.vue');
    expect(krc).toContain('canUseHoverSeekPill');
    expect(krc).toContain('(hover: hover) and (pointer: fine)');
    expect(krc).toContain("settings.lyricSeekMode !== 'off'");
    expect(krc).not.toContain('.krc-centerline-');

    // Issue #54 behavioral check: toggling align="center" on mobile portrait must NOT jump font size!
    const sampleLines: LyricLine[] = [
      {
        startMs: 0,
        endMs: 4000,
        text: '音乐终会停止，余音却可以绵延。',
        words: [{ startMs: 0, durationMs: 4000, text: '音乐终会停止，余音却可以绵延。' }],
      },
    ];
    const common = {
      viewportWidth: 390,
      viewportHeight: 680,
      fontSize: 'standard' as const,
      lineSpacing: 'normal' as const,
      fontFamily: 'system' as const,
      showTranslation: false,
      showRomanization: false,
      centered: false,
    };
    const mockMeasure = (text: string, font: string) => {
      const m = /(\d+(?:\.\d+)?)px/.exec(font);
      const px = m ? Number(m[1]) : 24;
      return text.length * px * 0.6;
    };
    const leftLayout = layoutLyricLines(sampleLines, { ...common, align: 'left' }, mockMeasure);
    const centerLayout = layoutLyricLines(sampleLines, { ...common, align: 'center' }, mockMeasure);
    expect(centerLayout.metrics.mainFontSize).toBe(leftLayout.metrics.mainFontSize);
    expect(centerLayout.lines[0].height).toBe(leftLayout.lines[0].height);
  });

  it('3. Fixes Issue #56 (TV/Car multi-level hardware back stack) and Issue #57 (mobile static poster preview without HWUI tearing)', () => {
    const uiStore = readRel('src/stores/ui.ts');
    const appVue = readRel('src/App.vue');
    const tvShell = readRel('src/tv/TvShell.vue');
    const carShell = readRel('src/car/CarShell.vue');
    const posterModal = readRel('src/components/LyricPosterModal.vue');

    expect(uiStore).toContain('registerShellBackHandler');
    expect(uiStore).toContain('dispatchShellBack');
    expect(appVue).toContain('ui.dispatchShellBack()');
    expect(tvShell).toContain('handleTvBackPress');
    expect(tvShell).toContain('ui.registerShellBackHandler(handleTvBackPress)');
    expect(carShell).toContain('handleCarBackPress');
    expect(carShell).toContain('ui.registerShellBackHandler(handleCarBackPress)');

    expect(posterModal).toContain('data-mobile-poster-preview-box');
    expect(posterModal).toContain('data-mobile-poster-preview-img');
    expect(posterModal).toContain('mobilePreviewUrl');
  });

  it('4. Fixes Issue #58 (Favorites cover tracks newest liked song) and Issue #55 (prominent remove button + OriginOS notification contrast)', () => {
    const oldest: Song = {
      id: '1',
      hash: 'AAA111',
      fileId: 101,
      addedAt: 1700000000,
      title: 'Old Song',
      artist: 'A',
      album: 'Al',
      duration: 200,
      coverUrl: 'https://cdn.example/old.jpg',
    };
    const newest: Song = {
      id: '2',
      hash: 'BBB222',
      fileId: 205,
      addedAt: 1760000000,
      title: 'Newest Song',
      artist: 'B',
      album: 'Al2',
      duration: 210,
      coverUrl: 'https://cdn.example/newest.jpg',
    };
    expect(pickLatestFavoriteCover([oldest, newest])).toBe('https://cdn.example/newest.jpg');

    const playlistsStore = readRel('src/stores/playlists.ts');
    const playerStore = readRel('src/stores/player.ts');
    const libView = readRel('src/views/LibraryView.vue');
    const plDetail = readRel('src/views/PlaylistDetailView.vue');
    expect(playlistsStore).toContain('FAVORITE_COVER_PREFIX');
    expect(playlistsStore).toContain('updateFavoriteCover');
    expect(playerStore).toContain('updateFavoriteCover');
    expect(libView).toContain('favoriteCoverUrl');
    expect(plDetail).toContain('storePlaylist.value?.coverUrl');

    // Issue #55: SongActionSheet prominent remove + hash fallback + OriginOS luminance ceiling
    const sheet = readRel('src/components/SongActionSheet.vue');
    const addIdx = sheet.indexOf('@click="openAddToPlaylist"');
    const removeIdx = sheet.indexOf('data-song-action-remove-playlist');
    const commentsIdx = sheet.indexOf('@click="openComments"');
    expect(removeIdx).toBeGreaterThan(addIdx);
    expect(removeIdx).toBeLessThan(commentsIdx);
    expect(sheet).toContain('song.value?.fileId || song.value?.hash');

    const kt = readRel('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(kt).toContain('coerceIn(18, 148)');
    expect(kt).toContain('outLuma > 116.0');
  });

  it('5. Slims About brand cards across all 4 shells and displays official QQ groups (1136216873 / 1140527028)', () => {
    expect(APP_QQ_CHAT_GROUP).toBe('1136216873');
    expect(APP_QQ_NOTICE_GROUP).toBe('1140527028');

    const desktopAbout = readRel('src/desktop/components/DesktopAboutBrandCard.vue');
    const tvCarAbout = readRel('src/components/MeluneBrandAboutCard.vue');
    const mobileAbout = readRel('src/components/SettingsTabPanel.vue');
    const readmeZh = readRel('README.md');
    const readmeTw = readRel('README.zh-TW.md');

    expect(desktopAbout).not.toContain('data-brand-philosophy');
    expect(desktopAbout).not.toContain('color-mix(');
    expect(desktopAbout).toContain('data-about-qq-groups');
    expect(desktopAbout).toContain('APP_QQ_CHAT_GROUP');
    expect(desktopAbout).toContain('APP_QQ_NOTICE_GROUP');

    expect(tvCarAbout).not.toContain('ml-brand-philosophy');
    expect(tvCarAbout).toContain('音乐终会停止，余音却可以绵延。');
    expect(tvCarAbout).toContain('APP_QQ_CHAT_GROUP');
    expect(tvCarAbout).toContain('APP_QQ_NOTICE_GROUP');

    expect(mobileAbout).toContain('data-about-qq-groups');
    expect(mobileAbout).toContain('APP_QQ_CHAT_GROUP');
    expect(mobileAbout).toContain('APP_QQ_NOTICE_GROUP');

    expect(readmeZh).toContain('1136216873');
    expect(readmeZh).toContain('1140527028');
    expect(readmeTw).toContain('1136216873');
    expect(readmeTw).toContain('1140527028');
  });

  it('6. Implements full vivo OriginOS Atomic Walkman / Island 4095 protocol, heart sync, 3 browse lists & OEM island guide', () => {
    const pub = readRel('android/app/src/main/java/com/xhd2005/puretone/player/ColorOsLyricsPublisher.kt');
    const svc = readRel('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    const sys = readRel('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    const settingsTs = readRel('src/stores/settings.ts');
    const settingsVue = readRel('src/components/SettingsTabPanel.vue');

    expect(pub).toContain('vivomusicmix.media.metadata.support_event');
    expect(pub).toContain('4095L');
    expect(pub).toContain('vivomusicmix.meida.extra.key.action');
    expect(pub).toContain('vivomusicmix.extra.lrc_change');
    expect(pub).toContain('vivomusicmix.extra.key.lyric');
    expect(pub).toContain('vivomusicmix.extra.key.meidia_id');
    expect(pub).toContain('ucar.media.metadata.LYRICS_STATUS');
    expect(pub).toContain('normalizeArtworkUriForMediaSession');

    expect(svc).toContain('setOverallRating(HeartRating(isCurrentFavorite))');
    expect(svc).toContain('vivomusicmix_current_list');
    expect(svc).toContain('vivomusicmix_favorite_list');
    expect(svc).toContain('vivomusicmix_local_list');
    expect(svc).toContain('override fun onSetMediaItems');
    expect(svc).toContain('republishVivoLyricsHeartbeatIfNeeded');
    expect(svc).toContain('private var lockScreenLyricsEnabled: Boolean = true');

    expect(sys).toContain('openIslandNotificationSettings');
    expect(sys).toContain('APP_NOTIFICATION_PROMOTION_SETTINGS');
    expect(sys).toContain('canPostPromotedNotifications');

    expect(settingsTs).toContain('showLockScreenLyrics: true');
    expect(settingsVue).toContain('data-island-guide-box');
    expect(settingsVue).toContain('data-island-guide-btn');
    expect(settingsVue).toContain('handleOpenIslandSettings');
  });

  it('7. Aligns all 4-platform version metadata & changelogs to 2.8.6-beta.5 (versionCode 89)', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.8.6-beta.5');

    const pkg = JSON.parse(readRel('package.json'));
    const tauriConf = JSON.parse(readRel('src-tauri/tauri.conf.json'));
    const cargoToml = readRel('src-tauri/Cargo.toml');
    const libRs = readRel('src-tauri/src/lib.rs');
    const gradle = readRel('android/app/build.gradle');
    const iosPbx = readRel('ios/App/App.xcodeproj/project.pbxproj');
    const clMobile = readRel('CHANGELOG.md');
    const clDesktop = readRel('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.8.6-beta.5');
    expect(tauriConf.version).toBe('2.8.6-beta.5');
    expect(cargoToml).toContain('version = "2.8.6-beta.5"');
    expect(libRs).toContain('version_code: 89');
    expect(gradle).toContain('versionCode 89');
    expect(gradle).toContain('versionName "2.8.6-beta.5"');
    expect(iosPbx).toContain('CURRENT_PROJECT_VERSION = 89;');
    expect(iosPbx).toContain('MARKETING_VERSION = 2.8.6-beta.5;');
    expect(clMobile).toContain('## v2.8.6-beta.5');
    expect(clDesktop).toContain('## desktop-v2.8.6-beta.5');
  });
});
