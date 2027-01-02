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
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Unified MELUNE v3 Application State:
/// Settings + Multi-Account + Listening Stats + Plugin Hub + Library + Player + Toast.
class MeluneAppState extends ChangeNotifier {
  MeluneAppState() {
    _listenNativePlayerEvents();
    _wirePluginHostCallbacks();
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
  String complianceAcceptedVersion = '';
  String ignoredUpdateVersion = '';
  bool prefsHydrated = false;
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
  int positionMs = 0;
  int durationMs = 0;
  int _lastSampleAtMs = 0;
  int _lastSessionPersistAtMs = 0;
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
    if (existing == null) return;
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
  bool isFavorite(Song? song) {
    if (song == null) return false;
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

  void acceptComplianceDisclaimer(String version) {
    final clean = version.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    complianceAcceptedVersion = clean;
    _savePref((p) => p.setString('v3.complianceAcceptedVersion', clean));
    notifyListeners();
  }

  void ignoreUpdateVersion(String version) {
    final clean = version.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    ignoredUpdateVersion = clean;
    _savePref((p) => p.setString('v3.ignoredUpdateVersion', clean));
    notifyListeners();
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

  Future<void> initialize() async {
    await _loadPersisted();
    // Cold-reattach recovery (#138): if foreground EchoPlaybackService is still actively playing,
    // immediately adopt live playback state so MiniPlayer & progress stay in sync.
    unawaited(_syncLiveServiceSnapshotOnReattach());
    unawaited(MeluneNativeSystem.instance.setScreenOrientation(screenOrientationLock));
    final hasCustomEq = eqBands.any((v) => v.abs() > 0.05);
    if (hasCustomEq) {
      unawaited(MeluneNativePlayer.instance.setEqBands(eqBands));
    }
    if (loudnessLeveling) {
      unawaited(MeluneNativePlayer.instance.setLoudnessLeveling(loudnessLeveling, targetLufs));
    }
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
    unawaited(pluginHub.initialize());
    unawaited(refreshHomeData());
    unawaited(_loadHotSearch());
    unawaited(refreshBlacklist());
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
        }
      } else {
        activeDownloads[id] = Map<String, dynamic>.from(ev);
      }
      notifyListeners();
    });
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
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
      final rawMeta = prefs.getString('v3.stats.songMeta');
      if (rawMeta != null) {
        final decoded = jsonDecode(rawMeta);
        if (decoded is Map) {
          songArchiveMeta = decoded.map(
            (k, v) => MapEntry(k.toString(), Song.fromJson(Map<String, dynamic>.from(v as Map))),
          );
        }
      }

      final rawRecent = prefs.getString('v3.recentPlays');
      if (rawRecent != null) {
        final list = jsonDecode(rawRecent);
        if (list is List) {
          recentPlays = list
              .whereType<Map>()
              .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
              .toList();
        }
      }

      final rawSearch = prefs.getStringList('v3.searchHistory');
      if (rawSearch != null) searchHistory = rawSearch;

      // Restore last playback queue, current song & position so MiniPlayer NEVER vanishes on reopen!
      final rawQueue = prefs.getString('v3.playback.queue');
      if (rawQueue != null && rawQueue.isNotEmpty) {
        final decoded = jsonDecode(rawQueue);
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
          }
        }
      }
    } catch (_) {}
    authHydrated = true;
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

  /// Persists the current playback session immediately (called on pause, track change, lifecycle pause).
  Future<void> persistPlaybackSessionNow() async {
    _lastSessionPersistAtMs = DateTime.now().millisecondsSinceEpoch;
    await _savePref((p) async {
      if (queue.isEmpty || currentSong == null) {
        await p.remove('v3.playback.queue');
        await p.remove('v3.playback.index');
        await p.remove('v3.playback.posMs');
        return;
      }
      final capQueue = queue.length > 200 ? queue.take(200).toList() : queue;
      final safeIdx = currentIndex.clamp(0, capQueue.length - 1);
      await p.setString('v3.playback.queue', jsonEncode(capQueue.map((s) => s.toJson()).toList()));
      await p.setInt('v3.playback.index', safeIdx);
      await p.setInt('v3.playback.posMs', interpolatedPositionMs);
      await p.setInt('v3.playback.durMs', effectiveDurationMs);
      await p.setString('v3.playback.quality', activeQuality.id);
    });
  }

  Future<void> _savePref(Future<void> Function(SharedPreferences p) fn) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await fn(prefs);
    } catch (_) {}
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
    showToast('已关闭空间音效');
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
    st ??= await KugouApi.instance.resolveSongStream(song, preferredQuality);
    st ??= await pluginHub.resolveAudioFromPlugins(song, preferredQuality);
    if (st == null || st.url.isEmpty) {
      showToast('未获取到可下载的音频链接');
      return;
    }
    final parsedLyrics = await KugouApi.instance.fetchSongLyrics(song);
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
      final futures = <Future<void>>[
        KugouApi.instance.getRankList().then((v) {
          if (v.isNotEmpty) rankCharts = v;
        }).catchError((_) {}),
        KugouApi.instance.getNewSongs().then((v) {
          if (v.isNotEmpty) newSongs = v;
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
            if (v.isNotEmpty) dailySongs = v;
          }).catchError((_) {}),
        );
        futures.add(
          KugouApi.instance.getFollowArtistsNewSongs().then((v) {
            if (v.isNotEmpty) followNewSongs = v;
          }).catchError((_) {}),
        );
        futures.add(
          KugouApi.instance.getUserPlaylists().then((pls) async {
            userPlaylists = pls;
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
      notifyListeners();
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

  Future<void> refreshDailyBatch() async {
    if (!isLoggedIn) {
      showToast('请先登录酷狗账号');
      return;
    }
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
      notifyListeners();
    } else {
      showToast('暂未获取到更多新推荐，请稍后重试');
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

  void clearRecentPlays() {
    recentPlays = const [];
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
    if (!res.permissionDenied) {
      localSongs = res.tracks;
      notifyListeners();
      unawaited(MeluneNativePlayer.instance.syncBrowseCatalogs(local: localSongs));
    }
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
    final hashLow = hashes.isNotEmpty ? hashes.first : song.hash.toLowerCase();
    if (hashLow.isEmpty && (song.mixSongId ?? 0) <= 0) return;
    MeluneNativeSystem.instance.haptic('light');

    final wasFav = isFavorite(song);
    if (wasFav) {
      favoriteHashes = Set<String>.from(favoriteHashes)..removeAll(hashes);
      if ((song.mixSongId ?? 0) > 0) {
        favoriteMixSongIds = Set<int>.from(favoriteMixSongIds)..remove(song.mixSongId!);
      }
      if (song.normalizedMatchKey.isNotEmpty) {
        favoriteNameKeys = Set<String>.from(favoriteNameKeys)..remove(song.normalizedMatchKey);
      }
      _updateCachedFavoriteSong(song, add: false);
      showToast('已取消喜欢');
    } else {
      favoriteHashes = Set<String>.from(favoriteHashes)..addAll(hashes);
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
  Future<void> playFromCandidate(AudioSourceCandidate cand, {bool pinSource = false}) async {
    final song = currentSong;
    if (song == null) return;
    final resumePos = interpolatedPositionMs;
    final seq = ++_trackSeq;
    isBuffering = true;
    notifyListeners();
    final st = await pluginHub.resolveAudioCandidate(
      cand,
      preferredQuality,
      expectedDurationSec: song.durationSec,
    );
    if (seq != _trackSeq || st == null || st.url.isEmpty) {
      isBuffering = false;
      showToast('该候选音源解析失败，请尝试其他源');
      notifyListeners();
      return;
    }
    if (pinSource && cand.sourceId.isNotEmpty) {
      pinSourceForSong(song, cand.sourceId);
    }
    activeQuality = st.quality;
    activeStreamIsTrial = false;
    activeStreamSourceLabel = cand.sourceName;
    await MeluneNativePlayer.instance.loadAndPlay(
      url: st.url,
      song: song,
      trackSeq: seq,
      queueIndex: currentIndex,
      startPositionMs: resumePos,
      autoPlay: true,
      headers: st.headers,
      cacheKey: buildAudioCacheKey(
        song,
        st.quality,
        isTrial: st.isTrial,
        sourceLabel: cand.sourceName,
      ),
      allowDefaultCacheKey: false,
    );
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

    if (resolved == null) {
      final preferPluginFirst = audioSourcePriority.isNotEmpty && audioSourcePriority.first != 'kugou';
      if (preferPluginFirst) {
        resolved = await pluginHub.resolveAudioFromPlugins(song, quality);
      }
      resolved ??= await KugouApi.instance.resolveSongStream(song, quality);
      if (resolved == null || resolved.isTrial) {
        final pluginResolved = await pluginHub.resolveAudioFromPlugins(song, quality);
        if (pluginResolved != null) resolved = pluginResolved;
      }
    }
    return resolved;
  }

  /// Concurrently pre-resolves up to the next 2 tracks (including hashless plugin tracks)
  /// and pushes them to native ExoPlayer Media3 queue + SimpleCache pre-cacher so background
  /// & screen-off playback transitions gaplessly without stalling (Fixes #131).
  Future<void> _prefetchUpcomingTracks(int seq) async {
    if (queue.length <= 1 || playMode == PlayMode.repeatOne) return;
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
    if (candidates.isEmpty) return;

    final resolvedList = await Future.wait(
      candidates.map((c) async {
        try {
          final st = await _resolvePlayableStream(c.song, preferredQuality);
          if (st == null || st.url.isEmpty) return null;
          final mergedHeaders = <String, String>{
            ...?c.song.streamHeaders,
            ...?st.headers,
          };
          final prefCacheKey = buildAudioCacheKey(
            c.song,
            st.quality,
            isTrial: st.isTrial,
            sourceLabel: st.sourceLabel,
          );
          return <String, dynamic>{
            'url': st.url,
            'queueIndex': c.queueIndex,
            'cacheKey': ?prefCacheKey,
            'songId': c.song.id,
            'hash': c.song.hash,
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
    if (seq != _trackSeq) return;
    final valid = resolvedList.whereType<Map<String, dynamic>>().toList();
    if (valid.isNotEmpty) {
      unawaited(MeluneNativePlayer.instance.syncUpcomingTracks(valid));
    }
  }

  Future<void> playAtIndex(int idx, {int startPositionMs = 0, bool autoPlay = true}) async {
    if (idx < 0 || idx >= queue.length) return;
    final song = queue[idx];
    final shouldCrossfade = !_needsColdResumeLoad &&
        isPlaying &&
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
    if (resolved.isTrial) {
      showToast('当前为试听片段，登录 VIP 账号或点 ··· 换源畅听完整版');
    }

    final streamCacheKey = buildAudioCacheKey(
      song,
      resolved.quality,
      isTrial: resolved.isTrial,
      sourceLabel: resolved.sourceLabel,
    );
    if (shouldCrossfade) {
      final manualFadeMs = switch (transitionMode) {
        'gapless' => 550,
        'fade' => transitionDurationMs.clamp(750, 3500),
        'rhythm' => transitionDurationMs.clamp(700, 2800),
        _ => transitionDurationMs.clamp(650, 2600),
      };
      await MeluneNativePlayer.instance.loadTrackWithCrossfade(
        url: resolved.url,
        song: song,
        trackSeq: seq,
        queueIndex: idx,
        fadeDurationMs: manualFadeMs,
        autoPlay: autoPlay,
        headers: resolved.headers,
        cacheKey: streamCacheKey,
        allowDefaultCacheKey: false,
      );
    } else {
      await MeluneNativePlayer.instance.loadAndPlay(
        url: resolved.url,
        song: song,
        trackSeq: seq,
        queueIndex: idx,
        startPositionMs: startPositionMs,
        autoPlay: autoPlay,
        headers: resolved.headers,
        cacheKey: streamCacheKey,
        allowDefaultCacheKey: false,
      );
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
    await MeluneNativePlayer.instance.loadAndPlay(
      url: resolved.url,
      song: song,
      trackSeq: seq,
      queueIndex: currentIndex,
      startPositionMs: resumePos,
      autoPlay: wasPlaying,
      headers: resolved.headers,
      cacheKey: buildAudioCacheKey(
        song,
        resolved.quality,
        isTrial: resolved.isTrial,
        sourceLabel: resolved.sourceLabel,
      ),
      allowDefaultCacheKey: false,
    );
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

  Future<void> nextTrack() async {
    if (queue.isEmpty) return;
    MeluneNativeSystem.instance.haptic('light');
    final nextIdx = resolveNextTrackIndex();
    if (nextIdx >= 0) {
      await playAtIndex(nextIdx);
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
      notifyListeners();
      return;
    }
    final extracted = await CoverPaletteExtractor.extractFromUrl(coverUrl);
    fluidColors = extracted;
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
    _savePref((p) async {
      await p.setString(
        'v3.recentPlays',
        jsonEncode(recentPlays.take(50).map((e) => e.toJson()).toList()),
      );
    });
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
      await p.setString('v3.stats.songMeta', jsonEncode(trimmedMeta));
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
              unawaited(nextTrack());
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
        case 'mediaCommand':
          final cmd = ev['command']?.toString() ?? '';
          if (cmd == 'next') unawaited(nextTrack());
          if (cmd == 'previous') unawaited(previousTrack());
          if (cmd == 'startPersonalFm') unawaited(playPersonalFm());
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
