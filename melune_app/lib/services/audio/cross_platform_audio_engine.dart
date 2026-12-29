import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// Cross-Platform High-Resolution Audio Engine (`media_kit` / libmpv) for Windows, macOS, Linux & iOS.
/// Android continues exclusively on Kotlin Media3 (USB DAC / Convolver / SuperLyric) with 0 KB added bloat!
class CrossPlatformAudioEngine {
  CrossPlatformAudioEngine._();
  static final CrossPlatformAudioEngine instance = CrossPlatformAudioEngine._();

  static bool get isActivePlatform => !kIsWeb && !Platform.isAndroid;

  static bool _initialized = false;
  Player? _player;
  int _activeTrackSeq = 0;
  int _lastDurationMs = 0;
  bool _isPlaying = false;
  bool _repeatOne = false;

  final StreamController<Map<String, dynamic>> _eventsCtrl =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get events => _eventsCtrl.stream;

  static void ensureInitialized() {
    if (!isActivePlatform || _initialized) return;
    _initialized = true;
    try {
      MediaKit.ensureInitialized();
    } catch (e) {
      debugPrint('[CrossPlatformAudioEngine] MediaKit init skipped: $e');
    }
  }

  Player? _ensurePlayer() {
    if (!isActivePlatform) return null;
    ensureInitialized();
    if (_player != null) return _player;
    try {
      final p = Player();
      _player = p;
      p.stream.position.listen((pos) {
        _eventsCtrl.add({
          'type': 'timeUpdate',
          'trackSeq': _activeTrackSeq,
          'currentTimeMs': pos.inMilliseconds,
          'durationMs': _lastDurationMs,
          'isPlaying': _isPlaying,
        });
      });
      p.stream.duration.listen((dur) {
        if (dur.inMilliseconds > 0) {
          _lastDurationMs = dur.inMilliseconds;
        }
      });
      p.stream.playing.listen((playing) {
        _isPlaying = playing;
        _eventsCtrl.add({
          'type': 'stateChange',
          'trackSeq': _activeTrackSeq,
          'isPlaying': playing,
          'ended': false,
        });
      });
      p.stream.completed.listen((completed) {
        if (!completed) return;
        if (_repeatOne) {
          unawaited(p.seek(Duration.zero).then((_) => p.play()));
          return;
        }
        _isPlaying = false;
        _eventsCtrl.add({
          'type': 'stateChange',
          'trackSeq': _activeTrackSeq,
          'isPlaying': false,
          'ended': true,
        });
      });
      p.stream.error.listen((err) {
        debugPrint('[CrossPlatformAudioEngine] playback error: $err');
      });
      return p;
    } catch (e) {
      debugPrint('[CrossPlatformAudioEngine] create Player failed: $e');
      return null;
    }
  }

  Future<bool> loadAndPlay({
    required String url,
    required int trackSeq,
    int startPositionMs = 0,
    bool autoPlay = true,
    Map<String, String>? headers,
  }) async {
    final p = _ensurePlayer();
    if (p == null) return false;
    _activeTrackSeq = trackSeq;
    _lastDurationMs = 0;
    try {
      await p.open(
        Media(url, httpHeaders: headers),
        play: autoPlay,
      );
      if (startPositionMs > 500) {
        await p.seek(Duration(milliseconds: startPositionMs));
      }
      return true;
    } catch (e) {
      debugPrint('[CrossPlatformAudioEngine] loadAndPlay failed: $e');
      return false;
    }
  }

  Future<void> play() async => _player?.play();
  Future<void> pause() async => _player?.pause();
  Future<void> stop() async => _player?.stop();

  Future<void> seekTo(int positionMs) async {
    await _player?.seek(Duration(milliseconds: positionMs.clamp(0, 1 << 30)));
  }

  Future<void> setVolume(double volume) async {
    await _player?.setVolume((volume.clamp(0.0, 1.0)) * 100.0);
  }

  Future<void> setSpeed(double speed) async {
    await _player?.setRate(speed.clamp(0.5, 2.0));
  }

  Future<void> setRepeatOne(bool enabled) async {
    _repeatOne = enabled;
    await _player?.setPlaylistMode(
      enabled ? PlaylistMode.single : PlaylistMode.none,
    );
  }
}
