import { describe, it, expect, vi, beforeEach } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import { setActivePinia, createPinia } from 'pinia';
import {
  DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL,
  getDesktopAvailableUpdates,
  ensureDesktopRegistryLoaded,
} from '@/desktop/desktopPlugins';
import type {
  InstalledMelunePlugin,
  MelunePluginManifest,
  SavedPluginRegistry,
} from '@/services/plugins/types';

const root = path.resolve(__dirname, '..');
const read = (rel: string) => fs.readFileSync(path.join(root, rel), 'utf8');

function makeManifest(
  id: string,
  version: string,
  platforms: Array<'android' | 'ios' | 'desktop'>,
): MelunePluginManifest {
  return {
    protocol: 'melune-ext/v1',
    id,
    name: id,
    version,
    platforms,
    author: 'Test',
    license: 'MIT',
    category: 'utility',
    tagline: 'test',
    description: 'test',
    entry: 'index.js',
    sha256: 'abc',
    permissions: ['storage'],
  };
}

function makeInstalled(
  id: string,
  version: string,
  platforms: Array<'android' | 'ios' | 'desktop'>,
): InstalledMelunePlugin {
  return {
    manifest: makeManifest(id, version, platforms),
    code: 'module.exports = { setup() {} };',
    sourceUrl: DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL,
    enabled: true,
    grantedPermissions: ['storage'],
    installedAt: Date.now(),
    updatedAt: Date.now(),
  };
}

describe('v2.8.7-beta.2: Desktop Plugin Lossless OTA Hot-Update & Auto-Check', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
  });

  it('getDesktopAvailableUpdates counts ONLY desktop-visible plugins and excludes mobile-only plugins', () => {
    const installed: InstalledMelunePlugin[] = [
      makeInstalled('melune-connect', '2.0.0', ['android', 'desktop']),
      makeInstalled('melune-cover-world', '1.0.0', ['android', 'desktop']),
      makeInstalled('melune-mobile-only', '1.0.0', ['android']),
    ];

    const availableMap: Record<string, { manifest: MelunePluginManifest; registryUrl: string }> = {
      'melune-connect': {
        manifest: makeManifest('melune-connect', '2.1.0', ['android', 'desktop']),
        registryUrl: DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL,
      },
      'melune-mobile-only': {
        manifest: makeManifest('melune-mobile-only', '1.2.0', ['android']),
        registryUrl: DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL,
      },
    };

    const updates = getDesktopAvailableUpdates(
      installed,
      (id) => availableMap[id] ?? null,
    );
    expect(updates).toHaveLength(1);
    expect(updates[0].installed.manifest.id).toBe('melune-connect');
    expect(updates[0].update.manifest.version).toBe('2.1.0');
  });

  it('ensureDesktopRegistryLoaded refreshes stale registries when desktop registry is already cached', async () => {
    const syncRegistriesIfStale = vi.fn().mockResolvedValue(undefined);
    const addOrRefreshRegistry = vi.fn().mockResolvedValue({ ok: true });
    const ensureDefaultRegistryLoaded = vi.fn().mockResolvedValue(undefined);

    const registries: SavedPluginRegistry[] = [
      {
        id: 'desktop-official',
        url: DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL,
        name: 'Desktop',
        addedAt: Date.now() - 7200_000,
        updatedAt: new Date(Date.now() - 3600_000).toISOString(),
        plugins: [makeManifest('melune-connect', '2.1.0', ['android', 'desktop'])],
      },
    ];

    await ensureDesktopRegistryLoaded({
      registries,
      addOrRefreshRegistry,
      ensureDefaultRegistryLoaded,
      syncRegistriesIfStale,
    });

    expect(addOrRefreshRegistry).not.toHaveBeenCalled();
    expect(syncRegistriesIfStale).toHaveBeenCalledTimes(1);
    expect(ensureDefaultRegistryLoaded).not.toHaveBeenCalled();
  });

  it('ensureDesktopRegistryLoaded registers desktop registry on first launch when absent', async () => {
    const syncRegistriesIfStale = vi.fn().mockResolvedValue(undefined);
    const addOrRefreshRegistry = vi.fn().mockResolvedValue({ ok: true });
    const ensureDefaultRegistryLoaded = vi.fn().mockResolvedValue(undefined);

    await ensureDesktopRegistryLoaded({
      registries: [],
      addOrRefreshRegistry,
      ensureDefaultRegistryLoaded,
      syncRegistriesIfStale,
    });

    expect(addOrRefreshRegistry).toHaveBeenCalledTimes(1);
    expect(addOrRefreshRegistry.mock.calls[0][0]).toBe(DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL);
    expect(syncRegistriesIfStale).not.toHaveBeenCalled();
  });

  it('wires silent boot check, sidebar numeric badge, and 1-click hot-update controls across Desktop UI', () => {
    const pluginsStoreSrc = read('src/stores/plugins.ts');
    expect(pluginsStoreSrc).toContain('async function updateSinglePlugin(pluginId: string)');
    expect(pluginsStoreSrc).toContain('melune-desktop-registry.json');
    expect(pluginsStoreSrc).toContain('filterIds?: readonly string[]');
    expect(pluginsStoreSrc).toContain('updateSinglePlugin,');

    const shellSrc = read('src/desktop/DesktopShell.vue');
    expect(shellSrc).toContain('ensureDesktopRegistryLoaded(plugins)');
    expect(shellSrc).toContain('pluginAutoCheckTimer');

    const sidebarSrc = read('src/desktop/DesktopSidebar.vue');
    expect(sidebarSrc).toContain('getDesktopAvailableUpdates');
    expect(sidebarSrc).toContain('data-sidebar-plugin-updates-badge');

    const viewSrc = read('src/desktop/views/DesktopPluginsView.vue');
    expect(viewSrc).toContain('data-desktop-ext-update-all-btn');
    expect(viewSrc).toContain('data-desktop-ext-item-update-badge');
    expect(viewSrc).toContain('data-desktop-ext-update-single-btn');
    expect(viewSrc).toContain('data-desktop-ext-check-single-btn');
    expect(viewSrc).toContain('data-desktop-store-update-btn');
    expect(viewSrc).toContain('data-desktop-store-detail-update-btn');
  });
});

describe('v2.8.7-beta.2: Rust Chunked Range 403 Fallback & Runaway Auto-Skip Guard', () => {
  it('implements proactive 512KB chunked Range streaming in both Rust cache and Android Media3 DataSource', () => {
    const cacheSrc = read('src-tauri/src/audio/cache.rs');
    expect(cacheSrc).toContain('CHUNKED_RANGE_STEP_BYTES');
    expect(cacheSrc).toContain('pub fn requires_chunked_range_streaming');
    expect(cacheSrc).toContain('pub fn parse_content_range_total');
    expect(cacheSrc).toContain('fn build_range_headers');
    expect(cacheSrc).toContain('reqwest::StatusCode::FORBIDDEN');
    expect(cacheSrc).toContain('reqwest::StatusCode::PARTIAL_CONTENT');
    expect(cacheSrc).toContain('reqwest::StatusCode::RANGE_NOT_SATISFIABLE');

    const androidPlaybackSrc = read(
      'android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt',
    );
    expect(androidPlaybackSrc).toContain('internal class ChunkedRangeDataSource');
    expect(androidPlaybackSrc).toContain('fun requiresProactiveChunking');
    expect(androidPlaybackSrc).toContain('fun parseContentRangeTotal');
    expect(androidPlaybackSrc).toContain('ChunkedRangeDataSource(');
  });

  it('eliminates Rust audio::load double-fire recovery emission and guards player auto-skip loop', () => {
    const audioModSrc = read('src-tauri/src/audio/mod.rs');
    expect(audioModSrc).not.toContain('STREAM_FETCH_ERROR');

    const playerSrc = read('src/stores/player.ts');
    expect(playerSrc).toContain('let currentTrackWasAutoAdvanced = false;');
    expect(playerSrc).toContain('isNonRecoverableExternalAuthErr');
    expect(playerSrc).toContain('currentTrackWasAutoAdvanced &&');
  });
});
