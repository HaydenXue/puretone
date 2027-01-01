import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/now_playing/cover_studio_stage.dart';
import 'package:melune_v3/ui/now_playing/now_playing_stage.dart';
import 'package:melune_v3/ui/pages/home_page.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/output_device_hub_sheet.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/shell/car_shell.dart';
import 'package:melune_v3/ui/shell/desktop_shell.dart';
import 'package:melune_v3/ui/shell/melune_shell.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bool _exportPreviews = bool.fromEnvironment('EXPORT_PC_PREVIEWS');
const String _previewOutDir = String.fromEnvironment(
  'PC_PREVIEW_DIR',
  defaultValue: r'C:\Users\15907\.gemini\antigravity\brain\db5afadf-322d-4cf6-9965-16b2ec4619e7',
);

MeluneAppState _buildSeededApp({ThemeMode theme = ThemeMode.dark}) {
  final app = MeluneAppState()
    ..authHydrated = true
    ..appLanguage = 'zh-CN'
    ..themeMode = theme
    ..accentPreference = AccentPreference.dynamicAlbum
    ..colorStyle = ColorStyle.tinted
    ..desktopAmbientTint = true
    ..fluidColors = const [
      Color(0xFF3E6CE8), // Moonlit Sapphire Blue primary
      Color(0xFF644CE6), // Subtle Indigo Violet secondary
      Color(0xFF22429C), // Deep Velvet Sapphire base
      Color(0xFF14214A),
    ]
    ..account = const AccountProfile(
      userid: '88888888',
      token: 'demo',
      nickname: 'Hayden',
      vipType: 6,
      vipExpireText: '2028-12-31',
    )
    ..totalPlayCount = 1286
    ..totalListenSeconds = 486200;

  final songs = const <Song>[
    Song(
      id: 's1',
      hash: 'h1',
      hashFlac: 'h1f',
      mixSongId: 1001,
      title: '暗涌',
      artist: '王菲',
      album: '玩具',
      durationSec: 261,
      addedAt: 1006,
    ),
    Song(
      id: 's2',
      hash: 'h2',
      hashFlac: 'h2f',
      mixSongId: 1002,
      title: '富士山下',
      artist: '陈奕迅',
      album: 'What\'s Going On...?',
      durationSec: 259,
      addedAt: 1005,
    ),
    Song(
      id: 's3',
      hash: 'h3',
      hash320: 'h3_320',
      mixSongId: 1003,
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      durationSec: 269,
      addedAt: 1004,
    ),
    Song(
      id: 's4',
      hash: 'h4',
      hashFlac: 'h4f',
      mixSongId: 1004,
      title: '红豆',
      artist: '王菲',
      album: '唱游',
      durationSec: 256,
      addedAt: 1003,
    ),
    Song(
      id: 's5',
      hash: 'h5',
      hashFlac: 'h5f',
      mixSongId: 1005,
      title: '夜曲',
      artist: '周杰伦',
      album: '十一月的萧邦',
      durationSec: 226,
      addedAt: 1002,
    ),
    Song(
      id: 's6',
      hash: 'h6',
      mixSongId: 1006,
      title: '喜欢你',
      artist: 'G.E.M. 邓紫棋',
      album: '新的心跳',
      durationSec: 239,
      addedAt: 1001,
    ),
  ];

  app.dailySongs = songs;
  app.newSongs = songs;
  app.recentPlays = songs;
  app.queue = songs;
  app.currentIndex = 0;
  app.isPlaying = true;
  app.durationMs = 261000;
  app.positionMs = 68000;
  app.positionMsNotifier.value = 68000;
  app.audioSpec = const AudioSpecInfo(
    codec: 'FLAC',
    sampleRate: 96000,
    bitDepth: 24,
    bitrateKbps: 2840,
  );
  app.lyrics = const ParsedLyrics(
    isWordByWord: true,
    sourceLabel: '酷狗逐字 KRC',
    lines: [
      LyricLine(startMs: 54000, endMs: 61000, text: '就算天空再深 看不出裂痕'),
      LyricLine(startMs: 62000, endMs: 67500, text: '眉头 仍聚满密云'),
      LyricLine(startMs: 67600, endMs: 74000, text: '就算一屋暗灯 照不穿我身'),
      LyricLine(startMs: 74500, endMs: 81000, text: '仍可反映你心'),
      LyricLine(startMs: 82000, endMs: 89000, text: '让这口烟跳升 我身躯下沉'),
      LyricLine(startMs: 90000, endMs: 96000, text: '曾多么想多么想贴近'),
    ],
  );
  app.liveLyricNotifier.value = '就算一屋暗灯 照不穿我身';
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
      name: '深夜无损人声精选',
      songCount: 128,
    ),
    PlaylistSummary(
      id: 'pl_3',
      listId: 3,
      globalCollectionId: 'pl_3',
      name: '粤语黄金年代 · Hi-Res',
      songCount: 86,
    ),
    PlaylistSummary(
      id: 'pl_4',
      listId: 4,
      globalCollectionId: 'pl_4',
      name: 'Apple Music 爵士咖啡馆',
      songCount: 54,
      isCollected: true,
    ),
  ];
  app.cachePlaylistTracks(
    MeluneAppState.favoriteCacheKey,
    songs.reversed.toList(), // old-to-new raw KuGou order
    total: 1496,
    totalVer: 12,
    persist: false,
  );
  app.rankCharts = const [
    RankChartSummary(rankId: 6666, name: '酷狗飙升榜', updateFrequency: '每日更新'),
    RankChartSummary(rankId: 8888, name: '酷狗 TOP500', updateFrequency: '每日更新'),
    RankChartSummary(rankId: 59703, name: '蜂鸟流行音乐榜', updateFrequency: '每周更新'),
  ];
  return app;
}

Widget _wrapHarness({
  required MeluneAppState app,
  required Widget child,
  required GlobalKey boundaryKey,
}) {
  final dark = app.themeMode == ThemeMode.dark;
  final seed = dark ? const Color(0xFF6B96FF) : const Color(0xFF3456BE);
  final base = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: dark ? Brightness.dark : Brightness.light,
    style: ColorStyle.tinted,
  );
  final theme = ThemeData(
    colorScheme: base.copyWith(
      primary: seed,
      onPrimary: const Color(0xFFFFFFFF),
      surface: dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      surfaceContainerLow: dark ? const Color(0xFF111217) : const Color(0xFFF3F4F8),
      surfaceContainer: dark ? const Color(0xFF13141A) : const Color(0xFFF7F8FB),
      surfaceContainerHigh: dark ? const Color(0xFF1C1D24) : const Color(0xFFECEEF4),
      onSurface: dark ? const Color(0xFFF5F5F7) : const Color(0xFF0B0B0F),
      onSurfaceVariant: dark ? const Color(0xFFB6B7C2) : const Color(0xFF63636A),
    ),
  );
  return RepaintBoundary(
    key: boundaryKey,
    child: MeluneAppScope(
      state: app,
      child: PrismApp(
        title: '弥音 · MELUNE',
        debugShowCheckedModeBanner: false,
        themeMode: app.themeMode,
        theme: theme,
        darkTheme: theme,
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
        home: child,
      ),
    ),
  );
}

Future<void> _tryLoadWindowsCjkFonts() async {
  const candidates = [
    r'C:\Windows\Fonts\msyh.ttc',
    r'C:\Windows\Fonts\msyh.ttf',
    r'C:\Windows\Fonts\simhei.ttf',
  ];
  for (final path in candidates) {
    final f = File(path);
    if (f.existsSync()) {
      final bytes = await f.readAsBytes();
      for (final family in const ['Segoe UI Variable', 'Segoe UI', 'Microsoft YaHei UI', 'Roboto']) {
        final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
      break;
    }
  }
  final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
  final iconCandidates = [
    '$localAppData\\Pub\\Cache\\hosted\\pub.dev\\cupertino_icons-1.0.9\\assets\\CupertinoIcons.ttf',
    '$localAppData\\Pub\\Cache\\hosted\\pub.flutter-io.cn\\cupertino_icons-1.0.9\\assets\\CupertinoIcons.ttf',
  ];
  for (final p in iconCandidates) {
    final f = File(p);
    if (f.existsSync()) {
      final bytes = await f.readAsBytes();
      final iconLoader = FontLoader('packages/cupertino_icons/CupertinoIcons')
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await iconLoader.load();
      break;
    }
  }
}

Future<void> _captureBoundaryPng(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  if (!_exportPreviews) return;
  await tester.runAsync(() async {
    final ro = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 1.0);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    final outFile = File('$_previewOutDir${Platform.pathSeparator}$filename');
    await outFile.writeAsBytes(byteData!.buffer.asUint8List());
  });
}

void main() {
  setUp(() {
    MeluneConnectService.disableAutoStartInTests = true;
    MeluneStartupGuards.disableInTests = true;
    SharedPreferences.setMockInitialValues({
      'v3.connect.hostAutoStart': false,
    });
  });
  tearDown(() {
    MeluneConnectService.disableAutoStartInTests = false;
  });

  testWidgets('Edition split isolates PC Desktop (MelunePcShell) from Tablet (MeluneDesktopShell)', (tester) async {
    expect(
      MeluneEditionConfig.resolveForViewport(const Size(1360, 840), desktopOs: true, hintOverride: 'auto'),
      MeluneEdition.desktop,
    );
    expect(
      MeluneEditionConfig.resolveForViewport(const Size(1138, 640), desktopOs: false, hintOverride: 'mobile'),
      MeluneEdition.tablet,
    );
    expect(
      MeluneEditionConfig.resolveForViewport(const Size(412, 915), desktopOs: false, hintOverride: 'mobile'),
      MeluneEdition.mobile,
    );

    tester.view.physicalSize = const Size(1360, 840);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MeluneV3App(autoInitialize: false, forcedEdition: MeluneEdition.desktop),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.byType(MelunePcShell), findsOneWidget);
    expect(find.byType(MeluneDesktopShell), findsNothing);
    expect(find.byKey(const ValueKey('pc_titlebar')), findsOneWidget);
    expect(find.byKey(const ValueKey('pc_sidebar')), findsOneWidget);
    expect(find.byKey(const ValueKey('pc_center_canvas')), findsOneWidget);
    // Right inspector defaults to collapsed for wide Apple Music macOS layout & 0 idle KRC ticker
    expect(find.byKey(const ValueKey('pc_right_inspector')), findsNothing);
    expect(find.byKey(const ValueKey('pc_player_dock')), findsOneWidget);
  });

  testWidgets('Pure PC workspace navigation, newest-first favorites, 4-tab inspector & immersive Esc', (tester) async {
    tester.view.physicalSize = const Size(1360, 840);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);

    final app = _buildSeededApp(theme: ThemeMode.dark);
    final pc = PcWorkspaceState();
    final key = GlobalKey();
    addTearDown(app.dispose);
    addTearDown(pc.dispose);

    await tester.pumpWidget(
      _wrapHarness(app: app, child: MelunePcShell(initialState: pc, autoStartServices: false), boundaryKey: key),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    // Sidebar collapsible groups + compact Connect + dual-tab playlists + footer
    expect(find.text('发现音乐'), findsOneWidget);
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('弥音接力'), findsOneWidget);
    expect(find.text('扩展插件'), findsOneWidget);
    expect(find.text('偏好设置'), findsOneWidget);

    // Open Favorites playlist — 0ms instant cache hydration & newest-first sort!
    pc.openPlaylist(app.userPlaylists.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('最新添加'), findsOneWidget);
    expect(find.text('暗涌'), findsWidgets);

    // Navigate to Daily (5-column table) and verify Back / Forward history stack
    pc.goTo(PcRouteKind.daily);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('歌曲'), findsWidgets);
    expect(find.text('歌手'), findsWidgets);
    expect(find.text('专辑'), findsWidgets);
    expect(find.text('时长'), findsWidgets);
    expect(pc.canGoBack, isTrue);

    pc.goBack();
    await tester.pump();
    expect(pc.currentKind, PcRouteKind.playlist);
    expect(pc.canGoForward, isTrue);

    pc.goForward();
    await tester.pump();
    expect(pc.currentKind, PcRouteKind.daily);

    // Right inspector 4 persistent tabs (slides open over 245ms Apple panel animation)
    pc.selectInspectorTab(PcInspectorTab.queue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    expect(find.textContaining('共 6 首待播'), findsOneWidget);

    // Full-canvas native macOS left-nav Settings view
    pc.goTo(PcRouteKind.settings);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.byKey(const ValueKey('pc_settings_view')), findsOneWidget);
    expect(find.text('窗口与快捷键'), findsOneWidget);

    // Immersive stage open & layered Escape dismissal
    pc.setImmersiveOpen(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(const ValueKey('pc_immersive_stage')), findsOneWidget);
    expect(pc.handleEscape(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 340));
    expect(find.byKey(const ValueKey('pc_immersive_stage')), findsNothing);
  });

  testWidgets('SongActionSheet strictly gates 解灰换源 behind audio plugins and omits 制作人员与曲目档案', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MeluneV3App(autoInitialize: false, forcedEdition: MeluneEdition.mobile),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    final hostCtx = tester.element(find.byType(MeluneShell));
    final app = MeluneAppScope.of(hostCtx);
    const song = Song(
      id: 's1',
      hash: 'h1',
      hashFlac: 'h1f',
      mixSongId: 1001,
      title: '暗涌',
      artist: '王菲',
      album: '玩具',
      durationSec: 261,
    );
    app.queue = const [song];
    app.currentIndex = 0;

    showSongActionSheet(hostCtx, song);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    expect(find.text('暗涌'), findsWidgets);
    expect(find.text('解灰换源'), findsNothing);
    expect(find.text('查看制作人信息与曲目档案'), findsNothing);
  });

  testWidgets('Render 11 Round-2 HD Multi-Platform Preview Snapshots across PC, Mobile Landscape, 4 Visual Modes, Tablet, Car & Connect', (tester) async {
    if (_exportPreviews) {
      await tester.runAsync(_tryLoadWindowsCjkFonts);
    }
    tester.view.physicalSize = const Size(1360, 840);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);

    // 1. PC Dark Mode Home + Translucent 3-Column LiquidGlass + Sheer 76px Dock
    final appDark = _buildSeededApp(theme: ThemeMode.dark);
    final pcDark = PcWorkspaceState();
    final keyDark = GlobalKey();
    addTearDown(appDark.dispose);
    addTearDown(pcDark.dispose);

    await tester.pumpWidget(
      _wrapHarness(app: appDark, child: MelunePcShell(initialState: pcDark, autoStartServices: false), boundaryKey: keyDark),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await _captureBoundaryPng(tester, keyDark, 'r2_pc_dark_home.png');

    // 2. PC Immersive Stage — Centered Pure Lyrics (ZERO left-alignment!)
    pcDark.setImmersiveOpen(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('封面视界'), findsNothing);
    await tester.tap(find.text('纯歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await _captureBoundaryPng(tester, keyDark, 'r2_pc_lyrics_center.png');

    // 3. PC Immersive Stage — Physical Sleeve Pull-Out Vinyl Stage
    await tester.tap(find.text('黑胶'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    await _captureBoundaryPng(tester, keyDark, 'r2_pc_vinyl_stage.png');

    // 4. PC Light Mode Home + Translucent Glass Islands + Sheer Dock
    final appLight = _buildSeededApp(theme: ThemeMode.light);
    final pcLight = PcWorkspaceState();
    final keyLight = GlobalKey();
    addTearDown(appLight.dispose);
    addTearDown(pcLight.dispose);

    await tester.pumpWidget(
      _wrapHarness(app: appLight, child: MelunePcShell(initialState: pcLight, autoStartServices: false), boundaryKey: keyLight),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await _captureBoundaryPng(tester, keyLight, 'r2_pc_light_home.png');

    // 5. Mobile 844x390 Landscape Classic Split (100% visible Prev/Play/Next!)
    tester.view.physicalSize = const Size(844, 390);
    final keyLand = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: NowPlayingStage(onDismiss: () {}),
        boundaryKey: keyLand,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await _captureBoundaryPng(tester, keyLand, 'r2_mobile_landscape_split.png');

    // 6. Stage Mode: Sleeve Pull-Out Vinyl (844x390)
    final keyVinyl = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: CoverStudioStage(
          initialMode: CoverStudioMode.vinyl,
          embeddedLandscape: true,
          onExit: () {},
        ),
        boundaryKey: keyVinyl,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    await _captureBoundaryPng(tester, keyVinyl, 'r2_stage_vinyl_sleeve.png');

    // 7. Stage Mode: 1:1 Coda 3D Cover Flow w/ Symmetric Wings & Mirror Floor (1138x640)
    tester.view.physicalSize = const Size(1138, 640);
    appDark.currentIndex = 2;
    final keyCd = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: CoverStudioStage(
          initialMode: CoverStudioMode.coverFlow,
          embeddedLandscape: true,
          onExit: () {},
        ),
        boundaryKey: keyCd,
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await _captureBoundaryPng(tester, keyCd, 'r2_stage_cd_flow.png');
    appDark.currentIndex = 0;

    // 8. Stage Mode: Mechanical Split-Flap Flip Clock (1138x640)
    final keyClock = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: CoverStudioStage(
          initialMode: CoverStudioMode.standbyClock,
          embeddedLandscape: true,
          onExit: () {},
        ),
        boundaryKey: keyClock,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await _captureBoundaryPng(tester, keyClock, 'r2_stage_flip_clock.png');
    await tester.tap(find.byKey(const ValueKey('clock_theme_cycle_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await _captureBoundaryPng(tester, keyClock, 'r3_stage_clock_standby.png');

    // 8b. Stage Mode: 3-Lane Parallax Gallery Wall (1138x640)
    final keyWall = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: CoverStudioStage(
          initialMode: CoverStudioMode.galleryWall,
          embeddedLandscape: true,
          onExit: () {},
        ),
        boundaryKey: keyWall,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await _captureBoundaryPng(tester, keyWall, 'r2_stage_gallery_wall.png');

    // 9. Tablet 1138x640 First-Class Radio Tab (Zero black box, zero back btn, zero mini-bar!)
    final keyTab = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: const MeluneDesktopShell(),
        boundaryKey: keyTab,
      ),
    );
    await tester.pump();
    await tester.tap(find.text('漫游电台'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await _captureBoundaryPng(tester, keyTab, 'r2_tablet_radio.png');

    // 10. Car 1024x600 Cockpit Radio Tab (Heart above scrubber + symmetrical triad + zero mini-bar!)
    tester.view.physicalSize = const Size(1024, 600);
    final keyCar = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: const MeluneCarShell(),
        boundaryKey: keyCar,
      ),
    );
    await tester.pump();
    await tester.tap(find.text('漫游电台'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await _captureBoundaryPng(tester, keyCar, 'r2_car_cockpit.png');

    // 11. Connect 2.0 Remote Hub at 390x844 (Remote Scrubber + Volume + Zero Overflow!)
    tester.view.physicalSize = const Size(390, 844);
    final connect = MeluneConnectService.instance;
    connect.remoteIp = '192.168.31.10';
    connect.remotePort = 43828;
    connect.remoteToken = 'demo_tok';
    connect.remoteDeviceName = 'Hayden · 弥音桌面';
    connect.remotePlatform = 'windows';
    connect.remoteOnline = true;
    connect.remoteSnapshot = {
      'title': '讲不出再见',
      'artist': '谭咏麟',
      'isPlaying': true,
      'positionMs': 82000,
      'durationMs': 294000,
      'volume': 0.72,
    };
    addTearDown(() {
      connect.remoteIp = '';
      connect.remoteToken = '';
      connect.remoteOnline = false;
      connect.remoteSnapshot = const {};
    });
    final keyConn = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appLight,
        child: Surface(
          color: const Color(0xFFF2F4FA),
          child: Builder(
            builder: (ctx) => Center(
              child: GestureDetector(
                onTap: () => showOutputDeviceHubSheet(ctx),
                child: const Text('OPEN_CONN_PREVIEW'),
              ),
            ),
          ),
        ),
        boundaryKey: keyConn,
      ),
    );
    await tester.pump();
    await tester.tap(find.text('OPEN_CONN_PREVIEW'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.byKey(const ValueKey('connect_remote_scrubber')), findsOneWidget);
    await _captureBoundaryPng(tester, keyConn, 'r2_connect_remote.png');
    connect.remoteIp = '';
    connect.remoteToken = '';
    connect.remoteOnline = false;
    connect.remoteSnapshot = const {};
    await tester.runAsync(() => MeluneConnectService.instance.stopHost(appLight));

    // 12. Round 3 PC Reduced Transparency Dock & Home (1360x840)
    tester.view.physicalSize = const Size(1360, 840);
    final appReduced = _buildSeededApp(theme: ThemeMode.light)..glassPreset = GlassPreset.off;
    final pcReduced = PcWorkspaceState();
    final keyReduced = GlobalKey();
    addTearDown(appReduced.dispose);
    addTearDown(pcReduced.dispose);
    await tester.pumpWidget(
      _wrapHarness(
        app: appReduced,
        child: MelunePcShell(initialState: pcReduced, autoStartServices: false),
        boundaryKey: keyReduced,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _captureBoundaryPng(tester, keyReduced, 'r3_pc_reduced_transparency.png');

    // 13. Round 3 Mobile Home Dual-Column Customizable Quick Hub (412x915)
    tester.view.physicalSize = const Size(412, 915);
    final keyMobileHome = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: Surface(
          color: const Color(0xFF000000),
          child: HomePage(bottomInset: 110, onJumpToBrowse: () {}),
        ),
        boundaryKey: keyMobileHome,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _captureBoundaryPng(tester, keyMobileHome, 'r3_mobile_home_hub.png');

    // 14. beta.9 PC Home with "最近常听" 2x3 quick grid & translucent Apple Music polish (1360x840)
    tester.view.physicalSize = const Size(1360, 840);
    final pcHomeB9 = PcWorkspaceState();
    final keyPcHomeB9 = GlobalKey();
    addTearDown(pcHomeB9.dispose);
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: MelunePcShell(initialState: pcHomeB9, autoStartServices: false),
        boundaryKey: keyPcHomeB9,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _captureBoundaryPng(tester, keyPcHomeB9, 'b9_pc_home_recent.png');

    // 15. beta.9 PC Playlist Header with ambient gradient & AppleQualityBadge (1360x840)
    pcHomeB9.openPlaylist(appDark.userPlaylists.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await _captureBoundaryPng(tester, keyPcHomeB9, 'b9_pc_playlist_header.png');

    // 16. beta.9 PC MiniPlayer Compact Floating Window (360x104)
    tester.view.physicalSize = const Size(360, 104);
    DesktopWindowBridge.instance.isMiniMode.value = true;
    addTearDown(() => DesktopWindowBridge.instance.isMiniMode.value = false);
    final keyMiniB9 = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: MelunePcShell(initialState: pcHomeB9, autoStartServices: false),
        boundaryKey: keyMiniB9,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await _captureBoundaryPng(tester, keyMiniB9, 'b9_pc_mini_player.png');
    DesktopWindowBridge.instance.isMiniMode.value = false;

    // 17. beta.9 Mobile 360px 1200-song Queue Header with fully visible Clear/Trash button (#139)
    tester.view.physicalSize = const Size(360, 780);
    final appBigQ = _buildSeededApp(theme: ThemeMode.dark);
    appBigQ.queue = List.generate(
      1200,
      (i) => Song(
        id: 'q_$i',
        hash: 'qh_$i',
        hashFlac: i.isEven ? 'qf_$i' : null,
        title: '曲目 $i · 高解析无损',
        artist: '王菲',
        album: '唱游',
        durationSec: 240,
      ),
    );
    addTearDown(appBigQ.dispose);
    final keyQueueB9 = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appBigQ,
        child: NowPlayingStage(onDismiss: () {}, initialTab: 2),
        boundaryKey: keyQueueB9,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _captureBoundaryPng(tester, keyQueueB9, 'b9_mobile_queue_1200.png');

    // 18. beta.9 WeChat Camera-Only Warning + Single-Phone SMS Switch (#154)
    tester.view.physicalSize = const Size(412, 860);
    final keyWechatB9 = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: Surface(
          color: const Color(0xFF000000),
          child: Builder(
            builder: (ctx) => Center(
              child: GestureDetector(
                onTap: () => showLoginSheet(ctx),
                child: const Text('OPEN_LOGIN_B9'),
              ),
            ),
          ),
        ),
        boundaryKey: keyWechatB9,
      ),
    );
    await tester.pump();
    await tester.tap(find.text('OPEN_LOGIN_B9'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await _captureBoundaryPng(tester, keyWechatB9, 'b9_wechat_login.png');

    // 19. beta.9 Compliance Disclaimer Modal (412x860)
    final keyDiscB9 = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: MeluneComplianceDisclaimerDialog(
          version: '3.0.0-beta.9',
          onAccept: () {},
          onDecline: () {},
        ),
        boundaryKey: keyDiscB9,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await _captureBoundaryPng(tester, keyDiscB9, 'b9_disclaimer_dialog.png');

    // 20. beta.9 TV Cinema Stage with Dedicated Focusable Progress Bar Halo (1280x720)
    tester.view.physicalSize = const Size(1280, 720);
    final keyTvB9 = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: const MeluneTvShell(autoStartHost: false, initialTab: 0),
        boundaryKey: keyTvB9,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    final progFocus = find.byKey(const ValueKey('tv_focusable_progress_bar'));
    if (progFocus.evaluate().isNotEmpty) {
      await tester.tap(progFocus);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await _captureBoundaryPng(tester, keyTvB9, 'b9_tv_focus_progress.png');

    // 21. beta.9 Mobile Home Customize Shortcuts Full-Height Sheet (Fixes #139 blank bottom!)
    tester.view.physicalSize = const Size(412, 915);
    final keyShortB9 = GlobalKey();
    await tester.pumpWidget(
      _wrapHarness(
        app: appDark,
        child: Surface(
          color: const Color(0xFF000000),
          child: HomePage(bottomInset: 110, onJumpToBrowse: () {}),
        ),
        boundaryKey: keyShortB9,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const ValueKey('home_shortcuts_edit_btn')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await _captureBoundaryPng(tester, keyShortB9, 'b9_home_shortcuts_sheet.png');
  });
}
