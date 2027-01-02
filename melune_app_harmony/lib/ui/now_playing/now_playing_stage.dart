import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/cover_studio_stage.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/sheets/artist_picker_sheet.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/comments_sheet.dart';
import 'package:melune_v3/ui/sheets/dlna_cast_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_workshop_sheet.dart';
import 'package:melune_v3/ui/sheets/output_device_hub_sheet.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

enum _StageMode { cover, lyrics, queue }

/// Flagship Apple Music iOS 26 / 27 Full-Screen NowPlaying Stage:
/// - Transparent pull-down reveal (dynamic dim scrim + rounded corners + gentle scale, ZERO black screen!)
/// - Pure portrait Apple Music stage (NO portrait Cover Studio — optional subtle 60Hz 3D gravity micro-tilt!)
/// - Classic Apple Music / Coda 2-Column Landscape Studio + permanently built-in Cover Studio (4 modes)
/// - Hardware-sensor Auto-Landscape (works even with system auto-rotate OFF) + manual rotate toggle!
class NowPlayingStage extends StatefulWidget {
  const NowPlayingStage({
    super.key,
    required this.onDismiss,
    this.initialTab = 0,
  });
  final VoidCallback onDismiss;
  final int initialTab;

  @override
  State<NowPlayingStage> createState() => _NowPlayingStageState();
}

class _NowPlayingStageState extends State<NowPlayingStage>
    with TickerProviderStateMixin {
  late _StageMode _mode = switch (widget.initialTab) {
    1 => _StageMode.lyrics,
    2 => _StageMode.queue,
    _ => _StageMode.cover,
  };
  _StageMode _lastSecondaryMode = _StageMode.lyrics;
  late final AnimationController _modeMorphCtrl = AnimationController(
    vsync: this,
    value: widget.initialTab == 0 ? 0.0 : 1.0,
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 300),
  );
  // Crisp symmetric Apple critically-damped feel in BOTH shrink (0->1) and expand (1->0) directions!
  // (No expo dead-tail; identical 300ms snappy deceleration on both shrink and expand.)
  late final Animation<double> _modeMorphCurve = CurvedAnimation(
    parent: _modeMorphCtrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutCubic.flipped,
  );
  // Smooth play/pause cover scale controller (0.0 = paused 0.91x, 1.0 = playing 1.0x)
  late final AnimationController _playScaleCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1.0,
  );
  late final Animation<double> _playScaleCurve = CurvedAnimation(
    parent: _playScaleCtrl,
    curve: Curves.easeOutCubic,
  );
  bool _landscapeRightQueue = false;
  bool _landscapeHudVisible = true;
  Timer? _landscapeHudTimer;
  bool _lyricsImmersive = false;
  Timer? _lyricsHudTimer;
  bool _immersiveStatusHidden = false;
  int _lyricsLocateTrigger = 0;
  bool _lastIsPlaying = false;
  bool _scrubbing = false;
  double _scrubRatio = 0;
  double _dragOffsetY = 0;
  double _coverSwipeX = 0;
  bool _coverPreviewOpen = false;

  // Hardware gravity listener for:
  // 1. Subtle 60Hz 3D cover parallax micro-tilt in portrait (when `gravity3dParallax == true`)
  // 2. Sensor-driven Auto-Landscape in NowPlaying (works without enabling Android system auto-rotate!)
  StreamSubscription<({double gx, double gy, double gz})>? _gravitySub;
  final ValueNotifier<({double rx, double ry})> _coverTiltNotifier =
      ValueNotifier<({double rx, double ry})>((rx: 0.0, ry: 0.0));
  bool _forcedLandscapeManual = false;
  bool _orientationOverriddenByStage = false;
  String _lastSensorOrientTarget = 'portrait';
  int _sensorOrientCandidateSinceMs = 0;
  String _savedUserOrientationLock = 'auto';

  @override
  void initState() {
    super.initState();
    _gravitySub = MeluneNativeSystem.instance.gravityStream.listen(_onGravitySample);
  }

  void _onGravitySample(({double gx, double gy, double gz}) g) {
    if (!mounted) return;
    final app = MeluneAppScope.maybeOf(context);
    if (app == null) return;

    // 1. Subtle 60Hz 3D cover micro-tilt (zero widget-tree setState — pure ValueNotifier!)
    if (app.gravity3dParallax && !app.lowEndGpuGuard && _mode == _StageMode.cover) {
      final targetRy = (-g.gx / 9.81).clamp(-1.0, 1.0) * 0.11;
      final targetRx = ((g.gy - 6.2) / 9.81).clamp(-1.0, 1.0) * 0.09;
      final cur = _coverTiltNotifier.value;
      final nextRx = cur.rx + (targetRx - cur.rx) * 0.18;
      final nextRy = cur.ry + (targetRy - cur.ry) * 0.18;
      if ((nextRx - cur.rx).abs() > 0.001 || (nextRy - cur.ry).abs() > 0.001) {
        _coverTiltNotifier.value = (rx: nextRx, ry: nextRy);
      }
    } else if (_coverTiltNotifier.value.rx != 0 || _coverTiltNotifier.value.ry != 0) {
      _coverTiltNotifier.value = (rx: 0.0, ry: 0.0);
    }

    // 2. Hardware-sensor Auto-Landscape (works even when Android system auto-rotate is OFF!)
    if (!app.autoLandscapeNowPlaying || _forcedLandscapeManual) return;
    final size = MediaQuery.sizeOf(context);
    if (size.shortestSide >= 560) return; // Tablet / Desktop already manages its own orientation
    final absX = g.gx.abs();
    final absY = g.gy.abs();
    final desired = absX > 7.2 && absY < 4.5
        ? 'landscape'
        : (absY > 7.2 && absX < 4.5 ? 'portrait' : _lastSensorOrientTarget);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (desired != _lastSensorOrientTarget) {
      if (_sensorOrientCandidateSinceMs == 0) {
        _sensorOrientCandidateSinceMs = nowMs;
      } else if (nowMs - _sensorOrientCandidateSinceMs >= 450) {
        _lastSensorOrientTarget = desired;
        _sensorOrientCandidateSinceMs = 0;
        _orientationOverriddenByStage = true;
        unawaited(MeluneNativeSystem.instance.setScreenOrientation(desired));
      }
    } else {
      _sensorOrientCandidateSinceMs = 0;
    }
  }

  void _toggleManualLandscape(bool currentlyLandscape) {
    MeluneNativeSystem.instance.haptic('selection');
    _orientationOverriddenByStage = true;
    if (currentlyLandscape) {
      _forcedLandscapeManual = false;
      _lastSensorOrientTarget = 'portrait';
      unawaited(MeluneNativeSystem.instance.setScreenOrientation('portrait'));
    } else {
      _forcedLandscapeManual = true;
      _lastSensorOrientTarget = 'landscape';
      unawaited(MeluneNativeSystem.instance.setScreenOrientation('landscape'));
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = MeluneAppScope.of(context);
    _savedUserOrientationLock = app.screenOrientationLock;
    _syncKeepScreenOn();
    _syncStageStatusBar();
  }

  /// 歌词舞台 / 横屏舞台打开时按设置自动隐藏系统状态栏，退出即还原。
  bool _stageStatusBarHidden = false;
  /// 首次挂载时强制跟 native 对一次账：窗口的系统栏状态可能在上一轮
  /// 隐藏后残留（例如进程没被杀、直接关屏再点亮回到本页），
  /// 只做「状态变化才调用」会把状态栏一直挂着。
  bool _stageStatusBarSynced = false;
  /// 横屏舞台里由插件提供的「封面视界」整屏工作台是否打开。
  bool _landscapePluginStudioOpen = false;

  void _syncStageStatusBar() {
    final app = MeluneAppScope.of(context);
    final inStage = _mode == _StageMode.lyrics || _landscapePluginStudioOpen;
    // 两套触发合流：用户设置的「舞台隐藏状态栏」 + beta10 的「小屏横屏全沉浸」
    final hide = (app.hideStatusBarInStage && inStage) || _immersiveStatusHidden;
    if (_stageStatusBarSynced && hide == _stageStatusBarHidden) return;
    _stageStatusBarSynced = true;
    _stageStatusBarHidden = hide;
    MeluneNativeSystem.instance.setImmersiveStatusBar(hide);
  }

  void _syncKeepScreenOn() {
    final app = MeluneAppScope.of(context);
    final keep = app.keepScreenOnMode == KeepScreenOnMode.both ||
        (app.keepScreenOnMode == KeepScreenOnMode.lyrics && _mode == _StageMode.lyrics);
    MeluneNativeSystem.instance.setKeepScreenOn(keep);
  }

  void _syncLandscapeImmersiveBars(bool wantHidden) {
    if (_immersiveStatusHidden == wantHidden) return;
    _immersiveStatusHidden = wantHidden;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncStageStatusBar();
    });
  }

  @override
  void dispose() {
    _gravitySub?.cancel();
    _coverTiltNotifier.dispose();
    _landscapeHudTimer?.cancel();
    _lyricsHudTimer?.cancel();
    _modeMorphCtrl.dispose();
    _playScaleCtrl.dispose();
    MeluneNativeSystem.instance.setKeepScreenOn(false);
    // 离开播放页时确保状态栏一定回来，别把系统 UI 一直挂着
    if (_stageStatusBarHidden || _immersiveStatusHidden) {
      _stageStatusBarHidden = false;
      _immersiveStatusHidden = false;
      MeluneNativeSystem.instance.setImmersiveStatusBar(false);
    }
    if (_orientationOverriddenByStage) {
      unawaited(MeluneNativeSystem.instance.setScreenOrientation(_savedUserOrientationLock));
    }
    super.dispose();
  }

  void _cancelLyricsHudTimer() {
    _lyricsHudTimer?.cancel();
    _lyricsHudTimer = null;
  }

  void _scheduleLyricsHudAutoHide(MeluneAppState app) {
    _cancelLyricsHudTimer();
    if (_mode != _StageMode.lyrics || !app.isPlaying || _scrubbing) return;
    _lyricsHudTimer = Timer(const Duration(milliseconds: 2600), () {
      if (!mounted) return;
      final liveApp = MeluneAppScope.of(context);
      if (_mode == _StageMode.lyrics && liveApp.isPlaying && !_scrubbing && !_lyricsImmersive) {
        setState(() => _lyricsImmersive = true);
      }
    });
  }

  void _setMode(_StageMode target) {
    MeluneNativeSystem.instance.haptic('selection');
    final nextMode = _mode == target ? _StageMode.cover : target;
    _cancelLyricsHudTimer();
    setState(() {
      _mode = nextMode;
      if (nextMode != _StageMode.cover) {
        _lastSecondaryMode = nextMode;
      }
      if (nextMode == _StageMode.lyrics) {
        _lyricsLocateTrigger++;
      }
      _lyricsImmersive = false;
    });
    if (nextMode == _StageMode.cover) {
      _modeMorphCtrl.reverse();
    } else {
      _modeMorphCtrl.forward();
    }
    _syncKeepScreenOn();
    _syncStageStatusBar();
    if (nextMode == _StageMode.lyrics) {
      final app = MeluneAppScope.of(context);
      if (app.isPlaying) _scheduleLyricsHudAutoHide(app);
    }
  }

  void _onLyricsScrollDirection(bool scrollingUp) {
    if (_mode != _StageMode.lyrics) return;
    if (scrollingUp) {
      _cancelLyricsHudTimer();
      if (!_lyricsImmersive) {
        setState(() => _lyricsImmersive = true);
      }
    } else {
      if (_lyricsImmersive) {
        setState(() => _lyricsImmersive = false);
      }
      _scheduleLyricsHudAutoHide(MeluneAppScope.of(context));
    }
  }

  void _onDragUpdate(DragUpdateDetails d) {
    setState(() {
      _dragOffsetY = (_dragOffsetY + d.delta.dy).clamp(0.0, 660.0);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    final vel = d.primaryVelocity ?? 0;
    if (_dragOffsetY > 110 || vel > 700) {
      MeluneNativeSystem.instance.haptic('light');
      widget.onDismiss();
    } else {
      setState(() => _dragOffsetY = 0);
    }
  }

  ({String current, String next}) _coverLyricsPreview(MeluneAppState app, int posMs) {
    final lines = app.lyrics.lines;
    if (lines.isEmpty) return (current: '', next: '');
    final idx = KrcParser.findActiveLineIndex(lines, posMs + app.lyricOffsetFor(app.currentSong));
    if (idx < 0) {
      return (current: lines.first.text, next: lines.length > 1 ? lines[1].text : '');
    }
    return (
      current: lines[idx].text,
      next: idx + 1 < lines.length ? lines[idx + 1].text : '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    if (app.isPlaying != _lastIsPlaying) {
      _lastIsPlaying = app.isPlaying;
      if (app.isPlaying) {
        _playScaleCtrl.forward();
      } else {
        _playScaleCtrl.reverse();
      }
      if (_mode == _StageMode.lyrics) {
        if (app.isPlaying) {
          _scheduleLyricsHudAutoHide(app);
        } else {
          _cancelLyricsHudTimer();
        }
      }
    }
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;
    final livePosMs = _scrubbing
        ? (durMs * _scrubRatio).round()
        : app.positionMsNotifier.value;
    final ratio = durMs > 0 ? (livePosMs / durMs).clamp(0.0, 1.0) : 0.0;
    final isFav = app.isFavorite(song);
    final climax = app.currentClimax;
    final hasClimax = climax != null && durMs > 0;
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    final hasStagePlugin = app.pluginHub.hasAnyLandscapeStagePlugin;
    if (!hasStagePlugin && _landscapePluginStudioOpen) {
      _landscapePluginStudioOpen = false;
    }
    _syncLandscapeImmersiveBars(isLandscape && size.shortestSide < 560);

    final dragProgress = (_dragOffsetY / 380.0).clamp(0.0, 1.0);
    final cornerRadius = 36.0 * dragProgress;
    final scale = 1.0 - 0.045 * dragProgress;

    return Surface(
      color: const Color(0x00000000),
      child: Stack(
      fit: StackFit.expand,
      children: [
        // Dynamic transparent dim scrim over the real underlying page when pulling down!
        if (_dragOffsetY > 0.5)
          IgnorePointer(
            child: ColoredBox(
              color: Color.fromRGBO(0, 0, 0, (1.0 - dragProgress) * 0.34),
            ),
          ),

        AnimatedContainer(
          duration: _dragOffsetY == 0 ? const Duration(milliseconds: 260) : Duration.zero,
          curve: Curves.easeOutCubic,
          transform: Matrix4.identity()
            ..translateByDouble(0.0, _dragOffsetY, 0.0, 1.0)
            ..scaleByDouble(scale, scale, 1.0, 1.0),
          transformAlignment: Alignment.topCenter,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(cornerRadius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. Luminous Multi-Blob Silk Album Fluid Backdrop
                MeluneFluidBackdrop(
                  colors: app.fluidColors,
                  animate: app.isPlaying,
                ),

                // 2. Deeper Frosted Mist Veil for Lyrics/Queue/Landscape Contrast
                IgnorePointer(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 340),
                    color: _mode == _StageMode.cover && !isLandscape
                        ? const Color(0x1E000000)
                        : const Color(0x4E05060A),
                  ),
                ),

                // 3. Landscape Classic 2-Column Studio (or Plugin-Gated Cover Studio) vs Portrait
                if (isLandscape && _landscapePluginStudioOpen && hasStagePlugin)
                  CoverStudioStage(
                    embeddedLandscape: true,
                    onExit: () {
                      setState(() => _landscapePluginStudioOpen = false);
                      _syncStageStatusBar();
                    },
                  )
                else if (isLandscape)
                  _buildLandscapeClassicStudio(
                    context,
                    app: app,
                    song: song,
                    durMs: durMs,
                    livePosMs: livePosMs,
                    ratio: ratio,
                    isFav: isFav,
                    hasClimax: hasClimax,
                    climax: climax,
                  )
                else
                  _buildPortraitStage(
                    context,
                    app: app,
                    song: song,
                    durMs: durMs,
                    livePosMs: livePosMs,
                    ratio: ratio,
                    isFav: isFav,
                    hasClimax: hasClimax,
                    climax: climax,
                  ),

                // 4. Long-Press HD Cover Preview & Save-to-Gallery Overlay
                if (_coverPreviewOpen && song != null)
                  GestureDetector(
                    onTap: () => setState(() => _coverPreviewOpen = false),
                    child: Container(
                      color: const Color(0xE0050508),
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          MeluneArtwork(url: song.hdCoverUrl, size: 300, radius: 24),
                          const SizedBox(height: 20),
                          Text(
                            song.title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            song.artist,
                            style: const TextStyle(fontSize: 14, color: Color(0xB3FFFFFF)),
                          ),
                          const SizedBox(height: 22),
                          AppleGlassPillButton(
                            icon: CupertinoIcons.arrow_down_to_line,
                            label: '保存高清封面至相册',
                            onArtwork: true,
                            onTap: () async {
                              final res = await MeluneNativeSystem.instance.saveImageToGallery(
                                url: song.hdCoverUrl,
                                title: '${song.artist}_${song.title}',
                              );
                              app.showToast(res.message);
                              if (mounted) setState(() => _coverPreviewOpen = false);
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
      ],
    ),
    );
  }

  /// Unified Native 5-Style Landscape Stage (ZERO "封面视界" button/wording!):
  /// Directly switches via crystal top capsule: `双栏 | 黑胶 | 3D 画廊 | 时钟 | 画墙`
  /// with LayoutBuilder anti-clipping so 360dp~430dp phones ALWAYS show Prev/Play/Next!
  void _bumpLandscapeHud(MeluneAppState app, {required bool isVisualMode}) {
    if (!_landscapeHudVisible) {
      setState(() => _landscapeHudVisible = true);
    }
    _landscapeHudTimer?.cancel();
    if (!isVisualMode) return;
    _landscapeHudTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!mounted) return;
      final live = MeluneAppScope.of(context);
      if (live.isPlaying && live.landscapeStageStyle != 'split') {
        setState(() => _landscapeHudVisible = false);
      }
    });
  }

  Widget _buildLandscapeClassicStudio(
    BuildContext context, {
    required MeluneAppState app,
    required Song? song,
    required int durMs,
    required int livePosMs,
    required double ratio,
    required bool isFav,
    required bool hasClimax,
    required SongClimaxRange? climax,
  }) {
    final pad = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isPhoneLandscape = size.shortestSide < 560;
    final styleId = app.landscapeStageStyle;
    final CoverStudioMode? visualMode = switch (styleId) {
      'vinyl' => CoverStudioMode.vinyl,
      'coverFlow' => CoverStudioMode.coverFlow,
      'standbyClock' => CoverStudioMode.standbyClock,
      'galleryWall' => CoverStudioMode.galleryWall,
      _ => null,
    };
    final topBarVisible = visualMode == null || _landscapeHudVisible;

    final topBar = Row(
      children: [
        AppleGlassCircleButton(
          icon: CupertinoIcons.chevron_down,
          size: 32,
          iconSize: 15,
          onArtwork: true,
          onTap: widget.onDismiss,
        ),
        if (isPhoneLandscape) ...[
          const SizedBox(width: 6),
          AppleGlassPillButton(
            icon: CupertinoIcons.device_phone_portrait,
            label: context.tr('stage.portrait', '竖屏'),
            height: 30,
            horizontalPadding: 9,
            fontSize: 11.5,
            onArtwork: true,
            onTap: () => _toggleManualLandscape(true),
          ),
        ],
        if (app.pluginHub.hasAnyLandscapeStagePlugin) ...[
          const SizedBox(width: 6),
          AppleGlassPillButton(
            icon: CupertinoIcons.cube_fill,
            label: '封面视界',
            height: 30,
            horizontalPadding: 10,
            fontSize: 11.5,
            onArtwork: true,
            onTap: () {
              setState(() => _landscapePluginStudioOpen = true);
              _syncStageStatusBar();
            },
          ),
        ],
        const SizedBox(width: 8),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Container(
                key: const ValueKey('landscape_stage_style_bar'),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: const Color(0x5210131E),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: const Color(0x2EFFFFFF),
                    width: 0.85,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in [
                      ('split', context.tr('stage.split', '双栏')),
                      ('vinyl', context.tr('stage.vinyl', '黑胶')),
                      ('coverFlow', context.tr('stage.coverFlow', '3D 画廊')),
                      ('standbyClock', context.tr('stage.standbyClock', '时钟')),
                      ('galleryWall', context.tr('stage.galleryWall', '画墙')),
                    ])
                      GestureDetector(
                        onTap: () {
                          app.setLandscapeStageStyle(item.$1);
                          _bumpLandscapeHud(
                            app,
                            isVisualMode: item.$1 != 'split',
                          );
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 170),
                          curve: Curves.easeOutCubic,
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: styleId == item.$1
                                ? const Color(0xFFFFFFFF)
                                : const Color(0x00000000),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            item.$2,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: styleId == item.$1
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: styleId == item.$1
                                  ? const Color(0xFF10131E)
                                  : const Color(0xCCFFFFFF),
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
        const SizedBox(width: 8),
        if (visualMode == null && !_landscapeRightQueue && app.lyrics.hasTranslation) ...[
          AppleGlassPillButton(
            label: '译',
            height: 29,
            horizontalPadding: 9,
            fontSize: 11.5,
            onArtwork: true,
            active: app.showTranslation,
            onTap: app.toggleTranslation,
          ),
          const SizedBox(width: 5),
        ],
        if (visualMode == null && !_landscapeRightQueue && app.lyrics.hasRomanization) ...[
          AppleGlassPillButton(
            label: '音',
            height: 29,
            horizontalPadding: 9,
            fontSize: 11.5,
            onArtwork: true,
            active: app.showRomanization,
            onTap: app.toggleRomanization,
          ),
          const SizedBox(width: 5),
        ],
        AppleGlassCircleButton(
          icon: CupertinoIcons.textformat,
          size: 30,
          iconSize: 13.5,
          onArtwork: true,
          onTap: () {
            _bumpLandscapeHud(app, isVisualMode: visualMode != null);
            showLyricWorkshopSheet(context);
          },
        ),
        const SizedBox(width: 5),
        AppleGlassCircleButton(
          icon: CupertinoIcons.slider_horizontal_3,
          size: 30,
          iconSize: 14,
          onArtwork: true,
          onTap: () {
            _bumpLandscapeHud(app, isVisualMode: visualMode != null);
            showAudioEffectSheet(context);
          },
        ),
        if (visualMode == null) ...[
          const SizedBox(width: 5),
          AppleGlassPillButton(
            icon: _landscapeRightQueue
                ? CupertinoIcons.quote_bubble
                : CupertinoIcons.music_note_list,
            label: _landscapeRightQueue
                ? context.tr('pc.tabLyrics', '歌词')
                : context.tr('stage.queue', '队列'),
            height: 30,
            horizontalPadding: 10,
            fontSize: 11.5,
            onArtwork: true,
            active: _landscapeRightQueue,
            onTap: () => setState(() {
              _landscapeRightQueue = !_landscapeRightQueue;
              if (!_landscapeRightQueue) {
                _lyricsLocateTrigger++;
              }
            }),
          ),
        ],
      ],
    );

    // 100% Full-Bleed Edge-to-Edge Visual Modes (Vinyl / 3D CoverFlow / Clock / Mosaic Wall)
    // with auto-hiding floating white-active top switcher pill!
    if (visualMode != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          CoverStudioStage(
            key: ValueKey('mobile_landscape_visual_${visualMode.name}'),
            showChrome: false,
            showBottomControls: true,
            hudVisible: _landscapeHudVisible,
            onInteraction: () => _bumpLandscapeHud(app, isVisualMode: true),
            embeddedLandscape: true,
            controlledMode: visualMode,
            onModeChanged: (next) {
              app.setLandscapeStageStyle(switch (next) {
                CoverStudioMode.vinyl => 'vinyl',
                CoverStudioMode.coverFlow => 'coverFlow',
                CoverStudioMode.standbyClock => 'standbyClock',
                CoverStudioMode.galleryWall => 'galleryWall',
              });
            },
            onExit: () => app.setLandscapeStageStyle('split'),
          ),
          Positioned(
            left: math.max(16.0, pad.left),
            right: math.max(16.0, pad.right),
            top: 10.0,
            child: AnimatedOpacity(
              opacity: topBarVisible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: IgnorePointer(
                ignoring: !topBarVisible,
                child: topBar,
              ),
            ),
          ),
        ],
      );
    }

    return SafeArea(
      top: false,
      bottom: false,
      left: true,
      right: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          math.max(14.0, pad.left),
          10,
          math.max(14.0, pad.right),
          8,
        ),
        child: Column(
          children: [
            topBar,
            const SizedBox(height: 6),
            Expanded(
              child: Row(
                      children: [
                        // LEFT COLUMN (44%): LayoutBuilder-safe Artwork + Meta + Controls (ZERO clipping on 390dp!)
                        Expanded(
                          flex: 44,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 16),
                            child: LayoutBuilder(
                              builder: (ctx, box) {
                                final availH = box.maxHeight;
                                final availW = box.maxWidth;
                                final ultraTight = availH < 360;
                                final controlsReserve = ultraTight ? 156.0 : 210.0;
                                final leftArtSize = math
                                    .min(
                                      availW * 0.68,
                                      (availH - controlsReserve).clamp(72.0, 204.0),
                                    )
                                    .clamp(68.0, 204.0);
                                final radius = (leftArtSize * 0.13).clamp(12.0, 20.0);
                                return FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.center,
                                  child: SizedBox(
                                    width: availW,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        GestureDetector(
                                          onLongPress: () =>
                                              setState(() => _coverPreviewOpen = true),
                                          child: Container(
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(radius),
                                              boxShadow: const [
                                                BoxShadow(
                                                  color: Color(0x70000000),
                                                  blurRadius: 28,
                                                  offset: Offset(0, 12),
                                                ),
                                              ],
                                            ),
                                            child: MeluneArtwork(
                                              url: app.activeDisplayCoverUrl,
                                              size: leftArtSize,
                                              radius: radius,
                                            ),
                                          ),
                                        ),
                                        SizedBox(height: ultraTight ? 8 : 12),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    song?.title ??
                                                        context.tr(
                                                          'common.waitingPlay',
                                                          '弥音 · 等待播放',
                                                        ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize:
                                                          ultraTight ? 16 : 18,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 1),
                                                  GestureDetector(
                                                    onTap: () {
                                                      if (song != null) {
                                                        openArtistFromSong(
                                                          context,
                                                          song,
                                                        );
                                                      }
                                                    },
                                                    child: Text(
                                                      song?.artist ?? '',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: ultraTight
                                                            ? 12.5
                                                            : 13.5,
                                                        color: const Color(
                                                          0xBFFFFFFF,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            AppleGlassCircleButton(
                                              icon: isFav
                                                  ? CupertinoIcons.heart_fill
                                                  : CupertinoIcons.heart,
                                              size: 32,
                                              iconSize: 16,
                                              onArtwork: true,
                                              iconColor: isFav
                                                  ? const Color(0xFFFF375F)
                                                  : Colors.white,
                                              onTap: () {
                                                if (song != null) {
                                                  app.toggleFavorite(song);
                                                }
                                              },
                                            ),
                                            const SizedBox(width: 6),
                                            AppleGlassCircleButton(
                                              icon: CupertinoIcons.ellipsis,
                                              size: 32,
                                              iconSize: 15,
                                              onArtwork: true,
                                              onTap: () {
                                                if (song != null) {
                                                  showSongActionSheet(
                                                    context,
                                                    song,
                                                  );
                                                }
                                              },
                                            ),
                                          ],
                                        ),
                                        SizedBox(height: ultraTight ? 4 : 8),
                                        _buildControlsBlock(
                                          context,
                                          app: app,
                                          song: song,
                                          durMs: durMs,
                                          livePosMs: livePosMs,
                                          ratio: ratio,
                                          hasClimax: hasClimax,
                                          climax: climax,
                                          compact: true,
                                          showFooterIcons: !ultraTight,
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),

                        // RIGHT COLUMN (56%): Full-Height 120Hz Lyrics or Draggable Queue
                        Expanded(
                          flex: 56,
                          child: _landscapeRightQueue
                              ? _buildDraggableQueueList(
                                  context,
                                  app,
                                  bottomPadding: 24,
                                )
                              : KrcLyricsView(
                                  onSeekMs: (ms) => app.seekTo(ms),
                                  bottomPadding: 40,
                                  horizontalPadding: 14,
                                  locateTrigger: _lyricsLocateTrigger,
                                ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPortraitStage(
    BuildContext context, {
    required MeluneAppState app,
    required Song? song,
    required int durMs,
    required int livePosMs,
    required double ratio,
    required bool isFav,
    required bool hasClimax,
    required SongClimaxRange? climax,
  }) {
    final topPad = MediaQuery.paddingOf(context).top;
    final botPad = MediaQuery.paddingOf(context).bottom;
    final isCoverMode = _mode == _StageMode.cover;
    final hideControls = _mode == _StageMode.lyrics && _lyricsImmersive;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final bottomHudHeight = 206.0 + botPad;
        final preview = app.showCoverLyricsPreview
            ? _coverLyricsPreview(app, livePosMs)
            : (current: '', next: '');
        final hasPreview = preview.current.isNotEmpty;
        final metaZoneHeight = hasPreview ? 124.0 : 72.0;
        final topChromeEnd = topPad + 30.0;
        final availArtHeight =
            math.max(180.0, h - topChromeEnd - bottomHudHeight - metaZoneHeight - 22.0);
        final bigArtSize = math.min(w - 56.0, availArtHeight).clamp(192.0, 326.0);
        final bigArtTop = topChromeEnd + ((availArtHeight - bigArtSize) * 0.46).clamp(4.0, 44.0);
        final coverCenterLeft = (w - bigArtSize) / 2;
        const miniArtSize = 52.0;
        final miniScale = miniArtSize / bigArtSize;
        final miniTop = topPad + 26.0;

        return Stack(
          fit: StackFit.expand,
          children: [
            // Full-height stage content (also draggable from top grabber & cover background!)
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragUpdate: isCoverMode ? _onDragUpdate : null,
              onVerticalDragEnd: isCoverMode ? _onDragEnd : null,
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    // Top Drag Grabber + unobtrusive manual Landscape Studio toggle (Fixes #137!)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                      child: SizedBox(
                        height: 32,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragUpdate: _onDragUpdate,
                              onVerticalDragEnd: _onDragEnd,
                              onTap: widget.onDismiss,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 10),
                                child: Container(
                                  width: 40,
                                  height: 4.5,
                                  decoration: BoxDecoration(
                                    color: const Color(0x66FFFFFF),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                              ),
                            ),
                            if (isCoverMode)
                              Align(
                                alignment: Alignment.centerRight,
                                child: AppleGlassCircleButton(
                                  icon: CupertinoIcons.device_phone_landscape,
                                  size: 32,
                                  iconSize: 15,
                                  onArtwork: true,
                                  onTap: () => _toggleManualLandscape(false),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    Expanded(
                      child: AnimatedBuilder(
                        animation: _modeMorphCurve,
                        builder: (context, _) {
                          final t = _modeMorphCurve.value.clamp(0.0, 1.0);
                          // Phase 1: Cover meta dips 12dp & fades cleanly.
                          final coverMetaOpacity = (1.0 - (t / 0.36)).clamp(0.0, 1.0);
                          final coverMetaDy = 12.0 * (1.0 - coverMetaOpacity);
                          // GPU Anti-Jitter Fix: on reverse (Lyrics -> Cover), fade out & UNMOUNT blurred
                          // KrcLyricsView in the first 80ms (t: 1.0 -> 0.72) so Cover expands at locked 120fps!
                          final secondaryT = isCoverMode
                              ? ((t - 0.72) / 0.28).clamp(0.0, 1.0)
                              : ((t - 0.20) / 0.80).clamp(0.0, 1.0);
                          final secondaryDy = 18.0 * (1.0 - secondaryT);
                          final activeSecondary =
                              _mode != _StageMode.cover ? _mode : _lastSecondaryMode;
                          final showSecondary = !isCoverMode || secondaryT > 0.01;

                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              // LAYER 1: Cover Mode Metadata (synchronized Phase 1 dip + fade)
                              if (coverMetaOpacity > 0.01)
                                IgnorePointer(
                                  ignoring: !isCoverMode,
                                  child: Opacity(
                                    opacity: coverMetaOpacity,
                                    child: Transform.translate(
                                      offset: Offset(0, coverMetaDy),
                                      child: Padding(
                                        padding: EdgeInsets.only(bottom: bottomHudHeight - 4),
                                        child: ValueListenableBuilder<int>(
                                          valueListenable: app.positionMsNotifier,
                                          builder: (_, posMs, _) => _buildCoverMetaLayer(
                                            context,
                                            app,
                                            song,
                                            isFav,
                                            app.showCoverLyricsPreview
                                                ? _coverLyricsPreview(app, posMs)
                                                : (current: '', next: ''),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                              // LAYER 2/3: 120Hz Lyrics or Draggable Queue (synchronized Phase 2 glide-up)
                              if (showSecondary)
                                IgnorePointer(
                                  ignoring: isCoverMode,
                                  child: Opacity(
                                    opacity: secondaryT,
                                    child: Transform.translate(
                                      offset: Offset(0, secondaryDy),
                                      child: activeSecondary == _StageMode.queue
                                          ? _buildQueueLayer(
                                              context,
                                              app,
                                              song,
                                              isFav,
                                              bottomPadding: bottomHudHeight + 16,
                                            )
                                          : _buildLyricsLayer(
                                              context,
                                              app,
                                              song,
                                              isFav,
                                              bottomPadding:
                                                  hideControls ? botPad + 56 : bottomHudHeight + 24,
                                            ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // OVERLAID COLLAPSIBLE BOTTOM CONTROLS
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedSlide(
                offset: hideControls ? const Offset(0, 1.15) : Offset.zero,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: hideControls ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  child: IgnorePointer(
                    ignoring: hideControls,
                    child: Container(
                      decoration: _mode == _StageMode.cover
                          ? null
                          : const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.0, 0.28, 1.0],
                                colors: [
                                  Color(0x0005060A),
                                  Color(0xA605060A),
                                  Color(0xE805060A),
                                ],
                              ),
                            ),
                      padding: EdgeInsets.fromLTRB(26, 14, 26, botPad + 12),
                      child: _buildControlsBlock(
                        context,
                        app: app,
                        song: song,
                        durMs: durMs,
                        livePosMs: livePosMs,
                        ratio: ratio,
                        hasClimax: hasClimax,
                        climax: climax,
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 120Hz CRITICALLY-DAMPED SPRING GPU HERO ARTWORK:
            // Direct monotonic scale from `playScale` -> `miniScale` (ZERO pause-state rubber-band overshoot!)
            AnimatedBuilder(
              animation: Listenable.merge([_modeMorphCurve, _playScaleCurve]),
              builder: (context, artworkChild) {
                final t = _modeMorphCurve.value.clamp(0.0, 1.0);
                final playScale = lerpDouble(0.91, 1.0, _playScaleCurve.value)!;
                final scale = lerpDouble(playScale, miniScale, t)!;
                final startLeft = coverCenterLeft +
                    (bigArtSize * (1.0 - playScale) * 0.5) +
                    (isCoverMode ? _coverSwipeX : 0.0);
                final startTop = bigArtTop + (bigArtSize * (1.0 - playScale) * 0.5);
                final dx = lerpDouble(startLeft, 22.0, t)!;
                final dy = lerpDouble(startTop, miniTop, t)!;
                final visualCorner = lerpDouble(22.0, 10.0, t)!;
                final compensatedRadius = (visualCorner / scale).clamp(22.0, bigArtSize * 0.25);
                final shadowAlpha = ((1.0 - t * 1.15).clamp(0.0, 1.0) * 0.44);
                final shadowBlur = 32.0 * (1.0 - t * 0.85);

                return Positioned(
                  left: 0,
                  top: 0,
                  width: bigArtSize,
                  height: bigArtSize,
                  child: Transform.translate(
                    offset: Offset(dx, dy),
                    child: Transform.scale(
                      scale: scale,
                      alignment: Alignment.topLeft,
                      child: ValueListenableBuilder<({double rx, double ry})>(
                        valueListenable: _coverTiltNotifier,
                        builder: (_, tilt, child) {
                          final tiltWeight = (1.0 - t * 3.0).clamp(0.0, 1.0);
                          if (tiltWeight <= 0.01 || (tilt.rx.abs() < 0.002 && tilt.ry.abs() < 0.002)) {
                            return child!;
                          }
                          final m = Matrix4.identity()
                            ..setEntry(3, 2, 0.0012)
                            ..rotateX(tilt.rx * tiltWeight)
                            ..rotateY(tilt.ry * tiltWeight);
                          return Transform(
                            transform: m,
                            alignment: Alignment.center,
                            child: child,
                          );
                        },
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(compensatedRadius),
                            boxShadow: shadowAlpha > 0.02
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: shadowAlpha),
                                      blurRadius: shadowBlur,
                                      offset: Offset(0, 16 * (1.0 - t)),
                                    ),
                                  ]
                                : null,
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(compensatedRadius),
                            child: artworkChild,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: RepaintBoundary(
                child: GestureDetector(
                  onTap: () {
                    if (isCoverMode) {
                      _setMode(_StageMode.lyrics);
                    } else {
                      _setMode(_StageMode.cover);
                    }
                  },
                  onLongPress: isCoverMode && song != null
                      ? () {
                          MeluneNativeSystem.instance.haptic('medium');
                          setState(() => _coverPreviewOpen = true);
                        }
                      : null,
                  onHorizontalDragUpdate: isCoverMode
                      ? (d) => setState(() {
                            _coverSwipeX = (_coverSwipeX + d.delta.dx * 0.65).clamp(-90.0, 90.0);
                          })
                      : null,
                  onHorizontalDragEnd: isCoverMode
                      ? (d) {
                          final dx = _coverSwipeX;
                          final vel = d.primaryVelocity ?? 0;
                          setState(() => _coverSwipeX = 0);
                          if (dx <= -42 || vel < -450) {
                            app.nextTrack();
                          } else if (dx >= 42 || vel > 450) {
                            app.previousTrack();
                          }
                        }
                      : null,
                  onHorizontalDragCancel: () => setState(() => _coverSwipeX = 0),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: MeluneArtwork(
                      key: ValueKey(app.activeDisplayCoverUrl),
                      url: app.activeDisplayCoverUrl,
                      size: bigArtSize,
                      radius: 0,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildControlsBlock(
    BuildContext context, {
    required MeluneAppState app,
    required Song? song,
    required int durMs,
    required int livePosMs,
    required double ratio,
    required bool hasClimax,
    required SongClimaxRange? climax,
    bool compact = false,
    bool showFooterIcons = true,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<int>(
          valueListenable: app.positionMsNotifier,
          builder: (context, busPosMs, _) {
            final curPosMs = _scrubbing
                ? (durMs * _scrubRatio).round()
                : busPosMs;
            final curRatio = durMs > 0 ? (curPosMs / durMs).clamp(0.0, 1.0) : 0.0;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppleScrubber(
                  ratio: curRatio,
                  climaxStartRatio: hasClimax ? climax!.startMs / durMs : null,
                  climaxEndRatio: hasClimax ? climax!.endMs / durMs : null,
                  onChanged: (v) {
                    _cancelLyricsHudTimer();
                    setState(() {
                      _scrubbing = true;
                      _scrubRatio = v;
                    });
                  },
                  onChangeEnd: (v) {
                    setState(() => _scrubbing = false);
                    if (durMs > 0) app.seekTo((durMs * v).round());
                    if (_mode == _StageMode.lyrics && app.isPlaying) {
                      _scheduleLyricsHudAutoHide(app);
                    }
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      formatClockMs(curPosMs),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xA6FFFFFF),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: AppleSpringTap(
                              onTap: () => showAudioEffectSheet(context),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0x28FFFFFF),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  app.audioSpec.displayLabel.isNotEmpty
                                      ? app.audioSpec.displayLabel
                                      : app.activeQuality.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.2,
                                    color: Color(0xF0FFFFFF),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (hasClimax) ...[
                            const SizedBox(width: 7),
                            AppleSpringTap(
                              onTap: app.jumpToChorus,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0x3AFFFFFF),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(CupertinoIcons.sparkles, size: 10.5, color: Colors.white),
                                    SizedBox(width: 3),
                                    Text(
                                      '副歌',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (app.sleepTimerMode != 'off') ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0x33FFFFFF),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                app.sleepTimerMode == 'track' ? '播完停' : '${app.sleepTimerMode}m',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '-${formatClockMs((durMs - curPosMs).clamp(0, durMs))}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xA6FFFFFF),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        SizedBox(height: compact ? 8 : 18),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Direct PlayMode Cycle Button right on Portrait NowPlaying (Fixes #130 & #135!)
            AppleSpringTap(
              onTap: app.cyclePlayMode,
              pressedScale: 0.84,
              child: Padding(
                padding: EdgeInsets.all(compact ? 6 : 10),
                child: Icon(
                  app.playMode == PlayMode.shuffle
                      ? CupertinoIcons.shuffle
                      : (app.playMode == PlayMode.repeatOne
                          ? CupertinoIcons.repeat_1
                          : CupertinoIcons.repeat),
                  size: compact ? 18 : 21,
                  color: app.playMode == PlayMode.sequence
                      ? const Color(0xA6FFFFFF)
                      : Colors.white,
                ),
              ),
            ),
            AppleSpringTap(
              onTap: app.previousTrack,
              pressedScale: 0.84,
              child: Padding(
                padding: EdgeInsets.all(compact ? 6 : 11),
                child: Icon(
                  CupertinoIcons.backward_fill,
                  size: compact ? 26 : 34,
                  color: Colors.white,
                ),
              ),
            ),
            AppleSpringTap(
              onTap: () {
                final willPlay = !app.isPlaying;
                app.togglePlay();
                if (_mode == _StageMode.lyrics) {
                  if (willPlay) {
                    _scheduleLyricsHudAutoHide(app);
                  } else {
                    _cancelLyricsHudTimer();
                  }
                }
              },
              pressedScale: 0.84,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: compact ? 3 : 6),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  child: Icon(
                    app.isPlaying ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
                    key: ValueKey(app.isPlaying),
                    size: compact ? 36 : 48,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            AppleSpringTap(
              onTap: app.nextTrack,
              pressedScale: 0.84,
              child: Padding(
                padding: EdgeInsets.all(compact ? 6 : 11),
                child: Icon(
                  CupertinoIcons.forward_fill,
                  size: compact ? 26 : 34,
                  color: Colors.white,
                ),
              ),
            ),
            // Direct Audio FX & Quality Button balancing the left PlayMode orb!
            AppleSpringTap(
              onTap: () => showAudioEffectSheet(context),
              pressedScale: 0.84,
              child: Padding(
                padding: EdgeInsets.all(compact ? 6 : 10),
                child: Icon(
                  CupertinoIcons.slider_horizontal_3,
                  size: compact ? 18 : 21,
                  color: app.activeSongEffectId != 'off' || app.activeSpatialEffectId.isNotEmpty
                      ? Colors.white
                      : const Color(0xA6FFFFFF),
                ),
              ),
            ),
          ],
        ),
        if (showFooterIcons) ...[
          SizedBox(height: compact ? 8 : 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _MeluneStageFooterButton(
                kind: MeluneFooterIconKind.lyrics,
                active: _mode == _StageMode.lyrics,
                onTap: () => _setMode(_StageMode.lyrics),
              ),
              _MeluneStageFooterButton(
                kind: MeluneFooterIconKind.comments,
                badge: app.currentCommentCount > 0
                    ? (app.currentCommentCount > 999 ? '999+' : '${app.currentCommentCount}')
                    : null,
                onTap: () {
                  if (song != null) showCommentsSheet(context, song);
                },
              ),
              _MeluneStageFooterButton(
                kind: MeluneFooterIconKind.outputHub,
                active: app.dlnaState['casting'] == true ||
                    app.exclusiveAudioStatus['active'] == true,
                onTap: () => showOutputDeviceHubSheet(context),
              ),
              _MeluneStageFooterButton(
                kind: MeluneFooterIconKind.queue,
                active: _mode == _StageMode.queue,
                onTap: () => _setMode(_StageMode.queue),
              ),
            ],
          ),
        ] else ...[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppleGlassCircleButton(
                icon: CupertinoIcons.bubble_left,
                size: 32,
                iconSize: 15,
                onArtwork: true,
                onTap: () {
                  if (song != null) showCommentsSheet(context, song);
                },
              ),
              const SizedBox(width: 14),
              AppleGlassCircleButton(
                icon: CupertinoIcons.tv,
                size: 32,
                iconSize: 15,
                onArtwork: true,
                onTap: () => showDlnaCastSheet(context),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCoverMetaLayer(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    bool isFav,
    ({String current, String next}) preview,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 26),
      child: Column(
        children: [
          const Spacer(),
          if (preview.current.isNotEmpty)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _setMode(_StageMode.lyrics),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  children: [
                    Text(
                      preview.current,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xF2FFFFFF),
                      ),
                    ),
                    if (preview.next.isNotEmpty) ...[
                      const SizedBox(height: 2.5),
                      Text(
                        preview.next,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0x88FFFFFF),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song?.title ?? '弥音 · 等待播放',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 3),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (song != null) openArtistFromSong(context, song);
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              song?.artist ?? '从主页挑选一首喜爱的音乐',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                color: Color(0xBFFFFFFF),
                              ),
                            ),
                          ),
                          if (song != null && song.artist.isNotEmpty)
                            const Padding(
                              padding: EdgeInsets.only(left: 2),
                              child: Icon(
                                CupertinoIcons.chevron_right,
                                size: 14,
                                color: Color(0x90FFFFFF),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AppleGlassCircleButton(
                icon: isFav ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                size: 38,
                iconSize: 19,
                onArtwork: true,
                iconColor: isFav ? const Color(0xFFFF375F) : Colors.white,
                onTap: () {
                  if (song != null) app.toggleFavorite(song);
                },
              ),
              const SizedBox(width: 8),
              AppleGlassCircleButton(
                icon: CupertinoIcons.ellipsis,
                size: 38,
                iconSize: 18,
                onArtwork: true,
                onTap: () {
                  if (song != null) showSongActionSheet(context, song);
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  Widget _buildCompactHeader(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    bool isFav, {
    required List<Widget> trailingActions,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(86, 4, 18, 6),
      child: SizedBox(
        height: 52,
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _setMode(_StageMode.cover),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      song?.title ?? '弥音',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      song?.artist ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xA8FFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ...trailingActions,
          ],
        ),
      ),
    );
  }

  Widget _buildLyricsLayer(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    bool isFav, {
    required double bottomPadding,
  }) {
    return Column(
      children: [
        _buildCompactHeader(
          context,
          app,
          song,
          isFav,
          trailingActions: [
            if (app.lyrics.hasTranslation) ...[
              AppleGlassPillButton(
                label: '译',
                height: 32,
                horizontalPadding: 11,
                fontSize: 12.5,
                onArtwork: true,
                active: app.showTranslation,
                onTap: app.toggleTranslation,
              ),
              const SizedBox(width: 6),
            ],
            if (app.lyrics.hasRomanization) ...[
              AppleGlassPillButton(
                label: '音',
                height: 32,
                horizontalPadding: 11,
                fontSize: 12.5,
                onArtwork: true,
                active: app.showRomanization,
                onTap: app.toggleRomanization,
              ),
              const SizedBox(width: 6),
            ],
            AppleGlassCircleButton(
              icon: CupertinoIcons.textformat,
              size: 34,
              iconSize: 15,
              onArtwork: true,
              onTap: () => showLyricWorkshopSheet(context),
            ),
            const SizedBox(width: 6),
            AppleGlassCircleButton(
              icon: isFav ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
              size: 34,
              iconSize: 17,
              onArtwork: true,
              iconColor: isFav ? const Color(0xFFFF375F) : Colors.white,
              onTap: () {
                if (song != null) app.toggleFavorite(song);
              },
            ),
          ],
        ),
        Expanded(
          child: KrcLyricsView(
            onSeekMs: (ms) {
              app.seekTo(ms);
              if (app.isPlaying) _scheduleLyricsHudAutoHide(app);
            },
            onUserScrollDirection: _onLyricsScrollDirection,
            bottomPadding: bottomPadding,
            locateTrigger: _lyricsLocateTrigger,
            onTapBlank: () {
              final nextHidden = !_lyricsImmersive;
              setState(() => _lyricsImmersive = nextHidden);
              if (nextHidden) {
                _cancelLyricsHudTimer();
              } else if (app.isPlaying) {
                _scheduleLyricsHudAutoHide(app);
              }
            },
          ),
        ),
      ],
    );
  }

  Widget _buildQueueLayer(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    bool isFav, {
    required double bottomPadding,
  }) {
    return Column(
      children: [
        _buildCompactHeader(
          context,
          app,
          song,
          isFav,
          trailingActions: [
            AppleGlassCircleButton(
              icon: CupertinoIcons.ellipsis,
              size: 34,
              iconSize: 17,
              onArtwork: true,
              onTap: () {
                if (song != null) showSongActionSheet(context, song);
              },
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 6, 22, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '待播清单 · ${app.queue.length} 首（按住右侧可拖动）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xE8FFFFFF),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AppleGlassPillButton(
                icon: app.playMode == PlayMode.shuffle
                    ? CupertinoIcons.shuffle
                    : (app.playMode == PlayMode.repeatOne
                        ? CupertinoIcons.repeat_1
                        : CupertinoIcons.repeat),
                label: app.playMode.label,
                height: 30,
                horizontalPadding: 11,
                fontSize: 11.5,
                onArtwork: true,
                onTap: app.cyclePlayMode,
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                key: const ValueKey('queue_clear_all_btn'),
                icon: CupertinoIcons.trash,
                size: 32,
                iconSize: 15,
                iconColor: const Color(0xF0FFFFFF),
                onArtwork: true,
                onTap: app.clearQueue,
              ),
            ],
          ),
        ),
        Expanded(
          child: _buildDraggableQueueList(context, app, bottomPadding: bottomPadding),
        ),
      ],
    );
  }

  Widget _buildDraggableQueueList(
    BuildContext context,
    MeluneAppState app, {
    required double bottomPadding,
  }) {
    if (app.queue.isEmpty) {
      return const Center(
        child: Text(
          '待播清单为空',
          style: TextStyle(fontSize: 15, color: Color(0x88FFFFFF)),
        ),
      );
    }

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 2, 16, bottomPadding),
          sliver: SliverReorderableList(
            itemCount: app.queue.length,
            onReorderItem: (oldIdx, newIdx) => app.reorderQueue(
              oldIdx,
              newIdx > oldIdx ? newIdx + 1 : newIdx,
            ),
            proxyDecorator: (child, index, animation) => DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x3DFFFFFF),
                borderRadius: BorderRadius.circular(14),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 20,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: child,
            ),
            itemBuilder: (context, idx) {
              final item = app.queue[idx];
              final active = idx == app.currentIndex;
              return Container(
                key: ValueKey('q_${item.id}_$idx'),
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: active ? const Color(0x28FFFFFF) : const Color(0x00000000),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => app.playAtIndex(idx),
                        child: Row(
                          children: [
                            MeluneArtwork(url: item.coverUrl, size: 44, radius: 9),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 1.5),
                                  Text(
                                    item.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0x99FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (active && app.isPlaying)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: AppleEqualizerWave(
                          playing: true,
                          color: Colors.white,
                          size: 14,
                        ),
                      ),
                    GestureDetector(
                      key: ValueKey('queue_remove_item_$idx'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => app.removeFromQueue(idx),
                      child: const SizedBox(
                        width: 32,
                        height: 32,
                        child: Center(
                          child: Icon(
                            CupertinoIcons.xmark_circle_fill,
                            size: 17,
                            color: Color(0xC2FFFFFF),
                          ),
                        ),
                      ),
                    ),
                    ReorderableDragStartListener(
                      index: idx,
                      child: const Padding(
                        padding: EdgeInsets.fromLTRB(6, 6, 2, 6),
                        child: Icon(
                          CupertinoIcons.line_horizontal_3,
                          size: 18,
                          color: Color(0x88FFFFFF),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MeluneStageFooterButton extends StatelessWidget {
  const _MeluneStageFooterButton({
    required this.kind,
    required this.onTap,
    this.active = false,
    this.badge,
  });

  final MeluneFooterIconKind kind;
  final VoidCallback onTap;
  final bool active;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.86,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 46,
            height: 40,
            decoration: BoxDecoration(
              color: active ? const Color(0xF0FFFFFF) : const Color(0x00000000),
              borderRadius: BorderRadius.circular(13),
            ),
            alignment: Alignment.center,
            child: MeluneFooterIcon(kind: kind, active: active, size: 23),
          ),
          if (badge != null && badge!.isNotEmpty)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0x46FFFFFF),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: const Color(0x33FFFFFF), width: 0.5),
                ),
                child: Text(
                  badge!,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
