import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 1:1 Flutter native port of original MELUNE PC `DesktopPlayerDock.vue`:
/// - Centered 70px GLSL `LiquidGlass` floating dock inside the center canvas (maxWidth: 840)
/// - Soft bottom feathered veil preventing track text bleed-through
/// - Left: 48×48 hover-to-expand cover + title + 5-bar playing spectrum + artist + quality pill popover + heart
/// - Center: PlayMode + Prev + Play/Pause orb + Next + EQ FX popover (with quick restore-original pill) + 60fps chorus scrubber with hover timestamp bubble
/// - Right: `CC` Win32 floating desktop lyrics toggle + 3 Right-Inspector shortcuts (`歌词 / 待播 / 评论`) + Connect green dot + wheel-enabled Volume slider!
class PcPlayerDock extends StatefulWidget {
  const PcPlayerDock({super.key, required this.pc});

  final PcWorkspaceState pc;

  @override
  State<PcPlayerDock> createState() => _PcPlayerDockState();
}

class _PcPlayerDockState extends State<PcPlayerDock> {
  bool _coverHovered = false;
  bool _scrubbing = false;
  double _scrubRatio = 0;
  double? _hoverScrubRatio;
  double _preMuteVolume = 0.85;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final connect = MeluneConnectService.instance;
    final bridge = DesktopWindowBridge.instance;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;
    final isFav = app.isFavorite(song);
    final connectOnline = connect.hostRunning || connect.remoteOnline;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          // Soft feathered veil under dock so scrolling track rows never look messy behind glass
          IgnorePointer(
            child: Container(
              height: 98,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.55, 1.0],
                  colors: [
                    (dark ? const Color(0xFF101218) : const Color(0xFFFFFFFF))
                        .withValues(alpha: 0.0),
                    (dark ? const Color(0xFF101218) : const Color(0xFFFFFFFF))
                        .withValues(alpha: 0.72),
                    (dark ? const Color(0xFF101218) : const Color(0xFFFFFFFF))
                        .withValues(alpha: 0.94),
                  ],
                ),
              ),
            ),
          ),

          // Centered 70px Liquid Glass Floating Dock
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: LiquidGlass(
                key: const ValueKey('pc_player_dock'),
                style: AppleGlass.dockOf(context),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  height: 70,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: dark
                        ? const Color(0xB8141720)
                        : const Color(0xD8FFFFFF),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: dark
                          ? const Color(0x28FFFFFF)
                          : const Color(0x1E0B0D14),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      // LEFT (28%): Artwork + Meta + Quality Pill + Heart
                      Expanded(
                        flex: 28,
                        child: Row(
                          children: [
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              onEnter: (_) => setState(() => _coverHovered = true),
                              onExit: (_) => setState(() => _coverHovered = false),
                              child: GestureDetector(
                                onTap: () {
                                  if (song != null) widget.pc.setImmersiveOpen(true);
                                },
                                child: Stack(
                                  children: [
                                    MeluneArtwork(
                                      url: app.activeDisplayCoverUrl,
                                      size: 46,
                                      radius: 10,
                                    ),
                                    if (_coverHovered && song != null)
                                      Container(
                                        width: 46,
                                        height: 46,
                                        decoration: BoxDecoration(
                                          color: const Color(0x88000000),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        alignment: Alignment.center,
                                        child: const Icon(
                                          CupertinoIcons.arrow_up_left_arrow_down_right,
                                          size: 16,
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
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (app.isPlaying) ...[
                                        AppleEqualizerWave(playing: true, size: 11),
                                        const SizedBox(width: 5),
                                      ],
                                      Flexible(
                                        child: Text(
                                          song?.title ?? '弥音 · 等待播放',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: ApplePalette.label(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Flexible(
                                        child: GestureDetector(
                                          onTap: () {
                                            if (song != null) {
                                              widget.pc.openArtist(
                                                ArtistSummary(
                                                  authorId: song.authorId ?? '',
                                                  name: song.artist,
                                                  avatarUrl: song.coverUrl,
                                                ),
                                              );
                                            }
                                          },
                                          child: Text(
                                            song?.artist ?? '双击歌单中任意曲目播放',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: ApplePalette.secondaryLabel(context),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (song != null) ...[
                                        const SizedBox(width: 6),
                                        MouseRegion(
                                          cursor: SystemMouseCursors.click,
                                          child: GestureDetector(
                                            onTap: () => widget.pc
                                                .togglePopover(PcPopoverKind.quality),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 5.5,
                                                vertical: 1.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: accent.withValues(alpha: 0.16),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                app.activeQuality.label,
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: accent,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (song != null)
                              _DockIconBtn(
                                icon: isFav
                                    ? CupertinoIcons.heart_fill
                                    : CupertinoIcons.heart,
                                color: isFav
                                    ? const Color(0xFFFF375F)
                                    : ApplePalette.secondaryLabel(context),
                                onTap: () => app.toggleFavorite(song),
                              ),
                          ],
                        ),
                      ),

                      // CENTER (38%): Transport + 60fps Chorus Scrubber
                      Expanded(
                        flex: 38,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _DockIconBtn(
                                    icon: app.playMode == PlayMode.shuffle
                                        ? CupertinoIcons.shuffle
                                        : (app.playMode == PlayMode.repeatOne
                                            ? CupertinoIcons.repeat_1
                                            : CupertinoIcons.repeat),
                                    active: app.playMode != PlayMode.sequence,
                                    size: 14.5,
                                    onTap: app.cyclePlayMode,
                                  ),
                                  const SizedBox(width: 8),
                                  _DockIconBtn(
                                    icon: CupertinoIcons.backward_fill,
                                    size: 17,
                                    onTap: app.previousTrack,
                                  ),
                                  const SizedBox(width: 10),
                                  MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: app.togglePlay,
                                      child: Container(
                                        width: 34,
                                        height: 34,
                                        decoration: BoxDecoration(
                                          color: accent,
                                          shape: BoxShape.circle,
                                        ),
                                        alignment: Alignment.center,
                                        child: Icon(
                                          app.isPlaying
                                              ? CupertinoIcons.pause_fill
                                              : CupertinoIcons.play_fill,
                                          size: 16,
                                          color: ApplePalette.accentForeground(accent),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  _DockIconBtn(
                                    icon: CupertinoIcons.forward_fill,
                                    size: 17,
                                    onTap: app.nextTrack,
                                  ),
                                  const SizedBox(width: 8),
                                  _DockIconBtn(
                                    icon: CupertinoIcons.slider_horizontal_3,
                                    active: widget.pc.activePopover == PcPopoverKind.audioFx ||
                                        app.activeSongEffectId != 'off',
                                    size: 14.5,
                                    onTap: () =>
                                        widget.pc.togglePopover(PcPopoverKind.audioFx),
                                  ),
                                  if (app.activeSongEffectId != 'off') ...[
                                    const SizedBox(width: 4),
                                    MouseRegion(
                                      cursor: SystemMouseCursors.click,
                                      child: GestureDetector(
                                        onTap: () => unawaited(app.applySongEffect('off')),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: accent.withValues(alpha: 0.18),
                                            borderRadius: BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            '原声',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: accent,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 5),
                              ValueListenableBuilder<int>(
                                valueListenable: app.positionMsNotifier,
                                builder: (context, posMs, _) {
                                  final curMs = _scrubbing
                                      ? (durMs * _scrubRatio).round()
                                      : posMs;
                                  final ratio = durMs > 0
                                      ? (curMs / durMs).clamp(0.0, 1.0)
                                      : 0.0;
                                  final climax = app.currentClimax;
                                  final hasClimax = climax != null && durMs > 0;
                                  final displayLeft = _hoverScrubRatio != null && durMs > 0
                                      ? formatClockMs((durMs * _hoverScrubRatio!).round())
                                      : formatClockMs(curMs);
                                  return Row(
                                    children: [
                                      SizedBox(
                                        width: 34,
                                        child: Text(
                                          displayLeft,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontFeatures: const [FontFeature.tabularFigures()],
                                            color: _hoverScrubRatio != null
                                                ? accent
                                                : ApplePalette.tertiaryLabel(context),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: LayoutBuilder(
                                          builder: (ctx, box) => MouseRegion(
                                            cursor: SystemMouseCursors.click,
                                            onHover: (e) {
                                              if (box.maxWidth > 0) {
                                                setState(() {
                                                  _hoverScrubRatio =
                                                      (e.localPosition.dx / box.maxWidth)
                                                          .clamp(0.0, 1.0);
                                                });
                                              }
                                            },
                                            onExit: (_) => setState(() => _hoverScrubRatio = null),
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTapDown: (d) {
                                                if (durMs > 0 && box.maxWidth > 0) {
                                                  final r = (d.localPosition.dx / box.maxWidth)
                                                      .clamp(0.0, 1.0);
                                                  app.seekTo((durMs * r).round());
                                                }
                                              },
                                              onHorizontalDragStart: (d) {
                                                if (box.maxWidth > 0) {
                                                  setState(() {
                                                    _scrubbing = true;
                                                    _scrubRatio =
                                                        (d.localPosition.dx / box.maxWidth)
                                                            .clamp(0.0, 1.0);
                                                  });
                                                }
                                              },
                                              onHorizontalDragUpdate: (d) {
                                                if (box.maxWidth > 0) {
                                                  setState(() {
                                                    _scrubRatio =
                                                        (d.localPosition.dx / box.maxWidth)
                                                            .clamp(0.0, 1.0);
                                                  });
                                                }
                                              },
                                              onHorizontalDragEnd: (_) {
                                                if (durMs > 0) {
                                                  app.seekTo((durMs * _scrubRatio).round());
                                                }
                                                setState(() => _scrubbing = false);
                                              },
                                              child: SizedBox(
                                                height: 16,
                                                child: Center(
                                                  child: Stack(
                                                    alignment: Alignment.centerLeft,
                                                    children: [
                                                      Container(
                                                        height: 3.5,
                                                        decoration: BoxDecoration(
                                                          color: ApplePalette.subtleFill(context),
                                                          borderRadius: BorderRadius.circular(99),
                                                        ),
                                                      ),
                                                      if (hasClimax)
                                                        Positioned(
                                                          left: (climax.startMs / durMs)
                                                                  .clamp(0.0, 1.0) *
                                                              box.maxWidth,
                                                          width: ((climax.endMs - climax.startMs) /
                                                                      durMs)
                                                                  .clamp(0.02, 1.0) *
                                                              box.maxWidth,
                                                          child: Container(
                                                            height: 3.5,
                                                            decoration: BoxDecoration(
                                                              color: accent.withValues(alpha: 0.35),
                                                              borderRadius:
                                                                  BorderRadius.circular(99),
                                                            ),
                                                          ),
                                                        ),
                                                      FractionallySizedBox(
                                                        widthFactor: ratio,
                                                        child: Container(
                                                          height: 3.5,
                                                          decoration: BoxDecoration(
                                                            color: accent,
                                                            borderRadius:
                                                                BorderRadius.circular(99),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 34,
                                        child: Text(
                                          formatClockMs(durMs),
                                          textAlign: TextAlign.right,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontFeatures: const [FontFeature.tabularFigures()],
                                            color: ApplePalette.tertiaryLabel(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),

                      // RIGHT (34%): CC Floating Lyrics + 3 Inspector Shortcuts + Connect + Volume
                      Expanded(
                        flex: 34,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            ValueListenableBuilder<bool>(
                              valueListenable: bridge.desktopLyricsVisible,
                              builder: (_, vis, _) => _DockTextPill(
                                label: '词',
                                active: vis,
                                onTap: () {
                                  final next = !vis;
                                  unawaited(
                                    bridge.setDesktopLyrics(
                                      visible: next,
                                      line: app.liveLyricNotifier.value.isNotEmpty
                                          ? app.liveLyricNotifier.value
                                          : (song?.title ?? '弥音 · MELUNE'),
                                      subLine: song?.artist ?? '',
                                    ),
                                  );
                                  app.showToast(next ? '已开启桌面悬浮歌词' : '已关闭桌面悬浮歌词');
                                },
                              ),
                            ),
                            const SizedBox(width: 4),
                            _DockIconBtn(
                              icon: CupertinoIcons.quote_bubble,
                              active: widget.pc.inspectorOpen &&
                                  widget.pc.inspectorTab == PcInspectorTab.lyrics,
                              size: 14.5,
                              onTap: () => widget.pc.toggleInspectorTab(PcInspectorTab.lyrics),
                            ),
                            _DockIconBtn(
                              icon: CupertinoIcons.list_bullet,
                              active: widget.pc.inspectorOpen &&
                                  widget.pc.inspectorTab == PcInspectorTab.queue,
                              size: 14.5,
                              onTap: () => widget.pc.toggleInspectorTab(PcInspectorTab.queue),
                            ),
                            _DockIconBtn(
                              icon: CupertinoIcons.bubble_left,
                              active: widget.pc.inspectorOpen &&
                                  widget.pc.inspectorTab == PcInspectorTab.comments,
                              size: 14.5,
                              onTap: () => widget.pc.toggleInspectorTab(PcInspectorTab.comments),
                            ),
                            _DockIconBtn(
                              icon: CupertinoIcons.link,
                              active: widget.pc.activePopover == PcPopoverKind.connect,
                              dotColor: connectOnline ? const Color(0xFF30D158) : null,
                              size: 14.5,
                              onTap: () => widget.pc.togglePopover(PcPopoverKind.connect),
                            ),
                            const SizedBox(width: 4),
                            // Mouse-wheel enabled Volume control
                            Listener(
                              onPointerSignal: (ev) {
                                if (ev is PointerScrollEvent) {
                                  final delta = ev.scrollDelta.dy > 0 ? -0.05 : 0.05;
                                  app.setDesktopVolume(
                                    (app.desktopVolume + delta).clamp(0.0, 1.0),
                                  );
                                }
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _DockIconBtn(
                                    icon: app.desktopVolume <= 0.01
                                        ? CupertinoIcons.volume_off
                                        : (app.desktopVolume < 0.5
                                            ? CupertinoIcons.volume_down
                                            : CupertinoIcons.volume_up),
                                    size: 14.5,
                                    onTap: () {
                                      if (app.desktopVolume > 0.01) {
                                        _preMuteVolume = app.desktopVolume;
                                        app.setDesktopVolume(0);
                                      } else {
                                        app.setDesktopVolume(
                                          _preMuteVolume > 0.05 ? _preMuteVolume : 0.8,
                                        );
                                      }
                                    },
                                  ),
                                  SizedBox(
                                    width: 54,
                                    height: 22,
                                    child: LayoutBuilder(
                                      builder: (ctx, box) => MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTapDown: (d) {
                                            if (box.maxWidth > 0) {
                                              app.setDesktopVolume(
                                                (d.localPosition.dx / box.maxWidth)
                                                    .clamp(0.0, 1.0),
                                              );
                                            }
                                          },
                                          onHorizontalDragUpdate: (d) {
                                            if (box.maxWidth > 0) {
                                              app.setDesktopVolume(
                                                (d.localPosition.dx / box.maxWidth)
                                                    .clamp(0.0, 1.0),
                                              );
                                            }
                                          },
                                          child: Center(
                                            child: Stack(
                                              alignment: Alignment.centerLeft,
                                              children: [
                                                Container(
                                                  height: 3.5,
                                                  decoration: BoxDecoration(
                                                    color: ApplePalette.subtleFill(context),
                                                    borderRadius: BorderRadius.circular(99),
                                                  ),
                                                ),
                                                FractionallySizedBox(
                                                  widthFactor:
                                                      app.desktopVolume.clamp(0.0, 1.0),
                                                  child: Container(
                                                    height: 3.5,
                                                    decoration: BoxDecoration(
                                                      color: accent,
                                                      borderRadius: BorderRadius.circular(99),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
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
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DockIconBtn extends StatelessWidget {
  const _DockIconBtn({
    required this.icon,
    required this.onTap,
    this.active = false,
    this.color,
    this.dotColor,
    this.size = 15,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final Color? color;
  final Color? dotColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fg = color ??
        (active ? ApplePalette.accent(context) : ApplePalette.secondaryLabel(context));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 6),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(icon, size: size, color: fg),
              if (dotColor != null)
                Positioned(
                  right: -2,
                  top: -2,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockTextPill extends StatelessWidget {
  const _DockTextPill({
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
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
          decoration: BoxDecoration(
            color: active ? accent.withValues(alpha: 0.2) : ApplePalette.subtleFill(context),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: active ? accent.withValues(alpha: 0.55) : const Color(0x00000000),
              width: 0.7,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: active ? accent : ApplePalette.secondaryLabel(context),
            ),
          ),
        ),
      ),
    );
  }
}
