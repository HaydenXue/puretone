import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Flagship Translucent 76px GLSL LiquidGlass Floating PC Dock (`PcPlayerDock`):
/// - Generous spacious geometry (`height: 76`, `maxWidth: 920`, `borderRadius: 24`)
/// - True water-droplet GLSL `LiquidGlass` refraction with translucent tint (NO heavy opaque dead-fill!)
///   plus top specular glass sheen rim and subtle active-album Prism aura glow
/// - Left: 50×50 luminous hover-to-expand cover + title + equalizer + artist + quality badge + heart
/// - Center: PlayMode + Prev + 38×38 accent Play/Pause orb + Next + AudioFX popover + 60fps chorus scrubber with hover time
/// - Right: `词` Win32 desktop lyrics + 3 Inspector shortcuts + Connect green dot + spacious wheel Volume slider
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
    final ambientOn =
        app.desktopAmbientTint && app.colorStyle != ColorStyle.monochrome;
    final canvasBase =
        dark ? const Color(0xFF0F121B) : const Color(0xFFFFFFFF);

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          // Ultra-light bottom feather so colorful content refracts visibly through LiquidGlass!
          IgnorePointer(
            child: Container(
              height: 98,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.58, 1.0],
                  colors: [
                    canvasBase.withValues(alpha: 0.0),
                    canvasBase.withValues(alpha: dark ? 0.12 : 0.14),
                    canvasBase.withValues(alpha: dark ? 0.24 : 0.28),
                  ],
                ),
              ),
            ),
          ),

          // Centered Spacious 76px FlClash Zero-Lag Optical Glass Floating Dock (0.0ms blur overhead!)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1020),
              child: PcGlassSurface(
                key: const ValueKey('pc_player_dock'),
                borderRadius: 24,
                blurSigma: 0,
                backgroundColor: app.glassPreset == GlassPreset.off
                    ? (dark ? const Color(0xFA151822) : const Color(0xFCFFFFFF))
                    : (dark ? const Color(0xE8131724) : const Color(0xEEFFFFFF)),
                borderColor: app.glassPreset == GlassPreset.off
                    ? (dark ? const Color(0x30FFFFFF) : const Color(0x220B0D14))
                    : (dark ? const Color(0x36FFFFFF) : const Color(0xAAFFFFFF)),
                shadows: [
                  BoxShadow(
                    color: (ambientOn ? accent : const Color(0xFF000000))
                        .withValues(alpha: dark ? 0.22 : 0.10),
                    blurRadius: 26,
                    spreadRadius: -4,
                    offset: const Offset(0, 10),
                  ),
                  BoxShadow(
                    color: const Color(0xFF000000)
                        .withValues(alpha: dark ? 0.44 : 0.11),
                    blurRadius: 22,
                    offset: const Offset(0, 9),
                  ),
                ],
                child: SizedBox(
                  height: 76,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Subtle active-album Prism tint breath inside the glass capsule
                      Positioned.fill(
                        child: PcPrismWashLayer(
                          surface: PcPrismWashSurface.dock,
                          colors: app.fluidColors,
                          style: app.colorStyle,
                          enabled: ambientOn,
                        ),
                      ),
                      // Delicate live audio rhythm aura along the bottom edge while playing
                      if (app.isPlaying)
                        Positioned(
                          left: 36,
                          right: 36,
                          bottom: 0,
                          height: 1.8,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    const Color(0x00000000),
                                    accent.withValues(alpha: dark ? 0.72 : 0.52),
                                    const Color(0x00000000),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Dock Interactive Content (fully responsive across wide & narrow windows!)
                      LayoutBuilder(
                        builder: (context, dockBox) {
                          final compactDock = dockBox.maxWidth < 680;
                          final ultraCompact = dockBox.maxWidth < 500;
                          final coverSize = compactDock ? 42.0 : 50.0;
                          return Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: compactDock ? 12 : 18,
                        ),
                        child: Row(
                          children: [
                                // LEFT: Luminous Cover + Track Identity + Quality Pill + Heart
                                Expanded(
                                  flex: compactDock ? 27 : 29,
                                  child: Row(
                                    children: [
                                      MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        onEnter: (_) =>
                                            setState(() => _coverHovered = true),
                                        onExit: (_) => setState(
                                          () => _coverHovered = false,
                                        ),
                                        child: GestureDetector(
                                          key: const ValueKey('pc_dock_expand_cover'),
                                          onTap: () {
                                            if (song != null) {
                                              widget.pc.setImmersiveOpen(true);
                                            }
                                          },
                                          child: AnimatedScale(
                                            scale: _coverHovered && song != null ? 1.045 : 1.0,
                                            duration: const Duration(milliseconds: 160),
                                            curve: Curves.easeOutCubic,
                                            child: Container(
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: accent.withValues(
                                                      alpha: dark
                                                          ? (_coverHovered ? 0.42 : 0.28)
                                                          : (_coverHovered ? 0.24 : 0.14),
                                                    ),
                                                    blurRadius: _coverHovered ? 18 : 13,
                                                    offset: const Offset(0, 4),
                                                  ),
                                                ],
                                              ),
                                              child: Stack(
                                                alignment: Alignment.center,
                                                children: [
                                                  AnimatedSwitcher(
                                                    duration:
                                                        PcPrismMotion.route,
                                                    switchInCurve:
                                                        PcPrismMotion.easeApple,
                                                    child: KeyedSubtree(
                                                      key: ValueKey(
                                                        app.activeDisplayCoverUrl,
                                                      ),
                                                      child: MeluneArtwork(
                                                        url: app
                                                            .activeDisplayCoverUrl,
                                                        size: coverSize,
                                                        radius: compactDock ? 10 : 12,
                                                      ),
                                                    ),
                                                  ),
                                                  AnimatedOpacity(
                                                    opacity: (_coverHovered && song != null)
                                                        ? 1.0
                                                        : 0.0,
                                                    duration: const Duration(milliseconds: 140),
                                                    child: Container(
                                                      width: 50,
                                                      height: 50,
                                                      decoration: BoxDecoration(
                                                        gradient: const LinearGradient(
                                                          begin: Alignment.topCenter,
                                                          end: Alignment.bottomCenter,
                                                          colors: [
                                                            Color(0x500C0F18),
                                                            Color(0x880C0F18),
                                                          ],
                                                        ),
                                                        borderRadius:
                                                            BorderRadius.circular(12),
                                                        border: Border.all(
                                                          color: const Color(0x55FFFFFF),
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      alignment: Alignment.center,
                                                      child: Container(
                                                        width: 26,
                                                        height: 26,
                                                        decoration: BoxDecoration(
                                                          color: const Color(0x38FFFFFF),
                                                          borderRadius:
                                                              BorderRadius.circular(8),
                                                        ),
                                                        alignment: Alignment.center,
                                                        child: const Icon(
                                                          CupertinoIcons.chevron_up,
                                                          size: 15,
                                                          color: Color(0xFFFFFFFF),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                if (app.isPlaying) ...[
                                                  AppleEqualizerWave(
                                                    playing: true,
                                                    size: 11.5,
                                                  ),
                                                  const SizedBox(width: 6),
                                                ],
                                                Flexible(
                                                  child: AnimatedSwitcher(
                                                    duration:
                                                        PcPrismMotion.route,
                                                    switchInCurve:
                                                        PcPrismMotion.easeApple,
                                                    transitionBuilder:
                                                        (child, anim) =>
                                                            FadeTransition(
                                                      opacity: anim,
                                                      child: SlideTransition(
                                                        position: Tween<Offset>(
                                                          begin: const Offset(
                                                            0,
                                                            0.18,
                                                          ),
                                                          end: Offset.zero,
                                                        ).animate(anim),
                                                        child: child,
                                                      ),
                                                    ),
                                                    child: Align(
                                                      key: ValueKey(
                                                        song?.id ?? '_empty',
                                                      ),
                                                      alignment:
                                                          Alignment.centerLeft,
                                                      child: Text(
                                                        song?.title ??
                                                            context.tr(
                                                              'common.waitingPlay',
                                                              '弥音 · 等待播放',
                                                            ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: -0.15,
                                                          color: ApplePalette
                                                              .label(
                                                            context,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: ValueListenableBuilder<bool>(
                                                    valueListenable: bridge
                                                        .dockLyricsStripEnabled,
                                                    builder: (_, showLrc, _) =>
                                                        ValueListenableBuilder<
                                                            String>(
                                                      valueListenable:
                                                          app.liveLyricNotifier,
                                                      builder: (_, liveLrc, _) {
                                                        final useLyric =
                                                            showLrc &&
                                                                app.isPlaying &&
                                                                liveLrc
                                                                    .isNotEmpty;
                                                        return GestureDetector(
                                                          onTap: () {
                                                            if (useLyric) {
                                                              widget.pc
                                                                  .toggleInspectorTab(
                                                                PcInspectorTab
                                                                    .lyrics,
                                                              );
                                                            } else if (song !=
                                                                null) {
                                                              widget.pc
                                                                  .openArtist(
                                                                ArtistSummary(
                                                                  authorId:
                                                                      song.authorId ??
                                                                          '',
                                                                  name: song
                                                                      .artist,
                                                                  avatarUrl:
                                                                      song.coverUrl,
                                                                ),
                                                              );
                                                            }
                                                          },
                                                          child:
                                                              AnimatedSwitcher(
                                                            duration:
                                                                PcPrismMotion
                                                                    .route,
                                                            child: Align(
                                                              key: ValueKey(
                                                                useLyric
                                                                    ? 'lrc:$liveLrc'
                                                                    : 'art:${song?.artist ?? ''}',
                                                              ),
                                                              alignment:
                                                                  Alignment
                                                                      .centerLeft,
                                                              child: Row(
                                                                mainAxisSize:
                                                                    MainAxisSize
                                                                        .min,
                                                                children: [
                                                                  if (useLyric) ...[
                                                                    Icon(
                                                                      CupertinoIcons
                                                                          .music_note,
                                                                      size:
                                                                          11.5,
                                                                      color:
                                                                          accent,
                                                                    ),
                                                                    const SizedBox(
                                                                      width: 4,
                                                                    ),
                                                                  ],
                                                                  Flexible(
                                                                    child: Text(
                                                                      useLyric
                                                                          ? liveLrc
                                                                          : (song?.artist ??
                                                                              '双击歌单曲目立即播放'),
                                                                      maxLines:
                                                                          1,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style:
                                                                          TextStyle(
                                                                        fontSize:
                                                                            11.5,
                                                                        fontWeight: useLyric
                                                                            ? FontWeight
                                                                                .w600
                                                                            : FontWeight
                                                                                .w400,
                                                                        color: useLyric
                                                                            ? accent
                                                                            : ApplePalette
                                                                                .secondaryLabel(
                                                                                context,
                                                                              ),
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
                                                ),
                                                if (song != null && !compactDock) ...[
                                                  const SizedBox(width: 7),
                                                  MouseRegion(
                                                    cursor:
                                                        SystemMouseCursors.click,
                                                    child: GestureDetector(
                                                      onTap: () => widget.pc
                                                          .togglePopover(
                                                        PcPopoverKind.quality,
                                                      ),
                                                      child: Container(
                                                        padding: const EdgeInsets
                                                            .symmetric(
                                                          horizontal: 6,
                                                          vertical: 1.5,
                                                        ),
                                                        decoration:
                                                            BoxDecoration(
                                                          color:
                                                              accent.withValues(
                                                            alpha: dark
                                                                ? 0.22
                                                                : 0.14,
                                                          ),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(6),
                                                        ),
                                                        child: Text(
                                                          app.activeQuality
                                                              .label,
                                                          style: TextStyle(
                                                            fontSize: 9.5,
                                                            fontWeight:
                                                                FontWeight.w800,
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
                                      if (song != null && !ultraCompact) ...[
                                        const SizedBox(width: 4),
                                        _DockIconBtn(
                                          icon: isFav
                                              ? CupertinoIcons.heart_fill
                                              : CupertinoIcons.heart,
                                          color: isFav
                                              ? const Color(0xFFFF375F)
                                              : ApplePalette.secondaryLabel(
                                                  context,
                                                ),
                                          onTap: () => app.toggleFavorite(song),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),

                                // CENTER: Spacious Transport (scale-down safe!) + 60fps Chorus Scrubber
                                Expanded(
                                  flex: compactDock ? 38 : 36,
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: compactDock ? 6 : 10,
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                            _DockIconBtn(
                                              icon: app.playMode ==
                                                      PlayMode.shuffle
                                                  ? CupertinoIcons.shuffle
                                                  : (app.playMode ==
                                                          PlayMode.repeatOne
                                                      ? CupertinoIcons.repeat_1
                                                      : CupertinoIcons.repeat),
                                              active: app.playMode !=
                                                  PlayMode.sequence,
                                              size: 15,
                                              onTap: app.cyclePlayMode,
                                            ),
                                            const SizedBox(width: 10),
                                            _DockIconBtn(
                                              icon:
                                                  CupertinoIcons.backward_fill,
                                              size: 18,
                                              onTap: app.previousTrack,
                                            ),
                                            const SizedBox(width: 12),
                                            _PcTactileOrbButton(
                                              accent: accent,
                                              playing: app.isPlaying,
                                              onTap: app.togglePlay,
                                            ),
                                            const SizedBox(width: 12),
                                            _DockIconBtn(
                                              icon: CupertinoIcons.forward_fill,
                                              size: 18,
                                              onTap: app.nextTrack,
                                            ),
                                            const SizedBox(width: 10),
                                            ValueListenableBuilder<int>(
                                              valueListenable:
                                                  widget.pc.overlayRevision,
                                              builder: (_, _, _) => _DockIconBtn(
                                                icon: CupertinoIcons
                                                    .slider_horizontal_3,
                                                active: widget.pc.activePopover ==
                                                        PcPopoverKind.audioFx ||
                                                    app.activeSongEffectId !=
                                                        'off',
                                                size: 15,
                                                onTap: () =>
                                                    widget.pc.togglePopover(
                                                  PcPopoverKind.audioFx,
                                                ),
                                              ),
                                            ),
                                            if (app.activeSongEffectId !=
                                                'off') ...[
                                              const SizedBox(width: 5),
                                              MouseRegion(
                                                cursor:
                                                    SystemMouseCursors.click,
                                                child: GestureDetector(
                                                  onTap: () => unawaited(
                                                    app.applySongEffect('off'),
                                                  ),
                                                  child: Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: accent.withValues(
                                                        alpha: 0.20,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        999,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      '原声',
                                                      style: TextStyle(
                                                        fontSize: 9.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: accent,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        ),
                                        const SizedBox(height: 6),
                                        ValueListenableBuilder<int>(
                                          valueListenable:
                                              app.positionMsNotifier,
                                          builder: (context, posMs, _) {
                                            final curMs = _scrubbing
                                                ? (durMs * _scrubRatio).round()
                                                : posMs;
                                            final ratio = durMs > 0
                                                ? (curMs / durMs)
                                                    .clamp(0.0, 1.0)
                                                : 0.0;
                                            final climax = app.currentClimax;
                                            final hasClimax =
                                                climax != null && durMs > 0;
                                            final displayLeft =
                                                _hoverScrubRatio != null &&
                                                        durMs > 0
                                                    ? formatClockMs(
                                                        (durMs *
                                                                _hoverScrubRatio!)
                                                            .round(),
                                                      )
                                                    : formatClockMs(curMs);
                                            return Row(
                                              children: [
                                                if (!ultraCompact)
                                                  SizedBox(
                                                    width: compactDock ? 32 : 36,
                                                    child: Text(
                                                      displayLeft,
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontFeatures: const [
                                                          FontFeature
                                                              .tabularFigures(),
                                                        ],
                                                        color: _hoverScrubRatio !=
                                                                null
                                                            ? accent
                                                            : ApplePalette
                                                                .tertiaryLabel(
                                                                context,
                                                              ),
                                                      ),
                                                    ),
                                                  ),
                                                Expanded(
                                                  child: LayoutBuilder(
                                                    builder: (ctx, box) =>
                                                        MouseRegion(
                                                      cursor: SystemMouseCursors
                                                          .click,
                                                      onHover: (e) {
                                                        if (box.maxWidth > 0) {
                                                          setState(() {
                                                            _hoverScrubRatio = (e
                                                                        .localPosition
                                                                        .dx /
                                                                    box.maxWidth)
                                                                .clamp(
                                                              0.0,
                                                              1.0,
                                                            );
                                                          });
                                                        }
                                                      },
                                                      onExit: (_) => setState(
                                                        () => _hoverScrubRatio =
                                                            null,
                                                      ),
                                                      child: GestureDetector(
                                                        behavior:
                                                            HitTestBehavior
                                                                .opaque,
                                                        onTapDown: (d) {
                                                          if (durMs > 0 &&
                                                              box.maxWidth >
                                                                  0) {
                                                            final r = (d
                                                                        .localPosition
                                                                        .dx /
                                                                    box.maxWidth)
                                                                .clamp(
                                                              0.0,
                                                              1.0,
                                                            );
                                                            app.seekTo(
                                                              (durMs * r)
                                                                  .round(),
                                                            );
                                                          }
                                                        },
                                                        onHorizontalDragStart:
                                                            (d) {
                                                          if (box.maxWidth >
                                                              0) {
                                                            setState(() {
                                                              _scrubbing = true;
                                                              _scrubRatio = (d
                                                                          .localPosition
                                                                          .dx /
                                                                      box.maxWidth)
                                                                  .clamp(
                                                                0.0,
                                                                1.0,
                                                              );
                                                            });
                                                          }
                                                        },
                                                        onHorizontalDragUpdate:
                                                            (d) {
                                                          if (box.maxWidth >
                                                              0) {
                                                            setState(() {
                                                              _scrubRatio = (d
                                                                          .localPosition
                                                                          .dx /
                                                                      box.maxWidth)
                                                                  .clamp(
                                                                0.0,
                                                                1.0,
                                                              );
                                                            });
                                                          }
                                                        },
                                                        onHorizontalDragEnd:
                                                            (_) {
                                                          if (durMs > 0) {
                                                            app.seekTo(
                                                              (durMs *
                                                                      _scrubRatio)
                                                                  .round(),
                                                            );
                                                          }
                                                          setState(
                                                            () => _scrubbing =
                                                                false,
                                                          );
                                                        },
                                                        child: SizedBox(
                                                          key: const ValueKey(
                                                            'pc_dock_scrubber',
                                                          ),
                                                          height: 18,
                                                          child: Builder(
                                                            builder: (_) {
                                                              final reduced =
                                                                  app.glassPreset ==
                                                                      GlassPreset
                                                                          .off;
                                                              final activeHover =
                                                                  _scrubbing ||
                                                                      _hoverScrubRatio !=
                                                                          null;
                                                              final trackH =
                                                                  activeHover
                                                                      ? 6.0
                                                                      : (reduced
                                                                          ? 5.5
                                                                          : 4.5);
                                                              final trackColor =
                                                                  dark
                                                                      ? (reduced
                                                                          ? const Color(
                                                                              0x4AFFFFFF,
                                                                            )
                                                                          : const Color(
                                                                              0x34FFFFFF,
                                                                            ))
                                                                      : (reduced
                                                                          ? const Color(
                                                                              0x3A0B0D14,
                                                                            )
                                                                          : const Color(
                                                                              0x240B0D14,
                                                                            ));
                                                              final thumbX =
                                                                  (ratio *
                                                                          box.maxWidth)
                                                                      .clamp(
                                                                    0.0,
                                                                    box.maxWidth,
                                                                  );
                                                              return Stack(
                                                                clipBehavior:
                                                                    Clip.none,
                                                                alignment:
                                                                    Alignment
                                                                        .centerLeft,
                                                                children: [
                                                                  AnimatedContainer(
                                                                    duration:
                                                                        PcPrismMotion
                                                                            .press,
                                                                    curve:
                                                                        PcPrismMotion
                                                                            .easeApple,
                                                                    height:
                                                                        trackH,
                                                                    decoration:
                                                                        BoxDecoration(
                                                                      color:
                                                                          trackColor,
                                                                      borderRadius:
                                                                          BorderRadius
                                                                              .circular(
                                                                        99,
                                                                      ),
                                                                      border: reduced
                                                                          ? Border.all(
                                                                              color: dark
                                                                                  ? const Color(0x28FFFFFF)
                                                                                  : const Color(0x240B0D14),
                                                                              width: 0.6,
                                                                            )
                                                                          : null,
                                                                    ),
                                                                  ),
                                                                  if (hasClimax)
                                                                    Positioned(
                                                                      left: (climax.startMs /
                                                                                  durMs)
                                                                              .clamp(
                                                                            0.0,
                                                                            1.0,
                                                                          ) *
                                                                          box.maxWidth,
                                                                      width: ((climax.endMs -
                                                                                      climax.startMs) /
                                                                                  durMs)
                                                                              .clamp(
                                                                            0.02,
                                                                            1.0,
                                                                          ) *
                                                                          box.maxWidth,
                                                                      child:
                                                                          Container(
                                                                        height:
                                                                            trackH,
                                                                        decoration:
                                                                            BoxDecoration(
                                                                          color: accent
                                                                              .withValues(
                                                                            alpha:
                                                                                0.42,
                                                                          ),
                                                                          borderRadius:
                                                                              BorderRadius.circular(
                                                                            99,
                                                                          ),
                                                                        ),
                                                                      ),
                                                                    ),
                                                                  FractionallySizedBox(
                                                                    widthFactor:
                                                                        ratio,
                                                                    child:
                                                                        Container(
                                                                      height:
                                                                          trackH,
                                                                      decoration:
                                                                          BoxDecoration(
                                                                        color:
                                                                            accent,
                                                                        borderRadius:
                                                                            BorderRadius
                                                                                .circular(
                                                                          99,
                                                                        ),
                                                                        boxShadow: [
                                                                          BoxShadow(
                                                                            color: accent.withValues(
                                                                              alpha: reduced ? 0.55 : 0.35,
                                                                            ),
                                                                            blurRadius: 6,
                                                                          ),
                                                                        ],
                                                                      ),
                                                                    ),
                                                                  ),
                                                                  if (activeHover ||
                                                                      reduced)
                                                                    Positioned(
                                                                      left: (thumbX -
                                                                              (activeHover
                                                                                  ? 5.5
                                                                                  : 4.5))
                                                                          .clamp(
                                                                        0.0,
                                                                        (box.maxWidth -
                                                                                11)
                                                                            .clamp(
                                                                          0.0,
                                                                          box.maxWidth,
                                                                        ),
                                                                      ),
                                                                      child:
                                                                          Container(
                                                                        width: activeHover
                                                                            ? 11
                                                                            : 9,
                                                                        height: activeHover
                                                                            ? 11
                                                                            : 9,
                                                                        decoration:
                                                                            BoxDecoration(
                                                                          color: dark
                                                                              ? const Color(0xFFFFFFFF)
                                                                              : accent,
                                                                          shape:
                                                                              BoxShape.circle,
                                                                          border: Border.all(
                                                                            color: dark
                                                                                ? accent
                                                                                : const Color(0xFFFFFFFF),
                                                                            width: 1.8,
                                                                          ),
                                                                          boxShadow: [
                                                                            BoxShadow(
                                                                              color: const Color(0xFF000000).withValues(alpha: 0.35),
                                                                              blurRadius: 5,
                                                                            ),
                                                                          ],
                                                                        ),
                                                                      ),
                                                                    ),
                                                                ],
                                                              );
                                                            },
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                if (!ultraCompact)
                                                  SizedBox(
                                                    width: compactDock ? 32 : 36,
                                                    child: Text(
                                                      formatClockMs(durMs),
                                                      textAlign: TextAlign.right,
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontFeatures: const [
                                                          FontFeature
                                                              .tabularFigures(),
                                                        ],
                                                        color: ApplePalette
                                                            .tertiaryLabel(
                                                          context,
                                                        ),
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

                                // RIGHT (35%): Floating Lyrics + Inspector Shortcuts + Connect + Spacious Volume
                                Expanded(
                                  flex: 35,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                      ValueListenableBuilder<int>(
                                        valueListenable:
                                            widget.pc.overlayRevision,
                                        builder: (_, _, _) =>
                                            ValueListenableBuilder<bool>(
                                          valueListenable:
                                              bridge.taskbarLyricsVisible,
                                          builder: (_, tbVis, _) =>
                                              ValueListenableBuilder<bool>(
                                            valueListenable:
                                                bridge.desktopLyricsVisible,
                                            builder: (_, deskVis, _) =>
                                                _DockTextPill(
                                              key: const ValueKey(
                                                'pc_dock_lyrics_pill',
                                              ),
                                              label: '词',
                                              active: tbVis ||
                                                  deskVis ||
                                                  widget.pc.activePopover ==
                                                      PcPopoverKind.lyricsQuick,
                                              onTap: () =>
                                                  widget.pc.togglePopover(
                                                PcPopoverKind.lyricsQuick,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      _DockIconBtn(
                                        icon: CupertinoIcons.quote_bubble,
                                        active: widget.pc.inspectorOpen &&
                                            widget.pc.inspectorTab ==
                                                PcInspectorTab.lyrics,
                                        size: 15.5,
                                        onTap: () => widget.pc
                                            .toggleInspectorTab(
                                          PcInspectorTab.lyrics,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      _DockIconBtn(
                                        icon: CupertinoIcons.list_bullet,
                                        active: widget.pc.inspectorOpen &&
                                            widget.pc.inspectorTab ==
                                                PcInspectorTab.queue,
                                        size: 15.5,
                                        onTap: () => widget.pc
                                            .toggleInspectorTab(
                                          PcInspectorTab.queue,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      _DockIconBtn(
                                        icon: CupertinoIcons.bubble_left,
                                        active: widget.pc.inspectorOpen &&
                                            widget.pc.inspectorTab ==
                                                PcInspectorTab.comments,
                                        size: 15.5,
                                        onTap: () => widget.pc
                                            .toggleInspectorTab(
                                          PcInspectorTab.comments,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      ValueListenableBuilder<int>(
                                        valueListenable:
                                            widget.pc.overlayRevision,
                                        builder: (_, _, _) => _DockIconBtn(
                                          icon: CupertinoIcons.link,
                                          active: widget.pc.activePopover ==
                                              PcPopoverKind.connect,
                                          dotColor: connectOnline
                                              ? const Color(0xFF30D158)
                                              : null,
                                          size: 15.5,
                                          onTap: () => widget.pc.togglePopover(
                                            PcPopoverKind.connect,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      // Spacious mouse-wheel enabled Volume control
                                      Listener(
                                        onPointerSignal: (ev) {
                                          if (ev is PointerScrollEvent) {
                                            final delta = ev.scrollDelta.dy > 0
                                                ? -0.05
                                                : 0.05;
                                            app.setDesktopVolume(
                                              (app.desktopVolume + delta)
                                                  .clamp(0.0, 1.0),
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
                                                      ? CupertinoIcons
                                                          .volume_down
                                                      : CupertinoIcons
                                                          .volume_up),
                                              size: 15,
                                              onTap: () {
                                                if (app.desktopVolume > 0.01) {
                                                  _preMuteVolume =
                                                      app.desktopVolume;
                                                  app.setDesktopVolume(0);
                                                } else {
                                                  app.setDesktopVolume(
                                                    _preMuteVolume > 0.05
                                                        ? _preMuteVolume
                                                        : 0.8,
                                                  );
                                                }
                                              },
                                            ),
                                            const SizedBox(width: 2),
                                            SizedBox(
                                              width: 58,
                                              height: 22,
                                              child: LayoutBuilder(
                                                builder: (ctx, box) =>
                                                    MouseRegion(
                                                  cursor:
                                                      SystemMouseCursors.click,
                                                  child: GestureDetector(
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    onTapDown: (d) {
                                                      if (box.maxWidth > 0) {
                                                        app.setDesktopVolume(
                                                          (d.localPosition.dx /
                                                                  box.maxWidth)
                                                              .clamp(0.0, 1.0),
                                                        );
                                                      }
                                                    },
                                                    onHorizontalDragUpdate:
                                                        (d) {
                                                      if (box.maxWidth > 0) {
                                                        app.setDesktopVolume(
                                                          (d.localPosition.dx /
                                                                  box.maxWidth)
                                                              .clamp(0.0, 1.0),
                                                        );
                                                      }
                                                    },
                                                    child: Center(
                                                      child: Stack(
                                                        alignment:
                                                            Alignment.centerLeft,
                                                        children: [
                                                          Container(
                                                            height: 4,
                                                            decoration:
                                                                BoxDecoration(
                                                              color: dark
                                                                  ? const Color(
                                                                      0x28FFFFFF,
                                                                    )
                                                                  : const Color(
                                                                      0x1C0B0D14,
                                                                    ),
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                99,
                                                              ),
                                                            ),
                                                          ),
                                                          FractionallySizedBox(
                                                            widthFactor: app
                                                                .desktopVolume
                                                                .clamp(
                                                              0.0,
                                                              1.0,
                                                            ),
                                                            child: Container(
                                                              height: 4,
                                                              decoration:
                                                                  BoxDecoration(
                                                                color: accent,
                                                                borderRadius:
                                                                    BorderRadius
                                                                        .circular(
                                                                  99,
                                                                ),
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
                                ),
                              ],
                            ),
                          );
                        },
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

class _DockIconBtn extends StatefulWidget {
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
  State<_DockIconBtn> createState() => _DockIconBtnState();
}

class _DockIconBtnState extends State<_DockIconBtn> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final fg = widget.color ??
        (widget.active
            ? ApplePalette.accent(context)
            : ApplePalette.secondaryLabel(context));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.90 : 1.0,
          duration: PcPrismMotion.press,
          curve: PcPrismMotion.easeApple,
          child: AnimatedContainer(
            duration: PcPrismMotion.micro,
            curve: PcPrismMotion.easeApple,
            padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 6),
            decoration: BoxDecoration(
              color: _hovered
                  ? (dark ? const Color(0x1EFFFFFF) : const Color(0x140B0D14))
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(widget.icon, size: widget.size, color: fg),
                if (widget.dotColor != null)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: widget.dotColor,
                        shape: BoxShape.circle,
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
}

class _PcTactileOrbButton extends StatefulWidget {
  const _PcTactileOrbButton({
    required this.accent,
    required this.playing,
    required this.onTap,
  });

  final Color accent;
  final bool playing;
  final VoidCallback onTap;

  @override
  State<_PcTactileOrbButton> createState() => _PcTactileOrbButtonState();
}

class _PcTactileOrbButtonState extends State<_PcTactileOrbButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scale = _pressed ? 0.91 : (_hovered ? 1.06 : 1.0);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: scale,
          duration: PcPrismMotion.press,
          curve: PcPrismMotion.easeApple,
          child: AnimatedContainer(
            duration: PcPrismMotion.micro,
            curve: PcPrismMotion.easeApple,
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: widget.accent,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: widget.accent.withValues(alpha: _hovered ? 0.48 : 0.36),
                  blurRadius: _hovered ? 18 : 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: AnimatedSwitcher(
              duration: PcPrismMotion.press,
              transitionBuilder: (child, anim) => ScaleTransition(
                scale: Tween<double>(begin: 0.78, end: 1.0).animate(anim),
                child: FadeTransition(opacity: anim, child: child),
              ),
              child: Icon(
                widget.playing
                    ? CupertinoIcons.pause_fill
                    : CupertinoIcons.play_fill,
                key: ValueKey(widget.playing),
                size: 17,
                color: ApplePalette.accentForeground(widget.accent),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockTextPill extends StatelessWidget {
  const _DockTextPill({
    super.key,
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
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: active
                ? accent.withValues(alpha: 0.22)
                : ApplePalette.subtleFill(context),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active
                  ? accent.withValues(alpha: 0.55)
                  : const Color(0x00000000),
              width: 0.7,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: active ? accent : ApplePalette.secondaryLabel(context),
            ),
          ),
        ),
      ),
    );
  }
}
