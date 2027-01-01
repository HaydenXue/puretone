import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/playlist_import_sheet.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';

/// 1:1 Flutter native port of original MELUNE PC `DesktopSidebar.vue`:
/// - Full-height 16px rounded floating island (`220px` expanded / `64px` collapsed)
/// - Section 1: 发现音乐 (主页 / 每日推荐 / 漫游电台 / 排行榜 / 新歌速递)
/// - Section 2: 我的音乐 (资料库 / 本地音乐 / 音乐云盘 / 最近播放 / 听歌档案)
/// - Section 3: 互联工具 (弥音接力 w/ live green status dot)
/// - Section 4: 双分类歌单 (`自建歌单 | 收藏歌单` + 排序/刷新/导入/新建 + 置顶「我喜欢」+ 右键玻璃菜单)
/// - Pinned Footer: 扩展插件 + 偏好设置 (both open full-canvas in center workspace!)
class PcSidebar extends StatelessWidget {
  const PcSidebar({
    super.key,
    required this.pc,
    required this.onCreatePlaylistRequested,
  });

  final PcWorkspaceState pc;
  final VoidCallback onCreatePlaylistRequested;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final connect = MeluneConnectService.instance;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final collapsed = pc.sidebarCollapsed;
    final connectOnline = connect.hostRunning || connect.remoteOnline;

    final favoritePlaylist = app.userPlaylists.where((p) => p.isFavorite).firstOrNull;
    final createdPlaylists = app.userPlaylists
        .where((p) => !p.isFavorite && !p.isCollected)
        .toList();
    final collectedPlaylists = app.userPlaylists
        .where((p) => !p.isFavorite && p.isCollected)
        .toList();

    var activePlaylists =
        pc.playlistSidebarTab == 0 ? createdPlaylists : collectedPlaylists;
    if (pc.playlistSortAlpha) {
      activePlaylists = List<PlaylistSummary>.from(activePlaylists)
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }

    return AnimatedContainer(
      key: const ValueKey('pc_sidebar'),
      duration: PcPrismMotion.panel,
      curve: PcPrismMotion.easeApple,
      width: collapsed ? 66 : 224,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                collapsed ? 8 : 10,
                10,
                collapsed ? 8 : 10,
                8,
              ),
              physics: const BouncingScrollPhysics(),
              children: [
                // 1. Discover Music (collapsible desktop group!)
                if (!collapsed)
                  _SidebarSectionLabel(
                    context.tr('pc.secDiscover', '发现音乐'),
                    collapsed: pc.discoverGroupCollapsed,
                    onToggle: pc.toggleDiscoverGroup,
                  ),
                if (collapsed || !pc.discoverGroupCollapsed) ...[
                  _SidebarNavItem(
                    icon: CupertinoIcons.house_fill,
                    label: context.tr('nav.home', '主页'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.home,
                    onTap: () => pc.goTo(PcRouteKind.home),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.sparkles,
                    label: context.tr('nav.daily', '每日推荐'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.daily,
                    onTap: () => pc.goTo(PcRouteKind.daily),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.dot_radiowaves_left_right,
                    label: context.tr('nav.radio', '漫游电台'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.fm,
                    onTap: () => pc.goTo(PcRouteKind.fm),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.chart_bar_fill,
                    label: context.tr('nav.rankings', '排行榜'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.rankings,
                    onTap: () => pc.goTo(PcRouteKind.rankings),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.flame_fill,
                    label: context.tr('nav.newSongs', '新歌速递'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.newSongs,
                    onTap: () => pc.goTo(PcRouteKind.newSongs),
                  ),
                ],

                const SizedBox(height: 8),

                // 2. My Music (collapsible desktop group!)
                if (!collapsed)
                  _SidebarSectionLabel(
                    context.tr('pc.secMyMusic', '我的音乐'),
                    collapsed: pc.myMusicGroupCollapsed,
                    onToggle: pc.toggleMyMusicGroup,
                  ),
                if (collapsed || !pc.myMusicGroupCollapsed) ...[
                  _SidebarNavItem(
                    icon: CupertinoIcons.music_albums_fill,
                    label: context.tr('nav.library', '资料库'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.library,
                    onTap: () => pc.goTo(PcRouteKind.library),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.folder_fill,
                    label: context.tr('nav.local', '本地音乐'),
                    trailingCount: app.localSongs.isNotEmpty ? app.localSongs.length : null,
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.local,
                    onTap: () => pc.goTo(PcRouteKind.local),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.cloud_fill,
                    label: context.tr('nav.cloud', '音乐云盘'),
                    trailingCount: app.cloudSongs.isNotEmpty ? app.cloudSongs.length : null,
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.cloud,
                    onTap: () => pc.goTo(PcRouteKind.cloud),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.clock_fill,
                    label: context.tr('nav.recent', '最近播放'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.recent,
                    onTap: () => pc.goTo(PcRouteKind.recent),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.graph_circle_fill,
                    label: context.tr('nav.replay', '听歌档案'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.replay,
                    onTap: () => pc.goTo(PcRouteKind.replay),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.link,
                    label: context.tr('nav.connect', '弥音接力'),
                    collapsed: collapsed,
                    active: pc.currentKind == PcRouteKind.connect,
                    statusDotColor: connectOnline ? const Color(0xFF30D158) : null,
                    onTap: () => pc.goTo(PcRouteKind.connect),
                  ),
                ],

                // 3. Installed Extensions Quick Pages (auto-appears whenever user installs plugins!)
                if (app.pluginHub.installed.where((p) => p.enabled).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  if (!collapsed)
                    _SidebarSectionLabel(
                      '已装扩展',
                      collapsed: pc.pluginsGroupCollapsed,
                      onToggle: pc.togglePluginsGroup,
                    ),
                  if (collapsed || !pc.pluginsGroupCollapsed)
                    for (final plugin
                        in app.pluginHub.installed.where((p) => p.enabled))
                      _SidebarNavItem(
                        key: ValueKey('pc_sidebar_plugin_${plugin.manifest.id}'),
                        icon: resolvePluginVisual(plugin.manifest).icon,
                        label: plugin.manifest.name,
                        collapsed: collapsed,
                        active: pc.currentKind == PcRouteKind.pluginPage &&
                            pc.currentRoute.pluginId == plugin.manifest.id,
                        onTap: () => pc.openPluginPage(plugin.manifest.id),
                      ),
                ],

                if (!collapsed) ...[
                  const SizedBox(height: 10),
                  // 4. Dual-Tab Playlists Section Header + Toolbar
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            context.tr('pc.playlists', '歌单'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                        ),
                        _MiniToolBtn(
                          icon: CupertinoIcons.arrow_up_arrow_down,
                          active: pc.playlistSortAlpha,
                          onTap: pc.togglePlaylistSortAlpha,
                        ),
                        _MiniToolBtn(
                          icon: CupertinoIcons.refresh,
                          onTap: () => unawaited(app.refreshHomeData()),
                        ),
                        _MiniToolBtn(
                          icon: CupertinoIcons.arrow_down_doc,
                          onTap: () => showPlaylistImportSheet(context),
                        ),
                        _MiniToolBtn(
                          icon: CupertinoIcons.plus,
                          onTap: onCreatePlaylistRequested,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  // 自建歌单 | 收藏歌单 sliding glass pill segmented switch
                  Container(
                    height: 30,
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      color: dark
                          ? const Color(0x16FFFFFF)
                          : const Color(0x0E0B0D14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: dark
                            ? const Color(0x14FFFFFF)
                            : const Color(0x0D0B0D14),
                        width: 0.6,
                      ),
                    ),
                    child: Stack(
                      children: [
                        AnimatedAlign(
                          alignment: pc.playlistSidebarTab == 0
                              ? Alignment.centerLeft
                              : Alignment.centerRight,
                          duration: PcPrismMotion.pill,
                          curve: PcPrismMotion.easeApple,
                          child: FractionallySizedBox(
                            widthFactor: 0.5,
                            heightFactor: 1.0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: dark
                                    ? const Color(0x2EFFFFFF)
                                    : const Color(0xF5FFFFFF),
                                borderRadius: BorderRadius.circular(7.5),
                                border: Border.all(
                                  color: dark
                                      ? const Color(0x22FFFFFF)
                                      : const Color(0x120B0D14),
                                  width: 0.6,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF000000)
                                        .withValues(alpha: dark ? 0.22 : 0.07),
                                    blurRadius: 7,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            for (final t in [
                              (0, '${context.tr('pc.created', '自建')} (${createdPlaylists.length})'),
                              (1, '${context.tr('pc.collected', '收藏')} (${collectedPlaylists.length})'),
                            ])
                              Expanded(
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => pc.setPlaylistSidebarTab(t.$1),
                                    child: Center(
                                      child: Text(
                                        t.$2,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: pc.playlistSidebarTab == t.$1
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: pc.playlistSidebarTab == t.$1
                                              ? ApplePalette.label(context)
                                              : ApplePalette.secondaryLabel(context),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),

                  // Always-Pinned "我喜欢的音乐" at the top of 我的歌单 (Fixes #143!)
                  _SidebarPlaylistTile(
                    key: const ValueKey('pc_sidebar_favorites_tile'),
                    title: context.tr('pc.myFavorites', '我喜欢的音乐'),
                    count: favoritePlaylist?.songCount ?? app.favoriteSongCount,
                    isFavoriteHero: true,
                    coverUrl: favoritePlaylist?.coverUrl ?? '',
                    active: favoritePlaylist != null &&
                        pc.currentKind == PcRouteKind.playlist &&
                        pc.currentRoute.playlist?.globalCollectionId ==
                            favoritePlaylist.globalCollectionId,
                    onTap: () {
                      if (favoritePlaylist != null) {
                        pc.openPlaylist(favoritePlaylist);
                      } else {
                        pc.goTo(PcRouteKind.library);
                      }
                    },
                    onSecondaryTap: favoritePlaylist == null
                        ? null
                        : (pos) => _openPlaylistMenu(
                              context,
                              app,
                              favoritePlaylist,
                              pos,
                            ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: AppleHairline(),
                  ),

                  // Local custom multi-source playlists when on 自建 tab
                  if (pc.playlistSidebarTab == 0)
                    for (final lp in app.localCustomPlaylists)
                      _SidebarPlaylistTile(
                        title: lp.name,
                        count: lp.songs.length,
                        coverUrl: lp.coverUrl,
                        active: pc.currentKind == PcRouteKind.playlist &&
                            pc.currentRoute.localPlaylist?.id == lp.id,
                        onTap: () => pc.openLocalPlaylist(lp),
                        onSecondaryTap: (pos) => pc.showContextMenu(
                          PcContextMenuRequest(
                            position: pos,
                            headerTitle: lp.name,
                            headerSubtitle: '本地多源歌单 · ${lp.songs.length} 首',
                            items: [
                              PcContextMenuItem(
                                label: '播放全部',
                                icon: CupertinoIcons.play_fill,
                                onTap: () {
                                  if (lp.songs.isNotEmpty) app.playQueue(lp.songs, 0);
                                },
                              ),
                              PcContextMenuItem(
                                label: '随机播放',
                                icon: CupertinoIcons.shuffle,
                                onTap: () {
                                  if (lp.songs.isNotEmpty) {
                                    app.playQueue(lp.songs, 0, shuffle: true);
                                  }
                                },
                                dividerAfter: true,
                              ),
                              PcContextMenuItem(
                                label: '删除本地歌单',
                                icon: CupertinoIcons.trash,
                                destructive: true,
                                onTap: () => unawaited(app.deleteLocalCustomPlaylist(lp.id)),
                              ),
                            ],
                          ),
                        ),
                      ),

                  // Cloud Created / Collected Playlists
                  for (final pl in activePlaylists)
                    _SidebarPlaylistTile(
                      title: pl.name,
                      count: pl.songCount,
                      coverUrl: pl.coverUrl,
                      active: pc.currentKind == PcRouteKind.playlist &&
                          pc.currentRoute.playlist?.globalCollectionId ==
                              pl.globalCollectionId,
                      onTap: () => pc.openPlaylist(pl),
                      onSecondaryTap: (pos) => _openPlaylistMenu(context, app, pl, pos),
                    ),
                ],
              ],
            ),
          ),

          // Pinned Footer: 扩展插件 + 偏好设置 (never overlaps center PlayerDock!)
          const AppleHairline(),
          Padding(
            padding: EdgeInsets.fromLTRB(collapsed ? 8 : 10, 6, collapsed ? 8 : 10, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SidebarNavItem(
                  icon: CupertinoIcons.cube_box_fill,
                  label: context.tr('nav.plugins', '扩展插件'),
                  trailingCount: app.pluginHub.installed.where((p) => p.enabled).length,
                  collapsed: collapsed,
                  active: pc.currentKind == PcRouteKind.plugins,
                  onTap: () => pc.goTo(PcRouteKind.plugins),
                ),
                _SidebarNavItem(
                  icon: CupertinoIcons.gear_solid,
                  label: context.tr('nav.settings', '偏好设置'),
                  collapsed: collapsed,
                  active: pc.currentKind == PcRouteKind.settings,
                  statusDotColor: app.pluginHub.availableUpdatesCount > 0 ? accent : null,
                  onTap: () => pc.goTo(PcRouteKind.settings),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openPlaylistMenu(
    BuildContext context,
    MeluneAppState app,
    PlaylistSummary pl,
    Offset pos,
  ) {
    pc.showContextMenu(
      PcContextMenuRequest(
        position: pos,
        headerTitle: pl.name,
        headerSubtitle: '${pl.songCount} 首曲目',
        items: [
          PcContextMenuItem(
            label: '打开歌单',
            icon: CupertinoIcons.music_note_list,
            onTap: () => pc.openPlaylist(pl),
          ),
          PcContextMenuItem(
            label: '立即播放全部',
            icon: CupertinoIcons.play_fill,
            onTap: () async {
              final tracks = await app.loadPlaylistSongsCached(pl);
              if (tracks.isNotEmpty) unawaited(app.playQueue(tracks, 0));
            },
          ),
          PcContextMenuItem(
            label: '随机播放',
            icon: CupertinoIcons.shuffle,
            onTap: () async {
              final tracks = await app.loadPlaylistSongsCached(pl);
              if (tracks.isNotEmpty) unawaited(app.playQueue(tracks, 0, shuffle: true));
            },
            dividerAfter: true,
          ),
          PcContextMenuItem(
            label: '云端强制刷新',
            icon: CupertinoIcons.refresh,
            onTap: () async {
              await app.loadPlaylistSongsCached(pl, forceRefresh: true);
              app.showToast('已同步「${pl.name}」最新曲目');
            },
          ),
        ],
      ),
    );
  }
}

class _SidebarSectionLabel extends StatelessWidget {
  const _SidebarSectionLabel(
    this.title, {
    this.collapsed = false,
    this.onToggle,
  });

  final String title;
  final bool collapsed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(8, 1, 6, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.45,
                color: ApplePalette.tertiaryLabel(context),
              ),
            ),
          ),
          if (onToggle != null)
            AnimatedRotation(
              turns: collapsed ? -0.25 : 0.0,
              duration: PcPrismMotion.micro,
              curve: PcPrismMotion.easeApple,
              child: Icon(
                CupertinoIcons.chevron_down,
                size: 10.5,
                color:
                    ApplePalette.tertiaryLabel(context).withValues(alpha: 0.72),
              ),
            ),
        ],
      ),
    );
    if (onToggle == null) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        child: row,
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.collapsed,
    required this.active,
    required this.onTap,
    this.trailingCount,
    this.statusDotColor,
  });

  final IconData icon;
  final String label;
  final bool collapsed;
  final bool active;
  final VoidCallback onTap;
  final int? trailingCount;
  final Color? statusDotColor;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    final bg = widget.active
        ? accent.withValues(alpha: dark ? 0.20 : 0.14)
        : (_hovered
            ? (dark ? const Color(0x14FFFFFF) : const Color(0x0D0B0D14))
            : const Color(0x00000000));
    final fg = widget.active ? accent : ApplePalette.label(context);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: PcPrismMotion.micro,
          curve: PcPrismMotion.easeApple,
          height: 31,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: EdgeInsets.symmetric(horizontal: widget.collapsed ? 0 : 9),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(9.5),
            border: Border.all(
              color: widget.active
                  ? accent.withValues(alpha: dark ? 0.32 : 0.24)
                  : const Color(0x00000000),
              width: 0.75,
            ),
          ),
          alignment: widget.collapsed ? Alignment.center : Alignment.centerLeft,
          child: widget.collapsed
              ? Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(widget.icon, size: 17, color: fg),
                    if (widget.statusDotColor != null)
                      Positioned(
                        right: -3,
                        top: -2,
                        child: Container(
                          width: 6.5,
                          height: 6.5,
                          decoration: BoxDecoration(
                            color: widget.statusDotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                )
              : Row(
                  children: [
                    Icon(widget.icon, size: 15.5, color: fg),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: widget.active ? FontWeight.w700 : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ),
                    if (widget.statusDotColor != null)
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: widget.statusDotColor,
                          shape: BoxShape.circle,
                        ),
                      )
                    else if (widget.trailingCount != null && widget.trailingCount! > 0)
                      Text(
                        '${widget.trailingCount}',
                        style: TextStyle(
                          fontSize: 11,
                          color: ApplePalette.tertiaryLabel(context),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _SidebarPlaylistTile extends StatefulWidget {
  const _SidebarPlaylistTile({
    super.key,
    required this.title,
    required this.count,
    required this.coverUrl,
    required this.active,
    required this.onTap,
    this.onSecondaryTap,
    this.isFavoriteHero = false,
  });

  final String title;
  final int count;
  final String coverUrl;
  final bool active;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onSecondaryTap;
  final bool isFavoriteHero;

  @override
  State<_SidebarPlaylistTile> createState() => _SidebarPlaylistTileState();
}

class _SidebarPlaylistTileState extends State<_SidebarPlaylistTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: widget.onSecondaryTap == null
            ? null
            : (d) => widget.onSecondaryTap!(d.globalPosition),
        child: AnimatedContainer(
          duration: PcPrismMotion.micro,
          curve: PcPrismMotion.easeApple,
          height: 34,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: widget.active
                ? accent.withValues(alpha: dark ? 0.18 : 0.12)
                : (_hovered
                    ? (dark ? const Color(0x14FFFFFF) : const Color(0x0D0B0D14))
                    : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(9.5),
            border: Border.all(
              color: widget.active
                  ? accent.withValues(alpha: dark ? 0.28 : 0.20)
                  : const Color(0x00000000),
              width: 0.7,
            ),
          ),
          child: Row(
            children: [
              if (widget.isFavoriteHero)
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFFF375F), Color(0xFFFF2D55)],
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    CupertinoIcons.heart_fill,
                    size: 12,
                    color: Color(0xFFFFFFFF),
                  ),
                )
              else
                MeluneArtwork(url: widget.coverUrl, size: 24, radius: 6),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: widget.active ? FontWeight.w700 : FontWeight.w500,
                    color: widget.active ? accent : ApplePalette.label(context),
                  ),
                ),
              ),
              if (widget.count > 0)
                Text(
                  '${widget.count}',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniToolBtn extends StatelessWidget {
  const _MiniToolBtn({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            icon,
            size: 13,
            color: active
                ? ApplePalette.accent(context)
                : ApplePalette.tertiaryLabel(context),
          ),
        ),
      ),
    );
  }
}
