import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:melune_v3/ui/widgets/melune_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/storage/melune_cover_store.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/now_playing/now_playing_stage.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:melune_v3/services/storage/melune_debug_log.dart';

/// 大标题（页面里那颗 34pt 标题）随滚动淡出的曲线。
///
/// 之前用的是 `(1 - a)` 线性淡出：滚动到一半时大标题还剩 50% 不透明度，
/// 而顶部小标题此时已经在淡入，屏幕上就是两个同名字叠在一起 —— 用户看到的
/// 「资料库页标题重影」。现在把淡出提速到 2.6 倍，a≈0.39 时大标题彻底走掉，
/// 小标题从 a=0.42 才开始出现，两者永远不重叠。
double meluneBigTitleOpacity(double a) {
  final v = a.clamp(0.0, 1.0);
  return (1.0 - v * 2.6).clamp(0.0, 1.0);
}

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
    // 小标题延后出现：大标题（meluneBigTitleOpacity）在 a≈0.39 已经走完，
    // 这里从 0.42 起淡入，中间留一小段「都没有标题」的过渡，避免同名字叠影。
    //
    // r102：淡入窗口从 0.58 收紧到 0.26 —— 以前要到 a=1.0 才完全不透明，
    // 整个滚动过程小标题都是半透明灰字，底下列表内容透上来就像「标题重影」。
    final titleA = ((a - 0.42) / 0.26).clamp(0.0, 1.0);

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
                opacity: titleA,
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

    // 遮罩到 a≈0.6 就基本不透，再往下用一段渐变羽化收边。
    // 原来最大只有 0.94·a，滚动过程中列表内容（尤其是那颗大标题）会从半透明
    // 遮罩后面透出来，跟顶部小标题/状态栏时间叠在一起，就是「标题重影」。
    // r93：系数 1.35 → 1.6，让遮罩在小标题出场（a=0.42）之前就基本铺满，
    // 半透明阶段只剩 a<0.3 那一小段，肉眼再也看不到内容透上来。
    // r102：1.6 → 2.1，a≈0.48 就完全不透，小标题变实色时底下已经是实底，不会再叠。
    final veil = (a * 2.1).clamp(0.0, 1.0);

    // Zero-thrash feathered translucent veil (avoids invalidating Impeller BackdropFilter
    // blur textures on every 1px of scroll at 2.5K/3K tablet resolutions!).
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ColoredBox(color: canvas.withValues(alpha: 0.97 * veil), child: row),
        SizedBox(
          height: 18,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  canvas.withValues(alpha: 0.97 * veil),
                  canvas.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
      ],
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
    if (trimmed.isEmpty) {
      meluneImageLog('[MELUNE v3] art empty size=${size.round()}');
      return fallback();
    }
    // 少数接口/旧快照里给的是「没写协议」的裸域名地址（imge.kugou.com/...），
    // 这种值直接判成空会让整页封面悄悄变占位图，这里补齐成 https 再看。
    var normalized = trimmed;
    if (normalized.startsWith('//')) {
      normalized = 'https:$normalized';
    } else if (!normalized.startsWith('http') &&
        !normalized.startsWith('file://') &&
        !normalized.startsWith('/') &&
        !normalized.startsWith('content://') &&
        !normalized.startsWith('data:image/') &&
        !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(normalized) &&
        normalized.contains('.') &&
        normalized.contains('/')) {
      normalized = 'https://$normalized';
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodePx = (size.isFinite && size > 0 ? size * dpr : 256.0)
        .round()
        .clamp(96, 1024);
    final fq = size <= 72 ? FilterQuality.low : FilterQuality.medium;

    if (normalized.startsWith('data:image/')) {
      final bytes = _tryDecodeDataUri(normalized);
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

    // 本地曲目的内嵌封面由原生侧抽出来落成沙箱文件，回传 file:// 路径，
    // 远程封面走自建磁盘缓存（MeluneNetworkImage），本地文件走 Image.file，这里单独走 Image.file。
    if (normalized.startsWith('file://') ||
        normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(normalized)) {
      String path = normalized;
      if (normalized.startsWith('file://')) {
        try {
          path = Uri.parse(normalized).toFilePath();
        } catch (_) {
          path = normalized.replaceFirst('file://', '');
        }
      }
      meluneImageLog('[MELUNE v3] art local size=${size.round()} $path');
      return ClipRRect(
        borderRadius: br,
        child: Image.file(
          File(path),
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

    if (normalized.startsWith('content://')) {
      final immediate = _localBytesCache[normalized];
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
        future: _loadContentBytes(normalized),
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

    if (!normalized.startsWith('http')) {
      meluneImageLog('[MELUNE v3] unusable cover url: "$trimmed"');
      return fallback();
    }

    meluneImageLog('[MELUNE v3] art net size=${size.round()} hash=${normalized.hashCode}');

    return ClipRRect(
      borderRadius: br,
      child: MeluneNetworkImage(
        imageUrl: normalized,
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
}

/// 会自己补歌封面的封面块：曲目自带封面就用自带，没有就交给
/// [MeluneCoverStore] 上网找一张（本地曲目还会落成沙箱文件永久保存）。
/// 解析完 store 会 notifyListeners，这里跟着重建，不用外部操心刷新。
class MeluneSongArtwork extends StatelessWidget {
  const MeluneSongArtwork({
    super.key,
    required this.song,
    this.size = 48,
    this.radius = 9,
    this.circular = false,
  });

  final Song song;
  final double size;
  final double radius;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    final store = MeluneCoverStore.instance;
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final url = store.urlFor(song);
        if (url.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) => store.request(song));
        }
        return MeluneArtwork(
          url: url,
          size: size,
          radius: radius,
          circular: circular,
        );
      },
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
                    MeluneSongArtwork(song: song, size: 48, radius: 9),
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
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4.5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: ApplePalette.subtleFill(context),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              song.isLocal
                                  ? '本地'
                                  : (song.isCloud ? '云盘' : song.bestQualityBadge),
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ),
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
      border = onArtwork ? const Color(0x2EFFFFFF) : ApplePalette.cardBorder(context);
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
