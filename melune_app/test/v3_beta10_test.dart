import 'dart:convert';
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
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/now_playing/now_playing_stage.dart';
import 'package:melune_v3/ui/pages/home_page.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/settings_panel_tab.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bool _exportB10Previews = bool.fromEnvironment('EXPORT_B10_PREVIEWS');
const String _b10OutDir = String.fromEnvironment(
  'B10_PREVIEW_DIR',
  defaultValue:
      r'C:\Users\15907\.gemini\antigravity\brain\db5afadf-322d-4cf6-9965-16b2ec4619e7',
);

bool _b10FontsLoaded = false;

Future<void> _loadB10Fonts(WidgetTester tester) async {
  if (_b10FontsLoaded) return;
  _b10FontsLoaded = true;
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

Future<void> _captureB10Png(
  WidgetTester tester,
  GlobalKey key,
  String filename, {
  double pixelRatio = 1.0,
}) async {
  if (!_exportB10Previews) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (data == null) return;
    final outFile = File('$_b10OutDir${Platform.pathSeparator}$filename');
    await outFile.writeAsBytes(data.buffer.asUint8List(), flush: true);
  });
}

ParsedLyrics _buildBilingualKrcLyrics({int count = 28}) {
  final samplePairs = const [
    ('Now I see, now I see', '现在我才终于明白'),
    ('Everybody hurts some days', '每个人总会有遍体鳞伤的日子'),
    ("It's okay to be afraid", '就算觉得害怕也完全没关系'),
    ('Everybody hurts and cries', '每个人都会在深夜里独自受伤'),
    ('Everybody screams out loud', '每个人都会在风里放声呼喊'),
    ('Everybody feels this way', '每个人都曾体会过同样的孤单'),
    ("And that's okay, my friend", '一切都会慢慢好起来的'),
    ('La la la la la, hold on tight', '啦啦啦啦啦，紧紧握住微光'),
  ];
  final lines = <LyricLine>[];
  for (var i = 0; i < count; i++) {
    final start = i * 4000;
    final pair = samplePairs[i % samplePairs.length];
    final tokens = pair.$1.split(' ');
    final perWord = 3200 ~/ tokens.length;
    final words = <LyricWord>[
      for (var w = 0; w < tokens.length; w++)
        LyricWord(
          startMs: start + w * perWord,
          durationMs: perWord,
          text: w + 1 < tokens.length ? '${tokens[w]} ' : tokens[w],
        ),
    ];
    lines.add(
      LyricLine(
        startMs: start,
        endMs: start + 3900,
        text: pair.$1,
        translation: pair.$2,
        words: words,
      ),
    );
  }
  return ParsedLyrics(
    lines: lines,
    isWordByWord: true,
    hasTranslation: true,
    sourceLabel: '酷狗逐字 KRC',
  );
}

MeluneAppState _buildB10App({ThemeMode theme = ThemeMode.dark}) {
  final songs = List<Song>.generate(
    16,
    (i) => Song(
      id: 'b10_s_$i',
      hash: 'b10_h_$i',
      hashFlac: 'b10_hf_$i',
      mixSongId: 8000 + i,
      title: const [
        'Everybody Hurts',
        'Soba ni Irune - From THE FIRST TAKE',
        '一个真实的故事',
        '遗失的心跳',
        '觉悟',
        'Not snow, but U',
        '七月七日晴',
        '暗涌',
        '富士山下',
        '晴天',
        '红豆',
        '七里香',
        '十年',
        '匆匆那年',
        '夜曲',
        '江南',
      ][i],
      artist: const [
        'Avril Lavigne',
        '青山テルマ / SoulJa',
        '朱哲琴',
        '萧亚轩',
        '黎瑞恩',
        '七元',
        '许慧欣',
        '王菲',
        '陈奕迅',
        '周杰伦',
        '王菲',
        '周杰伦',
        '陈奕迅',
        '王菲',
        '周杰伦',
        '林俊杰',
      ][i],
      album: const [
        'Goodbye Lullaby',
        'THE FIRST TAKE Singles',
        '云雀飞歌',
        '我爱我',
        '你是我生命中一切',
        'Not snow, but U',
        '美丽的爱情',
        '玩具',
        "What's Going On...?",
        '叶惠美',
        '唱游',
        '七里香',
        '黑白灰',
        '匆匆那年',
        '十一月的萧邦',
        '第二天堂',
      ][i],
      albumId: 'b10_alb_$i',
      durationSec: 222 + i * 7,
      addedAt: 4000 - i,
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
      Color(0xFFE06C65),
      Color(0xFF7B4358),
      Color(0xFF2B2135),
      Color(0xFF0E0E14),
    ]
    ..account = const AccountProfile(
      userid: '1087331685',
      token: 'b10_demo_tok',
      nickname: '冬',
      vipType: 6,
      vipExpireText: '2027-02-01',
    )
    ..dailySongs = songs
    ..newSongs = songs
    ..recentPlays = songs
    ..queue = songs
    ..currentIndex = 0
    ..isPlaying = true
    ..durationMs = 222000
    ..positionMs = 9800
    ..lyrics = _buildBilingualKrcLyrics(count: 28)
    ..showTranslation = true;
  app.positionMsNotifier.value = 9800;
  app.liveLyricNotifier.value = "It's okay to be afraid";

  app.userPlaylists = const [
    PlaylistSummary(
      id: 'pl_fav',
      listId: 1,
      globalCollectionId: 'fav_1',
      name: '我喜欢的音乐',
      songCount: 1498,
      totalVer: 18,
      isFavorite: true,
    ),
    PlaylistSummary(
      id: 'pl_2',
      listId: 2,
      globalCollectionId: 'pl_2',
      name: '深夜无损精选',
      songCount: 96,
      totalVer: 5,
    ),
  ];

  app.cachePlaylistTracks(
    MeluneAppState.favoriteCacheKey,
    songs,
    total: 1498,
    reportedCount: 1498,
    totalVer: 18,
    persist: false,
  );
  app.cachePlaylistTracks(
    MeluneAppState.playlistCacheKey(app.userPlaylists[1]),
    songs,
    total: 96,
    reportedCount: 96,
    totalVer: 5,
    persist: false,
  );

  app.pluginHub.installed = [
    InstalledMelunePlugin(
      manifest: const MelunePluginManifest(
        id: 'melune-daily-checkin',
        name: '每日签到',
        version: '1.3.0',
        author: 'Community',
        description: 'v1.3.0 全面适配 MELUNE v3 宿主签到接口，支持自动领听歌 VIP 与签到统计。',
        sha256: 'sha_checkin',
        category: 'utility',
        icon: 'calendar',
      ),
      code: '',
      enabled: true,
      sourceName: '社区源',
    ),
    InstalledMelunePlugin(
      manifest: const MelunePluginManifest(
        id: 'melune-song-download',
        name: '歌曲下载',
        version: '1.3.0',
        author: 'Community',
        description: 'v1.3.0 全面适配 MELUNE v3 流式下载与跨插件解灰回退。',
        sha256: 'sha_download',
        category: 'utility',
        icon: 'download',
      ),
      code: '',
      enabled: true,
      sourceName: '社区源',
    ),
  ];

  return app;
}

Widget _wrapB10({
  required MeluneAppState app,
  required Widget child,
  required GlobalKey boundaryKey,
}) {
  final dark = app.themeMode == ThemeMode.dark;
  final seed = dark ? const Color(0xFFE06C65) : const Color(0xFFC84B47);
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
        home: DefaultTextStyle(
          style: TextStyle(
            fontFamily: 'Roboto',
            color: dark ? const Color(0xFFF5F5F7) : const Color(0xFF0B0B0F),
            decoration: TextDecoration.none,
          ),
          child: child,
        ),
      ),
    ),
  );
}

void main() {
  const pluginChannel = MethodChannel('com.xhd2005.puretone.v3/plugin_js');
  const systemChannel = MethodChannel('com.xhd2005.puretone.v3/system');

  setUpAll(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MeluneStartupGuards.disableInTests = true;
  });

  tearDown(() {
    MeluneStartupGuards.disableInTests = true;
    DesktopWindowBridge.instance.isMiniMode.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pluginChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(systemChannel, null);
  });

  group('Workstream C — PC 0ms Overlay Isolation', () {
    test('Popovers, context menu & Spotlight isolate strictly on overlayRevision', () {
      final pc = PcWorkspaceState();
      var mainNotifies = 0;
      var overlayNotifies = 0;
      pc.addListener(() => mainNotifies++);
      pc.overlayRevision.addListener(() => overlayNotifies++);

      pc.togglePopover(PcPopoverKind.lyricsQuick);
      pc.togglePopover(PcPopoverKind.connect);
      pc.togglePopover(PcPopoverKind.account);
      pc.showContextMenu(
        PcContextMenuRequest(
          position: const Offset(100, 100),
          items: [
            PcContextMenuItem(
              icon: CupertinoIcons.play_fill,
              label: '立即播放',
              onTap: () {},
            ),
          ],
        ),
      );
      pc.toggleCommandPalette();
      pc.closeOverlays();

      expect(mainNotifies, 0);
      expect(overlayNotifies, greaterThanOrEqualTo(6));
      pc.dispose();
    });
  });

  group('Workstream F1 — Issue #159 Bilingual Lyrics Recovery', () {
    test('Parses interleaved bilingual LRC, detects foreign tracks & fuzzy-merges KRC', () {
      const bilingualLrc = '''
[00:10.00]Now I see, now I see
[00:10.02]现在我才明白
[00:15.50]Everybody hurts some days
[00:15.50]每个人都会受伤
''';
      final parsedLrc = KrcParser.parseLrcText(bilingualLrc);
      expect(parsedLrc.hasTranslation, isTrue);
      expect(parsedLrc.lines.length, 2);
      expect(parsedLrc.lines[0].text, 'Now I see, now I see');
      expect(parsedLrc.lines[0].translation, '现在我才明白');
      expect(parsedLrc.lines[1].translation, '每个人都会受伤');

      expect(KrcParser.looksForeignLanguageLyrics(parsedLrc), isTrue);
      final cnLrc = KrcParser.parseLrcText('[00:05.00]故事的小黄花\n[00:09.00]从出生那年就飘着');
      expect(KrcParser.looksForeignLanguageLyrics(cnLrc), isFalse);

      // KRC with word timings but missing translation + NetEase donor offset by +320ms
      const krcTarget = ParsedLyrics(
        lines: [
          LyricLine(
            startMs: 10000,
            endMs: 14000,
            text: 'Now I see',
            words: [
              LyricWord(startMs: 10000, durationMs: 600, text: 'Now '),
              LyricWord(startMs: 10600, durationMs: 400, text: 'I '),
              LyricWord(startMs: 11000, durationMs: 900, text: 'see'),
            ],
          ),
        ],
        isWordByWord: true,
        hasTranslation: false,
        sourceLabel: '酷狗 KRC',
      );
      const donor = ParsedLyrics(
        lines: [
          LyricLine(
            startMs: 10320,
            endMs: 14200,
            text: 'Now I see',
            translation: '现在我才明白',
          ),
        ],
        hasTranslation: true,
        sourceLabel: '网易云翻译',
      );
      final merged = KrcParser.mergeSecondaryFieldFuzzy(
        krcTarget,
        donor,
        mergeTranslation: true,
        mergeRomanization: false,
        toleranceMs: 450,
      );
      expect(merged.hasTranslation, isTrue);
      expect(merged.isWordByWord, isTrue);
      expect(merged.lines.first.words?.length, 3);
      expect(merged.lines.first.translation, '现在我才明白');
    });
  });

  group('Workstream D — Unified Zero-Jump Karaoke Lyrics & Subtle Inspector Depth', () {
    test('subtleInspectorDepth produces gentle monotonic optical sigma curve', () {
      final d0 = KrcLyricsView.depthBlurSigmaForDistance(0, 2.0, subtle: true);
      final d1 = KrcLyricsView.depthBlurSigmaForDistance(1, 2.0, subtle: true);
      final d2 = KrcLyricsView.depthBlurSigmaForDistance(2, 2.0, subtle: true);
      final d3 = KrcLyricsView.depthBlurSigmaForDistance(3, 2.0, subtle: true);
      final d4 = KrcLyricsView.depthBlurSigmaForDistance(4, 2.0, subtle: true);
      expect(d0, 0.0);
      expect(d1, greaterThan(0.25));
      expect(d1, lessThan(d2));
      expect(d2, lessThan(d3));
      expect(d3, lessThan(d4));
      expect(d4, lessThanOrEqualTo(1.5));
    });
  });

  group('Workstreams B, C2 & D — PC Plugin Sections + Dual-Viewport Responsive QA', () {
    testWidgets(
      'Renders multi-section PC plugin panels, zero-overflow 900x640 narrow & 1440x900 wide layouts + HD captures',
      (tester) async {
        if (_exportB10Previews) await _loadB10Fonts(tester);
        var checkinCount = 12;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pluginChannel, (call) async {
          if (call.method == 'renderPanel') {
            return jsonEncode({
              'title': '每日签到',
              'sections': [
                {
                  'title': '今日签到状态',
                  'blocks': [
                    {
                      'type': 'hero-banner',
                      'title': '今日畅听 VIP 已就绪',
                      'subtitle': '已连续签到 $checkinCount 天 · 有效期至 2027-02-01',
                      'badge': 'VIP 已激活',
                      'tone': 'indigo',
                      'stats': [
                        {'label': '本月累计', 'value': '$checkinCount 天'},
                        {'label': '剩余天数', 'value': '30 天'},
                        {'label': '账号状态', 'value': '概念版 VIP'},
                      ],
                    },
                  ],
                },
                {
                  'title': '快捷执行操作',
                  'blocks': [
                    {
                      'type': 'button-row',
                      'buttons': [
                        {
                          'label': '立即领取今日 1 天 VIP',
                          'actionId': 'claim_day_vip',
                          'variant': 'primary',
                        },
                        {
                          'label': '升级至概念版豪华权益',
                          'actionId': 'upgrade_vip',
                        },
                      ],
                    },
                    {
                      'type': 'kv-grid',
                      'items': [
                        {'label': '宿主接口', 'value': 'claimDayVip / upgradeDayVip'},
                        {'label': '自动续期', 'value': '已开启（每日启动自动检测）'},
                      ],
                    },
                  ],
                },
              ],
            });
          }
          return null;
        });

        final app = _buildB10App(theme: ThemeMode.dark);
        final pc = PcWorkspaceState();
        final bKey = GlobalKey();

        // 1. Wide 1440x900: Plugin Panel renders multi-section blocks cleanly!
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _wrapB10(
            app: app,
            boundaryKey: bKey,
            child: MelunePcShell(initialState: pc, autoStartServices: false),
          ),
        );
        await tester.pump(const Duration(milliseconds: 260));

        pc.openPluginPage('melune-daily-checkin');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('今日签到状态'), findsOneWidget);
        expect(find.text('今日畅听 VIP 已就绪'), findsOneWidget);
        expect(find.text('立即领取今日 1 天 VIP'), findsOneWidget);
        expect(find.text('12 天'), findsOneWidget);
        await _captureB10Png(tester, bKey, 'b10_pc_plugin_sections_1440.png');

        // Verify panelRefreshTick auto-reloads silently!
        checkinCount = 13;
        app.pluginHub.bumpPanelRefresh();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('13 天'), findsOneWidget);

        // 2. Wide 1440x900: Playlist + Right Inspector Bilingual KRC with subtle optical depth!
        pc.openPlaylist(app.userPlaylists.first);
        pc.setInspectorOpen(true);
        pc.selectInspectorTab(PcInspectorTab.lyrics);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 360));
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byKey(const ValueKey('pc_locate_current_btn')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(KrcLyricsView),
            matching: find.text("It's okay to be afraid"),
          ),
          findsAtLeastNWidgets(1),
        );
        expect(find.text('就算觉得害怕也完全没关系'), findsAtLeastNWidgets(1));
        await _captureB10Png(tester, bKey, 'b10_pc_wide_inspector_lyrics_1440.png');

        // 3. Wide 1440x900: Fullscreen Immersive Stage with smooth zero-jump bilingual lyrics!
        pc.setImmersiveOpen(true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 420));
        expect(find.byKey(const ValueKey('pc_immersive_stage')), findsOneWidget);
        await _captureB10Png(tester, bKey, 'b10_pc_wide_fullscreen_stage_1440.png');
        pc.setImmersiveOpen(false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));

        // 4. Narrow 900x640 Window: ZERO RenderFlex overflow across Home, Playlist, Settings & Plugins!
        tester.view.physicalSize = const Size(900, 640);
        pc.setInspectorOpen(false);
        pc.openPlaylist(app.userPlaylists.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(tester.takeException(), isNull);
        // Header stays clean and `pc_locate_current_btn` sits cleanly in table header!
        expect(find.byKey(const ValueKey('pc_locate_current_btn')), findsOneWidget);
        await _captureB10Png(tester, bKey, 'b10_pc_narrow_playlist_900.png');

        pc.goTo(PcRouteKind.home);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);
        await _captureB10Png(tester, bKey, 'b10_pc_narrow_home_900.png');

        pc.goTo(PcRouteKind.settings);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('pc_settings_view')), findsOneWidget);

        // Ultra-narrow 780x620 Snap window triggers horizontal settings pill strip cleanly!
        tester.view.physicalSize = const Size(780, 620);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('pc_settings_horizontal_cats')),
          findsOneWidget,
        );
        await _captureB10Png(tester, bKey, 'b10_pc_narrow_settings_780.png');
        tester.view.physicalSize = const Size(900, 640);

        pc.goTo(PcRouteKind.plugins);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        pc.dispose();
        app.dispose();
      },
    );
  });

  group('Workstream E — Android Phone Landscape Immersive Status Bar Auto-Hide', () {
    testWidgets(
      'Hides system status bar in phone landscape NowPlayingStage and restores on portrait/dispose',
      (tester) async {
        if (_exportB10Previews) await _loadB10Fonts(tester);
        final hiddenCalls = <bool>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(systemChannel, (call) async {
          if (call.method == 'setImmersiveSystemBars') {
            final args = call.arguments as Map?;
            hiddenCalls.add(args?['hidden'] == true);
            return true;
          }
          return null;
        });

        final app = _buildB10App(theme: ThemeMode.dark);
        final bKey = GlobalKey();
        tester.view.physicalSize = const Size(844, 390);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _wrapB10(
            app: app,
            boundaryKey: bKey,
            child: NowPlayingStage(onDismiss: () {}, initialTab: 1),
          ),
        );
        await tester.pump(const Duration(milliseconds: 360));
        expect(hiddenCalls, contains(true));
        expect(tester.takeException(), isNull);
        await _captureB10Png(tester, bKey, 'b10_mobile_landscape_stage_844x390.png');

        // Rotate back to Portrait 390x844 -> must restore status bar!
        tester.view.physicalSize = const Size(390, 844);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(hiddenCalls.last, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        app.dispose();
      },
    );
  });

  group('Workstream F2 — Issue #160 Mobile Home Quick Hub Full-Hide & Compact First Screen', () {
    testWidgets(
      'Renders 196dp compact Home without 为你精选, full-hides quick hub cleanly & restores from Settings',
      (tester) async {
        if (_exportB10Previews) await _loadB10Fonts(tester);
        final app = _buildB10App(theme: ThemeMode.dark);
        final bKey = GlobalKey();
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _wrapB10(
            app: app,
            boundaryKey: bKey,
            child: HomePage(bottomInset: 96, onJumpToBrowse: () {}),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('为你精选'), findsNothing);
        expect(app.homeShortcutsLayout, 'horizontal');
        expect(find.byKey(const ValueKey('home_quick_hub_grid')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _captureB10Png(tester, bKey, 'b10_mobile_home_compact_390x844.png');

        // Hide ALL shortcuts + installed plugins -> entire section disappears with ZERO leftover header/card!
        for (final id in List<String>.from(app.homeShortcutOrder)) {
          app.toggleHomeShortcutVisible(id);
        }
        for (final p in app.pluginHub.installed) {
          app.toggleHomeShortcutVisible('plugin:${p.manifest.id}');
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const ValueKey('home_quick_hub_grid')), findsNothing);
        expect(
          find.byKey(const ValueKey('home_restore_shortcuts_btn')),
          findsOneWidget,
        );
        await _captureB10Png(tester, bKey, 'b10_mobile_home_fullhide_390x844.png');

        // Verify Settings Appearance pane offers layout toggle & one-click restore!
        await tester.pumpWidget(
          _wrapB10(
            app: app,
            boundaryKey: bKey,
            child: const SettingsPanelTab(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 260));
        expect(
          find.byKey(const ValueKey('settings_home_shortcuts_layout_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_home_shortcuts_restore_btn')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_home_shortcuts_restore_btn')),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(app.hiddenHomeShortcuts, isEmpty);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 80));
        app.dispose();
      },
    );
  });
}
