import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/charts/melune_chart_service.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

// ============================================================================
// 1. RankingsListPage — Full Official Rankings with Zone Filter Chips
// ============================================================================

class RankingsListPage extends StatefulWidget {
  const RankingsListPage({super.key});

  @override
  State<RankingsListPage> createState() => _RankingsListPageState();
}

class _RankingsListPageState extends State<RankingsListPage> {
  final ScrollController _scroll = ScrollController();
  double _scrollY = 0;
  String _activeZone = '全部';
  String _platform = 'kugou';
  bool _loading = false;
  List<RankChartSummary> _fetched = const [];
  final Map<String, List<RankChartSummary>> _byPlatform = {};

  static const _zoneTabs = <String>[
    '全部',
    '热门榜',
    '地区榜',
    '特色榜',
    '全球榜',
    '曲风榜',
    '其他',
  ];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      if (app.rankCharts.isNotEmpty) {
        _byPlatform['kugou'] = app.rankCharts;
      }
      if ((_byPlatform[_platform] ?? const <RankChartSummary>[]).isEmpty) {
        _reload();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload({bool force = false}) async {
    if (_loading) return;
    final cached = _byPlatform[_platform];
    if (!force && cached != null && cached.isNotEmpty) {
      setState(() => _fetched = cached);
      return;
    }
    // 先用上一次落盘的榜单顶着（首帧就有封面 + 前三首），再去打网络。
    if (_fetched.isEmpty) {
      final disk = await MeluneChartService.instance.cachedCharts(_platform);
      if (!mounted) return;
      if (disk.isNotEmpty && _fetched.isEmpty) {
        _byPlatform[_platform] = disk;
        setState(() => _fetched = disk);
      }
    }
    setState(() => _loading = true);
    try {
      final list = await MeluneChartService.instance.charts(_platform);
      if (!mounted) return;
      _byPlatform[_platform] = list;
      if (_platform == 'kugou' && list.isNotEmpty) {
        final app = MeluneAppScope.of(context);
        app.rankCharts = list;
        // 榜单拿全了就刷一次冷启快照，下次进来首屏直接有榜单卡。
        app.cacheHomeSnapshot();
      }
      setState(() => _fetched = list);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _switchPlatform(String id) {
    if (id == _platform) return;
    MeluneNativeSystem.instance.haptic('selection');
    setState(() {
      _platform = id;
      _activeZone = '全部';
      _fetched = _byPlatform[id] ?? const [];
    });
    _reload();
  }

  String _resolveZone(RankChartSummary chart) {
    final z = chart.zone.trim();
    const known = {'热门榜', '地区榜', '特色榜', '全球榜', '曲风榜'};
    if (known.contains(z)) return z;
    final name = '${chart.name} $z';
    if (name.contains('TOP500') ||
        name.contains('飙升') ||
        name.contains('热歌') ||
        name.contains('新歌') ||
        name.contains('流行') ||
        name.contains('热门')) {
      return '热门榜';
    }
    if (name.contains('欧美') ||
        name.contains('韩国') ||
        name.contains('日本') ||
        name.contains('Billboard') ||
        name.contains('UK') ||
        name.contains('全球') ||
        name.contains('Oricon') ||
        name.contains('欧美')) {
      return '全球榜';
    }
    if (name.contains('香港') ||
        name.contains('台湾') ||
        name.contains('粤语') ||
        name.contains('华语') ||
        name.contains('内地') ||
        name.contains('地区')) {
      return '地区榜';
    }
    if (name.contains('电音') ||
        name.contains('说唱') ||
        name.contains('摇滚') ||
        name.contains('民谣') ||
        name.contains('古风') ||
        name.contains('ACG') ||
        name.contains('DJ') ||
        name.contains('爵士') ||
        name.contains('古典') ||
        name.contains('曲风')) {
      return '曲风榜';
    }
    if (name.contains('特色') ||
        name.contains('影视') ||
        name.contains('网络') ||
        name.contains('抖音') ||
        name.contains('快手') ||
        name.contains('KTV') ||
        name.contains('原创') ||
        name.contains('国漫') ||
        name.contains('校园')) {
      return '特色榜';
    }
    return '其他';
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final allCharts = _platform == 'kugou'
        ? (app.rankCharts.isNotEmpty ? app.rankCharts : _fetched)
        : (_fetched.isNotEmpty ? _fetched : (_byPlatform[_platform] ?? const []));

    final visibleCharts = _activeZone == '全部'
        ? allCharts
        : allCharts.where((c) => _resolveZone(c) == _activeZone).toList();

    final featuredCharts = (_activeZone == '全部' && visibleCharts.length > 4)
        ? visibleCharts.take(4).toList()
        : const <RankChartSummary>[];
    final listCharts = featuredCharts.isNotEmpty
        ? visibleCharts.skip(4).toList()
        : visibleCharts;

    return Surface(
      color: ApplePalette.canvas(context),
      child: Stack(
        fit: StackFit.expand,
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
                  topPad + 60,
                  0,
                  bottomPad + (app.currentSong != null ? 96 : 28),
                ),
                sliver: SliverList.list(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Opacity(
                        opacity: meluneBigTitleOpacity(compactAlpha),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'OFFICIAL CHARTS',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                                color: ApplePalette.accent(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '排行榜',
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.8,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              // 副标题对齐上游 beta8 原文案，别让人一眼看出这页被改过
                              '实时更新 · 共 ${allCharts.length} 个官方榜单',
                              style: TextStyle(
                                fontSize: 13,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 平台切换 chips：酷狗 / 网易云 / QQ音乐 / 酷我（各自抓自己的真实榜单）
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: MeluneChartService.platforms.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final p = MeluneChartService.platforms[idx];
                          return AppleGlassPillButton(
                            label: p.label,
                            height: 34,
                            horizontalPadding: 16,
                            fontSize: 13.5,
                            accentFill: _platform == p.id,
                            onTap: () => _switchPlatform(p.id),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Zone filter chips
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: _zoneTabs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final z = _zoneTabs[idx];
                          final active = _activeZone == z;
                          return AppleGlassPillButton(
                            label: z,
                            height: 34,
                            horizontalPadding: 14,
                            fontSize: 13,
                            accentFill: active,
                            onTap: () {
                              MeluneNativeSystem.instance.haptic('selection');
                              setState(() => _activeZone = z);
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 18),

                    if (_loading && allCharts.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 64),
                        child: Center(
                          child: Text(
                            '正在加载官方榜单…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (visibleCharts.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 64),
                        child: Column(
                          children: [
                            Text(
                              '该分区暂无榜单',
                              style: TextStyle(
                                fontSize: 14.5,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                            const SizedBox(height: 12),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.refresh,
                              label: '重新加载',
                              accentFill: true,
                              height: 38,
                              onTap: () => _reload(force: true),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      // Featured Top 4 Editorial Posters
                      if (featuredCharts.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            children: [
                              Text(
                                '官方精选榜',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '实时热度',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: GridView.builder(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                              childAspectRatio: 0.96,
                            ),
                            itemCount: featuredCharts.length,
                            itemBuilder: (context, idx) {
                              final chart = featuredCharts[idx];
                              return AppleSpringTap(
                                onTap: () => Navigator.of(context).push(
                                  appleSlideRoute(RankDetailPage(chart: chart, platform: _platform)),
                                ),
                                pressedScale: 0.96,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(18),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      LayoutBuilder(
                                        builder: (_, c) => MeluneArtwork(
                                          url: chart.coverUrl,
                                          size: c.maxWidth,
                                          radius: 0,
                                        ),
                                      ),
                                      const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            stops: [0.0, 0.45, 1.0],
                                            colors: [
                                              Color(0x28000000),
                                              Color(0x18000000),
                                              Color(0xD608080D),
                                            ],
                                          ),
                                        ),
                                      ),
                                      if (chart.updateFrequency.isNotEmpty)
                                        Positioned(
                                          left: 10,
                                          top: 10,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0x7A000000),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              chart.updateFrequency,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      Positioned(
                                        left: 12,
                                        right: 12,
                                        bottom: 11,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              chart.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.white,
                                              ),
                                            ),
                                            if (chart.previewSongs.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                '1. ${chart.previewSongs.first}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: Color(0xCCFFFFFF),
                                                ),
                                              ),
                                            ],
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
                        const SizedBox(height: 24),
                      ],

                      // Categorized Chart Cards with Top 3 Preview Songs
                      if (listCharts.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            children: [
                              Text(
                                featuredCharts.isNotEmpty
                                    ? '更多榜单'
                                    : _activeZone,
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${listCharts.length} 个榜单',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (final chart in listCharts)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 11),
                            child: AppleSpringTap(
                              onTap: () => Navigator.of(context).push(
                                appleSlideRoute(RankDetailPage(chart: chart, platform: _platform)),
                              ),
                              pressedScale: 0.985,
                              child: Container(
                                padding: const EdgeInsets.all(11),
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
                                    MeluneArtwork(
                                      url: chart.coverUrl,
                                      size: 78,
                                      radius: 13,
                                    ),
                                    const SizedBox(width: 13),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  chart.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 15.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: ApplePalette.label(
                                                      context,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (chart
                                                  .updateFrequency.isNotEmpty)
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        ApplePalette.subtleFill(
                                                      context,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      999,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    chart.updateFrequency,
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: ApplePalette
                                                          .secondaryLabel(
                                                        context,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 5),
                                          if (chart.previewSongs.isNotEmpty)
                                            for (var i = 0;
                                                i <
                                                    chart.previewSongs
                                                        .take(3)
                                                        .length;
                                                i++)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 2,
                                                ),
                                                child: Text(
                                                  '${i + 1}. ${chart.previewSongs[i]}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: ApplePalette
                                                        .secondaryLabel(
                                                      context,
                                                    ),
                                                  ),
                                                ),
                                              )
                                          else
                                            Text(
                                              chart.intro.isNotEmpty
                                                  ? chart.intro
                                                  : '实时更新官方榜单',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    ApplePalette.secondaryLabel(
                                                  context,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      CupertinoIcons.chevron_right,
                                      size: 16,
                                      color:
                                          ApplePalette.tertiaryLabel(context),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: '排行榜',
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: AppleGlassCircleButton(
                icon: CupertinoIcons.refresh,
                size: 40,
                iconSize: 18,
                onTap: () => _reload(force: true),
              ),
            ),
          ),
          if (app.currentSong != null && !MeluneDesktopContentScope.isInside(context))
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomPad + 12,
              child: const MeluneMiniPlayerCard(),
            ),
        ],
      ),
    );
  }
}

// ============================================================================
// 2. PersonalFmCenterPage — 2-Tab 个性漫游 (3 Modes × 3 Pools + Vinyl) & 风格电台
// ============================================================================

class PersonalFmCenterPage extends StatefulWidget {
  const PersonalFmCenterPage({
    super.key,
    this.initialTab = 0,
    this.embedded = false,
    this.bottomInset,
  });

  final int initialTab;
  final bool embedded;
  final double? bottomInset;

  @override
  State<PersonalFmCenterPage> createState() => _PersonalFmCenterPageState();
}

class _PersonalFmCenterPageState extends State<PersonalFmCenterPage>
    with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  late final AnimationController _vinylCtrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );

  double _scrollY = 0;
  late int _tab = widget.initialTab; // 0=个性漫游, 1=风格电台
  String _roamMode = 'default'; // 'familiar' | 'default' | 'explore'
  int _songPoolId = 0; // 0=全部, 1=华语, 2=欧美日韩
  String _activeStationCat = '全部';
  bool _loadingStations = false;
  bool _startingFm = false;

  static const _roamModeDefs = <({
    String id,
    String apiMode,
    String label,
    String subtitle,
    IconData icon,
    Color a,
    Color b,
  })>[
    (
      id: 'familiar',
      apiMode: 'normal',
      label: '熟悉',
      subtitle: '围绕你的红心与常听品味推送',
      icon: CupertinoIcons.heart_fill,
      a: Color(0xFFFA2D48),
      b: Color(0xFFFF6B6B),
    ),
    (
      id: 'default',
      apiMode: 'peak',
      label: '默认',
      subtitle: '高潮抓耳与日常节奏平衡推荐',
      icon: CupertinoIcons.bolt_fill,
      a: Color(0xFF3456BE),
      b: Color(0xFF5E5CE6),
    ),
    (
      id: 'explore',
      apiMode: 'small',
      label: '探索',
      subtitle: '挖掘冷门宝藏与独立音乐佳作',
      icon: CupertinoIcons.compass_fill,
      a: Color(0xFF0A84FF),
      b: Color(0xFF00C7BE),
    ),
  ];

  static const _poolDefs = <({int id, String label, String sub})>[
    (id: 0, label: '全部', sub: '全语种综合池'),
    (id: 1, label: '华语', sub: '国粤语精选池'),
    (id: 2, label: '欧美日韩', sub: '全球外语池'),
  ];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final app = MeluneAppScope.of(context);
      setState(() {
        _songPoolId = app.activeFmPoolId.clamp(0, 2);
        _roamMode = switch (app.activeFmMode) {
          'small' => 'explore',
          'peak' => 'default',
          _ => 'familiar',
        };
      });
      if (app.fmStations.isEmpty) _loadStations();
    });
  }

  @override
  void dispose() {
    _vinylCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ({
    String id,
    String apiMode,
    String label,
    String subtitle,
    IconData icon,
    Color a,
    Color b,
  }) get _currentModeDef =>
      _roamModeDefs.firstWhere((m) => m.id == _roamMode, orElse: () => _roamModeDefs[1]);

  Future<void> _loadStations() async {
    if (_loadingStations) return;
    setState(() => _loadingStations = true);
    try {
      final list = await KugouApi.instance.getFmStations();
      if (!mounted) return;
      if (list.isNotEmpty) {
        MeluneAppScope.of(context).fmStations = list;
      }
    } finally {
      if (mounted) setState(() => _loadingStations = false);
    }
  }

  Future<void> _startSelectedRoam(MeluneAppState app) async {
    if (_startingFm) return;
    setState(() => _startingFm = true);
    try {
      await app.playPersonalFm(
        mode: _currentModeDef.apiMode,
        songPoolId: _songPoolId,
      );
    } finally {
      if (mounted) setState(() => _startingFm = false);
    }
  }

  void _syncVinylSpin(bool spinning) {
    if (spinning && !_vinylCtrl.isAnimating) {
      _vinylCtrl.repeat();
    } else if (!spinning && _vinylCtrl.isAnimating) {
      _vinylCtrl.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final modeDef = _currentModeDef;
    final isCurrentModeActive = app.isPersonalFmActive &&
        app.activeFmStation == null &&
        app.activeFmMode == modeDef.apiMode &&
        app.activeFmPoolId == _songPoolId &&
        app.currentSong != null;
    final spinning = app.isPersonalFmActive && app.isPlaying;
    _syncVinylSpin(spinning);

    final heroSong = app.isPersonalFmActive ? app.currentSong : null;
    final stackCovers = <String>[];
    void pushCover(String? u) {
      final clean = (u ?? '').trim();
      if (clean.isNotEmpty && !stackCovers.contains(clean)) stackCovers.add(clean);
    }
    pushCover(heroSong?.hdCoverUrl);
    if (app.isPersonalFmActive) {
      for (var i = app.currentIndex + 1; i < app.queue.length && stackCovers.length < 3; i++) {
        pushCover(app.queue[i].hdCoverUrl);
      }
    }
    for (final s in app.recentPlays) {
      if (stackCovers.length >= 3) break;
      pushCover(s.hdCoverUrl);
    }
    for (final s in app.newSongs) {
      if (stackCovers.length >= 3) break;
      pushCover(s.hdCoverUrl);
    }
    final heroCover = stackCovers.isNotEmpty ? stackCovers.first : '';
    final leftPeekCover = stackCovers.length > 1 ? stackCovers[1] : heroCover;
    final rightPeekCover = stackCovers.length > 2 ? stackCovers[2] : leftPeekCover;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);

    final categories = <String>['全部'];
    for (final st in app.fmStations) {
      final c = st.category.trim();
      if (c.isNotEmpty && !categories.contains(c)) categories.add(c);
    }
    final filteredStations = _activeStationCat == '全部'
        ? app.fmStations
        : app.fmStations.where((s) => s.category.trim() == _activeStationCat).toList();

    final isEmbedded =
        widget.embedded || MeluneDesktopContentScope.isInside(context);
    final effectiveBottomPad = isEmbedded
        ? (widget.bottomInset ?? 24.0)
        : (bottomPad + (app.currentSong != null ? 118.0 : 32.0));
    final body = Stack(
      fit: StackFit.expand,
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
                isEmbedded ? 18 : topPad + 56,
                0,
                effectiveBottomPad,
              ),
              sliver: SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Opacity(
                      opacity: isEmbedded ? 1.0 : (1.0 - compactAlpha).clamp(0.0, 1.0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'MELUNE RADIO',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.1,
                                    color: accent,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  context.tr('nav.radio', '漫游电台'),
                                  style: TextStyle(
                                    fontSize: 30,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.8,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isEmbedded && _tab == 1)
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.refresh,
                              size: 36,
                              iconSize: 16,
                              onTap: _loadStations,
                            ),
                        ],
                      ),
                    ),
                  ),
                    const SizedBox(height: 12),

                    // 2-Tab Jelly-Droplet Segment Switcher
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: AppleGlassSegmentBar<int>(
                        value: _tab,
                        onChanged: (v) {
                          MeluneNativeSystem.instance.haptic('selection');
                          setState(() => _tab = v);
                          if (v == 1 && app.fmStations.isEmpty) _loadStations();
                        },
                        segments: const [
                          (0, '个性漫游'),
                          (1, '风格电台'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    if (_tab == 0) ...[
                      // Apple Music / EchoMusic Ambient Frosted-Glass Vinyl Studio Stage
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(26),
                          child: Stack(
                            children: [
                              if (heroCover.isNotEmpty)
                                Positioned.fill(
                                  child: ImageFiltered(
                                    imageFilter: ui.ImageFilter.blur(
                                      sigmaX: 34,
                                      sigmaY: 34,
                                      tileMode: TileMode.mirror,
                                    ),
                                    child: MeluneArtwork(
                                      url: heroCover,
                                      size: 360,
                                      radius: 0,
                                    ),
                                  ),
                                ),
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        modeDef.a.withValues(alpha: dark ? 0.34 : 0.42),
                                        const Color(0xCC11131D),
                                        const Color(0xEB0B0D14),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.fromLTRB(18, 15, 18, 16),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(26),
                                  border: Border.all(
                                    color: const Color(0x2EFFFFFF),
                                    width: 0.9,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0x2BFFFFFF),
                                            borderRadius: BorderRadius.circular(999),
                                            border: Border.all(
                                              color: const Color(0x26FFFFFF),
                                              width: 0.6,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                modeDef.icon,
                                                size: 12.5,
                                                color: Colors.white,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                '${modeDef.label}漫游 · ${_poolDefs[_songPoolId].label}',
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Spacer(),
                                        if (app.isPersonalFmActive)
                                          AppleEqualizerWave(
                                            playing: app.isPlaying,
                                            color: Colors.white,
                                            size: 15,
                                          )
                                        else
                                          const Text(
                                            '私人调频',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0x99FFFFFF),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 14),

                                    // Staggered 3-Cover Vinyl Stack (compact 138px — zero MiniPlayer collision!)
                                    SizedBox(
                                      height: 144,
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          if (leftPeekCover.isNotEmpty)
                                            Transform.translate(
                                              offset: const Offset(-68, 4),
                                              child: Transform.rotate(
                                                angle: -0.14,
                                                child: Opacity(
                                                  opacity: 0.62,
                                                  child: MeluneArtwork(
                                                    url: leftPeekCover,
                                                    size: 92,
                                                    radius: 16,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          if (rightPeekCover.isNotEmpty)
                                            Transform.translate(
                                              offset: const Offset(68, 4),
                                              child: Transform.rotate(
                                                angle: 0.14,
                                                child: Opacity(
                                                  opacity: 0.62,
                                                  child: MeluneArtwork(
                                                    url: rightPeekCover,
                                                    size: 92,
                                                    radius: 16,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          GestureDetector(
                                            onTap: () {
                                              if (app.currentSong != null) {
                                                showNowPlayingStageRoute(context);
                                              }
                                            },
                                            child: RotationTransition(
                                              turns: _vinylCtrl,
                                              child: Container(
                                                width: 138,
                                                height: 138,
                                                padding: const EdgeInsets.all(11),
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  gradient: const RadialGradient(
                                                    colors: [
                                                      Color(0xFF282A36),
                                                      Color(0xFF111218),
                                                      Color(0xFF1E202B),
                                                      Color(0xFF0A0B0F),
                                                    ],
                                                    stops: [0.0, 0.55, 0.82, 1.0],
                                                  ),
                                                  border: Border.all(
                                                    color: const Color(0x42FFFFFF),
                                                    width: 1,
                                                  ),
                                                  boxShadow: const [
                                                    BoxShadow(
                                                      color: Color(0x75000000),
                                                      blurRadius: 24,
                                                      offset: Offset(0, 10),
                                                    ),
                                                  ],
                                                ),
                                                child: Stack(
                                                  alignment: Alignment.center,
                                                  children: [
                                                    MeluneArtwork(
                                                      url: heroCover,
                                                      size: 114,
                                                      circular: true,
                                                    ),
                                                    Container(
                                                      width: 20,
                                                      height: 20,
                                                      decoration: BoxDecoration(
                                                        shape: BoxShape.circle,
                                                        color: const Color(0xFF12131A),
                                                        border: Border.all(
                                                          color: const Color(0x99FFFFFF),
                                                          width: 1.8,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 12),

                                    Text(
                                      heroSong?.title ?? '${modeDef.label}模式 · 个性漫游',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 18.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.3,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      heroSong != null
                                          ? heroSong.artist
                                          : modeDef.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Color(0xC2FFFFFF),
                                      ),
                                    ),
                                    const SizedBox(height: 14),

                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        AppleGlassCircleButton(
                                          icon: CupertinoIcons.hand_thumbsdown_fill,
                                          size: 42,
                                          iconSize: 18,
                                          onArtwork: true,
                                          onTap: () async {
                                            MeluneNativeSystem.instance
                                                .haptic('light');
                                            if (heroSong != null) {
                                              app.dislikeDailySong(heroSong);
                                              await app.nextTrack();
                                            } else {
                                              await _startSelectedRoam(app);
                                            }
                                          },
                                        ),
                                        const SizedBox(width: 16),
                                        AppleSpringTap(
                                          onTap: () {
                                            if (isCurrentModeActive) {
                                              app.togglePlay();
                                            } else {
                                              _startSelectedRoam(app);
                                            }
                                          },
                                          pressedScale: 0.9,
                                          child: Container(
                                            width: 56,
                                            height: 56,
                                            decoration: const BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: Colors.white,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Color(0x44000000),
                                                  blurRadius: 16,
                                                  offset: Offset(0, 5),
                                                ),
                                              ],
                                            ),
                                            alignment: Alignment.center,
                                            child: Icon(
                                              _startingFm
                                                  ? CupertinoIcons.hourglass
                                                  : (isCurrentModeActive &&
                                                          app.isPlaying)
                                                      ? CupertinoIcons.pause_fill
                                                      : CupertinoIcons.play_fill,
                                              size: 25,
                                              color: const Color(0xFF0E1016),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 16),
                                        AppleGlassCircleButton(
                                          icon: CupertinoIcons.forward_fill,
                                          size: 42,
                                          iconSize: 18,
                                          onArtwork: true,
                                          onTap: () async {
                                            MeluneNativeSystem.instance
                                                .haptic('light');
                                            if (app.isPersonalFmActive &&
                                                app.queue.isNotEmpty) {
                                              await app.nextTrack();
                                            } else {
                                              await _startSelectedRoam(app);
                                            }
                                          },
                                        ),
                                        const SizedBox(width: 12),
                                        AppleGlassCircleButton(
                                          icon: app.isFavorite(heroSong)
                                              ? CupertinoIcons.heart_fill
                                              : CupertinoIcons.heart,
                                          size: 42,
                                          iconSize: 18,
                                          iconColor: app.isFavorite(heroSong)
                                              ? const Color(0xFFFF4D6D)
                                              : Colors.white,
                                          onArtwork: true,
                                          onTap: () {
                                            if (heroSong != null) {
                                              app.toggleFavorite(heroSong);
                                            } else {
                                              app.showToast('请先开始漫游播放');
                                            }
                                          },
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
                      const SizedBox(height: 18),

                      // 3 Roam Modes Selector
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          '漫游模式',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            for (var i = 0; i < _roamModeDefs.length; i++) ...[
                              Expanded(
                                child: AppleSpringTap(
                                  onTap: () {
                                    MeluneNativeSystem.instance
                                        .haptic('selection');
                                    setState(
                                      () => _roamMode = _roamModeDefs[i].id,
                                    );
                                    if (app.isPersonalFmActive) {
                                      _startSelectedRoam(app);
                                    }
                                  },
                                  pressedScale: 0.95,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 14,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _roamMode == _roamModeDefs[i].id
                                          ? ApplePalette.accent(context)
                                              .withValues(alpha: 0.14)
                                          : ApplePalette.groupedCard(context),
                                      borderRadius: BorderRadius.circular(18),
                                      border: Border.all(
                                        color: _roamMode == _roamModeDefs[i].id
                                            ? ApplePalette.accent(context)
                                            : ApplePalette.cardBorder(context),
                                        width: _roamMode == _roamModeDefs[i].id
                                            ? 1.2
                                            : 0.6,
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        Icon(
                                          _roamModeDefs[i].icon,
                                          size: 22,
                                          color: _roamMode ==
                                                  _roamModeDefs[i].id
                                              ? ApplePalette.accent(context)
                                              : ApplePalette.secondaryLabel(
                                                  context,
                                                ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          _roamModeDefs[i].label,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w700,
                                            color: _roamMode ==
                                                    _roamModeDefs[i].id
                                                ? ApplePalette.accent(context)
                                                : ApplePalette.label(context),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (i < _roamModeDefs.length - 1)
                                const SizedBox(width: 10),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // 3 Song Pools Selector
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          '曲库倾向',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            for (var i = 0; i < _poolDefs.length; i++) ...[
                              Expanded(
                                child: AppleSpringTap(
                                  onTap: () {
                                    MeluneNativeSystem.instance
                                        .haptic('selection');
                                    setState(
                                      () => _songPoolId = _poolDefs[i].id,
                                    );
                                    if (app.isPersonalFmActive) {
                                      _startSelectedRoam(app);
                                    }
                                  },
                                  pressedScale: 0.95,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 13,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _songPoolId == _poolDefs[i].id
                                          ? ApplePalette.accent(context)
                                              .withValues(alpha: 0.14)
                                          : ApplePalette.groupedCard(context),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: _songPoolId == _poolDefs[i].id
                                            ? ApplePalette.accent(context)
                                            : ApplePalette.cardBorder(context),
                                        width: _songPoolId == _poolDefs[i].id
                                            ? 1.2
                                            : 0.6,
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        Text(
                                          _poolDefs[i].label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                _songPoolId == _poolDefs[i].id
                                                    ? ApplePalette.accent(
                                                        context,
                                                      )
                                                    : ApplePalette.label(
                                                        context,
                                                      ),
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          _poolDefs[i].sub,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: ApplePalette.secondaryLabel(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (i < _poolDefs.length - 1)
                                const SizedBox(width: 10),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.refresh,
                          label: '换一批漫游歌单',
                          height: 44,
                          onTap: () => _startSelectedRoam(app),
                        ),
                      ),
                    ] else ...[
                      // Tab 2: Style FM Stations with Category Chips
                      if (categories.length > 1) ...[
                        SizedBox(
                          height: 36,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            physics: const BouncingScrollPhysics(),
                            itemCount: categories.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, idx) {
                              final cat = categories[idx];
                              final active = _activeStationCat == cat;
                              return AppleGlassPillButton(
                                label: cat,
                                height: 34,
                                horizontalPadding: 14,
                                fontSize: 13,
                                accentFill: active,
                                onTap: () {
                                  MeluneNativeSystem.instance
                                      .haptic('selection');
                                  setState(() => _activeStationCat = cat);
                                },
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (_loadingStations && filteredStations.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 54),
                          child: Center(
                            child: Text(
                              '正在调频加载风格电台…',
                              style: TextStyle(
                                fontSize: 14,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ),
                        )
                      else if (filteredStations.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 54),
                          child: Column(
                            children: [
                              Text(
                                '暂无风格电台',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                              const SizedBox(height: 12),
                              AppleGlassPillButton(
                                icon: CupertinoIcons.refresh,
                                label: '重新加载',
                                accentFill: true,
                                height: 38,
                                onTap: _loadStations,
                              ),
                            ],
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: GridView.builder(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                              childAspectRatio: 1.18,
                            ),
                            itemCount: filteredStations.length,
                            itemBuilder: (context, idx) {
                              final st = filteredStations[idx];
                              final activeStation =
                                  app.activeFmStation?.id == st.id &&
                                      app.isPersonalFmActive;
                              final fallbackGrad = switch (idx % 5) {
                                0 => const [Color(0xFF3456BE), Color(0xFF6B4FE0)],
                                1 => const [Color(0xFFE11D48), Color(0xFFF97316)],
                                2 => const [Color(0xFF0EA5E9), Color(0xFF2563EB)],
                                3 => const [Color(0xFF10B981), Color(0xFF0D9488)],
                                _ => const [Color(0xFF8B5CF6), Color(0xFFEC4899)],
                              };
                              return AppleSpringTap(
                                onTap: () {
                                  MeluneNativeSystem.instance
                                      .haptic('selection');
                                  app.playFmStation(st);
                                },
                                pressedScale: 0.96,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(18),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (st.coverUrl.isNotEmpty)
                                        LayoutBuilder(
                                          builder: (_, c) => MeluneArtwork(
                                            url: st.coverUrl,
                                            size: c.maxWidth,
                                            radius: 0,
                                          ),
                                        )
                                      else
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: fallbackGrad,
                                            ),
                                          ),
                                        ),
                                      const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              Color(0x30000000),
                                              Color(0xD808090F),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 7,
                                                    vertical: 2.5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        const Color(0x52000000),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      999,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    st.category,
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ),
                                                const Spacer(),
                                                if (activeStation)
                                                  AppleEqualizerWave(
                                                    playing: app.isPlaying,
                                                    size: 14,
                                                  )
                                                else
                                                  const Icon(
                                                    CupertinoIcons
                                                        .dot_radiowaves_left_right,
                                                    size: 16,
                                                    color: Color(0xCCFFFFFF),
                                                  ),
                                              ],
                                            ),
                                            const Spacer(),
                                            Text(
                                              st.name,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.white,
                                              ),
                                            ),
                                            if (st.subtitle.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                st.subtitle,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Color(0xBDFFFFFF),
                                                ),
                                              ),
                                            ],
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
                  ],
                ),
              ),
            ],
          ),
          if (!isEmbedded)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: AppleFeatheredHeader(
                compactAlpha: compactAlpha,
                title: context.tr('nav.radio', '漫游电台'),
                leading: AppleGlassCircleButton(
                  icon: CupertinoIcons.chevron_back,
                  size: 40,
                  iconSize: 20,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                trailing: _tab == 1
                    ? AppleGlassCircleButton(
                        icon: CupertinoIcons.refresh,
                        size: 40,
                        iconSize: 18,
                        onTap: _loadStations,
                      )
                    : null,
              ),
            ),
          if (!isEmbedded && app.currentSong != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomPad + 12,
              child: const MeluneMiniPlayerCard(),
            ),
        ],
      );

    if (isEmbedded) {
      return ColoredBox(color: const Color(0x00000000), child: body);
    }
    return Surface(
      color: ApplePalette.canvas(context),
      child: body,
    );
  }
}

// ============================================================================
// 3. NewReleasesPage — Language Tabs + Play All CTA + Track List
// ============================================================================

class NewReleasesPage extends StatefulWidget {
  const NewReleasesPage({super.key});

  @override
  State<NewReleasesPage> createState() => _NewReleasesPageState();
}

class _NewReleasesPageState extends State<NewReleasesPage> {
  final ScrollController _scroll = ScrollController();
  double _scrollY = 0;
  int _langIdx = 0;
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _reqSeq = 0;
  List<Song> _songs = const [];

  static const _langTabs = <({String label, int type})>[
    (label: '全部', type: 21608),
    (label: '华语', type: 31308),
    (label: '欧美', type: 21609),
    (label: '日语', type: 21610),
    (label: '韩语', type: 21611),
  ];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    _load(reset: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    final seq = ++_reqSeq;
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) {
        _loading = true;
        _hasMore = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final tab = _langTabs[_langIdx];
      final fetched = await KugouApi.instance.getNewSongs(
        page: nextPage,
        pageSize: 30,
        type: tab.type,
      );
      if (!mounted || seq != _reqSeq) return;
      if (reset) {
        setState(() {
          _songs = fetched;
          _page = 1;
          _hasMore = fetched.length >= 20;
        });
      } else {
        final seen = _songs.map((s) => s.hash.toLowerCase()).toSet();
        final fresh =
            fetched.where((s) => seen.add(s.hash.toLowerCase())).toList();
        setState(() {
          _songs = [..._songs, ...fresh];
          _page = nextPage;
          _hasMore = fresh.isNotEmpty && fetched.length >= 20;
        });
      }
    } finally {
      if (mounted && seq == _reqSeq) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final heroCover = _songs.isNotEmpty ? _songs.first.hdCoverUrl : '';

    return Surface(
      color: ApplePalette.canvas(context),
      child: Stack(
        fit: StackFit.expand,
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
                  topPad + 60,
                  0,
                  bottomPad + (app.currentSong != null ? 96 : 28),
                ),
                sliver: SliverList.list(
                  children: [
                    // Editorial Hero Header Card
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          gradient: ApplePalette.heroBlueGradient(context),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: ApplePalette.cardBorder(context),
                            width: 0.6,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'NEW RELEASES',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.0,
                                          color: ApplePalette.accent(context),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '新歌速递',
                                        style: TextStyle(
                                          fontSize: 28,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.7,
                                          color: ApplePalette.label(context),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${_langTabs[_langIdx].label}最新发行 · ${_songs.length} 首曲目',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: ApplePalette.secondaryLabel(
                                            context,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                MeluneArtwork(
                                  url: heroCover,
                                  size: 76,
                                  radius: 15,
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: AppleGlassPillButton(
                                    icon: CupertinoIcons.play_fill,
                                    label: '播放全部',
                                    accentFill: true,
                                    height: 42,
                                    onTap: () {
                                      if (_songs.isNotEmpty) {
                                        app.playQueue(_songs, 0);
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: AppleGlassPillButton(
                                    icon: CupertinoIcons.shuffle,
                                    label: '随机播放',
                                    height: 42,
                                    onTap: () {
                                      if (_songs.isNotEmpty) {
                                        app.playQueue(
                                          _songs,
                                          0,
                                          shuffle: true,
                                        );
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Language Filter Tabs
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: _langTabs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final active = _langIdx == idx;
                          return AppleGlassPillButton(
                            label: _langTabs[idx].label,
                            height: 34,
                            horizontalPadding: 15,
                            fontSize: 13,
                            accentFill: active,
                            onTap: () {
                              if (_langIdx == idx) return;
                              MeluneNativeSystem.instance.haptic('selection');
                              setState(() => _langIdx = idx);
                              _load(reset: true);
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (_loading && _songs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Center(
                          child: Text(
                            '正在同步最新发行…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (_songs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Column(
                          children: [
                            Text(
                              '暂未获取到新歌数据',
                              style: TextStyle(
                                fontSize: 14,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                            const SizedBox(height: 12),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.refresh,
                              label: '重试',
                              accentFill: true,
                              height: 38,
                              onTap: () => _load(reset: true),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      for (var i = 0; i < _songs.length; i++)
                        MeluneTrackRow(
                          song: _songs[i],
                          indexNumber: i + 1,
                          isPlaying: app.currentSong?.hash == _songs[i].hash &&
                              _songs[i].hash.isNotEmpty,
                          onTap: () => app.playQueue(_songs, i),
                          onMoreTap: () =>
                              showSongActionSheet(context, _songs[i]),
                          showDivider: i < _songs.length - 1,
                        ),
                      if (_hasMore)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                          child: Center(
                            child: AppleGlassPillButton(
                              label: _loadingMore ? '加载中…' : '加载更多新歌',
                              height: 38,
                              horizontalPadding: 20,
                              fontSize: 13,
                              onTap: () {
                                if (!_loadingMore) _load(reset: false);
                              },
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: '新歌速递',
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: AppleGlassCircleButton(
                icon: CupertinoIcons.refresh,
                size: 40,
                iconSize: 18,
                onTap: () => _load(reset: true),
              ),
            ),
          ),
          if (app.currentSong != null && !MeluneDesktopContentScope.isInside(context))
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomPad + 12,
              child: const MeluneMiniPlayerCard(),
            ),
        ],
      ),
    );
  }
}

// ============================================================================
// 4. CategoryPlaylistsPage — Mood/Genre Filter Chips + 2-Col Grid + Quick Collect
// ============================================================================

class CategoryPlaylistsPage extends StatefulWidget {
  const CategoryPlaylistsPage({super.key});

  @override
  State<CategoryPlaylistsPage> createState() => _CategoryPlaylistsPageState();
}

class _CategoryPlaylistsPageState extends State<CategoryPlaylistsPage> {
  final ScrollController _scroll = ScrollController();
  double _scrollY = 0;
  int _catIdx = 0;
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _reqSeq = 0;
  List<PlaylistSummary> _playlists = const [];
  final Set<String> _collectedIds = <String>{};
  final Set<String> _collectingIds = <String>{};

  static const _categories = <({String label, int categoryId})>[
    (label: '推荐', categoryId: 0),
    (label: '流行', categoryId: 9),
    (label: '华语', categoryId: 11),
    (label: '轻音乐', categoryId: 35),
    (label: '摇滚', categoryId: 27),
    (label: '民谣', categoryId: 33),
    (label: '电子', categoryId: 28),
    (label: '欧美', categoryId: 13),
    (label: '日语', categoryId: 15),
    (label: '夜晚', categoryId: 76),
  ];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    _load(reset: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    final seq = ++_reqSeq;
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) {
        _loading = true;
        _hasMore = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final cat = _categories[_catIdx];
      var fetched = await KugouApi.instance.getCategoryPlaylists(
        categoryId: cat.categoryId,
        page: nextPage,
        pageSize: 24,
      );
      if (fetched.isEmpty && cat.categoryId != 0) {
        fetched = await KugouApi.instance.searchPlaylists(
          cat.label,
          page: nextPage,
        );
      }
      if (!mounted || seq != _reqSeq) return;
      if (reset) {
        setState(() {
          _playlists = fetched;
          _page = 1;
          _hasMore = fetched.length >= 16;
        });
      } else {
        final seen = _playlists.map((p) => p.globalCollectionId).toSet();
        final fresh = fetched
            .where((p) => seen.add(p.globalCollectionId))
            .toList();
        setState(() {
          _playlists = [..._playlists, ...fresh];
          _page = nextPage;
          _hasMore = fresh.isNotEmpty && fetched.length >= 16;
        });
      }
    } finally {
      if (mounted && seq == _reqSeq) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _quickCollect(BuildContext context, PlaylistSummary pl) async {
    final app = MeluneAppScope.of(context);
    if (!app.isLoggedIn) {
      app.showToast('请先登录酷狗账号以收藏歌单');
      showLoginSheet(context);
      return;
    }
    final key = pl.globalCollectionId.isNotEmpty ? pl.globalCollectionId : pl.id;
    if (_collectingIds.contains(key)) return;
    MeluneNativeSystem.instance.haptic('light');
    setState(() => _collectingIds.add(key));
    try {
      final res = await KugouApi.instance.collectPlaylist(pl);
      if (!mounted) return;
      app.showToast(res.message);
      if (res.ok) {
        setState(() => _collectedIds.add(key));
        unawaited(app.refreshHomeData());
      }
    } finally {
      if (mounted) setState(() => _collectingIds.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final userGids = app.userPlaylists
        .map((p) => p.globalCollectionId)
        .where((g) => g.isNotEmpty)
        .toSet();

    return Surface(
      color: ApplePalette.canvas(context),
      child: Stack(
        fit: StackFit.expand,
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
                  topPad + 60,
                  0,
                  bottomPad + (app.currentSong != null ? 96 : 28),
                ),
                sliver: SliverList.list(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Opacity(
                        opacity: meluneBigTitleOpacity(compactAlpha),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CURATED PLAYLISTS',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                                color: ApplePalette.accent(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '歌单广场',
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.8,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Mood / Genre / Scene Filter Chips
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        itemCount: _categories.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final active = _catIdx == idx;
                          return AppleGlassPillButton(
                            label: _categories[idx].label,
                            height: 34,
                            horizontalPadding: 14,
                            fontSize: 13,
                            accentFill: active,
                            onTap: () {
                              if (_catIdx == idx) return;
                              MeluneNativeSystem.instance.haptic('selection');
                              setState(() => _catIdx = idx);
                              _load(reset: true);
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 18),

                    if (_loading && _playlists.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Center(
                          child: Text(
                            '正在加载精选歌单…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (_playlists.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Column(
                          children: [
                            Text(
                              '当前分类暂无歌单',
                              style: TextStyle(
                                fontSize: 14,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                            const SizedBox(height: 12),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.refresh,
                              label: '重试',
                              accentFill: true,
                              height: 38,
                              onTap: () => _load(reset: true),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: GridView.builder(
                          padding: EdgeInsets.zero,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 18,
                            childAspectRatio: 0.74,
                          ),
                          itemCount: _playlists.length,
                          itemBuilder: (context, idx) {
                            final pl = _playlists[idx];
                            final key = pl.globalCollectionId.isNotEmpty
                                ? pl.globalCollectionId
                                : pl.id;
                            final isCollected = _collectedIds.contains(key) ||
                                userGids.contains(pl.globalCollectionId);
                            return AppleSpringTap(
                              onTap: () => Navigator.of(context).push(
                                appleSlideRoute(
                                  PlaylistDetailPage(playlist: pl),
                                ),
                              ),
                              pressedScale: 0.97,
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
                                            url: pl.coverUrl,
                                            size: c.maxWidth,
                                            radius: 15,
                                          ),
                                        ),
                                        if (pl.songCount > 0)
                                          Positioned(
                                            left: 8,
                                            bottom: 8,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 7,
                                                vertical: 2.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: const Color(0x88000000),
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                '${pl.songCount} 首',
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                        // 1-Tap Quick Collect Button
                                        Positioned(
                                          right: 8,
                                          top: 8,
                                          child: AppleGlassCircleButton(
                                            icon: isCollected
                                                ? CupertinoIcons.bookmark_fill
                                                : CupertinoIcons.bookmark,
                                            size: 32,
                                            iconSize: 15,
                                            onArtwork: true,
                                            iconColor: isCollected
                                                ? ApplePalette.accent(context)
                                                : Colors.white,
                                            onTap: () =>
                                                _quickCollect(context, pl),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    pl.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.25,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    pl.creator.isNotEmpty
                                        ? pl.creator
                                        : '酷狗精选',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ApplePalette.secondaryLabel(
                                        context,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      if (_hasMore)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                          child: Center(
                            child: AppleGlassPillButton(
                              label: _loadingMore ? '加载中…' : '加载更多歌单',
                              height: 38,
                              horizontalPadding: 20,
                              fontSize: 13,
                              onTap: () {
                                if (!_loadingMore) _load(reset: false);
                              },
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: '歌单广场',
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: AppleGlassCircleButton(
                icon: CupertinoIcons.refresh,
                size: 40,
                iconSize: 18,
                onTap: () => _load(reset: true),
              ),
            ),
          ),
          if (app.currentSong != null && !MeluneDesktopContentScope.isInside(context))
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomPad + 12,
              child: const MeluneMiniPlayerCard(),
            ),
        ],
      ),
    );
  }
}
