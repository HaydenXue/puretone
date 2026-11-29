import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { zhCN, zhTW, enUS } from '@/i18n/messages';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';
import { useUiStore } from '@/stores/ui';
import { computeCoverFlowCanvasCard, hitTestCoverFlowCanvasCard } from '@/utils/heroMorph';
import { getTargetLineAlpha } from '@/utils/lyricCanvasEngine';

function createMemoryStorage(): Storage {
  const map = new Map<string, string>();
  return {
    get length() {
      return map.size;
    },
    clear() {
      map.clear();
    },
    getItem(key: string) {
      return map.has(key) ? map.get(key)! : null;
    },
    key(index: number) {
      return Array.from(map.keys())[index] ?? null;
    },
    removeItem(key: string) {
      map.delete(key);
    },
    setItem(key: string, value: string) {
      map.set(key, String(value));
    },
  };
}

describe('v2.6.3 Single-Canvas 3D CoverFlow, Landscape Stage Sync & Folia UX Polish', () => {
  beforeEach(async () => {
    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());
    pluginRuntime.setSafeMode(false);
    await pluginRuntime.unloadAll();
  });

  it('computes symmetric 3D trapezoid geometry & accurate painter-order hit-testing on single canvas', () => {
    const center = computeCoverFlowCanvasCard(0, 180, 450, 230);
    expect(center.zOrder).toBe(1000);
    expect(center.alpha).toBe(1);
    expect(center.scale).toBe(1);
    expect(center.cx).toBeCloseTo(450, 2);
    expect(center.drawW).toBeCloseTo(180, 2);
    expect(center.leftH).toBeCloseTo(180, 2);
    expect(center.rightH).toBeCloseTo(180, 2);

    const right = computeCoverFlowCanvasCard(1, 180, 450, 230);
    const left = computeCoverFlowCanvasCard(-1, 180, 450, 230);
    expect(right.cx + left.cx).toBeCloseTo(900, 1);
    expect(right.leftH).toBeGreaterThan(right.rightH);
    expect(left.rightH).toBeGreaterThan(left.leftH);
    expect(right.zOrder).toBeLessThan(center.zOrder);
    expect(left.zOrder).toBe(right.zOrder);

    const items = [
      { queueIndex: 0, geom: left },
      { queueIndex: 1, geom: center },
      { queueIndex: 2, geom: right },
    ];
    expect(hitTestCoverFlowCanvasCard(items, 450, 230)?.queueIndex).toBe(1);
    expect(hitTestCoverFlowCanvasCard(items, Math.round(right.cx + 24), 230)?.queueIndex).toBe(2);
    expect(hitTestCoverFlowCanvasCard(items, Math.round(left.cx - 24), 230)?.queueIndex).toBe(0);
    expect(hitTestCoverFlowCanvasCard(items, 10, 10)).toBeNull();
  });

  it('decouples session stage switches from saved default, wires previewLandscapeStage & isolates HUD layers', () => {
    const read = (rel: string) => fs.readFileSync(path.resolve(process.cwd(), rel), 'utf8');

    const ui = useUiStore();
    ui.openNowPlayingLandscape('mosaic');
    expect(ui.nowPlayingOpen).toBe(true);
    expect(ui.nowPlayingLandscape).toBe(true);
    expect(ui.requestedLandscapeStage).toBe('mosaic');
    ui.setNowPlayingLandscape(false);
    expect(ui.requestedLandscapeStage).toBeNull();

    const cfVue = read('src/components/CoverFlowStage.vue');
    expect(cfVue).toContain('data-coverflow-canvas');
    expect(cfVue).toContain('computeCoverFlowCanvasCard');
    expect(cfVue).toContain('hitTestCoverFlowCanvasCard');
    expect(cfVue).toContain('cf-bottom-bar');
    expect(cfVue).not.toContain('will-change');
    expect(cfVue).not.toContain('aspect-ratio');
    expect(cfVue).not.toContain('color-mix(');
    expect(cfVue).not.toContain(':global(.dark)');

    const lsVue = read('src/components/LandscapeStudioStage.vue');
    expect(lsVue).toContain('userOverrodeModeInSession');
    expect(lsVue).toContain('ui.requestedLandscapeStage');
    expect(lsVue).toContain('isolation: isolate');
    expect(lsVue).not.toContain('settings.landscapeDefaultMode = next');

    const accountVue = read('src/components/AccountVipSheet.vue');
    expect(accountVue).toContain('data-landscape-default-mode-setting');
    expect(accountVue).toContain('effectiveLandscapeDefaultMode');
    expect(accountVue).toContain('landscapeDefaultModeOptions');
    expect(zhCN['settings.landscapeDefaultMode']).toBe('默认横屏舞台');
    expect(zhTW['settings.landscapeDefaultMode']).toBe('預設橫屏舞台');
    expect(enUS['settings.landscapeDefaultMode']).toBe('Default Landscape Stage');
  });

  it('strengthens Folia high-contrast & glow reactivity and adds switch busy locks', () => {
    const read = (rel: string) => fs.readFileSync(path.resolve(process.cwd(), rel), 'utf8');

    expect(getTargetLineAlpha(2, 1, false, 'folia', 'high')).toBeLessThan(
      getTargetLineAlpha(2, 1, false, 'folia', 'soft'),
    );

    const mosaicVue = read('src/components/FoliaCanvasMosaicStage.vue');
    expect(mosaicVue).toContain("props.stageOptions?.contrast === 'high'");
    expect(mosaicVue).toContain('props.stageOptions?.highlightGlow !== false');
    expect(mosaicVue).toContain('props.stageOptions?.autoRecenter');
    expect(mosaicVue).toContain('layout.gap >= 6 ? 8 : 4');

    const krcVue = read('src/components/KrcLyricsView.vue');
    expect(krcVue).toContain('effectiveStyleOptions.value?.fontScale');
    expect(krcVue).toContain('effectiveStyleOptions.value?.contrast');
    expect(krcVue).toContain('effectiveStyleOptions.value?.highlightGlow');
    expect(krcVue).toContain('effectiveStyleOptions.value?.showBackgroundPill');

    const rendererVue = read('src/components/PluginPanelRenderer.vue');
    expect(rendererVue).toContain(':disabled="Boolean(actingKey)"');
    expect(rendererVue).toContain('padding-right: 12px');

    const pkg = JSON.parse(read('package.json')) as { version: string };
    expect(pkg.version).toBe('2.6.4-beta.3');
    expect(FALLBACK_APP_VERSION).toBe('2.6.4-beta.3');
    const gradle = read('android/app/build.gradle');
    expect(gradle).toContain('versionCode 32');
    expect(gradle).toContain('versionName "2.6.4-beta.3"');
  });

  it('verifies melune-folia v2.0.0 3-tab panel feedback, short chip labels & one-tap landscape preview when present', async () => {
    const foliaDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-folia');
    if (!fs.existsSync(foliaDir)) return;

    const manifestRaw = JSON.parse(fs.readFileSync(path.join(foliaDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(foliaDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });
    expect(manifest.version).toBe('2.0.0');
    expect(manifest.name.length).toBeLessThanOrEqual(4);

    let lyricStyle = 'karaoke';
    let landscapeStage = 'studio';
    const previewedStages: string[] = [];
    const toasts: string[] = [];

    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.6.4-beta.2',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: (msg) => toasts.push(msg),
      getLyricStyle: () => lyricStyle,
      setLyricStyle: (id) => {
        lyricStyle = id;
      },
      getLandscapeStage: () => landscapeStage,
      setLandscapeStage: (id) => {
        landscapeStage = id;
      },
      previewLandscapeStage: (id) => {
        previewedStages.push(id);
        return true;
      },
    });

    const ok = await pluginRuntime.loadPlugin({
      manifest,
      code,
      sourceUrl: 'https://example.com/melune-folia.js',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: manifest.permissions,
    });
    expect(ok).toBe(true);

    // Tab 1 (lyrics default) -> switch to Tab 3 (landscape) to verify mosaic actions
    const lyricsView = await pluginRuntime.renderPluginPanel('melune-folia');
    const topSeg = lyricsView?.sections?.[0]?.blocks?.[0];
    expect(topSeg?.type).toBe('segmented');

    await pluginRuntime.dispatchPluginAction('melune-folia', 'switchUiTab', { id: 'landscape' });
    const view = await pluginRuntime.renderPluginPanel('melune-folia');
    const allBlocks = (view?.sections || []).flatMap((s) => s.blocks);
    const hero = allBlocks.find((b) => b.type === 'hero-banner');
    expect(hero?.type === 'hero-banner' ? hero.primaryAction?.action : '').toBe('previewLandscapeMosaic');
    const gapChips = allBlocks.find((b) => b.type === 'filter-chips' && b.items[0]?.id === 'gap-0');
    expect(gapChips?.type === 'filter-chips' ? gapChips.items.map((i) => i.label) : []).toEqual([
      '无缝 0px',
      '微缝 2px',
      '宽松 6px',
    ]);

    await pluginRuntime.dispatchPluginAction('melune-folia', 'setGap', { gap: 6 });
    expect(pluginRuntime.getRegisteredLandscapeStages()[0]?.options?.gap).toBe(6);
    await pluginRuntime.dispatchPluginAction('melune-folia', 'setContrast', { contrast: 'high' });
    expect(pluginRuntime.getRegisteredLandscapeStages()[0]?.options?.contrast).toBe('high');
    expect(pluginRuntime.getRegisteredLyricStyles()[0]?.options?.showBackgroundPill).toBe(true);
    await pluginRuntime.dispatchPluginAction('melune-folia', 'toggleHighlightGlow', {});
    expect(pluginRuntime.getRegisteredLandscapeStages()[0]?.options?.highlightGlow).toBe(false);
    expect(pluginRuntime.getRegisteredLyricStyles()[0]?.options?.highlightGlow).toBe(false);
    await pluginRuntime.dispatchPluginAction('melune-folia', 'previewLandscapeMosaic', {});
    expect(previewedStages).toEqual(['mosaic']);
    expect(toasts.length).toBeGreaterThanOrEqual(3);
  });
});
