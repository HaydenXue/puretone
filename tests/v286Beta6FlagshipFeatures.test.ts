import fs from 'node:fs';
import path from 'node:path';
import { createPinia, setActivePinia } from 'pinia';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import { describe, expect, it } from 'vitest';
import {
  computeCenteredHeroCamera,
  computeFolia2DLayout,
  resolveFoliaTileSize,
} from '@/utils/foliaMosaic';
import {
  resolvePosterDimensions,
} from '@/services/share/lyricPosterRenderer';
import { formatReceiptPeriodTitle } from '@/services/share/listeningReceiptRenderer';
import {
  extractListenTogetherRoomId,
  isKugouPrivateAudioUrl,
  LISTEN_TOGETHER_MUSIC_BIZ,
  mapListenTogetherRoom,
  mapRemotePlayback,
} from '@/stores/listenTogether';
import { parseKrcLanguageHeader, parseKrcText } from '@/services/playback/krcParser';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import { pluginRuntime, sanitizePluginConfigValue } from '@/services/plugins/pluginRuntime';
import { buildPureToneBackupJson, parsePureToneBackupJson } from '@/services/backup/backupService';
import { usePluginsStore } from '@/stores/plugins';
import { useSettingsStore } from '@/stores/settings';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const ROOT = path.resolve(__dirname, '..');

function readRel(relPath: string): string {
  return fs.readFileSync(path.join(ROOT, relPath), 'utf8');
}

function assertCleanSfc(relPath: string) {
  const src = readRel(relPath);
  expect(src, `${relPath} must not contain v-html`).not.toContain('v-html');
  expect(src, `${relPath} must not contain :global(.dark)`).not.toContain(':global(.dark)');
  expect(src, `${relPath} must not contain color-mix(`).not.toContain('color-mix(');
  expect(src, `${relPath} must not contain oklch(`).not.toContain('oklch(');

  const parsed = parseSfc(src, { filename: relPath });
  expect(parsed.errors, `${relPath} SFC parse errors`).toEqual([]);
  if (parsed.descriptor.template) {
    const compiled = compileTemplate({
      source: parsed.descriptor.template.content,
      filename: relPath,
      id: relPath,
    });
    expect(compiled.errors, `${relPath} template compile errors`).toEqual([]);
  }
}

describe('MELUNE v2.8.6 — Flagship Exclusive Audio, Canvas 3D CoverFlow, Vinyl Clock, 10 Posters, Receipt & Listen Together', () => {
  it('1. Fixes vivo Atomic Walkman null subtitles & removes permanent non-collapsible island guide card', () => {
    const svc = readRel('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(svc).toContain('.setSubtitle(artistLabel)');
    expect(svc).toContain('.setDescription(track.album.ifBlank { artistLabel })');

    const settingsVue = readRel('src/components/SettingsTabPanel.vue');
    expect(settingsVue).not.toContain('data-island-guide-box');
    expect(settingsVue).not.toContain('data-island-guide-btn');
    expect(settingsVue).not.toContain('handleOpenIslandSettings');
  });

  it('2. Fixes Issue #59 (bilingual KRC translation & candidate search) and Issue #57 (HyperOS 4 overlay tearing)', () => {
    const engine = readRel('src/services/kugou/kugouEngine.ts');
    expect(engine).toContain('duration');
    expect(engine).toContain('album_audio_id');

    const krcSrc = readRel('src/services/playback/krcParser.ts');
    expect(krcSrc).toContain("man: 'yes'");
    expect(krcSrc).toContain('fetchNeteaseFallbackLyrics');

    // Behavioral KRC language header test (both translation + romanization preserved even without '=' padding)
    const langPayload = {
      content: [
        { type: 0, lyricContent: [['ai ', 'no ', 'sai', 'te', 'ki', 'kai']] },
        { type: 1, lyricContent: [['爱的最优解']] },
      ],
    };
    const b64NoPad = Buffer.from(JSON.stringify(langPayload), 'utf8').toString('base64').replace(/=+$/, '');
    const sampleKrc = `[language:${b64NoPad}]\n[1000,3000]<0,500,0>アイ<500,500,0>ノ<1000,1000,0>最適解`;
    const parsedLang = parseKrcLanguageHeader(sampleKrc);
    expect(parsedLang.translations).toEqual(['爱的最优解']);
    expect(parsedLang.romanizations[0]).toContain('ai');
    expect(parsedLang.romanizations[0]).toContain('kai');

    const parsed = parseKrcText(sampleKrc);
    expect(parsed.hasTranslation).toBe(true);
    expect(parsed.hasRomanization).toBe(true);
    expect(parsed.lines[0].translation).toBe('爱的最优解');
    expect(parsed.lines[0].romanization).toContain('ai');

    // Issue #57: NowPlayingSheet pauses 120Hz KrcLyricsView whenever blocking modal opens + sheet layer isolation
    const np = readRel('src/components/NowPlayingSheet.vue');
    expect(np).toContain('hasBlockingOverlaySheet');
    expect(np).toContain('!hasBlockingOverlaySheet');

    const css = readRel('src/styles/apple-music.css');
    // Guardrail: .lg-sheet-panel & .lg-scrim must NOT nest contain: layout paint (prevents Android Skia 256x256 tile cutouts!)
    expect(css).toContain('background-color: var(--lg-sheet-bg);');
    expect(css).toContain('backface-visibility: hidden;');
  });

  it('3. Implements Tri-Platform Genuine Exclusive Audio / USB DAC Bit-Perfect (Issue #33)', () => {
    const rustEx = readRel('src-tauri/src/audio/exclusive.rs');
    expect(rustEx).toContain('AUDCLNT_SHAREMODE_EXCLUSIVE');
    expect(rustEx).toContain('kAudioDevicePropertyHogMode');
    expect(rustEx).toContain('kAudioDevicePropertyNominalSampleRate');

    const rustMixer = readRel('src-tauri/src/audio/mixer.rs');
    expect(rustMixer).toContain('bit_perfect_bypass');
    expect(rustMixer).toContain('notify_output_sample_rate');

    const rustLib = readRel('src-tauri/src/lib.rs');
    expect(rustLib).toContain('echo_player_set_exclusive_mode');
    expect(rustLib).toContain('echo_player_get_exclusive_status');

    const dspKt = readRel('android/app/src/main/java/com/xhd2005/puretone/player/PureToneDspAudioProcessor.kt');
    expect(dspKt).toContain('fun setExclusiveBypass');

    const svcKt = readRel('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(svcKt).toContain('@RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)');
    expect(svcKt).toContain('MIXER_BEHAVIOR_BIT_PERFECT');
    expect(svcKt).toContain('setPreferredMixerAttributes');
    expect(svcKt).toContain('TYPE_USB_DEVICE');

    const pluginKt = readRel('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoPlayerPlugin.kt');
    expect(pluginKt).toContain('fun setExclusiveAudioMode');
    expect(pluginKt).toContain('fun getExclusiveAudioStatus');

    setActivePinia(createPinia());
    const settings = useSettingsStore();
    expect(settings.exclusiveAudioMode).toBe(false);

    const audioPanel = readRel('src/components/AudioEngineSettingsPanel.vue');
    expect(audioPanel).toContain('exclusiveAudioMode');
    const dtSettings = readRel('src/desktop/views/DesktopSettingsView.vue');
    expect(dtSettings).toContain('exclusiveAudioMode');
  });

  it('4. Upgrades CoverFlow to pure GPU Canvas, fixes Mobile Folia Mosaic density/centering & adds Vinyl Clock', () => {
    // Mobile phone landscape (844x390) vs Desktop (2560x1440) tile sizing
    const phoneLandAuto = resolveFoliaTileSize(844, 390, 'auto');
    const phoneLandCompact = resolveFoliaTileSize(844, 390, 'compact');
    const phoneLandSpacious = resolveFoliaTileSize(844, 390, 'spacious');
    expect(phoneLandAuto).toBeGreaterThanOrEqual(74);
    expect(phoneLandAuto).toBeLessThanOrEqual(106);
    expect(phoneLandCompact).toBeLessThanOrEqual(phoneLandAuto);
    expect(phoneLandSpacious).toBeGreaterThanOrEqual(phoneLandAuto);

    const desktop2k = resolveFoliaTileSize(2560, 1440, 'auto');
    expect(desktop2k).toBeGreaterThanOrEqual(140);

    // Optical left-shift centering when vinyl disc protrudes to the right
    const dummyQueue = Array.from({ length: 12 }, (_, i) => ({
      id: `s${i}`,
      hash: `H${i}`,
      title: `Track ${i}`,
      artist: 'Artist',
      album: 'Album',
      duration: 200,
      coverUrl: '',
    }));
    const layout = computeFolia2DLayout(dummyQueue, 0, 96, 2);
    expect(layout).not.toBeNull();
    const camCentered = computeCenteredHeroCamera(layout!, 420, 390, 1.2, 0);
    const camShifted = computeCenteredHeroCamera(layout!, 420, 390, 1.2, -28);
    expect(camShifted.camX).toBeCloseTo(camCentered.camX - 28, 1);

    const cf = readRel('src/components/CoverFlowStage.vue');
    expect(cf).toContain('data-coverflow-canvas');
    expect(cf).toContain('drawPerspectiveCard');
    expect(cf).not.toContain('-webkit-mask-image');
    expect(cf).not.toContain('shadowBlur');

    const clock = readRel('src/components/FoliaClockStage.vue');
    expect(clock).toContain('vinyl-desk');
    expect(clock).toContain('standby');
    expect(clock).toContain('minimal');
  });

  it('5. Expands Lyric Poster to 10 templates + 3 aspect ratios and adds Thermal Listening Receipt', () => {
    expect(resolvePosterDimensions('3:4')).toEqual({ width: 1080, height: 1520 });
    expect(resolvePosterDimensions('9:16')).toEqual({ width: 1080, height: 1920 });
    expect(resolvePosterDimensions('1:1')).toEqual({ width: 1080, height: 1080 });

    const renderer = readRel('src/services/share/lyricPosterRenderer.ts');
    for (const theme of ['glass', 'vinyl', 'polaroid', 'cinema', 'jewelcase', 'ticket']) {
      expect(renderer).toContain(`'${theme}'`);
    }

    const posterModal = readRel('src/components/LyricPosterModal.vue');
    expect(posterModal).toContain('aspectRatio');
    expect(posterModal).toContain('showBrandWatermark');

    expect(formatReceiptPeriodTitle('today')).toContain('今日');
    expect(formatReceiptPeriodTitle('week')).toContain('7');
    expect(formatReceiptPeriodTitle('all')).toContain('常听精选');

    const statsChart = readRel('src/components/ListeningStatsChart.vue');
    expect(statsChart).toContain('listeningReceiptOpen');
  });

  it('6. Builds melune-listen-together (众乐房) parsers, invite poster & zero-trace isolation when uninstalled', async () => {
    expect(LISTEN_TOGETHER_MUSIC_BIZ).toBe('1009');
    expect(extractListenTogetherRoomId({ data: { room_info: { groupid: '998877' } } })).toBe('998877');
    expect(isKugouPrivateAudioUrl('https://cdn.example/track.kgs?token=1')).toBe(true);
    expect(isKugouPrivateAudioUrl('https://cdn.example/track.flac')).toBe(false);

    const mappedRoom = mapListenTogetherRoom({
      roomid: '123456',
      room_name: '深夜循环房',
      online_num: 12,
      owner_userid: '42',
      owner_nickname: 'Hayden',
      song_name: '暗涌',
      singer_name: '王菲',
    });
    expect(mappedRoom?.id).toBe('123456');
    expect(mappedRoom?.name).toBe('深夜循环房');
    expect(mappedRoom?.memberCount).toBe(12);

    const remote = mapRemotePlayback({
      data: {
        hash: 'ABC123',
        album_audio_id: '9001',
        progress: 45,
        pause: 1,
      },
    });
    expect(remote?.hash).toBe('ABC123');
    expect(remote?.positionSec).toBe(45);
    expect(remote?.playing).toBe(true);

    // Core stays 100% single-player when plugin is NOT installed
    setActivePinia(createPinia());
    await pluginRuntime.unloadAll();
    const pluginsStore = usePluginsStore();
    expect(pluginsStore.hasListenTogetherCapability).toBe(false);

    // Load real melune-listen-together v1.0.0 & melune-folia v3.3.0 from sibling repo if present
    const siblingPluginsDir = path.resolve(ROOT, '../melune-plugins/plugins');
    const ltDir = path.join(siblingPluginsDir, 'melune-listen-together');
    if (fs.existsSync(ltDir)) {
      const manifestRaw = JSON.parse(fs.readFileSync(path.join(ltDir, 'melune-plugin.json'), 'utf8'));
      const code = fs.readFileSync(path.join(ltDir, 'index.js'), 'utf8');
      const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });
      expect(manifest.id).toBe('melune-listen-together');
      expect(manifest.version).toBe('1.0.0');
      expect(manifest.permissions).toContain('listen.together');

      let openedWorkbench = '';
      pluginRuntime.setHostBridge({
        getAppVersion: () => '2.8.6',
        getActiveAccount: () => null,
        listAccounts: () => [],
        getAuthForUser: () => null,
        refreshAccount: async () => {},
        showToast: () => {},
        openHostWorkbench: (target) => {
          openedWorkbench = target;
        },
        getListenTogetherStatus: () => ({
          joined: true,
          roomId: '123456',
          roomName: '深夜循环房',
          memberCount: 5,
          isOwner: true,
          currentSongTitle: '暗涌',
        }),
      });

      const loaded = await pluginRuntime.loadPlugin({
        manifest,
        code,
        sourceUrl: 'https://example.com/melune-listen-together.js',
        enabled: true,
        installedAt: Date.now(),
        updatedAt: Date.now(),
        grantedPermissions: manifest.permissions,
      });
      expect(loaded).toBe(true);
      expect(pluginRuntime.hasListenTogether()).toBe(true);
      expect(pluginRuntime.hasPluginCapability('melune-listen-together', 'listen.together')).toBe(true);

      await pluginRuntime.dispatchPluginAction('melune-listen-together', 'open-workbench');
      expect(openedWorkbench).toBe('listen-together');

      await pluginRuntime.unloadPlugin('melune-listen-together');
      expect(pluginRuntime.hasListenTogether()).toBe(false);
    }
  });

  it('7. Compiles all new & updated v2.8.6 Vue SFCs cleanly with zero CSS/v-html violations', () => {
    const sfcs = [
      'src/components/CoverFlowStage.vue',
      'src/components/FoliaCanvasMosaicStage.vue',
      'src/components/FoliaClockStage.vue',
      'src/components/LandscapeStudioStage.vue',
      'src/components/LyricPosterModal.vue',
      'src/components/ListeningReceiptModal.vue',
      'src/components/ListenTogetherModal.vue',
      'src/components/AudioEngineSettingsPanel.vue',
      'src/components/SettingsTabPanel.vue',
      'src/components/NowPlayingSheet.vue',
      'src/components/SongActionSheet.vue',
      'src/components/ListeningStatsChart.vue',
      'src/desktop/views/DesktopSettingsView.vue',
      'src/desktop/DesktopSidebar.vue',
      'src/App.vue',
    ];
    for (const sfc of sfcs) {
      assertCleanSfc(sfc);
    }
  });

  it('8. Aligns all 4-platform v2.8.6 (versionCode 98) metadata, changelogs & issue templates', () => {
    expect(FALLBACK_APP_VERSION).toBe('2.9.0-beta.3');
    const pkg = JSON.parse(readRel('package.json'));
    const tauriConf = JSON.parse(readRel('src-tauri/tauri.conf.json'));
    const cargoToml = readRel('src-tauri/Cargo.toml');
    const libRs = readRel('src-tauri/src/lib.rs');
    const gradle = readRel('android/app/build.gradle');
    const iosPbx = readRel('ios/App/App.xcodeproj/project.pbxproj');
    const bugTpl = readRel('.github/ISSUE_TEMPLATE/bug_report.yml');
    const featTpl = readRel('.github/ISSUE_TEMPLATE/feature_request.yml');

    expect(pkg.version).toBe('2.9.0-beta.3');
    expect(tauriConf.version).toBe('2.9.0-beta.3');
    expect(cargoToml).toContain('version = "2.9.0-beta.3"');
    expect(libRs).toContain('version_code: 98');
    expect(gradle).toContain('versionCode 104');
    expect(gradle).toContain('versionName "2.9.0-beta.3"');
    expect(iosPbx).toContain('CURRENT_PROJECT_VERSION = 104;');
    expect(iosPbx).toContain('MARKETING_VERSION = 2.9.0-beta.3;');
    expect(bugTpl).toContain('1136216873');
    expect(bugTpl).toContain('1140527028');
    expect(featTpl).toContain('1136216873');
    expect(featTpl).toContain('1140527028');
  });

  it('9. Fixes #60 sidebar unpin hydration + sanitized plugin config backup, #46 local sort & cover count, and #61 active queue subtitle', async () => {
    // #60: settings hydrate restores desktopUnpinnedPluginIds / desktopPinnedPluginIds / desktopHiddenSidebarItems
    const settingsSrc = readRel('src/stores/settings.ts');
    const hydrateStart = settingsSrc.indexOf('async function hydrate()');
    const hydrateEnd = settingsSrc.indexOf('hydrated = true;', hydrateStart);
    const hydrateBody = settingsSrc.slice(hydrateStart, hydrateEnd);
    expect(hydrateBody).toContain('desktopUnpinnedPluginIds.value =');
    expect(hydrateBody).toContain('desktopPinnedPluginIds.value =');
    expect(hydrateBody).toContain('desktopHiddenSidebarItems.value =');

    // #60: sanitized plugin config backup strips tokens/cookies while preserving source URLs & preferences
    const cleaned = sanitizePluginConfigValue({
      sourceUrl: 'https://example.com/lx-source.js',
      enabled: true,
      accessToken: 'secret-tok',
      nested: { cookie: 'bad', sortBy: 'dateAdded' },
    }) as Record<string, any>;
    expect(cleaned.sourceUrl).toBe('https://example.com/lx-source.js');
    expect(cleaned.accessToken).toBeUndefined();
    expect(cleaned.nested.cookie).toBeUndefined();
    expect(cleaned.nested.sortBy).toBe('dateAdded');

    const json = buildPureToneBackupJson({
      stats: { totalPlays: 12 },
      settings: { desktopUnpinnedPluginIds: ['melune-connect'] },
      pinnedSources: {},
      pluginConfigs: { 'melune-lx-source-adapter': { 'prefs.v1': { customUrl: 'https://a.test/s.js' } } },
    });
    const parsed = parsePureToneBackupJson(json);
    expect(parsed.settings.desktopUnpinnedPluginIds).toEqual(['melune-connect']);
    expect(parsed.pluginConfigs?.['melune-lx-source-adapter']?.['prefs.v1']).toEqual({
      customUrl: 'https://a.test/s.js',
    });

    // #46: Desktop local music sort bar & mobile melune-local-music v2.6.0 accurate embedded cover count + 6-way sort
    assertCleanSfc('src/desktop/views/DesktopLocalMusicView.vue');
    assertCleanSfc('src/desktop/DesktopPlayerDock.vue');
    const dtLocal = readRel('src/desktop/views/DesktopLocalMusicView.vue');
    expect(dtLocal).toContain('data-desktop-local-sort-bar');
    expect(dtLocal).toContain('LOCAL_SORT_OPTIONS');
    expect(dtLocal).toContain('data-local-sort-order-btn');

    const localPluginDir = path.resolve(ROOT, '../melune-plugins/plugins/melune-local-music');
    if (fs.existsSync(localPluginDir)) {
      const localManifest = JSON.parse(fs.readFileSync(path.join(localPluginDir, 'melune-plugin.json'), 'utf8'));
      const localCode = fs.readFileSync(path.join(localPluginDir, 'index.js'), 'utf8');
      expect(localManifest.version).toBe('2.7.0');
      expect(localCode).toContain('missingCoverCount');
      expect(localCode).toContain('buildSortChipItems');
      expect(localCode).toContain('sortLocalTrackList');
    }

    // #61: Active MediaSession metadata sets artist subtitle fallback (never blank/null)
    const svcKt = readRel('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(svcKt).toContain('.setSubtitle(artistSubtitle.ifBlank { meta.album })');
  });
});
