import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { describe, expect, it, vi } from 'vitest';
import router from '@/router';
import { echoSystem } from '@/native/echoSystem';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { MELUNE_EXT_PROTOCOL } from '@/services/plugins/types';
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

describe('v2.7.1-beta.1 Real-Time Karaoke DSP & Unified Plugin UX', () => {
  it('loads real melune-karaoke v1.0.0, drives Mid/Side band-split DSP config across modes, resets on unload & enforces audio.dsp permission', async () => {
    const pluginDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-karaoke');
    if (!fs.existsSync(pluginDir)) return;

    const manifestRaw = JSON.parse(fs.readFileSync(path.join(pluginDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(pluginDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });

    expect(manifest.id).toBe('melune-karaoke');
    expect(manifest.version).toBe('1.0.0');
    expect(manifest.presentation).toBe('sheet');
    expect(manifest.entrySurface).toBe('none');
    expect(manifest.permissions).toContain('audio.dsp');

    const dspCalls: Array<{
      enabled: boolean;
      strength?: number;
      lowCutHz?: number;
      highCutHz?: number;
      bassBoostDb?: number;
    }> = [];

    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.7.1-beta.1',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      setVocalRemovalConfig: async (cfg) => {
        dspCalls.push({ ...cfg });
      },
    });

    const ok = await pluginRuntime.loadPlugin({
      manifest,
      code,
      sourceUrl: 'https://example.com/melune-karaoke/index.js',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: [...manifest.permissions],
    });
    expect(ok).toBe(true);
    expect(pluginRuntime.hasAudioEffect()).toBe(true);
    expect(pluginRuntime.getPluginDiagnostics('melune-karaoke').hasVocalRemover).toBe(true);
    expect(pluginRuntime.getAudioEffectState()?.mode).toBe('off');

    // Cycle: off -> guide (58%) -> instrumental (100%) -> off
    await pluginRuntime.cycleAudioEffectMode();
    expect(pluginRuntime.getAudioEffectState()?.mode).toBe('guide');
    expect(dspCalls[dspCalls.length - 1]).toMatchObject({
      enabled: true,
      strength: 0.58,
      lowCutHz: 240,
      highCutHz: 4200,
    });

    await pluginRuntime.cycleAudioEffectMode();
    expect(pluginRuntime.getAudioEffectState()?.mode).toBe('instrumental');
    expect(dspCalls[dspCalls.length - 1]).toMatchObject({
      enabled: true,
      strength: 1,
    });

    // Band preset + bass boost fine tuning via panel action
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'set_band_preset', { value: 'female' });
    await pluginRuntime.dispatchPluginAction('melune-karaoke', 'set_bass_boost', { value: '4.5' });
    expect(dspCalls[dspCalls.length - 1]).toMatchObject({
      enabled: true,
      lowCutHz: 320,
      highCutHz: 5200,
      bassBoostDb: 4.5,
    });

    await pluginRuntime.cycleAudioEffectMode();
    expect(pluginRuntime.getAudioEffectState()?.mode).toBe('off');
    expect(dspCalls[dspCalls.length - 1]?.enabled).toBe(false);

    // Unloading automatically resets native DSP to enabled: false
    await pluginRuntime.setAudioEffectMode('instrumental');
    expect(dspCalls[dspCalls.length - 1]?.enabled).toBe(true);
    await pluginRuntime.unloadPlugin('melune-karaoke');
    expect(dspCalls[dspCalls.length - 1]?.enabled).toBe(false);
    expect(pluginRuntime.hasAudioEffect()).toBe(false);

    // Missing 'audio.dsp' permission must be rejected cleanly at sandbox load time
    const deniedOk = await pluginRuntime.loadPlugin({
      manifest,
      code,
      sourceUrl: 'https://example.com/melune-karaoke/index.js',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: ['storage', 'ui.panel'],
    });
    expect(deniedOk).toBe(false);
    expect(pluginRuntime.getPluginRuntimeStatus('melune-karaoke').lastError).toContain('audio.dsp');
  });

  it('validates presentation & entrySurface manifest fields across page/sheet official plugins', () => {
    const checkManifest = (pluginId: string, expectedVersion: string, expectedPres: 'page' | 'sheet', expectedSurface?: string) => {
      const p = path.resolve(process.cwd(), `../melune-plugins/plugins/${pluginId}/melune-plugin.json`);
      if (!fs.existsSync(p)) return;
      const raw = JSON.parse(fs.readFileSync(p, 'utf8'));
      const m = validatePluginManifest(raw);
      expect(m.version).toBe(expectedVersion);
      expect(m.presentation).toBe(expectedPres);
      if (expectedSurface !== undefined) {
        expect(m.entrySurface).toBe(expectedSurface);
      }
    };

    checkManifest('melune-local-music', '2.3.1', 'page', 'library');
    checkManifest('melune-song-download', '1.0.1', 'page', 'library');
    checkManifest('melune-playlist-import', '2.0.1', 'page');
    checkManifest('melune-karaoke', '1.0.0', 'sheet', 'none');

    // Invalid presentation / entrySurface values are safely ignored
    const sanitized = validatePluginManifest({
      protocol: MELUNE_EXT_PROTOCOL,
      id: 'test-invalid-meta',
      name: 'Meta',
      version: '1.0.0',
      author: 'Test',
      description: 'desc',
      sha256: 'a'.repeat(64),
      permissions: ['ui.panel'],
      presentation: 'modal-weird',
      entrySurface: 'unknown-zone',
    });
    expect(sanitized.presentation).toBeUndefined();
    expect(sanitized.entrySurface).toBeUndefined();
  });

  it('unifies openPlugin page/sheet routing, separates panel vs manage modes & respects library capsule dismissal', async () => {
    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());
    pluginRuntime.setSafeMode(false);
    await pluginRuntime.unloadAll();

    const pushSpy = vi.spyOn(router, 'push').mockResolvedValue(undefined as never);

    const panelBundle = `
      module.exports = defineMelunePlugin({
        setup(ctx) {
          ctx.registerPanel({
            render: () => ({ sections: [{ blocks: [{ type: 'notice', text: 'ok' }] }] })
          });
        }
      });
    `;
    const sha = computeUtf8Sha256Hex(panelBundle);

    const store = usePluginsStore();
    store.installed.push(
      {
        manifest: validatePluginManifest({
          protocol: MELUNE_EXT_PROTOCOL,
          id: 'melune-local-music',
          name: '本地音乐',
          version: '2.3.1',
          author: 'Hayden',
          description: 'local',
          presentation: 'page',
          entrySurface: 'library',
          sha256: sha,
          permissions: ['ui.panel'],
        }),
        code: panelBundle,
        sourceUrl: 'https://example.com/local.js',
        enabled: true,
        installedAt: Date.now(),
        updatedAt: Date.now(),
        grantedPermissions: ['ui.panel'],
      },
      {
        manifest: validatePluginManifest({
          protocol: MELUNE_EXT_PROTOCOL,
          id: 'melune-karaoke',
          name: '伴唱消音',
          version: '1.0.0',
          author: 'MELUNE',
          description: 'karaoke',
          presentation: 'sheet',
          entrySurface: 'none',
          sha256: sha,
          permissions: ['ui.panel'],
        }),
        code: panelBundle,
        sourceUrl: 'https://example.com/karaoke.js',
        enabled: true,
        installedAt: Date.now(),
        updatedAt: Date.now(),
        grantedPermissions: ['ui.panel'],
      },
    );
    await store.persistAll();

    await store.hydrate('2.7.1-beta.1');
    expect(store.libraryPanelPlugins.map((p) => p.manifest.id)).toEqual(['melune-local-music']);

    // Page plugin opens full-screen /plugin/:id route
    expect(store.openPlugin('melune-local-music')).toBe(true);
    expect(pushSpy).toHaveBeenCalledWith('/plugin/melune-local-music');
    expect(store.detailPluginId).toBe('');

    // Sheet plugin opens light panel drawer with detailMode='panel'
    expect(store.openPlugin('melune-karaoke')).toBe(true);
    expect(store.detailPluginId).toBe('melune-karaoke');
    expect(store.detailMode).toBe('panel');
    expect(store.detailCanReturnToPanel).toBe(false);

    // Opening manage drawer from panel records return path and isolates manage mode
    store.openPluginManage('melune-karaoke', true);
    expect(store.detailMode).toBe('manage');
    expect(store.detailCanReturnToPanel).toBe(true);

    // Dismissing default library plugin keeps it hidden even after re-hydration
    expect(await store.toggleLibraryPinPlugin('melune-local-music')).toBe(false);
    expect(store.libraryPanelPlugins).toHaveLength(0);
    setActivePinia(createPinia());
    const rehydrated = usePluginsStore();
    await rehydrated.hydrate('2.7.1-beta.1');
    expect(rehydrated.libraryDismissedIds).toContain('melune-local-music');
    expect(rehydrated.libraryPanelPlugins.map((p) => p.manifest.id)).not.toContain('melune-local-music');

    // Pinning another sheet plugin to library shows it in libraryPanelPlugins
    expect(await rehydrated.toggleLibraryPinPlugin('melune-karaoke')).toBe(true);
    expect(rehydrated.libraryPanelPlugins.map((p) => p.manifest.id)).toContain('melune-karaoke');

    await echoSystem.kvDelete('plugins.installed.v1');
    await echoSystem.kvDelete('plugins.meta.v1');
    pushSpy.mockRestore();
    vi.unstubAllGlobals();
  });

  it('enforces global sticky-bar CSS, PluginPageView 44px back button, separated sheet drawers & on-demand karaoke hooks', () => {
    const css = read('src/styles/apple-music.css');
    expect(css).toContain('.sticky-bar {');
    expect(css).toContain('var(--safe-top)');

    const viewFiles = fs.readdirSync(path.resolve(process.cwd(), 'src/views')).filter((f) => f.endsWith('.vue'));
    for (const vf of viewFiles) {
      const content = read(`src/views/${vf}`);
      expect(content).not.toMatch(/\.sticky-bar\s*\{/);
      expect(content).not.toContain(':global(.dark)');
    }

    const pluginPage = read('src/views/PluginPageView.vue');
    expect(pluginPage).toContain('data-plugin-page-back-btn');
    expect(pluginPage).toContain("router.replace('/library')");
    expect(pluginPage).not.toContain('<h1');

    const detailSheet = read('src/components/PluginDetailSheet.vue');
    expect(detailSheet).toContain('detents: [0.62, 0.90]');
    expect(detailSheet).toContain('initialDetentIndex: 0');
    expect(detailSheet).toContain('data-plugin-sheet-mode');
    expect(detailSheet).toContain('data-plugin-sheet-manage-btn');
    expect(detailSheet).toContain('data-plugin-pin-library-switch');
    expect(detailSheet).not.toContain(':global(.dark)');
    expect(detailSheet).not.toContain('color-mix(');
    expect(detailSheet).not.toContain('v-html');

    const libView = read('src/views/LibraryView.vue');
    expect(libView).toContain('data-library-plugin-capsules');
    expect(libView).not.toContain('data-library-local-music-entry');
    expect(libView).not.toContain('data-library-download-entry');

    const npSheet = read('src/components/NowPlayingSheet.vue');
    expect(npSheet).toContain('data-karaoke-quick-pill');
    expect(npSheet).toContain('hasKaraokeCapability');

    const fxSheet = read('src/components/AudioEffectSheet.vue');
    expect(fxSheet).toContain('data-karaoke-effect-card');
    expect(fxSheet).toContain('data-karaoke-fine-tune-btn');

    const requiredKeys = [
      'plugins.pinLibraryLabel',
      'plugins.pinLibrarySub',
      'plugins.openFullPage',
      'karaoke.title',
      'karaoke.fineTune',
      'karaoke.quickPillOff',
      'karaoke.modeOff',
      'karaoke.modeGuide',
      'karaoke.modeInstrumental',
    ] as const;
    for (const k of requiredKeys) {
      expect(zhCN[k].trim().length).toBeGreaterThan(0);
      expect(zhTW[k].trim().length).toBeGreaterThan(0);
      expect(enUS[k].trim().length).toBeGreaterThan(0);
    }

    const betaNotes = extractVersionChangelog(read('CHANGELOG.md'), '2.7.1-beta.1');
    expect(betaNotes).toContain('melune-karaoke@1.0.0');
    expect(betaNotes).toContain('Liquid Glass');
  });
});
