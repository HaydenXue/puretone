import fs from 'node:fs';
import path from 'node:path';
import { beforeEach, describe, expect, it } from 'vitest';
import { createPinia, setActivePinia } from 'pinia';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import { isAllowedWebAuthUrl } from '@/native/echoWebAuth';
import { isDirectLiveStreamSong, scoreCrossSourceCatalogMatch } from '@/services/playback/urlResolver';
import { filterLyricCreditLines, isLyricCreditMetadataLine } from '@/utils/lyricCreditFilter';
import { computeCoverFlowCanvasCard, computeGravityScrollVelocity } from '@/utils/heroMorph';
import { computeLineDepthBlurPx } from '@/utils/lyricCanvasEngine';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';
import { useSettingsStore } from '@/stores/settings';
import type { LyricLine, Song } from '@/types/music';

const ROOT = path.resolve(__dirname, '..');
const readText = (rel: string) => fs.readFileSync(path.join(ROOT, rel), 'utf8');

const V290B2_TOUCHED_SFCS = [
  'src/components/InlineStageComments.vue',
  'src/components/CoverFlowStage.vue',
  'src/components/LandscapeStudioStage.vue',
  'src/components/NowPlayingSheet.vue',
  'src/components/KrcLyricsView.vue',
  'src/components/FluidCoverBackground.vue',
  'src/components/SourceWorkspacePill.vue',
  'src/components/SettingsTabPanel.vue',
  'src/components/AccountVipSheet.vue',
  'src/components/SegmentedControl.vue',
  'src/layouts/AppShell.vue',
  'src/views/HomeView.vue',
  'src/car/CarShell.vue',
  'src/desktop/DesktopImmersiveStage.vue',
  'src/desktop/views/DesktopHomeView.vue',
  'src/desktop/views/DesktopSettingsView.vue',
  'src/desktop/views/DesktopArtistView.vue',
  'src/desktop/views/DesktopPlaylistView.vue',
  'src/desktop/views/DesktopAlbumView.vue',
  'src/desktop/views/DesktopRankDetailView.vue',
] as const;

describe('MELUNE v2.9.0-beta.2 — Coda Gallery, Gravity Scroll, Cross-Source Relay, WebAuth Parity & Zero-Seam Polish', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
  });

  it('1. Expands WebAuth allowlists across TS, Android Kotlin, Rust Tauri & iOS Swift + Android status bar insets', () => {
    for (const url of [
      'https://passport.bilibili.com/h5-app/passport/login',
      'https://sso.douyin.com/',
      'https://m.kuwo.cn/newh5app/',
      'https://m.music.migu.cn/v5/',
      'https://accounts.google.com/ServiceLogin',
      'https://music.youtube.com/',
      'https://accounts.spotify.com/login',
      'https://y.qq.com/',
      'https://music.163.com/',
    ]) {
      expect(isAllowedWebAuthUrl(url), `${url} should be allowed`).toBe(true);
    }
    expect(isAllowedWebAuthUrl('https://evil.example.com/phish')).toBe(false);
    expect(isAllowedWebAuthUrl('http://bilibili.com/insecure')).toBe(false);

    const kt = readText('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoWebAuthPlugin.kt');
    const rs = readText('src-tauri/src/web_auth.rs');
    const swift = readText('ios/App/App/Plugins/EchoWebAuthPlugin.swift');
    for (const host of ['bilibili.com', 'kuwo.cn', 'migu.cn', 'youtube.com', 'google.com', 'spotify.com']) {
      expect(kt, `Kotlin WebAuth missing ${host}`).toContain(host);
      expect(rs, `Rust WebAuth missing ${host}`).toContain(host);
      expect(swift, `Swift WebAuth missing ${host}`).toContain(host);
    }
    expect(kt).toContain('WindowInsetsCompat');
    expect(kt).toContain('status_bar_height');
  });

  it('2. Supports live radio direct stream fast-path, cross-source catalog scoring & plugin openPanel alias', () => {
    const radioSong: Song = {
      id: 'radio-1',
      hash: '',
      title: 'Lofi 24/7',
      artist: 'Radio Browser',
      album: 'Live Radio',
      coverUrl: '',
      duration: 0,
      isLiveStream: true,
      resolvedUrl: 'https://stream.example.org/lofi.mp3',
    };
    expect(isDirectLiveStreamSong(radioSong)).toBe(true);

    const regularSong: Song = {
      id: 'qq-1',
      hash: '',
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      coverUrl: '',
      duration: 269,
      sourcePluginId: 'ext-source',
    };
    expect(isDirectLiveStreamSong(regularSong)).toBe(false);

    const goodCandidate: Song = {
      id: 'kg-1',
      hash: 'ABC123',
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      coverUrl: '',
      duration: 269,
    };
    const djRemix: Song = {
      id: 'kg-2',
      hash: 'DEF456',
      title: '晴天 (DJ版)',
      artist: '某翻唱',
      album: '热歌合集',
      coverUrl: '',
      duration: 210,
    };
    expect(scoreCrossSourceCatalogMatch(regularSong, goodCandidate)).toBeGreaterThan(0.85);
    expect(scoreCrossSourceCatalogMatch(regularSong, djRemix)).toBeLessThan(0.5);

    const runtime = readText('src/services/plugins/pluginRuntime.ts');
    expect(runtime).toContain('openPanel:');
    expect(runtime).toContain('excludePluginIds');
    const resolver = readText('src/services/playback/urlResolver.ts');
    expect(resolver).toContain('melune-lx-source-adapter');
    expect(resolver).toContain('findBestKuGouCatalogMatch');
  });

  it('3. Filters opening lyric credits/metadata cleanly while keeping real lyric body lines & default setting enabled', () => {
    const settings = useSettingsStore();
    expect(settings.filterLyricCredits).toBe(true);

    expect(isLyricCreditMetadataLine('作词：唐瑜')).toBe(true);
    expect(isLyricCreditMetadataLine('母带师：唐瑜')).toBe(true);
    expect(isLyricCreditMetadataLine('发行公司：北京伯音时代文化传媒公司')).toBe(true);
    expect(isLyricCreditMetadataLine('Producer: Max Martin')).toBe(true);
    expect(isLyricCreditMetadataLine('一个无名不融入的')).toBe(false);

    const lines: LyricLine[] = [
      { startMs: 0, endMs: 2000, text: '人间城 - 王贰浪', words: [] },
      { startMs: 2000, endMs: 4000, text: '合声：王贰浪', words: [] },
      { startMs: 4000, endMs: 6000, text: '缩混师：唐瑜', words: [] },
      { startMs: 6000, endMs: 8000, text: '母带师：唐瑜', words: [] },
      { startMs: 8000, endMs: 10000, text: '发行公司：北京伯音时代文化传媒公司', words: [] },
      { startMs: 12000, endMs: 15000, text: '一个无名不融入的', words: [] },
      { startMs: 15000, endMs: 18000, text: '一群拼命想融入的', words: [] },
    ];
    const filtered = filterLyricCreditLines(lines, true);
    expect(filtered.map((l) => l.text)).toEqual(['一个无名不融入的', '一群拼命想融入的']);
    expect(filterLyricCreditLines(lines, false)).toHaveLength(lines.length);
  });

  it('4. Delivers Coda CoverFlow 66° geometry, true gravity-tilt scroll velocity math & soft lyric depth bokeh', () => {
    // Deadzone suppresses unintentional hand micro-tilt
    expect(computeGravityScrollVelocity(0)).toBe(0);
    expect(computeGravityScrollVelocity(0.18)).toBe(0);
    expect(computeGravityScrollVelocity(-0.22)).toBe(0);

    // Beyond deadzone: smooth quadratic symmetric velocity
    const rightSlow = computeGravityScrollVelocity(0.5);
    const rightFast = computeGravityScrollVelocity(0.95);
    const leftSlow = computeGravityScrollVelocity(-0.5);
    expect(rightSlow).toBeGreaterThan(0);
    expect(rightFast).toBeGreaterThan(rightSlow * 2.5);
    expect(leftSlow).toBeCloseTo(-rightSlow, 5);

    // Coda CoverFlow compact 64°~66° angled gallery projection
    const center = computeCoverFlowCanvasCard(0, 260, 480, 240, { codaGeometry: true });
    const right1 = computeCoverFlowCanvasCard(1, 260, 480, 240, { codaGeometry: true });
    const right2 = computeCoverFlowCanvasCard(2, 260, 480, 240, { codaGeometry: true });
    expect(center.angleRad).toBe(0);
    expect(center.scale).toBe(1);
    expect((right1.angleRad * 180) / Math.PI).toBeCloseTo(64, 0);
    expect(right1.scale).toBeCloseTo(0.9, 1);
    expect(right2.tx).toBeGreaterThan(right1.tx);

    // Coda progressive depth bokeh (active/scroll/hover always crisp 0px)
    expect(computeLineDepthBlurPx(4, 4, false, false)).toBe(0);
    expect(computeLineDepthBlurPx(5, 4, false, false)).toBeCloseTo(1.1, 2);
    expect(computeLineDepthBlurPx(6, 4, false, false)).toBeCloseTo(2.3, 2);
    expect(computeLineDepthBlurPx(7, 4, false, false)).toBeCloseTo(3.5, 2);
    expect(computeLineDepthBlurPx(6, 4, true, false)).toBe(0);
    expect(computeLineDepthBlurPx(6, 4, false, true)).toBe(0);
  });

  it('5. Fixes desktop toolbar halo seams, disables desktop cover mouse tilt, unifies preferences & balances Car lyrics', () => {
    // Zero mouse-tracking tilt & zero entrance cover scale bounce on DesktopImmersiveStage
    const stage = readText('src/desktop/DesktopImmersiveStage.vue');
    expect(stage).not.toContain('useGravityParallax');
    expect(stage).not.toContain('rotateX(');
    expect(stage).not.toContain('rotateY(');
    expect(stage).toContain('InlineStageComments');
    expect(stage).toContain('data-stage-comments-btn');

    // Zero hard horizontal halo edge on all 4 Desktop Detail Views (pure alpha mask-image)
    for (const rel of [
      'src/desktop/views/DesktopArtistView.vue',
      'src/desktop/views/DesktopPlaylistView.vue',
      'src/desktop/views/DesktopAlbumView.vue',
      'src/desktop/views/DesktopRankDetailView.vue',
    ]) {
      const src = readText(rel);
      expect(src, `${rel} should use seamless mask-image fade`).toContain('mask-image: linear-gradient(180deg');
      expect(src, `${rel} must not cap halo with opaque --dt-canvas-solid`).not.toContain('var(--dt-canvas-solid)');
    }

    // Mobile & Car UI refinements
    const np = readText('src/components/NowPlayingSheet.vue');
    expect(np).toContain('InlineStageComments');
    expect(np).toContain('np-bare-icon-btn');
    const carCss = readText('src/car/car-cockpit.css');
    expect(carCss).toContain('text-align: center');
    expect(carCss).toContain('filter: blur(');
    const carVue = readText('src/car/CarShell.vue');
    expect(carVue).toContain('filterLyricCreditLines');
    const settingsPanel = readText('src/components/SettingsTabPanel.vue');
    expect(settingsPanel).toContain('data-settings-category-pills');
    expect(settingsPanel).toContain('filterLyricCredits');
    const wsPill = readText('src/components/SourceWorkspacePill.vue');
    expect(wsPill).toContain('<Transition name="lg-modal" appear>');
  });

  it('6. Compiles all touched Vue SFCs cleanly with zero v-html, zero privacy leaks & 4-platform v2.9.0-beta.2 alignment', () => {
    for (const rel of V290B2_TOUCHED_SFCS) {
      const src = readText(rel);
      expect(src, `${rel} must never use v-html`).not.toContain('v-html');
      expect(src, `${rel} must never leak private repo identifiers`).not.toMatch(/xhd796626|music-ext-lab|melune-omni-sources/i);
      const parsed = parseSfc(src, { filename: rel });
      expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
      if (parsed.descriptor.template) {
        const compiled = compileTemplate({
          source: parsed.descriptor.template.content,
          filename: rel,
          id: `v290b2-${rel.replace(/[^a-z0-9]/gi, '_')}`,
        });
        expect(compiled.errors, `${rel} template compile errors`).toEqual([]);
      }
    }

    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.2');
    const pkg = JSON.parse(readText('package.json'));
    const tauri = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargo = readText('src-tauri/Cargo.toml');
    const gradle = readText('android/app/build.gradle');
    const pbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const echoSys = readText('src/native/echoSystem.ts');

    expect(pkg.version).toBe('2.9.0-beta.2');
    expect(tauri.version).toBe('2.9.0-beta.2');
    expect(cargo).toContain('version = "2.9.0-beta.2"');
    expect(gradle).toContain('versionCode 103');
    expect(gradle).toContain('versionName "2.9.0-beta.2"');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 103;');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0-beta.2;');
    expect(echoSys).toContain("versionName: '2.9.0-beta.2'");
    expect(readText('CHANGELOG.md')).toContain('## v2.9.0-beta.2');
    expect(readText('CHANGELOG-DESKTOP.md')).toContain('## desktop-v2.9.0-beta.2');
  });
});
