import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/main.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/pc/pc_login_dialog.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bool _exportR2Previews = bool.fromEnvironment('EXPORT_R2_PREVIEWS');
const String _r2OutDir = String.fromEnvironment(
  'R2_PREVIEW_DIR',
  defaultValue:
      r'C:\Users\15907\.gemini\antigravity\brain\db5afadf-322d-4cf6-9965-16b2ec4619e7',
);

MeluneAppState _buildR2SeededApp({ThemeMode theme = ThemeMode.dark}) {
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
    ..todayHourlySeconds = {
      8: 480,
      9: 1260,
      10: 900,
      13: 1620,
      14: 2100,
      16: 840,
      20: 1920,
      21: 2400,
      22: 1500,
    }
    ..songPlayCounts = {
      's1': 42,
      's2': 36,
      's3': 29,
      's4': 24,
      's5': 19,
    }
    ..songArchiveMeta = {for (final s in songs) s.id: s}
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
    PlaylistSummary(
      id: 'pl_5',
      listId: 5,
      globalCollectionId: 'pl_5',
      name: '我的 2026 年度单曲循环',
      songCount: 64,
    ),
    PlaylistSummary(
      id: 'pl_6',
      listId: 6,
      globalCollectionId: 'pl_6',
      name: '纯音乐与钢琴学习背景',
      songCount: 48,
    ),
    PlaylistSummary(
      id: 'pl_7',
      listId: 7,
      globalCollectionId: 'pl_7',
      name: '华语千禧年经典合集',
      songCount: 92,
    ),
    PlaylistSummary(
      id: 'pl_8',
      listId: 8,
      globalCollectionId: 'pl_8',
      name: 'Apple Music 爵士咖啡馆',
      songCount: 54,
      isCollected: true,
    ),
  ];

  app.cachePlaylistTracks(
    MeluneAppState.favoriteCacheKey,
    songs.reversed.toList(),
    total: 1496,
    totalVer: 12,
    persist: false,
  );
  app.pluginHub.registries.first.plugins = const [
    MelunePluginManifest(
      id: 'melune-lyric-cleaner',
      name: '歌词净化增强',
      version: '2.1.0',
      author: 'MELUNE Official',
      description: '支持 AMLL TTML 逐字增强、繁简转换、假名/粤拼注音与自定义正则净化规则。',
      sha256: 'abc123',
      category: 'visual',
      icon: 'sparkles',
    ),
    MelunePluginManifest(
      id: 'melune-radio-world',
      name: '全球开源网络电台',
      version: '1.4.2',
      author: 'MELUNE Official',
      description: '聚合全球高品质无广告古典、爵士、Lo-Fi 与城市新闻广播电台直播流。',
      sha256: 'def456',
      category: 'source',
      icon: 'radio',
    ),
    MelunePluginManifest(
      id: 'melune-media-server',
      name: '私有曲库 Subsonic / Navidrome',
      version: '1.3.0',
      author: 'MELUNE Official',
      description: '直连自建 Navidrome / Jellyfin / Emby 私有音乐服务器，原码无损串流播放。',
      sha256: 'ghi789',
      category: 'source',
      icon: 'nas',
    ),
  ];
  return app;
}

Widget _wrapR2({
  required MeluneAppState app,
  required Widget child,
  required GlobalKey boundaryKey,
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
      surface: dark ? const Color(0xFF0D0F16) : const Color(0xFFF4F6FA),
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

Future<void> _loadFontsForR2() async {
  const candidates = [
    r'C:\Windows\Fonts\msyh.ttc',
    r'C:\Windows\Fonts\msyh.ttf',
    r'C:\Windows\Fonts\simhei.ttf',
  ];
  for (final path in candidates) {
    final f = File(path);
    if (f.existsSync()) {
      final bytes = await f.readAsBytes();
      for (final family in const [
        'Segoe UI Variable',
        'Segoe UI',
        'Microsoft YaHei UI',
        'Roboto',
      ]) {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes)));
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

Future<void> _captureR2(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  if (!_exportR2Previews) return;
  await tester.runAsync(() async {
    final ro = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 1.0);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    final outFile = File('$_r2OutDir${Platform.pathSeparator}$filename');
    await outFile.writeAsBytes(byteData!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MeluneConnectService.disableAutoStartInTests = true;
    MeluneStartupGuards.disableInTests = true;
    SharedPreferences.setMockInitialValues({'v3.connect.hostAutoStart': false});
  });

  tearDown(() {
    MeluneConnectService.disableAutoStartInTests = false;
  });

  group('R2 Module 1 — P0 KuGou Playback & Album Normalization Regressions', () {
    test('/v5/url signing regression guard stays enabled (notSign MUST be false)', () {
      expect(KugouApi.signPlayUrlV5Requests, isTrue);
    });

    test('extractUrlsFromBody recursively extracts URLs from List data and nested info maps', () {
      final urls = KugouApi.extractUrlsFromBody({
        'data': [
          {
            'quality': '320',
            'info': {'url': 'https://cdn.kugou.com/nested_320.mp3'},
          },
          {
            'quality': 'flac',
            'backup_url': ['https://cdn.kugou.com/backup_sq.flac'],
          },
        ],
      });
      expect(urls, contains('https://cdn.kugou.com/nested_320.mp3'));
      expect(urls, contains('https://cdn.kugou.com/backup_sq.flac'));
    });

    test('pickPrivSelectionForQuality handles multi-entry list with per-entry fail_process:buy without aborting playable 320k/128k', () {
      final multiBody = <String, dynamic>{
        'data': [
          {
            'quality': '128',
            'url': ['https://cdn.kugou.com/track_128.mp3'],
            'info': {'extname': 'mp3', 'bitrate': 128},
          },
          {
            'quality': '320',
            'url': ['https://cdn.kugou.com/track_320.mp3'],
            'info': {'extname': 'mp3', 'bitrate': 320},
          },
          {
            'quality': 'flac',
            'url': ['https://cdn.kugou.com/trial_30s.flac'],
            'fail_process': ['buy'],
            'info': {'extname': 'flac', 'bitrate': 900},
          },
        ],
      };

      final picked = KugouApi.pickPrivSelectionForQuality(
        multiBody,
        AudioQuality.flac,
        allowBuy: false,
      );
      expect(picked.url, 'https://cdn.kugou.com/track_320.mp3');
      expect(picked.rejectedByBuy, isFalse);

      final avail = KugouApi.extractPrivUrlAvailableQualities(multiBody);
      expect(avail, containsAll([AudioQuality.standard, AudioQuality.high320, AudioQuality.flac]));
    });

    test('normalizeSong extracts compact albuminfo.name & albuminfo.id and strips multi-artist prefixes (那英、王菲 - 岁月)', () {
      final s = KugouApi.normalizeSong({
        'hash': '00112233445566778899AABBCCDDEEFF',
        'filename': '那英、王菲 - 岁月.mp3',
        'authors': [
          {'author_id': 10, 'author_name': '那英'},
          {'author_id': 20, 'author_name': '王菲'},
        ],
        'albuminfo': {'id': 9527, 'name': '岁月'},
        'timelen': 286000,
      });
      expect(s.title, '岁月');
      expect(s.artist, '那英 / 王菲');
      expect(s.album, '岁月');
      expect(s.albumId, '9527');
    });

    test('isLegacyEmptyAlbumDiskPayload detects pre-R2 empty-album persisted snapshots while honoring schemaVer >= 2', () {
      final legacyEmptyAlbums = List.generate(
        6,
        (i) => Song(
          id: 'leg_$i',
          hash: 'h_$i',
          title: '歌曲 $i',
          artist: '歌手',
          album: '',
          durationSec: 200,
        ),
      );
      expect(
        MeluneAppState.isLegacyEmptyAlbumDiskPayload(
          const {'ts': 1000, 'total': 6},
          legacyEmptyAlbums,
        ),
        isTrue,
      );
      expect(
        MeluneAppState.isLegacyEmptyAlbumDiskPayload(
          const {'schemaVer': 2, 'ts': 1000, 'total': 6},
          legacyEmptyAlbums,
        ),
        isFalse,
      );
    });
  });

  group('R2 Modules 2-4 — Seamless PC Optical Shell, Native Desktop Views & HD Visual QA', () {
    testWidgets('Full PC R2 visual audit & functional assertions across all redesigned desktop screens', (tester) async {
      if (_exportR2Previews) {
        await tester.runAsync(_loadFontsForR2);
      }
      tester.view.physicalSize = const Size(1360, 840);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);

      // 1. Dark Mode PC Home (Seamless unified flow, right inspector collapsed, 6+ sidebar playlists visible)
      final appDark = _buildR2SeededApp(theme: ThemeMode.dark);
      final pc = PcWorkspaceState();
      final key = GlobalKey();
      addTearDown(appDark.dispose);
      addTearDown(pc.dispose);

      await tester.pumpWidget(
        _wrapR2(
          app: appDark,
          child: MelunePcShell(initialState: pc, autoStartServices: false),
          boundaryKey: key,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(pc.inspectorOpen, isFalse);
      expect(find.byKey(const ValueKey('pc_right_inspector')), findsNothing);
      expect(find.text('深夜无损人声精选'), findsWidgets);
      await _captureR2(tester, key, 'b9r2_pc_home_dark.png');

      // 2. Dark Mode PC Favorites Playlist (192px borderless Hero + real Album col + Locate Current pill)
      pc.openPlaylist(appDark.userPlaylists.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('批量管理'), findsOneWidget);
      expect(find.text('叶惠美'), findsOneWidget);
      expect(find.text('我爱我'), findsOneWidget);
      expect(find.byKey(const ValueKey('pc_locate_current_btn')), findsOneWidget);
      await _captureR2(tester, key, 'b9r2_pc_playlist_dark.png');

      // 3. Dark Mode Native Desktop Settings (Left Category Rail + Search + 7 desktop categories)
      pc.goTo(PcRouteKind.settings);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('pc_settings_view')), findsOneWidget);
      expect(find.text('窗口与快捷键'), findsOneWidget);
      expect(find.text('关于与更新'), findsOneWidget);
      await _captureR2(tester, key, 'b9r2_pc_settings_dark.png');

      // 4. Dark Mode Native Widescreen Bento Replay Dashboard
      pc.goTo(PcRouteKind.replay);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('pc_replay_view')), findsOneWidget);
      expect(find.text('今日 24 小时听歌节律'), findsOneWidget);
      expect(find.text('热敏听歌小票'), findsOneWidget);
      await _captureR2(tester, key, 'b9r2_pc_replay_dark.png');

      // 5. Dark Mode Native Two-Column MELUNE Connect 2.0 Workbench
      final connect = MeluneConnectService.instance;
      connect.deviceName = '弥音 Windows';
      connect.hostRunning = true;
      connect.hostIp = '192.168.31.18';
      connect.hostPort = 43828;
      connect.hostPin = '839204';
      connect.pairingUrl = 'http://192.168.31.18:43828/?pin=839204';
      connect.remoteIp = '192.168.31.66';
      connect.remotePort = 43828;
      connect.remoteToken = 'demo_tok';
      connect.remoteDeviceName = 'vivo X200 Pro';
      connect.remoteOnline = true;
      connect.remoteSnapshot = {
        'currentSong': {'title': '暗涌', 'artist': '王菲'},
        'isPlaying': true,
        'positionMs': 78000,
        'durationMs': 261000,
        'volume': 0.76,
      };
      addTearDown(() {
        connect.hostRunning = false;
        connect.remoteIp = '';
        connect.remoteToken = '';
        connect.remoteOnline = false;
        connect.remoteSnapshot = const {};
      });
      pc.goTo(PcRouteKind.connect);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('pc_connect_view')), findsOneWidget);
      expect(find.text('手机扫码配对本机'), findsOneWidget);
      expect(find.text('一键放行 Windows 防火墙'), findsOneWidget);
      await _captureR2(tester, key, 'b9r2_pc_connect_dark.png');

      // 6. Dark Mode Multi-Column Desktop Grid Plugin Hub
      pc.goTo(PcRouteKind.plugins);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('pc_plugins_view')), findsOneWidget);
      expect(find.text('歌词净化增强'), findsOneWidget);
      await _captureR2(tester, key, 'b9r2_pc_plugins_dark.png');

      // 7. Centered Desktop Frosted Login Modal (ZERO mobile copy!)
      pc.goTo(PcRouteKind.replay);
      await tester.pump();
      final modalKey = GlobalKey();
      await tester.pumpWidget(
        _wrapR2(
          app: appDark,
          child: Stack(
            fit: StackFit.expand,
            children: [
              MelunePcShell(initialState: pc, autoStartServices: false),
              const ColoredBox(color: Color(0x8A05070D)),
              Center(
                child: PcLoginDialogBody(
                  autoLoadQr: false,
                  onClose: () {},
                ),
              ),
            ],
          ),
          boundaryKey: modalKey,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(find.byKey(const ValueKey('pc_login_dialog')), findsOneWidget);
      expect(find.text('微信扫码'), findsOneWidget);
      expect(find.text('酷狗扫码'), findsOneWidget);
      expect(find.textContaining('只有一台手机'), findsNothing);
      expect(find.textContaining('转发到电脑'), findsNothing);
      await _captureR2(tester, modalKey, 'b9r2_pc_login_modal.png');

      // 8. Light Mode PC Home
      final appLight = _buildR2SeededApp(theme: ThemeMode.light);
      final pcLight = PcWorkspaceState();
      final keyLight = GlobalKey();
      addTearDown(appLight.dispose);
      addTearDown(pcLight.dispose);
      await tester.pumpWidget(
        _wrapR2(
          app: appLight,
          child: MelunePcShell(initialState: pcLight, autoStartServices: false),
          boundaryKey: keyLight,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await _captureR2(tester, keyLight, 'b9r2_pc_home_light.png');
    });
  });
}
