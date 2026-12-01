import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { describe, expect, it, vi } from 'vitest';
import { echoSystem } from '@/native/echoSystem';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import { sanitizeOutputGainDb, useSettingsStore } from '@/stores/settings';
import { usePluginsStore } from '@/stores/plugins';
import { extractVersionChangelog } from '@/utils/changelogParser';
import { zhCN, zhTW, enUS } from '@/i18n/messages';

const read = (rel: string) => fs.readFileSync(path.resolve(process.cwd(), rel), 'utf8');

function createMemoryStorage(): Storage {
  const map = new Map<string, string>();
  return {
    get length() {
      return map.size;
    },
    clear: () => map.clear(),
    getItem: (key: string) => map.get(key) ?? null,
    key: (index: number) => Array.from(map.keys())[index] ?? null,
    removeItem: (key: string) => {
      map.delete(key);
    },
    setItem: (key: string, value: string) => {
      map.set(key, String(value));
    },
  };
}

describe('v2.7.1-beta.3 STFT + ONNX AI Dual-Engine Karaoke, Apple Music Sing UI & Loudness Boost', () => {
  it('configures Android arm64-v8a ONNX Runtime, MixedRadixFft, SpectralVocalRemover, OnnxVocalSeparator & +2.5dB loudness DSP', () => {
    const gradle = read('android/app/build.gradle');
    expect(gradle).toContain('versionCode 43');
    expect(gradle).toContain('versionName "2.7.1-beta.4"');
    expect(gradle).toContain("abiFilters 'arm64-v8a'");
    expect(gradle).toContain('com.microsoft.onnxruntime:onnxruntime-android:1.32.0');

    const fftKt = read('android/app/src/main/java/com/xhd2005/puretone/player/MixedRadixFft.kt');
    expect(fftKt).toContain('class MixedRadixFft');
    expect(fftKt).toContain('periodicHannWindow');

    const spectralKt = read('android/app/src/main/java/com/xhd2005/puretone/player/SpectralVocalRemover.kt');
    expect(spectralKt).toContain('class SpectralVocalRemover');
    expect(spectralKt).toContain('smoothCenterMask');
    expect(spectralKt).toContain('sideDamp');
    expect(spectralKt).not.toContain('sideBoost');

    const onnxKt = read('android/app/src/main/java/com/xhd2005/puretone/player/OnnxVocalSeparator.kt');
    expect(onnxKt).toContain('UVR_MDXNET_KARA.onnx');
    expect(onnxKt).toContain('UVR-MDX-NET-Inst_Main.onnx');
    expect(onnxKt).toContain('2f5501189a2f6db6349916fabe8c90de');
    expect(onnxKt).toContain('300L * 1024L * 1024L');
    expect(onnxKt).toContain('pruneStemCache');

    const dspKt = read('android/app/src/main/java/com/xhd2005/puretone/player/PureToneDspAudioProcessor.kt');
    expect(dspKt).toContain('fun setOutputGainDb');
    expect(dspKt).toContain('DEFAULT_TARGET_LUFS = -11.0');
    expect(dspKt).toContain('SpectralVocalRemover');
    expect(dspKt).toContain('SOFT_LIMIT_CEILING = 0.977');
  });

  it('defaults outputGainDb to +2.5 dB, tunes volumeTargetLufs to -11 LUFS, and renders AudioEngineSettingsPanel gain selector', () => {
    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());

    const settings = useSettingsStore();
    expect(settings.outputGainDb).toBe(2.5);
    expect(settings.volumeTargetLufs).toBe(-11);
    expect(sanitizeOutputGainDb(0)).toBe(0);
    expect(sanitizeOutputGainDb(2.5)).toBe(2.5);
    expect(sanitizeOutputGainDb(4.5)).toBe(4.5);
    expect(sanitizeOutputGainDb(6)).toBe(6);
    expect(sanitizeOutputGainDb(99)).toBe(2.5);

    const panel = read('src/components/AudioEngineSettingsPanel.vue');
    expect(panel).toContain('data-output-gain-control');
    expect(panel).not.toContain(':global(.dark)');
    expect(panel).not.toContain('color-mix(');

    vi.unstubAllGlobals();
  });

  it('uses Apple Music Sing monochrome footer icon + floating slider/AI bar and removes redundant guide vocal mode', () => {
    const npSheet = read('src/components/NowPlayingSheet.vue');
    expect(npSheet).not.toContain('data-karaoke-quick-pill');
    expect(npSheet).toContain('data-karaoke-footer-btn');
    expect(npSheet).toContain('data-karaoke-sing-bar');
    expect(npSheet).toContain('data-karaoke-strength-slider');
    expect(npSheet).toContain('data-karaoke-ai-btn');
    expect(npSheet).not.toContain(':global(.dark)');
    expect(npSheet).not.toContain('color-mix(');
    expect(npSheet).not.toContain('oklch(');
    expect(npSheet).not.toContain('v-html');

    const fxSheet = read('src/components/AudioEffectSheet.vue');
    expect(fxSheet).not.toContain('karaoke.modeGuide');
    expect(fxSheet).toContain('karaoke.engineAi');
  });

  it('loads real melune-karaoke v2.0.0 with guide->instrumental migration and AI separation actions', async () => {
    const pluginDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-karaoke');
    if (!fs.existsSync(pluginDir)) return;

    const manifestRaw = JSON.parse(fs.readFileSync(path.join(pluginDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(pluginDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });
    expect(manifest.version).toBe('2.0.1');
    expect(manifest.minAppVersion).toBe('2.7.1-beta.3');

    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());
    await pluginRuntime.unloadAll();

    // Seed legacy 'guide' mode in isolated storage to verify seamless migration
    await echoSystem.kvSetJson('ext.data.melune-karaoke:karaoke.state.v1', { mode: 'guide', strength: 58 });

    let dlCalls = 0;
    let sepCalls = 0;
    let stftCalls = 0;
    let clearCalls = 0;

    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.7.1-beta.3',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      setVocalRemovalConfig: async () => {},
      getAiKaraokeStatus: async () => ({
        activeModelId: 'kara',
        models: [
          { id: 'kara', title: '极速主唱消除版 (28.3 MB · 推荐)', fileName: 'UVR_MDXNET_KARA.onnx', expectedBytes: 29700000, downloaded: true, fileBytes: 29700000 },
        ],
        cacheBytes: 1024 * 1024,
        cacheCount: 1,
        maxCacheBytes: 300 * 1024 * 1024,
        downloadingModelId: '',
        downloadPct: 0,
        isSeparating: false,
        separatingPct: 0,
        currentTrackHasAiStem: true,
        playingAiStem: false,
      }),
      downloadAiKaraokeModel: async () => {
        dlCalls += 1;
        return { ok: true };
      },
      separateCurrentTrackAi: async () => {
        sepCalls += 1;
        return { ok: true, stemPath: '/tmp/stem.wav' };
      },
      setAiStemPlayback: async () => {
        stftCalls += 1;
        return true;
      },
      clearAiStemCache: async () => {
        clearCalls += 1;
        return true;
      },
    });

    const loaded = await pluginRuntime.loadPlugin({
      manifest,
      code,
      sourceUrl: 'https://example.com/melune-karaoke/index.js',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: [...manifest.permissions],
    });
    expect(loaded).toBe(true);
    expect(pluginRuntime.getAudioEffectState()?.mode).toBe('instrumental');

    const panel = await pluginRuntime.renderPluginPanel('melune-karaoke');
    const modeSeg = panel?.sections[0]?.blocks[0];
    expect(modeSeg?.type === 'segmented' ? modeSeg.options.map((o) => o.id) : []).toEqual(['off', 'instrumental']);

    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'download_ai_model', { modelId: 'kara' });
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'separate_current_ai');
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'switch_to_stft');
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'clear_ai_cache');
    expect(dlCalls).toBe(1);
    expect(sepCalls).toBe(1);
    expect(stftCalls).toBe(1);
    expect(clearCalls).toBe(1);

    const store = usePluginsStore();
    expect(typeof store.setKaraokeStrength).toBe('function');
    expect(typeof store.triggerAiKaraokeForCurrentTrack).toBe('function');

    await echoSystem.kvDelete('ext.data.melune-karaoke:karaoke.state.v1');
    await pluginRuntime.unloadAll();
    vi.unstubAllGlobals();
  });

  it('ships complete v2.7.1-beta.3 i18n keys and extractable changelog release notes', () => {
    const keys = [
      'settings.outputGainTitle',
      'settings.outputGain.0',
      'settings.outputGain.2_5',
      'settings.outputGain.4_5',
      'settings.outputGain.6',
      'karaoke.singOff',
      'karaoke.strengthLabel',
      'karaoke.aiBtn',
      'karaoke.aiActive',
      'karaoke.engineStft',
      'karaoke.engineAi',
    ] as const;
    for (const k of keys) {
      expect(zhCN[k].trim().length).toBeGreaterThan(0);
      expect(zhTW[k].trim().length).toBeGreaterThan(0);
      expect(enUS[k].trim().length).toBeGreaterThan(0);
    }

    const notes = extractVersionChangelog(read('CHANGELOG.md'), '2.7.1-beta.3');
    expect(notes).toContain('melune-karaoke@2.0.0');
    expect(notes).toContain('onnxruntime-android:1.32.0');
    expect(notes).toContain('Apple Music Sing');
  });
});
