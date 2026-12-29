import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/pages/discover_subpages.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Pure Apple Music iOS 26 / 27 `主页` (Home Magazine Editorial):
/// - Zero-hairline feathered top header + Real User Avatar Orb
/// - Top horizontal source-workspace pill bar when active workspace plugins exist
/// - `为你精选` large rounded editorial posters (`每日推荐` / `私人漫游` / `关注歌手新歌雷达`)
/// - Pinned Plugin Glass Capsules placed IMMEDIATELY BELOW the first row of editorial cards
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
    final localPlaylists = app.localCustomPlaylists;
    final feedSongs =
        app.followNewSongs.isNotEmpty ? app.followNewSongs : app.newSongs;
    final feedTitle = app.followNewSongs.isNotEmpty ? '关注歌手新作' : '新歌速递';

    return Stack(
      children: [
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
                          opacity: (1.0 - alpha).clamp(0.0, 1.0),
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
                                if (sourcePlugins.isNotEmpty) ...[
                                  const SizedBox(width: 10),
                                  AppleGlassPillButton(
                                    icon: CupertinoIcons.chevron_down,
                                    label: '默认曲库',
                                    height: 30,
                                    horizontalPadding: 11,
                                    fontSize: 12,
                                    onTap: () => _showSourceWorkspacePicker(
                                      context,
                                      sourcePlugins,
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

                  // Top Source-Workspace Pill Bar (only when active source/workspace plugins exist)
                  if (sourcePlugins.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 38,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        children: [
                          AppleGlassPillButton(
                            icon: CupertinoIcons.music_note_2,
                            label: '弥音默认',
                            accentFill: true,
                            height: 36,
                            horizontalPadding: 14,
                            fontSize: 13,
                            onTap: () {
                              MeluneNativeSystem.instance.haptic('selection');
                            },
                          ),
                          for (final wp in sourcePlugins) ...[
                            const SizedBox(width: 9),
                            AppleGlassPillButton(
                              icon: resolvePluginVisual(wp.manifest).icon,
                              label: wp.badgeText.isNotEmpty
                                  ? '${wp.manifest.name} · ${wp.badgeText}'
                                  : wp.manifest.name,
                              height: 36,
                              horizontalPadding: 14,
                              fontSize: 13,
                              onTap: () {
                                MeluneNativeSystem.instance.haptic('light');
                                Navigator.of(context).push(
                                  appleSlideRoute(PluginPanelPage(plugin: wp)),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // Compact Guest Welcome Banner (only when logged out)
                  if (!app.isLoggedIn) ...[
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
                    const SizedBox(height: 22),
                  ],

                  // Section 1: Apple Music Editorial Top Picks
                  const _AppleSectionHeader(title: '为你精选'),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 252,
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
                        const SizedBox(width: 14),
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
                        const SizedBox(width: 14),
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

                  // Pinned Extensions Glass Capsules — IMMEDIATELY BELOW top editorial cards
                  if (pinnedPlugins.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 40,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: pinnedPlugins.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, idx) {
                          final p = pinnedPlugins[idx];
                          final visual = resolvePluginVisual(p.manifest);
                          final text = p.badgeText.isNotEmpty
                              ? '${p.manifest.name} · ${p.badgeText}'
                              : p.manifest.name;
                          final useInline = AppleInlineGlassScope.isInline(context);
                          final dark = ApplePalette.isDark(context);
                          final capsuleBody = Container(
                            height: 38,
                            padding: const EdgeInsets.fromLTRB(8, 0, 14, 0),
                            decoration: useInline
                                ? BoxDecoration(
                                    color: dark
                                        ? const Color(0x26FFFFFF)
                                        : const Color(0x12000000),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: dark
                                          ? const Color(0x24FFFFFF)
                                          : const Color(0x16000000),
                                      width: 0.65,
                                    ),
                                  )
                                : null,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: visual.gradient,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    visual.icon,
                                    size: 13.5,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  text,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                              ],
                            ),
                          );
                          return AppleSpringTap(
                            onTap: () => Navigator.of(context).push(
                              appleSlideRoute(PluginPanelPage(plugin: p)),
                            ),
                            child: useInline
                                ? capsuleBody
                                : LiquidGlass(
                                    style: AppleGlass.droplet(
                                      context.colorScheme,
                                      app.glassPreset,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                    child: capsuleBody,
                                  ),
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 26),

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
                                    url: summary.coverUrl,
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
                                    url: pl.coverUrl,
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
        width: 220,
        height: 252,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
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
                  child: MeluneArtwork(url: coverUrl, size: 254, radius: 0),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.36, 0.72, 1.0],
                    colors: [
                      const Color(0x52000000),
                      gradA.withValues(alpha: 0.12),
                      gradB.withValues(alpha: 0.74),
                      const Color(0xE208080C),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kicker,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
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
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  height: 1.25,
                                  color: Color(0xCCFFFFFF),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassCircleButton(
                          icon: CupertinoIcons.play_fill,
                          size: 38,
                          iconSize: 17,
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
