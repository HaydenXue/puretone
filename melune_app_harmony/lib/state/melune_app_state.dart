import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/lyrics/multi_lyric_service.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/palette/cover_palette_extractor.dart';
import 'package:melune_v3/services/palette/vyrbe_palette.dart';
import 'package:melune_v3/services/lx/lx_source_manager.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';
import 'package:melune_v3/services/storage/boot_probe.dart';
import 'package:melune_v3/services/storage/melune_cover_store.dart';
import 'package:melune_v3/services/storage/melune_image_cache.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:melune_v3/services/storage/melune_debug_log.dart';

/// Unified MELUNE v3 Application State:
/// Settings + Multi-Account + Listening Stats + Plugin Hub + Library + Player + Toast.
class MeluneAppState extends ChangeNotifier {
  MeluneAppState() {
    _listenNativePlayerEvents();
    _listenUpcomingStale();
    _wirePluginHostCallbacks();
    // 封面兜底补齐是异步的（要联网搜），搜回来要能把封面灌回曲目本身，
    // 这样海报卡、歌单卡、最近播放卡这些直接读 song.coverUrl 的地方也能跟着变。
    MeluneCoverStore.instance.addListener(_onCoverStoreChanged);
    // flutter_test 里测试直接 new MeluneAppState() 且不 dispose，挂 6s 自检定时器
    // 会让 widget 测试报 "A Timer is still pending"，所以测试环境不挂。
    if (!_isFlutterTestEnv) _startupCoverProbe();
  }

  /// 原生预热撞到过期直链时会反向叫我们重新取址（见 MelunePlayerChannel.askUpcomingRefresh）。
  StreamSubscription<String>? _upcomingStaleSub;
  int _lastUpcomingStaleAtMs = 0;

  /// 直链有 TTL：暂停十几分钟后，预热拿的是死链，下不下来就只能干等现场烘。
  /// 收到原生求助就重取一次址并重推 upcoming —— 原生那边会重新排预热。
  void _listenUpcomingStale() {
    if (_isFlutterTestEnv) return;
    _upcomingStaleSub ??= MeluneNativePlayer.instance.upcomingStale.listen((key) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastUpcomingStaleAtMs < 4000) return;
      _lastUpcomingStaleAtMs = now;
      unawaited(_refreshUpcomingAfterStale());
    });
  }

  /// 重取址两次（间隔 4s）：过期多半是一次性的，第一次失败常常只是网络正在切换。
  Future<void> _refreshUpcomingAfterStale() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      _dropStaleResolvedUrls();
      final ok = await _prefetchUpcomingTracks(_trackSeq);
      if (ok) return;
      await Future<void>.delayed(const Duration(seconds: 4));
    }
  }

  /// 队列里带着「一次性直链」的曲目（插件直链/榜单直链）也一起降级：
  /// 否则重新取址会原样返回那条死链，预热永远失败。
  void _dropStaleResolvedUrls() {
    var changed = false;
    for (var i = 0; i < queue.length; i++) {
      final s = queue[i];
      final u = s.resolvedUrl;
      if (u == null || u.isEmpty || s.isLocal || !u.startsWith('http')) continue;
      queue[i] = s.copyWith(resolvedUrl: '', streamHeaders: null);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  static bool get _isFlutterTestEnv =>
      Platform.environment['FLUTTER_TEST'] == 'true';

  /// 启动后自检一次图片链路：只读提示，不改任何数据。
  /// 封面全站不显示时，这行 toast 会直接告诉用户（也告诉我）是「域名不通」
  /// 还是「设备根本没网」，省得反复靠猜。
  /// 逐列表体检：长度 / 空封面数 / 首曲自带封面 / store 能给什么 / store 内部计数。
  /// 用来分清「数据层没封面」→「兜底没跑」→「图片没加载」这三段到底断在哪。
  void auditCoverState(String tag) {
    final store = MeluneCoverStore.instance;
    String one(String name, List<Song> list) {
      if (list.isEmpty) return '$name:0';
      final empty = list.where((s) => s.coverUrl.trim().isEmpty).length;
      final f = list.first;
      return '$name:${list.length} empty=$empty '
          'own="${f.coverUrl}" store="${store.urlFor(f)}" '
          'hash="${f.hash.length > 8 ? f.hash.substring(0, 8) : f.hash}" '
          'title="${f.title}"';
    }

    meluneImageLog(
      '[MELUNE v3] AUDIT[$tag] ${one('daily', dailySongs)} | ${one('new', newSongs)} | '
      '${one('recent', recentPlays)} | ${one('local', localSongs)} | ${one('queue', queue)}',
    );
    meluneImageLog('[MELUNE v3] AUDIT[$tag] store ${store.debugStats()}');
    meluneImageLog(
      '[MELUNE v3] AUDIT[$tag] account avatar="${account?.avatarUrl}" '
      'nick="${account?.nickname}" uid="${account?.userid}" vips=${account?.vipType}',
    );
  }

  Timer? _startupProbeTimer;
  Timer? _startupProbeTimer2;

  /// 启动自检用可取消的 Timer（不是 Future.delayed），dispose 时要能收干净，
  /// 否则 widget 测试会报 "A Timer is still pending"。
  void _startupCoverProbe() {
    _startupProbeTimer?.cancel();
    _startupProbeTimer = Timer(const Duration(seconds: 6), () {
      auditCoverState('6s');
      unawaited(() async {
        try {
          final report = await MeluneImageCache.instance.probeReport();
          meluneImageLog('[MELUNE v3] cover probe: $report');
          if (report.contains('失败')) {
            showToast('封面自检：$report');
          }
        } catch (_) {}
      }());
      _startupProbeTimer2?.cancel();
      _startupProbeTimer2 = Timer(const Duration(seconds: 6), () {
        auditCoverState('12s');
      });
    });
  }

  bool _coverHydrating = false;

  void _onCoverStoreChanged() {
    if (_coverHydrating) return;
    _coverHydrating = true;
    try {
      hydrateCovers();
    } finally {
      _coverHydrating = false;
    }
  }

  /// 把兜底封面回填到各个曲目列表（不改变已有封面）。
  /// 返回是否有列表被改动。
  bool hydrateCovers() {
    final store = MeluneCoverStore.instance;
    var changed = false;

    List<Song> fixList(List<Song> src) {
      if (src.isEmpty) return src;
      List<Song>? out;
      for (var i = 0; i < src.length; i++) {
        final song = src[i];
        if (song.coverUrl.trim().isNotEmpty) {
          out?.add(song);
          continue;
        }
        final resolved = store.urlFor(song);
        if (resolved.isNotEmpty) {
          out ??= src.sublist(0, i);
          out.add(song.copyWith(coverUrl: resolved));
          changed = true;
          continue;
        }
        // 还没补过：排进补齐队列（内部去重 + 预算 + 并发 2 限流）。
        store.request(song);
        out?.add(song);
      }
      return out ?? src;
    }

    dailySongs = fixList(dailySongs);
    newSongs = fixList(newSongs);
    followNewSongs = fixList(followNewSongs);
    recentPlays = fixList(recentPlays);
    cloudSongs = fixList(cloudSongs);
    localSongs = fixList(localSongs);
    queue = fixList(queue);
    // 自建歌单卡的封面是「首曲封面」，曲目补齐了卡片才能跟着出图。
    if (localCustomPlaylists.isNotEmpty) {
      var playlistTouched = false;
      final next = <LocalCustomPlaylist>[];
      for (final pl in localCustomPlaylists) {
        if (pl.songs.isEmpty || pl.coverUrl.trim().isNotEmpty) {
          next.add(pl);
          continue;
        }
        final fixed = fixList(pl.songs);
        if (identical(fixed, pl.songs)) {
          next.add(pl);
        } else {
          next.add(pl.copyWith(songs: fixed));
          playlistTouched = true;
        }
      }
      if (playlistTouched) {
        localCustomPlaylists = next;
        changed = true;
      }
    }
    if (changed) notifyListeners();
    return changed;
  }

  // ==================== PLUGIN HUB ====================
  final MelunePluginHub pluginHub = MelunePluginHub();

  // ==================== SETTINGS (Aligned 1:1 with Original MELUNE v2.9.1) ====================
  ThemeMode themeMode = ThemeMode.system;
  AccentPreference accentPreference = AccentPreference.dynamicAlbum;
  ColorStyle colorStyle = ColorStyle.vivid;
  GlassPreset glassPreset = GlassPreset.crystal;
  bool ultraLiquidGlass = true;
  AudioQuality preferredQuality = AudioQuality.flac;
  String cellularQualityMode = 'same'; // 'same' | '128' | '320' | 'flac' | 'high'
  bool exclusiveAudioMode = false;
  Map<String, dynamic> exclusiveAudioStatus = const {
    'requested': false,
    'active': false,
    'mode': 'shared',
    'deviceName': '',
    'sampleRate': 0,
    'bitDepth': 0,
    'isUsbDevice': false,
    'dspBypassed': false,
    'fallbackReason': '',
  };
  String transitionMode = 'natural'; // 'off' | 'gapless' | 'fade' | 'natural' | 'rhythm'
  int transitionDurationMs = 2500;
  bool transitionBeatSync = true;
  bool playbackFadeInEnabled = true;
  int playbackFadeInMs = 500;
  double outputGainDb = 2.5; // 0 | 2.5 | 4.5 | 6
  String levelingPreset = 'off'; // 'off' | 'balanced' | 'night'
  bool ignoreBriefFocusLoss = false;
  bool hapticsEnabled = true;
  /// 鸿蒙：状态栏胶囊显示歌词（系统媒体胶囊只认 title，只能把歌词顶上去）。
  bool capsuleLyricEnabled = true;
  /// 鸿蒙：自建实况窗歌词卡片（状态栏胶囊 + 锁屏卡片都逐句写歌词，对齐 2.9）。
  bool liveViewCapsuleEnabled = true;
  /// 进入歌词舞台（横屏插件舞台 / 封面视界）时自动隐藏系统状态栏。
  bool hideStatusBarInStage = true;
  bool gravity3dParallax = true;
  KeepScreenOnMode keepScreenOnMode = KeepScreenOnMode.lyrics;
  bool lyricBlurEnabled = true;
  String lyricBlurStrength = 'gentle'; // 'off' | 'gentle' | 'cinema'
  bool desktopAmbientTint = true;
  String landscapeStageStyle = 'split'; // 'split' | 'vinyl' | 'coverFlow' | 'standbyClock' | 'galleryWall'
  String lyricRenderMode = 'karaoke'; // 'karaoke' | 'line'
  String lyricSourcePref = 'auto'; // 'auto' | 'kugou' | 'plugin' | 'netease' | 'qq' | 'lrclib'
  String lyricFontFamily = 'system'; // 'system' | 'pingfang' | 'sourcehan' | 'lxgw'
  String lyricHighlightColor = 'white'; // 'white' | 'accent' | 'gold' | 'cyan'
  String lyricLineSpacing = 'normal'; // 'compact' | 'normal' | 'relaxed'
  String lyricAlignment = 'auto'; // 'auto' | 'center' | 'left'
  bool lyricSeekMode = true;
  bool miniPlayerShowLyrics = true;
  bool showLockScreenLyrics = true;
  bool liveLyricPreferTitle = true;
  bool bluetoothCarLyrics = true;
  bool autoLandscapeNowPlaying = true;
  int audioCacheMaxMb = 2048; // -1 (no-cache) | 500 | 1024 | 2048 | 4096 | 0 (unlimited)
  List<String> homeShortcutOrder = const [
    'builtin:connect',
    'builtin:audio_fx',
    'builtin:lyric_workshop',
    'builtin:replay',
  ];
  Set<String> hiddenHomeShortcuts = <String>{};
  String homeShortcutsLayout = 'horizontal'; // 'horizontal' | 'grid'
  String updateChannel = 'beta'; // 'stable' | 'beta'
  String updateMirrorMode = 'auto'; // 'auto' | 'direct'
  bool autoCheckUpdate = true;
  String customUpdateMirror = '';
  String appLanguage = 'system'; // 'system' | 'zh-CN' | 'zh-TW' | 'en'
  String deviceFormFactor = 'auto'; // 'auto' | 'mobile' | 'car'
  double desktopVolume = 0.85; // Persisted desktop / car cockpit volume (Fixes #52)
  String eqPresetId = 'flat';
  List<double> eqBands = List<double>.filled(10, 0.0);
  bool loudnessLeveling = false;
  double targetLufs = -14.0;
  bool showTranslation = true;
  bool showRomanization = false;
  bool hideCreditsLines = true;
  bool showCoverLyricsPreview = true;
  bool amllLyricPurify = true;
  bool autoMasterCover = true;
  bool syncOfficialListenTime = true;
  bool lowEndGpuGuard = false;
  double lyricFontScale = 1.0; // 0.88 | 1.0 | 1.15
  String screenOrientationLock = 'auto'; // 'auto' | 'portrait' | 'landscape'
  double playbackSpeed = 1.0;
  String sleepTimerMode = 'off'; // 'off' | '15' | '30' | '60' | 'track'
  DateTime? sleepTimerEndsAt;
  Timer? _sleepTimer;
  final Map<String, int> _lyricOffsetsMs = {};

  // Audio source priority & per-song unblocked source pinning
  List<String> audioSourcePriority = const ['kugou'];
  Map<String, String> pinnedSongSources = {};
  /// 每首歌只提示一次“无损降级到 128k”，避免预取时反复弹 toast。
  final Set<String> _fallbackNotified = <String>{};

  // Cloud magic song effect & Convolver spatial audio & DLNA
  String activeSongEffectId = 'off';
  String activeSpatialEffectId = '';
  String activeSpatialEffectName = '';
  double spatialWetMix = 0.85;
  bool dlnaSupported = false;
  List<DlnaDeviceItem> dlnaDevices = const [];
  Map<String, dynamic> dlnaState = const {'casting': false};

  // Desktop floating lyrics config mirrored from native
  bool desktopLyricsEnabled = false;
  bool desktopLyricsDualLine = true;
  String desktopLyricsStyle = 'glass'; // 'glass' | 'clean'
  String desktopLyricsSize = 'medium'; // 'small' | 'medium' | 'large'
  String desktopLyricsColor = 'dynamic'; // 'dynamic' | 'white' | 'gold' | 'cyan'

  // ==================== STARTUP GUARDS（合规声明 / 忽略更新） ====================
  /// 已确认过的合规声明版本号；空 = 从未确认，启动守卫会弹阻断式声明。
  String complianceAcceptedVersion = '';
  /// 用户点「忽略此版本」的更新版本号（上游同字段，鸿蒙线当前 OTA 关闭，仅落盘备用）。
  String ignoredUpdateVersion = '';
  /// prefs 是否已解析完成：启动守卫必须等它为 true 再判断，避免冷启直接闪一下弹窗。
  bool prefsHydrated = false;

  // ==================== MULTI-ACCOUNT ====================
  bool authHydrated = false;
  List<AccountProfile> accounts = [];
  AccountProfile? account;
  bool get isLoggedIn => account?.isLoggedIn == true;

  // ==================== LISTENING ARCHIVE (听歌档案 · 真实按秒累计) ====================
  int totalPlayCount = 0;
  int totalListenSeconds = 0;
  Map<String, int> songPlayCounts = {};
  Map<String, Song> songArchiveMeta = {};
  Map<String, int> dailyListenSeconds = {}; // 'YYYY-MM-DD' -> seconds
  Map<int, int> todayHourlySeconds = {}; // 0..23 -> seconds
  String _todayStatsDate = '';
  int _lastStatPositionMs = 0;
  double _currentTrackAccumulatedSec = 0;
  bool _currentTrackCountedAsPlay = false;
  int _lastStatsPersistAtMs = 0;

  // ==================== LIBRARY & DISCOVERY ====================
  List<Song> dailySongs = const [];
  Set<String> dailyDislikedKeys = <String>{};
  int _dailyBatchIndex = 0;
  final Set<String> _dailySeenKeys = <String>{};
  List<Song> followNewSongs = const [];
  List<FmStationItem> fmStations = const [];
  List<RankChartSummary> rankCharts = const [];
  List<Song> newSongs = const [];
  List<PlaylistSummary> userPlaylists = const [];
  List<LocalCustomPlaylist> localCustomPlaylists = [];
  Map<String, PlaylistSortMode> playlistSortPrefs = {};
  List<Song> recentPlays = const [];
  List<Song> cloudSongs = const [];
  CloudDiskQuota cloudQuota = const CloudDiskQuota();
  List<ArtistSummary> followedArtists = const [];
  List<Song> localSongs = const [];
  List<String> hotKeywords = const [];
  List<HotSearchTabItem> hotSearchTabs = const [];
  List<String> searchHistory = const [];
  Set<String> favoriteHashes = <String>{};
  Set<int> favoriteMixSongIds = <int>{};
  Set<String> favoriteNameKeys = <String>{};
  Map<String, int> favoriteFileIds = <String, int>{};
  int? favoriteListId;
  bool loadingHome = false;
  String activeFmMode = 'normal'; // 'normal' | 'small' | 'peak'
  int activeFmPoolId = 0; // 0=口味 | 1=风格 | 2=探索
  FmStationItem? activeFmStation;

  // ==================== ZERO-REBUILD PLAYBACK BUS ====================
  /// High-frequency playback position (updated every 250ms WITHOUT calling notifyListeners!).
  final ValueNotifier<int> positionMsNotifier = ValueNotifier<int>(0);
  /// Live current lyric line (updated ONLY when active lyric line text actually changes!).
  final ValueNotifier<String> liveLyricNotifier = ValueNotifier<String>('');
  /// 原生侧（桌面卡片、实况窗等）要求把播放页推上来时自增，Shell 监听后打开播放页。
  final ValueNotifier<int> openNowPlayingTick = ValueNotifier<int>(0);

  // ==================== SWR PLAYLIST TRACK CACHE (0ms Instant Open!) ====================
  final Map<
      String,
      ({
        List<Song> songs,
        int total,
        int reportedCount,
        int totalVer,
        int fetchedAtMs,
      })> _playlistTrackCache = {};
  final ValueNotifier<int> playlistCacheRevision = ValueNotifier<int>(0);
  static const String favoriteCacheKey = '__melune_favorites__';
  static const int playlistCacheSchemaVersion = 3;

  /// Canonical cache key shared identically by `MeluneAppState`, `PcPlaylistView`,
  /// `LibraryScreen`, and `MeluneTvShell` so non-favorite playlists NEVER miss disk cache!
  static String playlistCacheKey(PlaylistSummary pl) => pl.isFavorite
      ? favoriteCacheKey
      : (pl.globalCollectionId.isNotEmpty
          ? 'pl_${pl.globalCollectionId}_${pl.listId ?? 0}'
          : pl.id);

  /// Detects pre-R2 persisted playlist caches (`schemaVer < 2`) whose songs were saved
  /// before `albuminfo.name` normalization, so upgrading users refresh albums once automatically
  /// without ever invalidating `schemaVer >= 2` caches on app upgrades!
  static bool isLegacyEmptyAlbumDiskPayload(Map<dynamic, dynamic> decoded, List<Song> songs) {
    final ver = (decoded['schemaVer'] as num?)?.toInt() ?? 1;
    if (ver >= 2) return false;
    return songs.length >= 5 && songs.take(10).every((s) => s.album.trim().isEmpty);
  }

  // ==================== OFFICIAL BLACKLIST & MASTER COVER & DOWNLOADS ====================
  List<Map<String, dynamic>> blacklistedSongs = const [];
  List<Map<String, dynamic>> blacklistedArtists = const [];
  Set<String> blacklistedSongHashes = <String>{};
  Set<String> blacklistedArtistNames = <String>{};
  String? currentMasterArtworkUrl;
  final Map<String, String> _masterArtworkCache = {};
  final Map<String, Map<String, dynamic>> activeDownloads = {};
  List<Map<String, dynamic>> completedDownloads = [];
  StreamSubscription<Map<String, dynamic>>? _downloadEventSub;
  bool _currentTrackReportedOfficial = false;
  final HttpClient _metaHttp = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);

  // ==================== PLAYER ====================
  List<Song> queue = const [];
  final List<Song> _priorityUpNextQueue = [];
  List<Song> get priorityUpNextQueue => List.unmodifiable(_priorityUpNextQueue);
  int currentIndex = -1;
  bool isPlaying = false;
  bool isBuffering = false;
  bool _needsColdResumeLoad = false;
  /// 上次会话（队列/当前曲）是否已经从磁盘读回来了。冷启早于这一步的任何写盘
  /// 都会把「queue 为空」当成用户清空，直接把队列快照删掉。
  bool _sessionHydrated = false;
  int positionMs = 0;
  int durationMs = 0;
  int _lastSampleAtMs = 0;
  int _lastSessionPersistAtMs = 0;
  /// 卡片「保鲜直链」：最近一次喂给播放器的地址 / 头 / cacheKey 与写入时间。
  /// 杀掉 App 后卡面点播放，原生靠这份直接起播（不必等 Flutter 冷启，几秒压到 1 秒内）。
  String _cardStreamUrl = '';
  Map<String, String>? _cardStreamHeaders;
  String? _cardStreamCacheKey;
  int _cardStreamTs = 0;
  PlayMode playMode = PlayMode.sequence;
  AudioQuality activeQuality = AudioQuality.flac;
  Set<AudioQuality>? activeSongAvailableQualities;
  bool activeStreamIsTrial = false;
  String activeStreamSourceLabel = '';
  AudioSpecInfo audioSpec = const AudioSpecInfo();
  SongClimaxRange? currentClimax;
  ParsedLyrics lyrics = ParsedLyrics.empty;
  bool loadingLyrics = false;
  int currentCommentCount = 0;
  List<Color> fluidColors = CoverPaletteExtractor.defaultPalette;
  bool _hasExtractedCoverPalette = false;

  /// Vyrbe 感知取色（实验）：开启后用「感知加权 k-means + BT.709 平均亮度」
  /// 取代原来的分桶取色，并在主页叠一层「模糊封面 + 随亮度变化的遮罩」。
  bool vyrbePaletteEnabled = true;
  /// 当前封面 BT.709 平均亮度（0 黑 → 1 白），驱动主页遮罩强度。
  double coverAvgLuma = 0.42;
  /// Vyrbe 派生强调色（已做 UI 可读性限幅），切歌时刷新。
  Color? _vyrbeAccent;
  int _trackSeq = 0;
  bool isPersonalFmActive = false;

  // ==================== TOAST ====================
  String? toastMessage;
  Timer? _toastTimer;
  StreamSubscription<Map<String, dynamic>>? _nativeSub;

  Song? get currentSong =>
      (currentIndex >= 0 && currentIndex < queue.length) ? queue[currentIndex] : null;

  bool get dynamicAlbumSeed => accentPreference == AccentPreference.dynamicAlbum;

  /// Brightness-aware brand seed matching MELUNE v2.9.1:
  /// Default/Fallback = Moonlit Sapphire Blue (#3456BE light / #6B96FF dark)!
  Color activeSeedColorFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    switch (accentPreference) {
      case AccentPreference.appleRed:
        return dark ? ApplePalette.appleRedDark : ApplePalette.appleRedLight;
      case AccentPreference.moonlitIndigo:
        return dark ? ApplePalette.moonlitBlueDark : ApplePalette.moonlitBlueLight;
      case AccentPreference.monochrome:
        return dark ? const Color(0xFFE5E7F0) : const Color(0xFF1C1D24);
      case AccentPreference.dynamicAlbum:
        if (_hasExtractedCoverPalette && currentSong != null) {
          if (vyrbePaletteEnabled && _vyrbeAccent != null) {
            return CoverPaletteExtractor.clampAccentForUi(
              _vyrbeAccent!,
              brightness,
            );
          }
          return CoverPaletteExtractor.clampAccentForUi(fluidColors.first, brightness);
        }
        return dark ? ApplePalette.moonlitBlueDark : ApplePalette.moonlitBlueLight;
    }
  }

  /// Display artwork URL for current track (uses upgraded 1400px Apple iTunes master artwork if available!).
  String get activeDisplayCoverUrl {
    if (currentMasterArtworkUrl != null && currentMasterArtworkUrl!.isNotEmpty) {
      return currentMasterArtworkUrl!;
    }
    return currentSong?.hdCoverUrl ?? '';
  }

  // ==================== SWR PLAYLIST TRACK CACHE API ====================

  List<Song> getCachedPlaylistTracks(String cacheKey) =>
      _playlistTrackCache[cacheKey]?.songs ?? const [];

  Future<List<Song>> loadPlaylistSongsCached(
    PlaylistSummary pl, {
    bool forceRefresh = false,
  }) async {
    final key = playlistCacheKey(pl);
    if (!forceRefresh &&
        isPlaylistCacheFresh(
          key,
          expectedCount: pl.songCount,
          expectedTotalVer: pl.totalVer,
        )) {
      final cached = getCachedPlaylistTracks(key);
      if (cached.isNotEmpty) return cached;
    }
    // Also check legacy raw-globalCollectionId cache key
    if (!pl.isFavorite &&
        pl.globalCollectionId.isNotEmpty &&
        !forceRefresh &&
        isPlaylistCacheFresh(
          pl.globalCollectionId,
          expectedCount: pl.songCount,
          expectedTotalVer: pl.totalVer,
        )) {
      final legacy = getCachedPlaylistTracks(pl.globalCollectionId);
      if (legacy.isNotEmpty) return legacy;
    }
    if (pl.globalCollectionId.isEmpty && pl.listId == null) {
      return getCachedPlaylistTracks(key);
    }
    final res = await KugouApi.instance.fetchAllPlaylistTracks(
      globalCollectionId: pl.globalCollectionId,
      listId: pl.listId,
      isOwner: !pl.isCollected,
      expectedCount: pl.songCount,
    );
    if (res.songs.isNotEmpty) {
      final displayTotal = math.max(res.total, pl.songCount);
      final reportedCount = pl.songCount > 0 ? pl.songCount : displayTotal;
      if (pl.isFavorite) {
        syncFavoritesFromFullList(
          res.songs,
          total: displayTotal,
          reportedCount: reportedCount,
          totalVer: pl.totalVer,
        );
      } else {
        cachePlaylistTracks(
          key,
          res.songs,
          total: displayTotal,
          reportedCount: reportedCount,
          totalVer: pl.totalVer,
        );
      }
      return res.songs;
    }
    return getCachedPlaylistTracks(key);
  }

  int getCachedPlaylistTotal(String cacheKey) =>
      _playlistTrackCache[cacheKey]?.total ?? 0;

  /// Snapshot-version & reported-count cache validator (0ms instant open across launches & upgrades!):
  /// - Never expires after 5 minutes (persists across launches and app version upgrades).
  /// - Separates `reportedCount` (exact `pl.songCount` from `getUserPlaylists`) from `total`
  ///   (raw `fetchAllPlaylistTracks.total`, which often includes hidden/grey tracks), eliminating
  ///   the infinite re-fetch bug where `math.max(allFav.total, fav.songCount) != fav.songCount`!
  /// - If KuGou's `totalVer` matches exactly, cache is guaranteed fresh even if hidden track counts drift.
  bool isPlaylistCacheFresh(
    String cacheKey, {
    Duration ttl = const Duration(days: 30),
    int expectedCount = 0,
    int expectedTotalVer = 0,
  }) {
    final entry = _playlistTrackCache[cacheKey];
    if (entry == null || entry.songs.isEmpty) return false;
    if (entry.totalVer < 0) return false; // explicit legacy migration marker
    if (expectedTotalVer > 0 &&
        entry.totalVer > 0 &&
        entry.totalVer != expectedTotalVer) {
      return false;
    }
    if (expectedCount > 0) {
      final refCount = entry.reportedCount > 0 ? entry.reportedCount : entry.total;
      if (refCount > 0) {
        if (refCount != expectedCount) return false;
      } else if (entry.songs.length + 25 < expectedCount) {
        return false;
      }
    }
    if (entry.fetchedAtMs <= 0) return true;
    return (DateTime.now().millisecondsSinceEpoch - entry.fetchedAtMs) <
        ttl.inMilliseconds;
  }

  void cachePlaylistTracks(
    String cacheKey,
    List<Song> songs, {
    int? total,
    int? reportedCount,
    int totalVer = 0,
    bool persist = true,
  }) {
    if (cacheKey.isEmpty) return;
    final resolvedTotal = total ?? songs.length;
    _playlistTrackCache[cacheKey] = (
      songs: List<Song>.from(songs),
      total: resolvedTotal,
      reportedCount: reportedCount ?? resolvedTotal,
      totalVer: totalVer,
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    playlistCacheRevision.value++;
    if (persist) {
      unawaited(_persistPlaylistCache(cacheKey));
    }
  }

  Future<void> _persistPlaylistCache(String cacheKey) async {
    final entry = _playlistTrackCache[cacheKey];
    if (entry == null) return;
    if (cacheKey == favoriteCacheKey) {
      await AtomicFileStore.instance.writeJsonAtomic('cache/favorites.json', {
        'schemaVer': playlistCacheSchemaVersion,
        'ts': entry.fetchedAtMs,
        'total': entry.total,
        'reportedCount': entry.reportedCount,
        'totalVer': entry.totalVer,
        'songs': entry.songs.take(5000).map((s) => s.toJson()).toList(),
      });
      return;
    }
    // Persist up to 12 most recently visited cloud playlists (up to 600 songs each)
    final keys = _playlistTrackCache.keys
        .where((k) => k != favoriteCacheKey)
        .toList()
      ..sort((a, b) => (_playlistTrackCache[b]?.fetchedAtMs ?? 0)
          .compareTo(_playlistTrackCache[a]?.fetchedAtMs ?? 0));
    final slim = <String, dynamic>{};
    for (final k in keys.take(12)) {
      final e = _playlistTrackCache[k]!;
      slim[k] = {
        'schemaVer': playlistCacheSchemaVersion,
        'ts': e.fetchedAtMs,
        'total': e.total,
        'reportedCount': e.reportedCount,
        'totalVer': e.totalVer,
        'songs': e.songs.take(600).map((s) => s.toJson()).toList(),
      };
    }
    await AtomicFileStore.instance.writeJsonAtomic('cache/playlists.json', slim);
  }

  void _updateCachedFavoriteSong(Song song, {required bool add}) {
    final existing = _playlistTrackCache[favoriteCacheKey];
    if (existing == null) {
      // 未登录（或从未同步过「我喜欢」）时没有缓存条目，老逻辑在这里直接 return，
      // 结果本地收藏根本没落盘：重启后 isFavorite 变 false，桌面卡片红心也跟着灭。
      // 首次收藏就地建一个缓存条目，至少把这一首存下来。
      if (!add) return;
      final seeded = song.copyWith(
        addedAt: (song.addedAt ?? 0) > 0
            ? song.addedAt
            : DateTime.now().millisecondsSinceEpoch ~/ 1000,
        fileId: (song.fileId ?? 0) > 0 ? song.fileId : 1,
      );
      _playlistTrackCache[favoriteCacheKey] = (
        songs: <Song>[seeded],
        total: 1,
        reportedCount: 1,
        totalVer: 0,
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      favoriteHashes = Set<String>.from(favoriteHashes)
        ..addAll(seeded.allHashesLower);
      if ((seeded.mixSongId ?? 0) > 0) {
        favoriteMixSongIds = Set<int>.from(favoriteMixSongIds)
          ..add(seeded.mixSongId!);
      }
      if (seeded.normalizedMatchKey.isNotEmpty) {
        favoriteNameKeys = Set<String>.from(favoriteNameKeys)
          ..add(seeded.normalizedMatchKey);
      }
      debugPrint('[fav] seed cache title=${seeded.title}');
      unawaited(_persistPlaylistCache(favoriteCacheKey));
      return;
    }
    final hashLow = song.hash.toLowerCase();
    final filtered = existing.songs.where((s) {
      if (hashLow.isNotEmpty && s.hash.toLowerCase() == hashLow) return false;
      if ((song.mixSongId ?? 0) > 0 && s.mixSongId == song.mixSongId) return false;
      return s.id != song.id;
    }).toList();
    var maxFileId = 0;
    for (final s in filtered) {
      if ((s.fileId ?? 0) > maxFileId) maxFileId = s.fileId!;
    }
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final stamped = song.copyWith(
      addedAt: (song.addedAt ?? 0) > 0 ? song.addedAt : nowSec,
      fileId: (song.fileId ?? 0) > 0 ? song.fileId : (maxFileId + 1),
    );
    // Raw cache follows KuGou's chronological oldest->newest order so `sortPlaylistSongs(..., newest)`
    // ALWAYS places the newest liked song at index 0 (#1)!
    final nextSongs = add ? [...filtered, stamped] : filtered;
    final nextTotal = math.max(nextSongs.length, existing.total + (add ? 1 : -1));
    final nextReported = math.max(0, existing.reportedCount + (add ? 1 : -1));
    _playlistTrackCache[favoriteCacheKey] = (
      songs: nextSongs,
      total: nextTotal,
      reportedCount: nextReported,
      totalVer: existing.totalVer,
      fetchedAtMs: existing.fetchedAtMs,
    );
    playlistCacheRevision.value++;
    // Keep favorite playlist summary count & newest cover in sync immediately (Fixes #58)
    final favIdx = userPlaylists.indexWhere((p) => p.isFavorite);
    if (favIdx >= 0) {
      final fp = userPlaylists[favIdx];
      final newestList = KugouApi.sortPlaylistSongs(nextSongs, PlaylistSortMode.newest);
      final newestCover = newestList.isNotEmpty && newestList.first.hdCoverUrl.isNotEmpty
          ? newestList.first.hdCoverUrl
          : fp.coverUrl;
      final updated = List<PlaylistSummary>.from(userPlaylists);
      updated[favIdx] = PlaylistSummary(
        id: fp.id,
        listId: fp.listId,
        globalCollectionId: fp.globalCollectionId,
        name: fp.name,
        coverUrl: newestCover,
        songCount: math.max(0, fp.songCount + (add ? 1 : -1)),
        creator: fp.creator,
        intro: fp.intro,
        isCollected: fp.isCollected,
        isFavorite: fp.isFavorite,
        isPrivate: fp.isPrivate,
        createGid: fp.createGid,
        totalVer: fp.totalVer,
      );
      userPlaylists = updated;
    }
    unawaited(_persistPlaylistCache(favoriteCacheKey));
  }

  bool isSongBlacklisted(Song song) {
    final h = song.hash.toLowerCase();
    if (h.isNotEmpty && blacklistedSongHashes.contains(h)) return true;
    final artistLow = song.artist.trim().toLowerCase();
    if (artistLow.isNotEmpty &&
        blacklistedArtistNames.any((a) => artistLow.contains(a))) {
      return true;
    }
    return false;
  }

  Future<void> refreshBlacklist() async {
    if (!isLoggedIn) return;
    final results = await Future.wait([
      KugouApi.instance.getBlacklist(label: 'song', pageSize: 200),
      KugouApi.instance.getBlacklist(label: 'singer', pageSize: 200),
    ]);
    blacklistedSongs = results[0];
    blacklistedArtists = results[1];
    blacklistedSongHashes = blacklistedSongs
        .map((e) => (e['key'] ?? '').toString().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    blacklistedArtistNames = blacklistedArtists
        .map((e) => (e['name'] ?? '').toString().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    notifyListeners();
  }

  Future<void> blockSong(Song song) async {
    final res = await KugouApi.instance.editBlacklist(
      label: 'song',
      isDelete: false,
      hash: song.hash,
      mixSongId: '${song.mixSongId ?? ''}',
      name: '${song.artist} - ${song.title}',
    );
    showToast(res.message);
    if (res.ok) {
      if (song.hash.isNotEmpty) {
        blacklistedSongHashes = Set<String>.from(blacklistedSongHashes)
          ..add(song.hash.toLowerCase());
      }
      unawaited(refreshBlacklist());
      if (currentSong != null &&
          currentSong!.hash.toLowerCase() == song.hash.toLowerCase() &&
          queue.length > 1) {
        unawaited(nextTrack());
      }
      notifyListeners();
    }
  }

  Future<void> blockArtist(String artistName, {String? singerId}) async {
    final cleanName = artistName.split(RegExp(r'\s*[/、,&]\s*')).first.trim();
    if (cleanName.isEmpty) return;
    var sid = singerId?.trim() ?? '';
    if (sid.isEmpty) {
      final hits = await KugouApi.instance.searchArtists(cleanName);
      if (hits.isNotEmpty) sid = hits.first.authorId;
    }
    if (sid.isEmpty) {
      showToast('未查询到歌手「$cleanName」的官方 ID');
      return;
    }
    final res = await KugouApi.instance.editBlacklist(
      label: 'singer',
      isDelete: false,
      singerId: sid,
      name: cleanName,
    );
    showToast(res.message);
    if (res.ok) {
      blacklistedArtistNames = Set<String>.from(blacklistedArtistNames)
        ..add(cleanName.toLowerCase());
      unawaited(refreshBlacklist());
      notifyListeners();
    }
  }

  Future<void> unblockBlacklistItem(String label, String key) async {
    final res = await KugouApi.instance.editBlacklist(
      label: label,
      isDelete: true,
      hash: label == 'song' ? key : null,
      singerId: label == 'singer' ? key : null,
      name: '',
    );
    showToast(res.message);
    if (res.ok) {
      await refreshBlacklist();
    }
  }

  void setArtworkOverride(String url) {
    final clean = url.trim();
    currentMasterArtworkUrl = clean.isEmpty ? null : clean;
    notifyListeners();
  }

  void setAmllLyricPurify(bool enabled) {
    amllLyricPurify = enabled;
    hideCreditsLines = enabled;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) async {
      await p.setBool('v3.amllLyricPurify', enabled);
      await p.setBool('v3.hideCredits', enabled);
    });
    notifyListeners();
    reloadCurrentLyrics();
  }

  void reloadCurrentLyrics() {
    final cur = currentSong;
    if (cur == null) return;
    unawaited(_loadLyricsFor(cur, _trackSeq));
  }

  void setAutoMasterCover(bool enabled) {
    autoMasterCover = enabled;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setBool('v3.autoMasterCover', enabled));
    if (!enabled) {
      currentMasterArtworkUrl = null;
    } else if (currentSong != null) {
      unawaited(_enrichMasterArtworkFor(currentSong!, _trackSeq));
    }
    notifyListeners();
  }

  void setSyncOfficialListenTime(bool enabled) {
    syncOfficialListenTime = enabled;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setBool('v3.syncOfficialListenTime', enabled));
    notifyListeners();
  }

  void setLowEndGpuGuard(bool enabled) {
    lowEndGpuGuard = enabled;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setBool('v3.lowEndGpuGuard', enabled));
    notifyListeners();
  }

  Future<void> _enrichMasterArtworkFor(Song song, int seq) async {
    if (!autoMasterCover || song.isLocal || song.title.trim().isEmpty) return;
    final cleanTitle = song.title.replaceAll(RegExp(r'\s*[\(（\[【].*?[\)）\]】]'), '').trim();
    final firstArtist = song.artist.split(RegExp(r'\s*[/、,&]\s*')).first.trim();
    final cacheKey = '${cleanTitle.toLowerCase()}|${firstArtist.toLowerCase()}';
    final cached = _masterArtworkCache[cacheKey];
    if (cached != null) {
      if (seq == _trackSeq && cached.isNotEmpty) {
        currentMasterArtworkUrl = cached;
        notifyListeners();
      }
      return;
    }
    try {
      final term = Uri.encodeQueryComponent('$cleanTitle $firstArtist'.trim());
      final uri = Uri.parse(
        'https://itunes.apple.com/search?term=$term&entity=song&limit=3&country=cn',
      );
      final req = await _metaHttp.getUrl(uri);
      req.headers.set('User-Agent', 'MELUNE/3.0');
      final resp = await req.close().timeout(const Duration(seconds: 6));
      final body = await utf8.decodeStream(resp);
      final decoded = jsonDecode(body);
      final results = decoded is Map ? decoded['results'] : null;
      if (results is List && results.isNotEmpty && results.first is Map) {
        final art100 = ((results.first as Map)['artworkUrl100'] ?? '').toString().trim();
        if (art100.isNotEmpty) {
          final master = art100.replaceAll('100x100bb', '1400x1400bb');
          _masterArtworkCache[cacheKey] = master;
          if (seq == _trackSeq) {
            currentMasterArtworkUrl = master;
            notifyListeners();
          }
          return;
        }
      }
      _masterArtworkCache[cacheKey] = '';
    } catch (_) {}
  }

  Color get activeSeedColor => activeSeedColorFor(Brightness.dark);

  /// Live current lyric line text for MiniPlayer capsule & external lyric sync.
  String get liveLyricLine {
    if (lyrics.lines.isEmpty || currentSong == null) return '';
    final idx = KrcParser.findActiveLineIndex(
      lyrics.lines,
      interpolatedPositionMs + lyricOffsetFor(currentSong),
    );
    if (idx < 0 || idx >= lyrics.lines.length) return '';
    return lyrics.lines[idx].text.trim();
  }

  int get todayListenSeconds {
    final now = DateTime.now();
    final key = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return dailyListenSeconds[key] ?? 0;
  }

  String get favoriteArtistName {
    final counts = <String, int>{};
    for (final e in songPlayCounts.entries) {
      final meta = songArchiveMeta[e.key];
      if (meta == null || meta.artist.isEmpty || meta.artist == '未知歌手') continue;
      final first = meta.artist.split(RegExp(r'\s*[/、,&]\s*')).first.trim();
      if (first.isNotEmpty) counts[first] = (counts[first] ?? 0) + e.value;
    }
    if (counts.isEmpty) return '暂无';
    final top = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return top.first.key;
  }

  List<({Song song, int count})> get topPlayedSongs {
    final entries = songPlayCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final out = <({Song song, int count})>[];
    for (final e in entries.take(8)) {
      final meta = songArchiveMeta[e.key];
      if (meta != null) out.add((song: meta, count: e.value));
    }
    return out;
  }

  /// Accurate favorite song count (never inflated/skewed by multi-bitrate hash index!).
  int get favoriteSongCount {
    final favPl = userPlaylists.where((p) => p.isFavorite).firstOrNull;
    final cachedEntry = _playlistTrackCache[favoriteCacheKey];
    if (favPl != null && favPl.songCount > 0) {
      if (cachedEntry != null && cachedEntry.songs.length > favPl.songCount) {
        return cachedEntry.songs.length;
      }
      return favPl.songCount;
    }
    if (cachedEntry != null) {
      return math.max(cachedEntry.total, cachedEntry.songs.length);
    }
    return favoriteNameKeys.length;
  }

  /// Multi-dimensional favorite check: matches ALL 4 bitrate hashes, mixSongId, AND normalized title|artist!
  /// 本地导入曲目没有平台 hash / mixSongId 时用的收藏键（有平台标识就返回空，仍走原逻辑）。
  String _localFavoriteKey(Song song) {
    if (song.allHashesLower.isNotEmpty) return '';
    if ((song.mixSongId ?? 0) > 0) return '';
    final key = song.id.isNotEmpty ? song.id : song.title;
    if (key.isEmpty) return '';
    return 'local:${key.toLowerCase()}';
  }

  bool isFavorite(Song? song) {
    if (song == null) return false;
    final localKey = _localFavoriteKey(song);
    if (localKey.isNotEmpty && favoriteHashes.contains(localKey)) return true;
    for (final h in song.allHashesLower) {
      if (favoriteHashes.contains(h)) return true;
    }
    final mixId = song.mixSongId;
    if (mixId != null && mixId > 0 && favoriteMixSongIds.contains(mixId)) {
      return true;
    }
    final nk = song.normalizedMatchKey;
    if (nk.isNotEmpty && favoriteNameKeys.contains(nk)) {
      return true;
    }
    return false;
  }

  PlaylistSortMode sortModeForPlaylist(String key, {bool isFavorite = false}) {
    return playlistSortPrefs[key] ??
        (isFavorite ? PlaylistSortMode.newest : PlaylistSortMode.defaultOrder);
  }

  /// Quality- and source-isolated Media3 SimpleCache key (1:1 v2.9.1 `buildAudioCacheKey`).
  /// Ensures switching from 128k to FLAC/Hi-Res NEVER collides with cached 128k bytes,
  /// and trial snippets (`isTrial == true`) NEVER get persisted to disk cache.
  static String? buildAudioCacheKey(
    Song song,
    AudioQuality quality, {
    bool isTrial = false,
    String? sourceLabel,
  }) {
    if (isTrial || song.isLocal || song.isLiveStream) return null;
    final base = song.hash.isNotEmpty ? song.hash.toLowerCase() : song.id;
    if (base.isEmpty) return null;
    final rawSrc = (sourceLabel ?? '').trim().toLowerCase();
    final bucket = rawSrc.contains('网易') || rawSrc.contains('netease')
        ? 'netease'
        : rawSrc.contains('qq')
            ? 'qqmusic'
            : rawSrc.contains('酷我')
                ? 'kuwo'
                : rawSrc.contains('云盘')
                    ? 'cloud'
                    : (song.isPluginSource ? 'plugin' : 'official');
    return 'v2:$base:${quality.id}:$bucket';
  }

  void setPlaylistSortMode(String key, PlaylistSortMode mode) {
    playlistSortPrefs[key] = mode;
    _savePref(
      (p) => p.setString(
        'v3.playlistSorts',
        jsonEncode(playlistSortPrefs.map((k, v) => MapEntry(k, v.id))),
      ),
    );
    notifyListeners();
  }

  int lyricOffsetFor(Song? song) {
    if (song == null) return 0;
    final key = song.hash.isNotEmpty ? song.hash.toLowerCase() : song.id;
    return _lyricOffsetsMs[key] ?? 0;
  }

  int get interpolatedPositionMs {
    if (!isPlaying || _lastSampleAtMs <= 0) return positionMs;
    final elapsed = DateTime.now().millisecondsSinceEpoch - _lastSampleAtMs;
    final est = positionMs + elapsed.clamp(0, 1200);
    final cap = effectiveDurationMs;
    return cap > 0 ? est.clamp(0, cap) : est;
  }

  int get effectiveDurationMs {
    if (durationMs > 0) return durationMs;
    final sec = currentSong?.durationSec ?? 0;
    return sec > 0 ? sec * 1000 : 0;
  }

  void _wirePluginHostCallbacks() {
    pluginHub.getActiveAccount = () => account;
    pluginHub.listAccounts = () => accounts;
    pluginHub.getCurrentTrack = () => currentSong;
    pluginHub.isPlaying = () => isPlaying;
    pluginHub.getAudioSourcePriority = () => audioSourcePriority;
    pluginHub.playTracks = (tracks, startIndex) => playQueue(tracks, startIndex);
    pluginHub.pausePlayback = () async {
      if (isPlaying) await togglePlay();
    };
    pluginHub.favoriteTrack = (song) => toggleFavorite(song);
    pluginHub.listUserPlaylists = () async => userPlaylists;
    pluginHub.refreshPlaylists = () async => refreshHomeData();
    pluginHub.listLocalPlaylists = () => localCustomPlaylists;
    pluginHub.createLocalPlaylist = createLocalCustomPlaylist;
    pluginHub.addTracksToLocalPlaylist = addTracksToLocalCustomPlaylist;
    pluginHub.removeTrackFromLocalPlaylist = removeTrackFromLocalCustomPlaylist;
    pluginHub.refreshAccount = () async {
      if (account != null) {
        final enriched = await KugouApi.instance.enrichAccountProfile(account!);
        if (enriched != null) {
          account = enriched;
          KugouApi.instance.setActiveAccount(enriched);
          await _persistAccounts();
          await pluginHub.syncRuntimeSnapshot();
          notifyListeners();
        }
      }
    };
    pluginHub.onArtworkOverrideRequested = setArtworkOverride;
    pluginHub.onReloadLyricsRequested = reloadCurrentLyrics;
    pluginHub.onSetEqBands = (bands, presetId) async {
      applyCustomEqBands(bands, presetId: presetId);
      return {'ok': true, 'presetId': eqPresetId, 'bands': eqBands};
    };
    pluginHub.getEqState = () => {'presetId': eqPresetId, 'bands': eqBands};
    pluginHub.onResetEq = () async {
      applyCustomEqBands(List<double>.filled(10, 0.0), presetId: 'flat');
      return {'ok': true, 'presetId': eqPresetId, 'bands': eqBands};
    };
    pluginHub.showToast = showToast;
    pluginHub.addListener(notifyListeners);
  }

  void showToast(String message, [Duration duration = const Duration(milliseconds: 2200)]) {
    toastMessage = message;
    _toastTimer?.cancel();
    _toastTimer = Timer(duration, () {
      toastMessage = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// 用户点了「我已阅读并同意」：把版本号落盘，之后同一版本不再弹。
  Future<void> acceptComplianceDisclaimer(String version) async {
    final clean = version
        .trim()
        .replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    complianceAcceptedVersion = clean;
    notifyListeners();
    await _savePref((p) async => p.setString('v3.complianceAcceptedVersion', clean));
  }

  /// 「忽略此版本」：记录后启动静默检查不再提示该版本。
  Future<void> ignoreUpdateVersion(String version) async {
    final clean = version
        .trim()
        .replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    ignoredUpdateVersion = clean;
    notifyListeners();
    await _savePref((p) async => p.setString('v3.ignoredUpdateVersion', clean));
  }

  Future<void> initialize() async {
    // 首页快照（56KB）是 prefs 之外的文件：在 prefs 解析的同时并行读，别串行相加
    final snapshotFuture = _readStartupBlob(_kBlobHomeSnapshot, _kHomeSnapshot);
    await _loadPersisted();
    MeluneBootProbe.mark('prefs_loaded');
    // 冷启先用上次落盘的首页/榜单/歌单快照把首屏填满，再让网络数据覆盖回来。
    await _restoreHomeSnapshotIfEmpty(snapshotFuture);
    MeluneBootProbe.mark('snapshot_restored');
    // 首页/发现页的网络请求必须最早发出：以前它们排在 `_restoreSpatialChoice()`
    // （最多 3s 的原生往返）后面，等于冷启白等最多 3 秒才开始拉榜单和新歌，
    // 「编辑精选 / 新歌速递」在这段时间一直是空的。现在先发网络，再收尾其他初始化。
    unawaited(refreshHomeData().then((_) => MeluneBootProbe.mark('home_ready')));
    unawaited(_loadHotSearch());
    unawaited(refreshBlacklist());
    unawaited(_restoreLocalSongs());
    unawaited(refreshLocalAudio());
    // 洛雪（.js）音源：冷启动唤醒沙箱，给已导入的源做一次 inited 握手。
    // 内置源照常注册（它就是「酷我直连」那条可用的源），但不再打 [SELFTEST] 日志、
    // 也不再跑冷启取址自检（那一步会真发网络请求 + Range 探活 + 抓歌词，只属于开发期）。
    unawaited(LxSourceManager.instance.initAll().then((_) async {
      for (final asset in kLxBundledDevSources) {
        await LxSourceManager.instance.importBundledDevSource(asset);
      }
    }));
    unawaited(pluginHub.initialize());
    // Cold-reattach recovery (#138): if foreground EchoPlaybackService is still actively playing,
    // immediately adopt live playback state so MiniPlayer & progress stay in sync.
    unawaited(_syncLiveServiceSnapshotOnReattach());
    unawaited(MeluneNativeSystem.instance.setScreenOrientation(screenOrientationLock));
    final hasCustomEq = eqBands.any((v) => v.abs() > 0.05);
    // 只在用户真的选过均衡参数时把上次的设置推给内核，默认「平直」不打扰原声
    if (eqPresetId != 'flat') {
      unawaited(MeluneNativePlayer.instance.setEqPreset(eqPresetId));
    }
    if (hasCustomEq) {
      unawaited(MeluneNativePlayer.instance.setEqBands(eqBands));
    }
    if (loudnessLeveling) {
      unawaited(MeluneNativePlayer.instance.setLoudnessLeveling(loudnessLeveling, targetLufs));
    }
    // 上次选的空间音效要在起播前装回内核：否则第一首会被当成「无音效」去渲成品，
    // 杀掉后台再进来就变成「必须重新选一次才生效」。给 3 秒上限，别卡住启动。
    try {
      await _restoreSpatialChoice().timeout(const Duration(seconds: 3));
    } catch (_) {}
    // 这个点很关键：老代码把首页/榜单请求压在这一步之后，所以
    // `spatial_restored - prefs_loaded` 就是老版本白等的那段时间。
    MeluneBootProbe.mark('spatial_restored');
    unawaited(MeluneNativePlayer.instance.setTransitionConfig(
      transitionMode,
      transitionDurationMs,
      beatSync: transitionBeatSync,
      fadeInEnabled: playbackFadeInEnabled,
      fadeInMs: playbackFadeInMs,
    ));
    unawaited(MeluneConnectService.instance.bindApp(this, autoResume: true));
    unawaited(MeluneNativePlayer.instance.setExternalLyricsConfig(
      lockScreen: showLockScreenLyrics,
      liveLyricPreferTitle: liveLyricPreferTitle,
      bluetoothCarLyrics: bluetoothCarLyrics,
    ));
    unawaited(MeluneNativePlayer.instance.dlnaIsSupported().then((ok) {
      dlnaSupported = ok;
      notifyListeners();
    }));
    unawaited(MeluneNativePlayer.instance.setOutputGainDb(outputGainDb));
    unawaited(MeluneNativePlayer.instance.setAudioCacheMaxMb(audioCacheMaxMb));
    unawaited(MeluneNativePlayer.instance.setIgnoreBriefAudioFocusLoss(ignoreBriefFocusLoss));
    if (exclusiveAudioMode) {
      unawaited(MeluneNativePlayer.instance.setExclusiveAudioMode(true).then((s) {
        exclusiveAudioStatus = s;
        notifyListeners();
      }));
    }
    unawaited(MeluneNativeSystem.instance.getDesktopLyricsConfig().then((cfg) {
      desktopLyricsEnabled = cfg['enabled'] == true;
      desktopLyricsDualLine = cfg['dualLine'] != false;
      desktopLyricsStyle = (cfg['style'] ?? 'glass').toString();
      desktopLyricsSize = (cfg['fontSize'] ?? 'medium').toString();
      desktopLyricsColor = (cfg['colorPreset'] ?? 'dynamic').toString();
      notifyListeners();
    }));
    // 车载蓝牙接入时原生 MeluneAudioRoute 会反向推一次 audioRoute
    MeluneNativeSystem.initAudioRouteListener();
    MeluneNativeSystem.onAudioRoute = _onAudioRoute;
    _downloadEventSub?.cancel();
    _downloadEventSub = MeluneNativeSystem.instance.downloadEvents.listen((ev) {
      if (ev['kind'] != 'audio') return;
      final id = (ev['taskId'] ?? '').toString();
      if (id.isEmpty) return;
      if (ev['done'] == true) {
        activeDownloads.remove(id);
        if (ev['stage'] == 'done' || (ev['error'] ?? '').toString().isEmpty) {
          completedDownloads = [
            Map<String, dynamic>.from(ev),
            ...completedDownloads.where((e) => e['taskId'] != id),
          ].take(80).toList();
          _savePref((p) => p.setString('v3.completedDownloads', jsonEncode(completedDownloads)));
          // 下载真正落地后再刷新本地库（下载接口在任务开始时就返回 ok，立刻刷新会扫到半截文件）
          unawaited(Future<void>.delayed(
            const Duration(milliseconds: 1200),
            () => refreshLocalAudio(),
          ));
        }
      } else {
        activeDownloads[id] = Map<String, dynamic>.from(ev);
      }
      notifyListeners();
    });
    MeluneBootProbe.mark('init_done');
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefsCache = prefs;
      debugPrint('[load] begin');
      final tm = prefs.getString('v3.themeMode');
      if (tm == 'light') themeMode = ThemeMode.light;
      if (tm == 'dark') themeMode = ThemeMode.dark;
      if (tm == 'system') themeMode = ThemeMode.system;

      final accPref = prefs.getString('v3.accentPref');
      if (accPref != null) {
        accentPreference = AccentPreference.fromId(accPref);
      }

      final cs = prefs.getString('v3.colorStyle');
      for (final s in ColorStyle.values) {
        if (s.name == cs) colorStyle = s;
      }
      if (accPref == null && colorStyle == ColorStyle.monochrome) {
        accentPreference = AccentPreference.monochrome;
      } else {
        colorStyle = accentPreference == AccentPreference.monochrome
            ? ColorStyle.monochrome
            : ColorStyle.vivid;
      }
      desktopVolume = (prefs.getDouble('v3.desktopVolume') ?? 0.85).clamp(0.0, 1.0);
      glassPreset = GlassPreset.fromId(prefs.getString('v3.glassPreset'));
      ultraLiquidGlass = prefs.getBool('v3.ultraGlass') ?? (glassPreset != GlassPreset.off);
      preferredQuality = AudioQuality.fromId(prefs.getString('v3.quality'));
      cellularQualityMode = prefs.getString('v3.cellularQuality') ?? 'same';
      exclusiveAudioMode = prefs.getBool('v3.exclusiveAudio') ?? false;
      transitionMode = prefs.getString('v3.transitionMode') ?? 'natural';
      transitionDurationMs = prefs.getInt('v3.transitionDurationMs') ?? 2500;
      transitionBeatSync = prefs.getBool('v3.transitionBeatSync') ?? true;
      playbackFadeInEnabled = prefs.getBool('v3.fadeInEnabled') ?? true;
      playbackFadeInMs = prefs.getInt('v3.fadeInMs') ?? 500;
      outputGainDb = prefs.getDouble('v3.outputGainDb') ?? 2.5;
      levelingPreset = prefs.getString('v3.levelingPreset') ?? 'off';
      ignoreBriefFocusLoss = prefs.getBool('v3.ignoreFocusLoss') ?? false;
      hapticsEnabled = prefs.getBool('v3.haptics') ?? true;
      capsuleLyricEnabled = prefs.getBool('v3.capsuleLyric') ?? true;
      liveViewCapsuleEnabled = prefs.getBool('v3.liveViewCapsule') ?? true;
      hideStatusBarInStage = prefs.getBool('v3.hideStageStatusBar') ?? true;
      vyrbePaletteEnabled = prefs.getBool('v3.vyrbePalette') ?? true;
      gravity3dParallax = prefs.getBool('v3.gravity3d') ?? true;
      keepScreenOnMode = KeepScreenOnMode.fromId(prefs.getString('v3.keepScreenOn'));
      lyricBlurEnabled = prefs.getBool('v3.lyricBlur') ?? true;
      final rawBlurStrength = prefs.getString('v3.lyricBlurStrength');
      if (rawBlurStrength == 'off' || rawBlurStrength == 'gentle' || rawBlurStrength == 'cinema') {
        lyricBlurStrength = rawBlurStrength!;
        lyricBlurEnabled = lyricBlurStrength != 'off';
      } else {
        lyricBlurStrength = lyricBlurEnabled ? 'gentle' : 'off';
      }
      desktopAmbientTint = prefs.getBool('v3.desktopAmbientTint') ?? true;
      final savedStage = prefs.getString('v3.landscapeStageStyle') ?? 'split';
      landscapeStageStyle = const {
        'split',
        'vinyl',
        'coverFlow',
        'standbyClock',
        'galleryWall',
      }.contains(savedStage)
          ? savedStage
          : 'split';
      lyricRenderMode = prefs.getString('v3.lyricRenderMode') ?? 'karaoke';
      lyricSourcePref = prefs.getString('v3.lyricSourcePref') ?? 'auto';
      lyricFontFamily = prefs.getString('v3.lyricFontFamily') ?? 'system';
      lyricHighlightColor = prefs.getString('v3.lyricHighlightColor') ?? 'white';
      lyricLineSpacing = prefs.getString('v3.lyricLineSpacing') ?? 'normal';
      lyricAlignment = prefs.getString('v3.lyricAlignment') ?? 'auto';
      lyricSeekMode = prefs.getBool('v3.lyricSeekMode') ?? true;
      miniPlayerShowLyrics = prefs.getBool('v3.miniPlayerLyrics') ?? true;
      showLockScreenLyrics = prefs.getBool('v3.lockScreenLyrics') ?? true;
      liveLyricPreferTitle = prefs.getBool('v3.liveLyricTitle') ?? true;
      bluetoothCarLyrics = prefs.getBool('v3.btCarLyrics') ?? true;
      autoLandscapeNowPlaying = prefs.getBool('v3.autoLandscape') ?? true;
      audioCacheMaxMb = prefs.getInt('v3.audioCacheMaxMb') ?? 2048;
      final savedOrder = prefs.getStringList('v3.homeShortcutOrder');
      if (savedOrder != null && savedOrder.isNotEmpty) {
        homeShortcutOrder = List<String>.from(savedOrder);
      }
      final savedHidden = prefs.getStringList('v3.homeShortcutHidden');
      if (savedHidden != null) {
        hiddenHomeShortcuts = savedHidden.toSet();
      }
      final savedLayout = prefs.getString('v3.homeShortcutsLayout');
      homeShortcutsLayout = savedLayout == 'grid' ? 'grid' : 'horizontal';
      updateChannel = prefs.getString('v3.updateChannel') ?? 'beta';
      updateMirrorMode = prefs.getString('v3.updateMirrorMode') ?? 'auto';
      autoCheckUpdate = prefs.getBool('v3.autoCheckUpdate') ?? true;
      customUpdateMirror = prefs.getString('v3.customUpdateMirror') ?? '';
      complianceAcceptedVersion =
          prefs.getString('v3.complianceAcceptedVersion') ?? '';
      ignoredUpdateVersion = prefs.getString('v3.ignoredUpdateVersion') ?? '';
      prefsHydrated = true;
      appLanguage = prefs.getString('v3.appLanguage') ?? 'system';
      deviceFormFactor = prefs.getString('v3.deviceFormFactor') ?? 'auto';
      playbackSpeed = prefs.getDouble('v3.playbackSpeed') ?? 1.0;
      spatialWetMix = prefs.getDouble('v3.spatialWetMix') ?? 0.85;
      eqPresetId = prefs.getString('v3.eqPreset') ?? 'flat';
      final rawBands = prefs.getString('v3.eqBands');
      if (rawBands != null) {
        final decoded = jsonDecode(rawBands);
        if (decoded is List && decoded.length == 10) {
          eqBands = decoded.map((e) => (e as num).toDouble()).toList();
        }
      }
      loudnessLeveling = prefs.getBool('v3.loudness') ?? false;
      targetLufs = prefs.getDouble('v3.targetLufs') ?? -14.0;
      showTranslation = prefs.getBool('v3.showTrans') ?? true;
      showRomanization = prefs.getBool('v3.showRoma') ?? false;
      hideCreditsLines = prefs.getBool('v3.hideCredits') ?? true;
      showCoverLyricsPreview = prefs.getBool('v3.coverLrcPreview') ?? true;
      amllLyricPurify = prefs.getBool('v3.amllLyricPurify') ?? true;
      autoMasterCover = prefs.getBool('v3.autoMasterCover') ?? true;
      syncOfficialListenTime = prefs.getBool('v3.syncOfficialListenTime') ?? true;
      lowEndGpuGuard = prefs.getBool('v3.lowEndGpuGuard') ?? false;
      lyricFontScale = prefs.getDouble('v3.lyricScale') ?? 1.0;
      // 把「胶囊显示歌词」开关同步给原生
      MeluneNativePlayer.instance.setCapsuleLyric(capsuleLyricEnabled);
      // 自建实况窗（状态栏胶囊 + 锁屏卡片的歌词）也按用户选择开/关
      MeluneNativePlayer.instance.setLyricCapsule(liveViewCapsuleEnabled);

      // Hydrate SWR instant-open playlist & "我喜欢" cache from AtomicFileStore (with seamless legacy migration!)
      dynamic decFav = await AtomicFileStore.instance.readJson('cache/favorites.json');
      var migrateFav = false;
      if (decFav == null) {
        final rawFavCache = prefs.getString('v3.cache.favorites.v1');
        if (rawFavCache != null && rawFavCache.isNotEmpty) {
          decFav = jsonDecode(rawFavCache);
          migrateFav = true;
        }
      }
      if (decFav is Map && decFav['songs'] is List) {
        final favList = (decFav['songs'] as List)
            .whereType<Map>()
            .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        if (favList.isNotEmpty) {
          final needsAlbumUpgrade = isLegacyEmptyAlbumDiskPayload(decFav, favList);
          final savedTotal = (decFav['total'] as num?)?.toInt() ?? favList.length;
          final savedReported =
              (decFav['reportedCount'] as num?)?.toInt() ?? savedTotal;
          _playlistTrackCache[favoriteCacheKey] = (
            songs: favList,
            total: savedTotal,
            reportedCount: savedReported,
            totalVer: needsAlbumUpgrade ? -1 : ((decFav['totalVer'] as num?)?.toInt() ?? 0),
            fetchedAtMs: needsAlbumUpgrade ? 1 : ((decFav['ts'] as num?)?.toInt() ?? 0),
          );
          _rebuildFavoriteIndex(favList);
          playlistCacheRevision.value++;
          if (migrateFav) {
            unawaited(_persistPlaylistCache(favoriteCacheKey).then((_) => prefs.remove('v3.cache.favorites.v1')));
          }
        }
      }
      dynamic decPls = await AtomicFileStore.instance.readJson('cache/playlists.json');
      var migratePls = false;
      if (decPls == null) {
        final rawPlCaches = prefs.getString('v3.cache.playlists.v1');
        if (rawPlCaches != null && rawPlCaches.isNotEmpty) {
          decPls = jsonDecode(rawPlCaches);
          migratePls = true;
        }
      }
      if (decPls is Map) {
        decPls.forEach((k, v) {
          if (v is Map && v['songs'] is List) {
            final list = (v['songs'] as List)
                .whereType<Map>()
                .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
                .toList();
            if (list.isNotEmpty) {
              final needsAlbumUpgrade = isLegacyEmptyAlbumDiskPayload(v, list);
              final savedTotal = (v['total'] as num?)?.toInt() ?? list.length;
              final savedReported =
                  (v['reportedCount'] as num?)?.toInt() ?? savedTotal;
              _playlistTrackCache['$k'] = (
                songs: list,
                total: savedTotal,
                reportedCount: savedReported,
                totalVer: needsAlbumUpgrade ? -1 : ((v['totalVer'] as num?)?.toInt() ?? 0),
                fetchedAtMs: needsAlbumUpgrade ? 1 : ((v['ts'] as num?)?.toInt() ?? 0),
              );
            }
          }
        });
        if (migratePls) {
          unawaited(AtomicFileStore.instance.writeJsonAtomic('cache/playlists.json', decPls).then((ok) {
            if (ok) prefs.remove('v3.cache.playlists.v1');
          }));
        }
      }
      final rawDownloads = prefs.getString('v3.completedDownloads');
      if (rawDownloads != null && rawDownloads.isNotEmpty) {
        final dec = jsonDecode(rawDownloads);
        if (dec is List) {
          completedDownloads = dec
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
        }
      }
      screenOrientationLock = prefs.getString('v3.orient') ?? 'auto';
      playMode = PlayMode.fromId(prefs.getString('v3.playMode'));

      final rawPriority = prefs.getStringList('v3.audioPriority');
      if (rawPriority != null && rawPriority.isNotEmpty) {
        audioSourcePriority = rawPriority;
      }
      final rawPinned = prefs.getString('v3.pinnedSources');
      if (rawPinned != null && rawPinned.isNotEmpty) {
        final dec = jsonDecode(rawPinned);
        if (dec is Map) {
          pinnedSongSources = dec.map((k, v) => MapEntry('$k', '$v'));
        }
      }
      final rawSorts = prefs.getString('v3.playlistSorts');
      if (rawSorts != null && rawSorts.isNotEmpty) {
        final dec = jsonDecode(rawSorts);
        if (dec is Map) {
          playlistSortPrefs = dec.map((k, v) => MapEntry('$k', PlaylistSortMode.fromId('$v')));
        }
      }
      final rawDislikes = prefs.getStringList('v3.dailyDislikes');
      if (rawDislikes != null) dailyDislikedKeys = rawDislikes.toSet();

      final rawLocalPls = prefs.getString('v3.localCustomPlaylists');
      if (rawLocalPls != null && rawLocalPls.isNotEmpty) {
        final dec = jsonDecode(rawLocalPls);
        if (dec is List) {
          localCustomPlaylists = dec
              .whereType<Map>()
              .map((m) => LocalCustomPlaylist.fromJson(Map<String, dynamic>.from(m)))
              .toList();
        }
      }

      // Multi-account hydration
      final rawAccList = prefs.getString('v3.accounts');
      if (rawAccList != null && rawAccList.isNotEmpty) {
        final decoded = jsonDecode(rawAccList);
        if (decoded is List) {
          accounts = decoded
              .whereType<Map>()
              .map((m) => AccountProfile.fromJson(Map<String, dynamic>.from(m)))
              .where((a) => a.isLoggedIn)
              .toList();
        }
      }
      final rawAcc = prefs.getString('v3.account');
      if (rawAcc != null && rawAcc.isNotEmpty) {
        final parsed = AccountProfile.fromJson(
          Map<String, dynamic>.from(jsonDecode(rawAcc) as Map),
        );
        if (parsed.isLoggedIn) {
          account = parsed;
          KugouApi.instance.setActiveAccount(parsed);
          if (!accounts.any((a) => a.userid == parsed.userid)) {
            accounts.insert(0, parsed);
          }
        }
      }

      // Listening archive stats (reset hourly map when day changes)
      totalPlayCount = prefs.getInt('v3.stats.playCount') ?? 0;
      totalListenSeconds = prefs.getInt('v3.stats.listenSec') ?? 0;
      final now = DateTime.now();
      final todayKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      _todayStatsDate = prefs.getString('v3.stats.todayDate') ?? todayKey;
      final rawDailySec = prefs.getString('v3.stats.dailySec');
      if (rawDailySec != null) {
        final decoded = jsonDecode(rawDailySec);
        if (decoded is Map) {
          dailyListenSeconds = decoded.map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
        }
      }
      if (_todayStatsDate == todayKey) {
        final rawHourlySec = prefs.getString('v3.stats.hourlySec');
        if (rawHourlySec != null) {
          final decoded = jsonDecode(rawHourlySec);
          if (decoded is Map) {
            todayHourlySeconds = {
              for (final e in decoded.entries)
                if (int.tryParse(e.key.toString()) != null)
                  int.parse(e.key.toString()): (e.value as num).toInt(),
            };
          }
        }
      } else {
        _todayStatsDate = todayKey;
        todayHourlySeconds = {};
      }
      final rawCounts = prefs.getString('v3.stats.songCounts');
      if (rawCounts != null) {
        final decoded = jsonDecode(rawCounts);
        if (decoded is Map) {
          songPlayCounts = decoded.map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
        }
      }
      final rawMeta = await _readStartupBlob(_kBlobSongMeta, 'v3.stats.songMeta', prefs: prefs);
      if (rawMeta is Map) {
        songArchiveMeta = rawMeta.map(
          (k, v) => MapEntry(k.toString(), Song.fromJson(Map<String, dynamic>.from(v as Map))),
        );
      }

      final rawRecent = await _readStartupBlob(_kBlobRecentPlays, 'v3.recentPlays', prefs: prefs);
      if (rawRecent is List) {
        recentPlays = rawRecent
            .whereType<Map>()
            .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }

      final rawSearch = prefs.getStringList('v3.searchHistory');
      if (rawSearch != null) searchHistory = rawSearch;

      // Restore last playback queue, current song & position so MiniPlayer NEVER vanishes on reopen!
      final decoded = await _readStartupBlob(_kBlobQueue, 'v3.playback.queue', prefs: prefs);
      debugPrint('[load] queue blob type=${decoded.runtimeType} n=${decoded is List ? decoded.length : -1}');
      if (decoded is List && decoded.isNotEmpty) {
          final restored = decoded
              .whereType<Map>()
              .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (restored.isNotEmpty) {
            queue = restored;
            final savedIdx = prefs.getInt('v3.playback.index') ?? 0;
            currentIndex = savedIdx.clamp(0, restored.length - 1);
            positionMs = prefs.getInt('v3.playback.posMs') ?? 0;
            positionMsNotifier.value = positionMs;
            final savedDur = prefs.getInt('v3.playback.durMs') ?? 0;
            durationMs = savedDur > 0 ? savedDur : (currentSong!.durationSec * 1000);
            activeQuality = AudioQuality.fromId(prefs.getString('v3.playback.quality'));
            isPlaying = false;
            _needsColdResumeLoad = true;
            final cur = currentSong!;
            final seq = ++_trackSeq;
            unawaited(_refreshPaletteFor(cur.coverUrl));
            unawaited(_loadLyricsFor(cur, seq));
            unawaited(_loadClimaxFor(cur, seq));
            unawaited(_loadCommentCountFor(cur, seq));
            // 冷启这一刻原生还没有音源，锁屏/控制中心会退回「弥音 3.0」兜底文案。
            // 从队列快照恢复出来的这首就是「正在播放」，先把展示信息推过去。
            unawaited(
              MeluneNativePlayer.instance.updateNowPlaying(
                song: cur,
                durationMs: durationMs,
              ),
            );
          }
      }
    } catch (e, st) {
      debugPrint('[load] FAILED $e where=${st.toString().split('\n').take(2).join(' | ')}');
    }
    _sessionHydrated = true;
    // 原生侧的 favoriteState 每个进程都从 false 起，冷启恢复会话后必须把真值推回去，
    // 否则「已收藏」的歌在桌面卡片上会显示空心红心，点一下反而变成取消收藏。
    final favCur = currentSong;
    if (favCur != null) {
      unawaited(
        MeluneNativePlayer.instance.setFavoriteState(isFavorite(favCur)),
      );
    }
    // 桌面卡片在 App 没起时按下的上一首/下一首/红心：原生落了盘，这里补执行一次
    unawaited(_applyPendingCardActions());
    hydrateCovers();
    authHydrated = true;
    prefsHydrated = true;
    notifyListeners();
    final cachedFavs = _playlistTrackCache[favoriteCacheKey]?.songs;
    if (queue.isNotEmpty || (cachedFavs != null && cachedFavs.isNotEmpty)) {
      unawaited(
        MeluneNativePlayer.instance.syncBrowseCatalogs(
          queue: queue.isNotEmpty ? queue : null,
          favorites: cachedFavs,
        ),
      );
    }
  }

  Future<void> _syncLiveServiceSnapshotOnReattach() async {
    final snap = await MeluneNativePlayer.instance.getLivePlaybackSnapshot();
    if (snap == null || snap['active'] != true) return;
    final livePlaying = snap['isPlaying'] == true;
    final livePos = (snap['positionMs'] as num?)?.toInt() ?? 0;
    final liveDur = (snap['durationMs'] as num?)?.toInt() ?? 0;
    final liveHash = (snap['hash'] ?? '').toString().trim();
    final liveTitle = (snap['title'] ?? '').toString().trim();
    final liveArtist = (snap['artist'] ?? '').toString().trim();
    final liveAlbum = (snap['album'] ?? '').toString().trim();
    final liveCover = (snap['coverUrl'] ?? '').toString().trim();
    final liveSongId = (snap['songId'] ?? '').toString().trim();
    final liveIdx = (snap['queueIndex'] as num?)?.toInt() ?? -1;

    if (queue.isEmpty && liveTitle.isNotEmpty) {
      queue = [
        Song(
          id: liveSongId.isNotEmpty ? liveSongId : (liveHash.isNotEmpty ? liveHash : 'live_reattach'),
          hash: liveHash,
          title: liveTitle,
          artist: liveArtist.isNotEmpty ? liveArtist : '未知歌手',
          album: liveAlbum,
          coverUrl: liveCover,
          durationSec: (liveDur / 1000).round(),
        ),
      ];
      currentIndex = 0;
    } else if (liveIdx >= 0 && liveIdx < queue.length) {
      currentIndex = liveIdx;
    }
    if (currentSong != null) {
      _needsColdResumeLoad = false;
      isPlaying = livePlaying;
      if (livePos > 0) {
        positionMs = livePos;
        positionMsNotifier.value = livePos;
      }
      if (liveDur > 0) durationMs = liveDur;
      _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
    }
  }

  /// 把「能立刻起播的直链」交给原生再落一份卡片专用副本。
  ///
  /// 为什么需要它：杀掉 App 后点卡面播放，唯一的快路是原生拿现成地址直接起播
  /// （走 Flutter 冷启要 4~5 秒）。直链带签名、会过期，所以只要地址超过 20 分钟就重新取一次；
  /// 起播/切歌时传入刚解析出来的地址，就不必再取。
  Future<void> refreshCardStream({bool reResolve = false}) async {
    final song = currentSong;
    if (song == null || song.isLocal || song.isLiveStream) return;
    const staleMs = 20 * 60 * 1000;
    final now = DateTime.now().millisecondsSinceEpoch;
    final tooOld = _cardStreamTs <= 0 || now - _cardStreamTs > staleMs;
    // 先落时间戳：取址要 0.5~1 秒，期间 timeUpdate 会一直进来，不先占住就会连发好几次
    _cardStreamTs = now;
    var url = _cardStreamUrl;
    Map<String, String>? headers = _cardStreamHeaders;
    if (reResolve && (tooOld || url.isEmpty)) {
      try {
        final resolved = await _resolvePlayableStream(song, activeQuality);
        if (resolved != null && resolved.url.isNotEmpty) {
          url = resolved.url;
          headers = resolved.headers;
          _cardStreamCacheKey = buildAudioCacheKey(
            song,
            resolved.quality,
            isTrial: resolved.isTrial,
            sourceLabel: resolved.sourceLabel,
          );
          debugPrint('[card-stream] re-resolved ${resolved.sourceLabel}');
        }
      } catch (e) {
        debugPrint('[card-stream] resolve failed $e');
      }
    }
    if (url.isEmpty) return;
    _cardStreamUrl = url;
    _cardStreamHeaders = headers;
    debugPrint('[card-stream] prime ${song.title} reResolve=$reResolve');
    try {
      await MeluneNativePlayer.instance.primeCardStream(<String, Object?>{
        'url': url,
        'headers': headers ?? const <String, String>{},
        'cacheKey': _cardStreamCacheKey ?? '',
        'title': song.title,
        'artist': song.artist,
        'album': song.album,
        'coverUrl': song.coverUrl,
        'durationMs': durationMs,
        'positionMs': positionMs,
        'playing': isPlaying,
        'ts': now,
      });
    } catch (e) {
      debugPrint('[card-stream] prime failed $e');
    }
  }

  /// Persists the current playback session immediately (called on pause, track change, lifecycle pause).
  Future<void> persistPlaybackSessionNow() async {
    // 冷启时还没把上次的会话读回来，queue 必然是空的；这时候写盘/删盘等于把
    // 上次的队列快照抹掉（卡片拉起进程、启动期的 pause 都会走到这里）。
    if (!_sessionHydrated) {
      debugPrint('[persist] skip before hydrate');
      return;
    }
    _lastSessionPersistAtMs = DateTime.now().millisecondsSinceEpoch;
    // 退出/切后台时顺手把直链保鲜一次：用户随后杀 App 点卡面，原生就能直接起播
    unawaited(refreshCardStream(reResolve: true));
    debugPrint('[persist] queue=${queue.length} song=${currentSong?.title} idx=$currentIndex');
    if (queue.isEmpty || currentSong == null) {
      unawaited(AtomicFileStore.instance.deleteFile(_kBlobQueue));
      await _savePref((p) async {
        await p.remove('v3.playback.queue');
        await p.remove('v3.playback.index');
        await p.remove('v3.playback.posMs');
      });
      return;
    }
    final capQueue = queue.length > 200 ? queue.take(200).toList() : queue;
    final safeIdx = currentIndex.clamp(0, capQueue.length - 1);
    // 队列（17KB+）落文件：它不是设置，放 prefs 里会把整份 XML 撑到百 KB
    unawaited(() async {
      final ok = await AtomicFileStore.instance.writeJsonAtomic(
        _kBlobQueue,
        capQueue.map((s) => s.toJson()).toList(),
      );
      String base = '';
      try {
        base = (await AtomicFileStore.instance.getBaseDirectory()).path;
      } catch (_) {}
      debugPrint('[persist] queue written=$ok base=$base');
    }());
    await _savePref((p) async {
      await p.remove('v3.playback.queue');
      await p.setInt('v3.playback.index', safeIdx);
      await p.setInt('v3.playback.posMs', interpolatedPositionMs);
      await p.setInt('v3.playback.durMs', effectiveDurationMs);
      await p.setString('v3.playback.quality', activeQuality.id);
    });
  }

  Future<void> _savePref(Future<void> Function(SharedPreferences p) fn) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefsCache = prefs;
      await fn(prefs);
    } catch (_) {}
  }

  /// 同步读 prefs（冷启快照用）：只依赖 [_loadPersisted] / [_savePref] 缓存下来的实例，
  /// 拿不到就返回 null，绝不在这里 await，避免把首屏拖住。
  static SharedPreferences? _prefsCache;

  String? _prefsGetString(String key) {
    try {
      return _prefsCache?.getString(key);
    } catch (_) {
      return null;
    }
  }

  // ==================== SETTINGS MUTATORS ====================

  void setThemeMode(ThemeMode mode) {
    themeMode = mode;
    MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.themeMode', mode.name));
    notifyListeners();
  }

  void setAccentPreference(AccentPreference pref) {
    accentPreference = pref;
    colorStyle = pref == AccentPreference.monochrome
        ? ColorStyle.monochrome
        : ColorStyle.vivid;
    MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) async {
      await p.setString('v3.accentPref', pref.id);
      await p.setString('v3.colorStyle', colorStyle.name);
    });
    notifyListeners();
  }

  void setDesktopVolume(double volume) {
    desktopVolume = volume.clamp(0.0, 1.0);
    unawaited(MeluneNativePlayer.instance.setVolume(desktopVolume));
    _savePref((p) => p.setDouble('v3.desktopVolume', desktopVolume));
    notifyListeners();
  }

  /// 车载蓝牙接入时的保底音量：默认 10%，避免一上车就被 85% 炸耳朵。
  static const double kCarBluetoothDefaultVolume = 0.10;

  /// 原生 MeluneAudioRoute 推来的路由变化：只在「蓝牙输出刚接管」这一下压音量，
  /// 后续用户自己调多少就多少，等下一次重新连车机才会再压回去。
  void _onAudioRoute(bool isBluetooth, String name) {
    if (!isBluetooth) return;
    if (desktopVolume <= kCarBluetoothDefaultVolume + 0.005) return;
    setDesktopVolume(kCarBluetoothDefaultVolume);
    final label = name.trim().isEmpty ? '车载蓝牙' : name.trim();
    showToast('已连接 $label，音量默认降到 10%，可自行调大');
  }

  void setDynamicAlbumSeed(bool v) {
    setAccentPreference(
      v ? AccentPreference.dynamicAlbum : AccentPreference.appleRed,
    );
  }

  void setColorStyle(ColorStyle style) {
    colorStyle = style;
    MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.colorStyle', style.name));
    notifyListeners();
  }

  void setUltraLiquidGlass(bool v) {
    ultraLiquidGlass = v;
    glassPreset = v ? GlassPreset.crystal : GlassPreset.frosted;
    _savePref((p) async {
      await p.setBool('v3.ultraGlass', v);
      await p.setString('v3.glassPreset', glassPreset.id);
    });
    notifyListeners();
  }

  void setGlassPreset(GlassPreset preset) {
    glassPreset = preset;
    ultraLiquidGlass = preset == GlassPreset.crystal || preset == GlassPreset.liquid;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) async {
      await p.setString('v3.glassPreset', preset.id);
      await p.setBool('v3.ultraGlass', ultraLiquidGlass);
    });
    notifyListeners();
  }

  void setCellularQualityMode(String mode) {
    cellularQualityMode = mode;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.cellularQuality', mode));
    notifyListeners();
  }

  Future<void> setExclusiveAudioMode(bool enabled) async {
    exclusiveAudioMode = enabled;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setBool('v3.exclusiveAudio', enabled));
    notifyListeners();
    final st = await MeluneNativePlayer.instance.setExclusiveAudioMode(enabled);
    exclusiveAudioStatus = st;
    notifyListeners();
  }

  void setTransitionMode(String mode) {
    transitionMode = mode;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    final suggestedDurMs = switch (mode) {
      'off' => 0,
      'gapless' => 1200,
      'fade' => transitionDurationMs > 0 ? transitionDurationMs : 3500,
      'rhythm' => transitionDurationMs > 0 ? transitionDurationMs : 2500,
      _ => transitionDurationMs > 0 ? transitionDurationMs : 2500,
    };
    if (mode != 'off' && transitionDurationMs <= 0) {
      transitionDurationMs = suggestedDurMs;
      _savePref((p) => p.setInt('v3.transitionDurationMs', transitionDurationMs));
    }
    MeluneNativePlayer.instance.setTransitionConfig(
      mode,
      suggestedDurMs,
      beatSync: transitionBeatSync,
      fadeInEnabled: playbackFadeInEnabled,
      fadeInMs: playbackFadeInMs,
    );
    _savePref((p) => p.setString('v3.transitionMode', mode));
    notifyListeners();
  }

  void setOutputGainDb(double gainDb) {
    outputGainDb = gainDb;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    MeluneNativePlayer.instance.setOutputGainDb(gainDb);
    _savePref((p) => p.setDouble('v3.outputGainDb', gainDb));
    notifyListeners();
  }

  void setLevelingPreset(String preset) {
    levelingPreset = preset;
    if (preset == 'off') {
      loudnessLeveling = false;
    } else {
      loudnessLeveling = true;
      targetLufs = preset == 'night' ? -18.0 : -11.0;
    }
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    MeluneNativePlayer.instance.setLoudnessLeveling(loudnessLeveling, targetLufs);
    _savePref((p) async {
      await p.setString('v3.levelingPreset', preset);
      await p.setBool('v3.loudness', loudnessLeveling);
      await p.setDouble('v3.targetLufs', targetLufs);
    });
    notifyListeners();
  }

  void setIgnoreBriefFocusLoss(bool enabled) {
    ignoreBriefFocusLoss = enabled;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    MeluneNativePlayer.instance.setIgnoreBriefAudioFocusLoss(enabled);
    _savePref((p) => p.setBool('v3.ignoreFocusLoss', enabled));
    notifyListeners();
  }

  void setCapsuleLyricEnabled(bool enabled) {
    capsuleLyricEnabled = enabled;
    _savePref((p) => p.setBool('v3.capsuleLyric', enabled));
    MeluneNativePlayer.instance.setCapsuleLyric(enabled);
    notifyListeners();
  }

  /// 自建实况窗歌词卡片：状态栏胶囊与锁屏卡片都由原生逐句写歌词（对齐 2.9）。
  void setLiveViewCapsuleEnabled(bool enabled) {
    liveViewCapsuleEnabled = enabled;
    _savePref((p) => p.setBool('v3.liveViewCapsule', enabled));
    MeluneNativePlayer.instance.setLyricCapsule(enabled);
    notifyListeners();
  }

  /// 进舞台自动隐藏状态栏的开关（外观设置里可关掉）。
  void setHideStatusBarInStage(bool enabled) {
    hideStatusBarInStage = enabled;
    _savePref((p) => p.setBool('v3.hideStageStatusBar', enabled));
    notifyListeners();
  }

  /// Vyrbe 感知取色开关（实验项，关掉即回退到原来的分桶取色）。
  void setVyrbePaletteEnabled(bool enabled) {
    if (vyrbePaletteEnabled == enabled) return;
    vyrbePaletteEnabled = enabled;
    _savePref((p) => p.setBool('v3.vyrbePalette', enabled));
    notifyListeners();
    final cover = currentSong?.coverUrl.trim() ?? '';
    if (cover.isNotEmpty) {
      unawaited(_refreshPaletteFor(cover));
    }
  }

  void setHapticsEnabled(bool enabled) {
    hapticsEnabled = enabled;
    _savePref((p) => p.setBool('v3.haptics', enabled));
    notifyListeners();
  }

  void setKeepScreenOnMode(KeepScreenOnMode mode) {
    keepScreenOnMode = mode;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.keepScreenOn', mode.id));
    notifyListeners();
  }

  void setLyricBlurEnabled(bool enabled) {
    lyricBlurEnabled = enabled;
    lyricBlurStrength = enabled ? 'gentle' : 'off';
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) async {
      await p.setBool('v3.lyricBlur', enabled);
      await p.setString('v3.lyricBlurStrength', lyricBlurStrength);
    });
    notifyListeners();
  }

  void setLyricBlurStrength(String strength) {
    final clean = (strength == 'off' || strength == 'cinema') ? strength : 'gentle';
    lyricBlurStrength = clean;
    lyricBlurEnabled = clean != 'off';
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) async {
      await p.setString('v3.lyricBlurStrength', clean);
      await p.setBool('v3.lyricBlur', lyricBlurEnabled);
    });
    notifyListeners();
  }

  void setDesktopAmbientTint(bool enabled) {
    desktopAmbientTint = enabled;
    _savePref((p) => p.setBool('v3.desktopAmbientTint', enabled));
    notifyListeners();
  }

  void setLandscapeStageStyle(String style) {
    if (!const {
      'split',
      'vinyl',
      'coverFlow',
      'standbyClock',
      'galleryWall',
    }.contains(style)) {
      return;
    }
    landscapeStageStyle = style;
    _savePref((p) => p.setString('v3.landscapeStageStyle', style));
    notifyListeners();
  }

  void setLyricRenderMode(String mode) {
    lyricRenderMode = mode;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.lyricRenderMode', mode));
    notifyListeners();
  }

  void setLyricSourcePref(String src) {
    lyricSourcePref = src;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.lyricSourcePref', src));
    notifyListeners();
    if (currentSong != null) {
      loadingLyrics = true;
      notifyListeners();
      unawaited(_loadLyricsFor(currentSong!, _trackSeq));
    }
  }

  void setLyricFontFamily(String fam) {
    lyricFontFamily = fam;
    _savePref((p) => p.setString('v3.lyricFontFamily', fam));
    notifyListeners();
  }

  void setLyricHighlightColor(String colorKey) {
    lyricHighlightColor = colorKey;
    _savePref((p) => p.setString('v3.lyricHighlightColor', colorKey));
    notifyListeners();
  }

  void setLyricLineSpacing(String spacing) {
    lyricLineSpacing = spacing;
    _savePref((p) => p.setString('v3.lyricLineSpacing', spacing));
    notifyListeners();
  }

  void setLyricAlignment(String align) {
    lyricAlignment = align;
    _savePref((p) => p.setString('v3.lyricAlignment', align));
    notifyListeners();
  }

  void resetLyricStyle() {
    lyricFontFamily = 'system';
    lyricHighlightColor = 'white';
    lyricLineSpacing = 'normal';
    lyricAlignment = 'auto';
    lyricFontScale = 1.0;
    lyricBlurEnabled = true;
    lyricBlurStrength = 'gentle';
    _savePref((p) async {
      await p.setString('v3.lyricFontFamily', 'system');
      await p.setString('v3.lyricHighlightColor', 'white');
      await p.setString('v3.lyricLineSpacing', 'normal');
      await p.setString('v3.lyricAlignment', 'auto');
      await p.setDouble('v3.lyricScale', 1.0);
      await p.setBool('v3.lyricBlur', true);
      await p.setString('v3.lyricBlurStrength', 'gentle');
    });
    showToast('已恢复默认歌词排版样式');
    notifyListeners();
  }

  void setLyricSeekMode(bool enabled) {
    lyricSeekMode = enabled;
    _savePref((p) => p.setBool('v3.lyricSeekMode', enabled));
    notifyListeners();
  }

  void setMiniPlayerShowLyrics(bool enabled) {
    miniPlayerShowLyrics = enabled;
    _savePref((p) => p.setBool('v3.miniPlayerLyrics', enabled));
    notifyListeners();
  }

  void setExternalLyricsOptions({
    bool? lockScreen,
    bool? liveLyricPreferTitleVal,
    bool? bluetoothCar,
  }) {
    if (lockScreen != null) showLockScreenLyrics = lockScreen;
    if (liveLyricPreferTitleVal != null) liveLyricPreferTitle = liveLyricPreferTitleVal;
    if (bluetoothCar != null) bluetoothCarLyrics = bluetoothCar;
    MeluneNativePlayer.instance.setExternalLyricsConfig(
      lockScreen: showLockScreenLyrics,
      liveLyricPreferTitle: liveLyricPreferTitle,
      bluetoothCarLyrics: bluetoothCarLyrics,
    );
    _savePref((p) async {
      await p.setBool('v3.lockScreenLyrics', showLockScreenLyrics);
      await p.setBool('v3.liveLyricTitle', liveLyricPreferTitle);
      await p.setBool('v3.btCarLyrics', bluetoothCarLyrics);
    });
    notifyListeners();
  }

  void setAutoLandscapeNowPlaying(bool enabled) {
    autoLandscapeNowPlaying = enabled;
    _savePref((p) => p.setBool('v3.autoLandscape', enabled));
    notifyListeners();
  }

  void setGravity3dParallax(bool enabled) {
    gravity3dParallax = enabled;
    _savePref((p) => p.setBool('v3.gravity3d', enabled));
    notifyListeners();
  }

  void setPlaybackFadeInEnabled(bool enabled) {
    playbackFadeInEnabled = enabled;
    MeluneNativePlayer.instance.setTransitionConfig(
      transitionMode,
      transitionDurationMs,
      beatSync: transitionBeatSync,
      fadeInEnabled: playbackFadeInEnabled,
      fadeInMs: playbackFadeInMs,
    );
    _savePref((p) => p.setBool('v3.fadeInEnabled', enabled));
    notifyListeners();
  }

  void setPlaybackFadeInMs(int ms) {
    playbackFadeInMs = ms.clamp(200, 3000);
    MeluneNativePlayer.instance.setTransitionConfig(
      transitionMode,
      transitionDurationMs,
      beatSync: transitionBeatSync,
      fadeInEnabled: playbackFadeInEnabled,
      fadeInMs: playbackFadeInMs,
    );
    _savePref((p) => p.setInt('v3.fadeInMs', playbackFadeInMs));
    notifyListeners();
  }

  void setTransitionBeatSync(bool enabled) {
    transitionBeatSync = enabled;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    MeluneNativePlayer.instance.setTransitionConfig(
      transitionMode,
      transitionDurationMs,
      beatSync: transitionBeatSync,
      fadeInEnabled: playbackFadeInEnabled,
      fadeInMs: playbackFadeInMs,
    );
    _savePref((p) => p.setBool('v3.transitionBeatSync', enabled));
    notifyListeners();
  }

  void setTransitionDurationMs(int ms) {
    transitionDurationMs = ms.clamp(0, 6000);
    MeluneNativePlayer.instance.setTransitionConfig(
      transitionMode,
      transitionDurationMs,
      beatSync: transitionBeatSync,
      fadeInEnabled: playbackFadeInEnabled,
      fadeInMs: playbackFadeInMs,
    );
    _savePref((p) => p.setInt('v3.transitionDurationMs', transitionDurationMs));
    notifyListeners();
  }

  void setAutoCheckUpdate(bool enabled) {
    autoCheckUpdate = enabled;
    _savePref((p) => p.setBool('v3.autoCheckUpdate', enabled));
    notifyListeners();
  }

  void setCustomUpdateMirror(String prefix) {
    customUpdateMirror = prefix.trim();
    _savePref((p) => p.setString('v3.customUpdateMirror', customUpdateMirror));
    notifyListeners();
  }

  void setAppLanguage(String lang) {
    appLanguage = lang;
    _savePref((p) => p.setString('v3.appLanguage', lang));
    notifyListeners();
  }

  void setDeviceFormFactor(String mode) {
    deviceFormFactor = mode;
    _savePref((p) => p.setString('v3.deviceFormFactor', mode));
    notifyListeners();
  }

  void setAudioSourcePriority(List<String> order) {
    audioSourcePriority = List<String>.from(order);
    _savePref((p) => p.setStringList('v3.audioPriority', audioSourcePriority));
    notifyListeners();
  }

  void pinSourceForSong(Song song, String sourceId) {
    final key = song.hash.isNotEmpty ? song.hash.toLowerCase() : song.id;
    pinnedSongSources[key] = sourceId;
    _savePref((p) => p.setString('v3.pinnedSources', jsonEncode(pinnedSongSources)));
    notifyListeners();
  }

  // ---- Local Custom Multi-Source Playlists ----
  Future<LocalCustomPlaylist> createLocalCustomPlaylist(String name, {String intro = ''}) async {
    final created = LocalCustomPlaylist(
      id: 'local_pl_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isNotEmpty ? name.trim() : '本地歌单',
      intro: intro.trim(),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    localCustomPlaylists = [created, ...localCustomPlaylists];
    await _persistLocalPlaylists();
    notifyListeners();
    return created;
  }

  Future<int> addTracksToLocalCustomPlaylist(String playlistId, List<Song> tracks) async {
    final idx = localCustomPlaylists.indexWhere((p) => p.id == playlistId);
    if (idx < 0 || tracks.isEmpty) return 0;
    final cur = localCustomPlaylists[idx];
    final seen = cur.songs.map((s) => s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id).toSet();
    final fresh = <Song>[];
    for (final t in tracks) {
      final k = t.hash.isNotEmpty ? t.hash.toLowerCase() : t.id;
      if (seen.add(k)) fresh.add(t);
    }
    if (fresh.isEmpty) return 0;
    final copy = List<LocalCustomPlaylist>.from(localCustomPlaylists);
    copy[idx] = cur.copyWith(songs: [...fresh, ...cur.songs]);
    localCustomPlaylists = copy;
    await _persistLocalPlaylists();
    notifyListeners();
    return fresh.length;
  }

  Future<void> removeTrackFromLocalCustomPlaylist(String playlistId, String songKey) async {
    final idx = localCustomPlaylists.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return;
    final cur = localCustomPlaylists[idx];
    final nextSongs = cur.songs
        .where((s) => s.id != songKey && s.hash.toLowerCase() != songKey.toLowerCase())
        .toList();
    final copy = List<LocalCustomPlaylist>.from(localCustomPlaylists);
    copy[idx] = cur.copyWith(songs: nextSongs);
    localCustomPlaylists = copy;
    await _persistLocalPlaylists();
    notifyListeners();
  }

  Future<void> deleteLocalCustomPlaylist(String playlistId) async {
    localCustomPlaylists = localCustomPlaylists.where((p) => p.id != playlistId).toList();
    await _persistLocalPlaylists();
    showToast('已删除本地歌单');
    notifyListeners();
  }

  Future<void> _persistLocalPlaylists() async {
    await _savePref(
      (p) => p.setString(
        'v3.localCustomPlaylists',
        jsonEncode(localCustomPlaylists.map((e) => e.toJson()).toList()),
      ),
    );
  }

  // ---- Cloud Magic Song Effects & Spatial Convolver Audio ----
  Future<void> applySongEffect(String effectId) async {
    final normalized = switch (effectId.trim().toLowerCase()) {
      'acappella' => 'vocal',
      'instrumental' => 'accompany',
      'ukulele' => 'ancient',
      'suona' => 'surnay',
      '' => 'off',
      final other => other,
    };
    final song = currentSong;
    if (song == null) {
      showToast('请先播放一首歌曲');
      return;
    }
    if (normalized == 'off') {
      activeSongEffectId = 'off';
      await MeluneNativePlayer.instance.restoreOriginalTrackStream();
      showToast('已恢复无损原声');
      notifyListeners();
      return;
    }
    if (song.isLocal || song.hash.isEmpty) {
      showToast('云端魔法单曲音效仅支持在线曲库曲目');
      return;
    }
    // 0ms in-place track flip when switching between vocal (track 1) <-> accompany (track 0)
    // on the already-loaded KuGou dual-track magic_acappella MKV stream!
    final wasAcappellaDual = activeSongEffectId == 'vocal' || activeSongEffectId == 'accompany';
    final nextIsAcappellaDual = normalized == 'vocal' || normalized == 'accompany';
    if (wasAcappellaDual && nextIsAcappellaDual) {
      final trackIdx = normalized == 'vocal' ? 1 : 0;
      final flipped = await MeluneNativePlayer.instance.selectVariantAudioTrack(
        trackIdx,
        variantId: normalized,
      );
      if (flipped) {
        activeSongEffectId = normalized;
        showToast(normalized == 'vocal' ? '已切换至 魔法音效·人声' : '已切换至 魔法音效·伴奏');
        notifyListeners();
        return;
      }
    }
    showToast('正在切换云端魔法音效…');
    final st = await KugouApi.instance.resolveSongEffectUrl(song, normalized);
    if (st == null || st.url.isEmpty) {
      showToast('当前歌曲暂未提供该云端分轨音效');
      return;
    }
    final res = await MeluneNativePlayer.instance.swapTrackVariantStream(
      url: st.url,
      variantId: normalized,
      audioTrackIndex: st.audioTrackIndex,
    );
    if (res.ok) {
      activeSongEffectId = normalized;
      showToast('已切换至 ${st.sourceLabel ?? normalized}');
    } else {
      showToast(res.error.isNotEmpty ? res.error : '切换音效失败');
    }
    notifyListeners();
  }

  Future<void> applySpatialEffect(SpatialEffectItem item) async {
    if (item.irsUrl.isEmpty && !item.isLocal) {
      showToast('该音效缺少脉冲文件地址');
      return;
    }
    showToast('正在加载空间音效「${item.name}」…');
    final res = await MeluneNativePlayer.instance.applySpatialEffect(
      id: item.id,
      name: item.name,
      irsUrl: item.irsUrl,
      wetMix: spatialWetMix,
      source: item.isLocal ? 'local' : 'market',
    );
    if (res.ok) {
      activeSpatialEffectId = item.id;
      activeSpatialEffectName = item.name;
      // 记住这一条，冷启动时自动装回去（否则杀掉后台再进 App 就得重新选一次）
      _saveSpatialChoice(item);
      showToast('已开启空间音效：${item.name}');
    } else {
      showToast(res.error.isNotEmpty ? res.error : '空间音效加载失败');
    }
    notifyListeners();
  }

  Future<void> clearSpatialEffect() async {
    await MeluneNativePlayer.instance.clearSpatialEffect();
    activeSpatialEffectId = '';
    activeSpatialEffectName = '';
    _savePref((p) async {
      await p.remove('v3.spatial.effect');
    });
    showToast('已关闭空间音效');
    notifyListeners();
  }

  void _saveSpatialChoice(SpatialEffectItem item) {
    _savePref((p) async {
      await p.setString(
        'v3.spatial.effect',
        jsonEncode(<String, dynamic>{
          'id': item.id,
          'name': item.name,
          'irsUrl': item.irsUrl,
          'local': item.isLocal,
        }),
      );
    });
  }

  /// 冷启动把上次选的空间音效自动装回原生内核：先装效果再起播，
  /// 这样「无成品就预热头段」用的就是带空间音效的签名，缓存也能接上。
  Future<void> _restoreSpatialChoice() async {
    String raw = '';
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString('v3.spatial.effect') ?? '';
    } catch (_) {
      return;
    }
    if (raw.isEmpty) {
      return;
    }
    Map<String, dynamic> map;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      map = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }
    final id = (map['id'] ?? '').toString();
    if (id.isEmpty) {
      return;
    }
    final name = (map['name'] ?? '').toString();
    final irsUrl = (map['irsUrl'] ?? '').toString();
    final isLocal = map['local'] == true;
    final res = await MeluneNativePlayer.instance.applySpatialEffect(
      id: id,
      name: name,
      irsUrl: irsUrl,
      wetMix: spatialWetMix,
      source: isLocal ? 'local' : 'market',
    );
    activeSpatialEffectId = id;
    activeSpatialEffectName = name;
    if (!res.ok) {
      // 脉冲文件临时拿不到（比如内核还没就绪）：静默回干声，但保留记录，
      // 下次启动再试，别在启动时弹错也别吞掉用户的选择。
      activeSpatialEffectId = '';
      activeSpatialEffectName = '';
    }
    notifyListeners();
  }

  Future<void> setSpatialWetMix(double mix) async {
    spatialWetMix = mix.clamp(0.0, 1.0);
    await MeluneNativePlayer.instance.setSpatialWetMix(spatialWetMix);
    _savePref((p) => p.setDouble('v3.spatialWetMix', spatialWetMix));
    notifyListeners();
  }

  // ---- Song Download to Device (Music/MELUNE with ID3/FLAC cover & lyrics) ----
  Future<void> downloadSongToDevice(Song song) async {
    if (song.isLocal) {
      showToast('该歌曲已在本地设备中');
      return;
    }
    showToast('正在解析下载链路：${song.title}…');
    ResolvedPlayStream? st;
    if (song.isCloud) {
      st = await KugouApi.instance.getCloudSongUrl(song);
    }
    // 洛雪音源被排到第一位时先问它
    if (st == null &&
        audioSourcePriority.isNotEmpty &&
        audioSourcePriority.first == 'lx') {
      try {
        st = await LxSourceManager.instance.resolve(
          song,
          quality: preferredQuality.apiValue,
        );
      } catch (e) {
        debugPrint('[LX] download priority resolve failed: $e');
      }
    }
    st ??= await KugouApi.instance.resolveSongStream(song, preferredQuality);
    st ??= await pluginHub.resolveAudioFromPlugins(song, preferredQuality);
    // 酷狗直链与插件源都拿不到时，交给已启用的洛雪（.js）音源
    if (st == null) {
      try {
        st = await LxSourceManager.instance.resolve(
          song,
          quality: preferredQuality.apiValue,
        );
      } catch (e) {
        debugPrint('[LX] download resolve failed: $e');
      }
    }
    if (st == null || st.url.isEmpty) {
      showToast('未获取到可下载的音频链接');
      return;
    }
    // 歌词也走多源链（含洛雪兜底），本地保存时写进文件标签
    final parsedLyrics = await MultiLyricService.instance.fetchForSong(
      song,
      preferredSource: lyricSourcePref,
      pluginProvider: pluginHub.provideLyricsFromPlugins,
      pluginFilter: pluginHub.filterLyricsWithPlugins,
    );
    final lrcText = parsedLyrics.lines.map((l) {
      final m = (l.startMs ~/ 60000).toString().padLeft(2, '0');
      final s = ((l.startMs % 60000) ~/ 1000).toString().padLeft(2, '0');
      final cs = ((l.startMs % 1000) ~/ 10).toString().padLeft(2, '0');
      return '[$m:$s.$cs]${l.text}';
    }).join('\n');
    final ext = st.quality == AudioQuality.flac || st.quality == AudioQuality.hiRes ? 'flac' : 'mp3';
    final res = await MeluneNativeSystem.instance.downloadAudioFile({
      'taskId': 'dl_${DateTime.now().millisecondsSinceEpoch}',
      'url': st.url,
      if (st.headers != null) 'headers': st.headers,
      'title': song.title,
      'artist': song.artist,
      'album': song.album,
      'ext': ext,
      'coverUrl': song.hdCoverUrl,
      if (lrcText.isNotEmpty) 'lyrics': lrcText,
      'embedTags': true,
    });
    if (res['ok'] == true) {
      showToast('已下载至 Music/MELUNE：${song.title}.$ext');
    } else {
      showToast('下载失败：${res['error'] ?? '未知错误'}');
    }
  }

  // ---- Local Token-Free JSON Backup & Restore ----
  String exportLocalBackupJson() => jsonEncode({
    'format': 'melune-backup/v1',
    'exportedAt': DateTime.now().toIso8601String(),
    'settings': {
      'themeMode': themeMode.name,
      'accentPreference': accentPreference.id,
      'glassPreset': glassPreset.id,
      'preferredQuality': preferredQuality.id,
      'eqPresetId': eqPresetId,
      'eqBands': eqBands,
      'lyricFontFamily': lyricFontFamily,
      'lyricHighlightColor': lyricHighlightColor,
      'lyricLineSpacing': lyricLineSpacing,
      'lyricAlignment': lyricAlignment,
      'miniPlayerShowLyrics': miniPlayerShowLyrics,
    },
    'stats': {
      'totalPlayCount': totalPlayCount,
      'totalListenSeconds': totalListenSeconds,
      'dailyListenSeconds': dailyListenSeconds,
      'songPlayCounts': songPlayCounts,
    },
    'localCustomPlaylists': localCustomPlaylists.map((p) => p.toJson()).toList(),
    'searchHistory': searchHistory,
  });

  Future<bool> importLocalBackupJson(String raw) async {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final s = decoded['settings'];
      if (s is Map) {
        if (s['themeMode'] == 'light') setThemeMode(ThemeMode.light);
        if (s['themeMode'] == 'dark') setThemeMode(ThemeMode.dark);
        if (s['themeMode'] == 'system') setThemeMode(ThemeMode.system);
        if (s['accentPreference'] != null) {
          setAccentPreference(AccentPreference.fromId(s['accentPreference'].toString()));
        }
        if (s['glassPreset'] != null) {
          setGlassPreset(GlassPreset.fromId(s['glassPreset'].toString()));
        }
      }
      final pls = decoded['localCustomPlaylists'];
      if (pls is List) {
        localCustomPlaylists = pls
            .whereType<Map>()
            .map((m) => LocalCustomPlaylist.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        await _persistLocalPlaylists();
      }
      showToast('本地备份已成功恢复');
      notifyListeners();
      return true;
    } catch (_) {
      showToast('备份文件格式无效');
      return false;
    }
  }

  Future<void> setAudioCacheMaxMb(int mb) async {
    audioCacheMaxMb = mb;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    await MeluneNativePlayer.instance.setAudioCacheMaxMb(mb);
    _savePref((p) => p.setInt('v3.audioCacheMaxMb', mb));
    notifyListeners();
  }

  /// Resolves ordered Home Quick Hub & Extension card IDs (Issue #149).
  List<String> resolvedHomeShortcutIds(List<String> allAvailableIds) {
    final seen = <String>{};
    final out = <String>[];
    for (final id in homeShortcutOrder) {
      if (allAvailableIds.contains(id) && seen.add(id)) {
        out.add(id);
      }
    }
    for (final id in allAvailableIds) {
      if (seen.add(id)) out.add(id);
    }
    return out;
  }

  void moveHomeShortcut(String id, int delta, List<String> allAvailableIds) {
    final ordered = resolvedHomeShortcutIds(allAvailableIds);
    final idx = ordered.indexOf(id);
    if (idx < 0) return;
    final nextIdx = (idx + delta).clamp(0, ordered.length - 1);
    if (nextIdx == idx) return;
    final item = ordered.removeAt(idx);
    ordered.insert(nextIdx, item);
    homeShortcutOrder = ordered;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setStringList('v3.homeShortcutOrder', ordered));
    notifyListeners();
  }

  /// Drag-and-drop reorder support for Home Quick Hub & Extension cards (#139 / #149).
  void reorderHomeShortcut(
    int oldIndex,
    int newIndex,
    List<String> allAvailableIds,
  ) {
    final ordered = resolvedHomeShortcutIds(allAvailableIds);
    if (oldIndex < 0 || oldIndex >= ordered.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    target = target.clamp(0, ordered.length - 1);
    if (target == oldIndex) return;
    final item = ordered.removeAt(oldIndex);
    ordered.insert(target, item);
    homeShortcutOrder = ordered;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setStringList('v3.homeShortcutOrder', ordered));
    notifyListeners();
  }

  void toggleHomeShortcutVisible(String id) {
    final next = Set<String>.from(hiddenHomeShortcuts);
    if (!next.add(id)) {
      next.remove(id);
    }
    hiddenHomeShortcuts = next;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setStringList('v3.homeShortcutHidden', next.toList()));
    notifyListeners();
  }

  void setHomeShortcutsLayout(String mode) {
    final normalized = mode == 'grid' ? 'grid' : 'horizontal';
    if (homeShortcutsLayout == normalized) return;
    homeShortcutsLayout = normalized;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.homeShortcutsLayout', normalized));
    notifyListeners();
  }

  void resetHomeShortcuts() {
    homeShortcutOrder = const [
      'builtin:connect',
      'builtin:audio_fx',
      'builtin:lyric_workshop',
      'builtin:replay',
    ];
    hiddenHomeShortcuts = <String>{};
    homeShortcutsLayout = 'horizontal';
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) async {
      await p.remove('v3.homeShortcutOrder');
      await p.remove('v3.homeShortcutHidden');
      await p.remove('v3.homeShortcutsLayout');
    });
    notifyListeners();
  }

  void setUpdateChannel(String ch) {
    updateChannel = ch;
    _savePref((p) => p.setString('v3.updateChannel', ch));
    notifyListeners();
  }

  void setUpdateMirrorMode(String m) {
    updateMirrorMode = m;
    _savePref((p) => p.setString('v3.updateMirrorMode', m));
    notifyListeners();
  }

  Future<void> updateDesktopLyrics({
    bool? enabled,
    bool? dualLine,
    String? style,
    String? size,
    String? color,
  }) async {
    if (enabled != null) desktopLyricsEnabled = enabled;
    if (dualLine != null) desktopLyricsDualLine = dualLine;
    if (style != null) desktopLyricsStyle = style;
    if (size != null) desktopLyricsSize = size;
    if (color != null) desktopLyricsColor = color;
    notifyListeners();
    final res = await MeluneNativeSystem.instance.setDesktopLyricsConfig(
      enabled: desktopLyricsEnabled,
      dualLine: desktopLyricsDualLine,
      style: desktopLyricsStyle,
      fontSize: desktopLyricsSize,
      colorPreset: desktopLyricsColor,
      showInForeground: false,
    );
    if (enabled == true && !res.hasPermission) {
      showToast('请开启悬浮窗权限以显示桌面歌词');
      await MeluneNativeSystem.instance.openOverlayPermissionSettings();
    } else if (enabled == true) {
      await MeluneNativeSystem.instance.previewDesktopLyrics(3500);
    }
  }

  void setPlaybackSpeed(double speed) {
    playbackSpeed = speed.clamp(0.5, 2.0);
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    MeluneNativePlayer.instance.setSpeed(playbackSpeed);
    _savePref((p) => p.setDouble('v3.playbackSpeed', playbackSpeed));
    showToast('播放倍速 ${playbackSpeed == 1.0 ? '原速 1.0×' : '$playbackSpeed×'}');
    notifyListeners();
  }

  void setSleepTimer(String mode) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepTimerMode = mode;
    sleepTimerEndsAt = null;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    if (mode == 'off') {
      showToast('已关闭睡眠定时');
    } else if (mode == 'track') {
      showToast('将在当前曲目播完后暂停');
    } else {
      final mins = int.tryParse(mode) ?? 30;
      sleepTimerEndsAt = DateTime.now().add(Duration(minutes: mins));
      _sleepTimer = Timer(Duration(minutes: mins), () {
        sleepTimerMode = 'off';
        sleepTimerEndsAt = null;
        if (isPlaying) unawaited(togglePlay());
        showToast('睡眠定时已到，已自动暂停播放');
        notifyListeners();
      });
      showToast('将于 $mins 分钟后自动暂停');
    }
    notifyListeners();
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= queue.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= queue.length || oldIndex == newIndex) return;
    final next = List<Song>.from(queue);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    if (currentIndex == oldIndex) {
      currentIndex = newIndex;
    } else if (oldIndex < currentIndex && newIndex >= currentIndex) {
      currentIndex -= 1;
    } else if (oldIndex > currentIndex && newIndex <= currentIndex) {
      currentIndex += 1;
    }
    queue = next;
    if (hapticsEnabled) MeluneNativeSystem.instance.haptic('selection');
    notifyListeners();
  }

  Future<bool> addSongToUserPlaylist(PlaylistSummary pl, Song song) async {
    if (pl.listId == null) return false;
    final ok = await KugouApi.instance.addSongToPlaylist(pl.listId!, song);
    showToast(ok ? '已加入歌单「${pl.name}」' : '加入歌单失败');
    if (ok) unawaited(refreshHomeData());
    return ok;
  }

  void setPreferredQuality(AudioQuality q) {
    preferredQuality = q;
    MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setString('v3.quality', q.id));
    notifyListeners();
    if (currentSong != null) {
      unawaited(_reloadCurrentTrackAtQuality(q));
    }
  }

  void applyEqPreset(EqPresetDef preset) {
    eqPresetId = preset.id;
    eqBands = List<double>.from(preset.bands);
    MeluneNativeSystem.instance.haptic('selection');
    MeluneNativePlayer.instance.setEqPreset(preset.id);
    MeluneNativePlayer.instance.setEqBands(eqBands);
    _savePref((p) async {
      await p.setString('v3.eqPreset', preset.id);
      await p.setString('v3.eqBands', jsonEncode(eqBands));
    });
    notifyListeners();
  }

  void applyCustomEqBands(List<double> bands, {String? presetId}) {
    if (bands.length != 10) return;
    eqPresetId = (presetId != null && presetId.trim().isNotEmpty) ? presetId.trim() : 'custom';
    eqBands = bands.map((v) => v.clamp(-12.0, 12.0)).toList();
    MeluneNativeSystem.instance.haptic('selection');
    MeluneNativePlayer.instance.setEqPreset(eqPresetId);
    MeluneNativePlayer.instance.setEqBands(eqBands);
    _savePref((p) async {
      await p.setString('v3.eqPreset', eqPresetId);
      await p.setString('v3.eqBands', jsonEncode(eqBands));
    });
    notifyListeners();
  }

  void updateEqBand(int idx, double db) {
    if (idx < 0 || idx >= eqBands.length) return;
    eqPresetId = 'custom';
    eqBands = List<double>.from(eqBands)..[idx] = db.clamp(-12.0, 12.0);
    MeluneNativePlayer.instance.setEqBands(eqBands);
    _savePref((p) async {
      await p.setString('v3.eqPreset', 'custom');
      await p.setString('v3.eqBands', jsonEncode(eqBands));
    });
    notifyListeners();
  }

  void setLoudnessLeveling(bool enabled, [double? lufs]) {
    loudnessLeveling = enabled;
    if (lufs != null) targetLufs = lufs;
    MeluneNativePlayer.instance.setLoudnessLeveling(loudnessLeveling, targetLufs);
    _savePref((p) async {
      await p.setBool('v3.loudness', loudnessLeveling);
      await p.setDouble('v3.targetLufs', targetLufs);
    });
    notifyListeners();
  }

  void toggleTranslation() {
    showTranslation = !showTranslation;
    MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setBool('v3.showTrans', showTranslation));
    notifyListeners();
  }

  void toggleRomanization() {
    showRomanization = !showRomanization;
    MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setBool('v3.showRoma', showRomanization));
    notifyListeners();
  }

  void toggleHideCredits() {
    setAmllLyricPurify(!hideCreditsLines);
  }

  void toggleCoverLyricsPreview() {
    showCoverLyricsPreview = !showCoverLyricsPreview;
    _savePref((p) => p.setBool('v3.coverLrcPreview', showCoverLyricsPreview));
    notifyListeners();
  }

  void setLyricFontScale(double scale) {
    lyricFontScale = scale;
    MeluneNativeSystem.instance.haptic('selection');
    _savePref((p) => p.setDouble('v3.lyricScale', scale));
    notifyListeners();
  }

  void adjustLyricOffset(int deltaMs) {
    final s = currentSong;
    if (s == null) return;
    final key = s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id;
    final next = deltaMs == 0 ? 0 : ((_lyricOffsetsMs[key] ?? 0) + deltaMs).clamp(-10000, 10000);
    _lyricOffsetsMs[key] = next;
    MeluneNativeSystem.instance.haptic('selection');
    notifyListeners();
  }

  void setScreenOrientationLock(String mode) {
    screenOrientationLock = mode;
    MeluneNativeSystem.instance.haptic('selection');
    MeluneNativeSystem.instance.setScreenOrientation(mode);
    _savePref((p) => p.setString('v3.orient', mode));
    notifyListeners();
  }

  // ==================== MULTI-ACCOUNT & LIBRARY ====================

  Future<void> _persistAccounts() async {
    await _savePref((p) async {
      if (account != null) {
        await p.setString('v3.account', jsonEncode(account!.toJson()));
      } else {
        await p.remove('v3.account');
      }
      await p.setString(
        'v3.accounts',
        jsonEncode(accounts.map((a) => a.toJson()).toList()),
      );
    });
  }

  Future<void> commitLogin(AccountProfile rawProfile) async {
    KugouApi.instance.setActiveAccount(rawProfile);
    account = rawProfile;
    accounts.removeWhere((a) => a.userid == rawProfile.userid);
    accounts.insert(0, rawProfile);
    notifyListeners();
    final enriched = await KugouApi.instance.enrichAccountProfile(rawProfile);
    if (enriched != null) {
      account = enriched;
      KugouApi.instance.setActiveAccount(enriched);
      accounts.removeWhere((a) => a.userid == enriched.userid);
      accounts.insert(0, enriched);
    }
    await _persistAccounts();
    unawaited(MeluneConnectService.instance.syncAccountSecret(account?.userid));
    showToast('欢迎回来，${account!.nickname}');
    notifyListeners();
    await refreshHomeData();
  }

  Future<void> switchAccount(AccountProfile target) async {
    if (account?.userid == target.userid) return;
    MeluneNativeSystem.instance.haptic('selection');
    account = target;
    KugouApi.instance.setActiveAccount(target);
    await _persistAccounts();
    unawaited(MeluneConnectService.instance.syncAccountSecret(target.userid));
    showToast('已切换账号：${target.nickname}');
    notifyListeners();
    await refreshHomeData();
  }

  Future<void> removeAccount(String userid) async {
    accounts.removeWhere((a) => a.userid == userid);
    if (account?.userid == userid) {
      if (accounts.isNotEmpty) {
        await switchAccount(accounts.first);
        return;
      }
      await logout();
      return;
    }
    await _persistAccounts();
    notifyListeners();
  }

  Future<void> logout() async {
    if (account != null) {
      accounts.removeWhere((a) => a.userid == account!.userid);
    }
    account = accounts.isNotEmpty ? accounts.first : null;
    KugouApi.instance.setActiveAccount(account);
    if (account == null) {
      dailySongs = const [];
      userPlaylists = const [];
      cloudSongs = const [];
      followedArtists = const [];
      favoriteHashes = <String>{};
      favoriteFileIds = <String, int>{};
      favoriteListId = null;
    }
    await _persistAccounts();
    unawaited(MeluneConnectService.instance.syncAccountSecret(account?.userid));
    showToast(account == null ? '已退出酷狗账号' : '已切换至 ${account!.nickname}');
    notifyListeners();
    if (account != null) await refreshHomeData();
  }

  Future<void> refreshHomeData() async {
    loadingHome = true;
    notifyListeners();
    try {
      await KugouApi.instance.ensureDeviceIdentity();
      unawaited(_restoreHomeSnapshotIfEmpty());
      final futures = <Future<void>>[
        KugouApi.instance.getRankList().then((v) {
          if (v.isNotEmpty) rankCharts = v;
        }).catchError((_) {}),
        KugouApi.instance.getNewSongs().then((v) {
          if (v.isNotEmpty) {
            newSongs = v;
            hydrateCovers();
          }
        }).catchError((_) {}),
        KugouApi.instance.getFmStations().then((v) {
          if (v.isNotEmpty) fmStations = v;
        }).catchError((_) {}),
      ];
      if (isLoggedIn) {
        futures.add(
          KugouApi.instance.enrichAccountProfile(account!).then((enriched) async {
            if (enriched != null) {
              account = enriched;
              KugouApi.instance.setActiveAccount(enriched);
              accounts.removeWhere((a) => a.userid == enriched.userid);
              accounts.insert(0, enriched);
              await _persistAccounts();
            }
          }).catchError((_) {}),
        );
        futures.add(
          KugouApi.instance.getEverydayRecommend().then((v) {
            if (v.isNotEmpty) {
              dailySongs = v;
              hydrateCovers();
            }
          }).catchError((_) {}),
        );
        futures.add(
          KugouApi.instance.getFollowArtistsNewSongs().then((v) {
            if (v.isNotEmpty) {
              followNewSongs = v;
              hydrateCovers();
            }
          }).catchError((_) {}),
        );
        futures.add(
          KugouApi.instance.getUserPlaylists().then((pls) async {
            userPlaylists = pls;
            hydratePlaylistCovers();
            final fav = pls.where((p) => p.isFavorite).firstOrNull;
            if (fav != null) {
              favoriteListId = fav.listId;
              // Skip full re-sync on home refresh ONLY if SWR cache is fresh AND complete!
              if (!isPlaylistCacheFresh(
                favoriteCacheKey,
                expectedCount: fav.songCount,
                expectedTotalVer: fav.totalVer,
              )) {
                final allFav = await KugouApi.instance.fetchAllPlaylistTracks(
                  globalCollectionId: fav.globalCollectionId,
                  listId: fav.listId,
                  isOwner: true,
                  expectedCount: fav.songCount,
                );
                if (allFav.songs.isNotEmpty) {
                  _rebuildFavoriteIndex(allFav.songs);
                  rememberPlaylistCoverFromSongs(fav, allFav.songs);
                  cachePlaylistTracks(
                    favoriteCacheKey,
                    allFav.songs,
                    total: math.max(allFav.total, fav.songCount),
                    reportedCount: fav.songCount > 0 ? fav.songCount : allFav.total,
                    totalVer: fav.totalVer,
                  );
                }
              }
            }
          }).catchError((_) {}),
        );
        futures.add(
          KugouApi.instance.getFollowedArtists().then((v) {
            if (v.isNotEmpty) followedArtists = v;
          }).catchError((_) {}),
        );
      }
      await Future.wait(futures);
    } finally {
      loadingHome = false;
      _saveHomeSnapshot();
      notifyListeners();
    }
  }

  // ==================== 冷启快照（首页/发现/资料库首屏直出） ====================
  // 冷启时首页四个分区、发现页榜单、资料库云端歌单都要等网络；网慢（或风控）时首屏
  // 就是空骨架，看起来像「没同步」。这里把上一次成功拿到的数据落盘，冷启先在
  // _loadPersisted() 里读回来顶着，网络回来后再用真实数据覆盖。
  static const String _kHomeSnapshot = 'v3.homeSnapshot';

  // ==================== 启动期大块数据（落文件，不进 prefs） ====================
  // 鸿蒙的 shared_preferences 是「一整份 XML」：112KB 里有 ~100KB 就是首页快照、
  // 最近播放、播放队列、听歌档案元数据这四坨。冷启要整份解析，等于为了让首屏显示
  // 快照，先付一遍全部数据的解析成本；而且此后每次存设置都要把 100KB 原样重写一遍。
  // 这里把它们挪到 AtomicFileStore（原子写 + .bak 兜底），prefs 只剩几十个小键。
  static const String _kBlobDir = 'cache/startup';
  static const String _kBlobHomeSnapshot = '$_kBlobDir/home_snapshot.json';
  static const String _kBlobRecentPlays = '$_kBlobDir/recent_plays.json';
  static const String _kBlobQueue = '$_kBlobDir/playback_queue.json';
  static const String _kBlobSongMeta = '$_kBlobDir/song_archive_meta.json';

  /// 读启动期大块数据：先读文件；文件没有（老版本升上来的第一次）才回落到老 prefs 键，
  /// 读回来后顺手写成文件并删掉 prefs 键，完成一次性迁移。
  Future<dynamic> _readStartupBlob(
    String fileKey,
    String legacyPrefsKey, {
    SharedPreferences? prefs,
  }) async {
    // 卡片把进程拉起的冷启里，文件可能瞬时读不到（目录/权限还没就绪）。
    // 以前异常被 catch 吞掉，整份会话就静默变成「空的」，桌面补执行也就找不到歌。
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final dec = await AtomicFileStore.instance.readJson(fileKey);
        if (dec != null) {
          if (attempt > 0) {
            debugPrint('[load] blob recovered $fileKey attempt=$attempt');
          }
          return dec;
        }
        if (attempt == 0) debugPrint('[load] blob missing $fileKey');
        break;
      } catch (e, st) {
        debugPrint('[load] blob error $fileKey attempt=$attempt err=$e');
        if (attempt == 2) {
          debugPrint('[load] blob error where=${st.toString().split('\n').take(2).join(' | ')}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    final p = prefs ?? _prefsCache;
    final raw = p?.getString(legacyPrefsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final dec = jsonDecode(raw);
      unawaited(
        AtomicFileStore.instance.writeJsonAtomic(fileKey, dec).then((ok) async {
          if (ok) await p?.remove(legacyPrefsKey);
        }),
      );
      return dec;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _playlistToJson(PlaylistSummary p) => {
    'id': p.id,
    'name': p.name,
    'gid': p.globalCollectionId,
    'listId': p.listId,
    'cover': p.coverUrl,
    'count': p.songCount,
    'creator': p.creator,
    'intro': p.intro,
    'fav': p.isFavorite,
    'collected': p.isCollected,
    'private': p.isPrivate,
    'local': p.isLocalCustom,
    'createGid': p.createGid,
    'ver': p.totalVer,
  };

  PlaylistSummary _playlistFromJson(Map<String, dynamic> j) => PlaylistSummary(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    globalCollectionId: (j['gid'] ?? '').toString(),
    listId: j['listId'] is int ? j['listId'] as int : null,
    coverUrl: (j['cover'] ?? '').toString(),
    songCount: (j['count'] as num?)?.toInt() ?? 0,
    creator: (j['creator'] ?? '').toString(),
    intro: (j['intro'] ?? '').toString(),
    isFavorite: j['fav'] == true,
    isCollected: j['collected'] == true,
    isPrivate: j['private'] == true,
    isLocalCustom: j['local'] == true,
    createGid: (j['createGid'] ?? '').toString(),
    totalVer: (j['ver'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> _chartToJson(RankChartSummary c) => {
    'rankId': c.rankId,
    'name': c.name,
    'intro': c.intro,
    'freq': c.updateFrequency,
    'cover': c.coverUrl,
    'zone': c.zone,
    'preview': c.previewSongs,
    'platform': c.platform,
  };

  RankChartSummary _chartFromJson(Map<String, dynamic> j) => RankChartSummary(
    rankId: (j['rankId'] as num?)?.toInt() ?? 0,
    name: (j['name'] ?? '').toString(),
    intro: (j['intro'] ?? '').toString(),
    updateFrequency: (j['freq'] ?? '').toString(),
    coverUrl: (j['cover'] ?? '').toString(),
    zone: (j['zone'] ?? '热门榜').toString(),
    previewSongs:
        (j['preview'] as List?)?.map((e) => e.toString()).toList() ?? const [],
    platform: (j['platform'] ?? 'kugou').toString(),
  );

  List<Song> _songsFromJsonList(Object? raw) {
    if (raw is! List) return const [];
    final out = <Song>[];
    for (final e in raw) {
      if (e is Map) {
        try {
          out.add(Song.fromJson(Map<String, dynamic>.from(e)));
        } catch (_) {}
      }
    }
    return out;
  }

  void _saveHomeSnapshot() {
    try {
      final data = {
        'ts': DateTime.now().millisecondsSinceEpoch,
        'uid': account?.userid ?? '',
        'newSongs': newSongs.take(60).map((s) => s.toJson()).toList(),
        'daily': dailySongs.take(60).map((s) => s.toJson()).toList(),
        'followNew': followNewSongs.take(40).map((s) => s.toJson()).toList(),
        'playlists': userPlaylists.map(_playlistToJson).toList(),
        'charts': rankCharts.map(_chartToJson).toList(),
      };
      unawaited(AtomicFileStore.instance.writeJsonAtomic(_kBlobHomeSnapshot, data));
      // 老版本那份 56KB 的快照键只清一次，之后不再碰 prefs
      if (!_legacySnapshotPurged) {
        _legacySnapshotPurged = true;
        _savePref((p) => p.remove(_kHomeSnapshot));
      }
    } catch (e) {
      debugPrint('[melune] save home snapshot failed: $e');
    }
  }

  bool _legacySnapshotPurged = false;

  /// 冷启读回快照。快照是别的账号的就丢掉；网络数据已经回来（非空）就不覆盖。
  ///
  /// 快照已经从 prefs 挪到文件（56KB），所以这一步是异步的；[preloaded] 是
  /// `initialize()` 里和 prefs 解析并行踢起来的读文件 Future，直接 await 它就行。
  Future<void> _restoreHomeSnapshotIfEmpty([Future<dynamic>? preloaded]) async {
    if (_homeSnapshotRestored) return;
    _homeSnapshotRestored = true;
    try {
      dynamic data = preloaded != null
          ? await preloaded
          : await _readStartupBlob(_kBlobHomeSnapshot, _kHomeSnapshot);
      if (data == null) {
        // 并行预读发生在 prefs 就绪之前，拿不到老键；这里补一次迁移读
        data = await _readStartupBlob(_kBlobHomeSnapshot, _kHomeSnapshot);
      }
      if (data is! Map) return;
      final uid = (data['uid'] ?? '').toString();
      if (uid != (account?.userid ?? '')) {
        // 换过账号：旧快照里的歌单/每日推荐会串号，直接丢弃。
        return;
      }
      if (newSongs.isEmpty) newSongs = _songsFromJsonList(data['newSongs']);
      if (dailySongs.isEmpty) dailySongs = _songsFromJsonList(data['daily']);
      if (followNewSongs.isEmpty) {
        followNewSongs = _songsFromJsonList(data['followNew']);
      }
      if (userPlaylists.isEmpty && data['playlists'] is List) {
        final pls = <PlaylistSummary>[];
        for (final e in data['playlists'] as List) {
          if (e is Map) {
            try {
              pls.add(_playlistFromJson(Map<String, dynamic>.from(e)));
            } catch (_) {}
          }
        }
        if (pls.isNotEmpty) {
          userPlaylists = pls;
          final fav = pls.where((p) => p.isFavorite).firstOrNull;
          if (fav != null) favoriteListId = fav.listId;
        }
      }
      if (rankCharts.isEmpty && data['charts'] is List) {
        final cs = <RankChartSummary>[];
        for (final e in data['charts'] as List) {
          if (e is Map) {
            try {
              cs.add(_chartFromJson(Map<String, dynamic>.from(e)));
            } catch (_) {}
          }
        }
        if (cs.isNotEmpty) rankCharts = cs;
      }
      debugPrint(
        '[melune] home snapshot restored: new=${newSongs.length} '
        'daily=${dailySongs.length} playlists=${userPlaylists.length} '
        'charts=${rankCharts.length}',
      );
    } catch (e) {
      debugPrint('[melune] restore home snapshot failed: $e');
    }
  }

  bool _homeSnapshotRestored = false;

  /// 页面自己拿到新数据（例如榜单子页拿全了各平台榜单）后可以主动刷一次快照，
  /// 下次冷启首屏就是这一份。
  void cacheHomeSnapshot() => _saveHomeSnapshot();

  // ==================== 歌单卡封面（首曲封面） ====================
  /// 酷狗列表接口给默认歌单（我喜欢 / 默认收藏）的 pic 其实就是账户头像，
  /// 直接铺到歌单卡上会和右上角头像一模一样。这里统一改成「歌单内第一首歌的封面」：
  /// 已经知道首曲的记在 [_playlistFirstCover]，不知道的用 [hydratePlaylistCovers] 去补。
  final Map<String, String> _playlistFirstCover = {};
  final Set<String> _playlistCoverPending = {};

  /// 歌单卡 / 歌单详情页大图该用的封面。
  /// 顺序：本地歌单首曲 → 已探到的首曲封面 → 接口封面（不是账户头像时才算）。
  String coverForPlaylist(PlaylistSummary pl) {
    if (pl.isLocalCustom) {
      final local = localCustomPlaylists
          .where((e) => e.id == pl.id)
          .firstOrNull;
      if (local != null) {
        final c = local.songs
            .where((s) => s.coverUrl.trim().isNotEmpty)
            .firstOrNull
            ?.coverUrl;
        if (c != null && c.isNotEmpty) return c;
        if (local.coverUrl.isNotEmpty) return local.coverUrl;
      }
    }
    final hint = _playlistFirstCover[pl.id] ??
        (pl.globalCollectionId.isEmpty
            ? null
            : _playlistFirstCover[pl.globalCollectionId]);
    if (hint != null && hint.isNotEmpty) return hint;
    final avatar = account?.avatarUrl ?? '';
    if (pl.coverUrl.isNotEmpty &&
        (avatar.isEmpty || _sameImageUrl(pl.coverUrl, avatar) == false)) {
      return pl.coverUrl;
    }
    return '';
  }

  /// 比「同一张图」时不能直接比字符串：酷狗同一个头像在账号接口里常带
  /// 尺寸段（`/165/2025...jpg`）或 `{size}` 占位符，而歌单 pic 是去掉尺寸的
  /// 版本 —— 直接比会判成不同，头像就顺着歌单卡铺出来了。
  static bool _sameImageUrl(String a, String b) {
    return _imageUrlKey(a) == _imageUrlKey(b);
  }

  static String _imageUrlKey(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.isEmpty) return '';
    s = s.replaceAll('{size}', '');
    s = s.replaceAll(RegExp(r'/\d{2,4}(?=/)'), '');
    s = s.replaceAll(RegExp(r'/\d{2,4}(?=\.)'), '');
    s = s.replaceAll(RegExp(r'^(https?:)?//'), '');
    return s;
  }

  void _rememberPlaylistCover(PlaylistSummary pl, String cover) {
    final c = cover.trim();
    if (c.isEmpty) return;
    if (_playlistFirstCover[pl.id] == c) return;
    _playlistFirstCover[pl.id] = c;
    if (pl.globalCollectionId.isNotEmpty) {
      _playlistFirstCover[pl.globalCollectionId] = c;
    }
    notifyListeners();
  }

  /// 歌单详情页拿到曲目后回写首曲封面，卡片就能跟着出图。
  void rememberPlaylistCoverFromSongs(PlaylistSummary pl, List<Song> songs) {
    final first =
        songs.where((s) => s.coverUrl.trim().isNotEmpty).firstOrNull;
    if (first != null) _rememberPlaylistCover(pl, first.coverUrl);
  }

  /// 给所有自建云端歌单补一次首曲封面（每单只拉 4 首，命中即停）。
  bool _cloudPlaylistsSyncing = false;

  /// 最近一次云端歌单同步的失败原因（空串=没失败）。给资料库空状态直接显示，
  /// 免得「0 个歌单」看不出是网络、风控还是登录态问题。
  String cloudPlaylistSyncError = '';

  /// 云端歌单「兜底同步」：已登录但 userPlaylists 还是空的时候主动再拉一次。
  ///
  /// 冷启时 refreshHomeData() 是异步的，资料库页往往先画出来（自建歌单 0 个），
  /// 看上去就像「账号里有 3 个歌单但没同步」。这里给页面一个可重复调用、可强制的入口：
  /// - 未登录直接返回；
  /// - 已有歌单且非强制，不做无谓请求；
  /// - 请求失败/返回空各重试一次（间隔 400ms / 800ms），并打日志便于真机排查。
  Future<void> ensureCloudPlaylistsLoaded({bool force = false}) async {
    if (!isLoggedIn) return;
    if (!force && userPlaylists.isNotEmpty) return;
    if (_cloudPlaylistsSyncing) return;
    _cloudPlaylistsSyncing = true;
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final pls = await KugouApi.instance.getUserPlaylists();
          if (pls.isNotEmpty) {
            userPlaylists = pls;
            cloudPlaylistSyncError = '';
            final fav = pls.where((p) => p.isFavorite).firstOrNull;
            if (fav != null) favoriteListId = fav.listId;
            hydratePlaylistCovers();
            debugPrint(
              '[melune] cloud playlists ok n=${pls.length} '
              'created=${pls.where((p) => !p.isCollected).length} '
              'collected=${pls.where((p) => p.isCollected).length}',
            );
            _saveHomeSnapshot();
            notifyListeners();
            return;
          }
          cloudPlaylistSyncError = '云端返回空歌单列表（账号 ${account?.nickname ?? ''}）';
          debugPrint('[melune] cloud playlists empty (attempt=$attempt)');
        } catch (e) {
          cloudPlaylistSyncError = '云端歌单请求失败：$e';
          debugPrint('[melune] cloud playlists failed (attempt=$attempt): $e');
        }
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
      notifyListeners();
    } finally {
      _cloudPlaylistsSyncing = false;
    }
  }

  void hydratePlaylistCovers() {
    for (final pl in userPlaylists) {
      if (pl.isLocalCustom) continue;
      final known = _playlistFirstCover[pl.id];
      if (known != null && known.isNotEmpty) continue;
      if (!_playlistCoverPending.add(pl.id)) continue;
      unawaited(() async {
        try {
          final gid = pl.globalCollectionId.isNotEmpty
              ? pl.globalCollectionId
              : (pl.listId?.toString() ?? '');
          if (gid.isEmpty) return;
          final songs = await KugouApi.instance.getPlaylistTracks(
            gid,
            listId: pl.listId,
            isOwner: !pl.isCollected,
            pageSize: 4,
          );
          final first =
              songs.where((s) => s.coverUrl.trim().isNotEmpty).firstOrNull;
          if (first != null) _rememberPlaylistCover(pl, first.coverUrl);
        } catch (_) {
          // 拉不到首曲就退回接口封面，不影响列表渲染。
        } finally {
          _playlistCoverPending.remove(pl.id);
        }
      }());
    }
  }

  void _rebuildFavoriteIndex(List<Song> favSongs) {
    final hashes = <String>{};
    final mixIds = <int>{};
    final nameKeys = <String>{};
    final fileIds = <String, int>{};
    for (final s in favSongs) {
      for (final h in s.allHashesLower) {
        hashes.add(h);
        if (s.fileId != null) fileIds[h] = s.fileId!;
      }
      if ((s.mixSongId ?? 0) > 0) mixIds.add(s.mixSongId!);
      final nk = s.normalizedMatchKey;
      if (nk.isNotEmpty) nameKeys.add(nk);
    }
    favoriteHashes = hashes;
    favoriteMixSongIds = mixIds;
    favoriteNameKeys = nameKeys;
    favoriteFileIds = fileIds;
  }

  /// Called by PlaylistDetailPage whenever "我喜欢" completes a full paginated sync.
  void syncFavoritesFromFullList(
    List<Song> songs, {
    int? total,
    int? reportedCount,
    int totalVer = 0,
  }) {
    _rebuildFavoriteIndex(songs);
    final resolvedReported = reportedCount ?? total ?? songs.length;
    cachePlaylistTracks(
      favoriteCacheKey,
      songs,
      total: total ?? songs.length,
      reportedCount: resolvedReported,
      totalVer: totalVer,
    );
    final favIdx = userPlaylists.indexWhere((p) => p.isFavorite);
    if (favIdx >= 0 && songs.isNotEmpty) {
      final fp = userPlaylists[favIdx];
      final newestList = KugouApi.sortPlaylistSongs(songs, PlaylistSortMode.newest);
      final newestCover = newestList.isNotEmpty && newestList.first.hdCoverUrl.isNotEmpty
          ? newestList.first.hdCoverUrl
          : fp.coverUrl;
      final updated = List<PlaylistSummary>.from(userPlaylists);
      updated[favIdx] = PlaylistSummary(
        id: fp.id,
        listId: fp.listId,
        globalCollectionId: fp.globalCollectionId,
        name: fp.name,
        coverUrl: newestCover,
        songCount: reportedCount ?? (fp.songCount > 0 ? fp.songCount : songs.length),
        creator: fp.creator,
        intro: fp.intro,
        isCollected: fp.isCollected,
        isFavorite: fp.isFavorite,
        isPrivate: fp.isPrivate,
        createGid: fp.createGid,
        totalVer: totalVer > 0 ? totalVer : fp.totalVer,
      );
      userPlaylists = updated;
    }
    if (currentSong != null) {
      unawaited(MeluneNativePlayer.instance.setFavoriteState(isFavorite(currentSong)));
    }
    notifyListeners();
  }

  Future<void> refreshCloudSongs() async {
    if (!isLoggedIn) return;
    final res = await KugouApi.instance.getCloudSongsPaged(page: 1, pageSize: 100);
    cloudSongs = res.songs;
    cloudQuota = res.quota;
    notifyListeners();
  }

  /// 今日已被换走/已展示过的曲目 hash（只在内存里，重启后重置）。
  bool refreshDailyBusy = false;

  /// 真正的「换一批」。
  ///
  /// 坑：酷狗 `/everyday_song_recommend` 一天只给固定的一批（当前 30 首），
  /// 反复调这个接口只会原样返回同一批歌曲，所以点「换一批」看上去毫无反应。
  /// 现在改成从「猜你喜欢」私人 FM（`/v2/personal_recommend`）连续取，
  /// 按 hash 排除当前列表、已不感兴趣以及今天已经换出来过的歌，凑满一批。
  Future<void> refreshDailyBatch() async {
    if (!isLoggedIn) {
      showToast('请先登录酷狗账号');
      return;
    }
    if (refreshDailyBusy) return;
    refreshDailyBusy = true;
    try {
      showToast('正在为你换一批新精选…');
      for (final s in dailySongs) {
        final k = s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id;
        if (k.isNotEmpty) _dailySeenKeys.add(k);
      }
      final seeds = <Song>[...recentPlays.take(10), ...dailySongs.take(12)];
      final fresh = await KugouApi.instance.getFreshDailyBatch(
        seedSongs: seeds,
        excludeKeys: {...dailyDislikedKeys, ..._dailySeenKeys},
        batchIndex: _dailyBatchIndex++,
        limit: 30,
      );
      if (fresh.isNotEmpty) {
        final filtered = fresh
            .where((s) => !dailyDislikedKeys.contains(s.hash.toLowerCase()))
            .toList();
        final nextBatch = filtered.isNotEmpty ? filtered : fresh;
        dailySongs = nextBatch;
        for (final s in nextBatch) {
          final k = s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id;
          if (k.isNotEmpty) _dailySeenKeys.add(k);
        }
        if (_dailySeenKeys.length > 240) _dailySeenKeys.clear();
        showToast('已为你换一批 ${nextBatch.length} 首新精选');
      } else {
        showToast('暂未获取到更多新推荐，请稍后重试');
      }
      notifyListeners();
    } finally {
      refreshDailyBusy = false;
    }
  }

  void dislikeDailySong(Song song) {
    final key = song.hash.toLowerCase();
    if (key.isEmpty) return;
    dailyDislikedKeys = Set<String>.from(dailyDislikedKeys)..add(key);
    dailySongs = dailySongs.where((s) => s.hash.toLowerCase() != key).toList();
    _savePref((p) => p.setStringList('v3.dailyDislikes', dailyDislikedKeys.toList()));
    showToast('已减少类似推荐');
    notifyListeners();
  }

  /// 设置页「清理」：启动期大块缓存（首页快照 / 最近播放 / 听歌档案元数据）连同
  /// 老版本遗留在 prefs 里的同名键一起清掉。播放队列不算缓存，保留。
  Future<void> purgeStartupCacheBlobs() async {
    for (final key in const [_kBlobHomeSnapshot, _kBlobRecentPlays, _kBlobSongMeta]) {
      await AtomicFileStore.instance.deleteFile(key);
    }
    await _savePref((p) async {
      await p.remove(_kHomeSnapshot);
      await p.remove('v3.recentPlays');
      await p.remove('v3.stats.songMeta');
    });
    _homeSnapshotRestored = false;
  }

  void clearRecentPlays() {
    recentPlays = const [];
    unawaited(AtomicFileStore.instance.deleteFile(_kBlobRecentPlays));
    _savePref((p) => p.remove('v3.recentPlays'));
    showToast('已清空最近播放记录');
    notifyListeners();
  }

  Future<void> updateUserPlaylist({
    required int listId,
    required String name,
    String intro = '',
  }) async {
    final res = await KugouApi.instance.updatePlaylist(
      listId: listId,
      name: name,
      intro: intro,
    );
    showToast(res.message);
    if (res.ok) await refreshHomeData();
  }

  Future<void> collectExternalPlaylist(PlaylistSummary playlist) async {
    final res = await KugouApi.instance.collectPlaylist(playlist);
    showToast(res.message);
    if (res.ok) await refreshHomeData();
  }

  Future<bool> removeSongFromUserPlaylist(int listId, Song song) async {
    if (song.fileId == null) {
      showToast('缺少曲目文件 ID，无法移出歌单');
      return false;
    }
    final ok = await KugouApi.instance.removeSongFromPlaylist(listId, song.fileId!);
    showToast(ok ? '已从歌单移出「${song.title}」' : '移出歌单失败');
    if (ok) unawaited(refreshHomeData());
    return ok;
  }

  Future<void> refreshLocalAudio({bool requestPermission = false}) async {
    var granted = await MeluneNativeSystem.instance.hasAudioPermission();
    if (!granted && requestPermission) {
      granted = await MeluneNativeSystem.instance.requestAudioPermission();
    }
    if (!granted) return;
    final res = await MeluneNativeSystem.instance.scanLocalAudio();
    if (res.permissionDenied) return;
    // 原生侧并发刷新时会回上一次的结果、外部目录失权时会回本地索引兜底，
    // 所以这里拿到什么就用什么，别再"空结果也照抄"。
    localSongs = res.tracks;
    if (localSongs.isNotEmpty) {
      unawaited(_persistLocalSongs());
    }
    // 不在扫描后整库批量补封面：整库补图会把带宽和并发连接抢光，页面上本来就有的
    // 封面会集体加载失败。这里只把「已经补过的」回填给曲目，新的按需（列表可见 /
    // 设置页手动）再排队。
    hydrateCovers();
    notifyListeners();
    unawaited(MeluneNativePlayer.instance.syncBrowseCatalogs(local: localSongs));
  }

  /// 左滑删除本地曲目：先从列表同步摘掉（Dismissible 要求同一帧内消失），
  /// 再异步删盘上的文件、同名歌词、缓存封面与原生索引条目。
  void dismissLocalSong(Song song, {bool deleteFile = true}) {
    final uri = song.localUri ?? '';
    if (uri.isEmpty) return;
    final before = localSongs.length;
    localSongs = [
      for (final s in localSongs)
        if ((s.localUri ?? '') != uri) s,
    ];
    if (localSongs.length == before) return;
    unawaited(_persistLocalSongs());
    notifyListeners();
    if (!deleteFile) {
      showToast('已从资料库移除「${song.title}」');
      return;
    }
    unawaited(() async {
      final ok = await MeluneNativeSystem.instance.deleteLocalAudio(uri);
      showToast(ok ? '已删除「${song.title}」' : '已从资料库移除「${song.title}」（文件无写入权限）');
    }());
  }

  /// 本地曲库落盘：原生扫描结果再存一份 Dart 侧的副本，
  /// 下次冷启动先把它挂上去，扫描回来再覆盖，界面不会先空一下。
  Future<void> _persistLocalSongs() async {
    try {
      await AtomicFileStore.instance.writeJsonAtomic('cache/localSongs.json', {
        'ts': DateTime.now().millisecondsSinceEpoch,
        'songs': [for (final s in localSongs) s.toJson()],
      });
    } catch (_) {}
  }

  Future<void> _restoreLocalSongs() async {
    if (localSongs.isNotEmpty) return;
    try {
      final raw = await AtomicFileStore.instance.readJson('cache/localSongs.json');
      if (raw is! Map || raw['songs'] is! List) return;
      final songs = (raw['songs'] as List)
          .whereType<Map>()
          .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (songs.isEmpty) return;
      localSongs = songs;
      hydrateCovers();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> createUserPlaylist(String name, {bool isPrivate = false}) async {
    final res = await KugouApi.instance.createPlaylist(name, isPrivate: isPrivate);
    showToast(res.message);
    if (res.ok) {
      await refreshHomeData();
    }
  }

  Future<void> deleteUserPlaylist(PlaylistSummary pl) async {
    if (pl.listId == null) return;
    final ok = await KugouApi.instance.deletePlaylist(pl.listId!);
    if (ok) {
      userPlaylists = userPlaylists.where((p) => p.id != pl.id).toList();
      showToast('已删除歌单「${pl.name}」');
      notifyListeners();
    } else {
      showToast('删除歌单失败');
    }
  }

  Future<void> _loadHotSearch() async {
    hotSearchTabs = await KugouApi.instance.getHotSearchTabs();
    hotKeywords = hotSearchTabs.isNotEmpty
        ? hotSearchTabs.first.keywords
        : await KugouApi.instance.getHotSearch();
    notifyListeners();
  }

  void recordSearchHistory(String kw) {
    final clean = kw.trim();
    if (clean.isEmpty) return;
    searchHistory = [clean, ...searchHistory.where((e) => e != clean)].take(12).toList();
    _savePref((p) => p.setStringList('v3.searchHistory', searchHistory));
    notifyListeners();
  }

  void clearSearchHistory() {
    searchHistory = const [];
    _savePref((p) => p.remove('v3.searchHistory'));
    notifyListeners();
  }

  Future<void> toggleFavorite(Song song) async {
    final hashes = song.allHashesLower;
    // 本地导入的曲目没有平台 hash / mixSongId，老逻辑在这里直接 return：
    // 本地歌收藏不了，桌面卡片的红心也就永远点不亮。给它们一个稳定的本地键。
    final localKey = _localFavoriteKey(song);
    final keys = localKey.isNotEmpty ? <String>[localKey] : hashes;
    final hashLow = keys.isNotEmpty ? keys.first : song.hash.toLowerCase();
    if (hashLow.isEmpty && (song.mixSongId ?? 0) <= 0) return;
    MeluneNativeSystem.instance.haptic('light');

    final wasFav = isFavorite(song);
    if (wasFav) {
      favoriteHashes = Set<String>.from(favoriteHashes)..removeAll(keys);
      if ((song.mixSongId ?? 0) > 0) {
        favoriteMixSongIds = Set<int>.from(favoriteMixSongIds)..remove(song.mixSongId!);
      }
      if (song.normalizedMatchKey.isNotEmpty) {
        favoriteNameKeys = Set<String>.from(favoriteNameKeys)..remove(song.normalizedMatchKey);
      }
      _updateCachedFavoriteSong(song, add: false);
      showToast('已取消喜欢');
    } else {
      favoriteHashes = Set<String>.from(favoriteHashes)..addAll(keys);
      if ((song.mixSongId ?? 0) > 0) {
        favoriteMixSongIds = Set<int>.from(favoriteMixSongIds)..add(song.mixSongId!);
      }
      if (song.normalizedMatchKey.isNotEmpty) {
        favoriteNameKeys = Set<String>.from(favoriteNameKeys)..add(song.normalizedMatchKey);
      }
      _updateCachedFavoriteSong(song, add: true);
      showToast('已添加到「我喜欢」');
    }
    if (currentSong != null &&
        (currentSong!.id == song.id ||
            (hashLow.isNotEmpty && currentSong!.hash.toLowerCase() == hashLow))) {
      unawaited(MeluneNativePlayer.instance.setFavoriteState(!wasFav));
    }
    notifyListeners();

    if (isLoggedIn && favoriteListId != null) {
      if (wasFav) {
        int? fid = song.fileId;
        for (final h in hashes) {
          fid ??= favoriteFileIds[h];
        }
        if (fid != null) {
          await KugouApi.instance.removeSongFromPlaylist(favoriteListId!, fid);
        }
      } else {
        await KugouApi.instance.addSongToPlaylist(favoriteListId!, song);
      }
    }
  }

  // ==================== PLAYBACK ENGINE ====================

  Future<void> playQueue(
    List<Song> tracks,
    int startIndex, {
    bool personalFm = false,
    bool shuffle = false,
    bool resetSequentialMode = false,
  }) async {
    if (tracks.isEmpty) return;
    _priorityUpNextQueue.clear();
    isPersonalFmActive = personalFm;
    if (shuffle) {
      final copy = List<Song>.from(tracks)..shuffle();
      queue = copy;
      playMode = PlayMode.shuffle;
      _savePref((p) => p.setString('v3.playMode', playMode.id));
      unawaited(MeluneNativePlayer.instance.setPlayModeState(playMode));
      unawaited(MeluneNativePlayer.instance.syncBrowseCatalogs(queue: queue));
      await playAtIndex(0);
      return;
    }
    if (resetSequentialMode && playMode == PlayMode.shuffle) {
      playMode = PlayMode.sequence;
      _savePref((p) => p.setString('v3.playMode', playMode.id));
      unawaited(MeluneNativePlayer.instance.setPlayModeState(playMode));
    }
    queue = List<Song>.from(tracks);
    unawaited(MeluneNativePlayer.instance.syncBrowseCatalogs(queue: queue));
    final idx = startIndex.clamp(0, queue.length - 1);
    await playAtIndex(idx);
  }

  Future<void> playPersonalFm({String mode = 'normal', int? songPoolId}) async {
    activeFmMode = mode;
    if (songPoolId != null) activeFmPoolId = songPoolId.clamp(0, 2);
    activeFmStation = null;
    final label = mode == 'small'
        ? '小众漫游 Radio'
        : mode == 'peak'
            ? '副歌速览 Radio'
            : '红心私人漫游';
    showToast('正在开启 $label…');
    final songs = await KugouApi.instance.getPersonalFm(
      mode: mode,
      songPoolId: activeFmPoolId,
    );
    if (songs.isNotEmpty) {
      await playQueue(songs, 0, personalFm: true);
    } else if (newSongs.isNotEmpty) {
      await playQueue(newSongs, 0, personalFm: true);
    } else {
      showToast('暂未获取到推荐歌曲，请稍后重试');
    }
  }

  /// Plays a real KuGou style FM station using its actual `fmid` & `fmtype`!
  Future<void> playFmStation(FmStationItem station) async {
    activeFmStation = station;
    showToast('正在调频至「${station.name}」…');
    final songs = await KugouApi.instance.getFmStationSongs(
      station.id,
      fmType: station.fmType,
    );
    if (songs.isNotEmpty) {
      await playQueue(songs, 0, personalFm: true);
    } else {
      await playPersonalFm(mode: station.mode);
    }
  }

  /// Replaces the active stream of the current track with an unblocked/alternate source candidate.
  ///
  /// [targetSong] 是用户在歌曲菜单里长按的那首歌：从换源面板进来时它可能不是当前正在播放
  /// 的那首，这时要先把播放位置挪到它（含歌词/时长重置），否则会出现「换源换掉的是另一首歌」。
  Future<void> playFromCandidate(
    AudioSourceCandidate cand, {
    Song? targetSong,
    bool pinSource = false,
  }) async {
    final song = targetSong ?? currentSong;
    if (song == null) return;
    final switchingTrack = song.id != currentSong?.id;
    final resumePos = switchingTrack ? 0 : interpolatedPositionMs;
    final seq = ++_trackSeq;
    isBuffering = true;
    notifyListeners();
    final ResolvedPlayStream? st;
    if (cand.sourceId.startsWith('lx:')) {
      // 内置洛雪（.js）源：只问被点的那一条，别把所有源轮一遍
      st = await LxSourceManager.instance.resolveWith(
        cand.sourceId.substring(3),
        song,
        quality: preferredQuality.apiValue,
        kgHash: await _kugouHashHint(song),
      );
    } else {
      st = await pluginHub.resolveAudioCandidate(
        cand,
        preferredQuality,
        expectedDurationSec: song.durationSec,
      );
    }
    if (seq != _trackSeq || st == null || st.url.isEmpty) {
      isBuffering = false;
      showToast('该候选音源解析失败，请尝试其他源');
      notifyListeners();
      return;
    }
    if (switchingTrack) {
      final existIdx = queue.indexWhere((s) => s.id == song.id);
      if (existIdx >= 0) {
        currentIndex = existIdx;
      } else {
        queue = [...queue, song];
        currentIndex = queue.length - 1;
      }
      positionMs = 0;
      positionMsNotifier.value = 0;
      liveLyricNotifier.value = '';
      durationMs = song.durationSec * 1000;
      lyrics = ParsedLyrics.empty;
      loadingLyrics = true;
    }
    if (pinSource && cand.sourceId.isNotEmpty) {
      // 洛雪候选统一记成 'lx'，这样下次这首歌会直接走洛雪顺位
      pinSourceForSong(song, cand.sourceId.startsWith('lx:') ? 'lx' : cand.sourceId);
    }
    activeQuality = st.quality;
    activeStreamIsTrial = false;
    activeStreamSourceLabel = cand.sourceName;
    _cardStreamUrl = st.url;
    _cardStreamHeaders = st.headers;
    unawaited(refreshCardStream());
    await MeluneNativePlayer.instance.loadAndPlay(
      url: st.url,
      song: song,
      trackSeq: seq,
      queueIndex: currentIndex,
      startPositionMs: resumePos,
      autoPlay: true,
      headers: st.headers,
      hashHint: await _nativeHashHint(song),
      cacheKey: buildAudioCacheKey(
        song,
        st.quality,
        isTrial: st.isTrial,
        sourceLabel: cand.sourceName,
      ),
      allowDefaultCacheKey: false,    );
    if (seq == _trackSeq && lyrics.lines.isNotEmpty) {
      unawaited(
        MeluneNativePlayer.instance.syncLyricsTimeline(
          lyrics,
          offsetMs: lyricOffsetFor(song),
          showTranslation: showTranslation,
          trackSeq: seq,
        ),
      );
    }
    isPlaying = true;
    isBuffering = false;
    if (switchingTrack) {
      unawaited(_loadLyricsFor(song, seq));
    }
    showToast('已切换音源：${cand.sourceName}');
    notifyListeners();
  }

  void addNextInQueue(Song song) {
    MeluneNativeSystem.instance.haptic('light');
    if (queue.isEmpty) {
      unawaited(playQueue([song], 0));
      return;
    }
    _priorityUpNextQueue.removeWhere((s) => s.id == song.id);
    _priorityUpNextQueue.add(song);
    final nextQueue = List<Song>.from(queue);
    final insertIdx = (currentIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insert(insertIdx, song);
    queue = nextQueue;
    unawaited(_prefetchUpcomingTracks(_trackSeq));
    showToast('已添加「${song.title}」为下一首播放');
    notifyListeners();
  }

  void moveQueueItemNext(int idx) {
    if (idx < 0 || idx >= queue.length || idx == currentIndex) return;
    final nextQueue = List<Song>.from(queue);
    final item = nextQueue.removeAt(idx);
    if (idx < currentIndex) currentIndex -= 1;
    final insertAt = (currentIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insert(insertAt, item);
    queue = nextQueue;
    _priorityUpNextQueue.removeWhere((s) => s.id == item.id);
    _priorityUpNextQueue.insert(0, item);
    unawaited(_prefetchUpcomingTracks(_trackSeq));
    MeluneNativeSystem.instance.haptic('selection');
    showToast('已将「${item.title}」置顶为下一首');
    notifyListeners();
  }

  void clearQueue() {
    if (queue.isEmpty) return;
    _priorityUpNextQueue.clear();
    queue = const [];
    currentIndex = -1;
    isPlaying = false;
    unawaited(MeluneNativePlayer.instance.stop());
    showToast('已清空待播队列');
    notifyListeners();
  }

  void removeFromQueue(int idx) {
    if (idx < 0 || idx >= queue.length) return;
    final nextQueue = List<Song>.from(queue)..removeAt(idx);
    queue = nextQueue;
    if (nextQueue.isEmpty) {
      currentIndex = -1;
      isPlaying = false;
      unawaited(MeluneNativePlayer.instance.stop());
    } else if (idx < currentIndex) {
      currentIndex -= 1;
    } else if (idx == currentIndex) {
      final target = currentIndex.clamp(0, nextQueue.length - 1);
      unawaited(playAtIndex(target));
      return;
    }
    notifyListeners();
  }

  /// 试听片段的真实时长：酷狗的截断地址里带字节数（.../yp/p_0_960157/...），
  /// 按文件里的 qu 码率折算；解析不到就按酷狗统一的 60 秒试听算。
  int _trialDurationMs(String url) {
    final m = RegExp(r'/p_0_(\d+)/').firstMatch(url);
    if (m != null) {
      final bytes = int.tryParse(m.group(1) ?? '');
      if (bytes != null && bytes > 0) {
        final kbpsMatch = RegExp(r'_qu(\d+)_').firstMatch(url);
        final kbps = int.tryParse(kbpsMatch?.group(1) ?? '') ?? 128;
        final ms = (bytes * 8 / (kbps * 1000) * 1000).round();
        if (ms > 5000) return ms;
      }
    }
    return 60000;
  }

  Future<ResolvedPlayStream?> _resolvePlayableStream(
    Song song,
    AudioQuality quality,
  ) async {
    ResolvedPlayStream? resolved;
    final songKey = song.hash.isNotEmpty ? song.hash.toLowerCase() : song.id;
    final pinnedPlugin = pinnedSongSources[songKey];

    if (song.isLocal) {
      resolved = ResolvedPlayStream(
        url: song.localUri!,
        quality: AudioQuality.flac,
        durationMs: song.durationSec * 1000,
        sourceLabel: '本地文件',
      );
    } else if ((song.resolvedUrl ?? '').startsWith('http')) {
      resolved = ResolvedPlayStream(
        url: song.resolvedUrl!,
        quality: quality,
        durationMs: song.durationSec * 1000,
        headers: song.streamHeaders,
        sourceLabel: song.sourcePlatform ?? '插件直链',
      );
    } else if (song.isPluginSource) {
      resolved = await pluginHub.resolveAudioFromPlugins(
        song,
        quality,
        preferredPluginId: song.sourcePluginId,
      );
    } else if (pinnedPlugin != null && pinnedPlugin.isNotEmpty && pinnedPlugin != 'kugou') {
      resolved = await pluginHub.resolveAudioFromPlugins(
        song,
        quality,
        preferredPluginId: pinnedPlugin,
      );
    } else if (song.isCloud) {
      resolved = await KugouApi.instance.getCloudSongUrl(song);
    }

    if (resolved == null && song.hash.isEmpty && !song.isLocal) {
      // 跨平台榜单曲目（网易云/QQ/酷我）没有酷狗 hash：按「歌名 + 歌手」回查酷狗，
      // 逐项核对是同一首歌才用它的流 —— 宁可提示没找到，也不拿别的歌顶替。
      resolved = await _resolveByKugouSearch(song, quality);
    }

    if (resolved == null) {
      // 用户把「洛雪音源」拖到优先级第一位时，就先问洛雪
      if (audioSourcePriority.isNotEmpty && audioSourcePriority.first == 'lx') {
        try {
          resolved = await LxSourceManager.instance.resolve(
            song,
            quality: quality.apiValue,
            kgHash: await _kugouHashHint(song),
          );
        } catch (e) {
          debugPrint('[LX] priority resolve failed: $e');
        }
      }
      final preferPluginFirst = audioSourcePriority.isNotEmpty && audioSourcePriority.first != 'kugou' && audioSourcePriority.first != 'lx';
      if (preferPluginFirst) {
        resolved = await pluginHub.resolveAudioFromPlugins(song, quality);
      }
      resolved ??= await KugouApi.instance.resolveSongStream(song, quality);
      if (resolved == null || resolved.isTrial) {
        final pluginResolved = await pluginHub.resolveAudioFromPlugins(song, quality);
        if (pluginResolved != null) resolved = pluginResolved;
      }
    }
    // 无损/Hi-Res 常常取不到可播地址（版权或源站不给直链），以前会静默卡在 0:00。
    // 这里自动降一档到 128k，并明确提示用户，而不是让播放键变成“没反应”。
    if (resolved == null && (quality == AudioQuality.flac || quality == AudioQuality.hiRes)) {
      resolved = await pluginHub.resolveAudioFromPlugins(song, AudioQuality.standard);
      resolved ??= await KugouApi.instance.resolveSongStream(song, AudioQuality.standard);
      if (resolved != null && _fallbackNotified.add(songKey)) {
        showToast('该曲没有可播的${quality.label}，已自动降到标准 128k 播放');
      }
    }
    // 酷狗直链和插件源都拿不到时，最后交给已启用的洛雪（.js）音源解
    if (resolved == null) {
      try {
        resolved = await LxSourceManager.instance.resolve(
          song,
          quality: quality.apiValue,
          kgHash: await _kugouHashHint(song),
        );
        if (resolved != null) {
          final label = resolved.sourceLabel ?? '洛雪音源';
          if (_fallbackNotified.add('lx_$songKey')) {
            showToast('已通过 $label 取到播放地址');
          }
        }
      } catch (e) {
        debugPrint('[LX] resolve failed: $e');
      }
    }
    return resolved;
  }

  /// 跨平台榜单曲目（没有酷狗 hash）→ 按歌名+歌手回查酷狗，核对同一首歌后再取流。
  final Map<String, Song> _chartMatchCache = <String, Song>{};
  final Set<String> _chartMatchMiss = <String>{};

  /// 拿一首歌的酷狗 hash：本曲自带就用它，跨平台曲目按同名匹配查一个。
  Future<String> _kugouHashHint(Song song) async {
    if (song.hash.isNotEmpty) return song.hash;
    final hit = await _matchKugouSong(song);
    return hit?.hash ?? '';
  }

  /// 交给原生的稳定 hash（成品缓存 + 下一首预热都用它当身份）：
  /// 本曲自带 hash 直接用；跨平台榜单曲目（QQ/网易/汽水）按同名匹配补一个。
  /// 命中 [_chartMatchCache] 后是纯内存开销，未命中才发一次酷狗搜索。
  Future<String> _nativeHashHint(Song song) async {
    if (song.hash.isNotEmpty || song.isLiveStream) return '';
    if (song.normalizedMatchKey.isEmpty) return '';
    try {
      return await _kugouHashHint(song);
    } catch (_) {
      return '';
    }
  }

  /// 按「歌名 + 歌手」在酷狗里找同一首歌（带 hash），找不到返回 null。
  Future<Song?> _matchKugouSong(Song song) async {
    final key = song.normalizedMatchKey;
    if (key.isEmpty) return null;
    if (_chartMatchMiss.contains(key)) return null;
    var hit = _chartMatchCache[key];
    if (hit != null) return hit;
    final keyword =
        '${song.title} ${song.resolvedArtists.isEmpty ? '' : song.resolvedArtists.first.name}'
            .trim();
    final results = await KugouApi.instance
        .searchSongs(keyword, pageSize: 12)
        .catchError((_) => const <Song>[]);
    hit = _pickSameSong(song, results);
    if (hit == null) {
      _chartMatchMiss.add(key);
      return null;
    }
    _chartMatchCache[key] = hit;
    return hit;
  }

  Future<ResolvedPlayStream?> _resolveByKugouSearch(
    Song song,
    AudioQuality quality,
  ) async {
    final hit = await _matchKugouSong(song);
    if (hit == null) return null;
    final st = await KugouApi.instance.resolveSongStream(hit, quality);
    if (st == null || st.url.isEmpty) return null;
    return ResolvedPlayStream(
      url: st.url,
      quality: st.quality,
      durationMs: st.durationMs,
      headers: st.headers,
      sourceLabel: '酷狗（同名匹配）',
    );
  }

  /// 在搜索结果里挑「同一首歌」：歌名归一化后必须一致（或互相包含），歌手也要对得上。
  static Song? _pickSameSong(Song want, List<Song> candidates) {
    final wantTitle = _matchNorm(want.title);
    if (wantTitle.isEmpty) return null;
    final wantArtist = _matchNorm(
      want.resolvedArtists.isEmpty ? want.artist : want.resolvedArtists.first.name,
    );
    for (final c in candidates) {
      if (c.hash.isEmpty) continue;
      final cTitle = _matchNorm(c.title);
      if (cTitle.isEmpty) continue;
      final titleOk =
          cTitle == wantTitle ||
          cTitle.contains(wantTitle) ||
          wantTitle.contains(cTitle);
      if (!titleOk) continue;
      final cArtist = _matchNorm(
        c.resolvedArtists.isEmpty ? c.artist : c.resolvedArtists.first.name,
      );
      if (wantArtist.isNotEmpty && cArtist.isNotEmpty) {
        final artistOk =
            cArtist.contains(wantArtist) || wantArtist.contains(cArtist);
        if (!artistOk) continue;
      }
      return c;
    }
    return null;
  }

  /// 比较用归一化：去括号补充说明，只保留汉字/字母/数字（标点、空格、全角符号一律去掉）。
  static String _matchNorm(String raw) {
    var s = raw.toLowerCase();
    s = s.replaceAll(RegExp(r'[\(（\[【].*?[\)）\]】]'), '');
    s = s.replaceAll(RegExp(r'[^\u4e00-\u9fa5a-z0-9]'), '');
    return s.trim();
  }

  /// 下一首预热总开关（r139 起关闭）。
  ///
  /// 下线原因：预热只烘 45s 头段，切歌时直接拿这份头段起播，等到头段放完 AVPlayer 报 completed，
  /// Dart 收到 ended 立刻切下一首 —— 表现就是「歌没播完就进下一首，过渡极其生硬」。
  /// 现在每首歌都完播，切歌顺滑交给设置里的「双 Deck 智能切歌过渡」（淡入 + 过渡时长）。
  /// 下一首预加载开关（r140 重新打开）。
  /// r139 下线的原因是「预热只烘 45s 头段，却拿它直接起播」—— 短文件放完就 ended，看着像没播完跳歌。
  /// 现在原生侧预热会把整首成品补齐再算就位，短源直接不烘，于是可以放心开：
  /// 切歌时命中整首成品 → 一次 load 直接出声，不再现场等头段渲染，这就是「过渡慢」的主因。
  static bool _prefetchUpcomingEnabled = true;

  /// Concurrently pre-resolves up to the next 2 tracks (including hashless plugin tracks)
  /// and pushes them to native ExoPlayer Media3 queue + SimpleCache pre-cacher so background
  /// & screen-off playback transitions gaplessly without stalling (Fixes #131).
  Future<bool> _prefetchUpcomingTracks(int seq) async {
    if (!_prefetchUpcomingEnabled) return false;
    if (queue.length <= 1 || playMode == PlayMode.repeatOne) return false;
    final candidates = <({int queueIndex, Song song})>[];
    final seenIds = <String>{if (currentSong != null) currentSong!.id};

    for (final p in _priorityUpNextQueue) {
      if (candidates.length >= 2) break;
      final qIdx = queue.indexWhere((s) => s.id == p.id);
      if (qIdx >= 0 && seenIds.add(p.id)) {
        candidates.add((queueIndex: qIdx, song: p));
      }
    }
    if (playMode != PlayMode.shuffle) {
      for (var step = 1; step <= 2 && candidates.length < 2; step++) {
        final nextIdx = (currentIndex + step) % queue.length;
        if (nextIdx == currentIndex) continue;
        final s = queue[nextIdx];
        if (seenIds.add(s.id)) {
          candidates.add((queueIndex: nextIdx, song: s));
        }
      }
    }
    if (candidates.isEmpty) return false;

    final resolvedList = await Future.wait(
      candidates.map((c) async {
        try {
          final st = await _resolvePlayableStream(c.song, preferredQuality);
          if (st == null || st.url.isEmpty) return null;
          final mergedHeaders = <String, String>{
            ...?c.song.streamHeaders,
            ...?st.headers,
          };
          // 预热也要稳定身份：跨平台曲目补一个同名匹配 hash，否则 cacheKey 为空、
          // 原生 runPrefetch 直接跳过（`upcoming n=2 first=` 是空）。
          final hint = await _nativeHashHint(c.song);
          final stable = c.song.hash.isNotEmpty ? c.song.hash : hint;
          final prefCacheKey = buildAudioCacheKey(
            c.song,
            st.quality,
            isTrial: st.isTrial,
            sourceLabel: st.sourceLabel,
          );          return <String, dynamic>{
            'url': st.url,
            'queueIndex': c.queueIndex,
            if (prefCacheKey != null) 'cacheKey': prefCacheKey,            'songId': c.song.id,
            'hash': stable,
            'albumId': c.song.albumId ?? '',
            'mixSongId': c.song.mixSongId ?? 0,
            if (mergedHeaders.isNotEmpty) 'headers': mergedHeaders,
            'metadata': {
              'title': c.song.title,
              'artist': c.song.artist,
              'album': c.song.album,
              'coverUrl': c.song.coverUrl,
              'durationMs': c.song.durationSec * 1000,
            },
          };
        } catch (_) {
          return null;
        }
      }),
    );
    if (seq != _trackSeq) return false;
    final valid = resolvedList.whereType<Map<String, dynamic>>().toList();
    if (valid.isEmpty) return false;
    unawaited(MeluneNativePlayer.instance.syncUpcomingTracks(valid));
    return true;
  }

  Future<void> playAtIndex(int idx, {int startPositionMs = 0, bool autoPlay = true, bool fromAutoAdvance = false}) async {
    if (idx < 0 || idx >= queue.length) return;
    final song = queue[idx];
    // 自动接下一首（上一首真的播完了）也要走双 Deck 过渡：以前这里要求 isPlaying，
    // 而 ended 那一刻 isPlaying 已经是 false，于是自动切歌永远不走过渡 → 硬切。
    final shouldCrossfade = (isPlaying || fromAutoAdvance) &&
        !_needsColdResumeLoad &&
        startPositionMs == 0 &&
        autoPlay &&
        transitionMode != 'off';
    _priorityUpNextQueue.removeWhere((s) => s.id == song.id);
    final seq = ++_trackSeq;
    currentIndex = idx;
    _needsColdResumeLoad = false;
    isBuffering = true;
    isPlaying = false;
    positionMs = startPositionMs;
    positionMsNotifier.value = startPositionMs;
    liveLyricNotifier.value = '';
    currentMasterArtworkUrl = null;
    durationMs = song.durationSec * 1000;
    _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
    _lastStatPositionMs = startPositionMs;
    _currentTrackAccumulatedSec = 0;
    _currentTrackCountedAsPlay = false;
    _currentTrackReportedOfficial = false;
    activeQuality = preferredQuality;
    activeStreamIsTrial = false;
    activeStreamSourceLabel = '';
    activeSongEffectId = 'off';
    currentClimax = null;
    lyrics = ParsedLyrics.empty;
    loadingLyrics = true;
    currentCommentCount = 0;
    audioSpec = const AudioSpecInfo();
    _recordTrackInRecentList(song);
    unawaited(persistPlaybackSessionNow());
    unawaited(pluginHub.notifyTrackChanged(song));
    notifyListeners();

    unawaited(_refreshPaletteFor(song.coverUrl));
    unawaited(_enrichMasterArtworkFor(song, seq));
    unawaited(_loadLyricsFor(song, seq));
    unawaited(_loadClimaxFor(song, seq));
    unawaited(_loadCommentCountFor(song, seq));
    unawaited(MeluneNativePlayer.instance.setFavoriteState(isFavorite(song)));

    final resolved = await _resolvePlayableStream(song, preferredQuality);

    if (seq != _trackSeq) return;
    if (resolved == null || resolved.url.isEmpty) {
      isBuffering = false;
      showToast('「${song.title}」暂无可用音源（可点击 ··· 换源或登录账号）');
      notifyListeners();
      return;
    }

    activeQuality = resolved.quality;
    activeSongAvailableQualities = resolved.availableQualities;
    activeStreamIsTrial = resolved.isTrial;
    activeStreamSourceLabel = resolved.sourceLabel ?? '';
    if (resolved.durationMs > 0) durationMs = resolved.durationMs;
    var trialMs = 0;
    if (resolved.isTrial) {
      // 试听片段只有 60 秒音频（酷狗返回的是 p_0_xxx 截断文件），
      // 进度条再按整首时长画，就会在 1:00 处一下跳到 3:48 —— 看着像「没播完就跳下一首」。
      trialMs = _trialDurationMs(resolved.url);
      if (trialMs > 0 && (durationMs <= 0 || durationMs > trialMs)) durationMs = trialMs;
      showToast('当前为试听片段，登录 VIP 账号或点 ··· 换源畅听完整版');
    }

    final nativeHashHint = await _nativeHashHint(song);
    final streamCacheKey = buildAudioCacheKey(
      song,
      resolved.quality,
      isTrial: resolved.isTrial,
      sourceLabel: resolved.sourceLabel,
    );
    // 刚解析出来的地址直接交给卡片快路用，之后再靠 20 分钟一次的保鲜刷新
    _cardStreamUrl = resolved.url;
    _cardStreamHeaders = resolved.headers;
    _cardStreamCacheKey = streamCacheKey;
    unawaited(refreshCardStream());
    if (shouldCrossfade) {
      // 过渡时长必须真的按设置走：以前 fade/rhythm/natural 分别被 clamp 到 3.5s / 2.8s / 2.6s，
      // 于是设置里选 4.0s、6.0s 完全没反应 —— 「deck 智能切歌过渡没生效」就是这个钳位。
      final wantDur = transitionDurationMs > 0 ? transitionDurationMs : 2500;
      // 现在原生侧是真双 deck 重叠（旧曲尾淡出 / 新曲头淡入同时进行），手动切歌不再有「等淡入」的
      // 空档感，但也不需要拉满 6 秒：手动要的是「立刻换过去、接得住」，给个短重叠就够。
      // 自动接歌（上一首真的播完）才按设置里的重叠时长走，越长越像电台过渡。
      final manualFadeMs = switch (transitionMode) {
        // 无缝衔接：既然选了无缝，就把重叠压到最短，不跟重叠时长滑杆走
        'gapless' => fromAutoAdvance ? 450 : 140,
        // 手动切歌要「一按就到」：重叠只做 160–280ms 的交接垫，绝对不能跟着设置里的
        // 1.5–6.0 秒走，否则按下一首之后还得糊一秒多才听清新歌（就是「过渡更长、不无缝」）。
        // 设置里的时长只对自动接歌（上一首真的播完）生效。
        _ => fromAutoAdvance ? wantDur.clamp(600, 6000) : wantDur.clamp(140, 200),
      };
      await MeluneNativePlayer.instance.loadTrackWithCrossfade(
        url: resolved.url,
        song: song,
        trackSeq: seq,
        queueIndex: idx,
        fadeDurationMs: manualFadeMs,
        autoPlay: autoPlay,
        headers: resolved.headers,
        hashHint: nativeHashHint,
        durationOverrideMs: trialMs,
        cacheKey: streamCacheKey,
        allowDefaultCacheKey: false,      );
    } else {
      await MeluneNativePlayer.instance.loadAndPlay(
        url: resolved.url,
        song: song,
        trackSeq: seq,
        queueIndex: idx,
        startPositionMs: startPositionMs,
        autoPlay: autoPlay,
        headers: resolved.headers,
        hashHint: nativeHashHint,
        durationOverrideMs: trialMs,
        cacheKey: streamCacheKey,
        allowDefaultCacheKey: false,      );
    }
    if (seq != _trackSeq) return;
    // Sync active queue + currentIndex to Android MediaLibraryService (vivo OriginOS Atomic Walkman #139)
    unawaited(
      MeluneNativePlayer.instance.syncBrowseCatalogs(
        queue: queue,
        currentIndex: idx,
      ),
    );
    // CRITICAL RACE FIX (#137 / #139 / OriginOS 6/7):
    // Re-sync the loaded timeline with explicit trackSeq after native track load so
    // Dynamic Island, Atomic Island, Fluid Cloud & Bluetooth AVRCP ALWAYS receive lyrics!
    if (lyrics.lines.isNotEmpty) {
      unawaited(
        MeluneNativePlayer.instance.syncLyricsTimeline(
          lyrics,
          offsetMs: lyricOffsetFor(song),
          showTranslation: showTranslation,
          trackSeq: seq,
        ),
      );
    }
    isPlaying = autoPlay;
    isBuffering = false;
    _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
    unawaited(pluginHub.syncRuntimeSnapshot());
    unawaited(_prefetchUpcomingTracks(seq));
    notifyListeners();

    if (isPersonalFmActive && queue.length - currentIndex <= 2) {
      unawaited(_refillPersonalFm());
    }
  }

  Future<void> _reloadCurrentTrackAtQuality(AudioQuality q) async {
    final song = currentSong;
    if (song == null || song.isLocal) return;
    final wasPlaying = isPlaying;
    if (_needsColdResumeLoad && !wasPlaying) {
      activeQuality = q;
      showToast('已切换至 ${q.label}，播放时将自动按该音质加载');
      notifyListeners();
      return;
    }
    final resumePos = interpolatedPositionMs;
    final seq = ++_trackSeq;
    isBuffering = true;
    notifyListeners();
    ResolvedPlayStream? resolved;
    if (song.isPluginSource) {
      resolved = await pluginHub.resolveAudioFromPlugins(
        song,
        q,
        preferredPluginId: song.sourcePluginId,
      );
    }
    resolved ??= await KugouApi.instance.resolveSongStream(song, q);
    if (resolved == null || resolved.isTrial) {
      final pluginResolved = await pluginHub.resolveAudioFromPlugins(song, q);
      if (pluginResolved != null) resolved = pluginResolved;
    }
    if (seq != _trackSeq) {
      isBuffering = false;
      notifyListeners();
      return;
    }
    if (resolved == null || resolved.url.isEmpty) {
      isBuffering = false;
      showToast('切换 ${q.label} 失败，请检查网络或账号状态');
      notifyListeners();
      return;
    }
    activeQuality = resolved.quality;
    if (resolved.availableQualities != null) {
      activeSongAvailableQualities = resolved.availableQualities;
    }
    activeStreamIsTrial = resolved.isTrial;
    if (resolved.isTrial) {
      final trialMs = _trialDurationMs(resolved.url);
      if (trialMs > 0 && (durationMs <= 0 || durationMs > trialMs)) durationMs = trialMs;
    }
    await MeluneNativePlayer.instance.loadAndPlay(
      url: resolved.url,
      song: song,
      trackSeq: seq,
      queueIndex: currentIndex,
      startPositionMs: resumePos,
      autoPlay: wasPlaying,
      headers: resolved.headers,
      hashHint: await _nativeHashHint(song),
      cacheKey: buildAudioCacheKey(
        song,
        resolved.quality,
        isTrial: resolved.isTrial,
        sourceLabel: resolved.sourceLabel,
      ),
      allowDefaultCacheKey: false,    );
    _cardStreamUrl = resolved.url;
    _cardStreamHeaders = resolved.headers;
    unawaited(refreshCardStream());
    isPlaying = wasPlaying;
    _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
    if (seq == _trackSeq && lyrics.lines.isNotEmpty) {
      unawaited(
        MeluneNativePlayer.instance.syncLyricsTimeline(
          lyrics,
          offsetMs: lyricOffsetFor(song),
          showTranslation: showTranslation,
          trackSeq: seq,
        ),
      );
    }
    if (resolved.quality == q) {
      showToast('已切换至 ${resolved.quality.label}');
    } else if ((resolved.qualityCapReason ?? '').isNotEmpty) {
      showToast(resolved.qualityCapReason!);
    } else {
      showToast('当前歌曲最高支持 ${resolved.quality.label}，已自动匹配');
    }
    isBuffering = false;
    notifyListeners();
  }

  Future<void> _refillPersonalFm() async {
    final more = activeFmStation != null
        ? await KugouApi.instance.getFmStationSongs(
            activeFmStation!.id,
            fmType: activeFmStation!.fmType,
          )
        : await KugouApi.instance.getPersonalFm(
            mode: activeFmMode,
            songPoolId: activeFmPoolId,
          );
    if (more.isEmpty) return;
    final existing = queue.map((s) => s.hash.toLowerCase()).toSet();
    final fresh = more.where((s) => !existing.contains(s.hash.toLowerCase())).toList();
    if (fresh.isNotEmpty) {
      queue = [...queue, ...fresh];
      notifyListeners();
    }
  }

  /// 卡片红心/切歌补执行前兜底：直接再读一次队列快照，把「正在播放」恢复出来。
  Future<void> _forceRestoreQueueFromBlob() async {
    try {
      final raw = await _readStartupBlob(_kBlobQueue, 'v3.playback.queue');
      final n = raw is List ? raw.length : -1;
      debugPrint('[pending-card] force restore queue=$n');
      if (raw is! List || raw.isEmpty) return;
      final restored = raw
          .whereType<Map>()
          .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (restored.isEmpty) return;
      queue = restored;
      final prefs = _prefsCache;
      final savedIdx = prefs?.getInt('v3.playback.index') ?? 0;
      currentIndex = savedIdx.clamp(0, restored.length - 1);
      positionMs = prefs?.getInt('v3.playback.posMs') ?? 0;
      positionMsNotifier.value = positionMs;
      final savedDur = prefs?.getInt('v3.playback.durMs') ?? 0;
      durationMs = savedDur > 0 ? savedDur : (currentSong!.durationSec * 1000);
      isPlaying = false;
      _needsColdResumeLoad = true;
      final cur = currentSong!;
      final seq = ++_trackSeq;
      unawaited(_refreshPaletteFor(cur.coverUrl));
      unawaited(_loadLyricsFor(cur, seq));
      unawaited(
        MeluneNativePlayer.instance.updateNowPlaying(song: cur, durationMs: durationMs),
      );
      notifyListeners();
    } catch (e) {
      debugPrint('[pending-card] force restore err=$e');
    }
  }

  /// 卡片点「上一首 / 下一首 / 红心」时 Dart 还没起：原生把动作落盘了，这里补执行。
  Future<void> _applyPendingCardActions() async {
    try {
      final pending = await MeluneNativePlayer.instance.takePendingCardActions();
      debugPrint('[pending-card] take=${pending.length} cmds=$pending');
      if (pending.isEmpty) return;
      // 冷启时这一步跑在「上次队列 / 歌曲」恢复之前，currentSong 还是空的；
      // 等它恢复出来再执行，否则红心会被跳过。
      var waited = 0;
      var triedRestore = false;
      while (currentSong == null && waited < 200) {
        // 卡片拉起的进程里 `_loadPersisted` 有时整段被异常跳过，队列没恢复。
        // 等 3s 还不出来就自己再读一次队列快照，别让红心白白丢掉。
        if (!triedRestore && waited >= 30) {
          triedRestore = true;
          await _forceRestoreQueueFromBlob();
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        waited++;
      }
      debugPrint(
        '[pending-card] song=${currentSong?.title} queue=${queue.length} idx=$currentIndex',
      );
      for (final cmd in pending) {
        if (cmd == 'next') {
          await nextTrack();
        } else if (cmd == 'previous') {
          await previousTrack();
        } else if (cmd == 'togglePlay') {
          // 卡片在 App 没起时点了播放/暂停：等会话恢复后按「播」处理（冷启续播带进度）
          debugPrint('[pending-card] togglePlay current=${currentSong?.title}');
          await _cardTogglePlay();
        } else if (cmd == 'toggleFavorite') {
          final song = currentSong ??
              (queue.isNotEmpty
                  ? queue[currentIndex.clamp(0, queue.length - 1)]
                  : null);
          if (song != null) {
            debugPrint('[pending-card] toggleFavorite ${song.title}');
            await toggleFavorite(song);
          } else {
            debugPrint('[pending-card] toggleFavorite skipped: no song');
          }
        }
      }
    } catch (_) {}
  }

  /// 桌面卡片点了播放/暂停，但原生播放器里还没挂音源（冷启动）：等上次会话恢复后走 togglePlay。
  /// 冷启动时 prefs 的「上次队列」可能还在落盘中，这里最多等 4s 再决定。
  Future<void> _cardTogglePlay() async {
    if (currentSong == null) {
      for (var i = 0; i < 66 && currentSong == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    }
    await togglePlay();
  }

  /// 卡片冷启动：原生已经拿上次落盘的直链先出声了（不用等引擎起来、也不用等 EQ 头段），
  /// 这里只「接管」状态，绝不重载音频 —— 否则会听到重头再放一遍。
  /// payload 是 `<缓存键>:<原生 seq>`，用来核对原生放的确实是会话恢复出来的那一首。
  Future<void> _cardAdoptNativePlayback(String key, int nativeSeq) async {
    for (var i = 0; i < 66 && currentSong == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    final song = currentSong;
    if (song == null) return;
    final expectedKey = key.trim();
    final ourKey = song.hash.isNotEmpty && !song.isLiveStream
        ? 'kg_${song.hash.toLowerCase()}'
        : '';
    // 只在两边是同一套键（kg_<hash>）时才做严格核对：原生带回来的是 Dart 传下去的
    // 缓存键（v2:<md5>:flac:official），和 kg_ 不是一个键空间，硬比必然不等，
    // 于是「原生已经出声」又被 togglePlay 重载一遍 —— 卡片点下去会听到重新开头的抽气声。
    if (expectedKey.startsWith('kg_') && ourKey.isNotEmpty && expectedKey != ourKey) {
      // 原生起的那首和会话恢复出来的不是同一首（比如队列刚被改过）：老实走普通起播
      await togglePlay();
      return;
    }
    if (nativeSeq > 0) _trackSeq = nativeSeq;
    _needsColdResumeLoad = false;
    isPlaying = true;
    isBuffering = false;
    activeQuality = preferredQuality;
    activeSongEffectId = 'off';
    activeStreamIsTrial = false;
    activeStreamSourceLabel = '';
    durationMs = song.durationSec * 1000;
    _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
    _lastStatPositionMs = positionMs;
    _currentTrackAccumulatedSec = 0;
    _currentTrackCountedAsPlay = false;
    _currentTrackReportedOfficial = false;
    loadingLyrics = true;
    _recordTrackInRecentList(song);
    notifyListeners();
    unawaited(persistPlaybackSessionNow());
    unawaited(pluginHub.notifyTrackChanged(song));
    unawaited(_refreshPaletteFor(song.coverUrl));
    unawaited(_enrichMasterArtworkFor(song, _trackSeq));
    unawaited(_loadLyricsFor(song, _trackSeq));
    unawaited(_loadClimaxFor(song, _trackSeq));
    unawaited(_loadCommentCountFor(song, _trackSeq));
    unawaited(MeluneNativePlayer.instance.setFavoriteState(isFavorite(song)));
    // 冷启由原生直接起播（卡片/续播）时不会走 loadAndPlay，这条预热也就没人排：
    // 于是「下一首」只能现场烘（实测 2.8s 干等）。续播接上后立刻把下两首预热排上。
    unawaited(_prefetchUpcomingTracks(_trackSeq));
  }

  Future<void> togglePlay() async {
    if (currentSong == null) {
      if (dailySongs.isNotEmpty) {
        await playQueue(dailySongs, 0);
      } else if (newSongs.isNotEmpty) {
        await playQueue(newSongs, 0);
      }
      return;
    }
    if (_needsColdResumeLoad) {
      await playAtIndex(currentIndex, startPositionMs: positionMs, autoPlay: true);
      return;
    }
    MeluneNativeSystem.instance.haptic('light');
    if (isPlaying) {
      isPlaying = false;
      await MeluneNativePlayer.instance.pause();
      unawaited(persistPlaybackSessionNow());
    } else {
      isPlaying = true;
      _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
      await MeluneNativePlayer.instance.play();
    }
    unawaited(pluginHub.syncRuntimeSnapshot());
    notifyListeners();
  }

  Future<void> seekTo(int targetMs, {bool autoPlayIfPaused = true}) async {
    final cap = effectiveDurationMs;
    final clamped = cap > 0 ? targetMs.clamp(0, cap) : math.max(0, targetMs);
    positionMs = clamped;
    positionMsNotifier.value = clamped;
    _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
    final line = liveLyricLine;
    if (liveLyricNotifier.value != line) liveLyricNotifier.value = line;
    if (_needsColdResumeLoad && currentSong != null) {
      if (autoPlayIfPaused) {
        await playAtIndex(currentIndex, startPositionMs: clamped, autoPlay: true);
      } else {
        notifyListeners();
      }
      return;
    }
    await MeluneNativePlayer.instance.seekTo(clamped);
    if (autoPlayIfPaused && !isPlaying && currentSong != null) {
      isPlaying = true;
      _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
      await MeluneNativePlayer.instance.play();
      unawaited(pluginHub.syncRuntimeSnapshot());
      notifyListeners();
    }
  }

  Future<void> jumpToChorus() async {
    final c = currentClimax;
    if (c == null) return;
    MeluneNativeSystem.instance.haptic('selection');
    await seekTo(c.startMs);
    showToast('已直达副歌高潮');
  }

  /// Resolves the next queue index honoring priority "Play Next" songs BEFORE shuffle (Fixes #28).
  int resolveNextTrackIndex({math.Random? rng}) {
    if (queue.isEmpty) return -1;
    if (_priorityUpNextQueue.isNotEmpty) {
      final target = _priorityUpNextQueue.removeAt(0);
      final found = queue.indexWhere(
        (s) => s.id == target.id || (target.hash.isNotEmpty && s.hash == target.hash),
      );
      if (found >= 0) return found;
      final insertIdx = (currentIndex + 1).clamp(0, queue.length);
      final nextQueue = List<Song>.from(queue)..insert(insertIdx, target);
      queue = nextQueue;
      return insertIdx;
    }
    if (playMode == PlayMode.shuffle && queue.length > 1) {
      final random = rng ?? math.Random();
      var nextIdx = random.nextInt(queue.length);
      if (nextIdx == currentIndex) nextIdx = (currentIndex + 1) % queue.length;
      return nextIdx;
    }
    return (currentIndex + 1) % queue.length;
  }

  Future<void> nextTrack({bool fromAutoAdvance = false}) async {
    if (queue.isEmpty) return;
    if (!fromAutoAdvance) MeluneNativeSystem.instance.haptic('light');
    final nextIdx = resolveNextTrackIndex();
    if (nextIdx >= 0) {
      await playAtIndex(nextIdx, fromAutoAdvance: fromAutoAdvance);
    }
  }

  Future<void> previousTrack() async {
    if (queue.isEmpty) return;
    MeluneNativeSystem.instance.haptic('light');
    if (interpolatedPositionMs > 4000) {
      await seekTo(0);
      return;
    }
    await playAtIndex((currentIndex - 1 + queue.length) % queue.length);
  }

  void cyclePlayMode() {
    setPlayMode(playMode.next, showFeedback: true);
  }

  void setPlayMode(PlayMode mode, {bool showFeedback = false}) {
    playMode = mode;
    if (showFeedback && hapticsEnabled) {
      MeluneNativeSystem.instance.haptic('selection');
    }
    MeluneNativePlayer.instance.setPlayModeState(playMode);
    MeluneNativePlayer.instance.setRepeatOne(playMode == PlayMode.repeatOne);
    _savePref((p) => p.setString('v3.playMode', playMode.id));
    if (showFeedback) showToast(playMode.label);
    notifyListeners();
  }

  Future<void> _refreshPaletteFor(String coverUrl) async {
    if (coverUrl.trim().isEmpty) {
      fluidColors = CoverPaletteExtractor.defaultPalette;
      _hasExtractedCoverPalette = false;
      _vyrbeAccent = null;
      coverAvgLuma = 0.42;
      notifyListeners();
      return;
    }
    if (vyrbePaletteEnabled) {
      final vr = await VyrbePaletteExtractor.extractFromUrl(coverUrl);
      fluidColors = vr.colors;
      coverAvgLuma = vr.avgLuma;
      _vyrbeAccent = vr.accent;
      _hasExtractedCoverPalette = vr.colors != CoverPaletteExtractor.defaultPalette;
      notifyListeners();
      return;
    }
    final extracted = await CoverPaletteExtractor.extractFromUrl(coverUrl);
    fluidColors = extracted;
    _vyrbeAccent = null;
    _hasExtractedCoverPalette = extracted != CoverPaletteExtractor.defaultPalette;
    notifyListeners();
  }

  Future<void> _loadLyricsFor(Song song, int seq) async {
    ParsedLyrics parsed = ParsedLyrics.empty;
    if (song.isLocal) {
      final rawLocal = await MeluneNativeSystem.instance.readLocalAudioLyrics(
        song.localUri!,
        format: song.fileFormat,
      );
      if (rawLocal.trim().isNotEmpty) {
        parsed = KrcParser.parseAuto(rawLocal, sourceLabel: '内嵌歌词');
        parsed = await pluginHub.filterLyricsWithPlugins(song, parsed);
      }
    }
    if (parsed.lines.isEmpty) {
      parsed = await MultiLyricService.instance.fetchForSong(
        song,
        preferredSource: lyricSourcePref,
        pluginProvider: pluginHub.provideLyricsFromPlugins,
        pluginFilter: pluginHub.filterLyricsWithPlugins,
      );
    }
    if (seq != _trackSeq) return;
    if ((amllLyricPurify || hideCreditsLines) && parsed.lines.isNotEmpty) {
      parsed = KrcParser.purifyAmll(
        parsed,
        trackTitle: song.title,
        trackArtist: song.artist,
      );
    }
    lyrics = parsed;
    loadingLyrics = false;
    liveLyricNotifier.value = liveLyricLine;
    notifyListeners();
    unawaited(
      MeluneNativePlayer.instance.syncLyricsTimeline(
        parsed,
        offsetMs: lyricOffsetFor(song),
        showTranslation: showTranslation,
        trackSeq: seq,
      ),
    );
  }

  Future<void> _loadClimaxFor(Song song, int seq) async {
    if (song.hash.isEmpty) return;
    final c = await KugouApi.instance.getSongClimax(song.hash);
    if (seq != _trackSeq) return;
    currentClimax = c;
    notifyListeners();
  }

  Future<void> _loadCommentCountFor(Song song, int seq) async {
    if ((song.mixSongId ?? 0) <= 0) return;
    final res = await KugouApi.instance.getSongComments(song.mixSongId!, pageSize: 1);
    if (seq != _trackSeq) return;
    currentCommentCount = res.total;
    notifyListeners();
  }

  void _recordTrackInRecentList(Song song) {
    final key = song.hash.isNotEmpty ? song.hash.toLowerCase() : song.id;
    songArchiveMeta[key] = song;
    recentPlays = [
      song,
      ...recentPlays.where(
        (e) => (e.hash.isNotEmpty ? e.hash.toLowerCase() : e.id) != key,
      ),
    ].take(60).toList();
    unawaited(
      AtomicFileStore.instance.writeJsonAtomic(
        _kBlobRecentPlays,
        recentPlays.take(50).map((e) => e.toJson()).toList(),
      ),
    );
    _savePref((p) => p.remove('v3.recentPlays'));
  }

  /// Accumulates real listened seconds (never adds full track length on 1-second skip!).
  void _accumulateRealListeningSeconds(int newPosMs) {
    final song = currentSong;
    if (song == null || !isPlaying) return;
    final deltaMs = newPosMs - _lastStatPositionMs;
    _lastStatPositionMs = newPosMs;
    if (deltaMs <= 0 || deltaMs > 5000) return;

    final deltaSec = deltaMs / 1000.0;
    _currentTrackAccumulatedSec += deltaSec;
    final wholeSec = deltaSec.round().clamp(1, 5);
    totalListenSeconds += wholeSec;

    final now = DateTime.now();
    final dayKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    if (_todayStatsDate != dayKey) {
      _todayStatsDate = dayKey;
      todayHourlySeconds = {};
    }
    dailyListenSeconds[dayKey] = (dailyListenSeconds[dayKey] ?? 0) + wholeSec;
    todayHourlySeconds[now.hour] = (todayHourlySeconds[now.hour] ?? 0) + wholeSec;

    final durSec = effectiveDurationMs > 0 ? effectiveDurationMs / 1000.0 : song.durationSec.toDouble();
    final playThreshold = durSec > 0 ? math.min(30.0, durSec * 0.5) : 30.0;
    if (!_currentTrackCountedAsPlay && _currentTrackAccumulatedSec >= playThreshold) {
      _currentTrackCountedAsPlay = true;
      final key = song.hash.isNotEmpty ? song.hash.toLowerCase() : song.id;
      totalPlayCount += 1;
      songPlayCounts[key] = (songPlayCounts[key] ?? 0) + 1;
      songArchiveMeta[key] = song;
      if (syncOfficialListenTime && !_currentTrackReportedOfficial && isLoggedIn && !song.isLocal) {
        _currentTrackReportedOfficial = true;
        unawaited(KugouApi.instance.reportPlayHistory(song));
      }
    }

    final nowMs = now.millisecondsSinceEpoch;
    if (nowMs - _lastStatsPersistAtMs >= 10000) {
      _lastStatsPersistAtMs = nowMs;
      _persistListeningStats();
    }
  }

  void _persistListeningStats() {
    _savePref((p) async {
      await p.setInt('v3.stats.playCount', totalPlayCount);
      await p.setInt('v3.stats.listenSec', totalListenSeconds);
      await p.setString('v3.stats.todayDate', _todayStatsDate);
      await p.setString('v3.stats.songCounts', jsonEncode(songPlayCounts));
      await p.setString('v3.stats.dailySec', jsonEncode(dailyListenSeconds));
      await p.setString(
        'v3.stats.hourlySec',
        jsonEncode({for (final e in todayHourlySeconds.entries) '${e.key}': e.value}),
      );
      final trimmedMeta = <String, dynamic>{};
      for (final e in topPlayedSongs.take(25)) {
        final k = e.song.hash.isNotEmpty ? e.song.hash.toLowerCase() : e.song.id;
        trimmedMeta[k] = e.song.toJson();
      }
      if (currentSong != null) {
        final ck = currentSong!.hash.isNotEmpty ? currentSong!.hash.toLowerCase() : currentSong!.id;
        trimmedMeta[ck] = currentSong!.toJson();
      }
      // 档案元数据（8KB+ 歌曲对象）继续落文件，别再把 prefs 撑大
      unawaited(
        AtomicFileStore.instance.writeJsonAtomic(_kBlobSongMeta, trimmedMeta),
      );
    });
  }

  void _listenNativePlayerEvents() {
    _nativeSub = MeluneNativePlayer.instance.events.listen((ev) {
      final type = ev['type']?.toString() ?? '';
      switch (type) {
        case 'timeUpdate':
          final seq = (ev['trackSeq'] as num?)?.toInt() ?? _trackSeq;
          if (seq != _trackSeq && _trackSeq > 0) return;
          final nextPos = (ev['currentTimeMs'] as num?)?.toInt() ?? positionMs;
          final prevPlaying = isPlaying;
          final prevDur = durationMs;
          positionMs = nextPos;
          final d = (ev['durationMs'] as num?)?.toInt() ?? 0;
          if (d > 0) durationMs = d;
          isPlaying = ev['isPlaying'] == true;
          _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
          _accumulateRealListeningSeconds(nextPos);
          if (_lastSampleAtMs - _lastSessionPersistAtMs >= 8000) {
            unawaited(persistPlaybackSessionNow());
          }
          // 长播（超过 20 分钟）直链会接近签名过期：重新取址一次，保证「杀 App 点卡面」仍走快路
          if (isPlaying &&
              _cardStreamTs > 0 &&
              _lastSampleAtMs - _cardStreamTs > 20 * 60 * 1000) {
            unawaited(refreshCardStream(reResolve: true));
          }
          // ZERO-REBUILD BUS: Push position & live lyric line through dedicated ValueNotifiers!
          positionMsNotifier.value = nextPos;
          final nextLine = liveLyricLine;
          if (liveLyricNotifier.value != nextLine) {
            liveLyricNotifier.value = nextLine;
            if (!kIsWeb &&
                Platform.isAndroid &&
                isPlaying &&
                (showLockScreenLyrics || bluetoothCarLyrics) &&
                nextLine.isNotEmpty) {
              unawaited(MeluneNativePlayer.instance.setLiveLyric(nextLine));
            }
          }
          // Only notify full app tree if play state or duration materially changed!
          if (prevPlaying != isPlaying || (d > 0 && (prevDur - d).abs() > 500)) {
            notifyListeners();
          }
          break;
        case 'stateChange':
          isPlaying = ev['isPlaying'] == true;
          isBuffering = ev['isBuffering'] == true;
          final ended = ev['ended'] == true;
          unawaited(pluginHub.syncRuntimeSnapshot());
          notifyListeners();
          if (ended) {
            if (sleepTimerMode == 'track') {
              sleepTimerMode = 'off';
              sleepTimerEndsAt = null;
              isPlaying = false;
              showToast('本曲已播完，已按定时暂停');
              notifyListeners();
            } else if (playMode == PlayMode.repeatOne) {
              unawaited(seekTo(0).then((_) => MeluneNativePlayer.instance.play()));
            } else {
              unawaited(nextTrack(fromAutoAdvance: true));
            }
          }
          break;
        case 'exclusiveAudioStatus':
          exclusiveAudioStatus = Map<String, dynamic>.from(ev)..remove('type');
          notifyListeners();
          break;
        case 'dlnaDevices':
          final raw = ev['devices'];
          if (raw is List) {
            dlnaDevices = raw
                .whereType<Map>()
                .map(
                  (m) => DlnaDeviceItem(
                    udn: (m['udn'] ?? m['id'] ?? '').toString(),
                    name: (m['name'] ?? 'DLNA 设备').toString(),
                    host: (m['host'] ?? m['address'] ?? '').toString(),
                    manufacturer: m['isTv'] == true ? '智能电视' : '网络音箱/投屏器',
                  ),
                )
                .where((d) => d.udn.isNotEmpty)
                .toList();
            notifyListeners();
          }
          break;
        case 'dlnaState':
          dlnaState = Map<String, dynamic>.from(ev)..remove('type');
          notifyListeners();
          break;
        case 'openNowPlaying':
          // 桌面卡片点了「正在播放」/ 从卡片带参拉起：交给 Shell 推播放页
          openNowPlayingTick.value++;
          break;
        case 'mediaCommand':
          final cmd = ev['command']?.toString() ?? '';
          if (cmd == 'next') unawaited(nextTrack());
          if (cmd == 'previous') unawaited(previousTrack());
          if (cmd == 'startPersonalFm') unawaited(playPersonalFm());
          // 卡片点了播放/暂停、但原生播放器里还没挂音源（冷启动）：走 togglePlay，
          // 它内部有 _needsColdResumeLoad 分支，会把上次的队列和进度续上并真的起播。
          if (cmd == 'togglePlay') unawaited(_cardTogglePlay());
          // 原生已经用上次的直链先出声了：只接管，不再重载
          if (cmd.startsWith('togglePlayNative:')) {
            final parts = cmd.substring('togglePlayNative:'.length).split(':');
            final key = parts.isNotEmpty ? parts[0] : '';
            final seq = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
            unawaited(_cardAdoptNativePlayback(key, seq));
          }
          if (cmd == 'toggleFavorite' && currentSong != null) {
            unawaited(toggleFavorite(currentSong!));
          }
          break;
        case 'trackAutoAdvanced':
          final qIdx = (ev['queueIndex'] as num?)?.toInt() ?? -1;
          if (qIdx >= 0 && qIdx < queue.length && qIdx != currentIndex) {
            final song = queue[qIdx];
            _priorityUpNextQueue.removeWhere((s) => s.id == song.id);
            final seq = ++_trackSeq;
            currentIndex = qIdx;
            positionMs = 0;
            positionMsNotifier.value = 0;
            liveLyricNotifier.value = '';
            currentMasterArtworkUrl = null;
            durationMs = song.durationSec * 1000;
            _lastSampleAtMs = DateTime.now().millisecondsSinceEpoch;
            _lastStatPositionMs = 0;
            _currentTrackAccumulatedSec = 0;
            _currentTrackCountedAsPlay = false;
            _currentTrackReportedOfficial = false;
            currentClimax = null;
            lyrics = ParsedLyrics.empty;
            loadingLyrics = true;
            currentCommentCount = 0;
            _recordTrackInRecentList(song);
            unawaited(persistPlaybackSessionNow());
            unawaited(pluginHub.notifyTrackChanged(song));
            unawaited(_refreshPaletteFor(song.coverUrl));
            unawaited(_enrichMasterArtworkFor(song, seq));
            unawaited(_loadLyricsFor(song, seq));
            unawaited(_loadClimaxFor(song, seq));
            unawaited(_loadCommentCountFor(song, seq));
            unawaited(MeluneNativePlayer.instance.setFavoriteState(isFavorite(song)));
            unawaited(_prefetchUpcomingTracks(seq));
            if (isPersonalFmActive && queue.length - currentIndex <= 2) {
              unawaited(_refillPersonalFm());
            }
            notifyListeners();
          }
          break;
        case 'audioSpec':
          audioSpec = AudioSpecInfo(
            codec: (ev['codec'] ?? '').toString(),
            sampleRate: (ev['sampleRate'] as num?)?.toInt() ?? 0,
            bitDepth: (ev['bitDepth'] as num?)?.toInt() ?? 0,
            bitrateKbps: (ev['bitrateKbps'] as num?)?.toInt() ?? 0,
            channels: (ev['channels'] as num?)?.toInt() ?? 2,
          );
          notifyListeners();
          break;
      }
    });
  }

  @override
  void dispose() {
    unawaited(persistPlaybackSessionNow());
    _persistListeningStats();
    pluginHub.removeListener(notifyListeners);
    _toastTimer?.cancel();
    _sleepTimer?.cancel();
    _startupProbeTimer?.cancel();
    _startupProbeTimer2?.cancel();
    MeluneCoverStore.instance.removeListener(_onCoverStoreChanged);
    _nativeSub?.cancel();
    _downloadEventSub?.cancel();
    positionMsNotifier.dispose();
    liveLyricNotifier.dispose();
    super.dispose();
  }
}

class MeluneAppScope extends InheritedNotifier<MeluneAppState> {
  const MeluneAppScope({
    super.key,
    required MeluneAppState state,
    required super.child,
  }) : super(notifier: state);

  static MeluneAppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<MeluneAppScope>();
    assert(scope != null, 'MeluneAppScope not found in widget tree');
    return scope!.notifier!;
  }

  static MeluneAppState? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<MeluneAppScope>()?.notifier;
  }
}
