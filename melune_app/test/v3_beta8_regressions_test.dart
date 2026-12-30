import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/models/autoeq_profiles.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/services/sync/dart_lan_host_server.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/now_playing/cover_studio_stage.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
import 'package:prism_ui/prism_ui.dart';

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
      home: home,
    ),
  );
}

void main() {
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
    expect(find.text('首页'), findsOneWidget);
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
}
