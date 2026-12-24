import fs from 'node:fs';
import path from 'node:path';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { createPinia, setActivePinia } from 'pinia';
import type { Song } from '@/types/music';

const mocks = vi.hoisted(() => ({
  isSupported: vi.fn().mockResolvedValue(true),
  getState: vi.fn().mockResolvedValue({ state: null }),
  addListener: vi.fn().mockResolvedValue(null),
  cast: vi.fn(),
  switchTrack: vi.fn(),
  disconnect: vi.fn(),
  setVolume: vi.fn().mockResolvedValue({ ok: true }),
  resolvePlayableStream: vi.fn(),
  clearCachedResolvedStream: vi.fn(),
  echoPlay: vi.fn().mockResolvedValue(undefined),
  echoPause: vi.fn().mockResolvedValue(undefined),
  echoLoad: vi.fn().mockResolvedValue(undefined),
  mediaCommandHandlers: [] as Array<(ev: { command: string; positionMs?: number }) => void>,
  castStateListeners: [] as Array<(ev: { state: any }) => void>,
}));

vi.mock('@/native/dlnaCast', async (importOriginal) => {
  const actual = await importOriginal<typeof import('@/native/dlnaCast')>();
  return {
    ...actual,
    dlnaCast: {
      isSupported: () => mocks.isSupported(),
      getState: () => mocks.getState(),
      addListener: (cb: any) => {
        mocks.castStateListeners.push(cb);
        return Promise.resolve(null);
      },
      cast: (...args: any[]) => mocks.cast(...args),
      switchTrack: (...args: any[]) => mocks.switchTrack(...args),
      disconnect: (...args: any[]) => mocks.disconnect(...args),
      setVolume: (...args: any[]) => mocks.setVolume(...args),
      search: vi.fn().mockResolvedValue({ devices: [] }),
      control: vi.fn().mockResolvedValue({ ok: true }),
    },
  };
});

vi.mock('@/services/playback/urlResolver', async (importOriginal) => {
  const actual = await importOriginal<typeof import('@/services/playback/urlResolver')>();
  return {
    ...actual,
    resolvePlayableStream: (...args: any[]) => mocks.resolvePlayableStream(...args),
    clearCachedResolvedStream: (...args: any[]) => mocks.clearCachedResolvedStream(...args),
  };
});

vi.mock('@/native/echoPlayer', () => ({
  echoPlayer: {
    play: (...args: any[]) => mocks.echoPlay(...args),
    pause: (...args: any[]) => mocks.echoPause(...args),
    stop: vi.fn().mockResolvedValue(undefined),
    seek: vi.fn().mockResolvedValue(undefined),
    setVolume: vi.fn().mockResolvedValue(undefined),
    setRepeatOne: vi.fn().mockResolvedValue(undefined),
    setFavoriteState: vi.fn().mockResolvedValue(undefined),
    setPlayModeState: vi.fn().mockResolvedValue(undefined),
    setVolumeLeveling: vi.fn().mockResolvedValue(undefined),
    setEqPreset: vi.fn().mockResolvedValue(undefined),
    setEqBands: vi.fn().mockResolvedValue(undefined),
    setTransitionConfig: vi.fn().mockResolvedValue(undefined),
    setTransitionFadeMs: vi.fn().mockResolvedValue(undefined),
    setSpeed: vi.fn().mockResolvedValue(undefined),
    setDesktopLyricsLines: vi.fn().mockResolvedValue(undefined),
    setDesktopLyricsTimeline: vi.fn().mockResolvedValue(undefined),
    setNativeLiveLyricSyncEnabled: vi.fn().mockResolvedValue(undefined),
    setLiveLyric: vi.fn().mockResolvedValue(undefined),
    setBluetoothCarLyrics: vi.fn().mockResolvedValue(undefined),
    setLoudnessConfig: vi.fn().mockResolvedValue(undefined),
    setAudioCacheMaxMb: vi.fn().mockResolvedValue({ usedBytes: 0, maxBytes: 0, maxMb: 0 }),
    syncNativePlaybackContext: vi.fn().mockResolvedValue(undefined),
    syncFullQueueCatalog: vi.fn().mockResolvedValue(undefined),
    syncCarBrowseCollections: vi.fn().mockResolvedValue(undefined),
    load: (...args: any[]) => mocks.echoLoad(...args),
    syncUpcomingTracks: vi.fn().mockResolvedValue(undefined),
    onTimeUpdate: vi.fn().mockResolvedValue(undefined),
    onStateChange: vi.fn().mockResolvedValue(undefined),
    onError: vi.fn().mockResolvedValue(undefined),
    onPlaybackRecovery: vi.fn().mockResolvedValue(undefined),
    onMediaCommand: vi.fn(async (cb: any) => {
      mocks.mediaCommandHandlers.push(cb);
      return undefined;
    }),
    onTrackAutoAdvanced: vi.fn().mockResolvedValue(undefined),
    onLoudnessStats: vi.fn().mockResolvedValue(undefined),
    onSleepTimerEnded: vi.fn().mockResolvedValue(undefined),
    onExclusiveAudioStatus: vi.fn().mockResolvedValue(undefined),
    onAudioSpec: vi.fn().mockResolvedValue(undefined),
    getExclusiveAudioStatus: vi.fn().mockResolvedValue(null),
    getState: vi.fn().mockResolvedValue(null),
    clearSleepTimer: vi.fn().mockResolvedValue(undefined),
    setSleepTimer: vi.fn().mockResolvedValue(undefined),
    fadeOutAndPause: vi.fn().mockResolvedValue(undefined),
    crossfadeToTrack: vi.fn().mockResolvedValue(undefined),
  },
}));

import {
  dlnaCast,
  guessCastMimeType,
  hasCastBlockingHeaders,
  normalizeUnicastTarget,
} from '@/native/dlnaCast';
import { usePlayerStore } from '@/stores/player';

const ROOT = path.resolve(__dirname, '..');
const read = (rel: string) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

const SONG: Song = {
  id: 'song-dlna-1',
  hash: 'HASH1234567890',
  title: '晴天',
  artist: '周杰伦',
  album: '叶惠美',
  duration: 214,
  coverUrl: 'https://example.com/cover.jpg',
};

const DEVICE = {
  id: 'http://192.0.2.10:8200/device/desc.xml',
  name: '客厅音箱',
  address: '192.0.2.10',
  isTv: false,
};

function castState(overrides: Record<string, unknown> = {}) {
  return {
    casting: true,
    device: DEVICE,
    phase: 'playing',
    title: SONG.title,
    artist: SONG.artist,
    album: SONG.album,
    coverUrl: SONG.coverUrl,
    positionMs: 0,
    durationMs: 214000,
    volume: 35,
    mimeType: 'audio/mpeg',
    isTrial: false,
    errorCode: '',
    errorMessage: '',
    ...overrides,
  };
}

describe('DLNA cast native bridge helpers (Phase 1)', () => {
  it('normalizes unicast SSDP targets and rejects malformed input', () => {
    expect(normalizeUnicastTarget('192.0.2.10')).toBe('192.0.2.10:1900');
    expect(normalizeUnicastTarget(' 192.0.2.10:1900 ')).toBe('192.0.2.10:1900');
    expect(normalizeUnicastTarget('http://192.168.1.50:8200/desc.xml')).toBe('192.168.1.50:8200');
    expect(normalizeUnicastTarget('')).toBe('');
    expect(normalizeUnicastTarget('not an ip')).toBe('');
    expect(normalizeUnicastTarget('192.168.1.50:99999')).toBe('');
  });

  it('guesses cast MIME from URL extension first and rejects unsupported formats', () => {
    expect(guessCastMimeType('http://cdn.example/a.mp3?token=1', 'flac')).toBe('audio/mpeg');
    expect(guessCastMimeType('http://cdn.example/a.flac#x', '320')).toBe('audio/flac');
    expect(guessCastMimeType('http://cdn.example/a.m4a', '320')).toBe('audio/mp4');
    expect(guessCastMimeType('http://cdn.example/a.aac', '128')).toBe('audio/aac');
    expect(guessCastMimeType('http://cdn.example/stream', 'flac')).toBe('audio/flac');
    expect(guessCastMimeType('http://cdn.example/stream', '128')).toBe('audio/mpeg');
    expect(guessCastMimeType('http://cdn.example/a.wav', '320')).toBe('');
    expect(guessCastMimeType('http://cdn.example/a.ape', 'flac')).toBe('');
  });

  it('detects blocking headers required for proxy forwarding', () => {
    expect(hasCastBlockingHeaders(undefined)).toBe(false);
    expect(hasCastBlockingHeaders({})).toBe(false);
    expect(hasCastBlockingHeaders({ Referer: '', 'User-Agent': '   ' })).toBe(false);
    expect(hasCastBlockingHeaders({ Referer: 'https://example.com' })).toBe(true);
    expect(hasCastBlockingHeaders({ 'X-Token': 'abc' })).toBe(true);
  });

  it('web fallback never claims DLNA support', async () => {
    const actual = await vi.importActual<typeof import('@/native/dlnaCast')>('@/native/dlnaCast');
    expect(await actual.dlnaCast.isSupported()).toBe(false);
    const search = await actual.dlnaCast.search({ timeoutMs: 1000 });
    expect(search.devices).toEqual([]);
    const cast = await actual.dlnaCast.cast({ device: DEVICE, url: 'http://cdn.example/a.mp3', title: 't' });
    expect(cast.ok).toBe(false);
    expect(cast.errorCode).toBe('UNSUPPORTED_PLATFORM');
    expect(await actual.dlnaCast.addListener(() => {})).toBeNull();
  });
});

describe('DLNA cast store dispatch (Phase 1)', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
    vi.clearAllMocks();
    mocks.isSupported.mockResolvedValue(true);
    mocks.getState.mockResolvedValue({ state: null });
    mocks.addListener.mockResolvedValue(null);
    mocks.setVolume.mockResolvedValue({ ok: true });
    mocks.echoPlay.mockResolvedValue(undefined);
    mocks.echoPause.mockResolvedValue(undefined);
    mocks.echoLoad.mockResolvedValue(undefined);
    mocks.clearCachedResolvedStream.mockReset();
    mocks.mediaCommandHandlers.length = 0;
    mocks.castStateListeners.length = 0;
    mocks.switchTrack.mockImplementation(async (req: any) => ({
      ok: true,
      state: castState({
        title: req.title,
        artist: req.artist || '',
        durationMs: req.durationMs || 214000,
        trackSeq: req.trackSeq || 0,
        positionMs: 0,
      }),
    }));
  });

  it('resolves a fresh direct URL and casts MIME/headers to the native plugin', async () => {
    const player = usePlayerStore();
    player.queue = [SONG];
    player.currentIndex = 0;
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
      quality: '320',
      sourceTag: '高品 320k',
      isUnblocked: false,
      headers: {},
    });
    mocks.cast.mockResolvedValue({ ok: true, state: castState() });

    const ok = await player.startCasting(DEVICE);

    expect(ok).toBe(true);
    expect(mocks.clearCachedResolvedStream).toHaveBeenCalledWith(SONG);
    expect(mocks.resolvePlayableStream).toHaveBeenCalledWith(
      SONG,
      expect.any(String),
      expect.objectContaining({ bypassCache: true }),
    );
    expect(mocks.cast).toHaveBeenCalledWith(
      expect.objectContaining({
        device: DEVICE,
        title: '晴天',
        url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
        mimeType: 'audio/mpeg',
        durationMs: 214000,
        headers: {},
        isTrial: false,
      }),
    );
    expect(player.isCasting).toBe(true);
    expect(player.castTarget?.name).toBe('客厅音箱');
    expect(player.castPhase).toBe('playing');
    expect(player.castVolume).toBe(35);
    expect(player.isPlaying).toBe(true);
  });

  it('rejects local cache, header-bound and unsupported-format sources before native cast', async () => {
    const player = usePlayerStore();
    player.queue = [SONG];
    player.currentIndex = 0;

    mocks.resolvePlayableStream.mockResolvedValueOnce({
      url: 'https://melune.local.cache/v2%3Aabc',
      quality: '320',
      sourceTag: '本地缓存',
      isUnblocked: false,
    });
    expect(await player.startCasting(DEVICE)).toBe(false);
    expect(mocks.cast).not.toHaveBeenCalled();

    mocks.resolvePlayableStream.mockResolvedValueOnce({
      url: 'https://m801.music.126.net/track.mp3',
      quality: '320',
      sourceTag: '网易云',
      isUnblocked: false,
      headers: { Referer: 'https://music.163.com' },
    });
    expect(await player.startCasting(DEVICE)).toBe(false);
    expect(mocks.cast).not.toHaveBeenCalled();

    mocks.resolvePlayableStream.mockResolvedValueOnce({
      url: 'https://cdn.example/track.wav',
      quality: 'flac',
      sourceTag: '本地无损',
      isUnblocked: false,
    });
    expect(await player.startCasting(DEVICE)).toBe(false);
    expect(mocks.cast).not.toHaveBeenCalled();
  });

  it('marks trial streams and forwards the notice flag to native', async () => {
    const player = usePlayerStore();
    player.queue = [SONG];
    player.currentIndex = 0;
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/trial.mp3',
      quality: '128',
      sourceTag: '试听片段',
      isUnblocked: false,
    });
    mocks.cast.mockResolvedValue({ ok: true, state: castState({ isTrial: true }) });
    expect(await player.startCasting(DEVICE)).toBe(true);
    expect(mocks.cast).toHaveBeenCalledWith(expect.objectContaining({ isTrial: true }));
  });

  it('routes play/pause through echoPlayer and switches cast tracks on next/previous (Phase 2)', async () => {
    const player = usePlayerStore();
    player.queue = [SONG, { ...SONG, id: 'song-2', title: '七里香' }];
    player.currentIndex = 0;
    mocks.cast.mockResolvedValue({ ok: true, state: castState() });
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
      quality: '320',
      sourceTag: '高品 320k',
      isUnblocked: false,
      headers: {},
    });
    expect(await player.startCasting(DEVICE)).toBe(true);
    player.isPlaying = false;

    await player.togglePlay(true);
    expect(mocks.echoPlay).toHaveBeenCalledTimes(1);
    expect(player.isPlaying).toBe(false); // actual state comes from native cast event

    await player.togglePlay(false);
    expect(mocks.echoPause).toHaveBeenCalledTimes(1);

    await player.next();
    expect(player.currentIndex).toBe(1);
    expect(mocks.switchTrack).toHaveBeenCalledWith(
      expect.objectContaining({
        device: DEVICE,
        title: '七里香',
        trackSeq: 1,
      }),
    );
    expect(mocks.echoLoad).not.toHaveBeenCalled();

    await player.previous();
    expect(player.currentIndex).toBe(0);
    expect(mocks.switchTrack).toHaveBeenCalledTimes(2);
    expect(mocks.switchTrack).toHaveBeenLastCalledWith(
      expect.objectContaining({ title: '晴天', trackSeq: 2 }),
    );

    mocks.disconnect.mockResolvedValue({
      ok: true,
      state: castState({ casting: false, device: null, phase: 'idle' }),
    });
    await player.stopCasting();
    expect(mocks.disconnect).toHaveBeenCalledTimes(1);
    expect(player.isCasting).toBe(false);
  });

  it('auto-advances on native near-end and skips non-castable local tracks', async () => {
    const player = usePlayerStore();
    await player.hydrate();
    const localSong: Song = { ...SONG, id: 'local-1', hash: '', title: '本地无损', resolvedUrl: 'content://media/external/audio/1' };
    const thirdSong: Song = { ...SONG, id: 'song-3', hash: 'HASH3', title: '夜曲' };
    player.queue = [SONG, localSong, thirdSong];
    player.currentIndex = 0;
    mocks.cast.mockResolvedValue({ ok: true, state: castState({ trackSeq: 0 }) });
    mocks.resolvePlayableStream.mockImplementation(async (song: Song) => {
      if (song.id === 'local-1') {
        return { url: 'content://media/external/audio/1', quality: 'flac', sourceTag: '本地音乐', isUnblocked: false };
      }
      return {
        url: `http://fs.youthandroid2.kugou.com/202612241200/hash/${song.id}.mp3`,
        quality: '320',
        sourceTag: '高品 320k',
        isUnblocked: false,
        headers: {},
      };
    });
    expect(await player.startCasting(DEVICE)).toBe(true);
    expect(mocks.mediaCommandHandlers.length).toBeGreaterThan(0);

    mocks.mediaCommandHandlers[0]({ command: 'castAutoNext' });
    await vi.waitFor(() => {
      expect(player.currentIndex).toBe(2);
    });
    expect(mocks.switchTrack).toHaveBeenLastCalledWith(
      expect.objectContaining({ title: '夜曲', trackSeq: 1 }),
    );
  });

  it('reloads the current cast song locally after switching and ending cast', async () => {
    const player = usePlayerStore();
    await player.hydrate();
    const secondSong: Song = { ...SONG, id: 'song-2', title: '七里香' };
    player.queue = [SONG, secondSong];
    player.currentIndex = 0;
    mocks.cast.mockResolvedValue({ ok: true, state: castState({ trackSeq: 0 }) });
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
      quality: '320',
      sourceTag: '高品 320k',
      isUnblocked: false,
      headers: {},
    });
    expect(await player.startCasting(DEVICE)).toBe(true);
    await player.next();
    expect(player.currentIndex).toBe(1);
    expect(mocks.switchTrack).toHaveBeenCalledTimes(1);
    expect(mocks.echoLoad).not.toHaveBeenCalled();

    player.currentTimeMs = 42_000;
    const listener = mocks.castStateListeners[0];
    listener({ state: castState({ casting: false, device: null, phase: 'idle' }) });
    await vi.waitFor(() => {
      expect(mocks.echoLoad).toHaveBeenCalled();
    });
    expect(mocks.echoLoad).toHaveBeenLastCalledWith(
      expect.objectContaining({
        metadata: expect.objectContaining({ title: '七里香' }),
        startPositionMs: 42_000,
        autoPlay: true,
      }),
    );
    expect(player.isCasting).toBe(false);
    expect(player.currentIndex).toBe(1);
  });

  it('keeps the current cast track and position when a switch is rejected', async () => {
    const player = usePlayerStore();
    await player.hydrate();
    const secondSong: Song = { ...SONG, id: 'song-2', title: '七里香' };
    player.queue = [SONG, secondSong];
    player.currentIndex = 0;
    mocks.cast.mockResolvedValue({ ok: true, state: castState({ trackSeq: 0 }) });
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
      quality: '320',
      sourceTag: '高品 320k',
      isUnblocked: false,
      headers: {},
    });
    expect(await player.startCasting(DEVICE)).toBe(true);
    player.currentTimeMs = 42_000;
    player.durationMs = 214_000;

    mocks.switchTrack.mockResolvedValueOnce({
      ok: false,
      state: castState({ trackSeq: 0 }),
      errorCode: 'SOURCE_UNREACHABLE',
      errorMessage: '音频直链暂时无法访问',
    });
    await player.next();

    expect(player.currentIndex).toBe(0);
    expect(player.currentSong?.title).toBe('晴天');
    expect(player.currentTimeMs).toBe(42_000);
    expect(player.durationMs).toBe(214_000);
    expect(player.isCasting).toBe(true);
    expect(mocks.echoLoad).not.toHaveBeenCalled();

    // The rejected attempt must not consume a track sequence, so the retry and
    // subsequent native progress events stay aligned with the renderer state.
    mocks.switchTrack.mockImplementation(async (req: any) => ({
      ok: true,
      state: castState({
        title: req.title,
        durationMs: req.durationMs || 214000,
        trackSeq: req.trackSeq || 0,
      }),
    }));
    await player.next();
    expect(player.currentIndex).toBe(1);
    expect(mocks.switchTrack).toHaveBeenLastCalledWith(expect.objectContaining({ trackSeq: 1 }));
    expect(player.currentTimeMs).toBe(0);
  });

  it('restarts the new track once when renderer reports EOF right after switching', async () => {
    const player = usePlayerStore();
    await player.hydrate();
    const secondSong: Song = { ...SONG, id: 'song-2', title: '七里香' };
    player.queue = [SONG, secondSong];
    player.currentIndex = 0;
    mocks.cast.mockResolvedValue({ ok: true, state: castState({ trackSeq: 0 }) });
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
      quality: '320',
      sourceTag: '高品 320k',
      isUnblocked: false,
      headers: {},
    });
    expect(await player.startCasting(DEVICE)).toBe(true);
    await player.next();
    expect(player.currentIndex).toBe(1);
    expect(mocks.switchTrack).toHaveBeenCalledTimes(1);
    player.currentTimeMs = player.durationMs;
    mocks.echoPlay.mockClear();

    mocks.mediaCommandHandlers[0]({ command: 'castAutoNext' });
    await vi.waitFor(() => {
      expect(mocks.echoPlay).toHaveBeenCalled();
    });
    expect(player.currentIndex).toBe(1);
    expect(mocks.switchTrack).toHaveBeenCalledTimes(1);

    // A second EOF for the same track must advance normally (never loop).
    player.currentTimeMs = player.durationMs;
    mocks.mediaCommandHandlers[0]({ command: 'castAutoNext' });
    await vi.waitFor(() => {
      expect(mocks.switchTrack).toHaveBeenCalledTimes(2);
    });
  });

  it('restarts the same cast track on near-end in repeat-one mode', async () => {
    const player = usePlayerStore();
    await player.hydrate();
    player.queue = [SONG];
    player.currentIndex = 0;
    player.playMode = 'repeat-one';
    mocks.cast.mockResolvedValue({ ok: true, state: castState() });
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
      quality: '320',
      sourceTag: '高品 320k',
      isUnblocked: false,
      headers: {},
    });
    expect(await player.startCasting(DEVICE)).toBe(true);
    mocks.switchTrack.mockClear();

    mocks.mediaCommandHandlers[0]({ command: 'castAutoNext' });
    await vi.waitFor(() => {
      expect(mocks.echoPlay).toHaveBeenCalled();
    });
    expect(player.currentIndex).toBe(0);
    expect(mocks.switchTrack).not.toHaveBeenCalled();
  });

  it('syncs remote stop/pause phase and restores local timeline on device loss', async () => {
    const player = usePlayerStore();
    await player.hydrate();
    player.queue = [SONG];
    player.currentIndex = 0;
    mocks.cast.mockResolvedValue({ ok: true, state: castState() });
    mocks.resolvePlayableStream.mockResolvedValue({
      url: 'http://fs.youthandroid2.kugou.com/202612241200/hash/track.mp3',
      quality: '320',
      sourceTag: '高品 320k',
      isUnblocked: false,
    });
    expect(await player.startCasting(DEVICE)).toBe(true);

    const listener = mocks.castStateListeners[0];
    expect(typeof listener).toBe('function');
    listener({ state: castState({ phase: 'stopped' }) });
    expect(player.isCasting).toBe(true);
    expect(player.isPlaying).toBe(false);
    expect(player.castPhase).toBe('stopped');

    listener({
      state: castState({ casting: false, device: null, phase: 'error', errorCode: 'DEVICE_LOST', errorMessage: '投放设备已离线或连接中断，已退出投放' }),
    });
    expect(player.isCasting).toBe(false);
    expect(player.castPhase).toBe('error');
  });
});

describe('DLNA cast Phase 1 source contract guards', () => {
  it('ships API 24 gate, overrideLibrary, LAN cleartext and protocol fixes', () => {
    const manifest = read('android/app/src/main/AndroidManifest.xml');
    expect(manifest).toContain('tools:overrideLibrary="com.hchen.superlyricapi,com.yinnho.upnpcast"');

    const nsc = read('android/app/src/main/res/xml/network_security_config.xml');
    expect(nsc).toContain('<base-config cleartextTrafficPermitted="true">');

    const controller = read('android/app/src/main/java/com/xhd2005/puretone/player/DlnaCastController.kt');
    expect(controller).toContain('UNSUPPORTED_ANDROID');
    expect(controller).toContain('UNSUPPORTED_SOURCE');
    expect(controller).toContain('UNSUPPORTED_HEADERS');
    expect(controller).toContain('UNSUPPORTED_FORMAT');
    expect(controller).toContain('SOURCE_UNREACHABLE');
    expect(controller).toContain('DEVICE_LOST');

    const androidRuntime = read('android/app/src/main/java/com/xhd2005/puretone/player/DlnaCastAndroid.kt');
    expect(androidRuntime).toContain('Build.VERSION.SDK_INT >= Build.VERSION_CODES.N');

    const ssdp = read('android/upnpcast/src/main/java/com/yinnho/upnpcast/internal/discovery/SsdpDeviceDiscovery.kt');
    expect(ssdp).toContain('joinToString("\\r\\n")');
    expect(ssdp).toContain('unicastTargets');

    const http = read('android/upnpcast/src/main/java/com/yinnho/upnpcast/internal/core/UpnpHttp.kt');
    expect(http).toContain('""".trimIndent().trim()');
  });

  it('registers the plugin and thin playback-service branch without inline secrets', () => {
    const mainActivity = read('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    expect(mainActivity).toContain('registerPlugin(DlnaCastPlugin::class.java)');

    const plugin = read('android/app/src/main/java/com/xhd2005/puretone/plugins/DlnaCastPlugin.kt');
    expect(plugin).toContain('@CapacitorPlugin(name = "DlnaCast")');
    expect(plugin).toContain('fun search(');
    expect(plugin).toContain('fun cast(');
    expect(plugin).toContain('fun control(');
    expect(plugin).toContain('fun disconnect(');

    const service = read('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(service).toContain('castModeActive');
    expect(service).toContain('handleDlnaCastStateChanged');
    expect(service).toContain('handleDlnaCastProgress');
    expect(service).toContain('DLNA_CAST_START');
    expect(service).toContain('DLNA_CAST_END');
  });

  it('keeps cast UI entry API-gated and Chromium 80 CSS-safe', () => {
    const sheet = read('src/components/DlnaCastSheet.vue');
    expect(sheet).toContain('lg-sheet-panel');
    expect(sheet).toContain('data-dlna-cast-sheet');
    expect(sheet).not.toContain('oklch(');
    expect(sheet).not.toContain('oklab(');
    expect(sheet).not.toContain(':where(');
    expect(sheet).not.toContain('@layer');

    const nowPlaying = read('src/components/NowPlayingSheet.vue');
    expect(nowPlaying).toContain('data-np-cast-btn');
    expect(nowPlaying).toContain('data-np-cast-badge');
    expect(nowPlaying).toContain('v-if="dlnaSupported"');
    expect(nowPlaying).toContain('ui.openCastSheet()');
    const badgeIndex = nowPlaying.indexOf('data-np-cast-badge');
    const scrubIndex = nowPlaying.indexOf('class="scrub-hit"');
    expect(badgeIndex).toBeGreaterThan(-1);
    expect(badgeIndex).toBeLessThan(scrubIndex);
    expect(nowPlaying).toContain('bg-white/15 text-white/92 text-[10.5px]');

    const playerSrc = read('src/stores/player.ts');
    expect(playerSrc).toContain('const maxExtrapolationMs = castTarget.value ? 1800 : 450');
  });
});

describe('DLNA cast Phase 2 queue, session mapping and recovery contracts', () => {
  it('extends controller and plugin with track switch, near-end and network loss', () => {
    const controller = read('android/app/src/main/java/com/xhd2005/puretone/player/DlnaCastController.kt');
    expect(controller).toContain('suspend fun switchTrack');
    expect(controller).toContain('fun onNearEnd');
    expect(controller).toContain('suspend fun abortForNetworkLoss');
    expect(controller).toContain('NOT_CASTING');
    expect(controller).toContain('NETWORK_LOST');
    expect(controller).toContain('NEAR_END_PLAYING_MS');
    expect(controller).toContain('ensureSwitchPlaying');
    expect(controller).toContain('SWITCH_PLAY_FRESH_POSITION_MS');
    expect(controller).toContain('val trackSeq: Int = 0');

    const plugin = read('android/app/src/main/java/com/xhd2005/puretone/plugins/DlnaCastPlugin.kt');
    expect(plugin).toContain('fun switchTrack');
    expect(plugin).toContain('trackSeq = call.getInt("trackSeq")');
  });

  it('maps cast playback to MediaSession and bypasses DSP in the service', () => {
    const service = read('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(service).toContain('private inner class CastSessionPlayer');
    expect(service).toContain('dispatchCastPlaybackChanged');
    expect(service).toContain('bridgeListener?.onMediaCommand("castAutoNext", null)');
    expect(service).toContain('registerCastNetworkMonitor');
    expect(service).toContain('abortForNetworkLoss');
    expect(service).toContain('applyCastDspBypass');
    expect(service).toContain('bypass || castModeActive');
    expect(service).toContain('castDidSwitchTrack');
    expect(service).toContain('castLastPositionMs');
    expect(service).toContain('override fun getPlaybackState(): Int');
    expect(service).toContain('override fun getMediaMetadata(): MediaMetadata');
  });

  it('drives cast queue, lyrics and transport controls from the frontend', () => {
    const player = read('src/stores/player.ts');
    expect(player).toContain('advanceCastQueue');
    expect(player).toContain('castSwitchToIndex');
    expect(player).toContain('handleCastTrackEnded');
    expect(player).toContain("ev.command === 'castAutoNext'");
    expect(player).toContain('syncLiveLyricLine(ev.currentTimeMs, true)');
    expect(player).toContain('dlnaCast.switchTrack');

    const bridge = read('src/native/dlnaCast.ts');
    expect(bridge).toContain('switchTrack(request: DlnaCastRequest)');
    expect(bridge).toContain('trackSeq?: number');

    const sheet = read('src/components/DlnaCastSheet.vue');
    expect(sheet).toContain('data-dlna-cast-volume');
    expect(sheet).toContain('data-dlna-cast-disconnect');
    expect(sheet).not.toContain('data-dlna-cast-prev');
    expect(sheet).not.toContain('data-dlna-cast-next');
    expect(sheet).not.toContain('data-dlna-cast-toggle');
    expect(sheet).not.toContain('data-dlna-cast-progress');
    expect(sheet).not.toContain('单播 IP 兜底');
    expect(sheet).not.toContain('投放开始时会自动暂停本机播放');

    const effectSheet = read('src/components/AudioEffectSheet.vue');
    expect(effectSheet).toContain('data-audio-cast-bypass');
    expect(effectSheet).toContain('aes-cast-locked');
    expect(effectSheet).not.toContain('oklch(');
    expect(effectSheet).not.toContain(':where(');
    expect(effectSheet).not.toContain('@layer');
  });
});
