import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 1:1 Flutter native port of original MELUNE PC `DesktopRightInspector.vue`:
/// - 320px independent 3rd-column 16px rounded floating island with subtle cover aura
/// - Persistent top Apple Music Now Playing card (64×64 hover-to-expand + metadata + heart)
/// - Zero-flicker `IndexedStack` 4 tabs: `歌词 | 待播 | 评论 | 相似`
class PcRightInspector extends StatefulWidget {
  const PcRightInspector({super.key, required this.pc});

  final PcWorkspaceState pc;

  @override
  State<PcRightInspector> createState() => _PcRightInspectorState();
}

class _PcRightInspectorState extends State<PcRightInspector> {
  final TextEditingController _queueFilterCtrl = TextEditingController();
  final TextEditingController _commentCtrl = TextEditingController();
  String _queueFilter = '';
  bool _coverHovered = false;

  // Comments state
  int _commentSongMixId = -1;
  String _commentSpecialId = '';
  bool _commentsHot = true;
  bool _loadingComments = false;
  List<SongComment> _comments = const [];
  final Set<String> _likedComments = <String>{};
  String? _expandedCommentId;
  List<SongComment> _floorReplies = const [];

  // Similar tracks state
  int _similarSongMixId = -1;
  bool _loadingSimilar = false;
  List<Song> _similarSongs = const [];

  @override
  void dispose() {
    _queueFilterCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  void _syncTrackFeeds(MeluneAppState app) {
    final mixId = app.currentSong?.mixSongId ?? 0;
    if (mixId <= 0) return;
    if (widget.pc.inspectorTab == PcInspectorTab.comments && mixId != _commentSongMixId) {
      _commentSongMixId = mixId;
      unawaited(_fetchComments(mixId));
    }
    if (widget.pc.inspectorTab == PcInspectorTab.similar && mixId != _similarSongMixId) {
      _similarSongMixId = mixId;
      unawaited(_fetchSimilar(mixId));
    }
  }

  Future<void> _fetchComments(int mixId) async {
    if (!mounted) return;
    setState(() {
      _loadingComments = true;
      _expandedCommentId = null;
      _floorReplies = const [];
    });
    final res = await KugouApi.instance.getSongCommentsRanked(
      mixId,
      mode: _commentsHot ? 'hot' : 'newest',
      pageSize: 30,
    );
    if (!mounted || mixId != _commentSongMixId) return;
    setState(() {
      if (res.specialId.isNotEmpty) _commentSpecialId = res.specialId;
      _comments = res.comments;
      _loadingComments = false;
    });
  }

  Future<void> _toggleFloorReplies(int mixId, SongComment comment) async {
    if (_expandedCommentId == comment.id) {
      setState(() {
        _expandedCommentId = null;
        _floorReplies = const [];
      });
      return;
    }
    setState(() {
      _expandedCommentId = comment.id;
      _floorReplies = const [];
    });
    final res = await KugouApi.instance.getCommentFloorReplies(
      specialId: comment.specialId.isNotEmpty ? comment.specialId : _commentSpecialId,
      tid: comment.tid.isNotEmpty ? comment.tid : comment.id,
    );
    if (!mounted || _expandedCommentId != comment.id) return;
    setState(() => _floorReplies = res.replies);
  }

  Future<void> _fetchSimilar(int mixId) async {
    if (!mounted) return;
    setState(() => _loadingSimilar = true);
    final list = await KugouApi.instance.getRelatedSongs(mixId, pageSize: 24);
    if (!mounted || mixId != _similarSongMixId) return;
    setState(() {
      _similarSongs = list;
      _loadingSimilar = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final song = app.currentSong;
    _syncTrackFeeds(app);

    final tabIndex = widget.pc.inspectorTab.index;
    final prismTokens = PcPrismTokens.resolve(
      app.colorStyle,
      reducedTransparency: app.glassPreset == GlassPreset.off,
    );
    final ambientOn =
        app.desktopAmbientTint && app.colorStyle != ColorStyle.monochrome;

    return Container(
      key: const ValueKey('pc_right_inspector'),
      width: 324,
      decoration: BoxDecoration(
        color: dark
            ? prismTokens.inspectorBgDark
            : prismTokens.inspectorBgLight,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: dark ? const Color(0x28FFFFFF) : const Color(0x70FFFFFF),
          width: 0.9,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: dark ? 0.24 : 0.05),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Full-Height 3-Orb Dynamic Album Prism Wash (1:1 MELUNE v2.9.1!)
          Positioned.fill(
            child: PcPrismWashLayer(
              surface: PcPrismWashSurface.inspector,
              colors: app.fluidColors,
              style: app.colorStyle,
              enabled: ambientOn,
            ),
          ),

          Column(
            children: [
              // 1. Sliding 4-Tab Segmented Pill Bar + Close Button
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: dark
                              ? const Color(0x18FFFFFF)
                              : const Color(0x0F0B0D14),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: dark
                                ? const Color(0x18FFFFFF)
                                : const Color(0x100B0D14),
                            width: 0.6,
                          ),
                        ),
                        child: Stack(
                          children: [
                            // Smooth sliding active pill indicator
                            AnimatedAlign(
                              alignment: Alignment(
                                -1.0 + (tabIndex * 2.0 / 3.0),
                                0,
                              ),
                              duration: const Duration(milliseconds: 150),
                              curve: Curves.easeOutCubic,
                              child: FractionallySizedBox(
                                widthFactor: 0.25,
                                heightFactor: 1.0,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: dark
                                        ? const Color(0x36FFFFFF)
                                        : const Color(0xF5FFFFFF),
                                    borderRadius: BorderRadius.circular(8),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFF000000)
                                            .withValues(
                                          alpha: dark ? 0.22 : 0.08,
                                        ),
                                        blurRadius: 8,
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
                                  (PcInspectorTab.lyrics, context.tr('pc.tabLyrics', '歌词')),
                                  (PcInspectorTab.queue, context.tr('pc.tabQueue', '待播')),
                                  (PcInspectorTab.comments, context.tr('pc.tabComments', '评论')),
                                  (PcInspectorTab.similar, context.tr('pc.tabSimilar', '相似')),
                                ])
                                  Expanded(
                                    child: MouseRegion(
                                      cursor: SystemMouseCursors.click,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () =>
                                            widget.pc.selectInspectorTab(t.$1),
                                        child: Center(
                                          child: Text(
                                            t.$2,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight:
                                                  widget.pc.inspectorTab == t.$1
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                              color:
                                                  widget.pc.inspectorTab == t.$1
                                                      ? ApplePalette.label(
                                                          context,
                                                        )
                                                      : ApplePalette
                                                          .secondaryLabel(
                                                          context,
                                                        ),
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
                    ),
                    const SizedBox(width: 6),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => widget.pc.setInspectorOpen(false),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: ApplePalette.subtleFill(context),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            CupertinoIcons.xmark,
                            size: 13,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Persistent Apple Music Now Playing Card (64x64)
              if (song != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ApplePalette.subtleFill(context),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: ApplePalette.hairline(context),
                        width: 0.6,
                      ),
                    ),
                    child: Row(
                      children: [
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          onEnter: (_) => setState(() => _coverHovered = true),
                          onExit: (_) => setState(() => _coverHovered = false),
                          child: GestureDetector(
                            onTap: () => widget.pc.setImmersiveOpen(true),
                            child: Stack(
                              children: [
                                MeluneArtwork(
                                  url: app.activeDisplayCoverUrl,
                                  size: 62,
                                  radius: 10,
                                ),
                                if (_coverHovered)
                                  Container(
                                    width: 62,
                                    height: 62,
                                    decoration: BoxDecoration(
                                      color: const Color(0x8A000000),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: const Icon(
                                      CupertinoIcons.arrow_up_left_arrow_down_right,
                                      size: 20,
                                      color: Color(0xFFFFFFFF),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  GestureDetector(
                                    onTap: () => app.toggleFavorite(song),
                                    child: Icon(
                                      app.isFavorite(song)
                                          ? CupertinoIcons.heart_fill
                                          : CupertinoIcons.heart,
                                      size: 16,
                                      color: app.isFavorite(song)
                                          ? const Color(0xFFFF375F)
                                          : ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              GestureDetector(
                                onTap: () => widget.pc.openArtist(
                                  ArtistSummary(
                                    authorId: song.authorId ?? '',
                                    name: song.artist,
                                    avatarUrl: song.coverUrl,
                                  ),
                                ),
                                child: Text(
                                  song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Flexible(
                                    flex: 3,
                                    fit: FlexFit.loose,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: accent.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        app.audioSpec.displayLabel.isNotEmpty
                                            ? app.audioSpec.displayLabel
                                            : app.activeQuality.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (song.album.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Flexible(
                                      flex: 1,
                                      child: Text(
                                        song.album,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: ApplePalette.tertiaryLabel(context),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              const AppleHairline(),

              // 3. Persistent Zero-Flicker 4-Tab Content
              Expanded(
                child: IndexedStack(
                  index: tabIndex,
                  children: [
                    _buildLyricsTab(context, app, song),
                    _buildQueueTab(context, app),
                    _buildCommentsTab(context, app, song),
                    _buildSimilarTab(context, app, song),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLyricsTab(BuildContext context, MeluneAppState app, Song? song) {
    final offsetMs = app.lyricOffsetFor(song);
    final offsetText = offsetMs == 0
        ? '0.0s'
        : '${offsetMs > 0 ? '+' : ''}${(offsetMs / 1000).toStringAsFixed(1)}s';
    final dark = ApplePalette.isDark(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              if (app.lyrics.hasTranslation)
                _MiniChip(
                  label: '译',
                  active: app.showTranslation,
                  onTap: app.toggleTranslation,
                ),
              if (app.lyrics.hasRomanization) ...[
                const SizedBox(width: 6),
                _MiniChip(
                  label: '音',
                  active: app.showRomanization,
                  onTap: app.toggleRomanization,
                ),
              ],
              const Spacer(),
              _MiniChip(
                label: '-0.5s',
                active: false,
                onTap: () => app.adjustLyricOffset(-500),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Text(
                  offsetText,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ),
              _MiniChip(
                label: '+0.5s',
                active: false,
                onTap: () => app.adjustLyricOffset(500),
              ),
            ],
          ),
        ),
        Expanded(
          child: song == null
              ? Center(
                  child: Text(
                    '播放歌曲后同步显示逐字歌词',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                  child: KrcLyricsView(
                    onSeekMs: (ms) => app.seekTo(ms),
                    horizontalPadding: 14,
                    bottomPadding: 44,
                    lightSurface: !dark,
                    disableBlur: true,
                    fontSizeOverride: 18.5,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildQueueTab(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    final q = _queueFilter.trim().toLowerCase();
    final indexed = <({int idx, Song song})>[
      for (var i = 0; i < app.queue.length; i++)
        if (q.isEmpty ||
            app.queue[i].title.toLowerCase().contains(q) ||
            app.queue[i].artist.toLowerCase().contains(q))
          (idx: i, song: app.queue[i]),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.search,
                        size: 13,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: EditableText(
                          controller: _queueFilterCtrl,
                          focusNode: FocusNode(),
                          style: TextStyle(
                            fontSize: 12,
                            color: ApplePalette.label(context),
                          ),
                          cursorColor: accent,
                          backgroundCursorColor: const Color(0x00000000),
                          onChanged: (v) => setState(() => _queueFilter = v),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _MiniChip(
                label: '清空',
                active: false,
                onTap: () {
                  if (app.queue.isNotEmpty) {
                    app.clearQueue();
                  }
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              Text(
                '共 ${app.queue.length} 首待播',
                style: TextStyle(
                  fontSize: 11,
                  color: ApplePalette.tertiaryLabel(context),
                ),
              ),
              const Spacer(),
              Text(
                app.playMode.label,
                style: TextStyle(
                  fontSize: 11,
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: indexed.isEmpty
              ? Center(
                  child: Text(
                    '待播队列为空',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                  itemExtent: 50,
                  itemCount: indexed.length,
                  itemBuilder: (context, i) {
                    final item = indexed[i];
                    final isCur = item.idx == app.currentIndex;
                    return MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => app.playAtIndex(item.idx),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            color: isCur ? accent.withValues(alpha: 0.14) : null,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Row(
                            children: [
                              MeluneArtwork(url: item.song.coverUrl, size: 34, radius: 7),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: isCur ? FontWeight.w700 : FontWeight.w600,
                                        color: isCur ? accent : ApplePalette.label(context),
                                      ),
                                    ),
                                    Text(
                                      item.song.artist,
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
                              if (!isCur)
                                GestureDetector(
                                  onTap: () => app.removeFromQueue(item.idx),
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(
                                      CupertinoIcons.xmark,
                                      size: 12,
                                      color: ApplePalette.tertiaryLabel(context),
                                    ),
                                  ),
                                ),
                            ],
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

  Widget _buildCommentsTab(BuildContext context, MeluneAppState app, Song? song) {
    final mixId = song?.mixSongId ?? 0;
    final accent = ApplePalette.accent(context);

    if (mixId <= 0) {
      return Center(
        child: Text(
          '当前曲目暂无在线评论',
          style: TextStyle(fontSize: 12.5, color: ApplePalette.tertiaryLabel(context)),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Row(
            children: [
              _MiniChip(
                label: '热门',
                active: _commentsHot,
                onTap: () {
                  if (_commentsHot) return;
                  setState(() => _commentsHot = true);
                  unawaited(_fetchComments(mixId));
                },
              ),
              const SizedBox(width: 6),
              _MiniChip(
                label: '最新',
                active: !_commentsHot,
                onTap: () {
                  if (!_commentsHot) return;
                  setState(() => _commentsHot = false);
                  unawaited(_fetchComments(mixId));
                },
              ),
              const Spacer(),
              _MiniChip(
                label: '刷新',
                active: false,
                onTap: () => unawaited(_fetchComments(mixId)),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loadingComments
              ? Center(
                  child: Text(
                    '正在加载乐评…',
                    style: TextStyle(fontSize: 12, color: ApplePalette.secondaryLabel(context)),
                  ),
                )
              : (_comments.isEmpty
                  ? Center(
                      child: Text(
                        '暂无热评',
                        style: TextStyle(fontSize: 12.5, color: ApplePalette.tertiaryLabel(context)),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      itemCount: _comments.length,
                      separatorBuilder: (_, _) => const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: AppleHairline(),
                      ),
                      itemBuilder: (context, i) {
                        final c = _comments[i];
                        final liked = _likedComments.contains(c.id);
                        final expanded = _expandedCommentId == c.id;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                MeluneArtwork(
                                  url: c.avatarUrl,
                                  size: 24,
                                  radius: 12,
                                  circular: true,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    c.userName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      if (liked) {
                                        _likedComments.remove(c.id);
                                      } else {
                                        _likedComments.add(c.id);
                                      }
                                    });
                                    final spId = c.specialId.isNotEmpty
                                        ? c.specialId
                                        : _commentSpecialId;
                                    if (spId.isNotEmpty) {
                                      unawaited(
                                        KugouApi.instance.toggleCommentLike(
                                          specialId: spId,
                                          commentId: c.id,
                                        ),
                                      );
                                    }
                                  },
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        liked
                                            ? CupertinoIcons.hand_thumbsup_fill
                                            : CupertinoIcons.hand_thumbsup,
                                        size: 12,
                                        color: liked ? accent : ApplePalette.tertiaryLabel(context),
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        '${c.likeCount + (liked ? 1 : 0)}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: ApplePalette.tertiaryLabel(context),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              c.content,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            if (c.replyCount > 0) ...[
                              const SizedBox(height: 5),
                              GestureDetector(
                                onTap: () => unawaited(_toggleFloorReplies(mixId, c)),
                                child: Text(
                                  expanded ? '收起楼层回复' : '展开 ${c.replyCount} 条回复 ›',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: accent,
                                  ),
                                ),
                              ),
                              if (expanded && _floorReplies.isNotEmpty)
                                Container(
                                  margin: const EdgeInsets.only(top: 6),
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: ApplePalette.subtleFill(context),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      for (final r in _floorReplies.take(6))
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 4),
                                          child: Text(
                                            '${r.userName}：${r.content}',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              height: 1.35,
                                              color: ApplePalette.secondaryLabel(context),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                        );
                      },
                    )),
        ),
        // Inline comment composer
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: ApplePalette.hairline(context), width: 0.6)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.centerLeft,
                  child: EditableText(
                    controller: _commentCtrl,
                    focusNode: FocusNode(),
                    style: TextStyle(fontSize: 12, color: ApplePalette.label(context)),
                    cursorColor: accent,
                    backgroundCursorColor: const Color(0x00000000),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              AppleGlassPillButton(
                label: '发送',
                accentFill: true,
                height: 30,
                horizontalPadding: 11,
                fontSize: 11.5,
                onTap: () async {
                  final text = _commentCtrl.text.trim();
                  if (text.isEmpty || song == null) return;
                  final r = await KugouApi.instance.sendSongComment(
                    song: song,
                    content: text,
                    specialId: _commentSpecialId,
                  );
                  app.showToast(r.message);
                  if (r.ok) {
                    _commentCtrl.clear();
                    unawaited(_fetchComments(mixId));
                  }
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSimilarTab(BuildContext context, MeluneAppState app, Song? song) {
    final mixId = song?.mixSongId ?? 0;
    if (mixId <= 0) {
      return Center(
        child: Text(
          '播放酷狗在线歌曲即可发现相似好歌',
          style: TextStyle(fontSize: 12.5, color: ApplePalette.tertiaryLabel(context)),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Row(
            children: [
              Text(
                '相似推荐 (${_similarSongs.length})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const Spacer(),
              if (_similarSongs.isNotEmpty)
                _MiniChip(
                  label: '播放全部',
                  active: true,
                  onTap: () => app.playQueue(_similarSongs, 0),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loadingSimilar
              ? Center(
                  child: Text(
                    '正在发掘相似曲目…',
                    style: TextStyle(fontSize: 12, color: ApplePalette.secondaryLabel(context)),
                  ),
                )
              : (_similarSongs.isEmpty
                  ? Center(
                      child: Text(
                        '暂无相似歌曲推荐',
                        style: TextStyle(fontSize: 12.5, color: ApplePalette.tertiaryLabel(context)),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 16),
                      itemExtent: 52,
                      itemCount: _similarSongs.length,
                      itemBuilder: (context, i) {
                        final s = _similarSongs[i];
                        return MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => app.playQueue(_similarSongs, i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                              child: Row(
                                children: [
                                  MeluneArtwork(url: s.coverUrl, size: 36, radius: 8),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: ApplePalette.label(context),
                                          ),
                                        ),
                                        Text(
                                          s.artist,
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
                                  GestureDetector(
                                    onTap: () => app.addNextInQueue(s),
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Icon(
                                        CupertinoIcons.text_insert,
                                        size: 14,
                                        color: ApplePalette.secondaryLabel(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    )),
        ),
      ],
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            color: active ? accent.withValues(alpha: 0.18) : ApplePalette.subtleFill(context),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: active ? accent : ApplePalette.secondaryLabel(context),
            ),
          ),
        ),
      ),
    );
  }
}
