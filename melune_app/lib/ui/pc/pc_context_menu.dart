import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/add_to_playlist_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_poster_sheet.dart';
import 'package:melune_v3/ui/sheets/unblock_source_sheet.dart';

/// Builds a rich desktop right-click context menu for any track,
/// keeping `解灰换源` & `下载` strictly plugin-gated (matching Part A3!).
List<PcContextMenuItem> buildPcSongContextItems(
  BuildContext context, {
  required MeluneAppState app,
  required PcWorkspaceState pc,
  required Song song,
  required VoidCallback onPlay,
  VoidCallback? onRemoveFromPlaylist,
  String? removeLabel,
}) {
  final isFav = app.isFavorite(song);
  final hasAudioPlugins = app.pluginHub.activeAudioResolvers.isNotEmpty;
  final hasDownloader = app.pluginHub.hasMediaDownloader;
  final connect = MeluneConnectService.instance;

  return <PcContextMenuItem>[
    PcContextMenuItem(
      label: '立即播放',
      icon: CupertinoIcons.play_fill,
      onTap: onPlay,
    ),
    PcContextMenuItem(
      label: '下一首播放',
      icon: CupertinoIcons.text_insert,
      onTap: () => app.addNextInQueue(song),
    ),
    PcContextMenuItem(
      label: isFav ? '取消红心喜欢' : '添加到我喜欢',
      icon: isFav ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
      onTap: () => app.toggleFavorite(song),
      dividerAfter: true,
    ),
    PcContextMenuItem(
      label: '加入歌单…',
      icon: CupertinoIcons.music_note_list,
      onTap: () => showAddToPlaylistSheet(context, song),
    ),
    if (connect.hasPairedRemote)
      PcContextMenuItem(
        label: '推给「${connect.remoteDeviceName}」下一首',
        icon: CupertinoIcons.paperplane_fill,
        onTap: () async {
          final r = await connect.pushTrackNextToRemote(song);
          app.showToast(r.message);
        },
      ),
    PcContextMenuItem(
      label: '查看歌手 · ${song.artist}',
      icon: CupertinoIcons.person_fill,
      onTap: () => pc.openArtist(
        ArtistSummary(
          authorId: song.authorId ?? '',
          name: song.artist,
          avatarUrl: song.coverUrl,
        ),
      ),
    ),
    if ((song.albumId ?? '').isNotEmpty)
      PcContextMenuItem(
        label: '查看专辑${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
        icon: CupertinoIcons.music_albums_fill,
        onTap: () => pc.openAlbum(
          AlbumSummary(
            albumId: song.albumId!,
            name: song.album.isNotEmpty ? song.album : song.title,
            artist: song.artist,
            coverUrl: song.coverUrl,
          ),
        ),
      ),
    PcContextMenuItem(
      label: '在右栏查看热评',
      icon: CupertinoIcons.bubble_left_bubble_right_fill,
      onTap: () {
        if (app.currentSong?.id != song.id) onPlay();
        pc.selectInspectorTab(PcInspectorTab.comments);
      },
      dividerAfter: true,
    ),
    if (hasAudioPlugins)
      PcContextMenuItem(
        label: '解灰与切换多源音源…',
        icon: CupertinoIcons.sparkles,
        onTap: () => showUnblockSourceSheet(context, song),
      ),
    if (hasDownloader)
      PcContextMenuItem(
        label: '下载曲目到本地',
        icon: CupertinoIcons.arrow_down_to_line,
        onTap: () => unawaited(app.pluginHub.enqueueMediaDownload([song])),
      ),
    PcContextMenuItem(
      label: '生成歌词海报',
      icon: CupertinoIcons.photo_on_rectangle,
      onTap: () => showLyricPosterSheet(context, song),
    ),
    PcContextMenuItem(
      label: '复制歌名与歌手',
      icon: CupertinoIcons.doc_on_clipboard,
      onTap: () {
        Clipboard.setData(ClipboardData(text: '${song.title} - ${song.artist}'));
        app.showToast('已复制「${song.title} - ${song.artist}」');
      },
      dividerAfter: onRemoveFromPlaylist != null,
    ),
    if (onRemoveFromPlaylist != null)
      PcContextMenuItem(
        label: removeLabel ?? '从歌单移出',
        icon: CupertinoIcons.trash,
        destructive: true,
        onTap: onRemoveFromPlaylist,
      ),
  ];
}

/// Global Liquid Glass anchored right-click context menu overlay (1:1 `DesktopContextMenu.vue`).
class PcContextMenuOverlay extends StatelessWidget {
  const PcContextMenuOverlay({
    super.key,
    required this.request,
    required this.onDismiss,
  });

  final PcContextMenuRequest request;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dark = ApplePalette.isDark(context);
    const menuWidth = 232.0;
    final estHeight = (request.items.length * 36.0) +
        (request.headerTitle != null ? 46.0 : 0.0) +
        20.0;
    final left = math.max(
      12.0,
      math.min(request.position.dx, size.width - menuWidth - 12.0),
    );
    final top = math.max(
      12.0,
      math.min(request.position.dy, size.height - estHeight - 12.0),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: onDismiss,
          onSecondaryTap: onDismiss,
          child: const SizedBox.expand(),
        ),
        Positioned(
          left: left,
          top: top,
          width: menuWidth,
          child: _FastMenuReveal(
            child: PcGlassSurface(
              borderRadius: 16,
              blurSigma: 0,
              padding: const EdgeInsets.symmetric(vertical: 6),
              backgroundColor: dark
                  ? const Color(0xF0151822)
                  : const Color(0xF4FFFFFF),
              borderColor: dark
                  ? const Color(0x32FFFFFF)
                  : const Color(0x20000000),
              shadows: [
                BoxShadow(
                  color: const Color(0xFF000000)
                      .withValues(alpha: dark ? 0.42 : 0.14),
                  blurRadius: 18,
                  offset: const Offset(0, 10),
                ),
              ],
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (request.headerTitle != null &&
                        request.headerTitle!.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              request.headerTitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            if (request.headerSubtitle != null &&
                                request.headerSubtitle!.isNotEmpty)
                              Text(
                                request.headerSubtitle!,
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
                      const AppleHairline(),
                      const SizedBox(height: 4),
                    ],
                    for (final item in request.items) ...[
                      _PcContextRow(
                        item: item,
                        onSelect: () {
                          onDismiss();
                          MeluneNativeSystem.instance.haptic('selection');
                          item.onTap();
                        },
                      ),
                      if (item.dividerAfter)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 4),
                          child: AppleHairline(),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PcContextRow extends StatefulWidget {
  const _PcContextRow({required this.item, required this.onSelect});

  final PcContextMenuItem item;
  final VoidCallback onSelect;

  @override
  State<_PcContextRow> createState() => _PcContextRowState();
}

class _PcContextRowState extends State<_PcContextRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final fg = widget.item.destructive
        ? const Color(0xFFFF453A)
        : (_hovered ? accent : ApplePalette.label(context));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onSelect,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: _hovered
                ? (widget.item.destructive
                    ? const Color(0x1EFF453A)
                    : accent.withValues(alpha: 0.14))
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(widget.item.icon, size: 14.5, color: fg),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              if (widget.item.trailing != null)
                Text(
                  widget.item.trailing!,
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

class _FastMenuReveal extends StatefulWidget {
  const _FastMenuReveal({required this.child});
  final Widget child;

  @override
  State<_FastMenuReveal> createState() => _FastMenuRevealState();
}

class _FastMenuRevealState extends State<_FastMenuReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: PcPrismMotion.popover,
  )..forward();
  late final Animation<double> _curve = CurvedAnimation(
    parent: _ctrl,
    curve: PcPrismMotion.springPop,
  );
  late final Animation<double> _scale = Tween<double>(
    begin: 0.95,
    end: 1.0,
  ).animate(_curve);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(
        scale: _scale,
        alignment: Alignment.topLeft,
        child: widget.child,
      ),
    );
  }
}
