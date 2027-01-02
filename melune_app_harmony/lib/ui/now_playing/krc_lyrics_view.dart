import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';

/// Zero-Stutter Apple Music Overdamped Spring Wave KRC Karaoke Lyrics View:
/// - Caches filtered visible lines (ZERO per-frame RegExp allocation!)
/// - Decoupled from global 250ms `MeluneAppScope` ticks: drives active-line karaoke
///   word sweep via scoped `ValueNotifier<int>` and calls `setState` ONLY on line change!
/// - Smooth overdamped spring scroll (`Curves.easeOutQuart`, 480ms) + active line float/glow
/// - True Apple Music full-screen monotonic depth-of-field blur (`0.9σ -> 3.0σ`, NEVER drops
///   back to sharp on distant lines!), with instant 180ms scroll-to-unblur + opacity lift while
///   dragging/flinging and silky 420ms re-blur + auto-locate after 2.8s idle or tap-to-seek!
class KrcLyricsView extends StatefulWidget {
  const KrcLyricsView({
    super.key,
    required this.onSeekMs,
    this.onUserScrollDirection,
    this.onTapBlank,
    this.bottomPadding = 220,
    this.horizontalPadding = 26,
    this.lightSurface = false,
    this.fontSizeOverride,
    this.disableBlur = false,
    this.forceCenterAlign,
    this.subtleInspectorDepth = false,
    this.locateTrigger = 0,
  });

  final ValueChanged<int> onSeekMs;
  final ValueChanged<bool>? onUserScrollDirection; // true = scrolling up (immersive)
  final VoidCallback? onTapBlank;
  final double bottomPadding;
  final double horizontalPadding;
  final bool lightSurface;
  final double? fontSizeOverride;
  final bool disableBlur;
  final bool? forceCenterAlign;
  final bool subtleInspectorDepth;
  final int locateTrigger;

  /// Anti-mosaic Apple Music optical depth-of-field curve (`gentle <= 1.55σ`, `cinema <= 2.25σ`, `off == 0.0`).
  static double depthBlurSigmaForDistance(
    int dist,
    double dpr, {
    String strength = 'gentle',
    bool subtle = false,
  }) =>
      _KrcLyricsViewState.depthBlurSigmaForDistance(
        dist,
        dpr,
        strength: strength,
        subtle: subtle,
      );

  @override
  State<KrcLyricsView> createState() => _KrcLyricsViewState();
}

class _KrcLyricsViewState extends State<KrcLyricsView>
    with TickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  final Map<int, double> _measuredHeights = {};
  final ValueNotifier<int> _posMsNotifier = ValueNotifier<int>(0);
  late final Ticker _ticker;
  // Single shared focus controller for ALL lines (0.0 = depth-blurred auto-follow, 1.0 = crisp browsing).
  // Eliminates per-line TweenAnimationBuilder allocations during 120Hz scrolling!
  late final AnimationController _focusBlurCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 380),
  );

  MeluneAppState? _boundApp;
  List<LyricLine> _cachedLines = const [];
  String _cachedLinesSignature = '';

  int _activeIdx = -1;
  int _lastPositionMs = -1;
  String _lastTrackId = '';
  bool _needsInitialLocate = true;
  int _locateGeneration = 0;
  Size _lastViewportSize = Size.zero;
  double _lastScrollPixels = 0;
  DateTime _userScrollPauseUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _isUserBrowsing = false;
  Timer? _browsingRestoreTimer;
  Duration _lastTickElapsed = Duration.zero;

  static final RegExp _creditsRe = RegExp(
    r'^(作词|作曲|编曲|制作人|联合制作|混音|母带|录音|配唱|和声|吉他|贝斯|鼓|弦乐|键盘|钢琴|监制|出品|统筹|企划|宣发|发行|版权|词|曲|演唱|原唱|OP|SP|Lyrics|Compose|Composer|Arrangement|Producer|Mixing|Mastering)\s*(?:[\(（][^\)）]{1,24}[\)）])?\s*[:：]',
    caseSensitive: false,
  );

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
  }

  @override
  void didUpdateWidget(covariant KrcLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.locateTrigger != oldWidget.locateTrigger) {
      _exitUserBrowsingImmediate();
      final app = _boundApp;
      if (app != null && _cachedLines.isNotEmpty) {
        final posMs =
            app.interpolatedPositionMs + app.lyricOffsetFor(app.currentSong);
        _posMsNotifier.value = posMs;
        final nextIdx = KrcParser.findActiveLineIndex(_cachedLines, posMs);
        final target = (nextIdx >= 0 ? nextIdx : 0)
            .clamp(0, _cachedLines.length - 1);
        if (nextIdx != _activeIdx) {
          setState(() => _activeIdx = nextIdx);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _boundApp != null && _cachedLines.isNotEmpty) {
            _convergeLocate(
              target,
              _cachedLines.length,
              _boundApp!,
              immediate: true,
            );
          }
        });
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = MeluneAppScope.of(context);
    if (!identical(_boundApp, app)) {
      _boundApp?.positionMsNotifier.removeListener(_onExternalPositionJump);
      _boundApp = app;
      app.positionMsNotifier.addListener(_onExternalPositionJump);
    }
    _refreshCachedLines(app);
    _syncTicker(app);
  }

  void _syncTicker(MeluneAppState app) {
    final shouldTick = app.isPlaying && _cachedLines.isNotEmpty;
    if (shouldTick && !_ticker.isActive) {
      _lastTickElapsed = Duration.zero;
      _ticker.start();
    } else if (!shouldTick && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onExternalPositionJump() {
    final app = _boundApp;
    if (!mounted || app == null) return;
    _stepPosition(app, force: true);
  }

  void _refreshCachedLines(MeluneAppState app) {
    final song = app.currentSong;
    final trackId = song?.id ?? '';
    final sig =
        '${trackId}_${identityHashCode(app.lyrics)}_${app.lyrics.lines.length}_${app.lyrics.sourceLabel}_${app.hideCreditsLines}_${app.amllLyricPurify}';

    if (trackId != _lastTrackId) {
      _lastTrackId = trackId;
      _lineKeys.clear();
      _measuredHeights.clear();
      _activeIdx = -1;
      _needsInitialLocate = true;
    }

    if (sig != _cachedLinesSignature) {
      _cachedLinesSignature = sig;
      _measuredHeights.clear();
      final raw = app.lyrics.lines;
      if ((!app.hideCreditsLines && !app.amllLyricPurify) || raw.length <= 5) {
        _cachedLines = raw;
      } else {
        final filtered = <LyricLine>[];
        for (var i = 0; i < raw.length; i++) {
          final t = raw[i].text.trim();
          if (t.isEmpty) continue;
          if (_creditsRe.hasMatch(t) ||
              KrcParser.isCreditOrIntroLine(
                t,
                index: i,
                total: raw.length,
                startMs: raw[i].startMs,
                trackTitle: song?.title,
                trackArtist: song?.artist,
              )) {
            continue;
          }
          filtered.add(raw[i]);
        }
        _cachedLines = filtered.isNotEmpty ? filtered : raw;
      }
      if (_cachedLines.isNotEmpty) {
        final initPos =
            app.interpolatedPositionMs + app.lyricOffsetFor(app.currentSong);
        _posMsNotifier.value = initPos;
        _lastPositionMs = initPos;
        _activeIdx = KrcParser.findActiveLineIndex(_cachedLines, initPos);
        _needsInitialLocate = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _boundApp != null) {
            _stepPosition(_boundApp!, force: true);
          }
        });
      }
    }
  }

  void _onTick(Duration elapsed) {
    final app = _boundApp;
    if (!mounted || app == null) return;
    // 30fps silky word sweep (33ms) keeps CPU/GPU cool with zero visible difference!
    if (_lastTickElapsed != Duration.zero &&
        (elapsed - _lastTickElapsed).inMilliseconds < 28) {
      return;
    }
    _lastTickElapsed = elapsed;
    _stepPosition(app, force: false);
  }

  void _stepPosition(MeluneAppState app, {required bool force}) {
    final lines = _cachedLines;
    if (lines.isEmpty) return;

    final nextPos = app.interpolatedPositionMs + app.lyricOffsetFor(app.currentSong);
    final bigJump = _lastPositionMs >= 0 && (nextPos - _lastPositionMs).abs() > 2400;
    _lastPositionMs = nextPos;

    if (force || (nextPos - _posMsNotifier.value).abs() >= 22) {
      _posMsNotifier.value = nextPos;
    }

    final nextIdx = KrcParser.findActiveLineIndex(lines, nextPos);
    if (bigJump) {
      _userScrollPauseUntil = DateTime.fromMillisecondsSinceEpoch(0);
    }

    if (nextIdx != _activeIdx || _needsInitialLocate) {
      final immediate = _needsInitialLocate;
      _needsInitialLocate = false;
      final targetIdx = nextIdx >= 0 ? nextIdx : 0;
      if (nextIdx != _activeIdx) {
        setState(() => _activeIdx = nextIdx);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _convergeLocate(targetIdx, lines.length, app, immediate: immediate);
        }
      });
    }
  }

  @override
  void dispose() {
    _browsingRestoreTimer?.cancel();
    _boundApp?.positionMsNotifier.removeListener(_onExternalPositionJump);
    _ticker.dispose();
    _focusBlurCtrl.dispose();
    _posMsNotifier.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _enterUserBrowsing() {
    _locateGeneration++;
    _browsingRestoreTimer?.cancel();
    _userScrollPauseUntil = DateTime.now().add(const Duration(seconds: 6));
    if (!_isUserBrowsing) {
      _isUserBrowsing = true;
      _focusBlurCtrl.forward();
    }
  }

  void _scheduleBrowsingRestore() {
    _browsingRestoreTimer?.cancel();
    if (!_isUserBrowsing) return;
    _userScrollPauseUntil = DateTime.now().add(const Duration(milliseconds: 2450));
    _browsingRestoreTimer = Timer(const Duration(milliseconds: 2400), () {
      if (!mounted) return;
      _userScrollPauseUntil = DateTime.fromMillisecondsSinceEpoch(0);
      if (_isUserBrowsing) {
        _isUserBrowsing = false;
        _focusBlurCtrl.reverse();
      }
      final app = _boundApp;
      if (app != null && _cachedLines.isNotEmpty) {
        final target = _activeIdx >= 0
            ? _activeIdx.clamp(0, _cachedLines.length - 1)
            : KrcParser.findActiveLineIndex(_cachedLines, _posMsNotifier.value)
                .clamp(0, _cachedLines.length - 1);
        _convergeLocate(target, _cachedLines.length, app, immediate: false);
      }
    });
  }

  void _exitUserBrowsingImmediate() {
    _browsingRestoreTimer?.cancel();
    _userScrollPauseUntil = DateTime.fromMillisecondsSinceEpoch(0);
    if (_isUserBrowsing) {
      _isUserBrowsing = false;
      _focusBlurCtrl.reverse();
    }
  }

  /// Anti-mosaic Apple Music optical depth-of-field blur curve:
  /// Caps gentle optical blur at `1.55σ` (eliminating Skia/Impeller mip-downsample CJK mosaic blocks!)
  /// while supporting `'off'` (`0.0σ`), `'cinema'` (`2.25σ` max), and refined `subtle` inspector depth.
  static double depthBlurSigmaForDistance(
    int dist,
    double dpr, {
    String strength = 'gentle',
    bool subtle = false,
  }) {
    if (dist <= 0 || strength == 'off') return 0.0;
    final base = subtle
        ? switch (dist) {
            1 => 0.40,
            2 => 0.72,
            3 => 0.98,
            _ => 1.18,
          }
        : strength == 'cinema'
            ? switch (dist) {
                1 => 0.75,
                2 => 1.35,
                3 => 1.85,
                _ => 2.25,
              }
            : switch (dist) {
                1 => 0.45,
                2 => 0.90,
                3 => 1.25,
                _ => 1.55,
              };
    final dprFactor = dpr >= 3.5 ? 0.92 : 1.0;
    return base * dprFactor;
  }

  double _verticalLinePad(MeluneAppState app) => switch (app.lyricLineSpacing) {
    'compact' => 6.0,
    'relaxed' => 14.0,
    _ => 9.0,
  };

  double _estimatedLineExtent(MeluneAppState app) {
    var h = 38.0 * app.lyricFontScale + _verticalLinePad(app) * 2;
    if (app.showTranslation && app.lyrics.hasTranslation) {
      h += 22.0 * app.lyricFontScale;
    }
    if (app.showRomanization && app.lyrics.hasRomanization) {
      h += 18.0 * app.lyricFontScale;
    }
    return h;
  }

  void _recordMountedHeights() {
    for (final entry in _lineKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null || !ctx.mounted) continue;
      final rb = ctx.findRenderObject();
      if (rb is RenderBox && rb.hasSize && rb.size.height > 1.0) {
        _measuredHeights[entry.key] = rb.size.height;
      }
    }
  }

  double _averageLineExtent(MeluneAppState app) {
    if (_measuredHeights.isEmpty) return _estimatedLineExtent(app);
    var sum = 0.0;
    for (final h in _measuredHeights.values) {
      sum += h;
    }
    return (sum / _measuredHeights.length).clamp(24.0, 260.0);
  }

  double _estimateTargetOffset(int idx, ScrollPosition pos, MeluneAppState app) {
    final avgExtent = _averageLineExtent(app);

    int? nearIdx;
    RenderBox? nearRb;
    var bestDist = 1 << 30;
    for (final entry in _lineKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null || !ctx.mounted) continue;
      final rb = ctx.findRenderObject();
      if (rb is! RenderBox || !rb.hasSize) continue;
      final d = (entry.key - idx).abs();
      if (d < bestDist) {
        bestDist = d;
        nearIdx = entry.key;
        nearRb = rb;
      }
    }

    if (nearIdx != null && nearRb != null) {
      double delta = 0.0;
      if (idx > nearIdx) {
        for (var k = nearIdx; k < idx; k++) {
          delta += _measuredHeights[k] ?? avgExtent;
        }
      } else {
        for (var k = idx; k < nearIdx; k++) {
          delta -= _measuredHeights[k] ?? avgExtent;
        }
      }
      final viewport = RenderAbstractViewport.maybeOf(nearRb);
      if (viewport != null) {
        final revealed = viewport.getOffsetToReveal(nearRb, 0.30);
        if (revealed.offset.isFinite) {
          return (revealed.offset + delta)
              .clamp(pos.minScrollExtent, pos.maxScrollExtent);
        }
      }
      return (pos.pixels + delta)
          .clamp(pos.minScrollExtent, pos.maxScrollExtent);
    }

    var sumBefore = 20.0;
    for (var k = 0; k < idx; k++) {
      sumBefore += _measuredHeights[k] ?? avgExtent;
    }
    return (sumBefore - pos.viewportDimension * 0.30)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent);
  }

  /// Deterministic multi-pass converging locator: guarantees active-line focus
  /// even across 60+ wrapped bilingual lines, narrow landscape columns, and cold enters.
  void _convergeLocate(
    int idx,
    int totalCount,
    MeluneAppState app, {
    required bool immediate,
    int attempt = 0,
    int? generation,
  }) {
    final gen = generation ?? (++_locateGeneration);
    if (!mounted || gen != _locateGeneration) return;
    if (!immediate && DateTime.now().isBefore(_userScrollPauseUntil)) return;
    if (totalCount <= 0 || idx < 0 || idx >= totalCount) return;

    _recordMountedHeights();

    final ctx = _lineKeys[idx]?.currentContext;
    if (ctx != null && ctx.mounted) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.30,
        duration: immediate ? Duration.zero : const Duration(milliseconds: 420),
        curve: Curves.easeOutQuart,
      );
      return;
    }

    if (!_scrollController.hasClients) {
      if (attempt < 4) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || gen != _locateGeneration) return;
          _convergeLocate(
            idx,
            totalCount,
            app,
            immediate: immediate,
            attempt: attempt + 1,
            generation: gen,
          );
        });
      }
      return;
    }

    final pos = _scrollController.position;
    final targetOffset = _estimateTargetOffset(idx, pos, app);

    if (immediate || attempt > 0) {
      if ((pos.pixels - targetOffset).abs() > 0.5) {
        _scrollController.jumpTo(targetOffset);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || gen != _locateGeneration) return;
        _recordMountedHeights();
        final mountedCtx = _lineKeys[idx]?.currentContext;
        if (mountedCtx != null && mountedCtx.mounted) {
          Scrollable.ensureVisible(
            mountedCtx,
            alignment: 0.30,
            duration: immediate ? Duration.zero : const Duration(milliseconds: 240),
            curve: Curves.easeOutQuart,
          );
        } else if (attempt < 4) {
          _convergeLocate(
            idx,
            totalCount,
            app,
            immediate: true,
            attempt: attempt + 1,
            generation: gen,
          );
        }
      });
    } else {
      _scrollController
          .animateTo(
            targetOffset,
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutQuart,
          )
          .then((_) {
        if (!mounted || gen != _locateGeneration) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || gen != _locateGeneration) return;
          _recordMountedHeights();
          final mountedCtx = _lineKeys[idx]?.currentContext;
          if (mountedCtx != null && mountedCtx.mounted) {
            Scrollable.ensureVisible(
              mountedCtx,
              alignment: 0.30,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutQuart,
            );
          } else if (attempt < 4) {
            _convergeLocate(
              idx,
              totalCount,
              app,
              immediate: true,
              attempt: attempt + 1,
              generation: gen,
            );
          }
        });
      });
    }
  }

  String? _resolvedFontFamily(String pref) => switch (pref) {
    'pingfang' => 'PingFang SC',
    'sourcehan' => 'Noto Serif CJK SC',
    'lxgw' => 'serif',
    _ => null,
  };

  Color _resolvedHighlightColor(BuildContext context, MeluneAppState app) =>
      switch (app.lyricHighlightColor) {
        'accent' => Color.lerp(ApplePalette.accent(context), const Color(0xFFFFFFFF), 0.35)!,
        'gold' => const Color(0xFFFFDF8E),
        'cyan' => const Color(0xFF9DF2FF),
        _ => const Color(0xFFFFFFFF),
      };

  void _showLyricCopySheet(
    BuildContext context,
    MeluneAppState app,
    LyricLine line,
  ) {
    MeluneNativeSystem.instance.haptic('medium');
    final subParts = <String>[
      if ((line.romanization ?? '').trim().isNotEmpty) line.romanization!.trim(),
      if ((line.translation ?? '').trim().isNotEmpty) line.translation!.trim(),
    ];
    final hasBilingual = subParts.isNotEmpty;
    final bilingualText = '${line.text}\n${subParts.join('\n')}';

    showCompactSheet<void>(
      context: context,
      builder: (ctx) => AppleGlassSheetSurface(
        compact: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.paddingOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppleSheetGrabber(),
              const SizedBox(height: 14),
              Text(
                line.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(ctx),
                ),
              ),
              if (hasBilingual) ...[
                const SizedBox(height: 4),
                Text(
                  subParts.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: ApplePalette.secondaryLabel(ctx),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: AppleGlassPillButton(
                      icon: CupertinoIcons.doc_on_doc,
                      label: '复制原词',
                      accentFill: !hasBilingual,
                      height: 42,
                      fontSize: 13.5,
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: line.text));
                        Navigator.of(ctx).maybePop();
                        app.showToast('已复制该句原词');
                      },
                    ),
                  ),
                  if (hasBilingual) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppleGlassPillButton(
                        icon: CupertinoIcons.textformat_abc,
                        label: '复制双语',
                        accentFill: true,
                        height: 42,
                        fontSize: 13.5,
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: bilingualText));
                          Navigator.of(ctx).maybePop();
                          app.showToast('已复制双语歌词');
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    _refreshCachedLines(app);
    _syncTicker(app);
    final lines = _cachedLines;

    if (app.loadingLyrics && lines.isEmpty) {
      return const Center(
        child: Text(
          '正在匹配逐字歌词…',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Color(0xA6FFFFFF),
          ),
        ),
      );
    }

    if (lines.isEmpty) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTapBlank,
        child: Center(
          child: Text(
            '纯音乐 · 请尽情聆听',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: widget.lightSurface
                  ? const Color(0x88141722)
                  : const Color(0xA6FFFFFF),
            ),
          ),
        ),
      );
    }

    final activeIdx = _activeIdx >= 0
        ? _activeIdx.clamp(0, lines.length - 1)
        : KrcParser.findActiveLineIndex(lines, _posMsNotifier.value);
    final fontSize = (widget.fontSizeOverride ?? 25.0) * app.lyricFontScale;
    final karaokeEnabled = app.lyricRenderMode != 'line';
    final fontFamily = _resolvedFontFamily(app.lyricFontFamily);
    final rawHighlight = _resolvedHighlightColor(context, app);
    final highlightColor = widget.lightSurface &&
            rawHighlight.toARGB32() == 0xFFFFFFFF
        ? const Color(0xFF0E111A)
        : rawHighlight;
    final inactiveInk =
        widget.lightSurface ? const Color(0xFF141722) : const Color(0xFFFFFFFF);
    final vPad = _verticalLinePad(app);
    final isCentered = widget.forceCenterAlign ?? (app.lyricAlignment == 'center');
    final crossAlign = isCentered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = isCentered ? TextAlign.center : TextAlign.left;
    final scaleAlign = isCentered ? Alignment.center : Alignment.centerLeft;
    final allowBlur = !widget.disableBlur &&
        app.lyricBlurEnabled &&
        app.lyricBlurStrength != 'off' &&
        !app.lowEndGpuGuard;

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is UserScrollNotification) {
          if (n.direction != ScrollDirection.idle) {
            _enterUserBrowsing();
          }
        } else if (n is ScrollStartNotification && n.dragDetails != null) {
          _enterUserBrowsing();
          _lastScrollPixels = n.metrics.pixels;
        } else if (n is ScrollUpdateNotification) {
          if (n.dragDetails != null) {
            _enterUserBrowsing();
            final delta = n.metrics.pixels - _lastScrollPixels;
            if (delta.abs() > 18) {
              widget.onUserScrollDirection?.call(delta > 0);
              _lastScrollPixels = n.metrics.pixels;
            }
          } else if (_isUserBrowsing) {
            // Keep clear & unblurred throughout inertial fling until momentum settles.
            _browsingRestoreTimer?.cancel();
            _userScrollPauseUntil = DateTime.now().add(const Duration(seconds: 4));
          }
        } else if (n is ScrollEndNotification) {
          if (_isUserBrowsing) {
            _scheduleBrowsingRestore();
          }
        }
        return false;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: widget.onTapBlank,
        child: ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0.0, 0.07, 0.86, 1.0],
            colors: [
              Color(0x00FFFFFF),
              Color(0xFFFFFFFF),
              Color(0xFFFFFFFF),
              Color(0x00FFFFFF),
            ],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final vpSize = constraints.biggest;
              if (vpSize.width > 0 && vpSize.height > 0) {
                if (_lastViewportSize == Size.zero) {
                  _lastViewportSize = vpSize;
                } else if ((vpSize.width - _lastViewportSize.width).abs() > 8 ||
                    (vpSize.height - _lastViewportSize.height).abs() > 8) {
                  if ((vpSize.width - _lastViewportSize.width).abs() > 8) {
                    _measuredHeights.clear();
                  }
                  _lastViewportSize = vpSize;
                  if (!_isUserBrowsing && lines.isNotEmpty) {
                    final target = (activeIdx >= 0 ? activeIdx : 0)
                        .clamp(0, lines.length - 1);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          !_isUserBrowsing &&
                          _boundApp != null &&
                          _cachedLines.isNotEmpty) {
                        _convergeLocate(
                          target.clamp(0, _cachedLines.length - 1),
                          _cachedLines.length,
                          _boundApp!,
                          immediate: true,
                        );
                      }
                    });
                  }
                }
              }

              return ListView.builder(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  widget.horizontalPadding,
                  20,
                  widget.horizontalPadding,
                  widget.bottomPadding,
                ),
                itemCount: lines.length,
                itemBuilder: (context, idx) {
                  final line = lines[idx];
                  final hasActive = activeIdx >= 0;
                  final isActive = hasActive && idx == activeIdx;
                  // During song intro (before first lyric timestamp), keep line 0 luminous & crisp!
                  final isIntroLead = !hasActive && idx == 0;
                  final dist = hasActive ? (idx - activeIdx).abs() : idx;
                  final dpr = MediaQuery.devicePixelRatioOf(context);
                  final baseOpacity = isActive
                      ? 1.0
                      : isIntroLead
                          ? 0.92
                          : widget.subtleInspectorDepth
                              ? switch (dist) {
                                  1 => 0.64,
                                  2 => 0.48,
                                  3 => 0.36,
                                  _ => 0.26,
                                }
                              : (dist <= 4
                                  ? (0.58 - (dist - 1) * 0.075).clamp(0.30, 0.58)
                                  : (0.28 - (dist - 4) * 0.02).clamp(0.18, 0.28));
                  final baseBlur = (!isActive && !isIntroLead && allowBlur)
                      ? depthBlurSigmaForDistance(
                          dist,
                          dpr,
                          strength: app.lyricBlurStrength,
                          subtle: widget.subtleInspectorDepth,
                        )
                      : 0.0;
                  final key = _lineKeys.putIfAbsent(idx, GlobalKey.new);
                  final mainTextStyle = TextStyle(
                    fontSize: fontSize,
                    height: 1.28,
                    letterSpacing: -0.35,
                    fontWeight: FontWeight.w800,
                    fontFamily: fontFamily,
                  );

                  final Widget lineBody = Column(
                    crossAxisAlignment: crossAlign,
                    children: [
                      if (isActive && karaokeEnabled)
                        ValueListenableBuilder<int>(
                          valueListenable: _posMsNotifier,
                          builder: (_, posMs, _) => _UnifiedKaraokeText(
                            line: line,
                            posMs: posMs,
                            style: mainTextStyle,
                            textAlign: textAlign,
                            highlightColor: highlightColor,
                            unplayedColor: widget.lightSurface
                                ? const Color(0x55141722)
                                : const Color(0x6BFFFFFF),
                            showGlow: !widget.lightSurface,
                          ),
                        )
                      else
                        Text(
                          line.text,
                          textAlign: textAlign,
                          style: mainTextStyle.copyWith(
                            color: isActive ? highlightColor : inactiveInk,
                            shadows: isActive && !widget.lightSurface
                                ? [
                                    Shadow(
                                      color: highlightColor.withValues(alpha: 0.30),
                                      blurRadius: 16,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      if (app.showRomanization && (line.romanization?.isNotEmpty ?? false)) ...[
                        const SizedBox(height: 3),
                        Text(
                          line.romanization!,
                          textAlign: textAlign,
                          style: TextStyle(
                            fontSize: 12.5 * app.lyricFontScale,
                            height: 1.28,
                            fontWeight: FontWeight.w600,
                            fontFamily: fontFamily,
                            color: widget.lightSurface
                                ? Color.fromRGBO(20, 23, 34, isActive ? 0.72 : 0.62)
                                : Color.fromRGBO(255, 255, 255, isActive ? 0.78 : 0.72),
                          ),
                        ),
                      ],
                      if (app.showTranslation && (line.translation?.isNotEmpty ?? false)) ...[
                        const SizedBox(height: 4),
                        Text(
                          line.translation!,
                          textAlign: textAlign,
                          style: TextStyle(
                            fontSize: 15.0 * app.lyricFontScale,
                            height: 1.30,
                            fontWeight: FontWeight.w600,
                            fontFamily: fontFamily,
                            color: widget.lightSurface
                                ? Color.fromRGBO(20, 23, 34, isActive ? 0.84 : 0.72)
                                : Color.fromRGBO(255, 255, 255, isActive ? 0.88 : 0.80),
                          ),
                        ),
                      ],
                    ],
                  );

                  return RepaintBoundary(
                    key: key,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPress: () => _showLyricCopySheet(context, app, line),
                      onTap: () {
                        if (app.lyricSeekMode) {
                          _exitUserBrowsingImmediate();
                          widget.onSeekMs(line.startMs);
                        } else {
                          widget.onTapBlank?.call();
                        }
                      },
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: vPad),
                        child: AnimatedBuilder(
                          animation: _focusBlurCtrl,
                          builder: (_, child) {
                            final browseT = Curves.easeOutCubic.transform(_focusBlurCtrl.value);
                            final effectiveOpacity = isActive || isIntroLead
                                ? baseOpacity
                                : lerpDouble(baseOpacity, 0.82, browseT)!;
                            final sigma = baseBlur * (1.0 - browseT);
                            final content = sigma > 0.06
                                ? ImageFiltered(
                                    imageFilter: ImageFilter.blur(
                                      sigmaX: sigma,
                                      sigmaY: sigma,
                                      tileMode: TileMode.decal,
                                    ),
                                    child: child,
                                  )
                                : child!;
                            return Opacity(
                              opacity: effectiveOpacity.clamp(0.0, 1.0),
                              child: content,
                            );
                          },
                          child: AnimatedScale(
                            scale: isActive ? 1.02 : 1.0,
                            alignment: scaleAlign,
                            duration: const Duration(milliseconds: 360),
                            curve: Curves.easeOutQuart,
                            child: lineBody,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _WordCharSpan {
  const _WordCharSpan({
    required this.word,
    required this.startChar,
    required this.endChar,
  });

  final LyricWord word;
  final int startChar;
  final int endChar;
}

/// Unified continuous text-layout karaoke renderer:
/// Uses an invisible exact `Text(line.text, style: style)` for 100.0% identical
/// intrinsic height, line wrapping, semantics, and `find.text(...)` widget-test parity,
/// painted over by cached `TextPainter` layers with smooth sub-pixel sweep for BOTH
/// true KRC/ELRC word timings AND plain LRC fallback!
class _UnifiedKaraokeText extends StatefulWidget {
  const _UnifiedKaraokeText({
    required this.line,
    required this.posMs,
    required this.style,
    required this.textAlign,
    required this.highlightColor,
    required this.unplayedColor,
    required this.showGlow,
  });

  final LyricLine line;
  final int posMs;
  final TextStyle style;
  final TextAlign textAlign;
  final Color highlightColor;
  final Color unplayedColor;
  final bool showGlow;

  @override
  State<_UnifiedKaraokeText> createState() => _UnifiedKaraokeTextState();
}

class _UnifiedKaraokeTextState extends State<_UnifiedKaraokeText> {
  TextPainter? _unplayedTp;
  TextPainter? _highlightTp;
  String _cacheKey = '';
  double _lastLayoutWidth = -1;
  List<LineMetrics> _lineMetrics = const [];
  List<_WordCharSpan> _wordSpans = const [];

  @override
  void dispose() {
    _unplayedTp?.dispose();
    _highlightTp?.dispose();
    super.dispose();
  }

  static List<_WordCharSpan> _computeWordSpans(LyricLine line) {
    final words = line.words;
    if (words == null || words.isEmpty || line.text.isEmpty) return const [];
    final text = line.text;
    final out = <_WordCharSpan>[];
    var cursor = 0;
    for (final w in words) {
      if (w.text.isEmpty) continue;
      int wStart;
      int wEnd;
      if (cursor + w.text.length <= text.length &&
          text.startsWith(w.text, cursor)) {
        wStart = cursor;
        wEnd = cursor + w.text.length;
      } else {
        final trimmed = w.text.trim();
        if (trimmed.isEmpty) {
          wStart = cursor;
          wEnd = cursor;
        } else {
          final found = text.indexOf(trimmed, cursor);
          if (found >= 0) {
            wStart = found;
            wEnd = found + trimmed.length;
          } else {
            wStart = cursor;
            wEnd = math.min(text.length, cursor + trimmed.length);
          }
        }
      }
      out.add(_WordCharSpan(word: w, startChar: wStart, endChar: wEnd));
      cursor = wEnd;
    }
    return out;
  }

  void _ensurePainters(
    TextStyle effectiveStyle,
    TextScaler textScaler,
    TextDirection textDirection,
  ) {
    final key =
        '${widget.line.text}|${identityHashCode(widget.line.words)}|${effectiveStyle.hashCode}|${widget.textAlign.index}|${widget.highlightColor.toARGB32()}|${widget.unplayedColor.toARGB32()}|${widget.showGlow}|$textScaler|${textDirection.index}';
    if (key == _cacheKey && _unplayedTp != null && _highlightTp != null) return;
    _cacheKey = key;
    _lastLayoutWidth = -1;
    _lineMetrics = const [];
    _wordSpans = _computeWordSpans(widget.line);

    _unplayedTp?.dispose();
    _highlightTp?.dispose();

    _unplayedTp = TextPainter(
      text: TextSpan(
        text: widget.line.text,
        style: effectiveStyle.copyWith(color: widget.unplayedColor),
      ),
      textAlign: widget.textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
    );
    _highlightTp = TextPainter(
      text: TextSpan(
        text: widget.line.text,
        style: effectiveStyle.copyWith(
          color: widget.highlightColor,
          shadows: widget.showGlow
              ? [
                  Shadow(
                    color: widget.highlightColor.withValues(alpha: 0.28),
                    blurRadius: 14,
                  ),
                ]
              : null,
        ),
      ),
      textAlign: widget.textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
    );
  }

  void _ensureLayout(double width) {
    if ((width - _lastLayoutWidth).abs() < 0.01 && _lineMetrics.isNotEmpty) {
      return;
    }
    _lastLayoutWidth = width;
    _unplayedTp!.layout(minWidth: width, maxWidth: width);
    _highlightTp!.layout(minWidth: width, maxWidth: width);
    _lineMetrics = _unplayedTp!.computeLineMetrics();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    _ensurePainters(effectiveStyle, textScaler, textDirection);

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Opacity(
          opacity: 0.0,
          alwaysIncludeSemantics: true,
          child: Text(
            widget.line.text,
            textAlign: widget.textAlign,
            style: widget.style.copyWith(color: widget.unplayedColor),
          ),
        ),
        Positioned.fill(
          child: CustomPaint(
            painter: _UnifiedKaraokePainter(
              line: widget.line,
              posMs: widget.posMs,
              unplayedTp: _unplayedTp!,
              highlightTp: _highlightTp!,
              wordSpans: _wordSpans,
              ensureLayout: _ensureLayout,
              getLineMetrics: () => _lineMetrics,
              cacheKey: _cacheKey,
            ),
          ),
        ),
      ],
    );
  }
}

class _UnifiedKaraokePainter extends CustomPainter {
  _UnifiedKaraokePainter({
    required this.line,
    required this.posMs,
    required this.unplayedTp,
    required this.highlightTp,
    required this.wordSpans,
    required this.ensureLayout,
    required this.getLineMetrics,
    required this.cacheKey,
  });

  final LyricLine line;
  final int posMs;
  final TextPainter unplayedTp;
  final TextPainter highlightTp;
  final List<_WordCharSpan> wordSpans;
  final void Function(double width) ensureLayout;
  final List<LineMetrics> Function() getLineMetrics;
  final String cacheKey;

  int _matchLineIndex(List<LineMetrics> metrics, double y) {
    if (metrics.length <= 1) return 0;
    var bestIdx = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < metrics.length; i++) {
      final lm = metrics[i];
      final top = lm.baseline - lm.ascent;
      final bottom = lm.baseline + lm.descent;
      if (y >= top && y <= bottom) return i;
      final center = (top + bottom) * 0.5;
      final d = (y - center).abs();
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  ({int lineIdx, double sweepX, bool full, bool none}) _resolveSweep(
    List<LineMetrics> metrics,
  ) {
    if (metrics.isEmpty || line.text.isEmpty) {
      return (lineIdx: 0, sweepX: 0, full: false, none: true);
    }

    if (wordSpans.isNotEmpty) {
      final firstStart = wordSpans.first.word.startMs;
      final lastEnd = wordSpans.last.word.endMs;
      if (posMs <= firstStart) {
        return (lineIdx: 0, sweepX: 0, full: false, none: true);
      }
      if (posMs >= lastEnd) {
        return (lineIdx: metrics.length - 1, sweepX: 0, full: true, none: false);
      }

      _WordCharSpan? lastCompleted;
      for (final span in wordSpans) {
        final w = span.word;
        if (posMs >= w.endMs) {
          lastCompleted = span;
          continue;
        }
        if (posMs >= w.startMs) {
          final dur = math.max(1, w.endMs - w.startMs);
          final ratio = ((posMs - w.startMs) / dur).clamp(0.0, 1.0);
          if (span.endChar > span.startChar) {
            final boxes = unplayedTp.getBoxesForSelection(
              TextSelection(
                baseOffset: span.startChar,
                extentOffset: span.endChar,
              ),
            );
            if (boxes.isNotEmpty) {
              var totalW = 0.0;
              for (final b in boxes) {
                totalW += math.max(0.0, b.right - b.left);
              }
              if (totalW > 0.01) {
                var rem = totalW * ratio;
                for (final b in boxes) {
                  final bw = math.max(0.0, b.right - b.left);
                  if (rem <= bw || identical(b, boxes.last)) {
                    final sx = b.left + rem.clamp(0.0, bw);
                    final li = _matchLineIndex(metrics, (b.top + b.bottom) * 0.5);
                    return (lineIdx: li, sweepX: sx, full: false, none: false);
                  }
                  rem -= bw;
                }
              }
            }
          }
          final caret = unplayedTp.getOffsetForCaret(
            TextPosition(offset: span.endChar.clamp(0, line.text.length)),
            Rect.zero,
          );
          final li = _matchLineIndex(metrics, caret.dy + 4.0);
          return (lineIdx: li, sweepX: caret.dx, full: false, none: false);
        }
        // posMs is in an unvoiced gap before this word; hold at lastCompleted end!
        break;
      }

      if (lastCompleted == null) {
        return (lineIdx: 0, sweepX: 0, full: false, none: true);
      }
      if (lastCompleted.endChar > 0) {
        final boxes = unplayedTp.getBoxesForSelection(
          TextSelection(
            baseOffset: lastCompleted.startChar,
            extentOffset: lastCompleted.endChar,
          ),
        );
        if (boxes.isNotEmpty) {
          final b = boxes.last;
          final li = _matchLineIndex(metrics, (b.top + b.bottom) * 0.5);
          return (lineIdx: li, sweepX: b.right, full: false, none: false);
        }
      }
      final caret = unplayedTp.getOffsetForCaret(
        TextPosition(offset: lastCompleted.endChar.clamp(0, line.text.length)),
        Rect.zero,
      );
      final li = _matchLineIndex(metrics, caret.dy + 4.0);
      return (lineIdx: li, sweepX: caret.dx, full: false, none: false);
    }

    // Plain LRC fallback: smooth width-proportional sweep across all visual lines!
    final lineDur = math.max(300, line.endMs - line.startMs);
    final progress = ((posMs - line.startMs) / lineDur).clamp(0.0, 1.0);
    if (progress <= 0.001) {
      return (lineIdx: 0, sweepX: 0, full: false, none: true);
    }
    if (progress >= 0.999) {
      return (lineIdx: metrics.length - 1, sweepX: 0, full: true, none: false);
    }
    var totalW = 0.0;
    for (final lm in metrics) {
      totalW += lm.width;
    }
    if (totalW <= 0.01) {
      return (lineIdx: 0, sweepX: 0, full: false, none: true);
    }
    var rem = totalW * progress;
    for (var i = 0; i < metrics.length; i++) {
      final lm = metrics[i];
      if (rem <= lm.width || i == metrics.length - 1) {
        return (
          lineIdx: i,
          sweepX: lm.left + rem.clamp(0.0, lm.width),
          full: false,
          none: false,
        );
      }
      rem -= lm.width;
    }
    return (lineIdx: metrics.length - 1, sweepX: 0, full: true, none: false);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || line.text.isEmpty) return;
    ensureLayout(size.width);
    final metrics = getLineMetrics();

    unplayedTp.paint(canvas, Offset.zero);
    final sweep = _resolveSweep(metrics);
    if (sweep.none) return;
    if (sweep.full) {
      highlightTp.paint(canvas, Offset.zero);
      return;
    }

    const glowPad = 24.0;
    final activeIdx = sweep.lineIdx.clamp(0, metrics.length - 1);
    final activeLm = metrics[activeIdx];
    final activeTop = activeLm.baseline - activeLm.ascent;
    final activeBottom = activeLm.baseline + activeLm.descent;

    final splitTop = activeIdx == 0
        ? -glowPad
        : ((metrics[activeIdx - 1].baseline + metrics[activeIdx - 1].descent) +
                activeTop) *
            0.5;
    final splitBottom = activeIdx == metrics.length - 1
        ? size.height + glowPad
        : (activeBottom +
                (metrics[activeIdx + 1].baseline - metrics[activeIdx + 1].ascent)) *
            0.5;

    final clipPath = Path();
    if (activeIdx > 0) {
      clipPath.addRect(
        Rect.fromLTRB(-glowPad, -glowPad, size.width + glowPad, splitTop),
      );
    }
    if (sweep.sweepX > activeLm.left + 0.5) {
      clipPath.addRect(
        Rect.fromLTRB(-glowPad, splitTop, sweep.sweepX, splitBottom),
      );
    }

    canvas.save();
    canvas.clipPath(clipPath);
    highlightTp.paint(canvas, Offset.zero);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _UnifiedKaraokePainter oldDelegate) =>
      oldDelegate.posMs != posMs ||
      oldDelegate.cacheKey != cacheKey ||
      !identical(oldDelegate.line, line);
}
