import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/audio/cross_platform_audio_engine.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/shell/car_shell.dart';
import 'package:melune_v3/ui/shell/desktop_shell.dart';
import 'package:melune_v3/ui/shell/melune_shell.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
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
  const _MeluneUiLocalizations();

  @override
  String get back => '返回';
  @override
  String get cancel => '取消';
  @override
  String get clearSearch => '清除搜索';
  @override
  String get close => '关闭';
  @override
  String get copy => '复制';
  @override
  String get cut => '剪切';
  @override
  String get dialog => '对话框';
  @override
  String get hidePassword => '隐藏密码';
  @override
  String get more => '更多';
  @override
  String get noSearchResults => '暂无匹配结果';
  @override
  String get paste => '粘贴';
  @override
  String get reset => '重置';
  @override
  String get select => '选择';
  @override
  String get search => '搜索';
  @override
  String get selectAll => '全选';
  @override
  String get showLess => '收起';
  @override
  String get showMore => '展开';
  @override
  String get showPassword => '显示密码';
  @override
  String get sort => '排序';
  @override
  String get submit => '确定';
}

class _MeluneL10nDelegate extends LocalizationsDelegate<UiLocalizations> {
  const _MeluneL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<UiLocalizations> load(Locale locale) =>
      SynchronousFuture(const _MeluneUiLocalizations());

  @override
  bool shouldReload(_MeluneL10nDelegate old) => false;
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

    return ThemeData(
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
    return MeluneAppScope(
      state: _appState,
      child: PrismApp(
        title: '弥音 · MELUNE',
        debugShowCheckedModeBanner: false,
        themeMode: _cachedThemeMode,
        theme: _lightTheme,
        darkTheme: _darkTheme,
        liquidGlass: _cachedGlassPreset == GlassPreset.off
            ? LiquidGlassQuality.standard
            : (_cachedGlassPreset == GlassPreset.crystal || _cachedGlassPreset == GlassPreset.liquid
                ? LiquidGlassQuality.ultra
                : LiquidGlassQuality.standard),
        remoteFocus: MeluneEditionConfig.isCompiledTv,
        localizationsDelegates: const [
          _MeluneL10nDelegate(),
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
        builder: (context, child) {
          final size = MediaQuery.sizeOf(context);
          final cs = context.colorScheme;
          return ViewScope(
            size: size,
            isMobile: size.width < 680,
            child: Stack(
              fit: StackFit.expand,
              children: [
                child!,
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
                          child: LiquidGlass(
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
      MeluneEdition.desktop => const MelunePcShell(),
      MeluneEdition.tablet => const MeluneDesktopShell(),
      MeluneEdition.mobile => const MeluneShell(),
    };
  }
}
