import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/now_playing/now_playing_stage.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:prism_ui/prism_ui.dart';

/// iOS 26 / 27 Zero-Hairline Feathered Top Header:
/// Replaces hard solid bottom border lines with a seamless translucent fog gradient
/// and gentle backdrop blur so scrolling album covers dissolve smoothly under the bar.
class AppleFeatheredHeader extends StatelessWidget {
  const AppleFeatheredHeader({
    super.key,
    required this.compactAlpha,
    required this.title,
    this.leading,
    this.trailing,
  });

  final double compactAlpha;
  final String title;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final canvas = ApplePalette.canvas(context);
    final a = compactAlpha.clamp(0.0, 1.0);

    final row = Padding(
      padding: EdgeInsets.fromLTRB(16, topPad + 8, 16, 12),
      child: SizedBox(
        height: 40,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (leading != null)
              Align(alignment: Alignment.centerLeft, child: leading!),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 52),
              child: Opacity(
                opacity: a,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.25,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
            ),
            if (trailing != null)
              Align(alignment: Alignment.centerRight, child: trailing!),
          ],
        ),
      ),
    );

    if (a <= 0.02) {
      return row;
    }

    // Zero-thrash feathered translucent veil (avoids invalidating Impeller BackdropFilter
    // blur textures on every 1px of scroll at 2.5K/3K tablet resolutions!).
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.72, 1.0],
          colors: [
            canvas.withValues(alpha: 0.94 * a),
            canvas.withValues(alpha: 0.78 * a),
            canvas.withValues(alpha: 0.0),
          ],
        ),
      ),
      child: row,
    );
  }
}

/// Native iOS 26 / 27 Push Route:
/// Right-side spring slide-in, 30% parallax depth dim on outgoing page,
/// and interactive left-edge horizontal swipe-back gesture.
PageRoute<T> appleSlideRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 340),
    reverseTransitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (routeCtx, _, _) => _AppleEdgeSwipeBack(child: page),
    transitionsBuilder: (context, anim, secondaryAnim, child) {
      final inCurve = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final outCurve = CurvedAnimation(
        parent: secondaryAnim,
        curve: Curves.easeOutCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: Offset.zero,
          end: const Offset(-0.24, 0),
        ).animate(outCurve),
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1.0, 0),
            end: Offset.zero,
          ).animate(inCurve),
          child: DecoratedBox(
            decoration: BoxDecoration(
              boxShadow: anim.value > 0 && anim.value < 1
                  ? const [
                      BoxShadow(
                        color: Color(0x48000000),
                        blurRadius: 28,
                        offset: Offset(-8, 0),
                      ),
                    ]
                  : null,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}

class _AppleEdgeSwipeBack extends StatefulWidget {
  const _AppleEdgeSwipeBack({required this.child});
  final Widget child;

  @override
  State<_AppleEdgeSwipeBack> createState() => _AppleEdgeSwipeBackState();
}

class _AppleEdgeSwipeBackState extends State<_AppleEdgeSwipeBack> {
  double _dragX = 0;
  bool _tracking = false;

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (d) {
        if (d.globalPosition.dx <= 28) {
          _tracking = true;
          _dragX = 0;
        }
      },
      onHorizontalDragUpdate: (d) {
        if (!_tracking) return;
        setState(() {
          _dragX = (_dragX + d.delta.dx).clamp(0.0, w);
        });
      },
      onHorizontalDragEnd: (d) {
        if (!_tracking) return;
        _tracking = false;
        final vel = d.primaryVelocity ?? 0;
        if (_dragX > w * 0.28 || vel > 460) {
          Navigator.of(context).maybePop();
        } else {
          setState(() => _dragX = 0);
        }
      },
      onHorizontalDragCancel: () {
        if (!_tracking) return;
        _tracking = false;
        setState(() => _dragX = 0);
      },
      child: AnimatedContainer(
        duration: _tracking ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(_dragX, 0, 0),
        child: widget.child,
      ),
    );
  }
}

/// Cached rounded artwork with subtle Apple Music borderless depth.
/// Supports network (`http`/`https`), local disk files (`file://` or absolute paths),
/// base64 `data:image/...`, AND Android `content://` local audio covers (Fixes #137 & #139!).
class MeluneArtwork extends StatelessWidget {
  const MeluneArtwork({
    super.key,
    required this.url,
    required this.size,
    this.radius = 12,
    this.circular = false,
  });

  final String url;
  final double size;
  final double radius;
  final bool circular;

  static final Map<String, Uint8List> _localBytesCache = <String, Uint8List>{};
  static final Map<String, Future<Uint8List?>> _pendingLocalLoads = <String, Future<Uint8List?>>{};
  static final Set<String> _missingLocalUris = <String>{};

  static Future<Uint8List?> _loadContentBytes(String uri) {
    final cached = _localBytesCache[uri];
    if (cached != null) return Future<Uint8List?>.value(cached);
    if (_missingLocalUris.contains(uri)) return Future<Uint8List?>.value(null);
    return _pendingLocalLoads.putIfAbsent(uri, () async {
      try {
        final bytes = await MeluneNativeSystem.instance.readLocalCoverBytes(uri);
        if (bytes != null && bytes.isNotEmpty) {
          if (_localBytesCache.length >= 160) {
            _localBytesCache.remove(_localBytesCache.keys.first);
          }
          _localBytesCache[uri] = bytes;
          return bytes;
        }
        _missingLocalUris.add(uri);
        return null;
      } finally {
        _pendingLocalLoads.remove(uri);
      }
    });
  }

  static Uint8List? _tryDecodeDataUri(String uri) {
    final cached = _localBytesCache[uri];
    if (cached != null) return cached;
    final comma = uri.indexOf(',');
    if (comma <= 0 || comma + 1 >= uri.length) return null;
    try {
      final bytes = base64Decode(uri.substring(comma + 1));
      if (bytes.isEmpty) return null;
      if (_localBytesCache.length >= 160) {
        _localBytesCache.remove(_localBytesCache.keys.first);
      }
      _localBytesCache[uri] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final br = circular
        ? BorderRadius.circular(size)
        : BorderRadius.circular(radius);

    Widget fallback() => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: br,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF2C2C30), Color(0xFF1A1A1E)]
              : const [Color(0xFFEAEAEF), Color(0xFFD8D8DF)],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        CupertinoIcons.music_note,
        size: size * 0.40,
        color: ApplePalette.tertiaryLabel(context),
      ),
    );

    final trimmed = url.trim();
    if (trimmed.isEmpty) return fallback();

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final isDesktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final decodeScale = isDesktop ? (dpr * 1.5).clamp(1.5, 3.0) : dpr;
    final decodePx = (size.isFinite && size > 0 ? size * decodeScale : 256.0)
        .round()
        .clamp(128, 1024);
    final fq = isDesktop
        ? FilterQuality.high
        : (size <= 64 ? FilterQuality.medium : FilterQuality.high);

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipRRect(
        borderRadius: br,
        child: CachedNetworkImage(
          imageUrl: trimmed,
          width: size,
          height: size,
          memCacheWidth: decodePx,
          memCacheHeight: decodePx,
          filterQuality: fq,
          fit: BoxFit.cover,
          fadeInDuration: const Duration(milliseconds: 140),
          placeholder: (_, _) => fallback(),
          errorWidget: (_, _, _) => fallback(),
        ),
      );
    }

    if (trimmed.startsWith('data:image/')) {
      final bytes = _tryDecodeDataUri(trimmed);
      if (bytes == null) return fallback();
      return ClipRRect(
        borderRadius: br,
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          cacheWidth: decodePx,
          cacheHeight: decodePx,
          filterQuality: fq,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback(),
        ),
      );
    }

    if (trimmed.startsWith('file://') ||
        trimmed.startsWith('/') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(trimmed)) {
      String path = trimmed;
      if (trimmed.startsWith('file://')) {
        try {
          path = Uri.parse(trimmed).toFilePath();
        } catch (_) {
          path = trimmed.replaceFirst('file://', '');
        }
      }
      final f = File(path);
      return ClipRRect(
        borderRadius: br,
        child: Image.file(
          f,
          width: size,
          height: size,
          cacheWidth: decodePx,
          cacheHeight: decodePx,
          filterQuality: fq,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback(),
        ),
      );
    }

    if (trimmed.startsWith('content://')) {
      final immediate = _localBytesCache[trimmed];
      if (immediate != null) {
        return ClipRRect(
          borderRadius: br,
          child: Image.memory(
            immediate,
            width: size,
            height: size,
            cacheWidth: decodePx,
            cacheHeight: decodePx,
            filterQuality: fq,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback(),
          ),
        );
      }
      return FutureBuilder<Uint8List?>(
        future: _loadContentBytes(trimmed),
        builder: (context, snap) {
          final bytes = snap.data;
          if (bytes == null || bytes.isEmpty) return fallback();
          return ClipRRect(
            borderRadius: br,
            child: Image.memory(
              bytes,
              width: size,
              height: size,
              cacheWidth: decodePx,
              cacheHeight: decodePx,
              filterQuality: fq,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallback(),
            ),
          );
        },
      );
    }

    return fallback();
  }
}

/// Unified 5-Platform Apple Music Lossless Quality & Source Micro-Badge:
/// - `Hi-Res`: champagne gold luminous border (`#F5D08A`)
/// - `FLAC / 无损`: ice-crystal sapphire border (`#7CC4FF`)
/// - `320K`: frosted silver rim
/// - In dense lists (`compact: true`), suppresses low-value `128K` clutter so lists stay crisp!
class AppleQualityBadge extends StatelessWidget {
  const AppleQualityBadge({
    super.key,
    required this.label,
    this.compact = false,
    this.onArtwork = false,
  });

  factory AppleQualityBadge.fromSong(
    Song song, {
    Key? key,
    bool compact = false,
    bool onArtwork = false,
  }) {
    final text = song.isLiveStream
        ? 'LIVE'
        : song.isLocal
            ? ((song.fileFormat ?? '').isNotEmpty
                ? song.fileFormat!.toUpperCase()
                : '本地')
            : song.isCloud
                ? '云盘'
                : song.bestQualityBadge;
    return AppleQualityBadge(
      key: key,
      label: text,
      compact: compact,
      onArtwork: onArtwork,
    );
  }

  final String label;
  final bool compact;
  final bool onArtwork;

  @override
  Widget build(BuildContext context) {
    final upper = label.trim().toUpperCase();
    if (upper.isEmpty) return const SizedBox.shrink();
    if (compact && (upper == '128K' || upper == '128' || upper == 'MP3')) {
      return const SizedBox.shrink();
    }
    final dark = onArtwork || ApplePalette.isDark(context);
    final isHiRes = upper.contains('HI-RES') ||
        upper == 'HIRES' ||
        upper == 'DSD' ||
        upper == 'WAV' ||
        upper == '母带';
    final isLossless =
        upper.contains('FLAC') || upper.contains('无损') || upper == 'ALAC' || upper == 'SQ';
    final is320 = upper.contains('320') || upper == 'HQ';
    final isLive = upper == 'LIVE';

    final Color fg;
    final Color bg;
    final Color border;
    if (isHiRes) {
      fg = dark ? const Color(0xFFF6D693) : const Color(0xFF9C6912);
      bg = dark ? const Color(0x28F6D693) : const Color(0x1EE5A82E);
      border = dark ? const Color(0x5CF6D693) : const Color(0x5CE5A82E);
    } else if (isLossless) {
      fg = dark ? const Color(0xFF8CD0FF) : const Color(0xFF1D5BC6);
      bg = dark ? const Color(0x247CC4FF) : const Color(0x183456BE);
      border = dark ? const Color(0x527CC4FF) : const Color(0x463456BE);
    } else if (isLive) {
      fg = const Color(0xFFFF4D6D);
      bg = const Color(0x24FF4D6D);
      border = const Color(0x55FF4D6D);
    } else if (is320) {
      fg = dark ? const Color(0xFFD2D8E6) : const Color(0xFF4A5060);
      bg = dark ? const Color(0x1CFFFFFF) : const Color(0x120B0D14);
      border = dark ? const Color(0x32FFFFFF) : const Color(0x240B0D14);
    } else {
      fg = onArtwork ? const Color(0xCCFFFFFF) : ApplePalette.secondaryLabel(context);
      bg = onArtwork ? const Color(0x20FFFFFF) : ApplePalette.subtleFill(context);
      border = onArtwork ? const Color(0x2EFFFFFF) : AppleSurfaceTokens.softBorder(context);
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 7,
        vertical: compact ? 1.5 : 2.5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(compact ? 4.5 : 6),
        border: Border.all(color: border, width: 0.75),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: compact ? 9.0 : 10.5,
          height: 1.05,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.15,
          color: fg,
        ),
      ),
    );
  }
}

/// Pure Apple Music inset track row (borderless artwork, subtle badge, hairline divider).
class MeluneTrackRow extends StatelessWidget {
  const MeluneTrackRow({
    super.key,
    required this.song,
    required this.isPlaying,
    required this.onTap,
    this.indexNumber,
    this.onMoreTap,
    this.showDivider = true,
  });

  final Song song;
  final bool isPlaying;
  final VoidCallback onTap;
  final int? indexNumber;
  final VoidCallback? onMoreTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppleSpringTap(
          onTap: onTap,
          pressedScale: 0.985,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                if (indexNumber != null) ...[
                  SizedBox(
                    width: 24,
                    child: Text(
                      '$indexNumber',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: isPlaying
                            ? accent
                            : (indexNumber! <= 3
                                ? accent.withValues(alpha: 0.9)
                                : ApplePalette.tertiaryLabel(context)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Stack(
                  children: [
                    MeluneArtwork(url: song.coverUrl, size: 48, radius: 9),
                    if (isPlaying)
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0x78000000),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          alignment: Alignment.center,
                          child: const AppleEqualizerWave(playing: true, size: 16),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                                color: isPlaying ? accent : ApplePalette.label(context),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          AppleQualityBadge.fromSong(song, compact: true),
                        ],
                      ),
                      const SizedBox(height: 2.5),
                      Text(
                        song.album.isNotEmpty
                            ? '${song.artist} — ${song.album}'
                            : song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                if (onMoreTap != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onMoreTap,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 0, 8),
                      child: Icon(
                        CupertinoIcons.ellipsis,
                        size: 18,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (showDivider) AppleHairline(indent: indexNumber != null ? 114 : 80),
      ],
    );
  }
}

/// Vertical modal overlay route for NowPlayingStage that intentionally returns
/// `canTransitionFrom => false` so underlying `appleSlideRoute` pages (DailyRecommend / Playlist)
/// NEVER play a horizontal `-0.24` parallax shift behind NowPlayingStage when opening or
/// pulling down (Fixes #137)!
class _NowPlayingOverlayRoute extends PageRoute<void> {
  _NowPlayingOverlayRoute();

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 260);

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return RepaintBoundary(
      child: Surface(
        color: const Color(0x00000000),
        child: NowPlayingStage(
          onDismiss: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutQuart,
      reverseCurve: Curves.easeInCubic,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(curved),
      child: child,
    );
  }
}

/// Open full-screen Apple Music NowPlaying stage with transparent route so pull-down
/// reveals the real underlying page smoothly (ZERO black background & ZERO slide-back leak!).
Future<void> showNowPlayingStageRoute(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    _NowPlayingOverlayRoute(),
  );
}

/// Apple Music iOS 26 54px full-rounded GLSL Liquid Glass MiniPlayer Capsule.
/// Hidden cleanly when no song is loaded. Supports left/right swipe to skip tracks.
class MeluneMiniPlayerCard extends StatefulWidget {
  const MeluneMiniPlayerCard({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  State<MeluneMiniPlayerCard> createState() => _MeluneMiniPlayerCardState();
}

class _MeluneMiniPlayerCardState extends State<MeluneMiniPlayerCard> {
  double _dragX = 0;

  @override
  Widget build(BuildContext context) {
    // Inside Tablet/PC nested right-pane Navigator, DesktopShell already pins its centered Capsule Dock.
    if (MeluneDesktopContentScope.isInside(context)) {
      return const SizedBox.shrink();
    }
    final app = MeluneAppScope.of(context);
    final song = app.currentSong;
    if (song == null) return const SizedBox.shrink();

    final dur = app.effectiveDurationMs;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) {
            setState(() {
              _dragX = (_dragX + d.delta.dx * 0.45).clamp(-34.0, 34.0);
            });
          },
          onHorizontalDragEnd: (d) {
            final dx = _dragX;
            final vel = d.primaryVelocity ?? 0;
            setState(() => _dragX = 0);
            if (dx <= -18 || vel < -380) {
              MeluneNativeSystem.instance.haptic('light');
              app.nextTrack();
            } else if (dx >= 18 || vel > 380) {
              MeluneNativeSystem.instance.haptic('light');
              app.previousTrack();
            }
          },
          onHorizontalDragCancel: () => setState(() => _dragX = 0),
          onLongPress: () {
            MeluneNativeSystem.instance.haptic('medium');
            showSongActionSheet(context, song);
          },
          onTap: widget.onTap ?? () => showNowPlayingStageRoute(context),
          child: AnimatedContainer(
            duration: _dragX == 0 ? const Duration(milliseconds: 260) : Duration.zero,
            curve: Curves.easeOutBack,
            transform: Matrix4.translationValues(_dragX, 0, 0),
            child: LiquidGlass(
              style: AppleGlass.dockOf(context),
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 54,
                child: Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                      child: Row(
                        children: [
                          Stack(
                            children: [
                              MeluneArtwork(
                                url: app.activeDisplayCoverUrl,
                                size: 38,
                                radius: 19,
                              ),
                              if (app.isPlaying)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    width: 15,
                                    height: 15,
                                    decoration: BoxDecoration(
                                      color: ApplePalette.accent(context),
                                      shape: BoxShape.circle,
                                    ),
                                    alignment: Alignment.center,
                                    child: const AppleEqualizerWave(
                                      playing: true,
                                      size: 9,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              layoutBuilder: (currentChild, previousChildren) => Stack(
                                alignment: Alignment.centerLeft,
                                children: [
                                  ...previousChildren,
                                  ?currentChild,
                                ],
                              ),
                              child: SizedBox(
                                key: ValueKey(song.id),
                                width: double.infinity,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.left,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.15,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    ValueListenableBuilder<String>(
                                      valueListenable: app.liveLyricNotifier,
                                      builder: (context, busLyric, _) {
                                        final liveLyric =
                                            (app.miniPlayerShowLyrics && app.isPlaying)
                                                ? busLyric
                                                : '';
                                        final subtitleText = app.isBuffering
                                            ? '正在缓冲…'
                                            : (liveLyric.isNotEmpty
                                                ? liveLyric
                                                : song.artist);
                                        final subtitleIsLyric =
                                            !app.isBuffering && liveLyric.isNotEmpty;
                                        return AnimatedSwitcher(
                                          duration: const Duration(milliseconds: 260),
                                          layoutBuilder: (cur, prev) => Stack(
                                            alignment: Alignment.centerLeft,
                                            children: [...prev, ?cur],
                                          ),
                                          child: Text(
                                            subtitleText,
                                            key: ValueKey(subtitleText),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.left,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: subtitleIsLyric
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: app.isBuffering
                                                  ? ApplePalette.accent(context)
                                                  : (subtitleIsLyric
                                                      ? ApplePalette.label(context)
                                                          .withValues(alpha: 0.78)
                                                      : ApplePalette.secondaryLabel(
                                                          context)),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          AppleSpringTap(
                            onTap: app.togglePlay,
                            pressedScale: 0.85,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              child: Icon(
                                app.isPlaying
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                size: 21,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                          AppleSpringTap(
                            onTap: app.nextTrack,
                            pressedScale: 0.85,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(6, 10, 8, 10),
                              child: Icon(
                                CupertinoIcons.forward_fill,
                                size: 20,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Subtle 1.8px bottom shimmer progress line scoped to positionMsNotifier!
                    Positioned(
                      left: 26,
                      right: 26,
                      bottom: 2,
                      height: 1.8,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: ColoredBox(
                          color: ApplePalette.hairline(context),
                          child: ValueListenableBuilder<int>(
                            valueListenable: app.positionMsNotifier,
                            builder: (_, posMs, _) {
                              final pct =
                                  dur > 0 ? (posMs / dur).clamp(0.0, 1.0) : 0.0;
                              return FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: pct,
                                child: ColoredBox(
                                  color: ApplePalette.accent(context),
                                ),
                              );
                            },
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
      ),
    );
  }
}

/// Format milliseconds to `m:ss`.
String formatClockMs(int ms) {
  final sec = (ms / 1000).floor().clamp(0, 359999);
  final m = sec ~/ 60;
  final s = sec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}
