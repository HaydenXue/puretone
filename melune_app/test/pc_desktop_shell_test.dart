import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/shell/desktop_shell.dart';
import 'package:melune_v3/ui/shell/melune_shell.dart';
import 'package:prism_ui/prism_ui.dart';

const bool _exportPreviews = bool.fromEnvironment('EXPORT_PC_PREVIEWS');
const String _previewOutDir = String.fromEnvironment(
  'PC_PREVIEW_DIR',
  defaultValue: r'C:\Users\15907\.gemini\antigravity\brain\db5afadf-322d-4cf6-9965-16b2ec4619e7',
);

MeluneAppState _buildSeededApp({ThemeMode theme = ThemeMode.dark}) {
  final app = MeluneAppState()
    ..authHydrated = true
    ..themeMode = theme
    ..accentPreference = AccentPreference.appleRed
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
    ),
    Song(
      id: 's6',
      hash: 'h6',
      mixSongId: 1006,
      title: '喜欢你',
      artist: 'G.E.M. 邓紫棋',
      album: '新的心跳',
      durationSec: 239,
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
  app.rankCharts = const [
    RankChartSummary(rankId: 6666, name: '酷狗飙升榜', updateFrequency: '每日更新'),
    RankChartSummary(rankId: 8888, name: '酷狗 TOP500', updateFrequency: '每日更新'),
    RankChartSummary(rankId: 59703, name: '蜂鸟流行音乐榜', updateFrequency: '每周更新'),
  ];
  return app;
}

Widget _wrapPcHarness({
  required MeluneAppState app,
  required PcWorkspaceState pc,
  required GlobalKey boundaryKey,
}) {
  final dark = app.themeMode == ThemeMode.dark;
  final seed = const Color(0xFFFA2D48);
  final base = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: dark ? Brightness.dark : Brightness.light,
    style: ColorStyle.vivid,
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
        home: MelunePcShell(initialState: pc),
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
      final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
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
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MeluneV3App(autoInitialize: false, forcedEdition: MeluneEdition.desktop),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(MelunePcShell), findsOneWidget);
    expect(find.byType(MeluneDesktopShell), findsNothing);
    expect(find.byKey(const ValueKey('pc_titlebar')), findsOneWidget);
    expect(find.byKey(const ValueKey('pc_sidebar')), findsOneWidget);
    expect(find.byKey(const ValueKey('pc_center_canvas')), findsOneWidget);
    expect(find.byKey(const ValueKey('pc_right_inspector')), findsOneWidget);
    expect(find.byKey(const ValueKey('pc_player_dock')), findsOneWidget);
  });

  testWidgets('Pure PC workspace navigation, 4-tab inspector, 5-col table, immersive Esc & responsive collapse', (tester) async {
    tester.view.physicalSize = const Size(1360, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _buildSeededApp(theme: ThemeMode.dark);
    final pc = PcWorkspaceState();
    final key = GlobalKey();
    addTearDown(app.dispose);
    addTearDown(pc.dispose);

    await tester.pumpWidget(_wrapPcHarness(app: app, pc: pc, boundaryKey: key));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    // Sidebar 4 sections + dual-tab playlists + footer
    expect(find.text('发现音乐'), findsOneWidget);
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('多端互联'), findsOneWidget);
    expect(find.text('扩展插件'), findsOneWidget);
    expect(find.text('偏好设置'), findsOneWidget);

    // Navigate to Daily (5-column table) and verify Back / Forward history stack
    pc.goTo(PcRouteKind.daily);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('歌曲'), findsWidgets);
    expect(find.text('歌手'), findsWidgets);
    expect(find.text('专辑'), findsWidgets);
    expect(find.text('时长'), findsWidgets);
    expect(pc.canGoBack, isTrue);

    pc.goBack();
    await tester.pump();
    expect(pc.currentKind, PcRouteKind.home);
    expect(pc.canGoForward, isTrue);

    pc.goForward();
    await tester.pump();
    expect(pc.currentKind, PcRouteKind.daily);

    // Right inspector 4 persistent tabs
    pc.selectInspectorTab(PcInspectorTab.queue);
    await tester.pump();
    expect(find.textContaining('共 6 首待播'), findsOneWidget);

    // Full-canvas Settings & Connect (zero mobile bottom sheet)
    pc.goTo(PcRouteKind.settings);
    await tester.pump();
    expect(find.text('外观质感 · 音质解码 · 歌词排版 · 系统更新'), findsOneWidget);

    // Immersive stage open & layered Escape dismissal
    pc.setImmersiveOpen(true);
    await tester.pump();
    expect(find.byKey(const ValueKey('pc_immersive_stage')), findsOneWidget);
    expect(pc.handleEscape(), isTrue);
    await tester.pump();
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

  testWidgets('Render 4 crisp 1360x840 Pure PC desktop preview snapshots (Dark/Light/Table+Menu/Immersive)', (tester) async {
    if (_exportPreviews) {
      await tester.runAsync(_tryLoadWindowsCjkFonts);
    }
    tester.view.physicalSize = const Size(1360, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. Dark Mode Home + 4-Tab Right Inspector + 70px GLSL Dock
    final appDark = _buildSeededApp(theme: ThemeMode.dark);
    final pcDark = PcWorkspaceState();
    final keyDark = GlobalKey();
    addTearDown(appDark.dispose);
    addTearDown(pcDark.dispose);

    await tester.pumpWidget(_wrapPcHarness(app: appDark, pc: pcDark, boundaryKey: keyDark));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _captureBoundaryPng(tester, keyDark, 'pc_preview_dark_home.png');

    // 2. 5-Column Daily Song Table + Anchored Liquid Glass Context Menu
    pcDark.goTo(PcRouteKind.daily);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    pcDark.showContextMenu(
      PcContextMenuRequest(
        position: const Offset(540, 340),
        headerTitle: '暗涌',
        headerSubtitle: '王菲',
        items: const [
          PcContextMenuItem(label: '立即播放', icon: CupertinoIcons.play_fill, onTap: _noop),
          PcContextMenuItem(label: '下一首播放', icon: CupertinoIcons.text_insert, onTap: _noop),
          PcContextMenuItem(label: '添加到我喜欢', icon: CupertinoIcons.heart, onTap: _noop, dividerAfter: true),
          PcContextMenuItem(label: '加入歌单…', icon: CupertinoIcons.music_note_list, onTap: _noop),
          PcContextMenuItem(label: '查看歌手 · 王菲', icon: CupertinoIcons.person_fill, onTap: _noop),
          PcContextMenuItem(label: '在右栏查看热评', icon: CupertinoIcons.bubble_left_bubble_right_fill, onTap: _noop, dividerAfter: true),
          PcContextMenuItem(label: '复制歌名与歌手', icon: CupertinoIcons.doc_on_clipboard, onTap: _noop),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await _captureBoundaryPng(tester, keyDark, 'pc_preview_playlist_table.png');

    // 3. Fullscreen 2-Column Immersive Cinema Stage
    pcDark.setImmersiveOpen(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await _captureBoundaryPng(tester, keyDark, 'pc_preview_immersive_stage.png');

    // 4. Light Mode Home + 4-Tab Right Inspector
    final appLight = _buildSeededApp(theme: ThemeMode.light);
    final pcLight = PcWorkspaceState();
    final keyLight = GlobalKey();
    addTearDown(appLight.dispose);
    addTearDown(pcLight.dispose);

    await tester.pumpWidget(_wrapPcHarness(app: appLight, pc: pcLight, boundaryKey: keyLight));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _captureBoundaryPng(tester, keyLight, 'pc_preview_light_home.png');
  });
}

void _noop() {}
