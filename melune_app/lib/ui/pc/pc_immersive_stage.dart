import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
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

/// Unified 6-Style Native PC Fullscreen Cinema Modes (ZERO "封面视界" wording or nested 2-row HUD!):
/// `双栏 | 纯歌词 | 黑胶 | 3D 画廊 | 时钟 | 画墙`
enum PcImmersiveMode {
  studio('stage.split', '双栏'),
  lyricsCenter('stage.lyricsCenter', '纯歌词'),
  vinyl('stage.vinyl', '黑胶'),
  coverFlow('stage.coverFlow', '3D 画廊'),
  standbyClock('stage.standbyClock', '时钟'),
  galleryWall('stage.galleryWall', '画墙');

  const PcImmersiveMode(this.i18nKey, this.fallbackLabel);
  final String i18nKey;
  final String fallbackLabel;

  String labelOf(BuildContext context) => context.tr(i18nKey, fallbackLabel);
}

/// Flagship 60/120fps PC Fullscreen Immersive Cinema Stage (`PcImmersiveStage`):
/// - ZERO 60Hz full-stage `setState`: spectrum & vinyl animation drive scoped `ValueNotifier<double>` inside `RepaintBoundary`!
/// - Unified single crystal-glass top switcher: `双栏 | 纯歌词 | 黑胶 | 3D 画廊 | 时钟 | 画墙`
/// - `纯歌词` mode strictly centered (`forceCenterAlign: true`) with compact top track pill
class PcImmersiveStage extends StatefulWidget {
  const PcImmersiveStage({
    super.key,
    required this.pc,
    required this.onClose,
    required this.onToggleFullscreen,
    this.isFullscreen = false,
    this.isActive = true,
    this.isTransitioning = false,
    this.initialMode = PcImmersiveMode.studio,
  });

  final PcWorkspaceState pc;
  final VoidCallback onClose;
  final VoidCallback onToggleFullscreen;
  final bool isFullscreen;
  final bool isActive;
  final bool isTransitioning;
  final PcImmersiveMode initialMode;

  @override
  State<PcImmersiveStage> createState() => _PcImmersiveStageState();
}

class _PcImmersiveStageState extends State<PcImmersiveStage>
    with SingleTickerProviderStateMixin {
  late PcImmersiveMode _mode = widget.initialMode;
  bool _hudVisible = true;
  Timer? _idleTimer;
  bool _scrubbing = false;
  double _scrubRatio = 0;
  int _lyricsLocateTrigger = 0;

  // Scoped clock notifier (ZERO top-level setState per frame -> locked 60/120fps on Windows!)
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  final ValueNotifier<double> _animClock = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _bumpHud();
  }

  void _syncTickerState(MeluneAppState? app) {
    final shouldRun = widget.isActive &&
        !widget.isTransitioning &&
        (app?.isPlaying ?? false) &&
        _mode == PcImmersiveMode.studio;
    if (shouldRun) {
      if (!_ticker.isActive) {
        _lastTick = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
      _lastTick = Duration.zero;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTickerState(MeluneAppScope.maybeOf(context));
  }

  @override
  void didUpdateWidget(covariant PcImmersiveStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _lyricsLocateTrigger++;
    }
    _syncTickerState(MeluneAppScope.maybeOf(context));
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.004, 0.05);
    _lastTick = elapsed;
    final app = MeluneAppScope.maybeOf(context);
    if (widget.isActive &&
        !widget.isTransitioning &&
        app != null &&
        app.isPlaying &&
        _mode == PcImmersiveMode.studio) {
      _animClock.value += dt;
    } else if (_ticker.isActive) {
      _ticker.stop();
      _lastTick = Duration.zero;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _animClock.dispose();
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

  CoverStudioMode? _mappedVisualMode(PcImmersiveMode mode) => switch (mode) {
        PcImmersiveMode.vinyl => CoverStudioMode.vinyl,
        PcImmersiveMode.coverFlow => CoverStudioMode.coverFlow,
        PcImmersiveMode.standbyClock => CoverStudioMode.standbyClock,
        PcImmersiveMode.galleryWall => CoverStudioMode.galleryWall,
        _ => null,
      };

  void _openStageContextMenu(BuildContext context, Offset globalPos, MeluneAppState app) {
    final song = app.currentSong;
    final bridge = DesktopWindowBridge.instance;
    final curLyric = app.liveLyricNotifier.value.trim();
    widget.pc.showContextMenu(
      PcContextMenuRequest(
        position: globalPos,
        items: [
          PcContextMenuItem(
            icon: app.isPlaying ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
            label: app.isPlaying ? '暂停播放' : '继续播放',
            onTap: () => unawaited(app.togglePlay()),
          ),
          PcContextMenuItem(
            icon: CupertinoIcons.forward_fill,
            label: '下一首',
            onTap: () => unawaited(app.nextTrack()),
          ),
          if (song != null)
            PcContextMenuItem(
              icon: app.isFavorite(song) ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
              label: app.isFavorite(song) ? '取消红心收藏' : '加入我喜欢的音乐',
              dividerAfter: true,
              onTap: () => unawaited(app.toggleFavorite(song)),
            ),
          PcContextMenuItem(
            icon: CupertinoIcons.sparkles,
            label: '切换下一沉浸视效（${_mode.labelOf(context)}）',
            onTap: () {
              final nextIdx = (_mode.index + 1) % PcImmersiveMode.values.length;
              setState(() => _mode = PcImmersiveMode.values[nextIdx]);
            },
          ),
          PcContextMenuItem(
            icon: CupertinoIcons.slider_horizontal_3,
            label: '音效与音质（${app.activeQuality.label}）',
            onTap: () => showAudioEffectSheet(context),
          ),
          PcContextMenuItem(
            icon: CupertinoIcons.textformat,
            label: '歌词工坊与净化',
            onTap: () => showLyricWorkshopSheet(context),
          ),
          if (curLyric.isNotEmpty)
            PcContextMenuItem(
              icon: CupertinoIcons.doc_on_doc,
              label: '复制当前句歌词',
              dividerAfter: true,
              onTap: () {
                Clipboard.setData(ClipboardData(text: curLyric));
                app.showToast('已复制当前句歌词');
              },
            ),
          PcContextMenuItem(
            icon: CupertinoIcons.captions_bubble,
            label: bridge.desktopLyricsVisible.value ? '关闭桌面悬浮歌词' : '开启桌面悬浮歌词',
            onTap: () {
              final next = !bridge.desktopLyricsVisible.value;
              unawaited(
                bridge.setDesktopLyrics(
                  visible: next,
                  line: curLyric.isNotEmpty ? curLyric : (song?.title ?? '弥音 · MELUNE'),
                  subLine: song?.artist ?? '',
                ),
              );
            },
          ),
          PcContextMenuItem(
            icon: CupertinoIcons.chevron_down,
            label: '退出全屏大屏',
            onTap: widget.onClose,
          ),
        ],
      ),
    );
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
    final visualMode = _mappedVisualMode(_mode);

    return AppleInlineGlassScope(
      inline: true,
      child: MouseRegion(
        onHover: (_) => _bumpHud(),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _bumpHud,
          onSecondaryTapUp: (d) => _openStageContextMenu(context, d.globalPosition, app),
          child: Stack(
            key: const ValueKey('pc_immersive_stage'),
            fit: StackFit.expand,
            children: [
              // Living GLSL Multi-Blob Silk Backdrop (paused during slide transition for locked 120fps!)
              RepaintBoundary(
                child: MeluneFluidBackdrop(
                  colors: app.fluidColors,
                  animate: !widget.isTransitioning && app.isPlaying,
                ),
              ),
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.center,
                    radius: 1.15,
                    colors: [
                      Color(0x3005070E),
                      Color(0x6605070E),
                    ],
                  ),
                ),
              ),
            ),

            // Active Stage Body (snappy 190ms crossfade across all 6 unified native modes)
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 190),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeIn,
              child: visualMode != null
                  ? CoverStudioStage(
                      key: ValueKey('pc_visual_${visualMode.name}'),
                      showChrome: false,
                      showBottomControls: true,
                      hudVisible: _hudVisible,
                      onInteraction: _bumpHud,
                      embeddedLandscape: true,
                      controlledMode: visualMode,
                      onModeChanged: (next) {
                        final target = switch (next) {
                          CoverStudioMode.vinyl => PcImmersiveMode.vinyl,
                          CoverStudioMode.coverFlow => PcImmersiveMode.coverFlow,
                          CoverStudioMode.standbyClock =>
                            PcImmersiveMode.standbyClock,
                          CoverStudioMode.galleryWall =>
                            PcImmersiveMode.galleryWall,
                        };
                        setState(() => _mode = target);
                      },
                      onExit: () => setState(() => _mode = PcImmersiveMode.studio),
                    )
                  : (_mode == PcImmersiveMode.lyricsCenter
                      ? _buildLyricsCenterStage(context, app, song)
                      : _buildStudioSplitStage(context, app, song, haloColor)),
            ),

            // Unified Auto-Hiding Single-Row Crisp White-Active Frosted Top Bar (1:1 v2.9.1!)
            Positioned(
              left: 26,
              right: 26,
              top: 18,
              child: AnimatedOpacity(
                opacity: _hudVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                child: IgnorePointer(
                  ignoring: !_hudVisible,
                  child: Row(
                    children: [
                      AppleGlassPillButton(
                        icon: CupertinoIcons.chevron_down,
                        label: context.tr('pc.exitStage', '退出舞台'),
                        onArtwork: true,
                        height: 36,
                        horizontalPadding: 14,
                        fontSize: 12.5,
                        onTap: widget.onClose,
                      ),
                      const Spacer(),
                      // Single Crisp Frosted White-Active 6-Style Switcher Capsule
                      Container(
                        key: const ValueKey('pc_stage_mode_bar'),
                        padding: const EdgeInsets.all(3.5),
                        decoration: BoxDecoration(
                          color: const Color(0x5210131E),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: const Color(0x2EFFFFFF),
                            width: 0.9,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x40000000),
                              blurRadius: 20,
                              offset: Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final m in PcImmersiveMode.values)
                              MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  onTap: () {
                                    _bumpHud();
                                    setState(() {
                                      _mode = m;
                                      if (m == PcImmersiveMode.studio ||
                                          m == PcImmersiveMode.lyricsCenter) {
                                        _lyricsLocateTrigger++;
                                      }
                                    });
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    curve: Curves.easeOutCubic,
                                    height: 30,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: _mode == m
                                          ? const Color(0xFFFFFFFF)
                                          : const Color(0x00000000),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      m.labelOf(context),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: _mode == m
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: _mode == m
                                            ? const Color(0xFF10131E)
                                            : const Color(0xCCFFFFFF),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      // Right Utility Controls: Desktop Lyrics `词`, AudioFX, Lyric Workshop, Comments, Fullscreen
                      ValueListenableBuilder<bool>(
                        valueListenable: bridge.desktopLyricsVisible,
                        builder: (_, vis, _) => AppleGlassPillButton(
                          label: context.tr('pc.floatingLyricShort', '词'),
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

            // Unified Auto-Hiding Bottom Transport HUD (Studio & Centered Lyrics only; visual stages render their own studio-matched controls!)
            if (visualMode == null)
              Positioned(
                left: 48,
                right: 48,
                bottom: 20,
                child: AnimatedOpacity(
                opacity: _hudVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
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
      ),
    );
  }

  // ==================== MODE 1: STUDIO 2-COLUMN + SCOPED SPECTRUM ====================
  Widget _buildStudioSplitStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color haloColor,
  ) {
    return Padding(
      key: const ValueKey('pc_stage_studio'),
      padding: const EdgeInsets.fromLTRB(56, 76, 56, 114),
      child: Row(
        children: [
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
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: haloColor.withValues(alpha: 0.34),
                              blurRadius: 52,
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
                            song?.title ?? context.tr('common.waitingPlay', '弥音 · 等待播放'),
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
                          // Isolated 60fps RepaintBoundary Spectrum Visualizer (ZERO parent rebuilds!)
                          RepaintBoundary(
                            child: ValueListenableBuilder<double>(
                              valueListenable: _animClock,
                              builder: (_, t, _) => _PcAudioSpectrumVisualizer(
                                phase: t * 4.2,
                                playing: app.isPlaying,
                                color: haloColor,
                                width: math.min(coverDim, 240),
                                height: 28,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          AppleQualityBadge(
                            label: app.audioSpec.displayLabel.isNotEmpty
                                ? app.audioSpec.displayLabel
                                : app.activeQuality.label,
                            onArtwork: true,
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
          Expanded(
            flex: 58,
            child: KrcLyricsView(
              onSeekMs: (ms) => app.seekTo(ms),
              horizontalPadding: 20,
              bottomPadding: 56,
              fontSizeOverride: 27.0,
              locateTrigger: _lyricsLocateTrigger,
            ),
          ),
        ],
      ),
    );
  }

  // ==================== MODE 2: STRICTLY CENTERED PURE LYRICS ====================
  Widget _buildLyricsCenterStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
  ) {
    return Padding(
      key: const ValueKey('pc_stage_lyrics_center'),
      padding: const EdgeInsets.fromLTRB(56, 74, 56, 114),
      child: Column(
        children: [
          if (song != null) ...[
            Container(
              padding: const EdgeInsets.fromLTRB(7, 5, 14, 5),
              decoration: BoxDecoration(
                color: const Color(0x26FFFFFF),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0x34FFFFFF), width: 0.75),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MeluneArtwork(
                    url: app.activeDisplayCoverUrl,
                    size: 26,
                    radius: 7,
                  ),
                  const SizedBox(width: 9),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: Text(
                      '${song.title}  ·  ${song.artist}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xEBFFFFFF),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: KrcLyricsView(
                  onSeekMs: (ms) => app.seekTo(ms),
                  horizontalPadding: 28,
                  bottomPadding: 56,
                  fontSizeOverride: 30.0,
                  forceCenterAlign: true,
                  locateTrigger: _lyricsLocateTrigger,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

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
