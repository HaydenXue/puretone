import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_context_menu.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/add_to_playlist_sheet.dart';
import 'package:melune_v3/ui/sheets/comments_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';

enum _PcSortColumn { order, title, artist, album, duration }

/// 1:1 Flutter native port of original MELUNE PC `DesktopSongTable.vue`:
/// - 5 sortable columns: `# | 歌曲 | 歌手 | 专辑 | 时长`
/// - Fixed `itemExtent: 54` virtualized rendering (120Hz on 10,000+ track playlists)
/// - Alternating subtle zebra stripes, hover play orb & quick actions (Heart / Next / More)
/// - Double-click plays track, right-click opens anchored Liquid Glass `PcContextMenu`
/// - Ctrl / Shift / checkbox multi-select with floating batch action bar!
class PcSongTable extends StatefulWidget {
  const PcSongTable({
    super.key,
    required this.songs,
    required this.pc,
    this.filterQuery = '',
    this.onRemoveSong,
    this.removeLabel,
    this.headerWidget,
    this.stickyTitle,
    this.stickySubtitle,
    this.stickyCoverUrl,
    this.onStickyPlayAll,
    this.onStickyShuffle,
    this.emptyTitle = '暂无歌曲',
    this.bottomPadding = 112,
    this.externalMultiSelect,
    this.onMultiSelectChanged,
  });

  final List<Song> songs;
  final PcWorkspaceState pc;
  final String filterQuery;
  final void Function(Song song)? onRemoveSong;
  final String? removeLabel;
  final Widget? headerWidget;
  final String? stickyTitle;
  final String? stickySubtitle;
  final String? stickyCoverUrl;
  final VoidCallback? onStickyPlayAll;
  final VoidCallback? onStickyShuffle;
  final String emptyTitle;
  final double bottomPadding;
  final bool? externalMultiSelect;
  final ValueChanged<bool>? onMultiSelectChanged;

  @override
  State<PcSongTable> createState() => _PcSongTableState();
}

class _PcSongTableState extends State<PcSongTable> {
  final ScrollController _scrollCtrl = ScrollController();
  final ValueNotifier<bool> _stickyHeaderVisible = ValueNotifier<bool>(false);
  _PcSortColumn _sortCol = _PcSortColumn.order;
  bool _sortAsc = true;
  bool _multiSelectMode = false;
  final Set<String> _selectedIds = <String>{};
  int? _lastAnchorIdx;

  bool get _effectiveMultiSelect =>
      widget.externalMultiSelect ?? _multiSelectMode;

  void _setMultiSelect(bool value) {
    setState(() {
      _multiSelectMode = value;
      if (!value) _selectedIds.clear();
    });
    widget.onMultiSelectChanged?.call(value);
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || widget.stickyTitle == null) return;
    final next = _scrollCtrl.offset > 168;
    if (next != _stickyHeaderVisible.value) {
      _stickyHeaderVisible.value = next;
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    widget.pc.locateCurrentTrigger.addListener(_scrollToCurrentSong);
  }

  @override
  void didUpdateWidget(covariant PcSongTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pc != widget.pc) {
      oldWidget.pc.locateCurrentTrigger.removeListener(_scrollToCurrentSong);
      widget.pc.locateCurrentTrigger.addListener(_scrollToCurrentSong);
    }
    if (widget.externalMultiSelect != null &&
        widget.externalMultiSelect != oldWidget.externalMultiSelect) {
      _multiSelectMode = widget.externalMultiSelect!;
      if (!_multiSelectMode) _selectedIds.clear();
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _stickyHeaderVisible.dispose();
    widget.pc.locateCurrentTrigger.removeListener(_scrollToCurrentSong);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToCurrentSong() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final app = MeluneAppScope.maybeOf(context);
    final cur = app?.currentSong;
    if (cur == null) return;
    final visible = _computeVisibleSongs();
    final idx = visible.indexWhere(
      (s) =>
          s.id == cur.id ||
          (s.hash.isNotEmpty &&
              s.hash.toLowerCase() == cur.hash.toLowerCase()),
    );
    if (idx < 0) return;
    final headerAllowance = widget.headerWidget != null ? 240.0 : 40.0;
    final target = (headerAllowance + idx * 54.0 - 140.0)
        .clamp(0.0, _scrollCtrl.position.maxScrollExtent);
    unawaited(
      _scrollCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 340),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _toggleSort(_PcSortColumn col) {
    setState(() {
      if (_sortCol == col) {
        _sortAsc = !_sortAsc;
      } else {
        _sortCol = col;
        _sortAsc = true;
      }
    });
  }

  List<Song> _computeVisibleSongs() {
    final q = widget.filterQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<Song>.from(widget.songs)
        : widget.songs
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q) ||
                  s.album.toLowerCase().contains(q),
            )
            .toList();

    if (_sortCol == _PcSortColumn.order) {
      return _sortAsc ? filtered : filtered.reversed.toList();
    }
    filtered.sort((a, b) {
      final cmp = switch (_sortCol) {
        _PcSortColumn.title => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        _PcSortColumn.artist => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
        _PcSortColumn.album => a.album.toLowerCase().compareTo(b.album.toLowerCase()),
        _PcSortColumn.duration => a.durationSec.compareTo(b.durationSec),
        _PcSortColumn.order => 0,
      };
      return _sortAsc ? cmp : -cmp;
    });
    return filtered;
  }

  void _handleRowTap(List<Song> list, int index, Song song) {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    final ctrlDown = keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight) ||
        keys.contains(LogicalKeyboardKey.metaLeft) ||
        keys.contains(LogicalKeyboardKey.metaRight);
    final shiftDown = keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight);

    if (_effectiveMultiSelect || ctrlDown || shiftDown) {
      setState(() {
        _multiSelectMode = true;
        if (shiftDown && _lastAnchorIdx != null) {
          final start = _lastAnchorIdx! < index ? _lastAnchorIdx! : index;
          final end = _lastAnchorIdx! > index ? _lastAnchorIdx! : index;
          for (var i = start; i <= end && i < list.length; i++) {
            _selectedIds.add(list[i].id);
          }
        } else {
          if (_selectedIds.contains(song.id)) {
            _selectedIds.remove(song.id);
          } else {
            _selectedIds.add(song.id);
          }
          _lastAnchorIdx = index;
        }
        if (_selectedIds.isEmpty && !ctrlDown && !shiftDown) {
          _multiSelectMode = false;
        }
      });
      widget.onMultiSelectChanged?.call(_multiSelectMode);
    } else {
      _lastAnchorIdx = index;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final visible = _computeVisibleSongs();
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final curSong = app.currentSong;
    final hasCurrentInList = curSong != null &&
        visible.any(
          (s) =>
              s.id == curSong.id ||
              (s.hash.isNotEmpty &&
                  curSong.hash.toLowerCase() == s.hash.toLowerCase()),
        );
    final multiActive = _effectiveMultiSelect;

    return LayoutBuilder(
      builder: (context, tableBox) {
        final showAlbumCol = tableBox.maxWidth >= 660;
        final showQualityBadge = tableBox.maxWidth >= 500;
        final rightColWidth = showAlbumCol
            ? 208.0
            : (showQualityBadge ? 168.0 : 124.0);

        return Stack(
      children: [
        CustomScrollView(
          controller: _scrollCtrl,
          physics: const BouncingScrollPhysics(),
          slivers: [
            if (widget.headerWidget != null)
              SliverToBoxAdapter(child: widget.headerWidget!),

            // Seamless Sticky Responsive Sortable Table Header (hides Album < 660px & embeds Locate Current!)
            SliverPersistentHeader(
              pinned: true,
              delegate: _PcTableHeaderDelegate(
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: dark
                        ? const Color(0xDC0D0F16)
                        : const Color(0xE8F4F6FA),
                    border: Border(
                      bottom: BorderSide(
                        color: ApplePalette.hairline(context),
                        width: 0.7,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _setMultiSelect(!multiActive),
                          child: Row(
                            children: [
                              Icon(
                                multiActive
                                    ? CupertinoIcons.checkmark_square_fill
                                    : CupertinoIcons.number,
                                size: 12.5,
                                color: multiActive
                                    ? accent
                                    : ApplePalette.tertiaryLabel(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        flex: showAlbumCol ? 38 : 48,
                        child: _SortableHeaderCell(
                          label: '歌曲',
                          active: _sortCol == _PcSortColumn.title,
                          asc: _sortAsc,
                          onTap: () => _toggleSort(_PcSortColumn.title),
                        ),
                      ),
                      Expanded(
                        flex: showAlbumCol ? 20 : 28,
                        child: _SortableHeaderCell(
                          label: '歌手',
                          active: _sortCol == _PcSortColumn.artist,
                          asc: _sortAsc,
                          onTap: () => _toggleSort(_PcSortColumn.artist),
                        ),
                      ),
                      if (showAlbumCol)
                        Expanded(
                          flex: 20,
                          child: _SortableHeaderCell(
                            label: '专辑',
                            active: _sortCol == _PcSortColumn.album,
                            asc: _sortAsc,
                            onTap: () => _toggleSort(_PcSortColumn.album),
                          ),
                        ),
                      SizedBox(
                        width: rightColWidth,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (hasCurrentInList) ...[
                              MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  key: const ValueKey('pc_locate_current_btn'),
                                  onTap: _scrollToCurrentSong,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(
                                        alpha: dark ? 0.18 : 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: accent.withValues(alpha: 0.34),
                                        width: 0.7,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          CupertinoIcons.location_fill,
                                          size: 10.5,
                                          color: accent,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          '定位当前',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: accent,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            _SortableHeaderCell(
                              label: '时长',
                              active: _sortCol == _PcSortColumn.duration,
                              asc: _sortAsc,
                              onTap: () => _toggleSort(_PcSortColumn.duration),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            if (visible.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 64),
                  child: Center(
                    child: Text(
                      widget.emptyTitle,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(12, 6, 12, widget.bottomPadding),
                sliver: SliverFixedExtentList(
                  itemExtent: 54,
                  delegate: SliverChildBuilderDelegate(
                    (context, idx) {
                      final song = visible[idx];
                      final isCur = curSong != null &&
                          (curSong.id == song.id ||
                              (song.hash.isNotEmpty &&
                                  curSong.hash.toLowerCase() == song.hash.toLowerCase()));
                      final isSelected = _selectedIds.contains(song.id);

                      return _PcSongRow(
                        index: idx,
                        song: song,
                        isCurrent: isCur,
                        isPlaying: isCur && app.isPlaying,
                        isFavorite: app.isFavorite(song),
                        zebra: idx.isOdd,
                        multiSelect: multiActive,
                        selected: isSelected,
                        showAlbumColumn: showAlbumCol,
                        showQualityBadge: showQualityBadge,
                        rightColumnWidth: rightColWidth,
                        showDownloadAction: app.pluginHub.hasMediaDownloader,
                        onTap: () => _handleRowTap(visible, idx, song),
                        onDoubleTap: () => app.playQueue(visible, idx),
                        onPlayTap: () => app.playQueue(visible, idx),
                        onHeartTap: () => app.toggleFavorite(song),
                        onNextTap: () {
                          app.addNextInQueue(song);
                          app.showToast('已加入下一首播放');
                        },
                        onAddToPlaylistTap: () =>
                            showAddToPlaylistSheet(context, song),
                        onCommentsTap: () {
                          if (isCur) {
                            widget.pc.selectInspectorTab(PcInspectorTab.comments);
                          } else {
                            showCommentsSheet(context, song);
                          }
                        },
                        onDownloadTap: () => unawaited(
                          app.pluginHub.enqueueMediaDownload([song]),
                        ),
                        onArtistTap: () => widget.pc.openArtist(
                          ArtistSummary(
                            authorId: song.authorId ?? '',
                            name: song.artist,
                            avatarUrl: song.coverUrl,
                          ),
                        ),
                        onAlbumTap: (song.albumId ?? '').isNotEmpty
                            ? () => widget.pc.openAlbum(
                                  AlbumSummary(
                                    albumId: song.albumId!,
                                    name: song.album.isNotEmpty ? song.album : song.title,
                                    artist: song.artist,
                                    coverUrl: song.coverUrl,
                                  ),
                                )
                            : null,
                        onContextMenu: (pos) => widget.pc.showContextMenu(
                          PcContextMenuRequest(
                            position: pos,
                            headerTitle: song.title,
                            headerSubtitle: song.artist,
                            items: buildPcSongContextItems(
                              context,
                              app: app,
                              pc: widget.pc,
                              song: song,
                              onPlay: () => app.playQueue(visible, idx),
                              onRemoveFromPlaylist: widget.onRemoveSong != null
                                  ? () => widget.onRemoveSong!(song)
                                  : null,
                              removeLabel: widget.removeLabel,
                            ),
                          ),
                        ),
                      );
                    },
                    childCount: visible.length,
                  ),
                ),
              ),
          ],
        ),

        // Apple Music macOS Floating Sticky Liquid Glass Header Bar on Scroll
        if (widget.stickyTitle != null)
          Positioned(
            left: 16,
            right: 16,
            top: 10,
            child: ValueListenableBuilder<bool>(
              valueListenable: _stickyHeaderVisible,
              builder: (_, show, _) => IgnorePointer(
                ignoring: !show,
                child: AnimatedSlide(
                  offset: show ? Offset.zero : const Offset(0, -0.4),
                  duration: PcPrismMotion.route,
                  curve: PcPrismMotion.easeApple,
                  child: AnimatedOpacity(
                    opacity: show ? 1.0 : 0.0,
                    duration: PcPrismMotion.micro,
                    child: PcGlassSurface(
                      key: const ValueKey('pc_sticky_glass_header'),
                      borderRadius: 15,
                      blurSigma: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      backgroundColor: dark
                          ? const Color(0xEB131724)
                          : const Color(0xF2FFFFFF),
                      child: Row(
                        children: [
                          MeluneArtwork(
                            url: widget.stickyCoverUrl ?? '',
                            size: 34,
                            radius: 8,
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.stickyTitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                if ((widget.stickySubtitle ?? '').isNotEmpty)
                                  Text(
                                    widget.stickySubtitle!,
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
                          if (widget.onStickyPlayAll != null) ...[
                            const SizedBox(width: 8),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.play_fill,
                              label: '播放全部',
                              accentFill: true,
                              height: 30,
                              horizontalPadding: 12,
                              fontSize: 11.5,
                              onTap: widget.onStickyPlayAll!,
                            ),
                          ],
                          if (widget.onStickyShuffle != null) ...[
                            const SizedBox(width: 6),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.shuffle,
                              label: '随机',
                              height: 30,
                              horizontalPadding: 10,
                              fontSize: 11.5,
                              onTap: widget.onStickyShuffle!,
                            ),
                          ],
                          if (hasCurrentInList) ...[
                            const SizedBox(width: 6),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.location_fill,
                              label: '定位',
                              height: 30,
                              horizontalPadding: 10,
                              fontSize: 11.5,
                              onTap: _scrollToCurrentSong,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Floating Multi-Select Batch Action Bar
        if (multiActive && _selectedIds.isNotEmpty)
          Positioned(
            left: 24,
            right: 24,
            bottom: 92,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: dark ? const Color(0xF0181C28) : const Color(0xF5FFFFFF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF000000).withValues(alpha: 0.25),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '已选 ${_selectedIds.length} 首',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    const SizedBox(width: 12),
                    AppleGlassPillButton(
                      icon: CupertinoIcons.play_fill,
                      label: '播放选中',
                      accentFill: true,
                      height: 30,
                      horizontalPadding: 12,
                      fontSize: 12,
                      onTap: () {
                        final picked = visible.where((s) => _selectedIds.contains(s.id)).toList();
                        if (picked.isNotEmpty) app.playQueue(picked, 0);
                      },
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPillButton(
                      icon: CupertinoIcons.music_note_list,
                      label: '加歌单',
                      height: 30,
                      horizontalPadding: 11,
                      fontSize: 12,
                      onTap: () {
                        final picked = visible.where((s) => _selectedIds.contains(s.id)).toList();
                        if (picked.isNotEmpty) showAddToPlaylistSheet(context, picked.first);
                      },
                    ),
                    if (app.pluginHub.hasMediaDownloader) ...[
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        icon: CupertinoIcons.arrow_down_to_line,
                        label: '批量下载',
                        height: 30,
                        horizontalPadding: 11,
                        fontSize: 12,
                        onTap: () {
                          final picked = visible.where((s) => _selectedIds.contains(s.id)).toList();
                          if (picked.isNotEmpty) {
                            unawaited(app.pluginHub.enqueueMediaDownload(picked));
                          }
                        },
                      ),
                    ],
                    const SizedBox(width: 8),
                    AppleGlassPillButton(
                      label: '取消',
                      height: 30,
                      horizontalPadding: 10,
                      fontSize: 12,
                      onTap: () => _setMultiSelect(false),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
      },
    );
  }
}

class _PcTableHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _PcTableHeaderDelegate({required this.child});
  final Widget child;

  @override
  double get minExtent => 36;

  @override
  double get maxExtent => 36;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => child;

  @override
  bool shouldRebuild(covariant _PcTableHeaderDelegate oldDelegate) => true;
}

class _SortableHeaderCell extends StatelessWidget {
  const _SortableHeaderCell({
    required this.label,
    required this.active,
    required this.asc,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool asc;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? ApplePalette.accent(context) : ApplePalette.tertiaryLabel(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: color,
              ),
            ),
            if (active) ...[
              const SizedBox(width: 3),
              Icon(
                asc ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
                size: 10,
                color: color,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PcSongRow extends StatefulWidget {
  const _PcSongRow({
    required this.index,
    required this.song,
    required this.isCurrent,
    required this.isPlaying,
    required this.isFavorite,
    required this.zebra,
    required this.multiSelect,
    required this.selected,
    required this.showAlbumColumn,
    required this.showQualityBadge,
    required this.rightColumnWidth,
    required this.showDownloadAction,
    required this.onTap,
    required this.onDoubleTap,
    required this.onPlayTap,
    required this.onHeartTap,
    required this.onNextTap,
    required this.onAddToPlaylistTap,
    required this.onCommentsTap,
    required this.onDownloadTap,
    required this.onArtistTap,
    required this.onAlbumTap,
    required this.onContextMenu,
  });

  final int index;
  final Song song;
  final bool isCurrent;
  final bool isPlaying;
  final bool isFavorite;
  final bool zebra;
  final bool multiSelect;
  final bool selected;
  final bool showAlbumColumn;
  final bool showQualityBadge;
  final double rightColumnWidth;
  final bool showDownloadAction;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final VoidCallback onPlayTap;
  final VoidCallback onHeartTap;
  final VoidCallback onNextTap;
  final VoidCallback onAddToPlaylistTap;
  final VoidCallback onCommentsTap;
  final VoidCallback onDownloadTap;
  final VoidCallback onArtistTap;
  final VoidCallback? onAlbumTap;
  final ValueChanged<Offset> onContextMenu;

  @override
  State<_PcSongRow> createState() => _PcSongRowState();
}

class _PcSongRowState extends State<_PcSongRow> {
  bool _hovered = false;
  int _lastRowTapMs = 0;

  void _handleInstantTapOrDoubleClick() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastRowTapMs <= 340) {
      _lastRowTapMs = 0;
      widget.onDoubleTap();
      return;
    }
    _lastRowTapMs = now;
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    final bgColor = widget.selected
        ? accent.withValues(alpha: 0.16)
        : (widget.isCurrent
            ? accent.withValues(alpha: dark ? 0.14 : 0.10)
            : (_hovered
                ? (dark ? const Color(0x14FFFFFF) : const Color(0x0B0B0D14))
                : (widget.zebra
                    ? (dark ? const Color(0x05FFFFFF) : const Color(0x030B0D14))
                    : const Color(0x00000000))));

    final durSec = widget.song.durationSec;
    final durStr = durSec > 0
        ? '${durSec ~/ 60}:${(durSec % 60).toString().padLeft(2, '0')}'
        : '--:--';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Timestamp double-click avoids Flutter's 300ms DoubleTapGestureRecognizer delay
        // so Play / Heart / Next / More / Artist / Album buttons fire in 0ms!
        onTap: _handleInstantTapOrDoubleClick,
        onSecondaryTapUp: (d) => widget.onContextMenu(d.globalPosition),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              // Column 1: # / Checkbox / Hover Play / Equalizer
              SizedBox(
                width: 44,
                child: Center(
                  child: widget.multiSelect
                      ? Icon(
                          widget.selected
                              ? CupertinoIcons.checkmark_square_fill
                              : CupertinoIcons.square,
                          size: 16,
                          color: widget.selected
                              ? accent
                              : ApplePalette.tertiaryLabel(context),
                        )
                      : (_hovered
                          ? GestureDetector(
                              onTap: widget.onPlayTap,
                              child: Icon(
                                widget.isPlaying
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                size: 15,
                                color: accent,
                              ),
                            )
                          : (widget.isPlaying
                              ? AppleEqualizerWave(playing: true, size: 13)
                              : Text(
                                  '${widget.index + 1}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: widget.isCurrent
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: widget.isCurrent
                                        ? accent
                                        : ApplePalette.tertiaryLabel(context),
                                  ),
                                ))),
                ),
              ),

              // Column 2: Clean Cover + Title + Lossless Badge (NEVER crowded by hover buttons!)
              Expanded(
                flex: widget.showAlbumColumn ? 38 : 48,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    children: [
                      MeluneArtwork(url: widget.song.coverUrl, size: 38, radius: 8),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.song.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: widget.isCurrent
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: widget.isCurrent
                                      ? accent
                                      : ApplePalette.label(context),
                                ),
                              ),
                            ),
                            if (widget.showQualityBadge) ...[
                              const SizedBox(width: 6),
                              AppleQualityBadge.fromSong(
                                widget.song,
                                compact: true,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Column 3: Artist (clickable)
              Expanded(
                flex: widget.showAlbumColumn ? 20 : 28,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: GestureDetector(
                    onTap: widget.onArtistTap,
                    child: Text(
                      widget.song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                ),
              ),

              // Column 4: Album (auto-hidden when canvas < 660px so title stays crisp!)
              if (widget.showAlbumColumn)
                Expanded(
                  flex: 20,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: GestureDetector(
                      onTap: widget.onAlbumTap,
                      child: Text(
                        widget.song.album.isNotEmpty ? widget.song.album : '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: widget.song.album.isNotEmpty
                              ? ApplePalette.secondaryLabel(context)
                              : ApplePalette.tertiaryLabel(context),
                        ),
                      ),
                    ),
                  ),
                ),

              // Column 5: Right-Aligned Desktop Action Toolbar + Duration (zero overlap!)
              SizedBox(
                width: widget.rightColumnWidth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (_hovered) ...[
                      _HoverIconBtn(
                        icon: widget.isFavorite
                            ? CupertinoIcons.heart_fill
                            : CupertinoIcons.heart,
                        color: widget.isFavorite
                            ? const Color(0xFFFF375F)
                            : ApplePalette.secondaryLabel(context),
                        onTap: widget.onHeartTap,
                      ),
                      _HoverIconBtn(
                        icon: CupertinoIcons.text_insert,
                        color: ApplePalette.secondaryLabel(context),
                        onTap: widget.onNextTap,
                      ),
                      if (widget.showAlbumColumn)
                        _HoverIconBtn(
                          icon: CupertinoIcons.plus_circle,
                          color: ApplePalette.secondaryLabel(context),
                          onTap: widget.onAddToPlaylistTap,
                        ),
                      if (widget.showAlbumColumn)
                        _HoverIconBtn(
                          icon: CupertinoIcons.chat_bubble_text,
                          color: ApplePalette.secondaryLabel(context),
                          onTap: widget.onCommentsTap,
                        ),
                      if (widget.showDownloadAction)
                        _HoverIconBtn(
                          icon: CupertinoIcons.arrow_down_to_line,
                          color: ApplePalette.secondaryLabel(context),
                          onTap: widget.onDownloadTap,
                        ),
                      Builder(
                        builder: (btnCtx) => _HoverIconBtn(
                          icon: CupertinoIcons.ellipsis,
                          color: ApplePalette.secondaryLabel(context),
                          onTap: () {
                            final box = btnCtx.findRenderObject() as RenderBox?;
                            final pos = box != null
                                ? box.localToGlobal(Offset(0, box.size.height))
                                : Offset.zero;
                            widget.onContextMenu(pos);
                          },
                        ),
                      ),
                    ] else if (widget.isFavorite)
                      _HoverIconBtn(
                        icon: CupertinoIcons.heart_fill,
                        color: const Color(0xFFFF375F),
                        onTap: widget.onHeartTap,
                      ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        durStr,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 12,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: ApplePalette.tertiaryLabel(context),
                        ),
                      ),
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

class _HoverIconBtn extends StatelessWidget {
  const _HoverIconBtn({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
        child: Icon(icon, size: 14.5, color: color),
      ),
    );
  }
}
