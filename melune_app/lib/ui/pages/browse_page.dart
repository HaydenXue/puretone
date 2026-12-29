import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/pages/discover_subpages.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/listen_together_sheet.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Pure Apple Music iOS 26 / 27 Editorial Hub `发现` (Discover):
/// - Large title `发现` + `MeluneAvatarOrb` + 4 floating liquid-glass quick navigation pills
///   (`排行榜` / `漫游电台` / `新歌速递` / `歌单广场`)
/// - Editorial Featured Banner showcase
/// - 4 rich preview sections (`飙升榜单`, `风格电台`, `新歌速递`, `精选歌单`), each with
///   clickable `全部 >` header pushing its full secondary page.
class BrowsePage extends StatefulWidget {
  const BrowsePage({
    super.key,
    required this.bottomInset,
    this.hideHeaderAvatar = false,
  });
  final double bottomInset;
  final bool hideHeaderAvatar;

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _compactAlpha = ValueNotifier<double>(0.0);
  List<PlaylistSummary> _curatedPlaylists = const [];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final a = ((_scroll.offset - 22.0) / 36.0).clamp(0.0, 1.0);
      if ((a - _compactAlpha.value).abs() > 0.015) {
        _compactAlpha.value = a;
      }
    });
    _loadCuratedPreview();
  }

  Future<void> _loadCuratedPreview() async {
    final list = await KugouApi.instance
        .getCategoryPlaylists(categoryId: 0, page: 1, pageSize: 10)
        .catchError((_) => const <PlaylistSummary>[]);
    if (!mounted || list.isEmpty) return;
    setState(() => _curatedPlaylists = list);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _compactAlpha.dispose();
    super.dispose();
  }

  static const _coreRadios = <({
    String mode,
    String kicker,
    String title,
    String subtitle,
    Color a,
    Color b,
    IconData icon,
  })>[
    (
      mode: 'normal',
      kicker: 'PERSONAL RADIO',
      title: '红心私人漫游',
      subtitle: '围绕你的品味无限续播',
      a: Color(0xFFFA2D48),
      b: Color(0xFFFF6B6B),
      icon: CupertinoIcons.heart_fill,
    ),
    (
      mode: 'small',
      kicker: 'HIDDEN GEMS',
      title: '小众宝藏探索',
      subtitle: '挖掘冷门高质独立好歌',
      a: Color(0xFF5E5CE6),
      b: Color(0xFF0A84FF),
      icon: CupertinoIcons.sparkles,
    ),
    (
      mode: 'peak',
      kicker: 'CHORUS EXPRESS',
      title: '副歌高潮速览',
      subtitle: '直切副歌高能片段盲听',
      a: Color(0xFFFF9F0A),
      b: Color(0xFFFF375F),
      icon: CupertinoIcons.bolt_fill,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final featuredSong = app.newSongs.isNotEmpty
        ? app.newSongs.first
        : (app.dailySongs.isNotEmpty ? app.dailySongs.first : null);

    return Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            SliverPadding(
              padding:
                  EdgeInsets.fromLTRB(0, topPad + 54, 0, widget.bottomInset),
              sliver: SliverList.list(
                children: [
                  // Apple Large Title (scoped fade, zero full-page rebuild on scroll!)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: ValueListenableBuilder<double>(
                      valueListenable: _compactAlpha,
                      builder: (_, alpha, child) => Opacity(
                        opacity: (1.0 - alpha).clamp(0.0, 1.0),
                        child: child,
                      ),
                      child: Text(
                        '发现',
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.9,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 4 Floating Liquid-Glass Quick Navigation Pills
                  SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      physics: const BouncingScrollPhysics(),
                      children: [
                        _QuickHubPill(
                          icon: CupertinoIcons.chart_bar_alt_fill,
                          label: '排行榜',
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(const RankingsListPage()),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _QuickHubPill(
                          icon: CupertinoIcons.dot_radiowaves_left_right,
                          label: '漫游电台',
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(const PersonalFmCenterPage()),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _QuickHubPill(
                          icon: CupertinoIcons.sparkles,
                          label: '新歌速递',
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(const NewReleasesPage()),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _QuickHubPill(
                          icon: CupertinoIcons.square_grid_2x2_fill,
                          label: '歌单广场',
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(const CategoryPlaylistsPage()),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _QuickHubPill(
                          icon: CupertinoIcons.person_2_fill,
                          label: '一起听',
                          onTap: () => showListenTogetherSheet(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Editorial Featured Banner Card (tapping card enters NewReleasesPage; play button plays immediately!)
                  if (featuredSong != null) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: AppleSpringTap(
                        onTap: () => Navigator.of(context).push(
                          appleSlideRoute(const NewReleasesPage()),
                        ),
                        pressedScale: 0.975,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '编辑精选 · ${featuredSong.bestQualityBadge}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: ApplePalette.accent(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              featuredSong.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            Text(
                              featuredSong.album.isNotEmpty
                                  ? '${featuredSong.artist} · ${featuredSong.album}'
                                  : featuredSong.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                            const SizedBox(height: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(20),
                              child: SizedBox(
                                height: 196,
                                width: double.infinity,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    MeluneArtwork(
                                      url: featuredSong.hdCoverUrl,
                                      size: 380,
                                      radius: 0,
                                    ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          stops: [0.0, 0.5, 1.0],
                                          colors: [
                                            Color(0x18000000),
                                            Color(0x36000000),
                                            Color(0xC808080D),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 16,
                                      right: 68,
                                      bottom: 14,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            '今日焦点新声',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                              color: Color(0xCCFFFFFF),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '聆听 ${featuredSong.artist} 的《${featuredSong.title}》与更多本周上新',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w700,
                                              height: 1.3,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Positioned(
                                      right: 14,
                                      bottom: 14,
                                      child: AppleGlassCircleButton(
                                        icon: CupertinoIcons.play_fill,
                                        size: 42,
                                        iconSize: 18,
                                        onArtwork: true,
                                        onTap: () => app.playQueue(
                                          app.newSongs.isNotEmpty
                                              ? app.newSongs
                                              : app.dailySongs,
                                          0,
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
                    const SizedBox(height: 28),
                  ],

                  // Section 1: 飙升榜单 (Preview -> RankingsListPage)
                  _DiscoverSectionHeader(
                    title: '飙升榜单',
                    trailing: '全部',
                    onTap: () => Navigator.of(context).push(
                      appleSlideRoute(const RankingsListPage()),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (app.rankCharts.isNotEmpty)
                    SizedBox(
                      height: 198,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: app.rankCharts.take(10).length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (context, idx) {
                          final chart = app.rankCharts[idx];
                          return AppleSpringTap(
                            onTap: () => Navigator.of(context).push(
                              appleSlideRoute(RankDetailPage(chart: chart)),
                            ),
                            child: SizedBox(
                              width: 144,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MeluneArtwork(
                                    url: chart.coverUrl,
                                    size: 144,
                                    radius: 15,
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    chart.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 1.5),
                                  Text(
                                    chart.previewSongs.isNotEmpty
                                        ? chart.previewSongs.first
                                        : '实时更新',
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
                  const SizedBox(height: 28),

                  // Section 2: 风格电台 (Preview -> PersonalFmCenterPage)
                  _DiscoverSectionHeader(
                    title: '风格电台',
                    trailing: '全部',
                    onTap: () => Navigator.of(context).push(
                      appleSlideRoute(
                        const PersonalFmCenterPage(initialTab: 1),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 132,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      physics: const BouncingScrollPhysics(),
                      children: [
                        for (final r in _coreRadios) ...[
                          AppleSpringTap(
                            onTap: () {
                              MeluneNativeSystem.instance.haptic('selection');
                              app.activeFmMode = r.mode;
                              Navigator.of(context).push(
                                appleSlideRoute(const PersonalFmCenterPage(initialTab: 0)),
                              );
                            },
                            pressedScale: 0.96,
                            child: Container(
                              width: 200,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [r.a, r.b],
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        r.kicker,
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.9,
                                          color: Color(0xCCFFFFFF),
                                        ),
                                      ),
                                      const Spacer(),
                                      Icon(
                                        r.icon,
                                        size: 17,
                                        color: Colors.white,
                                      ),
                                    ],
                                  ),
                                  const Spacer(),
                                  Text(
                                    r.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    r.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xD6FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        for (final st in app.fmStations.take(8)) ...[
                          AppleSpringTap(
                            onTap: () {
                              MeluneNativeSystem.instance.haptic('selection');
                              app.activeFmStation = st;
                              Navigator.of(context).push(
                                appleSlideRoute(const PersonalFmCenterPage(initialTab: 1)),
                              );
                            },
                            pressedScale: 0.96,
                            child: SizedBox(
                              width: 132,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(18),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    MeluneArtwork(
                                      url: st.coverUrl,
                                      size: 132,
                                      radius: 0,
                                    ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Color(0x22000000),
                                            Color(0xCC06060A),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(11),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Icon(
                                            CupertinoIcons
                                                .dot_radiowaves_left_right,
                                            size: 16,
                                            color: Color(0xCCFFFFFF),
                                          ),
                                          const Spacer(),
                                          Text(
                                            st.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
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
                          const SizedBox(width: 12),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),

                  // Section 3: 新歌速递 (Preview -> NewReleasesPage)
                  _DiscoverSectionHeader(
                    title: '新歌速递',
                    trailing: '全部',
                    onTap: () => Navigator.of(context).push(
                      appleSlideRoute(const NewReleasesPage()),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (app.newSongs.isNotEmpty)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final visible = app.newSongs.take(6).toList();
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
                                      onTap: () => app.playQueue(app.newSongs, i),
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
                                            onTap: () => app.playQueue(app.newSongs, i + 1),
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
                                onTap: () => app.playQueue(app.newSongs, i),
                                onMoreTap: () =>
                                    showSongActionSheet(context, visible[i]),
                                showDivider: i < visible.length - 1,
                              ),
                          ],
                        );
                      },
                    ),
                  const SizedBox(height: 28),

                  // Section 4: 精选歌单 (Preview -> CategoryPlaylistsPage)
                  _DiscoverSectionHeader(
                    title: '精选歌单',
                    trailing: '全部',
                    onTap: () => Navigator.of(context).push(
                      appleSlideRoute(const CategoryPlaylistsPage()),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_curatedPlaylists.isNotEmpty)
                    SizedBox(
                      height: 204,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: _curatedPlaylists.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (context, idx) {
                          final pl = _curatedPlaylists[idx];
                          return AppleSpringTap(
                            onTap: () => Navigator.of(context).push(
                              appleSlideRoute(PlaylistDetailPage(playlist: pl)),
                            ),
                            child: SizedBox(
                              width: 144,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MeluneArtwork(
                                    url: pl.coverUrl,
                                    size: 144,
                                    radius: 15,
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    pl.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      height: 1.25,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: AppleSpringTap(
                        onTap: () => Navigator.of(context).push(
                          appleSlideRoute(const CategoryPlaylistsPage()),
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(16),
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
                              Icon(
                                CupertinoIcons.square_grid_2x2_fill,
                                size: 22,
                                color: ApplePalette.accent(context),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '浏览流行、轻音乐、民谣与深夜歌单广场',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                              ),
                              Icon(
                                CupertinoIcons.chevron_right,
                                size: 16,
                                color: ApplePalette.tertiaryLabel(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),

        // Zero-Hairline iOS 26 Feathered Header + Real User Avatar Orb
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: ValueListenableBuilder<double>(
            valueListenable: _compactAlpha,
            builder: (_, alpha, _) => AppleFeatheredHeader(
              compactAlpha: alpha,
              title: '发现',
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

class _QuickHubPill extends StatelessWidget {
  const _QuickHubPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final useInline = AppleInlineGlassScope.isInline(context);
    final dark = ApplePalette.isDark(context);
    final inner = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 16,
            color: ApplePalette.accent(context),
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: ApplePalette.label(context),
            ),
          ),
        ],
      ),
    );
    return AppleSpringTap(
      onTap: () {
        MeluneNativeSystem.instance.haptic('light');
        onTap();
      },
      pressedScale: 0.94,
      child: useInline
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: dark ? const Color(0x24FFFFFF) : const Color(0x12000000),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: dark ? const Color(0x22FFFFFF) : const Color(0x16000000),
                  width: 0.65,
                ),
              ),
              child: inner,
            )
          : LiquidGlass(
              style: AppleGlass.dropletOf(context),
              borderRadius: BorderRadius.circular(999),
              child: inner,
            ),
    );
  }
}

class _DiscoverSectionHeader extends StatelessWidget {
  const _DiscoverSectionHeader({
    required this.title,
    required this.trailing,
    required this.onTap,
  });

  final String title;
  final String trailing;
  final VoidCallback onTap;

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
            const Spacer(),
            Text(
              trailing,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: ApplePalette.accent(context),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: ApplePalette.accent(context),
            ),
          ],
        ),
      ),
    );
  }
}
