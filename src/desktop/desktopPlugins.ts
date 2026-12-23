import { isDefaultRegistryEntry } from '@/stores/plugins';
import type {
  InstalledMelunePlugin,
  MelunePermission,
  MelunePluginManifest,
  SavedPluginRegistry,
} from '@/services/plugins/types';

export const DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL =
  'https://raw.githubusercontent.com/HaydenXue/melune-plugins/main/melune-desktop-registry.json' as const;

export type DesktopPluginPlatformScope = 'desktop-only' | 'cross-platform';

/**
 * Plugins that are strictly Android-only OR superseded by first-class native PC Desktop capabilities
 * (Local Music Library, Native Playlist Importer, Frameless Desktop Stage).
 * Note: Cross-platform Download Manager (`melune-song-download`) & MELUNE Connect (`melune-connect`)
 * ARE officially supported on PC Desktop as first-class installable plugins!
 */
export const DESKTOP_EXCLUDED_PLUGIN_IDS = new Set<string>([
  'melune-audio-match',
  'melune-folia',
  'melune-local-music',
  'melune-playlist-import',
]);

const DESKTOP_EXCLUDED_PERMISSIONS = new Set<MelunePermission>([
  'landscape.stage',
]);

/**
 * Strict PC platform compatibility gate.
 * Keeps cross-platform pure-JS extensions (unblock, lyric cleaner, daily check-in, team VIP,
 * cross-platform song downloader, MELUNE Connect) while cleanly isolating Android-only plugins
 * out of the PC Extension Hub.
 */
export function isPluginDesktopCompatible(manifest: Pick<
  MelunePluginManifest,
  'id' | 'platforms' | 'permissions' | 'hostPermissions'
>): boolean {
  if (!manifest?.id) return false;
  if (DESKTOP_EXCLUDED_PLUGIN_IDS.has(manifest.id)) return false;

  if (Array.isArray(manifest.platforms) && manifest.platforms.length > 0) {
    if (!manifest.platforms.includes('desktop')) {
      return false;
    }
  }

  const allPerms = [...(manifest.permissions || []), ...(manifest.hostPermissions || [])];
  const hasMediaDownload = allPerms.includes('media.download');
  for (const perm of allPerms) {
    if (DESKTOP_EXCLUDED_PERMISSIONS.has(perm)) {
      return false;
    }
    // Exclude local-only MediaStore scanners on PC while permitting hybrid downloaders (e.g. melune-song-download)
    if (perm === 'media.local' && !hasMediaDownload) {
      return false;
    }
  }

  return true;
}

export function getDesktopVisibleInstalledPlugins(
  installed: readonly InstalledMelunePlugin[],
): InstalledMelunePlugin[] {
  return installed.filter((item) => isPluginDesktopCompatible(item.manifest));
}

export interface DesktopRegistryPluginEntry {
  manifest: MelunePluginManifest;
  registryUrl: string;
  registryName: string;
  isOfficial: boolean;
}

export function getDesktopVisibleRegistryPlugins(
  registries: readonly SavedPluginRegistry[],
  sourceUrlFilter = 'all',
): DesktopRegistryPluginEntry[] {
  const seen = new Set<string>();
  const out: DesktopRegistryPluginEntry[] = [];
  for (const reg of registries) {
    const official = isDefaultRegistryEntry(reg);
    if (sourceUrlFilter === 'official') {
      if (!official) continue;
    } else if (sourceUrlFilter && sourceUrlFilter !== 'all' && reg.url !== sourceUrlFilter) {
      continue;
    }
    for (const manifest of reg.plugins || []) {
      if (!isPluginDesktopCompatible(manifest)) continue;
      if ((sourceUrlFilter === 'all' || sourceUrlFilter === 'official') && seen.has(manifest.id)) continue;
      seen.add(manifest.id);
      out.push({
        manifest,
        registryUrl: reg.url,
        registryName: reg.name,
        isOfficial: official,
      });
    }
  }
  return out;
}

export function getDesktopPluginPlatformScope(
  manifest: Pick<MelunePluginManifest, 'platforms'>,
): DesktopPluginPlatformScope {
  if (
    Array.isArray(manifest.platforms) &&
    manifest.platforms.length === 1 &&
    manifest.platforms[0] === 'desktop'
  ) {
    return 'desktop-only';
  }
  return 'cross-platform';
}

export function getDesktopAvailableUpdates<TUpdate>(
  installed: readonly InstalledMelunePlugin[],
  getAvailableUpdate: (pluginId: string) => TUpdate | null,
): Array<{ installed: InstalledMelunePlugin; update: TUpdate }> {
  const out: Array<{ installed: InstalledMelunePlugin; update: TUpdate }> = [];
  for (const item of getDesktopVisibleInstalledPlugins(installed)) {
    const update = getAvailableUpdate(item.manifest.id);
    if (update) {
      out.push({ installed: item, update });
    }
  }
  return out;
}

export async function ensureDesktopRegistryLoaded(store: {
  registries: readonly SavedPluginRegistry[];
  ensureDefaultRegistryLoaded: () => Promise<unknown>;
  addOrRefreshRegistry: (url: string) => Promise<unknown>;
  syncRegistriesIfStale?: (ttlMs?: number) => Promise<unknown>;
}): Promise<void> {
  const hasDesktopList = store.registries.some(
    (r) => r.url === DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL && Array.isArray(r.plugins) && r.plugins.length > 0,
  );
  if (!hasDesktopList) {
    await store.addOrRefreshRegistry(DEFAULT_DESKTOP_PLUGIN_REGISTRY_URL).catch(() => {});
  } else if (typeof store.syncRegistriesIfStale === 'function') {
    // Auto-refresh stale desktop registries (15 min TTL) so new plugin versions appear automatically
    await store.syncRegistriesIfStale().catch(() => {});
  }
  // Always keep default registry fallback hydrated so cross-platform updates remain available seamlessly
  if (getDesktopVisibleRegistryPlugins(store.registries).length === 0) {
    await store.ensureDefaultRegistryLoaded().catch(() => {});
  }
}

export function getDesktopHiddenMobileCount(registries: readonly SavedPluginRegistry[]): number {
  const seen = new Set<string>();
  let hidden = 0;
  for (const reg of registries) {
    for (const manifest of reg.plugins || []) {
      if (seen.has(manifest.id)) continue;
      seen.add(manifest.id);
      if (!isPluginDesktopCompatible(manifest)) {
        hidden += 1;
      }
    }
  }
  return hidden;
}
