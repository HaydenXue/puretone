import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  parseLocalPluginImportJson,
  serializePluginBundleJson,
  serializePluginPackJson,
} from '../src/services/plugins/registryClient';
import { MELUNE_EXT_PROTOCOL, type MelunePluginManifest } from '../src/services/plugins/types';
import { DESKTOP_VOLUME_STORAGE_KEY, useDesktopStore } from '../src/desktop/desktopState';
import { FALLBACK_APP_VERSION } from '../src/services/update/updateService';

const ROOT = process.cwd();
const readText = (rel: string) => fs.readFileSync(path.resolve(ROOT, rel), 'utf8');

function createMemoryStorage() {
  const map = new Map<string, string>();
  return {
    get length() {
      return map.size;
    },
    clear: () => map.clear(),
    getItem: (key: string) => (map.has(key) ? map.get(key)! : null),
    key: (index: number) => Array.from(map.keys())[index] ?? null,
    removeItem: (key: string) => {
      map.delete(key);
    },
    setItem: (key: string, value: string) => {
      map.set(key, String(value));
    },
  };
}

function makeSampleManifest(id: string, name: string): MelunePluginManifest {
  return {
    protocol: MELUNE_EXT_PROTOCOL,
    id,
    name,
    version: '1.0.0',
    author: 'Hayden Xue',
    description: 'Sample compliant plugin',
    sha256: '0'.repeat(64),
    permissions: ['storage', 'ui.panel'],
  };
}

function assertValidSfc(rel: string) {
  const src = readText(rel);
  const parsed = parseSfc(src, { filename: rel });
  expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
  if (parsed.descriptor.template) {
    const compiled = compileTemplate({
      source: parsed.descriptor.template.content,
      filename: rel,
      id: `v286b3-${rel.replace(/[^a-z0-9]/gi, '_')}`,
    });
    expect(compiled.errors, `${rel} template compile errors`).toEqual([]);
  }
  expect(src, `${rel} must not use v-html`).not.toContain('v-html');
  expect(src, `${rel} must not use :global(.dark)`).not.toContain(':global(.dark)');
  expect(src, `${rel} must not use color-mix(`).not.toContain('color-mix(');
  expect(src, `${rel} must not use oklch(`).not.toContain('oklch(');
}

describe('MELUNE v2.8.6-beta.3 — Compliance Delisting, Offline Plugin Export/Pack & Desktop Volume Persistence (#52)', () => {
  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('1. Roundtrips single (.melune-ext.json) and batch (.melune-pack.json) plugin bundles with strict SHA-256 tamper guard', () => {
    const codeA = 'module.exports = { activate() { return true; } };\n';
    const codeB = 'module.exports = { activate() { return 42; } };\n';
    const manifestA = makeSampleManifest('test-sample-a', '示例甲');
    const manifestB = makeSampleManifest('test-sample-b', '示例乙');

    // Single bundle roundtrip
    const singleJson = serializePluginBundleJson({ manifest: manifestA, code: codeA });
    const parsedSingle = parseLocalPluginImportJson(singleJson);
    expect(parsedSingle.isPack).toBe(false);
    expect(parsedSingle.bundles).toHaveLength(1);
    expect(parsedSingle.bundles[0].manifest.id).toBe('test-sample-a');
    expect(parsedSingle.bundles[0].code).toBe(codeA);
    expect(parsedSingle.bundles[0].sha256).toHaveLength(64);

    // Tampered code must be rejected by SHA-256 verification
    const tampered = JSON.parse(singleJson);
    tampered.code = `${codeA}// tampered`;
    expect(() => parseLocalPluginImportJson(JSON.stringify(tampered))).toThrow(/SHA-256/);

    // Batch pack roundtrip
    const packJson = serializePluginPackJson([
      { manifest: manifestA, code: codeA },
      { manifest: manifestB, code: codeB },
    ]);
    const parsedPack = parseLocalPluginImportJson(packJson);
    expect(parsedPack.isPack).toBe(true);
    expect(parsedPack.bundles).toHaveLength(2);
    expect(parsedPack.bundles.map((b) => b.manifest.id)).toEqual(['test-sample-a', 'test-sample-b']);
  });

  it('2. Persists Desktop volume & mute state cleanly across restarts (Issue #52)', () => {
    const storage = createMemoryStorage();
    vi.stubGlobal('localStorage', storage);

    setActivePinia(createPinia());
    const desktop1 = useDesktopStore();
    expect(desktop1.volume).toBe(0.85);
    expect(desktop1.muted).toBe(false);

    desktop1.setVolume(0.32);
    expect(desktop1.volume).toBeCloseTo(0.32, 4);
    expect(storage.getItem(DESKTOP_VOLUME_STORAGE_KEY)).toContain('0.32');

    // Simulate full app restart with fresh Pinia store
    setActivePinia(createPinia());
    const desktop2 = useDesktopStore();
    expect(desktop2.volume).toBeCloseTo(0.32, 4);
    expect(desktop2.muted).toBe(false);

    // Toggle mute -> restart -> stays muted and restores 0.32 upon unmute
    desktop2.toggleMute();
    expect(desktop2.muted).toBe(true);
    expect(desktop2.volume).toBe(0);

    setActivePinia(createPinia());
    const desktop3 = useDesktopStore();
    expect(desktop3.muted).toBe(true);
    expect(desktop3.volume).toBe(0);
    desktop3.toggleMute();
    expect(desktop3.muted).toBe(false);
    expect(desktop3.volume).toBeCloseTo(0.32, 4);
  });

  it('3. Wires cross-platform plugin export UI & native file share/save bridges across Android, iOS & Desktop', () => {
    assertValidSfc('src/components/PluginDetailSheet.vue');
    assertValidSfc('src/components/PluginHubTab.vue');
    assertValidSfc('src/desktop/views/DesktopPluginsView.vue');
    assertValidSfc('src/components/SettingsTabPanel.vue');

    const detailSrc = readText('src/components/PluginDetailSheet.vue');
    expect(detailSrc).toContain('data-plugin-export-btn');
    expect(detailSrc).toContain('exportPluginBundle');

    const hubSrc = readText('src/components/PluginHubTab.vue');
    expect(hubSrc).toContain('data-mobile-export-all-plugins');
    expect(hubSrc).toContain('data-mobile-installed-backup-bar');
    expect(hubSrc).toContain('.melune-pack.json');

    const dtPluginsSrc = readText('src/desktop/views/DesktopPluginsView.vue');
    expect(dtPluginsSrc).toContain('data-desktop-export-plugin-btn');
    expect(dtPluginsSrc).toContain('data-desktop-export-all-plugins');
    expect(dtPluginsSrc).toContain('.melune-pack.json');

    const sysTs = readText('src/native/echoSystem.ts');
    expect(sysTs).toContain('saveOrShareTextFile');
    expect(sysTs).toContain('shareTextFile');

    const sysKt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(sysKt).toContain('fun shareTextFile(');

    const rustLib = readText('src-tauri/src/lib.rs');
    expect(rustLib).toContain('async fn echo_sys_save_text_file(');
  });

  it('4. Enforces clean compliant official plugin registries & scrubbed core/README copy', () => {
    const delistedIds = [
      'melune-daily-checkin',
      'melune-team-vip',
      'melune-song-download',
      'melune-smart-unblock',
      'melune-netease-cloud',
      'melune-qq-music',
      'melune-qishui-music',
    ];

    const siblingPluginsDir = path.resolve(ROOT, '../melune-plugins');
    if (fs.existsSync(siblingPluginsDir)) {
      const mobileReg = JSON.parse(fs.readFileSync(path.join(siblingPluginsDir, 'melune-registry.json'), 'utf8'));
      const desktopReg = JSON.parse(fs.readFileSync(path.join(siblingPluginsDir, 'melune-desktop-registry.json'), 'utf8'));
      const mobileIds = (mobileReg.plugins || []).map((p: any) => p.id);
      const desktopIds = (desktopReg.plugins || []).map((p: any) => p.id);

      expect(mobileIds).toHaveLength(7);
      expect(desktopIds).toHaveLength(3);
      for (const banned of delistedIds) {
        expect(mobileIds).not.toContain(banned);
        expect(desktopIds).not.toContain(banned);
        expect(fs.existsSync(path.join(siblingPluginsDir, 'plugins', banned))).toBe(false);
      }
      expect(fs.existsSync(path.join(siblingPluginsDir, 'team-pool-worker'))).toBe(false);
    }

    // Verify private local backups remain valid & importable if present on local dev machine
    const privateBackupPack = path.resolve(ROOT, '../private-plugin-backups/melune-delisted-7-backup.melune-pack.json');
    if (fs.existsSync(privateBackupPack)) {
      const parsed = parseLocalPluginImportJson(fs.readFileSync(privateBackupPack, 'utf8'));
      expect(parsed.isPack).toBe(true);
      expect(parsed.bundles).toHaveLength(7);
    }

    // Core & README copy scrubbed cleanly
    const kugouEngine = readText('src/services/kugou/kugouEngine.ts');
    expect(kugouEngine).not.toContain("'每日签到领 VIP'");
    expect(kugouEngine).not.toContain("'自动组队活动'");

    const settingsTab = readText('src/components/SettingsTabPanel.vue');
    expect(settingsTab).not.toContain('melune-netease-cloud');
    expect(settingsTab).not.toContain('melune-qq-music');
    expect(settingsTab).not.toContain('melune-qishui-music');
    expect(settingsTab).not.toContain('melune-smart-unblock');

    for (const readmeRel of ['README.md', 'README.en.md', 'README.zh-TW.md']) {
      const md = readText(readmeRel);
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('音源解灰');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('每日签到');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('每日簽到');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('自动组队');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('自動組隊');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('歌曲下载');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('歌曲下載');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('Smart Unblock');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('Daily Check-in');
      expect(md, `${readmeRel} must not advertise delisted plugins`).not.toContain('UnblockNeteaseMusic');
    }
  });

  it('5. Aligns all 4-platform version metadata & changelogs to 2.8.6-beta.3 (versionCode 87)', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.8.6-beta.3');
    const pkg = JSON.parse(readText('package.json'));
    const tauriConf = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargoToml = readText('src-tauri/Cargo.toml');
    const gradle = readText('android/app/build.gradle');
    const iosPbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const clMobile = readText('CHANGELOG.md');
    const clDesktop = readText('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.8.6-beta.3');
    expect(tauriConf.version).toBe('2.8.6-beta.3');
    expect(cargoToml).toContain('version = "2.8.6-beta.3"');
    expect(gradle).toContain('versionCode 87');
    expect(gradle).toContain('versionName "2.8.6-beta.3"');
    expect(iosPbx).toContain('CURRENT_PROJECT_VERSION = 87;');
    expect(iosPbx).toContain('MARKETING_VERSION = 2.8.6-beta.3;');
    expect(clMobile).toContain('## v2.8.6-beta.3');
    expect(clDesktop).toContain('## desktop-v2.8.6-beta.3');
  });
});
