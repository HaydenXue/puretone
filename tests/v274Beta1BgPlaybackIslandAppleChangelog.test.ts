import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import {
  cleanChangelogLineText,
  extractVersionChangelog,
  parseStructuredChangelog,
} from '@/utils/changelogParser';
import {
  decidePlaybackRecovery,
  MAX_STREAM_RECOVERY_ATTEMPTS,
  START_OF_TRACK_THRESHOLD_MS,
} from '@/services/playback/playbackRecovery';
import { shouldCommitEdgeSwipeBack } from '@/composables/useEdgeSwipeBack';
import {
  sanitizeIslandCompactWidth,
  sanitizeIslandEngineMode,
  sanitizeIslandOffsetX,
  sanitizeIslandOffsetY,
  sanitizeIslandTextMode,
} from '@/stores/settings';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const rootDir = path.resolve(__dirname, '..');
const read = (rel: string) => fs.readFileSync(path.join(rootDir, rel), 'utf-8');

describe('MELUNE v2.7.4-beta.1 — 5-Pillar Architecture & Guardrails', () => {
  it('Pillar 1: ComplianceDisclaimerModal & .lg-dialog use pure opacity fade with zero transform/scale flicker', () => {
    const css = read('src/styles/apple-music.css');
    const dialogMatch = css.match(/\.lg-dialog-enter-active[\s\S]*?(?=\/\* Generic fade \*\/)/);
    expect(dialogMatch).toBeTruthy();
    const dialogBlock = dialogMatch![0];
    expect(dialogBlock).toContain('opacity');
    expect(dialogBlock).not.toContain('transform');
    expect(dialogBlock).not.toContain('scale3d');
    expect(dialogBlock).not.toContain('translate3d');

    const modal = read('src/components/ComplianceDisclaimerModal.vue');
    expect(modal).toContain('<Transition name="lg-dialog" appear>');
    expect(modal).toContain('contain: layout paint style');
    expect(modal).not.toContain('shadow-2xl');

    const settingsPanel = read('src/components/SettingsTabPanel.vue');
    expect(settingsPanel).toContain('data-open-compliance-btn');
    expect(settingsPanel).toContain('@click="openComplianceReview"');
    expect(settingsPanel).toContain('function openComplianceReview()');
    expect(settingsPanel).toContain('requestAnimationFrame');
  });

  it('Pillar 2: Smart playback recovery auto-skips unplayable start-of-track (< 5s) but preserves mid-song (>= 5s) in-place', () => {
    expect(START_OF_TRACK_THRESHOLD_MS).toBe(5000);

    // upcoming_refresh triggers background upcoming refresh without touching active track
    expect(
      decidePlaybackRecovery({
        reason: 'upcoming_refresh',
        positionMs: 120_000,
        attemptsSoFar: 0,
        enableUnblock: true,
        alreadyUnblocked: false,
        songTitle: '夜曲',
      }),
    ).toEqual({ action: 'refresh_upcoming' });

    // Start-of-track (< 5s) after exhausting 3 attempts with canAutoSkip=true -> auto-skip next
    const startSkip = decidePlaybackRecovery({
      reason: 'stream_error',
      positionMs: 1_200,
      attemptsSoFar: MAX_STREAM_RECOVERY_ATTEMPTS,
      enableUnblock: false,
      alreadyUnblocked: false,
      songTitle: '七里香',
      errorMessage: '403 Forbidden',
      canAutoSkip: true,
    });
    expect(startSkip.action).toBe('skip_next');

    // Mid-song (>= 5s) after exhausting 3 attempts -> NEVER skips even if canAutoSkip=true!
    const midPause = decidePlaybackRecovery({
      reason: 'stream_error',
      positionMs: 85_000,
      attemptsSoFar: MAX_STREAM_RECOVERY_ATTEMPTS,
      enableUnblock: false,
      alreadyUnblocked: false,
      songTitle: '七里香',
      errorMessage: 'timeout',
      canAutoSkip: true,
    });
    expect(midPause.action).toBe('stop_with_notice');

    // Verify player store reconciles trackSeq > current instead of silently dropping events
    const playerSrc = read('src/stores/player.ts');
    expect(playerSrc).toContain('reconcileNativeStateFromService');
    expect(playerSrc).toContain('if (ev.trackSeq > trackSeq)');
    expect(playerSrc).toContain('pickUpcomingIndices(4)');
    expect(playerSrc).toContain("ev.reason === 'upcoming_refresh'");
    expect(playerSrc).toContain('syncNativeContextAndCatalog');
    expect(playerSrc).toContain('fetchFmBatchResilient');
    expect(playerSrc).toContain('drainNativeAppendedFmTracks');

    // Verify native Kotlin background reliability fixes in place
    const mainActivity = read('android/app/src/main/java/com/xhd2005/puretone/MainActivity.kt');
    expect(mainActivity).toContain('ensureWebViewAwakeForPlayback');
    expect(mainActivity).toContain('onPause()');
    expect(mainActivity).toContain('onStop()');
    expect(mainActivity).toContain('webView?.resumeTimers()');

    const echoHttp = read('android/app/src/main/java/com/xhd2005/puretone/plugins/EchoHttpPlugin.kt');
    expect(echoHttp).toContain('ConnectionPool(4, 25, TimeUnit.SECONDS)');
    expect(echoHttp).toContain('evictAll()');

    const playbackSvc = read('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    expect(playbackSvc).toContain('class EchoPlaybackService : MediaLibraryService()');
    expect(playbackSvc).toContain('scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)');
    expect(playbackSvc).toContain('shouldPrepareStandbyNow');
    expect(playbackSvc).toContain('NativeTrackResolver.resolveFreshTrackUrl');
    expect(playbackSvc).toContain('NativeTrackResolver.fetchNextFmBatch');
  });

  it('Pillar 3: Apple HIG interactive left-edge swipe-back & refined spring curves (zero will-change flicker)', () => {
    // Distance threshold (>= 32% of 390px = 124.8px)
    expect(shouldCommitEdgeSwipeBack(0, 390, 0)).toBe(false);
    expect(shouldCommitEdgeSwipeBack(-40, 390, 800)).toBe(false);
    expect(shouldCommitEdgeSwipeBack(80, 390, 120)).toBe(false);
    expect(shouldCommitEdgeSwipeBack(130, 390, 100)).toBe(true);
    // Fast flick velocity threshold (>= 520 px/s && dx >= 42px)
    expect(shouldCommitEdgeSwipeBack(30, 390, 700)).toBe(false);
    expect(shouldCommitEdgeSwipeBack(50, 390, 620)).toBe(true);

    const appShell = read('src/layouts/AppShell.vue');
    expect(appShell).toContain('useEdgeSwipeBack');
    expect(appShell).toContain('onEdgeTouchStart');

    const css = read('src/styles/apple-music.css');
    expect(css).toContain('--spring-ease: cubic-bezier(0.32, 0.72, 0, 1)');
    expect(css).toContain('translate3d(-28%, 0, 0)');

    const np = read('src/components/NowPlayingSheet.vue');
    expect(np).toContain('is-paused-depth');

    const songRow = read('src/components/SongRow.vue');
    expect(songRow).toContain('min-height: 60px');
    expect(songRow).toContain('border-radius: 10px');
  });

  it('Pillar 4: Dual-Engine Dynamic Island + vivo Atomic Player manifest & clean Notification A/B separation', () => {
    const manifest = read('android/app/src/main/AndroidManifest.xml');
    expect(manifest).toContain('androidx.media3.session.MediaLibraryService');
    expect(manifest).toContain('com.vivo.musicwidgetmix.support.service');
    expect(manifest).toContain('LiveIslandActionReceiver');

    // Notification A (PureToneMediaNotificationProvider) must remain pure MediaStyle with ZERO requestPromotedOngoing!
    const svc = read('android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt');
    const providerMatch = svc.match(/private class PureToneMediaNotificationProvider[\s\S]*?(?=private class ResilientAudioLoadErrorPolicy)/);
    expect(providerMatch).toBeTruthy();
    expect(providerMatch![0]).not.toContain('setRequestPromotedOngoing');

    // Notification B (LiveIslandNotificationController) holds Android 16/17 Live Updates with colorized=false
    const liveCtrl = read('android/app/src/main/java/com/xhd2005/puretone/player/LiveIslandNotificationController.kt');
    expect(liveCtrl).toContain('setRequestPromotedOngoing');
    expect(liveCtrl).toContain('setShortCriticalText');
    expect(liveCtrl).toContain('hasPromotableCharacteristics');
    expect(liveCtrl).toContain('EXTRA_COLORIZED, false');

    // Settings sanitizers & UI controls
    expect(sanitizeIslandEngineMode('system')).toBe('system');
    expect(sanitizeIslandEngineMode('builtin')).toBe('builtin');
    expect(sanitizeIslandEngineMode('off')).toBe('off');
    expect(sanitizeIslandEngineMode('invalid')).toBe('auto');
    expect(sanitizeIslandTextMode('title')).toBe('title');
    expect(sanitizeIslandTextMode('anything')).toBe('lyric');
    expect(sanitizeIslandOffsetX(999)).toBe(90);
    expect(sanitizeIslandOffsetX(-999)).toBe(-90);
    expect(sanitizeIslandOffsetY(-50)).toBe(-16);
    expect(sanitizeIslandOffsetY(200)).toBe(48);
    expect(sanitizeIslandCompactWidth(100)).toBe(176);
    expect(sanitizeIslandCompactWidth(500)).toBe(300);

    const settingsPanel = read('src/components/SettingsTabPanel.vue');
    expect(settingsPanel).toContain('data-live-island-card');
    expect(settingsPanel).toContain('data-oem-bg-settings-btn');
    expect(settingsPanel).toContain('ChangelogCardView');
  });

  it('Pillar 5: App Store structured changelog strips file paths & jargon while keeping highlights and categories clear', () => {
    // Strips raw source links like [EchoPlaybackService.kt](android/...) cleanly
    expect(
      cleanChangelogLineText(
        '重构 [EchoPlaybackService.kt](android/app/src/main/EchoPlaybackService.kt) 与 `useDraggableSheet.ts` 体验',
      ),
    ).not.toMatch(/EchoPlaybackService\.kt|android\/app/);

    const changelog = read('CHANGELOG.md');
    const v274Body = extractVersionChangelog(changelog, '2.7.4-beta.1');
    expect(v274Body).not.toMatch(/\.kt\)|\.ts\)|\.vue\)/);

    const parsedNew = parseStructuredChangelog(v274Body);
    expect(parsedNew.headline.length).toBeGreaterThan(6);
    expect(parsedNew.highlights.length).toBe(3);
    expect(parsedNew.groups.some((g) => g.category === 'new')).toBe(true);
    expect(parsedNew.groups.some((g) => g.category === 'improve')).toBe(true);
    expect(parsedNew.groups.some((g) => g.category === 'fix')).toBe(true);

    // Backward compatibility: legacy v2.7.3 changelog also parses into highlights + stripped clean text
    const v273Body = extractVersionChangelog(changelog, '2.7.3');
    const parsedLegacy = parseStructuredChangelog(v273Body);
    expect(parsedLegacy.highlights.length).toBe(3);
    for (const hl of parsedLegacy.highlights) {
      expect(hl.title).not.toContain('.ts)');
      expect(hl.detail).not.toContain('src/composables/');
    }

    // Version alignment check
    const pkg = JSON.parse(read('package.json'));
    expect(pkg.version).toBe('2.7.4-beta.1');
    expect(FALLBACK_APP_VERSION).toBe('2.7.4-beta.1');
  });

  it('compiles all modified/new Vue SFCs cleanly with zero Chromium 80+ CSS or v-html regressions', () => {
    const sfcs = [
      'src/components/ChangelogCardView.vue',
      'src/components/UpdateModal.vue',
      'src/components/SettingsTabPanel.vue',
      'src/components/ComplianceDisclaimerModal.vue',
      'src/layouts/AppShell.vue',
      'src/components/SongRow.vue',
      'src/components/MiniPlayerPill.vue',
      'src/components/NowPlayingSheet.vue',
    ];
    for (const rel of sfcs) {
      const src = read(rel);
      expect(src, `${rel} must never use v-html`).not.toContain('v-html');
      expect(src, `${rel} must never use :global(.dark)`).not.toContain(':global(.dark)');
      expect(src, `${rel} must never use color-mix(`).not.toContain('color-mix(');
      expect(src, `${rel} must never use oklch(`).not.toContain('oklch(');

      const parsed = parseSfc(src, { filename: rel });
      expect(parsed.errors, `${rel} SFC parse errors`).toEqual([]);
      if (parsed.descriptor.template) {
        const compiled = compileTemplate({
          source: parsed.descriptor.template.content,
          filename: rel,
          id: `v274b1-${path.basename(rel)}`,
        });
        expect(compiled.errors, `${rel} template compile errors`).toEqual([]);
      }
    }
  });
});
