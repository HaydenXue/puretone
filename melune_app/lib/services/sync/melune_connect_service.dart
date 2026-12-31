import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Built-in MELUNE Connect 2.0 Symmetric LAN Relay & PC Lossless NAS Controller.
/// Speaks 1:1 `/api/v1/...` HTTP + UDP 43827 protocol with MELUNE PC / Tablet / Phone / TV.
class MeluneConnectService extends ChangeNotifier {
  MeluneConnectService._() {
    deviceName = _defaultLocalDeviceName();
  }
  static final MeluneConnectService instance = MeluneConnectService._();

  /// Prevents widget tests running on Desktop OS from binding real LAN sockets /
  /// FakeAsync beacon timers when opening Connect / Output Hub sheets.
  static bool disableAutoStartInTests = false;

  static const _prefsPairedKey = 'v3.connect.pairedPeer.v1';
  static const _prefsHostAutoStartKey = 'v3.connect.hostAutoStart.v1';
  static const _prefsClientDeviceIdKey = 'v3.connect.clientDeviceId.v1';
  static const _prefsCustomDeviceNameKey = 'v3.connect.customDeviceName.v1';

  bool _hasCustomDeviceName = false;

  /// Derives the exact same-account HMAC secret as MELUNE v2.9.1 PC/Android (`meluneConnectService.ts`).
  /// Accepts either a raw KuGou `userid` or an already-derived `user-<id>:melune-connect-v1` string.
  static String deriveAccountConnectSecret(String? useridOrSecret) {
    final clean = (useridOrSecret ?? '').trim();
    if (clean.isEmpty) return '';
    if (clean.startsWith('user-') && clean.endsWith(':melune-connect-v1')) {
      return clean;
    }
    return 'user-$clean:melune-connect-v1';
  }

  // CRITICAL: Always force DIRECT for LAN HTTP so system VPN/Clash proxies NEVER hijack 192.168.x.x!
  final HttpClient _http = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 15);

  bool hostRunning = false;
  String hostIp = '127.0.0.1';
  List<String> candidateHostIps = const [];
  int hostPort = 0;
  String hostPin = '';
  String deviceId = '';
  String deviceName = '弥音手机';
  String hostPlatform = '';
  String pairingUrl = '';

  /// Human-readable device category for Connect 2.0 platform tags (Fixes #125 / #135).
  static String deviceLabelForPlatform(String platform) {
    final p = platform.trim().toLowerCase();
    if (p.contains('tv') || p.contains('leanback')) return '电视';
    if (p.contains('car') || p.contains('auto')) return '车机';
    if (p.contains('tablet') || p.contains('ipad')) return '平板';
    if (p.contains('mac')) return 'Mac';
    if (p.contains('win') || p.contains('linux') || p.contains('desktop') || p.contains('pc')) {
      return '电脑';
    }
    if (p.contains('ios') || p.contains('iphone')) return 'iPhone';
    return '手机';
  }
  int nasTrackCount = 0;
  int nasLosslessCount = 0;
  List<Map<String, dynamic>> connectedClients = const [];

  bool scanning = false;
  List<Map<String, dynamic>> discoveredPeers = const [];

  // Active paired remote peer (e.g., Windows / macOS PC or Tablet)
  String remoteIp = '';
  int remotePort = 0;
  String remoteToken = '';
  String remoteDeviceName = '';
  String remotePlatform = '';
  Map<String, dynamic> remoteSnapshot = const {};
  bool remoteOnline = false;

  // Remote PC Lossless NAS catalog
  bool loadingNas = false;
  List<Map<String, dynamic>> remoteNasTracks = const [];

  Timer? _pollTimer;
  MeluneAppState? _boundApp;

  bool get hasPairedRemote =>
      remoteIp.isNotEmpty && remotePort > 0 && remoteToken.isNotEmpty;

  Map<String, dynamic> toBridgeStatus() => {
    'running': hostRunning,
    'hostIp': hostIp,
    'port': hostPort,
    'pin': hostPin,
    'connectedCount': connectedClients.length,
    'discoveredCount': discoveredPeers.length,
    'activeRemoteName': hasPairedRemote ? remoteDeviceName : '',
    'webdavEnabled': false,
    'lastSyncSummary': hostRunning ? '$hostIp:$hostPort' : '',
  };

  Future<void> bindApp(
    MeluneAppState app, {
    bool autoResume = false,
  }) async {
    _boundApp = app;
    await _ensureClientIdentity();
    await _loadSavedPeer();
    await refreshHostStatus();
    if (hostRunning) {
      await syncAccountSecret(app.account?.userid);
    }
    if (autoResume && !hostRunning && !disableAutoStartInTests) {
      final isAlwaysHostFormFactor = MeluneEditionConfig.isCompiledTv ||
          MeluneEditionConfig.isCompiledCar ||
          Platform.isWindows ||
          Platform.isMacOS ||
          Platform.isLinux;
      bool savedAutoStart = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        savedAutoStart = prefs.getBool(_prefsHostAutoStartKey) ?? false;
      } catch (_) {}
      if (isAlwaysHostFormFactor || savedAutoStart) {
        await startHost(app, silent: true);
      }
    }
    if (!disableAutoStartInTests && (hostRunning || hasPairedRemote)) {
      _ensurePolling();
      if (hasPairedRemote) {
        unawaited(refreshRemoteSnapshot(silent: true));
      }
    }
  }

  String _defaultLocalDeviceName() {
    if (MeluneEditionConfig.isCompiledTv) return '弥音电视';
    if (MeluneEditionConfig.isCompiledCar) return '弥音车机';
    if (Platform.isWindows) return '弥音 Windows';
    if (Platform.isMacOS) return '弥音 Mac';
    if (Platform.isLinux) return '弥音 Linux';
    if (Platform.isIOS) return '弥音 iPhone';
    return '弥音手机';
  }

  /// Strict compile-time edition-locked platform identity (`#150`).
  /// Prevents Android Mobile builds from ever leaking `android-tv` or `"客厅电视"`.
  String get localPlatformTag {
    if (MeluneEditionConfig.isCompiledTv) return 'android-tv';
    if (MeluneEditionConfig.isCompiledCar) return 'android-car';
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isIOS) return 'ios';
    if (Platform.isLinux) return 'linux';
    if (hostPlatform == 'android-tablet') return 'android-tablet';
    return 'android-phone';
  }

  String get localPlatformLabel => deviceLabelForPlatform(localPlatformTag);

  Future<void> _ensureClientIdentity() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final custom = (prefs.getString(_prefsCustomDeviceNameKey) ?? '').trim();
      if (custom.isNotEmpty) {
        _hasCustomDeviceName = true;
        deviceName = custom;
      } else {
        _hasCustomDeviceName = false;
        if (deviceName == '弥音手机' ||
            deviceName.trim().isEmpty ||
            (!MeluneEditionConfig.isCompiledTv &&
                (deviceName.contains('客厅电视') || deviceName.contains('弥音电视')))) {
          deviceName = _defaultLocalDeviceName();
        }
      }
      if (deviceId.isEmpty) {
        final saved = (prefs.getString(_prefsClientDeviceIdKey) ?? '').trim();
        if (saved.isNotEmpty) {
          deviceId = saved;
        } else {
          final prefix = localPlatformTag.replaceAll('android-', '');
          final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
          final generated =
              '$prefix-${ts.substring(ts.length > 10 ? ts.length - 10 : 0)}';
          deviceId = generated;
          await prefs.setString(_prefsClientDeviceIdKey, generated);
        }
      }
    } catch (_) {
      if (deviceName.trim().isEmpty) deviceName = _defaultLocalDeviceName();
      if (deviceId.isEmpty) {
        deviceId = 'melune-${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}';
      }
    }
  }

  /// Syncs the active KuGou account fingerprint secret to the running LAN host server
  /// whenever the user logs in, switches account, or logs out.
  Future<void> syncAccountSecret(String? userid) async {
    final secret = deriveAccountConnectSecret(userid);
    if (!hostRunning && secret.isEmpty) return;
    final info = await MeluneNativeSystem.instance.lanHostSetAccountSecret(secret);
    if (info.isNotEmpty) _applyHostInfo(info);
  }

  Future<void> _loadSavedPeer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsPairedKey);
      if (raw != null && raw.isNotEmpty) {
        final m = jsonDecode(raw);
        if (m is Map) {
          remoteIp = (m['ip'] ?? '').toString();
          remotePort = (m['port'] as num?)?.toInt() ?? 0;
          remoteToken = (m['token'] ?? '').toString();
          remoteDeviceName = (m['name'] ?? '远端弥音').toString();
          remotePlatform = (m['platform'] ?? 'desktop').toString();
        }
      }
    } catch (_) {}
  }

  Future<void> _savePeer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!hasPairedRemote) {
        await prefs.remove(_prefsPairedKey);
        return;
      }
      await prefs.setString(
        _prefsPairedKey,
        jsonEncode({
          'ip': remoteIp,
          'port': remotePort,
          'token': remoteToken,
          'name': remoteDeviceName,
          'platform': remotePlatform,
        }),
      );
    } catch (_) {}
  }

  void _applyHostInfo(Map<String, dynamic> info) {
    hostRunning = info['running'] == true;
    hostIp = (info['hostIp'] ?? hostIp).toString();
    final rawCandidates = info['candidateIps'];
    if (rawCandidates is List) {
      candidateHostIps = rawCandidates
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else if (hostIp.isNotEmpty && hostIp != '127.0.0.1') {
      candidateHostIps = [hostIp];
    }
    hostPort = (info['port'] as num?)?.toInt() ?? 0;
    hostPin = (info['pin'] ?? '').toString();
    deviceId = (info['deviceId'] ?? deviceId).toString();
    final incomingName = (info['deviceName'] ?? '').toString().trim();
    if (incomingName.isNotEmpty) {
      final staleTvLeak = !MeluneEditionConfig.isCompiledTv &&
          !_hasCustomDeviceName &&
          (incomingName.contains('客厅电视') || incomingName.contains('弥音电视'));
      deviceName = staleTvLeak ? _defaultLocalDeviceName() : incomingName;
    }
    final hp = (info['platform'] ?? '').toString().trim();
    if (hp.isNotEmpty) {
      // Never let a stale non-edition platform overwrite our strict compiled edition tag (#150)
      if (MeluneEditionConfig.isCompiledTv) {
        hostPlatform = 'android-tv';
      } else if (MeluneEditionConfig.isCompiledCar) {
        hostPlatform = 'android-car';
      } else if (hp != 'android-tv' && hp != 'android-car') {
        hostPlatform = hp;
      }
    }
    pairingUrl = (info['pairingUrl'] ?? '').toString();
    nasTrackCount = (info['nasTrackCount'] as num?)?.toInt() ?? 0;
    nasLosslessCount = (info['nasLosslessCount'] as num?)?.toInt() ?? 0;
    final rawClients = info['connectedClients'];
    if (rawClients is List) {
      connectedClients = rawClients
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } else {
      connectedClients = const [];
    }
    notifyListeners();
  }

  Future<void> refreshHostStatus() async {
    final info = await MeluneNativeSystem.instance.lanHostStatus();
    _applyHostInfo(info);
    if (hostRunning) _ensurePolling();
  }

  Future<void> startHost(MeluneAppState app, {bool silent = false}) async {
    _boundApp = app;
    await _ensureClientIdentity();
    final secret = deriveAccountConnectSecret(app.account?.userid);
    final info = await MeluneNativeSystem.instance.lanHostStart(
      accountSecret: secret,
    );
    _applyHostInfo(info);
    if (hostRunning) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefsHostAutoStartKey, true);
      } catch (_) {}
      _ensurePolling();
      await pushLocalSnapshotToHost(app);
      await syncLocalLibraryToHost(app);
      if (!silent) {
        app.showToast('弥音接力服务端已启动（$hostIp:$hostPort）');
      }
    } else if (!silent) {
      app.showToast('接力服务启动失败，请确认已连接 Wi-Fi');
    }
    unawaited(app.pluginHub.syncRuntimeSnapshot());
  }

  Future<void> stopHost(MeluneAppState app) async {
    final info = await MeluneNativeSystem.instance.lanHostStop();
    _applyHostInfo(info);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsHostAutoStartKey, false);
    } catch (_) {}
    if (!hasPairedRemote) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
    app.showToast('已关闭弥音接力服务端');
    unawaited(app.pluginHub.syncRuntimeSnapshot());
  }

  Future<void> rotatePin(MeluneAppState app) async {
    final info = await MeluneNativeSystem.instance.lanHostRotatePin();
    _applyHostInfo(info);
    app.showToast('已刷新配对 PIN：$hostPin');
  }

  Future<void> selectPreferredHostIp(MeluneAppState app, String ip) async {
    final info = await MeluneNativeSystem.instance.lanHostSetPreferredIp(ip);
    _applyHostInfo(info);
    app.showToast('已切换接力监听网卡：$hostIp');
  }

  /// Ensures the local Connect responder is awake when the user opens a Connect / Output panel,
  /// enabling bidirectional discovery AND allowing PC -> Phone outbound pairing even before
  /// Windows Defender inbound firewall rules are added!
  Future<void> ensureHostReadyForDiscovery(MeluneAppState app) async {
    if (disableAutoStartInTests) return;
    await bindApp(app);
    if (!hostRunning) {
      await startHost(app, silent: true);
    }
  }

  Future<void> setCustomDeviceName(
    String rawName, {
    MeluneAppState? app,
  }) async {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) return;
    final clean = trimmed.length > 28 ? trimmed.substring(0, 28) : trimmed;
    _hasCustomDeviceName = true;
    deviceName = clean;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsCustomDeviceNameKey, clean);
    } catch (_) {}
    notifyListeners();
    final info = await MeluneNativeSystem.instance.lanHostSetDeviceName(clean);
    if (info.isNotEmpty && info['deviceName'] != null) {
      _applyHostInfo(info);
    }
    app?.showToast('设备名称已更新为「$clean」');
  }

  Future<void> disconnectClient(
    String targetDeviceId, {
    MeluneAppState? app,
  }) async {
    final clean = targetDeviceId.trim();
    if (clean.isEmpty) return;
    connectedClients = connectedClients
        .where((c) => (c['deviceId'] ?? '').toString().trim() != clean)
        .toList();
    notifyListeners();
    final info = await MeluneNativeSystem.instance.lanHostDisconnectClient(clean);
    if (info.isNotEmpty && info['connectedClients'] is List) {
      _applyHostInfo(info);
    }
    app?.showToast('已断开该设备连接');
  }

  Future<void> syncLocalLibraryToHost(MeluneAppState app) async {
    if (!hostRunning || app.localSongs.isEmpty) return;
    final payload = app.localSongs
        .where((s) => (s.localUri ?? '').isNotEmpty)
        .take(500)
        .map((s) => {
              'id': s.id,
              'path': s.localUri!,
              'title': s.title,
              'artist': s.artist,
              'album': s.album,
              'duration': s.durationSec,
              'format': s.fileFormat ?? 'FLAC',
              'folder': s.folder ?? '',
            })
        .toList();
    final info = await MeluneNativeSystem.instance.lanHostUpdateLibrary(payload);
    _applyHostInfo(info);
  }

  /// Dual-compatible song wire JSON supporting BOTH MELUNE v3.0 (`coverUrl`, `durationSec`,
  /// `albumId`, `mixSongId`) AND MELUNE v2.9.1 PC/Android (`cover`, `duration`, `album_id`, `mixsongid`).
  static Map<String, dynamic> encodeDualCompatSong(Song s) {
    final m = s.toJson();
    m['cover'] = s.coverUrl;
    m['duration'] = s.durationSec;
    if (s.albumId != null) m['album_id'] = s.albumId;
    if (s.mixSongId != null) m['mixsongid'] = s.mixSongId;
    if (s.hash320 != null) m['hash_320'] = s.hash320;
    if (s.hashFlac != null) m['hash_flac'] = s.hashFlac;
    return m;
  }

  /// Dual-compatible song decoder accepting both MELUNE v3.0 & v2.9.1 PC/Android payloads.
  static Song decodeCompatSong(Map<String, dynamic> raw) {
    final normalized = Map<String, dynamic>.from(raw);
    if ((normalized['coverUrl'] ?? '').toString().isEmpty &&
        (raw['cover'] ?? '').toString().isNotEmpty) {
      normalized['coverUrl'] = raw['cover'].toString();
    }
    if (normalized['durationSec'] == null && raw['duration'] is num) {
      normalized['durationSec'] = (raw['duration'] as num).toInt();
    }
    if ((normalized['albumId'] ?? '').toString().isEmpty &&
        (raw['album_id'] ?? '').toString().isNotEmpty) {
      normalized['albumId'] = raw['album_id'].toString();
    }
    if (normalized['mixSongId'] == null && raw['mixsongid'] != null) {
      normalized['mixSongId'] = int.tryParse('${raw['mixsongid']}');
    }
    if ((normalized['hash320'] ?? '').toString().isEmpty &&
        (raw['hash_320'] ?? '').toString().isNotEmpty) {
      normalized['hash320'] = raw['hash_320'].toString();
    }
    if ((normalized['hashFlac'] ?? '').toString().isEmpty &&
        (raw['hash_flac'] ?? '').toString().isNotEmpty) {
      normalized['hashFlac'] = raw['hash_flac'].toString();
    }
    if ((normalized['id'] ?? '').toString().isEmpty) {
      final h = (normalized['hash'] ?? '').toString().trim();
      normalized['id'] = h.isNotEmpty
          ? h
          : 'handoff_${DateTime.now().millisecondsSinceEpoch}';
    }
    return Song.fromJson(normalized);
  }

  static int _extractPositionMs(Map<String, dynamic> payload) {
    final rawMs = payload['positionMs'];
    if (rawMs is num && rawMs > 0) return rawMs.toInt();
    final rawSec = payload['positionSec'];
    if (rawSec is num && rawSec > 0) return (rawSec * 1000).round();
    return 0;
  }

  Future<void> pushLocalSnapshotToHost(MeluneAppState app) async {
    if (!hostRunning) return;
    final song = app.currentSong;
    final posMs = app.interpolatedPositionMs;
    final queueSlice = app.queue.take(50).map(encodeDualCompatSong).toList();
    await MeluneNativeSystem.instance.lanHostUpdateSnapshot({
      'title': song?.title ?? '',
      'artist': song?.artist ?? '',
      'album': song?.album ?? '',
      'coverUrl': app.activeDisplayCoverUrl,
      'cover': app.activeDisplayCoverUrl,
      'hash': song?.hash ?? '',
      'mixSongId': song?.mixSongId ?? 0,
      'mixsongid': song?.mixSongId ?? 0,
      'isPlaying': app.isPlaying,
      'positionMs': posMs,
      'positionSec': posMs / 1000.0,
      'durationMs': app.effectiveDurationMs,
      'volume': app.desktopVolume,
      'playMode': app.playMode.id,
      'isFavorite': app.isFavorite(song),
      'lyricLine': app.liveLyricNotifier.value,
      'qualityLabel': app.activeQuality.label,
      'currentIndex': app.currentIndex,
      'queueJson': jsonEncode(queueSlice),
    });
  }

  void _ensurePolling() {
    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final app = _boundApp;
      if (app == null) return;
      if (hostRunning) {
        unawaited(pushLocalSnapshotToHost(app));
        final events = await MeluneNativeSystem.instance.lanHostPollCommands();
        for (final ev in events) {
          _handleHostIncomingEvent(app, ev);
        }
      }
      if (hasPairedRemote) {
        unawaited(refreshRemoteSnapshot(silent: true));
      }
    });
  }

  @visibleForTesting
  void handleHostIncomingEventForTest(MeluneAppState app, Map<String, dynamic> ev) =>
      _handleHostIncomingEvent(app, ev);

  void _handleHostIncomingEvent(MeluneAppState app, Map<String, dynamic> ev) {
    final type = (ev['type'] ?? '').toString();
    final data = ev['data'] is Map
        ? Map<String, dynamic>.from(ev['data'] as Map)
        : const <String, dynamic>{};
    if (type == 'remote-command' || type == 'command') {
      final action = (data['command'] ?? data['action'] ?? data['cmd'] ?? '').toString();
      switch (action) {
        case 'play':
          if (!app.isPlaying) unawaited(app.togglePlay());
          break;
        case 'pause':
          if (app.isPlaying) unawaited(app.togglePlay());
          break;
        case 'toggle':
        case 'togglePlay':
          unawaited(app.togglePlay());
          break;
        case 'next':
          unawaited(app.nextTrack());
          break;
        case 'prev':
        case 'previous':
          unawaited(app.previousTrack());
          break;
        case 'seek':
          final rawVal = data['positionMs'] ?? data['value'];
          if (rawVal is num) {
            final ms = data['positionMs'] != null
                ? rawVal.toInt()
                : (rawVal > 5000 ? rawVal.toInt() : (rawVal * 1000).round());
            unawaited(app.seekTo(ms));
          }
          break;
        case 'volume':
          final rawVol = data['value'];
          if (rawVol is num) {
            final v = rawVol > 1.0 ? (rawVol / 100.0) : rawVol.toDouble();
            app.setDesktopVolume(v.clamp(0.0, 1.0));
          }
          break;
        case 'playMode':
          final modeStr = (data['value'] ?? '').toString().trim().toLowerCase();
          if (modeStr.contains('shuffle')) {
            app.setPlayMode(PlayMode.shuffle);
          } else if (modeStr.contains('repeat') || modeStr.contains('single')) {
            app.setPlayMode(PlayMode.repeatOne);
          } else if (modeStr.isNotEmpty) {
            app.setPlayMode(PlayMode.sequence);
          } else {
            app.cyclePlayMode();
          }
          break;
        case 'favorite':
          if (app.currentSong != null) unawaited(app.toggleFavorite(app.currentSong!));
          break;
      }
    } else if (type == 'handoff-incoming' || type == 'handoff-play') {
      final rawPayload = data['payload'] is Map
          ? Map<String, dynamic>.from(data['payload'] as Map)
          : data;
      final startPos = _extractPositionMs(rawPayload);
      final rawQueue = rawPayload['queue'];
      if (rawQueue is List && rawQueue.isNotEmpty) {
        final songs = rawQueue
            .whereType<Map>()
            .map((m) => decodeCompatSong(Map<String, dynamic>.from(m)))
            .toList();
        if (songs.isNotEmpty) {
          final rawIdx = (rawPayload['currentIndex'] as num?)?.toInt() ?? 0;
          final safeIdx = rawIdx.clamp(0, songs.length - 1);
          unawaited(app.playQueue(songs, safeIdx).then((_) {
            if (startPos > 1500) unawaited(app.seekTo(startPos));
          }));
          app.showToast('已接力播放「${songs[safeIdx].title}」（共 ${songs.length} 首）');
          return;
        }
      }
      final rawSong = rawPayload['song'] is Map
          ? Map<String, dynamic>.from(rawPayload['song'] as Map)
          : null;
      if (rawSong != null) {
        final s = decodeCompatSong(rawSong);
        unawaited(app.playQueue([s], 0).then((_) {
          if (startPos > 1500) unawaited(app.seekTo(startPos));
        }));
        app.showToast('已接力播放「${s.title}」');
      }
    } else if (type == 'queue-insert-next') {
      final rawPayload = data['payload'] is Map
          ? Map<String, dynamic>.from(data['payload'] as Map)
          : data;
      final rawSong = rawPayload['song'] is Map
          ? Map<String, dynamic>.from(rawPayload['song'] as Map)
          : rawPayload;
      if ((rawSong['title'] ?? '').toString().trim().isNotEmpty) {
        final s = decodeCompatSong(rawSong);
        app.addNextInQueue(s);
        final from = (data['fromDeviceName'] ?? '远端设备').toString();
        app.showToast('$from 推送「${s.title}」为下一首');
      }
    } else if (type == 'handoff-pulled') {
      if (app.isPlaying) {
        unawaited(app.togglePlay());
      }
      final toName = (data['toDeviceName'] ?? '远端设备').toString();
      app.showToast('播放已无缝接力至 $toName');
    } else if (type == 'peer-connected') {
      unawaited(refreshHostStatus());
      app.showToast('已连接设备：${data['deviceName'] ?? '弥音设备'}');
    }
  }

  Future<void> discoverPeers({MeluneAppState? app}) async {
    if (scanning || disableAutoStartInTests) return;
    if (app != null && !hostRunning) {
      await startHost(app, silent: true);
    } else if (_boundApp != null && !hostRunning) {
      await startHost(_boundApp!, silent: true);
    }
    scanning = true;
    notifyListeners();
    try {
      discoveredPeers = await MeluneNativeSystem.instance.lanDiscoverPeers(
        timeoutMs: 2800,
      );
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  /// Pure parser supporting ALL MELUNE Connect 2.0 QR & text formats:
  /// 1. PC v2.9.1 / v3.0 Web Remote QR: `http://192.168.x.x:43828/?pin=123456` (or without pin)
  /// 2. App deep-link QR: `melune://connect?ip=192.168.x.x&port=43828&pin=123456`
  /// 3. Copied pairing text: `192.168.x.x:43828 PIN:123456`
  static ({String ip, int port, String pin})? parseQrPairingPayload(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return null;
    final uri = Uri.tryParse(clean);
    if (uri != null) {
      final scheme = uri.scheme.toLowerCase();
      if (scheme == 'melune') {
        final ip = (uri.queryParameters['ip'] ?? uri.host).trim();
        final port = int.tryParse(uri.queryParameters['port'] ?? '') ??
            (uri.hasPort ? uri.port : 43828);
        final pin = (uri.queryParameters['pin'] ?? uri.queryParameters['code'] ?? '').trim();
        if (ip.isNotEmpty) return (ip: ip, port: port, pin: pin);
      } else if ((scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty) {
        final ip = uri.host.trim();
        final port = uri.hasPort ? uri.port : 43828;
        final pin = (uri.queryParameters['pin'] ?? uri.queryParameters['code'] ?? '').trim();
        return (ip: ip, port: port, pin: pin);
      }
    }
    final m = RegExp(r'(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{2,5}))?.*?(\d{6})').firstMatch(clean);
    if (m != null) {
      final ip = m.group(1)!;
      final port = int.tryParse(m.group(2) ?? '') ?? 43828;
      final pin = m.group(3)!;
      return (ip: ip, port: port, pin: pin);
    }
    final ipOnly = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{2,5}))?$').firstMatch(clean);
    if (ipOnly != null) {
      return (
        ip: ipOnly.group(1)!,
        port: int.tryParse(ipOnly.group(2) ?? '') ?? 43828,
        pin: '',
      );
    }
    return null;
  }

  static String computeAccountFingerprint(String secret) {
    final clean = secret.trim();
    if (clean.isEmpty) return '';
    final bytes = crypto.sha256.convert(utf8.encode('melune-fp-v1:$clean')).bytes;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return hex.substring(0, 24);
  }

  static String computeAutoAuthProof(String secret, String nonce, String clientDeviceId) {
    final mac = crypto.Hmac(crypto.sha256, utf8.encode(secret.trim()));
    final digest = mac.convert(utf8.encode('$nonce:$clientDeviceId'));
    return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  String _humanizeLanError(Object e, String ip, int port) {
    final s = e.toString().toLowerCase();
    if (s.contains('timed out') || s.contains('timeout')) {
      return '连接 $ip:$port 超时：请确认与对方在同一 Wi-Fi，且电脑防火墙放行 TCP $port（或关闭路由器 AP 隔离）';
    }
    if (s.contains('connection refused') || s.contains('refused')) {
      return '对方未开启接力服务（$ip:$port 拒绝连接），请先在对方弥音点击「开启服务」';
    }
    if (s.contains('network is unreachable') || s.contains('no route to host')) {
      return '局域网不可达：请确认手机与目标设备连接在同一局域网段';
    }
    return '连接远端失败：$e';
  }

  /// Parse any QR/URL/text payload and pair via PIN or zero-PIN same-account handshake!
  Future<({bool ok, String message})> pairFromQrUrl(String rawUrl) async {
    final parsed = parseQrPairingPayload(rawUrl);
    if (parsed == null) {
      return (ok: false, message: '未识别到有效的弥音接力二维码或配对信息');
    }
    if (parsed.pin.length >= 4) {
      return pairWithPeer(ip: parsed.ip, port: parsed.port, pin: parsed.pin);
    }
    final secret = deriveAccountConnectSecret(_boundApp?.account?.userid);
    if (secret.isNotEmpty) {
      return tryAutoPairWithPeer(
        ip: parsed.ip,
        port: parsed.port,
        accountSecret: secret,
      );
    }
    return (ok: false, message: '二维码未含 6 位 PIN，请登录同账号或手动输入 PIN 配对');
  }

  /// Zero-PIN Same-Account HMAC-SHA256 Handshake (`GET /api/v1/challenge` -> `POST /api/v1/auth/auto`).
  /// Matches MELUNE PC `connect.rs:1374-1435` & Android `MeluneLanHostServer.kt` 1:1!
  Future<({bool ok, String message})> tryAutoPairWithPeer({
    required String ip,
    required int port,
    required String accountSecret,
    String? fallbackName,
  }) async {
    final secret = deriveAccountConnectSecret(accountSecret);
    if (secret.isEmpty) {
      return (ok: false, message: '请先登录同一酷狗账号或使用 6 位 PIN 配对');
    }
    await _ensureClientIdentity();
    try {
      final ch = await _getJson(
        'http://${ip.trim()}:$port/api/v1/challenge',
        includeAuth: false,
      );
      final nonce = (ch['nonce'] ?? '').toString().trim();
      if (nonce.isEmpty) {
        return (ok: false, message: '对方未返回握手挑战，请改用 6 位 PIN 配对');
      }
      final cid = deviceId.isNotEmpty
          ? deviceId
          : 'phone-${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}';
      final proof = computeAutoAuthProof(secret, nonce, cid);
      final res = await _postJson(
        'http://${ip.trim()}:$port/api/v1/auth/auto',
        body: {
          'nonce': nonce,
          'clientDeviceId': cid,
          'clientDeviceName': deviceName,
          'platform': _clientPlatformTag,
          'proof': proof,
          if (hostRunning && hostPort > 0) 'clientHostPort': hostPort,
        },
        includeAuth: false,
      );
      final token = (res['token'] ?? '').toString().trim();
      if (token.isEmpty) {
        return (
          ok: false,
          message: (res['error'] ?? '同账号免密握手未匹配，请输入对方 6 位 PIN 配对').toString(),
        );
      }
      return await _finalizePairSuccess(
        ip: ip.trim(),
        port: port,
        token: token,
        name: (res['deviceName'] ?? fallbackName ?? ip).toString(),
        platform: (res['platform'] ?? 'desktop').toString(),
      );
    } catch (e) {
      return (ok: false, message: _humanizeLanError(e, ip.trim(), port));
    }
  }

  String get _clientPlatformTag => localPlatformTag;

  Future<({bool ok, String message})> _finalizePairSuccess({
    required String ip,
    required int port,
    required String token,
    required String name,
    required String platform,
  }) async {
    remoteIp = ip;
    remotePort = port;
    remoteToken = token;
    remoteDeviceName = name;
    remotePlatform = platform;
    remoteOnline = true;
    await _savePeer();
    _ensurePolling();
    unawaited(refreshRemoteSnapshot(silent: true));
    unawaited(fetchRemoteNasTracks());
    notifyListeners();
    return (ok: true, message: '已配对：$remoteDeviceName');
  }

  /// Authenticates using exact MELUNE Connect 2.0 wire route (`POST /api/v1/auth/pair`).
  Future<({bool ok, String message})> pairWithPeer({
    required String ip,
    required int port,
    required String pin,
    String? fallbackName,
  }) async {
    await _ensureClientIdentity();
    try {
      final cid = deviceId.isNotEmpty
          ? deviceId
          : 'phone-${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}';
      final res = await _postJson(
        'http://${ip.trim()}:$port/api/v1/auth/pair',
        body: {
          'pin': pin.trim(),
          'clientDeviceId': cid,
          'clientDeviceName': deviceName,
          'platform': _clientPlatformTag,
          if (hostRunning && hostPort > 0) 'clientHostPort': hostPort,
        },
        includeAuth: false,
      );
      final token = (res['token'] ?? '').toString().trim();
      if (token.isEmpty) {
        return (
          ok: false,
          message: (res['error'] ?? 'PIN 配对失败，请核对局域网与 6 位配对码').toString(),
        );
      }
      return await _finalizePairSuccess(
        ip: ip.trim(),
        port: port,
        token: token,
        name: (res['deviceName'] ?? fallbackName ?? ip).toString(),
        platform: (res['platform'] ?? 'desktop').toString(),
      );
    } catch (e) {
      return (ok: false, message: _humanizeLanError(e, ip.trim(), port));
    }
  }

  Future<void> unpairRemote() async {
    if (hasPairedRemote) {
      unawaited(
        _postJson('http://$remoteIp:$remotePort/api/v1/auth/disconnect', body: const {})
            .catchError((_) => const <String, dynamic>{}),
      );
    }
    remoteIp = '';
    remotePort = 0;
    remoteToken = '';
    remoteDeviceName = '';
    remoteOnline = false;
    remoteSnapshot = const {};
    remoteNasTracks = const [];
    await _savePeer();
    notifyListeners();
  }

  Future<void> refreshRemoteSnapshot({bool silent = false}) async {
    if (!hasPairedRemote) return;
    try {
      final res = await _getJson('http://$remoteIp:$remotePort/api/v1/status');
      if (res['ok'] == true || res['playback'] is Map) {
        final pb = res['playback'] is Map
            ? Map<String, dynamic>.from(res['playback'] as Map)
            : res;
        remoteSnapshot = pb;
        remoteOnline = true;
      } else {
        remoteOnline = false;
      }
    } catch (_) {
      remoteOnline = false;
    }
    notifyListeners();
  }

  Future<bool> sendRemoteCommand(
    String command, {
    dynamic value,
  }) async {
    if (!hasPairedRemote) return false;
    try {
      final res = await _postJson(
        'http://$remoteIp:$remotePort/api/v1/control',
        body: {
          'command': command,
          'value': ?value,
        },
      );
      unawaited(refreshRemoteSnapshot(silent: true));
      return res['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Push currently playing track + queue to paired PC/Tablet/TV/Phone (`POST /api/v1/handoff/push`)!
  /// Dual-compatible with BOTH v2.9.1 PC (`queue + currentIndex + positionSec`) AND v3.0 (`song + positionMs`).
  Future<({bool ok, String message})> pushCurrentTrackToRemote(
    MeluneAppState app,
  ) async {
    final song = app.currentSong;
    if (song == null) return (ok: false, message: '当前暂无正在播放的歌曲');
    if (!hasPairedRemote) return (ok: false, message: '请先配对一台远端弥音设备');
    try {
      final posMs = app.interpolatedPositionMs;
      final window = app.queue.isNotEmpty ? app.queue.take(50).toList() : <Song>[song];
      final idxInWindow = window.indexWhere((s) => s.id == song.id);
      final encodedQueue = (idxInWindow >= 0 ? window : <Song>[song, ...window.take(49)])
          .map(encodeDualCompatSong)
          .toList();
      final safeIdx = idxInWindow >= 0 ? idxInWindow : 0;
      final res = await _postJson(
        'http://$remoteIp:$remotePort/api/v1/handoff/push',
        body: {
          'queue': encodedQueue,
          'currentIndex': safeIdx,
          'song': encodeDualCompatSong(song),
          'positionMs': posMs,
          'positionSec': posMs / 1000.0,
          'playMode': app.playMode.id,
          'isPlaying': true,
          'autoPlay': true,
        },
      );
      final ok = res['ok'] == true;
      return (
        ok: ok,
        message: ok
            ? '已将「${song.title}」接力推送到 $remoteDeviceName'
            : (res['error'] ?? '推送失败，请确认远端在线').toString(),
      );
    } catch (e) {
      return (ok: false, message: _humanizeLanError(e, remoteIp, remotePort));
    }
  }

  /// Push a track to play next on paired remote device (`POST /api/v1/queue/insert-next`).
  Future<({bool ok, String message})> pushTrackNextToRemote(Song song) async {
    if (!hasPairedRemote) return (ok: false, message: '请先配对一台远端弥音设备');
    try {
      final res = await _postJson(
        'http://$remoteIp:$remotePort/api/v1/queue/insert-next',
        body: {'song': encodeDualCompatSong(song)},
      );
      final ok = res['ok'] == true;
      return (
        ok: ok,
        message: ok
            ? '已推送「${song.title}」到 $remoteDeviceName 下一首播放'
            : (res['error'] ?? '推送下一首失败').toString(),
      );
    } catch (e) {
      return (ok: false, message: _humanizeLanError(e, remoteIp, remotePort));
    }
  }

  /// Pull remote playback snapshot to continue playing seamlessly on this device (`GET /api/v1/handoff/pull`)!
  Future<({bool ok, String message})> pullRemoteTrackToLocal(
    MeluneAppState app,
  ) async {
    if (!hasPairedRemote) return (ok: false, message: '请先配对一台远端弥音设备');
    try {
      final res = await _getJson('http://$remoteIp:$remotePort/api/v1/handoff/pull');
      final pb = res['playback'] is Map
          ? Map<String, dynamic>.from(res['playback'] as Map)
          : const <String, dynamic>{};
      final idx = (pb['currentIndex'] as num?)?.toInt() ?? 0;
      final posMs = _extractPositionMs(pb);

      List<Song> songs = const [];
      final rawQueueStr = pb['queueJson']?.toString() ?? '';
      if (rawQueueStr.startsWith('[')) {
        final dec = jsonDecode(rawQueueStr);
        if (dec is List) {
          songs = dec
              .whereType<Map>()
              .map((m) => decodeCompatSong(Map<String, dynamic>.from(m)))
              .toList();
        }
      } else if (pb['queue'] is List) {
        songs = (pb['queue'] as List)
            .whereType<Map>()
            .map((m) => decodeCompatSong(Map<String, dynamic>.from(m)))
            .toList();
      } else if (pb['song'] is Map) {
        songs = [decodeCompatSong(Map<String, dynamic>.from(pb['song'] as Map))];
      } else if ((pb['title'] ?? '').toString().trim().isNotEmpty) {
        songs = [decodeCompatSong(pb)];
      }

      if (songs.isNotEmpty) {
        final safeIdx = idx.clamp(0, songs.length - 1);
        await app.playQueue(songs, safeIdx);
        if (posMs > 1500) unawaited(app.seekTo(posMs));
        return (ok: true, message: '已接力拉取「${songs[safeIdx].title}」到本机');
      }
      return (ok: false, message: '远端当前没有正在播放的可接力队列');
    } catch (e) {
      return (ok: false, message: _humanizeLanError(e, remoteIp, remotePort));
    }
  }

  /// Fetch remote PC/Tablet local lossless NAS library (`GET /api/v1/library/local`).
  Future<void> fetchRemoteNasTracks({String query = ''}) async {
    if (!hasPairedRemote) return;
    loadingNas = true;
    notifyListeners();
    try {
      final q = query.trim().isNotEmpty
          ? '?q=${Uri.encodeQueryComponent(query.trim())}'
          : '';
      final res = await _getJson(
        'http://$remoteIp:$remotePort/api/v1/library/local$q',
      );
      final raw = res['tracks'] ?? res['list'];
      if (raw is List) {
        remoteNasTracks = raw
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
    } catch (_) {}
    loadingNas = false;
    notifyListeners();
  }

  /// Stream a remote PC lossless FLAC/WAV/DSD track directly on this phone (`GET /api/v1/stream/local`)!
  Future<void> playRemoteNasTrack(
    MeluneAppState app,
    Map<String, dynamic> track,
  ) async {
    if (!hasPairedRemote) return;
    final id = (track['id'] ?? '').toString();
    if (id.isEmpty) return;
    final encodedId = Uri.encodeQueryComponent(id);
    final encodedTok = Uri.encodeQueryComponent(remoteToken);
    final streamUrl =
        'http://$remoteIp:$remotePort/api/v1/stream/local?id=$encodedId&token=$encodedTok';
    final song = Song(
      id: 'nas_$id',
      hash: '',
      title: (track['title'] ?? '无损曲目').toString(),
      artist: (track['artist'] ?? remoteDeviceName).toString(),
      album: (track['album'] ?? '电脑无损 NAS').toString(),
      durationSec: (track['duration'] as num?)?.toInt() ?? 0,
      coverUrl: '',
      resolvedUrl: streamUrl,
      streamHeaders: {'Authorization': 'Bearer $remoteToken'},
      sourcePlatform: 'LAN NAS · ${track['format'] ?? 'FLAC'}',
      fileFormat: (track['format'] ?? 'FLAC').toString(),
    );
    await app.playQueue([song], 0);
  }

  void _attachReverseHeaders(HttpClientRequest req) {
    if (hostRunning && hostPort > 0) {
      req.headers.set('X-Melune-Host-Port', '$hostPort');
      if (deviceId.isNotEmpty) req.headers.set('X-Melune-Host-Device-Id', deviceId);
      req.headers.set('X-Melune-Host-Device-Name', Uri.encodeComponent(deviceName));
      req.headers.set('X-Melune-Host-Platform', _clientPlatformTag);
      if (hostPin.isNotEmpty) req.headers.set('X-Melune-Host-Pin', hostPin);
      final fp = computeAccountFingerprint(
        deriveAccountConnectSecret(_boundApp?.account?.userid),
      );
      if (fp.isNotEmpty) req.headers.set('X-Melune-Account-Fp', fp);
    }
  }

  Map<String, dynamic> _decodeResponseMap(String text, int statusCode) {
    final trimmed = text.trim();
    if (trimmed.isNotEmpty && trimmed.startsWith('{')) {
      try {
        final dec = jsonDecode(trimmed);
        if (dec is Map) return Map<String, dynamic>.from(dec);
      } catch (_) {}
    }
    return {
      'ok': statusCode >= 200 && statusCode < 300,
      if (statusCode >= 400) 'error': 'HTTP $statusCode 响应异常',
    };
  }

  Future<Map<String, dynamic>> _getJson(String url, {bool includeAuth = true}) async {
    final req = await _http.getUrl(Uri.parse(url));
    if (includeAuth && remoteToken.isNotEmpty) {
      req.headers.set('Authorization', 'Bearer $remoteToken');
    }
    _attachReverseHeaders(req);
    final resp = await req.close().timeout(const Duration(seconds: 6));
    final text = await utf8.decodeStream(resp);
    return _decodeResponseMap(text, resp.statusCode);
  }

  Future<Map<String, dynamic>> _postJson(
    String url, {
    required Map<String, dynamic> body,
    bool includeAuth = true,
  }) async {
    final req = await _http.postUrl(Uri.parse(url));
    // CRITICAL: Explicitly encode UTF-8 bytes & set `contentLength` so Dart's HttpClient
    // sends a real `Content-Length` header instead of `Transfer-Encoding: chunked`!
    // Both MELUNE PC `connect.rs` and Android `MeluneLanHostServer.kt` read by `Content-Length`.
    final bytes = utf8.encode(jsonEncode(body));
    req.headers.set('Content-Type', 'application/json; charset=utf-8');
    req.contentLength = bytes.length;
    if (includeAuth && remoteToken.isNotEmpty) {
      req.headers.set('Authorization', 'Bearer $remoteToken');
    }
    _attachReverseHeaders(req);
    req.add(bytes);
    final resp = await req.close().timeout(const Duration(seconds: 6));
    final text = await utf8.decodeStream(resp);
    return _decodeResponseMap(text, resp.statusCode);
  }
}
