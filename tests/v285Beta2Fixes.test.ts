import { describe, expect, it, vi, beforeEach, afterEach } from 'vitest';
import { readFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import {
  stripFocusVisibleFromSelectorLists,
  transformCssForLegacyWebView,
} from '../scripts/legacyWebViewCssPlugin';
import {
  resolveCanvasLyricMetrics,
  resolveLyricHighlightRgb,
  layoutLyricLines,
} from '@/utils/lyricCanvasEngine';
import {
  parseLrcText,
  parseNeteaseYrcText,
  fetchLyricsForSong,
  clearLyricsCache,
} from '@/services/playback/krcParser';
import { buildPersistedQueueSnapshot } from '@/stores/player';
import { useDailyDislike } from '@/composables/useDailyDislike';
import { useUiStore } from '@/stores/ui';
import { kugouApi } from '@/services/kugou/kugouEngine';
import * as echoHttp from '@/native/echoHttp';

const rootDir = resolve(__dirname, '..');
const readText = (rel: string) => readFileSync(resolve(rootDir, rel), 'utf8');

describe('MELUNE v2.8.5-beta.2 Cross-Platform Fixes & Ecosystem Upgrades', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
    clearLyricsCache();
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.useRealTimers();
  });

  it('macOS Tahoe polish: centered traffic lights, clean titlebar, stage inset, template tray & transparent-corner icns', () => {
    const macConf = JSON.parse(readText('src-tauri/tauri.macos.conf.json'));
    expect(macConf.app.windows[0].trafficLightPosition).toEqual({ x: 16, y: 21 });

    const titlebar = readText('src/desktop/DesktopTitlebar.vue');
    expect(titlebar).toContain('isMac');
    expect(titlebar).toContain('pl-[80px]');

    const stage = readText('src/desktop/DesktopImmersiveStage.vue');
    expect(stage).toContain('needsMacTrafficInset');
    expect(stage).toContain('pl-[96px]');

    const libRs = readText('src-tauri/src/lib.rs');
    expect(libRs).toContain('tray-macos-template.png');
    expect(libRs).toContain('.icon_as_template(true)');
    expect(libRs).toContain('desktop.windowGeometry.mini.v1');
    expect(libRs).toContain('desktop.windowGeometry.lyrics.v1');
    expect(libRs).toContain('clamp_window_rect_to_monitors');

    expect(existsSync(resolve(rootDir, 'src-tauri/icons/tray-macos-template.png'))).toBe(true);
    const icnsBuf = readFileSync(resolve(rootDir, 'src-tauri/icons/icon.icns'));
    expect(icnsBuf.subarray(0, 4).toString('ascii')).toBe('icns');
    expect(icnsBuf.length).toBeGreaterThan(20_000);
  });

  it('Android TV focus & boot-rescue: strips :focus-visible from comma lists and never wipes #app on legacy probe errors', () => {
    const tvCss = readText('src/tv/tv-stage.css').replace(/\/\*[\s\S]*?\*\//g, '');
    expect(tvCss).not.toContain(':focus-visible');
    expect(tvCss).toContain('.is-tv-focused');

    const stripped = stripFocusVisibleFromSelectorLists(
      '.btn:focus-visible, .btn.is-tv-focused { outline: 3px solid #fff; }',
    );
    expect(stripped).not.toContain(':focus-visible');
    expect(stripped).toContain('.btn:focus');

    const legacyTransformed = transformCssForLegacyWebView(
      '.tv-card:focus-visible,.tv-card.is-tv-focused{outline:3px solid #fff}',
    );
    expect(legacyTransformed).not.toContain(':focus-visible');

    const tvShell = readText('src/tv/TvShell.vue');
    expect(tvShell).toContain('onFocusChange');
    expect(tvShell).toContain('data-tv-key-legend');

    const indexHtml = readText('index.html');
    expect(indexHtml).toContain('__MELUNE_CLEAR_BOOT_RESCUE__');
    expect(indexHtml).toContain('melune-boot-rescue');
    expect(indexHtml).not.toContain("app.innerHTML =");

    const mainAct = readText('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    expect(mainAct).toContain('KEYCODE_MEDIA_PLAY');
    expect(mainAct).toContain('KEYCODE_MEDIA_PAUSE');
    expect(mainAct).toContain('wv.isFocusable = true');
  });

  it('Desktop locate FAB teleports into [data-desktop-rounded-canvas] so it never scrolls with song rows', () => {
    const tableVue = readText('src/desktop/DesktopSongTable.vue');
    expect(tableVue).toContain('<Teleport');
    expect(tableVue).toContain('[data-desktop-rounded-canvas]');
    expect(tableVue).not.toContain('data-row-quick-dislike');
  });

  it('Issue #27: Daily Recommend dislike moves to secondary menus with 4.8s delayed API commit & 5s clickable Undo', async () => {
    vi.useFakeTimers();
    const dislikeSpy = vi
      .spyOn(kugouApi, 'dislikeDailyRecommendSong')
      .mockResolvedValue({ ok: true, usedEndpoint: 'mock' } as any);

    const daily = useDailyDislike();
    daily.resetForTest();
    const ui = useUiStore();
    const song = {
      id: 'daily-1',
      hash: 'HASH_DAILY_1',
      title: 'Test Track',
      artist: 'Artist',
      album: '',
      duration: 210,
      coverUrl: '',
    };

    let restoredId = '';
    await daily.markNotInterested(song, {
      onRestore: (s) => {
        restoredId = s.id;
      },
    });

    // Hidden immediately, toast offers Undo, official API NOT called yet
    expect(daily.filterDailySongs([song])).toHaveLength(0);
    expect(ui.toastActionLabel).toBe('撤销');
    expect(dislikeSpy).not.toHaveBeenCalled();

    // Clicking Undo cancels official submission and restores track cleanly
    ui.triggerToastAction();
    expect(restoredId).toBe('daily-1');
    expect(daily.filterDailySongs([song])).toHaveLength(1);

    vi.advanceTimersByTime(6000);
    expect(dislikeSpy).not.toHaveBeenCalled();

    // Marking again WITHOUT clicking Undo commits to KuGou after 4.8s
    await daily.markNotInterested(song);
    vi.advanceTimersByTime(5000);
    expect(dislikeSpy).toHaveBeenCalledTimes(1);

    expect(readText('src/components/SongRow.vue')).not.toContain('data-song-dislike-btn');
    expect(readText('src/components/SongActionSheet.vue')).toContain('data-song-action-dislike');
    expect(readText('src/desktop/DesktopContextMenu.vue')).toContain('data-desktop-ctx-dislike');
  });

  it('Issue #31: Lyric canvas engine supports fontFamily, lineSpacing, align override, and highlightColor RGB', () => {
    const compact = resolveCanvasLyricMetrics({
      fontSize: 'standard',
      fontFamily: 'lxgw',
      lineSpacing: 'compact',
      viewportHeight: 720,
    });
    const relaxed = resolveCanvasLyricMetrics({
      fontSize: 'standard',
      fontFamily: 'lxgw',
      lineSpacing: 'relaxed',
      viewportHeight: 720,
    });
    expect(compact.mainFont).toContain('LXGW WenKai');
    expect(relaxed.lineGap).toBeGreaterThan(compact.lineGap);
    expect(relaxed.mainLineHeight).toBeGreaterThan(compact.mainLineHeight);

    expect(resolveLyricHighlightRgb('gold', 'dark')).toBe('255, 214, 10');
    expect(resolveLyricHighlightRgb('cyan', 'dark')).toBe('100, 210, 255');
    expect(resolveLyricHighlightRgb('accent', 'dark', '#3456be')).toBe('52, 86, 190');

    const lines = [{ startMs: 0, endMs: 3000, text: 'Hello' }];
    const measure = (text: string) => text.length * 10;
    const leftDoc = layoutLyricLines(
      lines,
      { viewportWidth: 400, viewportHeight: 600, fontSize: 'standard', align: 'left', centered: true, showTranslation: false },
      measure,
    );
    const centerDoc = layoutLyricLines(
      lines,
      { viewportWidth: 400, viewportHeight: 600, fontSize: 'standard', align: 'center', centered: false, showTranslation: false },
      measure,
    );
    expect(centerDoc.lines[0].mainRows[0].x).toBeGreaterThan(leftDoc.lines[0].mainRows[0].x);
    expect(existsSync(resolve(rootDir, 'src/components/LyricAppearancePopover.vue'))).toBe(true);
  });

  it('NetEase lyric sync: parses YRC word-by-word, applies LRC [offset], merges translations within ±250ms, and prioritizes ncmId', async () => {
    // 1. LRC [offset:+500] shifts timestamps 500ms earlier + ±250ms fuzzy translation merge
    const lrc = '[offset:+500]\n[00:10.00]First line\n[00:15.00]Second line';
    const tlrc = '[00:10.12]第一句翻译\n[00:14.88]第二句翻译';
    const parsedLrc = parseLrcText(lrc, tlrc, 'netease');
    expect(parsedLrc.lines).toHaveLength(2);
    expect(parsedLrc.lines[0].startMs).toBe(9500);
    expect(parsedLrc.lines[0].translation).toBe('第一句翻译');
    expect(parsedLrc.lines[1].translation).toBe('第二句翻译');

    // 2. Native NetEase YRC word-level parser
    const yrc =
      '{"t":0,"c":[{"tx":"作词: 测试"}]}\n' +
      '[12000,2400](12000,600,0)你(12600,800,0)好(13400,1000,0)世界';
    const ytlrc = '[00:12.10]Hello World';
    const parsedYrc = parseNeteaseYrcText(yrc, ytlrc);
    expect(parsedYrc.source).toBe('netease');
    expect(parsedYrc.hasWordTiming).toBe(true);
    expect(parsedYrc.lines).toHaveLength(1);
    expect(parsedYrc.lines[0].text).toBe('你好世界');
    expect(parsedYrc.lines[0].words).toHaveLength(3);
    expect(parsedYrc.lines[0].words?.[1].startMs).toBe(12600);
    expect(parsedYrc.lines[0].translation).toBe('Hello World');

    // 3. Strict same-source priority for ncm_<id> skips KuGou when NetEase lyric succeeds
    const kugouSpy = vi.spyOn(kugouApi, 'searchLyric');
    const httpSpy = vi.spyOn(echoHttp, 'nativeHttpRequest').mockResolvedValue({
      status: 200,
      url: 'https://music.163.com/api/song/lyric/new?id=186016',
      headers: {},
      setCookies: [],
      bodyEncoding: 'utf8',
      body: JSON.stringify({
        yrc: { lyric: yrc },
        ytlrc: { lyric: ytlrc },
      }),
    });

    const ncmSong = {
      id: 'ncm_186016',
      hash: '',
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      duration: 269,
      coverUrl: '',
    };
    const res = await fetchLyricsForSong(ncmSong);
    expect(res.source).toBe('netease');
    expect(res.hasWordTiming).toBe(true);
    expect(httpSpy).toHaveBeenCalledWith(expect.objectContaining({ url: expect.stringContaining('id=186016') }));
    expect(kugouSpy).not.toHaveBeenCalled();
  });

  it('Discussion #17: preserves centered queue window + playback position across restarts and wires Android AVRCP car lyrics', () => {
    const songs = Array.from({ length: 500 }, (_, i) => ({
      id: `track-${i}`,
      hash: `H${i}`,
      title: `Song ${i}`,
      artist: 'Artist',
      album: 'Album',
      duration: 240,
      coverUrl: '',
    }));

    const snap = buildPersistedQueueSnapshot(songs, 380, 'sequence', 84_500, 240_000, 300);
    expect(snap.queue).toHaveLength(300);
    expect(snap.queue[snap.currentIndex]?.id).toBe('track-380');
    expect(snap.currentTimeMs).toBe(84_500);

    // Near EOF (< 3s left) resets saved position cleanly to 0
    const nearEnd = buildPersistedQueueSnapshot(songs.slice(0, 10), 2, 'sequence', 238_500, 240_000, 300);
    expect(nearEnd.currentTimeMs).toBe(0);

    const svcKt = readText('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(svcKt).toContain('fun setBluetoothCarLyrics');
    expect(svcKt).toContain('isBluetoothAudioSinkConnected');
    expect(readText('src/components/SettingsTabPanel.vue')).toContain('data-bluetooth-car-lyrics-setting');
  });

  it('Issues #32, #29 & Collected Playlists: Car covers, Desktop silent cover hydration + local favorites, and list_create_gid', () => {
    const carShell = readText('src/car/CarShell.vue');
    expect(carShell).toContain('t.coverDataUrl || t.coverUrl');
    expect(carShell).toContain('requestLocalAudioPermission');

    const localView = readText('src/desktop/views/DesktopLocalMusicView.vue');
    expect(localView).toContain("id: 'favorites'");
    expect(localView).toContain('本地喜欢');
    expect(localView).toContain('{ silent: true }');

    const desktopPl = readText('src/desktop/views/DesktopPlaylistView.vue');
    expect(desktopPl).toContain('player.localFavorites');

    const kugouEngine = readText('src/services/kugou/kugouEngine.ts');
    expect(kugouEngine).toContain('createGid');
    expect(kugouEngine).toContain('list_create_gid');
  });

  it('iPadOS shortcuts, iOS 1-tap install page, AltStore source publishing, and README public beta banner', () => {
    const appShell = readText('src/layouts/AppShell.vue');
    expect(appShell).toContain('onTabletHardwareKeydown');

    const iosHtml = readText('docs/ios-install.html');
    expect(iosHtml).toContain('sidestore://source?url=');
    expect(iosHtml).toContain('altstore://source?url=');
    expect(iosHtml).toContain('apple-magnifier://install?url=');
    expect(iosHtml).toContain('altstore-source.json');

    expect(existsSync(resolve(rootDir, 'docs/IOS_INSTALL_GUIDE.md'))).toBe(true);
    expect(existsSync(resolve(rootDir, 'docs/icons/melune-icon-1024.png'))).toBe(true);

    const iosYml = readText('.github/workflows/ios-build.yml');
    expect(iosYml).toContain('altstore-source.json');
    expect(iosYml).toContain('purge.jsdelivr.net/gh/${{ github.repository }}@updates/altstore-source.json');
  });
});
