import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  final ValueNotifier<String> windowBackdropMode =
      ValueNotifier<String>('acrylic');
  final ValueNotifier<bool> nativeBackdropApplied = ValueNotifier<bool>(false);
  final ValueNotifier<bool> taskbarLyricsVisible = ValueNotifier<bool>(false);
  final ValueNotifier<bool> taskbarLyricsLocked = ValueNotifier<bool>(false);
  final ValueNotifier<String> taskbarLyricsPosition =
      ValueNotifier<String>('left');
  final ValueNotifier<int> taskbarLyricsWidth = ValueNotifier<int>(340);
  final ValueNotifier<int> taskbarLyricsOffsetX = ValueNotifier<int>(0);
  final ValueNotifier<int> taskbarLyricsFontSize = ValueNotifier<int>(14);
  final ValueNotifier<bool> taskbarLyricsDualLine = ValueNotifier<bool>(true);
  final ValueNotifier<bool> taskbarLyricsAutoHideFullscreen =
      ValueNotifier<bool>(true);
  final ValueNotifier<bool> dockLyricsStripEnabled = ValueNotifier<bool>(true);
  final ValueNotifier<bool> cursorGlassLightEnabled = ValueNotifier<bool>(true);

  /// Receives tray commands from native Win32 system tray:
  /// `'togglePlay' | 'prev' | 'next' | 'toggleLyrics' | 'showWindow' | 'quit'`.
  void Function(String action)? onTrayAction;

  static const _prefMiniMode = 'v3.pc.miniMode';
  static const _prefMiniX = 'v3.pc.miniX';
  static const _prefMiniY = 'v3.pc.miniY';
  static const _prefBackdropMode = 'v3.pc.backdropMode';
  static const _prefTaskbarLyricsVisible = 'v3.pc.taskbarLyrics.visible';
  static const _prefTaskbarLyricsLocked = 'v3.pc.taskbarLyrics.locked';
  static const _prefTaskbarLyricsPosition = 'v3.pc.taskbarLyrics.position';
  static const _prefTaskbarLyricsWidth = 'v3.pc.taskbarLyrics.width';
  static const _prefTaskbarLyricsOffsetX = 'v3.pc.taskbarLyrics.offsetX';
  static const _prefTaskbarLyricsFontSize = 'v3.pc.taskbarLyrics.fontSize';
  static const _prefTaskbarLyricsDualLine = 'v3.pc.taskbarLyrics.dualLine';
  static const _prefTaskbarLyricsAutoHide = 'v3.pc.taskbarLyrics.autoHideFs';
  static const _prefDockLyricsStrip = 'v3.pc.dockLyricsStrip';
  static const _prefCursorGlassLight = 'v3.pc.cursorGlassLight';

  int? _savedMiniX;
  int? _savedMiniY;

  bool _handlerBound = false;

  bool get isWindowsDesktop => !kIsWeb && Platform.isWindows;

  /// Binds reverse MethodChannel callbacks, syncs native window state, and restores
  /// remembered mini-mode state & dragged position on cold start (Fixes #156).
  Future<void> initialize({bool restorePersistedMini = true}) async {
    if (!isWindowsDesktop) return;
    _ensureHandlerBound();
    await getWindowState();
    try {
      final prefs = await SharedPreferences.getInstance();
      _savedMiniX = prefs.getInt(_prefMiniX);
      _savedMiniY = prefs.getInt(_prefMiniY);
      final savedBackdrop = prefs.getString(_prefBackdropMode);
      if (savedBackdrop != null &&
          const {'acrylic', 'mica', 'album', 'solid'}.contains(savedBackdrop)) {
        windowBackdropMode.value = savedBackdrop;
      }
      taskbarLyricsVisible.value =
          prefs.getBool(_prefTaskbarLyricsVisible) ?? false;
      taskbarLyricsLocked.value =
          prefs.getBool(_prefTaskbarLyricsLocked) ?? false;
      final savedPos = prefs.getString(_prefTaskbarLyricsPosition);
      if (savedPos != null && const {'left', 'center', 'right'}.contains(savedPos)) {
        taskbarLyricsPosition.value = savedPos;
      }
      taskbarLyricsWidth.value =
          (prefs.getInt(_prefTaskbarLyricsWidth) ?? 340).clamp(200, 620);
      taskbarLyricsOffsetX.value =
          (prefs.getInt(_prefTaskbarLyricsOffsetX) ?? 0).clamp(-300, 300);
      taskbarLyricsFontSize.value =
          (prefs.getInt(_prefTaskbarLyricsFontSize) ?? 14).clamp(11, 20);
      taskbarLyricsDualLine.value =
          prefs.getBool(_prefTaskbarLyricsDualLine) ?? true;
      taskbarLyricsAutoHideFullscreen.value =
          prefs.getBool(_prefTaskbarLyricsAutoHide) ?? true;
      dockLyricsStripEnabled.value =
          prefs.getBool(_prefDockLyricsStrip) ?? true;
      cursorGlassLightEnabled.value =
          prefs.getBool(_prefCursorGlassLight) ?? true;

      await setWindowBackdrop(windowBackdropMode.value, persist: false);
      final wantMini = prefs.getBool(_prefMiniMode) == true;
      if (restorePersistedMini && wantMini && !isMiniMode.value) {
        await setMiniMode(true);
      }
    } catch (_) {}
  }

  void _persistMiniPrefs({bool? miniMode, int? x, int? y}) {
    if (x != null) _savedMiniX = x;
    if (y != null) _savedMiniY = y;
    unawaited(
      SharedPreferences.getInstance().then((prefs) async {
        if (miniMode != null) await prefs.setBool(_prefMiniMode, miniMode);
        if (x != null) await prefs.setInt(_prefMiniX, x);
        if (y != null) await prefs.setInt(_prefMiniY, y);
      }).catchError((_) {}),
    );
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
          if (args['hasMiniPos'] == true &&
              args['miniX'] is num &&
              args['miniY'] is num) {
            _persistMiniPrefs(
              miniMode: args['miniMode'] is bool ? args['miniMode'] as bool : null,
              x: (args['miniX'] as num).round(),
              y: (args['miniY'] as num).round(),
            );
          } else if (args['miniMode'] is bool) {
            _persistMiniPrefs(miniMode: args['miniMode'] as bool);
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

  Future<bool> setMiniMode(bool enabled, {int? x, int? y}) async {
    final targetX = x ?? _savedMiniX;
    final targetY = y ?? _savedMiniY;
    final hasPos = enabled && targetX != null && targetY != null;
    final res = await _safeInvoke<Map<Object?, Object?>>(
      'setMiniMode',
      {
        'enabled': enabled,
        if (hasPos) 'hasPos': true,
        if (hasPos) 'x': targetX,
        if (hasPos) 'y': targetY,
      },
    );
    if (res != null && res['miniMode'] is bool) {
      isMiniMode.value = res['miniMode'] as bool;
      final rx = res['hasMiniPos'] == true && res['miniX'] is num
          ? (res['miniX'] as num).round()
          : null;
      final ry = res['hasMiniPos'] == true && res['miniY'] is num
          ? (res['miniY'] as num).round()
          : null;
      _persistMiniPrefs(miniMode: isMiniMode.value, x: rx, y: ry);
    } else {
      isMiniMode.value = enabled;
      _persistMiniPrefs(miniMode: enabled, x: x, y: y);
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

  /// Sets Windows 11 native DWM Acrylic / Mica backdrop (`'acrylic' | 'mica' | 'album' | 'solid'`).
  Future<bool> setWindowBackdrop(String mode, {bool persist = true}) async {
    final clean =
        const {'acrylic', 'mica', 'album', 'solid'}.contains(mode) ? mode : 'acrylic';
    windowBackdropMode.value = clean;
    if (persist) {
      unawaited(
        SharedPreferences.getInstance()
            .then((p) => p.setString(_prefBackdropMode, clean))
            .catchError((_) => false),
      );
    }
    if (clean == 'album' || clean == 'solid') {
      nativeBackdropApplied.value = false;
      await _safeInvoke<bool>('setWindowBackdrop', {'mode': clean});
      return false;
    }
    final applied = await _safeInvoke<bool>('setWindowBackdrop', {'mode': clean});
    nativeBackdropApplied.value = applied == true;
    return nativeBackdropApplied.value;
  }

  Future<void> setDockLyricsStripEnabled(bool enabled) async {
    dockLyricsStripEnabled.value = enabled;
    unawaited(
      SharedPreferences.getInstance()
          .then((p) => p.setBool(_prefDockLyricsStrip, enabled))
          .catchError((_) => false),
    );
  }

  Future<void> setCursorGlassLightEnabled(bool enabled) async {
    cursorGlassLightEnabled.value = enabled;
    unawaited(
      SharedPreferences.getInstance()
          .then((p) => p.setBool(_prefCursorGlassLight, enabled))
          .catchError((_) => false),
    );
  }

  /// Controls the native Win32 Windows Taskbar Lyrics overlay (default anchored on left side of Win11 taskbar).
  Future<void> setTaskbarLyrics({
    bool? visible,
    String line = '',
    String subLine = '',
    double progress = -1.0,
    bool isPlaying = false,
    int accentArgb = 0xFF6B96FF,
    String? position,
    int? width,
    int? offsetX,
    int? fontSize,
    bool? dualLine,
    bool? locked,
    bool? autoHideFullscreen,
    bool persistPrefs = false,
  }) async {
    final nextVisible = visible ?? taskbarLyricsVisible.value;
    final nextPos = position ?? taskbarLyricsPosition.value;
    final nextWidth = (width ?? taskbarLyricsWidth.value).clamp(200, 620);
    final nextOffset = (offsetX ?? taskbarLyricsOffsetX.value).clamp(-300, 300);
    final nextFont = (fontSize ?? taskbarLyricsFontSize.value).clamp(11, 20);
    final nextDual = dualLine ?? taskbarLyricsDualLine.value;
    final nextLocked = locked ?? taskbarLyricsLocked.value;
    final nextAutoHide =
        autoHideFullscreen ?? taskbarLyricsAutoHideFullscreen.value;

    taskbarLyricsVisible.value = nextVisible;
    taskbarLyricsPosition.value = nextPos;
    taskbarLyricsWidth.value = nextWidth;
    taskbarLyricsOffsetX.value = nextOffset;
    taskbarLyricsFontSize.value = nextFont;
    taskbarLyricsDualLine.value = nextDual;
    taskbarLyricsLocked.value = nextLocked;
    taskbarLyricsAutoHideFullscreen.value = nextAutoHide;

    if (persistPrefs) {
      unawaited(
        SharedPreferences.getInstance().then((p) async {
          await p.setBool(_prefTaskbarLyricsVisible, nextVisible);
          await p.setString(_prefTaskbarLyricsPosition, nextPos);
          await p.setInt(_prefTaskbarLyricsWidth, nextWidth);
          await p.setInt(_prefTaskbarLyricsOffsetX, nextOffset);
          await p.setInt(_prefTaskbarLyricsFontSize, nextFont);
          await p.setBool(_prefTaskbarLyricsDualLine, nextDual);
          await p.setBool(_prefTaskbarLyricsLocked, nextLocked);
          await p.setBool(_prefTaskbarLyricsAutoHide, nextAutoHide);
        }).catchError((_) {}),
      );
    }

    await _safeInvoke<bool>('setTaskbarLyrics', {
      'visible': nextVisible,
      'line': line,
      'subLine': subLine,
      'progress': progress,
      'isPlaying': isPlaying,
      'accentArgb': accentArgb,
      'position': nextPos,
      'width': nextWidth,
      'offsetX': nextOffset,
      'fontSize': nextFont,
      'dualLine': nextDual,
      'locked': nextLocked,
      'autoHideFullscreen': nextAutoHide,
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
