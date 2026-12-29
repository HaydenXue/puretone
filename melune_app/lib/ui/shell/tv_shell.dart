import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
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
import 'package:prism_ui/prism_ui.dart';
import 'package:qr/qr.dart';

/// 100% Platform-Native Android TV 10-Foot Fullscreen Living Room Cinema Shell:
/// - True edge-to-edge full-bleed fluid backdrop (ZERO black outer box frame, ZERO system bars!)
/// - Auto-hiding frosted D-Pad navigation rail in Cinema playback mode (press Left / Menu to reveal!)
/// - Dedicated 10-Foot D-Pad focusable Home / Library / Search / Connect QR pages (ZERO touch-mobile
///   duplicate avatars, EVERY card & song responds cleanly to remote Arrow / Select / Enter / Back!)
/// - Remote Menu key opens Audio FX Sheet with auto-captured D-Pad focus (Fixes #123 & #73!)
/// - Staged `PopScope` back handling prevents accidental exit to launcher (Fixes #56!)
/// - Built-in MELUNE Connect 2.0 receiver (ZERO third-party plugins!)
class MeluneTvShell extends StatefulWidget {
  const MeluneTvShell({super.key, this.autoStartHost = true});

  final bool autoStartHost;

  @override
  State<MeluneTvShell> createState() => _MeluneTvShellState();
}

class _MeluneTvShellState extends State<MeluneTvShell> {
  // 0=全屏影院, 1=主页推荐, 2=我的资料库, 3=搜索曲库, 4=手机接力
  int _tab = 0;
  bool _railHidden = false;
  bool _hostStarted = false;
  Timer? _cinemaAutoHideTimer;
  DateTime? _lastBackAt;

  // TV Library drill-down state
  PlaylistSummary? _openPlaylist;
  List<Song> _openPlaylistTracks = const [];
  bool _loadingPlaylist = false;

  // TV Search state
  final TextEditingController _searchCtrl = TextEditingController();
  List<Song> _searchResults = const [];
  bool _searching = false;

  final MeluneConnectService _connect = MeluneConnectService.instance;

  @override
  void initState() {
    super.initState();
    _connect.addListener(_onConnectTick);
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
    _cinemaAutoHideTimer?.cancel();
    _connect.removeListener(_onConnectTick);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _scheduleCinemaAutoHide(MeluneAppState app) {
    _cinemaAutoHideTimer?.cancel();
    if (!widget.autoStartHost || _tab != 0 || !app.isPlaying) return;
    _cinemaAutoHideTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted) return;
      final live = MeluneAppScope.of(context);
      if (_tab == 0 && live.isPlaying && !_railHidden) {
        setState(() => _railHidden = true);
      }
    });
  }

  void _selectTab(int next, MeluneAppState app) {
    MeluneNativeSystem.instance.haptic('selection');
    _cinemaAutoHideTimer?.cancel();
    setState(() {
      _tab = next;
      _railHidden = false;
      if (next != 2) _openPlaylist = null;
    });
    if (next == 0) _scheduleCinemaAutoHide(app);
  }

  void _openAudioFxWithFocus(BuildContext context) {
    _cinemaAutoHideTimer?.cancel();
    showAudioEffectSheet(context);
  }

  Future<void> _openTvPlaylist(MeluneAppState app, PlaylistSummary pl) async {
    setState(() {
      _openPlaylist = pl;
      _loadingPlaylist = true;
      _openPlaylistTracks = app.getCachedPlaylistTracks(
        pl.isFavorite ? MeluneAppState.favoriteCacheKey : pl.globalCollectionId,
      );
    });
    try {
      final fetched = await KugouApi.instance.fetchAllPlaylistTracks(
        globalCollectionId: pl.globalCollectionId,
        listId: pl.listId,
        expectedCount: pl.songCount,
      );
      if (!mounted) return;
      setState(() {
        if (fetched.songs.isNotEmpty) _openPlaylistTracks = fetched.songs;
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
      _railHidden = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final isPureCinema = _tab == 0 && _railHidden;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Staged TV Remote Back Navigation (Fixes #56 — never dumps straight to launcher!)
        if (_tab == 2 && _openPlaylist != null) {
          setState(() => _openPlaylist = null);
          return;
        }
        if (_tab != 0) {
          _selectTab(0, app);
          return;
        }
        if (_railHidden) {
          setState(() => _railHidden = false);
          return;
        }
        final now = DateTime.now();
        if (_lastBackAt != null && now.difference(_lastBackAt!).inSeconds < 2) {
          SystemNavigator.pop();
        } else {
          _lastBackAt = now;
          app.showToast('再按一次返回键退出弥音 TV');
        }
      },
      child: Focus(
        onKeyEvent: (_, ev) {
          if (ev is! KeyDownEvent) return KeyEventResult.ignored;
          final key = ev.logicalKey;
          // Remote Menu / Info key -> Audio FX Sheet (Fixes #123!)
          if (key == LogicalKeyboardKey.contextMenu ||
              key == LogicalKeyboardKey.info ||
              key == LogicalKeyboardKey.f1) {
            _openAudioFxWithFocus(context);
            return KeyEventResult.handled;
          }
          // In pure fullscreen cinema, Left arrow reveals the navigation rail cleanly!
          if (isPureCinema && key == LogicalKeyboardKey.arrowLeft) {
            setState(() => _railHidden = false);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.mediaPlayPause) {
            app.togglePlay();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.mediaTrackNext) {
            app.nextTrack();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.mediaTrackPrevious) {
            app.previousTrack();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Surface(
          color: const Color(0xFF05060B),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 100% Edge-to-Edge Full-Bleed Dynamic Fluid Backdrop (ZERO outer black border!)
              MeluneFluidBackdrop(
                colors: app.fluidColors,
                animate: app.isPlaying,
              ),
              IgnorePointer(
                child: ColoredBox(
                  color: _tab == 0
                      ? const Color(0x7005060A)
                      : const Color(0xB806070D),
                ),
              ),

              // Main Fullscreen Layout
              Row(
                children: [
                  // Collapsible Frosted 10-Foot D-Pad Navigation Rail (Zero Plugins!)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    width: isPureCinema ? 0 : 212,
                    clipBehavior: Clip.hardEdge,
                    decoration: BoxDecoration(
                      color: const Color(0x9A0D0F18),
                      border: isPureCinema
                          ? null
                          : const Border(
                              right: BorderSide(color: Color(0x22FFFFFF), width: 0.8),
                            ),
                    ),
                    child: isPureCinema
                        ? const SizedBox.shrink()
                        : _buildTvLeftRail(context, app),
                  ),

                  // Edge-to-Edge Right Viewport (ZERO rounded card box wrapper!)
                  Expanded(
                    child: switch (_tab) {
                      0 => _buildCinemaStage(context, app, isPureCinema: isPureCinema),
                      1 => _buildTvHomePage(context, app),
                      2 => _buildTvLibraryPage(context, app),
                      3 => _buildTvSearchPage(context, app),
                      _ => _buildBuiltInConnectQrPane(context, app),
                    },
                  ),
                ],
              ),

              // Subtle floating menu trigger in Pure Cinema mode (for air-mouse / touch TVs)
              if (isPureCinema)
                Positioned(
                  left: 20,
                  top: 20,
                  child: _TvControlOrb(
                    icon: CupertinoIcons.sidebar_left,
                    size: 42,
                    onActivate: () => setState(() => _railHidden = false),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTvLeftRail(BuildContext context, MeluneAppState app) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 14, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              MeluneBrandMark(size: 32),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '弥音 TV',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      '客厅全屏影院',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Color(0x99FFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TvNavItem(
                    icon: CupertinoIcons.music_note_2,
                    label: '正在播放',
                    selected: _tab == 0,
                    autofocus: true,
                    onSelect: () => _selectTab(0, app),
                  ),
                  _TvNavItem(
                    icon: CupertinoIcons.house_fill,
                    label: '主页推荐',
                    selected: _tab == 1,
                    onSelect: () => _selectTab(1, app),
                  ),
                  _TvNavItem(
                    icon: CupertinoIcons.music_albums_fill,
                    label: '我的资料库',
                    selected: _tab == 2,
                    onSelect: () => _selectTab(2, app),
                  ),
                  _TvNavItem(
                    icon: CupertinoIcons.search,
                    label: '搜索曲库',
                    selected: _tab == 3,
                    onSelect: () => _selectTab(3, app),
                  ),
                  _TvNavItem(
                    icon: CupertinoIcons.dot_radiowaves_left_right,
                    label: '手机接力',
                    selected: _tab == 4,
                    onSelect: () => _selectTab(4, app),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          _TvNavItem(
            icon: CupertinoIcons.person_crop_circle,
            label: app.isLoggedIn ? (app.account?.nickname ?? '账号与设置') : '扫码登录',
            selected: false,
            onSelect: () => showAccountSettingsSheet(context),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 0: FULLSCREEN LIVING ROOM CINEMA STAGE ====================
  Widget _buildCinemaStage(
    BuildContext context,
    MeluneAppState app, {
    required bool isPureCinema,
  }) {
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;
    final isFav = app.isFavorite(song);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 430;
        final artSize = math
            .min(
              constraints.maxHeight * (isPureCinema ? 0.50 : 0.44),
              constraints.maxWidth * 0.34,
            )
            .clamp(112.0, 290.0);

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 22 : (isPureCinema ? 44 : 32),
            vertical: compact ? 16 : 26,
          ),
          child: Row(
            children: [
              // Left 44%: Large Living Room Artwork + Meta + Full D-Pad Transport
              Expanded(
                flex: 44,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: math.max(250.0, constraints.maxWidth * 0.40),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox.square(
                          dimension: artSize,
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(compact ? 18 : 26),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x8A000000),
                                  blurRadius: 42,
                                  offset: Offset(0, 18),
                                ),
                              ],
                            ),
                            child: MeluneArtwork(
                              url: app.activeDisplayCoverUrl,
                              size: artSize,
                              radius: compact ? 18 : 26,
                            ),
                          ),
                        ),
                        SizedBox(height: compact ? 12 : 22),
                        Text(
                          song?.title ?? '打开手机弥音扫码接力或去主页选歌',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: compact ? 18 : 25,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          song?.artist ?? 'MELUNE TV · 客厅无损影院',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: compact ? 13 : 16,
                            color: const Color(0xBAFFFFFF),
                          ),
                        ),
                        SizedBox(height: compact ? 12 : 18),
                        ValueListenableBuilder<int>(
                          valueListenable: app.positionMsNotifier,
                          builder: (_, posMs, _) {
                            final ratio = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;
                            return Column(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(99),
                                  child: SizedBox(
                                    height: 6,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        const ColoredBox(color: Color(0x33FFFFFF)),
                                        FractionallySizedBox(
                                          alignment: Alignment.centerLeft,
                                          widthFactor: ratio,
                                          child: const ColoredBox(color: Colors.white),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      formatClockMs(posMs),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0x99FFFFFF),
                                      ),
                                    ),
                                    Text(
                                      app.audioSpec.displayLabel.isNotEmpty
                                          ? app.audioSpec.displayLabel
                                          : app.activeQuality.label,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xC2FFFFFF),
                                      ),
                                    ),
                                    Text(
                                      formatClockMs(durMs),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0x99FFFFFF),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                        SizedBox(height: compact ? 12 : 20),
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
                            const SizedBox(width: 12),
                            _TvControlOrb(
                              icon: CupertinoIcons.backward_fill,
                              onActivate: app.previousTrack,
                            ),
                            const SizedBox(width: 14),
                            _TvControlOrb(
                              icon: app.isPlaying
                                  ? CupertinoIcons.pause_fill
                                  : CupertinoIcons.play_fill,
                              primary: true,
                              onActivate: app.togglePlay,
                            ),
                            const SizedBox(width: 14),
                            _TvControlOrb(
                              icon: CupertinoIcons.forward_fill,
                              onActivate: app.nextTrack,
                            ),
                            const SizedBox(width: 12),
                            _TvControlOrb(
                              icon: isFav ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                              iconColor: isFav ? const Color(0xFFFF375F) : Colors.white,
                              size: 42,
                              onActivate: () {
                                if (song != null) app.toggleFavorite(song);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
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
                                  ? CupertinoIcons.sidebar_left
                                  : CupertinoIcons.fullscreen,
                              label: isPureCinema ? '显示菜单' : '全屏影院',
                              onActivate: () => setState(() => _railHidden = !_railHidden),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 28),

              // Right 56%: Giant 120Hz Living Room Word-by-Word Lyrics
              Expanded(
                flex: 56,
                child: KrcLyricsView(
                  onSeekMs: (ms) => app.seekTo(ms),
                  horizontalPadding: 18,
                  bottomPadding: 48,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ==================== TAB 1: DEDICATED 10-FOOT TV D-PAD HOME ====================
  Widget _buildTvHomePage(BuildContext context, MeluneAppState app) {
    final quickTracks = app.dailySongs.isNotEmpty
        ? app.dailySongs
        : (app.newSongs.isNotEmpty ? app.newSongs : app.recentPlays);

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
      physics: const BouncingScrollPhysics(),
      children: [
        Text(
          app.isLoggedIn ? '晚上好 · ${app.account?.nickname ?? ''}' : '主页推荐 · 客厅大屏',
          style: const TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 16),

        // 3 Big D-Pad Focusable Hero Feature Tiles
        SizedBox(
          height: 132,
          child: Row(
            children: [
              Expanded(
                child: _TvHeroTile(
                  title: '每日推荐',
                  subtitle: app.dailySongs.isNotEmpty
                      ? '${app.dailySongs.length} 首专属品味'
                      : '为你精选好歌',
                  colors: const [Color(0xFF4F46E5), Color(0xFF7C3AED)],
                  icon: CupertinoIcons.sparkles,
                  onActivate: () {
                    if (app.dailySongs.isNotEmpty) {
                      _playAndEnterCinema(app, app.dailySongs, 0);
                    } else {
                      app.playPersonalFm();
                      setState(() => _tab = 0);
                    }
                  },
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _TvHeroTile(
                  title: '私人漫游 FM',
                  subtitle: '无限连续客厅电台',
                  colors: const [Color(0xFF0EA5E9), Color(0xFF2563EB)],
                  icon: CupertinoIcons.dot_radiowaves_left_right,
                  onActivate: () {
                    app.playPersonalFm();
                    setState(() {
                      _tab = 0;
                      _railHidden = true;
                    });
                  },
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _TvHeroTile(
                  title: '我喜欢的音乐',
                  subtitle: '${app.favoriteSongCount} 首红心珍藏',
                  colors: const [Color(0xFFEC4899), Color(0xFFF43F5E)],
                  icon: CupertinoIcons.heart_fill,
                  onActivate: () {
                    final favSongs = app.getCachedPlaylistTracks(MeluneAppState.favoriteCacheKey);
                    if (favSongs.isNotEmpty) {
                      _playAndEnterCinema(app, favSongs, 0);
                    } else {
                      _selectTab(2, app);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        const Text(
          '推荐直播 · 遥控器确认即进全屏影院',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: Color(0xE0FFFFFF),
          ),
        ),
        const SizedBox(height: 12),
        if (quickTracks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Text(
              '正在加载曲库，也可前往左侧「手机接力」用手机扫码直接推歌到电视播放',
              style: TextStyle(fontSize: 14.5, color: Color(0x99FFFFFF)),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 340,
              mainAxisExtent: 74,
              crossAxisSpacing: 12,
              mainAxisSpacing: 10,
            ),
            itemCount: math.min(18, quickTracks.length),
            itemBuilder: (_, i) {
              final s = quickTracks[i];
              return _TvTrackCard(
                song: s,
                playing: app.currentSong?.id == s.id,
                onActivate: () => _playAndEnterCinema(app, quickTracks, i),
              );
            },
          ),
      ],
    );
  }

  // ==================== TAB 2: DEDICATED 10-FOOT TV D-PAD LIBRARY ====================
  Widget _buildTvLibraryPage(BuildContext context, MeluneAppState app) {
    if (_openPlaylist != null) {
      final pl = _openPlaylist!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 12),
            child: Row(
              children: [
                _TvChipButton(
                  icon: CupertinoIcons.chevron_back,
                  label: '返回歌单墙',
                  onActivate: () => setState(() => _openPlaylist = null),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    '${pl.name} · ${_openPlaylistTracks.length} 首',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (_openPlaylistTracks.isNotEmpty)
                  _TvChipButton(
                    icon: CupertinoIcons.play_fill,
                    label: '播放全部',
                    onActivate: () => _playAndEnterCinema(app, _openPlaylistTracks, 0),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loadingPlaylist && _openPlaylistTracks.isEmpty
                ? const Center(
                    child: Text(
                      '正在加载歌单曲目…',
                      style: TextStyle(fontSize: 16, color: Color(0xA6FFFFFF)),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(28, 4, 28, 32),
                    itemCount: _openPlaylistTracks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final s = _openPlaylistTracks[i];
                      return _TvTrackCard(
                        song: s,
                        playing: app.currentSong?.id == s.id,
                        onActivate: () => _playAndEnterCinema(app, _openPlaylistTracks, i),
                      );
                    },
                  ),
          ),
        ],
      );
    }

    final allPlaylists = app.userPlaylists;

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
      physics: const BouncingScrollPhysics(),
      children: [
        Row(
          children: [
            const Text(
              '我的资料库',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const Spacer(),
            if (!app.isLoggedIn)
              _TvChipButton(
                icon: CupertinoIcons.qrcode,
                label: '扫码登录同步歌单',
                onActivate: () => showAccountSettingsSheet(context),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (allPlaylists.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Text(
              '登录后即可在客厅电视同步你的全部红心与云端歌单，或直接使用「手机接力」投歌。',
              style: TextStyle(fontSize: 15, color: Color(0xA6FFFFFF)),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 260,
              mainAxisExtent: 92,
              crossAxisSpacing: 14,
              mainAxisSpacing: 12,
            ),
            itemCount: allPlaylists.length,
            itemBuilder: (_, i) {
              final pl = allPlaylists[i];
              final count = pl.isFavorite ? app.favoriteSongCount : pl.songCount;
              return _TvPlaylistTile(
                title: pl.name,
                subtitle: '$count 首',
                coverUrl: pl.coverUrl,
                onActivate: () => _openTvPlaylist(app, pl),
              );
            },
          ),
      ],
    );
  }

  // ==================== TAB 3: DEDICATED 10-FOOT TV D-PAD SEARCH (ZERO MOBILE AVATAR!) ====================
  Widget _buildTvSearchPage(BuildContext context, MeluneAppState app) {
    final hotWords = app.hotKeywords.isNotEmpty
        ? app.hotKeywords.take(10).toList()
        : const ['周杰伦', '王菲', '陈奕迅', '林俊杰', '邓紫棋', '陶喆', 'Taylor Swift', '粤语经典'];

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
      physics: const BouncingScrollPhysics(),
      children: [
        const Text(
          '搜索曲库',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0x33FFFFFF)),
                ),
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.search, size: 19, color: Color(0xCCFFFFFF)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        maxLines: 1,
                        textInputAction: TextInputAction.search,
                        style: const TextStyle(fontSize: 16, color: Colors.white),
                        onSubmitted: _runTvSearch,
                        decoration: const InputDecoration.collapsed(
                          hintText: '输入歌名或歌手（支持遥控器语音/键盘或直接点下方热词）',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            _TvChipButton(
              icon: CupertinoIcons.search,
              label: _searching ? '搜索中…' : '搜索',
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
                  _runTvSearch(kw);
                },
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (_searchResults.isNotEmpty)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 360,
              mainAxisExtent: 74,
              crossAxisSpacing: 12,
              mainAxisSpacing: 10,
            ),
            itemCount: _searchResults.length,
            itemBuilder: (_, i) {
              final s = _searchResults[i];
              return _TvTrackCard(
                song: s,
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
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: pairing.isNotEmpty
                    ? _TvQrMatrix(data: pairing, size: 196)
                    : const SizedBox(
                        width: 196,
                        height: 196,
                        child: Center(
                          child: Text(
                            '正在启动局域网接力…',
                            style: TextStyle(color: Color(0xFF222222)),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 28),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '弥音接力 2.0 · 客厅电视接收端',
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '打开手机或电脑端弥音，扫描左侧二维码即可一键推歌到电视播放、遥控切歌与同步巨幕歌词。',
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.5,
                        color: Color(0xC2FFFFFF),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '配对 PIN：${_connect.hostPin.isNotEmpty ? _connect.hostPin : '—'}',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 3,
                        color: Color(0xFF7FA6FF),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '局域网地址：${_connect.hostIp}:${_connect.hostPort}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: Color(0x99FFFFFF),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _TvChipButton(
                      icon: CupertinoIcons.refresh,
                      label: '刷新配对码',
                      onActivate: () => _connect.rotatePin(app),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvNavItem extends StatefulWidget {
  const _TvNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onSelect,
    this.autofocus = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onSelect;
  final bool autofocus;

  @override
  State<_TvNavItem> createState() => _TvNavItemState();
}

class _TvNavItemState extends State<_TvNavItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.selected || _focused;
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onSelect();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onSelect,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: _focused
                ? Colors.white
                : (widget.selected ? const Color(0x2EFFFFFF) : null),
            borderRadius: BorderRadius.circular(14),
            border: _focused ? Border.all(color: Colors.white, width: 2) : null,
          ),
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 19,
                color: _focused
                    ? const Color(0xFF0E1016)
                    : (active ? Colors.white : const Color(0xA6FFFFFF)),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: _focused
                        ? const Color(0xFF0E1016)
                        : (active ? Colors.white : const Color(0xA6FFFFFF)),
                  ),
                ),
              ),
            ],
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
    final dim = widget.size ?? (widget.primary ? 60.0 : 48.0);
    return Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: AnimatedScale(
          scale: _focused ? 1.14 : 1.0,
          duration: const Duration(milliseconds: 140),
          child: Container(
            width: dim,
            height: dim,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.primary || _focused
                  ? Colors.white
                  : const Color(0x2BFFFFFF),
              border: Border.all(
                color: _focused ? const Color(0xFF7FA6FF) : const Color(0x38FFFFFF),
                width: _focused ? 2.4 : 1.0,
              ),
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
    );
  }
}

class _TvChipButton extends StatefulWidget {
  const _TvChipButton({
    required this.label,
    required this.onActivate,
    this.icon,
  });

  final IconData? icon;
  final String label;
  final VoidCallback onActivate;

  @override
  State<_TvChipButton> createState() => _TvChipButtonState();
}

class _TvChipButtonState extends State<_TvChipButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: AnimatedScale(
          scale: _focused ? 1.06 : 1.0,
          duration: const Duration(milliseconds: 130),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
            decoration: BoxDecoration(
              color: _focused ? Colors.white : const Color(0x26FFFFFF),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _focused ? const Color(0xFF7FA6FF) : const Color(0x30FFFFFF),
                width: _focused ? 2 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[
                  Icon(
                    widget.icon,
                    size: 15,
                    color: _focused ? const Color(0xFF0E1016) : Colors.white,
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: _focused ? const Color(0xFF0E1016) : Colors.white,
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

class _TvHeroTile extends StatefulWidget {
  const _TvHeroTile({
    required this.title,
    required this.subtitle,
    required this.colors,
    required this.icon,
    required this.onActivate,
  });

  final String title;
  final String subtitle;
  final List<Color> colors;
  final IconData icon;
  final VoidCallback onActivate;

  @override
  State<_TvHeroTile> createState() => _TvHeroTileState();
}

class _TvHeroTileState extends State<_TvHeroTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.enter)) {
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
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: widget.colors,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: _focused ? Colors.white : const Color(0x30FFFFFF),
                width: _focused ? 3 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(widget.icon, size: 26, color: Colors.white),
                const Spacer(),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xD8FFFFFF),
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

class _TvTrackCard extends StatefulWidget {
  const _TvTrackCard({
    required this.song,
    required this.playing,
    required this.onActivate,
  });

  final Song song;
  final bool playing;
  final VoidCallback onActivate;

  @override
  State<_TvTrackCard> createState() => _TvTrackCardState();
}

class _TvTrackCardState extends State<_TvTrackCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _focused
                ? Colors.white
                : (widget.playing ? const Color(0x30FFFFFF) : const Color(0x1CFFFFFF)),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _focused ? const Color(0xFF7FA6FF) : const Color(0x22FFFFFF),
              width: _focused ? 2.5 : 1,
            ),
          ),
          child: Row(
            children: [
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
                        color: _focused ? const Color(0xFF0E1016) : Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _focused ? const Color(0xFF475569) : const Color(0xA6FFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                widget.playing ? CupertinoIcons.waveform : CupertinoIcons.play_fill,
                size: 18,
                color: _focused ? const Color(0xFF0E1016) : const Color(0xCCFFFFFF),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvPlaylistTile extends StatefulWidget {
  const _TvPlaylistTile({
    required this.title,
    required this.subtitle,
    required this.coverUrl,
    required this.onActivate,
  });

  final String title;
  final String subtitle;
  final String coverUrl;
  final VoidCallback onActivate;

  @override
  State<_TvPlaylistTile> createState() => _TvPlaylistTileState();
}

class _TvPlaylistTileState extends State<_TvPlaylistTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.enter)) {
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
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _focused ? Colors.white : const Color(0x1EFFFFFF),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _focused ? const Color(0xFF7FA6FF) : const Color(0x24FFFFFF),
                width: _focused ? 2.5 : 1,
              ),
            ),
            child: Row(
              children: [
                MeluneArtwork(url: widget.coverUrl, size: 64, radius: 12),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: _focused ? const Color(0xFF0E1016) : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: _focused ? const Color(0xFF475569) : const Color(0xA6FFFFFF),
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
