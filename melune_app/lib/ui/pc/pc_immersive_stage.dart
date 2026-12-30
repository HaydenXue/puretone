import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/cover_studio_stage.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/comments_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_workshop_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';

enum PcImmersiveMode {
  studio('工作室双栏'),
  vinyl('黑胶舞台'),
  lyricsCenter('纯歌词'),
  coverStudio('封面视界');

  const PcImmersiveMode(this.label);
  final String label;
}

/// Flagship 4-Mode PC Fullscreen Immersive Stage (`PcImmersiveStage`):
/// 1. `studio`       — Apple Music macOS 2-column stage + luminous cover breathing halo + 16-band live spectrum visualizer + crisp giant lyrics
/// 2. `vinyl`        — Realistic spinning micro-groove vinyl platter + pivoting brushed-metal tonearm + crisp giant lyrics
/// 3. `lyricsCenter` — Centered editorial giant word-by-word lyrics
/// 4. `coverStudio`  — Single-HUD embedded 4-mode `CoverStudioStage(showChrome: false)` (ZERO double HUD!)
///
/// Unified auto-hiding top/bottom LiquidGlass HUD with Desktop Lyrics `词`, AudioFX, Lyric Workshop, Comments & Fullscreen controls.
class PcImmersiveStage extends StatefulWidget {
  const PcImmersiveStage({
    super.key,
    required this.pc,
    required this.onClose,
    required this.onToggleFullscreen,
    this.isFullscreen = false,
    this.initialMode = PcImmersiveMode.studio,
  });

  final PcWorkspaceState pc;
  final VoidCallback onClose;
  final VoidCallback onToggleFullscreen;
  final bool isFullscreen;
  final PcImmersiveMode initialMode;

  @override
  State<PcImmersiveStage> createState() => _PcImmersiveStageState();
}

class _PcImmersiveStageState extends State<PcImmersiveStage>
    with SingleTickerProviderStateMixin {
  late PcImmersiveMode _mode = widget.initialMode;
  CoverStudioMode _coverStudioMode = CoverStudioMode.coverFlow;
  bool _hudVisible = true;
  Timer? _idleTimer;
  bool _scrubbing = false;
  double _scrubRatio = 0;

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  double _animPhase = 0;
  double _vinylAngle = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _bumpHud();
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.004, 0.05);
    _lastTick = elapsed;
    final app = MeluneAppScope.maybeOf(context);
    if (app != null && app.isPlaying) {
      _animPhase += dt * 4.2;
      _vinylAngle = (_vinylAngle + dt * 0.56) % (math.pi * 2);
      if (_mode == PcImmersiveMode.studio || _mode == PcImmersiveMode.vinyl) {
        if (mounted) setState(() {});
      }
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _idleTimer?.cancel();
    super.dispose();
  }

  void _bumpHud() {
    if (!_hudVisible) setState(() => _hudVisible = true);
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(milliseconds: 3600), () {
      if (mounted && !_scrubbing) {
        setState(() => _hudVisible = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final bridge = DesktopWindowBridge.instance;
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;
    final haloColor = app.fluidColors.isNotEmpty
        ? app.fluidColors.first
        : const Color(0xFF6B96FF);

    return MouseRegion(
      onHover: (_) => _bumpHud(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _bumpHud,
        child: Stack(
          key: const ValueKey('pc_immersive_stage'),
          fit: StackFit.expand,
          children: [
            // Living GLSL Multi-Blob Silk Backdrop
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
                    radius: 1.15,
                    colors: [
                      Color(0x3805070E),
                      Color(0x6E05070E),
                    ],
                  ),
                ),
              ),
            ),

            // Active Stage Body (smooth crossfade between 4 flagship desktop stages)
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: switch (_mode) {
                PcImmersiveMode.studio =>
                  _buildStudioSplitStage(context, app, song, haloColor),
                PcImmersiveMode.vinyl =>
                  _buildVinylStage(context, app, song, haloColor),
                PcImmersiveMode.lyricsCenter =>
                  _buildLyricsCenterStage(context, app),
                PcImmersiveMode.coverStudio => CoverStudioStage(
                    key: const ValueKey('pc_embedded_cover_studio'),
                    showChrome: false,
                    embeddedLandscape: true,
                    controlledMode: _coverStudioMode,
                    onModeChanged: (next) =>
                        setState(() => _coverStudioMode = next),
                    onExit: () => setState(() => _mode = PcImmersiveMode.studio),
                  ),
              },
            ),

            // Unified Auto-Hiding Top LiquidGlass HUD (ZERO duplicate HUD!)
            Positioned(
              left: 28,
              right: 28,
              top: 20,
              child: AnimatedOpacity(
                opacity: _hudVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 240),
                child: IgnorePointer(
                  ignoring: !_hudVisible,
                  child: Row(
                    children: [
                      AppleGlassPillButton(
                        icon: CupertinoIcons.chevron_down,
                        label: '退出舞台',
                        onArtwork: true,
                        height: 36,
                        horizontalPadding: 14,
                        fontSize: 12.5,
                        onTap: widget.onClose,
                      ),
                      const SizedBox(width: 14),
                      // Sub-mode pills when Cover Studio is active
                      if (_mode == PcImmersiveMode.coverStudio)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final sub in CoverStudioMode.values) ...[
                              AppleGlassPillButton(
                                label: sub.label,
                                active: _coverStudioMode == sub,
                                onArtwork: true,
                                height: 32,
                                horizontalPadding: 11,
                                fontSize: 11.5,
                                onTap: () {
                                  _bumpHud();
                                  setState(() => _coverStudioMode = sub);
                                },
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      const Spacer(),
                      // 4 Primary Desktop Cinema Modes
                      for (final m in PcImmersiveMode.values) ...[
                        AppleGlassPillButton(
                          label: m.label,
                          active: _mode == m,
                          onArtwork: true,
                          height: 34,
                          horizontalPadding: 13,
                          fontSize: 12,
                          onTap: () {
                            _bumpHud();
                            setState(() => _mode = m);
                          },
                        ),
                        const SizedBox(width: 7),
                      ],
                      const SizedBox(width: 8),
                      // Desktop Floating Lyrics Toggle
                      ValueListenableBuilder<bool>(
                        valueListenable: bridge.desktopLyricsVisible,
                        builder: (_, vis, _) => AppleGlassPillButton(
                          label: '词',
                          active: vis,
                          onArtwork: true,
                          height: 34,
                          horizontalPadding: 11,
                          fontSize: 12,
                          onTap: () {
                            _bumpHud();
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
                          },
                        ),
                      ),
                      const SizedBox(width: 7),
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.slider_horizontal_3,
                        size: 36,
                        iconSize: 15.5,
                        onArtwork: true,
                        onTap: () {
                          _bumpHud();
                          showAudioEffectSheet(context);
                        },
                      ),
                      const SizedBox(width: 7),
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.textformat,
                        size: 36,
                        iconSize: 15.5,
                        onArtwork: true,
                        onTap: () {
                          _bumpHud();
                          showLyricWorkshopSheet(context);
                        },
                      ),
                      if (song != null) ...[
                        const SizedBox(width: 7),
                        AppleGlassCircleButton(
                          icon: CupertinoIcons.bubble_left,
                          size: 36,
                          iconSize: 15.5,
                          onArtwork: true,
                          onTap: () {
                            _bumpHud();
                            showCommentsSheet(context, song);
                          },
                        ),
                      ],
                      const SizedBox(width: 7),
                      AppleGlassCircleButton(
                        icon: widget.isFullscreen
                            ? CupertinoIcons.fullscreen_exit
                            : CupertinoIcons.fullscreen,
                        size: 36,
                        iconSize: 16,
                        onArtwork: true,
                        onTap: widget.onToggleFullscreen,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Unified Auto-Hiding Bottom Transport HUD
            Positioned(
              left: 48,
              right: 48,
              bottom: 22,
              child: AnimatedOpacity(
                opacity: _hudVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 240),
                child: IgnorePointer(
                  ignoring: !_hudVisible,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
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
                              return Row(
                                children: [
                                  SizedBox(
                                    width: 44,
                                    child: Text(
                                      formatClockMs(curMs),
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                        color: Color(0xBDFFFFFF),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: AppleScrubber(
                                      ratio: ratio,
                                      climaxStartRatio: hasClimax
                                          ? climax.startMs / durMs
                                          : null,
                                      climaxEndRatio: hasClimax
                                          ? climax.endMs / durMs
                                          : null,
                                      onChanged: (v) {
                                        _bumpHud();
                                        setState(() {
                                          _scrubbing = true;
                                          _scrubRatio = v;
                                        });
                                      },
                                      onChangeEnd: (v) {
                                        setState(() => _scrubbing = false);
                                        if (durMs > 0) {
                                          app.seekTo((durMs * v).round());
                                        }
                                      },
                                    ),
                                  ),
                                  SizedBox(
                                    width: 44,
                                    child: Text(
                                      formatClockMs(durMs),
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                        color: Color(0xBDFFFFFF),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AppleGlassCircleButton(
                                icon: app.playMode == PlayMode.shuffle
                                    ? CupertinoIcons.shuffle
                                    : (app.playMode == PlayMode.repeatOne
                                        ? CupertinoIcons.repeat_1
                                        : CupertinoIcons.repeat),
                                size: 36,
                                iconSize: 16,
                                onArtwork: true,
                                onTap: app.cyclePlayMode,
                              ),
                              const SizedBox(width: 18),
                              AppleGlassCircleButton(
                                icon: CupertinoIcons.backward_fill,
                                size: 42,
                                iconSize: 18,
                                onArtwork: true,
                                onTap: app.previousTrack,
                              ),
                              const SizedBox(width: 18),
                              AppleGlassCircleButton(
                                icon: app.isPlaying
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                size: 54,
                                iconSize: 24,
                                onArtwork: true,
                                active: true,
                                onTap: app.togglePlay,
                              ),
                              const SizedBox(width: 18),
                              AppleGlassCircleButton(
                                icon: CupertinoIcons.forward_fill,
                                size: 42,
                                iconSize: 18,
                                onArtwork: true,
                                onTap: app.nextTrack,
                              ),
                              const SizedBox(width: 18),
                              AppleGlassCircleButton(
                                icon: app.isFavorite(song)
                                    ? CupertinoIcons.heart_fill
                                    : CupertinoIcons.heart,
                                size: 36,
                                iconSize: 17,
                                onArtwork: true,
                                iconColor: app.isFavorite(song)
                                    ? const Color(0xFFFF375F)
                                    : const Color(0xFFFFFFFF),
                                onTap: () {
                                  if (song != null) app.toggleFavorite(song);
                                },
                              ),
                            ],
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
    );
  }

  // ==================== MODE 1: STUDIO 2-COLUMN + BREATHING AURA + 16-BAND SPECTRUM ====================
  Widget _buildStudioSplitStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color haloColor,
  ) {
    final breath = app.isPlaying ? (0.5 + 0.5 * math.sin(_animPhase * 0.45)) : 0.2;
    return Padding(
      key: const ValueKey('pc_stage_studio'),
      padding: const EdgeInsets.fromLTRB(56, 76, 56, 114),
      child: Row(
        children: [
          // Left 42%: Luminous Artwork + 16-Band Spectrum + Track Identity
          Expanded(
            flex: 42,
            child: LayoutBuilder(
              builder: (_, box) {
                final coverDim =
                    math.min(box.maxWidth * 0.72, box.maxHeight * 0.56).clamp(180.0, 326.0);
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedScale(
                      scale: app.isPlaying ? 1.0 : 0.94,
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeOutCubic,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: haloColor.withValues(
                                alpha: 0.22 + 0.16 * breath,
                              ),
                              blurRadius: 48 + 18 * breath,
                              spreadRadius: 2,
                              offset: const Offset(0, 14),
                            ),
                            const BoxShadow(
                              color: Color(0x88000000),
                              blurRadius: 40,
                              spreadRadius: -4,
                              offset: Offset(0, 22),
                            ),
                          ],
                        ),
                        child: MeluneArtwork(
                          url: app.activeDisplayCoverUrl,
                          size: coverDim,
                          radius: 24,
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Column(
                        children: [
                          Text(
                            song?.title ?? '弥音 · 等待播放',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                              color: Color(0xFFFFFFFF),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            song == null
                                ? 'MELUNE STUDIO'
                                : '${song.artist}${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15,
                              color: Color(0xBDFFFFFF),
                            ),
                          ),
                          const SizedBox(height: 14),
                          // 16-Band Luminous Audio Spectrum Visualizer
                          _PcAudioSpectrumVisualizer(
                            phase: _animPhase,
                            playing: app.isPlaying,
                            color: haloColor,
                            width: math.min(coverDim, 240),
                            height: 28,
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x22FFFFFF),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: const Color(0x32FFFFFF),
                                width: 0.7,
                              ),
                            ),
                            child: Text(
                              app.audioSpec.displayLabel.isNotEmpty
                                  ? app.audioSpec.displayLabel
                                  : app.activeQuality.label,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                                color: Color(0xE0FFFFFF),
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
          const SizedBox(width: 48),
          // Right 58%: Giant Anti-Mosaic Word-by-Word Lyrics
          Expanded(
            flex: 58,
            child: KrcLyricsView(
              onSeekMs: (ms) => app.seekTo(ms),
              horizontalPadding: 20,
              bottomPadding: 56,
              fontSizeOverride: 27.0,
            ),
          ),
        ],
      ),
    );
  }

  // ==================== MODE 2: REALISTIC SPINNING VINYL + TONEARM + LYRICS ====================
  Widget _buildVinylStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color haloColor,
  ) {
    return Padding(
      key: const ValueKey('pc_stage_vinyl'),
      padding: const EdgeInsets.fromLTRB(56, 76, 56, 114),
      child: Row(
        children: [
          Expanded(
            flex: 45,
            child: LayoutBuilder(
              builder: (_, box) {
                final platterSize =
                    math.min(box.maxWidth * 0.76, box.maxHeight * 0.62).clamp(210.0, 340.0);
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    RealisticVinylTurntable(
                      coverUrl: app.activeDisplayCoverUrl,
                      angle: _vinylAngle,
                      isPlaying: app.isPlaying,
                      size: platterSize,
                      glowColor: haloColor,
                    ),
                    const SizedBox(height: 24),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Column(
                        children: [
                          Text(
                            song?.title ?? '弥音 · 黑胶舞台',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.45,
                              color: Color(0xFFFFFFFF),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            song == null
                                ? '33⅓ RPM HI-FI TURNTABLE'
                                : '${song.artist}${song.album.isNotEmpty ? ' · ${song.album}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14.5,
                              color: Color(0xBDFFFFFF),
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
          const SizedBox(width: 44),
          Expanded(
            flex: 55,
            child: KrcLyricsView(
              onSeekMs: (ms) => app.seekTo(ms),
              horizontalPadding: 20,
              bottomPadding: 56,
              fontSizeOverride: 27.0,
            ),
          ),
        ],
      ),
    );
  }

  // ==================== MODE 3: PURE CENTERED GIANT LYRICS ====================
  Widget _buildLyricsCenterStage(BuildContext context, MeluneAppState app) {
    return Padding(
      key: const ValueKey('pc_stage_lyrics_center'),
      padding: const EdgeInsets.fromLTRB(56, 76, 56, 114),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: KrcLyricsView(
            onSeekMs: (ms) => app.seekTo(ms),
            horizontalPadding: 26,
            bottomPadding: 56,
            fontSizeOverride: 30.0,
          ),
        ),
      ),
    );
  }
}

/// 16-Band Luminous Audio Spectrum Visualizer (harmonic multi-sine envelope with album glow).
class _PcAudioSpectrumVisualizer extends StatelessWidget {
  const _PcAudioSpectrumVisualizer({
    required this.phase,
    required this.playing,
    required this.color,
    required this.width,
    required this.height,
  });

  final double phase;
  final bool playing;
  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _SpectrumPainter(
          phase: phase,
          playing: playing,
          accent: color,
        ),
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  const _SpectrumPainter({
    required this.phase,
    required this.playing,
    required this.accent,
  });

  final double phase;
  final bool playing;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 16;
    final gap = 5.0;
    final barW = ((size.width - gap * (bars - 1)) / bars).clamp(3.0, 10.0);
    final totalW = bars * barW + (bars - 1) * gap;
    final startX = (size.width - totalW) / 2;

    for (var i = 0; i < bars; i++) {
      final norm = i / (bars - 1);
      // Symmetric musical bell curve strongest in mid-bass & vocal fundamentals
      final centerWeight = 0.55 + 0.45 * math.sin(norm * math.pi);
      final raw = playing
          ? (0.28 +
              0.38 * (0.5 + 0.5 * math.sin(phase * 1.15 + i * 0.72)) +
              0.34 * (0.5 + 0.5 * math.cos(phase * 1.92 - i * 1.18)))
          : 0.16;
      final barH = (size.height * raw * centerWeight).clamp(4.0, size.height);
      final x = startX + i * (barW + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, (size.height - barH) / 2, barW, barH),
        Radius.circular(barW / 2),
      );
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xF0FFFFFF),
            Color.lerp(const Color(0xCCFFFFFF), accent, 0.45)!,
          ],
        ).createShader(rect.outerRect);
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.playing != playing ||
      oldDelegate.accent != accent;
}
