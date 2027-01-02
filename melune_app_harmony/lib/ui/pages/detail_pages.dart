import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/charts/melune_chart_service.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/artist_picker_sheet.dart';
import 'package:melune_v3/ui/sheets/cloud_upload_sheet.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:melune_v3/ui/widgets/plugin_panel_renderer.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:melune_v3/services/storage/melune_debug_log.dart';

export 'package:melune_v3/ui/pages/discover_subpages.dart' show RankingsListPage;

// ============================================================================
// Shared Helpers (Filter Bar, Batch Playlist Picker, Selectable Row, Format)
// ============================================================================

String _formatCompactCount(int count) {
  if (count >= 100000000) {
    return '${(count / 100000000).toStringAsFixed(1)}亿';
  }
  if (count >= 10000) {
    return '${(count / 10000).toStringAsFixed(1)}万';
  }
  return '$count';
}

String _songIdentityKey(Song s) {
  if (s.fileId != null && s.fileId! > 0) return 'f:${s.fileId}';
  if (s.hash.isNotEmpty) return 'h:${s.hash.toLowerCase()}';
  if ((s.localUri ?? '').isNotEmpty) return 'l:${s.localUri}';
  return 'i:${s.id}:${s.title}';
}

bool _isSameSong(Song? a, Song b) {
  if (a == null) return false;
  if (a.hash.isNotEmpty && b.hash.isNotEmpty) {
    return a.hash.toLowerCase() == b.hash.toLowerCase();
  }
  return a.id == b.id;
}

class _InlineFilterBar extends StatelessWidget {
  const _InlineFilterBar({
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ApplePalette.cardBorder(context), width: 0.6),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.search,
            size: 16,
            color: ApplePalette.tertiaryLabel(context),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              maxLines: 1,
              onChanged: onChanged,
              style: TextStyle(
                fontSize: 14,
                color: ApplePalette.label(context),
              ),
              decoration: InputDecoration.collapsed(hintText: hint),
            ),
          ),
          if (controller.text.isNotEmpty)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onClear,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  CupertinoIcons.clear_thick_circled,
                  size: 16,
                  color: ApplePalette.tertiaryLabel(context),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SelectableTrackRow extends StatelessWidget {
  const _SelectableTrackRow({
    required this.song,
    required this.selected,
    required this.onToggle,
    this.showDivider = true,
  });

  final Song song;
  final bool selected;
  final VoidCallback onToggle;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppleSpringTap(
          onTap: onToggle,
          pressedScale: 0.985,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Icon(
                  selected
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.circle,
                  size: 22,
                  color: selected
                      ? accent
                      : ApplePalette.tertiaryLabel(context),
                ),
                const SizedBox(width: 12),
                MeluneSongArtwork(song: song, size: 46, radius: 9),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        song.album.isNotEmpty
                            ? '${song.artist} — ${song.album}'
                            : song.artist,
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
              ],
            ),
          ),
        ),
        if (showDivider) const AppleHairline(indent: 108),
      ],
    );
  }
}

/// Compact multi-track Add-to-Playlist Sheet supporting Cloud + Local Custom playlists.
Future<void> _showBatchAddToPlaylistSheet(
  BuildContext context,
  List<Song> songs, {
  String title = '批量加入歌单',
}) async {
  if (songs.isEmpty) return;
  final app = MeluneAppScope.of(context);
  final cloudLists = app.userPlaylists
      .where((p) => !p.isCollected && p.listId != null)
      .toList();
  final localLists = app.localCustomPlaylists;

  await showCompactSheet<void>(
    context: context,
    builder: (sheetCtx) => AppleGlassSheetSurface(
      compact: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.paddingOf(sheetCtx).bottom + 24,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.68,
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
                          title,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: ApplePalette.label(sheetCtx),
                          ),
                        ),
                        Text(
                          '将 ${songs.length} 首曲目添加到目标歌单',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: ApplePalette.secondaryLabel(sheetCtx),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.xmark,
                    size: 34,
                    iconSize: 15,
                    onTap: () => Navigator.of(sheetCtx).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (cloudLists.isEmpty && localLists.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 22),
                  child: Center(
                    child: Text(
                      '暂无可写入的自建或本地歌单',
                      style: TextStyle(
                        fontSize: 14,
                        color: ApplePalette.secondaryLabel(sheetCtx),
                      ),
                    ),
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (localLists.isNotEmpty) ...[
                          Text(
                            '本地多源歌单',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.secondaryLabel(sheetCtx),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final lp in localLists)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: AppleSpringTap(
                                onTap: () async {
                                  Navigator.of(sheetCtx).maybePop();
                                  final added = await app
                                      .addTracksToLocalCustomPlaylist(
                                    lp.id,
                                    songs,
                                  );
                                  app.showToast(
                                    '已加入 $added 首至本地歌单「${lp.name}」',
                                  );
                                },
                                pressedScale: 0.98,
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: ApplePalette.groupedCard(sheetCtx),
                                    borderRadius: BorderRadius.circular(15),
                                    border: Border.all(
                                      color: ApplePalette.cardBorder(sheetCtx),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      MeluneArtwork(
                                        url: lp.toSummary().coverUrl,
                                        size: 44,
                                        radius: 10,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              lp.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: ApplePalette.label(
                                                  sheetCtx,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              '${lp.songs.length} 首 · 本地多源',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    ApplePalette.secondaryLabel(
                                                  sheetCtx,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        CupertinoIcons.plus_circle_fill,
                                        size: 21,
                                        color: ApplePalette.accent(sheetCtx),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(height: 6),
                        ],
                        if (cloudLists.isNotEmpty) ...[
                          Text(
                            '酷狗云端歌单',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.secondaryLabel(sheetCtx),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final pl in cloudLists)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: AppleSpringTap(
                                onTap: () async {
                                  Navigator.of(sheetCtx).maybePop();
                                  app.showToast(
                                    '正在批量加入「${pl.name}」…',
                                  );
                                  var okCount = 0;
                                  for (final s in songs) {
                                    if (s.hash.isNotEmpty &&
                                        await KugouApi.instance
                                            .addSongToPlaylist(pl.listId!, s)) {
                                      okCount++;
                                    }
                                  }
                                  app.showToast(
                                    okCount > 0
                                        ? '已添加 $okCount 首至「${pl.name}」'
                                        : '添加失败，请检查账号状态',
                                  );
                                  if (okCount > 0) {
                                    unawaited(app.refreshHomeData());
                                  }
                                },
                                pressedScale: 0.98,
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: ApplePalette.groupedCard(sheetCtx),
                                    borderRadius: BorderRadius.circular(15),
                                    border: Border.all(
                                      color: ApplePalette.cardBorder(sheetCtx),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      MeluneArtwork(
                                        url: app.coverForPlaylist(pl),
                                        size: 44,
                                        radius: 10,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              pl.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: ApplePalette.label(
                                                  sheetCtx,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              '${pl.songCount} 首歌曲',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    ApplePalette.secondaryLabel(
                                                  sheetCtx,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        CupertinoIcons.plus_circle_fill,
                                        size: 21,
                                        color: ApplePalette.accent(sheetCtx),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

// ============================================================================
// 1. DailyRecommendPage — With 换一批 + Per-Track Dislike
// ============================================================================

class DailyRecommendPage extends StatefulWidget {
  const DailyRecommendPage({super.key});

  @override
  State<DailyRecommendPage> createState() => _DailyRecommendPageState();
}

class _DailyRecommendPageState extends State<DailyRecommendPage> {
  final ScrollController _scroll = ScrollController();
  double _scrollY = 0;
  bool _refreshingBatch = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 260.0);
      if ((y - _scrollY).abs() > 2.0) setState(() => _scrollY = y);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _onRefreshBatch(MeluneAppState app) async {
    if (_refreshingBatch) return;
    if (!app.isLoggedIn) {
      showLoginSheet(context);
      return;
    }
    MeluneNativeSystem.instance.haptic('light');
    setState(() => _refreshingBatch = true);
    try {
      await app.refreshDailyBatch();
    } finally {
      if (mounted) setState(() => _refreshingBatch = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final dark = ApplePalette.isDark(context);
    final compactAlpha = ((_scrollY - 165) / 50).clamp(0.0, 1.0);
    final songs = app.dailySongs;
    final coverUrl = songs.isNotEmpty ? songs.first.coverUrl : '';
    meluneImageLog(
      '[MELUNE v3] dailyPage build n=${songs.length} cover="$coverUrl" '
      'emptyCount=${songs.where((s) => s.coverUrl.trim().isEmpty).length}',
    );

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
              SliverList.list(
                children: [
                  Stack(
                    children: [
                      if (coverUrl.isNotEmpty)
                        Positioned.fill(
                          child: ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: Opacity(
                                    opacity: dark ? 0.42 : 0.24,
                                    child: ImageFiltered(
                                      imageFilter: ImageFilter.blur(
                                        sigmaX: 36,
                                        sigmaY: 36,
                                      ),
                                      child: MeluneArtwork(
                                        url: coverUrl,
                                        size: 420,
                                        radius: 0,
                                      ),
                                    ),
                                  ),
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.55, 1.0],
                                      colors: [
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.12),
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.55),
                                        ApplePalette.canvas(context),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding:
                              EdgeInsets.fromLTRB(24, topPad + 64, 24, 20),
                          child: Column(
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x52000000),
                                      blurRadius: 34,
                                      offset: Offset(0, 16),
                                    ),
                                  ],
                                ),
                                child: MeluneArtwork(
                                  url: coverUrl,
                                  size: 204,
                                  radius: 18,
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                '每日推荐',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                app.isLoggedIn
                                    ? '根据你的听歌品味每日更新 · ${songs.length} 首'
                                    : '登录酷狗账号即可解锁每日精选',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                              const SizedBox(height: 18),
                              // 三个动作只留图标，但保持和原来一样的等分尺寸：
                              // 文字去掉后胶囊不会被压成「播…」，图标居中就好。
                              Row(
                                children: [
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.play_fill,
                                      accentFill: true,
                                      height: 44,
                                      horizontalPadding: 18,
                                      fontSize: 17,
                                      onTap: () {
                                        if (songs.isNotEmpty) {
                                          app.playQueue(songs, 0);
                                        } else if (!app.isLoggedIn) {
                                          showLoginSheet(context);
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.shuffle,
                                      height: 44,
                                      horizontalPadding: 18,
                                      fontSize: 17,
                                      onTap: () {
                                        if (songs.isNotEmpty) {
                                          app.playQueue(
                                            songs,
                                            0,
                                            shuffle: true,
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.refresh,
                                      height: 44,
                                      horizontalPadding: 18,
                                      fontSize: 17,
                                      active: _refreshingBatch,
                                      onTap: () => _onRefreshBatch(app),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const AppleHairline(indent: 20),
                  if (app.loadingHome && songs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 54),
                      child: Center(
                        child: Text(
                          '正在同步每日推荐…',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else if (songs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 54),
                      child: Center(
                        child: Text(
                          app.isLoggedIn ? '今日推荐暂无曲目，点击「换一批」重试' : '请先登录酷狗账号',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < songs.length; i++)
                      _DailyTrackItem(
                        song: songs[i],
                        isPlaying: _isSameSong(app.currentSong, songs[i]),
                        onTap: () => app.playQueue(songs, i),
                        onDislike: () {
                          MeluneNativeSystem.instance.haptic('light');
                          app.dislikeDailySong(songs[i]);
                        },
                        onMore: () => showSongActionSheet(
                          context,
                          songs[i],
                          onRemoveFromPlaylist: () =>
                              app.dislikeDailySong(songs[i]),
                          removeLabel: '不感兴趣（减少推荐）',
                        ),
                        showDivider: i < songs.length - 1,
                      ),
                  SizedBox(
                    height: bottomPad + (app.currentSong != null ? 92 : 34),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: '每日推荐',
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
                onTap: () => _onRefreshBatch(app),
              ),
            ),
          ),
          if (app.currentSong != null)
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

class _DailyTrackItem extends StatelessWidget {
  const _DailyTrackItem({
    required this.song,
    required this.isPlaying,
    required this.onTap,
    required this.onDislike,
    required this.onMore,
    required this.showDivider,
  });

  final Song song;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onDislike;
  final VoidCallback onMore;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppleSpringTap(
          onTap: onTap,
          pressedScale: 0.985,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Stack(
                  children: [
                    MeluneSongArtwork(song: song, size: 48, radius: 9),
                    if (isPlaying)
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0x78000000),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          alignment: Alignment.center,
                          child: const AppleEqualizerWave(
                            playing: true,
                            size: 16,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          color: isPlaying ? accent : ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 2.5),
                      Text(
                        song.album.isNotEmpty
                            ? '${song.artist} — ${song.album}'
                            : song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onDislike,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    child: Icon(
                      CupertinoIcons.hand_thumbsdown,
                      size: 17,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onMore,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
                    child: Icon(
                      CupertinoIcons.ellipsis,
                      size: 18,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (showDivider) const AppleHairline(indent: 80),
      ],
    );
  }
}

// ============================================================================
// 2. RecentPlaysPage — With Clear History Confirm + In-History Search
// ============================================================================

class RecentPlaysPage extends StatefulWidget {
  const RecentPlaysPage({super.key});

  @override
  State<RecentPlaysPage> createState() => _RecentPlaysPageState();
}

class _RecentPlaysPageState extends State<RecentPlaysPage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _filterCtrl = TextEditingController();
  double _scrollY = 0;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  void _confirmClearHistory(BuildContext context, MeluneAppState app) {
    if (app.recentPlays.isEmpty) return;
    showCompactSheet<void>(
      context: context,
      builder: (sheetCtx) => AppleGlassSheetSurface(
        compact: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            MediaQuery.paddingOf(sheetCtx).bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppleSheetGrabber(),
              const SizedBox(height: 16),
              Text(
                '清空最近播放记录？',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(sheetCtx),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '将清除当前列表中的 ${app.recentPlays.length} 首最近播放记录，不会影响听歌时长统计。',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: ApplePalette.secondaryLabel(sheetCtx),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: AppleGlassPillButton(
                      label: '取消',
                      height: 44,
                      onTap: () => Navigator.of(sheetCtx).maybePop(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: AppleSpringTap(
                      onTap: () {
                        Navigator.of(sheetCtx).maybePop();
                        app.clearRecentPlays();
                      },
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF453A),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          '清空历史',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final q = _query.trim().toLowerCase();
    final songs = q.isEmpty
        ? app.recentPlays
        : app.recentPlays
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q) ||
                  s.album.toLowerCase().contains(q),
            )
            .toList();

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
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '最近播放',
                                    style: TextStyle(
                                      fontSize: 32,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.8,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '共 ${app.recentPlays.length} 首历史记录',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color:
                                          ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (app.recentPlays.isNotEmpty)
                              AppleGlassPillButton(
                                icon: CupertinoIcons.trash,
                                label: '清空历史',
                                height: 34,
                                horizontalPadding: 13,
                                fontSize: 12.5,
                                onTap: () => _confirmClearHistory(context, app),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (app.recentPlays.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: _InlineFilterBar(
                          controller: _filterCtrl,
                          hint: '搜索最近听过的歌曲或歌手…',
                          onChanged: (v) => setState(() => _query = v),
                          onClear: () {
                            _filterCtrl.clear();
                            setState(() => _query = '');
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Expanded(
                              child: AppleGlassPillButton(
                                icon: CupertinoIcons.play_fill,
                                label: '播放全部',
                                accentFill: true,
                                height: 42,
                                onTap: () {
                                  if (songs.isNotEmpty) app.playQueue(songs, 0);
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
                                  if (songs.isNotEmpty) {
                                    app.playQueue(songs, 0, shuffle: true);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (songs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Center(
                          child: Text(
                            app.recentPlays.isEmpty ? '暂无最近播放记录' : '未匹配到历史曲目',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < songs.length; i++)
                        MeluneTrackRow(
                          song: songs[i],
                          isPlaying: _isSameSong(app.currentSong, songs[i]),
                          onTap: () => app.playQueue(songs, i),
                          onMoreTap: () =>
                              showSongActionSheet(context, songs[i]),
                          showDivider: i < songs.length - 1,
                        ),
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
              title: '最近播放',
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: app.recentPlays.isNotEmpty
                  ? AppleGlassCircleButton(
                      icon: CupertinoIcons.trash,
                      size: 40,
                      iconSize: 18,
                      onTap: () => _confirmClearHistory(context, app),
                    )
                  : null,
            ),
          ),
          if (app.currentSong != null)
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
// 3. CloudDiskPage — Quota Progress Bar + Pagination + Search + Batch/Single Delete
// ============================================================================

class CloudDiskPage extends StatefulWidget {
  const CloudDiskPage({super.key});

  @override
  State<CloudDiskPage> createState() => _CloudDiskPageState();
}

class _CloudDiskPageState extends State<CloudDiskPage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _filterCtrl = TextEditingController();
  double _scrollY = 0;

  List<Song> _songs = const [];
  CloudDiskQuota _quota = const CloudDiskQuota();
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  String _query = '';

  bool _batchMode = false;
  final Set<String> _selectedKeys = <String>{};
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(reset: true));
  }

  @override
  void dispose() {
    _scroll.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    final app = MeluneAppScope.of(context);
    if (!app.isLoggedIn) {
      setState(() {
        _songs = const [];
        _loading = false;
        _hasMore = false;
      });
      return;
    }
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) {
        _loading = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final res = await KugouApi.instance.getCloudSongsPaged(
        page: nextPage,
        pageSize: 50,
      );
      if (!mounted) return;
      if (reset) {
        _songs = res.songs;
        _page = 1;
        _quota = res.quota;
      } else {
        final seen = _songs.map(_songIdentityKey).toSet();
        final fresh = res.songs
            .where((s) => seen.add(_songIdentityKey(s)))
            .toList();
        _songs = [..._songs, ...fresh];
        _page = nextPage;
        final used = _songs.fold<int>(
          0,
          (sum, s) => sum + math.max(3200000, s.durationSec * 40000),
        );
        _quota = CloudDiskQuota(
          usedBytes: math.max(res.quota.usedBytes, used),
          totalBytes: res.quota.totalBytes,
          totalCount: _songs.length,
        );
      }
      _hasMore = res.hasMore;
      app.cloudSongs = _songs;
      app.cloudQuota = _quota;
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _deleteSingle(Song song) async {
    final app = MeluneAppScope.of(context);
    final fid = song.fileId;
    if (fid == null) {
      app.showToast('缺少云盘文件 ID，无法删除');
      return;
    }
    final ok = await KugouApi.instance.deleteCloudSongs([fid]);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _songs = _songs.where((s) => s.fileId != fid).toList();
      });
      app.cloudSongs = _songs;
      app.showToast('已从音乐云盘删除「${song.title}」');
    } else {
      app.showToast('删除云盘歌曲失败');
    }
  }

  Future<void> _deleteSelected(List<Song> visible) async {
    if (_deleting) return;
    final app = MeluneAppScope.of(context);
    final targets = visible
        .where((s) => _selectedKeys.contains(_songIdentityKey(s)))
        .toList();
    final fids = targets.map((s) => s.fileId).whereType<int>().toList();
    if (fids.isEmpty) {
      app.showToast('所选曲目缺少文件 ID');
      return;
    }
    setState(() => _deleting = true);
    try {
      final ok = await KugouApi.instance.deleteCloudSongs(fids);
      if (!mounted) return;
      if (ok) {
        final removedSet = fids.toSet();
        setState(() {
          _songs = _songs
              .where((s) => s.fileId == null || !removedSet.contains(s.fileId))
              .toList();
          _batchMode = false;
          _selectedKeys.clear();
        });
        app.cloudSongs = _songs;
        app.showToast('已从音乐云盘删除 ${fids.length} 首曲目');
      } else {
        app.showToast('批量删除失败');
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final q = _query.trim().toLowerCase();
    final visible = q.isEmpty
        ? _songs
        : _songs
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q) ||
                  s.album.toLowerCase().contains(q),
            )
            .toList();
    final pct = (_quota.ratio * 100).toStringAsFixed(1);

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
                        child: Text(
                          '音乐云盘',
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.8,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // CloudDiskQuota Storage Progress Card
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(20),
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
                                Icon(
                                  CupertinoIcons.cloud_fill,
                                  size: 18,
                                  color: ApplePalette.accent(context),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '云端私密无损空间',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '${_songs.length} 首',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.accent(context),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: SizedBox(
                                height: 7,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ColoredBox(
                                      color: ApplePalette.subtleFill(context),
                                    ),
                                    FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor:
                                          _quota.ratio.clamp(0.02, 1.0),
                                      child: ColoredBox(
                                        color: ApplePalette.accent(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Text(
                                  '已用 ${_quota.usedLabel} / ${_quota.totalLabel}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '$pct%',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Search Filter + Toolbar
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _InlineFilterBar(
                        controller: _filterCtrl,
                        hint: '在云盘中搜索歌曲、歌手或专辑…',
                        onChanged: (v) => setState(() => _query = v),
                        onClear: () {
                          _filterCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
                    ),
                    const SizedBox(height: 12),

                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          Expanded(
                            child: AppleGlassPillButton(
                              icon: CupertinoIcons.play_fill,
                              label: '播放全部',
                              accentFill: true,
                              height: 40,
                              onTap: () {
                                if (visible.isNotEmpty) {
                                  app.playQueue(visible, 0);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          AppleGlassPillButton(
                            icon: CupertinoIcons.checkmark_circle_fill,
                            label: _batchMode ? '完成' : '多选',
                            height: 40,
                            horizontalPadding: 14,
                            fontSize: 13,
                            active: _batchMode,
                            onTap: () {
                              setState(() {
                                _batchMode = !_batchMode;
                                _selectedKeys.clear();
                              });
                            },
                          ),
                        ],
                      ),
                    ),

                    if (_batchMode) ...[
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: ApplePalette.groupedCard(context),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: ApplePalette.cardBorder(context),
                            ),
                          ),
                          child: Row(
                            children: [
                              GestureDetector(
                                onTap: () {
                                  setState(() {
                                    if (_selectedKeys.length == visible.length) {
                                      _selectedKeys.clear();
                                    } else {
                                      _selectedKeys
                                        ..clear()
                                        ..addAll(visible.map(_songIdentityKey));
                                    }
                                  });
                                },
                                child: Text(
                                  _selectedKeys.length == visible.length
                                      ? '全不选'
                                      : '全选',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.accent(context),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '已选 ${_selectedKeys.length} 首',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                              const Spacer(),
                              AppleSpringTap(
                                onTap: () {
                                  if (_selectedKeys.isNotEmpty) {
                                    _deleteSelected(visible);
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selectedKeys.isEmpty
                                        ? ApplePalette.subtleFill(context)
                                        : const Color(0xFFFF453A),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    _deleting ? '删除中…' : '删除所选',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: _selectedKeys.isEmpty
                                          ? ApplePalette.tertiaryLabel(context)
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),

                    if (_loading && _songs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Center(
                          child: Text(
                            '正在同步音乐云盘…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (visible.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Center(
                          child: Text(
                            _songs.isEmpty
                                ? '云盘暂未上传曲目，点右上角上传按钮即可秒传'
                                : '未搜索到相关云盘曲目',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      for (var i = 0; i < visible.length; i++)
                        if (_batchMode)
                          _SelectableTrackRow(
                            song: visible[i],
                            selected: _selectedKeys
                                .contains(_songIdentityKey(visible[i])),
                            onToggle: () {
                              final k = _songIdentityKey(visible[i]);
                              setState(() {
                                if (!_selectedKeys.remove(k)) {
                                  _selectedKeys.add(k);
                                }
                              });
                            },
                            showDivider: i < visible.length - 1,
                          )
                        else
                          MeluneTrackRow(
                            song: visible[i],
                            isPlaying: _isSameSong(app.currentSong, visible[i]),
                            onTap: () => app.playQueue(visible, i),
                            onMoreTap: () => showSongActionSheet(
                              context,
                              visible[i],
                              onRemoveFromPlaylist: () =>
                                  _deleteSingle(visible[i]),
                              removeLabel: '从云盘删除',
                            ),
                            showDivider: i < visible.length - 1,
                          ),
                      if (_hasMore && _query.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                          child: Center(
                            child: AppleGlassPillButton(
                              label: _loadingMore ? '加载中…' : '加载更多云盘曲目',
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
              title: '音乐云盘',
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.refresh,
                    size: 38,
                    iconSize: 17,
                    onTap: () => _load(reset: true),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.cloud_upload_fill,
                    size: 38,
                    iconSize: 18,
                    iconColor: ApplePalette.accent(context),
                    onTap: () async {
                      await showCloudUploadSheet(context);
                      if (mounted) _load(reset: true);
                    },
                  ),
                ],
              ),
            ),
          ),
          if (app.currentSong != null)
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
// 3.5 SwipeToDeleteTrackRow — 本地曲目行左滑露出「删除」，点按钮才真删
// ============================================================================
class _SwipeDeleteTrackRow extends StatefulWidget {
  const _SwipeDeleteTrackRow({
    super.key,
    required this.child,
    required this.onDelete,
  });

  final Widget child;
  final VoidCallback onDelete;

  @override
  State<_SwipeDeleteTrackRow> createState() => _SwipeDeleteTrackRowState();
}

class _SwipeDeleteTrackRowState extends State<_SwipeDeleteTrackRow>
    with SingleTickerProviderStateMixin {
  static const double _reveal = 92;
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 190),
    reverseDuration: const Duration(milliseconds: 160),
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final delta = d.primaryDelta ?? 0;
    _ctrl.value = (_ctrl.value - delta / _reveal).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final open = v < -280 || (v <= 280 && _ctrl.value > 0.42);
    if (open) {
      _ctrl.forward();
    } else {
      _ctrl.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    const danger = Color(0xFFFF3B30);
    return ClipRect(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, child) {
          final t = _ctrl.value;
          final open = t > 0.02;
          return Stack(
            children: [
              // 曲目行本身不位移（位移会把左侧封面切掉），
              // 只让右侧的删除块从外面滑进来盖住行尾。
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragUpdate: _onDragUpdate,
                onHorizontalDragEnd: _onDragEnd,
                child: child,
              ),
              Positioned(
                right: 12,
                top: 3,
                bottom: 3,
                width: _reveal,
                child: Transform.translate(
                  offset: Offset(_reveal * (1 - t) + 10, 0),
                  child: Opacity(
                    opacity: (t * 4).clamp(0.0, 1.0),
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          color: danger,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(
                              CupertinoIcons.trash_fill,
                              size: 19,
                              color: Color(0xFFFFFFFF),
                            ),
                            SizedBox(height: 3),
                            Text(
                              '删除',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 已滑开时：点行内其它位置先收回，只有最右侧那块才真删
              if (open)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  right: _reveal + 12,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _ctrl.reverse(),
                  ),
                ),
              if (open)
                Positioned(
                  right: 12,
                  top: 3,
                  bottom: 3,
                  width: _reveal,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _ctrl.reverse();
                      MeluneNativeSystem.instance.haptic('medium');
                      widget.onDelete();
                    },
                  ),
                ),
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}

// ============================================================================
// 4. LocalMusicPage — 4 Grouping Tabs (全部/文件夹/歌手/专辑) + Search + SAF Folder Orb
// ============================================================================
class LocalMusicPage extends StatefulWidget {
  const LocalMusicPage({super.key});

  @override
  State<LocalMusicPage> createState() => _LocalMusicPageState();
}

class _LocalMusicPageState extends State<LocalMusicPage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _filterCtrl = TextEditingController();
  double _scrollY = 0;
  bool _loading = true;
  int _sourceTab = 0; // 0=本机扫描, 1=离线下载
  int _groupTab = 0; // 0=全部, 1=文件夹, 2=歌手, 3=专辑
  String? _selectedGroup;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await MeluneAppScope.of(context)
          .refreshLocalAudio(requestPermission: true);
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  String _folderLabel(Song s) {
    final direct = (s.folder ?? '').trim();
    if (direct.isNotEmpty) return direct;
    final rel = (s.relativePath ?? '').trim();
    if (rel.isNotEmpty) {
      final parts =
          rel.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).toList();
      if (parts.isNotEmpty) return parts.last;
    }
    return '默认音乐目录';
  }

  Future<void> _pickSafFolder(MeluneAppState app) async {
    MeluneNativeSystem.instance.haptic('light');
    final before = app.localSongs.length;
    final pick = await MeluneNativeSystem.instance.pickLocalAudioFolder();
    if (!mounted || pick.cancelled || pick.treeUri.isEmpty) return;
    setState(() => _loading = true);
    try {
      // 原生侧已经把那批音频复制进沙箱并记下目录，这里统一走一次刷新，
      // 结果同时写进持久化索引，下次冷启动不用再让用户重选。
      await app.refreshLocalAudio(requestPermission: true);
      if (!mounted) return;
      final added = app.localSongs.length - before;
      final dirName = pick.label.isNotEmpty ? pick.label : '所选目录';
      if (added > 0) {
        app.showToast('已从「$dirName」导入 $added 首本地音轨');
      } else if (app.localSongs.isEmpty) {
        app.showToast('所选目录未发现支持的音频文件');
      } else {
        app.showToast('本地曲库已刷新');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final q = _query.trim().toLowerCase();

    final filtered = q.isEmpty
        ? app.localSongs
        : app.localSongs
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q) ||
                  s.album.toLowerCase().contains(q) ||
                  _folderLabel(s).toLowerCase().contains(q),
            )
            .toList();

    Map<String, List<Song>> grouped = {};
    if (_groupTab != 0) {
      for (final s in filtered) {
        final k = switch (_groupTab) {
          1 => _folderLabel(s),
          2 => s.artist.trim().isNotEmpty ? s.artist.trim() : '未知歌手',
          _ => s.album.trim().isNotEmpty ? s.album.trim() : '未知专辑',
        };
        grouped.putIfAbsent(k, () => <Song>[]).add(s);
      }
    }
    final groupEntries = grouped.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    final activeGroupSongs = (_selectedGroup != null && _groupTab != 0)
        ? (grouped[_selectedGroup!] ?? const <Song>[])
        : filtered;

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
                              '本地无损音乐',
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.8,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _sourceTab == 0
                                  ? 'MediaStore & SAF 直读 · 共 ${app.localSongs.length} 首音轨'
                                  : '带标签与歌词直存至 Music/MELUNE · 已完成 ${app.completedDownloads.length} 首',
                              style: TextStyle(
                                fontSize: 13,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Only show Offline Downloads tab when an external mediaDownloader plugin is enabled!
                    if (app.pluginHub.hasMediaDownloader) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: AppleGlassSegmentBar<int>(
                          value: _sourceTab,
                          onChanged: (v) {
                            MeluneNativeSystem.instance.haptic('selection');
                            setState(() => _sourceTab = v);
                          },
                          segments: [
                            (0, '本机扫描 (${app.localSongs.length})'),
                            (
                              1,
                              app.activeDownloads.isNotEmpty
                                  ? '离线下载 (${app.activeDownloads.length})'
                                  : '离线下载'
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    if (_sourceTab == 1 && app.pluginHub.hasMediaDownloader)
                      _buildDownloadsSection(context, app)
                    else ...[
                      // 4 Grouping Tabs
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: AppleGlassSegmentBar<int>(
                          value: _groupTab,
                          onChanged: (v) {
                            MeluneNativeSystem.instance.haptic('selection');
                            setState(() {
                              _groupTab = v;
                              _selectedGroup = null;
                            });
                          },
                          segments: const [
                            (0, '全部'),
                            (1, '文件夹'),
                            (2, '歌手'),
                            (3, '专辑'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                    // In-Page Search Bar
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _InlineFilterBar(
                        controller: _filterCtrl,
                        hint: '搜索本地歌名、歌手、专辑或目录…',
                        onChanged: (v) => setState(() => _query = v),
                        onClear: () {
                          _filterCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (_selectedGroup != null && _groupTab != 0) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            AppleGlassPillButton(
                              icon: CupertinoIcons.chevron_back,
                              label: '返回分组',
                              height: 34,
                              horizontalPadding: 12,
                              fontSize: 12.5,
                              onTap: () =>
                                  setState(() => _selectedGroup = null),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '$_selectedGroup (${activeGroupSongs.length})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                            ),
                            if (activeGroupSongs.isNotEmpty)
                              AppleGlassPillButton(
                                icon: CupertinoIcons.play_fill,
                                label: '播放',
                                accentFill: true,
                                height: 34,
                                horizontalPadding: 13,
                                fontSize: 12.5,
                                onTap: () => app.playQueue(activeGroupSongs, 0),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ] else if (_groupTab == 0 && filtered.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Expanded(
                              child: AppleGlassPillButton(
                                icon: CupertinoIcons.play_fill,
                                label: '播放全部 (${filtered.length})',
                                accentFill: true,
                                height: 40,
                                onTap: () => app.playQueue(filtered, 0),
                              ),
                            ),
                            const SizedBox(width: 10),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.folder_badge_plus,
                              label: '选择目录',
                              height: 40,
                              horizontalPadding: 14,
                              fontSize: 13,
                              onTap: () => _pickSafFolder(app),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    if (_loading && app.localSongs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Center(
                          child: Text(
                            '正在扫描本地无损音轨…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (filtered.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Column(
                          children: [
                            Text(
                              app.localSongs.isEmpty
                                  ? '未扫描到本地音频文件，可选择目录或授权后刷新'
                                  : '未找到匹配的本地音轨',
                              style: TextStyle(
                                fontSize: 14,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                            const SizedBox(height: 14),
                            AppleGlassPillButton(
                              icon: CupertinoIcons.folder_badge_plus,
                              label: '选择本地音乐文件夹',
                              accentFill: true,
                              height: 40,
                              onTap: () => _pickSafFolder(app),
                            ),
                          ],
                        ),
                      )
                    else if (_groupTab != 0 && _selectedGroup == null) ...[
                      for (var i = 0; i < groupEntries.length; i++) ...[
                        AppleSpringTap(
                          onTap: () {
                            MeluneNativeSystem.instance.haptic('selection');
                            setState(
                              () => _selectedGroup = groupEntries[i].key,
                            );
                          },
                          pressedScale: 0.985,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 11,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    color: ApplePalette.subtleFill(context),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    _groupTab == 1
                                        ? CupertinoIcons.folder_fill
                                        : (_groupTab == 2
                                            ? CupertinoIcons.person_fill
                                            : CupertinoIcons
                                                .music_albums_fill),
                                    size: 21,
                                    color: ApplePalette.accent(context),
                                  ),
                                ),
                                const SizedBox(width: 13),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        groupEntries[i].key,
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
                                        '${groupEntries[i].value.length} 首曲目',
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
                                Icon(
                                  CupertinoIcons.chevron_right,
                                  size: 16,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (i < groupEntries.length - 1)
                          const AppleHairline(indent: 79),
                      ],
                    ] else
                      for (var i = 0; i < activeGroupSongs.length; i++)
                        _SwipeDeleteTrackRow(
                          key: ValueKey(
                            'local-${activeGroupSongs[i].localUri ?? activeGroupSongs[i].id}',
                          ),
                          onDelete: () => app.dismissLocalSong(activeGroupSongs[i]),
                          child: MeluneTrackRow(
                            song: activeGroupSongs[i],
                            isPlaying: _isSameSong(
                              app.currentSong,
                              activeGroupSongs[i],
                            ),
                            onTap: () => app.playQueue(activeGroupSongs, i),
                            onMoreTap: () => showSongActionSheet(
                              context,
                              activeGroupSongs[i],
                            ),
                            showDivider: i < activeGroupSongs.length - 1,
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
              title: '本地无损音乐',
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.folder_badge_plus,
                    size: 38,
                    iconSize: 18,
                    iconColor: ApplePalette.accent(context),
                    onTap: () => _pickSafFolder(app),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.refresh,
                    size: 38,
                    iconSize: 17,
                    onTap: () async {
                      setState(() => _loading = true);
                      await app.refreshLocalAudio(requestPermission: true);
                      if (mounted) setState(() => _loading = false);
                    },
                  ),
                ],
              ),
            ),
          ),
          if (app.currentSong != null)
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

  Widget _buildDownloadsSection(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    final active = app.activeDownloads.values.toList();
    final done = app.completedDownloads;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Music/MELUNE 无损目录',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const Spacer(),
              AppleGlassPillButton(
                icon: CupertinoIcons.folder_fill,
                label: '打开目录',
                height: 32,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () => MeluneNativeSystem.instance.openFolder(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (active.isNotEmpty) ...[
            Text(
              '正在下载 (${active.length})',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 8),
            for (final d in active) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            (d['title'] ?? d['fileName'] ?? '正在下载曲目').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        Text(
                          '${(((d['progress'] as num?)?.toDouble() ?? 0).clamp(0, 100)).round()}%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassPillButton(
                          label: '取消',
                          height: 26,
                          horizontalPadding: 9,
                          fontSize: 11,
                          onTap: () => MeluneNativeSystem.instance
                              .cancelAudioDownload((d['taskId'] ?? '').toString()),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: SizedBox(
                        height: 5,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: ApplePalette.subtleFill(context)),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor:
                                  (((d['progress'] as num?)?.toDouble() ?? 0)
                                          .clamp(0, 100)) /
                                      100.0,
                              child: ColoredBox(color: accent),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
          ],
          Text(
            '已完成记录 (${done.length})',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 8),
          if (done.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                children: [
                  Icon(
                    CupertinoIcons.arrow_down_circle,
                    size: 36,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '暂无离线下载记录',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '在任意歌曲菜单点「下载无损」即可带 ID3/FLAC 标签与歌词直存至本机',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final item in done)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      size: 19,
                      color: Color(0xFF30D158),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (item['title'] ?? item['fileName'] ?? '已下载音轨')
                                .toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            (item['savedPath'] ?? 'Music/MELUNE').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

// ============================================================================
// 5. FollowedArtistsPage
// ============================================================================

class FollowedArtistsPage extends StatelessWidget {
  const FollowedArtistsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Surface(
      color: ApplePalette.canvas(context),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  0,
                  topPad + 64,
                  0,
                  bottomPad + (app.currentSong != null ? 92 : 24),
                ),
                sliver: SliverList.list(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        '关注的歌手',
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (app.followedArtists.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 54),
                        child: Center(
                          child: Text(
                            '暂未关注歌手',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < app.followedArtists.length; i++) ...[
                        AppleSpringTap(
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(
                              ArtistDetailPage(artist: app.followedArtists[i]),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                MeluneArtwork(
                                  url: app.followedArtists[i].avatarUrl,
                                  size: 54,
                                  circular: true,
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    app.followedArtists[i].name,
                                    style: TextStyle(
                                      fontSize: 16.5,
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
                        if (i < app.followedArtists.length - 1)
                          const AppleHairline(indent: 88),
                      ],
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            left: 16,
            top: topPad + 8,
            child: AppleGlassCircleButton(
              icon: CupertinoIcons.chevron_back,
              size: 40,
              iconSize: 20,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
          if (app.currentSong != null)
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
// 6. PlaylistDetailPage — Full Progressive Load + 5-Mode Sort + Search +
//    Locate Current + Multi-Select Batch + Edit/Collect/Delete Compact Sheets
// ============================================================================

class PlaylistDetailPage extends StatefulWidget {
  const PlaylistDetailPage({super.key, required this.playlist});
  final PlaylistSummary playlist;

  @override
  State<PlaylistDetailPage> createState() => _PlaylistDetailPageState();
}

class _PlaylistDetailPageState extends State<PlaylistDetailPage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();
  double _scrollY = 0;

  List<Song> _cloudSongs = const [];
  int _cloudTotal = 0;
  bool _loading = true;
  bool _syncing = false;

  String? _nameOverride;
  String? _introOverride;
  bool _searchOpen = false;
  String _searchQuery = '';
  String _smartCategory = '全部';
  bool _batchMode = false;
  final Set<String> _selectedKeys = <String>{};
  String _locatedKey = '';
  Timer? _locateTimer;
  bool _collectedOverride = false;
  bool _collectBusy = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 260.0);
      if ((y - _scrollY).abs() > 2.0) setState(() => _scrollY = y);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadTracks(force: false));
  }

  @override
  void dispose() {
    _locateTimer?.cancel();
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isFavoritesPlaylist(MeluneAppState app) {
    if (widget.playlist.isLocalCustom || widget.playlist.isCollected) {
      return false;
    }
    return widget.playlist.isFavorite ||
        (widget.playlist.listId != null &&
            widget.playlist.listId == app.favoriteListId) ||
        widget.playlist.name.startsWith('我喜欢');
  }

  String _cacheKey(MeluneAppState app) => _isFavoritesPlaylist(app)
      ? MeluneAppState.favoriteCacheKey
      : 'pl_${widget.playlist.globalCollectionId}_${widget.playlist.listId ?? 0}';

  String get _sortKey => widget.playlist.id.isNotEmpty
      ? widget.playlist.id
      : widget.playlist.globalCollectionId;

  /// SWR 0ms Instant-Open Cache + Silent Background Revalidation:
  /// Never wipes out cached songs or re-fetches 「我喜欢」 on every tap!
  Future<void> _loadTracks({bool force = false}) async {
    if (widget.playlist.isLocalCustom) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final app = MeluneAppScope.of(context);
    final isFav = _isFavoritesPlaylist(app);
    final key = _cacheKey(app);
    final cached = app.getCachedPlaylistTracks(key);

    if (cached.isNotEmpty) {
      setState(() {
        _cloudSongs = cached;
        _cloudTotal = app.getCachedPlaylistTotal(key);
        _loading = false;
      });
      app.rememberPlaylistCoverFromSongs(widget.playlist, cached);
      // Skip network completely when snapshot matches cloud count/version unless forced!
      if (!force &&
          app.isPlaylistCacheFresh(
            key,
            expectedCount: widget.playlist.songCount,
            expectedTotalVer: widget.playlist.totalVer,
          )) {
        return;
      }
    }

    setState(() {
      if (_cloudSongs.isEmpty) _loading = true;
      _syncing = true;
    });
    try {
      final res = await KugouApi.instance.fetchAllPlaylistTracks(
        globalCollectionId: widget.playlist.globalCollectionId,
        listId: widget.playlist.listId,
        isOwner: !widget.playlist.isCollected,
        expectedCount: widget.playlist.songCount,
        onProgress: (accumulated, total, done) {
          if (!mounted) return;
          // Only stream partial updates when initial cache was empty (avoid flicker on SWR silent sync!)
          if (cached.isEmpty || done) {
            setState(() {
              _cloudSongs = accumulated;
              _cloudTotal = total;
              _loading = false;
              _syncing = !done;
            });
          }
        },
      );
      if (!mounted) return;
      if (res.songs.isNotEmpty || cached.isEmpty) {
        setState(() {
          _cloudSongs = res.songs;
          _cloudTotal = res.total;
          _loading = false;
          _syncing = false;
        });
        if (res.songs.isNotEmpty) {
          // 回写首曲封面，资料库歌单卡不用再单独拉一次。
          app.rememberPlaylistCoverFromSongs(widget.playlist, res.songs);
          final reportedTotal = math.max(res.total, widget.playlist.songCount);
          if (isFav) {
            app.syncFavoritesFromFullList(
              res.songs,
              total: reportedTotal,
              totalVer: widget.playlist.totalVer,
            );
          } else {
            app.cachePlaylistTracks(
              key,
              res.songs,
              total: reportedTotal,
              totalVer: widget.playlist.totalVer,
            );
          }
        }
      } else {
        setState(() {
          _loading = false;
          _syncing = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _syncing = false;
        });
      }
    }
  }

  static final RegExp _jpKrRe = RegExp(r'[\u3040-\u30FF\uAC00-\uD7AF]');
  static final RegExp _cjkRe = RegExp(r'[\u4E00-\u9FFF]');
  static final RegExp _latinRe = RegExp(r'[A-Za-z]{3,}');

  bool _matchesSmartCategory(Song s, String cat) {
    switch (cat) {
      case '全部':
        return true;
      case '无损母带':
        final b = s.bestQualityBadge.toUpperCase();
        return b.contains('FLAC') || b.contains('HI-RES') || b.contains('无损') || b.contains('母带');
      case '华语流行':
        return _cjkRe.hasMatch(s.title) && !_jpKrRe.hasMatch(s.title);
      case '欧美外语':
        return !_cjkRe.hasMatch(s.title) && !_jpKrRe.hasMatch(s.title) && _latinRe.hasMatch(s.title);
      case '日韩精选':
        return _jpKrRe.hasMatch(s.title) || _jpKrRe.hasMatch(s.artist);
      case '现场版':
        final t = s.title.toLowerCase();
        return t.contains('live') || t.contains('现场') || t.contains('演唱会');
      default:
        return true;
    }
  }

  String _sortModeShortLabel(PlaylistSortMode mode) => switch (mode) {
    PlaylistSortMode.defaultOrder => '默认',
    PlaylistSortMode.newest => '最新添加',
    PlaylistSortMode.oldest => '最早添加',
    PlaylistSortMode.title => '歌名 A-Z',
    PlaylistSortMode.artist => '歌手 A-Z',
  };

  void _showSortPickerSheet(
    BuildContext context,
    MeluneAppState app,
    PlaylistSortMode current,
  ) {
    showCompactSheet<void>(
      context: context,
      builder: (sheetCtx) => AppleGlassSheetSurface(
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
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    '歌单排序方式',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(sheetCtx),
                    ),
                  ),
                  const Spacer(),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.xmark,
                    size: 34,
                    iconSize: 15,
                    onTap: () => Navigator.of(sheetCtx).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(sheetCtx),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ApplePalette.cardBorder(sheetCtx)),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < PlaylistSortMode.values.length; i++) ...[
                      Builder(
                        builder: (_) {
                          final m = PlaylistSortMode.values[i];
                          final active = m == current;
                          return AppleSpringTap(
                            onTap: () {
                              MeluneNativeSystem.instance.haptic('selection');
                              app.setPlaylistSortMode(_sortKey, m);
                              Navigator.of(sheetCtx).maybePop();
                            },
                            pressedScale: 0.985,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 14,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _sortModeShortLabel(m),
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: active
                                            ? ApplePalette.accent(sheetCtx)
                                            : ApplePalette.label(sheetCtx),
                                      ),
                                    ),
                                  ),
                                  if (active)
                                    Icon(
                                      CupertinoIcons.checkmark,
                                      size: 18,
                                      color: ApplePalette.accent(sheetCtx),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      if (i < PlaylistSortMode.values.length - 1)
                        const AppleHairline(indent: 16),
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

  void _locatePlayingSong(List<Song> visible, Song? current) {
    if (current == null) return;
    final idx = visible.indexWhere((s) => _isSameSong(current, s));
    if (idx < 0) return;
    MeluneNativeSystem.instance.haptic('light');
    final targetOffset = math.max(0.0, 390.0 + idx * 65.0);
    final maxScroll = _scroll.hasClients ? _scroll.position.maxScrollExtent : 0.0;
    if (_scroll.hasClients) {
      _scroll.animateTo(
        targetOffset.clamp(0.0, maxScroll),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    }
    _locateTimer?.cancel();
    setState(() => _locatedKey = _songIdentityKey(visible[idx]));
    _locateTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _locatedKey = '');
    });
  }

  Future<void> _removeSingleTrack(
    MeluneAppState app,
    Song song, {
    required bool isLocal,
    required bool isFav,
  }) async {
    if (isLocal) {
      await app.removeTrackFromLocalCustomPlaylist(widget.playlist.id, song.id);
      app.showToast('已从歌单移出「${song.title}」');
      return;
    }
    final listId = widget.playlist.listId;
    if (listId == null) return;
    final ok = await app.removeSongFromUserPlaylist(listId, song);
    if (!mounted || !ok) return;
    final key = _songIdentityKey(song);
    setState(() {
      _cloudSongs =
          _cloudSongs.where((s) => _songIdentityKey(s) != key).toList();
    });
    if (isFav) app.syncFavoritesFromFullList(_cloudSongs);
  }

  Future<void> _batchRemoveTracks(
    MeluneAppState app,
    List<Song> selected, {
    required bool isLocal,
    required bool isFav,
  }) async {
    if (selected.isEmpty) return;
    if (isLocal) {
      for (final s in selected) {
        await app.removeTrackFromLocalCustomPlaylist(widget.playlist.id, s.id);
      }
      setState(() {
        _batchMode = false;
        _selectedKeys.clear();
      });
      app.showToast('已移出 ${selected.length} 首歌曲');
      return;
    }
    final listId = widget.playlist.listId;
    if (listId == null) return;
    var removedCount = 0;
    final removedKeys = <String>{};
    for (final s in selected) {
      if (s.fileId != null &&
          await KugouApi.instance.removeSongFromPlaylist(listId, s.fileId!)) {
        removedCount++;
        removedKeys.add(_songIdentityKey(s));
      }
    }
    if (!mounted) return;
    setState(() {
      _cloudSongs = _cloudSongs
          .where((s) => !removedKeys.contains(_songIdentityKey(s)))
          .toList();
      _batchMode = false;
      _selectedKeys.clear();
    });
    if (isFav) app.syncFavoritesFromFullList(_cloudSongs);
    app.showToast(removedCount > 0 ? '已移出 $removedCount 首曲目' : '移出失败');
    if (removedCount > 0) unawaited(app.refreshHomeData());
  }

  Future<void> _batchDownload(MeluneAppState app, List<Song> selected) async {
    if (selected.isEmpty || !app.pluginHub.hasMediaDownloader) return;
    setState(() {
      _batchMode = false;
      _selectedKeys.clear();
    });
    await app.pluginHub.enqueueMediaDownload(
      selected,
      playlistName: widget.playlist.name,
    );
  }

  Future<void> _toggleCollectExternal(
    BuildContext context,
    MeluneAppState app,
    PlaylistSummary? collectedMatch,
  ) async {
    if (_collectBusy) return;
    if (!app.isLoggedIn) {
      showLoginSheet(context);
      return;
    }
    MeluneNativeSystem.instance.haptic('light');
    setState(() => _collectBusy = true);
    try {
      if (collectedMatch != null && collectedMatch.listId != null) {
        final ok = await KugouApi.instance.deletePlaylist(collectedMatch.listId!);
        if (!mounted) return;
        app.showToast(ok ? '已取消收藏该歌单' : '取消收藏失败');
        if (ok) {
          setState(() => _collectedOverride = false);
          unawaited(app.refreshHomeData());
        }
      } else {
        final res = await KugouApi.instance.collectPlaylist(widget.playlist);
        if (!mounted) return;
        app.showToast(res.message);
        if (res.ok) {
          setState(() => _collectedOverride = true);
          unawaited(app.refreshHomeData());
        }
      }
    } finally {
      if (mounted) setState(() => _collectBusy = false);
    }
  }

  void _showEditPlaylistSheet(
    BuildContext context,
    MeluneAppState app, {
    required String curName,
    required String curIntro,
    required bool isLocal,
  }) {
    final nameCtrl = TextEditingController(text: curName);
    final introCtrl = TextEditingController(text: curIntro);
    var isPrivate = widget.playlist.isPrivate;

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
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      '编辑歌单信息',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: ApplePalette.label(sheetCtx),
                      ),
                    ),
                    const Spacer(),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.xmark,
                      size: 34,
                      iconSize: 15,
                      onTap: () => Navigator.of(sheetCtx).maybePop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  '歌单名称',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(sheetCtx),
                  ),
                ),
                const SizedBox(height: 6),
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
                    style: TextStyle(
                      fontSize: 15,
                      color: ApplePalette.label(sheetCtx),
                    ),
                    decoration: const InputDecoration.collapsed(
                      hintText: '输入歌单名称…',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '歌单简介',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(sheetCtx),
                  ),
                ),
                const SizedBox(height: 6),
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
                    controller: introCtrl,
                    maxLines: 3,
                    style: TextStyle(
                      fontSize: 14,
                      color: ApplePalette.label(sheetCtx),
                    ),
                    decoration: const InputDecoration.collapsed(
                      hintText: '补充歌单介绍或心情注记…',
                    ),
                  ),
                ),
                if (!isLocal) ...[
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
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.lock_fill,
                          size: 16,
                          color: ApplePalette.secondaryLabel(sheetCtx),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '设为隐私歌单',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: ApplePalette.label(sheetCtx),
                            ),
                          ),
                        ),
                        Switch(
                          value: isPrivate,
                          onChanged: (v) => setModalState(() => isPrivate = v),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: AppleGlassPillButton(
                    label: '保存修改',
                    accentFill: true,
                    height: 46,
                    onTap: () async {
                      final nextName = nameCtrl.text.trim();
                      final nextIntro = introCtrl.text.trim();
                      if (nextName.isEmpty) return;
                      Navigator.of(sheetCtx).maybePop();
                      if (isLocal) {
                        final idx = app.localCustomPlaylists
                            .indexWhere((p) => p.id == widget.playlist.id);
                        if (idx >= 0) {
                          final copy = List<LocalCustomPlaylist>.from(
                            app.localCustomPlaylists,
                          );
                          copy[idx] = copy[idx]
                              .copyWith(name: nextName, intro: nextIntro);
                          app.localCustomPlaylists = copy;
                          await app.removeTrackFromLocalCustomPlaylist(
                            widget.playlist.id,
                            '__persist_meta_noop__',
                          );
                          setState(() {
                            _nameOverride = nextName;
                            _introOverride = nextIntro;
                          });
                          app.showToast('本地歌单信息已更新');
                        }
                      } else if (widget.playlist.listId != null) {
                        final res = await KugouApi.instance.updatePlaylist(
                          listId: widget.playlist.listId!,
                          name: nextName,
                          intro: nextIntro,
                        );
                        app.showToast(res.message);
                        if (res.ok && mounted) {
                          setState(() {
                            _nameOverride = nextName;
                            _introOverride = nextIntro;
                          });
                          unawaited(app.refreshHomeData());
                        }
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

  void _showManageSheet(
    BuildContext context,
    MeluneAppState app, {
    required String curName,
    required String curIntro,
    required bool isLocal,
    required bool isFav,
    required bool isOwned,
    required PlaylistSummary? collectedMatch,
  }) {
    var confirmDelete = false;
    final canEdit = (isLocal || (isOwned && !isFav && widget.playlist.listId != null));
    final canDelete = (isLocal || (isOwned && !isFav && widget.playlist.listId != null));
    final canCollect = !isLocal && !isOwned;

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
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        curName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18.5,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(sheetCtx),
                        ),
                      ),
                    ),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.xmark,
                      size: 34,
                      iconSize: 15,
                      onTap: () => Navigator.of(sheetCtx).maybePop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(sheetCtx),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: ApplePalette.cardBorder(sheetCtx),
                    ),
                  ),
                  child: Column(
                    children: [
                      if (canEdit) ...[
                        _SheetMenuRow(
                          icon: CupertinoIcons.pencil,
                          label: '编辑歌单名称与简介',
                          onTap: () {
                            Navigator.of(sheetCtx).maybePop();
                            _showEditPlaylistSheet(
                              context,
                              app,
                              curName: curName,
                              curIntro: curIntro,
                              isLocal: isLocal,
                            );
                          },
                        ),
                        const AppleHairline(indent: 48),
                      ],
                      if (canCollect) ...[
                        _SheetMenuRow(
                          icon: (collectedMatch != null || _collectedOverride)
                              ? CupertinoIcons.bookmark_fill
                              : CupertinoIcons.bookmark,
                          label: (collectedMatch != null || _collectedOverride)
                              ? '取消收藏该歌单'
                              : '收藏到我的歌单',
                          onTap: () {
                            Navigator.of(sheetCtx).maybePop();
                            _toggleCollectExternal(
                              context,
                              app,
                              collectedMatch,
                            );
                          },
                        ),
                        const AppleHairline(indent: 48),
                      ],
                      _SheetMenuRow(
                        icon: CupertinoIcons.checkmark_circle_fill,
                        label: '批量管理曲目（多选）',
                        onTap: () {
                          Navigator.of(sheetCtx).maybePop();
                          setState(() {
                            _batchMode = true;
                            _selectedKeys.clear();
                          });
                        },
                      ),
                      if (!isLocal) ...[
                        const AppleHairline(indent: 48),
                        _SheetMenuRow(
                          icon: CupertinoIcons.refresh,
                          label: '立即强制同步云端曲目',
                          onTap: () {
                            Navigator.of(sheetCtx).maybePop();
                            _loadTracks(force: true);
                          },
                        ),
                      ],
                      if (canDelete) ...[
                        const AppleHairline(indent: 48),
                        _SheetMenuRow(
                          icon: CupertinoIcons.trash,
                          label: confirmDelete
                              ? '再次点击确认删除「$curName」'
                              : '删除歌单',
                          destructive: true,
                          onTap: () async {
                            if (!confirmDelete) {
                              MeluneNativeSystem.instance.haptic('light');
                              setModalState(() => confirmDelete = true);
                              return;
                            }
                            Navigator.of(sheetCtx).maybePop();
                            if (isLocal) {
                              await app.deleteLocalCustomPlaylist(
                                widget.playlist.id,
                              );
                              if (context.mounted) {
                                Navigator.of(context).maybePop();
                              }
                            } else if (widget.playlist.listId != null) {
                              final ok = await KugouApi.instance
                                  .deletePlaylist(widget.playlist.listId!);
                              if (ok) {
                                app.userPlaylists = app.userPlaylists
                                    .where((p) => p.id != widget.playlist.id)
                                    .toList();
                                app.showToast('已删除歌单「$curName」');
                                if (context.mounted) {
                                  Navigator.of(context).maybePop();
                                }
                              } else {
                                app.showToast('删除歌单失败');
                              }
                            }
                          },
                        ),
                      ],
                    ],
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
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final dark = ApplePalette.isDark(context);
    final compactAlpha = ((_scrollY - 170) / 55).clamp(0.0, 1.0);

    final isLocal = widget.playlist.isLocalCustom;
    final localMatch = isLocal
        ? app.localCustomPlaylists
            .where((p) => p.id == widget.playlist.id)
            .firstOrNull
        : null;
    final isFav = _isFavoritesPlaylist(app);
    final isOwned = isLocal || (!widget.playlist.isCollected && widget.playlist.listId != null) || isFav;

    final collectedMatch = !isLocal && !isOwned
        ? app.userPlaylists
            .where(
              (p) =>
                  p.isCollected &&
                  p.globalCollectionId.isNotEmpty &&
                  p.globalCollectionId == widget.playlist.globalCollectionId,
            )
            .firstOrNull
        : null;
    final isCollectedNow = collectedMatch != null || _collectedOverride;

    final curName = _nameOverride ?? localMatch?.name ?? widget.playlist.name;
    final curIntro =
        _introOverride ?? localMatch?.intro ?? widget.playlist.intro;
    final rawSongs = isLocal ? (localMatch?.songs ?? const <Song>[]) : _cloudSongs;
    final sortMode = app.sortModeForPlaylist(_sortKey, isFavorite: isFav);
    final sortedSongs = KugouApi.sortPlaylistSongs(rawSongs, sortMode);
    final smartFiltered = (isFav && _smartCategory != '全部')
        ? sortedSongs.where((s) => _matchesSmartCategory(s, _smartCategory)).toList()
        : sortedSongs;
    final q = _searchQuery.trim().toLowerCase();
    final visibleSongs = q.isEmpty
        ? smartFiltered
        : smartFiltered
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q) ||
                  s.album.toLowerCase().contains(q),
            )
            .toList();

    // 歌单大图也用「第一首歌」的封面：接口给默认歌单的 pic 其实是账户头像。
    final firstSongCover = rawSongs
        .where((s) => s.coverUrl.trim().isNotEmpty)
        .firstOrNull
        ?.coverUrl;
    final coverUrl = (firstSongCover != null && firstSongCover.isNotEmpty)
        ? firstSongCover
        : (widget.playlist.coverUrl.isNotEmpty
            ? widget.playlist.coverUrl
            : (rawSongs.isNotEmpty ? rawSongs.first.coverUrl : ''));
    final hasPlayingInList = app.currentSong != null &&
        visibleSongs.any((s) => _isSameSong(app.currentSong, s));
    final selectedSongs = visibleSongs
        .where((s) => _selectedKeys.contains(_songIdentityKey(s)))
        .toList();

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
              SliverList.list(
                children: [
                  // Blurred Hero Header
                  Stack(
                    children: [
                      if (coverUrl.isNotEmpty)
                        Positioned.fill(
                          child: ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: Opacity(
                                    opacity: dark ? 0.42 : 0.24,
                                    child: ImageFiltered(
                                      imageFilter: ImageFilter.blur(
                                        sigmaX: 36,
                                        sigmaY: 36,
                                      ),
                                      child: MeluneArtwork(
                                        url: coverUrl,
                                        size: 420,
                                        radius: 0,
                                      ),
                                    ),
                                  ),
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.55, 1.0],
                                      colors: [
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.12),
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.55),
                                        ApplePalette.canvas(context),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: LayoutBuilder(
                          builder: (context, heroConstraints) {
                            final isWideHero = heroConstraints.maxWidth >= 740;
                            final coverWidget = Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x52000000),
                                    blurRadius: 34,
                                    offset: Offset(0, 16),
                                  ),
                                ],
                              ),
                              child: MeluneArtwork(
                                url: coverUrl,
                                size: isWideHero ? 196 : 204,
                                radius: 18,
                              ),
                            );
                            final metaSubtitle = isLocal
                                ? '本地多源歌单 · ${rawSongs.length} 首'
                                : '${widget.playlist.creator.isNotEmpty ? '${widget.playlist.creator} · ' : ''}${rawSongs.isNotEmpty ? rawSongs.length : widget.playlist.songCount} 首${_syncing && _cloudTotal > rawSongs.length ? ' (正在同步 ${_cloudSongs.length}/$_cloudTotal…)' : ''}';
                            final actionRow = Row(
                              mainAxisSize: isWideHero ? MainAxisSize.min : MainAxisSize.max,
                              children: [
                                if (isWideHero)
                                  AppleGlassPillButton(
                                    icon: CupertinoIcons.play_fill,
                                    label: '播放全部',
                                    accentFill: true,
                                    height: 42,
                                    horizontalPadding: 20,
                                    onTap: () {
                                      if (visibleSongs.isNotEmpty) {
                                        app.playQueue(
                                          visibleSongs,
                                          0,
                                          resetSequentialMode: true,
                                        );
                                      }
                                    },
                                  )
                                else
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.play_fill,
                                      label: '播放',
                                      accentFill: true,
                                      height: 44,
                                      onTap: () {
                                        if (visibleSongs.isNotEmpty) {
                                          app.playQueue(
                                            visibleSongs,
                                            0,
                                            resetSequentialMode: true,
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                const SizedBox(width: 10),
                                if (isWideHero)
                                  AppleGlassPillButton(
                                    icon: CupertinoIcons.shuffle,
                                    label: '随机播放',
                                    active: app.playMode == PlayMode.shuffle,
                                    height: 42,
                                    horizontalPadding: 18,
                                    onTap: () {
                                      if (visibleSongs.isNotEmpty) {
                                        app.playQueue(
                                          visibleSongs,
                                          0,
                                          shuffle: true,
                                        );
                                      }
                                    },
                                  )
                                else
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.shuffle,
                                      label: '随机播放',
                                      active: app.playMode == PlayMode.shuffle,
                                      height: 44,
                                      onTap: () {
                                        if (visibleSongs.isNotEmpty) {
                                          app.playQueue(
                                            visibleSongs,
                                            0,
                                            shuffle: true,
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                if (!isLocal && !isOwned) ...[
                                  const SizedBox(width: 10),
                                  AppleGlassPillButton(
                                    icon: isCollectedNow
                                        ? CupertinoIcons.bookmark_fill
                                        : CupertinoIcons.bookmark,
                                    label: isCollectedNow ? '已收藏' : '收藏',
                                    height: isWideHero ? 42 : 44,
                                    horizontalPadding: 14,
                                    active: isCollectedNow,
                                    onTap: () => _toggleCollectExternal(
                                      context,
                                      app,
                                      collectedMatch,
                                    ),
                                  ),
                                ],
                              ],
                            );

                            if (isWideHero) {
                              // Apple Music iPadOS 27 / macOS Split Hero Header
                              return Padding(
                                padding: EdgeInsets.fromLTRB(28, topPad + 64, 28, 22),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    coverWidget,
                                    const SizedBox(width: 24),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          Text(
                                            curName,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 28,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.7,
                                              color: ApplePalette.label(context),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            metaSubtitle,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: ApplePalette.secondaryLabel(context),
                                            ),
                                          ),
                                          if (curIntro.isNotEmpty) ...[
                                            const SizedBox(height: 6),
                                            Text(
                                              curIntro,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: ApplePalette.tertiaryLabel(context),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 16),
                                          actionRow,
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            return Padding(
                              padding: EdgeInsets.fromLTRB(22, topPad + 64, 22, 18),
                              child: Column(
                                children: [
                                  coverWidget,
                                  const SizedBox(height: 16),
                                  Text(
                                    curName,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 22.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.5,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    metaSubtitle,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                  if (curIntro.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      curIntro,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: ApplePalette.tertiaryLabel(context),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 16),
                                  actionRow,
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),

                  // Apple Music Unified Slim Toolbar Row:
                  // Left = lightweight borderless smart filter tabs (or sort info);
                  // Right = 3 crisp circular icon actions (Sort / Search / Multi-Select) — ZERO stacked pill clutter!
                  Builder(
                    builder: (context) {
                      final accent = ApplePalette.accent(context);
                      return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 16, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: (isFav && sortedSongs.length >= 4)
                              ? SizedBox(
                                  height: 30,
                                  child: ListView(
                                    scrollDirection: Axis.horizontal,
                                    physics: const BouncingScrollPhysics(),
                                    children: [
                                      for (final cat in const [
                                        ('全部', '全部'),
                                        ('无损母带', '无损'),
                                        ('华语流行', '华语'),
                                        ('欧美外语', '欧美'),
                                        ('日韩精选', '日韩'),
                                        ('现场版', '现场'),
                                      ]) ...[
                                        () {
                                          final fullKey = cat.$1;
                                          final shortTitle = cat.$2;
                                          final count = fullKey == '全部'
                                              ? sortedSongs.length
                                              : sortedSongs
                                                  .where((s) => _matchesSmartCategory(s, fullKey))
                                                  .length;
                                          if (fullKey != '全部' && count == 0) {
                                            return const SizedBox.shrink();
                                          }
                                          final selected = _smartCategory == fullKey;
                                          return Padding(
                                            padding: const EdgeInsets.only(right: 6),
                                            child: AppleSpringTap(
                                              onTap: () {
                                                MeluneNativeSystem.instance.haptic('selection');
                                                setState(() => _smartCategory = fullKey);
                                              },
                                              child: AnimatedContainer(
                                                duration: const Duration(milliseconds: 180),
                                                curve: Curves.easeOutCubic,
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: selected
                                                      ? accent.withValues(alpha: 0.22)
                                                      : Colors.transparent,
                                                  borderRadius: BorderRadius.circular(999),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  fullKey == '全部' ? '$shortTitle $count' : '$shortTitle $count',
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: selected
                                                        ? FontWeight.w800
                                                        : FontWeight.w600,
                                                    color: selected
                                                        ? accent
                                                        : ApplePalette.secondaryLabel(context),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          );
                                        }(),
                                      ],
                                    ],
                                  ),
                                )
                              : Align(
                                  alignment: Alignment.centerLeft,
                                  child: AppleSpringTap(
                                    onTap: () => _showSortPickerSheet(context, app, sortMode),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '${_sortModeShortLabel(sortMode)} · ${sortedSongs.length} 首',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: ApplePalette.secondaryLabel(context),
                                          ),
                                        ),
                                        const SizedBox(width: 3),
                                        Icon(
                                          CupertinoIcons.chevron_down,
                                          size: 12,
                                          color: ApplePalette.tertiaryLabel(context),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        // 3 Minimal Circular Icon Actions: Sort / Search / Multi-Select
                        AppleSpringTap(
                          onTap: () => _showSortPickerSheet(context, app, sortMode),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: sortMode != PlaylistSortMode.defaultOrder
                                  ? accent.withValues(alpha: 0.18)
                                  : ApplePalette.subtleFill(context),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              CupertinoIcons.arrow_up_arrow_down,
                              size: 14.5,
                              color: sortMode != PlaylistSortMode.defaultOrder
                                  ? accent
                                  : ApplePalette.label(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        AppleSpringTap(
                          onTap: () {
                            setState(() {
                              _searchOpen = !_searchOpen;
                              if (!_searchOpen) {
                                _searchCtrl.clear();
                                _searchQuery = '';
                              }
                            });
                          },
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: _searchOpen
                                  ? accent.withValues(alpha: 0.22)
                                  : ApplePalette.subtleFill(context),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              CupertinoIcons.search,
                              size: 15,
                              color: _searchOpen ? accent : ApplePalette.label(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        AppleSpringTap(
                          onTap: () {
                            setState(() {
                              _batchMode = !_batchMode;
                              _selectedKeys.clear();
                            });
                          },
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: _batchMode
                                  ? accent.withValues(alpha: 0.22)
                                  : ApplePalette.subtleFill(context),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              CupertinoIcons.checkmark_circle,
                              size: 16,
                              color: _batchMode ? accent : ApplePalette.label(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                    },
                  ),

                  // Inline Filter Bar
                  if (_searchOpen)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: _InlineFilterBar(
                        controller: _searchCtrl,
                        hint: '在歌单中搜索歌名、歌手或专辑…',
                        onChanged: (v) => setState(() => _searchQuery = v),
                        onClear: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      ),
                    ),

                  // Multi-Select Batch Action Strip
                  if (_batchMode)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: ApplePalette.cardBorder(context),
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      if (_selectedKeys.length ==
                                          visibleSongs.length) {
                                        _selectedKeys.clear();
                                      } else {
                                        _selectedKeys
                                          ..clear()
                                          ..addAll(
                                            visibleSongs.map(_songIdentityKey),
                                          );
                                      }
                                    });
                                  },
                                  child: Text(
                                    _selectedKeys.length == visibleSongs.length
                                        ? '全不选'
                                        : '全选',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.accent(context),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  '已选 ${selectedSongs.length} 首',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: AppleGlassPillButton(
                                    icon: CupertinoIcons.music_note_list,
                                    label: '加歌单',
                                    height: 36,
                                    horizontalPadding: 10,
                                    fontSize: 12.5,
                                    onTap: () {
                                      if (selectedSongs.isEmpty) return;
                                      _showBatchAddToPlaylistSheet(
                                        context,
                                        selectedSongs,
                                      );
                                    },
                                  ),
                                ),
                                if (app.pluginHub.hasMediaDownloader) ...[
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.arrow_down_to_line,
                                      label: '下载',
                                      height: 36,
                                      horizontalPadding: 10,
                                      fontSize: 12.5,
                                      onTap: () =>
                                          _batchDownload(app, selectedSongs),
                                    ),
                                  ),
                                ],
                                if (isOwned) ...[
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.trash,
                                      label: '移出',
                                      height: 36,
                                      horizontalPadding: 10,
                                      fontSize: 12.5,
                                      onTap: () => _batchRemoveTracks(
                                        app,
                                        selectedSongs,
                                        isLocal: isLocal,
                                        isFav: isFav,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                  const AppleHairline(indent: 20),

                  if (_loading && visibleSongs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 54),
                      child: Center(
                        child: Text(
                          '正在全量同步歌单曲目…',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else if (visibleSongs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 54),
                      child: Center(
                        child: Text(
                          rawSongs.isEmpty ? '歌单暂无曲目' : '未匹配到相关歌曲',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < visibleSongs.length; i++)
                      if (_batchMode)
                        _SelectableTrackRow(
                          song: visibleSongs[i],
                          selected: _selectedKeys
                              .contains(_songIdentityKey(visibleSongs[i])),
                          onToggle: () {
                            final k = _songIdentityKey(visibleSongs[i]);
                            setState(() {
                              if (!_selectedKeys.remove(k)) {
                                _selectedKeys.add(k);
                              }
                            });
                          },
                          showDivider: i < visibleSongs.length - 1,
                        )
                      else
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 280),
                          color: _locatedKey == _songIdentityKey(visibleSongs[i])
                              ? ApplePalette.accent(context)
                                  .withValues(alpha: 0.14)
                              : const Color(0x00000000),
                          child: MeluneTrackRow(
                            song: visibleSongs[i],
                            isPlaying: _isSameSong(
                              app.currentSong,
                              visibleSongs[i],
                            ),
                            onTap: () => app.playQueue(visibleSongs, i),
                            onMoreTap: () => showSongActionSheet(
                              context,
                              visibleSongs[i],
                              onRemoveFromPlaylist: isOwned
                                  ? () => _removeSingleTrack(
                                        app,
                                        visibleSongs[i],
                                        isLocal: isLocal,
                                        isFav: isFav,
                                      )
                                  : null,
                              removeLabel: isOwned ? '从歌单移出' : null,
                            ),
                            showDivider: i < visibleSongs.length - 1,
                          ),
                        ),

                  SizedBox(
                    height: bottomPad + (app.currentSong != null ? 92 : 34),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: curName,
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: AppleGlassCircleButton(
                icon: CupertinoIcons.ellipsis,
                size: 40,
                iconSize: 19,
                onTap: () => _showManageSheet(
                  context,
                  app,
                  curName: curName,
                  curIntro: curIntro,
                  isLocal: isLocal,
                  isFav: isFav,
                  isOwned: isOwned,
                  collectedMatch: collectedMatch,
                ),
              ),
            ),
          ),
          // Floating Bottom-Right Circular Liquid Glass "Locate Current Playing" Orb
          if (hasPlayingInList)
            Positioned(
              right: 18,
              bottom: bottomPad + (app.currentSong != null ? 80 : 18),
              child: AppleGlassCircleButton(
                icon: CupertinoIcons.location_fill,
                size: 44,
                iconSize: 18,
                active: true,
                onTap: () => _locatePlayingSong(
                  visibleSongs,
                  app.currentSong,
                ),
              ),
            ),
          if (app.currentSong != null)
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
// 6B. FollowNewSongsPage — Followed Artists Latest Releases Secondary Page
// ============================================================================

class FollowNewSongsPage extends StatefulWidget {
  const FollowNewSongsPage({super.key});

  @override
  State<FollowNewSongsPage> createState() => _FollowNewSongsPageState();
}

class _FollowNewSongsPageState extends State<FollowNewSongsPage> {
  final ScrollController _scroll = ScrollController();
  double _scrollY = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);
    final songs = app.followNewSongs;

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
                  topPad + 56,
                  0,
                  bottomPad + (app.currentSong != null ? 92 : 34),
                ),
                sliver: SliverList.list(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '关注歌手新歌',
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.7,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '你关注的歌手近期发布的 ${songs.length} 首新作雷达',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                          if (songs.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: AppleGlassPillButton(
                                    icon: CupertinoIcons.play_fill,
                                    label: '全部播放',
                                    accentFill: true,
                                    height: 42,
                                    onTap: () => app.playQueue(songs, 0),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: AppleGlassPillButton(
                                    icon: CupertinoIcons.shuffle,
                                    label: '随机播放',
                                    height: 42,
                                    onTap: () =>
                                        app.playQueue(songs, 0, shuffle: true),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (songs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 64),
                        child: Center(
                          child: Text(
                            '暂无关注的歌手新歌动态',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < songs.length; i++)
                        MeluneTrackRow(
                          song: songs[i],
                          isPlaying: app.currentSong?.id == songs[i].id,
                          onTap: () => app.playQueue(songs, i),
                          onMoreTap: () => showSongActionSheet(context, songs[i]),
                          showDivider: i < songs.length - 1,
                        ),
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
              title: '关注歌手新歌',
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          if (app.currentSong != null)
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
// 7. RankDetailPage — Numbered Official Chart with Pagination
// ============================================================================

class RankDetailPage extends StatefulWidget {
  const RankDetailPage({super.key, required this.chart, this.platform = 'kugou'});
  final RankChartSummary chart;
  final String platform;

  @override
  State<RankDetailPage> createState() => _RankDetailPageState();
}

class _RankDetailPageState extends State<RankDetailPage> {
  final ScrollController _scroll = ScrollController();
  double _scrollY = 0;
  List<Song> _songs = const [];
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 260.0);
      if ((y - _scrollY).abs() > 2.0) setState(() => _scrollY = y);
    });
    _load(reset: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) {
        _loading = true;
      } else {
        _loadingMore = true;
      }
    });
    final res = await MeluneChartService.instance
        .tracks(
          widget.chart,
          platform: widget.platform,
          page: nextPage,
          pageSize: 50,
        )
        .catchError((_) => const <Song>[]);
    if (!mounted) return;
    if (reset) {
      setState(() {
        _songs = res;
        _page = 1;
        _hasMore = res.length >= 30;
        _loading = false;
      });
    } else {
      final seen = _songs
          .map((s) => s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id)
          .toSet();
      final fresh = res
          .where((s) => seen.add(s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id))
          .toList();
      setState(() {
        _songs = [..._songs, ...fresh];
        _page = nextPage;
        _hasMore = fresh.isNotEmpty && res.length >= 30;
        _loadingMore = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final dark = ApplePalette.isDark(context);
    final compactAlpha = ((_scrollY - 170) / 55).clamp(0.0, 1.0);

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
              SliverList.list(
                children: [
                  Stack(
                    children: [
                      if (widget.chart.coverUrl.isNotEmpty)
                        Positioned.fill(
                          child: ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: Opacity(
                                    opacity: dark ? 0.42 : 0.24,
                                    child: ImageFiltered(
                                      imageFilter: ImageFilter.blur(
                                        sigmaX: 36,
                                        sigmaY: 36,
                                      ),
                                      child: MeluneArtwork(
                                        url: widget.chart.coverUrl,
                                        size: 420,
                                        radius: 0,
                                      ),
                                    ),
                                  ),
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.55, 1.0],
                                      colors: [
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.12),
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.55),
                                        ApplePalette.canvas(context),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding:
                              EdgeInsets.fromLTRB(24, topPad + 64, 24, 20),
                          child: Column(
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x52000000),
                                      blurRadius: 34,
                                      offset: Offset(0, 16),
                                    ),
                                  ],
                                ),
                                child: MeluneArtwork(
                                  url: widget.chart.coverUrl,
                                  size: 204,
                                  radius: 18,
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                widget.chart.name,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                widget.chart.updateFrequency.isNotEmpty
                                    ? '官方实时榜 · ${widget.chart.updateFrequency}更新'
                                    : '官方实时排行榜',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                              const SizedBox(height: 18),
                              if (_songs.isNotEmpty)
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppleGlassPillButton(
                                        icon: CupertinoIcons.play_fill,
                                        label: '播放',
                                        accentFill: true,
                                        height: 44,
                                        onTap: () => app.playQueue(_songs, 0),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: AppleGlassPillButton(
                                        icon: CupertinoIcons.shuffle,
                                        label: '随机播放',
                                        height: 44,
                                        onTap: () => app.playQueue(
                                          _songs,
                                          0,
                                          shuffle: true,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const AppleHairline(indent: 20),
                  if (_loading && _songs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 54),
                      child: Center(
                        child: Text(
                          '正在加载榜单曲目…',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else ...[
                    for (var i = 0; i < _songs.length; i++)
                      MeluneTrackRow(
                        song: _songs[i],
                        indexNumber: i + 1,
                        isPlaying: _isSameSong(app.currentSong, _songs[i]),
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
                            label: _loadingMore ? '加载中…' : '加载更多榜单歌曲',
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
                  SizedBox(
                    height: bottomPad + (app.currentSong != null ? 92 : 34),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: widget.chart.name,
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          if (app.currentSong != null)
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
// 8. ArtistDetailPage — Rich Header + Stats + Follow + Bio Modal + 2 Tabs
// ============================================================================

class ArtistDetailPage extends StatefulWidget {
  const ArtistDetailPage({super.key, required this.artist});
  final ArtistSummary artist;

  @override
  State<ArtistDetailPage> createState() => _ArtistDetailPageState();
}

class _ArtistDetailPageState extends State<ArtistDetailPage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _filterCtrl = TextEditingController();
  double _scrollY = 0;

  ArtistSummary? _detail;
  bool _isFollowed = false;
  bool _togglingFollow = false;

  int _tab = 0; // 0=热门单曲, 1=专辑
  String _songSort = 'hot'; // 'hot' | 'new'
  String _filterQuery = '';

  List<Song> _songs = const [];
  int _songsPage = 1;
  bool _loadingSongs = true;
  bool _loadingMoreSongs = false;
  bool _hasMoreSongs = true;

  List<AlbumSummary> _albums = const [];
  int _albumsPage = 1;
  bool _loadingAlbums = false;
  bool _albumsLoaded = false;
  bool _hasMoreAlbums = true;

  @override
  void initState() {
    super.initState();
    _isFollowed = widget.artist.isFollowed;
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 260.0);
      if ((y - _scrollY).abs() > 2.0) setState(() => _scrollY = y);
    });
    _bootstrap();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await Future.wait([
      _loadMeta(),
      _loadSongs(reset: true),
    ]);
  }

  Future<void> _loadMeta() async {
    final d = await KugouApi.instance.getArtistDetail(widget.artist.authorId);
    if (!mounted || d == null) return;
    setState(() {
      _detail = d;
      _isFollowed = d.isFollowed;
    });
  }

  Future<void> _loadSongs({required bool reset}) async {
    final nextPage = reset ? 1 : _songsPage + 1;
    setState(() {
      if (reset) {
        _loadingSongs = true;
      } else {
        _loadingMoreSongs = true;
      }
    });
    final res = await KugouApi.instance
        .getArtistSongs(
          widget.artist.authorId,
          page: nextPage,
          pageSize: 30,
          sort: _songSort,
        )
        .catchError((_) => const <Song>[]);
    if (!mounted) return;
    if (reset) {
      setState(() {
        _songs = res;
        _songsPage = 1;
        _hasMoreSongs = res.length >= 20;
        _loadingSongs = false;
      });
    } else {
      final seen = _songs
          .map((s) => s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id)
          .toSet();
      final fresh = res
          .where((s) => seen.add(s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id))
          .toList();
      setState(() {
        _songs = [..._songs, ...fresh];
        _songsPage = nextPage;
        _hasMoreSongs = fresh.isNotEmpty && res.length >= 20;
        _loadingMoreSongs = false;
      });
    }
  }

  Future<void> _loadAlbums({required bool reset}) async {
    if (_loadingAlbums) return;
    final nextPage = reset ? 1 : _albumsPage + 1;
    setState(() => _loadingAlbums = true);
    final res = await KugouApi.instance
        .getArtistAlbums(widget.artist.authorId, page: nextPage, pageSize: 24)
        .catchError((_) => const <AlbumSummary>[]);
    if (!mounted) return;
    if (reset) {
      setState(() {
        _albums = res;
        _albumsPage = 1;
        _albumsLoaded = true;
        _hasMoreAlbums = res.length >= 16;
        _loadingAlbums = false;
      });
    } else {
      final seen = _albums.map((a) => a.albumId).toSet();
      final fresh = res.where((a) => seen.add(a.albumId)).toList();
      setState(() {
        _albums = [..._albums, ...fresh];
        _albumsPage = nextPage;
        _hasMoreAlbums = fresh.isNotEmpty && res.length >= 16;
        _loadingAlbums = false;
      });
    }
  }

  Future<void> _toggleFollow(BuildContext context, MeluneAppState app) async {
    if (_togglingFollow) return;
    if (!app.isLoggedIn) {
      app.showToast('请先登录酷狗账号以关注歌手');
      showLoginSheet(context);
      return;
    }
    MeluneNativeSystem.instance.haptic('light');
    final next = !_isFollowed;
    setState(() {
      _togglingFollow = true;
      _isFollowed = next;
    });
    try {
      final ok = await KugouApi.instance
          .setArtistFollow(widget.artist.authorId, follow: next);
      if (!mounted) return;
      if (ok) {
        app.showToast(next ? '已关注歌手' : '已取消关注');
        unawaited(app.refreshHomeData());
      } else {
        setState(() => _isFollowed = !next);
        app.showToast('操作失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _togglingFollow = false);
    }
  }

  void _showBioModal(
    BuildContext context,
    MeluneAppState app, {
    required String name,
    required String intro,
    required String birthday,
  }) {
    showCompactSheet<void>(
      context: context,
      builder: (sheetCtx) => AppleGlassSheetSurface(
        compact: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.paddingOf(sheetCtx).bottom + 24,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.72,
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
                      child: Text(
                        '$name · 艺人简介',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(sheetCtx),
                        ),
                      ),
                    ),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.doc_on_clipboard,
                      size: 34,
                      iconSize: 16,
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: '$name\n$intro'));
                        app.showToast('已复制艺人简介');
                      },
                    ),
                    const SizedBox(width: 8),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.xmark,
                      size: 34,
                      iconSize: 15,
                      onTap: () => Navigator.of(sheetCtx).maybePop(),
                    ),
                  ],
                ),
                if (birthday.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '生日：$birthday',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ApplePalette.secondaryLabel(sheetCtx),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Text(
                      intro,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.65,
                        color: ApplePalette.label(sheetCtx),
                      ),
                    ),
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
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final dark = ApplePalette.isDark(context);
    final compactAlpha = ((_scrollY - 170) / 55).clamp(0.0, 1.0);

    final name = (_detail?.name.isNotEmpty == true)
        ? _detail!.name
        : widget.artist.name;
    final avatar = (_detail?.avatarUrl.isNotEmpty == true)
        ? _detail!.avatarUrl
        : widget.artist.avatarUrl;
    final fans = _detail?.fansCount ?? widget.artist.fansCount;
    final songCount = (_detail?.songCount ?? 0) > 0
        ? _detail!.songCount
        : widget.artist.songCount;
    final albumCount = (_detail?.albumCount ?? 0) > 0
        ? _detail!.albumCount
        : widget.artist.albumCount;
    final birthday = _detail?.birthday ?? widget.artist.birthday;
    final intro = (_detail?.intro.isNotEmpty == true)
        ? _detail!.intro
        : widget.artist.intro;

    final q = _filterQuery.trim().toLowerCase();
    final visibleSongs = q.isEmpty
        ? _songs
        : _songs
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.album.toLowerCase().contains(q),
            )
            .toList();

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
              SliverList.list(
                children: [
                  // Rich Artist Header
                  Stack(
                    children: [
                      if (avatar.isNotEmpty)
                        Positioned.fill(
                          child: ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: Opacity(
                                    opacity: dark ? 0.42 : 0.24,
                                    child: ImageFiltered(
                                      imageFilter: ImageFilter.blur(
                                        sigmaX: 36,
                                        sigmaY: 36,
                                      ),
                                      child: MeluneArtwork(
                                        url: avatar,
                                        size: 420,
                                        radius: 0,
                                      ),
                                    ),
                                  ),
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.55, 1.0],
                                      colors: [
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.12),
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.58),
                                        ApplePalette.canvas(context),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding:
                              EdgeInsets.fromLTRB(22, topPad + 64, 22, 18),
                          child: Column(
                            children: [
                              Container(
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Color(0x52000000),
                                      blurRadius: 32,
                                      offset: Offset(0, 14),
                                    ),
                                  ],
                                ),
                                child: MeluneArtwork(
                                  url: avatar,
                                  size: 164,
                                  circular: true,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                name,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 25,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.6,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Stats Row (粉丝 / 单曲 / 专辑 / 生日)
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 10,
                                runSpacing: 6,
                                children: [
                                  if (fans > 0)
                                    _MetaStatChip(
                                      label: '粉丝',
                                      value: _formatCompactCount(fans),
                                    ),
                                  if (songCount > 0)
                                    _MetaStatChip(
                                      label: '单曲',
                                      value: '$songCount',
                                    ),
                                  if (albumCount > 0)
                                    _MetaStatChip(
                                      label: '专辑',
                                      value: '$albumCount',
                                    ),
                                  if (birthday.isNotEmpty)
                                    _MetaStatChip(
                                      label: '生日',
                                      value: birthday,
                                    ),
                                ],
                              ),

                              if (intro.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                AppleSpringTap(
                                  onTap: () => _showBioModal(
                                    context,
                                    app,
                                    name: name,
                                    intro: intro,
                                    birthday: birthday,
                                  ),
                                  pressedScale: 0.985,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      intro,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.45,
                                        color: ApplePalette.secondaryLabel(
                                          context,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],

                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: CupertinoIcons.play_fill,
                                      label: '播放热门',
                                      accentFill: true,
                                      height: 44,
                                      onTap: () {
                                        if (visibleSongs.isNotEmpty) {
                                          app.playQueue(visibleSongs, 0);
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: AppleGlassPillButton(
                                      icon: _isFollowed
                                          ? CupertinoIcons.heart_fill
                                          : CupertinoIcons.heart,
                                      label: _isFollowed ? '已关注' : '关注歌手',
                                      height: 44,
                                      active: _isFollowed,
                                      onTap: () => _toggleFollow(context, app),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),

                  // 2 Tabs (热门单曲 / 专辑)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: AppleGlassSegmentBar<int>(
                      value: _tab,
                      onChanged: (v) {
                        MeluneNativeSystem.instance.haptic('selection');
                        setState(() => _tab = v);
                        if (v == 1 && !_albumsLoaded) {
                          _loadAlbums(reset: true);
                        }
                      },
                      segments: [
                        (0, '热门单曲'),
                        (1, albumCount > 0 ? '专辑 ($albumCount)' : '专辑'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (_tab == 0) ...[
                    // Hot / New Sort + In-Artist Search
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          AppleGlassPillButton(
                            label: '热门',
                            height: 34,
                            horizontalPadding: 14,
                            fontSize: 12.5,
                            accentFill: _songSort == 'hot',
                            onTap: () {
                              if (_songSort == 'hot') return;
                              setState(() => _songSort = 'hot');
                              _loadSongs(reset: true);
                            },
                          ),
                          const SizedBox(width: 8),
                          AppleGlassPillButton(
                            label: '最新',
                            height: 34,
                            horizontalPadding: 14,
                            fontSize: 12.5,
                            accentFill: _songSort == 'new',
                            onTap: () {
                              if (_songSort == 'new') return;
                              setState(() => _songSort = 'new');
                              _loadSongs(reset: true);
                            },
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _InlineFilterBar(
                              controller: _filterCtrl,
                              hint: '搜艺人曲目…',
                              onChanged: (v) =>
                                  setState(() => _filterQuery = v),
                              onClear: () {
                                _filterCtrl.clear();
                                setState(() => _filterQuery = '');
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_loadingSongs && _songs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            '正在加载单曲…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (visibleSongs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            '暂无匹配曲目',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      for (var i = 0; i < visibleSongs.length; i++)
                        MeluneTrackRow(
                          song: visibleSongs[i],
                          indexNumber: i + 1,
                          isPlaying:
                              _isSameSong(app.currentSong, visibleSongs[i]),
                          onTap: () => app.playQueue(visibleSongs, i),
                          onMoreTap: () =>
                              showSongActionSheet(context, visibleSongs[i]),
                          showDivider: i < visibleSongs.length - 1,
                        ),
                      if (_hasMoreSongs && _filterQuery.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                          child: Center(
                            child: AppleGlassPillButton(
                              label: _loadingMoreSongs ? '加载中…' : '加载更多单曲',
                              height: 38,
                              horizontalPadding: 20,
                              fontSize: 13,
                              onTap: () {
                                if (!_loadingMoreSongs) {
                                  _loadSongs(reset: false);
                                }
                              },
                            ),
                          ),
                        ),
                    ],
                  ] else ...[
                    // Albums Tab
                    if (_loadingAlbums && _albums.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            '正在加载艺人专辑…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (_albums.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            '暂无专辑数据',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      for (var i = 0; i < _albums.length; i++) ...[
                        AppleSpringTap(
                          onTap: () => Navigator.of(context).push(
                            appleSlideRoute(AlbumDetailPage(album: _albums[i])),
                          ),
                          pressedScale: 0.985,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 9,
                            ),
                            child: Row(
                              children: [
                                MeluneArtwork(
                                  url: _albums[i].coverUrl,
                                  size: 62,
                                  radius: 11,
                                ),
                                const SizedBox(width: 13),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _albums[i].name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                          color: ApplePalette.label(context),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        _albums[i].publishDate.isNotEmpty
                                            ? _albums[i].publishDate
                                            : name,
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
                                Icon(
                                  CupertinoIcons.chevron_right,
                                  size: 16,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (i < _albums.length - 1)
                          const AppleHairline(indent: 95),
                      ],
                      if (_hasMoreAlbums)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                          child: Center(
                            child: AppleGlassPillButton(
                              label: _loadingAlbums ? '加载中…' : '加载更多专辑',
                              height: 38,
                              horizontalPadding: 20,
                              fontSize: 13,
                              onTap: () {
                                if (!_loadingAlbums) _loadAlbums(reset: false);
                              },
                            ),
                          ),
                        ),
                    ],
                  ],

                  SizedBox(
                    height: bottomPad + (app.currentSong != null ? 92 : 34),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: name,
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: intro.isNotEmpty
                  ? AppleGlassCircleButton(
                      icon: CupertinoIcons.info_circle,
                      size: 40,
                      iconSize: 19,
                      onTap: () => _showBioModal(
                        context,
                        app,
                        name: name,
                        intro: intro,
                        birthday: birthday,
                      ),
                    )
                  : null,
            ),
          ),
          if (app.currentSong != null)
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
// 9. AlbumDetailPage — Publish Date, Language, Intro Modal, Clickable Artist
//    (openArtistFromSong), In-Album Search, 整专加入歌单 CTA
// ============================================================================

class AlbumDetailPage extends StatefulWidget {
  const AlbumDetailPage({super.key, required this.album});
  final AlbumSummary album;

  @override
  State<AlbumDetailPage> createState() => _AlbumDetailPageState();
}

class _AlbumDetailPageState extends State<AlbumDetailPage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _filterCtrl = TextEditingController();
  double _scrollY = 0;

  AlbumSummary? _detail;
  List<Song> _songs = const [];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 260.0);
      if ((y - _scrollY).abs() > 2.0) setState(() => _scrollY = y);
    });
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final results = await Future.wait<Object?>([
      KugouApi.instance
          .getAlbumDetail(widget.album.albumId)
          .catchError((_) => null),
      KugouApi.instance
          .getAlbumSongs(widget.album.albumId)
          .catchError((_) => const <Song>[]),
    ]);
    if (!mounted) return;
    setState(() {
      _detail = results[0] as AlbumSummary?;
      _songs = results[1] as List<Song>;
      _loading = false;
    });
  }

  void _showIntroModal(
    BuildContext context, {
    required String title,
    required String intro,
    required String metaLine,
  }) {
    showCompactSheet<void>(
      context: context,
      builder: (sheetCtx) => AppleGlassSheetSurface(
        compact: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.paddingOf(sheetCtx).bottom + 24,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.68,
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
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(sheetCtx),
                        ),
                      ),
                    ),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.xmark,
                      size: 34,
                      iconSize: 15,
                      onTap: () => Navigator.of(sheetCtx).maybePop(),
                    ),
                  ],
                ),
                if (metaLine.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    metaLine,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ApplePalette.secondaryLabel(sheetCtx),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Text(
                      intro,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.65,
                        color: ApplePalette.label(sheetCtx),
                      ),
                    ),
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
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final dark = ApplePalette.isDark(context);
    final compactAlpha = ((_scrollY - 170) / 55).clamp(0.0, 1.0);

    final title = (_detail?.name.isNotEmpty == true)
        ? _detail!.name
        : widget.album.name;
    final artistName = (_detail?.artist.isNotEmpty == true)
        ? _detail!.artist
        : widget.album.artist;
    final authorId = (_detail?.authorId.isNotEmpty == true)
        ? _detail!.authorId
        : widget.album.authorId;
    final cover = (_detail?.coverUrl.isNotEmpty == true)
        ? _detail!.coverUrl
        : widget.album.coverUrl;
    final publishDate = (_detail?.publishDate.isNotEmpty == true)
        ? _detail!.publishDate
        : widget.album.publishDate;
    final language = (_detail?.language.isNotEmpty == true)
        ? _detail!.language
        : widget.album.language;
    final intro = (_detail?.intro.isNotEmpty == true)
        ? _detail!.intro
        : widget.album.intro;

    final metaParts = <String>[
      if (publishDate.isNotEmpty) publishDate,
      if (language.isNotEmpty) language,
      if (_songs.isNotEmpty) '${_songs.length} 首曲目',
    ];
    final metaLine = metaParts.join(' · ');

    final q = _query.trim().toLowerCase();
    final visible = q.isEmpty
        ? _songs
        : _songs
            .where(
              (s) =>
                  s.title.toLowerCase().contains(q) ||
                  s.artist.toLowerCase().contains(q),
            )
            .toList();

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
              SliverList.list(
                children: [
                  Stack(
                    children: [
                      if (cover.isNotEmpty)
                        Positioned.fill(
                          child: ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: Opacity(
                                    opacity: dark ? 0.42 : 0.24,
                                    child: ImageFiltered(
                                      imageFilter: ImageFilter.blur(
                                        sigmaX: 36,
                                        sigmaY: 36,
                                      ),
                                      child: MeluneArtwork(
                                        url: cover,
                                        size: 420,
                                        radius: 0,
                                      ),
                                    ),
                                  ),
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.55, 1.0],
                                      colors: [
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.12),
                                        ApplePalette.canvas(context)
                                            .withValues(alpha: 0.55),
                                        ApplePalette.canvas(context),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding:
                              EdgeInsets.fromLTRB(22, topPad + 64, 22, 18),
                          child: Column(
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x52000000),
                                      blurRadius: 34,
                                      offset: Offset(0, 16),
                                    ),
                                  ],
                                ),
                                child: MeluneArtwork(
                                  url: cover,
                                  size: 204,
                                  radius: 18,
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                title,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 22.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              if (artistName.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                AppleSpringTap(
                                  onTap: () {
                                    final refSong = Song(
                                      id: widget.album.albumId,
                                      hash: '',
                                      title: title,
                                      artist: artistName,
                                      artists: _songs.isNotEmpty
                                          ? _songs.first.artists
                                          : const [],
                                      authorId: authorId.isNotEmpty
                                          ? authorId
                                          : (_songs.isNotEmpty
                                              ? _songs.first.authorId
                                              : null),
                                      coverUrl: cover,
                                    );
                                    openArtistFromSong(context, refSong);
                                  },
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        artistName,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                          color: ApplePalette.accent(context),
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        CupertinoIcons.chevron_right,
                                        size: 14,
                                        color: ApplePalette.accent(context),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (metaLine.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(
                                  metaLine,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ],
                              if (intro.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                AppleSpringTap(
                                  onTap: () => _showIntroModal(
                                    context,
                                    title: title,
                                    intro: intro,
                                    metaLine: metaLine,
                                  ),
                                  pressedScale: 0.985,
                                  child: Text(
                                    intro,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.45,
                                      color:
                                          ApplePalette.tertiaryLabel(context),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              if (_songs.isNotEmpty) ...[
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppleGlassPillButton(
                                        icon: CupertinoIcons.play_fill,
                                        label: '播放',
                                        accentFill: true,
                                        height: 44,
                                        onTap: () => app.playQueue(_songs, 0),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: AppleGlassPillButton(
                                        icon: CupertinoIcons.shuffle,
                                        label: '随机播放',
                                        height: 44,
                                        onTap: () => app.playQueue(
                                          _songs,
                                          0,
                                          shuffle: true,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: AppleGlassPillButton(
                                    icon: CupertinoIcons.music_note_list,
                                    label: '整专加入歌单 (${_songs.length} 首)',
                                    height: 40,
                                    fontSize: 13.5,
                                    onTap: () => _showBatchAddToPlaylistSheet(
                                      context,
                                      _songs,
                                      title: '整专加入歌单',
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),

                  if (_songs.length > 3)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: _InlineFilterBar(
                        controller: _filterCtrl,
                        hint: '在专辑中搜索曲目…',
                        onChanged: (v) => setState(() => _query = v),
                        onClear: () {
                          _filterCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
                    ),

                  const AppleHairline(indent: 20),

                  if (_loading && _songs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 54),
                      child: Center(
                        child: Text(
                          '正在加载专辑曲目…',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else if (visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 54),
                      child: Center(
                        child: Text(
                          _songs.isEmpty ? '暂无专辑曲目' : '未匹配到相关歌曲',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < visible.length; i++)
                      MeluneTrackRow(
                        song: visible[i],
                        indexNumber: i + 1,
                        isPlaying: _isSameSong(app.currentSong, visible[i]),
                        onTap: () => app.playQueue(visible, i),
                        onMoreTap: () =>
                            showSongActionSheet(context, visible[i]),
                        showDivider: i < visible.length - 1,
                      ),

                  SizedBox(
                    height: bottomPad + (app.currentSong != null ? 92 : 34),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AppleFeatheredHeader(
              compactAlpha: compactAlpha,
              title: title,
              leading: AppleGlassCircleButton(
                icon: CupertinoIcons.chevron_back,
                size: 40,
                iconSize: 20,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              trailing: _songs.isNotEmpty
                  ? AppleGlassCircleButton(
                      icon: CupertinoIcons.music_note_list,
                      size: 40,
                      iconSize: 18,
                      onTap: () => _showBatchAddToPlaylistSheet(
                        context,
                        _songs,
                        title: '整专加入歌单',
                      ),
                    )
                  : null,
            ),
          ),
          if (app.currentSong != null)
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
// 10. PluginPanelPage — Powered by Track 3's Full PluginPanelRenderer
// ============================================================================

class PluginPanelPage extends StatefulWidget {
  const PluginPanelPage({super.key, required this.plugin});
  final InstalledMelunePlugin plugin;

  @override
  State<PluginPanelPage> createState() => _PluginPanelPageState();
}

class _PluginPanelPageState extends State<PluginPanelPage> {
  final ScrollController _scroll = ScrollController();
  double _scrollY = 0;
  Map<String, dynamic>? _panel;
  bool _loading = true;
  int _seenTick = -1;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final y = _scroll.offset.clamp(0.0, 120.0);
      if ((y - _scrollY).abs() > 1.5) setState(() => _scrollY = y);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tick = MeluneAppScope.of(context).pluginHub.panelRefreshTick;
    if (_seenTick >= 0 && tick != _seenTick) {
      _seenTick = tick;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    } else {
      _seenTick = tick;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final res = await MeluneAppScope.of(context)
        .pluginHub
        .renderPanel(widget.plugin.manifest.id);
    if (!mounted) return;
    setState(() {
      _panel = res;
      _loading = false;
    });
  }

  Future<void> _handleAction(
    String actionId, [
    Map<String, dynamic>? payload,
  ]) async {
    await MeluneAppScope.of(context).pluginHub.invokePanelAction(
          widget.plugin.manifest.id,
          actionId,
          payload ?? const {},
        );
    if (mounted) await _refresh();
  }

  List<Map<String, dynamic>> _extractBlocks(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final compactAlpha = ((_scrollY - 22) / 36).clamp(0.0, 1.0);

    final panelTitle = (_panel?['title'] ?? '').toString().trim().isNotEmpty
        ? _panel!['title'].toString().trim()
        : widget.plugin.manifest.name;
    final panelSubtitle =
        (_panel?['subtitle'] ?? '').toString().trim().isNotEmpty
            ? _panel!['subtitle'].toString().trim()
            : 'v${widget.plugin.manifest.version} · ${widget.plugin.manifest.author}';

    final rawSections = (_panel?['sections'] is List)
        ? (_panel!['sections'] as List)
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList()
        : const <Map<String, dynamic>>[];
    final topBlocks = _extractBlocks(_panel?['blocks']);
    final hasAnyBlocks = rawSections.isNotEmpty || topBlocks.isNotEmpty;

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
                  20,
                  topPad + 64,
                  20,
                  bottomPad + (app.currentSong != null ? 96 : 32),
                ),
                sliver: SliverList.list(
                  children: [
                    Opacity(
                      opacity: meluneBigTitleOpacity(compactAlpha),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            panelTitle,
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.7,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            panelSubtitle,
                            style: TextStyle(
                              fontSize: 13,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (_loading && _panel == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            '正在运行插件沙盒…',
                            style: TextStyle(
                              fontSize: 14,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else if (!hasAnyBlocks)
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: ApplePalette.cardBorder(context),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.plugin.manifest.description.isNotEmpty
                                  ? widget.plugin.manifest.description
                                  : '该插件暂未输出可展示的面板区块。',
                              style: TextStyle(
                                fontSize: 14.5,
                                height: 1.5,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            if (widget.plugin.lastError.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                '运行诊断：${widget.plugin.lastError}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFFF453A),
                                ),
                              ),
                            ],
                          ],
                        ),
                      )
                    else ...[
                      if (topBlocks.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: PluginPanelRenderer(
                            pluginId: widget.plugin.manifest.id,
                            blocks: topBlocks,
                            onAction: (
                              String actionId, [
                              Map<String, dynamic>? payload,
                            ]) async {
                              await _handleAction(actionId, payload);
                            },
                          ),
                        ),
                      for (final sec in rawSections) ...[
                        if ((sec['title'] ?? '').toString().trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              sec['title'].toString().trim(),
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: PluginPanelRenderer(
                            pluginId: widget.plugin.manifest.id,
                            blocks: _extractBlocks(sec['blocks']),
                            onAction: (
                              String actionId, [
                              Map<String, dynamic>? payload,
                            ]) async {
                              await _handleAction(actionId, payload);
                            },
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
              title: panelTitle,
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
                onTap: _refresh,
              ),
            ),
          ),
          if (app.currentSong != null)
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
// Small Private UI Helpers
// ============================================================================

class _MetaStatChip extends StatelessWidget {
  const _MetaStatChip({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: BoxDecoration(
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: ApplePalette.label(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetMenuRow extends StatelessWidget {
  const _SheetMenuRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive
        ? const Color(0xFFFF453A)
        : ApplePalette.label(context);
    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.985,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
        child: Row(
          children: [
            Icon(
              icon,
              size: 19,
              color: destructive
                  ? const Color(0xFFFF453A)
                  : ApplePalette.accent(context),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
