import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/browse_page.dart';
import 'package:melune_v3/ui/pages/home_page.dart';
import 'package:melune_v3/ui/pages/library_page.dart';
import 'package:melune_v3/ui/pages/search_page.dart';
import 'package:melune_v3/ui/sheets/listen_together_sheet.dart';
import 'package:melune_v3/ui/sheets/melune_connect_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Flagship iOS 27 Native GLSL `GooSurface` Water-Droplet Fusion Shell:
/// - Unified `GooSurface` + dual `GooPane` metaball field renders real optical water-droplet
///   collision & elastic split between `[ 主页 | 发现 | 资料库 ]` and `(🔍)`!
/// - Tapping `(🔍)` triggers a two-droplet collision → liquid-bridge neck → elastic split &
///   dock retreat animation, while the pinned Top Liquid Glass Search Capsule expands cleanly
///   with a rock-solid keyed `TextField` (ZERO IME auto-dismiss when keyboard rises!).
class MeluneShell extends StatefulWidget {
  const MeluneShell({super.key});

  @override
  State<MeluneShell> createState() => _MeluneShellState();
}

class _MeluneShellState extends State<MeluneShell>
    with SingleTickerProviderStateMixin {
  // 0=主页, 1=发现, 2=资料库, 3=搜索
  int _tabIndex = 0;
  int _lastMainTab = 0;
  double? _dragTabPos;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ValueNotifier<int> _searchSubmitNonce = ValueNotifier<int>(0);
  final ValueNotifier<int> _searchBackNonce = ValueNotifier<int>(0);
  bool _searchHasSubmitted = false;
  bool _pendingFocusSearch = false;
  DateTime? _lastBackPressedAt;

  late final AnimationController _morphCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  );
  late final Animation<double> _morphCurve = CurvedAnimation(
    parent: _morphCtrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );

  static const _mainTabs = <({String key, String label, Glyph glyph, IconData icon})>[
    (key: 'nav.home', label: '主页', glyph: AppleDockGlyphs.home, icon: CupertinoIcons.house_fill),
    (key: 'nav.discover', label: '发现', glyph: AppleDockGlyphs.discover, icon: CupertinoIcons.compass_fill),
    (key: 'nav.library', label: '资料库', glyph: AppleDockGlyphs.library, icon: CupertinoIcons.music_albums_fill),
  ];

  bool _hostWired = false;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchTextTick);
    _morphCtrl.addListener(_onMorphTick);
  }

  void _onMorphTick() {
    if (_pendingFocusSearch && _tabIndex == 3 && _morphCtrl.value >= 0.65) {
      _pendingFocusSearch = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _tabIndex != 3) return;
        _searchFocusNode.requestFocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hostWired) {
      _hostWired = true;
      final app = MeluneAppScope.of(context);
      unawaited(MeluneConnectService.instance.bindApp(app));
      app.pluginHub.getConnectStatus = MeluneConnectService.instance.toBridgeStatus;
      app.pluginHub.onOpenHostWorkbenchRequested = (target, _) {
        if (!mounted) return;
        final t = target.toLowerCase();
        if (t.contains('connect') || t.contains('relay')) {
          showMeluneConnectSheet(context);
        } else if (t.contains('listen') || t.contains('together') || t.contains('room')) {
          showListenTogetherSheet(context);
        }
      };
      app.pluginHub.onConnectAction = (action, _) async {
        final svc = MeluneConnectService.instance;
        if (action == 'activate') {
          await svc.startHost(app);
          return svc.toBridgeStatus();
        }
        if (action == 'deactivate') {
          await svc.stopHost(app);
          return svc.toBridgeStatus();
        }
        if (action == 'scanQrCode') {
          final scan = await MeluneNativeSystem.instance.scanQrCode();
          if (!scan.cancelled && scan.content.isNotEmpty) {
            final r = await svc.pairFromQrUrl(scan.content);
            app.showToast(r.message);
            return {'ok': r.ok, 'message': r.message};
          }
          return {'ok': false, 'cancelled': true};
        }
        return svc.toBridgeStatus();
      };
    }
  }

  void _onSearchTextTick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchTextTick);
    _morphCtrl.removeListener(_onMorphTick);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _searchSubmitNonce.dispose();
    _searchBackNonce.dispose();
    _morphCtrl.dispose();
    super.dispose();
  }

  void _selectTab(int idx, {bool focusSearch = false}) {
    if (_tabIndex == idx) {
      if (idx == 3 && focusSearch) {
        _searchFocusNode.requestFocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      }
      return;
    }
    MeluneNativeSystem.instance.haptic('selection');
    final enteringSearch = idx == 3;
    setState(() {
      _tabIndex = idx;
      if (idx < 3) _lastMainTab = idx;
    });
    if (enteringSearch) {
      _pendingFocusSearch = focusSearch;
      _morphCtrl.forward();
      _onMorphTick();
    } else {
      _pendingFocusSearch = false;
      _searchFocusNode.unfocus();
      _morphCtrl.reverse();
    }
  }

  void _exitSearch() {
    _selectTab(_lastMainTab);
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    final kbInset = MediaQuery.viewInsetsOf(context).bottom;
    final hasSong = app.currentSong != null;
    final isSearchActive = _tabIndex == 3;

    final baseDockBottom = math.max(12.0, bottomSafe + 6);
    const dockHeight = 62.0;
    final showMiniPlayer = hasSong && !isSearchActive && kbInset <= 40;
    final contentBottomInset =
        isSearchActive ? math.max(24.0, bottomSafe + 16) : baseDockBottom + dockHeight + (hasSong ? 78.0 : 22.0);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (isSearchActive) {
          if (_searchHasSubmitted) {
            _searchBackNonce.value++;
          } else {
            _exitSearch();
          }
          return;
        }
        if (_tabIndex != 0) {
          _selectTab(0);
          return;
        }
        // Double-back moves task to background WITHOUT destroying MainActivity/FlutterEngine
        // so MiniPlayer NEVER vanishes and reopen NEVER flashes splash screen (Fixes #138)!
        final now = DateTime.now();
        if (_lastBackPressedAt != null &&
            now.difference(_lastBackPressedAt!) < const Duration(milliseconds: 2200)) {
          _lastBackPressedAt = null;
          unawaited(app.persistPlaybackSessionNow());
          unawaited(MeluneNativeSystem.instance.moveTaskToBack());
        } else {
          _lastBackPressedAt = now;
          app.showToast(
            app.isPlaying ? '再按一次返回桌面（后台继续播放）' : '再按一次返回桌面',
          );
        }
      },
      child: Surface(
        color: ApplePalette.canvas(context),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Subtle top radial wash ONLY when Dynamic Album mode is active
            if (app.dynamicAlbumSeed && app.colorStyle != ColorStyle.monochrome)
              Positioned(
                key: const ValueKey('melune_ambient_wash'),
                left: 0,
                right: 0,
                top: 0,
                height: 260,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-0.35, -0.95),
                        radius: 1.3,
                        colors: [
                          app.activeSeedColorFor(context.colorScheme.brightness).withValues(
                            alpha: dark ? 0.22 : 0.11,
                          ),
                          ApplePalette.canvas(context).withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // 0ms Instant 3+1 Tab Stack — wrapped in AppleInlineGlassScope + per-tab TickerMode
            // so scrolling pages run at locked 120Hz (0 GLSL backdrop thrash) while Floating Dock/MiniPlayer stay Tier-1 Glass!
            Positioned.fill(
              key: const ValueKey('melune_tab_stack'),
              child: AppleInlineGlassScope(
                inline: true,
                child: IndexedStack(
                  index: _tabIndex,
                  children: [
                    TickerMode(
                      enabled: _tabIndex == 0,
                      child: RepaintBoundary(
                        child: HomePage(
                          bottomInset: contentBottomInset,
                          onJumpToBrowse: () => _selectTab(1),
                        ),
                      ),
                    ),
                    TickerMode(
                      enabled: _tabIndex == 1,
                      child: RepaintBoundary(
                        child: BrowsePage(bottomInset: contentBottomInset),
                      ),
                    ),
                    TickerMode(
                      enabled: _tabIndex == 2,
                      child: RepaintBoundary(
                        child: LibraryPage(bottomInset: contentBottomInset),
                      ),
                    ),
                    TickerMode(
                      enabled: _tabIndex == 3,
                      child: RepaintBoundary(
                        child: SearchPage(
                          bottomInset: contentBottomInset,
                          externalController: _searchController,
                          externalFocusNode: _searchFocusNode,
                          submitNonce: _searchSubmitNonce,
                          backRequestNonce: _searchBackNonce,
                          onSubmittedChanged: (sub) {
                            if (_searchHasSubmitted != sub) {
                              _searchHasSubmitted = sub;
                            }
                          },
                          embeddedBottomBar: false,
                          onBack: _exitSearch,
                          expandProgress: _morphCurve,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Soft bottom feathered scrim (hidden in Search so results use full height)
            if (!isSearchActive)
              Positioned(
                key: const ValueKey('melune_bottom_scrim'),
                left: 0,
                right: 0,
                bottom: 0,
                height: baseDockBottom + dockHeight + (hasSong ? 56 : 20),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          ApplePalette.canvas(context).withValues(alpha: 0.0),
                          ApplePalette.canvas(context).withValues(alpha: 0.68),
                          ApplePalette.canvas(context).withValues(alpha: 0.92),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Floating 54px GLSL Liquid Glass MiniPlayer Capsule (Explicit ValueKey!)
            if (showMiniPlayer)
              Positioned(
                key: const ValueKey('melune_mini_player'),
                left: 16,
                right: 16,
                bottom: baseDockBottom + dockHeight + 10,
                child: MeluneMiniPlayerCard(),
              ),

            // iOS 27 Native GLSL `GooSurface` Water-Droplet Collision & Split Dock (Explicit ValueKey!)
            Positioned(
              key: const ValueKey('melune_goo_dock'),
              left: 16,
              right: 16,
              bottom: baseDockBottom,
              child: KeyedSubtree(
                key: const ValueKey('melune_goo_dock_inner'),
                child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final totalW = constraints.maxWidth;
                      return AnimatedBuilder(
                        animation: _morphCtrl,
                        builder: (context, _) {
                          final rawT = _morphCtrl.value.clamp(0.0, 1.0);
                          // Once fully split & exited into Search mode, stop painting off-screen dock!
                          if (rawT >= 0.999) {
                            return const SizedBox.shrink();
                          }

                          final glassStyle = app.glassPreset == GlassPreset.off
                              ? null
                              : AppleGlass.dockOf(context);
                          final fallbackSurfaceColor = dark
                              ? const Color(0xEB1C1D24)
                              : const Color(0xF5FFFFFF);

                          // IDLE STATE (rawT == 0): REAL prism_ui `FloatingNavigationBar` + floating Search Orb!
                          if (rawT <= 0.001) {
                            return SizedBox(
                              height: dockHeight,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: FloatingNavigationBar(
                                      destinations: [
                                        for (final tab in _mainTabs)
                                          NavigationDockDestination(
                                            glyph: tab.glyph,
                                            label: context.tr(tab.key, tab.label),
                                          ),
                                      ],
                                      selectedIndex: _lastMainTab,
                                      onSelected: (i) => _selectTab(i),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  AppleSpringTap(
                                    onTap: () => _selectTab(3, focusSearch: true),
                                    pressedScale: 0.88,
                                    child: Container(
                                      width: 58,
                                      height: 58,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: dark
                                                ? const Color(0x4D000000)
                                                : const Color(0x1E0B1026),
                                            blurRadius: 18,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: LiquidGlass(
                                        style: AppleGlass.dockOf(context),
                                        borderRadius: BorderRadius.circular(999),
                                        child: Center(
                                          child: Icon(
                                            CupertinoIcons.search,
                                            size: 23,
                                            color: ApplePalette.label(context)
                                                .withValues(alpha: 0.92),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }

                          // TWO-DROPLET COLLISION -> LIQUID NECK -> ELASTIC SPLIT RETREAT!
                          // Phase 1 (0.00 -> 0.42): Two droplets surge together to 1.5dp neck (metaball kiss!)
                          // Phase 2 (0.42 -> 1.00): Elastic rebound split (gap widens to 28dp) + gentle exit!
                          const orbSize = 58.0;
                          final double gap;
                          final double slideDownY;
                          final double dockOpacity;
                          final double kissSquash;
                          if (rawT < 0.42) {
                            final p = Curves.easeInOutCubic.transform(rawT / 0.42);
                            gap = 10.0 - 8.5 * p; // 10 -> 1.5dp liquid fusion kiss!
                            slideDownY = 0.0;
                            dockOpacity = 1.0;
                            kissSquash = math.sin(p * math.pi) * 0.045;
                          } else {
                            final p = Curves.easeOutCubic.transform((rawT - 0.42) / 0.58);
                            gap = 1.5 + 26.5 * p; // 1.5 -> 28dp elastic droplet split!
                            slideDownY = p * (dockHeight + baseDockBottom + 24);
                            dockOpacity = (1.0 - p * 1.15).clamp(0.0, 1.0);
                            kissSquash = 0.0;
                          }
                          final leftW = math.max(120.0, totalW - orbSize - gap);

                          return IgnorePointer(
                            ignoring: rawT > 0.35,
                            child: Opacity(
                              opacity: dockOpacity,
                              child: Transform.translate(
                                offset: Offset(0, slideDownY),
                                child: Transform.scale(
                                  scaleX: 1.0 - kissSquash,
                                  scaleY: 1.0 + kissSquash * 1.2,
                                  child: SizedBox(
                                    height: dockHeight,
                                    child: GooSurface(
                                      glass: glassStyle,
                                      color: fallbackSurfaceColor,
                                      shadows: [
                                        BoxShadow(
                                          color: dark
                                              ? const Color(0x52000000)
                                              : const Color(0x1F0B1026),
                                          blurRadius: 22,
                                          offset: const Offset(0, 8),
                                        ),
                                      ],
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          SizedBox(
                                            width: leftW,
                                            height: dockHeight,
                                            child: GooPane(
                                              child: _buildSlidingTabsContent(
                                                context,
                                                width: leftW,
                                                height: dockHeight,
                                                accent: accent,
                                                dark: dark,
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: gap),
                                          SizedBox(
                                            width: orbSize,
                                            height: dockHeight,
                                            child: GooPane(
                                              child: Center(
                                                child: Icon(
                                                  CupertinoIcons.search,
                                                  size: 23,
                                                  color: accent,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }

  Widget _buildSlidingTabsContent(
    BuildContext context, {
    required double width,
    required double height,
    required Color accent,
    required bool dark,
  }) {
    const pad = 4.0;
    final innerW = math.max(1.0, width - pad * 2);
    final cellW = innerW / _mainTabs.length;
    final activePos = (_dragTabPos ?? _lastMainTab.toDouble()).clamp(0.0, 2.0);
    final activeIdx = activePos.round().clamp(0, 2);

    void updateFromDx(double dx) {
      final pos = ((dx - pad) / cellW - 0.5).clamp(0.0, 2.0);
      final rounded = pos.round().clamp(0, 2);
      if (rounded != _lastMainTab) {
        MeluneNativeSystem.instance.haptic('selection');
        setState(() {
          _lastMainTab = rounded;
          _tabIndex = rounded;
          _dragTabPos = pos;
        });
      } else {
        setState(() => _dragTabPos = pos);
      }
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (d) => updateFromDx(d.localPosition.dx),
      onHorizontalDragUpdate: (d) => updateFromDx(d.localPosition.dx),
      onHorizontalDragEnd: (_) => setState(() => _dragTabPos = null),
      onHorizontalDragCancel: () => setState(() => _dragTabPos = null),
      child: Padding(
        padding: const EdgeInsets.all(pad),
        child: Stack(
          children: [
            // Smooth spring-gliding jelly droplet active lens
            AnimatedPositioned(
              duration: _dragTabPos != null
                  ? Duration.zero
                  : const Duration(milliseconds: 280),
              curve: Curves.easeOutBack,
              left: activePos * cellW,
              top: 0,
              bottom: 0,
              width: cellW,
              child: AnimatedScale(
                scale: _dragTabPos != null ? 1.05 : 1.0,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: dark
                        ? const Color(0x28FFFFFF)
                        : accent.withValues(alpha: 0.13),
                    border: Border.all(
                      color: dark
                          ? const Color(0x28FFFFFF)
                          : accent.withValues(alpha: 0.22),
                      width: 0.7,
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < _mainTabs.length; i++)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _selectTab(i),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          GlyphIcon(
                            _mainTabs[i].glyph,
                            size: 24,
                            color: activeIdx == i
                                ? accent
                                : ApplePalette.label(context).withValues(alpha: 0.76),
                          ),
                          const SizedBox(height: 1.5),
                          Text(
                            context.tr(_mainTabs[i].key, _mainTabs[i].label),
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: activeIdx == i ? FontWeight.w800 : FontWeight.w600,
                              color: activeIdx == i
                                  ? accent
                                  : ApplePalette.label(context).withValues(alpha: 0.74),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
