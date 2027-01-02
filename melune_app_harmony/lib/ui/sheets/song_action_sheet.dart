import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/sheets/add_to_playlist_sheet.dart';
import 'package:melune_v3/ui/sheets/artist_picker_sheet.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/comments_sheet.dart';
import 'package:melune_v3/ui/sheets/dlna_cast_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_poster_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_workshop_sheet.dart';
import 'package:melune_v3/ui/sheets/unblock_source_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Original MELUNE v2.9.1 × Apple Music iOS 27 Song Action Sheet:
/// - Track Hero Header with lossless badge, close orb & telemetry pills
/// - Colorful Apple Squircle Quick Action Grid (Download strictly gated by mediaDownloader plugin!)
/// - Grouped Action Cards with vibrant translucent Squircle icon badges
/// - Speed / Sleep Timer / Lyric Offset / Keep Screen On card + Danger block/remove group
Future<void> showSongActionSheet(
  BuildContext context,
  Song song, {
  VoidCallback? onRemoveFromPlaylist,
  String? removeLabel,
}) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.84, 0.94]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: _SongActionSheet(
        song: song,
        onRemoveFromPlaylist: onRemoveFromPlaylist,
        removeLabel: removeLabel,
      ),
    ),
  );
}

class _SongActionSheet extends StatelessWidget {
  const _SongActionSheet({
    required this.song,
    this.onRemoveFromPlaylist,
    this.removeLabel,
  });

  final Song song;
  final VoidCallback? onRemoveFromPlaylist;
  final String? removeLabel;

  String _durationLabel(MeluneAppState app) {
    final isCur = app.currentSong?.id == song.id ||
        (song.hash.isNotEmpty &&
            app.currentSong?.hash.toLowerCase() == song.hash.toLowerCase());
    final sec = song.durationSec > 0
        ? song.durationSec
        : (isCur && app.effectiveDurationMs > 0
            ? (app.effectiveDurationMs / 1000).round()
            : 0);
    if (sec <= 0) return '';
    return '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final isFav = app.isFavorite(song);
    final hasDownloader = app.pluginHub.hasMediaDownloader;
    final hasAudioPlugins = app.pluginHub.activeAudioResolvers.isNotEmpty;
    final connect = MeluneConnectService.instance;
    final canPushNext = connect.hasPairedRemote;
    final durLabel = _durationLabel(app);
    final isCur = app.currentSong?.id == song.id;
    final offsetMs = app.lyricOffsetFor(song);
    final offsetLabel = offsetMs == 0
        ? '0.0s'
        : '${offsetMs > 0 ? '+' : ''}${(offsetMs / 1000).toStringAsFixed(1)}s';

    final quickTiles = <Widget>[
      _QuickSquircleTile(
        icon: CupertinoIcons.text_insert,
        label: '下一首',
        tint: const Color(0xFF5856D6),
        onTap: () {
          Navigator.of(context).maybePop();
          app.addNextInQueue(song);
        },
      ),
      _QuickSquircleTile(
        icon: isFav ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
        label: isFav ? '已红心' : '红心',
        tint: const Color(0xFFFF375F),
        filled: isFav,
        onTap: () {
          Navigator.of(context).maybePop();
          app.toggleFavorite(song);
        },
      ),
      _QuickSquircleTile(
        icon: CupertinoIcons.photo_on_rectangle,
        label: '歌词海报',
        tint: const Color(0xFFFF9500),
        onTap: () {
          Navigator.of(context).maybePop();
          showLyricPosterSheet(context, song);
        },
      ),
      if (hasAudioPlugins)
        _QuickSquircleTile(
          icon: CupertinoIcons.sparkles,
          label: '解灰换源',
          tint: const Color(0xFF34C759),
          onTap: () {
            Navigator.of(context).maybePop();
            showUnblockSourceSheet(context, song);
          },
        ),
      if (hasDownloader)
        _QuickSquircleTile(
          icon: CupertinoIcons.arrow_down_to_line,
          label: '下载',
          tint: const Color(0xFF0EA5E9),
          onTap: () {
            Navigator.of(context).maybePop();
            unawaited(app.pluginHub.enqueueMediaDownload([song]));
          },
        ),
    ];

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.90,
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          18,
          6,
          18,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppleSheetGrabber(),
            const SizedBox(height: 10),

            // 1. Refined Track Hero Header (matching MELUNE v2.9.1 SongActionSheet.vue)
            Row(
              children: [
                MeluneArtwork(url: song.hdCoverUrl, size: 56, radius: 13),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                          if (song.hashFlac != null && song.hashFlac!.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: ApplePalette.subtleFill(context),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '无损',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${song.artist}${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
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
                const SizedBox(width: 8),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.xmark,
                  size: 32,
                  iconSize: 14,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // 2. Concise Track Telemetry & Spec Pills Strip
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _TelemetryPill(
                  label: song.bestQualityBadge,
                  accent: true,
                ),
                if (durLabel.isNotEmpty) _TelemetryPill(label: durLabel),
                if (isCur && app.audioSpec.displayLabel.isNotEmpty)
                  _TelemetryPill(label: app.audioSpec.displayLabel),
                if (isCur && app.activeStreamSourceLabel.isNotEmpty)
                  _TelemetryPill(label: app.activeStreamSourceLabel),
              ],
            ),
            const SizedBox(height: 14),

            // 3. Colorful Apple Squircle Quick Action Grid
            Row(
              children: [
                for (var i = 0; i < quickTiles.length; i++) ...[
                  Expanded(child: quickTiles[i]),
                  if (i != quickTiles.length - 1) const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 14),

            // 4. Primary Navigation, Discovery & Audio Tools Card (Colorful Apple Squircle Icons)
            Container(
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                children: [
                  if (canPushNext) ...[
                    _ActionRow(
                      icon: CupertinoIcons.paperplane_fill,
                      badgeColor: const Color(0xFF007AFF),
                      label: '推给「${connect.remoteDeviceName}」下一首播放',
                      onTap: () async {
                        Navigator.of(context).maybePop();
                        final r = await connect.pushTrackNextToRemote(song);
                        app.showToast(r.message);
                      },
                    ),
                    const AppleHairline(indent: 52),
                  ],
                  _ActionRow(
                    icon: CupertinoIcons.music_note_list,
                    badgeColor: const Color(0xFFFF2D55),
                    label: '加入歌单',
                    onTap: () {
                      Navigator.of(context).maybePop();
                      showAddToPlaylistSheet(context, song);
                    },
                  ),
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.arrow_down_circle_fill,
                    badgeColor: const Color(0xFF34C759),
                    label: '下载到本机 · Music/MELUNE',
                    onTap: () {
                      Navigator.of(context).maybePop();
                      app.downloadSongToDevice(song);
                    },
                  ),
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.bubble_left_bubble_right_fill,
                    badgeColor: const Color(0xFF0EA5E9),
                    label: '查看歌曲热评与楼层回复',
                    onTap: () {
                      Navigator.of(context).maybePop();
                      showCommentsSheet(context, song);
                    },
                  ),
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.person_fill,
                    badgeColor: const Color(0xFFAF52DE),
                    label: '查看歌手 · ${song.artist}',
                    onTap: () {
                      final nav = Navigator.of(context);
                      nav.maybePop();
                      openArtistFromSong(nav.context, song);
                    },
                  ),
                  if ((song.albumId ?? '').isNotEmpty) ...[
                    const AppleHairline(indent: 52),
                    _ActionRow(
                      icon: CupertinoIcons.music_albums_fill,
                      badgeColor: const Color(0xFFFF9500),
                      label: '查看专辑${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
                      onTap: () {
                        Navigator.of(context).maybePop();
                        Navigator.of(context).push(
                          appleSlideRoute(
                            AlbumDetailPage(
                              album: AlbumSummary(
                                albumId: song.albumId!,
                                name: song.album.isNotEmpty ? song.album : song.title,
                                artist: song.artist,
                                coverUrl: song.coverUrl,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.slider_horizontal_3,
                    badgeColor: const Color(0xFF007AFF),
                    label: '音效与音质 · 空间音频与 EQ',
                    trailing: app.audioSpec.displayLabel.isNotEmpty
                        ? app.audioSpec.displayLabel
                        : app.activeQuality.label,
                    onTap: () {
                      Navigator.of(context).maybePop();
                      showAudioEffectSheet(context);
                    },
                  ),
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.tv,
                    badgeColor: const Color(0xFF5856D6),
                    label: 'DLNA 局域网无线投屏',
                    onTap: () {
                      Navigator.of(context).maybePop();
                      showDlnaCastSheet(context);
                    },
                  ),
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.textformat,
                    badgeColor: const Color(0xFF5856D6),
                    label: '歌词工坊与排版样式',
                    onTap: () {
                      Navigator.of(context).maybePop();
                      showLyricWorkshopSheet(context);
                    },
                  ),
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.photo,
                    badgeColor: const Color(0xFF34C759),
                    label: '保存高清专辑封面至相册',
                    onTap: () async {
                      Navigator.of(context).maybePop();
                      final res = await MeluneNativeSystem.instance.saveImageToGallery(
                        url: song.hdCoverUrl,
                        title: '${song.artist}_${song.title}',
                      );
                      app.showToast(res.message);
                    },
                  ),
                  const AppleHairline(indent: 52),
                  _ActionRow(
                    icon: CupertinoIcons.doc_on_clipboard_fill,
                    badgeColor: const Color(0xFF64748B),
                    label: '复制歌名与歌手',
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: '${song.title} - ${song.artist}'));
                      Navigator.of(context).maybePop();
                      app.showToast('已复制「${song.title} - ${song.artist}」');
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // 5. Speed, Sleep Timer, Lyric Offset & Keep Screen On Card
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SectionSubTitle(
                    icon: CupertinoIcons.speedometer,
                    badgeColor: const Color(0xFF007AFF),
                    title: '播放倍速',
                    trailing: '${app.playbackSpeed}×',
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<double>(
                    value: app.playbackSpeed,
                    onChanged: app.setPlaybackSpeed,
                    segments: const [
                      (0.75, '0.75×'),
                      (1.0, '1.0×'),
                      (1.25, '1.25×'),
                      (1.5, '1.5×'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _SectionSubTitle(
                    icon: CupertinoIcons.moon_fill,
                    badgeColor: const Color(0xFF5856D6),
                    title: '睡眠定时关闭',
                    trailing: app.sleepTimerMode == 'off'
                        ? '已关闭'
                        : (app.sleepTimerMode == 'track'
                            ? '播完本首'
                            : '${app.sleepTimerMode} 分钟'),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final opt in const [
                        ('off', '关闭'),
                        ('15', '15 分钟'),
                        ('30', '30 分钟'),
                        ('60', '60 分钟'),
                        ('track', '播完本首'),
                      ])
                        AppleGlassPillButton(
                          label: opt.$2,
                          height: 32,
                          horizontalPadding: 12,
                          fontSize: 12,
                          accentFill: app.sleepTimerMode == opt.$1,
                          onTap: () => app.setSleepTimer(opt.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _SectionSubTitle(
                    icon: CupertinoIcons.clock_fill,
                    badgeColor: const Color(0xFFFF9500),
                    title: '歌词时间轴微调',
                    trailing: offsetLabel,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: AppleGlassPillButton(
                          label: '-0.5s 延后',
                          height: 34,
                          fontSize: 12.5,
                          onTap: () => app.adjustLyricOffset(-500),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        label: '重置',
                        height: 34,
                        horizontalPadding: 14,
                        fontSize: 12.5,
                        onTap: () => app.adjustLyricOffset(0),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppleGlassPillButton(
                          label: '+0.5s 提前',
                          height: 34,
                          fontSize: 12.5,
                          onTap: () => app.adjustLyricOffset(500),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _SectionSubTitle(
                    icon: CupertinoIcons.sun_max_fill,
                    badgeColor: const Color(0xFF34C759),
                    title: '播放页屏幕常亮',
                    trailing: app.keepScreenOnMode.label,
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<KeepScreenOnMode>(
                    value: app.keepScreenOnMode,
                    onChanged: app.setKeepScreenOnMode,
                    segments: const [
                      (KeepScreenOnMode.off, '关闭'),
                      (KeepScreenOnMode.lyrics, '仅歌词页'),
                      (KeepScreenOnMode.both, '播放页全程'),
                    ],
                  ),
                ],
              ),
            ),

            // 6. Separate Danger Group (Block Song / Artist / Remove from Playlist)
            if ((!song.isLocal && app.isLoggedIn) || onRemoveFromPlaylist != null) ...[
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Column(
                  children: [
                    if (!song.isLocal && app.isLoggedIn) ...[
                      _ActionRow(
                        icon: CupertinoIcons.slash_circle_fill,
                        badgeColor: const Color(0xFFFF3B30),
                        label: '屏蔽此歌曲（加入官方黑名单）',
                        danger: true,
                        onTap: () {
                          Navigator.of(context).maybePop();
                          app.blockSong(song);
                        },
                      ),
                      const AppleHairline(indent: 52),
                      _ActionRow(
                        icon: CupertinoIcons.person_crop_circle_badge_xmark,
                        badgeColor: const Color(0xFFFF3B30),
                        label: '屏蔽歌手「${song.artist.split(RegExp(r'\s*[/、,&]\s*')).first}」',
                        danger: true,
                        onTap: () {
                          Navigator.of(context).maybePop();
                          app.blockArtist(song.artist);
                        },
                      ),
                    ],
                    if (onRemoveFromPlaylist != null) ...[
                      if (!song.isLocal && app.isLoggedIn) const AppleHairline(indent: 52),
                      _ActionRow(
                        icon: CupertinoIcons.trash_fill,
                        badgeColor: const Color(0xFFFF3B30),
                        label: removeLabel ?? '从当前歌单移出',
                        danger: true,
                        onTap: () {
                          Navigator.of(context).maybePop();
                          onRemoveFromPlaylist!();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TelemetryPill extends StatelessWidget {
  const _TelemetryPill({required this.label, this.accent = false});
  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: accent
            ? ApplePalette.accent(context).withValues(alpha: 0.14)
            : ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: accent ? FontWeight.w700 : FontWeight.w600,
          color: accent
              ? ApplePalette.accent(context)
              : ApplePalette.secondaryLabel(context),
        ),
      ),
    );
  }
}

class _QuickSquircleTile extends StatelessWidget {
  const _QuickSquircleTile({
    required this.icon,
    required this.label,
    required this.tint,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final Color tint;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.93,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: ApplePalette.groupedCard(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: ApplePalette.cardBorder(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppleSquircleBadge(
              icon: icon,
              color: tint,
              size: 36,
              iconSize: 18,
              radius: 11,
              filled: filled,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: ApplePalette.label(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.badgeColor,
    required this.label,
    required this.onTap,
    this.trailing = '',
    this.danger = false,
  });

  final IconData icon;
  final Color badgeColor;
  final String label;
  final VoidCallback onTap;
  final String trailing;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.985,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11.5),
        child: Row(
          children: [
            AppleSquircleBadge(
              icon: icon,
              color: badgeColor,
              size: 28,
              iconSize: 14.5,
              radius: 8,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: danger ? const Color(0xFFFF3B30) : ApplePalette.label(context),
                ),
              ),
            ),
            if (trailing.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(
                trailing,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
            ],
            const SizedBox(width: 6),
            Icon(
              CupertinoIcons.chevron_right,
              size: 14,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionSubTitle extends StatelessWidget {
  const _SectionSubTitle({
    required this.icon,
    required this.badgeColor,
    required this.title,
    required this.trailing,
  });

  final IconData icon;
  final Color badgeColor;
  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        AppleSquircleBadge(
          icon: icon,
          color: badgeColor,
          size: 24,
          iconSize: 13,
          radius: 7,
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: ApplePalette.label(context),
          ),
        ),
        const Spacer(),
        Text(
          trailing,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: ApplePalette.accent(context),
          ),
        ),
      ],
    );
  }
}
