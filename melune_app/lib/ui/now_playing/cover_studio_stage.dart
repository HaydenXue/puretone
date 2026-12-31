import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Unified 4-Style Full-Bleed Visual Stage Modes shared across Mobile Landscape,
/// Tablet, and PC Desktop — 1:1 crafted after original MELUNE `CoverFlowStage.vue`,
/// `FoliaClockStage.vue`, and `FoliaCanvasMosaicStage.vue`:
/// 1. [vinyl]        — Frameless Vinyl Sleeve + Spinning Disc & Flowing KRC Lyrics
/// 2. [coverFlow]    — Coda 3D Perspective Cover Flow w/ Satin Floor Mirror Reflection
/// 3. [standbyClock] — 3-Theme Folia Vinyl Clock (黑胶音箱 / 夜灯时钟 / 极简画廊 + OLED防烧屏)
/// 4. [galleryWall]  — 100% Full-Bleed Edge-to-Edge Cover Wall w/ True Blurred Glass Card
enum CoverStudioMode {
  vinyl('stage.vinyl', '黑胶'),
  coverFlow('stage.coverFlow', '3D 画廊'),
  standbyClock('stage.standbyClock', '时钟'),
  galleryWall('stage.galleryWall', '画墙');

  const CoverStudioMode(this.i18nKey, this.fallbackLabel);
  final String i18nKey;
  final String fallbackLabel;

  String labelOf(BuildContext context) => context.tr(i18nKey, fallbackLabel);
}

enum _ClockTheme {
  vinylDesk('黑胶音箱'),
  standby('夜灯时钟'),
  minimal('极简画廊');

  const _ClockTheme(this.label);
  final String label;
}

class CoverStudioStage extends StatefulWidget {
  const CoverStudioStage({
    super.key,
    this.initialMode = CoverStudioMode.coverFlow,
    this.controlledMode,
    this.onModeChanged,
    this.embeddedLandscape = false,
    this.showChrome = true,
    this.showBottomControls = true,
    this.hudVisible = true,
    this.onInteraction,
    this.onExit,
  });

  final CoverStudioMode initialMode;
  final CoverStudioMode? controlledMode;
  final ValueChanged<CoverStudioMode>? onModeChanged;
  final bool embeddedLandscape;
  final bool showChrome;
  final bool showBottomControls;
  final bool hudVisible;
  final VoidCallback? onInteraction;
  final VoidCallback? onExit;

  @override
  State<CoverStudioStage> createState() => _CoverStudioStageState();
}

class _CoverStudioStageState extends State<CoverStudioStage>
    with SingleTickerProviderStateMixin {
  late CoverStudioMode _internalMode = widget.controlledMode ?? widget.initialMode;
  _ClockTheme _clockTheme = _ClockTheme.vinylDesk;
  bool _localHudVisible = true;
  Timer? _localHudTimer;

  // Scoped animation clock (ZERO parent setState per frame -> locked 60/120fps!)
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  final ValueNotifier<double> _animClock = ValueNotifier<double>(0);
  final ValueNotifier<DateTime> _nowClock = ValueNotifier<DateTime>(DateTime.now());
  Timer? _secTimer;
  int _burnInStep = 0;

  // CoverFlow virtual scroll position + target (critically-damped smooth glide)
  double _deckPos = 0;
  double _deckTarget = 0;
  bool _draggingDeck = false;
  int _lastSyncedQueueIndex = -1;
  final ValueNotifier<double> _deckPosNotifier = ValueNotifier<double>(0);

  CoverStudioMode get _mode => widget.controlledMode ?? _internalMode;
  bool get _effectiveHudVisible =>
      widget.showChrome ? _localHudVisible : widget.hudVisible;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _secTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final now = DateTime.now();
      _nowClock.value = now;
      if (now.second == 0) {
        _burnInStep = (_burnInStep + 1) % 8;
      }
    });
    if (widget.showChrome) _bumpLocalHud();
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.004, 0.05);
    _lastTick = elapsed;

    final app = MeluneAppScope.maybeOf(context);
    final playing = app?.isPlaying ?? false;

    // Only advance animClock when an animated element actually needs it
    if ((playing && (_mode == CoverStudioMode.vinyl || _mode == CoverStudioMode.standbyClock)) ||
        _mode == CoverStudioMode.galleryWall) {
      _animClock.value += dt;
    }

    // Smooth critically-damped deck glide in CoverFlow
    if (_mode == CoverStudioMode.coverFlow && !_draggingDeck) {
      final diff = _deckTarget - _deckPos;
      if (diff.abs() > 0.0015) {
        final alpha = 1.0 - math.exp(-13.0 * dt);
        _deckPos += diff * alpha;
        _deckPosNotifier.value = _deckPos;
      } else if (_deckPos != _deckTarget) {
        _deckPos = _deckTarget;
        _deckPosNotifier.value = _deckPos;
      }
    }
  }

  void _bumpLocalHud() {
    widget.onInteraction?.call();
    if (!widget.showChrome) return;
    if (!_localHudVisible) setState(() => _localHudVisible = true);
    _localHudTimer?.cancel();
    _localHudTimer = Timer(const Duration(milliseconds: 3500), () {
      final playing = MeluneAppScope.maybeOf(context)?.isPlaying ?? false;
      if (mounted && playing && !_draggingDeck) {
        setState(() => _localHudVisible = false);
      }
    });
  }

  void _selectMode(CoverStudioMode next) {
    MeluneNativeSystem.instance.haptic('selection');
    _bumpLocalHud();
    if (widget.controlledMode == null) {
      setState(() => _internalMode = next);
    }
    widget.onModeChanged?.call(next);
  }

  void _cycleClockTheme() {
    MeluneNativeSystem.instance.haptic('selection');
    _bumpLocalHud();
    final vals = _ClockTheme.values;
    setState(() {
      _clockTheme = vals[(_clockTheme.index + 1) % vals.length];
    });
  }

  @override
  void dispose() {
    _localHudTimer?.cancel();
    _secTimer?.cancel();
    _ticker.dispose();
    _animClock.dispose();
    _nowClock.dispose();
    _deckPosNotifier.dispose();
    super.dispose();
  }

  List<Song> _resolveDeckSongs(MeluneAppState app) {
    if (app.queue.isNotEmpty) return app.queue;
    if (app.dailySongs.isNotEmpty) return app.dailySongs;
    if (app.newSongs.isNotEmpty) return app.newSongs;
    if (app.recentPlays.isNotEmpty) return app.recentPlays;
    final cur = app.currentSong;
    return cur != null ? [cur] : const [];
  }

  void _syncDeckToActiveIndex(int activeIdx, int len) {
    if (len <= 0) return;
    final clamped = activeIdx.clamp(0, len - 1);
    if (_lastSyncedQueueIndex != clamped && !_draggingDeck) {
      _lastSyncedQueueIndex = clamped;
      _deckTarget = clamped.toDouble();
      if ((_deckPos - _deckTarget).abs() > 4.0) {
        _deckPos = _deckTarget;
        _deckPosNotifier.value = _deckPos;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final songs = _resolveDeckSongs(app);
    final activeIdx = songs.isEmpty ? 0 : app.currentIndex.clamp(0, songs.length - 1);
    _syncDeckToActiveIndex(activeIdx, songs.length);
    final song = app.currentSong ?? (songs.isNotEmpty ? songs[activeIdx] : null);
    final c0 = app.fluidColors.isNotEmpty ? app.fluidColors[0] : const Color(0xFF2C447E);
    final c1 = app.fluidColors.length > 1 ? app.fluidColors[1] : const Color(0xFF241C40);
    final accent = ApplePalette.accent(context);

    return Surface(
      color: const Color(0xFF06070D),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _bumpLocalHud,
        child: Stack(
        fit: StackFit.expand,
        children: [
          // Deep Studio Gallery Backdrop (clean rich spotlight, ZERO muddy grey haze!)
          if (_mode != CoverStudioMode.galleryWall)
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _StudioGalleryBackdropPainter(
                    primary: c0,
                    secondary: c1,
                    accent: accent,
                    standbyMode: _mode == CoverStudioMode.standbyClock &&
                        _clockTheme == _ClockTheme.standby,
                    showFloorHorizon: _mode == CoverStudioMode.coverFlow,
                  ),
                ),
              ),
            ),

          // Active Full-Bleed Visual Stage Body
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeIn,
              child: KeyedSubtree(
                key: ValueKey(_mode),
                child: switch (_mode) {
                  CoverStudioMode.vinyl => _buildFramelessVinylLyricsStage(
                      context,
                      app,
                      song,
                      accent,
                    ),
                  CoverStudioMode.coverFlow => _buildCodaCoverFlowStage(
                      context,
                      app,
                      songs,
                      accent,
                    ),
                  CoverStudioMode.standbyClock => _buildFoliaClockStage(
                      context,
                      app,
                      song,
                      accent,
                    ),
                  CoverStudioMode.galleryWall => _buildFullBleedMosaicWallStage(
                      context,
                      app,
                      songs,
                      song,
                      accent,
                    ),
                },
              ),
            ),
          ),

          // Standalone Top Bar (only when not embedded inside NowPlayingStage/PcImmersiveStage)
          if (widget.showChrome)
            Positioned(
              left: 20,
              right: 20,
              top: MediaQuery.paddingOf(context).top + 12,
              child: AnimatedOpacity(
                opacity: _effectiveHudVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 260),
                child: IgnorePointer(
                  ignoring: !_effectiveHudVisible,
                  child: Row(
                    children: [
                      if (widget.onExit != null)
                        AppleGlassCircleButton(
                          icon: CupertinoIcons.chevron_down,
                          size: 36,
                          iconSize: 16,
                          onArtwork: true,
                          onTap: widget.onExit!,
                        ),
                      const Spacer(),
                      _StudioModeSwitcherPill(
                        value: _mode,
                        onChanged: _selectMode,
                      ),
                      const Spacer(),
                      if (widget.onExit != null) const SizedBox(width: 36),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      ),
    );
  }

  // ============================================================================
  // MODE 1: FRAMELESS VINYL SLEEVE + FLOWING KRC LYRICS (ZERO grey boxes/stick arm!)
  // ============================================================================
  Widget _buildFramelessVinylLyricsStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color accent,
  ) {
    final safePad = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (ctx, box) {
        final compact = box.maxHeight < 460 || box.maxWidth < 760;
        final topInset = safePad.top + (compact ? 48.0 : 76.0);
        final botInset = safePad.bottom + (widget.showBottomControls ? (compact ? 58.0 : 78.0) : 20.0);
        final availH = math.max(150.0, box.maxHeight - topInset - botInset);
        final sleeveSize = math
            .min(availH * (compact ? 0.78 : 0.68), box.maxWidth * (compact ? 0.28 : 0.27))
            .clamp(124.0, 290.0);
        final discPeek = sleeveSize * 0.36;

        return Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                math.max(24.0, safePad.left + 16),
                topInset,
                math.max(24.0, safePad.right + 16),
                botInset,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Left: Pure Frameless Sleeve + Spinning Emerging Vinyl Disc
                  Expanded(
                    flex: 46,
                    child: Center(
                      child: GestureDetector(
                        onTap: () {
                          _bumpLocalHud();
                          unawaited(app.togglePlay());
                        },
                        child: _FramelessVinylAssembly(
                          coverUrl: app.activeDisplayCoverUrl,
                          sleeveSize: sleeveSize,
                          discPeek: discPeek,
                          animClock: _animClock,
                          playing: app.isPlaying,
                          accent: accent,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: compact ? 18 : 38),

                  // Right: Pure Frameless Typography + Flowing KRC Lyrics (ZERO empty box!)
                  Expanded(
                    flex: 54,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          song?.title ?? context.tr('common.waitingPlay', '弥音 · 等待播放'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 20 : 28,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                [
                                  if (song?.artist.isNotEmpty == true) song!.artist,
                                  if (song?.album.isNotEmpty == true) song!.album,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: compact ? 13 : 15,
                                  fontWeight: FontWeight.w500,
                                  color: const Color(0xA8FFFFFF),
                                ),
                              ),
                            ),
                            if (song != null) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0x1CFFFFFF),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  app.activeQuality.label,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.3,
                                    color: Color(0xCCFFFFFF),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        SizedBox(height: compact ? 8 : 14),
                        Expanded(
                          child: app.lyrics.lines.isEmpty
                              ? Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    app.loadingLyrics ? '正在匹配逐字歌词…' : '纯音乐 · 敬请欣赏',
                                    style: TextStyle(
                                      fontSize: compact ? 15 : 18,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0x68FFFFFF),
                                    ),
                                  ),
                                )
                              : KrcLyricsView(
                                  onSeekMs: (ms) => app.seekTo(ms),
                                  horizontalPadding: 0,
                                  bottomPadding: compact ? 24 : 52,
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            if (widget.showBottomControls)
              _buildFloatingTransportFooter(
                context,
                app,
                song,
                compact: compact,
                bottomOffset: safePad.bottom + (compact ? 10 : 20),
              ),
          ],
        );
      },
    );
  }

  // ============================================================================
  // MODE 2: 1:1 ORIGINAL CODA 3D COVER FLOW (landscape-coverflow.webp!)
  // ============================================================================
  Widget _buildCodaCoverFlowStage(
    BuildContext context,
    MeluneAppState app,
    List<Song> songs,
    Color accent,
  ) {
    final safePad = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (ctx, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        final compact = h < 460;
        final cardSize = math
            .min(
              (h - (compact ? 150 : 210)) / 1.24,
              w * (compact ? 0.28 : 0.31),
            )
            .clamp(112.0, 290.0);
        final cardRadius = (cardSize * 0.085).clamp(12.0, 22.0);
        final reflectH = (cardSize * 0.36).clamp(36.0, 96.0);
        final deckCenterY = h * (compact ? 0.41 : 0.42);

        return ValueListenableBuilder<double>(
          valueListenable: _deckPosNotifier,
          builder: (_, deckPos, _) {
            final focusedIdx = songs.isEmpty
                ? 0
                : deckPos.round().clamp(0, songs.length - 1);
            final focusedSong = songs.isEmpty ? app.currentSong : songs[focusedIdx];
            final isFocusedPlaying =
                songs.isNotEmpty && focusedIdx == app.currentIndex && app.isPlaying;

            // Paint outer cards first, centered hero card last (strict painter's order!)
            final visibleOffsets = <int>[];
            for (var d = -4; d <= 4; d++) {
              final idx = focusedIdx + d;
              if (idx >= 0 && idx < songs.length) visibleOffsets.add(idx);
            }
            visibleOffsets.sort((a, b) {
              final da = (a - deckPos).abs();
              final db = (b - deckPos).abs();
              return db.compareTo(da);
            });

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) {
                _draggingDeck = true;
                _bumpLocalHud();
              },
              onHorizontalDragUpdate: (d) {
                if (songs.isEmpty) return;
                final stepPx = math.max(96.0, cardSize * 0.64);
                _deckPos = (_deckPos - d.delta.dx / stepPx)
                    .clamp(-0.35, (songs.length - 1) + 0.35);
                _deckPosNotifier.value = _deckPos;
              },
              onHorizontalDragEnd: (d) {
                _draggingDeck = false;
                if (songs.isEmpty) return;
                final v = d.primaryVelocity ?? 0;
                var target = _deckPos;
                if (v.abs() > 260) {
                  target += v > 0 ? -0.9 : 0.9;
                }
                final snap = target.round().clamp(0, songs.length - 1);
                _deckTarget = snap.toDouble();
                MeluneNativeSystem.instance.haptic('selection');
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 3D Perspective Rounded Vinyl Jackets + Feathered Satin Floor Reflections
                  for (final idx in visibleOffsets)
                    _buildCodaCardItem(
                      idx: idx,
                      song: songs[idx],
                      delta: idx - deckPos,
                      centerX: w * 0.5,
                      centerY: deckCenterY,
                      cardSize: cardSize,
                      cardRadius: cardRadius,
                      reflectH: reflectH,
                      isPlayingCurrent:
                          idx == app.currentIndex && app.isPlaying,
                      accent: accent,
                      onTapCard: () {
                        _bumpLocalHud();
                        if (idx == focusedIdx) {
                          if (idx == app.currentIndex) {
                            unawaited(app.togglePlay());
                          } else {
                            _lastSyncedQueueIndex = idx;
                            unawaited(app.playQueue(songs, idx));
                          }
                        } else {
                          _deckTarget = idx.toDouble();
                          MeluneNativeSystem.instance.haptic('selection');
                        }
                      },
                    ),

                  // 100% Frameless Centered Typography Directly Underneath Floor (1:1 landscape-coverflow.webp!)
                  Positioned(
                    left: 32,
                    right: 32,
                    bottom: safePad.bottom +
                        (widget.showBottomControls ? (compact ? 60 : 82) : 20),
                    child: IgnorePointer(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            focusedSong?.title ??
                                context.tr('common.waitingPlay', '弥音 · 等待播放'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 18 : 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.35,
                              color: const Color(0xFFFFFFFF),
                              shadows: const [
                                Shadow(
                                  color: Color(0x88000000),
                                  blurRadius: 14,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              if (focusedSong?.artist.isNotEmpty == true)
                                focusedSong!.artist,
                              if (focusedSong?.album.isNotEmpty == true)
                                focusedSong!.album,
                              if (songs.isNotEmpty)
                                '${focusedIdx + 1} / ${songs.length}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 12.5 : 13.5,
                              fontWeight: FontWeight.w500,
                              color: isFocusedPlaying
                                  ? const Color(0xB8FFFFFF)
                                  : const Color(0x92FFFFFF),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 1:1 Original Centered 5-Button Pill Footer (Heart / Prev / White Play / Next / Mode)
                  if (widget.showBottomControls)
                    _buildFloatingTransportFooter(
                      context,
                      app,
                      focusedSong,
                      compact: compact,
                      bottomOffset: safePad.bottom + (compact ? 10 : 20),
                      alwaysVisible: true,
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildCodaCardItem({
    required int idx,
    required Song song,
    required double delta,
    required double centerX,
    required double centerY,
    required double cardSize,
    required double cardRadius,
    required double reflectH,
    required bool isPlayingCurrent,
    required Color accent,
    required VoidCallback onTapCard,
  }) {
    final absD = delta.abs();
    final sign = delta == 0 ? 0.0 : (delta > 0 ? 1.0 : -1.0);
    // Exact Coda CoverFlow geometry: crisp center hero + balanced symmetrical fanned wings
    final offsetX = absD <= 1.0
        ? delta * cardSize * 0.86
        : sign * (cardSize * 0.86 + (absD - 1.0) * cardSize * 0.40);
    final scale = (1.0 - (absD.clamp(0.0, 1.0) * 0.16) - (math.max(0.0, absD - 1.0) * 0.055))
        .clamp(0.56, 1.0);
    final yawDeg = sign * (absD.clamp(0.0, 1.0) * 44.0 + math.max(0.0, absD - 1.0) * 2.5).clamp(0.0, 50.0);
    final yawRad = -yawDeg * math.pi / 180.0;
    final opacity = (1.0 - math.max(0.0, absD - 1.5) * 0.28).clamp(0.0, 1.0);
    final isCenter = absD < 0.28;

    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.00145)
      ..rotateY(yawRad)
      ..scaleByDouble(scale, scale, 1.0, 1.0);

    final shadeAlpha = (absD.clamp(0.0, 1.2) * 0.34).clamp(0.0, 0.44);

    return Positioned(
      left: centerX + offsetX - cardSize * 0.5,
      top: centerY - cardSize * 0.5,
      width: cardSize + (isCenter ? cardSize * 0.24 : 0),
      height: cardSize + reflectH + 8,
      child: Opacity(
        opacity: opacity,
        child: Transform(
          alignment: Alignment(
            isCenter ? -0.18 : 0.0,
            -0.32,
          ),
          transform: matrix,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Subtle emerging vinyl disc peeking out behind playing center cover (like v286 poster!)
              if (isCenter && isPlayingCurrent)
                Positioned(
                  left: cardSize * 0.32,
                  top: cardSize * 0.045,
                  width: cardSize * 0.91,
                  height: cardSize * 0.91,
                  child: IgnorePointer(
                    child: _SpinningVinylDisc(
                      size: cardSize * 0.91,
                      coverUrl: song.coverUrl,
                      animClock: _animClock,
                      playing: true,
                    ),
                  ),
                ),

              // Main Rounded Album Jacket + Studio Key-Light Bevel
              Positioned(
                left: 0,
                top: 0,
                width: cardSize,
                height: cardSize,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: onTapCard,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(cardRadius),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF000000)
                                .withValues(alpha: isCenter ? 0.62 : 0.42),
                            blurRadius: isCenter ? 38 : 20,
                            offset: Offset(0, isCenter ? 18 : 10),
                          ),
                          if (isCenter)
                            BoxShadow(
                              color: accent.withValues(alpha: 0.22),
                              blurRadius: 42,
                              spreadRadius: -4,
                            ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(cardRadius),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            MeluneArtwork(
                              url: song.coverUrl,
                              size: cardSize,
                              radius: cardRadius,
                            ),
                            // Studio directional key-light shading on angled wings
                            if (shadeAlpha > 0.02)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: delta > 0
                                        ? Alignment.centerLeft
                                        : Alignment.centerRight,
                                    end: delta > 0
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    colors: [
                                      const Color(0x0AFFFFFF),
                                      const Color(0x00000000),
                                      Color.fromRGBO(5, 7, 14, shadeAlpha),
                                    ],
                                    stops: const [0.0, 0.35, 1.0],
                                  ),
                                ),
                              ),
                            // Crisp 1px beveled glass rim highlight
                            IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(cardRadius),
                                  border: Border.all(
                                    color: isCenter
                                        ? const Color(0x52FFFFFF)
                                        : const Color(0x28FFFFFF),
                                    width: isCenter ? 1.15 : 0.9,
                                  ),
                                ),
                              ),
                            ),
                            // Subtle active playing equalizer orb in bottom-right corner (1:1 landscape-coverflow.webp!)
                            if (isCenter && isPlayingCurrent)
                              Positioned(
                                right: 12,
                                bottom: 12,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: const Color(0x960A0D16),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0x36FFFFFF),
                                      width: 0.8,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: const AppleEqualizerWave(
                                    playing: true,
                                    size: 13,
                                    color: Color(0xFFFFFFFF),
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

              // Feathered Satin Mirror Floor Reflection (flush right underneath cover!)
              Positioned(
                left: 0,
                top: cardSize + 3,
                width: cardSize,
                height: reflectH,
                child: IgnorePointer(
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.42, 0.82, 1.0],
                      colors: [
                        Color.fromRGBO(0, 0, 0, isCenter ? 0.36 : 0.22),
                        Color.fromRGBO(0, 0, 0, isCenter ? 0.14 : 0.08),
                        const Color.fromRGBO(0, 0, 0, 0.025),
                        const Color.fromRGBO(0, 0, 0, 0.0),
                      ],
                    ).createShader(rect),
                    child: ClipRRect(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(cardRadius),
                      ),
                      child: Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.diagonal3Values(1.0, -1.0, 1.0),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          heightFactor: reflectH / cardSize,
                          child: MeluneArtwork(
                            url: song.coverUrl,
                            size: cardSize,
                            radius: cardRadius,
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

  // ============================================================================
  // MODE 3: 1:1 ORIGINAL FOLIA VINYL CLOCK STAGE (v286-05-coverflow-clock.png!)
  //   3 Themes: 黑胶音箱 (Vinyl Desk) | 夜灯时钟 (StandBy) | 极简画廊 (Minimal)
  //   + 60s OLED Burn-in Micro-Orbit + Razor-thin Bottom Progress Line
  // ============================================================================
  Widget _buildFoliaClockStage(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color accent,
  ) {
    final safePad = MediaQuery.paddingOf(context);
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

    return LayoutBuilder(
      builder: (ctx, box) {
        final compact = box.maxHeight < 460 || box.maxWidth < 760;
        final burnAngle = (_burnInStep / 8.0) * math.pi * 2;
        final burnDx = math.cos(burnAngle) * 3.0;
        final burnDy = math.sin(burnAngle) * 2.0;

        return ValueListenableBuilder<DateTime>(
          valueListenable: _nowClock,
          builder: (_, now, _) {
            final hh = now.hour.toString().padLeft(2, '0');
            final mm = now.minute.toString().padLeft(2, '0');
            final colonDim = now.second.isOdd;
            final dateText =
                '${now.month}月${now.day}日 · ${weekdays[(now.weekday - 1).clamp(0, 6)]}';

            return Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 1200),
                    curve: Curves.easeOut,
                    transform: Matrix4.translationValues(burnDx, burnDy, 0),
                    padding: EdgeInsets.fromLTRB(
                      math.max(28.0, safePad.left + 20),
                      safePad.top + (compact ? 42 : 68),
                      math.max(28.0, safePad.right + 20),
                      safePad.bottom + (compact ? 56 : 74),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1020),
                      child: switch (_clockTheme) {
                        _ClockTheme.vinylDesk => _buildClockVinylDeskBody(
                            context,
                            app,
                            song,
                            accent,
                            hh: hh,
                            mm: mm,
                            colonDim: colonDim,
                            dateText: dateText,
                            compact: compact,
                            maxH: box.maxHeight,
                            maxW: box.maxWidth,
                          ),
                        _ClockTheme.standby => _buildClockStandbyBody(
                            context,
                            app,
                            song,
                            accent,
                            hh: hh,
                            mm: mm,
                            colonDim: colonDim,
                            dateText: dateText,
                            compact: compact,
                          ),
                        _ClockTheme.minimal => _buildClockMinimalBody(
                            context,
                            app,
                            song,
                            accent,
                            hh: hh,
                            mm: mm,
                            colonDim: colonDim,
                            dateText: dateText,
                            compact: compact,
                            maxH: box.maxHeight,
                          ),
                      },
                    ),
                  ),
                ),

                // Auto-Hiding Subtle Desk Controls: Style Pill + Compact Transport
                if (widget.showBottomControls)
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: safePad.bottom + (compact ? 12 : 22),
                    child: AnimatedOpacity(
                      opacity: _effectiveHudVisible ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 280),
                      child: IgnorePointer(
                        ignoring: !_effectiveHudVisible,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            // Theme Switcher Pill (黑胶音箱 / 夜灯时钟 / 极简画廊)
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                key: const ValueKey('clock_theme_cycle_btn'),
                                onTap: _cycleClockTheme,
                                child: Container(
                                  height: compact ? 34 : 38,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: const Color(0x4610131E),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: const Color(0x2EFFFFFF),
                                      width: 0.85,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        CupertinoIcons.sparkles,
                                        size: 13.5,
                                        color: Color(0xDDFFFFFF),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _clockTheme.label,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xEEFFFFFF),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            // Compact Desk Transport Pill
                            Container(
                              height: compact ? 34 : 38,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              decoration: BoxDecoration(
                                color: const Color(0x4610131E),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: const Color(0x2EFFFFFF),
                                  width: 0.85,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _StageMiniIconBtn(
                                    icon: CupertinoIcons.backward_fill,
                                    size: compact ? 28 : 30,
                                    iconSize: 14,
                                    onTap: () {
                                      _bumpLocalHud();
                                      app.previousTrack();
                                    },
                                  ),
                                  const SizedBox(width: 4),
                                  _StageMiniIconBtn(
                                    icon: app.isPlaying
                                        ? CupertinoIcons.pause_fill
                                        : CupertinoIcons.play_fill,
                                    size: compact ? 28 : 32,
                                    iconSize: 15,
                                    solidWhite: true,
                                    onTap: () {
                                      _bumpLocalHud();
                                      app.togglePlay();
                                    },
                                  ),
                                  const SizedBox(width: 4),
                                  _StageMiniIconBtn(
                                    icon: CupertinoIcons.forward_fill,
                                    size: compact ? 28 : 30,
                                    iconSize: 14,
                                    onTap: () {
                                      _bumpLocalHud();
                                      app.nextTrack();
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

                // Razor-thin Luminous Bottom Progress Whisper (1:1 FoliaClockStage.vue!)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 2.5,
                  child: ValueListenableBuilder<int>(
                    valueListenable: app.positionMsNotifier,
                    builder: (_, posMs, _) {
                      final dur = app.effectiveDurationMs;
                      final ratio = dur > 0 ? (posMs / dur).clamp(0.0, 1.0) : 0.0;
                      return Stack(
                        children: [
                          const ColoredBox(
                            color: Color(0x18FFFFFF),
                            child: SizedBox.expand(),
                          ),
                          FractionallySizedBox(
                            widthFactor: ratio,
                            child: ColoredBox(
                              color: accent.withValues(alpha: 0.85),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildClockVinylDeskBody(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color accent, {
    required String hh,
    required String mm,
    required bool colonDim,
    required String dateText,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final sleeveSize = math
        .min(maxH * (compact ? 0.56 : 0.44), maxW * 0.28)
        .clamp(124.0, 276.0);
    final discPeek = sleeveSize * 0.34;
    final digitSize = (compact ? 62.0 : 94.0).clamp(52.0, 98.0);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        GestureDetector(
          onTap: () {
            _bumpLocalHud();
            unawaited(app.togglePlay());
          },
          child: _FramelessVinylAssembly(
            coverUrl: app.activeDisplayCoverUrl,
            sleeveSize: sleeveSize,
            discPeek: discPeek,
            animClock: _animClock,
            playing: app.isPlaying,
            accent: accent,
          ),
        ),
        SizedBox(width: compact ? 28 : 64),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Date Banner (warm tinted editorial label)
              Text(
                dateText,
                style: TextStyle(
                  fontSize: compact ? 12.5 : 14.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.0,
                  color: Color.lerp(accent, const Color(0xFFFFD8A8), 0.35)!
                      .withValues(alpha: 0.92),
                ),
              ),
              SizedBox(height: compact ? 2 : 4),
              // Giant Frameless Crisp SF-Style Clock Digits
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    hh,
                    style: TextStyle(
                      fontSize: digitSize,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -2.8,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                  AnimatedOpacity(
                    opacity: colonDim ? 0.35 : 0.95,
                    duration: const Duration(milliseconds: 220),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        ':',
                        style: TextStyle(
                          fontSize: digitSize * 0.92,
                          height: 1.0,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    mm,
                    style: TextStyle(
                      fontSize: digitSize,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -2.8,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 10 : 16),
              if (song != null) ...[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 16 : 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 13 : 14.5,
                          fontWeight: FontWeight.w500,
                          color: const Color(0x90FFFFFF),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 8 : 12),
                Container(
                  width: compact ? 220 : 320,
                  height: 0.8,
                  color: const Color(0x22FFFFFF),
                ),
                SizedBox(height: compact ? 8 : 12),
              ],
              ValueListenableBuilder<String>(
                valueListenable: app.liveLyricNotifier,
                builder: (_, line, _) {
                  final text = line.trim();
                  if (text.isEmpty) return const SizedBox.shrink();
                  return Text(
                    text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 13.5 : 15.5,
                      height: 1.38,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xC2FFFFFF),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildClockStandbyBody(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color accent, {
    required String hh,
    required String mm,
    required bool colonDim,
    required String dateText,
    required bool compact,
  }) {
    final giantSize = compact ? 92.0 : 142.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          dateText,
          style: TextStyle(
            fontSize: compact ? 13 : 15.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.6,
            color: const Color(0x9EFFFFFF),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              hh,
              style: TextStyle(
                fontSize: giantSize,
                height: 0.96,
                fontWeight: FontWeight.w800,
                letterSpacing: -4.0,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: const Color(0xFFFFFFFF),
                shadows: [
                  Shadow(
                    color: accent.withValues(alpha: 0.45),
                    blurRadius: 34,
                  ),
                ],
              ),
            ),
            AnimatedOpacity(
              opacity: colonDim ? 0.30 : 0.95,
              duration: const Duration(milliseconds: 220),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  ':',
                  style: TextStyle(
                    fontSize: giantSize * 0.88,
                    height: 0.96,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
            Text(
              mm,
              style: TextStyle(
                fontSize: giantSize,
                height: 0.96,
                fontWeight: FontWeight.w800,
                letterSpacing: -4.0,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: const Color(0xFFFFFFFF),
                shadows: [
                  Shadow(
                    color: accent.withValues(alpha: 0.45),
                    blurRadius: 34,
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 10 : 18),
        ValueListenableBuilder<String>(
          valueListenable: app.liveLyricNotifier,
          builder: (_, line, _) {
            final text = line.trim();
            if (text.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: compact ? 14 : 17,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xBFFFFFFF),
                ),
              ),
            );
          },
        ),
        if (song != null)
          Container(
            padding: const EdgeInsets.fromLTRB(8, 6, 14, 6),
            decoration: BoxDecoration(
              color: const Color(0x22FFFFFF),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0x24FFFFFF), width: 0.75),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                MeluneArtwork(url: app.activeDisplayCoverUrl, size: 26, radius: 7),
                const SizedBox(width: 9),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    '· ${song.artist}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0x9EFFFFFF),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildClockMinimalBody(
    BuildContext context,
    MeluneAppState app,
    Song? song,
    Color accent, {
    required String hh,
    required String mm,
    required bool colonDim,
    required String dateText,
    required bool compact,
    required double maxH,
  }) {
    final artSize = (maxH * (compact ? 0.56 : 0.44)).clamp(124.0, 270.0);
    final digitSize = compact ? 64.0 : 98.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                color: Color(0x78000000),
                blurRadius: 36,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: MeluneArtwork(
            url: app.activeDisplayCoverUrl,
            size: artSize,
            radius: 20,
          ),
        ),
        SizedBox(width: compact ? 26 : 56),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dateText,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 1.2,
                  color: Color(0x88FFFFFF),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$hh${colonDim ? ' ' : ':'}$mm',
                style: TextStyle(
                  fontSize: digitSize,
                  height: 1.0,
                  fontWeight: FontWeight.w300,
                  letterSpacing: -2.0,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: const Color(0xFFFFFFFF),
                ),
              ),
              SizedBox(height: compact ? 10 : 14),
              if (song != null)
                Text(
                  '${song.title}  ·  ${song.artist}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 14 : 16.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xDEFFFFFF),
                  ),
                ),
              const SizedBox(height: 6),
              ValueListenableBuilder<String>(
                valueListenable: app.liveLyricNotifier,
                builder: (_, line, _) {
                  final text = line.trim();
                  if (text.isEmpty) return const SizedBox.shrink();
                  return Text(
                    text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Color(0x98FFFFFF),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ============================================================================
  // MODE 4: 100% FULL-BLEED EDGE-TO-EDGE COVER WALL + TRUE BLURRED GLASS HERO CARD
  //   (1:1 FoliaCanvasMosaicStage.vue — ZERO outer border crop, ZERO readable clash!)
  // ============================================================================
  Widget _buildFullBleedMosaicWallStage(
    BuildContext context,
    MeluneAppState app,
    List<Song> songs,
    Song? song,
    Color accent,
  ) {
    final safePad = MediaQuery.paddingOf(context);
    final pool = <Song>[
      ...songs,
      ...app.dailySongs,
      ...app.newSongs,
      ...app.recentPlays,
    ];
    final unique = <Song>[];
    final seen = <String>{};
    for (final s in pool) {
      final k = s.coverUrl.isNotEmpty ? s.coverUrl : s.id;
      if (k.isNotEmpty && seen.add(k)) unique.add(s);
    }
    final tiles = unique.isNotEmpty ? unique : (song != null ? [song] : const <Song>[]);

    return LayoutBuilder(
      builder: (ctx, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        final compact = h < 460;
        final laneCount = compact ? 3 : 4;
        final gap = compact ? 8.0 : 10.0;
        final tileSize = ((h + 48.0) / laneCount - gap).clamp(96.0, 210.0);
        final cardMaxW = math.min(w * 0.78, compact ? 430.0 : 540.0);

        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF070910)),

            // 100% Edge-to-Edge Full-Bleed Counter-Drifting Cover Wall (ZERO cropped frame, ZERO RenderFlex overflow!)
            RepaintBoundary(
              child: ClipRect(
                child: OverflowBox(
                  maxWidth: double.infinity,
                  maxHeight: double.infinity,
                  child: Transform.rotate(
                    angle: -0.055,
                    child: ValueListenableBuilder<double>(
                      valueListenable: _animClock,
                      builder: (_, t, _) {
                        return Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var row = 0; row < laneCount; row++) ...[
                              _buildMosaicLane(
                                row: row,
                                tiles: tiles,
                                tileSize: tileSize,
                                gap: gap,
                                clockSec: t,
                                onTapTile: (s) {
                                  _bumpLocalHud();
                                  final idx = songs.indexWhere((q) => q.id == s.id);
                                  if (idx >= 0) {
                                    unawaited(app.playQueue(songs, idx));
                                  } else {
                                    unawaited(app.playQueue([s, ...songs], 0));
                                  }
                                },
                              ),
                              if (row < laneCount - 1) SizedBox(height: gap),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),

            // Soft Cinematic Radial Vignette (dims wall gracefully so center card pops!)
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.center,
                    radius: 1.08,
                    stops: [0.0, 0.55, 1.0],
                    colors: [
                      Color(0x52070910),
                      Color(0x78070910),
                      Color(0xC805070D),
                    ],
                  ),
                ),
              ),
            ),

            // Center True-Blurred Frosted Glass Hero Card (100% sharp & readable, ZERO bleed-through!)
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: cardMaxW),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(
                      sigmaX: 24,
                      sigmaY: 24,
                      tileMode: TileMode.clamp,
                    ),
                    child: Container(
                      padding: EdgeInsets.all(compact ? 14 : 20),
                      decoration: BoxDecoration(
                        color: const Color(0xAA0C101B),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(
                          color: const Color(0x36FFFFFF),
                          width: 1.0,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x88000000),
                            blurRadius: 42,
                            offset: Offset(0, 18),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            onTap: () {
                              _bumpLocalHud();
                              unawaited(app.togglePlay());
                            },
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x66000000),
                                    blurRadius: 18,
                                    offset: Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: MeluneArtwork(
                                url: app.activeDisplayCoverUrl,
                                size: compact ? 84 : 114,
                                radius: 16,
                              ),
                            ),
                          ),
                          SizedBox(width: compact ? 14 : 20),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (app.isPlaying) ...[
                                      AppleEqualizerWave(
                                        playing: true,
                                        size: 11.5,
                                        color: accent,
                                      ),
                                      const SizedBox(width: 7),
                                    ],
                                    Text(
                                      app.isPlaying ? 'NOW PLAYING' : 'PAUSED',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.5,
                                        color: Color.lerp(
                                          accent,
                                          const Color(0xFFFFFFFF),
                                          0.35,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  song?.title ??
                                      context.tr('common.waitingPlay', '弥音 · 等待播放'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: compact ? 18 : 23,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.35,
                                    color: const Color(0xFFFFFFFF),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  [
                                    if (song?.artist.isNotEmpty == true) song!.artist,
                                    if (song?.album.isNotEmpty == true) song!.album,
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: compact ? 12.5 : 14,
                                    color: const Color(0xB2FFFFFF),
                                  ),
                                ),
                                SizedBox(height: compact ? 8 : 11),
                                ValueListenableBuilder<String>(
                                  valueListenable: app.liveLyricNotifier,
                                  builder: (_, line, _) {
                                    final text = line.trim();
                                    if (text.isEmpty) return const SizedBox.shrink();
                                    return Text(
                                      text,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: compact ? 12.5 : 14,
                                        fontWeight: FontWeight.w500,
                                        color: const Color(0xDCFFFFFF),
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
              ),
            ),

            if (widget.showBottomControls)
              _buildFloatingTransportFooter(
                context,
                app,
                song,
                compact: compact,
                bottomOffset: safePad.bottom + (compact ? 10 : 20),
              ),
          ],
        );
      },
    );
  }

  Widget _buildMosaicLane({
    required int row,
    required List<Song> tiles,
    required double tileSize,
    required double gap,
    required double clockSec,
    required ValueChanged<Song> onTapTile,
  }) {
    final dir = row.isEven ? -1.0 : 1.0;
    final speed = 12.0 + (row % 3) * 3.5;
    final unit = tileSize + gap;
    final shift = (clockSec * speed) % unit;
    final dx = dir * shift - unit * 0.5;
    const count = 12;

    return Transform.translate(
      offset: Offset(dx, 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++) ...[
            Builder(
              builder: (_) {
                final item =
                    tiles.isEmpty ? null : tiles[(i + row * 3) % tiles.length];
                return GestureDetector(
                  onTap: item == null ? null : () => onTapTile(item),
                  child: Opacity(
                    opacity: 0.78,
                    child: MeluneArtwork(
                      url: item?.coverUrl ?? '',
                      size: tileSize,
                      radius: 14,
                    ),
                  ),
                );
              },
            ),
            if (i < count - 1) SizedBox(width: gap),
          ],
        ],
      ),
    );
  }

  // ============================================================================
  // SHARED 1:1 APPLE STUDIO 5-BUTTON TRANSPORT PILL (Heart / Prev / White Play / Next / Mode)
  // ============================================================================
  Widget _buildFloatingTransportFooter(
    BuildContext context,
    MeluneAppState app,
    Song? song, {
    required bool compact,
    required double bottomOffset,
    bool alwaysVisible = false,
  }) {
    final visible = alwaysVisible || _effectiveHudVisible;
    final isFav = app.isFavorite(song);
    final playModeIcon = app.playMode == PlayMode.shuffle
        ? CupertinoIcons.shuffle
        : (app.playMode == PlayMode.repeatOne
            ? CupertinoIcons.repeat_1
            : CupertinoIcons.repeat);

    return Positioned(
      left: 0,
      right: 0,
      bottom: bottomOffset,
      child: AnimatedOpacity(
        opacity: visible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 260),
        child: IgnorePointer(
          ignoring: !visible,
          child: Center(
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 12 : 16,
                vertical: compact ? 5 : 7,
              ),
              decoration: BoxDecoration(
                color: const Color(0x5210131E),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: const Color(0x2EFFFFFF),
                  width: 0.85,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x48000000),
                    blurRadius: 22,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _StageMiniIconBtn(
                    icon: isFav ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                    color: isFav ? const Color(0xFFFF375F) : const Color(0xD8FFFFFF),
                    size: compact ? 32 : 36,
                    iconSize: compact ? 16 : 17.5,
                    onTap: () {
                      _bumpLocalHud();
                      if (song != null) app.toggleFavorite(song);
                    },
                  ),
                  SizedBox(width: compact ? 8 : 12),
                  _StageMiniIconBtn(
                    icon: CupertinoIcons.backward_fill,
                    size: compact ? 32 : 36,
                    iconSize: compact ? 16 : 18,
                    onTap: () {
                      _bumpLocalHud();
                      app.previousTrack();
                    },
                  ),
                  SizedBox(width: compact ? 10 : 14),
                  _StageMiniIconBtn(
                    icon: app.isPlaying
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    size: compact ? 40 : 46,
                    iconSize: compact ? 18 : 20,
                    solidWhite: true,
                    onTap: () {
                      _bumpLocalHud();
                      app.togglePlay();
                    },
                  ),
                  SizedBox(width: compact ? 10 : 14),
                  _StageMiniIconBtn(
                    icon: CupertinoIcons.forward_fill,
                    size: compact ? 32 : 36,
                    iconSize: compact ? 16 : 18,
                    onTap: () {
                      _bumpLocalHud();
                      app.nextTrack();
                    },
                  ),
                  SizedBox(width: compact ? 8 : 12),
                  _StageMiniIconBtn(
                    icon: playModeIcon,
                    color: app.playMode == PlayMode.sequence
                        ? const Color(0xB8FFFFFF)
                        : const Color(0xFFFFFFFF),
                    size: compact ? 32 : 36,
                    iconSize: compact ? 15.5 : 17,
                    onTap: () {
                      _bumpLocalHud();
                      app.cyclePlayMode();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// FRAMELESS VINYL ASSEMBLY & SPINNING MICRO-GROOVE DISC (ZERO outer box / arm!)
// ============================================================================

class _FramelessVinylAssembly extends StatelessWidget {
  const _FramelessVinylAssembly({
    required this.coverUrl,
    required this.sleeveSize,
    required this.discPeek,
    required this.animClock,
    required this.playing,
    required this.accent,
  });

  final String coverUrl;
  final double sleeveSize;
  final double discPeek;
  final ValueNotifier<double> animClock;
  final bool playing;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final discSize = sleeveSize * 0.92;
    final radius = (sleeveSize * 0.085).clamp(12.0, 20.0);

    return SizedBox(
      width: sleeveSize + discPeek,
      height: sleeveSize,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: [
          // Emerging Rotating Glossy Vinyl Disc (slides 34~36% out on the right)
          Positioned(
            left: sleeveSize - discSize + discPeek,
            top: (sleeveSize - discSize) * 0.5,
            width: discSize,
            height: discSize,
            child: _SpinningVinylDisc(
              size: discSize,
              coverUrl: coverUrl,
              animClock: animClock,
              playing: playing,
            ),
          ),
          // Crisp Square Cardboard Album Sleeve w/ Subtle Depth Shadow & Top Specular Rim
          Positioned(
            left: 0,
            top: 0,
            width: sleeveSize,
            height: sleeveSize,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                boxShadow: [
                  const BoxShadow(
                    color: Color(0x8A000000),
                    blurRadius: 34,
                    offset: Offset(8, 16),
                  ),
                  BoxShadow(
                    color: accent.withValues(alpha: playing ? 0.24 : 0.08),
                    blurRadius: 42,
                    spreadRadius: -4,
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MeluneArtwork(
                      url: coverUrl,
                      size: sleeveSize,
                      radius: radius,
                    ),
                    // Subtle left spine crease + delicate specular edge
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          border: Border.all(
                            color: const Color(0x36FFFFFF),
                            width: 1.0,
                          ),
                          gradient: const LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            stops: [0.0, 0.04, 0.07, 1.0],
                            colors: [
                              Color(0x30FFFFFF),
                              Color(0x28000000),
                              Color(0x00000000),
                              Color(0x00000000),
                            ],
                          ),
                        ),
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
  }
}

class _SpinningVinylDisc extends StatelessWidget {
  const _SpinningVinylDisc({
    required this.size,
    required this.coverUrl,
    required this.animClock,
    required this.playing,
  });

  final double size;
  final String coverUrl;
  final ValueNotifier<double> animClock;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final labelSize = size * 0.34;
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: animClock,
        builder: (_, t, child) {
          // 22s per full revolution (authentic 33.3 RPM calm glide)
          final angle = (t / 22.0) * math.pi * 2;
          return Transform.rotate(angle: angle, child: child);
        },
        child: Container(
          width: size,
          height: size,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Color(0x88000000),
                blurRadius: 28,
                offset: Offset(6, 12),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: Size.square(size),
                painter: const _VinylMicroGroovePainter(),
              ),
              Container(
                width: labelSize,
                height: labelSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0x40FFFFFF),
                    width: 1.4,
                  ),
                ),
                child: ClipOval(
                  child: MeluneArtwork(
                    url: coverUrl,
                    size: labelSize,
                    radius: labelSize * 0.5,
                  ),
                ),
              ),
              Container(
                width: (size * 0.048).clamp(8.0, 12.0),
                height: (size * 0.048).clamp(8.0, 12.0),
                decoration: BoxDecoration(
                  color: const Color(0xFF090A10),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0x72FFFFFF),
                    width: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VinylMicroGroovePainter extends CustomPainter {
  const _VinylMicroGroovePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.5, size.height * 0.5);
    final r = size.width * 0.5;

    final basePaint = Paint()
      ..shader = const RadialGradient(
        colors: [
          Color(0xFF1A1D26),
          Color(0xFF090A0F),
          Color(0xFF151824),
          Color(0xFF07080D),
        ],
        stops: [0.0, 0.52, 0.85, 1.0],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, basePaint);

    // Subtle specular diagonal vinyl light sheen
    final sheenPaint = Paint()
      ..shader = const SweepGradient(
        colors: [
          Color(0x00FFFFFF),
          Color(0x18FFFFFF),
          Color(0x00FFFFFF),
          Color(0x14FFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: [0.0, 0.14, 0.34, 0.64, 1.0],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r * 0.96, sheenPaint);

    // Fine concentric micro-grooves
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65
      ..color = const Color(0x10FFFFFF);
    for (var frac = 0.40; frac <= 0.94; frac += 0.045) {
      canvas.drawCircle(c, r * frac, groove);
    }

    // Crisp outer rim
    canvas.drawCircle(
      c,
      r - 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0x28FFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylMicroGroovePainter oldDelegate) => false;
}

class _StudioGalleryBackdropPainter extends CustomPainter {
  const _StudioGalleryBackdropPainter({
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.standbyMode,
    required this.showFloorHorizon,
  });

  final Color primary;
  final Color secondary;
  final Color accent;
  final bool standbyMode;
  final bool showFloorHorizon;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Deep studio midnight velvet base
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.54, 1.0],
          colors: [
            Color(0xFF0E111C),
            Color(0xFF0A0C14),
            Color(0xFF06070D),
          ],
        ).createShader(rect),
    );

    // Primary overhead studio spotlight anchored behind center artwork
    final spotCenter = Offset(size.width * 0.5, size.height * 0.40);
    final spotR = math.max(size.width * 0.58, size.height * 0.72);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            primary.withValues(alpha: standbyMode ? 0.34 : 0.48),
            primary.withValues(alpha: standbyMode ? 0.12 : 0.18),
            secondary.withValues(alpha: 0.06),
            const Color(0x0006070D),
          ],
          stops: const [0.0, 0.38, 0.72, 1.0],
        ).createShader(Rect.fromCircle(center: spotCenter, radius: spotR)),
    );

    if (!standbyMode) {
      // Sculptural counter-fill accent washes
      final leftOrb = Offset(size.width * 0.22, size.height * 0.26);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              secondary.withValues(alpha: 0.26),
              const Color(0x0006070D),
            ],
          ).createShader(
            Rect.fromCircle(center: leftOrb, radius: size.longestSide * 0.52),
          ),
      );
      final rightOrb = Offset(size.width * 0.80, size.height * 0.38);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              accent.withValues(alpha: 0.18),
              const Color(0x0006070D),
            ],
          ).createShader(
            Rect.fromCircle(center: rightOrb, radius: size.longestSide * 0.46),
          ),
      );
    }

    // Subtle satin gallery floor horizon plane for 3D CoverFlow reflection
    if (showFloorHorizon) {
      final horizonY = size.height * 0.62;
      final floorRect = Rect.fromLTWH(0, horizonY, size.width, size.height - horizonY);
      canvas.drawRect(
        floorRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0.0, 0.25, 1.0],
            colors: [
              primary.withValues(alpha: 0.10),
              const Color(0x88080A12),
              const Color(0xFF06070D),
            ],
          ).createShader(floorRect),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StudioGalleryBackdropPainter old) =>
      old.primary != primary ||
      old.secondary != secondary ||
      old.accent != accent ||
      old.standbyMode != standbyMode ||
      old.showFloorHorizon != showFloorHorizon;
}

class _StudioModeSwitcherPill extends StatelessWidget {
  const _StudioModeSwitcherPill({
    required this.value,
    required this.onChanged,
  });

  final CoverStudioMode value;
  final ValueChanged<CoverStudioMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0x5210131E),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0x2EFFFFFF), width: 0.85),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final m in CoverStudioMode.values)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onChanged(m),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 170),
                  curve: Curves.easeOutCubic,
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == m
                        ? const Color(0xFFFFFFFF)
                        : const Color(0x00000000),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    m.labelOf(context),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: value == m ? FontWeight.w700 : FontWeight.w600,
                      color: value == m
                          ? const Color(0xFF10131E)
                          : const Color(0xCCFFFFFF),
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

class _StageMiniIconBtn extends StatelessWidget {
  const _StageMiniIconBtn({
    required this.icon,
    required this.onTap,
    this.size = 34,
    this.iconSize = 16,
    this.color = const Color(0xEEFFFFFF),
    this.solidWhite = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final Color color;
  final bool solidWhite;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: solidWhite ? const Color(0xFFFFFFFF) : const Color(0x00000000),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: iconSize,
            color: solidWhite ? const Color(0xFF10131E) : color,
          ),
        ),
      ),
    );
  }
}
