import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { notifyNetworkAlive, useNetworkStore } from '../src/stores/network';
import { FALLBACK_APP_VERSION } from '../src/services/update/updateService';

const ROOT = path.resolve(__dirname, '..');
const PLUGINS_ROOT = path.resolve(ROOT, '..', 'melune-plugins');

function readRel(relPath: string): string {
  return fs.readFileSync(path.join(ROOT, relPath), 'utf8');
}

describe('MELUNE v2.8.6 Stable Release — Issues #65-#69 & 4-Platform Release Readiness', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
  });

  it('1. Issue #65 — Smart Zero-Root tiered live lyrics for HyperOS 4 Super Island / lockscreen without breaking ColorOS/OriginOS', () => {
    const publisher = readRel('android/app/src/main/java/com/xhd2005/puretone/player/ColorOsLyricsPublisher.kt');
    const playback = readRel('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    const messages = readRel('src/i18n/messages.ts');

    // Tiered policy: keep ColorOS / OriginOS native LRC untouched; mirror active line on other OEMs via platform MediaMetadata
    expect(publisher).toContain('fun shouldMirrorLiveLyricToSubtitle(rom: DeviceRom): Boolean');
    expect(publisher).toContain('DeviceRom.COLOR_OS, DeviceRom.ORIGIN_OS -> false');
    expect(publisher).toContain('fun resolvePlatformArtistSubtitle(');
    expect(publisher).toContain('fun setSubtitleLiveLyricState(');
    expect(publisher).toContain('putString(MediaMetadata.METADATA_KEY_ARTIST, desiredArtistSubtitle)');
    expect(publisher).toContain('putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, desiredArtistSubtitle)');
    // Real artist remains intact in UCAR / lyricInfo
    expect(publisher).toContain('if (trackArtist.isNotEmpty()) putString(UCAR_ARTIST_KEY, trackArtist)');

    // EchoPlaybackService injects detected ROM and updates publisher on play/pause, toggle, and line tick
    expect(playback).toContain('DeviceRomDetector.detectDeviceRom(Build.MANUFACTURER, Build.BRAND, Build.DISPLAY)');
    expect(playback).toContain('deviceRom = detectedRom');
    expect(playback).toContain('colorOsLyricsPublisher?.setSubtitleLiveLyricState(');
    expect(playback).toContain('colorOsLyricsPublisher?.updateLiveLyric(c, isPlaying = effectiveIsPlaying())');

    // Settings subtitle honestly explains OEM behavior
    expect(messages).toContain('超级岛展开卡与锁屏媒体卡');
    expect(messages).toContain('Super Island expanded & lock-screen cards');
  });

  it('2. Issue #66 — VPN toggle offline banner never sticks: native ConnectivityManager allows TRANSPORT_VPN + HTTP self-heals', async () => {
    const sysPlugin = readRel('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    const echoHttp = readRel('src/native/echoHttp.ts');
    const echoSys = readRel('src/native/echoSystem.ts');

    expect(sysPlugin).toContain('removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)');
    expect(sysPlugin).toContain('caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)');
    expect(sysPlugin).toContain('fun getNetworkStatus(call: PluginCall)');
    expect(sysPlugin).toContain('notifyListeners("networkStatusChange"');
    expect(sysPlugin).toContain('unregisterNetworkCallbackSafe()');

    expect(echoSys).toContain('async getNetworkStatus()');
    expect(echoSys).toContain('async onNetworkStatusChange(');
    expect(echoHttp).toContain('notifyNetworkAlive()');

    // Behavioral verification: stuck offline immediately heals when any HTTP response arrives
    const net = useNetworkStore();
    net.init();
    net.setOnline(false);
    expect(net.isOnline).toBe(false);
    notifyNetworkAlive();
    expect(net.isOnline).toBe(true);
    expect(net.lastRecoveredAt).toBeGreaterThan(0);
    net.dispose();
  });

  it('3. Issue #67 — Cold-start status bar appearance locked across styles.xml, SplashScreen exit, focus & first frame', () => {
    const lightStyles = readRel('android/app/src/main/res/values/styles.xml');
    const nightStyles = readRel('android/app/src/main/res/values-night/styles.xml');
    const mainActivity = readRel('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    const sysPlugin = readRel('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');

    expect(lightStyles).toContain('<item name="android:windowLightStatusBar">true</item>');
    expect(nightStyles).toContain('<item name="android:windowLightStatusBar">false</item>');
    expect(mainActivity).toContain('applySystemBarsAppearance()');
    expect(mainActivity).toContain('override fun onWindowFocusChanged(hasFocus: Boolean)');
    expect(sysPlugin).toContain('var lastRequestedDarkIcons: Boolean? = null');
    expect(sysPlugin).toContain('fun applyEffectiveStatusBarStyle(');
  });

  it('4. Issue #68 — Windows tray left-click unminimizes taskbar-minimized window before focusing', () => {
    const libRs = readRel('src-tauri/src/lib.rs');
    expect(libRs).toContain('if win.is_minimized().unwrap_or(false)');
    expect(libRs).toContain('let _ = win.unminimize();');
    expect(libRs).toContain('if !win.is_visible().unwrap_or(false)');
    expect(libRs).toContain('let _ = win.show();');
    expect(libRs).toContain('let _ = win.set_focus();');
  });

  it('5. Issue #69 — melune-lx-source-adapter v1.0.3 populates LX v2 _types, normalizes singer, maps hires/master & skips encrypted ekey streams', async () => {
    const adapterPath = path.join(PLUGINS_ROOT, 'plugins', 'melune-lx-source-adapter', 'index.js');
    const manifestPath = path.join(PLUGINS_ROOT, 'plugins', 'melune-lx-source-adapter', 'melune-plugin.json');
    if (!fs.existsSync(adapterPath)) {
      // Standalone GitHub Actions runner does not check out sibling melune-plugins repo;
      // verify host audio.resolver forwarding contract instead.
      const runtimeSrc = readRel('src/services/plugins/pluginRuntime.ts');
      expect(runtimeSrc).toContain('resolver.resolveFallback(song, quality)');
      expect(runtimeSrc).toContain('resolver.resolveCandidate(candidate, quality, expectedDurationSec)');
      return;
    }

    const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
    expect(manifest.version).toBe('1.1.0');

    const adapterCode = fs.readFileSync(adapterPath, 'utf8');
    // Execute the plugin factory in a realistic sandbox with a mock LX v2 script modeled on Issue #69
    const mockLxScript = `
      /*!
       * @name MockUniverse
       * @version 1.0.3
       * @author Test
       */
      ;(function () {
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, async ({ source, action, info }) => {
          const q = info.type;
          const m = info.musicInfo;
          if (source === 'kg' && q === 'hires') {
            // Simulate encrypted QQ fallback object carrying ekey -> must be rejected by adapter!
            return { url: 'https://cdn.example.com/track.mflac', ekey: '1234567890abcdef1234567890abcdef', format: 'mflac' };
          }
          if (source === 'kg' && (q === 'flac24bit' || q === 'master')) {
            throw new Error('当前档位不可用');
          }
          if (source === 'kg' && q === 'flac') {
            if (!m._types || !m._types.flac || !m._types.flac.hash) {
              throw new Error('缺少对应音质哈希');
            }
            if (m.singer !== '周杰伦、费玉清') {
              throw new Error('歌手格式不符: ' + m.singer);
            }
            return 'https://cdn.example.com/lossless/' + m._types.flac.hash + '.flac';
          }
          if (source === 'wy' && q === 'master') {
            return 'https://cdn.example.com/wy/master.flac';
          }
          if (q === '128k') {
            return 'https://cdn.example.com/fallback/128.mp3';
          }
          throw new Error('未命中音质: ' + q);
        });
        send(EVENT_NAMES.inited, {
          status: true,
          sources: {
            kg: { actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'flac24bit', 'hires', 'master'] },
            wy: { actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires', 'master'] },
          },
        });
      })();
    `;

    let registeredResolver: any = null;
    const storageMap = new Map<string, any>([
      [
        'lx_adapter.state.v1',
        {
          disclaimerAccepted: true,
          enableAsAudioSource: true,
          scripts: [
            {
              id: 'sc_mock',
              name: 'MockUniverse',
              version: '1.0.3',
              author: 'Test',
              description: 'Mock',
              homepage: '',
              sourceUrl: '',
              code: mockLxScript,
              enabled: true,
              addedAt: Date.now(),
            },
          ],
        },
      ],
    ]);

    const mod: { exports: any } = { exports: null };
    const pluginRunner = new Function('module', 'exports', 'defineMelunePlugin', adapterCode);
    pluginRunner(mod, mod.exports, (def: any) => def);

    await mod.exports.setup({
      storage: {
        get: async (k: string, def: any) => (storageMap.has(k) ? storageMap.get(k) : def),
        set: async (k: string, v: any) => {
          storageMap.set(k, v);
        },
      },
      http: { request: async () => ({ status: 200, headers: {}, body: '{}' }) },
      crypto: { md5: (s: string) => s },
      ui: { toast: () => {}, haptic: () => {}, refreshPanel: () => {} },
      log: { info: () => {}, warn: () => {}, error: () => {} },
      registerAudioResolver: (r: any) => {
        registeredResolver = r;
      },
      registerPanel: () => {},
    });

    expect(registeredResolver).toBeTruthy();

    const kgSong = {
      id: 'kg_1',
      hash: 'HASH_128_AAA',
      hash320: 'HASH_320_BBB',
      hashFlac: 'HASH_FLAC_CCC',
      hashHigh: 'HASH_HIGH_DDD',
      albumId: '9988',
      title: '千里之外',
      artist: '周杰伦 / 费玉清',
      album: '依然范特西',
      duration: 256,
      coverUrl: '',
    };

    // High quality request skips encrypted `ekey` hires result and resolves genuine FLAC hash (NOT 128k!)
    const resolvedKg = await registeredResolver.resolveFallback(kgSong, 'high');
    expect(resolvedKg).toBeTruthy();
    expect(resolvedKg.url).toBe('https://cdn.example.com/lossless/HASH_FLAC_CCC.flac');
    expect(resolvedKg.quality).toBe('flac');

    // Candidate search -> resolveCandidate preserves full Song hashes instead of downgrading to 128k
    const cands = await registeredResolver.searchCandidates(kgSong, 'flac');
    expect(cands.length).toBe(1);
    const resolvedCand = await registeredResolver.resolveCandidate(cands[0], 'flac');
    expect(resolvedCand).toBeTruthy();
    expect(resolvedCand.url).toBe('https://cdn.example.com/lossless/HASH_FLAC_CCC.flac');
    expect(resolvedCand.quality).toBe('flac');

    // Master quality maps to MELUNE 'high' (NOT '128'!)
    const wySong = {
      id: 'ncm_123456',
      hash: '',
      title: '夜曲',
      artist: '周杰伦',
      album: '十一月的萧邦',
      duration: 226,
      coverUrl: '',
    };
    const resolvedWy = await registeredResolver.resolveFallback(wySong, 'high');
    expect(resolvedWy).toBeTruthy();
    expect(resolvedWy.url).toBe('https://cdn.example.com/wy/master.flac');
    expect(resolvedWy.quality).toBe('high');
  });

  it('6. Aligns all 4-platform formal v2.8.6 (versionCode 98) metadata, changelogs & README release links', () => {
    const pkg = JSON.parse(readRel('package.json'));
    const tauriConf = JSON.parse(readRel('src-tauri/tauri.conf.json'));
    const cargoToml = readRel('src-tauri/Cargo.toml');
    const cargoLock = readRel('src-tauri/Cargo.lock');
    const libRs = readRel('src-tauri/src/lib.rs');
    const gradle = readRel('android/app/build.gradle');
    const iosPbx = readRel('ios/App/App.xcodeproj/project.pbxproj');
    const bugTpl = readRel('.github/ISSUE_TEMPLATE/bug_report.yml');
    const changelog = readRel('CHANGELOG.md');
    const changelogDesktop = readRel('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.9.0-beta.2');
    expect(tauriConf.version).toBe('2.9.0-beta.2');
    expect(cargoToml).toContain('version = "2.9.0-beta.2"');
    expect(cargoLock).toContain('name = "melune-desktop"\nversion = "2.9.0-beta.2"');
    expect(libRs).toContain('version_code: 98');
    expect(gradle).toContain('versionCode 103');
    expect(gradle).toContain('versionName "2.9.0-beta.2"');
    expect(iosPbx).toContain('CURRENT_PROJECT_VERSION = 103;');
    expect(iosPbx).toContain('MARKETING_VERSION = 2.9.0-beta.2;');
    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.2');
    expect(bugTpl).toContain('v2.8.6');
    expect(changelog).toContain('## v2.8.6');
    expect(changelogDesktop).toContain('## desktop-v2.8.6');
  });
});
