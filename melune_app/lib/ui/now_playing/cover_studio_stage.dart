import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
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
  gravity3d('3D 重力'),
  portraitWall('封面墙'),
  clock('极简时钟'),
  mosaic('光影画布');

  const CoverStudioMode(this.label);
  final String label;
}

/// Native 120Hz Hardware-Gravity Cover Studio (`封面视界`):
/// - True Android hardware gravity vector (`EventChannel('com.xhd2005.puretone.v3/sensors')`)
/// - Tilting phone left/right physically slides & tilts the 3D vinyl/acrylic cover rail with momentum
/// - 4 curated studio modes: 3D 重力唱片 / 封面画墙 / 极简时钟 / 光影画布
/// - Auto-hiding translucent liquid glass chrome (3.5s idle fade)
class CoverStudioStage extends StatefulWidget {
  const CoverStudioStage({
    super.key,
    required this.onExit,
    this.initialMode = CoverStudioMode.gravity3d,
    this.embeddedLandscape = false,
  });

  final VoidCallback onExit;
  final CoverStudioMode initialMode;
  final bool embeddedLandscape;

  @override
  State<CoverStudioStage> createState() => _CoverStudioStageState();
}

class _CoverStudioStageState extends State<CoverStudioStage>
    with SingleTickerProviderStateMixin {
  late CoverStudioMode _mode = widget.initialMode;
  late final Ticker _ticker;
  StreamSubscription<({double gx, double gy, double gz})>? _sensorSub;

  // Filtered hardware gravity vector (m/s^2)
  double _gx = 0;
  double _gy = 0;
  double _smoothTiltX = 0; // normalized -1..+1
  double _smoothTiltY = 0; // normalized -1..+1

  // Gravity rail physics for 3D Cover Flow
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
    _bumpHud();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _sensorSub?.cancel();
    _clockTimer?.cancel();
    _hudTimer?.cancel();
    super.dispose();
  }

  void _bumpHud() {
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
    final isLandscape = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;

    // Map gravity onto screen axes regardless of portrait vs landscape orientation
    final rawX = isLandscape ? (_gy / 9.81) : (-_gx / 9.81);
    final rawY = isLandscape ? (-_gx / 9.81) : ((_gy - 5.5) / 9.81);
    _smoothTiltX += (rawX.clamp(-1.0, 1.0) - _smoothTiltX) * (1 - math.exp(-10 * dt));
    _smoothTiltY += (rawY.clamp(-1.0, 1.0) - _smoothTiltY) * (1 - math.exp(-10 * dt));

    final tracks = _effectiveTracks(app);
    final maxIdx = math.max(0, tracks.length - 1).toDouble();

    if (_lastSyncedQueueIndex != app.currentIndex && app.currentIndex >= 0 && !_fingerDragging) {
      _lastSyncedQueueIndex = app.currentIndex;
      _railIndex = app.currentIndex.toDouble().clamp(0.0, maxIdx);
      _railVelocity = 0;
    }

    if (_mode == CoverStudioMode.gravity3d && !_fingerDragging && tracks.length > 1) {
      // Deadzone so flat desk holding stays rock-steady; tilting > ~10° glides covers smoothly!
      final tiltMag = _smoothTiltX.abs();
      if (_gravityDriftEnabled && tiltMag > 0.16) {
        final effective = (tiltMag - 0.16) * _smoothTiltX.sign;
        // Gravitational acceleration along the cover rail
        _railVelocity += effective * 7.8 * dt;
      } else {
        // Gentle magnetic spring back to nearest whole cover when level
        final nearest = _railIndex.roundToDouble().clamp(0.0, maxIdx);
        final dist = nearest - _railIndex;
        _railVelocity += dist * 16.0 * dt;
      }
      // Viscous air/rail damping
      _railVelocity *= math.exp(-3.6 * dt);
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
    return app.newSongs;
  }

  String _activeLyricText(MeluneAppState app) {
    final lines = app.lyrics.lines;
    if (lines.isEmpty) return '';
    final pos = app.interpolatedPositionMs + app.lyricOffsetFor(app.currentSong);
    for (var i = lines.length - 1; i >= 0; i--) {
      if (pos >= lines[i].startMs) return lines[i].text;
    }
    return lines.first.text;
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final tracks = _effectiveTracks(app);
    final currentSong = app.currentSong ?? (tracks.isNotEmpty ? tracks.first : null);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _bumpHud,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Living GLSL Silk Fluid Backdrop
          RepaintBoundary(
            child: MeluneFluidBackdrop(
              colors: app.fluidColors,
              animate: app.isPlaying,
            ),
          ),

          // Active Cover Studio Stage
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 360),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: switch (_mode) {
              CoverStudioMode.gravity3d => _buildGravity3dStage(context, app, tracks),
              CoverStudioMode.portraitWall => _buildPortraitWallStage(context, app, tracks),
              CoverStudioMode.clock => _buildClockStage(context, app, currentSong),
              CoverStudioMode.mosaic => _buildMosaicStage(context, app, currentSong),
            },
          ),

          // Auto-hiding Top Liquid Glass Mode Bar
          Positioned(
            left: 16,
            right: 16,
            top: topPad + 10,
            child: AnimatedOpacity(
              opacity: _showHud ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 260),
              child: IgnorePointer(
                ignoring: !_showHud,
                child: Row(
                  children: [
                    AppleGlassCircleButton(
                      icon: widget.embeddedLandscape
                          ? CupertinoIcons.chevron_down
                          : CupertinoIcons.chevron_back,
                      size: 38,
                      iconSize: 18,
                      onArtwork: true,
                      onTap: widget.onExit,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 360),
                          child: AppleGlassSegmentBar<CoverStudioMode>(
                            value: _mode,
                            onArtwork: true,
                            onChanged: (next) {
                              MeluneNativeSystem.instance.haptic('selection');
                              setState(() => _mode = next);
                              _bumpHud();
                            },
                            segments: const [
                              (CoverStudioMode.gravity3d, '3D 重力'),
                              (CoverStudioMode.portraitWall, '封面墙'),
                              (CoverStudioMode.clock, '时钟'),
                              (CoverStudioMode.mosaic, '画布'),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (_mode == CoverStudioMode.gravity3d)
                      AppleGlassCircleButton(
                        icon: _gravityDriftEnabled
                            ? CupertinoIcons.compass_fill
                            : CupertinoIcons.compass,
                        size: 38,
                        iconSize: 18,
                        onArtwork: true,
                        active: _gravityDriftEnabled,
                        onTap: () {
                          MeluneNativeSystem.instance.haptic('selection');
                          setState(() => _gravityDriftEnabled = !_gravityDriftEnabled);
                          app.showToast(_gravityDriftEnabled ? '已开启重力滑动感应' : '已切换为手动拨动');
                          _bumpHud();
                        },
                      )
                    else
                      const SizedBox(width: 38),
                  ],
                ),
              ),
            ),
          ),

          // Auto-hiding Bottom Floating Mini Transport
          if (currentSong != null)
            Positioned(
              left: 20,
              right: 20,
              bottom: math.max(14.0, bottomPad + 8),
              child: AnimatedOpacity(
                opacity: _showHud ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 260),
                child: IgnorePointer(
                  ignoring: !_showHud,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AppleGlassCircleButton(
                            icon: CupertinoIcons.backward_fill,
                            size: 42,
                            iconSize: 18,
                            onArtwork: true,
                            onTap: () {
                              _bumpHud();
                              app.previousTrack();
                            },
                          ),
                          const SizedBox(width: 16),
                          AppleGlassCircleButton(
                            icon: app.isPlaying
                                ? CupertinoIcons.pause_fill
                                : CupertinoIcons.play_fill,
                            size: 52,
                            iconSize: 24,
                            onArtwork: true,
                            onTap: () {
                              _bumpHud();
                              app.togglePlay();
                            },
                          ),
                          const SizedBox(width: 16),
                          AppleGlassCircleButton(
                            icon: CupertinoIcons.forward_fill,
                            size: 42,
                            iconSize: 18,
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
            ),
        ],
      ),
    );
  }

  // ==================== MODE 1: TRUE 120Hz GRAVITY-SLIDING 3D COVER FLOW ====================
  Widget _buildGravity3dStage(BuildContext context, MeluneAppState app, List<Song> tracks) {
    if (tracks.isEmpty) {
      return const Center(
        child: Text(
          '播放任意歌曲开启 3D 重力视界',
          style: TextStyle(fontSize: 15, color: Color(0xCCFFFFFF)),
        ),
      );
    }

    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final coverSize = isLandscape
        ? (size.height * 0.56).clamp(170.0, 260.0)
        : (size.width * 0.66).clamp(210.0, 290.0);
    final focusedIdx = _railIndex.round().clamp(0, tracks.length - 1);
    final focusedSong = tracks[focusedIdx];
    final lyricLine = _activeLyricText(app);

    // Draw visible neighbors sorted back-to-front so center cover paints on top
    final visibleIndices = <int>[];
    for (var i = math.max(0, focusedIdx - 3); i <= math.min(tracks.length - 1, focusedIdx + 3); i++) {
      visibleIndices.add(i);
    }
    visibleIndices.sort((a, b) => (b - _railIndex).abs().compareTo((a - _railIndex).abs()));

    return GestureDetector(
      key: const ValueKey('gravity3d'),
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
        if (targetIdx != app.currentIndex && tracks == app.queue) {
          app.playAtIndex(targetIdx);
        }
        _bumpHud();
      },
      onHorizontalDragCancel: () => _fingerDragging = false,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: size.width,
            height: coverSize + 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                for (final idx in visibleIndices)
                  _build3dCoverCard(
                    context: context,
                    song: tracks[idx],
                    delta: idx - _railIndex,
                    coverSize: coverSize,
                    isCurrentPlaying: app.currentSong?.id == tracks[idx].id && app.isPlaying,
                    onTap: () {
                      _bumpHud();
                      if (idx == focusedIdx) {
                        if (app.queue.isEmpty) {
                          app.playQueue(tracks, idx);
                        } else if (idx == app.currentIndex) {
                          app.togglePlay();
                        } else {
                          app.playAtIndex(idx);
                        }
                      } else {
                        MeluneNativeSystem.instance.haptic('selection');
                        _railVelocity = 0;
                        _railIndex = idx.toDouble();
                        if (tracks == app.queue) {
                          app.playAtIndex(idx);
                        } else {
                          app.playQueue(tracks, idx);
                        }
                      }
                    },
                  ),
              ],
            ),
          ),
          SizedBox(height: isLandscape ? 10 : 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              children: [
                Text(
                  focusedSong.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  focusedSong.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: Color(0xBBFFFFFF),
                  ),
                ),
                if (lyricLine.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    lyricLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xD8FFFFFF),
                    ),
                  ),
                ],
                if (focusedIdx != app.currentIndex && tracks.length > 1) ...[
                  const SizedBox(height: 10),
                  AppleGlassPillButton(
                    icon: CupertinoIcons.play_fill,
                    label: '播放此曲',
                    height: 34,
                    horizontalPadding: 16,
                    fontSize: 13,
                    onArtwork: true,
                    onTap: () {
                      if (tracks == app.queue) {
                        app.playAtIndex(focusedIdx);
                      } else {
                        app.playQueue(tracks, focusedIdx);
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _build3dCoverCard({
    required BuildContext context,
    required Song song,
    required double delta,
    required double coverSize,
    required bool isCurrentPlaying,
    required VoidCallback onTap,
  }) {
    final absD = delta.abs().clamp(0.0, 3.0);
    final dx = delta * (coverSize * 0.62) + _smoothTiltX * (18.0 - absD * 4.0);
    final dy = _smoothTiltY * 14.0 + absD * 8.0;
    final scale = (1.0 - absD * 0.17).clamp(0.54, 1.04);
    final opacity = (1.0 - absD * 0.28).clamp(0.18, 1.0);
    final yaw = (-delta * 0.56 + _smoothTiltX * 0.28).clamp(-1.05, 1.05);
    final pitch = (-_smoothTiltY * 0.24).clamp(-0.35, 0.35);

    // Specular light sheen moves smoothly across the acrylic cover with phone gravity!
    final sheenAlignX = (_smoothTiltX * 1.4 - delta * 0.4).clamp(-1.4, 1.4);

    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.00145)
      ..translateByDouble(dx, dy, -absD * 95.0, 1.0)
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
          child: SizedBox(
            width: coverSize,
            height: coverSize,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Subtle vinyl edge peeking out on the active playing card
                if (isCurrentPlaying && absD < 0.35)
                  Positioned(
                    right: -coverSize * 0.14,
                    top: coverSize * 0.05,
                    bottom: coverSize * 0.05,
                    width: coverSize * 0.90,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const RadialGradient(
                          colors: [
                            Color(0xFF28282E),
                            Color(0xFF101014),
                            Color(0xFF22222A),
                            Color(0xFF0A0A0D),
                          ],
                          stops: [0.18, 0.45, 0.72, 1.0],
                        ),
                        border: Border.all(color: const Color(0x30FFFFFF), width: 1),
                      ),
                    ),
                  ),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0x88000000),
                        blurRadius: 36 - absD * 6,
                        offset: Offset(-_smoothTiltX * 14, 18),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        MeluneArtwork(url: song.hdCoverUrl, size: coverSize, radius: 22),
                        // Dynamic acrylic specular light sweep driven by gravity
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment(sheenAlignX - 0.8, -1.0),
                                end: Alignment(sheenAlignX + 0.8, 1.0),
                                colors: const [
                                  Color(0x00FFFFFF),
                                  Color(0x2EFFFFFF),
                                  Color(0x00FFFFFF),
                                ],
                                stops: const [0.35, 0.50, 0.65],
                              ),
                            ),
                          ),
                        ),
                        // Fine luminous glass rim
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(
                                color: const Color(0x3DFFFFFF),
                                width: 0.9,
                              ),
                            ),
                          ),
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

  // ==================== MODE 2: PORTRAIT ARTWORK WALL (WITH 3D GRAVITY PARALLAX) ====================
  Widget _buildPortraitWallStage(BuildContext context, MeluneAppState app, List<Song> tracks) {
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

    final size = MediaQuery.sizeOf(context);
    final cols = size.width > size.height ? 5 : 3;

    return Transform(
      key: const ValueKey('portraitWall'),
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.001)
        ..translateByDouble(_smoothTiltX * 22, _smoothTiltY * 18, 0, 1.0)
        ..rotateY(_smoothTiltX * 0.10)
        ..rotateX(-_smoothTiltY * 0.08),
      child: GridView.builder(
        padding: EdgeInsets.fromLTRB(
          16,
          MediaQuery.paddingOf(context).top + 68,
          16,
          MediaQuery.paddingOf(context).bottom + 92,
        ),
        physics: const BouncingScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1,
        ),
        itemCount: unique.length,
        itemBuilder: (context, idx) {
          final song = unique[idx];
          final active = app.currentSong?.id == song.id;
          return AppleSpringTap(
            onTap: () {
              MeluneNativeSystem.instance.haptic('light');
              app.playQueue(unique, idx);
            },
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: active
                    ? Border.all(color: Colors.white, width: 2.2)
                    : Border.all(color: const Color(0x28FFFFFF), width: 0.7),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 16,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MeluneArtwork(url: song.hdCoverUrl, size: 180, radius: 15),
                    if (active)
                      Container(
                        color: const Color(0x48000000),
                        alignment: Alignment.center,
                        child: const AppleEqualizerWave(playing: true, size: 22),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ==================== MODE 3: FOLIA DESK CLOCK STAGE ====================
  Widget _buildClockStage(BuildContext context, MeluneAppState app, Song? song) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final hh = _now.hour.toString().padLeft(2, '0');
    final mm = _now.minute.toString().padLeft(2, '0');
    final ss = _now.second.toString().padLeft(2, '0');
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final dateStr = '${_now.month}月${_now.day}日 · ${weekdays[_now.weekday - 1]}';
    final lyricLine = _activeLyricText(app);

    return Center(
      key: const ValueKey('clock'),
      child: Transform.translate(
        offset: Offset(_smoothTiltX * 14, _smoothTiltY * 10),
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
                    style: TextStyle(
                      fontSize: isLandscape ? 112 : 92,
                      fontWeight: FontWeight.w200,
                      letterSpacing: -3.5,
                      height: 1.0,
                      color: const Color(0xF6FFFFFF),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    ss,
                    style: TextStyle(
                      fontSize: isLandscape ? 30 : 24,
                      fontWeight: FontWeight.w300,
                      color: const Color(0x99FFFFFF),
                    ),
                  ),
                ],
              ),
              if (song != null) ...[
                SizedBox(height: isLandscape ? 18 : 28),
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 8, 16, 8),
                  decoration: BoxDecoration(
                    color: const Color(0x28FFFFFF),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0x36FFFFFF), width: 0.7),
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
                  const SizedBox(height: 16),
                  Text(
                    lyricLine,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                      color: Color(0xE8FFFFFF),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ==================== MODE 4: CANVAS PALETTE MOSAIC ====================
  Widget _buildMosaicStage(BuildContext context, MeluneAppState app, Song? song) {
    final colors = app.fluidColors;
    final lyricLine = _activeLyricText(app);
    return Stack(
      key: const ValueKey('mosaic'),
      fit: StackFit.expand,
      children: [
        // Luminous palette tile mosaic reacting subtly to gravity
        Transform.translate(
          offset: Offset(_smoothTiltX * 16, _smoothTiltY * 14),
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.all(14),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
            ),
            itemCount: 28,
            itemBuilder: (_, i) {
              final c = colors[i % colors.length];
              final pulse = 0.22 + 0.14 * math.sin(i * 0.9 + _smoothTiltX * 2.5);
              return DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: c.withValues(alpha: pulse.clamp(0.10, 0.42)),
                  border: Border.all(color: const Color(0x22FFFFFF), width: 0.6),
                ),
              );
            },
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 30),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (song != null)
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x70000000),
                          blurRadius: 34,
                          offset: Offset(0, 14),
                        ),
                      ],
                    ),
                    child: MeluneArtwork(url: song.hdCoverUrl, size: 156, radius: 20),
                  ),
                const SizedBox(height: 22),
                Text(
                  lyricLine.isNotEmpty ? lyricLine : (song?.title ?? '弥音光影画布'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    height: 1.35,
                    letterSpacing: -0.4,
                    color: Colors.white,
                    shadows: [
                      Shadow(color: Color(0x66000000), blurRadius: 18),
                    ],
                  ),
                ),
                if (song != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    '${song.title} — ${song.artist}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xB8FFFFFF),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
