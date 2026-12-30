import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

enum CoverStudioMode {
  vinyl('黑胶唱机'),
  coverFlow('3D 画廊'),
  standbyClock('极简时钟'),
  galleryWall('封面画墙');

  const CoverStudioMode(this.label);
  final String label;
}

/// Cross-Platform 4-Mode Cover Studio (`封面视界`) — Mobile Landscape, Tablet & PC:
/// 1. `vinyl`        — Realistic spinning micro-groove vinyl platter + pivoting metallic tonearm
/// 2. `coverFlow`    — Authentic Apple 3D Cover Flow with faded mirror reflection, gravity, drag, wheel & arrow keys
/// 3. `standbyClock` — Apple StandBy 2-column desk clock with tabular digits & frosted Now Playing card
/// 4. `galleryWall`  — Curated editorial album wall with cinematic vignette & floating glass hero pill
///
/// Uses `LayoutBuilder` across all 4 stages so `844×390` phone landscape, `1138×640` tablet,
/// and `1360×840` PC never clip or overflow by even 1px.
/// Set `showChrome: false` when hosted inside `PcImmersiveStage` to guarantee a single unified HUD.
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

  // Filtered hardware gravity vector (m/s^2)
  double _gx = 0;
  double _gy = 0;
  double _smoothTiltX = 0;
  double _smoothTiltY = 0;

  // Vinyl rotation (radians) + 3D Cover Flow physics
  double _vinylAngle = 0;
  double _railIndex = 0;
  double _railVelocity = 0;
  bool _fingerDragging = false;
  bool _gravityDriftEnabled = true;
  int _lastSyncedQueueIndex = -1;
  Duration _lastTick = Duration.zero;

  // Clock ticker + HUD auto-hide
  DateTime _now = DateTime.now();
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
      if (mounted) setState(() => _now = DateTime.now());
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

    final app = MeluneAppScope.of(context);
    final isLandscape =
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;

    final rawX = isLandscape ? (_gy / 9.81) : (-_gx / 9.81);
    final rawY = isLandscape ? (-_gx / 9.81) : ((_gy - 5.5) / 9.81);
    _smoothTiltX +=
        (rawX.clamp(-1.0, 1.0) - _smoothTiltX) * (1 - math.exp(-10 * dt));
    _smoothTiltY +=
        (rawY.clamp(-1.0, 1.0) - _smoothTiltY) * (1 - math.exp(-10 * dt));

    // Classic 33⅓ RPM feels crisp visually around ~0.55 rad/s (11s per full turn)
    if (app.isPlaying) {
      _vinylAngle = (_vinylAngle + dt * 0.56) % (math.pi * 2);
    }

    final tracks = _effectiveTracks(app);
    final maxIdx = math.max(0, tracks.length - 1).toDouble();

    if (_lastSyncedQueueIndex != app.currentIndex &&
        app.currentIndex >= 0 &&
        !_fingerDragging) {
      _lastSyncedQueueIndex = app.currentIndex;
      _railIndex = app.currentIndex.toDouble().clamp(0.0, maxIdx);
      _railVelocity = 0;
    }

    if (_mode == CoverStudioMode.coverFlow &&
        !_fingerDragging &&
        tracks.length > 1) {
      final tiltMag = _smoothTiltX.abs();
      if (_gravityDriftEnabled && tiltMag > 0.16) {
        final effective = (tiltMag - 0.16) * _smoothTiltX.sign;
        _railVelocity += effective * 7.6 * dt;
      } else {
        final nearest = _railIndex.roundToDouble().clamp(0.0, maxIdx);
        final dist = nearest - _railIndex;
        _railVelocity += dist * 16.5 * dt;
      }
      _railVelocity *= math.exp(-3.8 * dt);
      _railVelocity = _railVelocity.clamp(-5.5, 5.5);
      _railIndex += _railVelocity * dt;
      if (_railIndex < 0) {
        _railIndex = 0;
        _railVelocity = -_railVelocity * 0.25;
      } else if (_railIndex > maxIdx) {
        _railIndex = maxIdx;
        _railVelocity = -_railVelocity * 0.25;
      }
    }

    if (mounted) setState(() {});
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

  void _stepCoverFlow(MeluneAppState app, List<Song> tracks, int delta) {
    if (tracks.length <= 1) return;
    final target =
        (_railIndex.round() + delta).clamp(0, tracks.length - 1);
    _railVelocity = 0;
    _railIndex = target.toDouble();
    if (identical(tracks, app.queue) && target != app.currentIndex) {
      unawaited(app.playAtIndex(target));
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final mediaPad = MediaQuery.paddingOf(context);
    final tracks = _effectiveTracks(app);
    final currentSong =
        app.currentSong ?? (tracks.isNotEmpty ? tracks.first : null);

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
            // Living GLSL Silk Fluid Backdrop + subtle cinematic contrast veil
            if (widget.showChrome) ...[
              RepaintBoundary(
                child: MeluneFluidBackdrop(
                  colors: app.fluidColors,
                  animate: app.isPlaying,
                ),
              ),
              const IgnorePointer(
                child: ColoredBox(color: Color(0x4A060810)),
              ),
            ],

            // Responsive Layout Stage (strictly bounded for zero clipping at 844x390 .. 4K)
            LayoutBuilder(
              builder: (context, constraints) {
                final topReserve =
                    widget.showChrome ? (mediaPad.top + 56.0) : 72.0;
                final bottomReserve =
                    widget.showChrome ? (math.max(12.0, mediaPad.bottom) + 64.0) : 96.0;
                final safeConstraints = BoxConstraints.tightFor(
                  width: constraints.maxWidth,
                  height: math.max(
                    160.0,
                    constraints.maxHeight - topReserve - bottomReserve,
                  ),
                );
                return Padding(
                  padding: EdgeInsets.only(
                    top: topReserve,
                    bottom: bottomReserve,
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 320),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: switch (_mode) {
                      CoverStudioMode.vinyl => _buildVinylStage(
                          context,
                          app,
                          currentSong,
                          safeConstraints,
                        ),
                      CoverStudioMode.coverFlow => _buildCoverFlowStage(
                          context,
                          app,
                          tracks,
                          safeConstraints,
                        ),
                      CoverStudioMode.standbyClock => _buildStandbyClockStage(
                          context,
                          app,
                          currentSong,
                          safeConstraints,
                        ),
                      CoverStudioMode.galleryWall => _buildGalleryWallStage(
                          context,
                          app,
                          tracks,
                          currentSong,
                          safeConstraints,
                        ),
                    },
                  ),
                );
              },
            ),

            // Auto-hiding Top Liquid Glass Chrome (only when standalone / mobile!)
            if (widget.showChrome)
              Positioned(
                left: math.max(14.0, mediaPad.left + 10),
                right: math.max(14.0, mediaPad.right + 10),
                top: mediaPad.top + 8,
                child: AnimatedOpacity(
                  opacity: _showHud ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 240),
                  child: IgnorePointer(
                    ignoring: !_showHud,
                    child: Row(
                      children: [
                        AppleGlassCircleButton(
                          icon: widget.embeddedLandscape
                              ? CupertinoIcons.chevron_down
                              : CupertinoIcons.chevron_back,
                          size: 36,
                          iconSize: 17,
                          onArtwork: true,
                          onTap: widget.onExit,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 380),
                              child: AppleGlassSegmentBar<CoverStudioMode>(
                                value: _mode,
                                onArtwork: true,
                                onChanged: _setMode,
                                segments: const [
                                  (CoverStudioMode.vinyl, '黑胶'),
                                  (CoverStudioMode.coverFlow, '3D 画廊'),
                                  (CoverStudioMode.standbyClock, '时钟'),
                                  (CoverStudioMode.galleryWall, '画墙'),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (_mode == CoverStudioMode.coverFlow)
                          AppleGlassCircleButton(
                            icon: _gravityDriftEnabled
                                ? CupertinoIcons.compass_fill
                                : CupertinoIcons.compass,
                            size: 36,
                            iconSize: 17,
                            onArtwork: true,
                            active: _gravityDriftEnabled,
                            onTap: () {
                              MeluneNativeSystem.instance.haptic('selection');
                              setState(
                                () => _gravityDriftEnabled = !_gravityDriftEnabled,
                              );
                              app.showToast(
                                _gravityDriftEnabled
                                    ? '已开启重力感应滑动'
                                    : '已切换为手动拨动',
                              );
                              _bumpHud();
                            },
                          )
                        else
                          const SizedBox(width: 36),
                      ],
                    ),
                  ),
                ),
              ),

            // Auto-hiding Bottom Floating Mini Transport (only when standalone / mobile!)
            if (widget.showChrome && currentSong != null)
              Positioned(
                left: 20,
                right: 20,
                bottom: math.max(10.0, mediaPad.bottom + 6),
                child: AnimatedOpacity(
                  opacity: _showHud ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 240),
                  child: IgnorePointer(
                    ignoring: !_showHud,
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppleGlassCircleButton(
                            icon: CupertinoIcons.backward_fill,
                            size: 38,
                            iconSize: 16,
                            onArtwork: true,
                            onTap: () {
                              _bumpHud();
                              app.previousTrack();
                            },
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
                            onTap: () {
                              _bumpHud();
                              app.togglePlay();
                            },
                          ),
                          const SizedBox(width: 14),
                          AppleGlassCircleButton(
                            icon: CupertinoIcons.forward_fill,
                            size: 38,
                            iconSize: 16,
                            onArtwork: true,
                            onTap: () {
                              _bumpHud();
                              app.nextTrack();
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
      ),
    ),
    );
  }

  // ==================== MODE 1: REALISTIC SPINNING VINYL + METALLIC TONEARM ====================
  Widget _buildVinylStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    BoxConstraints box,
  ) {
    final w = box.maxWidth;
    final h = box.maxHeight;
    final isWide = w > h * 1.15;
    final lyricLine = _activeLyricText(app);
    final accent = app.fluidColors.isNotEmpty
        ? app.fluidColors.first
        : const Color(0xFF6B96FF);

    if (isWide) {
      final platterSize = math.min(h * 0.90, w * 0.38).clamp(150.0, 340.0);
      final compact = h < 310;
      return Center(
        key: const ValueKey('cover_studio_vinyl_wide'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1020),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 24 : 44),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                RealisticVinylTurntable(
                  coverUrl: app.activeDisplayCoverUrl,
                  angle: _vinylAngle,
                  isPlaying: app.isPlaying,
                  size: platterSize,
                  glowColor: accent,
                ),
                SizedBox(width: compact ? 28 : 52),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x22FFFFFF),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: const Color(0x36FFFFFF),
                            width: 0.7,
                          ),
                        ),
                        child: Text(
                          app.audioSpec.displayLabel.isNotEmpty
                              ? 'VINYL STUDIO · ${app.audioSpec.displayLabel}'
                              : 'VINYL STUDIO · 33⅓ RPM',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: Color(0xE0FFFFFF),
                          ),
                        ),
                      ),
                      SizedBox(height: compact ? 8 : 14),
                      Text(
                        song?.title ?? '等待播放',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 22 : 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                          height: 1.15,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        song == null
                            ? '打开任意歌单点亮黑胶唱机'
                            : '${song.artist}${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 13.5 : 16,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xBDFFFFFF),
                        ),
                      ),
                      if (lyricLine.isNotEmpty) ...[
                        SizedBox(height: compact ? 12 : 20),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x1CFFFFFF),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0x2AFFFFFF),
                              width: 0.7,
                            ),
                          ),
                          child: Text(
                            lyricLine,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 14 : 16.5,
                              fontWeight: FontWeight.w700,
                              height: 1.35,
                              color: const Color(0xF5FFFFFF),
                            ),
                          ),
                        ),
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

    // Portrait layout
    final platterSize = math.min(w * 0.72, h * 0.56).clamp(180.0, 310.0);
    return Center(
      key: const ValueKey('cover_studio_vinyl_portrait'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RealisticVinylTurntable(
              coverUrl: app.activeDisplayCoverUrl,
              angle: _vinylAngle,
              isPlaying: app.isPlaying,
              size: platterSize,
              glowColor: accent,
            ),
            const SizedBox(height: 20),
            Text(
              song?.title ?? '等待播放',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              song?.artist ?? 'MELUNE VINYL STUDIO',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14.5,
                color: Color(0xBBFFFFFF),
              ),
            ),
            if (lyricLine.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                lyricLine,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xE0FFFFFF),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ==================== MODE 2: AUTHENTIC 3D COVER FLOW WITH MIRROR REFLECTION ====================
  Widget _buildCoverFlowStage(
    BuildContext context,
    MeluneAppState app,
    List<Song> tracks,
    BoxConstraints box,
  ) {
    if (tracks.isEmpty) {
      return const Center(
        child: Text(
          '播放任意歌曲开启 3D 画廊视界',
          style: TextStyle(fontSize: 15, color: Color(0xCCFFFFFF)),
        ),
      );
    }

    final w = box.maxWidth;
    final h = box.maxHeight;
    final compact = h < 310;
    final captionHeight = compact ? 52.0 : 80.0;
    final reflectionFraction = compact ? 0.22 : 0.28;
    final availForDeck = math.max(120.0, h - captionHeight - 10.0);
    final coverSize = math
        .min(
          availForDeck / (1.0 + reflectionFraction + 0.08),
          w * (w > h ? 0.36 : 0.62),
        )
        .clamp(112.0, 290.0);
    final reflectionHeight = coverSize * reflectionFraction;
    final deckHeight = coverSize + reflectionHeight + 10.0;

    final focusedIdx = _railIndex.round().clamp(0, tracks.length - 1);
    final focusedSong = tracks[focusedIdx];
    final lyricLine = _activeLyricText(app);

    final visibleIndices = <int>[];
    for (var i = math.max(0, focusedIdx - 3);
        i <= math.min(tracks.length - 1, focusedIdx + 3);
        i++) {
      visibleIndices.add(i);
    }
    visibleIndices.sort(
      (a, b) => (b - _railIndex).abs().compareTo((a - _railIndex).abs()),
    );

    return Listener(
      key: const ValueKey('cover_studio_flow'),
      onPointerSignal: (ev) {
        if (ev is PointerScrollEvent && tracks.length > 1) {
          final step = (ev.scrollDelta.dy + ev.scrollDelta.dx) > 0 ? 1 : -1;
          _stepCoverFlow(app, tracks, step);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) {
          _fingerDragging = true;
          _railVelocity = 0;
          _bumpHud();
        },
        onHorizontalDragUpdate: (d) {
          _railIndex = (_railIndex - d.delta.dx / (coverSize * 0.72))
              .clamp(0.0, math.max(0, tracks.length - 1).toDouble());
        },
        onHorizontalDragEnd: (d) {
          _fingerDragging = false;
          final vx = -(d.primaryVelocity ?? 0) / (coverSize * 1.1);
          _railVelocity = vx.clamp(-5.0, 5.0);
          final targetIdx = (_railIndex + _railVelocity * 0.14)
              .round()
              .clamp(0, tracks.length - 1);
          if (targetIdx != app.currentIndex && identical(tracks, app.queue)) {
            unawaited(app.playAtIndex(targetIdx));
          }
          _bumpHud();
        },
        onHorizontalDragCancel: () => _fingerDragging = false,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: w,
              height: deckHeight,
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  for (final idx in visibleIndices)
                    _buildCoverFlowCard(
                      song: tracks[idx],
                      delta: idx - _railIndex,
                      coverSize: coverSize,
                      reflectionHeight: reflectionHeight,
                      onTap: () {
                        _bumpHud();
                        if (idx == focusedIdx) {
                          if (app.queue.isEmpty) {
                            unawaited(app.playQueue(tracks, idx));
                          } else if (idx == app.currentIndex) {
                            unawaited(app.togglePlay());
                          } else {
                            unawaited(app.playAtIndex(idx));
                          }
                        } else {
                          MeluneNativeSystem.instance.haptic('selection');
                          _railVelocity = 0;
                          _railIndex = idx.toDouble();
                          if (identical(tracks, app.queue)) {
                            unawaited(app.playAtIndex(idx));
                          } else {
                            unawaited(app.playQueue(tracks, idx));
                          }
                        }
                      },
                    ),
                ],
              ),
            ),
            SizedBox(height: compact ? 4 : 10),
            SizedBox(
              height: captionHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      focusedSong.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: compact ? 16.5 : 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.35,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      focusedSong.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 12 : 14,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xBDFFFFFF),
                      ),
                    ),
                    if (!compact && lyricLine.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        lyricLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xDCFFFFFF),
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
    );
  }

  Widget _buildCoverFlowCard({
    required Song song,
    required double delta,
    required double coverSize,
    required double reflectionHeight,
    required VoidCallback onTap,
  }) {
    final absD = delta.abs().clamp(0.0, 3.0);
    final dx = delta * (coverSize * 0.66) + _smoothTiltX * (14.0 - absD * 3.0);
    final dy = _smoothTiltY * 8.0 + absD * 4.0;
    final scale = (1.0 - absD * 0.16).clamp(0.56, 1.0);
    final opacity = (1.0 - absD * 0.27).clamp(0.18, 1.0);
    final yaw = (-delta * 0.58 + _smoothTiltX * 0.22).clamp(-1.05, 1.05);
    final pitch = (-_smoothTiltY * 0.16).clamp(-0.24, 0.24);
    final sheenAlignX = (_smoothTiltX * 1.4 - delta * 0.4).clamp(-1.4, 1.4);
    final radius = (coverSize * 0.085).clamp(12.0, 22.0);

    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.00145)
      ..translateByDouble(dx, dy, -absD * 92.0, 1.0)
      ..rotateY(yaw)
      ..rotateX(pitch)
      ..scaleByDouble(scale, scale, 1.0, 1.0);

    return Transform(
      alignment: Alignment.center,
      transform: matrix,
      child: Opacity(
        opacity: opacity,
        child: GestureDetector(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Main Cover Sleeve with Specular Glass Sheen
              Container(
                width: coverSize,
                height: coverSize,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0x88000000),
                      blurRadius: 32 - absD * 6,
                      offset: Offset(-_smoothTiltX * 10, 14),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MeluneArtwork(
                        url: song.hdCoverUrl,
                        size: coverSize,
                        radius: radius,
                      ),
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment(sheenAlignX - 0.85, -1.0),
                              end: Alignment(sheenAlignX + 0.85, 1.0),
                              colors: const [
                                Color(0x00FFFFFF),
                                Color(0x28FFFFFF),
                                Color(0x00FFFFFF),
                              ],
                              stops: const [0.35, 0.50, 0.65],
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(radius),
                            border: Border.all(
                              color: const Color(0x42FFFFFF),
                              width: 0.9,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              // Authentic Faded Mirror Floor Reflection
              IgnorePointer(
                child: ClipRect(
                  child: SizedBox(
                    width: coverSize,
                    height: reflectionHeight,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (rect) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x54FFFFFF),
                          Color(0x16FFFFFF),
                          Color(0x00FFFFFF),
                        ],
                        stops: [0.0, 0.52, 1.0],
                      ).createShader(rect),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.diagonal3Values(1.0, -1.0, 1.0),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(radius),
                            child: MeluneArtwork(
                              url: song.hdCoverUrl,
                              size: coverSize,
                              radius: radius,
                            ),
                          ),
                        ),
                      ),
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

  // ==================== MODE 3: APPLE STANDBY DESK CLOCK ====================
  Widget _buildStandbyClockStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    BoxConstraints box,
  ) {
    final w = box.maxWidth;
    final h = box.maxHeight;
    final isWide = w > h * 1.15;
    final hh = _now.hour.toString().padLeft(2, '0');
    final mm = _now.minute.toString().padLeft(2, '0');
    final ss = _now.second.toString().padLeft(2, '0');
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final dateStr =
        '${_now.month}月${_now.day}日 · ${weekdays[_now.weekday - 1]}';
    final lyricLine = _activeLyricText(app);
    final durMs = app.effectiveDurationMs;

    if (isWide) {
      final compact = h < 300;
      final clockSize = (math.min(h * 0.48, w * 0.14)).clamp(62.0, 136.0);
      final coverDim = (math.min(h * 0.34, 88.0)).clamp(52.0, 88.0);
      return Center(
        key: const ValueKey('cover_studio_clock_wide'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 24 : 44),
            child: Transform.translate(
              offset: Offset(_smoothTiltX * 10, _smoothTiltY * 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Left: StandBy Giant Tabular Clock
                  Expanded(
                    flex: 52,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dateStr,
                          style: TextStyle(
                            fontSize: compact ? 13 : 16,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.6,
                            color: const Color(0xBAFFFFFF),
                          ),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                '$hh:$mm',
                                style: TextStyle(
                                  fontSize: clockSize,
                                  fontWeight: FontWeight.w200,
                                  letterSpacing: -4.0,
                                  height: 0.98,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: const Color(0xFAFFFFFF),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                ss,
                                style: TextStyle(
                                  fontSize: clockSize * 0.28,
                                  fontWeight: FontWeight.w300,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: const Color(0x99FFFFFF),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: compact ? 20 : 36),
                  // Right: Frosted Glass Now Playing StandBy Card
                  Expanded(
                    flex: 48,
                    child: Container(
                      padding: EdgeInsets.all(compact ? 14 : 20),
                      decoration: BoxDecoration(
                        color: const Color(0x24FFFFFF),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: const Color(0x38FFFFFF),
                          width: 0.85,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x44000000),
                            blurRadius: 32,
                            offset: Offset(0, 14),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              MeluneArtwork(
                                url: app.activeDisplayCoverUrl,
                                size: coverDim,
                                radius: 14,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      song?.title ?? '弥音 · StandBy',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: compact ? 15.5 : 18.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      song?.artist ?? '等待播放音乐',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: compact ? 12 : 13.5,
                                        color: const Color(0xBDFFFFFF),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (lyricLine.isNotEmpty) ...[
                            SizedBox(height: compact ? 10 : 14),
                            Text(
                              lyricLine,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compact ? 13 : 15,
                                fontWeight: FontWeight.w600,
                                height: 1.35,
                                color: const Color(0xECFFFFFF),
                              ),
                            ),
                          ],
                          SizedBox(height: compact ? 10 : 14),
                          ValueListenableBuilder<int>(
                            valueListenable: app.positionMsNotifier,
                            builder: (_, posMs, _) {
                              final ratio = durMs > 0
                                  ? (posMs / durMs).clamp(0.0, 1.0)
                                  : 0.0;
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: SizedBox(
                                  height: 4,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      const ColoredBox(color: Color(0x2EFFFFFF)),
                                      FractionallySizedBox(
                                        alignment: Alignment.centerLeft,
                                        widthFactor: ratio,
                                        child: const ColoredBox(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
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

    // Portrait StandBy Clock
    return Center(
      key: const ValueKey('cover_studio_clock_portrait'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              dateStr,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.8,
                color: Color(0xB8FFFFFF),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '$hh:$mm',
                  style: const TextStyle(
                    fontSize: 92,
                    fontWeight: FontWeight.w200,
                    letterSpacing: -3.5,
                    height: 1.0,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: Color(0xF6FFFFFF),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  ss,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w300,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: Color(0x99FFFFFF),
                  ),
                ),
              ],
            ),
            if (song != null) ...[
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 16, 8),
                decoration: BoxDecoration(
                  color: const Color(0x28FFFFFF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: const Color(0x36FFFFFF),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MeluneArtwork(url: song.coverUrl, size: 36, circular: true),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xB8FFFFFF),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (lyricLine.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  lyricLine,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xE8FFFFFF),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  // ==================== MODE 4: EDITORIAL VIGNETTE GALLERY WALL ====================
  Widget _buildGalleryWallStage(
    BuildContext context,
    MeluneAppState app,
    List<Song> tracks,
    Song? song,
    BoxConstraints box,
  ) {
    final pool = <Song>[
      ...tracks,
      ...app.recentPlays,
      ...app.dailySongs,
      ...app.newSongs,
    ];
    final seen = <String>{};
    final unique = <Song>[];
    for (final s in pool) {
      if (s.coverUrl.isEmpty) continue;
      if (seen.add(s.coverUrl)) unique.add(s);
      if (unique.length >= 24) break;
    }
    if (unique.isEmpty && song != null) {
      unique.add(song);
    }

    final w = box.maxWidth;
    final h = box.maxHeight;
    final compact = h < 310;
    final cols = w > h ? 6 : 3;
    final wallCount = cols * 4;
    final lyricLine = _activeLyricText(app);
    final heroCover = math.min(h * 0.44, 154.0).clamp(84.0, 154.0);

    return Stack(
      key: const ValueKey('cover_studio_gallery_wall'),
      fit: StackFit.expand,
      children: [
        // Subtle parallax tilted album cover wall (ZERO ugly solid-color mosaic!)
        ClipRect(
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.001)
              ..scaleByDouble(1.12, 1.12, 1.0, 1.0)
              ..translateByDouble(_smoothTiltX * 14, _smoothTiltY * 10, 0, 1.0)
              ..rotateZ(-0.045),
            child: Opacity(
              opacity: 0.48,
              child: GridView.builder(
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.all(10),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                ),
                itemCount: wallCount,
                itemBuilder: (_, i) {
                  if (unique.isEmpty) {
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: const Color(0x1EFFFFFF),
                      ),
                    );
                  }
                  final item = unique[i % unique.length];
                  return GestureDetector(
                    onTap: () {
                      MeluneNativeSystem.instance.haptic('light');
                      unawaited(app.playQueue(unique, i % unique.length));
                    },
                    child: MeluneArtwork(
                      url: item.coverUrl,
                      size: 160,
                      radius: 14,
                    ),
                  );
                },
              ),
            ),
          ),
        ),

        // Cinematic Soft Radial Vignette focusing attention on the center card
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.center,
                radius: 0.95,
                colors: [
                  Color(0x5A060812),
                  Color(0xA8060812),
                  Color(0xE005070E),
                ],
                stops: [0.0, 0.58, 1.0],
              ),
            ),
          ),
        ),

        // Floating Frosted Centerpiece Card
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: w > h ? 560 : 340),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 20),
              padding: EdgeInsets.all(compact ? 14 : 22),
              decoration: BoxDecoration(
                color: const Color(0x30121624),
                borderRadius: BorderRadius.circular(26),
                border: Border.all(
                  color: const Color(0x42FFFFFF),
                  width: 0.9,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x88000000),
                    blurRadius: 40,
                    offset: Offset(0, 18),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 22,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: MeluneArtwork(
                      url: app.activeDisplayCoverUrl,
                      size: heroCover,
                      radius: 18,
                    ),
                  ),
                  SizedBox(width: compact ? 14 : 20),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song?.title ?? '弥音封面画墙',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 17 : 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.35,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          song?.artist ?? '轻触任意封面立即点播',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 12.5 : 14.5,
                            color: const Color(0xBDFFFFFF),
                          ),
                        ),
                        if (lyricLine.isNotEmpty) ...[
                          SizedBox(height: compact ? 8 : 12),
                          Text(
                            lyricLine,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 12.5 : 14,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                              color: const Color(0xE8FFFFFF),
                            ),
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
      ],
    );
  }
}

/// Reusable high-craft Realistic Vinyl Platter + Pivoting Brushed-Metal Tonearm
/// shared by `CoverStudioStage` (`vinyl` mode) and `PcImmersiveStage` (`vinyl` mode).
class RealisticVinylTurntable extends StatelessWidget {
  const RealisticVinylTurntable({
    super.key,
    required this.coverUrl,
    required this.angle,
    required this.isPlaying,
    required this.size,
    this.glowColor = const Color(0xFF6B96FF),
  });

  final String coverUrl;
  final double angle;
  final bool isPlaying;
  final double size;
  final Color glowColor;

  @override
  Widget build(BuildContext context) {
    final labelSize = size * 0.44;
    final tonearmHeight = size * 0.72;
    final tonearmWidth = size * 0.28;

    return SizedBox(
      width: size + size * 0.16,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: [
          // Soft ambient album glow halo beneath the vinyl disc
          Positioned(
            left: size * 0.04,
            top: size * 0.04,
            width: size * 0.92,
            height: size * 0.92,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: glowColor.withValues(alpha: isPlaying ? 0.34 : 0.16),
                      blurRadius: 48,
                      spreadRadius: 4,
                    ),
                    const BoxShadow(
                      color: Color(0xA6000000),
                      blurRadius: 36,
                      offset: Offset(0, 18),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Rotating Micro-Groove Vinyl Platter + Inner Album Center Label
          SizedBox.square(
            dimension: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: Size.square(size),
                  painter: _VinylPlatterPainter(),
                ),
                Transform.rotate(
                  angle: angle,
                  child: Container(
                    width: labelSize,
                    height: labelSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0x55FFFFFF),
                        width: 1.4,
                      ),
                    ),
                    child: ClipOval(
                      child: MeluneArtwork(
                        url: coverUrl,
                        size: labelSize,
                        circular: true,
                      ),
                    ),
                  ),
                ),
                // Brushed aluminum center spindle cap
                Container(
                  width: size * 0.075,
                  height: size * 0.075,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const RadialGradient(
                      center: Alignment(-0.3, -0.3),
                      colors: [
                        Color(0xFFF3F6FC),
                        Color(0xFF9EA5B4),
                        Color(0xFF3E434F),
                      ],
                    ),
                    border: Border.all(
                      color: const Color(0xCC0D0F16),
                      width: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Pivoting Metallic Tonearm (engages smoothly onto grooves when playing!)
          Positioned(
            right: 0,
            top: size * 0.02,
            width: tonearmWidth,
            height: tonearmHeight,
            child: IgnorePointer(
              child: AnimatedRotation(
                turns: isPlaying ? 0.048 : -0.022,
                alignment: const Alignment(0.45, -0.78),
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeOutCubic,
                child: CustomPaint(
                  size: Size(tonearmWidth, tonearmHeight),
                  painter: _MetallicTonearmPainter(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VinylPlatterPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.width / 2;

    // Outer metallic platter rim
    final basePaint = Paint()
      ..shader = const RadialGradient(
        colors: [
          Color(0xFF171920),
          Color(0xFF0A0B0F),
          Color(0xFF191C24),
          Color(0xFF08090C),
        ],
        stops: [0.0, 0.56, 0.86, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: r));
    canvas.drawCircle(center, r, basePaint);

    // Anisotropic dual specular light sheen across vinyl grooves
    final sheenPaint = Paint()
      ..shader = SweepGradient(
        colors: const [
          Color(0x00FFFFFF),
          Color(0x20FFFFFF),
          Color(0x00FFFFFF),
          Color(0x00FFFFFF),
          Color(0x1CFFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: const [0.0, 0.14, 0.30, 0.52, 0.66, 0.84],
        transform: const GradientRotation(-0.6),
      ).createShader(Rect.fromCircle(center: center, radius: r));
    canvas.drawCircle(center, r * 0.985, sheenPaint);

    // Fine concentric micro-grooves
    final groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65;
    final startR = r * 0.49;
    final endR = r * 0.955;
    const grooveCount = 26;
    for (var i = 0; i < grooveCount; i++) {
      final t = i / (grooveCount - 1);
      final gr = startR + (endR - startR) * t;
      groovePaint.color = i.isEven
          ? const Color(0x18FFFFFF)
          : const Color(0x26000000);
      canvas.drawCircle(center, gr, groovePaint);
    }

    // Crisp glass edge highlight
    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x30FFFFFF);
    canvas.drawCircle(center, r - 0.6, edgePaint);
  }

  @override
  bool shouldRepaint(covariant _VinylPlatterPainter oldDelegate) => false;
}

class _MetallicTonearmPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pivot = Offset(size.width * 0.72, size.height * 0.11);

    // Gimbal base ring + shadow
    canvas.drawCircle(
      pivot + const Offset(0, 3),
      size.width * 0.22,
      Paint()..color = const Color(0x66000000),
    );
    canvas.drawCircle(
      pivot,
      size.width * 0.21,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.3, -0.3),
          colors: [Color(0xFFE5EAF4), Color(0xFF7B8294), Color(0xFF2B2F3A)],
        ).createShader(Rect.fromCircle(center: pivot, radius: size.width * 0.21)),
    );
    canvas.drawCircle(
      pivot,
      size.width * 0.08,
      Paint()..color = const Color(0xFF1A1D26),
    );

    // Curved S-shaped brushed aluminum arm tube
    final elbow = Offset(size.width * 0.66, size.height * 0.56);
    final tip = Offset(size.width * 0.28, size.height * 0.85);
    final path = Path()
      ..moveTo(pivot.dx, pivot.dy + size.width * 0.06)
      ..quadraticBezierTo(
        size.width * 0.74,
        size.height * 0.42,
        elbow.dx,
        elbow.dy,
      )
      ..lineTo(tip.dx, tip.dy);

    // Subtle arm drop shadow
    canvas.drawPath(
      path.shift(const Offset(3, 5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x55000000),
    );

    // Brushed metallic arm tube
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.6
        ..strokeCap = StrokeCap.round
        ..shader = const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFFF0F4FC), Color(0xFF9EA6B8), Color(0xFFD5DCE8)],
        ).createShader(Offset.zero & size),
    );

    // Cartridge headshell at stylus tip
    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(0.68);
    final headRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: const Offset(0, 6), width: 12, height: 22),
      const Radius.circular(3.5),
    );
    canvas.drawRRect(headRect, Paint()..color = const Color(0xFF232734));
    canvas.drawRRect(
      headRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0x66FFFFFF),
    );
    // Tiny metallic stylus accent line
    canvas.drawLine(
      const Offset(-3.5, 13),
      const Offset(3.5, 13),
      Paint()
        ..strokeWidth = 1.6
        ..color = const Color(0xFFDDE4F0),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MetallicTonearmPainter oldDelegate) => false;
}
