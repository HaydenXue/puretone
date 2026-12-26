import { Buffer } from 'buffer';
import cryptoShim from '@/polyfills/nodeCryptoShim';
import { nativeHttpRequest } from '@/native/echoHttp';
import {
  BUILTIN_CHINA_MIRRORS,
  normalizeMirrorPrefix,
  wrapWithMirrorPrefix,
} from '@/services/update/updateService';
import {
  ALL_MELUNE_PERMISSIONS,
  MELUNE_EXT_PROTOCOL,
  MELUNE_REGISTRY_PROTOCOL,
  type MelunePermission,
  type MelunePluginEntrySurface,
  type MelunePluginManifest,
  type MelunePluginPlatform,
  type MelunePluginPresentation,
  type MeluneRegistryIndex,
} from './types';
import { normalizeRegistryUrl } from './deepLink';

const SHA256_HEX_RE = /^[0-9a-f]{64}$/i;
const PLUGIN_ID_RE = /^[a-z0-9][a-z0-9._-]{1,63}$/i;
const VALID_PERMISSIONS = new Set<string>(ALL_MELUNE_PERMISSIONS);

export function computeUtf8Sha256Hex(content: string): string {
  return String(cryptoShim.createHash('sha256').update(Buffer.from(content, 'utf8')).digest('hex')).toLowerCase();
}

export function isValidSha256(hash: unknown): hash is string {
  return typeof hash === 'string' && SHA256_HEX_RE.test(hash.trim());
}

export function validatePluginManifest(raw: unknown): MelunePluginManifest {
  if (!raw || typeof raw !== 'object') {
    throw new Error('插件清单格式无效');
  }
  const obj = raw as Record<string, unknown>;
  if (obj.protocol !== MELUNE_EXT_PROTOCOL) {
    throw new Error(`不支持的插件协议：${String(obj.protocol || 'unknown')}（需 ${MELUNE_EXT_PROTOCOL}）`);
  }
  const id = String(obj.id || '').trim();
  if (!PLUGIN_ID_RE.test(id)) {
    throw new Error(`插件 ID 不合法：${id}`);
  }
  const name = String(obj.name || '').trim();
  const version = String(obj.version || '').trim();
  const author = String(obj.author || '').trim();
  const description = String(obj.description || '').trim();
  if (!name || !version || !author) {
    throw new Error(`插件 ${id} 缺少必要字段（name / version / author）`);
  }
  const sha256 = String(obj.sha256 || '').trim().toLowerCase();
  if (!isValidSha256(sha256)) {
    throw new Error(`插件 ${id} 缺少有效的 64 位 SHA-256 校验值`);
  }
  const rawPerms = Array.isArray(obj.permissions) ? obj.permissions : [];
  const rawHostPerms = Array.isArray(obj.hostPermissions) ? obj.hostPermissions : [];
  const permissions: MelunePermission[] = [];
  for (const p of [...rawPerms, ...rawHostPerms]) {
    const s = String(p || '').trim();
    if (!VALID_PERMISSIONS.has(s)) {
      throw new Error(`插件 ${id} 声明了未知权限：${s}`);
    }
    if (!permissions.includes(s as MelunePermission)) {
      permissions.push(s as MelunePermission);
    }
  }
  const entry = obj.entry ? String(obj.entry).trim() : 'index.js';
  const downloadUrl = obj.downloadUrl ? String(obj.downloadUrl).trim() : undefined;
  if (downloadUrl && !/^https:\/\//i.test(downloadUrl)) {
    throw new Error(`插件 ${id} 下载地址必须使用 HTTPS`);
  }
  const cat = String(obj.category || 'utility').trim();
  const category =
    cat === 'audio' || cat === 'lyrics' || cat === 'account' || cat === 'utility' ? cat : 'utility';
  const rawPres = String(obj.presentation || '').trim();
  const presentation: MelunePluginPresentation | undefined =
    rawPres === 'page' || rawPres === 'sheet' ? rawPres : undefined;
  const rawSurface = String(obj.entrySurface || '').trim();
  const entrySurface: MelunePluginEntrySurface | undefined =
    rawSurface === 'library' || rawSurface === 'home' || rawSurface === 'none' ? rawSurface : undefined;
  const rawPlatforms = Array.isArray(obj.platforms)
    ? obj.platforms
        .map((p) => String(p || '').trim().toLowerCase())
        .filter((p): p is MelunePluginPlatform => p === 'android' || p === 'ios' || p === 'desktop')
    : [];
  const platforms: MelunePluginPlatform[] | undefined = rawPlatforms.length ? rawPlatforms : undefined;

  return {
    protocol: MELUNE_EXT_PROTOCOL,
    id,
    name,
    version,
    author,
    license: obj.license ? String(obj.license).trim() : undefined,
    description: description || name,
    tagline: obj.tagline ? String(obj.tagline).trim() : undefined,
    featured: Boolean(obj.featured),
    icon: obj.icon ? String(obj.icon).trim() : undefined,
    category,
    presentation,
    entrySurface,
    platforms,
    entry,
    downloadUrl,
    sha256,
    minAppVersion: obj.minAppVersion ? String(obj.minAppVersion).trim() : undefined,
    homepage: obj.homepage && /^https:\/\//i.test(String(obj.homepage)) ? String(obj.homepage).trim() : undefined,
    permissions,
    hostPermissions: rawHostPerms.length
      ? rawHostPerms
          .map((p) => String(p || '').trim())
          .filter((p): p is MelunePermission => VALID_PERMISSIONS.has(p))
      : undefined,
  };
}

export function validateRegistryIndex(raw: unknown): MeluneRegistryIndex {
  if (!raw || typeof raw !== 'object') {
    throw new Error('插件源索引格式无效');
  }
  const obj = raw as Record<string, unknown>;
  if (obj.protocol !== MELUNE_REGISTRY_PROTOCOL) {
    throw new Error(`不支持的插件源协议：${String(obj.protocol || 'unknown')}（需 ${MELUNE_REGISTRY_PROTOCOL}）`);
  }
  const id = String(obj.id || '').trim();
  const name = String(obj.name || '').trim();
  if (!id || !name) {
    throw new Error('插件源缺少 id 或 name');
  }
  const rawPlugins = Array.isArray(obj.plugins) ? obj.plugins : [];
  const plugins: MelunePluginManifest[] = [];
  for (const p of rawPlugins) {
    try {
      plugins.push(validatePluginManifest(p));
    } catch {
      // Forward-compat: skip individual future-schema plugins instead of failing the entire store
    }
  }

  return {
    protocol: MELUNE_REGISTRY_PROTOCOL,
    id,
    name,
    maintainer: obj.maintainer ? String(obj.maintainer).trim() : undefined,
    description: obj.description ? String(obj.description).trim() : undefined,
    homepage: obj.homepage && /^https:\/\//i.test(String(obj.homepage)) ? String(obj.homepage).trim() : undefined,
    updatedAt: obj.updatedAt ? String(obj.updatedAt).trim() : undefined,
    plugins,
  };
}

const REGISTRY_RACE_BATCH_SIZE = 4;

let registryNetworkConfig: { mirrorMode: 'auto' | 'direct'; customMirror: string } = {
  mirrorMode: 'auto',
  customMirror: '',
};

export function setRegistryNetworkConfig(cfg: { mirrorMode?: 'auto' | 'direct'; customMirror?: string }): void {
  if (cfg.mirrorMode === 'auto' || cfg.mirrorMode === 'direct') {
    registryNetworkConfig.mirrorMode = cfg.mirrorMode;
  }
  if (typeof cfg.customMirror === 'string') {
    registryNetworkConfig.customMirror = normalizeMirrorPrefix(cfg.customMirror);
  }
}

export function getRegistryNetworkConfig(): { mirrorMode: 'auto' | 'direct'; customMirror: string } {
  return {
    mirrorMode: registryNetworkConfig.mirrorMode,
    customMirror: registryNetworkConfig.customMirror,
  };
}

function appendCacheBuster(url: string, bustToken?: string): string {
  if (!bustToken) return url;
  return `${url}${url.includes('?') ? '&' : '?'}t=${encodeURIComponent(bustToken)}`;
}

/**
 * Builds HTTPS download candidates for GitHub raw assets with real-time mirror priority.
 * Real-time proxies & GitHub Raw come FIRST so independent plugin OTA updates arrive within seconds
 * instead of being stuck behind jsDelivr @main's 12-24h edge cache; jsDelivr remains as fallback.
 */
export function buildMirroredHttpsCandidates(
  url: string,
  options: { bustCache?: boolean; mirrorMode?: 'auto' | 'direct'; customMirror?: string } = {},
): Array<{ label: string; url: string }> {
  const clean = String(url || '').trim();
  if (!/^https:\/\//i.test(clean)) return [];

  const bust = options.bustCache ? String(Date.now()) : '';
  const mode = options.mirrorMode ?? registryNetworkConfig.mirrorMode;
  const customPrefix = normalizeMirrorPrefix(
    options.customMirror !== undefined ? options.customMirror : registryNetworkConfig.customMirror,
  );
  const list: Array<{ label: string; url: string }> = [];
  const seen = new Set<string>();
  const push = (label: string, u: string) => {
    if (!u || seen.has(u) || !/^https:\/\//i.test(u)) return;
    seen.add(u);
    list.push({ label, url: u });
  };

  const rawGh = /^https:\/\/raw\.githubusercontent\.com\/([^/]+)\/([^/]+)\/([^/]+)\/(.+)$/i.exec(clean);
  if (rawGh) {
    const [, owner, repo, branch, filePath] = rawGh;
    const freshRaw = appendCacheBuster(clean, bust);
    if (customPrefix) {
      push('自定义加速节点', wrapWithMirrorPrefix(customPrefix, freshRaw));
    }
    if (mode !== 'direct') {
      for (const mirror of BUILTIN_CHINA_MIRRORS.slice(0, 4)) {
        push(mirror.label, wrapWithMirrorPrefix(mirror.prefix, freshRaw));
      }
    }
    push('GitHub Raw', freshRaw);
    if (mode !== 'direct') {
      push('CDN · fastly', `https://fastly.jsdelivr.net/gh/${owner}/${repo}@${branch}/${filePath}`);
      push('CDN · jsDelivr', `https://cdn.jsdelivr.net/gh/${owner}/${repo}@${branch}/${filePath}`);
      push('CDN · gcore', `https://gcore.jsdelivr.net/gh/${owner}/${repo}@${branch}/${filePath}`);
    }
    return list;
  }

  const isGithubHost = /^https:\/\/(?:github\.com|objects\.githubusercontent\.com|release-assets\.githubusercontent\.com)\//i.test(
    clean,
  );
  const freshDirect = appendCacheBuster(clean, bust);
  if (isGithubHost) {
    if (customPrefix) {
      push('自定义加速节点', wrapWithMirrorPrefix(customPrefix, freshDirect));
    }
    if (mode !== 'direct') {
      for (const mirror of BUILTIN_CHINA_MIRRORS.slice(0, 4)) {
        push(mirror.label, wrapWithMirrorPrefix(mirror.prefix, freshDirect));
      }
    }
  }
  push('HTTPS Direct', freshDirect);
  return list;
}

async function raceRegistryBatch<T, R>(
  batch: readonly T[],
  worker: (item: T) => Promise<R | null>,
): Promise<R | null> {
  if (batch.length === 0) return null;
  return new Promise<R | null>((resolve) => {
    let settled = false;
    let remaining = batch.length;
    const onMiss = () => {
      remaining -= 1;
      if (!settled && remaining <= 0) {
        settled = true;
        resolve(null);
      }
    };
    for (const item of batch) {
      Promise.resolve()
        .then(() => worker(item))
        .then((result) => {
          if (!settled && result !== null) {
            settled = true;
            resolve(result);
          } else {
            onMiss();
          }
        })
        .catch(() => {
          onMiss();
        });
    }
  });
}

async function fetchUtf8WithMirrors(
  url: string,
  timeoutMs = 8000,
  options: { bustCache?: boolean } = {},
): Promise<{ body: string; via: string }> {
  const candidates = buildMirroredHttpsCandidates(url, options);
  if (!candidates.length) {
    throw new Error('仅支持 HTTPS 插件源地址');
  }
  let lastErr = '网络不可达';

  const tryCandidate = async (cand: { label: string; url: string }): Promise<{ body: string; via: string } | null> => {
    try {
      const res = await nativeHttpRequest({
        method: 'GET',
        url: cand.url,
        headers: {
          Accept: 'application/json, text/javascript, text/plain, */*',
          'Cache-Control': 'no-cache',
        },
        connectTimeoutMs: 5000,
        readTimeoutMs: timeoutMs,
        followRedirects: true,
      });
      if (res.status >= 200 && res.status < 300 && res.body) {
        return { body: res.body, via: cand.label };
      }
      lastErr = `${cand.label} HTTP ${res.status}`;
    } catch (err: any) {
      lastErr = `${cand.label}: ${err?.message || '连接超时'}`;
    }
    return null;
  };

  for (let i = 0; i < candidates.length; i += REGISTRY_RACE_BATCH_SIZE) {
    const batch = candidates.slice(i, i + REGISTRY_RACE_BATCH_SIZE);
    const hit = await raceRegistryBatch(batch, tryCandidate);
    if (hit) {
      return hit;
    }
  }
  throw new Error(`无法拉取资源（${lastErr}）`);
}

export async function fetchPluginRegistry(rawUrl: string): Promise<{
  registry: MeluneRegistryIndex;
  normalizedUrl: string;
  via: string;
}> {
  const normalizedUrl = normalizeRegistryUrl(rawUrl);
  if (!normalizedUrl) {
    throw new Error('无效的插件源地址（需为 HTTPS 链接或 owner/repo 格式）');
  }
  const { body, via } = await fetchUtf8WithMirrors(normalizedUrl, 8500, { bustCache: true });
  let parsed: unknown;
  try {
    parsed = JSON.parse(body);
  } catch {
    throw new Error('插件源返回的不是有效 JSON 格式');
  }
  const registry = validateRegistryIndex(parsed);
  return { registry, normalizedUrl, via };
}

export function resolvePluginDownloadUrl(manifest: MelunePluginManifest, registryUrl?: string): string {
  if (manifest.downloadUrl && /^https:\/\//i.test(manifest.downloadUrl)) {
    return manifest.downloadUrl;
  }
  if (!registryUrl) {
    throw new Error(`插件 ${manifest.id} 未提供 downloadUrl`);
  }
  const base = registryUrl.replace(/[^/]+$/, '');
  const entry = (manifest.entry || 'index.js').replace(/^\/+/, '');
  const joined = entry.includes('/') ? `${base}${entry}` : `${base}plugins/${manifest.id}/${entry}`;
  if (!/^https:\/\//i.test(joined)) {
    throw new Error('插件下载地址必须为 HTTPS');
  }
  return joined;
}

export interface ParsedLocalPluginBundle {
  manifest: MelunePluginManifest;
  code: string;
  sha256: string;
}

export interface SerializedPluginBundleFile {
  format: 'melune-ext-bundle/v1';
  exportedAt: string;
  manifest: MelunePluginManifest;
  code: string;
}

export interface SerializedPluginPackFile {
  format: 'melune-ext-pack/v1';
  exportedAt: string;
  count: number;
  plugins: Array<{
    manifest: MelunePluginManifest;
    code: string;
  }>;
}

export const MELUNE_PLUGIN_FILE_EXT = '.melune';

export function isSupportedPluginBundleFileName(fileName: string): boolean {
  const lower = String(fileName || '').trim().toLowerCase();
  return (
    lower.endsWith('.melune') ||
    lower.endsWith('.melune-ext.json') ||
    lower.endsWith('.melune-pack.json') ||
    lower.endsWith('.json')
  );
}

/**
 * Strips remote store metadata (`downloadUrl`, `homepage`) from offline exported bundles so
 * shared `.melune` packages remain 100% self-contained with zero stale GitHub links.
 */
function sanitizeManifestForOfflineExport(
  manifest: MelunePluginManifest,
  actualSha: string,
): MelunePluginManifest {
  const validated = validatePluginManifest({
    ...manifest,
    downloadUrl: undefined,
    homepage: undefined,
    sha256: actualSha,
  });
  const clean: MelunePluginManifest = { ...validated };
  delete clean.downloadUrl;
  delete clean.homepage;
  return clean;
}

export function serializePluginBundleJson(input: {
  manifest: MelunePluginManifest;
  code: string;
}): string {
  const code = String(input.code || '');
  if (!code.trim()) {
    throw new Error('插件代码为空，无法导出');
  }
  const actualSha = computeUtf8Sha256Hex(code);
  const manifest = sanitizeManifestForOfflineExport(input.manifest, actualSha);
  const payload: SerializedPluginBundleFile = {
    format: 'melune-ext-bundle/v1',
    exportedAt: new Date().toISOString(),
    manifest,
    code,
  };
  return `${JSON.stringify(payload, null, 2)}\n`;
}

export function serializePluginPackJson(
  items: Array<{ manifest: MelunePluginManifest; code: string }>,
): string {
  if (!items.length) {
    throw new Error('当前没有可导出的已安装插件');
  }
  const plugins = items.map((item) => {
    const code = String(item.code || '');
    const actualSha = computeUtf8Sha256Hex(code);
    const manifest = sanitizeManifestForOfflineExport(item.manifest, actualSha);
    return { manifest, code };
  });
  const payload: SerializedPluginPackFile = {
    format: 'melune-ext-pack/v1',
    exportedAt: new Date().toISOString(),
    count: plugins.length,
    plugins,
  };
  return `${JSON.stringify(payload, null, 2)}\n`;
}

function parseSingleBundleObject(parsed: any): ParsedLocalPluginBundle {
  if (!parsed || typeof parsed !== 'object') {
    throw new Error('本地插件包格式无效');
  }
  const code = typeof parsed.code === 'string' ? parsed.code : '';
  if (!code.trim()) {
    throw new Error('本地插件包缺少可执行的 code 字段');
  }
  const actualSha = computeUtf8Sha256Hex(code);
  const rawManifest = parsed.manifest && typeof parsed.manifest === 'object' ? { ...parsed.manifest } : null;
  if (!rawManifest) {
    throw new Error('本地插件包缺少 manifest 清单对象');
  }
  if (rawManifest.sha256 && String(rawManifest.sha256).trim().toLowerCase() !== actualSha) {
    throw new Error('本地插件包 SHA-256 校验不匹配，文件可能已被篡改');
  }
  rawManifest.sha256 = actualSha;
  const manifest = validatePluginManifest(rawManifest);
  return { manifest, code, sha256: actualSha };
}

export function parseLocalPluginBundleJson(rawJsonText: string): ParsedLocalPluginBundle {
  let parsed: any;
  try {
    parsed = JSON.parse(String(rawJsonText || ''));
  } catch {
    throw new Error('本地插件包不是有效的 JSON 文件');
  }
  return parseSingleBundleObject(parsed);
}

/**
 * Parses EITHER a single `.melune-ext.json` bundle OR a multi-plugin `.melune-pack.json` backup archive.
 * Every bundle undergoes strict SHA-256 tamper verification and manifest schema validation.
 */
export function parseLocalPluginImportJson(rawJsonText: string): {
  isPack: boolean;
  bundles: ParsedLocalPluginBundle[];
} {
  let parsed: any;
  try {
    parsed = JSON.parse(String(rawJsonText || ''));
  } catch {
    throw new Error('本地插件包不是有效的 JSON 文件');
  }
  if (!parsed || typeof parsed !== 'object') {
    throw new Error('本地插件包格式无效');
  }
  if (Array.isArray(parsed.plugins)) {
    if (parsed.plugins.length === 0) {
      throw new Error('备份包内没有可导入的插件');
    }
    const bundles = parsed.plugins.map((entry: any) => parseSingleBundleObject(entry));
    return { isPack: true, bundles };
  }
  return { isPack: false, bundles: [parseSingleBundleObject(parsed)] };
}

/**
 * Downloads a plugin bundle via HTTPS (with mirror acceleration) and enforces
 * STRICT SHA-256 verification before returning the code.
 */
export async function downloadAndVerifyPluginBundle(
  manifest: MelunePluginManifest,
  registryUrl?: string,
): Promise<{ code: string; sourceUrl: string; sha256: string; via: string }> {
  const validated = validatePluginManifest(manifest);
  const sourceUrl = resolvePluginDownloadUrl(validated, registryUrl);
  const { body, via } = await fetchUtf8WithMirrors(sourceUrl, 10000, { bustCache: true });
  const actualSha = computeUtf8Sha256Hex(body);
  if (actualSha !== validated.sha256.toLowerCase()) {
    throw new Error(
      `插件「${validated.name}」SHA-256 校验失败，已阻止安装（期望 ${validated.sha256.slice(0, 12)}…，实际 ${actualSha.slice(0, 12)}…）`,
    );
  }
  return { code: body, sourceUrl, sha256: actualSha, via };
}
