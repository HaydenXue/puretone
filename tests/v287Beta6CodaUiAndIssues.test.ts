import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { parse as parseSfc, compileScript, compileTemplate } from 'vue/compiler-sfc';
import { ALL_MELUNE_PERMISSIONS } from '@/services/plugins/types';
import { PLUGIN_PERMISSION_META } from '@/services/plugins/pluginUiMeta';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { computeUtf8Sha256Hex } from '@/services/plugins/registryClient';
import { sortLocalCustomPlaylistRecords } from '@/stores/playlists';
import { deduplicateFmIncomingTracks, selectPreferredQueueSnapshot } from '@/stores/player';
import {
  buildArtistAlbumBuckets,
  compareTracksByAlbumOrder,
  extractTrackOrder,
  resolveGroupedArtistName,
  splitCollabArtistNames,
} from '@/utils/localMusicGrouping';
import { buildCoverAuraGradient } from '@/services/playback/coverPalette';
import { computeLineDepthBlurPx } from '@/utils/lyricCanvasEngine';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';
import type { LocalAudioTrackInfo } from '@/native/echoSystem';
import type { Song } from '@/types/music';

const ROOT = path.resolve(__dirname, '..');
const readText = (rel: string) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

function makeSong(overrides: Partial<Song> = {}): Song {
  return {
    id: overrides.id || 's1',
    hash: overrides.hash ?? 'h1',
    title: overrides.title || 'Track One',
    artist: overrides.artist || 'Artist A',
    album: overrides.album || 'Album X',
    duration: overrides.duration ?? 210,
    coverUrl: overrides.coverUrl || '',
    ...overrides,
  };
}

function makeLocalTrack(overrides: Partial<LocalAudioTrackInfo> = {}): LocalAudioTrackInfo {
  return {
    id: overrides.id || 'lt1',
    contentUri: overrides.contentUri || 'file:///music/01.flac',
    title: overrides.title || 'Track',
    artist: overrides.artist || '周杰伦',
    album: overrides.album || '八度空间',
    duration: overrides.duration ?? 240,
    sizeBytes: overrides.sizeBytes ?? 30000000,
    fileName: overrides.fileName || '01.flac',
    folder: overrides.folder || '/music/jay',
    mimeType: overrides.mimeType || 'audio/flac',
    format: overrides.format || 'FLAC',
    dateAdded: overrides.dateAdded ?? 1700000000,
    trackNumber: overrides.trackNumber,
    discNumber: overrides.discNumber,
    coverUrl: overrides.coverUrl,
    coverDataUrl: overrides.coverDataUrl,
  };
}

describe('MELUNE v2.8.7-beta.6 — Plugin Local Playlists, FM Auto-Refill, Queue Persistence, Local Grouping & Coda UI', () => {
  it('1. Registers standard optional local.playlist permission and bridges ctx.localPlaylists CRUD (#90/#97)', async () => {
    expect(ALL_MELUNE_PERMISSIONS).toContain('local.playlist');
    expect(PLUGIN_PERMISSION_META['local.playlist']?.label).toBeTruthy();

    const createdStore: Array<{ id: string; name: string; description: string; tracks: Song[] }> = [];
    const addedCaptured: Song[] = [];

    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.8.7-beta.6',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      listLocalPlaylists: async () =>
        createdStore.map((p) => ({
          id: p.id,
          globalCollectionId: p.id,
          name: p.name,
          trackCount: p.tracks.length,
          coverUrl: '',
        })),
      createLocalPlaylist: async (name: string, description = '') => {
        const item = { id: 'local_pl_1', name, description, tracks: [] as Song[] };
        createdStore.push(item);
        return {
          id: item.id,
          globalCollectionId: item.id,
          name: item.name,
          trackCount: 0,
          coverUrl: '',
        };
      },
      addTracksToLocalPlaylist: async (playlistId: string, songs: Song[]) => {
        const item = createdStore.find((p) => p.id === playlistId);
        if (!item) return 0;
        item.tracks.push(...songs);
        addedCaptured.push(...songs);
        return songs.length;
      },
      removeTrackFromLocalPlaylist: async (playlistId: string, songKey: string) => {
        const item = createdStore.find((p) => p.id === playlistId);
        if (!item) return false;
        const before = item.tracks.length;
        item.tracks = item.tracks.filter((s) => s.id !== songKey);
        return item.tracks.length < before;
      },
      getLocalPlaylistTracks: async (playlistId: string) => {
        const item = createdStore.find((p) => p.id === playlistId);
        return item ? [...item.tracks] : [];
      },
    });

    const code = `
      module.exports = defineMelunePlugin({
        async setup(ctx) {
          const pl = await ctx.localPlaylists.create('我的本地全源', '来自插件');
          await ctx.localPlaylists.addTracks(pl.id, [{ id: 'ext_1', hash: '', title: '青花瓷', artist: '周杰伦', duration: 239 }]);
          const list = await ctx.localPlaylists.list();
          const tracks = await ctx.localPlaylists.getTracks(pl.id);
          if (list.length !== 1 || tracks.length !== 1) {
            throw new Error('Unexpected local playlist CRUD count');
          }
          await ctx.localPlaylists.removeTrack(pl.id, 'ext_1');
        }
      });
    `;

    const ok = await pluginRuntime.loadPlugin({
      manifest: {
        protocol: 'melune-ext/v1',
        id: 'test-local-pl-plugin',
        name: 'Test Local Playlist Plugin',
        version: '1.0.0',
        author: 'Test',
        description: 'Test',
        sha256: computeUtf8Sha256Hex(code),
        permissions: ['local.playlist'],
      },
      code,
      sourceUrl: 'local://test',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: ['local.playlist'],
    });

    try {
      expect(ok).toBe(true);
      expect(addedCaptured).toHaveLength(1);
      expect(addedCaptured[0].sourcePluginId).toBe('test-local-pl-plugin');
      expect(createdStore[0].tracks).toHaveLength(0);
    } finally {
      await pluginRuntime.unloadPlugin('test-local-pl-plugin');
    }
  });

  it('2. Sorts local custom playlists by pinned status, updated, created, name & track count (#97)', () => {
    const records = [
      { id: 'a', name: '夜车民谣', tracks: [makeSong()], createdAt: 100, updatedAt: 200, pinned: false },
      {
        id: 'b',
        name: 'ACG 精选',
        tracks: [makeSong(), makeSong({ id: 's2' }), makeSong({ id: 's3' })],
        createdAt: 300,
        updatedAt: 150,
        pinned: false,
      },
      { id: 'c', name: '置顶常听', tracks: [makeSong()], createdAt: 50, updatedAt: 50, pinned: true },
    ];
    expect(sortLocalCustomPlaylistRecords(records, 'updated').map((r) => r.id)).toEqual(['c', 'a', 'b']);
    expect(sortLocalCustomPlaylistRecords(records, 'created').map((r) => r.id)).toEqual(['c', 'b', 'a']);
    expect(sortLocalCustomPlaylistRecords(records, 'tracks').map((r) => r.id)).toEqual(['c', 'b', 'a']);
    expect(sortLocalCustomPlaylistRecords(records, 'name').map((r) => r.id)[0]).toBe('c');
  });

  it('3. Deduplicates Personal FM refill batches & arbitrates last-played queue snapshot by savedAt (#95/#96/#98)', () => {
    const existing = [makeSong({ id: '1', hash: 'h1', title: '晴天', artist: '周杰伦' })];
    const incoming = [
      makeSong({ id: '1', hash: 'h1', title: '晴天', artist: '周杰伦' }),
      makeSong({ id: '2', hash: 'h2', title: '晴天', artist: '周杰伦' }),
      makeSong({ id: '3', hash: 'h3', title: '七里香', artist: '周杰伦' }),
      makeSong({ id: '4', hash: 'h4', title: '夜曲', artist: '周杰伦' }),
    ];
    const deduped = deduplicateFmIncomingTracks(existing, incoming);
    expect(deduped.map((s) => s.title)).toEqual(['七里香', '夜曲']);

    const olderKv = { queue: [makeSong({ id: 'old' })], currentIndex: 0, playMode: 'sequence' as const, savedAt: 1000 };
    const newerFast = { queue: [makeSong({ id: 'songA' })], currentIndex: 0, playMode: 'sequence' as const, savedAt: 2500 };
    expect(selectPreferredQueueSnapshot(olderKv, newerFast)?.queue[0].id).toBe('songA');
    expect(selectPreferredQueueSnapshot(newerFast, olderKv)?.queue[0].id).toBe('songA');

    const playerSrc = readText('src/stores/player.ts');
    expect(playerSrc).toContain('ensureFmQueueToppedUp');
    expect(playerSrc).toContain('melune.queue.fast.v1');
    expect(playerSrc).toContain('flushPersistQueueNow');

    const playlistsSrc = readText('src/stores/playlists.ts');
    expect(playlistsSrc).toContain('guards.deleted = guards.deleted.filter');
  });

  it('4. Sorts local audio by album original track/disc order, merges collab artists & builds artist->album buckets (#92-#94)', () => {
    const t2 = makeLocalTrack({ id: '2', title: '02. 半岛铁盒', artist: '周杰伦 / 温岚', album: '八度空间', trackNumber: 2, discNumber: 1 });
    const t1 = makeLocalTrack({ id: '1', title: '01. 半兽人', artist: '周杰伦', album: '八度空间', trackNumber: 1, discNumber: 1 });
    const t3 = makeLocalTrack({ id: '3', title: '03. 暗号', artist: '周杰伦 feat. 某嘉宾', album: '八度空间', fileName: '03 - 暗号.flac' });
    const d2t1 = makeLocalTrack({ id: '4', title: 'CD2 第一首', artist: '周杰伦', album: '八度空间', trackNumber: 1, discNumber: 2 });

    expect(extractTrackOrder(t3)).toEqual({ disc: 1, trackNo: 3 });
    const sorted = [d2t1, t3, t2, t1].sort(compareTracksByAlbumOrder);
    expect(sorted.map((x) => x.id)).toEqual(['1', '2', '3', '4']);

    expect(splitCollabArtistNames('周杰伦 / 温岚')).toEqual(['周杰伦', '温岚']);
    expect(splitCollabArtistNames('周杰伦 feat. 阿信')).toEqual(['周杰伦', '阿信']);
    expect(resolveGroupedArtistName('周杰伦 / 温岚', [], true).groupName).toBe('周杰伦');
    expect(
      resolveGroupedArtistName('Jay Chou', [{ source: 'jay chou', target: '周杰伦' }], true).groupName,
    ).toBe('周杰伦');

    const buckets = buildArtistAlbumBuckets(sorted);
    expect(buckets).toHaveLength(1);
    expect(buckets[0].album).toBe('八度空间');
    expect(buckets[0].tracks.map((x) => x.id)).toEqual(['1', '2', '3', '4']);

    const ktSrc = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(ktSrc).toContain('MediaStore.Audio.Media.TRACK');
    expect(ktSrc).toContain('trackNumber');
    expect(ktSrc).toContain('discNumber');

    const rsSrc = readText('src-tauri/src/local_media.rs');
    expect(rsSrc).toContain('pub track_number: Option<u32>');
    expect(rsSrc).toContain('pub disc_number: Option<u32>');
  });

  it('5. Produces Chromium-80-safe cover aura gradients, progressive lyric depth blur & fixes TV/PC details (#77/#83)', () => {
    const aura = buildCoverAuraGradient('#fa2d48', 'rich');
    expect(aura).toContain('rgba(');
    expect(aura).not.toMatch(/oklch|oklab|color-mix/i);

    expect(computeLineDepthBlurPx(4, 4, false, false)).toBe(0);
    expect(computeLineDepthBlurPx(5, 4, false, false)).toBeCloseTo(1.1, 2); // Coda soft progressive depth bokeh
    expect(computeLineDepthBlurPx(7, 4, true, false)).toBe(0);
    expect(computeLineDepthBlurPx(7, 4, false, true)).toBe(0);
    expect(computeLineDepthBlurPx(6, 4, false, false)).toBeGreaterThan(computeLineDepthBlurPx(5, 4, false, false));
    expect(computeLineDepthBlurPx(7, 4, false, false)).toBeGreaterThan(computeLineDepthBlurPx(6, 4, false, false));

    const tvShell = readText('src/tv/TvShell.vue');
    expect(tvShell).toContain('exitConfirmOpen.value');

    const tvNowPlaying = readText('src/tv/TvNowPlayingStage.vue');
    expect(tvNowPlaying).not.toMatch(/class="tv-ktv-scrubber"[^>]*data-tv-focusable/);
    expect(tvNowPlaying.indexOf('data-tv-ktv-playmode')).toBeLessThan(tvNowPlaying.indexOf('data-tv-ktv-rew10'));

    const miniPlayer = readText('src/desktop/DesktopMiniPlayer.vue');
    expect(miniPlayer).toContain('scheduleCloseVolumePopover');
    expect(miniPlayer).toContain('closeVolumePopoverImmediately');

    const desktopPlaylist = readText('src/desktop/views/DesktopPlaylistView.vue');
    expect(desktopPlaylist).not.toContain("isFavorite ? t('library.favorites') : t('desktop.nav.playlists')");
  });

  it('6. Compiles all touched v2.8.7-beta.6 Vue SFCs cleanly and aligns all 4-platform version descriptors to 2.8.7-beta.6 (98)', () => {
    const sfcs = [
      'src/views/LibraryView.vue',
      'src/views/PlaylistDetailView.vue',
      'src/views/AlbumDetailView.vue',
      'src/desktop/views/DesktopHomeView.vue',
      'src/desktop/views/DesktopArtistView.vue',
      'src/desktop/views/DesktopLocalMusicView.vue',
      'src/desktop/views/DesktopPlaylistView.vue',
      'src/desktop/DesktopMiniPlayer.vue',
      'src/tv/TvShell.vue',
      'src/tv/TvNowPlayingStage.vue',
    ];
    for (const rel of sfcs) {
      const src = readText(rel);
      const parsed = parseSfc(src, { filename: rel });
      expect(parsed.errors, `${rel} SFC parse errors`).toHaveLength(0);
      const script = compileScript(parsed.descriptor, { id: rel });
      if (parsed.descriptor.template) {
        const compiled = compileTemplate({
          source: parsed.descriptor.template.content,
          filename: rel,
          id: rel,
          compilerOptions: { bindingMetadata: script.bindings },
        });
        expect(compiled.errors, `${rel} template compile errors`).toHaveLength(0);
      }
      if (rel.startsWith('src/views/') || rel.startsWith('src/tv/')) {
        expect(src, `${rel} Chromium 80+ CSS guard`).not.toMatch(/oklch\(|oklab\(|color-mix\(|:where\(|@layer\b/i);
      }
    }

    const pkg = JSON.parse(readText('package.json'));
    const tauri = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargo = readText('src-tauri/Cargo.toml');
    const cargoLock = readText('src-tauri/Cargo.lock');
    const libRs = readText('src-tauri/src/lib.rs');
    const gradle = readText('android/app/build.gradle');
    const pbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const changelog = readText('CHANGELOG.md');
    const desktopChangelog = readText('CHANGELOG-DESKTOP.md');

    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.2');
    expect(pkg.version).toBe('2.9.0-beta.2');
    expect(tauri.version).toBe('2.9.0-beta.2');
    expect(cargo).toContain('version = "2.9.0-beta.2"');
    expect(cargoLock).toContain('name = "melune-desktop"\nversion = "2.9.0-beta.2"');
    expect(libRs).toContain('version_code: 98');
    expect(gradle).toContain('versionCode 103');
    expect(gradle).toContain('versionName "2.9.0-beta.2"');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 103;');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0-beta.2;');
    expect(changelog).toContain('## v2.8.7-beta.6');
    expect(desktopChangelog).toContain('## desktop-v2.8.7-beta.6');
  });
});
