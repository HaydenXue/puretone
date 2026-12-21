import { echoSystem } from '@/native/echoSystem';
import {
  exportSanitizedPluginConfigs,
  importSanitizedPluginConfigs,
} from '@/services/plugins/pluginRuntime';
import type { PersistedListeningStatsV2 } from '@/stores/stats';
import type { PersistedSettings } from '@/stores/settings';
import type { PinnedSource } from '@/types/music';

const PINNED_STORAGE_KEY = 'unblock.pinned.v2';

export interface PureToneBackupPayload {
  app: 'MELUNE' | 'PureTone';
  schemaVersion: 1;
  exportedAt: string;
  /** Strictly excludes account cookies / tokens for privacy safety */
  stats: Partial<PersistedListeningStatsV2>;
  settings: Partial<PersistedSettings>;
  pinnedSources: Record<string, PinnedSource>;
  /** Non-sensitive plugin sandbox configurations (e.g. custom source scripts, Folia prefs, local folder rules) */
  pluginConfigs?: Record<string, Record<string, unknown>>;
}

/**
 * Pure serializer producing a clean, token-free MELUNE JSON backup.
 */
export function buildPureToneBackupJson(input: {
  stats: Partial<PersistedListeningStatsV2>;
  settings: Partial<PersistedSettings>;
  pinnedSources: Record<string, PinnedSource>;
  pluginConfigs?: Record<string, Record<string, unknown>>;
}): string {
  const payload: PureToneBackupPayload = {
    app: 'MELUNE',
    schemaVersion: 1,
    exportedAt: new Date().toISOString(),
    stats: input.stats,
    settings: input.settings,
    pinnedSources: input.pinnedSources,
    ...(input.pluginConfigs && Object.keys(input.pluginConfigs).length > 0
      ? { pluginConfigs: input.pluginConfigs }
      : {}),
  };
  return JSON.stringify(payload, null, 2);
}

/**
 * Pure parser & validator supporting both modern `MELUNE` and legacy `PureTone` backup JSON.
 */
export function parsePureToneBackupJson(raw: string): PureToneBackupPayload {
  const trimmed = String(raw || '').trim();
  if (!trimmed) {
    throw new Error('请粘贴有效的 弥音 · MELUNE 备份 JSON 内容');
  }
  let parsed: any;
  try {
    parsed = JSON.parse(trimmed);
  } catch {
    throw new Error('JSON 格式错误，请检查是否完整复制');
  }
  if (!parsed || typeof parsed !== 'object' || (parsed.app !== 'MELUNE' && parsed.app !== 'PureTone')) {
    throw new Error('非 弥音 · MELUNE 备份格式（缺少 app 标识）');
  }
  const stats = parsed.stats && typeof parsed.stats === 'object' ? parsed.stats : {};
  const settings = parsed.settings && typeof parsed.settings === 'object' ? parsed.settings : {};
  const pinnedSources =
    parsed.pinnedSources && typeof parsed.pinnedSources === 'object' ? parsed.pinnedSources : {};
  const pluginConfigs =
    parsed.pluginConfigs && typeof parsed.pluginConfigs === 'object' && !Array.isArray(parsed.pluginConfigs)
      ? (parsed.pluginConfigs as Record<string, Record<string, unknown>>)
      : {};
  return {
    app: parsed.app,
    schemaVersion: 1,
    exportedAt: String(parsed.exportedAt || ''),
    stats,
    settings,
    pinnedSources,
    pluginConfigs,
  };
}

export async function exportLocalBackupJson(
  statsSnapshot: Partial<PersistedListeningStatsV2>,
  settingsSnapshot: Partial<PersistedSettings>,
  pluginIds: readonly string[] = [],
): Promise<string> {
  const [pinnedSources, pluginConfigs] = await Promise.all([
    echoSystem.kvGetJson<Record<string, PinnedSource>>(PINNED_STORAGE_KEY, {}),
    exportSanitizedPluginConfigs(pluginIds),
  ]);
  return buildPureToneBackupJson({
    stats: statsSnapshot,
    settings: settingsSnapshot,
    pinnedSources,
    pluginConfigs,
  });
}

export async function restoreLocalBackupJson(
  raw: string,
  appliers: {
    applyStats: (s: Partial<PersistedListeningStatsV2>) => Promise<void>;
    applySettings: (s: Partial<PersistedSettings>) => Promise<void>;
    onPluginConfigsRestored?: (pluginIds: string[]) => Promise<void>;
  },
): Promise<{ pinnedCount: number; totalPlays: number; pluginConfigCount: number }> {
  const backup = parsePureToneBackupJson(raw);
  await appliers.applyStats(backup.stats);
  await appliers.applySettings(backup.settings);
  const pinnedKeys = Object.keys(backup.pinnedSources);
  if (pinnedKeys.length > 0) {
    const existing = await echoSystem.kvGetJson<Record<string, PinnedSource>>(PINNED_STORAGE_KEY, {});
    await echoSystem.kvSetJson(PINNED_STORAGE_KEY, { ...existing, ...backup.pinnedSources });
  }
  const restoredPluginIds = await importSanitizedPluginConfigs(backup.pluginConfigs);
  if (restoredPluginIds.length > 0 && appliers.onPluginConfigsRestored) {
    await appliers.onPluginConfigsRestored(restoredPluginIds);
  }
  return {
    pinnedCount: pinnedKeys.length,
    totalPlays: Number(backup.stats.totalPlays || 0),
    pluginConfigCount: restoredPluginIds.length,
  };
}
