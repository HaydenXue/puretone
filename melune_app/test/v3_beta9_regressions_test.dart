import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/services/update/ota_update_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/now_playing_stage.dart';
import 'package:melune_v3/ui/pages/home_page.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/output_device_hub_sheet.dart';
import 'package:melune_v3/ui/sheets/settings_panel_tab.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

MeluneAppState _makeBeta9App() {
  final songs = const <Song>[
    Song(
      id: 's1',
      hash: 'h1_128',
      hash320: 'h1_320',
      hashFlac: 'h1_flac',
      hashHigh: 'h1_hires',
      mixSongId: 2001,
      title: '暗涌',
      artist: '王菲',
      album: '玩具',
      durationSec: 261,
    ),
    Song(
      id: 's2',
      hash: 'h2_128',
      hash320: 'h2_320',
      mixSongId: 2002,
      title: '富士山下',
      artist: '陈奕迅',
      album: 'What\'s Going On...?',
      durationSec: 259,
    ),
  ];

  final app = MeluneAppState()
    ..authHydrated = true
    ..prefsHydrated = true
    ..appLanguage = 'zh-CN'
    ..themeMode = ThemeMode.dark
    ..accentPreference = AccentPreference.dynamicAlbum
    ..fluidColors = const [
      Color(0xFF3E6CE8),
      Color(0xFF5D3FD3),
      Color(0xFF1A2B5E),
      Color(0xFF101830),
    ]
    ..dailySongs = songs
    ..newSongs = songs
    ..recentPlays = songs
    ..queue = songs
    ..currentIndex = 0
    ..isPlaying = true
    ..durationMs = 261000
    ..positionMs = 60000;
  app.positionMsNotifier.value = 60000;
  return app;
}

Widget _wrapBeta9(MeluneAppState app, Widget home) {
  final base = ColorScheme.fromSeed(
    seedColor: const Color(0xFF6B96FF),
    brightness: Brightness.dark,
    style: ColorStyle.tinted,
  );
  return MeluneAppScope(
    state: app,
    child: PrismApp(
      title: '弥音',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: ThemeData(colorScheme: base),
      darkTheme: ThemeData(colorScheme: base),
      liquidGlass: LiquidGlassQuality.standard,
      localizationsDelegates: const [
        MeluneL10nDelegate(),
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      builder: (context, inner) {
        final sz = MediaQuery.sizeOf(context);
        return ViewScope(
          size: sz,
          isMobile: sz.width < 680,
          child: inner!,
        );
      },
      home: home,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MeluneConnectService.disableAutoStartInTests = true;
    MeluneStartupGuards.disableInTests = true;
    SharedPreferences.setMockInitialValues({
      'v3.connect.hostAutoStart': false,
    });
  });

  tearDown(() {
    MeluneConnectService.disableAutoStartInTests = false;
    MeluneStartupGuards.disableInTests = true;
  });

  // ==================== MODULE A: P0 QUALITY RESOLUTION & CACHE KEY ====================
  group('Module A — Playlist/Favorites KuGou Quality Pipeline & Cache Key Isolation', () {
    test('extractQualityHashesFromPrivilege resolves high/flac/320 hashes from relate_goods & rejects duplicated 128k hashes', () {
      const playlistOnlySong = Song(
        id: 'fav_1',
        hash: 'AAAA1111222233334444555566667777',
        title: 'Playlist Track With Only 128k Hash',
        artist: '王菲',
        durationSec: 250,
      );
      final privResponse = <String, dynamic>{
        'data': [
          {
            'hash': 'AAAA1111222233334444555566667777',
            'relate_goods': [
              {
                'level': 2,
                'quality': '128',
                'hash': 'AAAA1111222233334444555566667777',
                'info': {'extname': 'mp3', 'bitrate': 128, 'filesize': 4000000},
              },
              {
                'level': 4,
                'quality': '320',
                'hash': 'BBBB1111222233334444555566667777',
                'info': {'extname': 'mp3', 'bitrate': 320, 'filesize': 10000000},
              },
              {
                'level': 5,
                'quality': 'flac',
                'hash': 'CCCC1111222233334444555566667777',
                'info': {'extname': 'flac', 'bitrate': 980, 'filesize': 32000000},
              },
              {
                'level': 6,
                'quality': 'high',
                'hash': 'DDDD1111222233334444555566667777',
                'info': {'extname': 'flac', 'bitrate': 2840, 'filesize': 92000000},
              },
            ],
          },
        ],
      };

      final extracted = KugouApi.extractQualityHashesFromPrivilege(
        privResponse,
        song: playlistOnlySong,
      );
      expect(extracted.mp3128, 'AAAA1111222233334444555566667777');
      expect(extracted.mp3320, 'BBBB1111222233334444555566667777');
      expect(extracted.flac, 'CCCC1111222233334444555566667777');
      expect(extracted.high, 'DDDD1111222233334444555566667777');
      expect(
        extracted.availableQualities,
        containsAll([
          AudioQuality.standard,
          AudioQuality.high320,
          AudioQuality.flac,
          AudioQuality.hiRes,
        ]),
      );

      // Verify fake duplicated 128k hash in flac slot is stripped
      final dupResponse = <String, dynamic>{
        'data': [
          {
            'relate_goods': [
              {
                'level': 2,
                'quality': '128',
                'hash': 'AAAA1111222233334444555566667777',
                'info': {'extname': 'mp3', 'bitrate': 128, 'filesize': 4000000},
              },
              {
                'level': 5,
                'quality': 'flac',
                'hash': 'AAAA1111222233334444555566667777',
                'info': {'extname': 'flac', 'bitrate': 900, 'filesize': 30000000},
              },
            ],
          },
        ],
      };
      final deduped = KugouApi.extractQualityHashesFromPrivilege(dupResponse);
      expect(deduped.flac, isNull);
    });

    test('pickPrivUrlForQuality selects slot-indexed 128/320/flac/high URLs instead of blindly url[0]', () {
      final body = <String, dynamic>{
        'data': [
          {
            'url': [
              'https://cdn.kugou.com/track_128.mp3',
              'https://cdn.kugou.com/track_320.mp3',
              'https://cdn.kugou.com/track_sq.flac',
              'https://cdn.kugou.com/track_hires.flac',
            ],
          },
        ],
      };

      expect(
        KugouApi.pickPrivUrlForQuality(body, AudioQuality.hiRes),
        'https://cdn.kugou.com/track_hires.flac',
      );
      expect(
        KugouApi.pickPrivUrlForQuality(body, AudioQuality.flac),
        'https://cdn.kugou.com/track_sq.flac',
      );
      expect(
        KugouApi.pickPrivUrlForQuality(body, AudioQuality.high320),
        'https://cdn.kugou.com/track_320.mp3',
      );
      expect(
        KugouApi.pickPrivUrlForQuality(body, AudioQuality.standard),
        'https://cdn.kugou.com/track_128.mp3',
      );
      expect(
        KugouApi.extractPrivUrlAvailableQualities(body),
        equals({
          AudioQuality.standard,
          AudioQuality.high320,
          AudioQuality.flac,
          AudioQuality.hiRes,
        }),
      );
    });

    test('hasBuyFailProcess & isTrialSnippet intercept 30s buy-gated trials, and formatVerifiedQualityTag trusts real FLAC extension', () {
      expect(
        KugouApi.hasBuyFailProcess({
          'data': [
            {
              'fail_process': ['buy'],
            },
          ],
        }),
        isTrue,
      );
      expect(
        KugouApi.isTrialSnippet(
          {'timeLength': 30, 'extName': 'mp3'},
          240,
          quality: AudioQuality.standard,
        ),
        isTrue,
      );
      final verified = KugouApi.formatVerifiedQualityTag(
        {
          'data': [
            {'extName': 'mp3', 'bitRate': 128},
          ],
        },
        AudioQuality.flac,
        resolvedUrl: 'https://cdn.kugou.com/real_lossless.flac?token=abc',
        expectedDurationSec: 250,
      );
      expect(verified.quality, AudioQuality.flac);
      expect(verified.sourceTag, '无损 FLAC');
    });

    test('buildAudioCacheKey scopes Media3 disk cache by quality and bypasses caching for trials', () {
      const song = Song(
        id: 'track_1',
        hash: 'ABCDEF1234',
        title: '测试歌曲',
        artist: '王菲',
        durationSec: 240,
      );
      final k128 = MeluneAppState.buildAudioCacheKey(song, AudioQuality.standard);
      final k320 = MeluneAppState.buildAudioCacheKey(song, AudioQuality.high320);
      final kFlac = MeluneAppState.buildAudioCacheKey(song, AudioQuality.flac);
      final kTrial = MeluneAppState.buildAudioCacheKey(
        song,
        AudioQuality.flac,
        isTrial: true,
      );

      expect(k128, isNot(equals(k320)));
      expect(k320, isNot(equals(kFlac)));
      expect(kFlac, contains('flac'));
      expect(kTrial, isNull);
    });
  });

  // ==================== MODULE B & C: PC ZERO-FREEZE, CONTEXT MENU, MINI MODE & BADGE ====================
  group('Module B, C & H — PC Zero-Freeze Immersive Stage, Right-Click Menu, Mini-Mode & Quality Badge', () {
    testWidgets('AppleQualityBadge hides 128K noise in compact list mode and shows Hi-Res/FLAC cleanly', (tester) async {
      final app = _makeBeta9App();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        _wrapBeta9(
          app,
          const Column(
            children: [
              AppleQualityBadge(label: '128K', compact: true),
              AppleQualityBadge(label: 'FLAC', compact: true),
              AppleQualityBadge(label: 'Hi-Res', compact: true),
            ],
          ),
        ),
      );
      expect(find.text('128K'), findsNothing);
      expect(find.text('FLAC'), findsOneWidget);
      expect(find.text('Hi-Res'), findsOneWidget);
    });

    testWidgets('PC Home shows 2x3 最近常听 grid, hot-mounted immersive stage supports right-click context menu & MiniPlayer renders cleanly', (tester) async {
      tester.view.physicalSize = const Size(1360, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeBeta9App();
      final pc = PcWorkspaceState();
      addTearDown(app.dispose);
      addTearDown(pc.dispose);

      await tester.pumpWidget(
        _wrapBeta9(
          app,
          MelunePcShell(initialState: pc, autoStartServices: false),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('pc_home_recent_grid')), findsOneWidget);
      expect(find.text('最近常听'), findsOneWidget);

      // Expand fullscreen stage -> zero freeze + right-click opens glass context menu
      pc.setImmersiveOpen(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('pc_immersive_stage')), findsOneWidget);

      final stageCenter = tester.getCenter(find.byKey(const ValueKey('pc_immersive_stage')));
      await tester.tapAt(stageCenter, buttons: kSecondaryMouseButton);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('退出全屏大屏'), findsOneWidget);
      expect(find.text('歌词工坊与净化'), findsOneWidget);

      // Dismiss context menu and test MiniPlayer view toggle
      pc.closeOverlays();
      pc.setImmersiveOpen(false);
      await tester.pump(const Duration(milliseconds: 260));
      DesktopWindowBridge.instance.isMiniMode.value = true;
      addTearDown(() => DesktopWindowBridge.instance.isMiniMode.value = false);
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('pc_mini_player_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('pc_mini_expand_btn')), findsOneWidget);
    });

    testWidgets('Desktop PC SettingsPanelTab hides mobile-only switches (#156)', (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeBeta9App();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        _wrapBeta9(
          app,
          const Surface(
            color: Color(0xFF0A0C12),
            child: SettingsPanelTab(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));

      // On Windows/Desktop test host, mobile-only items are cleanly hidden
      expect(find.text('3D 流体重力随动'), findsNothing);
      expect(find.text('触感震动反馈'), findsNothing);
      expect(find.text('USB DAC 独占直通'), findsNothing);
      expect(find.text('状态栏 / 灵动岛实时歌词'), findsNothing);
      expect(find.text('后台保活体检'), findsNothing);
    });
  });

  // ==================== MODULE D: CONNECT 2.0 IDENTITY, RENAME & DISCONNECT (#150) ====================
  group('Module D — Connect 2.0 Edition Identity, Custom Rename & Connected Clients (#150)', () {
    testWidgets('Output Hub shows local device identity, supports inline rename, and disconnects connected clients', (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeBeta9App();
      addTearDown(app.dispose);
      final connect = MeluneConnectService.instance;
      connect.deviceName = '测试主设备';
      connect.connectedClients = [
        {
          'deviceId': 'phone-abc',
          'deviceName': 'vivo X200 Pro',
          'platform': 'android-phone',
          'hostIp': '192.168.31.88',
          'online': true,
        },
      ];
      addTearDown(() {
        connect.connectedClients = const [];
      });

      await tester.pumpWidget(
        _wrapBeta9(
          app,
          Surface(
            color: const Color(0xFF000000),
            child: Builder(
              builder: (ctx) => Center(
                child: GestureDetector(
                  onTap: () => showOutputDeviceHubSheet(ctx),
                  child: const Text('OPEN_HUB_D'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('OPEN_HUB_D'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(find.byKey(const ValueKey('connect_local_identity_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('connect_connected_clients_section')), findsOneWidget);
      expect(find.text('vivo X200 Pro'), findsOneWidget);

      // Test inline device rename
      await tester.tap(find.byKey(const ValueKey('connect_rename_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.enterText(find.byKey(const ValueKey('connect_rename_input')), '书房 Hi-Fi 桌面');
      await tester.tap(find.byKey(const ValueKey('connect_rename_save_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(connect.deviceName, '书房 Hi-Fi 桌面');

      // Test disconnect connected client
      await tester.tap(find.text('断开').first);
      await tester.pump(const Duration(milliseconds: 150));
      expect(connect.connectedClients, isEmpty);
    });
  });

  // ==================== MODULE E: TV 3-LAYER REMOTE & FOCUSABLE PROGRESS BAR (#140 / #151) ====================
  group('Module E — TV Remote Focusable Progress Bar & Decoupled Seek (#140 / #151)', () {
    testWidgets('Focusing _TvFocusableProgressBar lets ArrowLeft/ArrowRight seek ±5s without switching track', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeBeta9App();
      addTearDown(app.dispose);
      app.currentIndex = 0;
      app.positionMs = 60000;
      app.positionMsNotifier.value = 60000;

      await tester.pumpWidget(
        _wrapBeta9(
          app,
          const MeluneTvShell(autoStartHost: false, initialTab: 0),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));

      final progFinder = find.byKey(const ValueKey('tv_focusable_progress_bar'));
      expect(progFinder, findsOneWidget);
      await tester.tap(progFinder);
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('左右快进 / 快退'), findsOneWidget);

      // Press ArrowRight -> seeks +5s (60000 -> 65000) while staying on track 0!
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));

      expect(app.currentIndex, 0);
      expect(app.positionMsNotifier.value, 65000);

      // Press ArrowLeft -> seeks -5s (65000 -> 60000)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 100));

      expect(app.currentIndex, 0);
      expect(app.positionMsNotifier.value, 60000);
    });
  });

  // ==================== MODULE F: WECHAT CAMERA-ONLY NOTICE (#154) ====================
  group('Module F — WeChat Login Camera-Only Notice & One-Tap SMS Switch (#154)', () {
    testWidgets('WeChat login pane clearly warns against album screenshot scan & switches cleanly to SMS', (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeBeta9App();
      addTearDown(app.dispose);

      await tester.pumpWidget(
        _wrapBeta9(
          app,
          Surface(
            color: const Color(0xFF000000),
            child: Builder(
              builder: (ctx) => Center(
                child: GestureDetector(
                  onTap: () => showLoginSheet(ctx),
                  child: const Text('OPEN_LOGIN_F'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('OPEN_LOGIN_F'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(find.byKey(const ValueKey('wechat_camera_only_notice')), findsOneWidget);
      expect(find.textContaining('微信安全限制'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('wechat_switch_sms_btn')));
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.textContaining('验证码'), findsWidgets);
    });
  });

  // ==================== MODULE G: VERSION-KEYED DISCLAIMER & AUTO-UPDATE MODAL ====================
  group('Module G — Compliance Disclaimer Version Key & Startup Auto-Update Modal', () {
    test('shouldShowComplianceDisclaimer triggers on fresh install AND every version upgrade', () {
      expect(
        shouldShowComplianceDisclaimer(
          acceptedVersion: '',
          currentVersion: '3.0.0-beta.9',
        ),
        isTrue,
      );
      expect(
        shouldShowComplianceDisclaimer(
          acceptedVersion: '3.0.0-beta.8',
          currentVersion: '3.0.0-beta.9',
        ),
        isTrue,
      );
      expect(
        shouldShowComplianceDisclaimer(
          acceptedVersion: '3.0.0-beta.9',
          currentVersion: '3.0.0-beta.9',
        ),
        isFalse,
      );
      expect(
        shouldShowComplianceDisclaimer(
          acceptedVersion: 'v3.0.0-beta.9',
          currentVersion: '3.0.0-beta.9',
        ),
        isFalse,
      );
    });

    testWidgets('MeluneStartupGuards blocks with Compliance Disclaimer first, then shows Auto-Update Dialog when newer version exists', (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      MeluneStartupGuards.disableInTests = false;
      final app = _makeBeta9App()
        ..complianceAcceptedVersion = '3.0.0-beta.8'
        ..autoCheckUpdate = true;
      addTearDown(app.dispose);

      const mockRelease = OtaReleaseInfo(
        tagName: 'v3.0.0-beta.10',
        name: 'MELUNE v3.0.0-beta.10',
        body: '1. 修复已知问题\n2. 全面优化体验',
        publishedAt: '2026-05-01',
        isPrerelease: true,
        htmlUrl: 'https://github.com/HaydenXue/puretone/releases/tag/v3.0.0-beta.10',
        apkDownloadUrl: 'https://github.com/HaydenXue/puretone/releases/download/v3.0.0-beta.10/MELUNE.apk',
        apkName: 'MELUNE.apk',
        apkSizeBytes: 42000000,
        checkedVia: 'GitHub Releases',
      );

      await tester.pumpWidget(
        _wrapBeta9(
          app,
          MeluneStartupGuards(
            autoCheckDelay: const Duration(milliseconds: 50),
            updateCheckerOverride: (_) async => (
              release: mockRelease,
              hasUpdate: true,
              message: '发现新版本',
            ),
            child: const Surface(
              color: Color(0xFF000000),
              child: Center(child: Text('APP_READY')),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Step 1: Disclaimer blocks until accepted!
      expect(find.byType(MeluneComplianceDisclaimerDialog), findsOneWidget);
      expect(find.byKey(const ValueKey('auto_update_modal')), findsNothing);

      // Accept disclaimer -> persists current version & schedules silent update check!
      await tester.tap(find.byKey(const ValueKey('compliance_accept_btn')));
      await tester.pump();
      expect(app.complianceAcceptedVersion, OtaUpdateService.currentVersion);
      expect(find.byType(MeluneComplianceDisclaimerDialog), findsNothing);

      // Wait for silent update check -> Auto-Update Dialog pops up!
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('auto_update_modal')), findsOneWidget);
      expect(find.textContaining('3.0.0-beta.10'), findsWidgets);

      // Tap "忽略此版本" -> persists ignored version & closes modal!
      await tester.tap(find.byKey(const ValueKey('auto_update_ignore_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(app.ignoredUpdateVersion, '3.0.0-beta.10');
      expect(find.byKey(const ValueKey('auto_update_modal')), findsNothing);
    });
  });

  // ==================== MODULE I: PLAY QUEUE 1200-SONG CLEAR BUTTON AT 360PX (#139) ====================
  group('Module I — Play Queue Clear Button Fully Visible on 1200+ Songs at 360px (#139)', () {
    testWidgets('Queue header wraps title in Expanded so trash clear button stays within 360px viewport', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeBeta9App();
      app.queue = List.generate(
        1250,
        (i) => Song(
          id: 'song_$i',
          hash: 'hash_$i',
          title: '非常长的测试曲目名称 $i',
          artist: '测试歌手',
          durationSec: 220,
        ),
      );
      addTearDown(app.dispose);

      await tester.pumpWidget(
        _wrapBeta9(
          app,
          NowPlayingStage(onDismiss: () {}, initialTab: 2),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      final clearBtn = find.byKey(const ValueKey('queue_clear_all_btn'));
      expect(clearBtn, findsOneWidget);
      final rect = tester.getRect(clearBtn);
      expect(rect.right, lessThanOrEqualTo(360.0));
      expect(rect.left, greaterThan(280.0));
      expect(find.byIcon(CupertinoIcons.xmark_circle_fill), findsWidgets);
    });

    testWidgets('Home custom shortcuts sheet fills full sheet height with drag-reorder list (Fixes #139 blank bottom)', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeBeta9App();
      addTearDown(app.dispose);

      await tester.pumpWidget(
        _wrapBeta9(
          app,
          Surface(
            color: const Color(0xFF000000),
            child: HomePage(bottomInset: 110, onJumpToBrowse: () {}),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byKey(const ValueKey('home_shortcuts_edit_btn')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      final sheetList = find.byKey(const ValueKey('home_shortcuts_reorder_list'));
      expect(sheetList, findsOneWidget);
      // List must expand well past the old broken 360px cap!
      final listRect = tester.getRect(sheetList);
      expect(listRect.height, greaterThan(420.0));
      // Verify reorderHomeShortcut updates persisted order cleanly
      const ids = ['a', 'b', 'c', 'd'];
      app.reorderHomeShortcut(0, 3, ids);
      expect(app.resolvedHomeShortcutIds(ids), ['b', 'c', 'a', 'd']);
    });
  });
}
