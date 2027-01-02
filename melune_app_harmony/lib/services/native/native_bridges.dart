import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/audio/cross_platform_audio_engine.dart';
import 'package:melune_v3/services/desktop/desktop_local_scanner.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/sync/dart_lan_host_server.dart';

/// Strongly-typed Flutter Platform Channel client for MELUNE's Kotlin Media3/DSP/Convolver/DLNA service.
class MeluneNativePlayer {
  MeluneNativePlayer._();
  static final MeluneNativePlayer instance = MeluneNativePlayer._();

  static const _method = MethodChannel('com.xhd2005.puretone.v3/player');
  static const _events = EventChannel('com.xhd2005.puretone.v3/player_events');

  Stream<Map<String, dynamic>>? _broadcast;

  /// 原生预热发现直链过期时会反向叫一声：Dart 收到就重新取址、重推 syncUpcomingTracks。
  StreamController<String>? _upcomingStaleCtl;

  Stream<String> get upcomingStale {
    if (_upcomingStaleCtl != null) return _upcomingStaleCtl!.stream;
    final ctl = StreamController<String>.broadcast();
    _upcomingStaleCtl = ctl;
    try {
      _method.setMethodCallHandler((call) async {
        if (call.method == 'upcomingStale') {
          final args = call.arguments;
          final key = args is Map ? '${args['cacheKey'] ?? ''}' : '';
          if (!ctl.isClosed) ctl.add(key);
        }
        return null;
      });
    } catch (e) {
      debugPrint('[MeluneNativePlayer] upcomingStale handler failed: $e');
    }
    return ctl.stream;
  }

  Stream<Map<String, dynamic>> get events {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      return CrossPlatformAudioEngine.instance.events;
    }
    if (_broadcast != null) return _broadcast!;
    try {
      _broadcast = _events
          .receiveBroadcastStream()
          .where((e) => e is Map)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .asBroadcastStream();
    } catch (_) {
      _broadcast = const Stream<Map<String, dynamic>>.empty().asBroadcastStream();
    }
    return _broadcast!;
  }

  Future<T?> _safeInvoke<T>(String method, [Map<String, dynamic>? args]) async {
    try {
      return await _method.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('[MeluneNativePlayer] $method failed: $e');
      return null;
    }
  }

  /// 成品缓存 / 预热的稳定身份：本曲自带酷狗 hash 优先，跨平台曲目用调用方补进来的
  /// 同名匹配 hash（见 [MeluneAppState._nativeHashHint]）。空串表示没有可用身份。
  static String _stableHash(Song song, String hashHint) {
    if (song.hash.isNotEmpty) return song.hash;
    if (song.isLiveStream) return '';
    return hashHint;
  }

  /// 交给原生的 cacheKey：`kg_<hash>`（酷狗系 / 同名匹配）或 `pl_<id>`（插件音源）。
  /// 拿不到稳定身份时返回 null，原生会退回用播放地址做键（地址带签名，等于永不命中）。
  static String? _cacheKeyFor(Song song, String hashHint) {
    final stable = _stableHash(song, hashHint);
    if (stable.isNotEmpty && !song.isLiveStream) return 'kg_${stable.toLowerCase()}';
    if (song.isPluginSource) return 'pl_${song.id}';
    return null;
  }

  Future<bool> loadAndPlay({
    required String url,
    required Song song,
    required int trackSeq,
    required int queueIndex,
    int startPositionMs = 0,
    bool autoPlay = true,
    Map<String, String>? headers,
    String hashHint = '',
    /// 试听片段这类「地址里的音频比曲目短」的情况：用真实音频时长顶掉元数据时长
    int durationOverrideMs = 0,
    /// 上游 beta9：显式指定 SimpleCache 键（质量/音源隔离），传了就压过默认推导
    String? cacheKey,
    bool allowDefaultCacheKey = true,  }) async {
    final mergedHeaders = <String, String>{
      ...?song.streamHeaders,
      ...?headers,
    };
    if (CrossPlatformAudioEngine.isActivePlatform) {
      return CrossPlatformAudioEngine.instance.loadAndPlay(
        url: url,
        trackSeq: trackSeq,
        startPositionMs: startPositionMs,
        autoPlay: autoPlay,
        headers: mergedHeaders.isNotEmpty ? mergedHeaders : null,
      );
    }
    // 显式 cacheKey 优先；否则退回稳定身份推导（酷狗 hash / 同名匹配 / 插件 pl_<id>）
    final effectiveCacheKey = cacheKey ??
        (allowDefaultCacheKey ? _cacheKeyFor(song, hashHint) : null);
    final ok = await _safeInvoke<bool>('loadAndPlay', {
      'url': url,
      'autoPlay': autoPlay,
      'trackSeq': trackSeq,
      'queueIndex': queueIndex,
      'startPositionMs': startPositionMs,
      if (durationOverrideMs > 0) 'durationOverrideMs': durationOverrideMs,
      'cacheKey': effectiveCacheKey,      'songId': song.id,
      'hash': _stableHash(song, hashHint),
      'albumId': song.albumId ?? '',
      'mixSongId': song.mixSongId ?? 0,
      if (mergedHeaders.isNotEmpty) 'headers': mergedHeaders,
      'metadata': {
        'title': song.title,
        'artist': song.artist,
        'album': song.album,
        'coverUrl': song.coverUrl,
        'durationMs': song.durationSec * 1000,
      },
    });
    return ok == true;
  }

  Future<bool> loadTrackWithCrossfade({
    required String url,
    required Song song,
    required int trackSeq,
    required int queueIndex,
    int fadeDurationMs = 950,
    bool autoPlay = true,
    Map<String, String>? headers,
    String hashHint = '',
    /// 试听片段/截断源：用真实音频时长顶掉元数据时长，进度条才不会在片段末尾突然跳满
    int durationOverrideMs = 0,
    /// 上游 beta9：显式指定 SimpleCache 键（质量/音源隔离），传了就压过默认推导
    String? cacheKey,
    bool allowDefaultCacheKey = true,  }) async {
    final mergedHeaders = <String, String>{
      ...?song.streamHeaders,
      ...?headers,
    };
    if (CrossPlatformAudioEngine.isActivePlatform) {
      return CrossPlatformAudioEngine.instance.loadAndPlay(
        url: url,
        trackSeq: trackSeq,
        startPositionMs: 0,
        autoPlay: autoPlay,
        headers: mergedHeaders.isNotEmpty ? mergedHeaders : null,
      );
    }
    // 显式 cacheKey 优先；否则退回稳定身份推导（酷狗 hash / 同名匹配 / 插件 pl_<id>）
    final effectiveCacheKey = cacheKey ??
        (allowDefaultCacheKey ? _cacheKeyFor(song, hashHint) : null);
    final ok = await _safeInvoke<bool>('loadTrackWithCrossfade', {
      'url': url,
      'autoPlay': autoPlay,
      'trackSeq': trackSeq,
      'queueIndex': queueIndex,
      // 上限必须放到 6500：设置里最高档是 6.0 秒，之前 clamp 到 5000，
      // 选 4.0s/6.0s 都被压成 5s 或被下面 Dart 钳位，看着像「设置没生效」
      'fadeDurationMs': fadeDurationMs.clamp(150, 6500),
      if (durationOverrideMs > 0) 'durationOverrideMs': durationOverrideMs,
      'cacheKey': effectiveCacheKey,      'songId': song.id,
      'hash': _stableHash(song, hashHint),
      'albumId': song.albumId ?? '',
      'mixSongId': song.mixSongId ?? 0,
      if (mergedHeaders.isNotEmpty) 'headers': mergedHeaders,
      'metadata': {
        'title': song.title,
        'artist': song.artist,
        'album': song.album,
        'coverUrl': song.coverUrl,
        'durationMs': song.durationSec * 1000,
      },
    });
    return ok == true;
  }

  /// Sync next 1-2 pre-resolved tracks (including hashless plugin tracks) into
  /// native ExoPlayer Media3 queue + SimpleCache background pre-cacher (Fixes #131).
  Future<void> syncUpcomingTracks(List<Map<String, dynamic>> entries) async {
    if (CrossPlatformAudioEngine.isActivePlatform) return;
    await _safeInvoke('syncUpcomingTracks', {'entries': entries});
  }

  /// 冷启恢复上次曲目时，把歌名/歌手/封面推给系统会话（锁屏、控制中心、蓝牙）。
  /// 只改展示信息，不设音源、不动播放态——音源要等真正起播时再由 loadAndPlay 设。
  Future<void> updateNowPlaying({
    required Song song,
    int durationMs = 0,
  }) async {
    if (CrossPlatformAudioEngine.isActivePlatform) return;
    await _safeInvoke<bool>('setNowPlayingMeta', {
      'metadata': {
        'title': song.title,
        'artist': song.artist,
        'album': song.album,
        'coverUrl': song.coverUrl,
        'durationMs': durationMs > 0 ? durationMs : song.durationSec * 1000,
      },
    });
  }

  Future<void> play() async {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      await CrossPlatformAudioEngine.instance.play();
      return;
    }
    await _safeInvoke('play');
  }

  Future<void> pause() async {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      await CrossPlatformAudioEngine.instance.pause();
      return;
    }
    await _safeInvoke('pause');
  }

  Future<void> stop() async {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      await CrossPlatformAudioEngine.instance.stop();
      return;
    }
    await _safeInvoke('stop');
  }

  Future<void> seekTo(int positionMs) async {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      await CrossPlatformAudioEngine.instance.seekTo(positionMs);
      return;
    }
    await _safeInvoke('seekTo', {'positionMs': positionMs});
  }

  Future<void> setVolume(double volume) async {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      await CrossPlatformAudioEngine.instance.setVolume(volume);
      return;
    }
    await _safeInvoke('setVolume', {'volume': volume.clamp(0.0, 1.0)});
  }

  Future<void> setSpeed(double speed) async {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      await CrossPlatformAudioEngine.instance.setSpeed(speed);
      return;
    }
    await _safeInvoke('setSpeed', {'speed': speed.clamp(0.5, 2.0)});
  }

  Future<void> setRepeatOne(bool enabled) async {
    if (CrossPlatformAudioEngine.isActivePlatform) {
      await CrossPlatformAudioEngine.instance.setRepeatOne(enabled);
      return;
    }
    await _safeInvoke('setRepeatOne', {'enabled': enabled});
  }
  /// 卡片在 App 没起（Dart 事件通道还没人听）时按下的上一首/下一首/红心，
  /// 原生会先落盘；App 起来后在这里一次取走并补执行，取完即清。
  Future<List<String>> takePendingCardActions() async {
    final raw = await _safeInvoke<List<Object?>>('takePendingCardActions');
    if (raw == null) return const <String>[];
    return raw
        .map((e) => '$e'.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
  }
  Future<void> setFavoriteState(bool favorite) async =>
      _safeInvoke('setFavoriteState', {'favorite': favorite});
  /// 卡片「保鲜直链」：把刚取到（或刚重新取到）的地址与头交给原生落盘一份，
  /// 杀掉 App 后卡面点播放才能走原生快路（不起 Flutter 直接出声）。
  Future<void> primeCardStream(Map<String, Object?> payload) async =>
      _safeInvoke('primeCardStream', {'payload': jsonEncode(payload)});
  Future<void> setPlayModeState(PlayMode mode) async =>
      _safeInvoke('setPlayModeState', {'mode': mode.id});
  Future<void> setEqPreset(String presetId) async =>
      _safeInvoke('setEqPreset', {'preset': presetId});
  Future<void> setEqBands(List<double> bands) async =>
      _safeInvoke('setEqBands', {'bands': bands});
  Future<void> setLoudnessLeveling(bool enabled, double targetLufs) async =>
      _safeInvoke('setLoudnessLeveling', {
        'enabled': enabled,
        'targetLufs': targetLufs,
      });

  Future<Map<String, dynamic>> setExclusiveAudioMode(bool enabled) async {
    final res = await _safeInvoke<Map<Object?, Object?>>(
      'setExclusiveAudioMode',
      {'enabled': enabled},
    );
    return res != null ? Map<String, dynamic>.from(res) : const {'requested': false, 'active': false};
  }

  Future<Map<String, dynamic>> getExclusiveAudioStatus() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('getExclusiveAudioStatus');
    return res != null ? Map<String, dynamic>.from(res) : const {'requested': false, 'active': false};
  }

  Future<void> setTransitionConfig(
    String mode,
    int durationMs, {
    bool beatSync = true,
    bool fadeInEnabled = true,
    int fadeInMs = 500,
  }) async =>
      _safeInvoke('setTransitionConfig', {
        'mode': mode,
        'durationMs': durationMs,
        'beatSync': beatSync,
        'fadeInEnabled': fadeInEnabled,
        'fadeInMs': fadeInMs,
      });

  Future<void> setOutputGainDb(double gainDb) async =>
      _safeInvoke('setOutputGainDb', {'gainDb': gainDb});

  Future<void> setIgnoreBriefAudioFocusLoss(bool enabled) async =>
      _safeInvoke('setIgnoreBriefAudioFocusLoss', {'enabled': enabled});

  Future<({int usedBytes, int maxBytes})> getAudioCacheStats() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('getAudioCacheStats');
    return (
      usedBytes: (res?['usedBytes'] as num?)?.toInt() ?? 0,
      maxBytes: (res?['maxBytes'] as num?)?.toInt() ?? 2048 * 1024 * 1024,
    );
  }

  Future<void> setAudioCacheMaxMb(int maxMb) async =>
      _safeInvoke('setAudioCacheMaxMb', {'maxMb': maxMb});

  Future<void> clearAudioCache() async => _safeInvoke('clearAudioCache');

  // ---- External Lyrics (LockScreen / Live Island / Car Bluetooth AVRCP) ----

  Future<bool> setExternalLyricsConfig({
    bool? lockScreen,
    bool? liveLyricPreferTitle,
    bool? bluetoothCarLyrics,
  }) async {
    final ok = await _safeInvoke<bool>('setExternalLyricsConfig', {
      'lockScreen': ?lockScreen,
      'liveLyricPreferTitle': ?liveLyricPreferTitle,
      'bluetoothCarLyrics': ?bluetoothCarLyrics,
    });
    return ok == true;
  }

  Future<void> setLiveLyric(String line) async =>
      _safeInvoke('setLiveLyric', {'line': line});

  // ---- Cloud Magic Song Effect Track Variants ----

  Future<({bool ok, String error})> swapTrackVariantStream({
    required String url,
    Map<String, String>? headers,
    String? variantId,
    int audioTrackIndex = -1,
  }) async {
    final res = await _safeInvoke<Map<Object?, Object?>>('swapTrackVariantStream', {
      'url': url,
      if (headers != null && headers.isNotEmpty) 'headers': headers,
      'variantId': ?variantId,
      if (audioTrackIndex >= 0) 'audioTrackIndex': audioTrackIndex,
    });
    return (
      ok: res?['ok'] == true,
      error: (res?['error'] ?? '').toString(),
    );
  }

  Future<bool> selectVariantAudioTrack(int audioTrackIndex, {String? variantId}) async {
    final ok = await _safeInvoke<bool>('selectVariantAudioTrack', {
      'audioTrackIndex': audioTrackIndex,
      'variantId': ?variantId,
    });
    return ok == true;
  }

  Future<bool> restoreOriginalTrackStream() async =>
      (await _safeInvoke<bool>('restoreOriginalTrackStream')) == true;

  /// 鸿蒙：状态栏胶囊显示歌词（把当前句顶到 AVMetadata.title，歌名退到 artist）。
  /// 系统媒体实况窗只认 title，singleLyricText 只保证锁屏/蓝牙音箱，所以只能这么做。
  Future<void> setCapsuleLyric(bool enabled) async {
    await _safeInvoke<bool>('setCapsuleLyric', {'enabled': enabled});
  }

  /// 鸿蒙：自建实况窗（LiveViewKit）——卡片与胶囊都由我们逐句写歌词。
  /// 关掉后只剩系统媒体胶囊（副行走 subtitle）。
  Future<void> setLyricCapsule(bool enabled) async {
    await _safeInvoke<bool>('setLyricCapsule', {'enabled': enabled});
  }

  // ---- Spatial Audio / Convolver IRS ----

  Future<({bool ok, String error})> applySpatialEffect({
    required String id,
    required String name,
    required String irsUrl,
    double wetMix = 0.85,
    String source = 'market',
  }) async {
    final res = await _safeInvoke<Map<Object?, Object?>>('applySpatialEffect', {
      'id': id,
      'name': name,
      'irsUrl': irsUrl,
      'wetMix': wetMix.clamp(0.0, 1.0),
      'source': source,
    });
    return (
      ok: res?['ok'] == true,
      error: (res?['error'] ?? '').toString(),
    );
  }

  Future<bool> clearSpatialEffect() async =>
      (await _safeInvoke<bool>('clearSpatialEffect')) == true;

  Future<bool> setSpatialWetMix(double wetMix) async =>
      (await _safeInvoke<bool>('setSpatialWetMix', {'wetMix': wetMix.clamp(0.0, 1.0)})) == true;

  Future<({bool ok, String id, String name, String error})> importCustomIrs({
    required String uri,
    String? name,
  }) async {
    final res = await _safeInvoke<Map<Object?, Object?>>('importCustomIrs', {
      'uri': uri,
      'name': ?name,
    });
    return (
      ok: res?['ok'] == true,
      id: (res?['id'] ?? '').toString(),
      name: (res?['name'] ?? '').toString(),
      error: (res?['error'] ?? '').toString(),
    );
  }

  Future<List<SpatialEffectItem>> listLocalSpatialEffects() async {
    final res = await _safeInvoke<List<Object?>>('listLocalSpatialEffects');
    if (res == null) return const [];
    return res
        .whereType<Map>()
        .map(
          (m) => SpatialEffectItem(
            id: (m['id'] ?? '').toString(),
            name: (m['name'] ?? '自定义空间音效').toString(),
            subtitle: (m['fileName'] ?? '').toString(),
            author: (m['source'] ?? '本地 IRS').toString(),
            isLocal: true,
          ),
        )
        .where((e) => e.id.isNotEmpty)
        .toList();
  }

  Future<bool> deleteLocalSpatialEffect(String id) async =>
      (await _safeInvoke<bool>('deleteLocalSpatialEffect', {'id': id})) == true;

  /// 系统级空间音频状态（鸿蒙专属）：自定义卷积 AVPlayer 做不到，只能读系统开关。
  Future<({bool available, bool enabled})> getSpatialAudioStatus() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('getSpatialAudioStatus');
    return (
      available: res?['available'] == true,
      enabled: res?['enabled'] == true,
    );
  }

  /// 空间音效只走系统空间音频，应用侧没有写权限，只能把用户送到系统设置页
  Future<({bool ok, String message})> openSpatialSettings() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('openSpatialSettings');
    return (
      ok: res?['ok'] == true,
      message: (res?['message'] as String?) ?? '',
    );
  }

  // ---- DLNA / UPnP Cast ----

  Future<bool> dlnaIsSupported() async =>
      (await _safeInvoke<bool>('dlnaIsSupported')) == true;

  Future<List<DlnaDeviceItem>> dlnaStartDiscovery({int timeoutMs = 4000}) async {
    final res = await _safeInvoke<Map<Object?, Object?>>(
      'dlnaStartDiscovery',
      {'timeoutMs': timeoutMs},
    );
    return _parseDlnaDevices(res?['devices']);
  }

  Future<void> dlnaStopDiscovery() async => _safeInvoke('dlnaStopDiscovery');

  Future<List<DlnaDeviceItem>> dlnaGetDevices() async {
    final res = await _safeInvoke<List<Object?>>('dlnaGetDevices');
    return _parseDlnaDevices(res);
  }

  Future<({bool ok, DlnaDeviceItem? device, String error})> dlnaProbeDevice(
    String host, {
    int port = 0,
  }) async {
    final res = await _safeInvoke<Map<Object?, Object?>>('dlnaProbeDevice', {
      'host': host.trim(),
      'port': port,
    });
    final list = _parseDlnaDevices(res?['devices']);
    final single = res?['device'] is Map ? _parseDlnaDevices([res!['device']]).firstOrNull : null;
    return (
      ok: res?['ok'] == true,
      device: single ?? list.firstOrNull,
      error: (res?['errorMessage'] ?? '').toString(),
    );
  }

  Future<({bool ok, String error})> dlnaCastTrack({
    required String udn,
    required String url,
    required Song song,
    Map<String, String>? headers,
    bool isTrial = false,
    int trackSeq = 0,
  }) async {
    final res = await _safeInvoke<Map<Object?, Object?>>('dlnaCastTrack', {
      'udn': udn,
      'url': url,
      'title': song.title,
      'artist': song.artist,
      'album': song.album,
      'coverUrl': song.coverUrl,
      'durationSec': song.durationSec,
      'durationMs': song.durationSec * 1000,
      if (headers != null && headers.isNotEmpty) 'headers': headers,
      'isTrial': isTrial,
      'trackSeq': trackSeq,
    });
    return (
      ok: res?['ok'] == true,
      error: (res?['errorMessage'] ?? '').toString(),
    );
  }

  Future<bool> dlnaControl(String action, {int? positionSec, int? volume}) async {
    final res = await _safeInvoke<Map<Object?, Object?>>('dlnaControl', {
      'action': action,
      'positionSec': ?positionSec,
      'volume': ?volume,
    });
    return res?['ok'] == true;
  }

  Future<bool> dlnaSetVolume(int volume) async {
    final res = await _safeInvoke<Map<Object?, Object?>>(
      'dlnaSetVolume',
      {'volume': volume.clamp(0, 100)},
    );
    return res?['ok'] == true;
  }

  static List<DlnaDeviceItem> _parseDlnaDevices(dynamic raw) {
    if (raw is! List) return const [];
    return raw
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
  }

  Future<void> syncLyricsTimeline(
    ParsedLyrics lyrics, {
    int offsetMs = 0,
    bool showTranslation = true,
    int? trackSeq,
  }) async {
    if (lyrics.lines.isEmpty) return;
    await _safeInvoke('setLyricsTimeline', {
      'offsetMs': offsetMs,
      'showTranslation': showTranslation,
      'trackSeq': ?trackSeq,
      'lines': [
        for (final line in lyrics.lines)
          {
            'startMs': line.startMs,
            'endMs': line.endMs,
            'text': line.text,
            'translation': line.translation ?? '',
            'phonetic': line.romanization ?? '',
            if (line.words != null)
              'words': [
                for (final w in line.words!)
                  {'startMs': w.startMs, 'endMs': w.endMs, 'text': w.text},
              ],
          },
      ],
    });
  }

  /// Syncs active queue / favorites / local catalogs to Android MediaLibraryService
  /// so vivo OriginOS Atomic Walkman (`vivomusicmix_*`) & Android Auto browse lists stay live (Fixes #139).
  Future<bool> syncBrowseCatalogs({
    List<Song>? queue,
    int? currentIndex,
    List<Song>? favorites,
    List<Song>? local,
  }) async {
    List<Map<String, dynamic>> encode(List<Song> items, int cap) => [
      for (var i = 0; i < items.length && i < cap; i++)
        {
          'id': items[i].id,
          'hash': items[i].hash,
          'title': items[i].title,
          'artist': items[i].artist,
          'album': items[i].album,
          'coverUrl': items[i].coverUrl,
          'durationMs': items[i].durationSec * 1000,
          'uri': items[i].localUri ?? '',
          'mixSongId': items[i].mixSongId ?? 0,
          'albumId': items[i].albumId ?? '',
          'queueIndex': i,
        },
    ];
    final payload = <String, dynamic>{
      if (queue != null) 'queue': encode(queue, 120),
      'currentIndex': ?currentIndex,
      if (favorites != null) 'favorites': encode(favorites, 200),
      if (local != null) 'local': encode(local, 200),
    };
    if (payload.isEmpty) return false;
    return (await _safeInvoke<bool>('syncBrowseCatalogs', payload)) == true;
  }

  /// Queries running foreground EchoPlaybackService state on cold reattach (Fixes #138).
  Future<Map<String, dynamic>?> getLivePlaybackSnapshot() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('getLivePlaybackSnapshot');
    return res != null ? Map<String, dynamic>.from(res) : null;
  }
}

/// Strongly-typed Flutter Platform Channel client for native Android system features.
class MeluneNativeSystem {
  MeluneNativeSystem._();
  static final MeluneNativeSystem instance = MeluneNativeSystem._();

  static const _channel = MethodChannel('com.xhd2005.puretone.v3/system');
  static const _sensorChannel = EventChannel('com.xhd2005.puretone.v3/sensors');
  static const _downloadsChannel = EventChannel('com.xhd2005.puretone.v3/downloads');
  static const _tvKeysChannel = EventChannel('com.xhd2005.puretone.v3/tv_keys');

  Stream<({double gx, double gy, double gz})>? _gravityBroadcast;
  Stream<Map<String, dynamic>>? _downloadsBroadcast;
  Stream<({String key, bool repeat, int keyCode, String type})>? _tvKeysBroadcast;

  /// Native Android TV Activity `dispatchKeyEvent` fallback & focus-recovery stream
  /// (Fixes Issues #140, #151 & #158 on Android 8–10 OEM TVs & projectors).
  Stream<({String key, bool repeat, int keyCode, String type})>
      get tvKeyFallbackStream {
    if (_tvKeysBroadcast != null) return _tvKeysBroadcast!;
    if (kIsWeb || !Platform.isAndroid) {
      _tvKeysBroadcast =
          const Stream<({String key, bool repeat, int keyCode, String type})>.empty()
              .asBroadcastStream();
      return _tvKeysBroadcast!;
    }
    try {
      _tvKeysBroadcast = _tvKeysChannel
          .receiveBroadcastStream()
          .where((event) => event is Map)
          .map((event) {
            final map = Map<String, dynamic>.from(event as Map);
            return (
              key: (map['key'] ?? '').toString(),
              repeat: map['repeat'] == true,
              keyCode: (map['keyCode'] as num?)?.toInt() ?? 0,
              type: (map['type'] ?? 'key').toString(),
            );
          })
          .where((e) => e.key.isNotEmpty)
          .asBroadcastStream();
    } catch (_) {
      _tvKeysBroadcast =
          const Stream<({String key, bool repeat, int keyCode, String type})>.empty()
              .asBroadcastStream();
    }
    return _tvKeysBroadcast!;
  }

  /// 音频输出路由变化（车载蓝牙接入/断开）。原生 MeluneAudioRoute 反向推送。
  static void Function(bool isBluetooth, String name)? onAudioRoute;
  static bool _audioRouteHandlerInstalled = false;

  /// 挂上系统通道的反向调用处理（幂等，冷启动调一次即可）。
  static void initAudioRouteListener() {
    if (_audioRouteHandlerInstalled) return;
    _audioRouteHandlerInstalled = true;
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'audioRoute') return null;
        final args = call.arguments is Map
            ? Map<String, dynamic>.from(call.arguments as Map)
            : const <String, dynamic>{};
        onAudioRoute?.call(
          args['isBluetooth'] == true,
          (args['name'] ?? '').toString(),
        );
        return null;
      });
    } catch (_) {
      _audioRouteHandlerInstalled = false;
    }
  }

  /// On-demand native hardware gravity vector stream (0% battery when nobody listens).
  Stream<({double gx, double gy, double gz})> get gravityStream {
    if (_gravityBroadcast != null) return _gravityBroadcast!;
    if (!Platform.isAndroid && !Platform.isIOS) {
      _gravityBroadcast =
          const Stream<({double gx, double gy, double gz})>.empty()
              .asBroadcastStream();
      return _gravityBroadcast!;
    }
    try {
      _gravityBroadcast = _sensorChannel
          .receiveBroadcastStream()
          .where((e) => e is Map)
          .map((e) {
            final m = Map<String, dynamic>.from(e as Map);
            return (
              gx: (m['gx'] as num?)?.toDouble() ?? 0.0,
              gy: (m['gy'] as num?)?.toDouble() ?? 0.0,
              gz: (m['gz'] as num?)?.toDouble() ?? 9.8,
            );
          })
          .asBroadcastStream();
    } catch (_) {
      _gravityBroadcast = const Stream<({double gx, double gy, double gz})>.empty()
          .asBroadcastStream();
    }
    return _gravityBroadcast!;
  }

  /// Real-time audio & OTA APK download progress stream.
  Stream<Map<String, dynamic>> get downloadEvents {
    if (_downloadsBroadcast != null) return _downloadsBroadcast!;
    if (!Platform.isAndroid && !Platform.isIOS) {
      _downloadsBroadcast =
          const Stream<Map<String, dynamic>>.empty().asBroadcastStream();
      return _downloadsBroadcast!;
    }
    try {
      _downloadsBroadcast = _downloadsChannel
          .receiveBroadcastStream()
          .where((e) => e is Map)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .asBroadcastStream();
    } catch (_) {
      _downloadsBroadcast = const Stream<Map<String, dynamic>>.empty().asBroadcastStream();
    }
    return _downloadsBroadcast!;
  }

  /// 原生（系统网络栈）把图片直接下到指定文件。
  /// dart:io 走 BoringSSL + 自己的 DNS，个别网络/证书链下连酷狗图片 CDN 必挂，
  /// 系统 http 栈能过的时候就靠它兜底。
  Future<bool> fetchImageFile(String url, String filePath) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'fetchImageFile',
        {'url': url, 'filePath': filePath},
      );
      return res?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<({bool granted, bool started, String error})> startAudioMatchCapture([
    int maxDurationMs = 12000,
  ]) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'startAudioMatchCapture',
        {'maxDurationMs': maxDurationMs},
      );
      return (
        granted: res?['granted'] == true,
        started: res?['started'] == true,
        error: (res?['error'] ?? '').toString(),
      );
    } catch (e) {
      return (granted: false, started: false, error: '录音启动异常：$e');
    }
  }

  Future<({String pcmBase64, int durationMs, double level, bool active})>
      getAudioMatchSnapshot({bool includePcm = false}) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getAudioMatchSnapshot',
        {'includePcm': includePcm},
      );
      return (
        pcmBase64: (res?['pcmBase64'] ?? '').toString(),
        durationMs: (res?['durationMs'] as num?)?.toInt() ?? 0,
        level: (res?['level'] as num?)?.toDouble() ?? 0.0,
        active: res?['active'] == true,
      );
    } catch (_) {
      return (pcmBase64: '', durationMs: 0, level: 0.0, active: false);
    }
  }

  Future<void> stopAudioMatchCapture() async {
    try {
      await _channel.invokeMethod('stopAudioMatchCapture');
    } catch (_) {}
  }

  Future<({bool cancelled, List<String> paths})> pickLocalAudioFiles() async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('pickLocalAudioFiles');
      final raw = res?['paths'];
      final list = raw is List ? raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList() : <String>[];
      return (cancelled: res?['cancelled'] == true || list.isEmpty, paths: list);
    } catch (_) {
      return (cancelled: true, paths: const <String>[]);
    }
  }

  Future<({bool cancelled, String treeUri, String label})> pickLocalAudioFolder() async {
    if (DesktopWindowBridge.instance.isWindowsDesktop) {
      final res = await DesktopWindowBridge.instance.pickFolder();
      return (cancelled: res.cancelled, treeUri: res.path, label: res.label);
    }
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('pickLocalAudioFolder');
      return (
        cancelled: res?['cancelled'] == true,
        treeUri: (res?['treeUri'] ?? res?['uri'] ?? '').toString(),
        label: (res?['label'] ?? res?['path'] ?? '').toString(),
      );
    } catch (_) {
      return (cancelled: true, treeUri: '', label: '');
    }
  }

  Future<Map<String, dynamic>> probeUploadAudioFile(String pathOrUri) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'probeUploadAudioFile',
        {'pathOrUri': pathOrUri},
      );
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return const {'ok': false, 'error': '读取音频信息失败'};
  }

  Future<({String base64, int bytesRead})> readUploadFileSlice({
    required String pathOrUri,
    required int offset,
    required int length,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'readUploadFileSlice',
        {'pathOrUri': pathOrUri, 'offset': offset, 'length': length},
      );
      return (
        base64: (res?['base64'] ?? '').toString(),
        bytesRead: (res?['bytesRead'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return (base64: '', bytesRead: 0);
    }
  }

  Future<Map<String, dynamic>> downloadAudioFile(Map<String, dynamic> args) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('downloadAudioFile', args);
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
    return const {'ok': false, 'error': '下载失败'};
  }

  Future<void> cancelAudioDownload(String taskId) async {
    try {
      await _channel.invokeMethod('cancelAudioDownload', {'taskId': taskId});
    } catch (_) {}
  }

  Future<Map<String, dynamic>> openWebLogin(Map<String, dynamic> args) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('openWebLogin', args);
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (e) {
      return {'ok': false, 'cancelled': false, 'error': '$e'};
    }
    return const {'ok': false, 'cancelled': true, 'error': '网页登录未启动'};
  }

  Future<({bool ok, bool needsInstallPermission, String message, String error})>
      downloadAndInstallApk({
    required String url,
    String versionName = '',
    String? expectedSha256,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('downloadAndInstallApk', {
        'url': url,
        'versionName': versionName,
        if (expectedSha256 != null && expectedSha256.isNotEmpty) 'expectedSha256': expectedSha256,
      });
      return (
        ok: res?['ok'] == true,
        needsInstallPermission: res?['needsInstallPermission'] == true,
        message: (res?['message'] ?? '').toString(),
        error: (res?['error'] ?? '').toString(),
      );
    } catch (e) {
      return (ok: false, needsInstallPermission: false, message: '', error: '$e');
    }
  }

  Future<({bool cancelled, String name, String text, String error})> pickFileText({
    List<String>? extensions,
  }) async {
    if (!kIsWeb && Platform.isWindows) {
      return DesktopWindowBridge.instance.pickFileText(extensions: extensions);
    }
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'pickFileText',
        {'extensions': ?extensions},
      );
      return (
        cancelled: res?['cancelled'] == true,
        name: (res?['name'] ?? '').toString(),
        text: (res?['text'] ?? '').toString(),
        error: (res?['error'] ?? '').toString(),
      );
    } catch (e) {
      return (cancelled: true, name: '', text: '', error: '$e');
    }
  }

  /// 一次选多个文本文件（音源脚本批量导入）。返回每个文件的名称与内容。
  Future<({bool cancelled, List<({String name, String text, String error})> files, String error})>
  pickFileTextMulti({List<String>? extensions, int maxSelect = 50}) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'pickFileTextMulti',
        {'extensions': ?extensions, 'maxSelect': maxSelect},
      );
      final raw = res?['files'];
      final files = <({String name, String text, String error})>[];
      if (raw is List) {
        for (final item in raw) {
          if (item is Map) {
            files.add((
              name: (item['name'] ?? '').toString(),
              text: (item['text'] ?? '').toString(),
              error: (item['error'] ?? '').toString(),
            ));
          }
        }
      }
      return (
        cancelled: res?['cancelled'] == true,
        files: files,
        error: (res?['error'] ?? '').toString(),
      );
    } catch (e) {
      return (
        cancelled: true,
        files: <({String name, String text, String error})>[],
        error: '$e',
      );
    }
  }

  Future<({bool ok, String message, String path})> exportTextFile({
    required String fileName,
    required String text,
    String mimeType = 'application/json',
    bool usePicker = false,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('exportTextFile', {
        'fileName': fileName,
        'text': text,
        'mimeType': mimeType,
        'usePicker': usePicker,
      });
      return (
        ok: res?['ok'] == true,
        message: (res?['message'] ?? '').toString(),
        path: (res?['path'] ?? '').toString(),
      );
    } catch (e) {
      return (ok: false, message: '导出失败：$e', path: '');
    }
  }

  Future<({bool ok, String error})> shareImageFile({
    required String bytesBase64,
    String title = 'MELUNE 分享',
    String text = '',
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('shareImageFile', {
        'bytesBase64': bytesBase64,
        'title': title,
        'text': text,
      });
      return (ok: res?['ok'] == true, error: (res?['error'] ?? '').toString());
    } catch (e) {
      return (ok: false, error: '$e');
    }
  }

  Future<bool> shareText(String text, {String subject = '弥音 MELUNE'}) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('shareText', {
        'text': text,
        'subject': subject,
      });
      return res?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<({bool cancelled, String content, String error})> scanQrCode() async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('scanQrCode');
      return (
        cancelled: res?['cancelled'] == true,
        content: (res?['content'] ?? '').toString(),
        error: (res?['error'] ?? '').toString(),
      );
    } catch (e) {
      return (cancelled: true, content: '', error: '$e');
    }
  }

  Future<bool> openFolder([String? path]) async {
    try {
      return (await _channel.invokeMethod<bool>('openFolder', {'path': ?path})) == true;
    } catch (_) {
      return false;
    }
  }

  Future<String> readLocalAudioLyrics(String uri, {String? format}) async {
    try {
      return (await _channel.invokeMethod<String>('readLocalAudioLyrics', {
        'uri': uri,
        'format': ?format,
      })) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> haptic([String style = 'light']) async {
    try {
      await _channel.invokeMethod('haptic', {'style': style});
    } catch (_) {}
  }

  Future<void> setScreenOrientation(String mode) async {
    try {
      await _channel.invokeMethod('setScreenOrientation', {'mode': mode});
    } catch (_) {}
  }

  Future<void> setKeepScreenOn(bool enabled) async {
    try {
      await _channel.invokeMethod('setKeepScreenOn', {'enabled': enabled});
    } catch (_) {}
  }

  /// 隐藏 / 恢复系统状态栏（歌词舞台全屏时用）。HarmonyOS 侧走窗口管理器，
  /// 同时切「全屏布局」让内容真正铺到顶部，退出时一并还原。
  Future<void> setImmersiveStatusBar(bool hide) async {
    try {
      await _channel.invokeMethod('setImmersiveStatusBar', {'hide': hide});
    } catch (_) {}
  }

  Future<({bool ok, String message})> saveImageToGallery({
    required String url,
    required String title,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'saveImageToGallery',
        {'url': url, 'title': title},
      );
      final ok = res?['ok'] == true;
      return (
        ok: ok,
        message: ok
            ? '已保存高清封面至相册 Pictures/MELUNE'
            : (res?['error']?.toString() ?? '保存失败'),
      );
    } catch (_) {
      return (ok: false, message: '当前设备不支持相册保存');
    }
  }

  Future<({bool ok, String message})> saveBase64Image({
    required String base64Image,
    String fileName = 'MELUNE_QR.png',
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'saveBase64Image',
        {'base64Image': base64Image, 'fileName': fileName},
      );
      final ok = res?['ok'] == true;
      return (
        ok: ok,
        message: ok ? '已保存到相册 Pictures/MELUNE' : (res?['error']?.toString() ?? '保存失败'),
      );
    } catch (_) {
      return (ok: false, message: '保存失败');
    }
  }

  Future<({bool launched, String message})> launchWeChatScanWithQr(String base64Image) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'launchWeChatScanWithQr',
        {'base64Image': base64Image},
      );
      return (
        launched: res?['launched'] == true,
        message: res?['message']?.toString() ?? '',
      );
    } catch (_) {
      return (launched: false, message: '无法唤起微信客户端');
    }
  }

  Future<({bool launched, String message})> shareQrToWeChat(String base64Image) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'shareQrToWeChat',
        {'base64Image': base64Image},
      );
      return (
        launched: res?['launched'] == true,
        message: res?['message']?.toString() ?? '',
      );
    } catch (_) {
      return (launched: false, message: '无法调起微信分享');
    }
  }

  Future<bool> openExternalUrl(String url) async {
    if (DesktopWindowBridge.instance.isWindowsDesktop) {
      return DesktopWindowBridge.instance.openExternalUrl(url);
    }
    try {
      final ok = await _channel.invokeMethod<bool>('openExternalUrl', {'url': url});
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> hasAudioPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      return (await _channel.invokeMethod<bool>('hasAudioPermission')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestAudioPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      return (await _channel.invokeMethod<bool>('requestAudioPermission')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<({bool permissionDenied, List<Song> tracks, List<Map<String, dynamic>> rawTracks})>
      scanLocalAudio({List<String>? folderUris}) async {
    // 鸿蒙虽不是 Android，但本地扫描必须走原生（要读内嵌标签/封面），
    // 只有真正的桌面平台才落到纯 Dart 的 DesktopLocalScanner。
    final harmony = !Platform.isAndroid && Platform.operatingSystem == 'ohos';
    if (!Platform.isAndroid && !harmony) {
      final scanned = await DesktopLocalScanner.scanDirectories(folderUris ?? const []);
      return (
        permissionDenied: false,
        tracks: scanned.tracks,
        rawTracks: scanned.rawTracks,
      );
    }
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'scanLocalAudio',
        {if (folderUris != null && folderUris.isNotEmpty) 'folderUris': folderUris},
      );
      final denied = res?['permissionDenied'] == true;
      final raw = res?['tracks'];
      if (raw is! List) {
        return (permissionDenied: denied, tracks: const <Song>[], rawTracks: const <Map<String, dynamic>>[]);
      }
      final rawMaps = raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      final out = rawMaps.map((m) {
        final durMs = (m['durationMs'] as num?)?.toInt() ?? 0;
        final durSec = (m['duration'] as num?)?.toInt() ?? (durMs / 1000).round();
        final uri = (m['contentUri'] ?? m['uri'] ?? '').toString();
        return Song(
          id: (m['id'] ?? uri).toString(),
          hash: '',
          title: (m['title'] ?? '本地音轨').toString(),
          artist: (m['artist'] ?? '本地歌手').toString(),
          album: (m['album'] ?? '本地音乐').toString(),
          durationSec: durSec,
          coverUrl: (m['coverUrl'] ?? m['coverDataUrl'] ?? '').toString(),
          localUri: uri,
          relativePath: m['relativePath']?.toString(),
          folder: m['folder']?.toString(),
          fileFormat: m['format']?.toString(),
        );
      }).toList();
      return (permissionDenied: denied, tracks: out, rawTracks: rawMaps);
    } catch (_) {
      return (permissionDenied: false, tracks: const <Song>[], rawTracks: const <Map<String, dynamic>>[]);
    }
  }

  /// 删除一成本地曲目（音频文件 + 同名歌词 + 缓存封面 + 原生索引条目）。
  /// 返回 true 表示磁盘文件真的删掉了；false 表示只从资料库摘掉（外部目录无写权限）。
  Future<bool> deleteLocalAudio(String uri) async {
    if (uri.isEmpty) return false;
    final harmony = !Platform.isAndroid && Platform.operatingSystem == 'ohos';
    if (!Platform.isAndroid && !harmony) {
      try {
        final path = uri.startsWith('file://')
            ? Uri.parse(uri).toFilePath()
            : uri;
        final f = File(path);
        if (await f.exists()) {
          await f.delete();
          return true;
        }
        return false;
      } catch (_) {
        return false;
      }
    }
    try {
      return (await _channel.invokeMethod<bool>('deleteLocalAudio', {
            'uri': uri,
          })) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> getDeviceInfo() async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('getDeviceInfo');
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return const {'brand': 'Android', 'model': 'Phone', 'versionName': '3.0.0-beta.1'};
  }

  /// 冷启计时探针（鸿蒙侧 BootProbe）：返回各阶段系统墙钟毫秒。
  /// 端上拿不到时返回空 Map，调用方按「无数据」处理即可。
  Future<Map<String, int>> bootProbe() async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('bootProbe');
      if (res == null) return const {};
      final out = <String, int>{};
      res.forEach((k, v) {
        if (v is int) out['$k'] = v;
      });
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<bool> checkOverlayPermission() async {
    try {
      return (await _channel.invokeMethod<bool>('checkOverlayPermission')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openOverlayPermissionSettings() async {
    try {
      return (await _channel.invokeMethod<bool>('openOverlayPermissionSettings')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> getDesktopLyricsConfig() async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('getDesktopLyricsConfig');
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return const {
      'enabled': false,
      'locked': false,
      'dualLine': true,
      'fontSize': 'medium',
      'colorPreset': 'dynamic',
      'style': 'glass',
      'hasPermission': false,
    };
  }

  Future<({bool enabled, bool hasPermission})> setDesktopLyricsConfig({
    bool? enabled,
    bool? locked,
    bool? dualLine,
    String? fontSize,
    String? colorPreset,
    String? style,
    bool? showInForeground,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'setDesktopLyricsConfig',
        {
          'enabled': ?enabled,
          'locked': ?locked,
          'dualLine': ?dualLine,
          'fontSize': ?fontSize,
          'colorPreset': ?colorPreset,
          'style': ?style,
          'showInForeground': ?showInForeground,
        },
      );
      return (
        enabled: res?['enabled'] == true,
        hasPermission: res?['hasPermission'] == true,
      );
    } catch (_) {
      return (enabled: false, hasPermission: false);
    }
  }

  Future<bool> previewDesktopLyrics([int durationMs = 4500]) async {
    try {
      return (await _channel.invokeMethod<bool>('previewDesktopLyrics', {'durationMs': durationMs})) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> unlockDesktopLyrics() async {
    try {
      await _channel.invokeMethod('unlockDesktopLyrics');
    } catch (_) {}
  }

  Future<bool> checkNotificationPermission() async {
    try {
      return (await _channel.invokeMethod<bool>('checkNotificationPermission')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestNotificationPermission() async {
    try {
      return (await _channel.invokeMethod<bool>('requestNotificationPermission')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> openNotificationSettings() async {
    try {
      await _channel.invokeMethod('openNotificationSettings');
    } catch (_) {}
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    try {
      return (await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> openBatteryOptimizationSettings() async {
    try {
      await _channel.invokeMethod('openBatteryOptimizationSettings');
    } catch (_) {}
  }

  Future<void> openOemBackgroundSettings() async {
    try {
      await _channel.invokeMethod('openOemBackgroundSettings');
    } catch (_) {}
  }

  // ---- Built-in MELUNE Connect 2.0 LAN Host Server & UDP Discovery ----

  Map<String, dynamic> _decodeJsonMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final d = jsonDecode(raw);
      return d is Map ? Map<String, dynamic>.from(d) : const {};
    } catch (_) {
      return const {};
    }
  }

  List<Map<String, dynamic>> _decodeJsonList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final d = jsonDecode(raw);
      if (d is List) {
        return d.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      }
    } catch (_) {}
    return const [];
  }

  bool get _useDartLanServer => !kIsWeb && !Platform.isAndroid;

  Future<String> getAppDataDir() async {
    try {
      return (await _channel.invokeMethod<String>('getAppDataDir'))?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<Map<String, dynamic>> lanHostStart({
    String accountSecret = '',
    String deviceName = '',
  }) async {
    if (_useDartLanServer) {
      return DartLanHostServer.instance.start(
        accountSecret: accountSecret,
        deviceName: deviceName,
      );
    }
    try {
      final raw = await _channel.invokeMethod<String>('lanHostStart', {
        'accountSecret': accountSecret,
        'deviceName': deviceName,
      });
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {'running': false};
    }
  }

  Future<Map<String, dynamic>> lanHostStop() async {
    if (_useDartLanServer) return DartLanHostServer.instance.stop();
    try {
      final raw = await _channel.invokeMethod<String>('lanHostStop');
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {'running': false};
    }
  }

  Future<Map<String, dynamic>> lanHostStatus() async {
    if (_useDartLanServer) return DartLanHostServer.instance.getInfo();
    try {
      final raw = await _channel.invokeMethod<String>('lanHostStatus');
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {'running': false};
    }
  }

  Future<Map<String, dynamic>> lanHostRotatePin() async {
    if (_useDartLanServer) return DartLanHostServer.instance.rotatePin();
    try {
      final raw = await _channel.invokeMethod<String>('lanHostRotatePin');
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {'running': false};
    }
  }

  Future<Map<String, dynamic>> lanHostSetAccountSecret(
    String accountSecret,
  ) async {
    if (_useDartLanServer) {
      return DartLanHostServer.instance.setAccountSecret(accountSecret);
    }
    try {
      final raw = await _channel.invokeMethod<String>('lanHostSetAccountSecret', {
        'accountSecret': accountSecret,
      });
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, dynamic>> lanHostSetDeviceName(String deviceName) async {
    if (_useDartLanServer) {
      return DartLanHostServer.instance.setDeviceName(deviceName);
    }
    try {
      final raw = await _channel.invokeMethod<String>('lanHostSetDeviceName', {
        'deviceName': deviceName,
      });
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {'running': false};
    }
  }

  Future<Map<String, dynamic>> lanHostSetPreferredIp(String ip) async {
    if (_useDartLanServer) {
      return DartLanHostServer.instance.setPreferredHostIp(ip);
    }
    return lanHostStatus();
  }

  Future<Map<String, dynamic>> lanHostDisconnectClient(String deviceId) async {
    if (_useDartLanServer) {
      return DartLanHostServer.instance.disconnectClient(deviceId);
    }
    try {
      final raw = await _channel.invokeMethod<String>('lanHostDisconnectClient', {
        'deviceId': deviceId,
      });
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {'running': false};
    }
  }

  Future<void> lanHostUpdateSnapshot(Map<String, dynamic> snapshot) async {
    if (_useDartLanServer) {
      DartLanHostServer.instance.updateSnapshot(snapshot);
      return;
    }
    try {
      await _channel.invokeMethod('lanHostUpdateSnapshot', {
        'snapshotJson': jsonEncode(snapshot),
      });
    } catch (_) {}
  }

  Future<Map<String, dynamic>> lanHostUpdateLibrary(
    List<Map<String, dynamic>> tracks,
  ) async {
    if (_useDartLanServer) {
      return DartLanHostServer.instance.updateLibrary(tracks);
    }
    try {
      final raw = await _channel.invokeMethod<String>('lanHostUpdateLibrary', {
        'tracksJson': jsonEncode(tracks),
      });
      return _decodeJsonMap(raw);
    } catch (_) {
      return const {'running': false};
    }
  }

  Future<List<Map<String, dynamic>>> lanHostPollCommands() async {
    if (_useDartLanServer) return DartLanHostServer.instance.pollEvents();
    try {
      final raw = await _channel.invokeMethod<String>('lanHostPollCommands');
      return _decodeJsonList(raw);
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> lanDiscoverPeers({
    int timeoutMs = 2200,
  }) async {
    if (_useDartLanServer) {
      return DartLanHostServer.instance.discoverLanPeers(timeoutMs: timeoutMs);
    }
    try {
      final raw = await _channel.invokeMethod<String>('lanDiscoverPeers', {
        'timeoutMs': timeoutMs,
      });
      return _decodeJsonList(raw);
    } catch (_) {
      return const [];
    }
  }

  /// Moves Android task to background without destroying MainActivity/FlutterEngine (Fixes #138).
  Future<bool> moveTaskToBack() async {
    try {
      return (await _channel.invokeMethod<bool>('moveTaskToBack')) == true;
    } catch (_) {
      return false;
    }
  }

  /// Reads Android `content://` or embedded local audio cover bytes on demand (Fixes #137 & #139).
  Future<Uint8List?> readLocalCoverBytes(String uri, {String? audioUri}) async {
    try {
      final bytes = await _channel.invokeMethod<Uint8List>(
        'readLocalCoverBytes',
        {
          'uri': uri,
          if (audioUri != null && audioUri.isNotEmpty) 'contentUri': audioUri,
        },
      );
      if (bytes != null && bytes.isNotEmpty) return bytes;
    } catch (_) {}
    return null;
  }
}
