import fs from 'node:fs';
import path from 'node:path';
import { parse as parseSfc, compileTemplate } from 'vue/compiler-sfc';
import { createPinia, setActivePinia } from 'pinia';
import { describe, expect, it, vi } from 'vitest';
import { echoPlayer } from '@/native/echoPlayer';
import { echoSystem } from '@/native/echoSystem';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import { usePluginsStore } from '@/stores/plugins';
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

describe('v2.7.1-beta.4 Stronger STFT, action-list Renderer Guard, Offline Chorus Climax & Custom ONNX Import', () => {
  it('supports action-list in PluginPanelRenderer.vue and covers 100% of block types used by all official plugins', () => {
    const rendererSrc = read('src/components/PluginPanelRenderer.vue');
    expect(rendererSrc).toContain("blk.type === 'action-list'");
    expect(rendererSrc).toContain('data-plugin-action-list');
    expect(rendererSrc).not.toContain(':global(.dark)');
    expect(rendererSrc).not.toContain('color-mix(');
    expect(rendererSrc).not.toContain('oklch(');
    expect(rendererSrc).not.toContain('v-html');

    // Compile Vue template with @vue/compiler-sfc to guarantee valid template syntax
    const sfc = parseSfc(rendererSrc, { filename: 'PluginPanelRenderer.vue' });
    expect(sfc.errors).toEqual([]);
    const compiled = compileTemplate({
      source: sfc.descriptor.template!.content,
      filename: 'PluginPanelRenderer.vue',
      id: 'pr-test',
    });
    expect(compiled.errors).toEqual([]);

    const supportedTypes = new Set<string>();
    for (const m of rendererSrc.matchAll(/blk\.type === '([a-z-]+)'/g)) {
      supportedTypes.add(m[1]);
    }
    expect(supportedTypes.has('action-list')).toBe(true);
    expect(supportedTypes.has('button-row')).toBe(true);
    expect(supportedTypes.has('compact-header')).toBe(true);

    const typesTs = read('src/services/plugins/types.ts');
    expect(typesTs).toContain("type: 'action-list'");

    // Audit every official plugin entry script if sibling melune-plugins repo is present
    const pluginsRoot = path.resolve(process.cwd(), '../melune-plugins/plugins');
    if (fs.existsSync(pluginsRoot)) {
      const dirs = fs.readdirSync(pluginsRoot, { withFileTypes: true }).filter((d) => d.isDirectory());
      const missing: string[] = [];
      for (const dir of dirs) {
        const entry = path.join(pluginsRoot, dir.name, 'index.js');
        if (!fs.existsSync(entry)) continue;
        const js = fs.readFileSync(entry, 'utf8');
        for (const m of js.matchAll(/type:\s*['"]([a-z-]+)['"]/g)) {
          const blkType = m[1];
          if (!supportedTypes.has(blkType)) {
            missing.push(`${dir.name}:${blkType}`);
          }
        }
      }
      expect(missing).toEqual([]);
    }
  });

  it('wires offline TrackAcousticProbe chorus climax fallback in NowPlayingSheet + native bridge', () => {
    const npSrc = read('src/components/NowPlayingSheet.vue');
    expect(npSrc).toContain('resolveAcousticClimaxFallback');
    expect(npSrc).toContain('echoPlayer.getTrackAcousticProfile');
    expect(npSrc).toContain('clearClimaxRetryTimer');
    expect(npSrc).toContain('[player.currentSong?.id, player.currentSong?.hash, ui.nowPlayingOpen]');
    expect(npSrc).not.toContain(':global(.dark)');
    expect(npSrc).not.toContain('color-mix(');
    expect(npSrc).not.toContain('oklch(');
    expect(npSrc).not.toContain('v-html');

    const sfc = parseSfc(npSrc, { filename: 'NowPlayingSheet.vue' });
    expect(sfc.errors).toEqual([]);
    const compiled = compileTemplate({
      source: sfc.descriptor.template!.content,
      filename: 'NowPlayingSheet.vue',
      id: 'np-test',
    });
    expect(compiled.errors).toEqual([]);

    const playerPluginKt = read('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoPlayerPlugin.kt');
    expect(playerPluginKt).toContain('fun getTrackAcousticProfile');
    expect(playerPluginKt).toContain('fun importCustomAiKaraokeModel');
    expect(playerPluginKt).toContain('onCustomOnnxPicked');

    const probeKt = read('android/app/src/main/java/com/xhd2005/puretone/player/TrackAcousticProbe.kt');
    expect(probeKt).toContain('detectChorusClimaxRange');
    expect(probeKt).toContain('probeChorusClimaxCoarse');

    const storeKt = read('android/app/src/main/java/com/xhd2005/puretone/player/TrackLoudnessStore.kt');
    expect(storeKt).toContain('climaxStartMs');
    expect(storeKt).toContain('climaxEndMs');

    const spectralKt = read('android/app/src/main/java/com/xhd2005/puretone/player/SpectralVocalRemover.kt');
    expect(spectralKt).toContain('smoothCenterMask');
    expect(spectralKt).toContain('coerceIn(0.008, 1.0)');
  });

  it('supports melune-karaoke@2.1.0 button-row downloads, custom ONNX import hook, and AI model switching', async () => {
    const pluginDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-karaoke');
    if (!fs.existsSync(pluginDir)) return;

    const manifestRaw = JSON.parse(fs.readFileSync(path.join(pluginDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(pluginDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });
    expect(manifest.version).toBe('2.1.0');

    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());
    await pluginRuntime.unloadAll();

    let importCalls = 0;
    let customImported = false;

    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.7.1-beta.4',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      setVocalRemovalConfig: async () => {},
      getAiKaraokeStatus: async () => ({
        activeModelId: customImported ? 'custom' : 'kara',
        models: [
          {
            id: 'kara',
            title: '极速主唱消除版 (28.3 MB · 推荐)',
            fileName: 'UVR_MDXNET_KARA.onnx',
            expectedBytes: 29700000,
            downloaded: false,
            fileBytes: 0,
          },
          {
            id: 'inst_main',
            title: '全消和声超清版 (50.3 MB)',
            fileName: 'UVR-MDX-NET-Inst_Main.onnx',
            expectedBytes: 52700000,
            downloaded: false,
            fileBytes: 0,
          },
          ...(customImported
            ? [
                {
                  id: 'custom',
                  title: '自定义 · my_lite_fp16 (4.2 MB)',
                  fileName: 'custom_karaoke.onnx',
                  expectedBytes: 4400000,
                  downloaded: true,
                  fileBytes: 4400000,
                },
              ]
            : []),
        ],
        cacheBytes: 0,
        cacheCount: 0,
        maxCacheBytes: 300 * 1024 * 1024,
        downloadingModelId: '',
        downloadPct: 0,
        isSeparating: false,
        separatingPct: 0,
        currentTrackHasAiStem: false,
        playingAiStem: false,
      }),
      importCustomAiKaraokeModel: async () => {
        importCalls += 1;
        customImported = true;
        return {
          ok: true,
          cancelled: false,
          fileName: 'my_lite_fp16.onnx',
          fileBytes: 4400000,
          dimF: 2048,
          dimT: 256,
          primaryStem: 'instrumental',
        };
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

    // Before custom import: AI model section renders explicit download button-rows (no silent missing UI!)
    const initialPanel = await pluginRuntime.renderPluginPanel('melune-karaoke');
    const aiBlocks = initialPanel?.sections[1]?.blocks || [];
    const dlButtons = aiBlocks.flatMap((b) => (b.type === 'button-row' ? b.buttons.map((btn) => btn.action) : []));
    expect(dlButtons).toContain('download_ai_model');
    expect(dlButtons).toContain('import_custom_model');

    // Trigger custom ONNX import via plugin action -> switches active model & updates panel
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'import_custom_model');
    expect(importCalls).toBe(1);

    const updatedPanel = await pluginRuntime.renderPluginPanel('melune-karaoke');
    const modelHeaders = (updatedPanel?.sections[1]?.blocks || []).filter((b) => b.type === 'compact-header');
    expect(modelHeaders.some((h) => h.type === 'compact-header' && (h.subtitle || '').includes('当前默认模型'))).toBe(true);

    // Verify native fallback + PyTorch training scaffold files exist
    expect(await echoPlayer.getTrackAcousticProfile()).toEqual({ found: false });
    expect((await echoPlayer.importCustomAiKaraokeModel()).ok).toBe(false);
    expect(fs.existsSync(path.resolve(process.cwd(), 'ai-training/melune_karaoke_lite.py'))).toBe(true);
    expect(fs.existsSync(path.resolve(process.cwd(), 'ai-training/train_distill.py'))).toBe(true);
    expect(fs.existsSync(path.resolve(process.cwd(), 'ai-training/export_and_quantize_onnx.py'))).toBe(true);
    expect(fs.existsSync(path.resolve(process.cwd(), 'ai-training/README.md'))).toBe(true);

    const store = usePluginsStore();
    expect(typeof store.refreshAiKaraokeStatus).toBe('function');

    const notesV4 = extractVersionChangelog(read('CHANGELOG.md'), '2.7.1-beta.4');
    expect(notesV4).toContain('melune-karaoke@2.0.1');
    expect(notesV4).toContain('ai-training/');

    await echoSystem.kvDelete('ext.data.melune-karaoke:karaoke.state.v1');
    await pluginRuntime.unloadAll();
    vi.unstubAllGlobals();
  });
});
