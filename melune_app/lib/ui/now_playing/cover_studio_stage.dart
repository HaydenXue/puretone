import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

enum CoverStudioMode {
  vinyl('黑胶'),
  coverFlow('3D 画廊'),
  standbyClock('时钟'),
  galleryWall('画墙');

  const CoverStudioMode(this.label);
  final String label;
}

/// Collector-Grade Industrial-Design 4-Mode Visual Stage (Native Part of MELUNE):
/// 1. `vinyl`        — Brushed-metal plinth + physical square album sleeve with spinning micro-groove
///                     vinyl sliding smoothly 48% out when playing + pivoting metallic tonearm w/ ruby LED
/// 2. `coverFlow`    — Physical translucent acrylic CD Jewel Cases (ribbed spine + glass sweep + floor mirror)
/// 3. `standbyClock` — Dual-style Desk Clock (`机械翻页` anodized split-flap hinged cards [default] | `极光数字`)
///                     + frosted glass music card with live equalizer & lyrics
/// 4. `galleryWall`  — 3-lane counter-drifting tilted parallax cover wall + cinematic vignette + glass showcase
///
/// ZERO 60Hz full-stage `setState`: every animation drives a scoped `ValueNotifier` inside `RepaintBoundary`!
class CoverStudioStage extends StatefulWidget {
  const CoverStudioStage({
    super.key,
    required this.onExit,
    this.initialMode = CoverStudioMode.vinyl,
    this.controlledMode,
    this.onModeChanged,
    this.embeddedLandscape = false,
    this.showChrome = true,
  });

  final VoidCallback onExit;
  final CoverStudioMode initialMode;
  final CoverStudioMode? controlledMode;
  final ValueChanged<CoverStudioMode>? onModeChanged;
  final bool embeddedLandscape;
  final bool showChrome;

  @override
  State<CoverStudioStage> createState() => _CoverStudioStageState();
}

class _CoverStudioStageState extends State<CoverStudioStage>
    with SingleTickerProviderStateMixin {
  late CoverStudioMode _internalMode = widget.controlledMode ?? widget.initialMode;
  late final Ticker _ticker;
  StreamSubscription<({double gx, double gy, double gz})>? _sensorSub;

  // Scoped 60fps ValueNotifiers (ZERO outer widget rebuilds per frame!)
  final ValueNotifier<double> _vinylAngle = ValueNotifier<double>(0);
  final ValueNotifier<double> _wallClock = ValueNotifier<double>(0);
  final ValueNotifier<double> _railIndex = ValueNotifier<double>(0);
  final ValueNotifier<Offset> _tilt = ValueNotifier<Offset>(Offset.zero);
  final ValueNotifier<DateTime> _clockNow = ValueNotifier<DateTime>(DateTime.now());

  double _gx = 0;
  double _gy = 0;
  double _railVelocity = 0;
  bool _fingerDragging = false;
  bool _gravityDriftEnabled = true;
  bool _flipClockStyle = true; // default: 机械翻页
  int _lastSyncedQueueIndex = -1;
  Duration _lastTick = Duration.zero;

  Timer? _clockTimer;
  Timer? _hudTimer;
  bool _showHud = true;

  CoverStudioMode get _mode => widget.controlledMode ?? _internalMode;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onPhysicsTick)..start();
    _sensorSub = MeluneNativeSystem.instance.gravityStream.listen((g) {
      _gx = g.gx;
      _gy = g.gy;
    });
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _clockNow.value = DateTime.now();
    });
    if (widget.showChrome) _bumpHud();
  }

  @override
  void didUpdateWidget(covariant CoverStudioStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controlledMode != null && widget.controlledMode != _internalMode) {
      _internalMode = widget.controlledMode!;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _sensorSub?.cancel();
    _clockTimer?.cancel();
    _hudTimer?.cancel();
    _vinylAngle.dispose();
    _wallClock.dispose();
    _railIndex.dispose();
    _tilt.dispose();
    _clockNow.dispose();
    super.dispose();
  }

  void _setMode(CoverStudioMode next) {
    MeluneNativeSystem.instance.haptic('selection');
    setState(() => _internalMode = next);
    widget.onModeChanged?.call(next);
    if (widget.showChrome) _bumpHud();
  }

  void _bumpHud() {
    if (!widget.showChrome) return;
    if (!_showHud) setState(() => _showHud = true);
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 3600), () {
      if (mounted && !_fingerDragging) {
        setState(() => _showHud = false);
      }
    });
  }

  void _onPhysicsTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.004, 0.05);
    _lastTick = elapsed;
    if (!mounted) return;
    final app = MeluneAppScope.maybeOf(context);
    if (app == null) return;

    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final rawX = isLandscape ? (_gy / 9.81) : (-_gx / 9.81);
    final rawY = isLandscape ? (-_gx / 9.81) : ((_gy - 5.5) / 9.81);
    final curTilt = _tilt.value;
    final nextTx = curTilt.dx + (rawX.clamp(-1.0, 1.0) - curTilt.dx) * (1 - math.exp(-10 * dt));
    final nextTy = curTilt.dy + (rawY.clamp(-1.0, 1.0) - curTilt.dy) * (1 - math.exp(-10 * dt));
    if ((nextTx - curTilt.dx).abs() > 0.0015 || (nextTy - curTilt.dy).abs() > 0.0015) {
      _tilt.value = Offset(nextTx, nextTy);
    }

    if (app.isPlaying) {
      if (_mode == CoverStudioMode.vinyl) {
        _vinylAngle.value = (_vinylAngle.value + dt * 0.56) % (math.pi * 2);
      }
      if (_mode == CoverStudioMode.galleryWall || _mode == CoverStudioMode.standbyClock) {
        _wallClock.value += dt;
      }
    }

    final tracks = _effectiveTracks(app);
    final maxIdx = math.max(0, tracks.length - 1).toDouble();
    if (_lastSyncedQueueIndex != app.currentIndex &&
        app.currentIndex >= 0 &&
        !_fingerDragging) {
      _lastSyncedQueueIndex = app.currentIndex;
      _railIndex.value = app.currentIndex.toDouble().clamp(0.0, maxIdx);
      _railVelocity = 0;
    }

    if (_mode == CoverStudioMode.coverFlow && !_fingerDragging && tracks.length > 1) {
      final tiltMag = _tilt.value.dx.abs();
      var rIdx = _railIndex.value;
      if (_gravityDriftEnabled && tiltMag > 0.16) {
        final effective = (tiltMag - 0.16) * _tilt.value.dx.sign;
        _railVelocity += effective * 7.6 * dt;
      } else {
        final nearest = rIdx.roundToDouble().clamp(0.0, maxIdx);
        final dist = nearest - rIdx;
        _railVelocity += dist * 16.5 * dt;
      }
      _railVelocity *= math.exp(-3.8 * dt);
      _railVelocity = _railVelocity.clamp(-5.5, 5.5);
      rIdx += _railVelocity * dt;
      if (rIdx < 0) {
        rIdx = 0;
        _railVelocity = -_railVelocity * 0.25;
      } else if (rIdx > maxIdx) {
        rIdx = maxIdx;
        _railVelocity = -_railVelocity * 0.25;
      }
      if ((rIdx - _railIndex.value).abs() > 0.0005) {
        _railIndex.value = rIdx;
      }
    }
  }

  List<Song> _effectiveTracks(MeluneAppState app) {
    if (app.queue.isNotEmpty) return app.queue;
    if (app.recentPlays.isNotEmpty) return app.recentPlays;
    if (app.dailySongs.isNotEmpty) return app.dailySongs;
    if (app.newSongs.isNotEmpty) return app.newSongs;
    if (app.currentSong != null) return [app.currentSong!];
    return const [];
  }

  String _activeLyricText(MeluneAppState app) {
    final live = app.liveLyricNotifier.value;
    if (live.isNotEmpty) return live;
    final lines = app.lyrics.lines;
    if (lines.isEmpty) return '';
    final pos = app.interpolatedPositionMs + app.lyricOffsetFor(app.currentSong);
    for (var i = lines.length - 1; i >= 0; i--) {
      if (pos >= lines[i].startMs) return lines[i].text;
    }
    return lines.first.text;
  }

  String _nextLyricText(MeluneAppState app) {
    final lines = app.lyrics.lines;
    if (lines.length < 2) return '';
    final pos = app.interpolatedPositionMs + app.lyricOffsetFor(app.currentSong);
    for (var i = lines.length - 1; i >= 0; i--) {
      if (pos >= lines[i].startMs) {
        return i + 1 < lines.length ? lines[i + 1].text : '';
      }
    }
    return lines[1].text;
  }

  void _stepCoverFlow(MeluneAppState app, List<Song> tracks, int delta) {
    if (tracks.length <= 1) return;
    final target = (_railIndex.value.round() + delta).clamp(0, tracks.length - 1);
    _railVelocity = 0;
    _railIndex.value = target.toDouble();
    if (identical(tracks, app.queue) && target != app.currentIndex) {
      unawaited(app.playAtIndex(target));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final mediaPad = MediaQuery.paddingOf(context);
    final tracks = _effectiveTracks(app);
    final currentSong =
        app.currentSong ?? (tracks.isNotEmpty ? tracks.first : null);
    final glowColor = app.fluidColors.isNotEmpty
        ? app.fluidColors.first
        : const Color(0xFF6B96FF);

    return Surface(
      color: const Color(0x00000000),
      child: Focus(
        onKeyEvent: (_, ev) {
          if (ev is! KeyDownEvent) return KeyEventResult.ignored;
          if (_mode == CoverStudioMode.coverFlow) {
            if (ev.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _stepCoverFlow(app, tracks, -1);
              return KeyEventResult.handled;
            }
            if (ev.logicalKey == LogicalKeyboardKey.arrowRight) {
              _stepCoverFlow(app, tracks, 1);
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.showChrome ? _bumpHud : null,
          child: Stack(
            key: const ValueKey('cover_studio_stage'),
            fit: StackFit.expand,
            children: [
              // Standalone backdrop (skipped when hosted inside NowPlayingStage / PcImmersiveStage)
              if (widget.showChrome) ...[
                RepaintBoundary(
                  child: MeluneFluidBackdrop(
                    colors: app.fluidColors,
                    animate: app.isPlaying,
                  ),
                ),
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment.center,
                        radius: 1.18,
                        colors: [Color(0x36060812), Color(0x8A05070E)],
                      ),
                    ),
                  ),
                ),
              ],

              // Active Collector-Grade Visual Mode
              Padding(
                padding: EdgeInsets.fromLTRB(
                  widget.showChrome ? math.max(16.0, mediaPad.left + 8) : 20,
                  widget.showChrome ? math.max(58.0, mediaPad.top + 54) : 14,
                  widget.showChrome ? math.max(16.0, mediaPad.right + 8) : 20,
                  widget.showChrome ? math.max(66.0, mediaPad.bottom + 62) : 50,
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeIn,
                  child: switch (_mode) {
                    CoverStudioMode.vinyl => _buildSleeveVinylStage(
                        context,
                        app,
                        currentSong,
                        glowColor,
                      ),
                    CoverStudioMode.coverFlow => _buildJewelCaseCoverFlow(
                        context,
                        app,
                        tracks,
                        glowColor,
                      ),
                    CoverStudioMode.standbyClock => _buildDualClockStage(
                        context,
                        app,
                        currentSong,
                        glowColor,
                      ),
                    CoverStudioMode.galleryWall => _buildParallaxGalleryWall(
                        context,
                        app,
                        tracks,
                        currentSong,
                        glowColor,
                      ),
                  },
                ),
              ),

              // Standalone Chrome HUD (hidden when hosted in unified NowPlayingStage / PcImmersiveStage)
              if (widget.showChrome) ...[
                Positioned(
                  left: math.max(18.0, mediaPad.left + 10),
                  right: math.max(18.0, mediaPad.right + 10),
                  top: math.max(12.0, mediaPad.top + 6),
                  child: AnimatedOpacity(
                    opacity: _showHud ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: IgnorePointer(
                      ignoring: !_showHud,
                      child: Row(
                        children: [
                          AppleGlassCircleButton(
                            icon: CupertinoIcons.chevron_down,
                            size: 36,
                            iconSize: 16,
                            onArtwork: true,
                            onTap: widget.onExit,
                          ),
                          const Spacer(),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 336),
                            child: AppleGlassSegmentBar<CoverStudioMode>(
                              value: _mode,
                              onArtwork: true,
                              onChanged: _setMode,
                              segments: [
                                (CoverStudioMode.vinyl, context.tr('stage.vinyl', '黑胶')),
                                (CoverStudioMode.coverFlow, context.tr('stage.coverFlow', '3D 画廊')),
                                (CoverStudioMode.standbyClock, context.tr('stage.standbyClock', '时钟')),
                                (CoverStudioMode.galleryWall, context.tr('stage.galleryWall', '画墙')),
                              ],
                            ),
                          ),
                          const Spacer(),
                          if (_mode == CoverStudioMode.coverFlow)
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.compass_fill,
                              size: 36,
                              iconSize: 16,
                              onArtwork: true,
                              active: _gravityDriftEnabled,
                              onTap: () => setState(
                                () => _gravityDriftEnabled = !_gravityDriftEnabled,
                              ),
                            )
                          else
                            const SizedBox(width: 36),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: math.max(18.0, mediaPad.left + 10),
                  right: math.max(18.0, mediaPad.right + 10),
                  bottom: math.max(10.0, mediaPad.bottom + 8),
                  child: AnimatedOpacity(
                    opacity: _showHud ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: IgnorePointer(
                      ignoring: !_showHud,
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.backward_fill,
                              size: 38,
                              iconSize: 17,
                              onArtwork: true,
                              onTap: app.previousTrack,
                            ),
                            const SizedBox(width: 14),
                            AppleGlassCircleButton(
                              icon: app.isPlaying
                                  ? CupertinoIcons.pause_fill
                                  : CupertinoIcons.play_fill,
                              size: 46,
                              iconSize: 21,
                              onArtwork: true,
                              active: true,
                              onTap: app.togglePlay,
                            ),
                            const SizedBox(width: 14),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.forward_fill,
                              size: 38,
                              iconSize: 17,
                              onArtwork: true,
                              onTap: app.nextTrack,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================================
  // MODE 1: PHYSICAL SLEEVE PULL-OUT VINYL TURNTABLE PLINTH
  // ============================================================================
  Widget _buildSleeveVinylStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color glowColor,
  ) {
    final coverUrl = app.activeDisplayCoverUrl.isNotEmpty
        ? app.activeDisplayCoverUrl
        : (song?.hdCoverUrl ?? '');

    return LayoutBuilder(
      key: const ValueKey('stage_vinyl_sleeve'),
      builder: (_, box) {
        final wide = box.maxWidth >= 540;
        final compactH = box.maxHeight < 310;
        final sleeveSize = wide
            ? math.min(box.maxWidth * 0.29, box.maxHeight * 0.78).clamp(132.0, 290.0)
            : math.min(box.maxWidth * 0.56, box.maxHeight * 0.44).clamp(136.0, 236.0);
        final discSize = sleeveSize * 0.94;
        // Vinyl slides smoothly 48% out to the right when playing, retracts gently to 30% when paused!
        final pullFactor = app.isPlaying ? 0.48 : 0.30;
        final totalUnitW = sleeveSize + discSize * 0.52 + 22;

        final sleeveUnit = SizedBox(
          width: totalUnitW,
          height: sleeveSize + 24,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerLeft,
            children: [
              // Brushed Dark Anodized Plinth Shadow Pad
              Positioned(
                left: 8,
                right: 10,
                top: 8,
                bottom: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        const Color(0x36FFFFFF),
                        const Color(0x180B0E18),
                      ],
                    ),
                    border: Border.all(
                      color: const Color(0x28FFFFFF),
                      width: 0.85,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: glowColor.withValues(alpha: 0.26),
                        blurRadius: 42,
                        spreadRadius: -4,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                ),
              ),
              // Spinning Micro-Groove Vinyl Sliding Out from Sleeve
              AnimatedPositioned(
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                left: 16 + sleeveSize * pullFactor,
                top: (sleeveSize + 24 - discSize) / 2,
                width: discSize,
                height: discSize,
                child: RepaintBoundary(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _vinylAngle,
                    builder: (_, angle, _) => RealisticVinylTurntable(
                      coverUrl: coverUrl,
                      angle: angle,
                      isPlaying: app.isPlaying,
                      size: discSize,
                      glowColor: glowColor,
                      showTonearm: true,
                    ),
                  ),
                ),
              ),
              // Physical Matte-Cardboard Square Album Sleeve on Left
              Positioned(
                left: 14,
                top: 12,
                width: sleeveSize,
                height: sleeveSize,
                child: GestureDetector(
                  onTap: app.togglePlay,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0xAA000000),
                          blurRadius: 28,
                          offset: Offset(10, 10),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          MeluneArtwork(
                            url: coverUrl,
                            size: sleeveSize,
                            radius: 14,
                          ),
                          // Subtle physical cardboard sleeve spine & opening highlight
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  stops: const [0.0, 0.04, 0.08, 0.94, 1.0],
                                  colors: const [
                                    Color(0x52000000),
                                    Color(0x36FFFFFF),
                                    Color(0x00000000),
                                    Color(0x00000000),
                                    Color(0x4A000000),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // Fine top paper sheen edge
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0x32FFFFFF),
                                  width: 0.9,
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
            ],
          ),
        );

        final editorialCard = Container(
          padding: EdgeInsets.all(compactH ? 14 : 20),
          decoration: BoxDecoration(
            color: const Color(0x30101422),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0x30FFFFFF), width: 0.85),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: app.isPlaying
                          ? const Color(0xFF30D158)
                          : const Color(0x88FFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    app.isPlaying ? 'NOW SPINNING · 33.3 RPM' : 'TURNTABLE STANDBY',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.4,
                      color: Color(0xB8FFFFFF),
                    ),
                  ),
                ],
              ),
              SizedBox(height: compactH ? 6 : 10),
              Text(
                song?.title ?? context.tr('common.waitingPlay', '弥音 · 等待播放'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: wide ? TextAlign.left : TextAlign.center,
                style: TextStyle(
                  fontSize: compactH ? 20 : 25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  height: 1.18,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                song == null
                    ? 'MELUNE HI-FI'
                    : '${song.artist}${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compactH ? 13 : 14.5,
                  color: const Color(0xC2FFFFFF),
                ),
              ),
              SizedBox(height: compactH ? 8 : 14),
              // Live frosted 2-line lyric preview
              ValueListenableBuilder<String>(
                valueListenable: app.liveLyricNotifier,
                builder: (_, _, _) {
                  final cur = _activeLyricText(app);
                  final next = _nextLyricText(app);
                  if (cur.isEmpty) return const SizedBox.shrink();
                  return Container(
                    width: double.infinity,
                    padding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: compactH ? 7 : 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x22FFFFFF),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0x24FFFFFF),
                        width: 0.7,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: wide
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.center,
                      children: [
                        Text(
                          cur,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compactH ? 13.5 : 15,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                        if (next.isNotEmpty && !compactH) ...[
                          const SizedBox(height: 3),
                          Text(
                            next,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0x88FFFFFF),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
              SizedBox(height: compactH ? 8 : 12),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: glowColor.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: glowColor.withValues(alpha: 0.6),
                        width: 0.7,
                      ),
                    ),
                    child: Text(
                      app.audioSpec.displayLabel.isNotEmpty
                          ? app.audioSpec.displayLabel
                          : app.activeQuality.label,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                        color: Color(0xF0FFFFFF),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

        if (wide) {
          return Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: math.min(box.maxWidth, 980),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    sleeveUnit,
                    const SizedBox(width: 30),
                    Expanded(child: editorialCard),
                  ],
                ),
              ),
            ),
          );
        }

        return Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: box.maxWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  sleeveUnit,
                  const SizedBox(height: 14),
                  editorialCard,
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ============================================================================
  // MODE 2: 3D PHYSICAL ACRYLIC CD JEWEL CASE COVER FLOW
  // ============================================================================
  Widget _buildJewelCaseCoverFlow(
    BuildContext context,
    MeluneAppState app,
    List<Song> tracks,
    Color glowColor,
  ) {
    if (tracks.isEmpty) {
      return Center(
        key: const ValueKey('stage_cd_empty'),
        child: Text(
          context.tr('common.tapToPlay', '点击曲目开始高解析聆听'),
          style: const TextStyle(fontSize: 15, color: Color(0xA6FFFFFF)),
        ),
      );
    }

    return LayoutBuilder(
      key: const ValueKey('stage_cd_coverflow'),
      builder: (_, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        final caseH = math.min(h * 0.56, w * 0.34).clamp(112.0, 268.0);
        final caseW = caseH * 1.11; // Realistic CD Jewel Case 142×125 aspect ratio!
        final spacing = caseW * 0.52;
        final reflectionH = (caseH * 0.28).clamp(24.0, 74.0);

        return Listener(
          onPointerSignal: (sig) {
            if (sig is PointerScrollEvent && tracks.length > 1) {
              final delta = sig.scrollDelta.dy > 0 ? 1 : -1;
              _stepCoverFlow(app, tracks, delta);
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) {
              _fingerDragging = true;
              _railVelocity = 0;
            },
            onHorizontalDragUpdate: (d) {
              if (tracks.length <= 1) return;
              final next = (_railIndex.value - d.delta.dx / (caseW * 0.65))
                  .clamp(0.0, (tracks.length - 1).toDouble());
              _railIndex.value = next;
              _railVelocity = (-d.delta.dx / math.max(120.0, caseW)) * 12.0;
            },
            onHorizontalDragEnd: (_) {
              _fingerDragging = false;
              final target = _railIndex.value.round().clamp(0, tracks.length - 1);
              if (identical(tracks, app.queue) && target != app.currentIndex) {
                unawaited(app.playAtIndex(target));
              }
            },
            onHorizontalDragCancel: () => _fingerDragging = false,
            child: RepaintBoundary(
              child: ValueListenableBuilder<double>(
                valueListenable: _railIndex,
                builder: (_, rIdx, _) {
                  final centerIdx = rIdx.round().clamp(0, tracks.length - 1);
                  final focused = tracks[centerIdx];
                  final visible = <int>[];
                  for (var i = math.max(0, centerIdx - 3);
                      i <= math.min(tracks.length - 1, centerIdx + 3);
                      i++) {
                    visible.add(i);
                  }
                  visible.sort(
                    (a, b) => (b - rIdx).abs().compareTo((a - rIdx).abs()),
                  );

                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: w,
                        height: caseH + reflectionH + 14,
                        child: Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.topCenter,
                          children: [
                            for (final i in visible)
                              _buildJewelCaseItem(
                                app: app,
                                tracks: tracks,
                                index: i,
                                offset: i - rIdx,
                                caseW: caseW,
                                caseH: caseH,
                                spacing: spacing,
                                reflectionH: reflectionH,
                                glowColor: glowColor,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Frosted Exhibition Caption Pill
                      Container(
                        constraints: BoxConstraints(maxWidth: math.min(w * 0.78, 480)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x36101422),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: const Color(0x34FFFFFF),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    focused.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFFFFFFF),
                                    ),
                                  ),
                                  const SizedBox(height: 1.5),
                                  Text(
                                    focused.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0xB8FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x22FFFFFF),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${(centerIdx + 1).toString().padLeft(2, '0')} / ${tracks.length.toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                  color: Color(0xDEFFFFFF),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildJewelCaseItem({
    required MeluneAppState app,
    required List<Song> tracks,
    required int index,
    required double offset,
    required double caseW,
    required double caseH,
    required double spacing,
    required double reflectionH,
    required Color glowColor,
  }) {
    final absOff = offset.abs();
    final clamped = offset.clamp(-3.2, 3.2);
    final sign = clamped == 0 ? 0.0 : clamped.sign;
    final tx = absOff <= 1.0
        ? clamped * spacing * 1.16
        : sign * (spacing * 1.16 + (absOff - 1.0) * spacing * 0.56);
    final rotY = (-clamped.clamp(-1.0, 1.0)) * 0.86;
    final scale = (1.0 - absOff.clamp(0.0, 2.5) * 0.17).clamp(0.56, 1.0);
    final opacity = (1.0 - absOff * 0.25).clamp(0.24, 1.0);
    final song = tracks[index];

    final m = Matrix4.identity()
      ..setEntry(3, 2, 0.0018)
      ..translateByDouble(tx, (1.0 - scale) * caseH * 0.16, 0.0, 1.0)
      ..rotateY(rotY)
      ..scaleByDouble(scale, scale, 1.0, 1.0);

    final jewel = _AcrylicCdJewelCase(
      coverUrl: song.hdCoverUrl,
      width: caseW,
      height: caseH,
      focused: absOff < 0.35,
      glowColor: glowColor,
    );

    return Transform(
      transform: m,
      alignment: Alignment.center,
      child: Opacity(
        opacity: opacity,
        child: GestureDetector(
          onTap: () {
            if (absOff < 0.35) {
              app.togglePlay();
            } else {
              _railVelocity = 0;
              _railIndex.value = index.toDouble();
              if (identical(tracks, app.queue) && index != app.currentIndex) {
                unawaited(app.playAtIndex(index));
              }
            }
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              jewel,
              const SizedBox(height: 2),
              // Subtle Studio Floor Mirror Reflection
              ClipRect(
                child: SizedBox(
                  width: caseW,
                  height: reflectionH,
                  child: ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x46FFFFFF), Color(0x00FFFFFF)],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: Transform(
                      alignment: Alignment.topCenter,
                      transform: Matrix4.diagonal3Values(1.0, -1.0, 1.0)
                        ..translateByDouble(0.0, -caseH, 0.0, 1.0),
                      child: jewel,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================================
  // MODE 3: DUAL-STYLE DESK CLOCK (MECHANICAL FLIP CLOCK [DEFAULT] | STANDBY AURORA)
  // ============================================================================
  Widget _buildDualClockStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color glowColor,
  ) {
    final coverUrl = app.activeDisplayCoverUrl.isNotEmpty
        ? app.activeDisplayCoverUrl
        : (song?.hdCoverUrl ?? '');

    return LayoutBuilder(
      key: const ValueKey('stage_dual_clock'),
      builder: (_, box) {
        final wide = box.maxWidth >= 560;
        final compactH = box.maxHeight < 310;
        final flipCardH = wide
            ? math.min(box.maxHeight * 0.56, box.maxWidth * 0.17).clamp(84.0, 178.0)
            : math.min(box.maxHeight * 0.28, box.maxWidth * 0.26).clamp(74.0, 128.0);
        final flipCardW = flipCardH * 0.86;
        final secCardH = flipCardH * 0.44;

        final clockColumn = RepaintBoundary(
          child: ValueListenableBuilder<DateTime>(
            valueListenable: _clockNow,
            builder: (_, now, _) {
              final hh = now.hour.toString().padLeft(2, '0');
              final mm = now.minute.toString().padLeft(2, '0');
              final ss = now.second.toString().padLeft(2, '0');
              const weekdays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
              final dateLine =
                  '${now.year}.${now.month.toString().padLeft(2, '0')}.${now.day.toString().padLeft(2, '0')} · ${weekdays[(now.weekday - 1).clamp(0, 6)]}';

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment:
                    wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                children: [
                  // Mini Clock Style Pill (`机械翻页 | 极光数字`)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ClockStyleChip(
                        label: context.tr('stage.flipClock', '机械翻页'),
                        active: _flipClockStyle,
                        onTap: () => setState(() => _flipClockStyle = true),
                      ),
                      const SizedBox(width: 6),
                      _ClockStyleChip(
                        label: context.tr('stage.auroraClock', '极光数字'),
                        active: !_flipClockStyle,
                        onTap: () => setState(() => _flipClockStyle = false),
                      ),
                    ],
                  ),
                  SizedBox(height: compactH ? 10 : 16),
                  if (_flipClockStyle)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _SplitFlapDigitCard(
                          digits: hh,
                          width: flipCardW,
                          height: flipCardH,
                        ),
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: compactH ? 6 : 10,
                            vertical: flipCardH * 0.28,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: glowColor.withValues(alpha: 0.9),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: glowColor.withValues(alpha: 0.9),
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _SplitFlapDigitCard(
                          digits: mm,
                          width: flipCardW,
                          height: flipCardH,
                        ),
                        const SizedBox(width: 10),
                        _SplitFlapDigitCard(
                          digits: ss,
                          width: secCardH * 0.95,
                          height: secCardH,
                          small: true,
                        ),
                      ],
                    )
                  else
                    ShaderMask(
                      shaderCallback: (bounds) => LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          const Color(0xFFFFFFFF),
                          Color.lerp(const Color(0xE0FFFFFF), glowColor, 0.35)!,
                        ],
                      ).createShader(bounds),
                      child: Text(
                        '$hh:$mm',
                        style: TextStyle(
                          fontSize: (flipCardH * 0.88).clamp(58.0, 146.0),
                          fontWeight: FontWeight.w200,
                          letterSpacing: -3.5,
                          height: 0.98,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  SizedBox(height: compactH ? 8 : 14),
                  Text(
                    dateLine,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.8,
                      color: Color(0x9EFFFFFF),
                    ),
                  ),
                ],
              );
            },
          ),
        );

        final durMs = app.effectiveDurationMs;
        final musicCard = Container(
          padding: EdgeInsets.all(compactH ? 12 : 18),
          decoration: BoxDecoration(
            color: const Color(0x34101422),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0x34FFFFFF), width: 0.85),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  MeluneArtwork(
                    url: coverUrl,
                    size: compactH ? 52 : 68,
                    radius: 14,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song?.title ?? context.tr('common.waitingPlay', '弥音 · 等待播放'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compactH ? 15 : 17.5,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          song?.artist ?? 'MELUNE StandBy',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xB8FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  RepaintBoundary(
                    child: ValueListenableBuilder<double>(
                      valueListenable: _wallClock,
                      builder: (_, t, _) => _MiniStageEqualizer(
                        phase: t * 5.0,
                        playing: app.isPlaying,
                        color: glowColor,
                        bars: 6,
                        width: 34,
                        height: 22,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: compactH ? 8 : 12),
              ValueListenableBuilder<String>(
                valueListenable: app.liveLyricNotifier,
                builder: (_, _, _) {
                  final cur = _activeLyricText(app);
                  if (cur.isEmpty) return const SizedBox.shrink();
                  return Text(
                    cur,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compactH ? 13 : 14.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xEBFFFFFF),
                    ),
                  );
                },
              ),
              SizedBox(height: compactH ? 8 : 12),
              ValueListenableBuilder<int>(
                valueListenable: app.positionMsNotifier,
                builder: (_, posMs, _) {
                  final r = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      height: 3.5,
                      color: const Color(0x28FFFFFF),
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: r,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                const Color(0xFFFFFFFF),
                                glowColor,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );

        if (wide) {
          return Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: math.min(box.maxWidth, 960),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    clockColumn,
                    const SizedBox(width: 34),
                    Expanded(child: musicCard),
                  ],
                ),
              ),
            ),
          );
        }

        return Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: box.maxWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  clockColumn,
                  const SizedBox(height: 16),
                  musicCard,
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ============================================================================
  // MODE 4: 3-LANE COUNTER-DRIFTING PARALLAX GALLERY WALL + CRYSTAL SHOWCASE
  // ============================================================================
  Widget _buildParallaxGalleryWall(
    BuildContext context,
    MeluneAppState app,
    List<Song> tracks,
    Song? song,
    Color glowColor,
  ) {
    final urls = <String>[];
    void addUrl(String? u) {
      final clean = (u ?? '').trim();
      if (clean.isNotEmpty && !urls.contains(clean)) urls.add(clean);
    }

    addUrl(app.activeDisplayCoverUrl);
    for (final s in tracks) {
      if (urls.length >= 18) break;
      addUrl(s.hdCoverUrl);
    }
    for (final s in app.dailySongs) {
      if (urls.length >= 18) break;
      addUrl(s.hdCoverUrl);
    }
    for (final s in app.newSongs) {
      if (urls.length >= 18) break;
      addUrl(s.hdCoverUrl);
    }
    if (urls.isEmpty) urls.add('');

    final heroCover = app.activeDisplayCoverUrl.isNotEmpty
        ? app.activeDisplayCoverUrl
        : (song?.hdCoverUrl ?? '');

    return LayoutBuilder(
      key: const ValueKey('stage_gallery_wall'),
      builder: (_, box) {
        final compactH = box.maxHeight < 310;
        final tileSize = (box.maxHeight * 0.30).clamp(74.0, 146.0);
        final heroCoverDim = (box.maxHeight * 0.36).clamp(84.0, 168.0);

        return ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 3 Counter-Drifting Tilted Parallax Cover Lanes
              RepaintBoundary(
                child: Transform.rotate(
                  angle: -0.075,
                  child: Transform.scale(
                    scale: 1.18,
                    child: ValueListenableBuilder<double>(
                      valueListenable: _wallClock,
                      builder: (_, t, _) => Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var row = 0; row < 3; row++) ...[
                            _ParallaxCoverLane(
                              urls: urls,
                              rowIndex: row,
                              tileSize: tileSize,
                              driftOffset: (row.isEven ? 1.0 : -0.78) *
                                  (t * 22.0 + row * 48.0),
                            ),
                            if (row < 2) const SizedBox(height: 10),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Cinematic Gallery Spotlight Vignette
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.center,
                      radius: 0.96,
                      colors: [
                        Color(0x52060812),
                        Color(0xB805070E),
                      ],
                    ),
                  ),
                ),
              ),

              // Floating Crystal Glass Exhibition Showcase Card
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Container(
                    constraints: BoxConstraints(
                      maxWidth: math.min(box.maxWidth * 0.84, 540),
                    ),
                    padding: EdgeInsets.all(compactH ? 14 : 22),
                    decoration: BoxDecoration(
                      color: const Color(0x520E1220),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(
                        color: const Color(0x46FFFFFF),
                        width: 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: glowColor.withValues(alpha: 0.34),
                          blurRadius: 46,
                          spreadRadius: -4,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: glowColor.withValues(alpha: 0.38),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: MeluneArtwork(
                            url: heroCover,
                            size: heroCoverDim,
                            radius: 18,
                          ),
                        ),
                        SizedBox(width: compactH ? 14 : 22),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: compactH ? 240 : 300,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'GALLERY EXHIBITION',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.5,
                                  color: Color(0xA6FFFFFF),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                song?.title ??
                                    context.tr('common.waitingPlay', '弥音 · 等待播放'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: compactH ? 18 : 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                song?.artist ?? 'MELUNE',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  color: Color(0xC0FFFFFF),
                                ),
                              ),
                              SizedBox(height: compactH ? 8 : 12),
                              RepaintBoundary(
                                child: ValueListenableBuilder<double>(
                                  valueListenable: _wallClock,
                                  builder: (_, t, _) => _MiniStageEqualizer(
                                    phase: t * 4.8,
                                    playing: app.isPlaying,
                                    color: glowColor,
                                    bars: 12,
                                    width: compactH ? 132 : 168,
                                    height: compactH ? 20 : 26,
                                  ),
                                ),
                              ),
                              SizedBox(height: compactH ? 6 : 10),
                              ValueListenableBuilder<String>(
                                valueListenable: app.liveLyricNotifier,
                                builder: (_, _, _) {
                                  final cur = _activeLyricText(app);
                                  if (cur.isEmpty) return const SizedBox.shrink();
                                  return Text(
                                    cur,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xDCFFFFFF),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ============================================================================
// PHYSICAL ACRYLIC CD JEWEL CASE WIDGET (Ribbed Spine + Glass Sweep + Bevel)
// ============================================================================
class _AcrylicCdJewelCase extends StatelessWidget {
  const _AcrylicCdJewelCase({
    required this.coverUrl,
    required this.width,
    required this.height,
    required this.focused,
    required this.glowColor,
  });

  final String coverUrl;
  final double width;
  final double height;
  final bool focused;
  final Color glowColor;

  @override
  Widget build(BuildContext context) {
    final spineW = (width * 0.095).clamp(11.0, 24.0);
    final artW = width - spineW;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: focused
                ? glowColor.withValues(alpha: 0.42)
                : const Color(0x88000000),
            blurRadius: focused ? 36 : 22,
            spreadRadius: focused ? -2 : -4,
            offset: const Offset(0, 14),
          ),
          const BoxShadow(
            color: Color(0xAA000000),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Row(
              children: [
                // Left 9.5% Frosted Ribbed Acrylic CD Tray Spine
                SizedBox(
                  width: spineW,
                  height: height,
                  child: CustomPaint(
                    painter: const _AcrylicSpinePainter(),
                  ),
                ),
                // Booklet Artwork
                SizedBox(
                  width: artW,
                  height: height,
                  child: MeluneArtwork(
                    url: coverUrl,
                    size: math.max(artW, height),
                    radius: 0,
                  ),
                ),
              ],
            ),
            // Diagonal Specular Acrylic Glass Sweep & Dual Bevel Rim
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: [0.0, 0.24, 0.44, 0.48, 1.0],
                    colors: [
                      Color(0x34FFFFFF),
                      Color(0x10FFFFFF),
                      Color(0x00FFFFFF),
                      Color(0x18FFFFFF),
                      Color(0x00000000),
                    ],
                  ),
                  border: Border.all(
                    color: focused
                        ? const Color(0x78FFFFFF)
                        : const Color(0x3EFFFFFF),
                    width: 1.1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AcrylicSpinePainter extends CustomPainter {
  const _AcrylicSpinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          Color(0xCC222634),
          Color(0xB4151822),
          Color(0xCC282D3D),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);

    // Tactile horizontal ribs inside acrylic CD hinge tray
    final ribPaint = Paint()
      ..color = const Color(0x30FFFFFF)
      ..strokeWidth = 0.85;
    for (double y = 6; y < size.height - 6; y += 4.2) {
      canvas.drawLine(Offset(2.5, y), Offset(size.width - 2.5, y), ribPaint);
    }

    // Crisp right divider ridge between acrylic spine and booklet
    canvas.drawLine(
      Offset(size.width - 0.6, 0),
      Offset(size.width - 0.6, size.height),
      Paint()
        ..color = const Color(0x52FFFFFF)
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ============================================================================
// MECHANICAL SPLIT-FLAP HINGED DIGIT CARD (Anodized Aluminum Flip Clock)
// ============================================================================
class _SplitFlapDigitCard extends StatelessWidget {
  const _SplitFlapDigitCard({
    required this.digits,
    required this.width,
    required this.height,
    this.small = false,
  });

  final String digits;
  final double width;
  final double height;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final radius = small ? 12.0 : 18.0;
    final fontSize = height * (small ? 0.56 : 0.64);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.49, 0.51, 1.0],
          colors: [
            Color(0xE81C202E),
            Color(0xF0151824),
            Color(0xF50E1019),
            Color(0xF2171B28),
          ],
        ),
        border: Border.all(
          color: const Color(0x38FFFFFF),
          width: 0.9,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x88000000),
            blurRadius: 20,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Top metallic glass sheen
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: height * 0.49,
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x1CFFFFFF), Color(0x00FFFFFF)],
                  ),
                ),
              ),
            ),
          ),
          // Crisp Tabular Split-Flap Digits
          Text(
            digits,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.5,
              height: 1.0,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: const Color(0xF4FFFFFF),
            ),
          ),
          // Mechanical Center Split Seam + Twin Side Metal Hinges
          Positioned(
            left: 0,
            right: 0,
            child: Container(
              height: small ? 1.6 : 2.2,
              color: const Color(0xCC040508),
            ),
          ),
          Positioned(
            left: 0,
            child: Container(
              width: small ? 4 : 6,
              height: small ? 9 : 14,
              decoration: BoxDecoration(
                color: const Color(0x52FFFFFF),
                borderRadius: BorderRadius.horizontal(
                  right: Radius.circular(small ? 2 : 3),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            child: Container(
              width: small ? 4 : 6,
              height: small ? 9 : 14,
              decoration: BoxDecoration(
                color: const Color(0x52FFFFFF),
                borderRadius: BorderRadius.horizontal(
                  left: Radius.circular(small ? 2 : 3),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClockStyleChip extends StatelessWidget {
  const _ClockStyleChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppleSpringTap(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: active ? const Color(0x42FFFFFF) : const Color(0x18FFFFFF),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? const Color(0x66FFFFFF) : const Color(0x26FFFFFF),
            width: 0.75,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active ? const Color(0xFFFFFFFF) : const Color(0xB8FFFFFF),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// PARALLAX GALLERY LANE & MINI HARMONIC EQUALIZER
// ============================================================================
class _ParallaxCoverLane extends StatelessWidget {
  const _ParallaxCoverLane({
    required this.urls,
    required this.rowIndex,
    required this.tileSize,
    required this.driftOffset,
  });

  final List<String> urls;
  final int rowIndex;
  final double tileSize;
  final double driftOffset;

  @override
  Widget build(BuildContext context) {
    const gap = 10.0;
    final stride = tileSize + gap;
    const count = 10;
    final cycle = stride * 5;
    final modShift = (driftOffset % cycle) - cycle * 0.5;

    return SizedBox(
      height: tileSize,
      child: OverflowBox(
        maxWidth: double.infinity,
        child: Transform.translate(
          offset: Offset(modShift, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < count; i++) ...[
                Opacity(
                  opacity: 0.82,
                  child: MeluneArtwork(
                    url: urls[(rowIndex * 4 + i) % urls.length],
                    size: tileSize,
                    radius: 13,
                  ),
                ),
                if (i < count - 1) const SizedBox(width: gap),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniStageEqualizer extends StatelessWidget {
  const _MiniStageEqualizer({
    required this.phase,
    required this.playing,
    required this.color,
    required this.bars,
    required this.width,
    required this.height,
  });

  final double phase;
  final bool playing;
  final Color color;
  final int bars;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _MiniEqPainter(
          phase: phase,
          playing: playing,
          color: color,
          bars: bars,
        ),
      ),
    );
  }
}

class _MiniEqPainter extends CustomPainter {
  const _MiniEqPainter({
    required this.phase,
    required this.playing,
    required this.color,
    required this.bars,
  });

  final double phase;
  final bool playing;
  final Color color;
  final int bars;

  @override
  void paint(Canvas canvas, Size size) {
    final gap = 3.5;
    final barW = ((size.width - gap * (bars - 1)) / bars).clamp(2.4, 7.0);
    for (var i = 0; i < bars; i++) {
      final norm = bars > 1 ? i / (bars - 1) : 0.5;
      final bell = 0.52 + 0.48 * math.sin(norm * math.pi);
      final v = playing
          ? (0.26 +
              0.42 * (0.5 + 0.5 * math.sin(phase * 1.1 + i * 0.85)) +
              0.32 * (0.5 + 0.5 * math.cos(phase * 1.7 - i * 1.25)))
          : 0.18;
      final h = (size.height * v * bell).clamp(3.0, size.height);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(i * (barW + gap), (size.height - h) / 2, barW, h),
        Radius.circular(barW / 2),
      );
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xF0FFFFFF),
            Color.lerp(const Color(0xCCFFFFFF), color, 0.55)!,
          ],
        ).createShader(rect.outerRect);
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _MiniEqPainter old) =>
      old.phase != phase || old.playing != playing || old.color != color;
}

// ============================================================================
// REALISTIC MICRO-GROOVE VINYL PLATTER + METALLIC PIVOTING TONEARM W/ RUBY LED
// ============================================================================
class RealisticVinylTurntable extends StatelessWidget {
  const RealisticVinylTurntable({
    super.key,
    required this.coverUrl,
    required this.angle,
    required this.isPlaying,
    required this.size,
    required this.glowColor,
    this.showTonearm = true,
  });

  final String coverUrl;
  final double angle;
  final bool isPlaying;
  final double size;
  final Color glowColor;
  final bool showTonearm;

  @override
  Widget build(BuildContext context) {
    final labelSize = size * 0.36;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // Rotating Glossy Micro-Groove Vinyl Disc
          Transform.rotate(
            angle: angle,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: glowColor.withValues(alpha: 0.28),
                    blurRadius: 34,
                    spreadRadius: -2,
                  ),
                  const BoxShadow(
                    color: Color(0xB8000000),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: Size.square(size),
                    painter: const _VinylGroovesPainter(),
                  ),
                  ClipOval(
                    child: MeluneArtwork(
                      url: coverUrl,
                      size: labelSize,
                      radius: labelSize / 2,
                    ),
                  ),
                  // Brushed Steel Center Spindle
                  Container(
                    width: size * 0.055,
                    height: size * 0.055,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF0A0C12),
                      border: Border.all(
                        color: const Color(0xA6FFFFFF),
                        width: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Weighted Brushed-Titanium Tonearm with Ruby Stylus LED
          if (showTonearm)
            Positioned(
              right: -size * 0.04,
              top: -size * 0.04,
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: isPlaying ? 0.34 : 0.02),
                  duration: const Duration(milliseconds: 420),
                  curve: Curves.easeOutCubic,
                  builder: (_, armRad, _) => Transform.rotate(
                    angle: armRad,
                    alignment: const Alignment(0.55, -0.78),
                    child: CustomPaint(
                      size: Size(size * 0.38, size * 0.72),
                      painter: _TonearmPainter(isPlaying: isPlaying),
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

class _VinylGroovesPainter extends CustomPainter {
  const _VinylGroovesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;

    // Deep obsidian polycarbonate vinyl base
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0xFF14161F),
            Color(0xFF0B0C11),
            Color(0xFF181B26),
            Color(0xFF090A0E),
          ],
          stops: [0.0, 0.45, 0.88, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    // Dual-cone anisotropic specular sheen across grooves
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0x00FFFFFF),
            Color(0x28FFFFFF),
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            Color(0x24FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: [0.0, 0.14, 0.28, 0.52, 0.65, 0.80],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    // Concentric pressed micro-grooves
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65
      ..color = const Color(0x1CFFFFFF);
    for (double f = 0.42; f <= 0.94; f += 0.042) {
      canvas.drawCircle(c, r * f, groove);
    }

    // Outer specular vinyl lip
    canvas.drawCircle(
      c,
      r - 0.8,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0x3CFFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _TonearmPainter extends CustomPainter {
  const _TonearmPainter({required this.isPlaying});
  final bool isPlaying;

  @override
  void paint(Canvas canvas, Size size) {
    final pivot = Offset(size.width * 0.72, size.height * 0.14);
    final elbow = Offset(size.width * 0.62, size.height * 0.66);
    final tip = Offset(size.width * 0.30, size.height * 0.84);

    // Gimbal base ring
    canvas.drawCircle(
      pivot,
      size.width * 0.20,
      Paint()..color = const Color(0xD81E2230),
    );
    canvas.drawCircle(
      pivot,
      size.width * 0.20,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = const Color(0x66FFFFFF),
    );
    canvas.drawCircle(
      pivot,
      size.width * 0.09,
      Paint()..color = const Color(0xFFD6DAE6),
    );

    // Brushed metallic S-arm rod
    final rod = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFEAEFF8), Color(0xFF98A2B8), Color(0xFFDDE3F0)],
      ).createShader(Offset.zero & size);
    final path = Path()
      ..moveTo(pivot.dx, pivot.dy)
      ..lineTo(elbow.dx, elbow.dy)
      ..lineTo(tip.dx, tip.dy);
    canvas.drawPath(path, rod);

    // Cartridge headshell + glowing ruby stylus tip LED when playing
    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(0.54);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-7, -4.5, 16, 9),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFF202532),
    );
    if (isPlaying) {
      canvas.drawCircle(
        const Offset(-3, 0),
        2.3,
        Paint()..color = const Color(0xFFFF375F),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TonearmPainter old) => old.isPlaying != isPlaying;
}
