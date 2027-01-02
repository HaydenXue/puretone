import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/pc/pc_command_palette.dart';
import 'package:melune_v3/ui/pc/pc_context_menu.dart';
import 'package:melune_v3/ui/pc/pc_immersive_stage.dart';
import 'package:melune_v3/ui/pc/pc_player_dock.dart';
import 'package:melune_v3/ui/pc/pc_popovers.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_right_inspector.dart';
import 'package:melune_v3/ui/pc/pc_sidebar.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/pc/pc_titlebar.dart';
import 'package:melune_v3/ui/pc/pc_views.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Pure Native Flutter PC Desktop Shell (`MelunePcShell`) — 1:1 port of original MELUNE PC
/// (`melune-v280-wt/src/desktop/DesktopShell.vue`) + higher Apple-grade craft:
/// - Completely isolated from Android Tablet / iPad (`MeluneDesktopShell`)!
/// - Outer frame `#07080B` / `#ECEFF6` with 3-Layer Dynamic Album Prism Ambient Wash
/// - 46px frameless draggable `PcTitlebar`
/// - 3-Column 16px Rounded Floating Island Workspace (`PcSidebar` | `PcCenterCanvas + 76px Translucent GLSL Dock` | `PcRightInspector`)
/// - Workspace Depth Recede animation (`scale 0.972`) when `PcImmersiveStage` opens
/// - Smooth `Fade + 8px Slide` center route transitions & sliding inspector panel
/// - Global desktop keyboard shortcuts (`Space`, `Ctrl+Left/Right`, `Left/Right`, `Up/Down`, `M`, `L`, `Ctrl+F`, `F11`, `Alt+Left/Right`, `Esc`)
/// - Live sync with Win32 System Tray & GDI+ Floating Desktop Lyrics (`DesktopWindowBridge`)
class MelunePcShell extends StatefulWidget {
  const MelunePcShell({
    super.key,
    this.initialState,
    this.initialImmersiveMode = PcImmersiveMode.studio,
    this.autoStartServices = true,
  });

  final PcWorkspaceState? initialState;
  final PcImmersiveMode initialImmersiveMode;
  final bool autoStartServices;

  @override
  State<MelunePcShell> createState() => _MelunePcShellState();
}

class _MelunePcShellState extends State<MelunePcShell>
    with TickerProviderStateMixin {
  late final PcWorkspaceState _pc = widget.initialState ?? PcWorkspaceState();
  late final bool _ownsState = widget.initialState == null;

  late final AnimationController _immersiveCtrl = AnimationController(
    vsync: this,
    value: _pc.immersiveOpen ? 1.0 : 0.0,
    duration: PcPrismMotion.stage,
    reverseDuration: PcPrismMotion.stageReverse,
  );
  late final Animation<double> _immersiveCurve = CurvedAnimation(
    parent: _immersiveCtrl,
    curve: PcPrismMotion.easeApple,
    reverseCurve: PcPrismMotion.easeExit,
  );
  late final Animation<Offset> _immersiveSlide = Tween<Offset>(
    begin: const Offset(0, 1.0),
    end: Offset.zero,
  ).animate(_immersiveCurve);
  bool _immersiveHotMounted = false;
  bool _lastImmersiveTarget = false;

  late final AnimationController _inspectorCtrl = AnimationController(
    vsync: this,
    value: _pc.inspectorOpen ? 1.0 : 0.0,
    duration: PcPrismMotion.panel,
    reverseDuration: const Duration(milliseconds: 200),
  );
  late final Animation<double> _inspectorCurve = CurvedAnimation(
    parent: _inspectorCtrl,
    curve: PcPrismMotion.easeApple,
    reverseCurve: PcPrismMotion.easeExit,
  );
  bool _lastInspectorTarget = false;

  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final FocusNode _keyboardFocus = FocusNode();
  final ValueNotifier<Offset?> _pointerGlobal = ValueNotifier<Offset?>(null);
  int _lastPointerPushMs = 0;
  Offset? _lastPointerOffset;
  List<String> _searchSuggestions = const [];
  bool _createPlaylistDialogOpen = false;
  final TextEditingController _newPlaylistCtrl = TextEditingController();

  bool _wired = false;
  MeluneAppState? _boundApp;
  String _lastTraySig = '';
  String _lastDesktopLyricLine = '';
  Timer? _taskbarLyricTicker;
  String _lastTaskbarSig = '';

  @override
  void initState() {
    super.initState();
    _lastImmersiveTarget = _pc.immersiveOpen;
    _lastInspectorTarget = _pc.inspectorOpen;
    _immersiveHotMounted = _pc.immersiveOpen;
    _pc.addListener(_onPcChanged);
    if (widget.initialState == null) {
      unawaited(_pc.hydrateDesktopPrefs());
    }
    _immersiveCtrl.addStatusListener(_onImmersiveStatusChanged);
    _inspectorCtrl.addStatusListener(_onInspectorStatusChanged);
    final bridge = DesktopWindowBridge.instance;
    unawaited(bridge.initialize());
    bridge.onTrayAction = _handleTrayAction;
    bridge.taskbarLyricsVisible.addListener(_syncTaskbarLyricsTicker);
    // Pre-compile fluid + zero-readback PC liquid glass shaders on GPU & lazily pre-mount
    // hot PcImmersiveStage so clicking expand or popovers is an instant 0ms GPU transition!
    unawaited(MeluneFluidBackdrop.prewarm());
    unawaited(PcLiquidGlassShader.prewarm());
    if (!_immersiveHotMounted && widget.autoStartServices) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_immersiveHotMounted) {
          setState(() => _immersiveHotMounted = true);
        }
      });
    }
  }

  void _onImmersiveStatusChanged(AnimationStatus status) {
    if (mounted) setState(() {});
  }

  void _onInspectorStatusChanged(AnimationStatus status) {
    if (mounted) setState(() {});
  }

  void _onPcChanged() {
    if (!mounted) return;
    if (_pc.immersiveOpen != _lastImmersiveTarget) {
      _lastImmersiveTarget = _pc.immersiveOpen;
      if (_pc.immersiveOpen) {
        _immersiveHotMounted = true;
        _immersiveCtrl.forward();
      } else {
        _immersiveCtrl.reverse();
      }
    }
    if (_pc.inspectorOpen != _lastInspectorTarget) {
      _lastInspectorTarget = _pc.inspectorOpen;
      if (_pc.inspectorOpen) {
        _inspectorCtrl.forward();
      } else {
        _inspectorCtrl.reverse();
      }
    }
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_wired) {
      _wired = true;
      final app = MeluneAppScope.of(context);
      _boundApp = app;
      if (widget.autoStartServices) {
        unawaited(MeluneConnectService.instance.bindApp(app, autoResume: true));
      }
      app.addListener(_syncNativeDesktopState);
      app.liveLyricNotifier.addListener(_syncDesktopFloatingLyrics);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final dark = ApplePalette.isDark(context);
        unawaited(DesktopWindowBridge.instance.setDarkMode(dark));
        _syncNativeDesktopState();
      });
    }
  }

  void _handleTrayAction(String action) {
    if (!mounted) return;
    final app = MeluneAppScope.of(context);
    final bridge = DesktopWindowBridge.instance;
    switch (action) {
      case 'togglePlay':
        unawaited(app.togglePlay());
      case 'prev':
        unawaited(app.previousTrack());
      case 'next':
        unawaited(app.nextTrack());
      case 'toggleLyrics':
        final next = !bridge.desktopLyricsVisible.value;
        unawaited(
          bridge.setDesktopLyrics(
            visible: next,
            line: app.liveLyricNotifier.value.isNotEmpty
                ? app.liveLyricNotifier.value
                : (app.currentSong?.title ?? '弥音 · MELUNE'),
            subLine: app.currentSong?.artist ?? '',
          ),
        );
      case 'quit':
        unawaited(app.persistPlaybackSessionNow());
        unawaited(bridge.quitApp());
    }
  }

  void _syncNativeDesktopState() {
    if (!mounted) return;
    final app = MeluneAppScope.of(context);
    final bridge = DesktopWindowBridge.instance;
    final song = app.currentSong;
    final sig = '${song?.title ?? ''}|${song?.artist ?? ''}|${app.isPlaying}';
    if (sig != _lastTraySig) {
      _lastTraySig = sig;
      unawaited(
        bridge.updateTrayState(
          title: song?.title ?? '弥音 · MELUNE',
          artist: song?.artist ?? '',
          isPlaying: app.isPlaying,
        ),
      );
    }
    _syncDesktopFloatingLyrics();
    _syncTaskbarLyricsTicker();
    _pushTaskbarLyricFrame();
  }

  void _syncTaskbarLyricsTicker() {
    if (!mounted) return;
    final bridge = DesktopWindowBridge.instance;
    final app = _boundApp;
    final shouldTick = bridge.taskbarLyricsVisible.value &&
        (app?.isPlaying ?? false) &&
        widget.autoStartServices;
    if (shouldTick) {
      _taskbarLyricTicker ??= Timer.periodic(
        const Duration(milliseconds: 55),
        (_) => _pushTaskbarLyricFrame(),
      );
    } else {
      _taskbarLyricTicker?.cancel();
      _taskbarLyricTicker = null;
      if (bridge.taskbarLyricsVisible.value) {
        _pushTaskbarLyricFrame(force: true);
      }
    }
  }

  void _pushTaskbarLyricFrame({bool force = false}) {
    if (!mounted) return;
    final bridge = DesktopWindowBridge.instance;
    if (!bridge.taskbarLyricsVisible.value) return;
    final app = _boundApp ?? MeluneAppScope.maybeOf(context);
    if (app == null) return;
    final song = app.currentSong;
    final posMs = app.interpolatedPositionMs;
    final lines = app.lyrics.lines;
    var primary = app.liveLyricNotifier.value;
    var sub = song?.artist ?? '';
    var progress = -1.0;

    if (lines.isNotEmpty) {
      var activeIdx = -1;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].startMs <= posMs + 40) {
          activeIdx = i;
        } else {
          break;
        }
      }
      if (activeIdx >= 0) {
        final l = lines[activeIdx];
        if (l.text.trim().isNotEmpty) primary = l.text.trim();
        final tr = (l.translation ?? '').trim();
        if (app.showTranslation && tr.isNotEmpty) {
          sub = tr;
        }
        final rawDur = l.endMs - l.startMs;
        final lineDur = rawDur > 0
            ? rawDur
            : ((activeIdx + 1 < lines.length)
                ? (lines[activeIdx + 1].startMs - l.startMs).clamp(600, 12000)
                : 3500);
        final words = l.words;
        if (words != null && words.isNotEmpty) {
          var filled = 0.0;
          var totalChars = 0.0;
          for (final w in words) {
            final len = w.text.length.clamp(1, 32).toDouble();
            totalChars += len;
            if (posMs >= w.startMs + w.durationMs) {
              filled += len;
            } else if (posMs > w.startMs && w.durationMs > 0) {
              filled += len *
                  ((posMs - w.startMs) / w.durationMs).clamp(0.0, 1.0);
            }
          }
          progress = totalChars > 0 ? (filled / totalChars).clamp(0.0, 1.0) : -1.0;
        } else if (lineDur > 0) {
          progress = ((posMs - l.startMs) / lineDur).clamp(0.0, 1.0);
        }
      }
    }
    if (primary.isEmpty) primary = song?.title ?? '弥音 · MELUNE';
    final bucket = progress < 0 ? -1 : (progress * 40).round();
    final sig = '$primary|$sub|$bucket|${app.isPlaying}';
    if (!force && sig == _lastTaskbarSig) return;
    _lastTaskbarSig = sig;
    unawaited(
      bridge.setTaskbarLyrics(
        visible: true,
        line: primary,
        subLine: sub,
        progress: progress,
        isPlaying: app.isPlaying,
        accentArgb: ApplePalette.accent(context).toARGB32(),
      ),
    );
  }

  void _syncDesktopFloatingLyrics() {
    if (!mounted) return;
    final bridge = DesktopWindowBridge.instance;
    if (!bridge.desktopLyricsVisible.value) return;
    final app = MeluneAppScope.of(context);
    final line = app.liveLyricNotifier.value.isNotEmpty
        ? app.liveLyricNotifier.value
        : (app.currentSong?.title ?? '弥音 · MELUNE');
    if (line == _lastDesktopLyricLine) return;
    _lastDesktopLyricLine = line;
    unawaited(
      bridge.setDesktopLyrics(
        visible: true,
        line: line,
        subLine: app.currentSong?.artist ?? '',
        accentArgb: ApplePalette.accent(context).toARGB32(),
      ),
    );
  }

  @override
  void dispose() {
    if (_wired) {
      _boundApp?.removeListener(_syncNativeDesktopState);
      _boundApp?.liveLyricNotifier.removeListener(_syncDesktopFloatingLyrics);
      _boundApp = null;
    }
    if (DesktopWindowBridge.instance.onTrayAction == _handleTrayAction) {
      DesktopWindowBridge.instance.onTrayAction = null;
    }
    DesktopWindowBridge.instance.taskbarLyricsVisible
        .removeListener(_syncTaskbarLyricsTicker);
    _taskbarLyricTicker?.cancel();
    _pointerGlobal.dispose();
    _pc.removeListener(_onPcChanged);
    _immersiveCtrl.removeStatusListener(_onImmersiveStatusChanged);
    _immersiveCtrl.dispose();
    _inspectorCtrl.removeStatusListener(_onInspectorStatusChanged);
    _inspectorCtrl.dispose();
    if (_ownsState) _pc.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _keyboardFocus.dispose();
    _newPlaylistCtrl.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final app = MeluneAppScope.of(context);
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    final ctrl = keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight) ||
        keys.contains(LogicalKeyboardKey.metaLeft) ||
        keys.contains(LogicalKeyboardKey.metaRight);
    final alt = keys.contains(LogicalKeyboardKey.altLeft) ||
        keys.contains(LogicalKeyboardKey.altRight);

    if (key == LogicalKeyboardKey.escape) {
      if (_createPlaylistDialogOpen) {
        setState(() => _createPlaylistDialogOpen = false);
        return KeyEventResult.handled;
      }
      if (_pc.handleEscape()) return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f11) {
      unawaited(DesktopWindowBridge.instance.toggleFullscreen());
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyK) {
      _pc.toggleCommandPalette();
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyF) {
      _searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyL) {
      _pc.requestLocateCurrentSong();
      return KeyEventResult.handled;
    }
    if (alt && key == LogicalKeyboardKey.arrowLeft) {
      _pc.goBack();
      return KeyEventResult.handled;
    }
    if (alt && key == LogicalKeyboardKey.arrowRight) {
      _pc.goForward();
      return KeyEventResult.handled;
    }

    final focused = FocusManager.instance.primaryFocus;
    if (_searchFocus.hasFocus ||
        (focused != null &&
            focused != _keyboardFocus &&
            focused.context?.widget is EditableText)) {
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.space) {
      unawaited(app.togglePlay());
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.arrowLeft) {
      unawaited(app.previousTrack());
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.arrowRight) {
      unawaited(app.nextTrack());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      app.seekTo(
        (app.interpolatedPositionMs - 5000).clamp(0, app.effectiveDurationMs),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      app.seekTo(
        (app.interpolatedPositionMs + 5000).clamp(0, app.effectiveDurationMs),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      app.setDesktopVolume((app.desktopVolume + 0.05).clamp(0.0, 1.0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      app.setDesktopVolume((app.desktopVolume - 0.05).clamp(0.0, 1.0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      app.setDesktopVolume(app.desktopVolume > 0.01 ? 0.0 : 0.85);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL && app.currentSong != null) {
      unawaited(app.toggleFavorite(app.currentSong!));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final bridge = DesktopWindowBridge.instance;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final unifiedBg = dark ? const Color(0xFF0A0C12) : const Color(0xFFEDF0F7);
    final ambientOn =
        app.desktopAmbientTint && app.colorStyle != ColorStyle.monochrome;
    final overlayInspector = MediaQuery.sizeOf(context).width < 1120;

    return ValueListenableBuilder<bool>(
      valueListenable: bridge.isMiniMode,
      builder: (context, isMini, _) {
        if (isMini) {
          return _PcMiniPlayerView(
            onExpand: () => unawaited(bridge.setMiniMode(false)),
          );
        }

        return PcPointerLightScope(
          pointerGlobal: _pointerGlobal,
          child: MouseRegion(
            onHover: (e) {
              if (!bridge.cursorGlassLightEnabled.value) return;
              // Throttle edge-only specular light to <=30fps & >=4px movement
              // so Windows mouse polling never saturates Flutter's frame pipeline!
              final nowMs = DateTime.now().millisecondsSinceEpoch;
              final prev = _lastPointerOffset;
              if (nowMs - _lastPointerPushMs < 32 &&
                  prev != null &&
                  (e.position - prev).distanceSquared < 16.0) {
                return;
              }
              _lastPointerPushMs = nowMs;
              _lastPointerOffset = e.position;
              _pointerGlobal.value = e.position;
            },
            onExit: (_) {
              _lastPointerOffset = null;
              _pointerGlobal.value = null;
            },
            child: Focus(
              focusNode: _keyboardFocus,
              autofocus: true,
              onKeyEvent: _handleKeyEvent,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _pc.syncViewportWidth(constraints.maxWidth);

                  return ValueListenableBuilder<bool>(
                    valueListenable: bridge.nativeBackdropApplied,
                    builder: (_, osBackdropOn, _) => ValueListenableBuilder<String>(
                      valueListenable: bridge.windowBackdropMode,
                      builder: (_, _, _) => Surface(
                        color: osBackdropOn
                            ? (dark
                                ? const Color(0x4007090F)
                                : const Color(0x48EFF3FA))
                            : unifiedBg,
                        child: Stack(
                  key: const ValueKey('melune_pc_shell'),
                  fit: StackFit.expand,
                  children: [
                    // Single Continuous Full-Window Dynamic Ambient Flow
                    // (ZERO height: 280 cut lines, ZERO mismatched floating box seams!)
                    Positioned.fill(
                      child: Offstage(
                        offstage: _immersiveCtrl.isCompleted,
                        child: TickerMode(
                          enabled: !_immersiveCtrl.isCompleted,
                          child: PcPrismWashLayer(
                            surface: PcPrismWashSurface.unifiedWindow,
                            colors: app.fluidColors,
                            style: app.colorStyle,
                            enabled: ambientOn,
                          ),
                        ),
                      ),
                    ),

                    // Apple Music macOS Tahoe 3-Column 16px Rounded Glass Workspace
                    // wrapped in RepaintBoundary so fullscreen slide-in scales a single cached GPU layer!
                    Offstage(
                      offstage: _immersiveCtrl.isCompleted,
                      child: IgnorePointer(
                        ignoring: !_immersiveCtrl.isDismissed,
                        child: TickerMode(
                          enabled: !_immersiveCtrl.isCompleted,
                          child: AnimatedBuilder(
                            animation: _immersiveCurve,
                            child: RepaintBoundary(
                              child: Column(
                                children: [
                                // Frameless macOS Titlebar seamlessly floating over outer ambient backdrop (ZERO harsh divider line!)
                                RepaintBoundary(
                                  child: PcTitlebar(
                                    pc: _pc,
                                    searchController: _searchCtrl,
                                    searchFocusNode: _searchFocus,
                                    onSuggestionsChanged: (list) {
                                      if (mounted) {
                                        setState(() => _searchSuggestions = list);
                                      }
                                    },
                                  ),
                                ),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                                    child: Row(
                                      children: [
                                        // Column 1: 16px Rounded Floating Liquid Glass Sidebar Island
                                        RepaintBoundary(
                                          child: PcGlassIsland(
                                            key: const ValueKey('pc_sidebar_island'),
                                            variant: PcGlassIslandVariant.sidebar,
                                            child: PcSidebar(
                                              pc: _pc,
                                              onCreatePlaylistRequested: () {
                                                _newPlaylistCtrl.clear();
                                                setState(
                                                  () =>
                                                      _createPlaylistDialogOpen =
                                                          true,
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),

                                        // Column 2: 16px Rounded Main Center Stage + Zero-Lag Optical Floating Dock
                                        Expanded(
                                          child: PcGlassIsland(
                                            key: const ValueKey('pc_canvas_island'),
                                            variant: PcGlassIslandVariant.canvas,
                                            child: RepaintBoundary(
                                              key: const ValueKey('pc_center_canvas'),
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  AppleInlineGlassScope(
                                                    inline: true,
                                                    child: AnimatedSwitcher(
                                                      duration: PcPrismMotion.route,
                                                      reverseDuration:
                                                          const Duration(
                                                        milliseconds: 120,
                                                      ),
                                                      switchInCurve:
                                                          PcPrismMotion.easeApple,
                                                      switchOutCurve:
                                                          Curves.easeOut,
                                                      layoutBuilder: (
                                                        currentChild,
                                                        previousChildren,
                                                      ) =>
                                                          Stack(
                                                        fit: StackFit.expand,
                                                        children: [
                                                          ...previousChildren,
                                                          ?currentChild,
                                                        ],
                                                      ),
                                                      transitionBuilder: (
                                                        child,
                                                        anim,
                                                      ) {
                                                        final isEntering =
                                                            child.key ==
                                                                ValueKey(
                                                                  _pc.currentRoute
                                                                      .identityKey,
                                                                );
                                                        if (!isEntering) {
                                                          return FadeTransition(
                                                            opacity: anim,
                                                            child: child,
                                                          );
                                                        }
                                                        return FadeTransition(
                                                          opacity: anim,
                                                          child: SlideTransition(
                                                            position: Tween<Offset>(
                                                              begin: const Offset(
                                                                0,
                                                                0.014,
                                                              ),
                                                              end: Offset.zero,
                                                            ).animate(anim),
                                                            child: ScaleTransition(
                                                              scale: Tween<double>(
                                                                begin: 0.992,
                                                                end: 1.0,
                                                              ).animate(anim),
                                                              child: child,
                                                            ),
                                                          ),
                                                        );
                                                      },
                                                      child: KeyedSubtree(
                                                        key: ValueKey(
                                                          _pc.currentRoute
                                                              .identityKey,
                                                        ),
                                                        child: PcCenterCanvasBody(
                                                          pc: _pc,
                                                        ),
                                                      ),
                                                    ),
                                                  ),

                                                  // Zero-Lag Optical Glass Floating Player Dock (0ms blur!)
                                                  PcPlayerDock(pc: _pc),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),

                                        // Column 3: Smoothly Sliding 16px Rounded Right Inspector Island (0 -> 328px on >=1120px!)
                                        if (!overlayInspector)
                                          AnimatedBuilder(
                                            animation: _inspectorCurve,
                                            builder: (_, inspectorIsland) {
                                              final t = _inspectorCurve.value;
                                              if (t <= 0.001) {
                                                return const SizedBox.shrink(
                                                  key: ValueKey(
                                                    'pc_inspector_closed',
                                                  ),
                                                );
                                              }
                                              return SizedBox(
                                                key: const ValueKey(
                                                  'pc_inspector_slot',
                                                ),
                                                width: 328.0 * t,
                                                child: ClipRect(
                                                  child: OverflowBox(
                                                    minWidth: 328.0,
                                                    maxWidth: 328.0,
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    child: Opacity(
                                                      opacity: t.clamp(0.0, 1.0),
                                                      child: Transform.translate(
                                                        offset: Offset(
                                                          (1.0 - t) * 18.0,
                                                          0,
                                                        ),
                                                        child: inspectorIsland,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                            },
                                            child: Padding(
                                              padding: const EdgeInsets.only(
                                                left: 8,
                                              ),
                                              child: RepaintBoundary(
                                                child: PcGlassIsland(
                                                  key: const ValueKey(
                                                    'pc_inspector_island',
                                                  ),
                                                  variant: PcGlassIslandVariant
                                                      .inspector,
                                                  child: PcRightInspector(pc: _pc),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                              ),
                            ),
                            builder: (_, workspace) {
                              final t = _immersiveCurve.value;
                              if (t <= 0.001) return workspace!;
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  Transform.scale(
                                    scale: 1.0 - (0.032 * t),
                                    child: workspace,
                                  ),
                                  IgnorePointer(
                                    child: ColoredBox(
                                      color: Color.fromRGBO(
                                        4,
                                        6,
                                        12,
                                        (0.38 * t).clamp(0.0, 0.45),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                    // Narrow-Window Floating Right Inspector Overlay (<1120px: never crushes center canvas!)
                    if (overlayInspector)
                      AnimatedBuilder(
                        animation: _inspectorCurve,
                        builder: (_, drawerChild) {
                          final t = _inspectorCurve.value;
                          if (t <= 0.001) return const SizedBox.shrink();
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _pc.setInspectorOpen(false),
                                child: ColoredBox(
                                  color: Color.fromRGBO(
                                    4,
                                    6,
                                    12,
                                    (0.32 * t).clamp(0.0, 0.36),
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 10,
                                top: 48,
                                bottom: 10,
                                width: 320,
                                child: Transform.translate(
                                  offset: Offset((1.0 - t) * 340.0, 0),
                                  child: drawerChild,
                                ),
                              ),
                            ],
                          );
                        },
                        child: RepaintBoundary(
                          child: PcGlassIsland(
                            key: const ValueKey('pc_inspector_island'),
                            variant: PcGlassIslandVariant.inspector,
                            child: PcRightInspector(pc: _pc),
                          ),
                        ),
                      ),

                    // Anchored Liquid Glass Popovers (Account / Search / Quality / AudioFX / Connect)
                    PcPopoverLayer(
                      pc: _pc,
                      searchSuggestions: _searchSuggestions,
                      onSelectSearchTerm: (kw) {
                        _searchCtrl.text = kw;
                        _searchFocus.unfocus();
                        app.recordSearchHistory(kw);
                        _pc.openSearch(kw);
                      },
                    ),

                    // Zero-Freeze Hot-Kept Fullscreen Immersive Cinema Stage Overlay
                    // (ZERO per-frame dynamic ClipRRect stencil reallocations during slide!)
                    if (_immersiveHotMounted)
                      Offstage(
                        offstage: _immersiveCtrl.isDismissed,
                        child: TickerMode(
                          enabled: !_immersiveCtrl.isDismissed,
                          child: SlideTransition(
                            position: _immersiveSlide,
                            child: RepaintBoundary(
                              child: ValueListenableBuilder<bool>(
                                key: const ValueKey('pc_immersive_slot'),
                                valueListenable: bridge.isFullscreen,
                                builder: (_, isFs, _) => PcImmersiveStage(
                                  pc: _pc,
                                  initialMode: widget.initialImmersiveMode,
                                  isFullscreen: isFs,
                                  isActive: !_immersiveCtrl.isDismissed,
                                  isTransitioning: _immersiveCtrl.isAnimating,
                                  onClose: () => _pc.setImmersiveOpen(false),
                                  onToggleFullscreen: () =>
                                      unawaited(bridge.toggleFullscreen()),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Isolated Overlay Listeners (0% rebuild of 3-column workspace on click!)
                    ValueListenableBuilder<int>(
                      valueListenable: _pc.overlayRevision,
                      builder: (context, _, _) {
                        if (_pc.contextMenu != null) {
                          return PcContextMenuOverlay(
                            request: _pc.contextMenu!,
                            onDismiss: _pc.closeOverlays,
                          );
                        }
                        if (_pc.commandPaletteOpen) {
                          return PcCommandPaletteOverlay(
                            pc: _pc,
                            onDismiss: () => _pc.setCommandPaletteOpen(false),
                          );
                        }
                        return const SizedBox.shrink();
                      },
                    ),

                    // Compact Glass Create-Playlist Modal
                    if (_createPlaylistDialogOpen)
                      _buildCreatePlaylistModal(context, app, dark, accent),
                  ],
                ),
              ),
            ),
          );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCreatePlaylistModal(
    BuildContext context,
    MeluneAppState app,
    bool dark,
    Color accent,
  ) {
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          onTap: () => setState(() => _createPlaylistDialogOpen = false),
          child: const ColoredBox(color: Color(0x66000000)),
        ),
        Center(
          child: SizedBox(
            width: 348,
            child: PcGlassSurface(
              borderRadius: 22,
              blurSigma: 18,
              padding: const EdgeInsets.all(20),
              backgroundColor:
                  dark ? const Color(0xDE151822) : const Color(0xF0FFFFFF),
              borderColor: ApplePalette.cardBorder(context),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '新建歌单',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.centerLeft,
                      child: EditableText(
                        controller: _newPlaylistCtrl,
                        focusNode: FocusNode()..requestFocus(),
                        style: TextStyle(
                          fontSize: 13.5,
                          color: ApplePalette.label(context),
                        ),
                        cursorColor: accent,
                        backgroundCursorColor: const Color(0x00000000),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        AppleGlassPillButton(
                          label: '取消',
                          height: 32,
                          horizontalPadding: 14,
                          fontSize: 12,
                          onTap: () =>
                              setState(() => _createPlaylistDialogOpen = false),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassPillButton(
                          label: '创建',
                          accentFill: true,
                          height: 32,
                          horizontalPadding: 16,
                          fontSize: 12,
                          onTap: () async {
                            final name = _newPlaylistCtrl.text.trim();
                            if (name.isEmpty) return;
                            setState(() => _createPlaylistDialogOpen = false);
                            if (app.isLoggedIn) {
                              await app.createUserPlaylist(name);
                            } else {
                              await app.createLocalCustomPlaylist(name);
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Flagship Always-on-Top Apple Liquid Glass Mini-Player (`360×104`):
/// Glowing album card + live karaoke lyric line + hover-enhanced glass controls + taskbar lyrics shortcut.
class _PcMiniPlayerView extends StatefulWidget {
  const _PcMiniPlayerView({required this.onExpand});
  final VoidCallback onExpand;

  @override
  State<_PcMiniPlayerView> createState() => _PcMiniPlayerViewState();
}

class _PcMiniPlayerViewState extends State<_PcMiniPlayerView> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final bridge = DesktopWindowBridge.instance;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final song = app.currentSong;

    final durMs = app.effectiveDurationMs;
    final haloColor = app.fluidColors.isNotEmpty
        ? app.fluidColors.first
        : accent;

    return MouseRegion(
      key: const ValueKey('pc_mini_player_view'),
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Surface(
        color: dark ? const Color(0xFF0A0D15) : const Color(0xFFF2F5FB),
        child: PcGlassSurface(
          borderRadius: 16,
          blurSigma: 0,
          backgroundColor: dark
              ? Color.alphaBlend(
                  haloColor.withValues(alpha: 0.22),
                  const Color(0xEE0E121D),
                )
              : Color.alphaBlend(
                  haloColor.withValues(alpha: 0.12),
                  const Color(0xF5FFFFFF),
                ),
          borderColor: dark
              ? const Color(0x34FFFFFF)
              : const Color(0xAAFFFFFF),
          child: Stack(
            children: [
              // Sibling drag/double-tap background so mini-player buttons fire in 0ms!
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => unawaited(bridge.startDrag()),
                  onDoubleTap: widget.onExpand,
                ),
              ),
              Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 10, 12),
                  child: Row(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: haloColor.withValues(alpha: dark ? 0.42 : 0.22),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: MeluneArtwork(
                          url: app.activeDisplayCoverUrl,
                          size: 56,
                          radius: 12,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song?.title ?? '弥音 · MELUNE',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            ValueListenableBuilder<String>(
                              valueListenable: app.liveLyricNotifier,
                              builder: (_, lyric, _) => AnimatedSwitcher(
                                duration: PcPrismMotion.route,
                                child: Align(
                                  key: ValueKey(
                                    lyric.isNotEmpty
                                        ? lyric
                                        : (song?.artist ?? ''),
                                  ),
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    lyric.isNotEmpty
                                        ? lyric
                                        : (song?.artist ?? '等待播放'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: lyric.isNotEmpty
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: lyric.isNotEmpty
                                          ? accent
                                          : ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      AnimatedOpacity(
                        opacity: _hovered ? 1.0 : 0.86,
                        duration: PcPrismMotion.micro,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ValueListenableBuilder<bool>(
                              valueListenable: bridge.taskbarLyricsVisible,
                              builder: (_, tbOn, _) => AppleGlassCircleButton(
                                icon: CupertinoIcons.text_quote,
                                size: 26,
                                iconSize: 11.5,
                                active: tbOn,
                                onTap: () => unawaited(
                                  bridge.setTaskbarLyrics(
                                    visible: !tbOn,
                                    line: app.liveLyricNotifier.value.isNotEmpty
                                        ? app.liveLyricNotifier.value
                                        : (song?.title ?? '弥音 · MELUNE'),
                                    subLine: song?.artist ?? '',
                                    isPlaying: app.isPlaying,
                                    accentArgb: accent.toARGB32(),
                                    persistPrefs: true,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.backward_fill,
                              size: 27,
                              iconSize: 12,
                              onTap: app.previousTrack,
                            ),
                            const SizedBox(width: 4),
                            AppleGlassCircleButton(
                              icon: app.isPlaying
                                  ? CupertinoIcons.pause_fill
                                  : CupertinoIcons.play_fill,
                              size: 33,
                              iconSize: 14.5,
                              active: true,
                              onTap: app.togglePlay,
                            ),
                            const SizedBox(width: 4),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.forward_fill,
                              size: 27,
                              iconSize: 12,
                              onTap: app.nextTrack,
                            ),
                            const SizedBox(width: 4),
                            AppleGlassCircleButton(
                              key: const ValueKey('pc_mini_expand_btn'),
                              icon: CupertinoIcons
                                  .arrow_up_left_arrow_down_right,
                              size: 26,
                              iconSize: 11.5,
                              onTap: widget.onExpand,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 2.5,
                  child: ValueListenableBuilder<int>(
                    valueListenable: app.positionMsNotifier,
                    builder: (_, posMs, _) {
                      final ratio =
                          durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;
                      return FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: ratio,
                        child: ColoredBox(color: accent),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
    );
  }
}
