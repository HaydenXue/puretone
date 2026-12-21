import { echoSystem } from '@/native/echoSystem';
import { isDesktopUiMode, isIosUiMode } from '@/platform/runtime';
import { isPluginDesktopCompatible } from '@/desktop/desktopPlugins';
import { compareSemver } from '@/services/update/updateService';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import type {
  InstalledMelunePlugin,
  MelunePluginManifest,
  MelunePluginPlatform,
} from '@/services/plugins/types';

export interface SyncedPluginBundle {
  manifest: MelunePluginManifest;
  code: string;
  sha256: string;
  enabled: boolean;
  sourceUrl?: string;
  registryUrl?: string;
  updatedAt: number;
  /** Optional raw sandbox KV (`ext.data.<id>:*`). Strictly omitted unless user explicitly opts in! */
  configs?: Record<string, unknown>;
}

export interface PluginSyncPayload {
  schemaVersion: 1;
  deviceId: string;
  deviceName: string;
  platform: MelunePluginPlatform;
  includeConfigs: boolean;
  updatedAt: number;
  plugins: SyncedPluginBundle[];
}

export interface PluginSyncApplySummary {
  installed: string[];
  updated: string[];
  skippedIncompatible: string[];
  skippedInvalid: string[];
  skippedOlder: number;
  configsRestored: number;
}

const MAX_PLUGIN_CODE_BYTES = 1024 * 1024; // 1 MB safety guard per plugin
const MAX_CONFIG_VALUE_BYTES = 128 * 1024;
const MAX_PLUGIN_CONFIG_TOTAL_BYTES = 512 * 1024;
const VOLATILE_STORAGE_KEY_RE = /(lastscan|cache|history|thumb)/i;

export function getCurrentPluginPlatform(): MelunePluginPlatform {
  if (isDesktopUiMode()) return 'desktop';
  if (isIosUiMode()) return 'ios';
  return 'android';
}

export function isPluginCompatibleWithPlatform(
  manifest: Pick<MelunePluginManifest, 'id' | 'platforms' | 'permissions' | 'hostPermissions'>,
  platform: MelunePluginPlatform = getCurrentPluginPlatform(),
): boolean {
  if (!manifest?.id) return false;
  if (platform === 'desktop') {
    return isPluginDesktopCompatible(manifest);
  }
  if (Array.isArray(manifest.platforms) && manifest.platforms.length > 0) {
    return manifest.platforms.includes(platform);
  }
  return true;
}

/**
 * Exports raw plugin sandbox storage (`ext.data.<pluginId>:*`) ONLY when the user explicitly
 * enabled opt-in config sync. Skips volatile caches while preserving user-configured endpoints/scripts.
 */
export async function exportPluginRawStorage(pluginId: string): Promise<Record<string, unknown>> {
  const cleanId = String(pluginId || '').trim();
  if (!cleanId || cleanId.includes('..')) return {};
  const prefix = `ext.data.${cleanId}:`;
  let rawKeys: string[] = [];
  try {
    rawKeys = await echoSystem.kvKeys(prefix);
  } catch {
    rawKeys = [];
  }
  const out: Record<string, unknown> = {};
  const sentinel = Symbol('missing');
  let totalBytes = 0;

  for (const fullKey of rawKeys) {
    if (!fullKey.startsWith(prefix)) continue;
    const subKey = fullKey.slice(prefix.length).trim();
    if (!subKey || subKey.length > 120 || subKey.includes('..')) continue;
    if (VOLATILE_STORAGE_KEY_RE.test(subKey)) continue;
    const val = await echoSystem.kvGetJson<unknown>(fullKey, sentinel);
    if (val === sentinel || val === undefined) continue;
    try {
      const len = JSON.stringify(val).length;
      if (len > MAX_CONFIG_VALUE_BYTES || totalBytes + len > MAX_PLUGIN_CONFIG_TOTAL_BYTES) continue;
      totalBytes += len;
      out[subKey] = val;
    } catch {
      // skip non-serializable values
    }
  }
  return out;
}

export async function importPluginRawStorage(
  pluginId: string,
  entries: Record<string, unknown> | undefined,
): Promise<number> {
  const cleanId = String(pluginId || '').trim();
  if (!cleanId || cleanId.includes('..') || !entries || typeof entries !== 'object' || Array.isArray(entries)) {
    return 0;
  }
  const prefix = `ext.data.${cleanId}:`;
  let restored = 0;
  let totalBytes = 0;

  for (const [rawKey, val] of Object.entries(entries)) {
    const subKey = String(rawKey || '').trim();
    if (!subKey || subKey.length > 120 || subKey.includes('..')) continue;
    if (VOLATILE_STORAGE_KEY_RE.test(subKey)) continue;
    if (val === undefined) continue;
    try {
      const len = JSON.stringify(val).length;
      if (len > MAX_CONFIG_VALUE_BYTES || totalBytes + len > MAX_PLUGIN_CONFIG_TOTAL_BYTES) continue;
      totalBytes += len;
      await echoSystem.kvSetJson(`${prefix}${subKey}`, val);
      restored += 1;
    } catch {
      // skip invalid entry
    }
  }
  return restored;
}

export function validateSyncedPluginBundle(raw: unknown): SyncedPluginBundle | null {
  if (!raw || typeof raw !== 'object') return null;
  const obj = raw as Record<string, unknown>;
  if (typeof obj.code !== 'string' || !obj.code.trim() || obj.code.length > MAX_PLUGIN_CODE_BYTES) {
    return null;
  }
  try {
    const manifest = validatePluginManifest(obj.manifest);
    const actualSha = computeUtf8Sha256Hex(obj.code);
    const declaredSha = String(obj.sha256 || manifest.sha256 || '').trim().toLowerCase();
    if (declaredSha && actualSha !== declaredSha) {
      return null;
    }
    const configs =
      obj.configs && typeof obj.configs === 'object' && !Array.isArray(obj.configs)
        ? (obj.configs as Record<string, unknown>)
        : undefined;
    return {
      manifest: { ...manifest, sha256: actualSha },
      code: obj.code,
      sha256: actualSha,
      enabled: obj.enabled !== false,
      sourceUrl: typeof obj.sourceUrl === 'string' && obj.sourceUrl.trim() ? obj.sourceUrl.trim() : `sync://${manifest.id}.melune`,
      registryUrl: typeof obj.registryUrl === 'string' && obj.registryUrl.trim() ? obj.registryUrl.trim() : undefined,
      updatedAt: Math.max(0, Number(obj.updatedAt) || 0),
      configs: configs && Object.keys(configs).length > 0 ? configs : undefined,
    };
  } catch {
    return null;
  }
}

export async function buildLocalPluginSyncPayload(options: {
  deviceId: string;
  deviceName: string;
  installed: readonly InstalledMelunePlugin[];
  includeConfigs?: boolean;
  platform?: MelunePluginPlatform;
}): Promise<PluginSyncPayload> {
  const includeConfigs = Boolean(options.includeConfigs);
  const bundles: SyncedPluginBundle[] = [];

  for (const item of options.installed || []) {
    if (!item?.manifest?.id || typeof item.code !== 'string' || !item.code.trim()) continue;
    if (item.code.length > MAX_PLUGIN_CODE_BYTES) continue;
    const actualSha = computeUtf8Sha256Hex(item.code);
    let configs: Record<string, unknown> | undefined;
    if (includeConfigs) {
      const exported = await exportPluginRawStorage(item.manifest.id);
      if (Object.keys(exported).length > 0) {
        configs = exported;
      }
    }
    bundles.push({
      manifest: { ...item.manifest, sha256: actualSha },
      code: item.code,
      sha256: actualSha,
      enabled: Boolean(item.enabled),
      sourceUrl: item.sourceUrl || `local://${item.manifest.id}.melune`,
      registryUrl: item.registryUrl,
      updatedAt: Number(item.updatedAt || item.installedAt || Date.now()),
      ...(configs ? { configs } : {}),
    });
  }

  return {
    schemaVersion: 1,
    deviceId: String(options.deviceId || '').trim(),
    deviceName: String(options.deviceName || 'MELUNE').trim(),
    platform: options.platform || getCurrentPluginPlatform(),
    includeConfigs,
    updatedAt: Date.now(),
    plugins: bundles,
  };
}

/**
 * Pure deterministic CRDT merge of two plugin bundle lists:
 * - Union by `manifest.id` (installing missing plugins from either side).
 * - Higher semver ALWAYS wins; ties prefer newer `updatedAt` (hotfix updates).
 * - Strictly validates manifest & SHA-256; strips `configs` unless `includeConfigs === true`.
 */
export function mergeSyncedPluginBundles(
  localList: readonly SyncedPluginBundle[] | undefined,
  remoteList: readonly SyncedPluginBundle[] | undefined,
  options: { includeConfigs?: boolean } = {},
): SyncedPluginBundle[] {
  const keepConfigs = Boolean(options.includeConfigs);
  const byId = new Map<string, SyncedPluginBundle>();

  const stripIfNeeded = (b: SyncedPluginBundle): SyncedPluginBundle => {
    if (keepConfigs) return b;
    const { configs: _omit, ...rest } = b;
    return rest;
  };

  for (const raw of localList || []) {
    const valid = validateSyncedPluginBundle(raw);
    if (!valid) continue;
    byId.set(valid.manifest.id, stripIfNeeded(valid));
  }

  for (const raw of remoteList || []) {
    const valid = validateSyncedPluginBundle(raw);
    if (!valid) continue;
    const incoming = stripIfNeeded(valid);
    const existing = byId.get(incoming.manifest.id);
    if (!existing) {
      byId.set(incoming.manifest.id, incoming);
      continue;
    }
    const verCmp = compareSemver(incoming.manifest.version, existing.manifest.version);
    const remoteWins =
      verCmp > 0 ||
      (verCmp === 0 && incoming.updatedAt > existing.updatedAt);

    if (remoteWins) {
      byId.set(incoming.manifest.id, {
        ...incoming,
        ...(keepConfigs && !incoming.configs && existing.configs ? { configs: existing.configs } : {}),
      });
    } else if (keepConfigs && !existing.configs && incoming.configs) {
      byId.set(existing.manifest.id, { ...existing, configs: incoming.configs });
    }
  }

  return Array.from(byId.values()).sort((a, b) => a.manifest.id.localeCompare(b.manifest.id));
}

export function shouldIncomingBundleReplaceLocal(
  local: Pick<InstalledMelunePlugin, 'manifest' | 'code' | 'updatedAt'> | undefined,
  incoming: SyncedPluginBundle,
): 'install' | 'upgrade' | 'skip' {
  if (!local) return 'install';
  const verCmp = compareSemver(incoming.manifest.version, local.manifest.version);
  if (verCmp > 0) return 'upgrade';
  if (verCmp < 0) return 'skip';
  const localSha = String(local.manifest.sha256 || '').trim().toLowerCase() || computeUtf8Sha256Hex(local.code);
  if (incoming.sha256 !== localSha && incoming.updatedAt > (Number(local.updatedAt) || 0)) {
    return 'upgrade';
  }
  return 'skip';
}

export function formatPluginSyncSummaryMessage(
  summary: PluginSyncApplySummary,
  peerLabel?: string,
  totalInstalledCount?: number,
): string {
  const parts: string[] = [];
  if (summary.installed.length > 0) parts.push(`新增 ${summary.installed.length} 款`);
  if (summary.updated.length > 0) parts.push(`更新 ${summary.updated.length} 款`);
  if (summary.configsRestored > 0) parts.push(`合并 ${summary.configsRestored} 项配置`);
  if (summary.skippedIncompatible.length > 0) parts.push(`跳过 ${summary.skippedIncompatible.length} 款平台专属`);

  const prefix = peerLabel ? `已与「${peerLabel}」同步插件` : '插件双向同步完成';
  if (parts.length === 0) {
    const countSuffix = typeof totalInstalledCount === 'number' ? `（当前共 ${totalInstalledCount} 款）` : '';
    return `${prefix}：双端扩展已完全一致${countSuffix}`;
  }
  return `${prefix}：${parts.join('，')}`;
}
