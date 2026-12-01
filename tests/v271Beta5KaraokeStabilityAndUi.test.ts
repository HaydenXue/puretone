import fs from 'node:fs';
import path from 'node:path';
import { parse as parseSfc, compileTemplate } from 'vue/compiler-sfc';
import { createPinia, setActivePinia } from 'pinia';
import { describe, expect, it, vi } from 'vitest';
import { echoSystem } from '@/native/echoSystem';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import { extractVersionChangelog } from '@/utils/changelogParser';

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

describe('v2.7.1-beta.5 Hard-Null 24-bit STFT, Anti-Crash Streaming ONNX & Zero-Overlap Karaoke UI', () => {
  it('places karaoke micro-pill next to sourceTag and mounts sing bar cleanly in bottom footer slot without overlap', () => {
    const npSrc = read('src/components/NowPlayingSheet.vue');
    expect(npSrc).toContain('data-karaoke-meta-btn');
    expect(npSrc).not.toContain('data-karaoke-footer-btn');
    expect(npSrc).toContain('data-karaoke-toggle-btn');
    expect(npSrc).toContain('data-karaoke-settings-btn');
    expect(npSrc).toContain('data-karaoke-close-btn');
    // Footer slot toggles cleanly between sing bar and footer bar
    const singIdx = npSrc.indexOf('data-karaoke-sing-bar');
    const transportIdx = npSrc.indexOf('class="np-transport"');
    const footerIdx = npSrc.indexOf('class="np-footer-bar"');
    expect(singIdx).toBeGreaterThan(transportIdx);
    expect(footerIdx).toBeGreaterThan(singIdx);

    // Chromium 80+ CSS safety & template syntax verification
    expect(npSrc).not.toContain(':global(.dark)');
    expect(npSrc).not.toContain('color-mix(');
    expect(npSrc).not.toContain('oklch(');
    expect(npSrc).not.toContain('v-html');

    const sfc = parseSfc(npSrc, { filename: 'NowPlayingSheet.vue' });
    expect(sfc.errors).toEqual([]);
    const compiled = compileTemplate({
      source: sfc.descriptor.template!.content,
      filename: 'NowPlayingSheet.vue',
      id: 'np-beta5-test',
    });
    expect(compiled.errors).toEqual([]);
  });

  it('hardens Android DSP 24/32-bit Hi-Res FLAC handling and streaming low-RAM ONNX separation + telemetry', () => {
    const manifestXml = read('android/app/src/main/AndroidManifest.xml');
    expect(manifestXml).toContain('android:largeHeap="true"');

    const dspKt = read('android/app/src/main/java/com/xhd2005/puretone/player/PureToneDspAudioProcessor.kt');
    expect(dspKt).toContain('C.ENCODING_PCM_24BIT');
    expect(dspKt).toContain('C.ENCODING_PCM_32BIT');
    expect(dspKt).toContain('processPcm24');
    expect(dspKt).toContain('processPcm32');

    const spectralKt = read('android/app/src/main/java/com/xhd2005/puretone/player/SpectralVocalRemover.kt');
    expect(spectralKt).toContain('val sup = strength * bandWeight');
    expect(spectralKt).toContain('coerceIn(0.008, 1.0)');

    const onnxKt = read('android/app/src/main/java/com/xhd2005/puretone/player/OnnxVocalSeparator.kt');
    expect(onnxKt).toContain('runChunkedMdxInferenceStreaming');
    expect(onnxKt).toContain('decodeAudioToTempPcm44kStereo');
    expect(onnxKt).toContain('setCPUArenaAllocator(false)');
    expect(onnxKt).toContain('addXnnpack');
    expect(onnxKt).toContain('catch (oom: OutOfMemoryError)');
    expect(onnxKt).toContain('computeRtf');
  });

  it('validates melune-karaoke@2.1.0 3-state A/B engine switcher, telemetry HUD & collapsible advanced settings', async () => {
    const pluginDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-karaoke');
    if (!fs.existsSync(pluginDir)) return;

    const manifestRaw = JSON.parse(fs.readFileSync(path.join(pluginDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(pluginDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });
    expect(manifest.version).toBe('2.1.0');

    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());
    await pluginRuntime.unloadAll();

    let stemEnabled = false;
    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.7.1-beta.5',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      setVocalRemovalConfig: async () => {},
      getAiKaraokeStatus: async () => ({
        activeModelId: 'kara',
        models: [
          {
            id: 'kara',
            title: '极速主唱消除版 (28.3 MB · 推荐)',
            fileName: 'UVR_MDXNET_KARA.onnx',
            expectedBytes: 29700000,
            downloaded: true,
            fileBytes: 29700000,
          },
        ],
        cacheBytes: 5 * 1024 * 1024,
        cacheCount: 1,
        maxCacheBytes: 300 * 1024 * 1024,
        downloadingModelId: '',
        downloadPct: 0,
        isSeparating: false,
        separatingPct: 0,
        currentTrackHasAiStem: true,
        playingAiStem: stemEnabled,
        lastInferenceMs: 14200,
        lastAudioDurationMs: 210000,
        lastRtf: 0.07,
        lastModelId: 'kara',
        lastModelBytes: 29700000,
      }),
      separateCurrentTrackAi: async () => {
        stemEnabled = true;
        return { ok: true, stemPath: '/tmp/cached.wav' };
      },
      setAiStemPlayback: async (enabled) => {
        stemEnabled = enabled;
        return true;
      },
    });

    await pluginRuntime.loadPlugin({
      manifest,
      code,
      sourceUrl: 'https://example.com/melune-karaoke/index.js',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: [...manifest.permissions],
    });

    const panel = await pluginRuntime.renderPluginPanel('melune-karaoke');
    expect(panel?.sections.length).toBe(3);
    const seg = panel?.sections[0]?.blocks[0];
    expect(seg?.type === 'segmented' ? seg.options.map((o) => o.id) : []).toEqual(['off', 'stft', 'ai']);
    const rtfGrid = panel?.sections[0]?.blocks.find((b) => b.type === 'kv-grid');
    expect(rtfGrid?.type === 'kv-grid' ? rtfGrid.items[1].value : '').toBe('0.07x');
    const advCollapsible = panel?.sections[2]?.blocks[0];
    expect(advCollapsible?.type).toBe('collapsible');

    // A/B switch: off -> ai -> stft
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'set_engine_mode', { value: 'ai' });
    expect(stemEnabled).toBe(true);
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'set_engine_mode', { value: 'stft' });
    expect(stemEnabled).toBe(false);

    const notesV5 = extractVersionChangelog(read('CHANGELOG.md'), '2.7.1-beta.5');
    expect(notesV5).toContain('C.ENCODING_PCM_24BIT');
    expect(notesV5).toContain('melune-karaoke@2.1.0');

    await echoSystem.kvDelete('ext.data.melune-karaoke:karaoke.state.v1');
    await pluginRuntime.unloadAll();
    vi.unstubAllGlobals();
  });
});
