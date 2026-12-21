import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import { describe, expect, it } from 'vitest';
import {
  isSupportedPluginBundleFileName,
  MELUNE_PLUGIN_FILE_EXT,
  parseLocalPluginImportJson,
  serializePluginBundleJson,
  serializePluginPackJson,
} from '../src/services/plugins/registryClient';
import { MELUNE_EXT_PROTOCOL, type MelunePluginManifest } from '../src/services/plugins/types';
import { usePluginsStore } from '../src/stores/plugins';
import { FALLBACK_APP_VERSION } from '../src/services/update/updateService';

const ROOT = process.cwd();
const readText = (rel: string) => fs.readFileSync(path.resolve(ROOT, rel), 'utf8');

function makeManifestWithGithubLinks(id: string, name: string): MelunePluginManifest {
  return {
    protocol: MELUNE_EXT_PROTOCOL,
    id,
    name,
    version: '1.2.0',
    author: 'Hayden Xue (@HaydenXue)',
    description: 'Offline bundle test plugin',
    sha256: '0'.repeat(64),
    downloadUrl: `https://raw.githubusercontent.com/HaydenXue/melune-plugins/main/plugins/${id}/index.js`,
    homepage: `https://github.com/HaydenXue/melune-plugins/tree/main/plugins/${id}`,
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
      id: `v286b4-${rel.replace(/[^a-z0-9]/gi, '_')}`,
    });
    expect(compiled.errors, `${rel} template compile errors`).toEqual([]);
  }
  expect(src, `${rel} must not use v-html`).not.toContain('v-html');
  expect(src, `${rel} must not use :global(.dark)`).not.toContain(':global(.dark)');
  expect(src, `${rel} must not use color-mix(`).not.toContain('color-mix(');
  expect(src, `${rel} must not use oklch(`).not.toContain('oklch(');
}

describe('MELUNE v2.8.6-beta.6 — .melune Custom Extension, Sanitized Offline Exports, 4-Platform File Association & Import Confirmation', () => {
  it('1. Strips downloadUrl & homepage from single and pack .melune exports while preserving backwards compatibility', () => {
    expect(MELUNE_PLUGIN_FILE_EXT).toBe('.melune');
    expect(isSupportedPluginBundleFileName('melune-song-download-v1.2.0.melune')).toBe(true);
    expect(isSupportedPluginBundleFileName('legacy.melune-ext.json')).toBe(true);
    expect(isSupportedPluginBundleFileName('legacy.melune-pack.json')).toBe(true);
    expect(isSupportedPluginBundleFileName('track.flac')).toBe(false);

    const codeA = 'module.exports = defineMelunePlugin({ setup() {} });\n';
    const codeB = 'module.exports = defineMelunePlugin({ setup() { return 2; } });\n';
    const mA = makeManifestWithGithubLinks('sample-offline-a', '离线扩展甲');
    const mB = makeManifestWithGithubLinks('sample-offline-b', '离线扩展乙');

    const singleRaw = serializePluginBundleJson({ manifest: mA, code: codeA });
    expect(singleRaw).not.toContain('downloadUrl');
    expect(singleRaw).not.toContain('homepage');
    expect(singleRaw).not.toContain('github.com/HaydenXue/melune-plugins');

    const parsedSingle = parseLocalPluginImportJson(singleRaw);
    expect(parsedSingle.isPack).toBe(false);
    expect(parsedSingle.bundles[0].manifest.downloadUrl).toBeUndefined();
    expect(parsedSingle.bundles[0].manifest.homepage).toBeUndefined();

    const packRaw = serializePluginPackJson([
      { manifest: mA, code: codeA },
      { manifest: mB, code: codeB },
    ]);
    expect(packRaw).not.toContain('downloadUrl');
    expect(packRaw).not.toContain('homepage');
    expect(packRaw).not.toContain('raw.githubusercontent.com');

    const parsedPack = parseLocalPluginImportJson(packRaw);
    expect(parsedPack.isPack).toBe(true);
    expect(parsedPack.bundles).toHaveLength(2);
    expect(parsedPack.bundles.every((b) => !b.manifest.homepage && !b.manifest.downloadUrl)).toBe(true);
  });

  it('2. Populates confirmation review state before installing local .melune bundles and rejects tampered files', () => {
    setActivePinia(createPinia());
    const plugins = usePluginsStore();

    const code = 'module.exports = defineMelunePlugin({ setup() {} });\n';
    const bundleJson = serializePluginBundleJson({
      manifest: makeManifestWithGithubLinks('review-demo-ext', '审查测试插件'),
      code,
    });

    const ok = plugins.requestLocalPluginImportReview(bundleJson, 'review-demo-ext-v1.2.0.melune');
    expect(ok).toBe(true);
    expect(plugins.pendingLocalImport).not.toBeNull();
    expect(plugins.pendingLocalImport?.fileName).toBe('review-demo-ext-v1.2.0.melune');
    expect(plugins.pendingLocalImport?.isPack).toBe(false);
    expect(plugins.pendingLocalImport?.bundles).toHaveLength(1);
    expect(plugins.pendingLocalImport?.bundles[0].manifest.name).toBe('审查测试插件');
    // Must NOT have installed until the user explicitly confirms!
    expect(plugins.installed).toHaveLength(0);

    plugins.cancelLocalImportReview();
    expect(plugins.pendingLocalImport).toBeNull();

    // Tampered file must fail review immediately
    const tampered = JSON.parse(bundleJson);
    tampered.code = `${code}// injected`;
    const tamperedOk = plugins.requestLocalPluginImportReview(JSON.stringify(tampered), 'tampered.melune');
    expect(tamperedOk).toBe(false);
    expect(plugins.pendingLocalImport).toBeNull();
  });

  it('3. Wires .melune file associations across Android, iOS, Windows/macOS & Desktop drag-and-drop', () => {
    assertValidSfc('src/components/PluginInstallModal.vue');
    assertValidSfc('src/components/PluginHubTab.vue');
    assertValidSfc('src/components/PluginDetailSheet.vue');
    assertValidSfc('src/desktop/views/DesktopPluginsView.vue');
    assertValidSfc('src/desktop/DesktopShell.vue');
    assertValidSfc('src/App.vue');

    const modalSrc = readText('src/components/PluginInstallModal.vue');
    expect(modalSrc).toContain('data-local-plugin-import-modal');
    expect(modalSrc).toContain('data-local-plugin-confirm-btn');
    expect(modalSrc).toContain('SHA-256');

    const manifestXml = readText('android/app/src/main/AndroidManifest.xml');
    expect(manifestXml).toContain('.*\\\\.melune');
    expect(manifestXml).toContain('application/x-melune-plugin');

    const mainActKt = readText('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    expect(mainActKt).toContain('handleIncomingPluginFileUri');
    expect(mainActKt).toContain('dispatchIncomingPluginBundle');

    const echoSysKt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoSystemPlugin.kt');
    expect(echoSysKt).toContain('consumePendingPluginBundle');
    expect(echoSysKt).toContain('.endsWith(".melune"');

    const infoPlist = readText('ios/App/App/Info.plist');
    expect(infoPlist).toContain('CFBundleDocumentTypes');
    expect(infoPlist).toContain('UTExportedTypeDeclarations');
    expect(infoPlist).toContain('com.xhd2005.puretone.melune');

    const appDelegate = readText('ios/App/App/AppDelegate.swift');
    expect(appDelegate).toContain('recordIncomingPluginFileUrl');

    const echoSysSwift = readText('ios/App/App/Plugins/EchoSystemPlugin.swift');
    expect(echoSysSwift).toContain('func shareTextFile(');
    expect(echoSysSwift).toContain('func consumePendingPluginBundle(');
    expect(echoSysSwift).toContain('recordIncomingPluginFileUrl');

    const tauriConf = JSON.parse(readText('src-tauri/tauri.conf.json'));
    expect(tauriConf.bundle.fileAssociations?.[0]?.ext).toContain('melune');

    const rustLib = readText('src-tauri/src/lib.rs');
    expect(rustLib).toContain('try_read_melune_bundle_path');
    expect(rustLib).toContain('echo_sys_consume_pending_plugin_bundle');
    expect(rustLib).toContain('tauri::RunEvent::Opened');

    const desktopShell = readText('src/desktop/DesktopShell.vue');
    expect(desktopShell).toContain('isSupportedPluginBundleFileName');
    expect(desktopShell).toContain('requestLocalPluginImportReview');
  });

  it('4. Verifies all local private backups are clean .melune files with zero GitHub links', () => {
    const backupDir = path.resolve(ROOT, '../private-plugin-backups');
    if (!fs.existsSync(backupDir)) return;
    const meluneFiles = fs.readdirSync(backupDir).filter((f) => f.endsWith('.melune'));
    expect(meluneFiles.length).toBeGreaterThanOrEqual(8);
    for (const f of meluneFiles) {
      const raw = fs.readFileSync(path.join(backupDir, f), 'utf8');
      expect(raw, `${f} must not retain homepage link`).not.toContain('"homepage"');
      expect(raw, `${f} must not retain downloadUrl link`).not.toContain('"downloadUrl"');
      const parsed = parseLocalPluginImportJson(raw);
      expect(parsed.bundles.length).toBeGreaterThan(0);
    }
  });

  it('5. Aligns all 4-platform version metadata & changelogs to 2.8.6-beta.6 (versionCode 90)', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.8.6-beta.6');
    const pkg = JSON.parse(readText('package.json'));
    const tauriConf = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargoToml = readText('src-tauri/Cargo.toml');
    const gradle = readText('android/app/build.gradle');
    const iosPbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const clMobile = readText('CHANGELOG.md');
    const clDesktop = readText('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.8.6-beta.6');
    expect(tauriConf.version).toBe('2.8.6-beta.6');
    expect(cargoToml).toContain('version = "2.8.6-beta.6"');
    expect(gradle).toContain('versionCode 90');
    expect(gradle).toContain('versionName "2.8.6-beta.6"');
    expect(iosPbx).toContain('CURRENT_PROJECT_VERSION = 90;');
    expect(iosPbx).toContain('MARKETING_VERSION = 2.8.6-beta.6;');
    expect(clMobile).toContain('## v2.8.6-beta.6');
    expect(clDesktop).toContain('## desktop-v2.8.6-beta.6');
  });
});
