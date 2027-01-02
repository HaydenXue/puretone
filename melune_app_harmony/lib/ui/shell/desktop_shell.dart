import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/pages/browse_page.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/pages/discover_subpages.dart';
import 'package:melune_v3/ui/pages/home_page.dart';
import 'package:melune_v3/ui/pages/library_page.dart';
import 'package:melune_v3/ui/pages/search_page.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/listen_together_sheet.dart';
import 'package:melune_v3/ui/sheets/melune_connect_sheet.dart';
import 'package:melune_v3/ui/sheets/output_device_hub_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Flagship Apple Music macOS Sequoia / Windows 11 / iPadOS 27 Liquid Glass Desktop Shell:
/// - Left Floating Translucent Glass Sidebar (`主页 / 发现 / 漫游电台 / 资料库 / 搜索` + Quick Playlists + Connect/Settings)
/// - Dynamic Cover-Tinted Ambient Top Wash (harmonious color sync across the whole window!)
/// - Collapsible Right Sliding Panel (`120Hz 逐字歌词` / `待播队列`)
/// - Centered Floating Liquid Glass Transport Dock (Artwork + Prev/Play/Next + Live Scrubber + Volume + Stage)
/// - Native Desktop Keyboard Shortcuts (`Space`, `Ctrl+Left/Right`, `Ctrl+F`)
class MeluneDesktopShell extends StatefulWidget {
  const MeluneDesktopShell({super.key});

  @override
  State<MeluneDesktopShell> createState() => _MeluneDesktopShellState();
}

class _MeluneDesktopShellState extends State<MeluneDesktopShell> {
  // 0=主页, 1=发现, 2=资料库, 3=搜索, 4=漫游电台
  int _tabIndex = 0;
  final ValueNotifier<int> _tabIndexNotifier = ValueNotifier<int>(0);
  final GlobalKey<NavigatorState> _contentNavKey = GlobalKey<NavigatorState>();
  // 0=closed, 1=lyrics, 2=queue
  int _rightPanelMode = 0;
  bool _sidebarCollapsed = false;
  double _volume = 0.85;
  double _preMuteVolume = 0.85;
  bool _scrubbing = false;
  double _scrubRatio = 0;
  bool _hostWired = false;

  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ValueNotifier<int> _searchSubmitNonce = ValueNotifier<int>(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hostWired) {
      _hostWired = true;
      final app = MeluneAppScope.of(context);
      _volume = app.desktopVolume;
      _preMuteVolume = _volume > 0.05 ? _volume : 0.85;
      unawaited(MeluneNativePlayer.instance.setVolume(_volume));
      unawaited(MeluneConnectService.instance.bindApp(app, autoResume: true));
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
    }
  }

  @override
  void dispose() {
    _tabIndexNotifier.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _searchSubmitNonce.dispose();
    super.dispose();
  }

  void _selectTab(int idx, {bool focusSearch = false}) {
    MeluneNativeSystem.instance.haptic('selection');
    _contentNavKey.currentState?.popUntil((r) => r.isFirst);
    _tabIndexNotifier.value = idx;
    setState(() => _tabIndex = idx);
    if (idx == 3 && focusSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  void _pushInContentPane(Widget page) {
    MeluneNativeSystem.instance.haptic('selection');
    final nav = _contentNavKey.currentState;
    if (nav == null) return;
    nav.popUntil((r) => r.isFirst);
    nav.push<void>(appleSlideRoute(page));
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final fullSidebarW = (size.width * 0.21).clamp(212.0, 256.0);
    final sidebarW = _sidebarCollapsed ? 68.0 : fullSidebarW;
    final showRightPanel = _rightPanelMode != 0 && size.width >= 960;
    const dockInset = 104.0;

    void adjustVolume(double delta) {
      final next = (_volume + delta).clamp(0.0, 1.0);
      setState(() => _volume = next);
      if (next > 0.01) _preMuteVolume = next;
      app.setDesktopVolume(next);
      MeluneNativePlayer.instance.setVolume(next);
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (!_searchFocus.hasFocus && app.currentSong != null) {
            app.togglePlay();
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyM): () {
          if (_searchFocus.hasFocus) return;
          if (_volume > 0.01) {
            _preMuteVolume = _volume;
            setState(() => _volume = 0.0);
            app.setDesktopVolume(0.0);
            MeluneNativePlayer.instance.setVolume(0.0);
            app.showToast('已静音');
          } else {
            final restore = _preMuteVolume.clamp(0.15, 1.0);
            setState(() => _volume = restore);
            app.setDesktopVolume(restore);
            MeluneNativePlayer.instance.setVolume(restore);
            app.showToast('已恢复音量');
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyL): () {
          if (!_searchFocus.hasFocus && app.currentSong != null) {
            app.toggleFavorite(app.currentSong!);
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowUp): () {
          if (!_searchFocus.hasFocus) adjustVolume(0.05);
        },
        const SingleActivator(LogicalKeyboardKey.arrowDown): () {
          if (!_searchFocus.hasFocus) adjustVolume(-0.05);
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          if (!_searchFocus.hasFocus && app.effectiveDurationMs > 0) {
            app.seekTo((app.interpolatedPositionMs + 5000).clamp(0, app.effectiveDurationMs));
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          if (!_searchFocus.hasFocus && app.effectiveDurationMs > 0) {
            app.seekTo((app.interpolatedPositionMs - 5000).clamp(0, app.effectiveDurationMs));
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
            app.nextTrack,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
            app.previousTrack,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _selectTab(3, focusSearch: true),
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          final nav = _contentNavKey.currentState;
          if (nav != null && nav.canPop()) {
            nav.pop();
            return;
          }
          if (_rightPanelMode != 0) {
            setState(() => _rightPanelMode = 0);
            return;
          }
          SystemNavigator.pop();
        },
        child: Focus(
          autofocus: true,
          child: Surface(
            color: ApplePalette.canvas(context),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Dynamic Cover-Harmonized Ambient Wash spanning Sidebar & Center Stage
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 360,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(-0.25, -0.95),
                          radius: 1.45,
                          colors: [
                            app
                                .activeSeedColorFor(context.colorScheme.brightness)
                                .withValues(alpha: dark ? 0.24 : 0.13),
                            ApplePalette.canvas(context).withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Main 3-Column Adaptive Body (Frosted Sidebar | Nested iPadOS Navigator | Optional Frosted Drawer)
                Padding(
                  padding: EdgeInsets.only(top: safe.top),
                  child: Row(
                    children: [
                      // 1. Collapsible Apple iPadOS Translucent Frosted Sidebar (0 full-screen GLSL captures!)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          math.max(12.0, safe.left + 8),
                          12,
                          8,
                          safe.bottom + 12,
                        ),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          width: sidebarW,
                          child: AppleFrostedPanel(
                            radius: 24,
                            child: _sidebarCollapsed
                                ? _buildCollapsedRail(context, app, accent)
                                : _buildSidebar(context, app, accent, dark),
                          ),
                        ),
                      ),

                      // 2. Center Primary Content Area with Native iPadOS Nested Navigator
                      // (Sidebar & Centered Floating Capsule Dock stay rock-solid 0-redraw during push/pop!)
                      Expanded(
                        child: ClipRect(
                          child: MediaQuery.removePadding(
                            context: context,
                            removeTop: true,
                            child: MeluneDesktopContentScope(
                              inside: true,
                              child: AppleInlineGlassScope(
                                inline: true,
                                child: Navigator(
                                key: _contentNavKey,
                                onGenerateRoute: (_) => PageRouteBuilder<void>(
                                  transitionDuration: Duration.zero,
                                  pageBuilder: (ctx, _, _) => ValueListenableBuilder<int>(
                                    valueListenable: _tabIndexNotifier,
                                    builder: (_, activeTab, _) => IndexedStack(
                                      index: activeTab,
                                      children: [
                                        TickerMode(
                                          enabled: activeTab == 0,
                                          child: RepaintBoundary(
                                            child: HomePage(
                                              bottomInset: dockInset + safe.bottom,
                                              onJumpToBrowse: () => _selectTab(1),
                                              hideHeaderAvatar: true,
                                            ),
                                          ),
                                        ),
                                        TickerMode(
                                          enabled: activeTab == 1,
                                          child: RepaintBoundary(
                                            child: BrowsePage(
                                              bottomInset: dockInset + safe.bottom,
                                              hideHeaderAvatar: true,
                                            ),
                                          ),
                                        ),
                                        TickerMode(
                                          enabled: activeTab == 2,
                                          child: RepaintBoundary(
                                            child: LibraryPage(
                                              bottomInset: dockInset + safe.bottom,
                                              hideHeaderAvatar: true,
                                            ),
                                          ),
                                        ),
                                        TickerMode(
                                          enabled: activeTab == 3,
                                          child: RepaintBoundary(
                                            child: SearchPage(
                                              bottomInset: dockInset + safe.bottom,
                                              externalController: _searchCtrl,
                                              externalFocusNode: _searchFocus,
                                              submitNonce: _searchSubmitNonce,
                                              embeddedBottomBar: false,
                                            ),
                                          ),
                                        ),
                                        TickerMode(
                                          enabled: activeTab == 4,
                                          child: RepaintBoundary(
                                            child: PersonalFmCenterPage(
                                              embedded: true,
                                              bottomInset: dockInset + safe.bottom,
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
                        ),
                      ),
                    ),

                      // 3. Optional Collapsible Right Lyrics / Queue Frosted Drawer (0 full-screen GLSL captures!)
                      if (showRightPanel)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            6,
                            12,
                            math.max(12.0, safe.right + 8),
                            safe.bottom + 104,
                          ),
                          child: SizedBox(
                            width: 316,
                            child: AppleFrostedPanel(
                              radius: 24,
                              child: _buildRightPanel(context, app, dark),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                // Centered Floating TRUE GLSL Liquid Glass Capsule Transport Dock (ONLY Tier-1 glass on Tablet!)
                Positioned(
                  left: sidebarW + math.max(24.0, safe.left + 16),
                  right: math.max(18.0, safe.right + 14),
                  bottom: math.max(14.0, safe.bottom + 10),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: RepaintBoundary(
                        child: _buildFloatingTransportDock(context, app, accent, dark),
                      ),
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

  Widget _buildSidebar(
    BuildContext context,
    MeluneAppState app,
    Color accent,
    bool dark,
  ) {
    final userPlaylists = app.userPlaylists.where((p) => !p.isFavorite).take(12).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Brand Identity + Avatar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 14, 12),
          child: Row(
            children: [
              const MeluneBrandMark(size: 32),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('app.name', '弥音'),
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    Text(
                      'MELUNE',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
              AppleSpringTap(
                onTap: () => setState(() => _sidebarCollapsed = true),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    CupertinoIcons.sidebar_left,
                    size: 17,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              MeluneAvatarOrb(
                size: 34,
                onTap: () => showAccountSettingsSheet(context),
              ),
            ],
          ),
        ),

        // Quick Search Capsule
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: AppleSpringTap(
            onTap: () => _selectTab(3, focusSearch: true),
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: ApplePalette.subtleFill(context),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.search,
                    size: 14.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '搜索歌曲、歌手、专辑…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Scrollable Nav + Playlists
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            physics: const BouncingScrollPhysics(),
            children: [
              _SidebarNavRow(
                icon: CupertinoIcons.house_fill,
                label: context.tr('nav.home', '主页'),
                selected: _tabIndex == 0,
                onTap: () => _selectTab(0),
              ),
              _SidebarNavRow(
                icon: CupertinoIcons.compass_fill,
                label: context.tr('nav.discover', '发现'),
                selected: _tabIndex == 1,
                onTap: () => _selectTab(1),
              ),
              _SidebarNavRow(
                icon: CupertinoIcons.dot_radiowaves_left_right,
                label: context.tr('nav.radio', '漫游电台'),
                selected: _tabIndex == 4,
                onTap: () => _selectTab(4),
              ),
              _SidebarNavRow(
                icon: CupertinoIcons.music_albums_fill,
                label: context.tr('nav.library', '资料库'),
                selected: _tabIndex == 2,
                onTap: () => _selectTab(2),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                child: Text(
                  context.tr('pc.secConnect', '多端互联'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ),
              _SidebarNavRow(
                icon: CupertinoIcons.device_phone_portrait,
                label: context.tr('nav.connect', '弥音接力'),
                selected: false,
                onTap: () => showMeluneConnectSheet(context),
              ),
              if (MeluneEditionConfig.supportsPlugins)
                _SidebarNavRow(
                  icon: CupertinoIcons.cube_box_fill,
                  label: context.tr('nav.plugins', '扩展插件'),
                  selected: false,
                  onTap: () => showAccountSettingsSheet(context, initialTab: 1),
                ),
              _SidebarNavRow(
                icon: CupertinoIcons.gear_alt_fill,
                label: context.tr('nav.settings', '偏好设置'),
                selected: false,
                onTap: () => showAccountSettingsSheet(context, initialTab: 2),
              ),
              if (userPlaylists.isNotEmpty) ...[
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                  child: Text(
                    '我的歌单',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ),
                for (final pl in userPlaylists)
                  _SidebarNavRow(
                    icon: CupertinoIcons.music_note_list,
                    label: pl.name,
                    selected: false,
                    dense: true,
                    onTap: () => _pushInContentPane(PlaylistDetailPage(playlist: pl)),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRightPanel(BuildContext context, MeluneAppState app, bool dark) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: AppleGlassSegmentBar<int>(
                  value: _rightPanelMode,
                  onChanged: (v) => setState(() => _rightPanelMode = v),
                  segments: const [
                    (1, '逐字歌词'),
                    (2, '待播清单'),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.xmark,
                size: 30,
                iconSize: 13,
                onTap: () => setState(() => _rightPanelMode = 0),
              ),
            ],
          ),
        ),
        Expanded(
          child: _rightPanelMode == 1
              ? Container(
                  margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0x660B0D14) : const Color(0xCC12141E),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: KrcLyricsView(
                    onSeekMs: (ms) => app.seekTo(ms),
                    horizontalPadding: 14,
                    bottomPadding: 32,
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
                  physics: const BouncingScrollPhysics(),
                  itemCount: app.queue.length,
                  itemBuilder: (ctx, i) {
                    final item = app.queue[i];
                    final active = i == app.currentIndex;
                    return AppleSpringTap(
                      onTap: () => app.playAtIndex(i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        margin: const EdgeInsets.only(bottom: 3),
                        decoration: BoxDecoration(
                          color: active
                              ? ApplePalette.accent(context).withValues(alpha: 0.14)
                              : null,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Row(
                          children: [
                            MeluneArtwork(url: item.coverUrl, size: 38, radius: 8),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight:
                                          active ? FontWeight.w800 : FontWeight.w600,
                                      color: active
                                          ? ApplePalette.accent(context)
                                          : ApplePalette.label(context),
                                    ),
                                  ),
                                  Text(
                                    item.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFloatingTransportDock(
    BuildContext context,
    MeluneAppState app,
    Color accent,
    bool dark,
  ) {
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;
    final isFav = app.isFavorite(song);

    return Container(
      height: 76,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: dark ? const Color(0x66000000) : const Color(0x220B1026),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: LiquidGlass(
        style: AppleGlass.dockOf(context),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              // Left: Cover + Meta + Favorite
              Expanded(
                flex: 30,
                child: Row(
                  children: [
                    AppleSpringTap(
                      onTap: () {
                        if (song != null) showNowPlayingStageRoute(context);
                      },
                      child: MeluneArtwork(
                        url: app.activeDisplayCoverUrl,
                        size: 48,
                        radius: 11,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (song != null) showNowPlayingStageRoute(context);
                        },
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song?.title ?? context.tr('common.waitingPlay', '弥音 · 等待播放'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const SizedBox(height: 1.5),
                            ValueListenableBuilder<String>(
                              valueListenable: app.liveLyricNotifier,
                              builder: (_, line, _) => Text(
                                (app.miniPlayerShowLyrics && line.isNotEmpty)
                                    ? line
                                    : (song?.artist ?? context.tr('common.tapToPlay', '点击曲目开始高解析聆听')),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (song != null)
                      AppleSpringTap(
                        onTap: () => app.toggleFavorite(song),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            isFav ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                            size: 18,
                            color: isFav
                                ? const Color(0xFFFF375F)
                                : ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Center: Transport Controls + Live Scrubber
              Expanded(
                flex: 41,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AppleSpringTap(
                          onTap: app.cyclePlayMode,
                          child: Padding(
                            padding: const EdgeInsets.all(5),
                            child: Icon(
                              app.playMode == PlayMode.shuffle
                                  ? CupertinoIcons.shuffle
                                  : (app.playMode == PlayMode.repeatOne
                                      ? CupertinoIcons.repeat_1
                                      : CupertinoIcons.repeat),
                              size: 15,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        AppleSpringTap(
                          onTap: app.previousTrack,
                          child: Padding(
                            padding: const EdgeInsets.all(5),
                            child: Icon(
                              CupertinoIcons.backward_fill,
                              size: 19,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        AppleSpringTap(
                          onTap: app.togglePlay,
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: accent,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              app.isPlaying
                                  ? CupertinoIcons.pause_fill
                                  : CupertinoIcons.play_fill,
                              size: 17,
                              color: ApplePalette.accentForeground(accent),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        AppleSpringTap(
                          onTap: app.nextTrack,
                          child: Padding(
                            padding: const EdgeInsets.all(5),
                            child: Icon(
                              CupertinoIcons.forward_fill,
                              size: 19,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    ValueListenableBuilder<int>(
                      valueListenable: app.positionMsNotifier,
                      builder: (_, posMs, _) {
                        final cur = _scrubbing
                            ? (durMs * _scrubRatio).round()
                            : posMs;
                        final ratio =
                            durMs > 0 ? (cur / durMs).clamp(0.0, 1.0) : 0.0;
                        return Row(
                          children: [
                            Text(
                              formatClockMs(cur),
                              style: TextStyle(
                                fontSize: 10,
                                color: ApplePalette.tertiaryLabel(context),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: AppleScrubber(
                                ratio: ratio,
                                onChanged: (v) => setState(() {
                                  _scrubbing = true;
                                  _scrubRatio = v;
                                }),
                                onChangeEnd: (v) {
                                  setState(() => _scrubbing = false);
                                  if (durMs > 0) app.seekTo((durMs * v).round());
                                },
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              formatClockMs(durMs),
                              style: TextStyle(
                                fontSize: 10,
                                color: ApplePalette.tertiaryLabel(context),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),

              // Right: Audio FX, Output Hub, Lyrics/Queue Drawer, Volume & Fullscreen Stage
              Expanded(
                flex: 29,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    AppleSpringTap(
                      onTap: () => showAudioEffectSheet(context),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          CupertinoIcons.slider_horizontal_3,
                          size: 16.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                    AppleSpringTap(
                      onTap: () => showOutputDeviceHubSheet(context),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          CupertinoIcons.dot_radiowaves_left_right,
                          size: 16.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                    AppleSpringTap(
                      onTap: () => setState(() {
                        _rightPanelMode = _rightPanelMode == 1 ? 0 : 1;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          CupertinoIcons.quote_bubble_fill,
                          size: 16.5,
                          color: _rightPanelMode == 1
                              ? accent
                              : ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                    AppleSpringTap(
                      onTap: () => setState(() {
                        _rightPanelMode = _rightPanelMode == 2 ? 0 : 2;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          CupertinoIcons.music_note_list,
                          size: 16.5,
                          color: _rightPanelMode == 2
                              ? accent
                              : ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                    if (MediaQuery.sizeOf(context).width >= 1040) ...[
                      const SizedBox(width: 4),
                      _AppleCompactVolumeBar(
                        value: _volume,
                        onChanged: (v) {
                          setState(() => _volume = v);
                          if (v > 0.01) _preMuteVolume = v;
                          app.setDesktopVolume(v);
                          MeluneNativePlayer.instance.setVolume(v);
                        },
                        onToggleMute: () {
                          if (_volume > 0.01) {
                            _preMuteVolume = _volume;
                            setState(() => _volume = 0.0);
                            app.setDesktopVolume(0.0);
                            MeluneNativePlayer.instance.setVolume(0.0);
                          } else {
                            final restore = _preMuteVolume.clamp(0.15, 1.0);
                            setState(() => _volume = restore);
                            app.setDesktopVolume(restore);
                            MeluneNativePlayer.instance.setVolume(restore);
                          }
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsedRail(
    BuildContext context,
    MeluneAppState app,
    Color accent,
  ) {
    Widget railBtn(IconData icon, bool selected, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: AppleSpringTap(
          onTap: onTap,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: selected ? accent.withValues(alpha: 0.22) : null,
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 20,
              color: selected ? accent : ApplePalette.secondaryLabel(context),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        const SizedBox(height: 14),
        AppleSpringTap(
          onTap: () => setState(() => _sidebarCollapsed = false),
          child: const MeluneBrandMark(size: 32),
        ),
        const SizedBox(height: 10),
        railBtn(CupertinoIcons.sidebar_left, false, () => setState(() => _sidebarCollapsed = false)),
        railBtn(CupertinoIcons.search, _tabIndex == 3, () => _selectTab(3, focusSearch: true)),
        railBtn(CupertinoIcons.house_fill, _tabIndex == 0, () => _selectTab(0)),
        railBtn(CupertinoIcons.compass_fill, _tabIndex == 1, () => _selectTab(1)),
        railBtn(CupertinoIcons.dot_radiowaves_left_right, _tabIndex == 4, () => _selectTab(4)),
        railBtn(CupertinoIcons.music_albums_fill, _tabIndex == 2, () => _selectTab(2)),
        const Spacer(),
        railBtn(CupertinoIcons.device_phone_portrait, false, () => showMeluneConnectSheet(context)),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 14),
          child: MeluneAvatarOrb(
            size: 34,
            onTap: () => showAccountSettingsSheet(context),
          ),
        ),
      ],
    );
  }
}

class _AppleCompactVolumeBar extends StatefulWidget {
  const _AppleCompactVolumeBar({
    required this.value,
    required this.onChanged,
    required this.onToggleMute,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback onToggleMute;

  @override
  State<_AppleCompactVolumeBar> createState() => _AppleCompactVolumeBarState();
}

class _AppleCompactVolumeBarState extends State<_AppleCompactVolumeBar> {
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final v = widget.value.clamp(0.0, 1.0);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppleSpringTap(
          onTap: widget.onToggleMute,
          child: Padding(
            padding: const EdgeInsets.only(right: 5),
            child: Icon(
              v <= 0.01
                  ? CupertinoIcons.speaker_slash_fill
                  : (v < 0.5 ? CupertinoIcons.speaker_1_fill : CupertinoIcons.speaker_2_fill),
              size: 14.5,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
        ),
        SizedBox(
          width: 56,
          height: 24,
          child: LayoutBuilder(
            builder: (_, c) {
              final w = c.maxWidth;
              void updateAt(double dx) {
                if (w <= 0) return;
                widget.onChanged((dx / w).clamp(0.0, 1.0));
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => updateAt(d.localPosition.dx),
                onHorizontalDragStart: (d) {
                  setState(() => _dragging = true);
                  updateAt(d.localPosition.dx);
                },
                onHorizontalDragUpdate: (d) => updateAt(d.localPosition.dx),
                onHorizontalDragEnd: (_) => setState(() => _dragging = false),
                onHorizontalDragCancel: () => setState(() => _dragging = false),
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    height: _dragging ? 7.0 : 4.5,
                    width: w,
                    decoration: BoxDecoration(
                      color: dark ? const Color(0x33FFFFFF) : const Color(0x22000000),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: v,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: dark ? const Color(0xE8FFFFFF) : const Color(0xCC0B0B0F),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SidebarNavRow extends StatelessWidget {
  const _SidebarNavRow({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.dense = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return AppleSpringTap(
      pressedScale: 0.97,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 3),
        padding: EdgeInsets.symmetric(
          horizontal: 11,
          vertical: dense ? 7.5 : 9.5,
        ),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.16) : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: dense ? 15 : 17.5,
              color: selected ? accent : ApplePalette.secondaryLabel(context),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: dense ? 13 : 14,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? accent : ApplePalette.label(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
