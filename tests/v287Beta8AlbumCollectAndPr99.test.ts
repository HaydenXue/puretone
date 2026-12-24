import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { parse } from 'vue/compiler-sfc';
import {
  extractAlbumIdFromCollectionGid,
  inferCollectionSource,
} from '@/services/kugou/kugouEngine';
import { enUS, zhCN, zhTW } from '@/i18n/messages';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const ROOT = process.cwd();
const readText = (rel: string) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

describe('MELUNE v2.8.7-beta.8 — Issue #91 Album Re-Collection (source=2), Community PR #99 & 4-Platform Alignment', () => {
  it('1. Correctly infers KuGou album collection source=2 and extracts album ID from collection_2_* GIDs (#91)', () => {
    expect(inferCollectionSource('collection_2_960303_2_0')).toBe(2);
    expect(inferCollectionSource('collection_3_12345_1_0', 2)).toBe(2);
    expect(inferCollectionSource('collection_3_12345_1_0', 1)).toBe(1);
    expect(inferCollectionSource('collection_3_12345_1_0')).toBe(1);
    expect(inferCollectionSource('', 2)).toBe(2);

    expect(extractAlbumIdFromCollectionGid('collection_2_960303_2_0')).toBe('960303');
    expect(extractAlbumIdFromCollectionGid('collection_2_551234')).toBe('551234');
    expect(extractAlbumIdFromCollectionGid('collection_3_960303_1_0')).toBe('');
  });

  it('2. Preserves sticky collection metadata in PlaylistDetailView and adds native album collect button in AlbumDetailView (#91)', () => {
    const plView = readText('src/views/PlaylistDetailView.vue');
    const albumView = readText('src/views/AlbumDetailView.vue');
    const desktopAlbumView = readText('src/desktop/views/DesktopAlbumView.vue');
    const heroView = readText('src/desktop/DesktopPlaylistHero.vue');

    expect(plView).toContain('stickyCollectionSource');
    expect(plView).toContain('source: stickyCollectionSource.value');
    expect(albumView).toContain('data-album-collect-btn');
    expect(albumView).toContain('source: 2');
    expect(desktopAlbumView).toContain('data-album-collect-btn');
    expect(desktopAlbumView).toContain('source: 2');
    expect(heroView).toContain('<slot name="extra-actions" />');

    for (const rel of [
      'src/views/PlaylistDetailView.vue',
      'src/views/AlbumDetailView.vue',
      'src/desktop/views/DesktopAlbumView.vue',
      'src/desktop/DesktopPlaylistHero.vue',
      'src/components/AudioEngineSettingsPanel.vue',
    ]) {
      const parsed = parse(readText(rel), { filename: rel });
      expect(parsed.errors, `SFC parse errors in ${rel}`).toEqual([]);
    }
  });

  it('3. Verifies Community PR #99 cellular quality i18n keys & 100% 3-locale parity across zh-CN, zh-TW, and en', () => {
    const cnKeys = Object.keys(zhCN).sort();
    const twKeys = Object.keys(zhTW).sort();
    const enKeys = Object.keys(enUS).sort();

    expect(twKeys).toEqual(cnKeys);
    expect(enKeys).toEqual(cnKeys);
    expect(enUS['settings.cellularQuality.mobileTitle']).toBe('Default quality on mobile data');
    expect(zhTW['settings.cellularQuality.mobileTitle']).toBe('行動網路預設音質');
    expect(enUS['settings.audioEngine.dspBypassed']).toBe('DSP bypassed');
  });

  it('4. Aligns all 4-platform descriptors and changelogs to 2.8.7-beta.8 (versionCode 100) with contributor credit', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.8.7-beta.8');
    const pkg = JSON.parse(readText('package.json'));
    const tauri = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargo = readText('src-tauri/Cargo.toml');
    const cargoLock = readText('src-tauri/Cargo.lock');
    const gradle = readText('android/app/build.gradle');
    const pbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const changelog = readText('CHANGELOG.md');
    const desktopChangelog = readText('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.8.7-beta.8');
    expect(tauri.version).toBe('2.8.7-beta.8');
    expect(cargo).toContain('version = "2.8.7-beta.8"');
    expect(cargoLock).toContain('name = "melune-desktop"\nversion = "2.8.7-beta.8"');
    expect(gradle).toContain('versionCode 100');
    expect(gradle).toContain('versionName "2.8.7-beta.8"');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 100;');
    expect(pbx).toContain('MARKETING_VERSION = 2.8.7-beta.8;');
    expect(changelog).toContain('## v2.8.7-beta.8');
    expect(changelog).toContain('@kestrenuke');
    expect(desktopChangelog).toContain('## desktop-v2.8.7-beta.8');
    expect(desktopChangelog).toContain('@kestrenuke');
  });
});
