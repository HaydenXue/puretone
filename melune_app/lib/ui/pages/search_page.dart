import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/audio_match_sheet.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Pure Apple Music iOS 26 / 27 Magazine `搜索` (Detached Search Orb & Embedded Bottom Bar):
/// - Supports locked `externalController` / `externalFocusNode` / `submitNonce` / `embeddedBottomBar`
///   so Track 1's bottom search capsule drives suggestions & submissions seamlessly without duplicate input!
/// - Multi-tab Hot Search (`app.hotSearchTabs` chips with fallback to `app.hotKeywords`)
/// - Multi-source Plugin Search switcher (`酷狗音乐` + each `activeSearchPlugins`)
/// - Full pagination (`加载更多`) for songs, playlists, artists, albums, and plugin search results
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.bottomInset,
    this.externalController,
    this.externalFocusNode,
    this.submitNonce,
    this.backRequestNonce,
    this.onSubmittedChanged,
    this.embeddedBottomBar = false,
    this.onBack,
    this.expandProgress,
    this.compactEmbedded = false,
  });

  final double bottomInset;
  final TextEditingController? externalController;
  final FocusNode? externalFocusNode;
  final ValueNotifier<int>? submitNonce;
  final ValueNotifier<int>? backRequestNonce;
  final ValueChanged<bool>? onSubmittedChanged;
  final bool embeddedBottomBar;
  final VoidCallback? onBack;
  final Animation<double>? expandProgress;
  final bool compactEmbedded;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final ScrollController _scroll = ScrollController();
  TextEditingController? _ownedCtrl;

  double _scrollY = 0;
  int _tab = 0; // 0=单曲, 1=歌单, 2=歌手, 3=专辑
  int _hotTabIdx = 0;
  String? _activePluginId; // null = 酷狗音乐, non-null = pluginId

  bool _searching = false;
  bool _loadingMore = false;
  bool _submitted = false;
  int _searchSeq = 0;
  Timer? _suggestDebounce;
  List<String> _suggestions = const [];

  String _lastObservedText = '';
  bool _suppressCtrlListener = false;

  List<Song> _songs = const [];
  int _songsPage = 1;
  bool _songsHasMore = false;

  List<PlaylistSummary> _playlists = const [];
  int _playlistsPage = 1;
  bool _playlistsHasMore = false;

  List<ArtistSummary> _artists = const [];
  int _artistsPage = 1;
  bool _artistsHasMore = false;

  List<AlbumSummary> _albums = const [];
  int _albumsPage = 1;
  bool _albumsHasMore = false;

  List<Song> _pluginSongs = const [];
  int _pluginPage = 1;
  bool _pluginHasMore = false;

  TextEditingController get _ctrl =>
      widget.externalController ?? (_ownedCtrl ??= TextEditingController());

  bool get _useEmbedded =>
      widget.embeddedBottomBar && widget.externalController != null;

  static const _browseCategories = <({
    String title,
    String query,
    Color a,
    Color b,
    IconData icon,
  })>[
    (
      title: '华语经典',
      query: '华语经典',
      a: Color(0xFFFA2D48),
      b: Color(0xFFD61E54),
      icon: CupertinoIcons.music_note_2,
    ),
    (
      title: '粤语金曲',
      query: '粤语经典',
      a: Color(0xFF7B2CBF),
      b: Color(0xFF3A0CA3),
      icon: CupertinoIcons.sparkles,
    ),
    (
      title: '欧美流行',
      query: '欧美热歌',
      a: Color(0xFF0A84FF),
      b: Color(0xFF00C7BE),
      icon: CupertinoIcons.globe,
    ),
    (
      title: '深夜微醺',
      query: '深夜R&B',
      a: Color(0xFF2C3E50),
      b: Color(0xFF4CA1AF),
      icon: CupertinoIcons.moon_stars_fill,
    ),
    (
      title: '燃脂节拍',
      query: '运动电音',
      a: Color(0xFFFF6B35),
      b: Color(0xFFFF9F0A),
      icon: CupertinoIcons.flame_fill,
    ),
    (
      title: '日韩热单',
      query: '日韩流行',
      a: Color(0xFFFF375F),
      b: Color(0xFFBF5AF2),
      icon: CupertinoIcons.headphones,
    ),
    (
      title: '轻音专注',
      query: '钢琴纯音乐',
      a: Color(0xFF1D976C),
      b: Color(0xFF2EC4B6),
      icon: CupertinoIcons.leaf_arrow_circlepath,
    ),
    (
      title: '现场 Live',
      query: 'Live现场',
      a: Color(0xFF5E5CE6),
      b: Color(0xFF2563EB),
      icon: CupertinoIcons.mic_fill,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    _lastObservedText = _ctrl.text;
    _ctrl.addListener(_handleControllerChanged);
    widget.submitNonce?.addListener(_handleSubmitNonce);
    widget.backRequestNonce?.addListener(_handleExternalBackRequest);
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.externalController != widget.externalController) {
      (oldWidget.externalController ?? _ownedCtrl)
          ?.removeListener(_handleControllerChanged);
      _lastObservedText = _ctrl.text;
      _ctrl.addListener(_handleControllerChanged);
    }
    if (oldWidget.submitNonce != widget.submitNonce) {
      oldWidget.submitNonce?.removeListener(_handleSubmitNonce);
      widget.submitNonce?.addListener(_handleSubmitNonce);
    }
    if (oldWidget.backRequestNonce != widget.backRequestNonce) {
      oldWidget.backRequestNonce?.removeListener(_handleExternalBackRequest);
      widget.backRequestNonce?.addListener(_handleExternalBackRequest);
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_handleControllerChanged);
    widget.submitNonce?.removeListener(_handleSubmitNonce);
    widget.backRequestNonce?.removeListener(_handleExternalBackRequest);
    _scroll.dispose();
    _suggestDebounce?.cancel();
    _ownedCtrl?.dispose();
    super.dispose();
  }

  void _setSubmitted(bool next) {
    _submitted = next;
    widget.onSubmittedChanged?.call(next);
  }

  void _handleExternalBackRequest() {
    if (!mounted) return;
    if (_submitted || _ctrl.text.trim().isNotEmpty) {
      _clearSubmittedResults();
    } else {
      widget.onBack?.call();
    }
  }

  void _clearSubmittedResults() {
    FocusManager.instance.primaryFocus?.unfocus();
    _setQueryProgrammatically('');
    setState(() {
      _setSubmitted(false);
      _suggestions = const [];
    });
  }

  void _handleControllerChanged() {
    if (_suppressCtrlListener) return;
    final current = _ctrl.text;
    if (current == _lastObservedText) return;
    _lastObservedText = current;
    _onQueryChanged(current);
  }

  void _handleSubmitNonce() {
    _executeSearch(_ctrl.text);
  }

  void _onQueryChanged(String text) {
    final kw = text.trim();
    if (kw.isEmpty) {
      _suggestDebounce?.cancel();
      if (mounted) {
        setState(() {
          _setSubmitted(false);
          _suggestions = const [];
        });
      }
      return;
    }
    if (_submitted && mounted) {
      setState(() => _setSubmitted(false));
    } else if (mounted) {
      setState(() {});
    }
    _suggestDebounce?.cancel();
    _suggestDebounce = Timer(const Duration(milliseconds: 220), () async {
      final list = await KugouApi.instance.getSearchSuggest(kw);
      if (!mounted || _ctrl.text.trim() != kw || _submitted) return;
      setState(() => _suggestions = list);
    });
  }

  void _setQueryProgrammatically(String kw) {
    _suppressCtrlListener = true;
    _lastObservedText = kw;
    _ctrl.text = kw;
    _ctrl.selection = TextSelection.collapsed(offset: kw.length);
    _suppressCtrlListener = false;
  }

  Future<void> _executeSearch(String raw, {bool reset = true}) async {
    final kw = raw.trim();
    if (kw.isEmpty) {
      setState(() {
        _setSubmitted(false);
        _suggestions = const [];
      });
      return;
    }
    if (reset) {
      FocusManager.instance.primaryFocus?.unfocus();
      _setQueryProgrammatically(kw);
      MeluneAppScope.of(context).recordSearchHistory(kw);
    }

    final seq = reset ? ++_searchSeq : _searchSeq;
    setState(() {
      _setSubmitted(true);
      _suggestions = const [];
      if (reset) {
        _searching = true;
      } else {
        _loadingMore = true;
      }
    });

    final app = MeluneAppScope.of(context);
    try {
      if (_activePluginId != null) {
        final nextPage = reset ? 1 : _pluginPage + 1;
        final res = await app.pluginHub.searchPluginTracks(
          kw,
          pluginId: _activePluginId,
          page: nextPage,
        );
        if (seq != _searchSeq || !mounted) return;
        if (reset) {
          _pluginSongs = res;
          _pluginPage = 1;
          _pluginHasMore = res.length >= 15;
        } else {
          final seen = _pluginSongs.map((s) => '${s.id}:${s.hash}').toSet();
          final fresh =
              res.where((s) => seen.add('${s.id}:${s.hash}')).toList();
          _pluginSongs = [..._pluginSongs, ...fresh];
          _pluginPage = nextPage;
          _pluginHasMore = fresh.isNotEmpty && res.length >= 15;
        }
      } else if (_tab == 0) {
        final nextPage = reset ? 1 : _songsPage + 1;
        final res = await KugouApi.instance.searchSongs(
          kw,
          page: nextPage,
          pageSize: 30,
        );
        if (seq != _searchSeq || !mounted) return;
        if (reset) {
          _songs = res;
          _songsPage = 1;
          _songsHasMore = res.length >= 20;
        } else {
          final seen = _songs.map((s) => s.hash.toLowerCase()).toSet();
          final fresh =
              res.where((s) => seen.add(s.hash.toLowerCase())).toList();
          _songs = [..._songs, ...fresh];
          _songsPage = nextPage;
          _songsHasMore = fresh.isNotEmpty && res.length >= 20;
        }
      } else if (_tab == 1) {
        final nextPage = reset ? 1 : _playlistsPage + 1;
        final res = await KugouApi.instance.searchPlaylists(kw, page: nextPage);
        if (seq != _searchSeq || !mounted) return;
        if (reset) {
          _playlists = res;
          _playlistsPage = 1;
          _playlistsHasMore = res.length >= 15;
        } else {
          final seen = _playlists.map((p) => p.globalCollectionId).toSet();
          final fresh =
              res.where((p) => seen.add(p.globalCollectionId)).toList();
          _playlists = [..._playlists, ...fresh];
          _playlistsPage = nextPage;
          _playlistsHasMore = fresh.isNotEmpty && res.length >= 15;
        }
      } else if (_tab == 2) {
        final nextPage = reset ? 1 : _artistsPage + 1;
        final res = await KugouApi.instance.searchArtists(kw, page: nextPage);
        if (seq != _searchSeq || !mounted) return;
        if (reset) {
          _artists = res;
          _artistsPage = 1;
          _artistsHasMore = res.length >= 15;
        } else {
          final seen = _artists.map((a) => a.authorId).toSet();
          final fresh = res.where((a) => seen.add(a.authorId)).toList();
          _artists = [..._artists, ...fresh];
          _artistsPage = nextPage;
          _artistsHasMore = fresh.isNotEmpty && res.length >= 15;
        }
      } else {
        final nextPage = reset ? 1 : _albumsPage + 1;
        final res = await KugouApi.instance.searchAlbums(kw, page: nextPage);
        if (seq != _searchSeq || !mounted) return;
        if (reset) {
          _albums = res;
          _albumsPage = 1;
          _albumsHasMore = res.length >= 15;
        } else {
          final seen = _albums.map((a) => a.albumId).toSet();
          final fresh = res.where((a) => seen.add(a.albumId)).toList();
          _albums = [..._albums, ...fresh];
          _albumsPage = nextPage;
          _albumsHasMore = fresh.isNotEmpty && res.length >= 15;
        }
      }
    } finally {
      if (seq == _searchSeq && mounted) {
        setState(() {
          _searching = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final hasQuery = _ctrl.text.trim().isNotEmpty;
    final searchPlugins = app.pluginHub.activeSearchPlugins;

    // Reset active plugin if plugin was disabled/uninstalled
    if (_activePluginId != null &&
        !searchPlugins.any((p) => p.manifest.id == _activePluginId)) {
      _activePluginId = null;
    }

    // Build multi-tab Hot Search list with clean fallback to app.hotKeywords
    final hotTabs = app.hotSearchTabs.isNotEmpty
        ? app.hotSearchTabs
        : [
            HotSearchTabItem(
              title: '热搜榜',
              keywords: app.hotKeywords.isNotEmpty
                  ? app.hotKeywords
                  : const [
                      '王菲 暗涌',
                      '周杰伦',
                      '陈奕迅',
                      '林俊杰',
                      '邓紫棋',
                      '薛之谦',
                      '方大同',
                      'Taylor Swift',
                      '陶喆',
                      '毛不易',
                    ],
            ),
          ];
    final safeHotTabIdx = _hotTabIdx.clamp(0, hotTabs.length - 1);
    final activeHotKeywords = hotTabs[safeHotTabIdx].keywords;

    final pinnedTopMode = widget.onBack != null || widget.compactEmbedded;
    final listTopPad = pinnedTopMode
        ? (widget.compactEmbedded ? 70.0 : topPad + 72.0)
        : topPad + 54.0;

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
                  EdgeInsets.fromLTRB(0, listTopPad, 0, widget.bottomInset),
              sliver: SliverList.list(
                children: [
                  if (!pinnedTopMode) ...[
                    // Large Header (`搜索`) for Desktop / iPad Sidebar Search
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Opacity(
                        opacity: (1.0 - compactAlpha).clamp(0.0, 1.0),
                        child: Row(
                          children: [
                            Text(
                              '搜索',
                              style: TextStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.9,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const Spacer(),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Multi-Source Plugin Search Switcher Pills (always visible when search plugins installed!)
                  if (searchPlugins.isNotEmpty) ...[
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        physics: const BouncingScrollPhysics(),
                        children: [
                          AppleGlassPillButton(
                            label: '酷狗音乐',
                            height: 34,
                            horizontalPadding: 14,
                            fontSize: 13,
                            accentFill: _activePluginId == null,
                            onTap: () {
                              if (_activePluginId == null) return;
                              MeluneNativeSystem.instance.haptic('selection');
                              setState(() => _activePluginId = null);
                              if (_submitted && _ctrl.text.trim().isNotEmpty) {
                                _executeSearch(_ctrl.text, reset: true);
                              }
                            },
                          ),
                          for (final p in searchPlugins) ...[
                            const SizedBox(width: 8),
                            AppleGlassPillButton(
                              icon: resolvePluginVisual(p.manifest).icon,
                              label: p.manifest.name,
                              height: 34,
                              horizontalPadding: 13,
                              fontSize: 13,
                              accentFill: _activePluginId == p.manifest.id,
                              onTap: () {
                                if (_activePluginId == p.manifest.id) return;
                                MeluneNativeSystem.instance.haptic('selection');
                                setState(
                                  () => _activePluginId = p.manifest.id,
                                );
                                if (_submitted && _ctrl.text.trim().isNotEmpty) {
                                  _executeSearch(_ctrl.text, reset: true);
                                }
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Frameless Top Search Capsule ONLY when not pinned at top & not using embedded bottom bar
                  if (!_useEmbedded && !pinnedTopMode) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _buildTopGlassSearchCapsule(context, hasQuery),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Live Autocomplete Suggestions
                  if (!_submitted && _suggestions.isNotEmpty) ...[
                    for (var i = 0; i < _suggestions.length; i++) ...[
                      AppleSpringTap(
                        onTap: () => _executeSearch(_suggestions[i]),
                        pressedScale: 0.985,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.search,
                                size: 16,
                                color: ApplePalette.tertiaryLabel(context),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  _suggestions[i],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (i < _suggestions.length - 1)
                        const AppleHairline(indent: 48),
                    ],
                  ] else if (!_submitted) ...[
                    // Recent Search Glass Pills
                    if (app.searchHistory.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Text(
                              '最近搜索',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const Spacer(),
                            GestureDetector(
                              onTap: app.clearSearchHistory,
                              child: Text(
                                '清除',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.accent(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final kw in app.searchHistory)
                              AppleGlassPillButton(
                                label: kw,
                                height: 34,
                                horizontalPadding: 14,
                                fontSize: 13,
                                onTap: () => _executeSearch(kw),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],

                    // Apple Music 2-Column Colorful Editorial Browse Categories
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        '浏览分类',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: ApplePalette.label(context),
                        ),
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
                          childAspectRatio: 1.92,
                        ),
                        itemCount: _browseCategories.length,
                        itemBuilder: (context, idx) {
                          final cat = _browseCategories[idx];
                          return AppleSpringTap(
                            onTap: () => _executeSearch(cat.query),
                            pressedScale: 0.96,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [cat.a, cat.b],
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    right: -6,
                                    bottom: -8,
                                    child: Icon(
                                      cat.icon,
                                      size: 56,
                                      color: const Color(0x28FFFFFF),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Align(
                                      alignment: Alignment.bottomLeft,
                                      child: Text(
                                        cat.title,
                                        style: const TextStyle(
                                          fontSize: 16.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.2,
                                          color: Colors.white,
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
                    const SizedBox(height: 26),

                    // Multi-Tab Hot Search Ranking List
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        '热门搜索',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    if (hotTabs.length > 1) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          physics: const BouncingScrollPhysics(),
                          itemCount: hotTabs.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, idx) {
                            final active = safeHotTabIdx == idx;
                            return AppleGlassPillButton(
                              label: hotTabs[idx].title,
                              height: 34,
                              horizontalPadding: 14,
                              fontSize: 13,
                              accentFill: active,
                              onTap: () {
                                MeluneNativeSystem.instance.haptic('selection');
                                setState(() => _hotTabIdx = idx);
                              },
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Container(
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: ApplePalette.cardBorder(context),
                          ),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0;
                                i < activeHotKeywords.take(12).length;
                                i++) ...[
                              AppleSpringTap(
                                onTap: () =>
                                    _executeSearch(activeHotKeywords[i]),
                                pressedScale: 0.985,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 24,
                                        child: Text(
                                          '${i + 1}',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w800,
                                            color: i < 3
                                                ? ApplePalette.accent(context)
                                                : ApplePalette.tertiaryLabel(
                                                    context,
                                                  ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          activeHotKeywords[i],
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: ApplePalette.label(context),
                                          ),
                                        ),
                                      ),
                                      if (safeHotTabIdx == 0 && i < 2)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ApplePalette.accent(context)
                                                .withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            'HOT',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                              color:
                                                  ApplePalette.accent(context),
                                            ),
                                          ),
                                        )
                                      else if (safeHotTabIdx == 0 && i == 2)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0x2630D158),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: const Text(
                                            'NEW',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF30D158),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (i < activeHotKeywords.take(12).length - 1)
                                const AppleHairline(indent: 48),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ] else ...[
                    // 4-Category Real Jelly-Droplet Segmented Control (for KuGou catalog)
                    if (_activePluginId == null) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: AppleGlassSegmentBar<int>(
                          value: _tab,
                          onChanged: (next) {
                            setState(() => _tab = next);
                            _executeSearch(_ctrl.text, reset: true);
                          },
                          segments: const [
                            (0, '单曲'),
                            (1, '歌单'),
                            (2, '歌手'),
                            (3, '专辑'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    if (_searching)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            _activePluginId != null
                                ? '正在通过插件源检索…'
                                : '正在全库检索…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else
                      _buildResults(context, app),
                  ],
                ],
              ),
            ),
          ],
        ),

        // Pinned Top Water-Droplet Search Bar (Mobile Search / Car Embedded) — NEVER unmounts on keyboard rise!
        if (pinnedTopMode)
          Positioned(
            key: const ValueKey('melune_pinned_top_search_bar'),
            left: 0,
            right: 0,
            top: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(
                16,
                widget.compactEmbedded ? 10 : topPad + 10,
                16,
                10,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.72, 1.0],
                  colors: [
                    ApplePalette.canvas(context),
                    ApplePalette.canvas(context).withValues(alpha: 0.90),
                    ApplePalette.canvas(context).withValues(alpha: 0.0),
                  ],
                ),
              ),
              child: widget.expandProgress != null
                  ? AnimatedBuilder(
                      animation: widget.expandProgress!,
                      builder: (ctx, child) {
                        final p = widget.expandProgress!.value.clamp(0.0, 1.0);
                        final sx = 0.78 + 0.22 * p;
                        final dy = (1.0 - p) * -10.0;
                        return Opacity(
                          opacity: (p * 1.4).clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, dy),
                            child: Transform.scale(
                              scaleX: sx,
                              scaleY: 0.92 + 0.08 * p,
                              alignment: Alignment.centerRight,
                              child: child,
                            ),
                          ),
                        );
                      },
                      child: _buildPinnedTopSearchRow(context, hasQuery),
                    )
                  : _buildPinnedTopSearchRow(context, hasQuery),
            ),
          )
        else
          // Zero-Hairline iOS 26 Feathered Header + Real User Avatar Orb (Desktop / iPad Sidebar)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: '搜索',
              trailing: MeluneAvatarOrb(
                onTap: () => showAccountSettingsSheet(context),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPinnedTopSearchRow(BuildContext context, bool hasQuery) {
    return Row(
      children: [
        if (widget.onBack != null || _submitted) ...[
          AppleGlassCircleButton(
            icon: CupertinoIcons.chevron_back,
            size: 46,
            iconSize: 20,
            onTap: () {
              // Fixes #137: returning from search results/category list steps back to
              // Search discovery first instead of kicking straight back to Home!
              if (_submitted) {
                _clearSubmittedResults();
              } else {
                widget.onBack?.call();
              }
            },
          ),
          const SizedBox(width: 10),
        ],
        Expanded(child: _buildTopGlassSearchCapsule(context, hasQuery)),
      ],
    );
  }

  Widget _buildTopGlassSearchCapsule(BuildContext context, bool hasQuery) {
    return LiquidGlass(
      key: const ValueKey('melune_top_search_capsule'),
      style: AppleGlass.dropletOf(context),
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.only(left: 15, right: 8),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.search,
                size: 18,
                color: ApplePalette.accent(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const ValueKey('melune_top_search_field'),
                  controller: _ctrl,
                  focusNode: widget.externalFocusNode,
                  maxLines: 1,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(
                    fontSize: 15.5,
                    color: ApplePalette.label(context),
                  ),
                  onSubmitted: _executeSearch,
                  decoration: const InputDecoration.collapsed(
                    hintText: '艺人、歌曲、歌词与更多内容',
                  ),
                ),
              ),
              if (hasQuery) ...[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    _setQueryProgrammatically('');
                    setState(() {
                      _submitted = false;
                      _suggestions = const [];
                    });
                    widget.externalFocusNode?.requestFocus();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(
                      CupertinoIcons.clear_thick_circled,
                      size: 17,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ),
                AppleSpringTap(
                  onTap: () => _executeSearch(_ctrl.text),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: ApplePalette.accent(context),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      '搜索',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ] else
                AppleSpringTap(
                  onTap: () {
                    MeluneNativeSystem.instance.haptic('light');
                    showAudioMatchSheet(context);
                  },
                  pressedScale: 0.86,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    child: Icon(
                      CupertinoIcons.waveform,
                      size: 20,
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

  Widget _buildResults(BuildContext context, MeluneAppState app) {
    if (_activePluginId != null) {
      if (_pluginSongs.isEmpty) return _emptyHint(context);
      return Column(
        children: [
          for (var i = 0; i < _pluginSongs.length; i++)
            MeluneTrackRow(
              song: _pluginSongs[i],
              isPlaying: app.currentSong?.id == _pluginSongs[i].id,
              onTap: () => app.playQueue(_pluginSongs, i),
              onMoreTap: () => showSongActionSheet(context, _pluginSongs[i]),
              showDivider: i < _pluginSongs.length - 1,
            ),
          if (_pluginHasMore) _loadMoreButton(),
        ],
      );
    }

    if (_tab == 0) {
      if (_songs.isEmpty) return _emptyHint(context);
      return Column(
        children: [
          for (var i = 0; i < _songs.length; i++)
            MeluneTrackRow(
              song: _songs[i],
              isPlaying: app.currentSong?.hash == _songs[i].hash &&
                  _songs[i].hash.isNotEmpty,
              onTap: () => app.playQueue(_songs, i),
              onMoreTap: () => showSongActionSheet(context, _songs[i]),
              showDivider: i < _songs.length - 1,
            ),
          if (_songsHasMore) _loadMoreButton(),
        ],
      );
    }

    if (_tab == 1) {
      if (_playlists.isEmpty) return _emptyHint(context);
      return Column(
        children: [
          for (var i = 0; i < _playlists.length; i++) ...[
            AppleSpringTap(
              onTap: () => Navigator.of(context).push(
                appleSlideRoute(PlaylistDetailPage(playlist: _playlists[i])),
              ),
              pressedScale: 0.985,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                child: Row(
                  children: [
                    MeluneArtwork(
                      url: _playlists[i].coverUrl,
                      size: 54,
                      radius: 10,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _playlists[i].name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_playlists[i].songCount} 首 · ${_playlists[i].creator}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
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
            if (i < _playlists.length - 1) const AppleHairline(indent: 86),
          ],
          if (_playlistsHasMore) _loadMoreButton(),
        ],
      );
    }

    if (_tab == 2) {
      if (_artists.isEmpty) return _emptyHint(context);
      return Column(
        children: [
          for (var i = 0; i < _artists.length; i++) ...[
            AppleSpringTap(
              onTap: () => Navigator.of(context).push(
                appleSlideRoute(ArtistDetailPage(artist: _artists[i])),
              ),
              pressedScale: 0.985,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                child: Row(
                  children: [
                    MeluneArtwork(
                      url: _artists[i].avatarUrl,
                      size: 54,
                      circular: true,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _artists[i].name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_artists[i].songCount} 首单曲 · ${_artists[i].albumCount} 张专辑',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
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
            if (i < _artists.length - 1) const AppleHairline(indent: 86),
          ],
          if (_artistsHasMore) _loadMoreButton(),
        ],
      );
    }

    if (_albums.isEmpty) return _emptyHint(context);
    return Column(
      children: [
        for (var i = 0; i < _albums.length; i++) ...[
          AppleSpringTap(
            onTap: () => Navigator.of(context).push(
              appleSlideRoute(AlbumDetailPage(album: _albums[i])),
            ),
            pressedScale: 0.985,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
              child: Row(
                children: [
                  MeluneArtwork(
                    url: _albums[i].coverUrl,
                    size: 54,
                    radius: 10,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _albums[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.label(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_albums[i].artist} · ${_albums[i].publishDate}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ],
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
          if (i < _albums.length - 1) const AppleHairline(indent: 86),
        ],
        if (_albumsHasMore) _loadMoreButton(),
      ],
    );
  }

  Widget _loadMoreButton() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Center(
        child: AppleGlassPillButton(
          label: _loadingMore ? '加载中…' : '加载更多',
          height: 38,
          horizontalPadding: 22,
          fontSize: 13,
          onTap: () {
            if (!_loadingMore) _executeSearch(_ctrl.text, reset: false);
          },
        ),
      ),
    );
  }

  Widget _emptyHint(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: Text(
          '未找到相关结果',
          style: TextStyle(
            fontSize: 14,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
      ),
    );
  }
}
