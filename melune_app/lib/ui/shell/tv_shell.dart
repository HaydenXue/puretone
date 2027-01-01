import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:melune_v3/ui/widgets/startup_modals.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:qr/qr.dart';

/// Authentic Apple TV (`tvOS Apple Music`) 10-Foot Living-Room Shell:
/// - ZERO heavy left sidebar: uses a centered floating LiquidGlass top pill navbar
///   (`[正在播放 | 首页 | 资料库 | 搜索 | 手机接力]`) that smoothly glides out of view
///   after 6 seconds in Cinema playback mode (`ArrowUp` / `Menu` / tap reveals it).
/// - 16:9 widescreen editorial hero banner + tvOS focus-lift horizontal poster shelves
///   (`scale 1.07` + specular white rim + ambient drop shadow).
/// - Fullscreen living-room Cinema stage with luminous album halo + giant crisp lyrics.
/// - Respects SWR playlist snapshot cache + newest-first Favorites sorting (0ms open!).
/// - Built-in MELUNE Connect 2.0 receiver with zero third-party plugins.
class MeluneTvShell extends StatefulWidget {
  const MeluneTvShell({
    super.key,
    this.autoStartHost = true,
    this.initialTab = 1,
  });

  final bool autoStartHost;
  final int initialTab;

  @override
  State<MeluneTvShell> createState() => _MeluneTvShellState();
}

class _MeluneTvShellState extends State<MeluneTvShell>
    with WidgetsBindingObserver {
  // 0=正在播放, 1=首页, 2=资料库, 3=搜索, 4=手机接力
  late int _tab = widget.initialTab.clamp(0, 4);
  bool _topBarHidden = false;
  bool _hostStarted = false;
  Timer? _cinemaAutoHideTimer;
  DateTime? _lastBackAt;

  // TV Library drill-down state
  PlaylistSummary? _openPlaylist;
  List<Song> _openPlaylistTracks = const [];
  bool _loadingPlaylist = false;

  // TV Focus Nodes (Fixes Issues #140, #151 & #158 on Android 8–10 OEM TVs & projectors)
  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'tv_root_focus');
  final FocusNode _progressFocusNode = FocusNode(debugLabel: 'tv_progress_focus');
  final FocusNode _searchFieldFocus = FocusNode(debugLabel: 'tv_search_field');
  late final List<FocusNode> _tabFocusNodes = List.generate(
    5,
    (i) => FocusNode(debugLabel: 'tv_tab_focus_$i'),
  );
  StreamSubscription<({String key, bool repeat, int keyCode, String type})>?
      _tvKeySub;
  DateTime _lastFlutterEffectAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _searchFieldFocused = false;
  bool _focusRecoveryScheduled = false;

  // Lightweight TV Remote Diagnostic Telemetry (Issue #158)
  String _diagFocusLabel = 'tv_tab_focus_1';
  String _diagLastKey = '等待遥控器按键…';
  String _diagLastSource = '—';
  int _diagLastKeyCode = 0;
  int _diagEventCount = 0;

  static const List<String> _tvPresetNames = [
    '客厅电视',
    '卧室电视',
    '家庭影院',
    '影音室电视',
    '弥音电视',
  ];

  // TV Search state
  final TextEditingController _searchCtrl = TextEditingController();
  List<Song> _searchResults = const [];
  bool _searching = false;

  final MeluneConnectService _connect = MeluneConnectService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _connect.addListener(_onConnectTick);
    _searchFieldFocus.addListener(_onSearchFieldFocusChange);
    FocusManager.instance.addListener(_onGlobalFocusChanged);
    MeluneStartupGuards.modalDismissedSignal.addListener(_onStartupModalDismissed);
    HardwareKeyboard.instance.addHandler(_recordFlutterHardwareKey);
    _tvKeySub = MeluneNativeSystem.instance.tvKeyFallbackStream.listen(
      _onNativeTvKeyEvent,
    );
    _scheduleFocusRecovery(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _scheduleFocusRecovery();
    }
  }

  void _onStartupModalDismissed() {
    _scheduleFocusRecovery(force: true);
  }

  void _onGlobalFocusChanged() {
    if (!mounted) return;
    final primary = FocusManager.instance.primaryFocus;
    final label = primary?.debugLabel ?? (primary == null ? 'null (无焦点)' : primary.runtimeType.toString());
    if (primary != null && primary != _rootFocusNode) {
      _lastFlutterEffectAt = DateTime.now();
    }
    final changed = label != _diagFocusLabel;
    _diagFocusLabel = label;
    if (changed && _tab == 4) {
      setState(() {});
    }
    if (primary == null) {
      _scheduleFocusRecovery();
    }
  }

  void _scheduleFocusRecovery({bool force = false}) {
    if (_focusRecoveryScheduled) return;
    _focusRecoveryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusRecoveryScheduled = false;
      if (!mounted) return;
      final primary = FocusManager.instance.primaryFocus;
      if (force || primary == null || primary == _rootFocusNode) {
        final target = _tabFocusNodes[_tab.clamp(0, _tabFocusNodes.length - 1)];
        if (target.canRequestFocus) {
          target.requestFocus();
          _diagFocusLabel = target.debugLabel ?? 'tv_tab_focus_$_tab';
          if (_tab == 4) setState(() {});
        }
      }
    });
  }

  void _recordDiagKey({
    required String key,
    required String source,
    int keyCode = 0,
  }) {
    _diagLastKey = key;
    _diagLastSource = source;
    _diagLastKeyCode = keyCode;
    _diagEventCount++;
    if (mounted && _tab == 4) {
      setState(() {});
    }
  }

  void _onSearchFieldFocusChange() {
    if (mounted && _searchFieldFocused != _searchFieldFocus.hasFocus) {
      setState(() => _searchFieldFocused = _searchFieldFocus.hasFocus);
    }
  }

  bool _recordFlutterHardwareKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final keyLabel = event.logicalKey.keyLabel.isNotEmpty
          ? event.logicalKey.keyLabel
          : event.logicalKey.debugName ?? 'key';
      _recordDiagKey(key: keyLabel, source: 'Flutter');
    }
    return false;
  }

  void _onNativeTvKeyEvent(
    ({String key, bool repeat, int keyCode, String type}) ev,
  ) {
    if (!mounted) return;
    if (ev.type == 'focus') {
      _scheduleFocusRecovery();
      return;
    }
    // If Flutter's native focus / action pipeline ALREADY produced a real UI effect
    // within the last 110ms (focus moved, tab switched, modal handled, playback toggled),
    // skip the mirrored native fallback to guarantee ZERO double-moves!
    if (DateTime.now().difference(_lastFlutterEffectAt).inMilliseconds < 110) {
      return;
    }
    handleNativeTvKey(ev.key, repeat: ev.repeat, keyCode: ev.keyCode);
  }

  void _handleTvBack(MeluneAppState app) {
    _lastFlutterEffectAt = DateTime.now();
    if (_tab == 2 && _openPlaylist != null) {
      setState(() => _openPlaylist = null);
      _scheduleFocusRecovery(force: true);
      return;
    }
    if (_tab != 0) {
      _selectTab(0, app);
      _scheduleFocusRecovery(force: true);
      return;
    }
    if (_topBarHidden) {
      setState(() => _topBarHidden = false);
      _scheduleFocusRecovery(force: true);
      return;
    }
    final now = DateTime.now();
    if (_lastBackAt != null && now.difference(_lastBackAt!).inSeconds < 2) {
      SystemNavigator.pop();
    } else {
      _lastBackAt = now;
      app.showToast('再按一次返回键退出弥音 TV');
    }
  }

  /// Normalizes both canonical (`up`/`select`/`back`) and legacy (`ArrowUp`/`Enter`)
  /// key strings so native Android & Flutter channels can never drift out of sync (#158).
  static String normalizeTvKeyName(String raw) {
    switch (raw) {
      case 'up':
      case 'ArrowUp':
        return 'up';
      case 'down':
      case 'ArrowDown':
        return 'down';
      case 'left':
      case 'ArrowLeft':
        return 'left';
      case 'right':
      case 'ArrowRight':
        return 'right';
      case 'select':
      case 'Enter':
      case 'NumpadEnter':
        return 'select';
      case 'back':
      case 'Back':
      case 'Escape':
        return 'back';
      case 'menu':
      case 'ContextMenu':
        return 'menu';
      case 'playPause':
      case 'MediaPlayPause':
        return 'playPause';
      case 'next':
      case 'MediaTrackNext':
        return 'next';
      case 'prev':
      case 'MediaTrackPrevious':
        return 'prev';
      default:
        return raw;
    }
  }

  /// Native Android `dispatchKeyEvent` fallback router (Layer 2 of TV remote resilience).
  /// Guarantees Android 8–10 OEM TV boxes & projectors (Amlogic mt5862 / XGIMI / Dangbei / Sony)
  /// never drop D-pad, Select, Back, or NUMPAD_ENTER events!
  void handleNativeTvKey(
    String rawKey, {
    bool repeat = false,
    int keyCode = 0,
  }) {
    if (!mounted) return;
    final app = MeluneAppScope.maybeOf(context);
    if (app == null) return;
    final key = normalizeTvKeyName(rawKey);
    _recordDiagKey(key: key, source: 'Native兜底', keyCode: keyCode);
    _lastFlutterEffectAt = DateTime.now();
    final isPureCinema = _tab == 0 && _topBarHidden;

    switch (key) {
      case 'menu':
        _openAudioFxWithFocus(context);
        return;
      case 'playPause':
        unawaited(app.togglePlay());
        return;
      case 'next':
        unawaited(app.nextTrack());
        return;
      case 'prev':
        unawaited(app.previousTrack());
        return;
      case 'back':
        _handleTvBack(app);
        return;
    }

    // Decoupled progress-bar scrubbing (#151) when progress bar holds focus
    if (_progressFocusNode.hasFocus && (key == 'left' || key == 'right')) {
      final durMs = app.effectiveDurationMs;
      if (durMs > 0) {
        final delta = (repeat ? 10000 : 5000) * (key == 'right' ? 1 : -1);
        final nextMs = (app.interpolatedPositionMs + delta).clamp(0, durMs);
        unawaited(app.seekTo(nextMs));
      }
      return;
    }

    if (isPureCinema && (key == 'up' || key == 'left')) {
      setState(() => _topBarHidden = false);
      _scheduleFocusRecovery(force: true);
      return;
    }

    final primary = FocusManager.instance.primaryFocus;
    final unclaimed = primary == null || primary == _rootFocusNode;
    if (key == 'select') {
      if (_searchFieldFocus.hasFocus) {
        unawaited(_runTvSearch(_searchCtrl.text));
        return;
      }
      if (!unclaimed && primary.context != null) {
        final invoked = Actions.maybeInvoke<ActivateIntent>(
          primary.context!,
          const ActivateIntent(),
        );
        if (invoked != null) return;
      }
      if (_tab == 0) {
        unawaited(app.togglePlay());
      } else {
        _tabFocusNodes[_tab].requestFocus();
      }
      return;
    }

    if (unclaimed) {
      if (_topBarHidden) setState(() => _topBarHidden = false);
      if (key == 'right') {
        final next = (_tab + 1).clamp(0, 4);
        _selectTab(next, app);
        _tabFocusNodes[next].requestFocus();
      } else if (key == 'left') {
        final prev = (_tab - 1).clamp(0, 4);
        _selectTab(prev, app);
        _tabFocusNodes[prev].requestFocus();
      } else {
        _tabFocusNodes[_tab].requestFocus();
      }
      return;
    }

    final dir = switch (key) {
      'up' => TraversalDirection.up,
      'down' => TraversalDirection.down,
      'left' => TraversalDirection.left,
      'right' => TraversalDirection.right,
      _ => null,
    };
    if (dir != null) {
      final moved = primary.focusInDirection(dir);
      if (!moved && dir == TraversalDirection.up && !_topBarHidden) {
        _tabFocusNodes[_tab].requestFocus();
      }
    }
  }

  void _onConnectTick() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hostStarted) {
      _hostStarted = true;
      final app = MeluneAppScope.of(context);
      unawaited(_connect.bindApp(app).then((_) {
        if (widget.autoStartHost && !_connect.hostRunning) {
          return _connect.startHost(app);
        }
      }));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onGlobalFocusChanged);
    MeluneStartupGuards.modalDismissedSignal
        .removeListener(_onStartupModalDismissed);
    _cinemaAutoHideTimer?.cancel();
    _tvKeySub?.cancel();
    HardwareKeyboard.instance.removeHandler(_recordFlutterHardwareKey);
    _searchFieldFocus.removeListener(_onSearchFieldFocusChange);
    _connect.removeListener(_onConnectTick);
    _rootFocusNode.dispose();
    _progressFocusNode.dispose();
    _searchFieldFocus.dispose();
    for (final n in _tabFocusNodes) {
      n.dispose();
    }
    _searchCtrl.dispose();
    super.dispose();
  }

  void _scheduleCinemaAutoHide(MeluneAppState app) {
    _cinemaAutoHideTimer?.cancel();
    if (!widget.autoStartHost || _tab != 0 || !app.isPlaying) return;
    _cinemaAutoHideTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted) return;
      final live = MeluneAppScope.of(context);
      if (_tab == 0 && live.isPlaying && !_topBarHidden) {
        setState(() => _topBarHidden = true);
      }
    });
  }

  void _selectTab(int next, MeluneAppState app) {
    MeluneNativeSystem.instance.haptic('selection');
    _cinemaAutoHideTimer?.cancel();
    setState(() {
      _tab = next;
      _topBarHidden = false;
      if (next != 2) _openPlaylist = null;
    });
    if (next == 0) _scheduleCinemaAutoHide(app);
  }

  void _openAudioFxWithFocus(BuildContext context) {
    _cinemaAutoHideTimer?.cancel();
    showAudioEffectSheet(context);
  }

  String _playlistCacheKey(PlaylistSummary pl) =>
      pl.isFavorite ? MeluneAppState.favoriteCacheKey : pl.globalCollectionId;

  Future<void> _openTvPlaylist(
    MeluneAppState app,
    PlaylistSummary pl, {
    bool forceRefresh = false,
  }) async {
    final key = _playlistCacheKey(pl);
    final sortMode = app.sortModeForPlaylist(key, isFavorite: pl.isFavorite);
    final cached = app.getCachedPlaylistTracks(key);
    final sortedCached = KugouApi.sortPlaylistSongs(cached, sortMode);

    setState(() {
      _tab = 2;
      _openPlaylist = pl;
      _openPlaylistTracks = sortedCached;
      _loadingPlaylist = forceRefresh || sortedCached.isEmpty;
    });

    try {
      final fetched = await app.loadPlaylistSongsCached(
        pl,
        forceRefresh: forceRefresh,
      );
      if (!mounted || _openPlaylist?.globalCollectionId != pl.globalCollectionId) {
        return;
      }
      final freshMode = app.sortModeForPlaylist(key, isFavorite: pl.isFavorite);
      setState(() {
        if (fetched.isNotEmpty) {
          _openPlaylistTracks = KugouApi.sortPlaylistSongs(fetched, freshMode);
        }
        _loadingPlaylist = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingPlaylist = false);
    }
  }

  Future<void> _runTvSearch(String raw) async {
    final kw = raw.trim();
    if (kw.isEmpty) return;
    setState(() => _searching = true);
    try {
      final res = await KugouApi.instance.searchSongs(kw, page: 1, pageSize: 24);
      if (mounted) {
        setState(() {
          _searchResults = res;
          _searching = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _playAndEnterCinema(MeluneAppState app, List<Song> list, int idx) {
    if (list.isEmpty) return;
    unawaited(app.playQueue(list, idx.clamp(0, list.length - 1)));
    setState(() {
      _tab = 0;
      _topBarHidden = false;
    });
    _scheduleCinemaAutoHide(app);
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final isPureCinema = _tab == 0 && _topBarHidden;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleTvBack(app);
      },
      child: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.arrowUp):
              DirectionalFocusIntent(TraversalDirection.up),
          SingleActivator(LogicalKeyboardKey.arrowDown):
              DirectionalFocusIntent(TraversalDirection.down),
          SingleActivator(LogicalKeyboardKey.arrowLeft):
              DirectionalFocusIntent(TraversalDirection.left),
          SingleActivator(LogicalKeyboardKey.arrowRight):
              DirectionalFocusIntent(TraversalDirection.right),
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
        },
        child: Focus(
          focusNode: _rootFocusNode,
          autofocus: true,
          onKeyEvent: (node, ev) {
            if (ev is! KeyDownEvent) return KeyEventResult.ignored;
            final key = ev.logicalKey;
            if (key == LogicalKeyboardKey.contextMenu ||
                key == LogicalKeyboardKey.info ||
                key == LogicalKeyboardKey.f1) {
              _lastFlutterEffectAt = DateTime.now();
              _openAudioFxWithFocus(context);
              return KeyEventResult.handled;
            }
            if (isPureCinema &&
                (key == LogicalKeyboardKey.arrowUp ||
                    key == LogicalKeyboardKey.arrowLeft)) {
              _lastFlutterEffectAt = DateTime.now();
              setState(() => _topBarHidden = false);
              _scheduleFocusRecovery(force: true);
              return KeyEventResult.handled;
            }
            // Fallback D-pad recovery for Android 8–10 OEM TV remotes when no child holds focus (#140/#158)
            final primary = FocusManager.instance.primaryFocus;
            final focusUnclaimed = primary == null || primary == _rootFocusNode;
            if (focusUnclaimed &&
                (key == LogicalKeyboardKey.arrowLeft ||
                    key == LogicalKeyboardKey.arrowRight ||
                    key == LogicalKeyboardKey.arrowUp ||
                    key == LogicalKeyboardKey.arrowDown ||
                    key == LogicalKeyboardKey.select ||
                    key == LogicalKeyboardKey.enter ||
                    key == LogicalKeyboardKey.numpadEnter)) {
              _lastFlutterEffectAt = DateTime.now();
              if (_topBarHidden) {
                setState(() => _topBarHidden = false);
              }
              if (key == LogicalKeyboardKey.arrowRight) {
                final next = (_tab + 1).clamp(0, 4);
                _selectTab(next, app);
                _tabFocusNodes[next].requestFocus();
              } else if (key == LogicalKeyboardKey.arrowLeft) {
                final prev = (_tab - 1).clamp(0, 4);
                _selectTab(prev, app);
                _tabFocusNodes[prev].requestFocus();
              } else {
                _tabFocusNodes[_tab].requestFocus();
              }
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.mediaPlayPause) {
              _lastFlutterEffectAt = DateTime.now();
              app.togglePlay();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.mediaTrackNext) {
              _lastFlutterEffectAt = DateTime.now();
              app.nextTrack();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.mediaTrackPrevious) {
              _lastFlutterEffectAt = DateTime.now();
              app.previousTrack();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Surface(
          color: const Color(0xFF06070D),
          child: Stack(
            key: const ValueKey('melune_tv_apple_shell'),
            fit: StackFit.expand,
            children: [
              // 100% Edge-to-Edge Full-Bleed Dynamic Fluid Backdrop
              MeluneFluidBackdrop(
                colors: app.fluidColors,
                animate: app.isPlaying,
              ),
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: _tab == 0
                          ? const [
                              Color(0x6606070D),
                              Color(0x5206070D),
                              Color(0x8A05060B),
                            ]
                          : const [
                              Color(0x8A06070D),
                              Color(0xBC06070D),
                              Color(0xD805060B),
                            ],
                    ),
                  ),
                ),
              ),

              // Main Fullscreen Viewport (transitions cleanly between Apple TV tabs)
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: KeyedSubtree(
                  key: ValueKey('tv_tab_$_tab'),
                  child: switch (_tab) {
                    0 => _buildCinemaStage(
                        context,
                        app,
                        isPureCinema: isPureCinema,
                      ),
                    1 => _buildTvHomePage(context, app),
                    2 => _buildTvLibraryPage(context, app),
                    3 => _buildTvSearchPage(context, app),
                    _ => _buildBuiltInConnectQrPane(context, app),
                  },
                ),
              ),

              // Apple TV Top Centered Floating LiquidGlass Pill Navbar
              Positioned(
                left: 36,
                right: 36,
                top: 22,
                child: AnimatedSlide(
                  offset: isPureCinema ? const Offset(0, -1.5) : Offset.zero,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: isPureCinema ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 240),
                    child: IgnorePointer(
                      ignoring: isPureCinema,
                      child: _buildAppleTvTopBar(context, app),
                    ),
                  ),
                ),
              ),

              // Subtle top-edge pill hint when top navbar is hidden in Cinema mode
              if (isPureCinema)
                Positioned(
                  top: 16,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: _TvChipButton(
                      icon: CupertinoIcons.chevron_down,
                      label: '显示导航',
                      onActivate: () => setState(() => _topBarHidden = false),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  // ==================== APPLE TV FLOATING TOP LIQUID-GLASS PILL BAR ====================
  Widget _buildAppleTvTopBar(BuildContext context, MeluneAppState app) {
    final connectOnline = _connect.hostRunning || _connect.remoteOnline;

    return Row(
      children: [
        // Left subtle brand identity
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MeluneBrandMark(size: 30),
            const SizedBox(width: 10),
            Text(
              context.tr('app.tvName', '弥音 TV'),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: Colors.white,
              ),
            ),
          ],
        ),

        // Centered Authentic tvOS Floating LiquidGlass Capsule Navigation
        Expanded(
          child: Center(
            child: LiquidGlass(
              key: const ValueKey('tv_top_pill_navbar'),
              style: AppleGlass.dockOf(context),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0x66121520),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: const Color(0x36FFFFFF),
                    width: 0.9,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x66000000),
                      blurRadius: 28,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TvTopPillTab(
                      focusNode: _tabFocusNodes[0],
                      label: context.tr('nav.nowPlaying', '正在播放'),
                      icon: app.isPlaying ? CupertinoIcons.waveform : null,
                      selected: _tab == 0,
                      autofocus: _tab == 0,
                      onSelect: () => _selectTab(0, app),
                    ),
                    _TvTopPillTab(
                      focusNode: _tabFocusNodes[1],
                      label: context.tr('nav.home', '主页'),
                      selected: _tab == 1,
                      autofocus: _tab == 1,
                      onSelect: () => _selectTab(1, app),
                    ),
                    _TvTopPillTab(
                      focusNode: _tabFocusNodes[2],
                      label: context.tr('nav.library', '资料库'),
                      selected: _tab == 2,
                      onSelect: () => _selectTab(2, app),
                    ),
                    _TvTopPillTab(
                      focusNode: _tabFocusNodes[3],
                      label: '搜索',
                      icon: CupertinoIcons.search,
                      selected: _tab == 3,
                      onSelect: () => _selectTab(3, app),
                    ),
                    _TvTopPillTab(
                      focusNode: _tabFocusNodes[4],
                      label: '手机接力',
                      statusDot: connectOnline ? const Color(0xFF30D158) : null,
                      selected: _tab == 4,
                      onSelect: () => _selectTab(4, app),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Right Account / Settings Glass Pill
        _TvAccountPill(
          nickname: app.isLoggedIn ? (app.account?.nickname ?? '账号') : '登录',
          avatarUrl: app.account?.avatarUrl ?? '',
          onActivate: () => showAccountSettingsSheet(context),
        ),
      ],
    );
  }

  // ==================== TAB 0: LIVING ROOM CINEMA STAGE ====================
  Widget _buildCinemaStage(
    BuildContext context,
    MeluneAppState app, {
    required bool isPureCinema,
  }) {
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;
    final isFav = app.isFavorite(song);
    final haloColor = app.fluidColors.isNotEmpty
        ? app.fluidColors.first
        : const Color(0xFF6B96FF);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 460;
        final topPad = isPureCinema ? 34.0 : 94.0;
        final artSize = math
            .min(
              (constraints.maxHeight - topPad) * 0.50,
              constraints.maxWidth * 0.30,
            )
            .clamp(132.0, 310.0);

        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 30 : 54,
            topPad,
            compact ? 30 : 54,
            compact ? 22 : 34,
          ),
          child: Row(
            children: [
              // Left 42%: Floating Luminous Cover + Meta + tvOS Transport
              Expanded(
                flex: 42,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: math.max(290.0, constraints.maxWidth * 0.36),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: artSize,
                          height: artSize,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                color: haloColor.withValues(alpha: 0.38),
                                blurRadius: 56,
                                spreadRadius: 2,
                                offset: const Offset(0, 12),
                              ),
                              const BoxShadow(
                                color: Color(0x99000000),
                                blurRadius: 36,
                                offset: Offset(0, 20),
                              ),
                            ],
                          ),
                          child: MeluneArtwork(
                            url: app.activeDisplayCoverUrl,
                            size: artSize,
                            radius: 24,
                          ),
                        ),
                        SizedBox(height: compact ? 14 : 24),
                        Text(
                          song?.title ?? '打开手机弥音扫码接力或去首页选歌',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: compact ? 20 : 27,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          song == null
                              ? 'MELUNE TV · Apple TV 客厅无损影院'
                              : '${song.artist}${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: compact ? 13.5 : 16,
                            color: const Color(0xBDFFFFFF),
                          ),
                        ),
                        SizedBox(height: compact ? 14 : 20),
                        ValueListenableBuilder<int>(
                          valueListenable: app.positionMsNotifier,
                          builder: (_, posMs, _) => _TvFocusableProgressBar(
                            focusNode: _progressFocusNode,
                            positionMs: posMs,
                            durationMs: durMs,
                            qualityLabel: app.audioSpec.displayLabel.isNotEmpty
                                ? app.audioSpec.displayLabel
                                : app.activeQuality.label,
                            onSeekMs: (ms) => unawaited(app.seekTo(ms)),
                            onTogglePlay: () => unawaited(app.togglePlay()),
                          ),
                        ),
                        SizedBox(height: compact ? 14 : 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _TvControlOrb(
                              icon: app.playMode == PlayMode.shuffle
                                  ? CupertinoIcons.shuffle
                                  : (app.playMode == PlayMode.repeatOne
                                      ? CupertinoIcons.repeat_1
                                      : CupertinoIcons.repeat),
                              size: 42,
                              onActivate: app.cyclePlayMode,
                            ),
                            const SizedBox(width: 14),
                            _TvControlOrb(
                              icon: CupertinoIcons.backward_fill,
                              onActivate: app.previousTrack,
                            ),
                            const SizedBox(width: 16),
                            _TvControlOrb(
                              icon: app.isPlaying
                                  ? CupertinoIcons.pause_fill
                                  : CupertinoIcons.play_fill,
                              primary: true,
                              onActivate: app.togglePlay,
                            ),
                            const SizedBox(width: 16),
                            _TvControlOrb(
                              icon: CupertinoIcons.forward_fill,
                              onActivate: app.nextTrack,
                            ),
                            const SizedBox(width: 14),
                            _TvControlOrb(
                              icon: isFav
                                  ? CupertinoIcons.heart_fill
                                  : CupertinoIcons.heart,
                              iconColor:
                                  isFav ? const Color(0xFFFF375F) : Colors.white,
                              size: 42,
                              onActivate: () {
                                if (song != null) app.toggleFavorite(song);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _TvChipButton(
                              icon: CupertinoIcons.slider_horizontal_3,
                              label: '音效音质',
                              onActivate: () => _openAudioFxWithFocus(context),
                            ),
                            const SizedBox(width: 10),
                            _TvChipButton(
                              icon: isPureCinema
                                  ? CupertinoIcons.chevron_down
                                  : CupertinoIcons.fullscreen,
                              label: isPureCinema ? '显示顶栏' : '纯净影院',
                              onActivate: () =>
                                  setState(() => _topBarHidden = !_topBarHidden),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 36),

              // Right 58%: Giant Living-Room Anti-Mosaic Lyrics
              Expanded(
                flex: 58,
                child: KrcLyricsView(
                  onSeekMs: (ms) => app.seekTo(ms),
                  horizontalPadding: 20,
                  bottomPadding: 54,
                  fontSizeOverride: compact ? 23.0 : 28.0,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ==================== TAB 1: AUTHENTIC APPLE TV WIDESCREEN EDITORIAL HOME ====================
  Widget _buildTvHomePage(BuildContext context, MeluneAppState app) {
    final quickTracks = app.dailySongs.isNotEmpty
        ? app.dailySongs
        : (app.newSongs.isNotEmpty ? app.newSongs : app.recentPlays);
    final heroSong = app.currentSong ??
        (quickTracks.isNotEmpty ? quickTracks.first : null);
    final favPl = app.userPlaylists.where((p) => p.isFavorite).firstOrNull;

    return ListView(
      padding: const EdgeInsets.fromLTRB(48, 94, 48, 44),
      physics: const BouncingScrollPhysics(),
      children: [
        // 16:9 Widescreen Apple TV Editorial Hero Banner
        _TvEditorialHeroBanner(
          kicker: app.isLoggedIn
              ? 'MELUNE TV · 欢迎回来，${app.account?.nickname ?? ''}'
              : 'MELUNE TV · 客厅无损音乐影院',
          title: app.dailySongs.isNotEmpty
              ? '今日为你精选 · 每日推荐'
              : (heroSong?.title ?? '打开私人漫游电台'),
          subtitle: app.dailySongs.isNotEmpty
              ? '根据你的听歌基因动态编排 ${app.dailySongs.length} 首无损曲目，遥控器一键直达巨幕歌词'
              : '支持 24-bit Hi-Res 无损音频与手机端弥音接力无缝续播',
          coverUrl: heroSong?.hdCoverUrl ?? '',
          favoriteCount: app.favoriteSongCount,
          onPlayPrimary: () {
            if (quickTracks.isNotEmpty) {
              _playAndEnterCinema(app, quickTracks, 0);
            } else {
              unawaited(app.playPersonalFm());
              _selectTab(0, app);
            }
          },
          onPlayFm: () {
            unawaited(app.playPersonalFm());
            _selectTab(0, app);
          },
          onOpenFavorites: () {
            if (favPl != null) {
              unawaited(_openTvPlaylist(app, favPl));
            } else {
              _selectTab(2, app);
            }
          },
        ),

        const SizedBox(height: 30),

        // Shelf 1: Horizontal tvOS Focus-Lift Poster Cards ("为你精选")
        const _TvShelfHeader(
          title: '为你推荐',
          subtitle: '遥控器确认即进入客厅巨幕影院',
        ),
        const SizedBox(height: 14),
        if (quickTracks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text(
              '正在加载曲库，也可切换到顶部「手机接力」用手机扫码直接推歌到电视播放',
              style: TextStyle(fontSize: 15, color: Color(0xA6FFFFFF)),
            ),
          )
        else
          SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: math.min(16, quickTracks.length),
              separatorBuilder: (_, _) => const SizedBox(width: 20),
              itemBuilder: (_, i) {
                final s = quickTracks[i];
                return _TvPosterCard(
                  coverUrl: s.hdCoverUrl,
                  title: s.title,
                  subtitle: s.artist,
                  playing: app.currentSong?.id == s.id,
                  onActivate: () => _playAndEnterCinema(app, quickTracks, i),
                );
              },
            ),
          ),

        // Shelf 2: User Cloud Playlists Horizontal Poster Shelf
        if (app.userPlaylists.isNotEmpty) ...[
          const SizedBox(height: 26),
          const _TvShelfHeader(
            title: '你的云端歌单',
            subtitle: '按最新收藏排序 · 瞬间打开',
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: math.min(14, app.userPlaylists.length),
              separatorBuilder: (_, _) => const SizedBox(width: 20),
              itemBuilder: (_, i) {
                final pl = app.userPlaylists[i];
                final count =
                    pl.isFavorite ? app.favoriteSongCount : pl.songCount;
                return _TvPosterCard(
                  coverUrl: pl.coverUrl,
                  title: pl.name,
                  subtitle: '$count 首曲目',
                  isFavoriteHero: pl.isFavorite,
                  onActivate: () => unawaited(_openTvPlaylist(app, pl)),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  // ==================== TAB 2: APPLE TV LIBRARY & SORTED PLAYLIST DETAIL ====================
  Widget _buildTvLibraryPage(BuildContext context, MeluneAppState app) {
    if (_openPlaylist != null) {
      final pl = _openPlaylist!;
      final cacheKey = _playlistCacheKey(pl);
      final sortMode =
          app.sortModeForPlaylist(cacheKey, isFavorite: pl.isFavorite);
      final sortLabel = sortMode.label;

      return Padding(
        padding: const EdgeInsets.fromLTRB(48, 94, 48, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _TvChipButton(
                  icon: CupertinoIcons.chevron_back,
                  label: '返回资料库',
                  onActivate: () => setState(() => _openPlaylist = null),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pl.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        '${_openPlaylistTracks.length} 首曲目 · $sortLabel',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xA6FFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
                _TvChipButton(
                  icon: CupertinoIcons.arrow_up_arrow_down,
                  label: sortLabel,
                  onActivate: () {
                    final next = sortMode == PlaylistSortMode.newest
                        ? PlaylistSortMode.oldest
                        : PlaylistSortMode.newest;
                    app.setPlaylistSortMode(cacheKey, next);
                    setState(() {
                      _openPlaylistTracks =
                          KugouApi.sortPlaylistSongs(_openPlaylistTracks, next);
                    });
                  },
                ),
                const SizedBox(width: 10),
                _TvChipButton(
                  icon: CupertinoIcons.refresh,
                  label: _loadingPlaylist ? '同步中…' : '刷新',
                  onActivate: () =>
                      unawaited(_openTvPlaylist(app, pl, forceRefresh: true)),
                ),
                if (_openPlaylistTracks.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  _TvChipButton(
                    icon: CupertinoIcons.play_fill,
                    label: '播放全部',
                    primary: true,
                    onActivate: () =>
                        _playAndEnterCinema(app, _openPlaylistTracks, 0),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 18),
            Expanded(
              child: _loadingPlaylist && _openPlaylistTracks.isEmpty
                  ? const Center(
                      child: Text(
                        '正在加载歌单曲目…',
                        style:
                            TextStyle(fontSize: 16, color: Color(0xA6FFFFFF)),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 460,
                        mainAxisExtent: 76,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: _openPlaylistTracks.length,
                      itemBuilder: (_, i) {
                        final s = _openPlaylistTracks[i];
                        return _TvTrackCard(
                          song: s,
                          index: i + 1,
                          playing: app.currentSong?.id == s.id,
                          onActivate: () =>
                              _playAndEnterCinema(app, _openPlaylistTracks, i),
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    }

    final allPlaylists = app.userPlaylists;
    return ListView(
      padding: const EdgeInsets.fromLTRB(48, 94, 48, 44),
      physics: const BouncingScrollPhysics(),
      children: [
        Row(
          children: [
            const Text(
              '我的资料库',
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: Colors.white,
              ),
            ),
            const Spacer(),
            if (!app.isLoggedIn)
              _TvChipButton(
                icon: CupertinoIcons.qrcode,
                label: '扫码登录同步歌单',
                primary: true,
                onActivate: () => showAccountSettingsSheet(context),
              ),
          ],
        ),
        const SizedBox(height: 22),
        if (allPlaylists.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 44),
            child: Text(
              '登录后即可在客厅电视同步全部红心与云端歌单，或切换到顶部「手机接力」用手机直接投歌。',
              style: TextStyle(fontSize: 15.5, color: Color(0xA6FFFFFF)),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 6),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 210,
              mainAxisExtent: 232,
              crossAxisSpacing: 22,
              mainAxisSpacing: 22,
            ),
            itemCount: allPlaylists.length,
            itemBuilder: (_, i) {
              final pl = allPlaylists[i];
              final count = pl.isFavorite ? app.favoriteSongCount : pl.songCount;
              return _TvPosterCard(
                coverUrl: pl.coverUrl,
                title: pl.name,
                subtitle: '$count 首',
                isFavoriteHero: pl.isFavorite,
                onActivate: () => unawaited(_openTvPlaylist(app, pl)),
              );
            },
          ),
      ],
    );
  }

  // ==================== TAB 3: APPLE TV SEARCH ====================
  Widget _buildTvSearchPage(BuildContext context, MeluneAppState app) {
    final hotWords = app.hotKeywords.isNotEmpty
        ? app.hotKeywords.take(10).toList()
        : const [
            '周杰伦',
            '王菲',
            '陈奕迅',
            '林俊杰',
            '邓紫棋',
            '陶喆',
            'Taylor Swift',
            '粤语经典',
          ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(48, 94, 48, 44),
      physics: const BouncingScrollPhysics(),
      children: [
        const Text(
          '搜索曲库',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: _searchFieldFocused
                      ? const Color(0x36FFFFFF)
                      : const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _searchFieldFocused
                        ? Colors.white
                        : const Color(0x36FFFFFF),
                    width: _searchFieldFocused ? 2.2 : 1.0,
                  ),
                  boxShadow: _searchFieldFocused
                      ? const [
                          BoxShadow(
                            color: Color(0x55FFFFFF),
                            blurRadius: 18,
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.search,
                      size: 19,
                      color: Color(0xCCFFFFFF),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        focusNode: _searchFieldFocus,
                        maxLines: 1,
                        textInputAction: TextInputAction.search,
                        style: const TextStyle(fontSize: 16, color: Colors.white),
                        onSubmitted: _runTvSearch,
                        decoration: const InputDecoration.collapsed(
                          hintText: '输入歌名或歌手（支持遥控器语音/键盘或点选下方热词）',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            _TvChipButton(
              icon: CupertinoIcons.search,
              label: _searching ? '搜索中…' : '搜索',
              primary: true,
              onActivate: () => _runTvSearch(_searchCtrl.text),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final kw in hotWords)
              _TvChipButton(
                label: kw,
                onActivate: () {
                  _searchCtrl.text = kw;
                  unawaited(_runTvSearch(kw));
                },
              ),
          ],
        ),
        const SizedBox(height: 22),
        if (_searchResults.isNotEmpty)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisExtent: 76,
              crossAxisSpacing: 14,
              mainAxisSpacing: 12,
            ),
            itemCount: _searchResults.length,
            itemBuilder: (_, i) {
              final s = _searchResults[i];
              return _TvTrackCard(
                song: s,
                index: i + 1,
                playing: app.currentSong?.id == s.id,
                onActivate: () => _playAndEnterCinema(app, _searchResults, i),
              );
            },
          ),
      ],
    );
  }

  // ==================== TAB 4: BUILT-IN MELUNE CONNECT 2.0 TV RECEIVER ====================
  Widget _buildBuiltInConnectQrPane(BuildContext context, MeluneAppState app) {
    final pairing = _connect.pairingUrl;
    final candidateIps = _connect.candidateHostIps;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(36, 94, 36, 36),
          child: Container(
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0x4D121520),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: const Color(0x30FFFFFF), width: 0.9),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x77000000),
                  blurRadius: 42,
                  offset: Offset(0, 18),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: pairing.isNotEmpty
                      ? _TvQrMatrix(data: pairing, size: 204)
                      : const SizedBox(
                          width: 204,
                          height: 204,
                          child: Center(
                            child: Text(
                              '正在启动局域网接力…',
                              style: TextStyle(color: Color(0xFF222222)),
                            ),
                          ),
                        ),
                ),
                const SizedBox(width: 32),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '弥音接力 2.0 · 客厅接收端',
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '打开手机或电脑端弥音，扫描左侧二维码或输入下方配对 PIN，即可一键推歌至客厅无损播放并同步巨幕歌词。',
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.5,
                          color: Color(0xC6FFFFFF),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        '配对 PIN：${_connect.hostPin.isNotEmpty ? _connect.hostPin : '—'}',
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 3.2,
                          color: Color(0xFF7FA6FF),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '局域网地址：${_connect.hostIp}:${_connect.hostPort}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: Color(0xA6FFFFFF),
                        ),
                      ),
                      if (candidateIps.length > 1) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final ip in candidateIps.take(4))
                              _TvChipButton(
                                label: ip,
                                primary: ip == _connect.hostIp,
                                onActivate: () =>
                                    _connect.selectPreferredHostIp(app, ip),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x26FFFFFF),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '本机：${_connect.deviceName} · ${_connect.localPlatformLabel}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          _TvChipButton(
                            icon: CupertinoIcons.pencil,
                            label: '切换设备名',
                            onActivate: () {
                              final curIdx =
                                  _tvPresetNames.indexOf(_connect.deviceName);
                              final nextName =
                                  _tvPresetNames[(curIdx + 1) % _tvPresetNames.length];
                              unawaited(
                                _connect.setCustomDeviceName(nextName, app: app),
                              );
                            },
                          ),
                          _TvChipButton(
                            icon: CupertinoIcons.refresh,
                            label: '刷新配对码',
                            onActivate: () => _connect.rotatePin(app),
                          ),
                        ],
                      ),
                      if (_connect.connectedClients.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          '已连接设备 (${_connect.connectedClients.length})',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xC6FFFFFF),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            for (final c in _connect.connectedClients)
                              _TvChipButton(
                                icon: CupertinoIcons.xmark_circle,
                                label:
                                    '断开 ${(c['deviceName'] ?? '设备').toString()}',
                                onActivate: () => _connect.disconnectClient(
                                  (c['deviceId'] ?? '').toString(),
                                  app: app,
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 18),
                      // Lightweight TV Remote & Focus Diagnostic Strip (Issue #158)
                      Container(
                        key: const ValueKey('tv_remote_diagnostic_strip'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x20FFFFFF),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: const Color(0x28FFFFFF),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              CupertinoIcons.game_controller,
                              size: 16,
                              color: Color(0xFF7FA6FF),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '遥控按键与焦点实时诊断',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '焦点：$_diagFocusLabel · 最近按键：$_diagLastKey${_diagLastKeyCode > 0 ? ' (code=$_diagLastKeyCode)' : ''} · 通道：$_diagLastSource · 计数：$_diagEventCount',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      height: 1.35,
                                      color: Color(0xC6FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            _TvChipButton(
                              icon: CupertinoIcons.scope,
                              label: '重获焦点',
                              onActivate: () {
                                _scheduleFocusRecovery(force: true);
                                app.showToast('已重置 TV 遥控器主焦点');
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dedicated TV Remote-Focusable Progress Bar (`#151`):
/// - When focused, `ArrowLeft` / `ArrowRight` (including long-press repeat!) seeks ±5s / ±10s
///   and returns `KeyEventResult.handled` so it NEVER collides with track switching!
class _TvFocusableProgressBar extends StatefulWidget {
  const _TvFocusableProgressBar({
    required this.focusNode,
    required this.positionMs,
    required this.durationMs,
    required this.qualityLabel,
    required this.onSeekMs,
    required this.onTogglePlay,
  });

  final FocusNode focusNode;
  final int positionMs;
  final int durationMs;
  final String qualityLabel;
  final ValueChanged<int> onSeekMs;
  final VoidCallback onTogglePlay;

  @override
  State<_TvFocusableProgressBar> createState() =>
      _TvFocusableProgressBarState();
}

class _TvFocusableProgressBarState extends State<_TvFocusableProgressBar> {
  bool _focused = false;
  int? _previewMs;
  Timer? _previewClearTimer;

  @override
  void dispose() {
    _previewClearTimer?.cancel();
    super.dispose();
  }

  void _stepSeek(int deltaMs) {
    final dur = widget.durationMs;
    if (dur <= 0) return;
    final base = _previewMs ?? widget.positionMs;
    final next = (base + deltaMs).clamp(0, dur);
    setState(() => _previewMs = next);
    widget.onSeekMs(next);
    _previewClearTimer?.cancel();
    _previewClearTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _previewMs = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final durMs = widget.durationMs;
    final posMs = _previewMs ?? widget.positionMs;
    final ratio = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;

    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTogglePlay();
            return null;
          },
        ),
      },
      child: Focus(
        key: const ValueKey('tv_focusable_progress_bar'),
        focusNode: widget.focusNode,
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (_, ev) {
          if (ev is! KeyDownEvent && ev is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = ev.logicalKey;
          final isRepeat = ev is KeyRepeatEvent;
          if (key == LogicalKeyboardKey.arrowLeft) {
            _stepSeek(isRepeat ? -10000 : -5000);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowRight) {
            _stepSeek(isRepeat ? 10000 : 5000);
            return KeyEventResult.handled;
          }
          if (ev is KeyDownEvent &&
              (key == LogicalKeyboardKey.select ||
                  key == LogicalKeyboardKey.enter ||
                  key == LogicalKeyboardKey.numpadEnter ||
                  key == LogicalKeyboardKey.gameButtonA ||
                  key == LogicalKeyboardKey.space)) {
            widget.onTogglePlay();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.focusNode.requestFocus(),
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: EdgeInsets.symmetric(
                  horizontal: _focused ? 6 : 0,
                  vertical: _focused ? 6 : 2,
                ),
                decoration: BoxDecoration(
                  color: _focused ? const Color(0x20FFFFFF) : const Color(0x00000000),
                  borderRadius: BorderRadius.circular(999),
                  border: _focused
                      ? Border.all(color: Colors.white, width: 2.0)
                      : null,
                  boxShadow: _focused
                      ? const [
                          BoxShadow(
                            color: Color(0x55FFFFFF),
                            blurRadius: 18,
                          ),
                        ]
                      : null,
                ),
                child: LayoutBuilder(
                  builder: (_, box) {
                    final w = box.maxWidth;
                    return SizedBox(
                      height: _focused ? 16 : 6,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        clipBehavior: Clip.none,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: SizedBox(
                              height: _focused ? 8.5 : 5.5,
                              width: w,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  const ColoredBox(color: Color(0x34FFFFFF)),
                                  FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: ratio,
                                    child: const ColoredBox(color: Colors.white),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (_focused)
                            Positioned(
                              left: (w * ratio - 8).clamp(0.0, math.max(0.0, w - 16)),
                              child: Container(
                                width: 16,
                                height: 16,
                                decoration: const BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Color(0x99FFFFFF),
                                      blurRadius: 10,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 7),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    formatClockMs(posMs),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: _focused ? FontWeight.w800 : FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: _focused ? Colors.white : const Color(0xA6FFFFFF),
                    ),
                  ),
                  if (_focused)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x30FFFFFF),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.chevron_left,
                            size: 11,
                            color: Colors.white,
                          ),
                          SizedBox(width: 4),
                          Text(
                            '左右快进 / 快退',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(width: 4),
                          Icon(
                            CupertinoIcons.chevron_right,
                            size: 11,
                            color: Colors.white,
                          ),
                        ],
                      ),
                    )
                  else
                    AppleQualityBadge(
                      label: widget.qualityLabel,
                      onArtwork: true,
                    ),
                  Text(
                    formatClockMs(durMs),
                    style: const TextStyle(
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: Color(0xA6FFFFFF),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== APPLE TV WIDGET PRIMITIVES ====================

class _TvTopPillTab extends StatefulWidget {
  const _TvTopPillTab({
    required this.label,
    required this.selected,
    required this.onSelect,
    this.focusNode,
    this.icon,
    this.statusDot,
    this.autofocus = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelect;
  final FocusNode? focusNode;
  final IconData? icon;
  final Color? statusDot;
  final bool autofocus;

  @override
  State<_TvTopPillTab> createState() => _TvTopPillTabState();
}

class _TvTopPillTabState extends State<_TvTopPillTab> {
  FocusNode? _ownedNode;
  FocusNode get _focusNode => widget.focusNode ?? (_ownedNode ??= FocusNode());
  bool _focused = false;

  @override
  void dispose() {
    _ownedNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final highlighted = _focused || widget.selected;
    final bg = highlighted ? Colors.white : const Color(0x00000000);
    final fg = highlighted ? const Color(0xFF0D0F16) : const Color(0xC6FFFFFF);

    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onSelect();
            return null;
          },
        ),
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: widget.autofocus,
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (_, ev) {
          if (ev is KeyDownEvent &&
              (ev.logicalKey == LogicalKeyboardKey.select ||
                  ev.logicalKey == LogicalKeyboardKey.enter ||
                  ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  ev.logicalKey == LogicalKeyboardKey.gameButtonA ||
                  ev.logicalKey == LogicalKeyboardKey.space)) {
            widget.onSelect();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: () {
            _focusNode.requestFocus();
            widget.onSelect();
          },
          child: AnimatedScale(
            scale: _focused ? 1.06 : 1.0,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(999),
                boxShadow: _focused
                    ? const [
                        BoxShadow(
                          color: Color(0x66FFFFFF),
                          blurRadius: 16,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null) ...[
                    Icon(widget.icon, size: 15, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: (widget.selected || _focused)
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: fg,
                    ),
                  ),
                  if (widget.statusDot != null) ...[
                    const SizedBox(width: 7),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: widget.statusDot,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvAccountPill extends StatefulWidget {
  const _TvAccountPill({
    required this.nickname,
    required this.avatarUrl,
    required this.onActivate,
  });

  final String nickname;
  final String avatarUrl;
  final VoidCallback onActivate;

  @override
  State<_TvAccountPill> createState() => _TvAccountPillState();
}

class _TvAccountPillState extends State<_TvAccountPill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: Focus(
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (_, ev) {
          if (ev is KeyDownEvent &&
              (ev.logicalKey == LogicalKeyboardKey.select ||
                  ev.logicalKey == LogicalKeyboardKey.enter ||
                  ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  ev.logicalKey == LogicalKeyboardKey.gameButtonA ||
                  ev.logicalKey == LogicalKeyboardKey.space)) {
            widget.onActivate();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onActivate,
          child: AnimatedScale(
            scale: _focused ? 1.07 : 1.0,
            duration: const Duration(milliseconds: 160),
            child: Container(
              height: 40,
              padding: const EdgeInsets.fromLTRB(5, 0, 14, 0),
              decoration: BoxDecoration(
                color: _focused ? Colors.white : const Color(0x40121520),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _focused ? Colors.white : const Color(0x30FFFFFF),
                  width: _focused ? 2.2 : 0.9,
                ),
                boxShadow: _focused
                    ? const [
                        BoxShadow(
                          color: Color(0x66FFFFFF),
                          blurRadius: 16,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.avatarUrl.isNotEmpty)
                    MeluneArtwork(
                      url: widget.avatarUrl,
                      size: 28,
                      circular: true,
                    )
                  else
                    Container(
                      width: 28,
                      height: 28,
                      decoration: const BoxDecoration(
                        color: Color(0x336B96FF),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        CupertinoIcons.person_fill,
                        size: 14,
                        color: _focused
                            ? const Color(0xFF0E1016)
                            : const Color(0xFF8FB4FF),
                      ),
                    ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: Text(
                      widget.nickname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color:
                            _focused ? const Color(0xFF0E1016) : Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvEditorialHeroBanner extends StatelessWidget {
  const _TvEditorialHeroBanner({
    required this.kicker,
    required this.title,
    required this.subtitle,
    required this.coverUrl,
    required this.favoriteCount,
    required this.onPlayPrimary,
    required this.onPlayFm,
    required this.onOpenFavorites,
  });

  final String kicker;
  final String title;
  final String subtitle;
  final String coverUrl;
  final int favoriteCount;
  final VoidCallback onPlayPrimary;
  final VoidCallback onPlayFm;
  final VoidCallback onOpenFavorites;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 252,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0x30FFFFFF), width: 0.9),
        boxShadow: const [
          BoxShadow(
            color: Color(0x78000000),
            blurRadius: 40,
            offset: Offset(0, 18),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Deep atmospheric base gradient
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF1A2859),
                  Color(0xFF10152B),
                  Color(0xFF0B0E1A),
                ],
              ),
            ),
          ),
          // Right-aligned editorial full-bleed cover artwork
          if (coverUrl.isNotEmpty)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 440,
              child: MeluneArtwork(url: coverUrl, size: 440, radius: 0),
            ),
          // Smooth Apple TV left-to-right editorial gradient mask
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: [0.0, 0.56, 0.82, 1.0],
                colors: [
                  Color(0xF00B0F1E),
                  Color(0xD80B0F1E),
                  Color(0x520B0F1E),
                  Color(0x280B0F1E),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(36, 30, 36, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kicker,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                    color: Color(0xFF8DB2FF),
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      height: 1.45,
                      color: Color(0xC2FFFFFF),
                    ),
                  ),
                ),
                const Spacer(),
                Row(
                  children: [
                    _TvChipButton(
                      icon: CupertinoIcons.play_fill,
                      label: '立即播放',
                      primary: true,
                      onActivate: onPlayPrimary,
                    ),
                    const SizedBox(width: 12),
                    _TvChipButton(
                      icon: CupertinoIcons.dot_radiowaves_left_right,
                      label: '私人漫游 FM',
                      onActivate: onPlayFm,
                    ),
                    const SizedBox(width: 12),
                    _TvChipButton(
                      icon: CupertinoIcons.heart_fill,
                      label: '我喜欢 ($favoriteCount)',
                      onActivate: onOpenFavorites,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TvShelfHeader extends StatelessWidget {
  const _TvShelfHeader({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 12),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 13,
            color: Color(0x99FFFFFF),
          ),
        ),
      ],
    );
  }
}

/// Authentic Apple TV Poster Card with smooth focus-lift (`scale 1.07` + specular glow + shadow).
class _TvPosterCard extends StatefulWidget {
  const _TvPosterCard({
    required this.coverUrl,
    required this.title,
    required this.subtitle,
    required this.onActivate,
    this.playing = false,
    this.isFavoriteHero = false,
  });

  final String coverUrl;
  final String title;
  final String subtitle;
  final VoidCallback onActivate;
  final bool playing;
  final bool isFavoriteHero;

  @override
  State<_TvPosterCard> createState() => _TvPosterCardState();
}

class _TvPosterCardState extends State<_TvPosterCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.enter ||
                ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                ev.logicalKey == LogicalKeyboardKey.gameButtonA ||
                ev.logicalKey == LogicalKeyboardKey.space)) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: SizedBox(
          width: 168,
          child: AnimatedScale(
            scale: _focused ? 1.07 : 1.0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 168,
                  height: 168,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: _focused
                          ? Colors.white
                          : const Color(0x28FFFFFF),
                      width: _focused ? 2.6 : 0.8,
                    ),
                    boxShadow: [
                      if (_focused)
                        const BoxShadow(
                          color: Color(0x55FFFFFF),
                          blurRadius: 20,
                        ),
                      BoxShadow(
                        color: _focused
                            ? const Color(0xAA000000)
                            : const Color(0x55000000),
                        blurRadius: _focused ? 32 : 16,
                        offset: Offset(0, _focused ? 16 : 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (widget.isFavoriteHero && widget.coverUrl.isEmpty)
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFFFF375F), Color(0xFFC81D4E)],
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                CupertinoIcons.heart_fill,
                                size: 54,
                                color: Colors.white,
                              ),
                            ),
                          )
                        else
                          MeluneArtwork(
                            url: widget.coverUrl,
                            size: 168,
                            radius: 16,
                          ),
                        if (widget.playing)
                          Container(
                            color: const Color(0x4D000000),
                            alignment: Alignment.center,
                            child: const AppleEqualizerWave(
                              playing: true,
                              size: 26,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: _focused ? FontWeight.w800 : FontWeight.w700,
                    color: _focused ? Colors.white : const Color(0xECFFFFFF),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0x99FFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}

class _TvControlOrb extends StatefulWidget {
  const _TvControlOrb({
    required this.icon,
    required this.onActivate,
    this.primary = false,
    this.iconColor,
    this.size,
  });

  final IconData icon;
  final VoidCallback onActivate;
  final bool primary;
  final Color? iconColor;
  final double? size;

  @override
  State<_TvControlOrb> createState() => _TvControlOrbState();
}

class _TvControlOrbState extends State<_TvControlOrb> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final dim = widget.size ?? (widget.primary ? 62.0 : 48.0);
    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: Focus(
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (_, ev) {
          if (ev is KeyDownEvent &&
              (ev.logicalKey == LogicalKeyboardKey.select ||
                  ev.logicalKey == LogicalKeyboardKey.enter ||
                  ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  ev.logicalKey == LogicalKeyboardKey.gameButtonA ||
                  ev.logicalKey == LogicalKeyboardKey.space)) {
            widget.onActivate();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onActivate,
          child: AnimatedScale(
            scale: _focused ? 1.14 : 1.0,
            duration: const Duration(milliseconds: 150),
            child: Container(
              width: dim,
              height: dim,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.primary || _focused
                    ? Colors.white
                    : const Color(0x2BFFFFFF),
                border: Border.all(
                  color: _focused ? Colors.white : const Color(0x38FFFFFF),
                  width: _focused ? 2.4 : 1.0,
                ),
                boxShadow: _focused
                    ? const [
                        BoxShadow(
                          color: Color(0x77FFFFFF),
                          blurRadius: 20,
                        ),
                      ]
                    : null,
              ),
              alignment: Alignment.center,
              child: Icon(
                widget.icon,
                size: widget.primary ? 28 : dim * 0.44,
                color: widget.primary || _focused
                    ? const Color(0xFF0E1016)
                    : (widget.iconColor ?? Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvChipButton extends StatefulWidget {
  const _TvChipButton({
    required this.label,
    required this.onActivate,
    this.icon,
    this.primary = false,
  });

  final IconData? icon;
  final String label;
  final VoidCallback onActivate;
  final bool primary;

  @override
  State<_TvChipButton> createState() => _TvChipButtonState();
}

class _TvChipButtonState extends State<_TvChipButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = _focused || widget.primary;
    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: Focus(
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (_, ev) {
          if (ev is KeyDownEvent &&
              (ev.logicalKey == LogicalKeyboardKey.select ||
                  ev.logicalKey == LogicalKeyboardKey.enter ||
                  ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  ev.logicalKey == LogicalKeyboardKey.gameButtonA ||
                  ev.logicalKey == LogicalKeyboardKey.space)) {
            widget.onActivate();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onActivate,
          child: AnimatedScale(
            scale: _focused ? 1.07 : 1.0,
            duration: const Duration(milliseconds: 140),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: highlighted ? Colors.white : const Color(0x28FFFFFF),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _focused ? Colors.white : const Color(0x34FFFFFF),
                  width: _focused ? 2.2 : 0.9,
                ),
                boxShadow: _focused
                    ? const [
                        BoxShadow(
                          color: Color(0x66FFFFFF),
                          blurRadius: 16,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null) ...[
                    Icon(
                      widget.icon,
                      size: 15,
                      color:
                          highlighted ? const Color(0xFF0E1016) : Colors.white,
                    ),
                    const SizedBox(width: 7),
                  ],
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color:
                          highlighted ? const Color(0xFF0E1016) : Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvTrackCard extends StatefulWidget {
  const _TvTrackCard({
    required this.song,
    required this.playing,
    required this.onActivate,
    this.index,
  });

  final Song song;
  final bool playing;
  final VoidCallback onActivate;
  final int? index;

  @override
  State<_TvTrackCard> createState() => _TvTrackCardState();
}

class _TvTrackCardState extends State<_TvTrackCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: Focus(
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (_, ev) {
          if (ev is KeyDownEvent &&
              (ev.logicalKey == LogicalKeyboardKey.select ||
                  ev.logicalKey == LogicalKeyboardKey.enter ||
                  ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  ev.logicalKey == LogicalKeyboardKey.gameButtonA ||
                  ev.logicalKey == LogicalKeyboardKey.space)) {
            widget.onActivate();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onActivate,
          child: AnimatedScale(
            scale: _focused ? 1.04 : 1.0,
            duration: const Duration(milliseconds: 140),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: _focused
                    ? Colors.white
                    : (widget.playing
                        ? const Color(0x30FFFFFF)
                        : const Color(0x1CFFFFFF)),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: _focused ? Colors.white : const Color(0x22FFFFFF),
                  width: _focused ? 2.4 : 0.9,
                ),
                boxShadow: _focused
                    ? const [
                        BoxShadow(
                          color: Color(0x66FFFFFF),
                          blurRadius: 18,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  if (widget.index != null)
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${widget.index}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: _focused
                              ? const Color(0xFF64748B)
                              : const Color(0x88FFFFFF),
                        ),
                      ),
                    ),
                  MeluneArtwork(url: widget.song.coverUrl, size: 50, radius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: _focused
                                ? const Color(0xFF0E1016)
                                : Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: _focused
                                ? const Color(0xFF475569)
                                : const Color(0xA6FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    widget.playing
                        ? CupertinoIcons.waveform
                        : CupertinoIcons.play_fill,
                    size: 18,
                    color: _focused
                        ? const Color(0xFF0E1016)
                        : const Color(0xCCFFFFFF),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvQrMatrix extends StatelessWidget {
  const _TvQrMatrix({required this.data, required this.size});
  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final qr = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final img = QrImage(qr);
    return CustomPaint(
      size: Size.square(size),
      painter: _TvQrPainter(img),
    );
  }
}

class _TvQrPainter extends CustomPainter {
  _TvQrPainter(this.qrImage);
  final QrImage qrImage;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    final cell = size.width / count;
    final paint = Paint()..color = const Color(0xFF0B0D14);
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (qrImage.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.35, cell + 0.35),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TvQrPainter oldDelegate) => false;
}
