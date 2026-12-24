import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import type { Song } from '@/types/music';
import {
  buildPinnedAudioTrackKey,
  isSuspiciousAccompanyOrCoverTitle,
} from '@/services/plugins/pluginRuntime';
import {
  buildDailySongCanonicalKey,
  deduplicateDailySongs,
} from '@/services/kugou/kugouEngine';
import { resolveNetworkAwareQuality } from '@/stores/settings';
import { getDesktopVisibleRegistryPlugins } from '@/desktop/desktopPlugins';
import { DEFAULT_PLUGIN_REGISTRY_ID, DEFAULT_PLUGIN_REGISTRY_URL, type SavedPluginRegistry } from '@/services/plugins/types';

function makeSong(overrides: Partial<Song> = {}): Song {
  return {
    id: overrides.id ?? `id_${Math.random().toString(36).slice(2, 8)}`,
    hash: overrides.hash ?? `H_${Math.random().toString(36).slice(2, 10)}`,
    title: overrides.title ?? '曾经是情侣',
    artist: overrides.artist ?? '梁博',
    album: overrides.album ?? '迷藏',
    duration: overrides.duration ?? 285,
    coverUrl: overrides.coverUrl ?? 'https://example.com/c.jpg',
    ...overrides,
  };
}

describe('MELUNE v2.8.7-beta.6 — Multi-Source Ecosystem, Audio Integrity, Daily Dedup, PC/TV/Car & Network Quality', () => {
  it('1. Anti-accompany / anti-cover guard rejects accompany/DJ/cover unless target explicitly requests it (#81)', () => {
    expect(isSuspiciousAccompanyOrCoverTitle('曾经是情侣', '曾经是情侣 (伴奏)')).toBe(true);
    expect(isSuspiciousAccompanyOrCoverTitle('曾经是情侣', '曾经是情侣 - Instrumental')).toBe(true);
    expect(isSuspiciousAccompanyOrCoverTitle('曾经是情侣', '曾经是情侣 (DJ Remix)')).toBe(true);
    expect(isSuspiciousAccompanyOrCoverTitle('曾经是情侣', '曾经是情侣 (翻唱版)')).toBe(true);
    expect(isSuspiciousAccompanyOrCoverTitle('曾经是情侣', '曾经是情侣')).toBe(false);
    // Explicitly requesting an accompany/instrumental track is allowed
    expect(isSuspiciousAccompanyOrCoverTitle('曾经是情侣 (伴奏)', '曾经是情侣 (伴奏)')).toBe(false);
    expect(buildPinnedAudioTrackKey(makeSong({ hash: 'AbC123' }))).toBe('hash:abc123');
  });

  it('2. Daily Recommend deduplicates same-song Live/Accompany variants, prefers studio originals & demotes recently played', () => {
    const liveVer = makeSong({ hash: 'h_live', title: '晴天 (Live)', artist: '周杰伦', hash320: 'a' });
    const accVer = makeSong({ hash: 'h_acc', title: '晴天 (伴奏)', artist: '周杰伦' });
    const studioVer = makeSong({ hash: 'h_orig', title: '晴天', artist: '周杰伦', hashFlac: 'f' });
    const freshOther = makeSong({ hash: 'h_new', title: '夜曲', artist: '周杰伦' });
    const recentOther = makeSong({ hash: 'h_recent', title: '稻香', artist: '周杰伦' });

    expect(buildDailySongCanonicalKey(liveVer)).toBe(buildDailySongCanonicalKey(studioVer));

    const out = deduplicateDailySongs([liveVer, accVer, recentOther, studioVer, freshOther], {
      recentHashes: ['h_recent'],
    });
    expect(out.map((s) => s.hash)).toEqual(['h_orig', 'h_new', 'h_recent']);

    // Excluding already-seen canonical keys truly rotates fresh batches
    const batch2 = deduplicateDailySongs([studioVer, freshOther, makeSong({ hash: 'h_b2', title: '七里香', artist: '周杰伦' })], {
      excludeKeys: [buildDailySongCanonicalKey(studioVer), 'h_new'],
    });
    expect(batch2.map((s) => s.hash)).toEqual(['h_b2']);
  });

  it('3. Network-aware quality switches cleanly on cellular while defaulting to same for existing users (#78)', () => {
    expect(resolveNetworkAwareQuality('flac', 'same', false)).toBe('flac');
    expect(resolveNetworkAwareQuality('flac', 'same', true)).toBe('flac');
    expect(resolveNetworkAwareQuality('high', '320', false)).toBe('high');
    expect(resolveNetworkAwareQuality('high', '320', true)).toBe('320');
    expect(resolveNetworkAwareQuality('flac', '128', true)).toBe('128');
  });

  it('4. Multi-source Desktop registry marks Official vs Third-Party origins and supports source filtering', () => {
    const officialReg: SavedPluginRegistry = {
      id: DEFAULT_PLUGIN_REGISTRY_ID,
      name: '官方源',
      url: DEFAULT_PLUGIN_REGISTRY_URL,
      addedAt: 1,
      plugins: [
        {
          protocol: 'melune-ext/v1',
          id: 'melune-connect',
          name: '弥音接力',
          version: '2.1.0',
          author: 'Hayden',
          description: 'desc',
          sha256: 'a'.repeat(64),
          permissions: ['network'],
        },
      ],
    };
    const thirdPartyReg: SavedPluginRegistry = {
      id: 'community-extra',
      name: '极客社区源',
      url: 'https://raw.githubusercontent.com/alice/extra-plugins/main/melune-registry.json',
      addedAt: 2,
      plugins: [
        {
          protocol: 'melune-ext/v1',
          id: 'community-cool-tool',
          name: '极客工具',
          version: '1.0.0',
          author: 'Alice',
          description: 'desc',
          sha256: 'b'.repeat(64),
          permissions: ['ui.panel'],
        },
      ],
    };

    const all = getDesktopVisibleRegistryPlugins([officialReg, thirdPartyReg], 'all');
    expect(all.length).toBe(2);
    expect(all.find((e) => e.manifest.id === 'melune-connect')?.isOfficial).toBe(true);
    expect(all.find((e) => e.manifest.id === 'community-cool-tool')?.isOfficial).toBe(false);

    const onlyThirdParty = getDesktopVisibleRegistryPlugins([officialReg, thirdPartyReg], thirdPartyReg.url);
    expect(onlyThirdParty.map((e) => e.manifest.id)).toEqual(['community-cool-tool']);
  });

  it('5. Source-level guards confirm urlResolver pinned fix, PC mini-window & taskbar, TV polish & BYD car crash-proofing', () => {
    const root = path.resolve(__dirname, '..');
    const urlResolverSrc = fs.readFileSync(path.join(root, 'src/services/playback/urlResolver.ts'), 'utf8');
    expect(urlResolverSrc).toContain('pluginRuntime.resolveAudioCandidate(');
    expect(urlResolverSrc).toContain('当前酷狗账号暂无 VIP');

    const miniSrc = fs.readFileSync(path.join(root, 'src/desktop/DesktopMiniPlayer.vue'), 'utf8');
    expect(miniSrc).toContain('onMiniMainDoubleClick');
    expect(miniSrc).toContain('data-mini-volume-btn');
    expect(miniSrc).toContain('miniAlwaysOnTop');

    const libRs = fs.readFileSync(path.join(root, 'src-tauri/src/lib.rs'), 'utf8');
    expect(libRs).toContain('mod taskbar;');
    expect(libRs).toContain('win.set_maximizable(false)');
    expect(libRs).toContain('win.set_resizable(false)');
    expect(libRs).toContain('desktop.mini_always_on_top');

    const taskbarRs = fs.readFileSync(path.join(root, 'src-tauri/src/taskbar.rs'), 'utf8');
    expect(taskbarRs).toContain('ITaskbarList3');
    expect(taskbarRs).toContain('ThumbBarAddButtons');
    expect(taskbarRs).toContain('ThumbBarUpdateButtons');

    const tvShellSrc = fs.readFileSync(path.join(root, 'src/tv/TvShell.vue'), 'utf8');
    expect(tvShellSrc).toContain('v-if="!isInDetailDrill"');
    expect(tvShellSrc).toContain('tv-track-list-single');
    expect(tvShellSrc).toContain('data-tv-exit-confirm-modal');

    const tvStageSrc = fs.readFileSync(path.join(root, 'src/tv/TvNowPlayingStage.vue'), 'utf8');
    expect(tvStageSrc).toContain('data-tv-ktv-playmode');

    const mainActKt = fs.readFileSync(
      path.join(root, 'android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt'),
      'utf8',
    );
    expect(mainActKt).toContain('launchSafeFileChooser');
    expect(mainActKt).toContain('KEYCODE_MEDIA_SKIP_FORWARD');

    const playbackKt = fs.readFileSync(
      path.join(root, 'android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt'),
      'utf8',
    );
    expect(playbackKt).toContain('override fun onMediaButtonEvent(');
    expect(playbackKt).toContain('com.android.music.musicservicecommand.next');

    const lanServerKt = fs.readFileSync(
      path.join(root, 'android/app/src/main/java/com/xhd2005/puretone/plugins/MeluneLanHostServer.kt'),
      'utf8',
    );
    expect(lanServerKt).toContain('path == "/transfer"');
    expect(lanServerKt).toContain('path == "/api/v1/transfer/push"');
    expect(lanServerKt).toContain('lan-quick-transfer');
  });
});
