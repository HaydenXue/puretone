import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/cover_studio_stage.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';

enum _PcImmersiveMode { split, lyricsCenter, coverStudio }

/// 1:1 Flutter native port of original MELUNE PC `DesktopImmersiveStage.vue`:
/// - Dynamic multi-blob GLSL fluid backdrop
/// - 3 desktop cinema modes: `双栏舞台` (big artwork + giant lyrics), `纯歌词居中`, and built-in `封面视界`
/// - 3-second mouse-idle HUD auto-hide + `Esc` to exit
class PcImmersiveStage extends StatefulWidget {
  const PcImmersiveStage({
    super.key,
    required this.pc,
    required this.onClose,
    required this.onToggleFullscreen,
    this.isFullscreen = false,
  });

  final PcWorkspaceState pc;
  final VoidCallback onClose;
  final VoidCallback onToggleFullscreen;
  final bool isFullscreen;

  @override
  State<PcImmersiveStage> createState() => _PcImmersiveStageState();
}

class _PcImmersiveStageState extends State<PcImmersiveStage> {
  _PcImmersiveMode _mode = _PcImmersiveMode.split;
  bool _hudVisible = true;
  Timer? _idleTimer;
  bool _scrubbing = false;
  double _scrubRatio = 0;

  @override
  void initState() {
    super.initState();
    _bumpHud();
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  void _bumpHud() {
    if (!_hudVisible) setState(() => _hudVisible = true);
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_scrubbing) {
        setState(() => _hudVisible = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;

    if (_mode == _PcImmersiveMode.coverStudio) {
      return CoverStudioStage(
        embeddedLandscape: true,
        onExit: () => setState(() => _mode = _PcImmersiveMode.split),
      );
    }

    return MouseRegion(
      onHover: (_) => _bumpHud(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _bumpHud,
        child: Stack(
          key: const ValueKey('pc_immersive_stage'),
          fit: StackFit.expand,
          children: [
            MeluneFluidBackdrop(
              colors: app.fluidColors,
              animate: app.isPlaying,
            ),
            const IgnorePointer(
              child: ColoredBox(color: Color(0x5205060B)),
            ),

            // Main Stage Body
            Padding(
              padding: const EdgeInsets.fromLTRB(56, 76, 56, 108),
              child: _mode == _PcImmersiveMode.lyricsCenter
                  ? Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: KrcLyricsView(
                          onSeekMs: (ms) => app.seekTo(ms),
                          horizontalPadding: 24,
                          bottomPadding: 48,
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        // Left: Large Cover + Identity
                        Expanded(
                          flex: 42,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(24),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0x70000000),
                                      blurRadius: 42,
                                      spreadRadius: -6,
                                      offset: const Offset(0, 18),
                                    ),
                                  ],
                                ),
                                child: MeluneArtwork(
                                  url: app.activeDisplayCoverUrl,
                                  size: 320,
                                  radius: 24,
                                ),
                              ),
                              const SizedBox(height: 26),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 340),
                                child: Column(
                                  children: [
                                    Text(
                                      song?.title ?? '弥音 · 等待播放',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 24,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFFFFFFFF),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '${song?.artist ?? ''}${(song?.album ?? '').isNotEmpty ? ' · ${song!.album}' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        color: Color(0xBFFFFFFF),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 48),
                        // Right: Giant 120Hz Word-by-Word Lyrics
                        Expanded(
                          flex: 58,
                          child: KrcLyricsView(
                            onSeekMs: (ms) => app.seekTo(ms),
                            horizontalPadding: 18,
                            bottomPadding: 56,
                          ),
                        ),
                      ],
                    ),
            ),

            // Auto-hiding Top HUD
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
                        label: '退出沉浸舞台',
                        onArtwork: true,
                        height: 36,
                        horizontalPadding: 14,
                        fontSize: 12.5,
                        onTap: widget.onClose,
                      ),
                      const Spacer(),
                      AppleGlassPillButton(
                        label: '双栏舞台',
                        active: _mode == _PcImmersiveMode.split,
                        onArtwork: true,
                        height: 34,
                        horizontalPadding: 13,
                        fontSize: 12,
                        onTap: () => setState(() => _mode = _PcImmersiveMode.split),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        label: '纯歌词',
                        active: _mode == _PcImmersiveMode.lyricsCenter,
                        onArtwork: true,
                        height: 34,
                        horizontalPadding: 13,
                        fontSize: 12,
                        onTap: () => setState(() => _mode = _PcImmersiveMode.lyricsCenter),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        icon: CupertinoIcons.cube_fill,
                        label: '封面视界',
                        onArtwork: true,
                        height: 34,
                        horizontalPadding: 13,
                        fontSize: 12,
                        onTap: () => setState(() => _mode = _PcImmersiveMode.coverStudio),
                      ),
                      const SizedBox(width: 12),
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

            // Auto-hiding Bottom Transport HUD
            Positioned(
              left: 48,
              right: 48,
              bottom: 24,
              child: AnimatedOpacity(
                opacity: _hudVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 240),
                child: IgnorePointer(
                  ignoring: !_hudVisible,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ValueListenableBuilder<int>(
                            valueListenable: app.positionMsNotifier,
                            builder: (context, posMs, _) {
                              final curMs = _scrubbing ? (durMs * _scrubRatio).round() : posMs;
                              final ratio = durMs > 0 ? (curMs / durMs).clamp(0.0, 1.0) : 0.0;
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
                                        color: Color(0xB3FFFFFF),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: AppleScrubber(
                                      ratio: ratio,
                                      climaxStartRatio: hasClimax ? climax.startMs / durMs : null,
                                      climaxEndRatio: hasClimax ? climax.endMs / durMs : null,
                                      onChanged: (v) {
                                        _bumpHud();
                                        setState(() {
                                          _scrubbing = true;
                                          _scrubRatio = v;
                                        });
                                      },
                                      onChangeEnd: (v) {
                                        setState(() => _scrubbing = false);
                                        if (durMs > 0) app.seekTo((durMs * v).round());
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
                                        color: Color(0xB3FFFFFF),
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
}
