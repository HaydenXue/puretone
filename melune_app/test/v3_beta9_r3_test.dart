import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/config/compliance_clauses.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bool _exportR3Previews = bool.fromEnvironment('EXPORT_R3_PREVIEWS');
const String _r3OutDir = String.fromEnvironment(
  'R3_PREVIEW_DIR',
  defaultValue:
      r'C:\Users\15907\.gemini\antigravity\brain\db5afadf-322d-4cf6-9965-16b2ec4619e7',
);

MeluneAppState _buildR3App({ThemeMode theme = ThemeMode.dark}) {
  final songs = const <Song>[
    Song(
      id: 's1',
      hash: 'h1',
      hashFlac: 'h1f',
      hashHigh: 'h1hr',
      mixSongId: 3001,
      title: '暗涌',
      artist: '王菲',
      album: '玩具',
      albumId: 'alb1',
      durationSec: 261,
      addedAt: 1010,
    ),
    Song(
      id: 's2',
      hash: 'h2',
      hashFlac: 'h2f',
      mixSongId: 3002,
      title: '遗失的心跳',
      artist: '萧亚轩',
      album: '我爱我',
      albumId: 'alb2',
      durationSec: 216,
      addedAt: 1009,
    ),
    Song(
      id: 's3',
      hash: 'h3',
      hash320: 'h3_320',
      mixSongId: 3003,
      title: '岁月',
      artist: '那英 / 王菲',
      album: '岁月',
      albumId: 'alb3',
      durationSec: 286,
      addedAt: 1008,
    ),
    Song(
      id: 's4',
      hash: 'h4',
      hashFlac: 'h4f',
      mixSongId: 3004,
      title: '富士山下',
      artist: '陈奕迅',
      album: "What's Going On...?",
      albumId: 'alb4',
      durationSec: 259,
      addedAt: 1007,
    ),
    Song(
      id: 's5',
      hash: 'h5',
      hashFlac: 'h5f',
      mixSongId: 3005,
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      albumId: 'alb5',
      durationSec: 269,
      addedAt: 1006,
    ),
    Song(
      id: 's6',
      hash: 'h6',
      mixSongId: 3006,
      title: '七月七日晴',
      artist: '许慧欣',
      album: '美丽的爱情',
      albumId: 'alb6',
      durationSec: 246,
      addedAt: 1005,
    ),
  ];

  final app = MeluneAppState()
    ..authHydrated = true
    ..prefsHydrated = true
    ..appLanguage = 'zh-CN'
    ..themeMode = theme
    ..accentPreference = AccentPreference.dynamicAlbum
    ..colorStyle = ColorStyle.tinted
    ..desktopAmbientTint = true
    ..fluidColors = const [
      Color(0xFFC89B58),
      Color(0xFF7B5436),
      Color(0xFF3E2D24),
      Color(0xFF1A1614),
    ]
    ..account = const AccountProfile(
      userid: '1087331685',
      token: 'demo_tok',
      nickname: '冬',
      vipType: 6,
      vipExpireText: '2027-01-15',
      listenDurationMin: 105840,
      registerTime: 1490000000,
      gender: 1,
      province: '河北',
      friends: 1,
      follows: 122,
    )
    ..totalPlayCount = 468
    ..totalListenSeconds = 112680
    ..dailySongs = songs
    ..newSongs = songs
    ..recentPlays = songs
    ..queue = songs
    ..currentIndex = 1
    ..isPlaying = true
    ..durationMs = 216000
    ..positionMs = 57000;
  app.positionMsNotifier.value = 57000;

  app.userPlaylists = const [
    PlaylistSummary(
      id: 'pl_fav',
      listId: 1,
      globalCollectionId: 'fav_1',
      name: '我喜欢的音乐',
      songCount: 1496,
      totalVer: 12,
      isFavorite: true,
    ),
    PlaylistSummary(
      id: 'pl_2',
      listId: 2,
      globalCollectionId: 'pl_2',
      name: '默认收藏',
      songCount: 156,
    ),
    PlaylistSummary(
      id: 'pl_3',
      listId: 3,
      globalCollectionId: 'pl_3',
      name: '深夜无损人声精选',
      songCount: 128,
    ),
    PlaylistSummary(
      id: 'pl_4',
      listId: 4,
      globalCollectionId: 'pl_4',
      name: '粤语黄金年代 · Hi-Res',
      songCount: 86,
    ),
  ];

  app.cachePlaylistTracks(
    MeluneAppState.favoriteCacheKey,
    songs.reversed.toList(),
    total: 1496,
    totalVer: 12,
    persist: false,
  );
  return app;
}

Widget _wrapR3({
  required MeluneAppState app,
  required Widget child,
  required GlobalKey boundaryKey,
  bool remoteFocus = false,
}) {
  final dark = app.themeMode == ThemeMode.dark;
  final seed = dark ? const Color(0xFFD6A85E) : const Color(0xFF3456BE);
  final base = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: dark ? Brightness.dark : Brightness.light,
    style: ColorStyle.tinted,
  );
  final theme = ThemeData(
    colorScheme: base.copyWith(
      primary: seed,
      onPrimary: const Color(0xFFFFFFFF),
      surface: dark ? const Color(0xFF0A0C12) : const Color(0xFFEDF0F7),
      surfaceContainerLow:
          dark ? const Color(0xFF11131C) : const Color(0xFFF3F4F8),
      surfaceContainer:
          dark ? const Color(0xFF141720) : const Color(0xFFFFFFFF),
      surfaceContainerHigh:
          dark ? const Color(0xFF1C202E) : const Color(0xFFECEEF4),
      onSurface: dark ? const Color(0xFFF5F5F7) : const Color(0xFF0B0B0F),
      onSurfaceVariant:
          dark ? const Color(0xFFB6B7C2) : const Color(0xFF63636A),
    ),
  );
  return RepaintBoundary(
    key: boundaryKey,
    child: MeluneAppScope(
      state: app,
      child: PrismApp(
        title: '弥音',
        theme: theme,
        darkTheme: theme,
        themeMode: app.themeMode,
        remoteFocus: remoteFocus,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          MeluneL10nDelegate(),
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
        home: child,
      ),
    ),
  );
}

bool _fontsLoaded = false;

Future<void> _loadRealChineseFonts(WidgetTester tester) async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  await tester.runAsync(() async {
    const candidates = [
      r'C:\Windows\Fonts\msyh.ttc',
      r'C:\Windows\Fonts\msyhbd.ttc',
      r'C:\Windows\Fonts\simhei.ttf',
    ];
    final loader = FontLoader('Roboto');
    var loaded = false;
    for (final path in candidates) {
      final f = File(path);
      if (f.existsSync()) {
        final bytes = f.readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
        loaded = true;
        break;
      }
    }
    if (loaded) await loader.load();
    final cupFont = File(
      r'C:\Users\15907\AppData\Local\Pub\Cache\hosted\pub.dev\cupertino_icons-1.0.9\assets\CupertinoIcons.ttf',
    );
    if (cupFont.existsSync()) {
      final iconLoader = FontLoader('packages/cupertino_icons/CupertinoIcons');
      iconLoader.addFont(
        Future.value(ByteData.sublistView(cupFont.readAsBytesSync())),
      );
      await iconLoader.load();
    }
  });
}

Future<void> _capturePng(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  if (!_exportR3Previews) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 1.0);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (data == null) return;
    final outFile = File('$_r3OutDir${Platform.pathSeparator}$filename');
    await outFile.writeAsBytes(data.buffer.asUint8List(), flush: true);
  });
}

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MeluneStartupGuards.disableInTests = true;
  });

  tearDown(() {
    MeluneStartupGuards.disableInTests = true;
  });

  group('R3 Workstream A — Canonical 8-Clause Compliance Disclaimer', () {
    test('Canonical compliance source contains all 8 authoritative clauses', () {
      expect(kMeluneComplianceClauses.length, 8);
      expect(kMeluneComplianceClauses[1].title, contains('严禁倒卖'));
      expect(kMeluneComplianceClauses[2].title, contains('纯端侧直连'));
      expect(kMeluneComplianceClauses[6].title, contains('GPL-3.0'));
      expect(kMeluneComplianceClauses[7].title, contains('24 小时'));
    });

    testWidgets(
      'Startup compliance modal renders all 8 clauses, GitHub link & emits dismiss signal',
      (tester) async {
        if (_exportR3Previews) await _loadRealChineseFonts(tester);
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final app = _buildR3App();
        final pc = PcWorkspaceState();
        final bKey = GlobalKey();
        var accepted = false;
        final beforeSignal = MeluneStartupGuards.modalDismissedSignal.value;

        await tester.pumpWidget(
          _wrapR3(
            app: app,
            boundaryKey: bKey,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MelunePcShell(initialState: pc, autoStartServices: false),
                MeluneComplianceDisclaimerDialog(
                  version: '3.0.0-beta.9',
                  onAccept: () {
                    accepted = true;
                    MeluneStartupGuards.modalDismissedSignal.value++;
                  },
                  onDecline: () {},
                ),
              ],
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 280));

        expect(find.textContaining('共 8 条'), findsOneWidget);
        expect(find.textContaining('严禁倒卖、收费分发与商业利用'), findsOneWidget);
        expect(find.textContaining('GPL-3.0 开源许可'), findsOneWidget);
        expect(find.textContaining('版权权利人通知与 24 小时快速下架通道'), findsOneWidget);
        expect(find.textContaining('查看开源仓库 (GitHub)'), findsOneWidget);

        await _capturePng(tester, bKey, 'b9r3_compliance_8clauses.png');

        await tester.tap(find.byKey(const ValueKey('compliance_accept_btn')));
        await tester.pump(const Duration(milliseconds: 120));
        expect(accepted, isTrue);
        expect(
          MeluneStartupGuards.modalDismissedSignal.value,
          greaterThan(beforeSignal),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        pc.dispose();
        app.dispose();
      },
    );
  });

  group('R3 Workstream B — Issue #158 Android 9 TV Remote & Diagnostics', () {
    testWidgets(
      'TV shell handles canonical & legacy keys, NUMPAD_ENTER(160) safely, recovers post-modal focus & updates diagnostic strip',
      (tester) async {
        if (_exportR3Previews) await _loadRealChineseFonts(tester);
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final app = _buildR3App();
        final bKey = GlobalKey();
        await tester.pumpWidget(
          _wrapR3(
            app: app,
            boundaryKey: bKey,
            remoteFocus: true,
            child: const MeluneTvShell(autoStartHost: false, initialTab: 4),
          ),
        );
        await tester.pump(const Duration(milliseconds: 220));

        expect(find.byKey(const ValueKey('tv_remote_diagnostic_strip')), findsOneWidget);
        expect(find.textContaining('遥控按键与焦点实时诊断'), findsOneWidget);

        // Simulate post-disclaimer focus drop & recovery via modalDismissedSignal
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        MeluneStartupGuards.modalDismissedSignal.value++;
        await tester.pump(const Duration(milliseconds: 80));
        expect(FocusManager.instance.primaryFocus, isNotNull);

        // Simulate Android 9 NUMPAD_ENTER (160) routed through native fallback
        final dynamic tvState = tester.state(find.byType(MeluneTvShell));
        tvState.handleNativeTvKey('select', keyCode: 160);
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.textContaining('code=160'), findsOneWidget);
        expect(find.textContaining('Native兜底'), findsOneWidget);

        await _capturePng(tester, bKey, 'b9r3_tv_diagnostic_strip.png');

        // Legacy ArrowLeft alias must also work seamlessly
        tvState.handleNativeTvKey('ArrowLeft', keyCode: 21);
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        app.dispose();
      },
    );
  });

  group('R3 Workstream C & D — PC 3-Column Rounded Glass Islands & Apple Spring Motion', () {
    testWidgets(
      'PC shell renders 16px rounded sidebar & canvas islands, animates 3rd inspector island cleanly with zero overflow & captures HD R3 previews',
      (tester) async {
        if (_exportR3Previews) await _loadRealChineseFonts(tester);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final app = _buildR3App(theme: ThemeMode.dark);
        final pc = PcWorkspaceState();
        final bKey = GlobalKey();

        await tester.pumpWidget(
          _wrapR3(
            app: app,
            boundaryKey: bKey,
            child: MelunePcShell(initialState: pc, autoStartServices: false),
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));

        // 1. Verify 16px rounded floating islands exist for Sidebar & Canvas
        final sidebarIsland = tester.widget<PcGlassIsland>(
          find.byKey(const ValueKey('pc_sidebar_island')),
        );
        final canvasIsland = tester.widget<PcGlassIsland>(
          find.byKey(const ValueKey('pc_canvas_island')),
        );
        expect(sidebarIsland.borderRadius, 16.0);
        expect(canvasIsland.borderRadius, 16.0);
        expect(find.byKey(const ValueKey('pc_inspector_closed')), findsOneWidget);

        await _capturePng(tester, bKey, 'b9r3_pc_home_dark.png');

        // 2. Open 3rd column (Right Inspector) — verify smooth intermediate frames (ZERO overflow!)
        pc.setInspectorOpen(true);
        await tester.pump(const Duration(milliseconds: 90));
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 220));
        expect(find.byKey(const ValueKey('pc_inspector_island')), findsOneWidget);
        final inspectorIsland = tester.widget<PcGlassIsland>(
          find.byKey(const ValueKey('pc_inspector_island')),
        );
        expect(inspectorIsland.borderRadius, 16.0);

        await _capturePng(tester, bKey, 'b9r3_pc_3col_inspector_dark.png');

        // 3. Close inspector & switch to Playlist + Settings (verify 8 clauses in PC About!)
        pc.setInspectorOpen(false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(find.byKey(const ValueKey('pc_inspector_closed')), findsOneWidget);

        pc.openPlaylist(app.userPlaylists.first);
        await tester.pump(const Duration(milliseconds: 320));
        await _capturePng(tester, bKey, 'b9r3_pc_playlist_dark.png');

        pc.goTo(PcRouteKind.settings);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        await tester.tap(find.text('关于与更新').first);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.scrollUntilVisible(
          find.text('开源合规与免责声明'),
          180,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(find.text('开源合规与免责声明'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.textContaining('8. 版权权利人通知与 24 小时快速下架通道'), findsOneWidget);
        await _capturePng(tester, bKey, 'b9r3_pc_settings_dark.png');

        // 4. Test fullscreen stage expand (workspace depth recede) & reverse cleanly
        pc.setImmersiveOpen(true);
        await tester.pump(const Duration(milliseconds: 160));
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 260));
        pc.setImmersiveOpen(false);
        await tester.pump(const Duration(milliseconds: 320));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        pc.dispose();
        app.dispose();

        // 5. Capture Apple macOS Tahoe Light Mode 3-column rounded glass preview!
        final lightApp = _buildR3App(theme: ThemeMode.light);
        final lightPc = PcWorkspaceState()..setInspectorOpen(true);
        final lightKey = GlobalKey();
        await tester.pumpWidget(
          _wrapR3(
            app: lightApp,
            boundaryKey: lightKey,
            child: MelunePcShell(
              initialState: lightPc,
              autoStartServices: false,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 360));
        expect(tester.takeException(), isNull);
        await _capturePng(tester, lightKey, 'b9r3_pc_home_light.png');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        lightPc.dispose();
        lightApp.dispose();
      },
    );
  });
}
