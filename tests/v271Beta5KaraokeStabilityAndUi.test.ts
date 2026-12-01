import fs from 'node:fs';
import path from 'node:path';
import { parse as parseSfc, compileTemplate } from 'vue/compiler-sfc';
import { createPinia, setActivePinia } from 'pinia';
import { describe, expect, it, vi } from 'vitest';
import { echoSystem } from '@/native/echoSystem';
import { kugouApi } from '@/services/kugou/kugouEngine';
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

  it('hardens Android DSP 24/32-bit Hi-Res FLAC handling and removes largeHeap / ONNX bloat', () => {
    const manifestXml = read('android/app/src/main/AndroidManifest.xml');
    expect(manifestXml).not.toContain('android:largeHeap="true"');

    const dspKt = read('android/app/src/main/java/com/xhd2005/puretone/player/PureToneDspAudioProcessor.kt');
    expect(dspKt).toContain('C.ENCODING_PCM_24BIT');
    expect(dspKt).toContain('C.ENCODING_PCM_32BIT');
    expect(dspKt).toContain('processPcm24');
    expect(dspKt).toContain('processPcm32');
    expect(dspKt).toContain('TimeDomainVocalRemover');
  });

  it('validates melune-karaoke@3.0.0 cloud/local switching & collapsible fine-tune controls', async () => {
    const pluginDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-karaoke');
    if (!fs.existsSync(pluginDir)) return;

    const manifestRaw = JSON.parse(fs.readFileSync(path.join(pluginDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(pluginDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });
    expect(manifest.version).toBe('3.0.0');

    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());
    await pluginRuntime.unloadAll();

    let cloudSwapped = false;
    let restored = 0;
    const resolveSpy = vi.spyOn(kugouApi, 'resolveSongEffectUrl').mockImplementation(async (_song, effectId) =>
      effectId === 'accompany' || effectId === 'piano'
        ? { url: `https://example.com/${effectId}.mp3`, kind: 'official_accompany', audioTrackIndex: -1, label: effectId }
        : null,
    );
    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.7.1-beta.6',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      getCurrentTrack: () => ({ id: 's1', hash: 'h1', title: 'Track', artist: 'Artist', album: '', duration: 200, coverUrl: '' }),
      setVocalRemovalConfig: async () => {},
      swapTrackVariantStream: async () => {
        cloudSwapped = true;
        return { ok: true, count: 1 };
      },
      restoreOriginalTrackStream: async () => {
        cloudSwapped = false;
        restored += 1;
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
    expect(panel?.sections.length).toBe(2);
    const chips = panel?.sections[0]?.blocks[0];
    expect(chips?.type === 'filter-chips' ? chips.items.map((o) => o.id) : []).toContain('fx_accompany');
    const advCollapsible = panel?.sections[1]?.blocks[0];
    expect(advCollapsible?.type).toBe('collapsible');

    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'set_effect', { effectId: 'accompany' });
    expect(cloudSwapped).toBe(true);
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'set_effect', { effectId: 'off' });
    expect(cloudSwapped).toBe(false);
    expect(restored).toBeGreaterThanOrEqual(1);

    const notesV5 = extractVersionChangelog(read('CHANGELOG.md'), '2.7.1-beta.5');
    expect(notesV5).toContain('C.ENCODING_PCM_24BIT');
    expect(notesV5).toContain('melune-karaoke@2.1.0');

    resolveSpy.mockRestore();
    await echoSystem.kvDelete('ext.data.melune-karaoke:karaoke.v3.state');
    await pluginRuntime.unloadAll();
    vi.unstubAllGlobals();
  });
});
