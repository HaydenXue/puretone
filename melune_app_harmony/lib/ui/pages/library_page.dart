import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/playlist_import_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Pure Apple Music iOS 26 / 27 `资料库` (Library):
/// - Collapsing Apple Large Title + Floating Glass `+` (Create Playlist) & Avatar Orbs
/// - Classic Apple Music Category Rows (我喜欢 · 音乐云盘 · 关注歌手 · 本地无损 · 最近播放)
/// - Compact `showCompactSheet` + `AppleGlassSheetSurface(compact: true)` New Playlist modal
///   with Cloud vs Local Multi-Source segmented choice & Private Playlist toggle (ZERO gray bottom block!)
/// - Clean `本地多源歌单` section alongside `自建歌单` & `收藏歌单`
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.bottomInset,
    this.compactEmbedded = false,
    this.hideHeaderAvatar = false,
  });
  final double bottomInset;
  final bool compactEmbedded;
  final bool hideHeaderAvatar;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _compactAlpha = ValueNotifier<double>(0.0);
  int _playlistTab = 0; // 0=自建, 1=收藏

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      // 与首页/发现/搜索统一成同一口径：22px 起、36px 走完，标题淡入速度全站一致
      final a = ((_scroll.offset - 22.0) / 36.0).clamp(0.0, 1.0);
      if ((a - _compactAlpha.value).abs() > 0.015) {
        _compactAlpha.value = a;
      }
    });
    // 自建歌单卡要显示「歌单内第一首歌」的封面，进来先补一轮（内部去重，可重复调用）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      app.hydratePlaylistCovers();
      // 云端歌单兜底：已登录但列表还是空（冷启 refreshHomeData 还没回来）就再拉一次，
      // 否则「自建歌单」会一直显示 0 个。
      app.ensureCloudPlaylistsLoaded();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _compactAlpha.dispose();
    super.dispose();
  }

  void _showCreatePlaylistSheet(
    BuildContext context,
    MeluneAppState app, {
    int? initialType,
  }) {
    final nameCtrl = TextEditingController();
    final introCtrl = TextEditingController();
    var targetType = initialType ?? (app.isLoggedIn ? 0 : 1); // 0=云端, 1=本地多源
    var isPrivate = false;

    showCompactSheet<void>(
      context: context,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setModalState) => AppleGlassSheetSurface(
          compact: true,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              MediaQuery.paddingOf(sheetCtx).bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppleSheetGrabber(),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      '新建歌单',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: ApplePalette.label(sheetCtx),
                      ),
                    ),
                    const Spacer(),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.xmark,
                      size: 34,
                      iconSize: 16,
                      onTap: () => Navigator.of(sheetCtx).maybePop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Cloud vs Local Multi-Source Segmented Control
                AppleGlassSegmentBar<int>(
                  value: targetType,
                  onChanged: (v) {
                    MeluneNativeSystem.instance.haptic('selection');
                    setModalState(() => targetType = v);
                  },
                  segments: const [
                    (0, '酷狗云端歌单'),
                    (1, '本地多源歌单'),
                  ],
                ),
                const SizedBox(height: 14),

                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(sheetCtx),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: TextField(
                    controller: nameCtrl,
                    maxLines: 1,
                    textInputAction: TextInputAction.done,
                    style: TextStyle(
                      fontSize: 15,
                      color: ApplePalette.label(sheetCtx),
                    ),
                    decoration: InputDecoration.collapsed(
                      hintText: targetType == 0
                          ? '输入云端歌单名称…'
                          : '输入本地多源歌单名称…',
                    ),
                  ),
                ),

                if (targetType == 1) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: ApplePalette.subtleFill(sheetCtx),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: TextField(
                      controller: introCtrl,
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: ApplePalette.label(sheetCtx),
                      ),
                      decoration: const InputDecoration.collapsed(
                        hintText: '简介（可选，可混排酷狗、插件与本地音频）',
                      ),
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: ApplePalette.groupedCard(sheetCtx),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: ApplePalette.cardBorder(sheetCtx),
                        width: 0.6,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.lock_fill,
                          size: 16,
                          color: ApplePalette.secondaryLabel(sheetCtx),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '设为隐私歌单',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.label(sheetCtx),
                                ),
                              ),
                              Text(
                                '仅自己可见，不同步至公开主页',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ApplePalette.secondaryLabel(sheetCtx),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: isPrivate,
                          onChanged: (v) {
                            MeluneNativeSystem.instance.haptic('selection');
                            setModalState(() => isPrivate = v);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: AppleGlassPillButton(
                    label: targetType == 0 ? '创建云端歌单' : '创建本地歌单',
                    accentFill: true,
                    height: 46,
                    onTap: () async {
                      final name = nameCtrl.text.trim();
                      if (name.isEmpty) return;
                      if (targetType == 0 && !app.isLoggedIn) {
                        Navigator.of(sheetCtx).maybePop();
                        app.showToast('请先登录酷狗账号以创建云端歌单');
                        showLoginSheet(context);
                        return;
                      }
                      Navigator.of(sheetCtx).maybePop();
                      if (targetType == 0) {
                        await app.createUserPlaylist(
                          name,
                          isPrivate: isPrivate,
                        );
                      } else {
                        await app.createLocalCustomPlaylist(
                          name,
                          intro: introCtrl.text.trim(),
                        );
                        app.showToast('已创建本地多源歌单「$name」');
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final favPlaylist = app.userPlaylists.where((p) => p.isFavorite).firstOrNull;
    final created = app.userPlaylists.where((p) => !p.isCollected).toList();
    final collected = app.userPlaylists.where((p) => p.isCollected).toList();
    final localPlaylists = app.localCustomPlaylists;
    final activePlaylists = _playlistTab == 0 ? created : collected;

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
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _compactAlpha,
                        builder: (_, alpha, child) => Opacity(
                          opacity: meluneBigTitleOpacity(alpha),
                          child: child,
                        ),
                        child: Text(
                          '资料库',
                          style: TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.9,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Pure Apple Music Category List Rows with Colorful Apple Squircle Badges
                  _AppleCategoryRow(
                    icon: CupertinoIcons.heart_fill,
                    badgeColor: const Color(0xFFFF375F),
                    title: '我喜欢的音乐',
                    trailing: '${app.favoriteSongCount} 首',
                    onTap: () {
                      if (favPlaylist != null) {
                        Navigator.of(context).push(
                          appleSlideRoute(
                            PlaylistDetailPage(playlist: favPlaylist),
                          ),
                        );
                      } else if (!app.isLoggedIn) {
                        showLoginSheet(context);
                      } else {
                        app.showToast('点击曲目红心即可同步至「我喜欢」');
                      }
                    },
                  ),
                  const AppleHairline(indent: 62),
                  _AppleCategoryRow(
                    icon: CupertinoIcons.cloud_fill,
                    badgeColor: const Color(0xFF0EA5E9),
                    title: '音乐云盘',
                    trailing: app.cloudSongs.isNotEmpty
                        ? '${app.cloudSongs.length} 首'
                        : '',
                    onTap: () {
                      if (!app.isLoggedIn) {
                        showLoginSheet(context);
                        return;
                      }
                      Navigator.of(context).push(
                        appleSlideRoute(const CloudDiskPage()),
                      );
                    },
                  ),
                  const AppleHairline(indent: 62),
                  _AppleCategoryRow(
                    icon: CupertinoIcons.person_2_fill,
                    badgeColor: const Color(0xFFAF52DE),
                    title: '关注的歌手',
                    trailing: app.followedArtists.isNotEmpty
                        ? '${app.followedArtists.length} 位'
                        : '',
                    onTap: () {
                      if (!app.isLoggedIn) {
                        showLoginSheet(context);
                        return;
                      }
                      Navigator.of(context).push(
                        appleSlideRoute(const FollowedArtistsPage()),
                      );
                    },
                  ),
                  const AppleHairline(indent: 62),
                  _AppleCategoryRow(
                    icon: CupertinoIcons.folder_fill,
                    badgeColor: const Color(0xFF34C759),
                    title: '本地无损音乐',
                    trailing: app.pluginHub.hasMediaDownloader &&
                            app.activeDownloads.isNotEmpty
                        ? '下载中 ${app.activeDownloads.length}'
                        : (app.localSongs.isNotEmpty
                            ? '${app.localSongs.length} 首'
                            : ''),
                    onTap: () => Navigator.of(context).push(
                      appleSlideRoute(const LocalMusicPage()),
                    ),
                  ),
                  const AppleHairline(indent: 62),
                  _AppleCategoryRow(
                    icon: CupertinoIcons.clock_fill,
                    badgeColor: const Color(0xFFFF9500),
                    title: '最近播放',
                    trailing: '${app.recentPlays.length} 首',
                    onTap: () => Navigator.of(context).push(
                      appleSlideRoute(const RecentPlaysPage()),
                    ),
                  ),
                  const AppleHairline(indent: 20),

                  // Local Multi-Source Playlists Section
                  if (localPlaylists.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '本地多源歌单',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                          AppleGlassPillButton(
                            icon: CupertinoIcons.plus,
                            label: '新建本地',
                            height: 32,
                            horizontalPadding: 13,
                            fontSize: 12.5,
                            onTap: () => _showCreatePlaylistSheet(
                              context,
                              app,
                              initialType: 1,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 192,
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
                              width: 138,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MeluneArtwork(
                                    url: summary.coverUrl,
                                    size: 138,
                                    radius: 14,
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    lp.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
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
                  ],

                  const SizedBox(height: 24),

                  // Cloud Playlists Header + Compact Import & New Pills
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '云端歌单',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        AppleGlassPillButton(
                          icon: CupertinoIcons.square_arrow_down,
                          label: '导入',
                          height: 32,
                          horizontalPadding: 11,
                          fontSize: 12.5,
                          onTap: () => showPlaylistImportSheet(context),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassPillButton(
                          icon: CupertinoIcons.plus,
                          label: '新建',
                          height: 32,
                          horizontalPadding: 13,
                          fontSize: 12.5,
                          onTap: () => _showCreatePlaylistSheet(context, app),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: AppleGlassSegmentBar<int>(
                      value: _playlistTab,
                      onChanged: (v) => setState(() => _playlistTab = v),
                      segments: [
                        (0, '自建歌单 (${created.length})'),
                        (1, '收藏歌单 (${collected.length})'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (!app.isLoggedIn)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                      child: Column(
                        children: [
                          Icon(
                            CupertinoIcons.music_albums,
                            size: 36,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '登录酷狗账号同步你的全部云端歌单',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                          const SizedBox(height: 12),
                          AppleGlassPillButton(
                            label: '立即登录',
                            accentFill: true,
                            height: 40,
                            onTap: () => showLoginSheet(context),
                          ),
                        ],
                      ),
                    )
                  else if (activePlaylists.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Column(
                        children: [
                          Icon(
                            CupertinoIcons.music_albums,
                            size: 34,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            app.userPlaylists.isEmpty && app.loadingHome
                                ? '正在同步云端歌单…'
                                : '暂无歌单',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                          const SizedBox(height: 12),
                          AppleGlassPillButton(
                            icon: CupertinoIcons.arrow_clockwise,
                            label: '重新同步歌单',
                            height: 36,
                            onTap: () => app.ensureCloudPlaylistsLoaded(
                              force: true,
                            ),
                          ),
                          if (app.cloudPlaylistSyncError.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: Text(
                                app.cloudPlaylistSyncError,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  else
                    // Responsive Apple Music Multi-Column Square Artwork Playlist Grid (2..5 cols!)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final cols = constraints.maxWidth >= 1020
                              ? 5
                              : (constraints.maxWidth >= 740
                                  ? 4
                                  : (constraints.maxWidth >= 520 ? 3 : 2));
                          // 不再用 childAspectRatio 猜高度：格子宽 + 固定文字区，
                          // 这样系统字体放大时文字不会把格子撑破（黄黑斜条 + 红字）。
                          final cellW =
                              (constraints.maxWidth - 16 * (cols - 1)) / cols;
                          final textScale = MediaQuery.textScalerOf(context)
                              .scale(14.5) /
                              14.5;
                          final textBlock = 7 + 18 * textScale + 1.5 + 15 * textScale + 6;
                          return GridView.builder(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              crossAxisSpacing: 16,
                              mainAxisSpacing: 20,
                              mainAxisExtent: cellW + textBlock,
                            ),
                            itemCount: activePlaylists.length,
                            itemBuilder: (context, idx) {
                              final pl = activePlaylists[idx];
                              return AppleSpringTap(
                                onTap: () => Navigator.of(context).push(
                                  appleSlideRoute(PlaylistDetailPage(playlist: pl)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AspectRatio(
                                      aspectRatio: 1,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          LayoutBuilder(
                                            builder: (_, c) => MeluneArtwork(
                                              // 歌单卡封面取「歌单内第一首歌」，不再拿账户头像顶。
                                              url: app.coverForPlaylist(pl),
                                              size: c.maxWidth,
                                              radius: 14,
                                            ),
                                          ),
                                          if (pl.isPrivate)
                                            Positioned(
                                              right: 8,
                                              top: 8,
                                              child: Container(
                                                padding: const EdgeInsets.all(5),
                                                decoration: const BoxDecoration(
                                                  color: Color(0x88000000),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(
                                                  CupertinoIcons.lock_fill,
                                                  size: 12,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 7),
                                    Text(
                                      pl.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                    const SizedBox(height: 1.5),
                                    Text(
                                      '${pl.songCount} 首 · ${pl.creator.isNotEmpty ? pl.creator : '我的歌单'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: ApplePalette.secondaryLabel(context),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),

        // Zero-Hairline iOS 26 Feathered Header + Real Avatar Orb ONLY (no duplicate `+` button!)
        if (!widget.compactEmbedded)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ValueListenableBuilder<double>(
              valueListenable: _compactAlpha,
              builder: (_, alpha, _) => AppleFeatheredHeader(
                compactAlpha: alpha,
                title: '资料库',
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

class _AppleCategoryRow extends StatelessWidget {
  const _AppleCategoryRow({
    required this.icon,
    required this.badgeColor,
    required this.title,
    required this.trailing,
    required this.onTap,
  });

  final IconData icon;
  final Color badgeColor;
  final String title;
  final String trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.985,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            AppleSquircleBadge(
              icon: icon,
              color: badgeColor,
              size: 30,
              iconSize: 16,
              radius: 9,
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.2,
                  color: ApplePalette.label(context),
                ),
              ),
            ),
            if (trailing.isNotEmpty) ...[
              Text(
                trailing,
                style: TextStyle(
                  fontSize: 14,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ],
        ),
      ),
    );
  }
}
