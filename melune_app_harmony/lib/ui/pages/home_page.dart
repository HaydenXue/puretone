import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/pages/discover_subpages.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_workshop_sheet.dart';
import 'package:melune_v3/ui/sheets/output_device_hub_sheet.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:melune_v3/ui/widgets/vyrbe_home_backdrop.dart';
import 'package:prism_ui/prism_ui.dart';

/// Pure Apple Music iOS 26 / 27 `主页` (Home Magazine Editorial):
/// - Zero-hairline feathered top header + Real User Avatar Orb
/// - Top horizontal source-workspace pill bar when active workspace plugins exist
/// - Compact 196dp editorial posters (`每日推荐` / `私人漫游` / `关注歌手新歌雷达`)
/// - Customizable Quick Hub & Extensions (horizontal rail or 2-column grid, full-hide capable)
/// - `最近播放` -> `本地多源歌单` (when non-empty) -> `我的歌单` -> `关注歌手新作` / `新歌速递`
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.bottomInset,
    required this.onJumpToBrowse,
    this.compactEmbedded = false,
    this.hideHeaderAvatar = false,
  });

  final double bottomInset;
  final VoidCallback onJumpToBrowse;
  final bool compactEmbedded;
  final bool hideHeaderAvatar;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _compactAlpha = ValueNotifier<double>(0.0);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final a = ((_scroll.offset - 22.0) / 36.0).clamp(0.0, 1.0);
      if ((a - _compactAlpha.value).abs() > 0.015) {
        _compactAlpha.value = a;
      }
    });
    // 冷启动直接落在主页时，歌单卡要用「首曲封面」，这里补一次探测
    // （refreshHomeData 也会调，这里只是兜住「先画卡、后拿列表」的时序）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      app.hydratePlaylistCovers();
      // 主页四个分区（为你精选 / 最近播放 / 我的歌单 / 关注歌手新作）全部依赖
      // refreshHomeData 的数据；冷启那次如果失败了，进来再补一次，避免主页一直是空骨架。
      if (app.isLoggedIn &&
          app.dailySongs.isEmpty &&
          app.userPlaylists.isEmpty) {
        app.refreshHomeData();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _compactAlpha.dispose();
    super.dispose();
  }

  void _showSourceWorkspacePicker(
    BuildContext context,
    List<InstalledMelunePlugin> sourcePlugins,
  ) {
    MeluneNativeSystem.instance.haptic('selection');
    showCompactSheet<void>(
      context: context,
      builder: (ctx) => AppleGlassSheetSurface(
        compact: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            10,
            18,
            MediaQuery.paddingOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppleSheetGrabber(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '切换音源与曲库工作区',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: ApplePalette.label(ctx),
                          ),
                        ),
                        Text(
                          '在默认曲库与已安装的插件数据源之间快速切换',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ApplePalette.secondaryLabel(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.xmark,
                    size: 32,
                    iconSize: 14,
                    onTap: () => Navigator.of(ctx).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(ctx),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ApplePalette.cardBorder(ctx)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    AppleSpringTap(
                      pressedScale: 0.985,
                      onTap: () => Navigator.of(ctx).maybePop(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: ApplePalette.accent(ctx),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                CupertinoIcons.music_note_2,
                                size: 17,
                                color: ApplePalette.accentForeground(ApplePalette.accent(ctx)),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '默认曲库',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(ctx),
                                    ),
                                  ),
                                  Text(
                                    '弥音原生主页、酷狗曲库与红心云盘',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ApplePalette.secondaryLabel(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              CupertinoIcons.checkmark_circle_fill,
                              size: 19,
                              color: ApplePalette.accent(ctx),
                            ),
                          ],
                        ),
                      ),
                    ),
                    for (final sp in sourcePlugins) ...[
                      const AppleHairline(indent: 59),
                      AppleSpringTap(
                        pressedScale: 0.985,
                        onTap: () {
                          Navigator.of(ctx).maybePop();
                          Navigator.of(context).push(
                            appleSlideRoute(PluginPanelPage(plugin: sp)),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              Builder(
                                builder: (_) {
                                  final v = resolvePluginVisual(sp.manifest);
                                  return Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: v.gradient,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(
                                      v.icon,
                                      size: 17,
                                      color: Colors.white,
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      sp.manifest.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: ApplePalette.label(ctx),
                                      ),
                                    ),
                                    Text(
                                      sp.badgeText.isNotEmpty
                                          ? sp.badgeText
                                          : (sp.manifest.tagline.isNotEmpty
                                              ? sp.manifest.tagline
                                              : '已安装扩展音源'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: ApplePalette.secondaryLabel(ctx),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                CupertinoIcons.chevron_right,
                                size: 15,
                                color: ApplePalette.tertiaryLabel(ctx),
                              ),
                            ],
                          ),
                        ),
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

  String _greeting(MeluneAppState app) {
    final h = DateTime.now().hour;
    final base = h >= 5 && h < 12
        ? '早上好'
        : h >= 12 && h < 18
            ? '下午好'
            : '晚上好';
    final nick = app.account?.nickname.trim() ?? '';
    return nick.isNotEmpty ? '$base · $nick' : base;
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    final dailyCover = app.dailySongs.isNotEmpty
        ? app.dailySongs.first.coverUrl
        : (app.newSongs.isNotEmpty ? app.newSongs.first.coverUrl : '');
    final fmCover = app.recentPlays.isNotEmpty
        ? app.recentPlays.first.coverUrl
        : (app.newSongs.length > 2
            ? app.newSongs[2].coverUrl
            : (app.dailySongs.length > 1 ? app.dailySongs[1].coverUrl : ''));
    final radarCover = app.followNewSongs.isNotEmpty
        ? app.followNewSongs.first.coverUrl
        : (app.newSongs.length > 1
            ? app.newSongs[1].coverUrl
            : (app.rankCharts.isNotEmpty ? app.rankCharts.first.coverUrl : ''));

    final workspacePlugins = app.pluginHub.activeWorkspacePlugins;
    final sourcePlugins = <InstalledMelunePlugin>[
      ...workspacePlugins,
      for (final p in app.pluginHub.activePanelPlugins)
        if (!workspacePlugins.any((w) => w.manifest.id == p.manifest.id) &&
            (p.hasAudioResolver || p.hasSearchProvider || p.manifest.normalizedCategory == 'source'))
          p,
    ];
    final pinnedPlugins = app.pluginHub.pinnedPlugins;
    final shortcutEntries = _HomeQuickHubGrid.buildAllEntries(
      context,
      app,
      pinnedPlugins,
    );
    final allShortcutsHidden = shortcutEntries.isNotEmpty &&
        shortcutEntries.every((e) => app.hiddenHomeShortcuts.contains(e.id));
    final localPlaylists = app.localCustomPlaylists;
    final feedSongs =
        app.followNewSongs.isNotEmpty ? app.followNewSongs : app.newSongs;
    final feedTitle = app.followNewSongs.isNotEmpty ? '关注歌手新作' : '新歌速递';

    return Stack(
      children: [
        // Vyrbe 式主页背景：模糊封面 + 亮度驱动的动态遮罩（实验，可在外观里关掉）
        if (app.vyrbePaletteEnabled && app.currentSong != null)
          Positioned.fill(
            key: const ValueKey('vyrbe_home_backdrop'),
            child: VyrbeHomeBackdrop(
              coverUrl: app.activeDisplayCoverUrl,
              avgLuma: app.coverAvgLuma,
              tint: app.activeSeedColorFor(context.colorScheme.brightness),
              canvasColor: ApplePalette.canvas(context),
              dark: ApplePalette.isDark(context),
            ),
          ),
        CustomScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                0,
                widget.compactEmbedded ? 12.0 : topPad + 54,
                0,
                widget.bottomInset,
              ),
              sliver: SliverList.list(
                children: [
                  if (!widget.compactEmbedded) ...[
                    // Apple Large Title + Greeting (zero full-page rebuild on scroll!)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _compactAlpha,
                        builder: (_, alpha, child) => Opacity(
                          opacity: meluneBigTitleOpacity(alpha),
                          child: child,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _greeting(app),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Text(
                                  '主页',
                                  style: TextStyle(
                                    fontSize: 34,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.9,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                if (sourcePlugins.any((p) => p.pinned)) ...[
                                  const SizedBox(width: 10),
                                  AppleGlassPillButton(
                                    icon: CupertinoIcons.chevron_down,
                                    label: '默认曲库',
                                    height: 30,
                                    horizontalPadding: 11,
                                    fontSize: 12,
                                    onTap: () => _showSourceWorkspacePicker(
                                      context,
                                      sourcePlugins.where((p) => p.pinned).toList(),
                                    ),
                                  ),
                                ],
                                if (allShortcutsHidden) ...[
                                  const Spacer(),
                                  AppleGlassCircleButton(
                                    key: const ValueKey(
                                      'home_restore_shortcuts_btn',
                                    ),
                                    icon: CupertinoIcons.slider_horizontal_3,
                                    size: 30,
                                    iconSize: 14,
                                    onTap: () =>
                                        _HomeQuickHubGrid.openCustomizeSheet(
                                      context,
                                      app,
                                      shortcutEntries,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),

                  // Compact Guest Welcome Banner (ONLY after persisted auth hydration completes — Fixes #139!)
                  if (app.authHydrated && !app.isLoggedIn) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: ApplePalette.cardBorder(context),
                            width: 0.6,
                          ),
                        ),
                        child: Row(
                          children: [
                            const MeluneBrandMark(size: 40),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '登录酷狗账号',
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '解锁每日推荐、云端歌单与音乐云盘',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color:
                                          ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            AppleGlassPillButton(
                              label: '登录',
                              height: 34,
                              horizontalPadding: 16,
                              fontSize: 13.5,
                              accentFill: true,
                              onTap: () => showLoginSheet(context),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],

                  // Section 1: Compact 196dp Apple Music Editorial Top Picks (Issue #160)
                  SizedBox(
                    height: 196,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      physics: const BouncingScrollPhysics(),
                      children: [
                        _AppleTopPickPoster(
                          kicker: '每日专属 MIX',
                          title: '每日推荐',
                          subtitle: app.dailySongs.isNotEmpty
                              ? '${app.dailySongs.length} 首根据你的口味更新'
                              : (app.isLoggedIn
                                  ? '正在同步每日推荐…'
                                  : '登录解锁每日个性歌单'),
                          coverUrl: dailyCover,
                          gradA: const Color(0xFFFA2D48),
                          gradB: const Color(0xFF7B2CBF),
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(const DailyRecommendPage()),
                          ),
                          onPlay: () {
                            if (app.dailySongs.isNotEmpty) {
                              app.playQueue(app.dailySongs, 0);
                            } else if (!app.isLoggedIn) {
                              showLoginSheet(context);
                            } else {
                              app.refreshHomeData();
                            }
                          },
                        ),
                        const SizedBox(width: 12),
                        _AppleTopPickPoster(
                          kicker: 'MELUNE RADIO',
                          title: '私人漫游',
                          subtitle: '无限红心电台 · 懂你所听',
                          coverUrl: fmCover,
                          gradA: const Color(0xFF0A84FF),
                          gradB: const Color(0xFF00C7BE),
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(const PersonalFmCenterPage()),
                          ),
                          onPlay: () => app.playPersonalFm(mode: 'normal'),
                        ),
                        const SizedBox(width: 12),
                        _AppleTopPickPoster(
                          kicker: app.followNewSongs.isNotEmpty
                              ? '关注歌手雷达'
                              : '热门风向标',
                          title: app.followNewSongs.isNotEmpty
                              ? '关注歌手新歌'
                              : (app.rankCharts.isNotEmpty
                                  ? app.rankCharts.first.name
                                  : '发现新声'),
                          subtitle: app.followNewSongs.isNotEmpty
                              ? '${app.followNewSongs.first.artist} · ${app.followNewSongs.first.title}'
                              : (app.rankCharts.isNotEmpty &&
                                      app.rankCharts.first.previewSongs
                                          .isNotEmpty
                                  ? app.rankCharts.first.previewSongs.first
                                  : '官方实时热播榜'),
                          coverUrl: radarCover,
                          gradA: const Color(0xFFFF6B35),
                          gradB: const Color(0xFFE63946),
                          onTap: () {
                            if (app.followNewSongs.isNotEmpty) {
                              Navigator.of(context).push(
                                appleSlideRoute(const FollowNewSongsPage()),
                              );
                            } else if (app.rankCharts.isNotEmpty) {
                              Navigator.of(context).push(
                                appleSlideRoute(
                                  RankDetailPage(chart: app.rankCharts.first),
                                ),
                              );
                            } else {
                              widget.onJumpToBrowse();
                            }
                          },
                          onPlay: () {
                            if (app.followNewSongs.isNotEmpty) {
                              app.playQueue(app.followNewSongs, 0);
                            } else {
                              widget.onJumpToBrowse();
                            }
                          },
                        ),
                      ],
                    ),
                  ),

                  // Customizable Quick Hub & Extensions (Horizontal / Grid + Full-Hide — Issues #149, #160)
                  _HomeQuickHubGrid(
                    app: app,
                    allEntries: shortcutEntries,
                  ),

                  const SizedBox(height: 22),

                  // Section 2: Recently Played Heavy Rotation
                  if (app.recentPlays.isNotEmpty) ...[
                    _AppleSectionHeader(
                      title: '最近播放',
                      onTap: () => Navigator.of(context).push(
                        appleSlideRoute(const RecentPlaysPage()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 196,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: app.recentPlays.take(12).length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (context, idx) {
                          final song = app.recentPlays[idx];
                          return AppleSpringTap(
                            onTap: () => app.playQueue(app.recentPlays, idx),
                            onLongPress: () =>
                                showSongActionSheet(context, song),
                            child: SizedBox(
                              width: 142,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MeluneArtwork(
                                    url: song.coverUrl,
                                    size: 142,
                                    radius: 14,
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 1.5),
                                  Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color:
                                          ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],

                  // Compact Local Multi-Source Playlists Shelf (when non-empty)
                  if (localPlaylists.isNotEmpty) ...[
                    const _AppleSectionHeader(title: '本地多源歌单'),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 184,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: localPlaylists.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (context, idx) {
                          final lp = localPlaylists[idx];
                          final summary = lp.toSummary();
                          return AppleSpringTap(
                            onTap: () => Navigator.of(context).push(
                              appleSlideRoute(
                                PlaylistDetailPage(playlist: summary),
                              ),
                            ),
                            child: SizedBox(
                              width: 132,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MeluneArtwork(
                                    url: app.coverForPlaylist(summary),
                                    size: 132,
                                    radius: 14,
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    lp.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 1.5),
                                  Text(
                                    '${lp.songs.length} 首 · 本地多源',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color:
                                          ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],

                  // Section 3: My Cloud Playlists
                  if (app.userPlaylists.isNotEmpty) ...[
                    const _AppleSectionHeader(title: '我的歌单'),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 198,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: app.userPlaylists.take(12).length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (context, idx) {
                          final pl = app.userPlaylists[idx];
                          return AppleSpringTap(
                            onTap: () => Navigator.of(context).push(
                              appleSlideRoute(PlaylistDetailPage(playlist: pl)),
                            ),
                            child: SizedBox(
                              width: 142,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MeluneArtwork(
                                    // 歌单卡封面取「歌单内第一首歌」，不拿账户头像顶。
                                    url: app.coverForPlaylist(pl),
                                    size: 142,
                                    radius: 14,
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    pl.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 1.5),
                                  Text(
                                    '${pl.songCount} 首歌曲',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color:
                                          ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],

                  // Section 4: Followed Artists New Releases / New Songs Feed
                  if (feedSongs.isNotEmpty) ...[
                    _AppleSectionHeader(
                      title: feedTitle,
                      onTap: widget.onJumpToBrowse,
                    ),
                    const SizedBox(height: 6),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final visible = feedSongs.take(8).toList();
                        if (constraints.maxWidth >= 700) {
                          final rows = <Widget>[];
                          for (var i = 0; i < visible.length; i += 2) {
                            final left = visible[i];
                            final right = i + 1 < visible.length ? visible[i + 1] : null;
                            rows.add(
                              Row(
                                children: [
                                  Expanded(
                                    child: MeluneTrackRow(
                                      song: left,
                                      isPlaying: app.currentSong?.hash == left.hash &&
                                          left.hash.isNotEmpty,
                                      onTap: () => app.playQueue(feedSongs, i),
                                      onMoreTap: () =>
                                          showSongActionSheet(context, left),
                                      showDivider: i + 2 < visible.length,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: right != null
                                        ? MeluneTrackRow(
                                            song: right,
                                            isPlaying: app.currentSong?.hash == right.hash &&
                                                right.hash.isNotEmpty,
                                            onTap: () => app.playQueue(feedSongs, i + 1),
                                            onMoreTap: () =>
                                                showSongActionSheet(context, right),
                                            showDivider: i + 2 < visible.length,
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            );
                          }
                          return Column(children: rows);
                        }
                        return Column(
                          children: [
                            for (var i = 0; i < visible.length; i++)
                              MeluneTrackRow(
                                song: visible[i],
                                isPlaying: app.currentSong?.hash == visible[i].hash &&
                                    visible[i].hash.isNotEmpty,
                                onTap: () => app.playQueue(feedSongs, i),
                                onMoreTap: () =>
                                    showSongActionSheet(context, visible[i]),
                                showDivider: i < visible.length - 1,
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),

        // Zero-Hairline iOS 26 Feathered Header + Real User Avatar Orb
        if (!widget.compactEmbedded)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ValueListenableBuilder<double>(
              valueListenable: _compactAlpha,
              builder: (_, alpha, _) => AppleFeatheredHeader(
                compactAlpha: alpha,
                title: '主页',
                trailing: widget.hideHeaderAvatar
                    ? null
                    : MeluneAvatarOrb(
                        onTap: () => showAccountSettingsSheet(context),
                      ),
              ),
            ),
          ),
      ],
    );
  }
}

class _AppleSectionHeader extends StatelessWidget {
  const _AppleSectionHeader({required this.title, this.onTap});
  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: ApplePalette.label(context),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(
                CupertinoIcons.chevron_right,
                size: 18,
                color: ApplePalette.tertiaryLabel(context),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
class _AppleTopPickPoster extends StatelessWidget {
  const _AppleTopPickPoster({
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
  Widget build(BuildContext context) {
    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.96,
      child: SizedBox(
        width: 196,
        height: 196,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [gradA, gradB],
                  ),
                ),
              ),
              if (coverUrl.isNotEmpty)
                Positioned.fill(
                  child: MeluneArtwork(url: coverUrl, size: 200, radius: 0),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.34, 0.70, 1.0],
                    colors: [
                      const Color(0x52000000),
                      gradA.withValues(alpha: 0.12),
                      gradB.withValues(alpha: 0.76),
                      const Color(0xE608080C),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kicker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: Color(0xDBFFFFFF),
                      ),
                    ),
                    const Spacer(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.35,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  height: 1.22,
                                  color: Color(0xCCFFFFFF),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassCircleButton(
                          icon: CupertinoIcons.play_fill,
                          size: 34,
                          iconSize: 15.5,
                          onArtwork: true,
                          onTap: onPlay,
                        ),
                      ],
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

class _HomeShortcutEntry {
  const _HomeShortcutEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.gradient,
    required this.onTap,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> gradient;
  final VoidCallback onTap;
}

/// Customizable Quick Hub & Extensions Section for Mobile Home (Issues #149, #160):
/// Merges built-in high-frequency shortcuts (弥音接力 / 音效均衡 / 歌词工坊 / 听歌档案)
/// with installed enabled plugins, supports horizontal rail vs 2-column grid layout,
/// custom drag-reordering, and true full-hide (`SizedBox.shrink()`) when all items are hidden.
class _HomeQuickHubGrid extends StatelessWidget {
  const _HomeQuickHubGrid({
    required this.app,
    required this.allEntries,
  });

  final MeluneAppState app;
  final List<_HomeShortcutEntry> allEntries;

  static List<_HomeShortcutEntry> buildAllEntries(
    BuildContext context,
    MeluneAppState app,
    List<InstalledMelunePlugin> pinnedPlugins,
  ) {
    final entries = <_HomeShortcutEntry>[
      _HomeShortcutEntry(
        id: 'builtin:connect',
        title: '弥音接力',
        subtitle: '多端无缝流转与投屏',
        icon: CupertinoIcons.dot_radiowaves_left_right,
        gradient: const [Color(0xFF3A66E0), Color(0xFF5D3FD3)],
        onTap: () => showOutputDeviceHubSheet(context),
      ),
      _HomeShortcutEntry(
        id: 'builtin:audio_fx',
        title: '音效与均衡',
        subtitle: app.activeSongEffectId != 'off' ? '已启用曲目音效' : 'AutoEQ · 空间音频',
        icon: CupertinoIcons.slider_horizontal_3,
        gradient: const [Color(0xFF0A84FF), Color(0xFF00C7BE)],
        onTap: () => showAudioEffectSheet(context),
      ),
      _HomeShortcutEntry(
        id: 'builtin:lyric_workshop',
        title: '歌词工坊',
        subtitle: app.amllLyricPurify ? '逐字净化 · 样式排版' : '字号 · 模糊 · 翻译',
        icon: CupertinoIcons.textformat,
        gradient: const [Color(0xFF7B2CBF), Color(0xFFE63946)],
        onTap: () => showLyricWorkshopSheet(context),
      ),
      _HomeShortcutEntry(
        id: 'builtin:replay',
        title: '听歌档案',
        subtitle: '累计 ${app.totalListenSeconds ~/ 60} 分钟',
        icon: CupertinoIcons.graph_circle_fill,
        gradient: const [Color(0xFFFF6B35), Color(0xFFFF9F0A)],
        onTap: () => showAccountSettingsSheet(context, initialTab: 0),
      ),
    ];

    for (final p in pinnedPlugins) {
      final visual = resolvePluginVisual(p.manifest);
      entries.add(
        _HomeShortcutEntry(
          id: 'plugin:${p.manifest.id}',
          title: p.manifest.name,
          subtitle: p.badgeText.isNotEmpty
              ? p.badgeText
              : (p.manifest.tagline.isNotEmpty ? p.manifest.tagline : '已装扩展插件'),
          icon: visual.icon,
          gradient: visual.gradient,
          onTap: () => Navigator.of(context).push(
            appleSlideRoute(PluginPanelPage(plugin: p)),
          ),
        ),
      );
    }
    return entries;
  }

  static void openCustomizeSheet(
    BuildContext context,
    MeluneAppState app,
    List<_HomeShortcutEntry> allEntries,
  ) {
    final map = {for (final e in allEntries) e.id: e};
    final allIds = allEntries.map((e) => e.id).toList();
    showCompactSheet<void>(
      context: context,
      detents: const [0.68, 0.90],
      builder: (ctx) => ListenableBuilder(
        listenable: app,
        builder: (c, _) {
          final orderedIds = app.resolvedHomeShortcutIds(allIds);
          final dark = ApplePalette.isDark(c);
          return AppleGlassSheetSurface(
            key: const ValueKey('home_shortcuts_customize_sheet'),
            maxHeightFactor: 0.90,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 10),
                const AppleSheetGrabber(),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '自定义主页快捷入口',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: ApplePalette.label(c),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '按住左侧手柄拖拽排序，或使用右侧箭头微调与显隐',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: ApplePalette.secondaryLabel(c),
                              ),
                            ),
                          ],
                        ),
                      ),
                      AppleGlassPillButton(
                        label: '重置',
                        height: 30,
                        horizontalPadding: 11,
                        fontSize: 11.5,
                        onTap: app.resetHomeShortcuts,
                      ),
                      const SizedBox(width: 6),
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.xmark,
                        size: 30,
                        iconSize: 13.5,
                        onTap: () => Navigator.of(c).maybePop(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: AppleGlassPillButton(
                          key: const ValueKey('home_shortcuts_layout_horizontal'),
                          icon: CupertinoIcons.rectangle_split_3x1,
                          label: '横向滑动',
                          height: 32,
                          horizontalPadding: 12,
                          fontSize: 12,
                          accentFill: app.homeShortcutsLayout == 'horizontal',
                          onTap: () => app.setHomeShortcutsLayout('horizontal'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppleGlassPillButton(
                          key: const ValueKey('home_shortcuts_layout_grid'),
                          icon: CupertinoIcons.square_grid_2x2,
                          label: '双列网格',
                          height: 32,
                          horizontalPadding: 12,
                          fontSize: 12,
                          accentFill: app.homeShortcutsLayout == 'grid',
                          onTap: () => app.setHomeShortcutsLayout('grid'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // Full-height Expanded ReorderableList (Fixes #139: ZERO 360px cap / bottom void!)
                Expanded(
                  child: CustomScrollView(
                    key: const ValueKey('home_shortcuts_reorder_list'),
                    physics: const BouncingScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          2,
                          16,
                          MediaQuery.paddingOf(c).bottom + 24,
                        ),
                        sliver: SliverReorderableList(
                          itemCount: orderedIds.length,
                          onReorderItem: (oldIdx, newIdx) =>
                              app.reorderHomeShortcut(
                            oldIdx,
                            newIdx > oldIdx ? newIdx + 1 : newIdx,
                            allIds,
                          ),
                          proxyDecorator: (child, index, animation) =>
                              DecoratedBox(
                            decoration: BoxDecoration(
                              color: dark
                                  ? const Color(0xF022242E)
                                  : const Color(0xF5FFFFFF),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x55000000),
                                  blurRadius: 22,
                                  offset: Offset(0, 8),
                                ),
                              ],
                            ),
                            child: child,
                          ),
                          itemBuilder: (_, i) {
                            final id = orderedIds[i];
                            final item = map[id]!;
                            final hidden = app.hiddenHomeShortcuts.contains(id);
                            return Container(
                              key: ValueKey('home_shortcut_row_$id'),
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: ApplePalette.groupedCard(c),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: ApplePalette.cardBorder(c),
                                  width: 0.75,
                                ),
                              ),
                              child: Row(
                                children: [
                                  ReorderableDragStartListener(
                                    index: i,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        right: 9,
                                        top: 4,
                                        bottom: 4,
                                      ),
                                      child: Icon(
                                        CupertinoIcons.line_horizontal_3,
                                        size: 16,
                                        color: ApplePalette.tertiaryLabel(c),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: item.gradient,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(
                                      item.icon,
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: hidden
                                                ? ApplePalette.tertiaryLabel(c)
                                                : ApplePalette.label(c),
                                          ),
                                        ),
                                        Text(
                                          item.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color:
                                                ApplePalette.secondaryLabel(c),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  AppleGlassCircleButton(
                                    icon: CupertinoIcons.chevron_up,
                                    size: 28,
                                    iconSize: 13,
                                    onTap: () =>
                                        app.moveHomeShortcut(id, -1, allIds),
                                  ),
                                  const SizedBox(width: 5),
                                  AppleGlassCircleButton(
                                    icon: CupertinoIcons.chevron_down,
                                    size: 28,
                                    iconSize: 13,
                                    onTap: () =>
                                        app.moveHomeShortcut(id, 1, allIds),
                                  ),
                                  const SizedBox(width: 5),
                                  AppleGlassCircleButton(
                                    icon: hidden
                                        ? CupertinoIcons.eye_slash
                                        : CupertinoIcons.eye_fill,
                                    size: 28,
                                    iconSize: 13.5,
                                    active: !hidden,
                                    onTap: () =>
                                        app.toggleHomeShortcutVisible(id),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildShortcutCard(
    BuildContext context,
    _HomeShortcutEntry item, {
    required bool compact,
  }) {
    final iconBox = compact ? 34.0 : 36.0;
    final iconRadius = compact ? 10.0 : 11.0;
    return AppleSpringTap(
      pressedScale: 0.97,
      onTap: item.onTap,
      child: Container(
        alignment: Alignment.centerLeft,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 11 : 12,
          vertical: compact ? 8 : 11,
        ),
        decoration: BoxDecoration(
          color: ApplePalette.groupedCard(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: ApplePalette.cardBorder(context),
            width: 0.75,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: iconBox,
              height: iconBox,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: item.gradient,
                ),
                borderRadius: BorderRadius.circular(iconRadius),
              ),
              alignment: Alignment.center,
              child: Icon(
                item.icon,
                size: compact ? 16.5 : 17.5,
                color: Colors.white,
              ),
            ),
            SizedBox(width: compact ? 9 : 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    item.subtitle,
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
  }

  @override
  Widget build(BuildContext context) {
    final map = {for (final e in allEntries) e.id: e};
    final orderedIds =
        app.resolvedHomeShortcutIds(allEntries.map((e) => e.id).toList());
    final visibleEntries = [
      for (final id in orderedIds)
        if (!app.hiddenHomeShortcuts.contains(id) && map[id] != null) map[id]!,
    ];

    // Issue #160: Full-Hide — ZERO section header, ZERO placeholder card, ZERO extra spacing!
    if (visibleEntries.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      key: const ValueKey('home_quick_hub_grid'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '快捷入口与扩展',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.35,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
              AppleGlassPillButton(
                key: const ValueKey('home_shortcuts_edit_btn'),
                icon: CupertinoIcons.slider_horizontal_3,
                label: '排序',
                height: 28,
                horizontalPadding: 10,
                fontSize: 11.5,
                onTap: () => openCustomizeSheet(context, app, allEntries),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (app.homeShortcutsLayout == 'horizontal')
          SizedBox(
            height: 68,
            child: ListView.separated(
              key: const ValueKey('home_quick_hub_horizontal_list'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              physics: const BouncingScrollPhysics(),
              itemCount: visibleEntries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (ctx, idx) => SizedBox(
                width: 164,
                child: _buildShortcutCard(
                  ctx,
                  visibleEntries[idx],
                  compact: true,
                ),
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: LayoutBuilder(
              builder: (ctx, box) {
                final cols = box.maxWidth >= 680 ? 4 : 2;
                const gap = 10.0;
                final cardW = (box.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final item in visibleEntries)
                      SizedBox(
                        width: cardW,
                        child: _buildShortcutCard(
                          ctx,
                          item,
                          compact: false,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}
