import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_connect_view.dart';
import 'package:melune_v3/ui/pc/pc_plugin_page_view.dart';
import 'package:melune_v3/ui/pc/pc_plugins_view.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_replay_view.dart';
import 'package:melune_v3/ui/pc/pc_settings_view.dart';
import 'package:melune_v3/ui/pc/pc_song_table.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Center-canvas full-page desktop views router (`PcCenterCanvasBody`).
/// Every feature opens natively inside the center rounded workspace island!
class PcCenterCanvasBody extends StatelessWidget {
  const PcCenterCanvasBody({super.key, required this.pc});

  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final route = pc.currentRoute;
    return KeyedSubtree(
      key: ValueKey(route.identityKey),
      child: switch (route.kind) {
        PcRouteKind.home => PcHomeView(pc: pc),
        PcRouteKind.daily => PcDailyView(pc: pc),
        PcRouteKind.fm => PcFmView(pc: pc),
        PcRouteKind.rankings => PcRankingsView(pc: pc),
        PcRouteKind.newSongs => PcNewSongsView(pc: pc),
        PcRouteKind.library => PcLibraryView(pc: pc),
        PcRouteKind.local => PcLocalMusicView(pc: pc),
        PcRouteKind.cloud => PcCloudView(pc: pc),
        PcRouteKind.recent => PcRecentView(pc: pc),
        PcRouteKind.replay => PcReplayView(pc: pc),
        PcRouteKind.playlist => PcPlaylistView(
            pc: pc,
            playlist: route.playlist,
            localPlaylist: route.localPlaylist,
            rankChart: route.rankChart,
          ),
        PcRouteKind.album => PcAlbumView(pc: pc, album: route.album!),
        PcRouteKind.artist => PcArtistView(pc: pc, artist: route.artist!),
        PcRouteKind.search => PcSearchView(pc: pc, query: route.searchQuery ?? ''),
        PcRouteKind.connect => PcConnectView(pc: pc),
        PcRouteKind.plugins => PcPluginsView(pc: pc),
        PcRouteKind.pluginPage => PcPluginPageView(
            pc: pc,
            pluginId: route.pluginId ?? '',
          ),
        PcRouteKind.settings => PcSettingsView(
            pc: pc,
            initialCategory: route.settingsCategory,
          ),
      },
    );
  }
}

// ==================== 1. PcHomeView (1:1 DesktopHomeView.vue) ====================

class PcHomeView extends StatelessWidget {
  const PcHomeView({super.key, required this.pc});

  final PcWorkspaceState pc;

  String _greeting(MeluneAppState app) {
    final h = DateTime.now().hour;
    final base = h >= 5 && h < 12
        ? '早上好'
        : h >= 12 && h < 18
            ? '下午好'
            : '晚上好';
    final nick = app.account?.nickname.trim() ?? '';
    return nick.isNotEmpty ? '$base，$nick' : base;
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final now = DateTime.now();
    const wk = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final dateStr = '${now.month}月${now.day}日 · ${wk[(now.weekday - 1).clamp(0, 6)]}';

    final dailyCover = app.dailySongs.isNotEmpty
        ? app.dailySongs.first.coverUrl
        : (app.newSongs.isNotEmpty ? app.newSongs.first.coverUrl : '');
    final fmCover = app.recentPlays.isNotEmpty
        ? app.recentPlays.first.coverUrl
        : (app.newSongs.length > 1 ? app.newSongs[1].coverUrl : '');
    final favPlaylist = app.userPlaylists.where((p) => p.isFavorite).firstOrNull;
    final feedSongs = app.newSongs.isNotEmpty ? app.newSongs : app.dailySongs;

    return ListView(
      key: const ValueKey('pc_home_view'),
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 118),
      physics: const BouncingScrollPhysics(),
      children: [
        // Top Header + Date + Refresh (responsive Wrap on narrow windows)
        LayoutBuilder(
          builder: (_, box) {
            final narrow = box.maxWidth < 560;
            final greeting = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dateStr,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _greeting(app),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: narrow ? 24 : 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.7,
                    color: ApplePalette.label(context),
                  ),
                ),
              ],
            );
            final actions = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (app.authHydrated && !app.isLoggedIn)
                  AppleGlassPillButton(
                    icon: CupertinoIcons.person_crop_circle,
                    label: '登录酷狗账号',
                    accentFill: true,
                    height: 34,
                    horizontalPadding: 14,
                    fontSize: 12.5,
                    onTap: () => showLoginSheet(context),
                  ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.refresh,
                  label: app.loadingHome ? '同步中…' : '刷新推荐',
                  height: 34,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () => unawaited(app.refreshHomeData()),
                ),
              ],
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [greeting, const SizedBox(height: 10), actions],
              );
            }
            return Row(
              children: [
                Expanded(child: greeting),
                const SizedBox(width: 12),
                actions,
              ],
            );
          },
        ),
        const SizedBox(height: 18),

        // Responsive Editorial Posters (2 columns wide, 1 column < 600px) + 4/2x2 Quick Bento
        LayoutBuilder(
          builder: (_, box) {
            final narrowPosters = box.maxWidth < 600;
            final twoColBento = box.maxWidth < 840;
            final posterDaily = _PcHeroPosterCard(
              kicker: 'DAILY MIX · 每日专属',
              title: '每日推荐',
              subtitle: app.dailySongs.isNotEmpty
                  ? '为你精选 ${app.dailySongs.length} 首契合品味的新老好歌'
                  : (app.isLoggedIn ? '点击立即同步每日精选歌单' : '登录酷狗解锁每日个性推荐'),
              coverUrl: dailyCover,
              gradA: const Color(0xFF1F3578),
              gradB: const Color(0xFF121A36),
              onTap: () => pc.goTo(PcRouteKind.daily),
              onPlay: () {
                if (app.dailySongs.isNotEmpty) {
                  app.playQueue(app.dailySongs, 0);
                } else {
                  pc.goTo(PcRouteKind.daily);
                }
              },
            );
            final posterFm = _PcHeroPosterCard(
              kicker: 'PERSONAL STATION · 随心听',
              title: '私人漫游电台',
              subtitle: '根据当前听歌节奏，无限续播同频旋律',
              coverUrl: fmCover,
              gradA: const Color(0xFF192B52),
              gradB: const Color(0xFF0E1629),
              onTap: () => pc.goTo(PcRouteKind.fm),
              onPlay: () => unawaited(app.playPersonalFm()),
            );

            final bentoItems = <Widget>[
              _PcBentoCard(
                icon: CupertinoIcons.heart_fill,
                tint: const Color(0xFFFF375F),
                title: '我喜欢的音乐',
                subtitle: favPlaylist != null
                    ? '${favPlaylist.songCount} 首红心珍藏'
                    : '全部红心歌曲',
                onTap: () {
                  if (favPlaylist != null) {
                    pc.openPlaylist(favPlaylist);
                  } else {
                    pc.goTo(PcRouteKind.library);
                  }
                },
              ),
              _PcBentoCard(
                icon: CupertinoIcons.clock_fill,
                tint: const Color(0xFF0A84FF),
                title: '最近播放',
                subtitle: '${app.recentPlays.length} 首近期循环',
                onTap: () => pc.goTo(PcRouteKind.recent),
              ),
              _PcBentoCard(
                icon: CupertinoIcons.chart_bar_fill,
                tint: const Color(0xFFFF9F0A),
                title: '官方排行榜',
                subtitle:
                    '${app.rankCharts.isNotEmpty ? app.rankCharts.length : 12} 份实时榜单',
                onTap: () => pc.goTo(PcRouteKind.rankings),
              ),
              _PcBentoCard(
                icon: CupertinoIcons.graph_circle_fill,
                tint: const Color(0xFFBF5AF2),
                title: 'Replay 听歌档案',
                subtitle: '累计 ${app.totalListenSeconds ~/ 60} 分钟',
                onTap: () => pc.goTo(PcRouteKind.replay),
              ),
            ];

            return Column(
              children: [
                if (narrowPosters) ...[
                  posterDaily,
                  const SizedBox(height: 12),
                  posterFm,
                ] else
                  Row(
                    children: [
                      Expanded(child: posterDaily),
                      const SizedBox(width: 14),
                      Expanded(child: posterFm),
                    ],
                  ),
                const SizedBox(height: 14),
                if (twoColBento)
                  Column(
                    key: const ValueKey('pc_home_bento_2x2'),
                    children: [
                      Row(
                        children: [
                          Expanded(child: bentoItems[0]),
                          const SizedBox(width: 12),
                          Expanded(child: bentoItems[1]),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: bentoItems[2]),
                          const SizedBox(width: 12),
                          Expanded(child: bentoItems[3]),
                        ],
                      ),
                    ],
                  )
                else
                  Row(
                    key: const ValueKey('pc_home_bento_4col'),
                    children: [
                      Expanded(child: bentoItems[0]),
                      const SizedBox(width: 12),
                      Expanded(child: bentoItems[1]),
                      const SizedBox(width: 12),
                      Expanded(child: bentoItems[2]),
                      const SizedBox(width: 12),
                      Expanded(child: bentoItems[3]),
                    ],
                  ),
              ],
            );
          },
        ),

        // Quick-Play 2x3 "最近常听" Compact Tiles (Apple Music / Flagship Desktop craft!)
        if (app.recentPlays.isNotEmpty) ...[
          const SizedBox(height: 22),
          _PcSectionHeader(
            title: '最近常听',
            actionLabel: '全部记录',
            onAction: () => pc.goTo(PcRouteKind.recent),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            key: const ValueKey('pc_home_recent_grid'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 340,
              mainAxisExtent: 58,
              crossAxisSpacing: 12,
              mainAxisSpacing: 8,
            ),
            itemCount: app.recentPlays.length.clamp(0, 6),
            itemBuilder: (context, idx) {
              final s = app.recentPlays[idx];
              return _PcCompactSongTile(
                song: s,
                onTap: () => app.playQueue(app.recentPlays, idx),
              );
            },
          ),
        ],

        // Shelf 1: New Songs Compact 2-Column Editorial Grid
        if (feedSongs.isNotEmpty) ...[
          const SizedBox(height: 26),
          _PcSectionHeader(
            title: '新歌速递',
            actionLabel: '查看全部',
            onAction: () => pc.goTo(PcRouteKind.newSongs),
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 340,
              mainAxisExtent: 64,
              crossAxisSpacing: 12,
              mainAxisSpacing: 8,
            ),
            itemCount: feedSongs.length.clamp(0, 9),
            itemBuilder: (context, idx) {
              final s = feedSongs[idx];
              return _PcCompactSongTile(
                song: s,
                onTap: () => app.playQueue(feedSongs, idx),
              );
            },
          ),
        ],

        // Shelf 2: My Playlists Cover Grid
        if (app.userPlaylists.isNotEmpty) ...[
          const SizedBox(height: 26),
          _PcSectionHeader(
            title: '我的歌单',
            actionLabel: '进入资料库',
            onAction: () => pc.goTo(PcRouteKind.library),
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 175,
              childAspectRatio: 0.78,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
            ),
            itemCount: app.userPlaylists.length.clamp(0, 12),
            itemBuilder: (context, idx) {
              final pl = app.userPlaylists[idx];
              return _PcSquareCard(
                coverUrl: pl.coverUrl,
                title: pl.name,
                subtitle: '${pl.songCount} 首',
                onTap: () => pc.openPlaylist(pl),
              );
            },
          ),
        ],

        // Shelf 3: Official Rank Charts Grid (eliminates widescreen right-side void, #144!)
        if (app.rankCharts.isNotEmpty) ...[
          const SizedBox(height: 26),
          _PcSectionHeader(
            title: '官方热歌榜单',
            actionLabel: '全部榜单',
            onAction: () => pc.goTo(PcRouteKind.rankings),
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              childAspectRatio: 0.84,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
            ),
            itemCount: app.rankCharts.length.clamp(0, 8),
            itemBuilder: (context, idx) {
              final chart = app.rankCharts[idx];
              return _PcSquareCard(
                coverUrl: chart.coverUrl,
                title: chart.name,
                subtitle: chart.updateFrequency.isNotEmpty
                    ? chart.updateFrequency
                    : '实时热度榜单',
                onTap: () => pc.openRankChart(chart),
              );
            },
          ),
        ],
      ],
    );
  }
}

// ==================== 2. PcDailyView / PcNewSongsView / PcRecentView / PcCloudView ====================

class PcDailyView extends StatefulWidget {
  const PcDailyView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  State<PcDailyView> createState() => _PcDailyViewState();
}

class _PcDailyViewState extends State<PcDailyView> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';
  bool _refreshing = false;

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final songs = app.dailySongs;
    final cover = songs.isNotEmpty ? songs.first.coverUrl : '';

    return PcSongTable(
      songs: songs,
      pc: widget.pc,
      filterQuery: _filter,
      stickyTitle: '每日推荐',
      stickySubtitle: '今日专属 · 共 ${songs.length} 首',
      stickyCoverUrl: cover,
      onStickyPlayAll: () {
        if (songs.isNotEmpty) app.playQueue(songs, 0, resetSequentialMode: true);
      },
      onStickyShuffle: () {
        if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
      },
      emptyTitle: app.isLoggedIn ? '点击「换一批」加载今日专属推荐' : '请先在右上角登录酷狗账号',
      headerWidget: _PcSplitHeroHeader(
        coverUrl: cover,
        badge: 'DAILY MIX',
        title: '每日推荐',
        subtitle: '根据你的听歌口味每日动态生成 · 共 ${songs.length} 首',
        filterController: _filterCtrl,
        onFilterChanged: (v) => setState(() => _filter = v),
        onPlayAll: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, resetSequentialMode: true);
        },
        onShuffle: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
        },
        extraActions: [
          AppleGlassPillButton(
            icon: CupertinoIcons.refresh,
            label: _refreshing ? '换新中…' : '换一批',
            height: 36,
            horizontalPadding: 14,
            fontSize: 12.5,
            onTap: () {
              if (_refreshing) return;
              unawaited(() async {
                setState(() => _refreshing = true);
                await app.refreshDailyBatch();
                if (mounted) setState(() => _refreshing = false);
              }());
            },
          ),
        ],
      ),
    );
  }
}

class PcNewSongsView extends StatefulWidget {
  const PcNewSongsView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  State<PcNewSongsView> createState() => _PcNewSongsViewState();
}

class _PcNewSongsViewState extends State<PcNewSongsView> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final songs = app.newSongs;
    return PcSongTable(
      songs: songs,
      pc: widget.pc,
      filterQuery: _filter,
      headerWidget: _PcSplitHeroHeader(
        coverUrl: songs.isNotEmpty ? songs.first.coverUrl : '',
        badge: 'NEW RELEASES',
        title: '新歌速递',
        subtitle: '华语 / 欧美 / 日韩全网最新单曲 · 共 ${songs.length} 首',
        filterController: _filterCtrl,
        onFilterChanged: (v) => setState(() => _filter = v),
        onPlayAll: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, resetSequentialMode: true);
        },
        onShuffle: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
        },
      ),
    );
  }
}

class PcRecentView extends StatefulWidget {
  const PcRecentView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  State<PcRecentView> createState() => _PcRecentViewState();
}

class _PcRecentViewState extends State<PcRecentView> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final songs = app.recentPlays;
    return PcSongTable(
      songs: songs,
      pc: widget.pc,
      filterQuery: _filter,
      emptyTitle: '还没有最近播放记录',
      headerWidget: _PcSplitHeroHeader(
        coverUrl: songs.isNotEmpty ? songs.first.coverUrl : '',
        badge: 'RECENTLY PLAYED',
        title: '最近播放',
        subtitle: '本机近期听过的 ${songs.length} 首歌曲',
        filterController: _filterCtrl,
        onFilterChanged: (v) => setState(() => _filter = v),
        onPlayAll: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, resetSequentialMode: true);
        },
        onShuffle: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
        },
        extraActions: [
          if (songs.isNotEmpty)
            AppleGlassPillButton(
              icon: CupertinoIcons.trash,
              label: '清空历史',
              height: 36,
              horizontalPadding: 13,
              fontSize: 12.5,
              onTap: app.clearRecentPlays,
            ),
        ],
      ),
    );
  }
}

class PcCloudView extends StatefulWidget {
  const PcCloudView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  State<PcCloudView> createState() => _PcCloudViewState();
}

class _PcCloudViewState extends State<PcCloudView> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      if (app.cloudSongs.isEmpty && app.isLoggedIn) {
        unawaited(app.refreshCloudSongs());
      }
    });
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final songs = app.cloudSongs;
    final usedGb = (app.cloudQuota.usedBytes / (1024 * 1024 * 1024)).toStringAsFixed(2);
    final totalGb = app.cloudQuota.totalBytes > 0
        ? (app.cloudQuota.totalBytes / (1024 * 1024 * 1024)).toStringAsFixed(0)
        : '—';

    return PcSongTable(
      songs: songs,
      pc: widget.pc,
      filterQuery: _filter,
      emptyTitle: app.isLoggedIn ? '音乐云盘暂无曲目' : '请先登录酷狗账号查看私有云盘',
      headerWidget: _PcSplitHeroHeader(
        coverUrl: songs.isNotEmpty ? songs.first.coverUrl : '',
        badge: 'CLOUD DISK',
        title: '音乐云盘',
        subtitle: '共 ${songs.length} 首 · 已用 $usedGb GB / $totalGb GB',
        filterController: _filterCtrl,
        onFilterChanged: (v) => setState(() => _filter = v),
        onPlayAll: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, resetSequentialMode: true);
        },
        onShuffle: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
        },
        extraActions: [
          AppleGlassPillButton(
            icon: CupertinoIcons.refresh,
            label: '刷新云盘',
            height: 36,
            horizontalPadding: 13,
            fontSize: 12.5,
            onTap: () => unawaited(app.refreshCloudSongs()),
          ),
        ],
      ),
    );
  }
}

// ==================== 3. PcLocalMusicView (With Native Win32 Folder Picker!) ====================

class PcLocalMusicView extends StatefulWidget {
  const PcLocalMusicView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  State<PcLocalMusicView> createState() => _PcLocalMusicViewState();
}

class _PcLocalMusicViewState extends State<PcLocalMusicView> {
  static const _prefsFoldersKey = 'v3.pc.localFolders.v1';
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';
  List<String> _folders = <String>[];
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedFolders());
  }

  Future<void> _loadSavedFolders() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsFoldersKey) ?? const [];
      if (mounted) setState(() => _folders = List<String>.from(saved));
      if (saved.isNotEmpty && mounted) {
        final app = MeluneAppScope.of(context);
        if (app.localSongs.isEmpty) {
          unawaited(_rescan(app));
        }
      }
    } catch (_) {}
  }

  Future<void> _persistFolders() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsFoldersKey, _folders);
    } catch (_) {}
  }

  Future<void> _pickFolder(MeluneAppState app) async {
    final pick = await MeluneNativeSystem.instance.pickLocalAudioFolder();
    if (pick.cancelled || pick.treeUri.isEmpty) return;
    if (!_folders.contains(pick.treeUri)) {
      setState(() => _folders = [..._folders, pick.treeUri]);
      await _persistFolders();
    }
    await _rescan(app);
  }

  Future<void> _rescan(MeluneAppState app) async {
    if (_scanning) return;
    setState(() => _scanning = true);
    final res = await MeluneNativeSystem.instance.scanLocalAudio(
      folderUris: _folders,
    );
    if (!res.permissionDenied) {
      app.localSongs = res.tracks;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      app.notifyListeners();
      app.showToast('已扫描到 ${res.tracks.length} 首本地无损音乐');
    }
    if (mounted) setState(() => _scanning = false);
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final songs = app.localSongs;

    return PcSongTable(
      songs: songs,
      pc: widget.pc,
      filterQuery: _filter,
      emptyTitle: '点击「添加本地目录」选择你的 FLAC / WAV / MP3 音乐文件夹',
      headerWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PcSplitHeroHeader(
            coverUrl: songs.isNotEmpty ? songs.first.coverUrl : '',
            badge: 'LOCAL LOSSLESS',
            title: '本地音乐',
            subtitle: '直读本机 FLAC / WAV / MP3 / M4A / DSD · 共 ${songs.length} 首',
            filterController: _filterCtrl,
            onFilterChanged: (v) => setState(() => _filter = v),
            onPlayAll: () {
              if (songs.isNotEmpty) app.playQueue(songs, 0, resetSequentialMode: true);
            },
            onShuffle: () {
              if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
            },
            extraActions: [
              AppleGlassPillButton(
                icon: CupertinoIcons.folder_badge_plus,
                label: '添加本地目录',
                height: 36,
                horizontalPadding: 13,
                fontSize: 12.5,
                onTap: () => unawaited(_pickFolder(app)),
              ),
              AppleGlassPillButton(
                icon: CupertinoIcons.refresh,
                label: _scanning ? '扫描中…' : '重新扫描',
                height: 36,
                horizontalPadding: 13,
                fontSize: 12.5,
                onTap: () => unawaited(_rescan(app)),
              ),
            ],
          ),
          if (_folders.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 0, 26, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final f in _folders)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.folder_fill,
                            size: 13,
                            color: ApplePalette.accent(context),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            f,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () async {
                              setState(() => _folders.remove(f));
                              await _persistFolders();
                              await _rescan(app);
                            },
                            child: Icon(
                              CupertinoIcons.xmark,
                              size: 11.5,
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ==================== 4. PcPlaylistView / PcAlbumView / PcArtistView ====================

class PcPlaylistView extends StatefulWidget {
  const PcPlaylistView({
    super.key,
    required this.pc,
    this.playlist,
    this.localPlaylist,
    this.rankChart,
  });

  final PcWorkspaceState pc;
  final PlaylistSummary? playlist;
  final LocalCustomPlaylist? localPlaylist;
  final RankChartSummary? rankChart;

  @override
  State<PcPlaylistView> createState() => _PcPlaylistViewState();
}

class _PcPlaylistViewState extends State<PcPlaylistView> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';
  bool _loading = false;
  bool _initialized = false;
  bool _multiSelectMode = false;
  List<Song> _rawSongs = const [];
  MeluneAppState? _boundApp;

  String _cacheKey(PlaylistSummary pl) => MeluneAppState.playlistCacheKey(pl);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = MeluneAppScope.of(context);
    if (!identical(_boundApp, app)) {
      _boundApp?.playlistCacheRevision.removeListener(_onDiskCacheHydrated);
      _boundApp = app;
      app.playlistCacheRevision.addListener(_onDiskCacheHydrated);
    }
    if (!_initialized) {
      _initialized = true;
      _hydrateSynchronouslyAndSync();
    }
  }

  @override
  void didUpdateWidget(covariant PcPlaylistView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKey = oldWidget.playlist != null
        ? _cacheKey(oldWidget.playlist!)
        : (oldWidget.localPlaylist?.id ?? oldWidget.rankChart?.rankId.toString());
    final newKey = widget.playlist != null
        ? _cacheKey(widget.playlist!)
        : (widget.localPlaylist?.id ?? widget.rankChart?.rankId.toString());
    if (oldKey != newKey) {
      _rawSongs = const [];
      _loading = false;
      _multiSelectMode = false;
      _hydrateSynchronouslyAndSync();
    }
  }

  void _onDiskCacheHydrated() {
    if (!mounted || widget.playlist == null) return;
    final app = _boundApp;
    if (app == null) return;
    final key = _cacheKey(widget.playlist!);
    final cached = app.getCachedPlaylistTracks(key);
    if (cached.isNotEmpty && cached.length != _rawSongs.length) {
      setState(() {
        _rawSongs = cached;
        _loading = false;
      });
    }
  }

  void _hydrateSynchronouslyAndSync() {
    if (widget.localPlaylist != null) {
      _rawSongs = widget.localPlaylist!.songs;
      return;
    }
    final app = _boundApp ?? MeluneAppScope.of(context);
    if (widget.playlist != null) {
      final pl = widget.playlist!;
      final key = _cacheKey(pl);
      var cached = app.getCachedPlaylistTracks(key);
      if (cached.isEmpty && !pl.isFavorite && pl.globalCollectionId.isNotEmpty) {
        cached = app.getCachedPlaylistTracks(pl.globalCollectionId);
      }
      if (cached.isNotEmpty) {
        _rawSongs = cached;
      }
      final fresh = app.isPlaylistCacheFresh(
        key,
        expectedCount: pl.songCount,
        expectedTotalVer: pl.totalVer,
      );
      if (fresh && cached.isNotEmpty) {
        // 0ms instant open with ZERO network re-fetch when snapshot matches!
        return;
      }
      // If disk hydration hasn't finished yet on cold start, wait cleanly via
      // `playlistCacheRevision` instead of firing a duplicate full network fetch!
      if (!app.prefsHydrated) {
        return;
      }
    }
    unawaited(_load(false));
  }

  Future<void> _load(bool force) async {
    if (widget.localPlaylist != null) {
      setState(() => _rawSongs = widget.localPlaylist!.songs);
      return;
    }
    // SWR rule: NEVER show blocking spinner or clear list when cached tracks are already visible!
    if (force && _rawSongs.isEmpty) {
      setState(() => _loading = true);
    } else if (_rawSongs.isEmpty) {
      setState(() => _loading = true);
    }
    final app = _boundApp ?? MeluneAppScope.of(context);
    if (widget.rankChart != null) {
      final list = await KugouApi.instance.getRankSongs(
        widget.rankChart!.rankId,
        pageSize: 100,
      );
      if (mounted) {
        setState(() {
          _rawSongs = list;
          _loading = false;
        });
      }
      return;
    }
    if (widget.playlist != null) {
      final list = await app.loadPlaylistSongsCached(
        widget.playlist!,
        forceRefresh: force,
      );
      if (mounted) {
        setState(() {
          if (list.isNotEmpty || _rawSongs.isEmpty) _rawSongs = list;
          _loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _boundApp?.playlistCacheRevision.removeListener(_onDiskCacheHydrated);
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final pl = widget.playlist;
    final String sortKey = pl != null
        ? _cacheKey(pl)
        : (widget.localPlaylist?.id ??
            widget.rankChart?.rankId.toString() ??
            'playlist');
    final sortMode = pl != null
        ? app.sortModeForPlaylist(sortKey, isFavorite: pl.isFavorite)
        : PlaylistSortMode.defaultOrder;
    final songs = pl != null
        ? KugouApi.sortPlaylistSongs(_rawSongs, sortMode)
        : _rawSongs;
    final sortLabel = sortMode.label;

    final title = pl?.name ??
        widget.localPlaylist?.name ??
        widget.rankChart?.name ??
        '歌单详情';
    final cover = pl?.coverUrl ??
        widget.localPlaylist?.coverUrl ??
        widget.rankChart?.coverUrl ??
        (songs.isNotEmpty ? songs.first.coverUrl : '');
    final badge = widget.rankChart != null
        ? 'OFFICIAL CHART'
        : (widget.localPlaylist != null
            ? 'LOCAL PLAYLIST'
            : (pl?.isFavorite == true ? 'FAVORITES · 最新添加优先' : 'PLAYLIST'));
    final intro = pl?.intro ??
        widget.localPlaylist?.intro ??
        widget.rankChart?.updateFrequency ??
        '';

    return PcSongTable(
      songs: songs,
      pc: widget.pc,
      filterQuery: _filter,
      stickyTitle: title,
      stickySubtitle: '${songs.length} 首曲目 · $sortLabel',
      stickyCoverUrl: cover,
      onStickyPlayAll: () {
        if (songs.isNotEmpty) app.playQueue(songs, 0, resetSequentialMode: true);
      },
      onStickyShuffle: () {
        if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
      },
      externalMultiSelect: _multiSelectMode,
      onMultiSelectChanged: (v) {
        if (mounted && _multiSelectMode != v) {
          setState(() => _multiSelectMode = v);
        }
      },
      emptyTitle: _loading ? '正在同步曲目…' : '歌单暂无歌曲',
      onRemoveSong: pl != null && !pl.isCollected && pl.listId != null
          ? (song) => unawaited(
                app.removeSongFromUserPlaylist(pl.listId!, song).then((ok) {
                  if (ok && mounted) {
                    setState(
                      () => _rawSongs =
                          _rawSongs.where((s) => s.id != song.id).toList(),
                    );
                  }
                }),
              )
          : (widget.localPlaylist != null
              ? (song) => unawaited(
                    app
                        .removeTrackFromLocalCustomPlaylist(
                          widget.localPlaylist!.id,
                          song.id,
                        )
                        .then((_) {
                      if (mounted) {
                        setState(
                          () => _rawSongs = _rawSongs
                              .where((s) => s.id != song.id)
                              .toList(),
                        );
                      }
                    }),
                  )
              : null),
      headerWidget: _PcSplitHeroHeader(
        coverUrl: cover,
        badge: badge,
        title: title,
        subtitle: '${songs.length} 首曲目${intro.isNotEmpty ? ' · $intro' : ''}',
        filterController: _filterCtrl,
        onFilterChanged: (v) => setState(() => _filter = v),
        onPlayAll: () {
          if (songs.isNotEmpty) {
            app.playQueue(songs, 0, resetSequentialMode: true);
          }
        },
        onShuffle: () {
          if (songs.isNotEmpty) app.playQueue(songs, 0, shuffle: true);
        },
        extraActions: [
          if (pl != null) ...[
            AppleGlassPillButton(
              icon: CupertinoIcons.arrow_up_arrow_down,
              label: sortLabel,
              height: 36,
              horizontalPadding: 13,
              fontSize: 12.5,
              onTap: () {
                const cycle = [
                  PlaylistSortMode.newest,
                  PlaylistSortMode.oldest,
                  PlaylistSortMode.title,
                  PlaylistSortMode.artist,
                ];
                final idx = cycle.indexOf(sortMode);
                final next = cycle[(idx + 1) % cycle.length];
                app.setPlaylistSortMode(sortKey, next);
                setState(() {});
              },
            ),
            AppleGlassPillButton(
              icon: CupertinoIcons.checkmark_square,
              label: _multiSelectMode ? '完成批量' : '批量管理',
              accentFill: _multiSelectMode,
              height: 36,
              horizontalPadding: 13,
              fontSize: 12.5,
              onTap: () => setState(() => _multiSelectMode = !_multiSelectMode),
            ),
            AppleGlassPillButton(
              icon: CupertinoIcons.refresh,
              label: _loading ? '同步中…' : '刷新同步',
              height: 36,
              horizontalPadding: 13,
              fontSize: 12.5,
              onTap: () => unawaited(_load(true)),
            ),
          ],
        ],
      ),
    );
  }
}

class PcAlbumView extends StatefulWidget {
  const PcAlbumView({super.key, required this.pc, required this.album});
  final PcWorkspaceState pc;
  final AlbumSummary album;

  @override
  State<PcAlbumView> createState() => _PcAlbumViewState();
}

class _PcAlbumViewState extends State<PcAlbumView> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';
  bool _loading = true;
  List<Song> _songs = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final list = await KugouApi.instance.getAlbumSongs(widget.album.albumId);
    if (mounted) {
      setState(() {
        _songs = list;
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    return PcSongTable(
      songs: _songs,
      pc: widget.pc,
      filterQuery: _filter,
      emptyTitle: _loading ? '正在加载专辑曲目…' : '暂无专辑曲目',
      headerWidget: _PcSplitHeroHeader(
        coverUrl: widget.album.coverUrl,
        badge: 'ALBUM',
        title: widget.album.name,
        subtitle: '${widget.album.artist} · ${_songs.length} 首',
        filterController: _filterCtrl,
        onFilterChanged: (v) => setState(() => _filter = v),
        onPlayAll: () {
          if (_songs.isNotEmpty) app.playQueue(_songs, 0, resetSequentialMode: true);
        },
        onShuffle: () {
          if (_songs.isNotEmpty) app.playQueue(_songs, 0, shuffle: true);
        },
      ),
    );
  }
}

class PcArtistView extends StatefulWidget {
  const PcArtistView({super.key, required this.pc, required this.artist});
  final PcWorkspaceState pc;
  final ArtistSummary artist;

  @override
  State<PcArtistView> createState() => _PcArtistViewState();
}

class _PcArtistViewState extends State<PcArtistView> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';
  bool _loading = true;
  ArtistSummary? _detail;
  List<Song> _songs = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var authorId = widget.artist.authorId.trim();
    if (authorId.isEmpty && widget.artist.name.isNotEmpty) {
      final hits = await KugouApi.instance.searchArtists(widget.artist.name);
      if (hits.isNotEmpty) authorId = hits.first.authorId;
    }
    if (authorId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final res = await Future.wait([
      KugouApi.instance.getArtistDetail(authorId),
      KugouApi.instance.getArtistSongs(authorId, pageSize: 60),
    ]);
    if (!mounted) return;
    setState(() {
      _detail = res[0] as ArtistSummary? ?? widget.artist;
      _songs = res[1] as List<Song>;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final info = _detail ?? widget.artist;
    return PcSongTable(
      songs: _songs,
      pc: widget.pc,
      filterQuery: _filter,
      emptyTitle: _loading ? '正在加载歌手热门作品…' : '暂无歌手单曲',
      headerWidget: _PcSplitHeroHeader(
        coverUrl: info.avatarUrl,
        circularCover: true,
        badge: 'ARTIST',
        title: info.name,
        subtitle: info.intro.isNotEmpty
            ? info.intro.split('\n').first
            : '单曲 ${info.songCount} · 专辑 ${info.albumCount}',
        filterController: _filterCtrl,
        onFilterChanged: (v) => setState(() => _filter = v),
        onPlayAll: () {
          if (_songs.isNotEmpty) app.playQueue(_songs, 0, resetSequentialMode: true);
        },
        onShuffle: () {
          if (_songs.isNotEmpty) app.playQueue(_songs, 0, shuffle: true);
        },
      ),
    );
  }
}

// ==================== 5. PcFmView / PcRankingsView / PcLibraryView / PcSearchView ====================

class PcFmView extends StatelessWidget {
  const PcFmView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 118),
      physics: const BouncingScrollPhysics(),
      children: [
        Text(
          '漫游电台',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _PcHeroPosterCard(
                kicker: 'PERSONAL RADIO',
                title: '红心私人漫游',
                subtitle: '根据你的红心和循环轨迹实时匹配下一首',
                coverUrl: app.recentPlays.isNotEmpty ? app.recentPlays.first.coverUrl : '',
                gradA: const Color(0xFF0A84FF),
                gradB: const Color(0xFF5E5CE6),
                onTap: () => unawaited(app.playPersonalFm(mode: 'normal')),
                onPlay: () => unawaited(app.playPersonalFm(mode: 'normal')),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _PcHeroPosterCard(
                kicker: 'INDIE & PEAK',
                title: '小众探索 · 副歌速览',
                subtitle: '发掘小众宝藏单曲或直切高潮副歌',
                coverUrl: app.dailySongs.isNotEmpty ? app.dailySongs.first.coverUrl : '',
                gradA: const Color(0xFF7B2CBF),
                gradB: const Color(0xFFFF375F),
                onTap: () => unawaited(app.playPersonalFm(mode: 'small')),
                onPlay: () => unawaited(app.playPersonalFm(mode: 'peak')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        const _PcSectionHeader(title: '风格电台'),
        const SizedBox(height: 12),
        if (app.fmStations.isEmpty)
          Text(
            '正在同步酷狗官方风格电台…',
            style: TextStyle(fontSize: 13, color: ApplePalette.secondaryLabel(context)),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 175,
              childAspectRatio: 0.80,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
            ),
            itemCount: app.fmStations.length,
            itemBuilder: (context, i) {
              final st = app.fmStations[i];
              return _PcSquareCard(
                coverUrl: st.coverUrl,
                title: st.name,
                subtitle: st.subtitle.isNotEmpty ? st.subtitle : '官方风格电台',
                onTap: () => unawaited(app.playFmStation(st)),
              );
            },
          ),
      ],
    );
  }
}

class PcRankingsView extends StatelessWidget {
  const PcRankingsView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 118),
      physics: const BouncingScrollPhysics(),
      children: [
        Text(
          '官方排行榜',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 14),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 185,
            childAspectRatio: 0.78,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
          ),
          itemCount: app.rankCharts.length,
          itemBuilder: (context, i) {
            final c = app.rankCharts[i];
            return _PcSquareCard(
              coverUrl: c.coverUrl,
              title: c.name,
              subtitle: c.updateFrequency.isNotEmpty ? c.updateFrequency : '实时更新',
              onTap: () => pc.openRankChart(c),
            );
          },
        ),
      ],
    );
  }
}

class PcLibraryView extends StatelessWidget {
  const PcLibraryView({super.key, required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 118),
      physics: const BouncingScrollPhysics(),
      children: [
        Text(
          '我的资料库',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 16),
        const _PcSectionHeader(title: '全部歌单'),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 175,
            childAspectRatio: 0.78,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
          ),
          itemCount: app.userPlaylists.length,
          itemBuilder: (context, i) {
            final pl = app.userPlaylists[i];
            return _PcSquareCard(
              coverUrl: pl.coverUrl,
              title: pl.name,
              subtitle: '${pl.songCount} 首',
              onTap: () => pc.openPlaylist(pl),
            );
          },
        ),
        if (app.followedArtists.isNotEmpty) ...[
          const SizedBox(height: 26),
          const _PcSectionHeader(title: '关注歌手'),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 148,
              childAspectRatio: 0.84,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
            ),
            itemCount: app.followedArtists.length,
            itemBuilder: (context, i) {
              final a = app.followedArtists[i];
              return _PcSquareCard(
                coverUrl: a.avatarUrl,
                title: a.name,
                subtitle: '已关注',
                circular: true,
                onTap: () => pc.openArtist(a),
              );
            },
          ),
        ],
      ],
    );
  }
}

class PcSearchView extends StatefulWidget {
  const PcSearchView({super.key, required this.pc, required this.query});
  final PcWorkspaceState pc;
  final String query;

  @override
  State<PcSearchView> createState() => _PcSearchViewState();
}

class _PcSearchViewState extends State<PcSearchView> {
  int _tab = 0; // 0=单曲, 1=歌单, 2=歌手, 3=专辑
  String? _activePluginId;
  bool _loading = false;
  List<Song> _songs = const [];
  List<PlaylistSummary> _playlists = const [];
  List<ArtistSummary> _artists = const [];
  List<AlbumSummary> _albums = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    final kw = widget.query.trim();
    if (kw.isEmpty) return;
    setState(() => _loading = true);
    final app = MeluneAppScope.of(context);
    if (_activePluginId != null) {
      final list = await app.pluginHub.searchPluginTracks(kw, pluginId: _activePluginId);
      if (mounted) {
        setState(() {
          _songs = list;
          _loading = false;
        });
      }
      return;
    }
    if (_tab == 0) {
      final list = await KugouApi.instance.searchSongs(kw, pageSize: 40);
      if (mounted) {
        setState(() {
          _songs = list;
          _loading = false;
        });
      }
    } else if (_tab == 1) {
      final list = await KugouApi.instance.searchPlaylists(kw);
      if (mounted) {
        setState(() {
          _playlists = list;
          _loading = false;
        });
      }
    } else if (_tab == 2) {
      final list = await KugouApi.instance.searchArtists(kw);
      if (mounted) {
        setState(() {
          _artists = list;
          _loading = false;
        });
      }
    } else {
      final list = await KugouApi.instance.searchAlbums(kw);
      if (mounted) {
        setState(() {
          _albums = list;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final searchPlugins = app.pluginHub.activeSearchPlugins;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(26, 20, 26, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '搜索「${widget.query}」',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              AppleGlassPillButton(
                label: '酷狗曲库',
                accentFill: _activePluginId == null,
                height: 30,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () {
                  setState(() => _activePluginId = null);
                  unawaited(_run());
                },
              ),
              for (final p in searchPlugins) ...[
                const SizedBox(width: 8),
                AppleGlassPillButton(
                  label: p.manifest.name,
                  accentFill: _activePluginId == p.manifest.id,
                  height: 30,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () {
                    setState(() => _activePluginId = p.manifest.id);
                    unawaited(_run());
                  },
                ),
              ],
              const Spacer(),
              if (_activePluginId == null)
                for (final t in const [(0, '单曲'), (1, '歌单'), (2, '歌手'), (3, '专辑')]) ...[
                  const SizedBox(width: 6),
                  AppleGlassPillButton(
                    label: t.$2,
                    accentFill: _tab == t.$1,
                    height: 30,
                    horizontalPadding: 12,
                    fontSize: 12,
                    onTap: () {
                      setState(() => _tab = t.$1);
                      unawaited(_run());
                    },
                  ),
                ],
            ],
          ),
        ],
      ),
    );

    if (_activePluginId != null || _tab == 0) {
      return PcSongTable(
        songs: _songs,
        pc: widget.pc,
        emptyTitle: _loading ? '正在检索全库曲目…' : '没有找到匹配单曲',
        headerWidget: header,
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 118),
      children: [
        header,
        if (_loading)
          Padding(
            padding: const EdgeInsets.all(48),
            child: Center(
              child: Text(
                '正在检索…',
                style: TextStyle(fontSize: 13, color: ApplePalette.secondaryLabel(context)),
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 26),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 175,
                childAspectRatio: 0.78,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              itemCount: switch (_tab) {
                1 => _playlists.length,
                2 => _artists.length,
                _ => _albums.length,
              },
              itemBuilder: (context, i) {
                if (_tab == 1) {
                  final pl = _playlists[i];
                  return _PcSquareCard(
                    coverUrl: pl.coverUrl,
                    title: pl.name,
                    subtitle: '${pl.songCount} 首',
                    onTap: () => widget.pc.openPlaylist(pl),
                  );
                }
                if (_tab == 2) {
                  final a = _artists[i];
                  return _PcSquareCard(
                    coverUrl: a.avatarUrl,
                    title: a.name,
                    subtitle: '${a.songCount} 首单曲',
                    circular: true,
                    onTap: () => widget.pc.openArtist(a),
                  );
                }
                final alb = _albums[i];
                return _PcSquareCard(
                  coverUrl: alb.coverUrl,
                  title: alb.name,
                  subtitle: alb.artist,
                  onTap: () => widget.pc.openAlbum(alb),
                );
              },
            ),
          ),
      ],
    );
  }
}

// ==================== Shared PC Visual Primitives ====================

class _PcSplitHeroHeader extends StatefulWidget {
  const _PcSplitHeroHeader({
    required this.coverUrl,
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.filterController,
    required this.onFilterChanged,
    required this.onPlayAll,
    required this.onShuffle,
    this.extraActions = const [],
    this.circularCover = false,
  });

  final String coverUrl;
  final String badge;
  final String title;
  final String subtitle;
  final TextEditingController filterController;
  final ValueChanged<String> onFilterChanged;
  final VoidCallback onPlayAll;
  final VoidCallback onShuffle;
  final List<Widget> extraActions;
  final bool circularCover;

  @override
  State<_PcSplitHeroHeader> createState() => _PcSplitHeroHeaderState();
}

class _PcSplitHeroHeaderState extends State<_PcSplitHeroHeader> {
  final FocusNode _filterFocus = FocusNode();

  @override
  void dispose() {
    _filterFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    final hasFilter = widget.filterController.text.isNotEmpty;

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final stackSearchBelow = w < 860;
        final compactCover = w < 700;
        final ultraNarrow = w < 520;
        final coverSize = ultraNarrow ? 116.0 : (compactCover ? 148.0 : 186.0);

        final artwork = Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
              widget.circularCover ? coverSize / 2 : 16,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF000000)
                    .withValues(alpha: dark ? 0.42 : 0.16),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: MeluneArtwork(
            url: widget.coverUrl,
            size: coverSize,
            radius: 16,
            circular: widget.circularCover,
          ),
        );

        final actionWrap = Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppleGlassPillButton(
              icon: CupertinoIcons.play_fill,
              label: '播放全部',
              accentFill: true,
              height: 35,
              horizontalPadding: 16,
              fontSize: 12.5,
              onTap: widget.onPlayAll,
            ),
            AppleGlassPillButton(
              icon: CupertinoIcons.shuffle,
              label: '随机播放',
              height: 35,
              horizontalPadding: 13,
              fontSize: 12.5,
              onTap: widget.onShuffle,
            ),
            for (final act in widget.extraActions) act,
          ],
        );

        final filterField = Container(
          key: const ValueKey('pc_hero_filter_box'),
          width: stackSearchBelow ? double.infinity : 214,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: dark ? const Color(0x16FFFFFF) : const Color(0x100B0D14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: _filterFocus.hasFocus
                  ? accent.withValues(alpha: 0.55)
                  : ApplePalette.hairline(context),
              width: 0.8,
            ),
          ),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.search,
                size: 13.5,
                color: ApplePalette.tertiaryLabel(context),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    if (!hasFilter)
                      IgnorePointer(
                        child: Text(
                          '筛选歌单曲目…',
                          style: TextStyle(
                            fontSize: 12,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ),
                    EditableText(
                      controller: widget.filterController,
                      focusNode: _filterFocus,
                      style: TextStyle(
                        fontSize: 12,
                        color: ApplePalette.label(context),
                      ),
                      cursorColor: accent,
                      backgroundCursorColor: const Color(0x00000000),
                      onChanged: (v) {
                        setState(() {});
                        widget.onFilterChanged(v);
                      },
                    ),
                  ],
                ),
              ),
              if (hasFilter)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () {
                      widget.filterController.clear();
                      setState(() {});
                      widget.onFilterChanged('');
                    },
                    child: Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 13.5,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ),
            ],
          ),
        );

        final metaColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              widget.badge,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: accent,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compactCover ? 26 : 32,
                fontWeight: FontWeight.w800,
                height: 1.12,
                letterSpacing: -0.7,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
            if (!stackSearchBelow) ...[
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: actionWrap),
                  const SizedBox(width: 12),
                  filterField,
                ],
              ),
            ],
          ],
        );

        return Padding(
          padding: EdgeInsets.fromLTRB(
            compactCover ? 20 : 28,
            compactCover ? 18 : 24,
            compactCover ? 20 : 28,
            18,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment:
                    stackSearchBelow ? CrossAxisAlignment.center : CrossAxisAlignment.end,
                children: [
                  artwork,
                  SizedBox(width: compactCover ? 18 : 24),
                  Expanded(child: metaColumn),
                ],
              ),
              if (stackSearchBelow) ...[
                const SizedBox(height: 14),
                actionWrap,
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: filterField,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _PcHeroPosterCard extends StatefulWidget {
  const _PcHeroPosterCard({
    required this.kicker,
    required this.title,
    required this.subtitle,
    required this.coverUrl,
    required this.gradA,
    required this.gradB,
    required this.onTap,
    required this.onPlay,
  });

  final String kicker;
  final String title;
  final String subtitle;
  final String coverUrl;
  final Color gradA;
  final Color gradB;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  @override
  State<_PcHeroPosterCard> createState() => _PcHeroPosterCardState();
}

class _PcHeroPosterCardState extends State<_PcHeroPosterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final hasCover = widget.coverUrl.trim().isNotEmpty;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Magazine Editorial Kicker & Title Above Poster (1:1 MELUNE PC v2.9.1!)
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    widget.title,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.25,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.kicker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Full-Bleed Editorial Cover Poster with Bottom Frosted Glass Bar & Subtle Hover Lift
            AnimatedScale(
              scale: _hovered ? 1.012 : 1.0,
              duration: PcPrismMotion.micro,
              curve: PcPrismMotion.easeApple,
              child: AnimatedContainer(
                duration: PcPrismMotion.route,
                curve: PcPrismMotion.easeApple,
                height: 176,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _hovered
                        ? accent.withValues(alpha: 0.58)
                        : (dark
                            ? const Color(0x28FFFFFF)
                            : const Color(0x220B0D14)),
                    width: 0.9,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF000000).withValues(
                        alpha: dark
                            ? (_hovered ? 0.48 : 0.30)
                            : (_hovered ? 0.16 : 0.08),
                      ),
                      blurRadius: _hovered ? 28 : 18,
                      offset: Offset(0, _hovered ? 12 : 8),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Refined Moonlit Sapphire Editorial Base + luminous aura
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [widget.gradA, widget.gradB],
                        ),
                      ),
                    ),
                    if (!hasCover)
                      Positioned(
                        right: -18,
                        top: -22,
                        child: IgnorePointer(
                          child: Container(
                            width: 148,
                            height: 148,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  accent.withValues(alpha: 0.34),
                                  accent.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                            alignment: Alignment.center,
                            child: const Icon(
                              CupertinoIcons.music_note_2,
                              size: 56,
                              color: Color(0x28FFFFFF),
                            ),
                          ),
                        ),
                      ),
                    // Full-Bleed Artwork with Subtle Hover Zoom
                    if (hasCover)
                      AnimatedScale(
                        scale: _hovered ? 1.045 : 1.0,
                        duration: PcPrismMotion.stage,
                        curve: PcPrismMotion.easeApple,
                        child: MeluneArtwork(
                          url: widget.coverUrl,
                          size: 460,
                          radius: 0,
                        ),
                      ),
                    // Editorial Atmospheric Scrim
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [0.0, 0.42, 1.0],
                          colors: [
                            Color(0x14080C18),
                            Color(0x38080C18),
                            Color(0xCC080C18),
                          ],
                        ),
                      ),
                    ),
                    // Bottom Translucent Editorial Caption & Frosted Play Orb
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 14,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                        decoration: BoxDecoration(
                          color: const Color(0x6E101524),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: const Color(0x34FFFFFF),
                            width: 0.75,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    widget.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFFFFFFF),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    widget.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xCCFFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: widget.onPlay,
                                child: AnimatedScale(
                                  scale: _hovered ? 1.08 : 1.0,
                                  duration: PcPrismMotion.micro,
                                  curve: PcPrismMotion.easeApple,
                                  child: Container(
                                    width: 36,
                                    height: 36,
                                    decoration: const BoxDecoration(
                                      color: Color(0xF2FFFFFF),
                                      shape: BoxShape.circle,
                                    ),
                                    alignment: Alignment.center,
                                    child: const Icon(
                                      CupertinoIcons.play_fill,
                                      size: 15,
                                      color: Color(0xFF0E1220),
                                    ),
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
            ),
          ],
        ),
      ),
    );
  }
}

class _PcBentoCard extends StatefulWidget {
  const _PcBentoCard({
    required this.icon,
    required this.tint,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_PcBentoCard> createState() => _PcBentoCardState();
}

class _PcBentoCardState extends State<_PcBentoCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hovered ? 1.016 : 1.0,
          duration: PcPrismMotion.micro,
          curve: PcPrismMotion.easeApple,
          child: AnimatedContainer(
            duration: PcPrismMotion.micro,
            curve: PcPrismMotion.easeApple,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _hovered
                  ? (dark ? const Color(0x1EFFFFFF) : const Color(0xECFFFFFF))
                  : (dark ? const Color(0x11FFFFFF) : const Color(0xB8FFFFFF)),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _hovered
                    ? widget.tint.withValues(alpha: dark ? 0.42 : 0.34)
                    : (dark ? const Color(0x1AFFFFFF) : const Color(0x160B0D14)),
                width: 0.8,
              ),
              boxShadow: _hovered
                  ? [
                      BoxShadow(
                        color: const Color(0xFF000000)
                            .withValues(alpha: dark ? 0.24 : 0.08),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: widget.tint.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Icon(widget.icon, size: 18, color: widget.tint),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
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

class _PcSectionHeader extends StatelessWidget {
  const _PcSectionHeader({
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: ApplePalette.label(context),
          ),
        ),
        const Spacer(),
        if (actionLabel != null && onAction != null)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onAction,
              child: Text(
                '$actionLabel ›',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: ApplePalette.accent(context),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PcCompactSongTile extends StatefulWidget {
  const _PcCompactSongTile({required this.song, required this.onTap});
  final Song song;
  final VoidCallback onTap;

  @override
  State<_PcCompactSongTile> createState() => _PcCompactSongTileState();
}

class _PcCompactSongTileState extends State<_PcCompactSongTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: PcPrismMotion.micro,
          curve: PcPrismMotion.easeApple,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered
                ? (dark ? const Color(0x1AFFFFFF) : const Color(0xE8FFFFFF))
                : (dark ? const Color(0x0EFFFFFF) : const Color(0xA6FFFFFF)),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _hovered
                  ? (dark ? const Color(0x28FFFFFF) : const Color(0x1E0B0D14))
                  : (dark ? const Color(0x12FFFFFF) : const Color(0x100B0D14)),
              width: 0.75,
            ),
          ),
          child: Row(
            children: [
              MeluneArtwork(url: widget.song.coverUrl, size: 46, radius: 9),
              const SizedBox(width: 10),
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
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedOpacity(
                opacity: _hovered ? 1.0 : 0.0,
                duration: PcPrismMotion.micro,
                child: AnimatedScale(
                  scale: _hovered ? 1.0 : 0.82,
                  duration: PcPrismMotion.micro,
                  curve: PcPrismMotion.easeApple,
                  child: Icon(
                    CupertinoIcons.play_fill,
                    size: 16,
                    color: ApplePalette.accent(context),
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

class _PcSquareCard extends StatefulWidget {
  const _PcSquareCard({
    required this.coverUrl,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.circular = false,
  });

  final String coverUrl;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool circular;

  @override
  State<_PcSquareCard> createState() => _PcSquareCardState();
}

class _PcSquareCardState extends State<_PcSquareCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment:
              widget.circular ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(
                builder: (_, box) {
                  final dark = ApplePalette.isDark(context);
                  return AnimatedScale(
                    scale: _hovered ? 1.028 : 1.0,
                    duration: PcPrismMotion.micro,
                    curve: PcPrismMotion.easeApple,
                    child: AnimatedContainer(
                      duration: PcPrismMotion.micro,
                      curve: PcPrismMotion.easeApple,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          widget.circular ? box.maxWidth / 2 : 14,
                        ),
                        border: Border.all(
                          color: _hovered
                              ? (dark
                                  ? const Color(0x42FFFFFF)
                                  : const Color(0x320B0D14))
                              : (dark
                                  ? const Color(0x1EFFFFFF)
                                  : const Color(0x140B0D14)),
                          width: 0.85,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF000000).withValues(
                              alpha: dark
                                  ? (_hovered ? 0.42 : 0.22)
                                  : (_hovered ? 0.16 : 0.08),
                            ),
                            blurRadius: _hovered ? 22 : 12,
                            offset: Offset(0, _hovered ? 10 : 5),
                          ),
                        ],
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          MeluneArtwork(
                            url: widget.coverUrl,
                            size: box.maxWidth,
                            radius: 14,
                            circular: widget.circular,
                          ),
                          if (!widget.circular)
                            Positioned(
                              right: 10,
                              bottom: 10,
                              child: IgnorePointer(
                                child: AnimatedOpacity(
                                  opacity: _hovered ? 1.0 : 0.0,
                                  duration: PcPrismMotion.micro,
                                  child: AnimatedScale(
                                    scale: _hovered ? 1.0 : 0.82,
                                    duration: PcPrismMotion.micro,
                                    curve: PcPrismMotion.springPop,
                                    child: Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: const Color(0xEBFFFFFF),
                                        shape: BoxShape.circle,
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0x44000000),
                                            blurRadius: 12,
                                            offset: Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        CupertinoIcons.play_fill,
                                        size: 14,
                                        color: Color(0xFF0E1220),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 7),
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              widget.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
