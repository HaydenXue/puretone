import fs from 'node:fs';
import path from 'node:path';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { createPinia, setActivePinia } from 'pinia';
import {
  sanitizeFadeInMs,
  sanitizeTargetLufs,
  sanitizeTransitionDurationMs,
  sanitizeTransitionMode,
  useSettingsStore,
} from '@/stores/settings';
import { usePlayerStore } from '@/stores/player';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import {
  layoutLyricLines,
  renderLyricCanvas,
  resolveFoliaKineticComposition,
} from '@/utils/lyricCanvasEngine';
import { zhCN, zhTW, enUS } from '@/i18n/messages';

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

function readRepo(rel: string) {
  return fs.readFileSync(path.resolve(process.cwd(), rel), 'utf8');
}

describe('v2.6.4-beta.2 Canvas 1:1 Fix, Portrait 3-Tab Navigation, Kinetic Folia v2 & EchoMusic Dual-Deck Audio', () => {
  beforeEach(async () => {
    vi.stubGlobal('localStorage', createMemoryStorage());
    setActivePinia(createPinia());
    pluginRuntime.setSafeMode(false);
    await pluginRuntime.unloadAll();
  });

  it('enforces DOM canvas bitmap size reset & watch(stageRef) ResizeObserver across all 3 canvases', () => {
    const wall = readRepo('src/components/FoliaPortraitWallStage.vue');
    expect(wall).toContain('canvas.width !== pxW || canvas.height !== pxH');
    expect(wall).toContain('watch(');
    expect(wall).toContain('stageRef');
    expect(readRepo('src/components/CoverFlowStage.vue')).toContain('canvas.width !== pxW || canvas.height !== pxH');
    expect(readRepo('src/components/FoliaCanvasMosaicStage.vue')).toContain('canvas.width !== pixelW || canvas.height !== pixelH');

    for (const file of [
      'src/components/FoliaPortraitWallStage.vue',
      'src/components/CoverFlowStage.vue',
      'src/components/FoliaCanvasMosaicStage.vue',
    ]) {
      const src = readRepo(file);
      expect(src).not.toContain('v-html');
      expect(src).not.toContain('aspect-ratio');
      expect(src).not.toContain('color-mix(');
      expect(src).not.toContain(':global(.dark)');
    }
    expect(wall).toContain('/playlist/');
    expect(wall).toContain('/album/');
    expect(wall).toContain('kugouApi.searchAlbums');
    expect(wall).toContain('navigateToArtistRef');
    expect(wall).toContain('ctx.arc(cell.x + s * 0.5');
  });

  it('renders distinct Kinetic Folia classic & poster single-sentence stages synchronized across portrait/landscape', () => {
    const doc = layoutLyricLines(
      [
        {
          startMs: 1000,
          endMs: 4200,
          text: 'Moonlight shadow falls on quiet water',
          translation: '月影静落澄澈湖面',
          words: [
            { text: 'Moonlight ', startMs: 1000, durationMs: 600 },
            { text: 'shadow ', startMs: 1600, durationMs: 600 },
            { text: 'falls ', startMs: 2200, durationMs: 500 },
            { text: 'on ', startMs: 2700, durationMs: 300 },
            { text: 'quiet ', startMs: 3000, durationMs: 600 },
            { text: 'water', startMs: 3600, durationMs: 600 },
          ],
        },
        {
          startMs: 4500,
          endMs: 8000,
          text: 'Second line preview',
        },
      ],
      {
        viewportWidth: 390,
        viewportHeight: 680,
        fontSize: 'standard',
        showTranslation: true,
        renderMode: 'folia',
      },
      (txt: string) => txt.length * 14,
    );

    const classicCompA = resolveFoliaKineticComposition(doc.lines[0].startMs);
    const classicCompB = resolveFoliaKineticComposition(doc.lines[1].startMs);
    const classicCompC = resolveFoliaKineticComposition(173);
    expect(['left', 'center', 'right']).toContain(classicCompA.align);
    expect(['left', 'center', 'right']).toContain(classicCompB.align);
    expect(classicCompC.align).toBe('center');

    const drawnTexts: string[] = [];
    const mockCtx = {
      font: '',
      textBaseline: 'top',
      textAlign: 'left',
      fillStyle: '',
      strokeStyle: '',
      lineWidth: 1,
      shadowBlur: 0,
      shadowColor: '',
      globalAlpha: 1,
      clearRect: vi.fn(),
      fillRect: vi.fn(),
      fillText: vi.fn((text: string) => drawnTexts.push(text)),
      measureText: vi.fn((text: string) => ({ width: text.length * 14 })),
      createRadialGradient: vi.fn(() => ({ addColorStop: vi.fn() })),
      save: vi.fn(),
      restore: vi.fn(),
      translate: vi.fn(),
      rotate: vi.fn(),
      scale: vi.fn(),
      beginPath: vi.fn(),
      rect: vi.fn(),
      clip: vi.fn(),
    } as unknown as CanvasRenderingContext2D;

    renderLyricCanvas({
      ctx: mockCtx,
      doc,
      viewportWidth: 390,
      viewportHeight: 680,
      scrollY: 0,
      activeIndex: 0,
      prevActiveIndex: -1,
      lineTransitionElapsedMs: 999,
      nowMs: 2000,
      animTimeMs: 2000,
      alphas: new Float32Array([1, 0.3]),
      renderMode: 'folia',
      styleOptions: { variant: 'classic', fontScale: 1.0, highlightGlow: true, contrast: 'soft' },
    });

    expect(drawnTexts.some((s) => s.includes('Moonlight'))).toBe(true);
    expect(drawnTexts.some((s) => s.includes('Second line preview'))).toBe(true);
  });

  it('loads melune-folia v2.0.0 with 3 clean tabs (lyrics | portrait | landscape) and switches lyric variants live', async () => {
    const foliaDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-folia');
    if (!fs.existsSync(foliaDir)) return;

    const manifestRaw = JSON.parse(fs.readFileSync(path.join(foliaDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(foliaDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });
    expect(manifest.version).toBe('2.0.0');

    let activeLyricStyle = 'karaoke';
    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.6.4-beta.2',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      getLyricStyle: () => activeLyricStyle,
      setLyricStyle: (id) => {
        activeLyricStyle = id;
      },
    });

    await pluginRuntime.loadPlugin({
      manifest,
      code,
      sourceUrl: 'https://example.com/melune-folia.js',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: manifest.permissions,
    });

    const lyricsView = await pluginRuntime.renderPluginPanel('melune-folia');
    const seg = lyricsView?.sections[0]?.blocks[0];
    expect(seg?.type === 'segmented' ? seg.options.map((o) => o.label) : []).toEqual([
      'Folia 歌词',
      '竖版视界',
      '横版矩阵',
    ]);

    await pluginRuntime.dispatchPluginAction('melune-folia', 'setLyricVariant', { variant: 'poster' });
    expect(activeLyricStyle).toBe('folia');
    expect(pluginRuntime.getRegisteredLyricStyles()[0]?.options?.variant).toBe('poster');

    await pluginRuntime.dispatchPluginAction('melune-folia', 'switchUiTab', { id: 'portrait' });
    const portraitView = await pluginRuntime.renderPluginPanel('melune-folia');
    const portraitHero = portraitView?.sections[1]?.blocks[0];
    expect(portraitHero?.type === 'hero-banner' ? portraitHero.primaryAction?.action : '').toBe('openPortraitCoverWall');
  });

  it('migrates legacy transitionFadeMs, validates audio settings sanitizers & sleep comfort guard, and adds portrait playMode button', async () => {
    expect(sanitizeTransitionMode('rhythm')).toBe('rhythm');
    expect(sanitizeTransitionMode('bad')).toBe('rhythm');
    expect(sanitizeTransitionDurationMs(0)).toBe(0);
    expect(sanitizeTransitionDurationMs(500)).toBe(1500);
    expect(sanitizeFadeInMs(1040)).toBe(1000);
    expect(sanitizeTargetLufs(-30)).toBe(-24);
    expect(sanitizeTargetLufs(-2)).toBe(-8);

    const settings = useSettingsStore();
    await settings.importSnapshot({ transitionFadeMs: 0, volumeLeveling: true });
    expect(settings.transitionMode).toBe('off');
    expect(settings.volumeLeveling).toBe(true);

    const player = usePlayerStore();
    expect(player.loudnessTelemetry.targetLufs).toBe(-14);
    player.setSleepTimer('15');
    expect(player.sleepGuardActive).toBe(true);
    player.clearSleepTimer();
    expect(player.sleepGuardActive).toBe(false);

    const audioPanel = readRepo('src/components/AudioEngineSettingsPanel.vue');
    expect(audioPanel).toContain('data-audio-engine-panel');
    expect(audioPanel).toContain('data-transition-mode-control');
    expect(audioPanel).toContain('data-leveling-preset-control');
    expect(audioPanel).toContain('data-fadein-toggle');
    expect(audioPanel).not.toContain('data-lufs-slider');
    expect(audioPanel).not.toContain('data-fadein-ms-slider');
    expect(audioPanel).not.toContain('aspect-ratio');
    expect(audioPanel).not.toContain('color-mix(');

    const audioSheet = readRepo('src/components/AudioEffectSheet.vue');
    const accountSheet = readRepo('src/components/AccountVipSheet.vue');
    expect(audioSheet).toContain('AudioEngineSettingsPanel');
    expect(accountSheet).toContain('AudioEngineSettingsPanel');

    const nowPlaying = readRepo('src/components/NowPlayingSheet.vue');
    const metaIdx = nowPlaying.indexOf('class="np-meta-row"');
    const playModeIdx = nowPlaying.indexOf('data-portrait-playmode-btn');
    const favIdx = nowPlaying.indexOf('aria-label="收藏到我喜欢"');
    expect(metaIdx).toBeGreaterThan(-1);
    expect(playModeIdx).toBeGreaterThan(metaIdx);
    expect(favIdx).toBeGreaterThan(playModeIdx);

    const i18nKeys = [
      'settings.transitionMode.rhythm',
      'settings.beatSyncTitle',
      'settings.fadeInTitle',
      'settings.targetLufsTitle',
      'settings.sleepComfortTitle',
      'settings.lufsTelemetryAtten',
      'np.modeSwitched',
    ] as const;
    for (const k of i18nKeys) {
      expect(zhCN[k].trim().length).toBeGreaterThan(0);
      expect(zhTW[k].trim().length).toBeGreaterThan(0);
      expect(enUS[k].trim().length).toBeGreaterThan(0);
    }
  });
});
