import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/audio/cross_platform_audio_engine.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/shell/car_shell.dart';
import 'package:melune_v3/ui/shell/desktop_shell.dart';
import 'package:melune_v3/ui/shell/melune_shell.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  CrossPlatformAudioEngine.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[MELUNE v3] Uncaught async error: $error\n$stack');
    return true;
  };
  runApp(const MeluneV3App());
}

class _MeluneUiLocalizations implements UiLocalizations {
  const _MeluneUiLocalizations(this.code);
  final String code;

  bool get _en => code == 'en';
  bool get _tw => code == 'zh-TW';

  @override
  String get back => _en ? 'Back' : '返回';
  @override
  String get cancel => _en ? 'Cancel' : '取消';
  @override
  String get clearSearch => _en ? 'Clear Search' : (_tw ? '清除搜尋' : '清除搜索');
  @override
  String get close => _en ? 'Close' : (_tw ? '關閉' : '关闭');
  @override
  String get copy => _en ? 'Copy' : (_tw ? '複製' : '复制');
  @override
  String get cut => _en ? 'Cut' : (_tw ? '剪下' : '剪切');
  @override
  String get dialog => _en ? 'Dialog' : (_tw ? '對話方塊' : '对话框');
  @override
  String get hidePassword => _en ? 'Hide Password' : (_tw ? '隱藏密碼' : '隐藏密码');
  @override
  String get more => _en ? 'More' : '更多';
  @override
  String get noSearchResults => _en ? 'No results' : (_tw ? '暫無符合結果' : '暂无匹配结果');
  @override
  String get paste => _en ? 'Paste' : (_tw ? '貼上' : '粘贴');
  @override
  String get reset => _en ? 'Reset' : '重置';
  @override
  String get select => _en ? 'Select' : (_tw ? '選擇' : '选择');
  @override
  String get search => _en ? 'Search' : (_tw ? '搜尋' : '搜索');
  @override
  String get selectAll => _en ? 'Select All' : (_tw ? '全選' : '全选');
  @override
  String get showLess => _en ? 'Show Less' : '收起';
  @override
  String get showMore => _en ? 'Show More' : (_tw ? '展開' : '展开');
  @override
  String get showPassword => _en ? 'Show Password' : (_tw ? '顯示密碼' : '显示密码');
  @override
  String get sort => _en ? 'Sort' : '排序';
  @override
  String get submit => _en ? 'OK' : (_tw ? '確定' : '确定');
}

class MeluneL10nDelegate extends LocalizationsDelegate<UiLocalizations> {
  const MeluneL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<UiLocalizations> load(Locale locale) {
    final code = MeluneI18n.effectiveCode('system', locale);
    return SynchronousFuture(_MeluneUiLocalizations(code));
  }

  @override
  bool shouldReload(MeluneL10nDelegate old) => false;
}

class MeluneV3App extends StatefulWidget {
  const MeluneV3App({
    super.key,
    this.autoInitialize = true,
    this.forcedEdition,
  });

  final bool autoInitialize;
  final MeluneEdition? forcedEdition;

  @override
  State<MeluneV3App> createState() => _MeluneV3AppState();
}

class _MeluneV3AppState extends State<MeluneV3App> {
  late final MeluneAppState _appState = MeluneAppState();
  late final AppLifecycleListener _lifecycleListener;

  late Color _cachedLightSeed = _appState.activeSeedColorFor(Brightness.light);
  late Color _cachedDarkSeed = _appState.activeSeedColorFor(Brightness.dark);
  late ColorStyle _cachedStyle = _appState.colorStyle;
  late ThemeMode _cachedThemeMode = _appState.themeMode;
  late GlassPreset _cachedGlassPreset = _appState.glassPreset;
  late ThemeData _lightTheme = _buildTheme(_cachedLightSeed, _cachedStyle, Brightness.light);
  late ThemeData _darkTheme = _buildTheme(_cachedDarkSeed, _cachedStyle, Brightness.dark);

  /// Builds pure cool-neutral MELUNE v2.9.1 ColorScheme so prism_ui widgets
  /// (FloatingNavigationBar, SegmentedControl, SnapSheet, Switch, Slider) NEVER suffer
  /// brownish/pinkish HCT tint contamination or mismatched gray bottom sheet blocks!
  static ThemeData _buildTheme(Color seed, ColorStyle style, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final isMono = style == ColorStyle.monochrome;
    final base = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
      style: isMono ? ColorStyle.monochrome : ColorStyle.vivid,
    );
    final accent = isMono
        ? (dark ? const Color(0xFFE5E7F0) : const Color(0xFF1C1D24))
        : seed;
    final onAccent = ApplePalette.accentForeground(accent);
    final isWindows = !kIsWeb && Platform.isWindows;

    return ThemeData(
      // Crisp ClearType vector CJK font on Windows (fixes #156 SimSun bitmap jaggedness!)
      fontFamily: isWindows ? 'Microsoft YaHei UI' : null,
      fontFamilyFallback: isWindows
          ? const ['Segoe UI', 'Microsoft YaHei', 'PingFang SC', 'sans-serif']
          : null,
      colorScheme: base.copyWith(
        primary: accent,
        onPrimary: onAccent,
        surface: dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        surfaceBright: dark ? const Color(0xFF13141A) : const Color(0xFFFFFFFF),
        surfaceContainerLowest: dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        surfaceContainerLow: dark ? const Color(0xFF111217) : const Color(0xFFF3F4F8),
        // Matches ApplePalette.sheetBg 1:1 — eliminates SnapSheet bottom gray slab seam!
        surfaceContainer: dark ? const Color(0xFF13141A) : const Color(0xFFF7F8FB),
        surfaceContainerHigh: dark ? const Color(0xFF1C1D24) : const Color(0xFFECEEF4),
        surfaceContainerHighest: dark ? const Color(0xFF242630) : const Color(0xFFE3E5EC),
        onSurface: dark ? const Color(0xFFF5F5F7) : const Color(0xFF0B0B0F),
        onSurfaceVariant: dark ? const Color(0xFFB6B7C2) : const Color(0xFF63636A),
        outline: dark ? const Color(0x38FFFFFF) : const Color(0x28000000),
        outlineVariant: dark ? const Color(0x1EFFFFFF) : const Color(0x16000000),
      ),
    );
  }

  void _onAppStateChanged() {
    final nextLightSeed = _appState.activeSeedColorFor(Brightness.light);
    final nextDarkSeed = _appState.activeSeedColorFor(Brightness.dark);
    final nextStyle = _appState.colorStyle;
    final nextMode = _appState.themeMode;
    final nextGlass = _appState.glassPreset;
    final colorsChanged = nextLightSeed != _cachedLightSeed ||
        nextDarkSeed != _cachedDarkSeed ||
        nextStyle != _cachedStyle;
    if (!colorsChanged && nextMode == _cachedThemeMode && nextGlass == _cachedGlassPreset) {
      return;
    }
    setState(() {
      if (colorsChanged) {
        _cachedLightSeed = nextLightSeed;
        _cachedDarkSeed = nextDarkSeed;
        _cachedStyle = nextStyle;
        _lightTheme = _buildTheme(nextLightSeed, nextStyle, Brightness.light);
        _darkTheme = _buildTheme(nextDarkSeed, nextStyle, Brightness.dark);
      }
      _cachedThemeMode = nextMode;
      _cachedGlassPreset = nextGlass;
    });
  }

  @override
  void initState() {
    super.initState();
    _appState.addListener(_onAppStateChanged);
    _lifecycleListener = AppLifecycleListener(
      onPause: () => _appState.persistPlaybackSessionNow(),
      onInactive: () => _appState.persistPlaybackSessionNow(),
      onDetach: () => _appState.persistPlaybackSessionNow(),
    );
    if (widget.autoInitialize) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final dev = await MeluneNativeSystem.instance.getDeviceInfo();
        final ed = (dev['edition'] ?? '').toString().trim();
        if (ed.isNotEmpty && ed != MeluneEditionConfig.nativeEditionHint) {
          MeluneEditionConfig.nativeEditionHint = ed;
          if (mounted) setState(() {});
        }
        if (mounted) await _appState.initialize();
      });
    }
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _appState.removeListener(_onAppStateChanged);
    _appState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDesktopOs =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    // Disable full-screen synchronous `LiquidGlassHost` capture (`picture.toImageSync`)
    // on Windows/macOS/Linux Skia OpenGL so PC animations & scrolling stay locked at 60/120fps!
    final LiquidGlassQuality? resolvedQuality = isDesktopOs
        ? null
        : (_cachedGlassPreset == GlassPreset.off
            ? LiquidGlassQuality.standard
            : (_cachedGlassPreset == GlassPreset.crystal ||
                    _cachedGlassPreset == GlassPreset.liquid
                ? LiquidGlassQuality.ultra
                : LiquidGlassQuality.standard));

    return MeluneAppScope(
      state: _appState,
      child: PrismApp(
        title: MeluneI18n.tr(_appState.appLanguage, 'app.fullName'),
        debugShowCheckedModeBanner: false,
        locale: MeluneI18n.resolveLocale(_appState.appLanguage),
        themeMode: _cachedThemeMode,
        theme: _lightTheme,
        darkTheme: _darkTheme,
        liquidGlass: resolvedQuality,
        remoteFocus: MeluneEditionConfig.isCompiledTv,
        localizationsDelegates: const [
          MeluneL10nDelegate(),
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('zh', 'TW'),
          Locale('en', 'US'),
        ],
        builder: (context, child) {
          final size = MediaQuery.sizeOf(context);
          final cs = context.colorScheme;
          return ViewScope(
            size: size,
            isMobile: size.width < 680,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MeluneStartupGuards(child: child!),
                ListenableBuilder(
                  listenable: _appState,
                  builder: (ctx, _) {
                    final msg = _appState.toastMessage;
                    if (msg == null) return const SizedBox.shrink();
                    return Positioned(
                      left: 24,
                      right: 24,
                      top: MediaQuery.paddingOf(ctx).top + 14,
                      child: IgnorePointer(
                        child: Center(
                          child: isDesktopOs
                              ? PcGlassSurface(
                                  borderRadius: 999,
                                  blurSigma: 12,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 10,
                                  ),
                                  child: Text(
                                    msg,
                                    maxLines: 2,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.none,
                                      color: ApplePalette.label(ctx),
                                    ),
                                  ),
                                )
                              : LiquidGlass(
                                  style: AppleGlass.droplet(cs, _cachedGlassPreset),
                                  borderRadius: BorderRadius.circular(999),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 10,
                                    ),
                                    child: Text(
                                      msg,
                                      maxLines: 2,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        decoration: TextDecoration.none,
                                        color: ApplePalette.label(ctx),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          );
        },
        home: _AdaptiveMeluneRoot(
          forcedEdition: widget.forcedEdition,
          autoStartServices: widget.autoInitialize,
        ),
      ),
    );
  }
}

class _AdaptiveMeluneRoot extends StatelessWidget {
  const _AdaptiveMeluneRoot({
    this.forcedEdition,
    this.autoStartServices = true,
  });

  final MeluneEdition? forcedEdition;
  final bool autoStartServices;

  @override
  Widget build(BuildContext context) {
    final edition = forcedEdition ?? MeluneEditionConfig.resolve(context);
    return switch (edition) {
      MeluneEdition.tv => MeluneTvShell(autoStartHost: autoStartServices),
      MeluneEdition.car => const MeluneCarShell(),
      MeluneEdition.desktop => MelunePcShell(autoStartServices: autoStartServices),
      MeluneEdition.tablet => const MeluneDesktopShell(),
      MeluneEdition.mobile => const MeluneShell(),
    };
  }
}
