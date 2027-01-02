import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 弥音 3.0 鸿蒙移植层的音频引擎占位实现。
///
/// 历史上这里接的是 `media_kit`（libmpv），只服务 Windows / macOS / Linux / iOS 桌面端。
/// 本工程只出 HarmonyOS（`com.melune.player.v3`），实际播放全部走 ArkTS `AVPlayer` 桥
/// （`NativePlayerBridge` / `MelunePlayerChannel`），因此 `media_kit` 依赖与其 hls.js 资源
/// 属于纯冗余：去掉后 HAP 里省下 ~0.4MB 资源与一部分 AOT 代码，行为与改动前完全一致
/// （改动前 `isActivePlatform` 在 ohos 上同样是 false，所有调用都是空转）。
///
/// 保留同名同签名的 API，避免牵连 `main.dart` 与 `native_bridges.dart` 的调用点。
class CrossPlatformAudioEngine {
  CrossPlatformAudioEngine._();
  static final CrossPlatformAudioEngine instance = CrossPlatformAudioEngine._();

  static bool get isOhosPlatform => !kIsWeb && Platform.operatingSystem == 'ohos';

  /// 本工程不再内置 libmpv 后端，恒为 false：鸿蒙走 ArkTS AVPlayer 桥。
  static bool get isActivePlatform => false;

  static void ensureInitialized() {
    // no-op：鸿蒙音频链路由原生 AVPlayer 负责。
  }

  final StreamController<Map<String, dynamic>> _eventsCtrl =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get events => _eventsCtrl.stream;

  Future<bool> loadAndPlay({
    required String url,
    required int trackSeq,
    int startPositionMs = 0,
    bool autoPlay = true,
    Map<String, String>? headers,
  }) async {
    debugPrint('[CrossPlatformAudioEngine] inactive on this platform, skip: $url');
    return false;
  }

  Future<void> play() async {}
  Future<void> pause() async {}
  Future<void> stop() async {}
  Future<void> seekTo(int positionMs) async {}
  Future<void> setVolume(double volume) async {}
  Future<void> setSpeed(double speed) async {}
  Future<void> setRepeatOne(bool enabled) async {}
}
