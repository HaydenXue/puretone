import 'dart:async';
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

  /// Anti-mosaic Apple Music optical depth-of-field curve (`gentle <= 1.55σ`, `cinema <= 2.25σ`, `off == 0.0`).
  static double depthBlurSigmaForDistance(
    int dist,
    double dpr, {
    String strength = 'gentle',
  }) =>
      _KrcLyricsViewState.depthBlurSigmaForDistance(
        dist,
        dpr,
        strength: strength,
      );

  @override
  State<KrcLyricsView> createState() => _KrcLyricsViewState();
}

class _KrcLyricsViewState extends State<KrcLyricsView>
    with TickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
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
      _activeIdx = -1;
      _needsInitialLocate = true;
    }

    if (sig != _cachedLinesSignature) {
      _cachedLinesSignature = sig;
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
          _locateActiveLine(targetIdx, lines.length, app, immediate: immediate);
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
        _locateActiveLine(target, _cachedLines.length, app, immediate: false);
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
  /// while supporting `'off'` (`0.0σ`) and `'cinema'` (`2.25σ` max).
  static double depthBlurSigmaForDistance(
    int dist,
    double dpr, {
    String strength = 'gentle',
  }) {
    if (dist <= 0 || strength == 'off') return 0.0;
    final base = strength == 'cinema'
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

  void _locateActiveLine(
    int idx,
    int totalCount,
    MeluneAppState app, {
    bool immediate = false,
  }) {
    if (!immediate && DateTime.now().isBefore(_userScrollPauseUntil)) return;
    if (totalCount <= 0 || idx < 0 || idx >= totalCount) return;

    final ctx = _lineKeys[idx]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.28,
        duration: immediate ? Duration.zero : const Duration(milliseconds: 480),
        curve: Curves.easeOutQuart,
      );
      return;
    }

    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final estOffset = (idx * _estimatedLineExtent(app) - pos.viewportDimension * 0.26)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent);

    if (immediate) {
      _scrollController.jumpTo(estOffset);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final mountedCtx = _lineKeys[idx]?.currentContext;
        if (mountedCtx != null) {
          Scrollable.ensureVisible(
            mountedCtx,
            alignment: 0.28,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutQuart,
          );
        }
      });
    } else {
      _scrollController
          .animateTo(
            estOffset,
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutQuart,
          )
          .then((_) {
        if (!mounted) return;
        final mountedCtx = _lineKeys[idx]?.currentContext;
        if (mountedCtx != null && mountedCtx.mounted) {
          Scrollable.ensureVisible(
            mountedCtx,
            alignment: 0.28,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutQuart,
          );
        }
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
          child: ListView.builder(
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
                      : (dist <= 4
                          ? (0.58 - (dist - 1) * 0.075).clamp(0.30, 0.58)
                          : (0.28 - (dist - 4) * 0.02).clamp(0.18, 0.28));
              final baseBlur = (!isActive && !isIntroLead && allowBlur)
                  ? depthBlurSigmaForDistance(
                      dist,
                      dpr,
                      strength: app.lyricBlurStrength,
                    )
                  : 0.0;
              final key = _lineKeys.putIfAbsent(idx, GlobalKey.new);

              final Widget lineBody = Column(
                crossAxisAlignment: crossAlign,
                children: [
                  if (isActive && karaokeEnabled && line.hasWords)
                    ValueListenableBuilder<int>(
                      valueListenable: _posMsNotifier,
                      builder: (_, posMs, _) => _KaraokeWordWrap(
                        words: line.words!,
                        posMs: posMs,
                        fontSize: fontSize,
                        fontFamily: fontFamily,
                        highlightColor: highlightColor,
                        unplayedColor: widget.lightSurface
                            ? const Color(0x55141722)
                            : const Color(0x6BFFFFFF),
                        centered: isCentered,
                      ),
                    )
                  else
                    Text(
                      line.text,
                      textAlign: textAlign,
                      style: TextStyle(
                        fontSize: fontSize,
                        height: 1.28,
                        letterSpacing: -0.35,
                        fontWeight: FontWeight.w800,
                        fontFamily: fontFamily,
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
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                    vertical: 1.5,
                                  ),
                                  child: child,
                                ),
                              )
                            : child!;
                        return Opacity(
                          opacity: effectiveOpacity.clamp(0.0, 1.0),
                          child: content,
                        );
                      },
                      child: AnimatedScale(
                        scale: isActive ? 1.035 : 1.0,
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
          ),
        ),
      ),
    );
  }
}

class _KaraokeWordWrap extends StatelessWidget {
  const _KaraokeWordWrap({
    required this.words,
    required this.posMs,
    required this.fontSize,
    required this.highlightColor,
    required this.unplayedColor,
    required this.centered,
    this.fontFamily,
  });

  final List<LyricWord> words;
  final int posMs;
  final double fontSize;
  final Color highlightColor;
  final Color unplayedColor;
  final bool centered;
  final String? fontFamily;

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontSize: fontSize,
      height: 1.28,
      letterSpacing: -0.35,
      fontWeight: FontWeight.w800,
      fontFamily: fontFamily,
    );
    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      children: [
        for (final w in words) _buildWord(w, baseStyle),
      ],
    );
  }

  Widget _buildWord(LyricWord w, TextStyle style) {
    final dur = w.endMs - w.startMs;
    final ratio = dur <= 0
        ? (posMs >= w.startMs ? 1.0 : 0.0)
        : ((posMs - w.startMs) / dur).clamp(0.0, 1.0);

    if (ratio <= 0.001) {
      return Text(w.text, style: style.copyWith(color: unplayedColor));
    }
    if (ratio >= 0.999) {
      return Text(
        w.text,
        style: style.copyWith(
          color: highlightColor,
          shadows: [
            Shadow(color: highlightColor.withValues(alpha: 0.24), blurRadius: 12),
          ],
        ),
      );
    }

    return ShaderMask(
      shaderCallback: (bounds) => LinearGradient(
        stops: [
          (ratio - 0.08).clamp(0.0, 1.0),
          (ratio + 0.08).clamp(0.0, 1.0),
        ],
        colors: [highlightColor, unplayedColor],
      ).createShader(bounds),
      blendMode: BlendMode.srcIn,
      child: Text(w.text, style: style.copyWith(color: highlightColor)),
    );
  }
}
