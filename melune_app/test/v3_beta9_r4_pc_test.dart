import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bool _exportR4Previews = bool.fromEnvironment('EXPORT_R4_PREVIEWS');
const String _r4OutDir = String.fromEnvironment(
  'R4_PREVIEW_DIR',
  defaultValue:
      r'C:\Users\15907\.gemini\antigravity\brain\db5afadf-322d-4cf6-9965-16b2ec4619e7',
);

bool _r4FontsLoaded = false;

Future<void> _loadR4Fonts(WidgetTester tester) async {
  if (_r4FontsLoaded) return;
  _r4FontsLoaded = true;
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
        loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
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

Future<void> _captureR4Png(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  if (!_exportR4Previews) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 1.0);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (data == null) return;
    final outFile = File('$_r4OutDir${Platform.pathSeparator}$filename');
    await outFile.writeAsBytes(data.buffer.asUint8List(), flush: true);
  });
}

MeluneAppState _buildR4App({ThemeMode theme = ThemeMode.dark}) {
  final songs = List<Song>.generate(
    18,
    (i) => Song(
      id: 'r4_s_$i',
      hash: 'h_$i',
      hashFlac: 'hf_$i',
      mixSongId: 5000 + i,
      title: const [
        '暗涌',
        '遗失的心跳',
        '岁月',
        '富士山下',
        '晴天',
        '七月七日晴',
        '浮夸',
        '红豆',
        '七里香',
        '十年',
        '匆匆那年',
        '夜曲',
        '江南',
        '稻香',
        '海阔天空',
        '喜欢你',
        '光年之外',
        '起风了',
      ][i],
      artist: const [
        '王菲',
        '萧亚轩',
        '那英 / 王菲',
        '陈奕迅',
        '周杰伦',
        '许慧欣',
        '陈奕迅',
        '王菲',
        '周杰伦',
        '陈奕迅',
        '王菲',
        '周杰伦',
        '林俊杰',
        '周杰伦',
        'Beyond',
        '邓紫棋',
        '邓紫棋',
        '买辣椒也用券',
      ][i],
      album: '无损典藏专辑 Vol.${i + 1}',
      albumId: 'alb_$i',
      durationSec: 215 + i * 5,
      addedAt: 2000 - i,
    ),
  );

  final app = MeluneAppState()
    ..authHydrated = true
    ..prefsHydrated = true
    ..appLanguage = 'zh-CN'
    ..themeMode = theme
    ..accentPreference = AccentPreference.dynamicAlbum
    ..colorStyle = ColorStyle.tinted
    ..desktopAmbientTint = true
    ..fluidColors = const [
      Color(0xFF5D8BF4),
      Color(0xFF8B5CF6),
      Color(0xFF223B78),
      Color(0xFF0E1324),
    ]
    ..account = const AccountProfile(
      userid: '1087331685',
      token: 'demo_tok',
      nickname: '冬',
      vipType: 6,
      vipExpireText: '2027-01-15',
    )
    ..dailySongs = songs
    ..newSongs = songs
    ..recentPlays = songs
    ..queue = songs
    ..currentIndex = 1
    ..isPlaying = true
    ..durationMs = 220000
    ..positionMs = 64000;
  app.positionMsNotifier.value = 64000;
  app.liveLyricNotifier.value = '这一刻心跳在液态光影里轻轻回荡';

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
      totalVer: 4,
    ),
  ];

  // Cache with `total` > `reportedCount` (simulating KuGou hidden tracks!)
  app.cachePlaylistTracks(
    MeluneAppState.favoriteCacheKey,
    songs,
    total: 1502,
    reportedCount: 1496,
    totalVer: 12,
    persist: false,
  );
  app.cachePlaylistTracks(
    MeluneAppState.playlistCacheKey(app.userPlaylists[1]),
    songs,
    total: 130,
    reportedCount: 128,
    totalVer: 4,
    persist: false,
  );

  // Seed installed plugins so Sidebar "已装扩展" & PcRouteKind.pluginPage are verified!
  app.pluginHub.installed = [
    InstalledMelunePlugin(
      manifest: const MelunePluginManifest(
        id: 'melune-daily-vip',
        name: '每日听歌领 VIP',
        version: '2.1.0',
        author: 'Community',
        description: '每日一键签到领取音乐概念版听歌 VIP 与签到统计面板。',
        sha256: 'sha1',
        category: 'utility',
        icon: 'sparkles',
      ),
      code: '',
      enabled: true,
      sourceName: '社区源',
    ),
    InstalledMelunePlugin(
      manifest: const MelunePluginManifest(
        id: 'melune-lyric-cleaner',
        name: '歌词净化增强',
        version: '2.3.1',
        author: 'MELUNE Official',
        description: '复合中文棚录制作信息智能净化、繁简转换与 AMLL 逐字增强。',
        sha256: 'sha2',
        category: 'visual',
        icon: 'music',
      ),
      code: '',
      enabled: true,
      sourceName: '官方源',
    ),
  ];

  return app;
}

Widget _wrapR4({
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

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MeluneStartupGuards.disableInTests = true;
  });

  tearDown(() {
    MeluneStartupGuards.disableInTests = true;
    DesktopWindowBridge.instance.isMiniMode.value = false;
  });

  group('R4 Module 2A — Favorites & Playlist 0ms SWR Cache Stability', () {
    test('Separates reportedCount from raw fetchedTotal & unifies playlistCacheKey', () {
      final app = _buildR4App();
      final fav = app.userPlaylists[0];
      final pl2 = app.userPlaylists[1];

      // Even though raw KuGou total was 1502 vs reported songCount 1496, cache stays FRESH!
      expect(
        app.isPlaylistCacheFresh(
          MeluneAppState.favoriteCacheKey,
          expectedCount: fav.songCount,
          expectedTotalVer: fav.totalVer,
        ),
        isTrue,
      );
      // Unified non-favorite playlist cache key hits immediately!
      final key2 = MeluneAppState.playlistCacheKey(pl2);
      expect(key2, 'pl_pl_2_2');
      expect(
        app.isPlaylistCacheFresh(
          key2,
          expectedCount: pl2.songCount,
          expectedTotalVer: pl2.totalVer,
        ),
        isTrue,
      );
      expect(app.getCachedPlaylistTracks(key2).length, 18);

      // Upgrading schemaVer 2 -> 3 MUST NOT invalidate cached albums!
      expect(
        MeluneAppState.isLegacyEmptyAlbumDiskPayload(
          const {'schemaVer': 2},
          app.recentPlays,
        ),
        isFalse,
      );
      app.dispose();
    });
  });

  group('R4 Modules 2B-2E — PC Liquid Glass, Plugin Pages, Taskbar Lyrics & Creative Suite', () {
    testWidgets(
      'Renders sidebar Installed Extensions, opens full-canvas plugin page, Spotlight Ctrl+K, sticky glass header, taskbar lyrics popover/settings & Mini-Player',
      (tester) async {
        if (_exportR4Previews) await _loadR4Fonts(tester);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final app = _buildR4App(theme: ThemeMode.dark);
        final pc = PcWorkspaceState();
        final bKey = GlobalKey();

        await tester.pumpWidget(
          _wrapR4(
            app: app,
            boundaryKey: bKey,
            child: MelunePcShell(initialState: pc, autoStartServices: false),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        // 1. Verify Sidebar "已装扩展" group & Dock live lyric strip + "词" quick popover
        expect(find.text('已装扩展'), findsOneWidget);
        expect(find.byKey(const ValueKey('pc_sidebar_plugin_melune-daily-vip')), findsOneWidget);
        expect(find.text('这一刻心跳在液态光影里轻轻回荡'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('pc_dock_lyrics_pill')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(find.byKey(const ValueKey('pc_popover_taskbar_lyrics_toggle')), findsOneWidget);
        expect(find.text('Windows 任务栏歌词'), findsOneWidget);
        await _captureR4Png(tester, bKey, 'b9r4_pc_home_lyrics_popover.png');

        // Dismiss popover & open Spotlight Ctrl+K via titlebar pill
        pc.closeOverlays();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        await tester.tap(find.byKey(const ValueKey('pc_titlebar_spotlight_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(find.byKey(const ValueKey('pc_command_palette')), findsOneWidget);
        expect(find.textContaining('Windows 任务栏左侧歌词'), findsOneWidget);
        await _captureR4Png(tester, bKey, 'b9r4_pc_spotlight_ctrlk.png');
        expect(pc.handleEscape(), isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));

        // 2. Open Full-Canvas Plugin Page directly from Sidebar "已装扩展"
        await tester.tap(find.byKey(const ValueKey('pc_sidebar_plugin_melune-daily-vip')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(find.byKey(const ValueKey('pc_plugin_page_melune-daily-vip')), findsOneWidget);
        await _captureR4Png(tester, bKey, 'b9r4_pc_plugin_page.png');

        // 3. Open Playlist -> scroll down to trigger Sticky Liquid Glass Header Bar!
        pc.openPlaylist(app.userPlaylists.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -320));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('pc_sticky_glass_header')), findsOneWidget);
        await _captureR4Png(tester, bKey, 'b9r4_pc_playlist_sticky_bar.png');

        // 4. Open Desktop & Taskbar Lyrics Settings pane
        pc.goTo(PcRouteKind.settings, settingsCategory: 4);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(find.text('桌面与任务栏歌词'), findsOneWidget);
        expect(find.text('任务栏歌词停靠位置'), findsOneWidget);
        await _captureR4Png(tester, bKey, 'b9r4_pc_taskbar_lyrics_settings.png');

        // 5. Verify Liquid Glass Mini-Player Overhaul
        tester.view.physicalSize = const Size(380, 112);
        DesktopWindowBridge.instance.isMiniMode.value = true;
        await tester.pump(const Duration(milliseconds: 220));
        expect(find.byKey(const ValueKey('pc_mini_player_view')), findsOneWidget);
        await _captureR4Png(tester, bKey, 'b9r4_pc_mini_player.png');

        DesktopWindowBridge.instance.isMiniMode.value = false;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        pc.dispose();
        app.dispose();
      },
    );
  });
}
