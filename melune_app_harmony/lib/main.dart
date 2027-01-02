import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:melune_v3/services/lx/lx_js_engine.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/audio/cross_platform_audio_engine.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';
import 'package:melune_v3/services/storage/boot_probe.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/shell/car_shell.dart';
import 'package:melune_v3/ui/shell/desktop_shell.dart';
import 'package:melune_v3/ui/shell/melune_shell.dart';
import 'package:melune_v3/ui/shell/tv_shell.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  MeluneBootProbe.mark('dart_main');
  WidgetsFlutterBinding.ensureInitialized();
  CrossPlatformAudioEngine.ensureInitialized();
  // 冷启预热：prefs 在鸿蒙是一整份 XML，解析是原生线程上的活。原来它排在
  // 首帧之后的 initialize() 里，首帧白白等一次整份解析。这里先把它踢起来，
  // 和首帧构建并行；后面 initialize() 里再 await 到的就是同一个已完成/进行中的 Future。
  unawaited(SharedPreferences.getInstance());


  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[MELUNE v3] Uncaught async error: $error\n$stack');
    return true;
  };
  runApp(const MeluneV3App());
  if (kLxSandboxSelfTest) {
    unawaited(_lxSandboxSelfTest());
  }
}

/// 临时自检开关：验证鸿蒙侧隐藏 Web 的 JS 沙箱能不能跑洛雪脚本协议。
const bool kLxSandboxSelfTest = false;

Future<void> _lxSandboxSelfTest() async {
  const fakeSource = r'''
lx.on(lx.EVENT_NAMES.request, function (data) {
  if (data.action === 'musicUrl') {
    lx.request('https://music.163.com/song/media/outer/url?id=1901371647.mp3', { method: 'GET', timeout: 8000 }, function (err, resp) {
      var info = err ? ('ERR:' + err.message) : ('status=' + resp.statusCode + ' len=' + (resp.body ? String(resp.body).length : -1));
      lx.send(lx.EVENT_NAMES.musicUrl, {
        source: data.source,
        action: 'musicUrl',
        data: { url: 'https://example.com/self-test.mp3', quality: '320k', http: info }
      });
    });
    return;
  }
  if (data.action === 'lyric') {
    lx.send(lx.EVENT_NAMES.lyric, {
      source: data.source,
      action: 'lyric',
      data: { lyric: '[00:00.00]self-test', tlyric: '' }
    });
  }
});
lx.send(lx.EVENT_NAMES.inited, {
  status: true,
  name: '自检源',
  sources: {
    kw: { name: '酷狗', type: 'music', actions: ['musicUrl', 'lyric'], qualitys: ['320k'] }
  },
  qualitys: ['320k']
});
''';
  await Future<void>.delayed(const Duration(seconds: 3));
  final engine = LxJsEngine.instance;
  final booted = await engine.boot();
  debugPrint('[LX-TEST] booted=$booted');
  if (!booted) return;
  final loaded = await engine.loadScript(fakeSource, info: {'name': 'self-test.js'});
  debugPrint('[LX-TEST] load=$loaded');
  final url = await engine.request(
    'musicUrl',
    {'source': 'kw', 'info': {}},
    timeout: const Duration(seconds: 8),
  );
  debugPrint('[LX-TEST] musicUrl=$url');
  final lyric = await engine.request(
    'lyric',
    {'source': 'kw', 'info': {}},
    timeout: const Duration(seconds: 8),
  );
  debugPrint('[LX-TEST] lyric=$lyric');
  final inited = await engine.inited();
  debugPrint('[LX-TEST] inited=$inited');
}

/// 一次性封面链路取证：把首页列表接口的原始 payload 摘要落到沙箱
/// `cache/cover_probe.json`，掉线/重启也不会丢证据，可以直接 hdc 拉下来看。
///
/// 只在 debug 包里跑：release 包每次冷启都多打一轮首页接口（还要占 6s 后的
/// 网络与 CPU），属于开发期取证，不能带进正式包。
Future<void> _dumpCoverProbe() async {
  try {
    await Future<void>.delayed(const Duration(seconds: 6));
    final data = await KugouApi.instance.probeCoverChain();
    await AtomicFileStore.instance.writeJsonAtomic('cache/cover_probe.json', data);
    debugPrint('[MELUNE v3] cover probe written');
  } catch (e) {
    debugPrint('[MELUNE v3] cover probe failed: $e');
  }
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

  /// 品牌启动页：首帧就铺满屏幕，等 `initialize()` 把首页数据备好后淡出。
  /// 这样冷启不再出现「深蓝系统图 → 空洞首页 → 内容闪进来」的三段跳。
  bool _splashVisible = true;
  bool _splashMounted = true;
  final Stopwatch _bootClock = Stopwatch();
  /// 启动图解码完成信号：解码没完就淡出会让启动页只剩一片底色。
  final Completer<void> _splashArtWarm = Completer<void>();
  static const Duration _kSplashMin = Duration(milliseconds: 520);
  static const Duration _kSplashFade = Duration(milliseconds: 380);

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
    _bootClock.start();
    _warmSplashArt();
    if (!widget.autoInitialize) {
      // 测试/嵌入式宿主不走初始化，别让启动页一直盖着。
      _splashVisible = false;
      _splashMounted = false;
    }
    _appState.addListener(_onAppStateChanged);
    _lifecycleListener = AppLifecycleListener(
      onPause: () => _appState.persistPlaybackSessionNow(),
      onInactive: () => _appState.persistPlaybackSessionNow(),
      onDetach: () => _appState.persistPlaybackSessionNow(),
    );
    if (widget.autoInitialize) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        MeluneBootProbe.mark('first_frame');
        // edition 探测别挡住 initialize：两者并行。这个原生调用只影响 UI 分支，
        // 串在 initialize 前面会让首页网络请求整体晚一步出发。
        unawaited(MeluneNativeSystem.instance.getDeviceInfo().then((dev) {
          final ed = (dev['edition'] ?? '').toString().trim();
          if (ed.isNotEmpty && ed != MeluneEditionConfig.nativeEditionHint) {
            MeluneEditionConfig.nativeEditionHint = ed;
            if (mounted) setState(() {});
          }
        }));
        unawaited(_appState.initialize());
        await _dismissSplash();
      });
    }
  }

  /// 把启动图先解到 ImageCache 里，Image.asset 命中缓存时首帧就有画面。
  void _warmSplashArt() {
    const provider = AssetImage(MeluneSplashScreen.artAsset);
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void done() {
      if (!_splashArtWarm.isCompleted) _splashArtWarm.complete();
      stream.removeListener(listener);
    }

    listener = ImageStreamListener(
      (_, __) => done(),
      onError: (_, __) {
        debugPrint('[SPLASH] art decode failed');
        done();
      },
    );
    stream.addListener(listener);
  }
  /// 启动页按固定最小展示时长退出，**不等** initialize()：首页要拉网络，
  /// 拿它当退出信号会让弱网下启动页挂好几秒。数据照旧在背后补进来。
  Future<void> _dismissSplash() async {
    if (!_splashMounted) return;
    final left = _kSplashMin - _bootClock.elapsed;
    if (left > Duration.zero) {
      await Future<void>.delayed(left);
    }
    // 图还没解码完就再等一会儿（最多 700ms），别让启动页只剩一片底色。
    await Future.any(<Future<void>>[
      _splashArtWarm.future,
      Future<void>.delayed(const Duration(milliseconds: 700)),
    ]);
    if (!mounted) return;
    MeluneBootProbe.mark('splash_fade');
    setState(() => _splashVisible = false);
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
          // 系统「字体大小」调到特大时，Flutter 会把 textScaler 一起放大，
          // 不少固定高度的行/卡片就会溢出，界面上出现黄黑斜条 + 红字（overflow 提示）。
          // 这里把缩放钳在 0.95~1.15，既保留一点无障碍放大，又不让版式崩。
          return MediaQuery.withClampedTextScaling(
            minScaleFactor: 0.95,
            maxScaleFactor: 1.15,
            child: ViewScope(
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
                if (_splashMounted)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _splashVisible ? 1 : 0,
                        duration: _kSplashFade,
                        curve: Curves.easeInOut,
                        onEnd: () {
                          if (_splashVisible || !_splashMounted || !mounted) return;
                          setState(() => _splashMounted = false);
                        },
                        child: const MeluneSplashScreen(),
                      ),
                    ),
                  ),
                // 启动守卫（合规声明 / 忽略更新）：压在品牌启动页下面，
                // 只有启动页淡出（_splashMounted=false）后才允许弹，避免盖住启动动画。
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: _splashVisible || _splashMounted,
                    child: MeluneStartupGuards(
                      active: !_splashVisible && !_splashMounted,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ],
            ),
            ),
          );
        },
        home: _NativeIntentHost(
          app: _appState,
          child: _AdaptiveMeluneRoot(
            forcedEdition: widget.forcedEdition,
            autoStartServices: widget.autoInitialize,
          ),
        ),
      ),
    );
  }
}

class _AdaptiveMeluneRoot extends StatelessWidget {  const _AdaptiveMeluneRoot({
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

/// 原生意图宿主：桌面卡片点「正在播放」或带参拉起时，把播放页推到最上层。
/// 纯监听、不改布局，套在 Shell 外面，手机/平板/车机/电视四个形态都吃得到。
class _NativeIntentHost extends StatefulWidget {
  const _NativeIntentHost({required this.app, required this.child});

  final MeluneAppState app;
  final Widget child;

  @override
  State<_NativeIntentHost> createState() => _NativeIntentHostState();
}

class _NativeIntentHostState extends State<_NativeIntentHost> {
  @override
  void initState() {
    super.initState();
    widget.app.openNowPlayingTick.addListener(_onOpenNowPlaying);
  }

  @override
  void dispose() {
    widget.app.openNowPlayingTick.removeListener(_onOpenNowPlaying);
    super.dispose();
  }

  void _onOpenNowPlaying() {
    if (!mounted) return;
    if (widget.app.currentSong == null) return;
    showNowPlayingStageRoute(context);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}




/// 品牌启动页画面：图标同色系深蓝渐变 + 白色音符 + 「弥音」字标。
/// 底色与鸿蒙 startWindowBackground（#0D1237）一致，系统图 → Flutter 首帧无色差。
class MeluneSplashScreen extends StatelessWidget {
  const MeluneSplashScreen({super.key});

  static const Color base = Color(0xFF0D1237);
  static const String artAsset = 'assets/splash/splash.jpg';

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: base,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _SplashArt(),
        ],
      ),
    );
  }
}

class _SplashArt extends StatelessWidget {
  const _SplashArt();

  @override
  Widget build(BuildContext context) {
    return Image(
      image: const AssetImage(MeluneSplashScreen.artAsset),
      fit: BoxFit.cover,
      alignment: Alignment.center,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
    );
  }
}