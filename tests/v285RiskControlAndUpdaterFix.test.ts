import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { useAccountsStore, VERIFICATION_CANCEL_COOLDOWN_MS } from '@/stores/accounts';
import { resolveDefaultUpdateChannelForVersion, useSettingsStore } from '@/stores/settings';
import { resolveKugouRouteSourceLabel } from '@/services/kugou/kugouEngine';
import {
  DEFAULT_IOS_ALTSTORE_SOURCE_URL,
  detectDesktopMacHostArch,
  normalizeDesktopMacArch,
  parseLatestManifestJson,
} from '@/services/update/updateService';
import { echoSystem } from '@/native/echoSystem';

const readText = (relPath: string) => fs.readFileSync(path.resolve(process.cwd(), relPath), 'utf8');

describe('v2.8.5 Risk-Control Verification & Cross-Platform Updater Integrity', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
  });

  it('keeps plugin KuGou routes silent (skipVerification: true) and preserves headers on structured errors', () => {
    const runtimeSrc = readText('src/services/plugins/pluginRuntime.ts');
    expect(runtimeSrc).toContain('skipVerification: true');
    expect(runtimeSrc).not.toContain('skipVerification: false');
    expect(runtimeSrc).toContain('structuredHeaders');

    expect(resolveKugouRouteSourceLabel('/team/my')).toBe('自动组队活动');
    expect(resolveKugouRouteSourceLabel('/youth/day/vip')).toBe('每日签到领 VIP');
    expect(resolveKugouRouteSourceLabel('/login/qr/check')).toBe('账号登录验证');
    expect(resolveKugouRouteSourceLabel('/user/detail')).toBe('账号资料与权益');
    expect(resolveKugouRouteSourceLabel('/song/url')).toBe('歌曲音频播放');

    const modalSrc = readText('src/components/VerificationModal.vue');
    expect(modalSrc).toContain('data-verification-source');
    expect(modalSrc).toContain('accounts.pendingChallenge.sourceLabel');
  });

  it('deduplicates concurrent verification challenges and enforces 60s cancel cooldown in accounts store', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-17T12:00:00Z'));

    const accounts = useAccountsStore();
    const p1 = accounts.requestVerification({
      eventId: 'bj_tx_event_1',
      route: '/user/detail',
      sourceLabel: '账号资料与权益',
    });
    const p2 = accounts.requestVerification({
      eventId: 'bj_tx_event_2',
      route: '/user/vip/detail',
      sourceLabel: '账号资料与权益',
    });

    // Single-flight dedup: first challenge stays active and second awaits the same modal promise
    expect(accounts.pendingChallenge?.eventId).toBe('bj_tx_event_1');
    accounts.resolveVerification(false);
    expect(await Promise.all([p1, p2])).toEqual([false, false]);
    expect(accounts.pendingChallenge).toBeNull();

    // Immediately re-triggering during 60s cooldown resolves false silently without opening modal
    const suppressed = await accounts.requestVerification({
      eventId: 'bj_tx_event_3',
      route: '/user/detail',
      sourceLabel: '账号资料与权益',
    });
    expect(suppressed).toBe(false);
    expect(accounts.pendingChallenge).toBeNull();

    // After 60s cooldown expires, modal can open again and retry clears cooldown
    vi.advanceTimersByTime(VERIFICATION_CANCEL_COOLDOWN_MS + 100);
    const p3 = accounts.requestVerification({
      eventId: 'bj_tx_event_4',
      route: '/login/cellphone',
      sourceLabel: '账号登录验证',
    });
    expect(accounts.pendingChallenge?.eventId).toBe('bj_tx_event_4');
    accounts.resolveVerification(true);
    expect(await p3).toBe(true);
  });

  it('eliminates hardcoded Windows platform in DesktopSettingsView and separates macOS arm64 vs x64 cleanly', async () => {
    const settingsViewSrc = readText('src/desktop/views/DesktopSettingsView.vue');
    expect(settingsViewSrc).toContain('platform: resolveUpdatePlatform()');
    expect(settingsViewSrc).not.toContain("platform: 'desktop'");

    const macManifest = JSON.stringify({
      version: '2.8.5-beta.3',
      tag: 'macos-v2.8.5-beta.3',
      platform: 'macos',
      channel: 'beta',
      prerelease: true,
      arm64FileName: 'MELUNE-v2.8.5-beta.3-macOS-arm64.dmg',
      arm64SizeBytes: 6900000,
      arm64Sha256: 'a'.repeat(64),
      arm64DownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/macos-v2.8.5-beta.3/MELUNE-v2.8.5-beta.3-macOS-arm64.dmg',
      x64FileName: 'MELUNE-v2.8.5-beta.3-macOS-x64.dmg',
      x64SizeBytes: 7500000,
      x64Sha256: 'b'.repeat(64),
      x64DownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/macos-v2.8.5-beta.3/MELUNE-v2.8.5-beta.3-macOS-x64.dmg',
    });

    const parsedArm = parseLatestManifestJson(macManifest, 'macos', { preferredArch: 'arm64' });
    expect(parsedArm?.targetArch).toBe('arm64');
    expect(parsedArm?.apkFileName).toBe('MELUNE-v2.8.5-beta.3-macOS-arm64.dmg');
    expect(parsedArm?.apkSha256).toBe('a'.repeat(64));
    expect(parsedArm?.archVariants?.map((v) => v.arch)).toEqual(['arm64', 'x64']);

    const parsedX64 = parseLatestManifestJson(macManifest, 'macos', { preferredArch: 'x64' });
    expect(parsedX64?.targetArch).toBe('x64');
    expect(parsedX64?.apkFileName).toBe('MELUNE-v2.8.5-beta.3-macOS-x64.dmg');
    expect(parsedX64?.apkSha256).toBe('b'.repeat(64));
    expect(parsedX64?.archVariants?.map((v) => v.arch)).toEqual(['arm64', 'x64']);

    // Cross-platform rejection: macOS rejects .exe, Windows desktop rejects .dmg
    expect(
      parseLatestManifestJson(
        JSON.stringify({
          version: '2.8.5',
          platform: 'macos',
          installerFileName: 'MELUNE-v2.8.5-x64-setup.exe',
          installerDownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/v2.8.5/MELUNE-v2.8.5-x64-setup.exe',
        }),
        'macos',
      ),
    ).toBeNull();
    expect(
      parseLatestManifestJson(
        JSON.stringify({
          version: '2.8.5',
          platform: 'desktop',
          installerFileName: 'MELUNE-v2.8.5-macOS-arm64.dmg',
          installerDownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/v2.8.5/MELUNE-v2.8.5-macOS-arm64.dmg',
        }),
        'desktop',
      ),
    ).toBeNull();

    // Native Rust arch & Rosetta 2 auto-correction
    expect(normalizeDesktopMacArch('aarch64')).toBe('arm64');
    expect(normalizeDesktopMacArch('x86_64')).toBe('x64');

    vi.spyOn(echoSystem, 'getLaunchFlags').mockResolvedValueOnce({
      openNowPlaying: false,
      versionName: '2.8.5-beta.2',
      versionCode: 83,
      os: 'macos',
      arch: 'x64',
      nativeArch: 'arm64',
      isRosetta: true,
    });
    const rosettaHost = await detectDesktopMacHostArch();
    expect(rosettaHost).toEqual({ nativeArch: 'arm64', binaryArch: 'x64', isRosetta: true });

    vi.spyOn(echoSystem, 'getLaunchFlags').mockResolvedValueOnce({
      openNowPlaying: false,
      versionName: '2.8.5-beta.2',
      versionCode: 83,
      os: 'macos',
      arch: 'x64',
      nativeArch: 'x64',
      isRosetta: false,
    });
    const intelHost = await detectDesktopMacHostArch();
    expect(intelHost).toEqual({ nativeArch: 'x64', binaryArch: 'x64', isRosetta: false });

    const desktopModalSrc = readText('src/desktop/components/DesktopUpdateModal.vue');
    expect(desktopModalSrc).toContain('data-macos-arch-badge');
    expect(desktopModalSrc).toContain('data-macos-arch-switcher');
    expect(desktopModalSrc).toContain('发现弥音 macOS 新版本');
    expect(desktopModalSrc).toContain('打开并挂载镜像 (.dmg)');
  });

  it('auto-defaults prerelease builds to Beta channel on hydrate unless explicitly overridden, and fixes iOS UpdateModal & workflow', async () => {
    expect(resolveDefaultUpdateChannelForVersion('2.8.5-beta.2')).toBe('beta');
    expect(resolveDefaultUpdateChannelForVersion('2.8.5-rc.1')).toBe('beta');
    expect(resolveDefaultUpdateChannelForVersion('2.8.5')).toBe('stable');

    // Case 1: prerelease app with previously auto-persisted updateChannel='stable' (updateChannelExplicit missing) -> aligns to 'beta'
    vi.spyOn(echoSystem, 'kvGetJson').mockResolvedValueOnce({ updateChannel: 'stable' } as any);
    vi.spyOn(echoSystem, 'getLaunchFlags').mockResolvedValueOnce({
      openNowPlaying: false,
      versionName: '2.8.5-beta.2',
      versionCode: 83,
    });
    const settings1 = useSettingsStore();
    await settings1.hydrate();
    expect(settings1.updateChannel).toBe('beta');

    // Case 2: prerelease app where user EXPLICITLY selected 'stable' -> respected
    setActivePinia(createPinia());
    vi.spyOn(echoSystem, 'kvGetJson').mockResolvedValueOnce({
      updateChannel: 'stable',
      updateChannelExplicit: true,
    } as any);
    vi.spyOn(echoSystem, 'getLaunchFlags').mockResolvedValueOnce({
      openNowPlaying: false,
      versionName: '2.8.5-beta.2',
      versionCode: 83,
    });
    const settings2 = useSettingsStore();
    await settings2.hydrate();
    expect(settings2.updateChannel).toBe('stable');

    // iOS UpdateModal deduplicates browser button with SideStore/AltStore source copy
    const mobileModalSrc = readText('src/components/UpdateModal.vue');
    expect(mobileModalSrc).toContain('data-ios-copy-altstore-source-btn');
    expect(mobileModalSrc).toContain('DEFAULT_IOS_ALTSTORE_SOURCE_URL');

    const parsedIos = parseLatestManifestJson(
      JSON.stringify({
        version: '2.8.5-beta.2',
        platform: 'ios',
        channel: 'beta',
        ipaFileName: 'MELUNE-v2.8.5-beta.2-iOS-Unsigned.ipa',
        ipaDownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/ios-v2.8.5-beta.2/MELUNE-v2.8.5-beta.2-iOS-Unsigned.ipa',
      }),
      'ios',
    );
    expect(parsedIos?.altstoreSourceUrl).toBe(DEFAULT_IOS_ALTSTORE_SOURCE_URL);

    // ios-build.yml escapes backticks inside <<EOF release notes so Bash never swallows .ipa / Space / Aa
    const iosWorkflowSrc = readText('.github/workflows/ios-build.yml');
    expect(iosWorkflowSrc).toContain('单一通用 \\`.ipa\\`');
    expect(iosWorkflowSrc).toContain('\\`Space\\`');
    expect(iosWorkflowSrc).toContain('\\`Aa\\`');
  });
});
