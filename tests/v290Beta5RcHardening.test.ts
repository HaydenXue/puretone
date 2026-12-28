import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import { ref } from 'vue';
import type { Router } from 'vue-router';
import { parse as parseSfc, compileTemplate } from 'vue/compiler-sfc';
import { getOpticalProfile } from '@/utils/liquidGlassLens';
import {
  consumeForcedPopTransition,
  getAppRouteStack,
  installAppRouteTracker,
  isRootAppRoute,
  resetAppRouteTrackerForTest,
  safeRouterBack,
} from '@/utils/navigation';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const ROOT = process.cwd();
const read = (rel: string) => fs.readFileSync(path.resolve(ROOT, rel), 'utf8');

function createMockRouter(initialFullPath = '/') {
  const currentRoute = ref({
    path: initialFullPath.split('?')[0],
    fullPath: initialFullPath,
    meta: { depth: isRootAppRoute(initialFullPath) ? 0 : 1 },
  });
  const afterHooks: Array<(to: typeof currentRoute.value) => void> = [];
  const replaceCalls: string[] = [];
  let backCalls = 0;

  const commit = (nextFullPath: string, depth?: number) => {
    const cleanPath = nextFullPath.split('?')[0];
    currentRoute.value = {
      path: cleanPath,
      fullPath: nextFullPath,
      meta: { depth: depth ?? (isRootAppRoute(cleanPath) ? 0 : 1) },
    };
    for (const hook of afterHooks) hook(currentRoute.value);
  };

  const router = {
    currentRoute,
    afterEach(fn: (to: typeof currentRoute.value) => void) {
      afterHooks.push(fn);
      return () => {};
    },
    push(target: string) {
      commit(target);
      return Promise.resolve();
    },
    replace(target: string) {
      replaceCalls.push(target);
      commit(target);
      return Promise.resolve();
    },
    back() {
      backCalls += 1;
    },
  } as unknown as Router;

  return {
    router,
    commit,
    getReplaceCalls: () => replaceCalls,
    getBackCalls: () => backCalls,
  };
}

describe('MELUNE v2.9.0-beta.5 RC Hardening Suite (7 Pillars)', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    resetAppRouteTrackerForTest('/');
  });

  afterEach(() => {
    vi.useRealTimers();
    resetAppRouteTrackerForTest('/');
  });

  it('Pillar 1: Pure GPU Compositor DOM word-by-word lyrics engine eliminates <canvas> FBO eviction & guards soft reloads', () => {
    const krc = read('src/components/KrcLyricsView.vue');
    const krcTpl = krc.slice(krc.indexOf('<template>'), krc.lastIndexOf('</template>'));
    // Zero <canvas>, zero forbidden CSS patterns (Chromium 80+ & Skia WebView safe)
    expect(krc).toContain('data-gpu-dom-lyrics');
    expect(krc).toContain('data-canvas-lyrics');
    expect(krcTpl).not.toContain('<canvas');
    expect(krc).not.toContain('mask-image');
    expect(krc).not.toContain('background-clip: text');
    expect(krc).not.toContain('color: transparent');
    expect(krc).not.toContain('display: inline-block');
    expect(krc).toContain('clip-path: inset(0 var(--kr, 100%) 0 0)');
    expect(krc).toContain('translate3d(0,');
    expect(krc).toContain('computeEdgeFadeAlpha');
    expect(krc).toContain('onDocumentVisibilityChange');
    expect(krc).toContain('document.hidden');

    // Non-destructive loadLyrics atomic guard in player store
    const playerSrc = read('src/stores/player.ts');
    expect(playerSrc).toContain('let lyricLoadSeq = 0;');
    expect(playerSrc).toContain('let loadedLyricsTrackKey = \'\';');
    expect(playerSrc).toContain('const isSameTrackSoftReload =');
    expect(playerSrc).toContain('if (!isSameTrackSoftReload)');
    expect(playerSrc).toContain('res.lyrics.lines.length >= 2');
  });

  it('Pillar 2: Issue #118 double-locked fix — direct / route mount + safeRouterBack 85ms Chromium History Intervention watchdog', () => {
    const routerSrc = read('src/router/index.ts');
    expect(routerSrc).toContain("path: '/'");
    expect(routerSrc).toContain("alias: ['/home', '/desktop']");
    expect(routerSrc).not.toContain("redirect: '/home'");
    expect(routerSrc).toContain('installAppRouteTracker(router)');

    // Behavioral test: simulate cold start on '/' -> push '/daily' -> Chromium swallows window.history.go(-1)
    const mockWindow = {
      history: { length: 2, state: { back: '/' } },
    };
    vi.stubGlobal('window', mockWindow);
    try {
      const { router, commit, getBackCalls, getReplaceCalls } = createMockRouter('/');
      installAppRouteTracker(router);
      expect(getAppRouteStack()).toEqual(['/']);

      // Cold-start first tap into detail view
      commit('/daily', 1);
      expect(getAppRouteStack()).toEqual(['/', '/daily']);

      // User taps Back; native router.back() is called, Chromium silently swallows it (route stays '/daily')
      expect(safeRouterBack(router, '/')).toBe(true);
      expect(getBackCalls()).toBe(1);
      expect(consumeForcedPopTransition()).toBe(true);
      expect(router.currentRoute.value.fullPath).toBe('/daily');

      // After 85ms watchdog fires, safeRouterBack deterministically unwinds to '/' via router.replace
      vi.advanceTimersByTime(90);
      expect(getReplaceCalls()).toEqual(['/']);
      expect(router.currentRoute.value.fullPath).toBe('/');
      expect(getAppRouteStack()).toEqual(['/']);
      expect(consumeForcedPopTransition()).toBe(true);

      // At root '/' with stack depth 1, safeRouterBack returns false so Android exits/minimizes cleanly
      expect(safeRouterBack(router, '/')).toBe(false);
    } finally {
      vi.unstubAllGlobals();
    }

    // Verify hardware back in App.vue and detail views use safeRouterBack
    const appSrc = read('src/App.vue');
    expect(appSrc).toContain('safeRouterBack(router');
    expect(appSrc).toContain('isRootAppRoute(');
    for (const detailRel of [
      'src/views/DailyRecommendView.vue',
      'src/views/PlaylistDetailView.vue',
      'src/views/AlbumDetailView.vue',
      'src/views/ArtistDetailView.vue',
      'src/views/RankDetailView.vue',
      'src/views/NewSongsView.vue',
      'src/views/CloudView.vue',
      'src/views/RecentPlaysView.vue',
    ]) {
      expect(read(detailRel), `${detailRel} must use safeRouterBack`).toContain('safeRouterBack(router');
    }
  });

  it('Pillar 3: Zero-flicker Apple Music 0ms root cut, 240ms GPU push/pop, SVG refraction pause, and PC right-inspector zero-blur + lazy v-show (#113)', () => {
    const appCss = read('src/styles/apple-music.css');
    // True 0ms instant root cut (no 90ms opacity dip)
    const instantIdx = appCss.indexOf('.ios-instant-enter-active');
    const instantBlock = appCss.slice(instantIdx, instantIdx + 260);
    expect(instantBlock).toContain('transition: none !important;');
    // 240ms GPU push/pop without drop shadow
    expect(appCss).toContain('.is-route-transitioning .lg-optical-lens[data-optical-lens="1"]');
    expect(appCss).toContain('backdrop-filter: blur(16px) saturate(185%);');

    const dtCss = read('src/desktop/desktop-glass.css');
    const dtCssNoComments = dtCss.replace(/\/\*[\s\S]*?\*\//g, '');
    // PC route switch has no opacity blink
    const routeEnterIdx = dtCssNoComments.indexOf('.dt-route-enter');
    expect(dtCssNoComments.slice(routeEnterIdx, routeEnterIdx + 120)).toContain('animation: none;');
    // PC main canvas & right inspector do NOT carry full-height backdrop-filter (#113 & #105)
    const canvasPanelIdx = dtCssNoComments.indexOf('.dt-canvas-panel {');
    const canvasPanelEnd = dtCssNoComments.indexOf('}', canvasPanelIdx);
    expect(dtCssNoComments.slice(canvasPanelIdx, canvasPanelEnd)).not.toContain('backdrop-filter');
    const inspPanelIdx = dtCssNoComments.indexOf('.dt-inspector-panel {');
    const inspPanelEnd = dtCssNoComments.indexOf('}', inspPanelIdx);
    expect(dtCssNoComments.slice(inspPanelIdx, inspPanelEnd)).not.toContain('backdrop-filter');

    const inspector = read('src/desktop/DesktopRightInspector.vue');
    expect(inspector).toContain('visitedInspectorTabs');
    expect(inspector).toContain("v-show=\"desktop.inspectorTab === 'lyrics'\"");
    expect(inspector).toContain("v-show=\"desktop.inspectorTab === 'queue'\"");
    expect(inspector).toContain("v-show=\"desktop.inspectorTab === 'comments'\"");
    expect(inspector).toContain("v-show=\"desktop.inspectorTab === 'similar'\"");
  });

  it('Pillar 4: FlClash / iOS 27 WebView-safe enhancements (dual-channel sharp+bokeh SVG blend, fingertip press glow, transient Switch droplet, global hidden freeze)', () => {
    const mobileCap = getOpticalProfile('crystal', 'capsule');
    expect(mobileCap?.sharpMix).toBeGreaterThanOrEqual(0.2);
    const pcDock = getOpticalProfile('crystal', 'dock');
    expect(pcDock?.sharpMix).toBeGreaterThanOrEqual(0.05);
    expect(pcDock?.sharpMix).toBeLessThanOrEqual(0.15);

    const lensSrc = read('src/utils/liquidGlassLens.ts');
    expect(lensSrc).toContain('sharpMix');
    expect(lensSrc).toContain("createElementNS(SVG_NS, 'feComposite')");
    expect(lensSrc).toContain("mix.setAttribute('operator', 'arithmetic')");

    const appCss = read('src/styles/apple-music.css');
    expect(appCss).toContain('html.is-app-hidden *');
    expect(appCss).toContain('animation-play-state: paused !important;');
    expect(appCss).toContain('.ios-switch:active:not(:disabled)::after');

    const appShell = read('src/layouts/AppShell.vue');
    expect(appShell).toContain('lg-press-glow');

    const dtCss = read('src/desktop/desktop-glass.css');
    expect(dtCss).toContain('.dt-dock-press-glow');
    // Ensure press-glow stays position:absolute out of the 3-column dock grid!
    expect(dtCss).toContain('.dt-player-dock > :not(.dt-dock-press-glow)');
    expect(dtCss).not.toContain('.dt-player-dock > * {');
    const dtDock = read('src/desktop/DesktopPlayerDock.vue');
    expect(dtDock).toContain('dt-dock-press-glow');

    const appVue = read('src/App.vue');
    expect(appVue).toContain("classList.toggle('is-app-hidden'");
  });

  it('Pillar 5: Issue #117 portrait NowPlaying restores Chorus Jump pill, symmetric top-left Cover Wall button, and 450ms long-press HD artwork Save-to-Gallery modal', () => {
    const np = read('src/components/NowPlayingSheet.vue');
    expect(np).toContain('data-np-portrait-wall-btn');
    expect(np).toContain('data-np-chorus-jump-btn');
    expect(np).toContain('data-np-cover-preview-modal');
    expect(np).toContain('data-np-save-cover-btn');
    expect(np).toContain('savePreviewCoverToGallery');
    expect(np).toContain('echoSystem.saveImageToGallery');
    expect(np).toContain('-webkit-touch-callout: none');
  });

  it('Pillar 6: Issue #114 TV KTV lyrics screen removes redundant 返回主页 and binds ContextMenu/Menu & ArrowUp directly to Audio Quality & FX', () => {
    const tvStage = read('src/tv/TvNowPlayingStage.vue');
    const tvStageNoHtmlComments = tvStage.replace(/<!--[\s\S]*?-->/g, '');
    expect(tvStageNoHtmlComments).not.toContain('返回主页');
    expect(tvStage).toContain("rawKey === 'ContextMenu' || rawKey === 'Menu'");
    expect(tvStage).toContain("showStageControls('[data-tv-ktv-quick-btn]')");
    expect(tvStage).toContain("showStageControls('[data-tv-stage-play-btn]')");
    expect(tvStage).toContain('[data-tv-ktv-quick-drawer]');
  });

  it('Pillar 7: All version files aligned to 2.9.0 (107), PR #102/#119/#121 credited in changelogs, and all touched SFCs compile cleanly', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.9.0');
    expect(JSON.parse(read('package.json')).version).toBe('2.9.0');
    expect(JSON.parse(read('src-tauri/tauri.conf.json')).version).toBe('2.9.0');
    expect(read('src-tauri/Cargo.toml')).toContain('version = "2.9.0"');
    expect(read('src-tauri/Cargo.lock')).toContain('name = "melune-desktop"\nversion = "2.9.0"');
    const gradle = read('android/app/build.gradle');
    expect(gradle).toContain('versionCode 107');
    expect(gradle).toContain('versionName "2.9.0"');
    const pbx = read('ios/App/App.xcodeproj/project.pbxproj');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0;');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 107;');

    const changelog = read('CHANGELOG.md');
    expect(changelog).toContain('## v2.9.0');
    expect(changelog).toContain('@heyiWF');
    expect(changelog).toContain('@CandiceLuo123');
    expect(changelog).toContain('@angting-ai');
    const dtChangelog = read('CHANGELOG-DESKTOP.md');
    expect(dtChangelog).toContain('## desktop-v2.9.0');
    expect(dtChangelog).toContain('@CandiceLuo123');
    expect(dtChangelog).toContain('@angting-ai');

    const sfcs = [
      'src/App.vue',
      'src/layouts/AppShell.vue',
      'src/components/KrcLyricsView.vue',
      'src/components/NowPlayingSheet.vue',
      'src/desktop/DesktopShell.vue',
      'src/desktop/DesktopSidebar.vue',
      'src/desktop/DesktopTitlebar.vue',
      'src/desktop/DesktopPlayerDock.vue',
      'src/desktop/DesktopRightInspector.vue',
      'src/tv/TvNowPlayingStage.vue',
      'src/views/DailyRecommendView.vue',
      'src/views/PlaylistDetailView.vue',
    ];
    for (const rel of sfcs) {
      const src = read(rel);
      expect(src, `${rel} must not contain v-html`).not.toContain('v-html');
      const parsed = parseSfc(src, { filename: rel });
      expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
      if (parsed.descriptor.template) {
        const tpl = compileTemplate({
          source: parsed.descriptor.template.content,
          filename: rel,
          id: `v290b5-${rel.replace(/[^a-z0-9]/gi, '_')}`,
        });
        expect(tpl.errors, `${rel} template compile errors`).toEqual([]);
      }
    }
  });
});
