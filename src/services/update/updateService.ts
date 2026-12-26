import { nativeHttpRequest } from '@/native/echoHttp';
import { echoSystem, type UpdateDownloadCandidate } from '@/native/echoSystem';
import { isDesktopRuntime, isDesktopUiMode, isIosRuntime, isIosUiMode, isMacDesktopRuntime } from '@/platform/runtime';
import { tauriSystemBridge } from '@/platform/tauriBridges';
import type { UpdateChannel, UpdateMirrorMode } from '@/stores/settings';
export type { UpdateChannel };

export type UpdatePlatform = 'android' | 'ios' | 'desktop' | 'macos';
export type DesktopMacArch = 'arm64' | 'x64';

export const APP_REPO = 'HaydenXue/puretone';
export const APP_REPO_URL = `https://github.com/${APP_REPO}`;
export const APP_RELEASES_URL = `${APP_REPO_URL}/releases`;
export const DEFAULT_IOS_ALTSTORE_SOURCE_URL = `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/altstore-source.json`;
export const APP_AUTHOR = 'HaydenXue';
export const APP_QQ_CHAT_GROUP = '1136216873';
export const APP_QQ_NOTICE_GROUP = '1140527028';
export const FALLBACK_APP_VERSION = '2.9.0-beta.3';
export const APP_CHINA_MIRROR_RELEASES_URL = `https://gh-proxy.org/${APP_RELEASES_URL}`;

const LAST_CHECK_KEY = 'update.lastCheckAt.v1';
const SKIPPED_VERSION_KEY = 'update.skippedVersion.v1';

const UPDATES_RAW_STABLE_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/latest.json`;
const UPDATES_RAW_BETA_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/beta.json`;
const UPDATES_RAW_DESKTOP_STABLE_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/desktop-latest.json`;
const UPDATES_RAW_DESKTOP_BETA_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/desktop-beta.json`;
const UPDATES_RAW_MACOS_STABLE_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/macos-latest.json`;
const UPDATES_RAW_MACOS_BETA_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/macos-beta.json`;
const UPDATES_RAW_IOS_STABLE_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/ios-latest.json`;
const UPDATES_RAW_IOS_BETA_MANIFEST_URL = `https://raw.githubusercontent.com/${APP_REPO}/updates/ios-beta.json`;
const GITHUB_RELEASES_LATEST_API = `https://api.github.com/repos/${APP_REPO}/releases/latest`;
const GITHUB_RELEASES_LIST_API = `https://api.github.com/repos/${APP_REPO}/releases?per_page=10`;

export interface MirrorNode {
  id: string;
  label: string;
  prefix: string;
}

export const BUILTIN_CHINA_MIRRORS: readonly MirrorNode[] = [
  { id: 'ghproxy-org', label: '国内加速 · gh-proxy', prefix: 'https://gh-proxy.org/' },
  { id: 'ghproxy-cdn', label: '国内加速 · CDN 节点', prefix: 'https://cdn.gh-proxy.org/' },
  { id: 'ghproxy-hk', label: '国内加速 · 香港节点', prefix: 'https://hk.gh-proxy.org/' },
  { id: 'ghproxy-edgeone', label: '国内加速 · EdgeOne', prefix: 'https://edgeone.gh-proxy.org/' },
  { id: 'ghproxy-com', label: '国内加速 · gh-proxy 备用', prefix: 'https://gh-proxy.com/' },
  { id: 'llkk', label: '国内加速 · llkk', prefix: 'https://gh.llkk.cc/' },
  { id: 'wgetla', label: '国内加速 · wget.la', prefix: 'https://wget.la/' },
] as const;

/**
 * Issue #109: Races candidate accelerated URLs via lightweight HEAD/Range probe (1.8s budget)
 * before opening the system browser so users never land on a dead or GFW-blocked mirror!
 */
export async function resolveFastestBrowserDownloadUrl(
  candidates: readonly UpdateDownloadCandidate[],
  fallbackUrl: string,
  timeoutMs = 1800,
): Promise<{ url: string; label: string; probed: boolean }> {
  const list = Array.isArray(candidates) ? candidates.filter((c) => Boolean(c?.url)) : [];
  if (!list.length) {
    return { url: fallbackUrl, label: '官方发布页', probed: false };
  }
  const top = list.slice(0, 6);
  const hit = await new Promise<{ url: string; label: string } | null>((resolve) => {
    let settled = false;
    let remaining = top.length;
    const guard = setTimeout(() => {
      if (!settled) {
        settled = true;
        resolve(null);
      }
    }, timeoutMs + 120);

    const onMiss = () => {
      remaining -= 1;
      if (!settled && remaining <= 0) {
        settled = true;
        clearTimeout(guard);
        resolve(null);
      }
    };

    for (const cand of top) {
      nativeHttpRequest({
        method: 'GET',
        url: cand.url,
        headers: { Range: 'bytes=0-0' },
        connectTimeoutMs: timeoutMs,
        readTimeoutMs: timeoutMs,
      })
        .then((res) => {
          if (!settled && (res.status === 200 || res.status === 206 || res.status === 302 || res.status === 301)) {
            settled = true;
            clearTimeout(guard);
            resolve({ url: cand.url, label: cand.label });
          } else {
            onMiss();
          }
        })
        .catch(() => onMiss());
    }
  });

  if (hit) {
    return { ...hit, probed: true };
  }
  return { url: top[0].url, label: top[0].label, probed: false };
}

export interface UpdateMirrorProbeResult {
  id: string;
  label: string;
  prefix: string;
  ok: boolean;
  latencyMs: number;
  status?: number;
}

const JSDELIVR_STABLE_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/latest.json` },
  { label: 'CDN · jsDelivr', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/latest.json` },
  { label: 'CDN · gcore', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/latest.json` },
] as const;

const JSDELIVR_BETA_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly (Beta)', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/beta.json` },
  { label: 'CDN · jsDelivr (Beta)', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/beta.json` },
  { label: 'CDN · gcore (Beta)', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/beta.json` },
] as const;

const JSDELIVR_DESKTOP_STABLE_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly (Desktop)', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/desktop-latest.json` },
  { label: 'CDN · jsDelivr (Desktop)', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/desktop-latest.json` },
  { label: 'CDN · gcore (Desktop)', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/desktop-latest.json` },
] as const;

const JSDELIVR_DESKTOP_BETA_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly (Desktop Beta)', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/desktop-beta.json` },
  { label: 'CDN · jsDelivr (Desktop Beta)', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/desktop-beta.json` },
  { label: 'CDN · gcore (Desktop Beta)', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/desktop-beta.json` },
] as const;

const JSDELIVR_MACOS_STABLE_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly (macOS)', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/macos-latest.json` },
  { label: 'CDN · jsDelivr (macOS)', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/macos-latest.json` },
  { label: 'CDN · gcore (macOS)', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/macos-latest.json` },
] as const;

const JSDELIVR_MACOS_BETA_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly (macOS Beta)', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/macos-beta.json` },
  { label: 'CDN · jsDelivr (macOS Beta)', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/macos-beta.json` },
  { label: 'CDN · gcore (macOS Beta)', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/macos-beta.json` },
] as const;

const JSDELIVR_IOS_STABLE_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly (iOS)', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/ios-latest.json` },
  { label: 'CDN · jsDelivr (iOS)', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/ios-latest.json` },
  { label: 'CDN · gcore (iOS)', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/ios-latest.json` },
] as const;

const JSDELIVR_IOS_BETA_MANIFEST_NODES: readonly UpdateDownloadCandidate[] = [
  { label: 'CDN · fastly (iOS Beta)', url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/ios-beta.json` },
  { label: 'CDN · jsDelivr (iOS Beta)', url: `https://cdn.jsdelivr.net/gh/${APP_REPO}@updates/ios-beta.json` },
  { label: 'CDN · gcore (iOS Beta)', url: `https://gcore.jsdelivr.net/gh/${APP_REPO}@updates/ios-beta.json` },
] as const;

export function resolveUpdatePlatform(explicit?: UpdatePlatform): UpdatePlatform {
  if (explicit === 'android' || explicit === 'ios' || explicit === 'desktop' || explicit === 'macos') {
    return explicit;
  }
  if (isMacDesktopRuntime()) return 'macos';
  if (isDesktopRuntime() || isDesktopUiMode()) return 'desktop';
  if (isIosRuntime() || isIosUiMode()) return 'ios';
  return 'android';
}

export interface ReleaseArchVariant {
  arch: DesktopMacArch;
  label: string;
  fileName: string;
  sizeBytes: number;
  sha256?: string;
  downloadUrl: string;
  downloadCandidates: UpdateDownloadCandidate[];
}

export interface ReleaseUpdateInfo {
  latestVersion: string;
  currentVersion: string;
  hasUpdate: boolean;
  channel: UpdateChannel;
  platform?: UpdatePlatform;
  isPrerelease: boolean;
  title: string;
  releaseNotes: string;
  publishedAt: string;
  htmlUrl: string;
  apkUrl: string;
  apkFileName: string;
  apkSizeBytes: number;
  apkSha256?: string;
  downloadCandidates: UpdateDownloadCandidate[];
  checkedVia?: string;
  targetArch?: DesktopMacArch;
  detectedNativeArch?: DesktopMacArch;
  isRosetta?: boolean;
  archVariants?: ReleaseArchVariant[];
  altstoreSourceUrl?: string;
  channelEmptyNotice?: string;
}

export interface ManifestArchVariant {
  arch: DesktopMacArch;
  label: string;
  fileName: string;
  sizeBytes: number;
  sha256?: string;
  downloadUrl: string;
}

export interface LatestManifestPayload {
  version: string;
  tag?: string;
  platform?: UpdatePlatform;
  channel?: UpdateChannel;
  prerelease?: boolean;
  title?: string;
  releaseNotes?: string;
  publishedAt?: string;
  htmlUrl?: string;
  apkFileName?: string;
  apkSizeBytes?: number;
  apkSha256?: string;
  githubDownloadUrl?: string;
  targetArch?: DesktopMacArch;
  archVariants?: ManifestArchVariant[];
  altstoreSourceUrl?: string;
}

export function normalizeDesktopMacArch(raw?: string): DesktopMacArch | undefined {
  const clean = String(raw || '').trim().toLowerCase();
  if (clean === 'aarch64' || clean === 'arm64') return 'arm64';
  if (clean === 'x86_64' || clean === 'x64' || clean === 'amd64') return 'x64';
  return undefined;
}

export async function detectDesktopMacHostArch(): Promise<{
  nativeArch: DesktopMacArch;
  binaryArch: DesktopMacArch;
  isRosetta: boolean;
}> {
  try {
    const flags = await echoSystem.getLaunchFlags();
    const nativeFromFlags = normalizeDesktopMacArch(flags?.nativeArch || flags?.arch);
    const binaryFromFlags = normalizeDesktopMacArch(flags?.arch) || nativeFromFlags;
    if (nativeFromFlags) {
      return {
        nativeArch: nativeFromFlags,
        binaryArch: binaryFromFlags || nativeFromFlags,
        isRosetta: Boolean(flags?.isRosetta),
      };
    }
  } catch {
    // fallback below
  }
  if (isDesktopRuntime()) {
    try {
      const modeInfo = await tauriSystemBridge.getInstallMode();
      const nativeFromMode = normalizeDesktopMacArch(modeInfo?.nativeArch || modeInfo?.arch);
      const binaryFromMode = normalizeDesktopMacArch(modeInfo?.arch) || nativeFromMode;
      if (nativeFromMode) {
        return {
          nativeArch: nativeFromMode,
          binaryArch: binaryFromMode || nativeFromMode,
          isRosetta: Boolean(modeInfo?.isRosetta),
        };
      }
    } catch {
      // fallback below
    }
  }
  // Never rely on Safari/WKWebView userAgent (it freezes platform="MacIntel" and always includes "AppleWebKit").
  return { nativeArch: 'arm64', binaryArch: 'arm64', isRosetta: false };
}

export function normalizeMirrorPrefix(raw?: string): string {
  const trimmed = String(raw || '').trim();
  if (!trimmed) return '';
  // Strictly enforce HTTPS for update mirrors (never permit cleartext HTTP MITM downgrade)
  if (!/^https:\/\//i.test(trimmed)) return '';
  return trimmed.endsWith('/') ? trimmed : `${trimmed}/`;
}

export function wrapWithMirrorPrefix(prefix: string, targetUrl: string): string {
  const cleanPrefix = normalizeMirrorPrefix(prefix);
  if (!cleanPrefix || !targetUrl) return targetUrl;
  return `${cleanPrefix}${targetUrl}`;
}

export function isPrereleaseVersion(version: string): boolean {
  const clean = String(version || '').trim().replace(/^v/i, '');
  return /^\d+\.\d+\.\d+-[0-9A-Za-z.-]+/.test(clean);
}

export function normalizeSemver(version: string): [number, number, number] {
  const clean = String(version || '')
    .trim()
    .replace(/^v/i, '')
    .split(/[-+]/)[0];
  const parts = clean.split('.').map((p) => Number.parseInt(p, 10) || 0);
  return [parts[0] || 0, parts[1] || 0, parts[2] || 0];
}

function extractPrereleaseParts(version: string): string[] {
  const clean = String(version || '')
    .trim()
    .replace(/^v/i, '')
    .split('+')[0];
  const dashIdx = clean.indexOf('-');
  if (dashIdx < 0) return [];
  return clean
    .slice(dashIdx + 1)
    .split('.')
    .map((s) => s.trim())
    .filter(Boolean);
}

/**
 * Full SemVer 2.0 comparison including pre-release ordering:
 * `2.6.0 > 2.6.0-rc.1 > 2.6.0-beta.2 > 2.6.0-beta.1 > 2.5.5`.
 * Returns > 0 if `a > b`, 0 if equal, < 0 if `a < b`.
 */
export function compareSemver(a: string, b: string): number {
  const pa = normalizeSemver(a);
  const pb = normalizeSemver(b);
  for (let i = 0; i < 3; i += 1) {
    if (pa[i] !== pb[i]) return pa[i] - pb[i];
  }
  const preA = extractPrereleaseParts(a);
  const preB = extractPrereleaseParts(b);
  if (preA.length === 0 && preB.length === 0) return 0;
  if (preA.length === 0) return 1;
  if (preB.length === 0) return -1;
  const maxLen = Math.max(preA.length, preB.length);
  for (let i = 0; i < maxLen; i += 1) {
    const ia = preA[i];
    const ib = preB[i];
    if (ia === undefined) return -1;
    if (ib === undefined) return 1;
    const numA = /^\d+$/.test(ia) ? Number.parseInt(ia, 10) : null;
    const numB = /^\d+$/.test(ib) ? Number.parseInt(ib, 10) : null;
    if (numA !== null && numB !== null) {
      if (numA !== numB) return numA - numB;
    } else if (numA !== null) {
      return -1;
    } else if (numB !== null) {
      return 1;
    } else {
      const cmp = ia.localeCompare(ib);
      if (cmp !== 0) return cmp;
    }
  }
  return 0;
}

export function pickReleaseApkAsset(
  assets: Array<{ name?: string; browser_download_url?: string; size?: number; digest?: string }>,
  options: { tvEdition?: boolean } = {},
): { url: string; fileName: string; sizeBytes: number; sha256?: string } | null {
  if (!Array.isArray(assets) || !assets.length) return null;
  const apks = assets.filter(
    (a) => typeof a?.browser_download_url === 'string' && /\.apk$/i.test(String(a?.name || '')),
  );
  if (!apks.length) return null;
  const isTvAsset = (name: string) => /(?:^|[-_.])tv(?:\.apk|[-_.])/i.test(name);
  const tvEdition = Boolean(options.tvEdition);
  const scoped = tvEdition
    ? apks.filter((a) => isTvAsset(String(a.name || '')))
    : apks.filter((a) => !isTvAsset(String(a.name || '')));
  const pool = scoped.length ? scoped : apks;
  const preferred =
    pool.find((a) => /release/i.test(String(a.name || ''))) ||
    pool.find((a) => /melune|puretone/i.test(String(a.name || ''))) ||
    pool[0];
  const rawDigest = String(preferred.digest || '').trim();
  const shaMatch = rawDigest.match(/^(?:sha256:)?([0-9a-f]{64})$/i);
  return {
    url: String(preferred.browser_download_url || ''),
    fileName: String(preferred.name || (tvEdition ? 'MELUNE-update-TV.apk' : 'MELUNE-update.apk')),
    sizeBytes: Number(preferred.size || 0),
    sha256: shaMatch ? shaMatch[1].toLowerCase() : undefined,
  };
}

export function buildManifestCandidateUrls(
  mode: UpdateMirrorMode = 'auto',
  customMirror = '',
  channel: UpdateChannel = 'stable',
  platform: UpdatePlatform = 'android',
): Array<{ url: string; label: string; kind: 'manifest' | 'github-api' | 'github-releases-list' }> {
  const out: Array<{ url: string; label: string; kind: 'manifest' | 'github-api' | 'github-releases-list' }> = [];
  const seen = new Set<string>();
  const push = (url: string, label: string, kind: 'manifest' | 'github-api' | 'github-releases-list') => {
    if (!url || seen.has(url)) return;
    seen.add(url);
    out.push({ url, label, kind });
  };

  const isBeta = channel === 'beta';
  const customPrefix = normalizeMirrorPrefix(customMirror);

  if (platform === 'macos') {
    const rawMacUrl = isBeta ? UPDATES_RAW_MACOS_BETA_MANIFEST_URL : UPDATES_RAW_MACOS_STABLE_MANIFEST_URL;
    const macCdnNodes = isBeta ? JSDELIVR_MACOS_BETA_MANIFEST_NODES : JSDELIVR_MACOS_STABLE_MANIFEST_NODES;

    if (customPrefix) {
      push(
        wrapWithMirrorPrefix(customPrefix, rawMacUrl),
        isBeta ? '自定义加速节点 (macOS Beta)' : '自定义加速节点 (macOS)',
        'manifest',
      );
    }
    if (mode !== 'direct') {
      for (const m of BUILTIN_CHINA_MIRRORS) {
        push(
          wrapWithMirrorPrefix(m.prefix, rawMacUrl),
          isBeta ? `${m.label} (macOS Beta)` : `${m.label} (macOS)`,
          'manifest',
        );
      }
      for (const cdn of macCdnNodes) {
        push(cdn.url, cdn.label, 'manifest');
      }
    }
    push(rawMacUrl, isBeta ? 'GitHub Raw 直连 (macOS Beta)' : 'GitHub Raw 直连 (macOS)', 'manifest');
    if (isBeta) {
      push(UPDATES_RAW_MACOS_STABLE_MANIFEST_URL, 'GitHub Raw 直连 (macOS 稳定兜底)', 'manifest');
    }
    return out;
  }

  if (platform === 'ios') {
    const rawIosUrl = isBeta ? UPDATES_RAW_IOS_BETA_MANIFEST_URL : UPDATES_RAW_IOS_STABLE_MANIFEST_URL;
    const iosCdnNodes = isBeta ? JSDELIVR_IOS_BETA_MANIFEST_NODES : JSDELIVR_IOS_STABLE_MANIFEST_NODES;

    if (customPrefix) {
      push(
        wrapWithMirrorPrefix(customPrefix, rawIosUrl),
        isBeta ? '自定义加速节点 (iOS Beta)' : '自定义加速节点 (iOS)',
        'manifest',
      );
    }
    if (mode !== 'direct') {
      for (const m of BUILTIN_CHINA_MIRRORS) {
        push(
          wrapWithMirrorPrefix(m.prefix, rawIosUrl),
          isBeta ? `${m.label} (iOS Beta)` : `${m.label} (iOS)`,
          'manifest',
        );
      }
      for (const cdn of iosCdnNodes) {
        push(cdn.url, cdn.label, 'manifest');
      }
    }
    push(rawIosUrl, isBeta ? 'GitHub Raw 直连 (iOS Beta)' : 'GitHub Raw 直连 (iOS)', 'manifest');
    if (isBeta) {
      push(UPDATES_RAW_IOS_STABLE_MANIFEST_URL, 'GitHub Raw 直连 (iOS 稳定兜底)', 'manifest');
    }
    return out;
  }

  if (platform === 'desktop') {
    const rawDesktopUrl = isBeta ? UPDATES_RAW_DESKTOP_BETA_MANIFEST_URL : UPDATES_RAW_DESKTOP_STABLE_MANIFEST_URL;
    const desktopCdnNodes = isBeta ? JSDELIVR_DESKTOP_BETA_MANIFEST_NODES : JSDELIVR_DESKTOP_STABLE_MANIFEST_NODES;

    if (customPrefix) {
      push(
        wrapWithMirrorPrefix(customPrefix, rawDesktopUrl),
        isBeta ? '自定义加速节点 (Desktop Beta)' : '自定义加速节点 (Desktop)',
        'manifest',
      );
    }
    if (mode !== 'direct') {
      for (const m of BUILTIN_CHINA_MIRRORS) {
        push(
          wrapWithMirrorPrefix(m.prefix, rawDesktopUrl),
          isBeta ? `${m.label} (Desktop Beta)` : `${m.label} (Desktop)`,
          'manifest',
        );
      }
      for (const cdn of desktopCdnNodes) {
        push(cdn.url, cdn.label, 'manifest');
      }
    }
    push(rawDesktopUrl, isBeta ? 'GitHub Raw 直连 (Desktop Beta)' : 'GitHub Raw 直连 (Desktop)', 'manifest');
    if (isBeta) {
      push(UPDATES_RAW_DESKTOP_STABLE_MANIFEST_URL, 'GitHub Raw 直连 (Desktop 稳定兜底)', 'manifest');
    }
    // Strictly NEVER fall back to Android latest.json / beta.json or GitHub .apk Releases API
    return out;
  }

  const rawManifestUrl = isBeta ? UPDATES_RAW_BETA_MANIFEST_URL : UPDATES_RAW_STABLE_MANIFEST_URL;
  const cdnNodes = isBeta ? JSDELIVR_BETA_MANIFEST_NODES : JSDELIVR_STABLE_MANIFEST_NODES;

  if (customPrefix) {
    push(wrapWithMirrorPrefix(customPrefix, rawManifestUrl), isBeta ? '自定义加速节点 (Beta)' : '自定义加速节点', 'manifest');
  }

  if (mode !== 'direct') {
    for (const m of BUILTIN_CHINA_MIRRORS) {
      push(wrapWithMirrorPrefix(m.prefix, rawManifestUrl), isBeta ? `${m.label} (Beta)` : m.label, 'manifest');
    }
    for (const cdn of cdnNodes) {
      push(cdn.url, cdn.label, 'manifest');
    }
  }

  push(rawManifestUrl, isBeta ? 'GitHub Raw 直连 (Beta)' : 'GitHub Raw 直连', 'manifest');
  if (isBeta) {
    push(GITHUB_RELEASES_LIST_API, 'GitHub Releases 直连 (Beta)', 'github-releases-list');
    // Graceful fallback to stable latest.json when beta.json has not yet been seeded
    push(UPDATES_RAW_STABLE_MANIFEST_URL, 'GitHub Raw 直连 (稳定兜底)', 'manifest');
  }
  push(GITHUB_RELEASES_LATEST_API, 'GitHub API 直连', 'github-api');
  return out;
}

export function buildApkDownloadCandidates(
  githubApkUrl: string,
  mode: UpdateMirrorMode = 'auto',
  customMirror = '',
  options: { apkSha256?: string; requireSha256ForMirrors?: boolean } = {},
): UpdateDownloadCandidate[] {
  const cleanUrl = String(githubApkUrl || '').trim();
  if (!cleanUrl || !/^https:\/\//i.test(cleanUrl)) return [];

  const out: UpdateDownloadCandidate[] = [];
  const seen = new Set<string>();
  const push = (url: string, label: string) => {
    if (!url || seen.has(url)) return;
    seen.add(url);
    out.push({ url, label });
  };

  const isGithubHost = /^https:\/\/(?:github\.com|objects\.githubusercontent\.com|release-assets\.githubusercontent\.com)\//i.test(
    cleanUrl,
  );
  const hasValidSha256 = /^[0-9a-f]{64}$/i.test(String(options.apkSha256 || '').trim());
  const mirrorsAllowed = !options.requireSha256ForMirrors || hasValidSha256;
  const customPrefix = normalizeMirrorPrefix(customMirror);

  if (mirrorsAllowed && customPrefix && isGithubHost) {
    push(wrapWithMirrorPrefix(customPrefix, cleanUrl), '自定义加速节点');
  }
  if (mirrorsAllowed && mode !== 'direct' && isGithubHost) {
    for (const m of BUILTIN_CHINA_MIRRORS) {
      push(wrapWithMirrorPrefix(m.prefix, cleanUrl), m.label);
    }
  }
  push(cleanUrl, 'GitHub 直连');
  return out;
}

export function parseLatestManifestJson(
  rawBody: string,
  expectedPlatform?: UpdatePlatform,
  options: { preferredArch?: DesktopMacArch; tvEdition?: boolean } = {},
): LatestManifestPayload | null {
  try {
    const data = JSON.parse(rawBody);
    if (!data || typeof data !== 'object') return null;
    const version = String(data.version ?? data.tag ?? '')
      .trim()
      .replace(/^v/i, '');
    if (!version || !/^\d+\.\d+\.\d+/.test(version)) return null;

    const declaredPlatform =
      data.platform === 'desktop' ||
      data.platform === 'android' ||
      data.platform === 'macos' ||
      data.platform === 'ios'
        ? (data.platform as UpdatePlatform)
        : undefined;

    if (expectedPlatform === 'macos') {
      if (declaredPlatform && declaredPlatform !== 'macos') return null;
      const isForbiddenMacExt = (s: string) => /\.(apk|exe|msi|ipa)(\?.*)?$/i.test(s);
      const parseSha = (raw: unknown): string | undefined => {
        const clean = String(raw || '').trim().toLowerCase();
        return /^[0-9a-f]{64}$/.test(clean) ? clean : undefined;
      };
      const variants: ManifestArchVariant[] = [];
      const armFile = String(data.arm64FileName || '').trim();
      const armUrl = String(data.arm64DownloadUrl || '').trim();
      if ((armFile || armUrl) && !isForbiddenMacExt(armFile) && !isForbiddenMacExt(armUrl)) {
        const resolvedArmFile = armFile || `MELUNE-v${version}-macOS-arm64.dmg`;
        variants.push({
          arch: 'arm64',
          label: 'Apple Silicon (M 芯片)',
          fileName: resolvedArmFile,
          sizeBytes: Number(data.arm64SizeBytes || 0) || 0,
          sha256: parseSha(data.arm64Sha256),
          downloadUrl: armUrl || `${APP_REPO_URL}/releases/download/macos-v${version}/${resolvedArmFile}`,
        });
      }
      const x64File = String(data.x64FileName || '').trim();
      const x64Url = String(data.x64DownloadUrl || '').trim();
      if ((x64File || x64Url) && !isForbiddenMacExt(x64File) && !isForbiddenMacExt(x64Url)) {
        const resolvedX64File = x64File || `MELUNE-v${version}-macOS-x64.dmg`;
        variants.push({
          arch: 'x64',
          label: 'Intel (x86_64)',
          fileName: resolvedX64File,
          sizeBytes: Number(data.x64SizeBytes || 0) || 0,
          sha256: parseSha(data.x64Sha256),
          downloadUrl: x64Url || `${APP_REPO_URL}/releases/download/macos-v${version}/${resolvedX64File}`,
        });
      }

      const preferredArch: DesktopMacArch = options.preferredArch === 'x64' ? 'x64' : 'arm64';
      const chosenVariant =
        variants.find((v) => v.arch === preferredArch) ||
        variants[0] ||
        null;

      const dmgFile = chosenVariant
        ? chosenVariant.fileName
        : String(data.installerFileName ?? data.fileName ?? '').trim();
      const dmgUrl = chosenVariant
        ? chosenVariant.downloadUrl
        : String(data.installerDownloadUrl ?? data.downloadUrl ?? data.githubDownloadUrl ?? '').trim();
      if (isForbiddenMacExt(dmgFile) || isForbiddenMacExt(dmgUrl)) {
        return null;
      }
      const resolvedFile = dmgFile || `MELUNE-v${version}-macOS-${preferredArch}.dmg`;
      const resolvedSha =
        chosenVariant?.sha256 || parseSha(data.installerSha256 ?? data.sha256);
      const resolvedSize =
        chosenVariant?.sizeBytes || Number(data.installerSizeBytes ?? data.sizeBytes ?? 0) || 0;

      return {
        version,
        tag: String(data.tag || `macos-v${version}`).trim(),
        platform: 'macos',
        channel: data.channel === 'beta' ? 'beta' : 'stable',
        prerelease: typeof data.prerelease === 'boolean' ? data.prerelease : isPrereleaseVersion(version),
        title: String(data.title || `MELUNE macOS v${version}`).trim(),
        releaseNotes: String(data.releaseNotes ?? data.notes ?? '').trim(),
        publishedAt: String(data.publishedAt || '').slice(0, 10),
        htmlUrl: String(data.htmlUrl || `${APP_RELEASES_URL}/tag/macos-v${version}`).trim(),
        apkFileName: resolvedFile,
        apkSizeBytes: resolvedSize,
        apkSha256: resolvedSha,
        githubDownloadUrl: String(
          dmgUrl || `${APP_REPO_URL}/releases/download/macos-v${version}/${resolvedFile}`,
        ).trim(),
        targetArch: chosenVariant?.arch || preferredArch,
        archVariants: variants.length ? variants : undefined,
      };
    }

    if (expectedPlatform === 'ios') {
      if (declaredPlatform && declaredPlatform !== 'ios') return null;
      const ipaFile = String(data.ipaFileName ?? data.fileName ?? data.apkFileName ?? '').trim();
      const ipaUrl = String(data.ipaDownloadUrl ?? data.downloadUrl ?? data.githubDownloadUrl ?? '').trim();
      if (/\.(apk|exe|msi|dmg)(\?.*)?$/i.test(ipaFile) || /\.(apk|exe|msi|dmg)(\?.*)?$/i.test(ipaUrl)) {
        return null;
      }
      const shaRaw = String(data.ipaSha256 ?? data.sha256 ?? '').trim().toLowerCase();
      const resolvedFile = ipaFile || `MELUNE-v${version}-iOS-Unsigned.ipa`;
      const rawSourceUrl = String(data.altstoreSourceUrl || '').trim();
      return {
        version,
        tag: String(data.tag || `ios-v${version}`).trim(),
        platform: 'ios',
        channel: data.channel === 'beta' ? 'beta' : 'stable',
        prerelease: typeof data.prerelease === 'boolean' ? data.prerelease : isPrereleaseVersion(version),
        title: String(data.title || `MELUNE iOS v${version}`).trim(),
        releaseNotes: String(data.releaseNotes ?? data.notes ?? '').trim(),
        publishedAt: String(data.publishedAt || '').slice(0, 10),
        htmlUrl: String(data.htmlUrl || `${APP_RELEASES_URL}/tag/ios-v${version}`).trim(),
        apkFileName: resolvedFile,
        apkSizeBytes: Number(data.ipaSizeBytes ?? data.sizeBytes ?? 0) || 0,
        apkSha256: /^[0-9a-f]{64}$/.test(shaRaw) ? shaRaw : undefined,
        githubDownloadUrl: String(
          ipaUrl || `${APP_REPO_URL}/releases/download/ios-v${version}/${resolvedFile}`,
        ).trim(),
        altstoreSourceUrl: /^https:\/\//i.test(rawSourceUrl) ? rawSourceUrl : DEFAULT_IOS_ALTSTORE_SOURCE_URL,
      };
    }

    if (expectedPlatform === 'desktop') {
      if (declaredPlatform && declaredPlatform !== 'desktop') return null;
      const desktopFile = String(
        data.installerFileName ?? data.desktopFileName ?? data.fileName ?? data.apkFileName ?? '',
      ).trim();
      const desktopUrl = String(
        data.installerDownloadUrl ?? data.downloadUrl ?? data.githubDownloadUrl ?? '',
      ).trim();
      // Reject Android APK / macOS DMG / iOS IPA payloads from ever entering the Windows desktop channel
      if (/\.(apk|dmg|pkg|ipa)(\?.*)?$/i.test(desktopFile) || /\.(apk|dmg|pkg|ipa)(\?.*)?$/i.test(desktopUrl)) {
        return null;
      }
      const isDesktopArtifact =
        declaredPlatform === 'desktop' ||
        /\.(exe|msi|zip|appimage)$/i.test(desktopFile) ||
        /\.(exe|msi|zip|appimage)(\?.*)?$/i.test(desktopUrl);
      if (!isDesktopArtifact) return null;

      const shaRaw = String(data.installerSha256 ?? data.sha256 ?? data.apkSha256 ?? '')
        .trim()
        .toLowerCase();
      const resolvedFile = desktopFile || `MELUNE-v${version}-x64-setup.exe`;
      return {
        version,
        tag: String(data.tag || `v${version}`).trim(),
        platform: 'desktop',
        channel: data.channel === 'beta' ? 'beta' : 'stable',
        prerelease: typeof data.prerelease === 'boolean' ? data.prerelease : isPrereleaseVersion(version),
        title: String(data.title || `MELUNE Desktop v${version}`).trim(),
        releaseNotes: String(data.releaseNotes ?? data.notes ?? '').trim(),
        publishedAt: String(data.publishedAt || '').slice(0, 10),
        htmlUrl: String(data.htmlUrl || `${APP_RELEASES_URL}/tag/v${version}`).trim(),
        apkFileName: resolvedFile,
        apkSizeBytes: Number(data.installerSizeBytes ?? data.sizeBytes ?? data.apkSizeBytes ?? 0) || 0,
        apkSha256: /^[0-9a-f]{64}$/.test(shaRaw) ? shaRaw : undefined,
        githubDownloadUrl: String(
          desktopUrl || `${APP_REPO_URL}/releases/download/v${version}/${resolvedFile}`,
        ).trim(),
      };
    }

    const isTv = Boolean(options.tvEdition);
    const tvFile = isTv ? String(data.tvApkFileName || '').trim() : '';
    const tvUrl = isTv ? String(data.tvGithubDownloadUrl || data.tvDownloadUrl || '').trim() : '';
    const tvShaRaw = isTv ? String(data.tvApkSha256 || '').trim().toLowerCase() : '';
    const shaRaw = (isTv && /^[0-9a-f]{64}$/.test(tvShaRaw)
      ? tvShaRaw
      : String(data.apkSha256 ?? data.sha256 ?? '').trim().toLowerCase());
    const resolvedAndroidFile =
      tvFile || String(data.apkFileName || (isTv ? `MELUNE-v${version}-TV.apk` : `MELUNE-v${version}-release.apk`)).trim();
    return {
      version,
      tag: String(data.tag || `v${version}`).trim(),
      platform: declaredPlatform || 'android',
      channel: data.channel === 'beta' ? 'beta' : 'stable',
      prerelease: typeof data.prerelease === 'boolean' ? data.prerelease : isPrereleaseVersion(version),
      title: String(data.title || `MELUNE v${version}`).trim(),
      releaseNotes: String(data.releaseNotes ?? data.notes ?? '').trim(),
      publishedAt: String(data.publishedAt || '').slice(0, 10),
      htmlUrl: String(data.htmlUrl || `${APP_RELEASES_URL}/tag/v${version}`).trim(),
      apkFileName: resolvedAndroidFile,
      apkSizeBytes: Number((isTv && data.tvApkSizeBytes) || data.apkSizeBytes || 0) || 0,
      apkSha256: /^[0-9a-f]{64}$/.test(shaRaw) ? shaRaw : undefined,
      githubDownloadUrl: String(
        tvUrl ||
          data.githubDownloadUrl ||
          `${APP_REPO_URL}/releases/download/v${version}/${resolvedAndroidFile}`,
      ).trim(),
    };
  } catch {
    return null;
  }
}

export function formatBytes(bytes: number): string {
  if (!bytes || bytes <= 0) return '';
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export async function getCurrentAppVersion(): Promise<string> {
  try {
    const flags = await echoSystem.getLaunchFlags();
    if (flags?.versionName) return flags.versionName;
  } catch {
    // ignore
  }
  return FALLBACK_APP_VERSION;
}

export function shouldPromptAutoUpdate(
  info: Pick<ReleaseUpdateInfo, 'hasUpdate' | 'latestVersion'> | null | undefined,
  skippedVersion = '',
): boolean {
  if (!info || !info.hasUpdate) return false;
  const latest = String(info.latestVersion || '').trim();
  const skipped = String(skippedVersion || '').trim();
  if (!latest) return false;
  return !skipped || skipped !== latest;
}

const UPDATE_RACE_BATCH_SIZE = 4;

/**
 * Bounded concurrent race over a small batch of endpoints (Chrome 61+ compatible, no Promise.any).
 * Resolves immediately on the first non-null result while safely absorbing failures/timeouts.
 */
async function raceEndpointBatch<T, R>(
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

export async function probeUpdateMirrorsLatency(
  options: { customMirror?: string; timeoutMs?: number } = {},
): Promise<UpdateMirrorProbeResult[]> {
  const timeoutMs = Math.max(800, Number(options.timeoutMs) || 4500);
  const targetRawUrl = UPDATES_RAW_BETA_MANIFEST_URL;
  const targets: Array<{ id: string; label: string; prefix: string; url: string }> = [];

  const customPrefix = normalizeMirrorPrefix(options.customMirror);
  if (customPrefix) {
    targets.push({
      id: 'custom',
      label: '自定义加速节点',
      prefix: customPrefix,
      url: wrapWithMirrorPrefix(customPrefix, targetRawUrl),
    });
  }

  for (const m of BUILTIN_CHINA_MIRRORS) {
    targets.push({
      id: m.id,
      label: m.label,
      prefix: m.prefix,
      url: wrapWithMirrorPrefix(m.prefix, targetRawUrl),
    });
  }

  targets.push({
    id: 'jsdelivr',
    label: 'CDN · jsDelivr',
    prefix: 'https://fastly.jsdelivr.net/',
    url: `https://fastly.jsdelivr.net/gh/${APP_REPO}@updates/beta.json`,
  });

  targets.push({
    id: 'github-raw',
    label: 'GitHub Raw 直连',
    prefix: 'https://raw.githubusercontent.com/',
    url: targetRawUrl,
  });

  const results = await Promise.all(
    targets.map(async (target): Promise<UpdateMirrorProbeResult> => {
      const t0 = Date.now();
      let timer: ReturnType<typeof setTimeout> | undefined;
      try {
        const res = await Promise.race([
          nativeHttpRequest({
            method: 'GET',
            url: target.url,
            headers: {
              Accept: 'application/json',
              'Cache-Control': 'no-cache',
            },
            connectTimeoutMs: timeoutMs,
            readTimeoutMs: timeoutMs,
          }),
          new Promise<never>((_, reject) => {
            timer = setTimeout(() => reject(new Error('probe timeout')), timeoutMs + 200);
          }),
        ]);
        const latencyMs = Math.max(1, Date.now() - t0);
        let ok = false;
        if (res.status >= 200 && res.status < 300 && res.body) {
          try {
            const parsed = JSON.parse(res.body);
            ok = Boolean(parsed && typeof parsed === 'object');
          } catch {
            ok = false;
          }
        }
        return {
          id: target.id,
          label: target.label,
          prefix: target.prefix,
          ok,
          latencyMs,
          status: res.status,
        };
      } catch {
        return {
          id: target.id,
          label: target.label,
          prefix: target.prefix,
          ok: false,
          latencyMs: Math.max(1, Date.now() - t0),
        };
      } finally {
        if (timer !== undefined) clearTimeout(timer);
      }
    }),
  );

  results.sort((a, b) => {
    if (a.ok !== b.ok) return a.ok ? -1 : 1;
    return a.latencyMs - b.latencyMs;
  });

  return results;
}

export async function checkForAppUpdate(
  options: {
    silent?: boolean;
    currentVersion?: string;
    mirrorMode?: UpdateMirrorMode;
    customMirror?: string;
    channel?: UpdateChannel;
    platform?: UpdatePlatform;
    preferredArch?: DesktopMacArch;
  } = {},
): Promise<ReleaseUpdateInfo | null> {
  const currentVersion = options.currentVersion || (await getCurrentAppVersion());
  const mirrorMode = options.mirrorMode || 'auto';
  const customMirror = options.customMirror || '';
  const channel: UpdateChannel = options.channel === 'beta' ? 'beta' : 'stable';
  let platform: UpdatePlatform = resolveUpdatePlatform(options.platform);
  const launchFlags = await echoSystem.getLaunchFlags().catch(() => null);
  const isTvEdition = platform === 'android' && launchFlags?.edition === 'tv';
  if (!options.platform && isDesktopRuntime() && platform === 'desktop') {
    if (String(launchFlags?.os || '').toLowerCase() === 'macos') {
      platform = 'macos';
    }
  }
  const macHostInfo = platform === 'macos' ? await detectDesktopMacHostArch() : null;
  const preferredMacArch: DesktopMacArch | undefined =
    platform === 'macos' ? options.preferredArch || macHostInfo?.nativeArch || 'arm64' : undefined;

  const endpoints = buildManifestCandidateUrls(mirrorMode, customMirror, channel, platform);
  let resolvedInfo: ReleaseUpdateInfo | null = null;
  let lastStatus = 0;

  const userAgent =
    platform === 'macos'
      ? `MELUNE-macOS/${currentVersion}`
      : platform === 'ios'
        ? `MELUNE-iOS/${currentVersion}`
        : platform === 'desktop'
          ? `MELUNE-Desktop/${currentVersion}`
          : `MELUNE-Android/${currentVersion}`;

  const evaluateEndpoint = async (
    ep: { url: string; label: string; kind: 'manifest' | 'github-api' | 'github-releases-list' },
  ): Promise<ReleaseUpdateInfo | null> => {
    try {
      const res = await nativeHttpRequest({
        method: 'GET',
        url: ep.url,
        headers: {
          Accept: ep.kind === 'manifest' ? 'application/json' : 'application/vnd.github+json',
          'User-Agent': userAgent,
          'Cache-Control': 'no-cache',
        },
        connectTimeoutMs: 4500,
        readTimeoutMs: 6000,
      });

      if (res.status > 0) {
        lastStatus = res.status;
      }
      if (res.status < 200 || res.status >= 300 || !res.body) {
        return null;
      }

      if (ep.kind === 'manifest') {
        const manifest = parseLatestManifestJson(res.body, platform, {
          preferredArch: preferredMacArch,
          tvEdition: isTvEdition,
        });
        if (!manifest) return null;
        const latestVersion = manifest.version;
        const hasUpdate = compareSemver(latestVersion, currentVersion) > 0;
        const rawDownloadUrl = manifest.githubDownloadUrl || '';
        const downloadCandidates = buildApkDownloadCandidates(rawDownloadUrl, mirrorMode, customMirror, {
          apkSha256: manifest.apkSha256,
          requireSha256ForMirrors: true,
        });
        const archVariants: ReleaseArchVariant[] | undefined = manifest.archVariants?.map((variant) => ({
          ...variant,
          downloadCandidates: buildApkDownloadCandidates(variant.downloadUrl, mirrorMode, customMirror, {
            apkSha256: variant.sha256,
            requireSha256ForMirrors: true,
          }),
        }));
        const isPre = Boolean(manifest.prerelease || isPrereleaseVersion(latestVersion));
        const fallbackTitle =
          platform === 'macos'
            ? `MELUNE macOS v${latestVersion}`
            : platform === 'ios'
              ? `MELUNE iOS v${latestVersion}`
              : platform === 'desktop'
                ? `MELUNE Desktop v${latestVersion}`
                : `MELUNE v${latestVersion}`;
        const fallbackFileName =
          platform === 'macos'
            ? `MELUNE-v${latestVersion}-macOS-${manifest.targetArch || preferredMacArch || 'arm64'}.dmg`
            : platform === 'ios'
              ? `MELUNE-v${latestVersion}-iOS-Unsigned.ipa`
              : platform === 'desktop'
                ? `MELUNE-v${latestVersion}-x64-setup.exe`
                : `MELUNE-v${latestVersion}-release.apk`;
        return {
          latestVersion,
          currentVersion,
          hasUpdate,
          channel,
          platform,
          isPrerelease: isPre,
          title: manifest.title || fallbackTitle,
          releaseNotes: manifest.releaseNotes || '包含常规体验优化与问题修复。',
          publishedAt: manifest.publishedAt || '',
          htmlUrl: manifest.htmlUrl || APP_RELEASES_URL,
          apkUrl: downloadCandidates[0]?.url || rawDownloadUrl,
          apkFileName: manifest.apkFileName || fallbackFileName,
          apkSizeBytes: manifest.apkSizeBytes || 0,
          apkSha256: manifest.apkSha256,
          downloadCandidates,
          checkedVia: ep.label,
          targetArch: manifest.targetArch,
          detectedNativeArch: macHostInfo?.nativeArch,
          isRosetta: macHostInfo?.isRosetta,
          archVariants,
          altstoreSourceUrl:
            manifest.altstoreSourceUrl || (platform === 'ios' ? DEFAULT_IOS_ALTSTORE_SOURCE_URL : undefined),
        };
      } else if (platform === 'android') {
        const parsed = JSON.parse(res.body);
        const data =
          ep.kind === 'github-releases-list' && Array.isArray(parsed)
            ? parsed
                .filter((item: any) => item && !item.draft && String(item.tag_name || '').trim())
                .sort((a: any, b: any) =>
                  compareSemver(String(b.tag_name || ''), String(a.tag_name || '')),
                )[0]
            : parsed;
        if (!data || typeof data !== 'object') return null;
        const tagName = String(data?.tag_name || data?.name || currentVersion).trim();
        const latestVersion = tagName.replace(/^v/i, '');
        const hasUpdate = compareSemver(latestVersion, currentVersion) > 0;
        const apk = pickReleaseApkAsset(data?.assets || [], { tvEdition: isTvEdition });
        const rawApkUrl = apk?.url || '';
        const downloadCandidates = buildApkDownloadCandidates(rawApkUrl, mirrorMode, customMirror, {
          apkSha256: apk?.sha256,
          requireSha256ForMirrors: true,
        });
        const isPre = Boolean(data?.prerelease || isPrereleaseVersion(latestVersion));
        return {
          latestVersion,
          currentVersion,
          hasUpdate,
          channel,
          platform: 'android',
          isPrerelease: isPre,
          title: String(data?.name || `MELUNE v${latestVersion}`),
          releaseNotes: String(data?.body || '包含常规体验优化与问题修复。').trim(),
          publishedAt: String(data?.published_at || '').slice(0, 10),
          htmlUrl: String(data?.html_url || APP_RELEASES_URL),
          apkUrl: downloadCandidates[0]?.url || rawApkUrl,
          apkFileName: apk?.fileName || `MELUNE-v${latestVersion}-release.apk`,
          apkSizeBytes: apk?.sizeBytes || 0,
          apkSha256: apk?.sha256,
          downloadCandidates,
          checkedVia: ep.label,
        };
      }
    } catch {
      // Automatically fail over to next Mainland mirror / CDN / direct endpoint
    }
    return null;
  };

  // Keep primary channel manifests ahead of fallback endpoints so beta channel never races against stable fallback
  const primaryEndpoints = endpoints.filter((ep) => ep.kind === 'manifest' && !ep.label.includes('稳定兜底'));
  const betaListEndpoints = endpoints.filter((ep) => ep.kind === 'github-releases-list');
  const fallbackEndpoints = endpoints.filter(
    (ep) => !primaryEndpoints.includes(ep) && !betaListEndpoints.includes(ep),
  );
  const tiers = [primaryEndpoints, betaListEndpoints, fallbackEndpoints].filter((tier) => tier.length > 0);

  for (const tier of tiers) {
    for (let i = 0; i < tier.length; i += UPDATE_RACE_BATCH_SIZE) {
      const batch = tier.slice(i, i + UPDATE_RACE_BATCH_SIZE);
      const hit = await raceEndpointBatch(batch, evaluateEndpoint);
      if (hit) {
        resolvedInfo = hit;
        break;
      }
    }
    if (resolvedInfo) break;
  }

  if (!resolvedInfo) {
    // Non-Android channels (Windows Desktop, macOS, iOS) are physically isolated from Android APK releases:
    // if their dedicated manifest is not published yet, stay gracefully up-to-date and guide stable users to Beta.
    if (platform === 'desktop' || platform === 'macos' || platform === 'ios') {
      await echoSystem.kvSetJson(LAST_CHECK_KEY, Date.now()).catch(() => {});
      if (options.silent) return null;
      const label = platform === 'macos' ? 'macOS' : platform === 'ios' ? 'iOS' : 'Windows Desktop';
      const channelEmptyNotice =
        channel === 'stable'
          ? `${label} 暂未发布正式版，可在更新通道切换为「测试版 (Beta)」获取最新更新`
          : undefined;
      return {
        latestVersion: currentVersion,
        currentVersion,
        hasUpdate: false,
        channel,
        platform,
        isPrerelease: isPrereleaseVersion(currentVersion),
        title: `MELUNE ${label} v${currentVersion}`,
        releaseNotes:
          channelEmptyNotice || `当前为最新本地 ${label} 版本，更新通道已与其他平台物理隔离。`,
        publishedAt: '',
        htmlUrl: APP_RELEASES_URL,
        apkUrl: '',
        apkFileName: '',
        apkSizeBytes: 0,
        downloadCandidates: [],
        checkedVia: `${label} 独立更新通道`,
        detectedNativeArch: macHostInfo?.nativeArch,
        isRosetta: macHostInfo?.isRosetta,
        channelEmptyNotice,
      };
    }

    throw new Error(
      lastStatus > 0
        ? `全部更新节点暂不可达（HTTP ${lastStatus}），请稍后重试或配置自定义镜像`
        : '网络连接超时，请在「偏好设置 → 更新线路」配置自定义镜像或稍后重试',
    );
  }

  await echoSystem.kvSetJson(LAST_CHECK_KEY, Date.now());

  if (options.silent) {
    const skipped = await echoSystem.kvGetJson<string>(SKIPPED_VERSION_KEY, '');
    if (!shouldPromptAutoUpdate(resolvedInfo, skipped)) return null;
  }

  return resolvedInfo;
}

export async function skipUpdateVersion(version: string): Promise<void> {
  await echoSystem.kvSetJson(SKIPPED_VERSION_KEY, version);
}

export async function clearSkippedUpdateVersion(): Promise<void> {
  await echoSystem.kvDelete(SKIPPED_VERSION_KEY);
}
