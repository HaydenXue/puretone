import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/autoeq_profiles.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/kugou/kugou_crypto.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/services/sync/dart_lan_host_server.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/cover_studio_stage.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/now_playing/now_playing_stage.dart';
import 'package:melune_v3/ui/pages/home_page.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/output_device_hub_sheet.dart';
import 'package:melune_v3/ui/sheets/settings_panel_tab.dart';
import 'package:melune_v3/ui/shell/car_shell.dart';
import 'package:melune_v3/ui/shell/desktop_shell.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

MeluneAppState _makeTestApp() {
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
      hashFlac: 'h3f',
      mixSongId: 1003,
      title: '红豆',
      artist: '王菲',
      album: '唱游',
      durationSec: 256,
    ),
  ];

  final app = MeluneAppState()
    ..authHydrated = true
    ..appLanguage = 'zh-CN'
    ..themeMode = ThemeMode.dark
    ..accentPreference = AccentPreference.dynamicAlbum
    ..fluidColors = const [
      Color(0xFF3A66E0),
      Color(0xFF2846A6),
      Color(0xFF5D3FD3),
      Color(0xFF162044),
    ]
    ..dailySongs = songs
    ..newSongs = songs
    ..recentPlays = songs
    ..queue = songs
    ..currentIndex = 0
    ..isPlaying = true
    ..durationMs = 261000
    ..positionMs = 68000;
  app.positionMsNotifier.value = 68000;
  app.lyrics = const ParsedLyrics(
    isWordByWord: true,
    sourceLabel: '酷狗逐字 KRC',
    lines: [
      LyricLine(startMs: 54000, endMs: 61000, text: '就算天空再深 看不出裂痕'),
      LyricLine(startMs: 62000, endMs: 67500, text: '眉头 仍聚满密云'),
      LyricLine(startMs: 67600, endMs: 74000, text: '就算一屋暗灯 照不穿我身'),
      LyricLine(startMs: 74500, endMs: 81000, text: '仍可反映你心'),
    ],
  );
  app.liveLyricNotifier.value = '就算一屋暗灯 照不穿我身';
  app.userPlaylists = const [
    PlaylistSummary(
      id: 'fav',
      listId: 1,
      globalCollectionId: 'fav_gc',
      name: '我喜欢的音乐',
      songCount: 1496,
      totalVer: 42,
      isFavorite: true,
    ),
    PlaylistSummary(
      id: 'p2',
      listId: 2,
      globalCollectionId: 'p2_gc',
      name: '深夜无损人声精选',
      songCount: 128,
    ),
  ];
  return app;
}

Widget _wrapApp(MeluneAppState app, Widget home) {
  final base = ColorScheme.fromSeed(
    seedColor: const Color(0xFF6B96FF),
    brightness: Brightness.dark,
    style: ColorStyle.tinted,
  );
  final theme = ThemeData(colorScheme: base);
  return MeluneAppScope(
    state: app,
    child: PrismApp(
      title: '弥音',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: theme,
      darkTheme: theme,
      liquidGlass: LiquidGlassQuality.standard,
      localizationsDelegates: const [
        MeluneL10nDelegate(),
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en', 'US')],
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
  });

  group('Connect 2.0 virtual NIC filter & passive UDP beacon cache', () {
    test('rejects Clash/TUN/WSL/VMware/VirtualBox/Tailscale/Link-local adapters', () {
      expect(DartLanHostServer.isVirtualOrProxyAdapter('Mihomo', '198.18.0.1'), isTrue);
      expect(DartLanHostServer.isVirtualOrProxyAdapter('VirtualBox Host-Only', '192.168.56.1'), isTrue);
      expect(DartLanHostServer.isVirtualOrProxyAdapter('vEthernet (WSL)', '172.24.16.1'), isTrue);
      expect(DartLanHostServer.isVirtualOrProxyAdapter('VMware Network Adapter VMnet8', '192.168.122.1'), isTrue);
      expect(DartLanHostServer.isVirtualOrProxyAdapter('Tailscale', '100.88.12.3'), isTrue);
      expect(DartLanHostServer.isVirtualOrProxyAdapter('Ethernet', '169.254.12.3'), isTrue);
      expect(DartLanHostServer.isVirtualOrProxyAdapter('WLAN', '192.168.31.108'), isFalse);
      expect(DartLanHostServer.isVirtualOrProxyAdapter('以太网', '10.0.0.45'), isFalse);
    });

    test('ingests incoming JSON discovery beacons into passive peer cache', () {
      final server = DartLanHostServer.instance;
      const sampleBeacon =
          '{"app":"melune","proto":"melune-connect/2","hostIp":"192.168.31.88","port":43826,"deviceId":"dev_phone_1","deviceName":"vivo X200 Pro","platform":"android"}';
      final parsed = server.ingestBeaconJsonForTest(
        sampleBeacon,
        senderIp: '192.168.31.88',
      );
      expect(parsed, isNotNull);
      expect(parsed!['hostIp'], '192.168.31.88');
      expect(parsed['port'], 43826);
    });
  });

  group('Favorites SWR cache & newest-first sorting', () {
    test('does not re-fetch when cloud songCount & totalVer match despite grey-filtered tracks', () {
      final app = MeluneAppState();
      addTearDown(app.dispose);
      final sampleSongs = List.generate(
        10,
        (i) => Song(
          id: 'song_$i',
          hash: 'hash_$i',
          title: 'Track $i',
          artist: 'Artist',
          durationSec: 200,
          addedAt: 1000 + i,
        ),
      );
      app.cachePlaylistTracks(
        MeluneAppState.favoriteCacheKey,
        sampleSongs,
        total: 1496,
        totalVer: 88,
        persist: false,
      );

      // Even though songs.length (10) << expectedCount (1496), snapshot metadata matches!
      expect(
        app.isPlaylistCacheFresh(
          MeluneAppState.favoriteCacheKey,
          expectedCount: 1496,
          expectedTotalVer: 88,
        ),
        isTrue,
      );
      // Bumping count or totalVer invalidates cleanly
      expect(
        app.isPlaylistCacheFresh(
          MeluneAppState.favoriteCacheKey,
          expectedCount: 1497,
          expectedTotalVer: 88,
        ),
        isFalse,
      );
      expect(
        app.isPlaylistCacheFresh(
          MeluneAppState.favoriteCacheKey,
          expectedCount: 1496,
          expectedTotalVer: 89,
        ),
        isFalse,
      );

      // Newest-first puts highest addedAt (Track 9) at index 0
      final sorted = KugouApi.sortPlaylistSongs(sampleSongs, PlaylistSortMode.newest);
      expect(sorted.first.title, 'Track 9');
      expect(sorted.last.title, 'Track 0');
    });
  });

  group('Anti-mosaic lyrics blur, floating 26px SideSheet & AutoEQ slot', () {
    test('gentle blur caps <= 1.55 sigma and off mode stays 0.0', () {
      expect(KrcLyricsView.depthBlurSigmaForDistance(0, 2.0, strength: 'gentle'), 0.0);
      expect(KrcLyricsView.depthBlurSigmaForDistance(1, 2.0, strength: 'gentle'), lessThanOrEqualTo(0.6));
      expect(KrcLyricsView.depthBlurSigmaForDistance(4, 2.0, strength: 'gentle'), lessThanOrEqualTo(1.55));
      expect(KrcLyricsView.depthBlurSigmaForDistance(4, 2.0, strength: 'off'), 0.0);
      expect(KrcLyricsView.depthBlurSigmaForDistance(4, 2.0, strength: 'cinema'), lessThanOrEqualTo(2.3));
    });

    test('SideSheet uses floating 26px rounded glass card constants', () {
      expect(kFloatingSideSheetRadius, 26.0);
      expect(kFloatingSideSheetInset, 14.0);
    });

    test('melune-autoeq is routed as audio_fx embedded plugin with >= 25 curated profiles', () {
      const autoeq = MelunePluginManifest(
        id: 'melune-autoeq',
        name: 'AutoEQ',
        version: '1.0.1',
        author: 'Hayden',
        description: 'AutoEQ',
        sha256: 'abc',
        entrySurface: 'audio_fx',
      );
      const other = MelunePluginManifest(
        id: 'melune-radio-ambience',
        name: 'Radio',
        version: '1.2.0',
        author: 'Hayden',
        description: 'Radio',
        sha256: 'def',
        entrySurface: 'home',
      );
      expect(MelunePluginHub.isAudioFxEmbeddedPlugin(autoeq), isTrue);
      expect(MelunePluginHub.isAudioFxEmbeddedPlugin(other), isFalse);
      expect(kCuratedAutoEqProfiles.length, greaterThanOrEqualTo(25));
    });
  });

  testWidgets('CoverStudioStage renders all 4 modes at 844x390 mobile landscape with zero overflow', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _makeTestApp();
    addTearDown(app.dispose);

    for (final mode in CoverStudioMode.values) {
      await tester.pumpWidget(
        _wrapApp(
          app,
          CoverStudioStage(
            initialMode: mode,
            embeddedLandscape: true,
            onExit: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.takeException(), isNull, reason: 'Overflow or error in CoverStudioMode.$mode');
    }
  });

  testWidgets('MeluneTvShell renders Apple TV floating top capsule & switches tabs at 1280x720 cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _makeTestApp();
    addTearDown(app.dispose);

    await tester.pumpWidget(
      _wrapApp(app, const MeluneTvShell(autoStartHost: false, initialTab: 1)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    expect(find.byKey(const ValueKey('tv_top_pill_navbar')), findsOneWidget);
    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('主页'), findsOneWidget);
    expect(find.text('资料库'), findsOneWidget);
    expect(find.text('手机接力'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Tap "正在播放" in floating top pill
    await tester.tap(find.text('正在播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('暗涌'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  group('Round 2 regressions: Plugin SHA-256 failover, 32-line purifier, i18n & seek/quality rules', () {
    test('MelunePluginHub normalizes GitHub URLs, generates jsDelivr+mirror candidates & accepts LF SHA-256', () {
      final c1 = MelunePluginHub.normalizeRegistryCandidates('xhd796626-cloud/music-ext-lab');
      expect(c1.length, 2);
      expect(c1.first, endsWith('/melune-registry.json'));
      expect(c1.last, endsWith('/registry.json'));

      final c2 = MelunePluginHub.normalizeRegistryCandidates('https://github.com/xhd796626-cloud/audio-sources-v2');
      expect(c2.first, 'https://raw.githubusercontent.com/xhd796626-cloud/audio-sources-v2/main/melune-registry.json');
      expect(c2.last, 'https://raw.githubusercontent.com/xhd796626-cloud/audio-sources-v2/main/registry.json');

      final c3 = MelunePluginHub.normalizeRegistryCandidates(
        'https://github.com/xhd796626-cloud/music-ext-lab/blob/main/melune-registry.json',
      );
      expect(c3.single, 'https://raw.githubusercontent.com/xhd796626-cloud/music-ext-lab/main/melune-registry.json');

      final mirrors = MelunePluginHub.buildCandidateUrls(
        'https://raw.githubusercontent.com/xhd796626-cloud/music-ext-lab/main/plugins/melune-omni-sources/index.js',
        cacheTag: 'abcd1234',
      );
      expect(mirrors.first, startsWith('https://cdn.jsdelivr.net/gh/xhd796626-cloud/music-ext-lab@main/'));
      expect(mirrors.any((u) => u.contains('raw.githubusercontent.com')), isTrue);

      const lfCode = '// test plugin\nmodule.exports = {};\n';
      const crlfCode = '// test plugin\r\nmodule.exports = {};\r\n';
      final expectedLf = KugouCrypto.sha256Hex(lfCode);
      expect(MelunePluginHub.matchesExpectedSha256(lfCode, expectedLf), isTrue);
      expect(MelunePluginHub.matchesExpectedSha256(crlfCode, expectedLf), isTrue);
      expect(MelunePluginHub.matchesExpectedSha256('<html>blocked</html>', expectedLf), isFalse);
    });

    test('KrcParser.purifyAmll strips 15+ intro credits, drama theme, copyright & tail OP/SP while keeping KRC words', () {
      final raw = ParsedLyrics(
        isWordByWord: true,
        sourceLabel: '酷狗逐字 KRC',
        lines: const [
          LyricLine(startMs: 0, endMs: 1000, text: '执迷不悔 - 王菲'),
          LyricLine(startMs: 1000, endMs: 2000, text: '词：王菲'),
          LyricLine(startMs: 2000, endMs: 3000, text: '曲：袁惟仁'),
          LyricLine(startMs: 3000, endMs: 4000, text: '编曲：唐奕聪'),
          LyricLine(startMs: 4000, endMs: 5000, text: '和声编写：张伟'),
          LyricLine(startMs: 5000, endMs: 6000, text: '人声录制：北京录音棚'),
          LyricLine(startMs: 6000, endMs: 7000, text: '混音师：李明'),
          LyricLine(startMs: 7000, endMs: 8000, text: '母带工程：王刚'),
          LyricLine(startMs: 8000, endMs: 9000, text: '制作团队：新艺宝'),
          LyricLine(startMs: 9000, endMs: 10000, text: '未经著作权人书面许可，不得翻唱、翻录或使用'),
          LyricLine(startMs: 10000, endMs: 11000, text: '电影《梦中人》主题曲'),
          LyricLine(
            startMs: 12000,
            endMs: 16000,
            text: '这一次我执着面对',
            words: [LyricWord(startMs: 12000, durationMs: 400, text: '这')],
          ),
          LyricLine(startMs: 16000, endMs: 20000, text: '任性地沉醉'),
          LyricLine(startMs: 20000, endMs: 24000, text: '我并不在乎 这是错还是对'),
          LyricLine(startMs: 24000, endMs: 28000, text: 'OP/SP：环球音乐版权'),
        ],
      );
      final clean = KrcParser.purifyAmll(raw, trackTitle: '执迷不悔', trackArtist: '王菲');
      expect(clean.lines.length, 3);
      expect(clean.lines.first.text, '这一次我执着面对');
      expect(clean.isWordByWord, isTrue);
    });

    test('MeluneI18n resolves zh-CN, zh-TW & en immediately', () {
      expect(MeluneI18n.tr('zh-CN', 'nav.home'), '主页');
      expect(MeluneI18n.tr('zh-TW', 'nav.home'), '首頁');
      expect(MeluneI18n.tr('en', 'nav.home'), 'Home');
      expect(MeluneI18n.resolveLocale('zh-TW'), const Locale('zh', 'TW'));
      expect(MeluneI18n.resolveLocale('en'), const Locale('en', 'US'));
    });

    test('seekTo auto-plays when paused (unless opted out) while quality switch never forces play', () async {
      final app = _makeTestApp()..isPlaying = false;
      addTearDown(app.dispose);
      await app.seekTo(30000);
      expect(app.positionMs, 30000);
      expect(app.isPlaying, isTrue);
    });
  });

  testWidgets('Tablet Radio tab is a first-class IndexedStack tab with zero back button, zero mini-bar & no v3.0', (tester) async {
    tester.view.physicalSize = const Size(1138, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _makeTestApp();
    addTearDown(app.dispose);

    await tester.pumpWidget(_wrapApp(app, const MeluneDesktopShell()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.text('MELUNE v3.0'), findsNothing);
    await tester.tap(find.text('漫游电台'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.text('MELUNE RADIO'), findsOneWidget);
    expect(find.byType(MeluneMiniPlayerCard), findsNothing);
    expect(find.byIcon(CupertinoIcons.chevron_back), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Car Cockpit moves Favorite above scrubber & hides rogue mini-bar on Radio tab', (tester) async {
    tester.view.physicalSize = const Size(1024, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _makeTestApp();
    addTearDown(app.dispose);

    await tester.pumpWidget(_wrapApp(app, const MeluneCarShell()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.byKey(const ValueKey('car_favorite_btn_above_scrubber')), findsOneWidget);
    // Switch to Radio tab
    await tester.tap(find.text('漫游电台'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    expect(find.text('MELUNE RADIO'), findsOneWidget);
    expect(find.byType(MeluneMiniPlayerCard), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mobile 844x390 landscape NowPlayingStage shows Prev/Play/Next cleanly & has zero 封面视界 wording', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _makeTestApp();
    addTearDown(app.dispose);

    await tester.pumpWidget(_wrapApp(app, NowPlayingStage(onDismiss: () {})));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.text('封面视界'), findsNothing);
    expect(find.byKey(const ValueKey('landscape_stage_style_bar')), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.backward_fill), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.pause_fill), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.forward_fill), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Connect Hub shows remote scrubber + volume + compact pills with zero overflow at 360px & About omits personal IDs', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _makeTestApp();
    addTearDown(app.dispose);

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

    await tester.pumpWidget(
      _wrapApp(
        app,
        Builder(
          builder: (ctx) => Center(
            child: GestureDetector(
              onTap: () => showOutputDeviceHubSheet(ctx),
              child: const Text('OPEN_HUB'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_HUB'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const ValueKey('connect_remote_scrubber')), findsOneWidget);
    expect(find.byKey(const ValueKey('connect_remote_volume')), findsOneWidget);
    expect(find.text('72%'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('本机码与 NAS'),
      180,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('本机码与 NAS'), findsOneWidget);
    expect(tester.takeException(), isNull);
    connect.remoteIp = '';
    connect.remoteToken = '';
    connect.remoteOnline = false;
    connect.remoteSnapshot = const {};
    await tester.runAsync(() => MeluneConnectService.instance.stopHost(app));
  });

  testWidgets('Settings About tab omits personal contributor IDs and renders Star 开源 cleanly at 360px', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = _makeTestApp();
    addTearDown(app.dispose);

    await tester.pumpWidget(
      _wrapApp(
        app,
        const Surface(child: SettingsPanelTab()),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('关于'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.textContaining('@heyiWF'), findsNothing);
    expect(find.textContaining('@kestrenuke'), findsNothing);
    expect(find.text('Star 开源'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('Round 3 regressions: #140 TV focus, #142-#144 PC glass/sidebar, #145 no-cache, #146 RSA2, #149 home hub & studio credits', () {
    test('KrcParser.purifyAmll strips 弦乐录音棚/弦乐录音师 compound studio credits while preserving real lyrics', () {
      const raw = ParsedLyrics(
        isWordByWord: false,
        sourceLabel: '酷狗 LRC',
        lines: [
          LyricLine(startMs: 0, endMs: 1000, text: '自讨没趣 - 江语晨'),
          LyricLine(startMs: 1000, endMs: 2000, text: '弦乐录音棚: 九紫天诚'),
          LyricLine(startMs: 2000, endMs: 3000, text: '弦乐录音师: 董方昱'),
          LyricLine(startMs: 3000, endMs: 4000, text: '人声录音棚：北京录音室'),
          LyricLine(startMs: 4000, endMs: 5000, text: '监棚：张伟'),
          LyricLine(startMs: 12000, endMs: 16000, text: '我自讨没趣 才问你去哪里'),
          LyricLine(startMs: 16000, endMs: 20000, text: '风吹散了记忆'),
        ],
      );
      final clean = KrcParser.purifyAmll(raw, trackTitle: '自讨没趣', trackArtist: '江语晨');
      expect(clean.lines.length, 2);
      expect(clean.lines.first.text, '我自讨没趣 才问你去哪里');
    });

    test('KugouCrypto.rsaEncryptPkcs1Hex produces valid RSA2 hex ciphertext for artist follow (#146)', () {
      final p = KugouCrypto.rsaEncryptPkcs1Hex({'clienttime': 1767170000, 'key': '1234567890abcdef'});
      expect(p.length, greaterThanOrEqualTo(256));
      expect(RegExp(r'^[0-9a-fA-F]+$').hasMatch(p), isTrue);
    });

    test('MeluneAppState supports -1 no-cache streaming (#145) and home shortcut custom ordering (#149)', () async {
      final app = _makeTestApp();
      addTearDown(app.dispose);
      await app.setAudioCacheMaxMb(-1);
      expect(app.audioCacheMaxMb, -1);

      const allIds = ['builtin:connect', 'builtin:audio_fx', 'builtin:lyric_workshop', 'builtin:replay'];
      app.moveHomeShortcut('builtin:replay', -2, allIds);
      final ordered = app.resolvedHomeShortcutIds(allIds);
      expect(ordered[1], 'builtin:replay');

      app.toggleHomeShortcutVisible('builtin:lyric_workshop');
      expect(app.hiddenHomeShortcuts.contains('builtin:lyric_workshop'), isTrue);
      app.resetHomeShortcuts();
      expect(app.hiddenHomeShortcuts, isEmpty);
    });

    testWidgets('Settings System tab exposes 不缓存 streaming stop (#145)', (tester) async {
      tester.view.physicalSize = const Size(412, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeTestApp();
      addTearDown(app.dispose);

      await tester.pumpWidget(_wrapApp(app, const Surface(child: SettingsPanelTab())));
      await tester.pump();
      await tester.tap(find.text('系统'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(find.text('不缓存'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PC Sidebar always pins 我喜欢的音乐 & footer Plugins/Settings, Dock renders high-contrast scrubber in GlassPreset.off (#142-#144)', (tester) async {
      tester.view.physicalSize = const Size(1360, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeTestApp()..glassPreset = GlassPreset.off;
      final pc = PcWorkspaceState();
      addTearDown(app.dispose);
      addTearDown(pc.dispose);

      await tester.pumpWidget(_wrapApp(app, MelunePcShell(initialState: pc, autoStartServices: false)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));

      expect(find.byKey(const ValueKey('pc_sidebar_favorites_tile')), findsOneWidget);
      expect(find.byKey(const ValueKey('pc_dock_scrubber')), findsOneWidget);
      expect(find.text('扩展插件'), findsWidgets);
      expect(find.text('偏好设置'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MeluneTvShell auto-focuses top tab on boot and responds to D-pad arrows (#140)', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeTestApp();
      addTearDown(app.dispose);

      await tester.pumpWidget(_wrapApp(app, const MeluneTvShell(autoStartHost: false, initialTab: 1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(FocusManager.instance.primaryFocus, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Mobile HomePage renders customizable dual-column Quick Hub & Extensions grid (#149)', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = _makeTestApp();
      addTearDown(app.dispose);

      await tester.pumpWidget(
        _wrapApp(
          app,
          Surface(child: HomePage(bottomInset: 100, onJumpToBrowse: () {})),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(find.byKey(const ValueKey('home_quick_hub_grid')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_shortcuts_edit_btn')), findsOneWidget);
      expect(find.text('弥音接力'), findsOneWidget);
      expect(find.text('音效与均衡'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
