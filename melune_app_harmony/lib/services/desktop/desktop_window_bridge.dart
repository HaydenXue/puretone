import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Singleton MethodChannel bridge to MELUNE's native Win32 desktop runner
/// (`com.xhd2005.puretone.v3/window`).
///
/// Safe to import and invoke on macOS, Linux, Android, iOS, Web, and Widget
/// tests: all calls degrade gracefully to no-ops with zero thrown exceptions.
class DesktopWindowBridge {
  DesktopWindowBridge._();

  static final DesktopWindowBridge instance = DesktopWindowBridge._();

  static const MethodChannel _channel =
      MethodChannel('com.xhd2005.puretone.v3/window');

  final ValueNotifier<bool> isMaximized = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isFullscreen = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isMiniMode = ValueNotifier<bool>(false);
  final ValueNotifier<bool> closeToTray = ValueNotifier<bool>(false);
  final ValueNotifier<bool> desktopLyricsVisible = ValueNotifier<bool>(false);
  final ValueNotifier<bool> desktopLyricsLocked = ValueNotifier<bool>(false);

  /// Receives tray commands from native Win32 system tray:
  /// `'togglePlay' | 'prev' | 'next' | 'toggleLyrics' | 'showWindow' | 'quit'`.
  void Function(String action)? onTrayAction;

  bool _handlerBound = false;

  bool get isWindowsDesktop => !kIsWeb && Platform.isWindows;

  /// Binds reverse MethodChannel callbacks and syncs initial native window state.
  Future<void> initialize() async {
    if (!isWindowsDesktop) return;
    _ensureHandlerBound();
    await getWindowState();
  }

  void _ensureHandlerBound() {
    if (_handlerBound || !isWindowsDesktop) return;
    _handlerBound = true;
    try {
      _channel.setMethodCallHandler(_handleNativeCall);
    } catch (e) {
      _handlerBound = false;
      debugPrint('[DesktopWindowBridge] setMethodCallHandler failed: $e');
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    final rawArgs = call.arguments;
    final args = rawArgs is Map ? Map<String, dynamic>.from(rawArgs) : null;

    switch (call.method) {
      case 'windowStateChanged':
        if (args != null) {
          if (args['maximized'] is bool) {
            isMaximized.value = args['maximized'] as bool;
          }
          if (args['fullscreen'] is bool) {
            isFullscreen.value = args['fullscreen'] as bool;
          }
          if (args['miniMode'] is bool) {
            isMiniMode.value = args['miniMode'] as bool;
          }
        }
        return true;
      case 'trayAction':
        final action = (args?['action'] ?? '').toString();
        if (action.isNotEmpty) {
          onTrayAction?.call(action);
        }
        return true;
      default:
        return null;
    }
  }

  Future<T?> _safeInvoke<T>(String method, [Map<String, dynamic>? args]) async {
    if (!isWindowsDesktop) return null;
    _ensureHandlerBound();
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('[DesktopWindowBridge] $method PlatformException: ${e.code} ${e.message}');
      return null;
    } catch (e) {
      debugPrint('[DesktopWindowBridge] $method failed: $e');
      return null;
    }
  }

  Future<void> startDrag() async {
    await _safeInvoke<bool>('startDrag');
  }

  Future<void> minimize() async {
    await _safeInvoke<bool>('minimize');
  }

  Future<bool> toggleMaximize() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('toggleMaximize');
    if (res != null && res['maximized'] is bool) {
      isMaximized.value = res['maximized'] as bool;
    }
    return isMaximized.value;
  }

  Future<void> closeWindow() async {
    await _safeInvoke<bool>('closeWindow');
  }

  Future<void> quitApp() async {
    await _safeInvoke<bool>('quitApp');
  }

  Future<bool> toggleFullscreen() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('toggleFullscreen');
    if (res != null && res['fullscreen'] is bool) {
      isFullscreen.value = res['fullscreen'] as bool;
    }
    return isFullscreen.value;
  }

  Future<bool> setFullscreen(bool enabled) async {
    final res = await _safeInvoke<Map<Object?, Object?>>(
      'setFullscreen',
      {'enabled': enabled},
    );
    if (res != null && res['fullscreen'] is bool) {
      isFullscreen.value = res['fullscreen'] as bool;
    }
    return isFullscreen.value;
  }

  Future<Map<String, bool>> getWindowState() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('getWindowState');
    if (res != null) {
      if (res['maximized'] is bool) {
        isMaximized.value = res['maximized'] as bool;
      }
      if (res['fullscreen'] is bool) {
        isFullscreen.value = res['fullscreen'] as bool;
      }
      if (res['miniMode'] is bool) {
        isMiniMode.value = res['miniMode'] as bool;
      }
      if (res['closeToTray'] is bool) {
        closeToTray.value = res['closeToTray'] as bool;
      }
      if (res['lyricsVisible'] is bool) {
        desktopLyricsVisible.value = res['lyricsVisible'] as bool;
      }
      if (res['lyricsLocked'] is bool) {
        desktopLyricsLocked.value = res['lyricsLocked'] as bool;
      }
    }
    return <String, bool>{
      'maximized': isMaximized.value,
      'fullscreen': isFullscreen.value,
      'miniMode': isMiniMode.value,
      'closeToTray': closeToTray.value,
      'lyricsVisible': desktopLyricsVisible.value,
      'lyricsLocked': desktopLyricsLocked.value,
    };
  }

  Future<bool> setMiniMode(bool enabled) async {
    final res = await _safeInvoke<Map<Object?, Object?>>(
      'setMiniMode',
      {'enabled': enabled},
    );
    if (res != null && res['miniMode'] is bool) {
      isMiniMode.value = res['miniMode'] as bool;
    }
    return isMiniMode.value;
  }

  Future<void> setCloseToTray(bool enabled) async {
    closeToTray.value = enabled;
    await _safeInvoke<bool>('setCloseToTray', {'enabled': enabled});
  }

  Future<void> setDarkMode(bool dark) async {
    await _safeInvoke<bool>('setDarkMode', {'dark': dark});
  }

  Future<void> updateTrayState({
    required String title,
    required String artist,
    required bool isPlaying,
  }) async {
    await _safeInvoke<bool>('updateTrayState', {
      'title': title,
      'artist': artist,
      'isPlaying': isPlaying,
    });
  }

  Future<void> setDesktopLyrics({
    required bool visible,
    bool? locked,
    bool dualLine = true,
    String line = '',
    String subLine = '',
    int accentArgb = 0xFFFFFFFF,
  }) async {
    final effectiveLocked = locked ?? desktopLyricsLocked.value;
    desktopLyricsVisible.value = visible;
    desktopLyricsLocked.value = effectiveLocked;
    await _safeInvoke<bool>('setDesktopLyrics', {
      'visible': visible,
      'locked': effectiveLocked,
      'dualLine': dualLine,
      'line': line,
      'subLine': subLine,
      'accentArgb': accentArgb,
    });
  }

  Future<({bool cancelled, String path, String label})> pickFolder() async {
    final res = await _safeInvoke<Map<Object?, Object?>>('pickFolder');
    if (res == null) {
      return (cancelled: true, path: '', label: '');
    }
    final path = (res['path'] ?? '').toString();
    final label = (res['label'] ?? '').toString();
    final cancelled = res['cancelled'] == true || path.isEmpty;
    return (
      cancelled: cancelled,
      path: cancelled ? '' : path,
      label: cancelled ? '' : (label.isNotEmpty ? label : path),
    );
  }

  /// Opens native Win32 `IFileOpenDialog` to select a `.melune/.json/.js/.txt`
  /// local plugin bundle and returns its UTF-8 contents directly.
  Future<({bool cancelled, String name, String text, String error})>
      pickFileText({List<String>? extensions}) async {
    final res = await _safeInvoke<Map<Object?, Object?>>(
      'pickFileText',
      {'extensions': ?extensions},
    );
    if (res == null) {
      return (cancelled: true, name: '', text: '', error: '');
    }
    final text = (res['text'] ?? '').toString();
    final name = (res['name'] ?? '').toString();
    final error = (res['error'] ?? '').toString();
    final cancelled = res['cancelled'] == true || text.isEmpty;
    return (
      cancelled: cancelled,
      name: name,
      text: cancelled ? '' : text,
      error: error,
    );
  }

  Future<bool> openExternalUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final ok = await _safeInvoke<bool>('openExternalUrl', {'url': trimmed});
    return ok == true;
  }

  /// Elevates via Windows UAC (`netsh advfirewall`) to register an inbound
  /// allow rule for `MELUNE.exe` so MELUNE Connect TCP 43828 / UDP 43827 work reliably.
  Future<bool> allowConnectFirewall() async {
    if (!isWindowsDesktop) return false;
    final ok = await _safeInvoke<bool>('allowConnectFirewall');
    return ok == true;
  }
}
