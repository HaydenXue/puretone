import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Unified MELUNE v3.0 Multi-Platform Edition Model:
/// - `mobile`: Android Phone / iPhone (iOS 27 GooSurface Water-Droplet Bottom Dock)
/// - `tablet`: Android Tablet / iPad / Unfolded Foldable (120Hz iPadOS Sidebar Shell)
/// - `desktop`: Windows / macOS / Linux (Pure Native 3-Column Floating Island PC Workspace)
/// - `tv`: Independent Android TV Edition (10-Foot D-Pad Cinema UI, ZERO plugins, built-in Connect)
/// - `car`: Independent Android Car Edition (Landscape Driving Cockpit, right-weighted lyrics)
enum MeluneEdition { mobile, tablet, desktop, tv, car }

class MeluneEditionConfig {
  MeluneEditionConfig._();

  /// Compile-time override passed via `--dart-define=MELUNE_EDITION=tv|car|desktop|tablet|mobile`.
  static const String compiledEdition = String.fromEnvironment(
    'MELUNE_EDITION',
    defaultValue: 'auto',
  );

  /// Optional runtime hint populated from Android `BuildConfig.MELUNE_EDITION`.
  static String nativeEditionHint = '';

  static String get _effectiveHint {
    final c = compiledEdition.trim().toLowerCase();
    if (c.isNotEmpty && c != 'auto') return c;
    return nativeEditionHint.trim().toLowerCase();
  }

  static bool get isCompiledTv => _effectiveHint == 'tv';
  static bool get isCompiledCar => _effectiveHint == 'car';
  static bool get isFixedEdition => isCompiledTv || isCompiledCar;

  /// TV edition stays 100% pure (built-in MELUNE Connect only, zero third-party plugins).
  static bool get supportsPlugins => !isCompiledTv;

  static bool get isDesktopOs =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static bool get isAppleMobile => !kIsWeb && Platform.isIOS;

  static bool get isAndroidOs => !kIsWeb && Platform.isAndroid;

  /// 鸿蒙（OHOS）宿主：设置页据此露出实况窗/胶囊相关项。
  static bool get isHarmonyOs =>
      !kIsWeb && Platform.operatingSystem == 'ohos';

  /// 应用内 OTA 更新开关：只有 Android 有 APK 安装链路。
  /// 鸿蒙线（HAP）跟随本地构建号手动安装，不查 GitHub Release、不下载 APK。
  static bool get supportsInAppUpdate => isAndroidOs;

  static MeluneEdition resolve(BuildContext context) {
    return resolveForViewport(MediaQuery.sizeOf(context));
  }

  /// Pure viewport-aware edition resolver (directly testable across Phone / Tablet / PC Desktop / TV / Car).
  static MeluneEdition resolveForViewport(
    Size size, {
    bool? desktopOs,
    String? hintOverride,
  }) {
    final hint = (hintOverride ?? _effectiveHint).trim().toLowerCase();
    if (hint == 'tv') return MeluneEdition.tv;
    if (hint == 'car') return MeluneEdition.car;
    if (hint == 'desktop') return MeluneEdition.desktop;
    if (hint == 'tablet') return MeluneEdition.tablet;
    if (desktopOs ?? isDesktopOs) return MeluneEdition.desktop;
    // Tablets, iPads & unfolded foldables in landscape keep their dedicated 120Hz Tablet Sidebar Shell!
    final isTabletLandscape =
        (size.shortestSide >= 560 && size.width >= 760) ||
        (size.width >= 820 && size.width > size.height);
    if (isTabletLandscape) {
      return MeluneEdition.tablet;
    }
    return MeluneEdition.mobile;
  }
}
