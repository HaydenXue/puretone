import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/kugou/kugou_crypto.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const kOfficialPluginRegistryUrl =
    'https://raw.githubusercontent.com/HaydenXue/melune-plugins/main/melune-registry.json';

/// Plugins whose capabilities are natively built into MELUNE v3.0 core.
/// NOTE: `melune-song-download` lives in `xhd796626-cloud/music-ext-lab`;
/// `melune-lyric-cleaner` (enhanced AMLL TTML / Trad-Simp / Kana-Jyutping / regex rules)
/// stays installable from the official store while v3 keeps basic built-in purification!
const Set<String> kV3BuiltInPluginIds = <String>{
  'melune-local-music',
  'melune-playlist-import',
  'melune-connect',
  'melune-listen-together',
  'melune-motion-cover',
  'melune-audio-match',
};

const kChinaMirrorPrefixes = <String>[
  'https://ghproxy.net/',
  'https://gh-proxy.com/',
  '',
  'https://ghfast.top/',
];

@immutable
class PluginInstallResult {
  const PluginInstallResult({
    required this.ok,
    required this.message,
    this.shaMismatch = false,
    this.expectedSha = '',
    this.actualSha = '',
  });

  final bool ok;
  final String message;
  final bool shaMismatch;
  final String expectedSha;
  final String actualSha;
}

@immutable
class MelunePluginManifest {
  const MelunePluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.author,
    required this.description,
    required this.sha256,
    this.tagline = '',
    this.category = 'utility',
    this.downloadUrl = '',
    this.entrySurface = 'none',
    this.presentation = 'page',
    this.icon = '',
    this.minAppVersion = '',
    this.schemaVersion = 1,
    this.permissions = const [],
    this.hostPermissions = const [],
    this.platforms = const [],
    this.v2Capabilities = const [],
    this.featured = false,
  });

  final String id;
  final String name;
  final String version;
  final String author;
  final String description;
  final String sha256;
  final String tagline;
  final String category;
  final String downloadUrl;
  final String entrySurface;
  final String presentation;
  final String icon;
  final String minAppVersion;
  final int schemaVersion;
  final List<String> permissions;
  final List<String> hostPermissions;
  final List<String> platforms;
  final List<String> v2Capabilities;
  final bool featured;

  /// Normalized 4-category bucket matching MELUNE v2.9.1 PluginHubTab:
  /// `source` | `visual` | `utility` | `account`
  String get normalizedCategory {
    final c = category.toLowerCase();
    final lowId = id.toLowerCase();
    if (c.contains('source') || c.contains('audio') || lowId.contains('source') || lowId.contains('radio') || lowId.contains('media-server') || lowId.contains('omni') || lowId.contains('unblock')) {
      return 'source';
    }
    if (c.contains('lyric') || c.contains('visual') || c.contains('stage') || lowId.contains('lyric') || lowId.contains('cover') || lowId.contains('folia') || lowId.contains('amll')) {
      return 'visual';
    }
    if (c.contains('account') || c.contains('vip') || c.contains('checkin') || lowId.contains('checkin') || lowId.contains('vip') || lowId.contains('team')) {
      return 'account';
    }
    return 'utility';
  }

  Map<String, dynamic> toJson() => {
    'protocol': 'melune-ext/v1',
    'id': id,
    'name': name,
    'version': version,
    'author': author,
    'description': description,
    'sha256': sha256,
    'tagline': tagline,
    'category': category,
    'downloadUrl': downloadUrl,
    'entrySurface': entrySurface,
    'presentation': presentation,
    if (icon.isNotEmpty) 'icon': icon,
    if (minAppVersion.isNotEmpty) 'minAppVersion': minAppVersion,
    'schemaVersion': schemaVersion,
    'permissions': permissions,
    'hostPermissions': hostPermissions,
    'platforms': platforms,
    'v2Capabilities': v2Capabilities,
    'featured': featured,
  };

  factory MelunePluginManifest.fromJson(Map<String, dynamic> j) => MelunePluginManifest(
    id: (j['id'] ?? '').toString().trim(),
    name: (j['name'] ?? '').toString().trim(),
    version: (j['version'] ?? '1.0.0').toString().trim(),
    author: (j['author'] ?? 'Community').toString().trim(),
    description: (j['description'] ?? '').toString().trim(),
    sha256: (j['sha256'] ?? '').toString().trim().toLowerCase(),
    tagline: (j['tagline'] ?? '').toString().trim(),
    category: (j['category'] ?? 'utility').toString().trim(),
    downloadUrl: (j['downloadUrl'] ?? '').toString().trim(),
    entrySurface: (j['entrySurface'] ?? 'none').toString().trim(),
    presentation: (j['presentation'] ?? 'page').toString().trim(),
    icon: (j['icon'] ?? '').toString().trim(),
    minAppVersion: (j['minAppVersion'] ?? '').toString().trim(),
    schemaVersion: (j['schemaVersion'] as num?)?.toInt() ?? 1,
    permissions: (j['permissions'] is List)
        ? (j['permissions'] as List).map((e) => e.toString()).toList()
        : const [],
    hostPermissions: (j['hostPermissions'] is List)
        ? (j['hostPermissions'] as List).map((e) => e.toString()).toList()
        : const [],
    platforms: (j['platforms'] is List)
        ? (j['platforms'] as List).map((e) => e.toString()).toList()
        : const [],
    v2Capabilities: (j['v2Capabilities'] is List)
        ? (j['v2Capabilities'] as List).map((e) => e.toString()).toList()
        : const [],
    featured: j['featured'] == true,
  );
}

class InstalledMelunePlugin {
  InstalledMelunePlugin({
    required this.manifest,
    required this.code,
    this.enabled = true,
    this.pinned = false,
    this.pinnedLibrary = false,
    this.sourceName = '官方插件库',
    this.loaded = false,
    this.hasPanel = false,
    this.hasAudioResolver = false,
    this.hasLyricFilter = false,
    this.hasLyricProvider = false,
    this.hasSearchProvider = false,
    this.hasSourceWorkspace = false,
    this.hasMediaDownloader = false,
    this.hasLandscapeStage = false,
    this.hasLyricStyle = false,
    this.hasDeviceConnect = false,
    this.hasListenTogether = false,
    this.hasAudioEffect = false,
    this.hasLaunchHook = false,
    this.searchProviders = const [],
    this.landscapeStages = const [],
    this.badgeText = '',
    this.lastError = '',
  });

  final MelunePluginManifest manifest;
  final String code;
  bool enabled;
  bool pinned;
  bool pinnedLibrary;
  final String sourceName;
  bool loaded;
  bool hasPanel;
  bool hasAudioResolver;
  bool hasLyricFilter;
  bool hasLyricProvider;
  bool hasSearchProvider;
  bool hasSourceWorkspace;
  bool hasMediaDownloader;
  bool hasLandscapeStage;
  bool hasLyricStyle;
  bool hasDeviceConnect;
  bool hasListenTogether;
  bool hasAudioEffect;
  bool hasLaunchHook;
  List<Map<String, dynamic>> searchProviders;
  List<Map<String, dynamic>> landscapeStages;
  String badgeText;
  String lastError;
  final List<String> logs = [];

  void addLog(String msg) {
    final now = DateTime.now();
    final ts = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    logs.insert(0, '[$ts] $msg');
    if (logs.length > 60) logs.removeLast();
  }

  Map<String, dynamic> toStorageJson() => {
    'manifest': manifest.toJson(),
    'code': code,
    'enabled': enabled,
    'pinned': pinned,
    'pinnedLibrary': pinnedLibrary,
    'sourceName': sourceName,
  };

  factory InstalledMelunePlugin.fromStorageJson(Map<String, dynamic> j) =>
      InstalledMelunePlugin(
        manifest: MelunePluginManifest.fromJson(
          Map<String, dynamic>.from(j['manifest'] as Map),
        ),
        code: (j['code'] ?? '').toString(),
        enabled: j['enabled'] != false,
        pinned: j['pinned'] == true,
        pinnedLibrary: j['pinnedLibrary'] == true,
        sourceName: (j['sourceName'] ?? '官方插件库').toString(),
      );
}

class PluginRegistrySource {
  PluginRegistrySource({
    required this.url,
    required this.name,
    this.isOfficial = false,
    this.plugins = const [],
    this.error = '',
  });

  final String url;
  String name;
  final bool isOfficial;
  List<MelunePluginManifest> plugins;
  String error;
}

/// Complete `melune-ext/v1` Plugin Hub backed by Android headless V8 JS Sandbox (`MelunePluginJsEngine`).
class MelunePluginHub extends ChangeNotifier {
  MelunePluginHub();

  static const _channel = MethodChannel('com.xhd2005.puretone.v3/plugin_js');
  static const _installedKey = 'melune_v3.plugins.installed.v1';
  static const _registriesKey = 'melune_v3.plugins.registries.v1';
  static const _safeModeKey = 'melune_v3.plugins.safeMode.v1';
  static const _devModeKey = 'melune_v3.plugins.devMode.v1';

  static bool isBuiltInV3Plugin(String id) =>
      kV3BuiltInPluginIds.contains(id.trim().toLowerCase());

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 20);

  List<InstalledMelunePlugin> installed = [];
  List<PluginRegistrySource> registries = [
    PluginRegistrySource(
      url: kOfficialPluginRegistryUrl,
      name: '弥音官方扩展商店',
      isOfficial: true,
    ),
  ];
  bool loadingStore = false;
  bool safeMode = false;
  bool developerMode = false;
  String? busyPluginId;
  StreamSubscription<Map<String, dynamic>>? _downloadSub;

  // Host bridge callbacks wired by MeluneAppState
  AccountProfile? Function()? getActiveAccount;
  List<AccountProfile> Function()? listAccounts;
  Song? Function()? getCurrentTrack;
  bool Function()? isPlaying;
  List<String> Function()? getAudioSourcePriority;
  Future<void> Function(List<Song> tracks, int startIndex)? playTracks;
  Future<void> Function()? pausePlayback;
  Future<void> Function(Song song)? favoriteTrack;
  Future<List<PlaylistSummary>> Function()? listUserPlaylists;
  Future<void> Function()? refreshPlaylists;
  Future<void> Function()? refreshAccount;
  List<LocalCustomPlaylist> Function()? listLocalPlaylists;
  Future<LocalCustomPlaylist> Function(String name, {String intro})? createLocalPlaylist;
  Future<int> Function(String playlistId, List<Song> songs)? addTracksToLocalPlaylist;
  Future<void> Function(String playlistId, String songKey)? removeTrackFromLocalPlaylist;
  void Function(String pluginId)? onOpenPanelRequested;
  void Function(Map<String, dynamic> opts)? onOpenPlaylistRequested;
  void Function(String target, Map<String, dynamic> opts)? onOpenHostWorkbenchRequested;
  void Function(String url)? onArtworkOverrideRequested;
  void Function()? onReloadLyricsRequested;
  Future<Map<String, dynamic>> Function(List<double> bands, String? presetId)? onSetEqBands;
  Map<String, dynamic> Function()? getEqState;
  Future<Map<String, dynamic>> Function()? onResetEq;
  Map<String, dynamic> Function()? getConnectStatus;
  Map<String, dynamic> Function()? getListenTogetherStatus;
  Future<Map<String, dynamic>> Function(String action, Map<String, dynamic> payload)? onConnectAction;
  Future<Map<String, dynamic>> Function(String action, Map<String, dynamic> payload)? onListenTogetherAction;
  void Function(String msg)? showToast;

  int panelRefreshTick = 0;

  void bumpPanelRefresh() {
    panelRefreshTick++;
    notifyListeners();
  }

  /// Android runs headless V8 (`MelunePluginJsEngine.kt`); Windows runs native embedded
  /// QuickJS-ng (`plugin_js_engine.cpp`) on the exact same `melune-ext/v1` channel contract!
  bool get isSandboxAvailable =>
      !kIsWeb &&
      (Platform.isAndroid || MeluneEditionConfig.isHarmonyOs);

  bool get hasAnyLandscapeStagePlugin =>
      !safeMode && installed.any((p) => p.enabled && p.hasLandscapeStage);

  bool get hasMediaDownloader =>
      !safeMode && installed.any((p) => p.enabled && p.hasMediaDownloader);

  InstalledMelunePlugin? get activeMediaDownloaderPlugin => safeMode
      ? null
      : installed.where((p) => p.enabled && p.hasMediaDownloader).firstOrNull;

  /// Enqueues tracks directly into an installed `melune-song-download` / media-downloader plugin.
  Future<bool> enqueueMediaDownload(
    List<Song> songs, {
    String playlistName = '',
  }) async {
    if (!hasMediaDownloader || songs.isEmpty) {
      showToast?.call('请先从扩展源安装并启用「歌曲下载」插件');
      return false;
    }
    final payloadSongs = songs
        .map((s) => {
              ...s.toJson(),
              'duration': s.durationSec,
              'cover': s.coverUrl,
              'album_id': s.albumId ?? '',
              'mixsongid': s.mixSongId ?? 0,
            })
        .toList();
    final raw = await _safeInvoke<String>('enqueueMediaDownload', {
      'songs': payloadSongs,
      'playlistName': playlistName,
    });
    if (raw != null && raw.isNotEmpty) {
      try {
        final dec = jsonDecode(raw);
        if (dec is Map && dec['ok'] == true) {
          showToast?.call(
            songs.length == 1
                ? '已加入下载插件队列：${songs.first.title}'
                : '已加入下载插件队列（共 ${songs.length} 首）',
          );
          return true;
        }
        if (dec is Map && (dec['error'] ?? '').toString().isNotEmpty) {
          showToast?.call(dec['error'].toString());
        }
      } catch (_) {}
    }
    return false;
  }

  List<Map<String, dynamic>> get activeLandscapeStages {
    if (safeMode) return const [];
    final out = <Map<String, dynamic>>[];
    for (final p in installed) {
      if (p.enabled && p.hasLandscapeStage) {
        out.addAll(p.landscapeStages);
      }
    }
    return out;
  }

  List<InstalledMelunePlugin> get activeAudioResolvers => safeMode
      ? const []
      : installed.where((p) => p.enabled && p.hasAudioResolver).toList(growable: false);

  List<InstalledMelunePlugin> get activeSearchPlugins => safeMode
      ? const []
      : installed.where((p) => p.enabled && p.hasSearchProvider).toList(growable: false);

  List<InstalledMelunePlugin> get activeWorkspacePlugins => safeMode
      ? const []
      : installed.where((p) => p.enabled && p.hasSourceWorkspace).toList(growable: false);

  List<InstalledMelunePlugin> get pinnedPlugins => safeMode
      ? const []
      : installed.where((p) => p.enabled && p.pinned).toList(growable: false);

  List<InstalledMelunePlugin> get pinnedLibraryPlugins => safeMode
      ? const []
      : installed.where((p) => p.enabled && p.pinnedLibrary).toList(growable: false);

  /// Plugins embedded directly inside `音效与音质 -> 均衡器` (e.g. `melune-autoeq`)
  /// so they NEVER clutter Home with a standalone plugin page!
  static bool isAudioFxEmbeddedPlugin(MelunePluginManifest m) {
    final id = m.id.trim().toLowerCase();
    final surf = m.entrySurface.trim().toLowerCase();
    return id == 'melune-autoeq' ||
        surf == 'audio_fx' ||
        surf == 'audiofx' ||
        surf == 'eq';
  }

  bool get hasAutoEqPlugin =>
      !safeMode &&
      installed.any((p) => p.enabled && isAudioFxEmbeddedPlugin(p.manifest));

  List<InstalledMelunePlugin> get activePanelPlugins => safeMode
      ? const []
      : installed
          .where(
            (p) =>
                p.enabled &&
                (p.hasPanel || p.loaded) &&
                !isAudioFxEmbeddedPlugin(p.manifest),
          )
          .toList(growable: false);

  bool isInstalled(String id) => installed.any((p) => p.manifest.id == id);

  MelunePluginManifest? availableUpdateFor(String pluginId) {
    final cur = installed.where((p) => p.manifest.id == pluginId).firstOrNull;
    if (cur == null) return null;
    for (final reg in registries) {
      for (final m in reg.plugins) {
        if (m.id == pluginId && m.version != cur.manifest.version && m.downloadUrl.isNotEmpty) {
          return m;
        }
      }
    }
    return null;
  }

  int get availableUpdatesCount =>
      installed.where((p) => availableUpdateFor(p.manifest.id) != null).length;

  Future<void> initialize() async {
    _channel.setMethodCallHandler(_handleHostCallback);
    await _loadPersisted();
    // Auto-migrate legacy built-in plugins with a clear notice (never silently vanish!)
    final legacyBuiltIns = installed
        .where((p) => isBuiltInV3Plugin(p.manifest.id))
        .toList();
    if (legacyBuiltIns.isNotEmpty) {
      final names = legacyBuiltIns.map((p) => p.manifest.name).take(3).join('、');
      installed.removeWhere((p) => isBuiltInV3Plugin(p.manifest.id));
      await _persist();
      for (final p in legacyBuiltIns) {
        unawaited(_safeInvoke('unloadPlugin', {'id': p.manifest.id}));
      }
      showToast?.call('「$names」已升级为弥音 v3 原生内置能力，第三方插件完整保留');
    }
    await syncRuntimeSnapshot();
    _downloadSub?.cancel();
    _downloadSub = MeluneNativeSystem.instance.downloadEvents.listen((ev) {
      if (ev['kind'] == 'audio') {
        unawaited(_safeInvoke('dispatchDownloadProgress', {'event': ev}));
      }
    });
    if (!safeMode) {
      for (final p in installed) {
        if (p.enabled) {
          await _activateInSandbox(p);
        }
      }
      unawaited(_safeInvoke('runLaunchHooks'));
    }
    notifyListeners();
  }

  Future<T?> _safeInvoke<T>(String method, [Map<String, dynamic>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('[MelunePluginHub] $method failed: $e');
      return null;
    }
  }

  /// Syncs active account, accounts list, current track & playing state to Kotlin's
  /// AtomicReference snapshot so JS plugins calling synchronous `ctx.kugou.getActiveAccount()` /
  /// `ctx.player.getCurrentTrack()` / `ctx.player.isPlaying()` NEVER receive a Promise!
  Future<void> syncRuntimeSnapshot() async {
    final acc = getActiveAccount?.call();
    final accs = listAccounts?.call() ?? const [];
    final track = getCurrentTrack?.call();
    final playing = isPlaying?.call() ?? false;
    await _safeInvoke('updateRuntimeSnapshot', {
      'activeAccountJson': acc != null
          ? jsonEncode({
              'userid': acc.userid,
              'nickname': acc.nickname,
              'avatar': acc.avatarUrl,
              'avatarUrl': acc.avatarUrl,
              'vipType': acc.vipType,
              'isVip': acc.isVip,
              'vipExpireText': acc.vipExpireText,
              'tvipEndTime': acc.vipExpireText,
            })
          : 'null',
      'accountsJson': jsonEncode(
        accs
            .map((a) => {
                  'userid': a.userid,
                  'nickname': a.nickname,
                  'avatar': a.avatarUrl,
                  'vipType': a.vipType,
                  'isVip': a.isVip,
                  'tvipEndTime': a.vipExpireText,
                })
            .toList(),
      ),
      'currentTrackJson': track != null ? jsonEncode(track.toJson()) : 'null',
      'isPlaying': playing,
      if (getConnectStatus != null)
        'connectStatusJson': jsonEncode(getConnectStatus!()),
      if (getListenTogetherStatus != null)
        'listenTogetherStatusJson': jsonEncode(getListenTogetherStatus!()),
    });
  }

  Future<void> notifyTrackChanged(Song? song) async {
    await syncRuntimeSnapshot();
    if (safeMode || song == null) return;
    unawaited(_safeInvoke('dispatchTrackChange', {
      'track': song.toJson(),
      'trackJson': jsonEncode(song.toJson()),
    }));
  }

  Future<void> notifyAuthLoggedIn(String userid) async {
    await syncRuntimeSnapshot();
    if (safeMode) return;
    unawaited(_safeInvoke('dispatchAuthLogin', {'userid': userid}));
  }

  Future<dynamic> _handleHostCallback(MethodCall call) async {
    if (call.method != 'hostBridgeCall') return null;
    final args = Map<String, dynamic>.from(call.arguments as Map);
    final pluginId = (args['pluginId'] ?? '').toString();
    final method = (args['method'] ?? '').toString();
    final rawJson = (args['argsJson'] ?? '{}').toString();
    final payload = jsonDecode(rawJson) is Map
        ? Map<String, dynamic>.from(jsonDecode(rawJson) as Map)
        : <String, dynamic>{};

    final pluginRec = installed.where((p) => p.manifest.id == pluginId).firstOrNull;

    switch (method) {
      case 'log':
        pluginRec?.addLog((payload['message'] ?? payload['text'] ?? '').toString());
        return true;
      case 'showToast':
        showToast?.call((payload['message'] ?? '').toString());
        return true;
      case 'haptic':
        await MeluneNativeSystem.instance.haptic((payload['style'] ?? 'light').toString());
        return true;
      case 'setBadge':
        if (pluginRec != null) {
          final b = payload['badge'];
          pluginRec.badgeText = b is Map ? (b['text'] ?? '').toString() : (b?.toString() ?? '');
          notifyListeners();
        }
        return true;
      case 'ui.copy':
        await Clipboard.setData(ClipboardData(text: (payload['text'] ?? '').toString()));
        return true;
      case 'ui.refreshPanel':
        panelRefreshTick++;
        notifyListeners();
        return true;
      case 'lyrics.reloadCurrent':
        onReloadLyricsRequested?.call();
        return true;
      case 'ui.openPanel':
        final targetId = (payload['pluginId'] ?? payload['id'] ?? pluginId).toString();
        if (targetId.isNotEmpty) onOpenPanelRequested?.call(targetId);
        return true;
      case 'ui.openPlaylist':
        onOpenPlaylistRequested?.call(payload);
        return true;
      case 'ui.openHostWorkbench':
        final target = (payload['target'] ?? payload['name'] ?? '').toString().trim();
        if (onOpenHostWorkbenchRequested != null && target.isNotEmpty) {
          onOpenHostWorkbenchRequested!(target, payload);
        } else {
          showToast?.call('正在打开内置工作台…');
        }
        return true;
      case 'auth.openWebLogin':
        return MeluneNativeSystem.instance.openWebLogin(payload);
      case 'crypto.md5Hex':
        return KugouCrypto.md5Hex((payload['text'] ?? '').toString());
      case 'crypto.sha256Hex':
        return KugouCrypto.sha256Hex((payload['text'] ?? '').toString());
      case 'kugou.callRoute':
        final targetUid = (payload['userid'] ??
                (payload['options'] is Map ? (payload['options'] as Map)['userid'] : null) ??
                '')
            .toString()
            .trim();
        AccountProfile? authOverride;
        if (targetUid.isNotEmpty) {
          authOverride = (listAccounts?.call() ?? const [])
              .where((a) => a.userid == targetUid)
              .firstOrNull;
        }
        return KugouApi.instance.callPluginRoute(
          (payload['route'] ?? '').toString(),
          payload['params'] is Map
              ? Map<String, dynamic>.from(payload['params'] as Map)
              : const {},
          authOverride: authOverride,
        );
      case 'kugou.searchSongs':
        final songs = await KugouApi.instance.searchSongs(
          (payload['keyword'] ?? '').toString(),
          page: (payload['page'] as num?)?.toInt() ?? 1,
          pageSize: (payload['pagesize'] as num?)?.toInt() ?? 15,
        );
        return {'songs': songs.map((s) => s.toJson()).toList(), 'total': songs.length};
      case 'kugou.refreshAccount':
        await refreshAccount?.call();
        await syncRuntimeSnapshot();
        return true;
      case 'kugou.refreshPlaylists':
        await refreshPlaylists?.call();
        return true;
      case 'kugou.listUserPlaylists':
        final pls = await listUserPlaylists?.call() ?? const [];
        return pls
            .map((p) => {
                  'id': p.id,
                  'listId': p.listId,
                  'globalCollectionId': p.globalCollectionId,
                  'name': p.name,
                  'trackCount': p.songCount,
                  'isFavorite': p.isFavorite,
                  'isOwner': !p.isCollected,
                  'isCollected': p.isCollected,
                })
            .toList();
      case 'kugou.createPlaylist':
        final name = (payload['name'] ?? '').toString().trim();
        if (name.isEmpty) return {'ok': false, 'message': '歌单名不能为空'};
        final res = await KugouApi.instance.createPlaylist(
          name,
          isPrivate: payload['isPrivate'] == true,
        );
        if (res.ok) await refreshPlaylists?.call();
        final created = (await listUserPlaylists?.call() ?? const [])
            .where((p) => p.name == name)
            .firstOrNull;
        return {
          'ok': res.ok,
          'message': res.message,
          'listId': created?.listId,
          'id': created?.id,
          'globalCollectionId': created?.globalCollectionId ?? '',
        };
      case 'kugou.addTracksToPlaylist':
        final listId = int.tryParse('${payload['listId'] ?? payload['listid'] ?? ''}') ?? 0;
        final rawSongs = payload['songs'] ?? payload['tracks'];
        if (listId <= 0 || rawSongs is! List) return {'ok': false, 'added': 0};
        var added = 0;
        for (final item in rawSongs.whereType<Map>()) {
          final s = KugouApi.fromPluginTrack(Map<String, dynamic>.from(item));
          if (s.hash.isNotEmpty && await KugouApi.instance.addSongToPlaylist(listId, s)) {
            added++;
          }
        }
        return {'ok': added > 0, 'added': added};
      case 'kugou.getPlaylistTracks':
        final gid = (payload['globalCollectionId'] ?? payload['id'] ?? '').toString();
        final listId = int.tryParse('${payload['listId'] ?? ''}');
        final res = await KugouApi.instance.fetchAllPlaylistTracks(
          globalCollectionId: gid,
          listId: listId,
          isOwner: payload['isOwner'] != false,
          maxPages: 10,
        );
        return {'songs': res.songs.map((s) => s.toJson()).toList(), 'total': res.total};
      case 'kugou.getSongUrl':
      case 'kugou.resolveTrackDownload':
        final rawSong = payload['song'] is Map ? Map<String, dynamic>.from(payload['song'] as Map) : payload;
        final song = KugouApi.fromPluginTrack(rawSong);
        final q = AudioQuality.fromId(payload['quality']?.toString());
        final st = await KugouApi.instance.resolveSongStream(song, q);
        if (st == null) return null;
        return {
          'url': st.url,
          'quality': st.quality.apiValue,
          'isTrial': st.isTrial,
          'durationMs': st.durationMs,
          'ext': st.quality == AudioQuality.flac || st.quality == AudioQuality.hiRes ? 'flac' : 'mp3',
        };
      case 'kugou.fetchFormattedLyrics':
        final rawSong = payload['song'] is Map ? Map<String, dynamic>.from(payload['song'] as Map) : payload;
        final song = KugouApi.fromPluginTrack(rawSong);
        final parsed = await KugouApi.instance.fetchSongLyrics(song);
        if (parsed.lines.isEmpty) return '';
        return parsed.lines.map((l) {
          final m = (l.startMs ~/ 60000).toString().padLeft(2, '0');
          final s = ((l.startMs % 60000) ~/ 1000).toString().padLeft(2, '0');
          final cs = ((l.startMs % 1000) ~/ 10).toString().padLeft(2, '0');
          return '[$m:$s.$cs]${l.text}';
        }).join('\n');
      case 'kugou.resolveSongEffectUrl':
        final rawSong = payload['song'] is Map ? Map<String, dynamic>.from(payload['song'] as Map) : const <String, dynamic>{};
        final song = KugouApi.fromPluginTrack(rawSong);
        final eff = (payload['effectId'] ?? '').toString();
        final st = await KugouApi.instance.resolveSongEffectUrl(song, eff);
        return st != null ? {'url': st.url, 'audioTrackIndex': st.audioTrackIndex} : null;
      case 'kugou.getActiveAccount':
        final acc = getActiveAccount?.call();
        if (acc == null) return null;
        return {
          'userid': acc.userid,
          'nickname': acc.nickname,
          'avatar': acc.avatarUrl,
          'avatarUrl': acc.avatarUrl,
          'vipType': acc.vipType,
          'isVip': acc.isVip,
          'vipExpireText': acc.vipExpireText,
          'tvipEndTime': acc.vipExpireText,
        };
      case 'kugou.listAccounts':
        final list = listAccounts?.call() ?? const [];
        return list
            .map((a) => {
                  'userid': a.userid,
                  'nickname': a.nickname,
                  'vipType': a.vipType,
                  'isVip': a.isVip,
                  'tvipEndTime': a.vipExpireText,
                })
            .toList();
      case 'kugou.claimDayVip':
        return KugouApi.instance.claimDayVip((payload['receiveDay'] ?? '').toString());
      case 'kugou.upgradeDayVip':
        return KugouApi.instance.upgradeDayVip();
      case 'kugou.claimConceptAd':
        return KugouApi.instance.claimConceptAd();
      case 'player.getCurrentTrack':
        return getCurrentTrack?.call()?.toJson();
      case 'player.isPlaying':
        return isPlaying?.call() ?? false;
      case 'player.pause':
        await pausePlayback?.call();
        return true;
      case 'player.favoriteTrack':
        if (payload['song'] is Map) {
          final s = KugouApi.fromPluginTrack(
            Map<String, dynamic>.from(payload['song'] as Map),
            defaultPluginId: pluginId,
          );
          await favoriteTrack?.call(s);
          return true;
        }
        return false;
      case 'player.setArtworkOverride':
        onArtworkOverrideRequested?.call((payload['url'] ?? '').toString().trim());
        return true;
      case 'audio.setEqBands':
        final rawBands = payload['bands'];
        if (rawBands is List && rawBands.length == 10 && onSetEqBands != null) {
          final parsed = rawBands
              .map((e) => ((e as num?)?.toDouble() ?? 0.0).clamp(-12.0, 12.0))
              .toList();
          final presetId = payload['presetId']?.toString();
          return await onSetEqBands!(parsed, presetId);
        }
        return {'ok': false, 'error': '需要 10 段均衡器增益数组'};
      case 'audio.getEqState':
        return getEqState?.call() ??
            {'presetId': 'flat', 'bands': List<double>.filled(10, 0.0)};
      case 'audio.resetEq':
        if (onResetEq != null) return await onResetEq!();
        return {'ok': true, 'presetId': 'flat', 'bands': List<double>.filled(10, 0.0)};
      case 'connect.activate':
      case 'connect.deactivate':
      case 'connect.syncLanStatsNow':
      case 'connect.syncLanPluginsNow':
      case 'connect.syncWebDavFullNow':
      case 'connect.scanQrCode':
        if (onConnectAction != null) {
          return await onConnectAction!(method.substring('connect.'.length), payload);
        }
        return {'ok': false};
      case 'listenTogether.joinRoomById':
      case 'listenTogether.leaveRoom':
        if (onListenTogetherAction != null) {
          return await onListenTogetherAction!(
            method.substring('listenTogether.'.length),
            payload,
          );
        }
        return {'ok': false};
      case 'player.playTracks':
        final rawTracks = payload['tracks'];
        if (rawTracks is List && rawTracks.isNotEmpty) {
          final songs = rawTracks
              .whereType<Map>()
              .map((m) => KugouApi.fromPluginTrack(Map<String, dynamic>.from(m), defaultPluginId: pluginId))
              .toList();
          final idx = (payload['startIndex'] as num?)?.toInt() ?? 0;
          await playTracks?.call(songs, idx);
        }
        return true;
      case 'media.checkPermission':
        return MeluneNativeSystem.instance.hasAudioPermission();
      case 'media.requestPermission':
        return MeluneNativeSystem.instance.requestAudioPermission();
      case 'media.pickFolder':
        final pick = await MeluneNativeSystem.instance.pickLocalAudioFolder();
        return {'cancelled': pick.cancelled, 'treeUri': pick.treeUri, 'uri': pick.treeUri, 'label': pick.label};
      case 'media.openFolder':
        return MeluneNativeSystem.instance.openFolder(payload['path']?.toString());
      case 'media.scanLocalAudio':
        final folders = payload['folderUris'] is List
            ? (payload['folderUris'] as List).map((e) => e.toString()).toList()
            : null;
        final res = await MeluneNativeSystem.instance.scanLocalAudio(folderUris: folders);
        return {
          'permissionDenied': res.permissionDenied,
          'tracks': res.rawTracks,
        };
      case 'media.downloadAudioFile':
        return MeluneNativeSystem.instance.downloadAudioFile(payload);
      case 'media.cancelAudioDownload':
        await MeluneNativeSystem.instance.cancelAudioDownload((payload['taskId'] ?? '').toString());
        return {'cancelled': true};
      case 'localPlaylists.list':
        final pls = listLocalPlaylists?.call() ?? const [];
        return pls
            .map((p) => {
                  'id': p.id,
                  'name': p.name,
                  'intro': p.intro,
                  'trackCount': p.songs.length,
                  'coverUrl': p.coverUrl,
                })
            .toList();
      case 'localPlaylists.create':
        final name = (payload['name'] ?? '新建歌单').toString().trim();
        final intro = (payload['intro'] ?? '').toString();
        if (createLocalPlaylist == null) return null;
        final created = await createLocalPlaylist!(name, intro: intro);
        return {'id': created.id, 'name': created.name, 'trackCount': created.songs.length};
      case 'localPlaylists.addTracks':
        final pid = (payload['playlistId'] ?? payload['id'] ?? '').toString();
        final rawSongs = payload['tracks'] ?? payload['songs'];
        if (pid.isEmpty || rawSongs is! List || addTracksToLocalPlaylist == null) return 0;
        final songs = rawSongs
            .whereType<Map>()
            .map((m) => KugouApi.fromPluginTrack(Map<String, dynamic>.from(m), defaultPluginId: pluginId))
            .toList();
        return addTracksToLocalPlaylist!(pid, songs);
      case 'localPlaylists.removeTrack':
        final pid = (payload['playlistId'] ?? payload['id'] ?? '').toString();
        final key = (payload['key'] ?? payload['songId'] ?? '').toString();
        if (pid.isNotEmpty && key.isNotEmpty && removeTrackFromLocalPlaylist != null) {
          await removeTrackFromLocalPlaylist!(pid, key);
        }
        return true;
      case 'localPlaylists.getTracks':
        final pid = (payload['playlistId'] ?? payload['id'] ?? '').toString();
        final hit = (listLocalPlaylists?.call() ?? const []).where((p) => p.id == pid).firstOrNull;
        return hit?.songs.map((s) => s.toJson()).toList() ?? const [];
      case 'audio.listOtherSourceIds':
        return activeAudioResolvers
            .map((p) => p.manifest.id)
            .where((id) => id != pluginId)
            .toList();
      case 'audio.resolveFromInstalledSources':
        final rawSong = payload['song'] is Map ? Map<String, dynamic>.from(payload['song'] as Map) : const <String, dynamic>{};
        final song = KugouApi.fromPluginTrack(rawSong);
        final q = AudioQuality.fromId(payload['quality']?.toString());
        final res = await resolveAudioFromPlugins(song, q, excludePluginIds: [pluginId]);
        return res != null
            ? {
                'url': res.url,
                'quality': res.quality.apiValue,
                'headers': res.headers ?? const {},
                'sourceTag': res.sourceLabel ?? '',
              }
            : null;
      default:
        return null;
    }
  }

  static String _safeCodeFileName(String pluginId) =>
      pluginId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      safeMode = prefs.getBool(_safeModeKey) ?? false;
      developerMode = prefs.getBool(_devModeKey) ?? false;

      // 1. Prefer crash-safe atomic file store (`plugins/index.json` + per-plugin `.js` files)
      final fileIndex = await AtomicFileStore.instance.readJson('plugins/index.json');
      final loadedList = <InstalledMelunePlugin>[];
      if (fileIndex is List) {
        for (final item in fileIndex) {
          if (item is! Map) continue;
          try {
            final map = Map<String, dynamic>.from(item);
            final manifestMap = map['manifest'];
            if (manifestMap is! Map) continue;
            final manifest = MelunePluginManifest.fromJson(
              Map<String, dynamic>.from(manifestMap),
            );
            if (manifest.id.isEmpty) continue;
            var code = (map['code'] ?? '').toString();
            if (code.isEmpty) {
              code = await AtomicFileStore.instance.readText(
                    'plugins/code/${_safeCodeFileName(manifest.id)}.js',
                  ) ??
                  '';
            }
            if (code.trim().isEmpty) continue;
            loadedList.add(
              InstalledMelunePlugin(
                manifest: manifest,
                code: code,
                enabled: map['enabled'] != false,
                pinned: map['pinned'] == true,
                pinnedLibrary: map['pinnedLibrary'] == true,
                sourceName: (map['sourceName'] ?? '官方插件库').toString(),
              ),
            );
          } catch (e) {
            debugPrint('[MelunePluginHub] Skipped malformed plugin index item: $e');
          }
        }
      }

      // 2. Seamless one-time migration from legacy SharedPreferences XML (per-item tolerant!)
      var migratedFromPrefs = false;
      final rawInstalled = prefs.getString(_installedKey);
      if (rawInstalled != null && rawInstalled.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawInstalled);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is! Map) continue;
              try {
                final rec = InstalledMelunePlugin.fromStorageJson(
                  Map<String, dynamic>.from(item),
                );
                if (rec.manifest.id.isNotEmpty &&
                    rec.code.trim().isNotEmpty &&
                    !loadedList.any((e) => e.manifest.id == rec.manifest.id)) {
                  loadedList.add(rec);
                  migratedFromPrefs = true;
                }
              } catch (e) {
                debugPrint('[MelunePluginHub] Tolerant skip legacy plugin: $e');
              }
            }
          }
        } catch (e) {
          debugPrint('[MelunePluginHub] Legacy prefs plugin decode failed: $e');
        }
      }

      if (loadedList.isNotEmpty) {
        installed = loadedList;
      }

      // 3. Load custom registries from atomic store + legacy SharedPreferences merge
      final regUrls = <String>{};
      final fileRegs = await AtomicFileStore.instance.readJson('plugins/registries.json');
      if (fileRegs is List) {
        for (final u in fileRegs) {
          final s = u.toString().trim();
          if (s.isNotEmpty) regUrls.add(s);
        }
      }
      final rawRegs = prefs.getStringList(_registriesKey);
      if (rawRegs != null) {
        for (final url in rawRegs) {
          final s = url.trim();
          if (s.isNotEmpty) regUrls.add(s);
        }
      }
      for (final s in regUrls) {
        if (!registries.any((r) => r.url == s)) {
          registries.add(PluginRegistrySource(url: s, name: '社区扩展源'));
        }
      }

      // Persist migrated data atomically BEFORE removing the bloated legacy XML key!
      if (migratedFromPrefs || (rawInstalled != null && rawInstalled.isNotEmpty && loadedList.isNotEmpty)) {
        final ok = await _persistAtomicFiles();
        if (ok) {
          await prefs.remove(_installedKey);
        }
      }
    } catch (e) {
      debugPrint('[MelunePluginHub] _loadPersisted error: $e');
    }
  }

  Future<bool> _persistAtomicFiles() async {
    var allOk = true;
    final indexPayload = <Map<String, dynamic>>[];
    for (final p in installed) {
      final codeOk = await AtomicFileStore.instance.writeTextAtomic(
        'plugins/code/${_safeCodeFileName(p.manifest.id)}.js',
        p.code,
      );
      if (!codeOk) allOk = false;
      indexPayload.add({
        'manifest': p.manifest.toJson(),
        'enabled': p.enabled,
        'pinned': p.pinned,
        'pinnedLibrary': p.pinnedLibrary,
        'sourceName': p.sourceName,
      });
    }
    final idxOk = await AtomicFileStore.instance.writeJsonAtomic(
      'plugins/index.json',
      indexPayload,
    );
    final regOk = await AtomicFileStore.instance.writeJsonAtomic(
      'plugins/registries.json',
      registries.where((r) => !r.isOfficial).map((r) => r.url).toList(),
    );
    return allOk && idxOk && regOk;
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_safeModeKey, safeMode);
      await prefs.setBool(_devModeKey, developerMode);
      final customRegs = registries.where((r) => !r.isOfficial).map((r) => r.url).toList();
      await prefs.setStringList(_registriesKey, customRegs);
      await _persistAtomicFiles();
    } catch (e) {
      debugPrint('[MelunePluginHub] _persist failed: $e');
    }
  }

  Future<void> setSafeMode(bool enabled) async {
    safeMode = enabled;
    await _persist();
    if (enabled) {
      for (final p in installed) {
        await _safeInvoke('unloadPlugin', {'id': p.manifest.id});
        p.loaded = false;
      }
    } else {
      for (final p in installed) {
        if (p.enabled) await _activateInSandbox(p);
      }
    }
    notifyListeners();
  }

  Future<void> setDeveloperMode(bool enabled) async {
    developerMode = enabled;
    await _persist();
    notifyListeners();
  }

  Future<void> restoreDefaultRegistries() async {
    registries = [
      PluginRegistrySource(
        url: kOfficialPluginRegistryUrl,
        name: '弥音官方扩展商店',
        isOfficial: true,
      ),
    ];
    await _persist();
    await refreshStore();
  }

  /// Builds ordered mirror + jsDelivr + direct origin URLs for GitHub raw assets,
  /// optionally appending a cache-buster query so mirrors never return stale JS vs fresh manifest.
  static List<String> buildCandidateUrls(String url, {String cacheTag = ''}) {
    final clean = url.trim();
    if (clean.isEmpty) return const [];
    final isGithub =
        clean.contains('raw.githubusercontent.com') || clean.contains('github.com');
    if (!isGithub) {
      return [cacheTag.isNotEmpty ? _appendQuery(clean, 'v', cacheTag) : clean];
    }

    final out = <String>[];
    void addUnique(String u) {
      if (u.isNotEmpty && !out.contains(u)) out.add(u);
    }

    final rawMatch = RegExp(
      r'^https://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$',
    ).firstMatch(clean);
    final bustedOrigin =
        cacheTag.isNotEmpty ? _appendQuery(clean, 'v', cacheTag) : clean;

    // 1. Fast global + China CDN via jsDelivr (zero raw.githubusercontent.com block)
    if (rawMatch != null) {
      final owner = rawMatch.group(1)!;
      final repo = rawMatch.group(2)!;
      final branch = rawMatch.group(3)!;
      final path = rawMatch.group(4)!;
      addUnique('https://cdn.jsdelivr.net/gh/$owner/$repo@$branch/$path');
    }
    // 2. Active China mirrors with cache-buster, then direct GitHub origin
    for (final prefix in kChinaMirrorPrefixes) {
      if (prefix.isEmpty) {
        addUnique(bustedOrigin);
      } else {
        addUnique('$prefix$bustedOrigin');
      }
    }
    addUnique(clean);
    return out;
  }

  static String _appendQuery(String url, String key, String value) {
    if (value.isEmpty) return url;
    final sep = url.contains('?') ? '&' : '?';
    return '$url$sep$key=${Uri.encodeQueryComponent(value)}';
  }

  static bool _looksLikeHtmlErrorPage(String text) {
    final head = text.trimLeft();
    if (head.isEmpty) return true;
    final low = head.length > 64 ? head.substring(0, 64).toLowerCase() : head.toLowerCase();
    return low.startsWith('<!doctype html') ||
        low.startsWith('<html') ||
        low.startsWith('<?xml');
  }

  /// Checks raw UTF-8 SHA-256 AND LF-normalized UTF-8 SHA-256 so Windows/CRLF mirrors never false-fail.
  static bool matchesExpectedSha256(String code, String expectedSha256) {
    final expected = expectedSha256.trim().toLowerCase();
    if (expected.length != 64) return true;
    final rawSha = KugouCrypto.sha256Hex(code).toLowerCase();
    if (rawSha == expected) return true;
    if (code.contains('\r\n')) {
      final lfSha = KugouCrypto.sha256Hex(code.replaceAll('\r\n', '\n')).toLowerCase();
      if (lfSha == expected) return true;
    }
    return false;
  }

  /// Normalizes `owner/repo`, `https://github.com/owner/repo`, or `blob/` links into candidate registry URLs.
  static List<String> normalizeRegistryCandidates(String rawInput) {
    final clean = rawInput.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) return const [];

    // Shorthand: owner/repo
    if (!clean.startsWith('http://') &&
        !clean.startsWith('https://') &&
        RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(clean)) {
      return [
        'https://raw.githubusercontent.com/$clean/main/melune-registry.json',
        'https://raw.githubusercontent.com/$clean/main/registry.json',
      ];
    }

    // Standard GitHub repo root URL: https://github.com/owner/repo
    final repoRoot = RegExp(
      r'^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)(?:\.git)?$',
      caseSensitive: false,
    ).firstMatch(clean);
    if (repoRoot != null) {
      final slug = '${repoRoot.group(1)}/${repoRoot.group(2)}';
      return [
        'https://raw.githubusercontent.com/$slug/main/melune-registry.json',
        'https://raw.githubusercontent.com/$slug/main/registry.json',
      ];
    }

    // GitHub blob URL: https://github.com/owner/repo/blob/branch/path.json
    final blob = RegExp(
      r'^https://github\.com/([^/]+)/([^/]+)/blob/([^/]+)/(.+)$',
      caseSensitive: false,
    ).firstMatch(clean);
    if (blob != null) {
      return [
        'https://raw.githubusercontent.com/${blob.group(1)}/${blob.group(2)}/${blob.group(3)}/${blob.group(4)}',
      ];
    }

    if (clean.startsWith('https://')) return [clean];
    return const [];
  }

  Future<String> _fetchTextWithMirrors(
    String url, {
    bool expectJson = false,
    String cacheTag = '',
  }) async {
    final attempts = buildCandidateUrls(url, cacheTag: cacheTag);
    Object? lastErr;
    for (final target in attempts) {
      try {
        final req = await _http.getUrl(Uri.parse(target));
        req.headers.set('User-Agent', 'MELUNE-v3/3.0');
        req.headers.set('Cache-Control', 'no-cache');
        final resp = await req.close().timeout(const Duration(seconds: 7));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final text = await utf8.decodeStream(resp);
          if (text.trim().isEmpty || _looksLikeHtmlErrorPage(text)) {
            lastErr = '镜像返回了非预期 HTML 页面';
            continue;
          }
          if (expectJson) {
            final parsed = jsonDecode(text);
            if (parsed is! Map || parsed['plugins'] is! List) {
              lastErr = '源索引 JSON 格式无效';
              continue;
            }
          }
          return text;
        }
        lastErr = 'HTTP ${resp.statusCode}';
      } catch (e) {
        lastErr = e;
      }
    }
    throw Exception('拉取失败：${lastErr ?? '网络不可达'}');
  }

  Future<void> refreshStore() async {
    if (loadingStore) return;
    loadingStore = true;
    notifyListeners();
    final cacheTag = '${DateTime.now().millisecondsSinceEpoch ~/ 60000}';
    try {
      await Future.wait(registries.map((src) async {
        try {
          final text = await _fetchTextWithMirrors(
            src.url,
            expectJson: true,
            cacheTag: cacheTag,
          );
          final parsed = jsonDecode(text);
          if (parsed is Map && parsed['plugins'] is List) {
            if ((parsed['name'] ?? '').toString().trim().isNotEmpty) {
              src.name = parsed['name'].toString().trim();
            }
            src.plugins = (parsed['plugins'] as List)
                .whereType<Map>()
                .map((m) => MelunePluginManifest.fromJson(Map<String, dynamic>.from(m)))
                .where((m) =>
                    m.id.isNotEmpty &&
                    m.name.isNotEmpty &&
                    !isBuiltInV3Plugin(m.id))
                .toList();
            src.error = '';
          } else {
            src.error = '源索引格式无效';
          }
        } catch (e) {
          src.error = '拉取失败，请检查网络或镜像';
        }
      }));
    } finally {
      loadingStore = false;
      notifyListeners();
    }
  }

  Future<({bool ok, String message})> addCustomRegistry(String url) async {
    final candidates = normalizeRegistryCandidates(url);
    if (candidates.isEmpty) {
      return (ok: false, message: '请输入合法的 HTTPS 插件源地址或 GitHub owner/repo');
    }
    var resolved = candidates.first;
    // Probe candidates (e.g. melune-registry.json -> registry.json fallback for audio-sources-v2)
    if (candidates.length > 1) {
      for (final cand in candidates) {
        try {
          await _fetchTextWithMirrors(cand, expectJson: true);
          resolved = cand;
          break;
        } catch (_) {}
      }
    }
    if (registries.any((r) => r.url == resolved)) {
      return (ok: false, message: '该插件源已订阅');
    }
    registries.add(PluginRegistrySource(url: resolved, name: '社区扩展源'));
    await _persist();
    await refreshStore();
    return (ok: true, message: '已添加并刷新扩展源');
  }

  Future<void> removeCustomRegistry(String url) async {
    registries.removeWhere((r) => !r.isOfficial && r.url == url);
    await _persist();
    notifyListeners();
  }

  /// Downloads plugin JS across all mirrors + jsDelivr + direct origin, validating SHA-256 on
  /// EVERY candidate so a single stale/HTML mirror NEVER causes a false integrity failure!
  Future<PluginInstallResult> installFromManifest(
    MelunePluginManifest manifest, {
    String sourceName = '官方插件库',
    bool allowUnverified = false,
  }) async {
    if (isBuiltInV3Plugin(manifest.id)) {
      return const PluginInstallResult(
        ok: false,
        message: '该能力已原生内置于弥音，无需重复安装',
      );
    }
    if (manifest.downloadUrl.isEmpty) {
      return const PluginInstallResult(ok: false, message: '插件缺少下载地址');
    }
    busyPluginId = manifest.id;
    notifyListeners();
    try {
      final expected = manifest.sha256.trim().toLowerCase();
      final hasSha = expected.length == 64;
      final cacheTag = hasSha
          ? expected.substring(0, 10)
          : '${manifest.version}_${DateTime.now().millisecondsSinceEpoch ~/ 60000}';
      final candidates = buildCandidateUrls(
        manifest.downloadUrl,
        cacheTag: cacheTag,
      );

      String? verifiedCode;
      String? fallbackCode;
      String fallbackActualSha = '';
      Object? lastErr;

      for (final target in candidates) {
        try {
          final req = await _http.getUrl(Uri.parse(target));
          req.headers.set('User-Agent', 'MELUNE-v3/3.0');
          req.headers.set('Cache-Control', 'no-cache');
          final resp = await req.close().timeout(const Duration(seconds: 8));
          if (resp.statusCode < 200 || resp.statusCode >= 300) {
            lastErr = 'HTTP ${resp.statusCode}';
            continue;
          }
          final text = await utf8.decodeStream(resp);
          if (text.trim().isEmpty || _looksLikeHtmlErrorPage(text)) {
            lastErr = '镜像返回了 HTML 异常页';
            continue;
          }
          if (!hasSha || matchesExpectedSha256(text, expected)) {
            verifiedCode = text;
            break;
          }
          // Keep first valid JS payload for diagnostics / developer-mode override,
          // while continuing to check remaining mirrors & direct GitHub origin!
          fallbackCode ??= text;
          if (fallbackActualSha.isEmpty) {
            fallbackActualSha = KugouCrypto.sha256Hex(
              text.replaceAll('\r\n', '\n'),
            ).toLowerCase();
          }
        } catch (e) {
          lastErr = e;
        }
      }

      String? codeToInstall = verifiedCode;
      var installedUnverified = false;
      if (codeToInstall == null) {
        if (fallbackCode != null && hasSha) {
          if (allowUnverified && developerMode) {
            codeToInstall = fallbackCode;
            installedUnverified = true;
          } else {
            final expShort = expected.substring(0, 8);
            final actShort = fallbackActualSha.length >= 8
                ? fallbackActualSha.substring(0, 8)
                : fallbackActualSha;
            return PluginInstallResult(
              ok: false,
              shaMismatch: true,
              expectedSha: expected,
              actualSha: fallbackActualSha,
              message:
                  '全部线路 SHA-256 校验未通过（清单 $expShort… ≠ 文件 $actShort…），建议刷新源重试${developerMode ? '，或点下方「仍信任安装」' : ''}',
            );
          }
        } else {
          return PluginInstallResult(
            ok: false,
            message: '安装失败：${lastErr ?? '所有下载线路均不可达'}',
          );
        }
      }

      installed.removeWhere((p) => p.manifest.id == manifest.id);
      final record = InstalledMelunePlugin(
        manifest: manifest,
        code: codeToInstall,
        enabled: true,
        pinned: manifest.entrySurface == 'home',
        pinnedLibrary: manifest.entrySurface == 'library',
        sourceName: sourceName,
      );
      if (installedUnverified) {
        record.addLog(
          '开发者模式手动信任安装（清单 ${expected.substring(0, 8)}… / 实际 ${fallbackActualSha.substring(0, 8)}…）',
        );
      }
      installed.insert(0, record);
      await _persist();
      if (!safeMode) await _activateInSandbox(record);
      return PluginInstallResult(
        ok: true,
        message: installedUnverified
            ? '已通过开发者信任安装「${manifest.name}」'
            : '已安装「${manifest.name}」',
      );
    } catch (e) {
      return PluginInstallResult(ok: false, message: '安装失败：$e');
    } finally {
      busyPluginId = null;
      notifyListeners();
    }
  }

  /// Imports `.melune` offline bundles (`melune-ext-bundle/v1` / `melune-ext-pack/v1`) or raw JS!
  Future<({bool ok, int count, String message})> importOfflineBundleText(
    String rawText, {
    String fallbackName = '离线导入插件',
  }) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return (ok: false, count: 0, message: '导入内容为空');

    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final format = (decoded['format'] ?? decoded['protocol'] ?? '').toString();
          if (format == 'melune-ext-pack/v1' && decoded['plugins'] is List) {
            var okCount = 0;
            for (final entry in (decoded['plugins'] as List).whereType<Map>()) {
              final mRaw = entry['manifest'];
              final code = (entry['code'] ?? '').toString();
              if (mRaw is Map && code.trim().isNotEmpty) {
                final manifest = MelunePluginManifest.fromJson(Map<String, dynamic>.from(mRaw));
                if (manifest.id.isEmpty || isBuiltInV3Plugin(manifest.id)) continue;
                installed.removeWhere((p) => p.manifest.id == manifest.id);
                final rec = InstalledMelunePlugin(
                  manifest: manifest,
                  code: code,
                  enabled: true,
                  pinned: manifest.entrySurface == 'home',
                  pinnedLibrary: manifest.entrySurface == 'library',
                  sourceName: '离线导入',
                );
                installed.insert(0, rec);
                if (!safeMode) await _activateInSandbox(rec);
                okCount++;
              }
            }
            if (okCount > 0) {
              await _persist();
              notifyListeners();
              return (ok: true, count: okCount, message: '已离线导入 $okCount 个插件');
            }
          }
          if (decoded['manifest'] is Map && (decoded['code'] ?? '').toString().trim().isNotEmpty) {
            final manifest = MelunePluginManifest.fromJson(
              Map<String, dynamic>.from(decoded['manifest'] as Map),
            );
            if (isBuiltInV3Plugin(manifest.id)) {
              return (ok: false, count: 0, message: '该能力已原生内置于弥音 v3.0，无需重复导入');
            }
            final code = decoded['code'].toString();
            installed.removeWhere((p) => p.manifest.id == manifest.id);
            final rec = InstalledMelunePlugin(
              manifest: manifest,
              code: code,
              enabled: true,
              pinned: manifest.entrySurface == 'home',
              pinnedLibrary: manifest.entrySurface == 'library',
              sourceName: '离线导入',
            );
            installed.insert(0, rec);
            await _persist();
            if (!safeMode) await _activateInSandbox(rec);
            notifyListeners();
            return (ok: true, count: 1, message: '已离线导入「${manifest.name}」');
          }
        }
      } catch (_) {}
    }

    final single = await installLocalJsCode(name: fallbackName, code: trimmed);
    return (ok: single.ok, count: single.ok ? 1 : 0, message: single.message);
  }

  String exportPluginBundleJson(InstalledMelunePlugin plugin) => jsonEncode({
    'format': 'melune-ext-bundle/v1',
    'exportedAt': DateTime.now().toIso8601String(),
    'manifest': plugin.manifest.toJson(),
    'code': plugin.code,
  });

  String exportPluginPackJson(Iterable<InstalledMelunePlugin> plugins) => jsonEncode({
    'format': 'melune-ext-pack/v1',
    'exportedAt': DateTime.now().toIso8601String(),
    'plugins': plugins
        .map((p) => {'manifest': p.manifest.toJson(), 'code': p.code})
        .toList(),
  });

  Future<({bool ok, String message})> installLocalJsCode({
    required String name,
    required String code,
  }) async {
    final cleanCode = code.trim();
    if (cleanCode.isEmpty) return (ok: false, message: '插件 JS 代码不能为空');
    final safeName = name.trim().isNotEmpty ? name.trim() : '本地导入扩展';
    final hash = KugouCrypto.sha256Hex(cleanCode);
    final id = 'local-${hash.substring(0, 10)}';
    final manifest = MelunePluginManifest(
      id: id,
      name: safeName,
      version: '1.0.0',
      author: '本地导入',
      description: '通过本地 JS 代码导入的 melune-ext/v1 插件',
      sha256: hash,
      entrySurface: 'home',
    );
    installed.removeWhere((p) => p.manifest.id == id);
    final record = InstalledMelunePlugin(
      manifest: manifest,
      code: cleanCode,
      enabled: true,
      pinned: true,
      sourceName: '本地导入',
    );
    installed.insert(0, record);
    await _persist();
    if (!safeMode) await _activateInSandbox(record);
    notifyListeners();
    return (ok: true, message: '已导入并启用「$safeName」');
  }

  Future<void> _activateInSandbox(InstalledMelunePlugin p) async {
    try {
      final raw = await _safeInvoke<String>('loadPlugin', {
        'id': p.manifest.id,
        'code': p.code,
        'manifest': p.manifest.toJson(),
        'manifestJson': jsonEncode(p.manifest.toJson()),
      });
      if (raw != null && raw.isNotEmpty) {
        final res = jsonDecode(raw);
        if (res is Map) {
          p.loaded = res['loaded'] == true;
          p.hasPanel = res['hasPanel'] == true;
          p.hasAudioResolver = res['hasAudioResolver'] == true;
          p.hasLyricFilter = res['hasLyricFilter'] == true;
          p.hasLyricProvider = res['hasLyricProvider'] == true;
          p.hasSearchProvider = res['hasSearchProvider'] == true;
          p.hasSourceWorkspace = res['hasSourceWorkspace'] == true;
          p.hasMediaDownloader = res['hasMediaDownloader'] == true;
          p.hasLandscapeStage = res['hasLandscapeStage'] == true;
          p.hasLyricStyle = res['hasLyricStyle'] == true;
          p.hasDeviceConnect = res['hasDeviceConnect'] == true;
          p.hasListenTogether = res['hasListenTogether'] == true;
          p.hasAudioEffect = res['hasAudioEffect'] == true;
          p.hasLaunchHook = res['hasLaunchHook'] == true;
          if (res['searchProviders'] is List) {
            p.searchProviders = (res['searchProviders'] as List)
                .whereType<Map>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList();
          }
          if (res['landscapeStages'] is List) {
            p.landscapeStages = (res['landscapeStages'] as List)
                .whereType<Map>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList();
          }
          final badge = res['badge'];
          if (badge is Map) p.badgeText = (badge['text'] ?? '').toString();
          p.lastError = '';
          p.addLog('沙盒初始化完成 (panel=${p.hasPanel}, audio=${p.hasAudioResolver})');
        }
      }
    } catch (e) {
      p.loaded = false;
      p.lastError = e.toString();
      p.addLog('加载异常: $e');
    }
    notifyListeners();
  }

  Future<void> toggleEnabled(String pluginId, bool enabled) async {
    final target = installed.where((p) => p.manifest.id == pluginId).firstOrNull;
    if (target == null) return;
    target.enabled = enabled;
    await _persist();
    if (enabled && !safeMode) {
      await _activateInSandbox(target);
    } else {
      await _safeInvoke('unloadPlugin', {'id': pluginId});
      target.loaded = false;
    }
    notifyListeners();
  }

  Future<void> setBatchEnabled(Set<String> ids, bool enabled) async {
    for (final id in ids) {
      await toggleEnabled(id, enabled);
    }
  }

  Future<void> togglePinned(String pluginId) async {
    final target = installed.where((p) => p.manifest.id == pluginId).firstOrNull;
    if (target == null) return;
    target.pinned = !target.pinned;
    await _persist();
    notifyListeners();
  }

  Future<void> togglePinnedLibrary(String pluginId) async {
    final target = installed.where((p) => p.manifest.id == pluginId).firstOrNull;
    if (target == null) return;
    target.pinnedLibrary = !target.pinnedLibrary;
    await _persist();
    notifyListeners();
  }

  Future<void> clearPluginStorage(String pluginId) async {
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().toList()) {
      if (k.contains(pluginId)) {
        await prefs.remove(k);
      }
    }
    installed.where((p) => p.manifest.id == pluginId).firstOrNull?.addLog('已清空插件本地存储');
    notifyListeners();
  }

  Future<void> uninstall(String pluginId) async {
    await _safeInvoke('unloadPlugin', {'id': pluginId});
    installed.removeWhere((p) => p.manifest.id == pluginId);
    await _persist();
    notifyListeners();
  }

  Future<int> uninstallBatch(Set<String> ids) async {
    var count = 0;
    for (final id in ids) {
      await _safeInvoke('unloadPlugin', {'id': id});
      final before = installed.length;
      installed.removeWhere((p) => p.manifest.id == id);
      if (installed.length < before) count++;
    }
    if (count > 0) {
      await _persist();
      notifyListeners();
    }
    return count;
  }

  Future<int> updateAllAvailable() async {
    var updated = 0;
    final snapshot = List<InstalledMelunePlugin>.from(installed);
    for (final item in snapshot) {
      final up = availableUpdateFor(item.manifest.id);
      if (up == null) continue;
      final res = await installFromManifest(up, sourceName: item.sourceName);
      if (res.ok) updated++;
    }
    return updated;
  }

  Future<Map<String, dynamic>?> renderPanel(String pluginId) async {
    if (safeMode) return null;
    final target = installed.where((p) => p.manifest.id == pluginId).firstOrNull;
    if (target != null && !target.loaded && target.enabled) {
      await _activateInSandbox(target);
    }
    final raw = await _safeInvoke<String>('renderPanel', {'id': pluginId});
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> invokePanelAction(
    String pluginId,
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    if (safeMode) return;
    try {
      await _channel.invokeMethod<String>('invokePanelAction', {
        'id': pluginId,
        'action': action,
        'payload': payload,
        'payloadJson': jsonEncode(payload),
      });
    } catch (e) {
      installed.where((p) => p.manifest.id == pluginId).firstOrNull?.addLog('动作失败($action): $e');
      showToast?.call('插件操作失败：$e');
    }
  }

  Future<ResolvedPlayStream?> resolveAudioFromPlugins(
    Song song,
    AudioQuality q, {
    String? preferredPluginId,
    List<String>? excludePluginIds,
  }) async {
    if (safeMode || activeAudioResolvers.isEmpty) return null;
    final priorityOrder = getAudioSourcePriority?.call() ?? const [];
    final ids = activeAudioResolvers
        .map((p) => p.manifest.id)
        .where((id) => excludePluginIds == null || !excludePluginIds.contains(id))
        .toList(growable: false);
    final raw = await _safeInvoke<String>('resolveAudio', {
      if (preferredPluginId != null && preferredPluginId.isNotEmpty) 'pluginId': preferredPluginId,
      'song': song.toJson(),
      'songJson': jsonEncode(song.toJson()),
      'quality': q.apiValue,
      'pluginIdsJson': jsonEncode(ids),
      if (priorityOrder.isNotEmpty) 'priorityOrderJson': jsonEncode(priorityOrder),
      if (priorityOrder.isNotEmpty) 'priorityOrder': priorityOrder,
      if (excludePluginIds != null && excludePluginIds.isNotEmpty) 'excludePluginIds': excludePluginIds,
    });
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && (decoded['url'] ?? '').toString().startsWith('http')) {
        Map<String, String>? headers;
        if (decoded['headers'] is Map) {
          headers = (decoded['headers'] as Map).map((k, v) => MapEntry('$k', '$v'));
        }
        return ResolvedPlayStream(
          url: decoded['url'].toString(),
          quality: q,
          headers: headers,
          sourceLabel: (decoded['sourceTag'] ?? decoded['pluginId'] ?? '插件音源').toString(),
        );
      }
    } catch (_) {}
    return null;
  }

  Future<List<AudioSourceCandidate>> searchAudioCandidatesFromPlugins(
    Song song,
    AudioQuality q,
  ) async {
    if (safeMode || activeAudioResolvers.isEmpty) return const [];
    final raw = await _safeInvoke<String>('searchAudioCandidates', {
      'song': song.toJson(),
      'songJson': jsonEncode(song.toJson()),
      'quality': q.apiValue,
      'pluginIdsJson': jsonEncode(activeAudioResolvers.map((p) => p.manifest.id).toList()),
    });
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      final list = decoded is Map ? decoded['candidates'] : null;
      if (list is! List) return const [];
      return list.whereType<Map>().map((c) {
        final m = Map<String, dynamic>.from(c);
        return AudioSourceCandidate(
          sourceId: (m['pluginId'] ?? m['sourceId'] ?? '').toString(),
          sourceName: (m['sourceName'] ?? m['pluginName'] ?? m['pluginId'] ?? '插件源').toString(),
          title: (m['title'] ?? song.title).toString(),
          artist: (m['artist'] ?? song.artist).toString(),
          album: (m['album'] ?? '').toString(),
          quality: (m['quality'] ?? q.label).toString(),
          durationSec: (m['durationSec'] as num?)?.toInt() ?? (m['duration'] as num?)?.toInt() ?? 0,
          url: m['url']?.toString(),
          headers: m['headers'] is Map ? (m['headers'] as Map).map((k, v) => MapEntry('$k', '$v')) : null,
          rawCandidate: m,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<ResolvedPlayStream?> resolveAudioCandidate(
    AudioSourceCandidate candidate,
    AudioQuality q, {
    int expectedDurationSec = 0,
  }) async {
    if ((candidate.url ?? '').startsWith('http')) {
      return ResolvedPlayStream(
        url: candidate.url!,
        quality: q,
        headers: candidate.headers,
        sourceLabel: candidate.sourceName,
      );
    }
    final raw = await _safeInvoke<String>('resolveAudioCandidate', {
      'pluginId': candidate.sourceId,
      'candidate': candidate.rawCandidate ?? const {},
      'candidateJson': jsonEncode(candidate.rawCandidate ?? const {}),
      'quality': q.apiValue,
      'expectedDurationSec': expectedDurationSec,
    });
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && (decoded['url'] ?? '').toString().startsWith('http')) {
        return ResolvedPlayStream(
          url: decoded['url'].toString(),
          quality: q,
          headers: decoded['headers'] is Map
              ? (decoded['headers'] as Map).map((k, v) => MapEntry('$k', '$v'))
              : null,
          sourceLabel: candidate.sourceName,
        );
      }
    } catch (_) {}
    return null;
  }

  Future<List<Song>> searchPluginTracks(String query, {String? pluginId, int page = 1}) async {
    if (safeMode || activeSearchPlugins.isEmpty) return const [];
    final raw = await _safeInvoke<String>('searchPluginTracks', {
      if (pluginId != null && pluginId.isNotEmpty) 'pluginId': pluginId,
      'query': query,
      'page': page,
      'pageSize': 25,
      'pluginIdsJson': jsonEncode(activeSearchPlugins.map((p) => p.manifest.id).toList()),
    });
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      final list = decoded is Map ? decoded['songs'] : null;
      if (list is! List) return const [];
      return list
          .whereType<Map>()
          .map((m) => KugouApi.fromPluginTrack(Map<String, dynamic>.from(m), defaultPluginId: pluginId))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<ParsedLyrics?> provideLyricsFromPlugins(Song song) async {
    if (safeMode || !installed.any((p) => p.enabled && p.hasLyricProvider)) return null;
    final raw = await _safeInvoke<String>('provideLyrics', {
      'song': song.toJson(),
      'songJson': jsonEncode(song.toJson()),
      'pluginIdsJson': jsonEncode(
        installed.where((p) => p.enabled && p.hasLyricProvider).map((p) => p.manifest.id).toList(),
      ),
    });
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && (decoded['lyric'] ?? '').toString().trim().isNotEmpty) {
        return KrcParser.parseAuto(
          decoded['lyric'].toString(),
          sourceLabel: (decoded['sourceLabel'] ?? '插件歌词').toString(),
        );
      }
    } catch (_) {}
    return null;
  }

  Future<ParsedLyrics> filterLyricsWithPlugins(Song song, ParsedLyrics input) async {
    if (safeMode || !installed.any((p) => p.enabled && p.hasLyricFilter)) return input;
    final lyricsPayload = {
      'sourceLabel': input.sourceLabel,
      'lines': input.lines
          .map((l) => {
                'startMs': l.startMs,
                'endMs': l.endMs,
                'text': l.text,
                'translation': l.translation ?? '',
                'romanization': l.romanization ?? '',
                if (l.words != null)
                  'words': l.words!
                      .map((w) => {
                            'startMs': w.startMs,
                            'durationMs': w.durationMs,
                            'endMs': w.endMs,
                            'text': w.text,
                          })
                      .toList(),
              })
          .toList(),
    };
    final raw = await _safeInvoke<String>('filterLyrics', {
      'song': song.toJson(),
      'songJson': jsonEncode(song.toJson()),
      'lyrics': lyricsPayload,
      'lyricsJson': jsonEncode(lyricsPayload),
      'pluginIdsJson': jsonEncode(
        installed.where((p) => p.enabled && p.hasLyricFilter).map((p) => p.manifest.id).toList(),
      ),
    });
    if (raw == null || raw.isEmpty || raw == 'null') return input;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['lines'] is List && (decoded['lines'] as List).isNotEmpty) {
        final origByStart = <int, LyricLine>{
          for (final l in input.lines) l.startMs: l,
        };
        final filteredLines = <LyricLine>[];
        for (var i = 0; i < (decoded['lines'] as List).length; i++) {
          final item = (decoded['lines'] as List)[i];
          if (item is! Map) continue;
          final startMs = (item['startMs'] as num?)?.toInt() ??
              (i < input.lines.length ? input.lines[i].startMs : 0);
          final orig = origByStart[startMs] ??
              (i < input.lines.length && input.lines[i].startMs == startMs
                  ? input.lines[i]
                  : null);
          List<LyricWord>? parsedWords;
          if (item['words'] is List) {
            final wl = <LyricWord>[];
            for (final w in item['words'] as List) {
              if (w is! Map) continue;
              final wt = (w['text'] ?? '').toString();
              if (wt.isEmpty) continue;
              final ws = (w['startMs'] as num?)?.toInt() ?? startMs;
              final we = (w['endMs'] as num?)?.toInt();
              final wd = (w['durationMs'] as num?)?.toInt() ??
                  (we != null ? (we - ws).clamp(40, 8000) : 160);
              wl.add(LyricWord(startMs: ws, durationMs: wd < 40 ? 40 : wd, text: wt));
            }
            if (wl.isNotEmpty) parsedWords = wl;
          }
          parsedWords ??= orig?.words;
          filteredLines.add(
            LyricLine(
              startMs: startMs,
              endMs: (item['endMs'] as num?)?.toInt() ?? orig?.endMs ?? (startMs + 3000),
              text: (item['text'] ?? orig?.text ?? '').toString(),
              translation: (item['translation'] ?? '').toString().isNotEmpty
                  ? item['translation'].toString()
                  : orig?.translation,
              romanization: (item['romanization'] ?? '').toString().isNotEmpty
                  ? item['romanization'].toString()
                  : orig?.romanization,
              words: parsedWords,
            ),
          );
        }
        if (filteredLines.isNotEmpty) {
          return ParsedLyrics(
            lines: filteredLines,
            isWordByWord: filteredLines.any((l) => l.words != null && l.words!.isNotEmpty),
            hasTranslation: filteredLines.any((l) => (l.translation ?? '').isNotEmpty),
            hasRomanization: filteredLines.any((l) => (l.romanization ?? '').isNotEmpty),
            sourceLabel: '${input.sourceLabel} · 增强',
          );
        }
      }
    } catch (_) {}
    return input;
  }

  @override
  void dispose() {
    _downloadSub?.cancel();
    super.dispose();
  }
}
