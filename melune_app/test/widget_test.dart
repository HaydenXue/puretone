import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/sheets/lyric_workshop_sheet.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/shell/desktop_shell.dart';
import 'package:melune_v3/ui/shell/melune_shell.dart';
import 'package:melune_v3/ui/widgets/plugin_panel_renderer.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MeluneStartupGuards.disableInTests = true;
    final pd = TestWidgetsFlutterBinding.instance.platformDispatcher;
    pd.localeTestValue = const Locale('zh', 'CN');
    pd.localesTestValue = const [Locale('zh', 'CN')];
  });
  tearDown(() {
    final pd = TestWidgetsFlutterBinding.instance.platformDispatcher;
    pd.clearLocaleTestValue();
    pd.clearLocalesTestValue();
  });

  testWidgets(
    'MELUNE v3.0 Mobile GooSurface Dock, Home, Discover, Library & Search morph cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.mobile,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('主页'), findsWidgets);
      expect(find.text('发现'), findsWidgets);
      expect(find.text('资料库'), findsWidgets);
      expect(find.byIcon(CupertinoIcons.search), findsWidgets);

      await tester.tap(find.text('发现').last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('漫游电台'), findsWidgets);

      await tester.tap(find.text('资料库').last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('音乐云盘'), findsOneWidget);
      expect(find.text('本地无损音乐'), findsOneWidget);
    },
  );

  testWidgets(
    'MELUNE v3.0 Desktop Edition renders Left Glass Sidebar + Floating Transport Dock cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.tablet,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('主页'), findsWidgets);
      expect(find.text('发现'), findsWidgets);
      expect(find.text('资料库'), findsWidgets);
      expect(find.text('弥音接力'), findsWidgets);
    },
  );

  testWidgets(
    'MELUNE v3.0 TV Edition renders Cinema Stage + Built-in Phone Cast with ZERO Plugin Hub',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.tv,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('弥音 TV'), findsWidgets);
      expect(find.text('正在播放'), findsWidgets);
      expect(find.text('手机接力'), findsWidgets);
      expect(find.text('扩展插件'), findsNothing);
    },
  );

  testWidgets(
    'MELUNE v3.0 Car Edition renders Landscape Driving Cockpit + Right-Weighted Lyrics cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.car,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('驾驶歌词'), findsWidgets);
      expect(find.text('漫游电台'), findsWidgets);
      expect(find.text('资料库'), findsWidgets);
      expect(find.text('顺序'), findsWidgets);
    },
  );

  testWidgets(
    'Tablet Landscape 1138x640 auto-resolves collapsible iPadOS Sidebar while Phone Portrait uses MeluneShell',
    (tester) async {
      // Verify pure viewport resolution for Android Mobile APK across MuMu Tablet vs Phone sizes
      final tabletEdition = MeluneEditionConfig.resolveForViewport(
        const Size(1138, 640),
        desktopOs: false,
        hintOverride: 'mobile',
      );
      final phoneEdition = MeluneEditionConfig.resolveForViewport(
        const Size(412, 915),
        desktopOs: false,
        hintOverride: 'mobile',
      );
      expect(tabletEdition, MeluneEdition.tablet);
      expect(phoneEdition, MeluneEdition.mobile);

      tester.view.physicalSize = const Size(1138, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MeluneV3App(
          autoInitialize: false,
          forcedEdition: tabletEdition,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(find.byType(MeluneDesktopShell), findsOneWidget);
      expect(find.byType(MeluneShell), findsNothing);
      expect(find.text('弥音接力'), findsWidgets);

      // Phone Portrait resolves mobile floating dock cleanly
      tester.view.physicalSize = const Size(412, 915);
      await tester.pumpWidget(
        MeluneV3App(
          autoInitialize: false,
          forcedEdition: phoneEdition,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byType(MeluneShell), findsOneWidget);
    },
  );

  testWidgets(
    'Pinned Top Search Bar mounts cleanly via bottom Search droplet and retains focus across IME viewInsets resize',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.mobile,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byIcon(CupertinoIcons.search).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 380));

      final searchFieldFinder = find.byKey(const ValueKey('melune_top_search_field'));
      expect(searchFieldFinder, findsOneWidget);

      await tester.tap(searchFieldFinder);
      await tester.pump();

      // Simulate Android IME keyboard popping up (bottom viewInset 0 -> 300)
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // Top search field MUST remain mounted & focused without dismissing IME!
      expect(searchFieldFinder, findsOneWidget);
      final tf = tester.widget<TextField>(searchFieldFinder);
      expect(tf.focusNode?.hasFocus, isTrue);
    },
  );

  testWidgets(
    'TV Edition Search tab uses native 10-Foot D-Pad UI with ZERO mobile avatar orb',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.tv,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('搜索'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(MeluneAvatarOrb), findsNothing);
      expect(find.text('扩展插件'), findsNothing);
    },
  );

  test('Regression: Shuffle PlayNext priority (#28), Connect platform labels (#125) & Monochrome orb', () {
    final app = MeluneAppState();
    app.queue = List.generate(
      6,
      (i) => Song(id: 's$i', hash: 'h$i', title: 'Track $i', artist: 'Artist', album: 'Alb', durationSec: 200),
    );
    app.currentIndex = 0;
    app.playMode = PlayMode.shuffle;

    final urgent = const Song(
      id: 'urgent_1',
      hash: 'hu1',
      title: 'Play Next Song',
      artist: 'A',
      album: 'B',
      durationSec: 180,
    );
    app.addNextInQueue(urgent);
    final nextIdx = app.resolveNextTrackIndex(rng: math.Random(42));
    expect(app.queue[nextIdx].id, 'urgent_1');

    // Connect 2.0 platform labels (#125)
    expect(MeluneConnectService.deviceLabelForPlatform('android-tv'), '电视');
    expect(MeluneConnectService.deviceLabelForPlatform('android-car'), '车机');
    expect(MeluneConnectService.deviceLabelForPlatform('android-tablet'), '平板');
    expect(MeluneConnectService.deviceLabelForPlatform('windows'), '电脑');
    expect(MeluneConnectService.deviceLabelForPlatform('macos'), 'Mac');

    // Minimalist monochrome accent orb syncs ColorStyle.monochrome
    app.setAccentPreference(AccentPreference.monochrome);
    expect(app.colorStyle, ColorStyle.monochrome);
    app.setAccentPreference(AccentPreference.moonlitIndigo);
    expect(app.colorStyle, ColorStyle.vivid);
  });

  testWidgets('PluginPanelRenderer renders all 24 melune-ext/v1 declarative blocks cleanly', (tester) async {
    final app = MeluneAppState();
    final fired = <String>[];
    final all24Blocks = <Map<String, dynamic>>[
      {'type': 'hero-banner', 'title': '测试插件', 'subtitle': '全积木验收', 'badge': 'v1'},
      {'type': 'compact-header', 'title': '紧凑顶栏', 'subtitle': '子标题'},
      {'type': 'hero-stat', 'label': '已扫描', 'value': '128', 'unit': '首'},
      {'type': 'notice', 'tone': 'info', 'title': '提示', 'message': '沙盒运行正常'},
      {
        'type': 'button-row',
        'buttons': [
          {'label': '执行动作', 'actionId': 'run_now', 'variant': 'primary'},
        ],
      },
      {
        'type': 'action-list',
        'title': '操作列表',
        'items': [
          {'title': '导入歌单', 'subtitle': '支持多平台', 'actionId': 'import'},
        ],
      },
      {
        'type': 'track-list',
        'title': '曲目',
        'tracks': [
          {'id': 't1', 'title': '暗涌.mp3', 'artist': '王菲'},
        ],
      },
      {
        'type': 'media-grid',
        'title': '媒体网格',
        'items': [
          {'title': '精选集', 'subtitle': '12 首'},
        ],
      },
      {
        'type': 'tile-grid',
        'items': [
          {'label': '音源', 'value': '6 个'},
        ],
      },
      {
        'type': 'segmented',
        'label': '模式',
        'value': 'a',
        'options': [
          {'value': 'a', 'label': '标准'},
          {'value': 'b', 'label': '高品'},
        ],
        'actionId': 'seg',
      },
      {
        'type': 'filter-chips',
        'value': 'all',
        'options': [
          {'value': 'all', 'label': '全部'},
        ],
        'actionId': 'chip',
      },
      {'type': 'toggle', 'label': '自动签到', 'value': true, 'actionId': 'tog'},
      {'type': 'stepper', 'label': '并发数', 'value': 3, 'min': 1, 'max': 8, 'actionId': 'step'},
      {'type': 'search-bar', 'placeholder': '搜索插件曲库', 'actionId': 'search'},
      {'type': 'text-input', 'label': '歌单链接', 'placeholder': 'https://...', 'actionId': 'input'},
      {'type': 'file-picker', 'label': '选择本地脚本', 'actionId': 'pick'},
      {
        'type': 'kv-grid',
        'items': [
          {'label': '引擎', 'value': 'melune-ext/v1'},
        ],
      },
      {
        'type': 'collapsible',
        'title': '高级日志',
        'defaultOpen': true,
        'blocks': [
          {'type': 'notice', 'message': '嵌套积木正常'},
        ],
      },
      {'type': 'progress', 'label': '同步进度', 'value': 65},
      {
        'type': 'steps',
        'items': [
          {'title': '步骤 1', 'status': 'done'},
          {'title': '步骤 2', 'status': 'active'},
        ],
      },
      {
        'type': 'calendar',
        'title': '签到日历',
        'year': 2026,
        'month': 12,
        'checkedDates': ['2026-12-29'],
      },
      {'type': 'qr-card', 'title': '扫码登录', 'qrData': 'https://melune.eu.cc'},
      {'type': 'copy-code', 'label': '配对码', 'code': 'MELUNE-304'},
      {
        'type': 'badge-list',
        'items': [
          {'label': '无损', 'tone': 'success'},
        ],
      },
    ];

    await tester.pumpWidget(
      MeluneAppScope(
        state: app,
        child: PrismApp(
          themeMode: ThemeMode.dark,
          home: Surface(
            color: const Color(0xFF000000),
            child: SingleChildScrollView(
              child: PluginPanelRenderer(
                pluginId: 'test-plugin',
                blocks: all24Blocks,
                onAction: (actionId, [payload]) async {
                  fired.add(actionId);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('测试插件'), findsOneWidget);
    expect(find.text('暗涌'), findsOneWidget); // .mp3 stripped cleanly!
    expect(find.text('MELUNE-304'), findsOneWidget);
    await tester.tap(find.text('执行动作'));
    await tester.pump();
    expect(fired, contains('run_now'));
  });

  testWidgets(
    'KrcLyricsView applies monotonic full-screen blur (dist >= 5 never snaps sharp) and unblurs cleanly while scrolling',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = MeluneAppState();
      app.lyrics = ParsedLyrics(
        lines: List.generate(
          24,
          (i) => LyricLine(
            startMs: i * 4000,
            endMs: (i + 1) * 4000,
            text: '第 ${i + 1} 句苹果音乐景深测试歌词',
          ),
        ),
      );

      await tester.pumpWidget(
        MeluneAppScope(
          state: app,
          child: PrismApp(
            themeMode: ThemeMode.dark,
            home: Surface(
              color: const Color(0xFF0A0A0F),
              child: KrcLyricsView(onSeekMs: (_) {}),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // At least 6 non-active lines (including dist >= 5) MUST be blurred — never clipped at 4!
      final blurredBeforeScroll = find.byType(ImageFiltered).evaluate().length;
      expect(blurredBeforeScroll, greaterThanOrEqualTo(6));

      // Start dragging the lyrics list -> ALL lines must unblur within 180ms!
      await tester.drag(find.byType(ListView), const Offset(0, -180));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.byType(ImageFiltered).evaluate().length, 0);

      // After idle 2.4s + 380ms restore animation, depth blur smoothly returns!
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byType(ImageFiltered).evaluate().length, greaterThanOrEqualTo(5));

      // Verify anti-mosaic progressive optical depth curve (gentle: 0.45σ -> 1.55σ)
      expect(KrcLyricsView.depthBlurSigmaForDistance(0, 2.0), 0.0);
      expect(KrcLyricsView.depthBlurSigmaForDistance(1, 2.0), closeTo(0.45, 0.01));
      expect(KrcLyricsView.depthBlurSigmaForDistance(2, 2.0), closeTo(0.90, 0.01));
      expect(KrcLyricsView.depthBlurSigmaForDistance(3, 2.0), closeTo(1.25, 0.01));
      expect(KrcLyricsView.depthBlurSigmaForDistance(5, 2.0), closeTo(1.55, 0.01));
    },
  );

  testWidgets(
    'AppleSheetGrabber shows on Mobile BottomSheet and hides on Tablet/PC/TV/Car SideSheet',
    (tester) async {
      await tester.pumpWidget(
        PrismApp(
          themeMode: ThemeMode.dark,
          home: SheetProvider<void>(
            type: SheetType.bottomSheet,
            child: const AppleSheetGrabber(),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Container), findsOneWidget);

      await tester.pumpWidget(
        PrismApp(
          themeMode: ThemeMode.dark,
          home: SheetProvider<void>(
            type: SheetType.sideSheet,
            child: const AppleSheetGrabber(),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Container), findsNothing);
    },
  );

  testWidgets(
    'SongActionSheet hides Download without plugin & LyricWorkshop omits Multi-Source Lyric Engine',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const testSong = Song(
        id: 'kg_1',
        hash: 'aabbcc',
        title: '暗涌',
        artist: 'Mr.',
        album: 'Everyone Concert 2',
        durationSec: 268,
        hashFlac: 'aabbcc_flac',
      );

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.mobile,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      final hostCtx = tester.element(find.byType(MeluneShell));
      final app = MeluneAppScope.of(hostCtx);
      app.queue = const [testSong];
      app.currentIndex = 0;

      // 1. SongActionSheet: colorful AppleSquircleBadge tiles, ZERO built-in '下载' when plugin absent!
      showSongActionSheet(hostCtx, testSong);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('暗涌'), findsOneWidget);
      expect(find.text('下一首'), findsOneWidget);
      expect(find.text('解灰换源'), findsNothing);
      expect(find.byType(AppleSquircleBadge), findsWidgets);
      expect(find.text('下载'), findsNothing);
      expect(find.text('查看制作人信息与曲目档案'), findsNothing);
      expect(find.textContaining('6 源歌词'), findsNothing);

      Navigator.of(hostCtx).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // 2. LyricWorkshopSheet: ZERO '多源歌词引擎'!
      showLyricWorkshopSheet(hostCtx);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('歌词工坊'), findsWidgets);
      expect(find.textContaining('多源歌词引擎'), findsNothing);
    },
  );

  testWidgets(
    'Tablet DesktopShell uses AppleFrostedPanel for Sidebar (single Tier-1 LiquidGlass dock) & nested right-pane Navigator',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MeluneV3App(
          autoInitialize: false,
          forcedEdition: MeluneEdition.tablet,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      // Sidebar uses zero-capture AppleFrostedPanel; ONLY the floating capsule transport dock uses LiquidGlass!
      expect(find.byType(AppleFrostedPanel), findsOneWidget);
      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(MeluneDesktopContentScope), findsOneWidget);

      // Push '漫游电台' from Sidebar -> opens inside right pane while Left Sidebar remains mounted!
      await tester.tap(find.text('漫游电台').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 380));
      expect(find.byType(AppleFrostedPanel), findsOneWidget);
      expect(find.text('弥音接力'), findsOneWidget);
    },
  );
}
