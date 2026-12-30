import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_context_menu.dart';
import 'package:melune_v3/ui/pc/pc_immersive_stage.dart';
import 'package:melune_v3/ui/pc/pc_player_dock.dart';
import 'package:melune_v3/ui/pc/pc_popovers.dart';
import 'package:melune_v3/ui/pc/pc_right_inspector.dart';
import 'package:melune_v3/ui/pc/pc_sidebar.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/pc/pc_titlebar.dart';
import 'package:melune_v3/ui/pc/pc_views.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Pure Native Flutter PC Desktop Shell (`MelunePcShell`) — 1:1 port of original MELUNE PC
/// (`melune-v280-wt/src/desktop/DesktopShell.vue`):
/// - Completely isolated from Android Tablet / iPad (`MeluneDesktopShell`)!
/// - Outer frame `#07080B` / `#ECEFF6` + 46px frameless draggable `PcTitlebar`
/// - 3-Column 16px Rounded Floating Island Workspace (`PcSidebar` | `PcCenterCanvas + 70px GLSL Dock` | `PcRightInspector`)
/// - Desktop Fullscreen Immersive Stage (`PcImmersiveStage`) + Compact Always-on-Top MiniPlayer (`PcMiniPlayerView`)
/// - Global desktop keyboard shortcuts (`Space`, `Ctrl+Left/Right`, `Left/Right`, `Up/Down`, `M`, `L`, `Ctrl+F`, `F11`, `Alt+Left/Right`, `Esc`)
/// - Live sync with Win32 System Tray & GDI+ Floating Desktop Lyrics (`DesktopWindowBridge`)
class MelunePcShell extends StatefulWidget {
  const MelunePcShell({super.key, this.initialState});

  final PcWorkspaceState? initialState;

  @override
  State<MelunePcShell> createState() => _MelunePcShellState();
}

class _MelunePcShellState extends State<MelunePcShell> {
  late final PcWorkspaceState _pc = widget.initialState ?? PcWorkspaceState();
  late final bool _ownsState = widget.initialState == null;

  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final FocusNode _keyboardFocus = FocusNode();
  List<String> _searchSuggestions = const [];
  bool _createPlaylistDialogOpen = false;
  final TextEditingController _newPlaylistCtrl = TextEditingController();

  bool _wired = false;
  MeluneAppState? _boundApp;
  String _lastTraySig = '';
  String _lastDesktopLyricLine = '';

  @override
  void initState() {
    super.initState();
    _pc.addListener(_onPcChanged);
    final bridge = DesktopWindowBridge.instance;
    unawaited(bridge.initialize());
    bridge.onTrayAction = _handleTrayAction;
  }

  void _onPcChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_wired) {
      _wired = true;
      final app = MeluneAppScope.of(context);
      _boundApp = app;
      unawaited(MeluneConnectService.instance.bindApp(app, autoResume: true));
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
    _pc.removeListener(_onPcChanged);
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
    if (ctrl && key == LogicalKeyboardKey.keyF) {
      _searchFocus.requestFocus();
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

    // Do not hijack typing keys when focused on an EditableText!
    final focused = FocusManager.instance.primaryFocus;
    if (_searchFocus.hasFocus ||
        (focused != null && focused != _keyboardFocus && focused.context?.widget is EditableText)) {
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
      app.seekTo((app.interpolatedPositionMs - 5000).clamp(0, app.effectiveDurationMs));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      app.seekTo((app.interpolatedPositionMs + 5000).clamp(0, app.effectiveDurationMs));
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
    final outerBg = dark ? const Color(0xFF07080B) : const Color(0xFFECEFF6);

    return ValueListenableBuilder<bool>(
      valueListenable: bridge.isMiniMode,
      builder: (context, isMini, _) {
        if (isMini) {
          return _PcMiniPlayerView(
            onExpand: () => unawaited(bridge.setMiniMode(false)),
          );
        }

        return Focus(
          focusNode: _keyboardFocus,
          autofocus: true,
          onKeyEvent: _handleKeyEvent,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _pc.syncViewportWidth(constraints.maxWidth);

              return Surface(
                color: outerBg,
                child: Stack(
                  key: const ValueKey('melune_pc_shell'),
                  fit: StackFit.expand,
                  children: [
                    // Top ambient album glow across outer frame
                    if (app.dynamicAlbumSeed && app.colorStyle != ColorStyle.monochrome)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: 220,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(0.0, -1.0),
                                radius: 1.4,
                                colors: [
                                  accent.withValues(alpha: dark ? 0.16 : 0.09),
                                  outerBg.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Main Titlebar + 3-Column 16px Rounded Floating Island Workspace
                    Column(
                      children: [
                        PcTitlebar(
                          pc: _pc,
                          searchController: _searchCtrl,
                          searchFocusNode: _searchFocus,
                          onSuggestionsChanged: (list) {
                            if (mounted) setState(() => _searchSuggestions = list);
                          },
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                            child: Row(
                              children: [
                                // Column 1: Left Floating Sidebar Island
                                PcSidebar(
                                  pc: _pc,
                                  onCreatePlaylistRequested: () {
                                    _newPlaylistCtrl.clear();
                                    setState(() => _createPlaylistDialogOpen = true);
                                  },
                                ),
                                const SizedBox(width: 10),

                                // Column 2: Center Rounded Canvas Island + Centered 70px GLSL Dock
                                Expanded(
                                  child: Container(
                                    key: const ValueKey('pc_center_canvas'),
                                    decoration: BoxDecoration(
                                      color: dark
                                          ? const Color(0xFF101218)
                                          : const Color(0xFFFFFFFF),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: dark
                                            ? const Color(0x18FFFFFF)
                                            : const Color(0x140B0D14),
                                        width: 0.8,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        AppleInlineGlassScope(
                                          inline: true,
                                          child: PcCenterCanvasBody(pc: _pc),
                                        ),
                                        PcPlayerDock(pc: _pc),
                                      ],
                                    ),
                                  ),
                                ),

                                // Column 3: Right 4-Tab Persistent Inspector Floating Island
                                if (_pc.inspectorOpen) ...[
                                  const SizedBox(width: 10),
                                  PcRightInspector(pc: _pc),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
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

                    // Fullscreen Immersive Cinema Stage Overlay
                    if (_pc.immersiveOpen)
                      ValueListenableBuilder<bool>(
                        valueListenable: bridge.isFullscreen,
                        builder: (_, isFs, _) => PcImmersiveStage(
                          pc: _pc,
                          isFullscreen: isFs,
                          onClose: () => _pc.setImmersiveOpen(false),
                          onToggleFullscreen: () => unawaited(bridge.toggleFullscreen()),
                        ),
                      ),

                    // Global Right-Click Liquid Glass Context Menu
                    if (_pc.contextMenu != null)
                      PcContextMenuOverlay(
                        request: _pc.contextMenu!,
                        onDismiss: _pc.closeOverlays,
                      ),

                    // Compact Glass Create-Playlist Modal
                    if (_createPlaylistDialogOpen)
                      _buildCreatePlaylistModal(context, app, dark, accent),
                  ],
                ),
              );
            },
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
            width: 340,
            child: LiquidGlass(
              style: AppleGlass.dockOf(context),
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: dark ? const Color(0xF0151822) : const Color(0xF6FFFFFF),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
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
                          onTap: () => setState(() => _createPlaylistDialogOpen = false),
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
        ),
      ],
    );
  }
}

/// Compact Always-on-Top MiniPlayer Window View (`360×104`).
class _PcMiniPlayerView extends StatelessWidget {
  const _PcMiniPlayerView({required this.onExpand});
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final bridge = DesktopWindowBridge.instance;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final song = app.currentSong;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => unawaited(bridge.startDrag()),
      onDoubleTap: onExpand,
      child: Surface(
        color: dark ? const Color(0xFF0E1016) : const Color(0xFFF6F8FC),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              MeluneArtwork(url: app.activeDisplayCoverUrl, size: 54, radius: 11),
              const SizedBox(width: 10),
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
                      builder: (_, lyric, _) => Text(
                        lyric.isNotEmpty ? lyric : (song?.artist ?? '等待播放'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: lyric.isNotEmpty
                              ? accent
                              : ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.backward_fill,
                size: 30,
                iconSize: 13,
                onTap: app.previousTrack,
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: app.isPlaying ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
                size: 34,
                iconSize: 15,
                active: true,
                onTap: app.togglePlay,
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.forward_fill,
                size: 30,
                iconSize: 13,
                onTap: app.nextTrack,
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.arrow_up_left_arrow_down_right,
                size: 30,
                iconSize: 13,
                onTap: onExpand,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
