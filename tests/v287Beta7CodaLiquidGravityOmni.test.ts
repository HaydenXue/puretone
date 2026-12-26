import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it, vi } from 'vitest';
import { parse } from 'vue/compiler-sfc';
import {
  buildCanonicalTrackDedupKey,
  buildDesktopSuggestEntries,
  mergeMultiSourceSearchResults,
} from '@/utils/multiSourceSearch';
import { computeGlassSpotlightVars } from '@/composables/useGlassSpotlight';
import {
  computeSpecularGlintParams,
  normalizeGravityAngles,
  stepLowPassTilt,
} from '@/composables/useGravityParallax';
import {
  computeCascadeLineOffsetPx,
  computeWordLongToneLiftAndGlow,
  detectDuetVoiceSide,
} from '@/utils/lyricCanvasEngine';
import { formatLyricLineForCopy } from '@/services/playback/multiLyricSources';
import {
  DEFAULT_DESKTOP_SHORTCUTS,
  dispatchDesktopKeydown,
} from '@/desktop/useDesktopShortcuts';
import { enUS, zhCN, zhTW } from '@/i18n/messages';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';
import type { Song } from '@/types/music';

const ROOT = process.cwd();

function readText(rel: string): string {
  return fs.readFileSync(path.join(ROOT, rel), 'utf8');
}

function makeSong(overrides: Partial<Song> = {}): Song {
  return {
    id: overrides.id || 's1',
    hash: overrides.hash ?? 'h1',
    title: overrides.title || '晴天',
    artist: overrides.artist || '周杰伦',
    album: overrides.album || '叶惠美',
    duration: overrides.duration ?? 269,
    coverUrl: overrides.coverUrl || '',
    ...overrides,
  };
}

describe('MELUNE v2.8.7-beta.7 — Multi-Source Search, Coda Liquid Glass, 3D Gravity & Issues #85/#86/#87', () => {
  it('1. Deduplicates & merges multi-source search batches cleanly and builds PC autocomplete entries', () => {
    const k1 = buildCanonicalTrackDedupKey(makeSong({ title: '晴天 (Live)', artist: '周杰伦' }));
    const k2 = buildCanonicalTrackDedupKey(makeSong({ title: '晴天（Live）', artist: '周杰伦' }));
    expect(k1).toBe(k2);

    const merged = mergeMultiSourceSearchResults([
      {
        sourceId: 'kugou',
        sourceLabel: '酷狗',
        songs: [
          makeSong({ id: 'kg1', hash: 'abc', title: '稻香', artist: '周杰伦', duration: 223 }),
          makeSong({ id: 'kg2', hash: 'def', title: '七里香', artist: '周杰伦', duration: 299 }),
        ],
      },
      {
        sourceId: 'ext-source',
        sourceLabel: '扩展源',
        songs: [
          makeSong({ id: 'ex1', hash: '', title: '稻香', artist: '周杰伦', duration: 224 }), // duplicate -> dropped
          makeSong({ id: 'ex2', hash: '', title: '夜曲', artist: '周杰伦', duration: 226 }), // unique -> kept
        ],
      },
    ]);

    expect(merged.map((s) => s.title)).toEqual(['稻香', '七里香', '夜曲']);
    expect(merged.find((s) => s.title === '夜曲')?.sourceTag).toBe('扩展源');

    const entries = buildDesktopSuggestEntries({
      query: '周杰伦',
      suggestions: ['周杰伦 晴天', '周杰伦 稻香', '周杰伦 晴天'],
      quickSongs: [makeSong({ id: 'q1', title: '晴天', artist: '周杰伦' })],
      playlists: [],
      history: [],
    });
    expect(entries.filter((e) => e.kind === 'suggest').map((e) => e.label)).toEqual(['周杰伦 晴天', '周杰伦 稻香']);
    expect(entries.filter((e) => e.kind === 'song')).toHaveLength(1);
  });

  it('2. Computes Coda glass spotlight vars and 3D gravity/specular glint parameters accurately', () => {
    const vars = computeGlassSpotlightVars(100, 50, 200, 100, true);
    expect(vars['--lg-spot-x']).toBe('100.0px');
    expect(vars['--lg-spot-y']).toBe('50.0px');
    expect(vars['--lg-spot-o']).toBe('1.00');

    const norm = normalizeGravityAngles(45, 25, 30, 10, 0, 28);
    expect(norm.tiltX).toBeGreaterThan(0);
    expect(norm.tiltY).toBeGreaterThan(0);
    expect(Math.abs(norm.tiltX)).toBeLessThanOrEqual(1);
    expect(Math.abs(norm.tiltY)).toBeLessThanOrEqual(1);

    const low = stepLowPassTilt({ tiltX: 0, tiltY: 0 }, { tiltX: 1, tiltY: 0 }, 0.05);
    expect(low.tiltX).toBeGreaterThan(0.3);
    expect(low.tiltX).toBeLessThan(0.7);

    const glint = computeSpecularGlintParams(0.6, -0.3);
    expect(glint.offsetPct).toBeGreaterThan(50);
    expect(glint.intensity).toBeGreaterThan(0.1);
    expect(glint.intensity).toBeLessThanOrEqual(0.5);
  });

  it('3. Enhances canvas lyrics with duet voice detection, long-tone lift/glow, cascade wave & copy formatting (#85)', () => {
    // v2.9.0-beta.3 unifies all duet/single lines to uniform left alignment
    expect(detectDuetVoiceSide('女：这一刻风很轻')).toBe('left');
    expect(detectDuetVoiceSide('[v2] Still waiting for you')).toBe('left');
    expect(detectDuetVoiceSide('男：你在哪里')).toBe('left');
    expect(detectDuetVoiceSide('普通单声部歌词')).toBe('left');

    // Short syllable (< 650ms) gets zero long-tone lift
    expect(computeWordLongToneLiftAndGlow({ startMs: 0, durationMs: 300 }, 150)).toEqual({ liftPx: 0, glowAlpha: 0 });
    // Long-held note (>= 650ms) adds pure glow with zero vertical liftPx offset (v2.9 anti-ghosting fix)
    const held = computeWordLongToneLiftAndGlow({ startMs: 0, durationMs: 1200 }, 600);
    expect(held.liftPx).toBe(0);
    expect(held.glowAlpha).toBeGreaterThan(0.25);

    // Cascade stagger offset decays cleanly to 0 after transition completes
    expect(Math.abs(computeCascadeLineOffsetPx(2, 1, 50, 1))).toBeGreaterThan(0);
    expect(computeCascadeLineOffsetPx(2, 1, 600, 1)).toBe(0);

    // Issue #85 copy helpers
    expect(formatLyricLineForCopy({ text: 'Let it be', translation: '顺其自然' }, false)).toBe('Let it be');
    expect(formatLyricLineForCopy({ text: 'Let it be', translation: '顺其自然' }, true)).toBe('Let it be\n顺其自然');
  });

  it('4. Handles Issue #86 desktop single-key & combo shortcuts and strictly ignores editable targets', () => {
    expect(DEFAULT_DESKTOP_SHORTCUTS.toggleFavorite).toBe('L');
    expect(DEFAULT_DESKTOP_SHORTCUTS.toggleImmersive).toBe('F');

    const handlers = {
      onTogglePlay: vi.fn(),
      onNext: vi.fn(),
      onPrevious: vi.fn(),
      onVolumeUp: vi.fn(),
      onVolumeDown: vi.fn(),
      onToggleMute: vi.fn(),
      onToggleFavorite: vi.fn(),
      onToggleImmersive: vi.fn(),
      onFocusSearch: vi.fn(),
      onToggleFullscreen: vi.fn(),
      onEscape: vi.fn(),
      onHistoryBack: vi.fn(),
      onHistoryForward: vi.fn(),
    };

    const mkEvt = (key: string, extra: Record<string, unknown> = {}) => ({
      key,
      code: key === ' ' ? 'Space' : `Key${key.toUpperCase()}`,
      ctrlKey: false,
      metaKey: false,
      altKey: false,
      shiftKey: false,
      target: { tagName: 'DIV', isContentEditable: false } as unknown as EventTarget,
      preventDefault: vi.fn(),
      ...extra,
    });

    expect(dispatchDesktopKeydown(mkEvt('m'), handlers)).toBe(true);
    expect(handlers.onToggleMute).toHaveBeenCalledTimes(1);

    expect(dispatchDesktopKeydown(mkEvt('l'), handlers)).toBe(true);
    expect(handlers.onToggleFavorite).toHaveBeenCalledTimes(1);

    expect(dispatchDesktopKeydown(mkEvt('f'), handlers)).toBe(true);
    expect(handlers.onToggleImmersive).toHaveBeenCalledTimes(1);

    expect(dispatchDesktopKeydown(mkEvt('ArrowUp', { code: 'ArrowUp' }), handlers)).toBe(true);
    expect(handlers.onVolumeUp).toHaveBeenCalledTimes(1);

    expect(dispatchDesktopKeydown(mkEvt('ArrowRight', { code: 'ArrowRight', shiftKey: true }), handlers)).toBe(true);
    expect(handlers.onNext).toHaveBeenCalledTimes(1);

    // Must ignore single-key shortcuts inside editable inputs!
    const inputTarget = { tagName: 'INPUT', isContentEditable: false } as unknown as EventTarget;
    expect(dispatchDesktopKeydown(mkEvt('m', { target: inputTarget }), handlers)).toBe(false);
    expect(dispatchDesktopKeydown(mkEvt('l', { target: inputTarget }), handlers)).toBe(false);
    expect(dispatchDesktopKeydown(mkEvt('f', { target: inputTarget }), handlers)).toBe(false);
    expect(handlers.onToggleMute).toHaveBeenCalledTimes(1);
    expect(handlers.onToggleFavorite).toHaveBeenCalledTimes(1);
    expect(handlers.onToggleImmersive).toHaveBeenCalledTimes(1);
  });

  it('5. Verifies Issue #87 100% 3-locale i18n key parity across zh-CN, zh-TW, and en', () => {
    const cnKeys = Object.keys(zhCN).sort();
    const twKeys = Object.keys(zhTW).sort();
    const enKeys = Object.keys(enUS).sort();

    expect(twKeys).toEqual(cnKeys);
    expect(enKeys).toEqual(cnKeys);
    expect(enUS['search.allSources']).toBe('All Sources');
    expect(enUS['signalChain.title']).toBe('Audio Signal Chain');
    expect(enUS['lyrics.copyBilingual']).toBe('Copy Bilingual');
    expect(zhTW['desktop.settings.gravity3dParallax']).toContain('3D');
  });

  it('6. Compiles all touched Vue SFCs cleanly, guards Chromium 80+ CSS, and aligns all 4-platform descriptors to 2.8.7-beta.7 (99)', () => {
    const sfcs = [
      'src/desktop/DesktopSearchPopover.vue',
      'src/desktop/views/DesktopSearchView.vue',
      'src/views/SearchView.vue',
      'src/components/FluidCoverBackground.vue',
      'src/components/AudioSignalChainSheet.vue',
      'src/components/KrcLyricsView.vue',
      'src/components/LyricAppearancePopover.vue',
      'src/components/CoverFlowStage.vue',
      'src/components/FoliaCanvasMosaicStage.vue',
      'src/components/FoliaPortraitWallStage.vue',
      'src/components/NowPlayingSheet.vue',
      'src/components/SettingsTabPanel.vue',
      'src/desktop/DesktopImmersiveStage.vue',
      'src/desktop/DesktopPlayerDock.vue',
      'src/desktop/DesktopShell.vue',
      'src/desktop/views/DesktopSettingsView.vue',
    ];
    for (const rel of sfcs) {
      const parsed = parse(readText(rel), { filename: rel });
      expect(parsed.errors, `SFC parse errors in ${rel}`).toEqual([]);
    }

    // Chromium 80+ CSS guard on apple-native-glass.css
    const glassCss = readText('src/styles/apple-native-glass.css');
    expect(glassCss).toContain('.lg-spotlight-surface');
    expect(glassCss).not.toMatch(/oklch\(|oklab\(|color-mix\(/);

    // 4-platform version alignment
    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.3');
    const pkg = JSON.parse(readText('package.json'));
    const tauri = JSON.parse(readText('src-tauri/tauri.conf.json'));
    const cargo = readText('src-tauri/Cargo.toml');
    const cargoLock = readText('src-tauri/Cargo.lock');
    const gradle = readText('android/app/build.gradle');
    const pbx = readText('ios/App/App.xcodeproj/project.pbxproj');
    const changelog = readText('CHANGELOG.md');
    const desktopChangelog = readText('CHANGELOG-DESKTOP.md');

    expect(pkg.version).toBe('2.9.0-beta.3');
    expect(tauri.version).toBe('2.9.0-beta.3');
    expect(cargo).toContain('version = "2.9.0-beta.3"');
    expect(cargoLock).toContain('name = "melune-desktop"\nversion = "2.9.0-beta.3"');
    expect(gradle).toContain('versionCode 104');
    expect(gradle).toContain('versionName "2.9.0-beta.3"');
    expect(pbx).toContain('CURRENT_PROJECT_VERSION = 104;');
    expect(pbx).toContain('MARKETING_VERSION = 2.9.0-beta.3;');
    expect(changelog).toContain('## v2.8.7-beta.7');
    expect(desktopChangelog).toContain('## desktop-v2.8.7-beta.7');
  });
});
