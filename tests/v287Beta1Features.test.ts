import fs from 'node:fs';
import path from 'node:path';
import { beforeEach, describe, expect, it } from 'vitest';
import { createPinia, setActivePinia } from 'pinia';
import type { Song } from '@/types/music';
import {
  getExternalSourceLabel,
  isExternalPluginSong,
  sanitizeSongForVaultStorage,
  usesLocalFavoriteVault,
} from '@/stores/player';
import { usePlaylistsStore } from '@/stores/playlists';
import { useSettingsStore } from '@/stores/settings';
import {
  fetchLyricsForSong,
  isConfidentLyricCandidate,
  isStrictExternalCatalogTrack,
  isVideoOrUnadaptedLyricSource,
} from '@/services/playback/krcParser';
import { sanitizeHotSearchSubtitle } from '@/services/kugou/kugouEngine';
import { computeUtf8Sha256Hex } from '@/services/plugins/registryClient';
import {
  buildLocalPluginSyncPayload,
  formatPluginSyncSummaryMessage,
  isPluginCompatibleWithPlatform,
  mergeSyncedPluginBundles,
  shouldIncomingBundleReplaceLocal,
  validateSyncedPluginBundle,
  type SyncedPluginBundle,
} from '@/services/sync/pluginSyncService';
import { mergeSyncEnvelopes, type MeluneSyncEnvelope } from '@/services/sync/webdavSyncService';
import type { InstalledMelunePlugin, MelunePluginManifest } from '@/services/plugins/types';

function makePluginBundle(
  id: string,
  version: string,
  code: string,
  extra: Partial<SyncedPluginBundle> & { platforms?: MelunePluginManifest['platforms'] } = {},
): SyncedPluginBundle {
  const sha = computeUtf8Sha256Hex(code);
  return {
    manifest: {
      protocol: 'melune-ext/v1',
      id,
      name: `Plugin ${id}`,
      version,
      author: 'Test Author',
      description: 'Test plugin description',
      sha256: sha,
      permissions: ['storage', 'network'],
      ...(extra.platforms ? { platforms: extra.platforms } : {}),
    },
    code,
    sha256: sha,
    enabled: extra.enabled ?? true,
    sourceUrl: extra.sourceUrl || `local://${id}.melune`,
    updatedAt: extra.updatedAt ?? 1000,
    ...(extra.configs ? { configs: extra.configs } : {}),
  };
}

describe('v2.8.7-beta.1 features & Issue #70-#73 regressions', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
  });

  describe('Cross-source favorites & vault sanitization', () => {
    it('routes external plugin tracks to local favorite vault and strips expiring HTTP stream URLs', () => {
      const extTrack: Song = {
        id: 'msrv:srv1:track42',
        hash: '',
        title: 'Midnight Rain',
        artist: 'Demo Artist',
        album: 'Private NAS',
        duration: 210,
        coverUrl: 'https://nas.example/cover.jpg',
        sourcePluginId: 'melune-media-server',
        sourceTag: '私有曲库 · FLAC',
        resolvedUrl: 'https://nas.example/stream/42?token=ephemeral',
        resolvedHeaders: { Authorization: 'Bearer secret-temp' },
      };

      expect(isExternalPluginSong(extTrack)).toBe(true);
      expect(usesLocalFavoriteVault(extTrack)).toBe(true);
      expect(getExternalSourceLabel(extTrack)).toBe('私有曲库');

      const sanitized = sanitizeSongForVaultStorage(extTrack);
      expect(sanitized.resolvedUrl).toBeUndefined();
      expect(sanitized.resolvedHeaders).toBeUndefined();
      expect(sanitized.sourcePluginId).toBe('melune-media-server');
      expect(sanitized.sourceTag).toBe('私有曲库 · FLAC');
      expect(sanitized.addedAt).toBeGreaterThan(0);
    });

    it('keeps local file:// tracks intact while formatting source labels generically', () => {
      const localTrack: Song = {
        id: 'local_abc',
        hash: '',
        title: 'Offline Master',
        artist: 'Local Artist',
        album: 'SSD',
        duration: 180,
        coverUrl: '',
        localFilePath: 'C:/Music/master.flac',
        resolvedUrl: 'file:///C:/Music/master.flac',
      };
      expect(usesLocalFavoriteVault(localTrack)).toBe(true);
      expect(getExternalSourceLabel(localTrack)).toBe('本地');
      const cleaned = sanitizeSongForVaultStorage(localTrack);
      expect(cleaned.resolvedUrl).toBe('file:///C:/Music/master.flac');

      const thirdPartyTrack: Song = {
        id: 'ext:custom:99',
        hash: '',
        title: 'Custom Track',
        artist: 'Indie',
        album: 'EP',
        duration: 195,
        coverUrl: '',
        sourcePluginId: 'community-custom-source',
        sourceTag: 'IndieHub · AAC 192k',
      };
      expect(getExternalSourceLabel(thirdPartyTrack)).toBe('IndieHub');
    });
  });

  describe('Local custom all-source playlists (CRUD + CRDT sync)', () => {
    it('creates, updates, mixes KuGou & external tracks, and merges remote playlists cleanly', async () => {
      const store = usePlaylistsStore();
      const created = await store.createPlaylist({ name: '夜间通勤全源歌单', localOnly: true });
      expect(created).not.toBeNull();
      expect(created!.isLocalCustom).toBe(true);
      expect(created!.id.startsWith('localpl_')).toBe(true);

      const kgTrack: Song = {
        id: 'kg_1',
        hash: 'ABCDEF1234567890',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        duration: 269,
        coverUrl: '',
      };
      const extTrack: Song = {
        id: 'msrv:home:7',
        hash: '',
        title: 'Acoustic Live',
        artist: 'Home Studio',
        album: 'NAS',
        duration: 240,
        coverUrl: '',
        sourcePluginId: 'melune-media-server',
        resolvedUrl: 'https://temp.example/stream.flac',
      };

      const added = await store.addSongsToPlaylist(created!, [kgTrack, extTrack, kgTrack]);
      expect(added).toBe(2);
      const savedTracks = store.getLocalPlaylistTracks(created!.id);
      expect(savedTracks).toHaveLength(2);
      expect(savedTracks[1].resolvedUrl).toBeUndefined();

      const mergedCount = store.mergeIncomingLocalPlaylists([
        {
          id: created!.id,
          name: '夜间通勤全源歌单（同步更新）',
          createdAt: Date.now() - 10_000,
          updatedAt: Date.now() + 50_000,
          tracks: [
            {
              id: 'ext:remote:3',
              hash: '',
              title: 'Synced Remote Song',
              artist: 'Remote',
              album: 'Cloud',
              duration: 200,
              coverUrl: '',
              sourcePluginId: 'custom-ext',
            },
          ],
        },
      ]);
      expect(mergedCount).toBe(1);
      expect(store.getLocalPlaylistTracks(created!.id)).toHaveLength(3);
      expect(store.findById(created!.id)?.name).toBe('夜间通勤全源歌单（同步更新）');
    });
  });

  describe('Source-tiered lyrics policy', () => {
    it('immediately returns unsupported for explicit lyricsMode=unsupported or BV video tracks', async () => {
      const videoTrack: Song = {
        id: 'ext:vid:123',
        hash: '',
        title: '在百万豪装录音棚大声唱歌',
        artist: 'UpHost',
        album: 'Video',
        duration: 263,
        coverUrl: '',
        sourcePluginId: 'custom-video-audio',
        lyricsMode: 'unsupported',
      };
      expect(isVideoOrUnadaptedLyricSource(videoTrack)).toBe(true);
      const res = await fetchLyricsForSong(videoTrack);
      expect(res.source).toBe('unsupported');
      expect(res.lines).toHaveLength(0);
      expect(res.unsupportedReason).toContain('暂未适配');

      const bvTrack: Song = {
        id: 'bili_BV1xx411c7mD',
        hash: '',
        title: 'Live Clip',
        artist: 'Uploader',
        album: '',
        duration: 200,
        coverUrl: '',
      };
      expect(isVideoOrUnadaptedLyricSource(bvTrack)).toBe(true);
    });

    it('enforces strict title, artist, and ±12s duration confidence for external catalog tracks', () => {
      const song: Song = {
        id: 'msrv:1:99',
        hash: '',
        title: '夜曲',
        artist: '周杰伦',
        album: '十一月的萧邦',
        duration: 226,
        coverUrl: '',
        sourcePluginId: 'melune-media-server',
      };
      expect(isStrictExternalCatalogTrack(song)).toBe(true);
      expect(isConfidentLyricCandidate(song, '夜曲', 226_000, '周杰伦')).toBe(true);
      expect(isConfidentLyricCandidate(song, '完全不同的歌', 226_000, '周杰伦')).toBe(false);
      expect(isConfidentLyricCandidate(song, '夜曲', 226_000, '翻唱路人甲')).toBe(false);
      expect(isConfidentLyricCandidate(song, '夜曲', 280_000, '周杰伦')).toBe(false);
    });
  });

  describe('Hot search duplicate subtitle sanitization & Settings Issue #72 default', () => {
    it('strips duplicate reason identical to keyword while preserving distinct artist names', () => {
      expect(sanitizeHotSearchSubtitle('白日梦醒', '白日梦醒')).toBeUndefined();
      expect(sanitizeHotSearchSubtitle('白日梦醒', ' 白日梦醒 ')).toBeUndefined();
      expect(sanitizeHotSearchSubtitle('白日梦醒', '陈小春')).toBe('陈小春');
      expect(sanitizeHotSearchSubtitle('葡萄成熟时', '陈奕迅')).toBe('陈奕迅');
    });

    it('defaults liveLyricPreferTitle to true for HyperOS/MagicOS/OneUI live lyric title priority (Issue #72)', () => {
      const settings = useSettingsStore();
      expect(settings.liveLyricPreferTitle).toBe(true);
    });
  });

  describe('MELUNE Connect bidirectional plugin sync & privacy boundaries', () => {
    it('omits sandbox configs by default and verifies SHA-256 integrity strictly', async () => {
      const codeA = 'module.exports = defineMelunePlugin({ setup() {} });';
      const installed: InstalledMelunePlugin[] = [
        {
          manifest: {
            protocol: 'melune-ext/v1',
            id: 'melune-media-server',
            name: '私有曲库',
            version: '1.0.0',
            author: 'Hayden',
            description: 'NAS',
            sha256: computeUtf8Sha256Hex(codeA),
            permissions: ['storage', 'network'],
            platforms: ['android', 'ios', 'desktop'],
          },
          code: codeA,
          sourceUrl: 'local://melune-media-server.melune',
          enabled: true,
          installedAt: 100,
          updatedAt: 200,
          grantedPermissions: ['storage', 'network'],
        },
      ];

      const defaultPayload = await buildLocalPluginSyncPayload({
        deviceId: 'pc-1',
        deviceName: 'PC',
        installed,
        includeConfigs: false,
        platform: 'desktop',
      });
      expect(defaultPayload.includeConfigs).toBe(false);
      expect(defaultPayload.plugins).toHaveLength(1);
      expect(defaultPayload.plugins[0].configs).toBeUndefined();

      // Tampered code must be rejected
      const tampered = { ...defaultPayload.plugins[0], code: 'alert("evil")' };
      expect(validateSyncedPluginBundle(tampered)).toBeNull();
    });

    it('CRDT-merges plugins by union + higher semver + newer updatedAt and respects opt-in configs', () => {
      const localA = makePluginBundle('plugin-a', '1.0.0', '/* a1 */', {
        updatedAt: 1000,
        configs: { server: 'http://local' },
      });
      const localOnly = makePluginBundle('plugin-local-only', '1.2.0', '/* lo */', { updatedAt: 1000 });
      const remoteAUpgrade = makePluginBundle('plugin-a', '1.1.0', '/* a2 */', {
        updatedAt: 2000,
        configs: { server: 'http://remote', cookie: 'secret=1' },
      });
      const remoteOnly = makePluginBundle('plugin-remote-only', '2.0.0', '/* ro */', { updatedAt: 1500 });

      // Default privacy mode: strips configs even when remote sent them
      const mergedPrivate = mergeSyncedPluginBundles([localA, localOnly], [remoteAUpgrade, remoteOnly], {
        includeConfigs: false,
      });
      expect(mergedPrivate.map((p) => `${p.manifest.id}@${p.manifest.version}`)).toEqual([
        'plugin-a@1.1.0',
        'plugin-local-only@1.2.0',
        'plugin-remote-only@2.0.0',
      ]);
      expect(mergedPrivate.find((p) => p.manifest.id === 'plugin-a')?.configs).toBeUndefined();

      // Opt-in config mode: retains configs cleanly
      const mergedWithConfigs = mergeSyncedPluginBundles([localA], [remoteAUpgrade], { includeConfigs: true });
      expect(mergedWithConfigs[0].configs).toEqual({ server: 'http://remote', cookie: 'secret=1' });

      // Upgrade decision rules
      expect(shouldIncomingBundleReplaceLocal(undefined, remoteOnly)).toBe('install');
      expect(
        shouldIncomingBundleReplaceLocal(
          { manifest: localA.manifest, code: localA.code, updatedAt: localA.updatedAt },
          remoteAUpgrade,
        ),
      ).toBe('upgrade');
      expect(
        shouldIncomingBundleReplaceLocal(
          { manifest: remoteAUpgrade.manifest, code: remoteAUpgrade.code, updatedAt: 3000 },
          localA,
        ),
      ).toBe('skip');
    });

    it('filters platform-incompatible plugins and merges plugins + externalFavorites + localPlaylists in WebDAV envelopes', () => {
      const androidOnlyManifest: MelunePluginManifest = {
        protocol: 'melune-ext/v1',
        id: 'melune-audio-match',
        name: '听歌识曲',
        version: '2.0.1',
        author: 'Hayden',
        description: 'Android only',
        sha256: '0'.repeat(64),
        permissions: ['network'],
        platforms: ['android'],
      };
      expect(isPluginCompatibleWithPlatform(androidOnlyManifest, 'desktop')).toBe(false);
      expect(isPluginCompatibleWithPlatform(androidOnlyManifest, 'ios')).toBe(false);
      expect(isPluginCompatibleWithPlatform(androidOnlyManifest, 'android')).toBe(true);

      const localEnv: MeluneSyncEnvelope = {
        schemaVersion: 1,
        updatedAt: 1000,
        deviceShards: {},
        externalFavorites: [
          {
            id: 'msrv:1:a',
            hash: '',
            title: 'Fav Local',
            artist: 'A',
            album: 'NAS',
            duration: 180,
            coverUrl: '',
            resolvedUrl: 'https://volatile.example/stream',
            addedAt: 100,
          },
        ],
        plugins: [makePluginBundle('p-desktop', '1.0.0', '/* dt */')],
      };
      const remoteEnv: MeluneSyncEnvelope = {
        schemaVersion: 1,
        updatedAt: 2000,
        deviceShards: {},
        externalFavorites: [
          {
            id: 'ext:remote:b',
            hash: '',
            title: 'Fav Remote',
            artist: 'B',
            album: 'Ext',
            duration: 210,
            coverUrl: '',
            addedAt: 200,
          },
        ],
        plugins: [makePluginBundle('p-phone', '1.0.0', '/* ph */')],
      };

      const merged = mergeSyncEnvelopes(localEnv, remoteEnv, { includePluginConfigs: false });
      expect(merged.externalFavorites?.length).toBe(2);
      expect(merged.externalFavorites?.find((s) => s.id === 'msrv:1:a')?.resolvedUrl).toBeUndefined();
      expect(merged.plugins?.map((p) => p.manifest.id)).toEqual(['p-desktop', 'p-phone']);

      const msg = formatPluginSyncSummaryMessage(
        {
          installed: ['私有曲库'],
          updated: ['弥音接力'],
          skippedIncompatible: ['听歌识曲'],
          skippedInvalid: [],
          skippedOlder: 0,
          configsRestored: 0,
        },
        '弥音电脑端',
      );
      expect(msg).toContain('新增 1 款');
      expect(msg).toContain('更新 1 款');
      expect(msg).toContain('跳过 1 款平台专属');
    });
  });

  describe('Issue #74 — Desktop output device dropdown clipping & About card narrow-zoom overlap', () => {
    it('teleports DesktopSettingsView audio device menu to body with viewport-clamped scrolling and prevents About link overlap', () => {
      const settingsSrc = fs.readFileSync(
        path.resolve(process.cwd(), 'src/desktop/views/DesktopSettingsView.vue'),
        'utf8',
      );
      expect(settingsSrc).toContain('data-desktop-output-device-trigger');
      expect(settingsSrc).toContain('<Teleport to="body">');
      expect(settingsSrc).toContain('data-desktop-output-device-menu');
      expect(settingsSrc).toContain('overflow-y-auto');

      const aboutSrc = fs.readFileSync(
        path.resolve(process.cwd(), 'src/desktop/components/DesktopAboutBrandCard.vue'),
        'utf8',
      );
      expect(aboutSrc).toContain('flex items-center justify-end gap-1.5 min-w-0 flex-1');
      expect(aboutSrc).toContain('<span class="truncate">HaydenXue/puretone · ★ Star</span>');
    });
  });
});
