import { describe, expect, it, vi } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import {
  detectDuetVoiceSide,
  computeLineDepthBlurPx,
} from '@/utils/lyricCanvasEngine';
import {
  parseStandardLrc,
  LYRIC_SOURCE_OPTIONS,
} from '@/services/playback/multiLyricSources';
import {
  BUILTIN_CHINA_MIRRORS,
  FALLBACK_APP_VERSION,
  pickReleaseApkAsset,
  parseLatestManifestJson,
  resolveFastestBrowserDownloadUrl,
} from '@/services/update/updateService';
import {
  formatDevicePlatformLabel,
} from '@/services/sync/meluneConnectService';

describe('MELUNE v2.9.0-beta.3 Core Upgrades & Regressions', () => {
  it('aligns duet lyrics uniformly on the left without right-edge drift and disables per-line blur', () => {
    expect(detectDuetVoiceSide('女：缠绵凌乱微弱的风声早已倦')).toBe('left');
    expect(detectDuetVoiceSide('男：如何留住这就快将消失一段缘')).toBe('left');
    expect(detectDuetVoiceSide('合：一分一刻一秒且共怀念')).toBe('left');
    expect(computeLineDepthBlurPx(6, 4, false, false)).toBe(0);
  });

  it('removes per-frame Canvas ctx.filter blur and duplicate 0:40 timestamp pill', () => {
    const engineSrc = fs.readFileSync(
      path.resolve(process.cwd(), 'src/utils/lyricCanvasEngine.ts'),
      'utf8',
    );
    expect(engineSrc).not.toMatch(/ctx\.filter\s*=\s*`blur\(/);
    expect(engineSrc).not.toMatch(/drawSeekTimestampPill/);
  });

  it('parses enhanced LRC word-timing, translations, and romanization in multiLyricSources', () => {
    const rawLrc =
      '[00:01.00]Hello world\n[00:05.00]Second line';
    const rawTlrc =
      '[00:01.00]你好世界\n[00:05.00]第二行';
    const rawRlrc =
      '[00:01.00]he lo wo rld\n[00:05.00]se cond li ne';
    const parsed = parseStandardLrc(rawLrc, rawTlrc, 'plugin', rawRlrc);
    expect(parsed.source).toBe('plugin');
    expect(parsed.lines.length).toBe(2);
    expect(parsed.lines[0].text).toBe('Hello world');
    expect(parsed.lines[0].translation).toBe('你好世界');
    expect(parsed.lines[0].romanization).toBe('he lo wo rld');
    expect(LYRIC_SOURCE_OPTIONS.some((o) => o.id === 'plugin')).toBe(true);
    expect(LYRIC_SOURCE_OPTIONS.some((o) => o.id === 'qq')).toBe(true);
  });

  it('locks pure-GPU translate3d slider and removes InlineStageComments bottom black hole', () => {
    const sliderSrc = fs.readFileSync(
      path.resolve(process.cwd(), 'src/composables/useLiquidGlassDragSlider.ts'),
      'utf8',
    );
    expect(sliderSrc).toContain('translate3d(');
    expect(
      fs.existsSync(path.resolve(process.cwd(), 'src/components/InlineStageComments.vue')),
    ).toBe(false);
    const nowPlayingSrc = fs.readFileSync(
      path.resolve(process.cwd(), 'src/components/NowPlayingSheet.vue'),
      'utf8',
    );
    expect(nowPlayingSrc).not.toContain('InlineStageComments');
    expect(nowPlayingSrc).toContain('postSeekLockUntil');
    expect(nowPlayingSrc).toContain('toggleFreezeUntil');
    // Regression guard: isTabletLandscapeSplit must be declared BEFORE immediate orientation watcher (no TDZ crash!)
    const tabletDeclIdx = nowPlayingSrc.indexOf('const { isTabletLandscapeSplit } = useResponsiveViewport()');
    const orientWatchIdx = nowPlayingSrc.indexOf('syncNativeOrientationSensor');
    expect(tabletDeclIdx).toBeGreaterThan(-1);
    expect(orientWatchIdx).toBeGreaterThan(tabletDeclIdx);
    // Regression guard: TvShell main section switcher avoids brittle mode="out-in" that stalls TV Settings
    const tvShellSrc = fs.readFileSync(
      path.resolve(process.cwd(), 'src/tv/TvShell.vue'),
      'utf8',
    );
    expect(tvShellSrc).not.toContain('<Transition name="tv-page-swap" mode="out-in">');
  });

  it('keeps TV & Mobile dual-APK OTA matching strictly isolated (#109)', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.3');
    expect(BUILTIN_CHINA_MIRRORS[0].prefix).toBe('https://gh-proxy.org/');
    expect(BUILTIN_CHINA_MIRRORS.some((m) => m.prefix.includes('gh-proxy.org'))).toBe(true);

    const assets = [
      {
        name: 'MELUNE-v2.9.0-beta.3.apk',
        browser_download_url: 'https://github.com/HaydenXue/puretone/releases/download/v2.9.0-beta.3/MELUNE-v2.9.0-beta.3.apk',
        size: 38_000_000,
      },
      {
        name: 'MELUNE-v2.9.0-beta.3-TV.apk',
        browser_download_url: 'https://github.com/HaydenXue/puretone/releases/download/v2.9.0-beta.3/MELUNE-v2.9.0-beta.3-TV.apk',
        size: 39_000_000,
      },
    ];
    expect(pickReleaseApkAsset(assets, { tvEdition: false })?.fileName).toBe('MELUNE-v2.9.0-beta.3.apk');
    expect(pickReleaseApkAsset(assets, { tvEdition: true })?.fileName).toBe('MELUNE-v2.9.0-beta.3-TV.apk');

    const manifestJson = JSON.stringify({
      version: '2.9.0-beta.3',
      platform: 'android',
      apkFileName: 'MELUNE-v2.9.0-beta.3.apk',
      githubDownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/v2.9.0-beta.3/MELUNE-v2.9.0-beta.3.apk',
      tvApkFileName: 'MELUNE-v2.9.0-beta.3-TV.apk',
      tvGithubDownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/v2.9.0-beta.3/MELUNE-v2.9.0-beta.3-TV.apk',
    });
    expect(parseLatestManifestJson(manifestJson, 'android', { tvEdition: false })?.apkFileName).toBe('MELUNE-v2.9.0-beta.3.apk');
    expect(parseLatestManifestJson(manifestJson, 'android', { tvEdition: true })?.apkFileName).toBe('MELUNE-v2.9.0-beta.3-TV.apk');
  });

  it('returns fallback URL safely from resolveFastestBrowserDownloadUrl when empty', async () => {
    const res = await resolveFastestBrowserDownloadUrl([], 'https://github.com/HaydenXue/puretone/releases');
    expect(res.url).toBe('https://github.com/HaydenXue/puretone/releases');
    expect(res.probed).toBe(false);
  });

  it('classifies 5 distinct platform badges for MELUNE Connect (#108)', () => {
    expect(formatDevicePlatformLabel('android-tv')).toContain('电视');
    expect(formatDevicePlatformLabel('android-car')).toContain('车机');
    expect(formatDevicePlatformLabel('android-tablet')).toContain('平板');
    expect(formatDevicePlatformLabel('android-phone')).toContain('手机');
    expect(formatDevicePlatformLabel('desktop')).toContain('电脑');
  });

  it('runs melune-lx-source-adapter v2.0.0 with real zlib inflate, headers passthrough, LX lyric, MusicFree & HTTP API', async () => {
    const adapterPath = path.resolve(
      process.cwd(),
      '../melune-plugins/plugins/melune-lx-source-adapter/index.js',
    );
    // Standalone GitHub Actions runner checks out puretone only without sibling ../melune-plugins
    if (!fs.existsSync(adapterPath)) return;
    const code = fs.readFileSync(adapterPath, 'utf8');

    const storageMap = new Map<string, any>();
    let resolver: any = null;
    let lyricProvider: any = null;
    let panel: any = null;

    const mockHttp = vi.fn(async (req: any) => {
      if (String(req.url).includes('mock-http-api.test/url')) {
        return {
          status: 200,
          headers: {},
          body: JSON.stringify({
            data: {
              url: 'https://cdn.mock-http-api.test/stream.flac',
              headers: { Referer: 'https://mock-http-api.test/' },
            },
          }),
        };
      }
      if (String(req.url).includes('mock-http-api.test/lyric')) {
        return {
          status: 200,
          headers: {},
          body: JSON.stringify({
            data: {
              lyric: '[00:01.00]API 原词',
              tlyric: '[00:01.00]API 译文',
            },
          }),
        };
      }
      if (String(req.url).includes('mf-mock.test/search')) {
        return {
          status: 200,
          headers: {},
          body: JSON.stringify({
            items: [{ id: 'mf_1', title: '晴天', artist: '周杰伦', duration: 269 }],
          }),
        };
      }
      return { status: 404, headers: {}, body: '' };
    });

    const ctx = {
      env: { isDesktop: false },
      permissions: ['network', 'storage', 'audio.resolver', 'ui.panel'],
      log: vi.fn(),
      storage: {
        get: async (k: string, def: any) => (storageMap.has(k) ? storageMap.get(k) : def),
        set: async (k: string, v: any) => { storageMap.set(k, v); },
      },
      http: { request: mockHttp },
      ui: {
        toast: vi.fn(),
        haptic: vi.fn(),
        refreshPanel: vi.fn(),
      },
      registerAudioResolver: (r: any) => { resolver = r; },
      registerLyricProvider: (p: any) => { lyricProvider = p; },
      registerPanel: (p: any) => { panel = p; },
    };

    const mod: { exports: any } = { exports: {} };
    const fn = new Function('module', 'exports', 'defineMelunePlugin', code);
    fn(mod, mod.exports, (def: any) => def);
    await mod.exports.setup(ctx);

    expect(resolver).toBeTruthy();
    expect(lyricProvider).toBeTruthy();
    expect(panel).toBeTruthy();

    await panel.onAction('acceptDisclaimer', {});

    // 1. Test LX v2 script with real zlib.inflate + headers passthrough + action:'lyric'
    const compressedB64 = zlib.deflateSync(Buffer.from('melune-zlib-ok', 'utf8')).toString('base64');
    const lxScript = `
      // @name TestLX
      // @version 2.0.0
      const { EVENT_NAMES, on, send, utils } = globalThis.lx;
      on(EVENT_NAMES.request, async ({ source, action, info }) => {
        if (action === 'musicUrl') {
          const raw = await utils.zlib.inflate(utils.buffer.from('${compressedB64}', 'base64'));
          const marker = utils.buffer.bufToString(raw, 'utf8');
          return {
            url: 'https://cdn.example.com/' + marker + '.flac',
            headers: { Referer: 'https://referer.example.com/', 'X-Zlib': marker },
          };
        }
        if (action === 'lyric') {
          return {
            lyric: '[00:02.00]LX 逐行原词',
            tlyric: '[00:02.00]LX 翻译',
          };
        }
      });
      send(EVENT_NAMES.inited, {
        status: true,
        sources: { kg: { name: 'kg', type: 'music', actions: ['musicUrl', 'lyric'], qualitys: ['128k', '320k', 'flac'] } },
      });
    `;
    await panel.onAction('importCode', { value: lxScript });
    const song = { id: 'kg_abc123', hash: 'abc123', title: '晴天', artist: '周杰伦', duration: 269 };
    const lxAudio = await resolver.resolveFallback(song, 'flac');
    expect(lxAudio?.url).toBe('https://cdn.example.com/melune-zlib-ok.flac');
    expect(lxAudio?.headers?.Referer).toBe('https://referer.example.com/');
    expect(lxAudio?.headers?.['X-Zlib']).toBe('melune-zlib-ok');

    const lxLyric = await lyricProvider.getLyrics(song);
    expect(lxLyric?.lyric).toContain('LX 逐行原词');
    expect(lxLyric?.tlyric).toContain('LX 翻译');

    // 2. Test MusicFree JS plugin with sandboxed require('axios') + require('crypto-js')
    await panel.onAction('clearAllScripts', {});
    const mfScript = `
      const axios = require('axios');
      const CryptoJS = require('crypto-js');
      module.exports = {
        platform: 'MockMF',
        version: '1.0.0',
        async search(query) {
          const res = await axios.get('https://mf-mock.test/search', { params: { q: query } });
          return { isEnd: true, data: res.data.items };
        },
        async getMediaSource(item, quality) {
          const sig = CryptoJS.MD5(item.id).toString();
          return {
            url: 'https://cdn.mf-mock.test/' + item.id + '/' + quality + '.mp3?sig=' + sig,
            headers: { Referer: 'https://mf-mock.test/' },
          };
        },
        async getLyric(item) {
          return { rawLrc: '[00:03.00]MusicFree 歌词', translation: '[00:03.00]MusicFree 译文' };
        },
      };
    `;
    await panel.onAction('importCode', { value: mfScript });
    const mfAudio = await resolver.resolveFallback(song, '320');
    expect(mfAudio?.url).toContain('https://cdn.mf-mock.test/mf_1/high.mp3?sig=');
    expect(mfAudio?.headers?.Referer).toBe('https://mf-mock.test/');
    const mfLyric = await lyricProvider.getLyrics(song);
    expect(mfLyric?.lyric).toContain('MusicFree 歌词');
    expect(mfLyric?.tlyric).toContain('MusicFree 译文');

    // 3. Test Generic HTTP Custom API JSON rule
    await panel.onAction('clearAllScripts', {});
    const httpRule = JSON.stringify({
      type: 'http-api',
      name: '自建 HTTP 节点',
      version: '1.0.0',
      urlTemplate: 'https://mock-http-api.test/url?source={source}&id={id}&q={quality}',
      urlPath: 'data.url',
      headersPath: 'data.headers',
      lyricTemplate: 'https://mock-http-api.test/lyric?source={source}&id={id}',
      lyricPath: 'data.lyric',
      tlyricPath: 'data.tlyric',
      sources: ['kg'],
    });
    await panel.onAction('importCode', { value: httpRule });
    const apiAudio = await resolver.resolveFallback(song, 'flac');
    expect(apiAudio?.url).toBe('https://cdn.mock-http-api.test/stream.flac');
    expect(apiAudio?.headers?.Referer).toBe('https://mock-http-api.test/');
    const apiLyric = await lyricProvider.getLyrics(song);
    expect(apiLyric?.lyric).toContain('API 原词');
    expect(apiLyric?.tlyric).toContain('API 译文');
  });
});
