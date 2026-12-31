import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Unified Apple Music iOS 27 Corner Radius Scale across all cards, sheets, pills & badges.
abstract final class AppleRadii {
  static const double sm = 12.0;
  static const double md = 16.0;
  static const double lg = 22.0;
  static const double pill = 999.0;
}

/// Marks pages hosted inside Tablet/Desktop's nested right-pane Navigator so detail pages
/// automatically omit redundant mobile MiniPlayers (Desktop's centered capsule dock stays fixed).
class MeluneDesktopContentScope extends InheritedWidget {
  const MeluneDesktopContentScope({
    super.key,
    required this.inside,
    required super.child,
  });

  final bool inside;

  static bool isInside(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MeluneDesktopContentScope>()?.inside == true;

  @override
  bool updateShouldNotify(MeluneDesktopContentScope oldWidget) => inside != oldWidget.inside;
}

/// High-craft Apple iPadOS / macOS Translucent Frosted Panel (ZERO full-screen `LiquidGlassHost`
/// backdrop capture — eliminates 2.5K/3K tablet GPU lag on static Sidebars & Side Drawers while
/// preserving crisp specular hairline rims and subtle tonal depth!).
class AppleFrostedPanel extends StatelessWidget {
  const AppleFrostedPanel({
    super.key,
    required this.child,
    this.radius = 24,
  });

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xE8171922), Color(0xEC11131A)]
                : const [Color(0xF5F7F8FC), Color(0xF8EFF1F7)],
          ),
          border: Border.all(
            color: dark ? const Color(0x26FFFFFF) : const Color(0x1A000000),
            width: 0.75,
          ),
          boxShadow: [
            BoxShadow(
              color: dark ? const Color(0x52000000) : const Color(0x160B1026),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: AppleInlineGlassScope(
            inline: true,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Two-tier Apple Glass performance scope:
/// - Tier 1 (Floating Chrome: dock, MiniPlayer, sidebar, NowPlaying): real GLSL `LiquidGlass` refraction.
/// - Tier 2 (`AppleInlineGlassScope(inline: true)` inside sheets & scrolling lists): zero-capture
///   specular translucent pills & circles for locked 120Hz scrolling with zero GPU backdrop thrash.
class AppleInlineGlassScope extends InheritedWidget {
  const AppleInlineGlassScope({
    super.key,
    required this.inline,
    required super.child,
  });

  final bool inline;

  static bool isInline(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppleInlineGlassScope>()?.inline == true;

  @override
  bool updateShouldNotify(AppleInlineGlassScope oldWidget) => inline != oldWidget.inline;
}

/// Original MELUNE v2.9.1 × Apple Settings colorful translucent squircle icon badge.
class AppleSquircleBadge extends StatelessWidget {
  const AppleSquircleBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 28,
    this.iconSize = 15,
    this.radius = 8,
    this.filled = false,
  });

  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;
  final double radius;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: filled ? color : color.withValues(alpha: dark ? 0.22 : 0.14),
        borderRadius: BorderRadius.circular(radius),
        border: filled
            ? null
            : Border.all(
                color: color.withValues(alpha: dark ? 0.28 : 0.22),
                width: 0.6,
              ),
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        size: iconSize,
        color: filled ? Colors.white : color,
      ),
    );
  }
}

/// Platform-aware iOS 27 Sheet Drag Handle:
/// - Mobile bottom sheets (`SheetType.bottomSheet` / compact width): renders the centered 38×4 pill handle.
/// - Tablet / PC / Car / TV right-sliding side sheets (`SheetType.sideSheet` or wide layout):
///   automatically collapses to subtle top spacing so a useless top bar NEVER floats on side drawers!
class AppleSheetGrabber extends StatelessWidget {
  const AppleSheetGrabber({
    super.key,
    this.topPadding = 10,
    this.bottomPadding = 2,
    this.sideSheetTopSpacer = 6,
  });

  final double topPadding;
  final double bottomPadding;
  final double sideSheetTopSpacer;

  static bool shouldShow(BuildContext context) {
    SheetType? ancestorType;
    context.visitAncestorElements((el) {
      final w = el.widget;
      if (w is SheetProvider) {
        ancestorType = w.type;
        return false;
      }
      return true;
    });
    if (ancestorType == SheetType.sideSheet || ancestorType == SheetType.page) {
      return false;
    }
    if (ancestorType == SheetType.bottomSheet) {
      return true;
    }
    final view = context.getInheritedWidgetOfExactType<ViewScope>();
    if (view != null) {
      return view.isMobile;
    }
    return MediaQuery.sizeOf(context).width < 600;
  }

  @override
  Widget build(BuildContext context) {
    if (!shouldShow(context)) {
      return SizedBox(height: sideSheetTopSpacer);
    }
    return Padding(
      padding: EdgeInsets.only(top: topPadding, bottom: bottomPadding),
      child: Center(
        child: Container(
          width: 38,
          height: 4,
          decoration: BoxDecoration(
            color: ApplePalette.tertiaryLabel(context),
            borderRadius: BorderRadius.circular(99),
          ),
        ),
      ),
    );
  }
}

/// Unified 5-Platform MELUNE Design Tokens (Mobile / Tablet / PC / TV / Car):
/// Standardizes radii, rim highlights, soft borders, and layered ambient shadows across
/// every shell so all 5 form factors share one cohesive Apple Music × MELUNE craft language.
abstract final class AppleSurfaceTokens {
  static const double radiusCoverSmall = 10.0;
  static const double radiusCard = 16.0;
  static const double radiusIsland = 22.0;
  static const double radiusSheet = 26.0;
  static const double radiusPill = 999.0;

  static Color softBorder(BuildContext context) =>
      ApplePalette.isDark(context)
          ? const Color(0x16FFFFFF)
          : const Color(0x14000000);

  static Color topRimSheen(BuildContext context) =>
      ApplePalette.isDark(context)
          ? const Color(0x2EFFFFFF)
          : const Color(0xCCFFFFFF);

  static List<BoxShadow> elevatedShadows(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return [
      BoxShadow(
        color: const Color(0xFF000000).withValues(alpha: dark ? 0.36 : 0.08),
        blurRadius: 28,
        spreadRadius: -4,
        offset: const Offset(0, 12),
      ),
      BoxShadow(
        color: const Color(0xFF000000).withValues(alpha: dark ? 0.18 : 0.04),
        blurRadius: 8,
        offset: const Offset(0, 2),
      ),
    ];
  }
}

/// Original MELUNE v2.9.1 × Apple Music iOS 27 Pure Cool-Neutral Surface & Ink Palette.
/// Zero HCT surface tint contamination: pure #000000/#111217 dark & #FFFFFF/#F3F4F8 light.
abstract final class ApplePalette {
  static const Color moonlitBlueLight = Color(0xFF3456BE);
  static const Color moonlitBlueDark = Color(0xFF6B96FF);
  static const Color appleRedLight = Color(0xFFFA2D48);
  static const Color appleRedDark = Color(0xFFFF4D6D);
  static const Color indigoAccent = moonlitBlueDark;

  static Color canvas(BuildContext context) =>
      isDark(context) ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

  /// Unified single-surface color matching SnapSheet's outer surfaceContainer (zero bottom seam!).
  static Color sheetBg(BuildContext context) =>
      isDark(context) ? const Color(0xFF13141A) : const Color(0xFFF7F8FB);

  static Color groupedCard(BuildContext context) =>
      isDark(context) ? const Color(0xEB1C1D24) : const Color(0xFFFFFFFF);

  static Color cardBorder(BuildContext context) =>
      isDark(context) ? const Color(0x16FFFFFF) : const Color(0x12000000);

  static Color subtleFill(BuildContext context) =>
      isDark(context) ? const Color(0x1AFFFFFF) : const Color(0x0D000000);

  static Color label(BuildContext context) =>
      isDark(context) ? const Color(0xFFF5F5F7) : const Color(0xFF0B0B0F);

  static Color secondaryLabel(BuildContext context) =>
      isDark(context) ? const Color(0xFFB6B7C2) : const Color(0xFF63636A);

  static Color tertiaryLabel(BuildContext context) =>
      isDark(context) ? const Color(0xFF8E909E) : const Color(0xFFA6A6AE);

  static Color hairline(BuildContext context) =>
      isDark(context) ? const Color(0x1EFFFFFF) : const Color(0x16000000);

  static bool isDark(BuildContext context) =>
      context.colorScheme.brightness == Brightness.dark;

  static Color accent(BuildContext context) => context.colorScheme.primary;

  /// WCAG-safe foreground text color over any dynamic album accent fill.
  static Color accentForeground(Color bg) =>
      bg.computeLuminance() > 0.56 ? const Color(0xFF0B0B0F) : const Color(0xFFFFFFFF);

  /// Editorial dual-mode Moonlit Hero card gradient (matching v2.9.1 `--ml-hero-blue-bg`).
  static LinearGradient heroBlueGradient(BuildContext context) => isDark(context)
      ? const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A2859), Color(0xFF131936), Color(0xFF11131D)],
        )
      : const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEAF0FF), Color(0xFFF3F6FF), Color(0xFFFFFFFF)],
        );
}

/// Crystal-clear iOS 26/27 water-droplet GLSL LiquidGlass presets that genuinely obey
/// the user's 4-level `GlassPreset` (`off / frosted / liquid / crystal`).
abstract final class AppleGlass {
  static GlassPreset _presetOf(BuildContext? context) {
    if (context == null) return GlassPreset.crystal;
    final app = MeluneAppScope.maybeOf(context);
    if (app == null) return GlassPreset.crystal;
    if (app.lowEndGpuGuard && app.glassPreset == GlassPreset.crystal) {
      return GlassPreset.frosted;
    }
    return app.glassPreset;
  }

  /// High-transparency droplet glass for circular back/more/close/search buttons.
  static LiquidGlassStyle droplet(ColorScheme cs, [GlassPreset preset = GlassPreset.crystal]) {
    final dark = cs.brightness == Brightness.dark;
    switch (preset) {
      case GlassPreset.off:
        return LiquidGlassStyle(
          tint: dark ? const Color(0xE01C1D24) : const Color(0xEBFFFFFF),
          contrast: 0,
          blur: 0,
          haze: 0,
          hazeBlur: 0,
          refraction: 0,
          bevel: 0,
          saturation: 1.0,
          brightness: 1.0,
          rim: 0.14,
          rimWidth: 0.8,
          rimAdded: 0,
          dispersion: 0,
          hairline: 0.14,
        );
      case GlassPreset.frosted:
        return LiquidGlassStyle(
          tint: dark ? const Color(0x7820222A) : const Color(0x98F8F9FC),
          contrast: dark ? -0.10 : 0.12,
          blur: 2.8,
          haze: 0.34,
          hazeBlur: 18,
          refraction: 18,
          bevel: 8,
          saturation: 1.55,
          brightness: dark ? 1.06 : 1.01,
          rim: 0.24,
          rimWidth: 1.0,
          rimAdded: 0.20,
          dispersion: 0.08,
          hairline: 0.18,
        );
      case GlassPreset.liquid:
        return LiquidGlassStyle(
          tint: dark ? const Color(0x521E2028) : const Color(0x76F8F9FC),
          contrast: dark ? -0.20 : 0.20,
          blur: 2.0,
          haze: 0.20,
          hazeBlur: 12,
          refraction: 44,
          bevel: 15,
          saturation: 2.05,
          brightness: dark ? 1.12 : 1.02,
          rim: 0.38,
          rimWidth: 1.2,
          rimTail: 0.20,
          rimFocus: 1.0,
          rimAdded: 0.36,
          dispersion: 0.24,
          hairline: 0.22,
          hairlineSide: 0.80,
        );
      case GlassPreset.crystal:
        return dark
            ? const LiquidGlassStyle(
                tint: Color(0x3D22242C),
                contrast: -0.25,
                blur: 1.5,
                haze: 0.12,
                hazeBlur: 10,
                refraction: 64,
                bevel: 19,
                saturation: 2.35,
                brightness: 1.18,
                rim: 0.46,
                rimWidth: 1.35,
                rimTail: 0.22,
                rimFocus: 1.0,
                rimAdded: 0.50,
                dispersion: 0.36,
                hairline: 0.22,
                hairlineSide: 0.82,
              )
            : const LiquidGlassStyle(
                tint: Color(0x5AF8F9FC),
                contrast: 0.26,
                blur: 1.5,
                haze: 0.12,
                hazeBlur: 10,
                refraction: 64,
                bevel: 19,
                saturation: 2.15,
                brightness: 1.03,
                rim: 0.46,
                rimWidth: 1.35,
                rimTail: 0.22,
                rimFocus: 1.0,
                rimAdded: 0.46,
                dispersion: 0.32,
                hairline: 0.28,
                hairlineSide: 0.82,
              );
    }
  }

  /// Floating iOS 26/27 TabBar capsule & MiniPlayer capsule with water-lens edge dispersion.
  static LiquidGlassStyle dock(ColorScheme cs, [GlassPreset preset = GlassPreset.crystal]) {
    final dark = cs.brightness == Brightness.dark;
    switch (preset) {
      case GlassPreset.off:
        return droplet(cs, GlassPreset.off);
      case GlassPreset.frosted:
        return LiquidGlassStyle(
          tint: dark ? const Color(0x881A1C24) : const Color(0xA8F7F8FC),
          contrast: dark ? -0.12 : 0.14,
          blur: 3.2,
          haze: 0.38,
          hazeBlur: 20,
          refraction: 20,
          bevel: 10,
          saturation: 1.65,
          brightness: dark ? 1.05 : 1.01,
          rim: 0.26,
          rimWidth: 1.0,
          rimAdded: 0.22,
          dispersion: 0.10,
          hairline: 0.18,
        );
      case GlassPreset.liquid:
        return LiquidGlassStyle(
          tint: dark ? const Color(0x5C1A1C24) : const Color(0x80F8F9FC),
          contrast: dark ? -0.22 : 0.22,
          blur: 2.2,
          haze: 0.24,
          hazeBlur: 15,
          refraction: 48,
          bevel: 17,
          saturation: 2.15,
          brightness: dark ? 1.12 : 1.02,
          rim: 0.40,
          rimWidth: 1.25,
          rimTail: 0.20,
          rimFocus: 1.0,
          rimAdded: 0.40,
          dispersion: 0.26,
          hairline: 0.24,
          hairlineSide: 0.82,
        );
      case GlassPreset.crystal:
        return dark
            ? const LiquidGlassStyle(
                tint: Color(0x4A181A22),
                contrast: -0.28,
                blur: 1.8,
                haze: 0.20,
                hazeBlur: 14,
                refraction: 70,
                bevel: 22,
                saturation: 2.50,
                brightness: 1.16,
                rim: 0.48,
                rimWidth: 1.35,
                rimTail: 0.22,
                rimFocus: 1.0,
                rimAdded: 0.54,
                dispersion: 0.40,
                hairline: 0.24,
                hairlineSide: 0.84,
              )
            : const LiquidGlassStyle(
                tint: Color(0x6CFAFAFC),
                contrast: 0.30,
                blur: 1.8,
                haze: 0.18,
                hazeBlur: 14,
                refraction: 70,
                bevel: 22,
                saturation: 2.25,
                brightness: 1.02,
                rim: 0.48,
                rimWidth: 1.35,
                rimTail: 0.22,
                rimFocus: 1.0,
                rimAdded: 0.48,
                dispersion: 0.34,
                hairline: 0.30,
                hairlineSide: 0.84,
              );
    }
  }

  static LiquidGlassStyle dropletOf(BuildContext context) =>
      droplet(context.colorScheme, _presetOf(context));

  static LiquidGlassStyle dockOf(BuildContext context) =>
      dock(context.colorScheme, _presetOf(context));

  /// Luminous dark-translucent glass hovering over full-bleed album art or NowPlaying fluid mesh.
  static LiquidGlassStyle onArtwork() {
    return const LiquidGlassStyle(
      tint: Color(0x3014161E),
      contrast: -0.20,
      blur: 1.8,
      haze: 0.12,
      hazeBlur: 10,
      refraction: 58,
      bevel: 18,
      saturation: 2.25,
      brightness: 1.18,
      rim: 0.48,
      rimWidth: 1.35,
      rimTail: 0.24,
      rimFocus: 1.0,
      rimAdded: 0.52,
      dispersion: 0.34,
      hairline: 0.24,
      hairlineSide: 0.82,
    );
  }

  /// Active glowing droplet lens inside segmented controls & docks.
  static LiquidGlassStyle activeLens(ColorScheme cs, Color accent) {
    final dark = cs.brightness == Brightness.dark;
    return LiquidGlassStyle(
      tint: dark ? const Color(0x36FFFFFF) : accent.withValues(alpha: 0.14),
      contrast: dark ? -0.15 : 0.18,
      blur: 1.2,
      refraction: 46,
      bevel: 14,
      saturation: 2.0,
      brightness: dark ? 1.25 : 1.02,
      rim: 0.42,
      rimWidth: 1.2,
      rimAdded: 0.44,
      dispersion: 0.24,
    );
  }
}

/// Spring-press wrapper matching iOS 26 tactile bounce.
class AppleSpringTap extends StatefulWidget {
  const AppleSpringTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.92,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;

  @override
  State<AppleSpringTap> createState() => _AppleSpringTapState();
}

class _AppleSpringTapState extends State<AppleSpringTap> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap != null || widget.onLongPress != null
          ? (_) => setState(() => _down = true)
          : null,
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Floating circular GLSL Liquid Glass button (iOS 26 Back `<`, More `···`, Close `×`, Heart, Search Orb).
class AppleGlassCircleButton extends StatelessWidget {
  const AppleGlassCircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 40,
    this.iconSize = 19,
    this.iconColor,
    this.onArtwork = false,
    this.active = false,
    this.badge,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final Color? iconColor;
  final bool onArtwork;
  final bool active;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final resolvedColor = iconColor ??
        (onArtwork
            ? const Color(0xF5FFFFFF)
            : (active ? ApplePalette.accent(context) : ApplePalette.label(context)));
    final useInlineTier = AppleInlineGlassScope.isInline(context);
    final dark = ApplePalette.isDark(context);

    final body = useInlineTier
        ? Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: onArtwork
                  ? const Color(0x6614161E)
                  : (active
                      ? ApplePalette.accent(context).withValues(alpha: dark ? 0.24 : 0.14)
                      : (dark ? const Color(0x26FFFFFF) : const Color(0x14000000))),
              shape: BoxShape.circle,
              border: Border.all(
                color: onArtwork
                    ? const Color(0x4AFFFFFF)
                    : (dark ? const Color(0x22FFFFFF) : const Color(0x16000000)),
                width: 0.7,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: iconSize, color: resolvedColor),
          )
        : LiquidGlass(
            style: onArtwork ? AppleGlass.onArtwork() : AppleGlass.dropletOf(context),
            borderRadius: BorderRadius.circular(size),
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: Icon(icon, size: iconSize, color: resolvedColor),
              ),
            ),
          );

    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.88,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          body,
          if (badge != null && badge!.isNotEmpty)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: ApplePalette.accent(context),
                  borderRadius: BorderRadius.circular(99),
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

/// Floating pill GLSL Liquid Glass button (Play, Shuffle, Trans/Roma, Chorus Jump, Action).
class AppleGlassPillButton extends StatelessWidget {
  const AppleGlassPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.height = 42,
    this.horizontalPadding = 18,
    this.fontSize = 14.5,
    this.accentFill = false,
    this.onArtwork = false,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final double height;
  final double horizontalPadding;
  final double fontSize;
  final bool accentFill;
  final bool onArtwork;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final fg = accentFill
        ? ApplePalette.accentForeground(accent)
        : onArtwork
            ? (active ? Colors.white : const Color(0xE8FFFFFF))
            : (active ? accent : ApplePalette.label(context));

    final inner = Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      decoration: accentFill
          ? BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(999),
            )
          : (active && onArtwork
              ? BoxDecoration(
                  color: const Color(0x38FFFFFF),
                  borderRadius: BorderRadius.circular(999),
                )
              : null),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Icon(icon, size: fontSize + 2, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.1,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );

    final useInlineTier = AppleInlineGlassScope.isInline(context);
    final dark = ApplePalette.isDark(context);

    return AppleSpringTap(
      onTap: onTap,
      child: accentFill
          ? inner
          : useInlineTier
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: onArtwork
                        ? const Color(0x6214161E)
                        : (active
                            ? accent.withValues(alpha: dark ? 0.24 : 0.14)
                            : (dark ? const Color(0x24FFFFFF) : const Color(0x12000000))),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: onArtwork
                          ? const Color(0x46FFFFFF)
                          : (active
                              ? accent.withValues(alpha: 0.45)
                              : (dark ? const Color(0x20FFFFFF) : const Color(0x15000000))),
                      width: 0.65,
                    ),
                  ),
                  child: inner,
                )
              : LiquidGlass(
                  style: onArtwork ? AppleGlass.onArtwork() : AppleGlass.dropletOf(context),
                  borderRadius: BorderRadius.circular(999),
                  child: inner,
                ),
    );
  }
}

/// iOS 26 / 27 Real Jelly-Droplet Liquid Glass Segmented Control:
/// - On regular surfaces (`onArtwork: false`): uses prism_ui's measured `SegmentedControl`.
/// - On artwork / dark fluid stages (`onArtwork: true`): uses a crystal translucent LiquidGlass
///   capsule with luminous hairline specular border & smooth sliding glass droplet highlight
///   (eliminating the flat opaque dark-gray track!).
class AppleGlassSegmentBar<T> extends StatelessWidget {
  const AppleGlassSegmentBar({
    super.key,
    required this.value,
    required this.segments,
    required this.onChanged,
    this.height = 40,
    this.onArtwork = false,
  });

  final T value;
  final List<(T, String)> segments;
  final ValueChanged<T> onChanged;
  final double height;
  final bool onArtwork;

  @override
  Widget build(BuildContext context) {
    if (!onArtwork) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: SegmentedControl<T>(
          value: value,
          segments: segments,
          onChanged: onChanged,
        ),
      );
    }

    final count = segments.length;
    if (count == 0) return const SizedBox.shrink();
    final activeIndex =
        segments.indexWhere((s) => s.$1 == value).clamp(0, count - 1);
    final alignX = count <= 1 ? 0.0 : (-1.0 + (activeIndex * 2.0 / (count - 1)));
    final accent = ApplePalette.accent(context);
    final useInline = AppleInlineGlassScope.isInline(context);

    final capsule = Container(
      height: height,
      padding: const EdgeInsets.all(3.5),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x38121728),
            Color(0x520B0E18),
          ],
        ),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: const Color(0x46FFFFFF),
          width: 0.85,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 20,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Smooth sliding crystal-droplet active pill
          AnimatedAlign(
            alignment: Alignment(alignX, 0),
            duration: const Duration(milliseconds: 190),
            curve: Curves.easeOutCubic,
            child: FractionallySizedBox(
              widthFactor: 1.0 / count,
              heightFactor: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color.lerp(const Color(0x58FFFFFF), accent, 0.32)!,
                      Color.lerp(const Color(0x30FFFFFF), accent, 0.48)!,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: const Color(0x70FFFFFF),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.34),
                      blurRadius: 12,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final seg in segments)
                Expanded(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(seg.$1),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            seg.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: seg.$1 == value
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              letterSpacing: -0.1,
                              color: seg.$1 == value
                                  ? Colors.white
                                  : const Color(0xC2FFFFFF),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    if (useInline) return capsule;
    return LiquidGlass(
      style: AppleGlass.onArtwork(),
      borderRadius: BorderRadius.circular(999),
      child: capsule,
    );
  }
}

/// Unified Single-Surface iOS 27 Sheet Interior:
/// Because `prism_ui`'s `SnapSheetRoute` ALREADY owns the single outer iOS 27 rounded Surface
/// (matched 1:1 to `ApplePalette.sheetBg` via `main.dart`'s `surfaceContainer`), this widget
/// NEVER paints a second mismatched darker box or clips a second rounded border — completely
/// eliminating the ugly gray bottom block seam on short forms & elastic rubber-band pulls!
class AppleGlassSheetSurface extends StatelessWidget {
  const AppleGlassSheetSurface({
    super.key,
    required this.child,
    this.maxHeightFactor = 0.92,
    this.compact = false,
  });

  final Widget child;
  final double maxHeightFactor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);

    final glowStack = Stack(
      fit: compact ? StackFit.loose : StackFit.expand,
      children: [
        // Subtle top Ambient Horizon Glow tinted by active accent (zero hard box seam!)
        Positioned(
          left: -40,
          right: -40,
          top: -90,
          height: 185,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.35),
                  radius: 1.05,
                  colors: [
                    accent.withValues(alpha: dark ? 0.16 : 0.10),
                    accent.withValues(alpha: dark ? 0.04 : 0.02),
                    const Color(0x00000000),
                  ],
                ),
              ),
            ),
          ),
        ),
        AppleInlineGlassScope(
          inline: true,
          child: child,
        ),
      ],
    );

    if (compact) {
      return glowStack;
    }

    bool insideSideSheet = false;
    context.visitAncestorElements((el) {
      final w = el.widget;
      if (w is SheetProvider) {
        insideSideSheet = w.type == SheetType.sideSheet;
        return false;
      }
      return true;
    });

    if (insideSideSheet) {
      return SizedBox.expand(child: glowStack);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final fallbackH = MediaQuery.sizeOf(context).height * maxHeightFactor;
        final resolvedH = (constraints.hasBoundedHeight &&
                constraints.maxHeight.isFinite &&
                constraints.maxHeight > 120)
            ? constraints.maxHeight
            : fallbackH;
        return SizedBox(
          width: double.infinity,
          height: resolvedH,
          child: glowStack,
        );
      },
    );
  }
}

/// Compact adaptive bottom form sheet helper with customizable snap detents.
Future<T?> showCompactSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  List<double> detents = const [0.92],
}) {
  final app = MeluneAppScope.maybeOf(context);
  return showSheet<T>(
    context: context,
    props: SheetProps(detents: detents),
    builder: (ctx) => app != null
        ? MeluneAppScope(state: app, child: builder(ctx))
        : builder(ctx),
  );
}

/// Unified Apple Music circular Liquid Glass Avatar Orb (displays real user avatar on all pages!).
class MeluneAvatarOrb extends StatelessWidget {
  const MeluneAvatarOrb({
    super.key,
    required this.onTap,
    this.size = 38,
  });

  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final cs = context.colorScheme;
    final avatarUrl = app.account?.avatarUrl ?? '';
    final useInlineTier = AppleInlineGlassScope.isInline(context);
    final dark = ApplePalette.isDark(context);

    final inner = SizedBox(
      width: size,
      height: size,
      child: Padding(
        padding: const EdgeInsets.all(2.5),
        child: ClipOval(
          child: avatarUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: avatarUrl,
                  memCacheWidth: (size * 2.5).round().clamp(64, 180),
                  memCacheHeight: (size * 2.5).round().clamp(64, 180),
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => Center(
                    child: Icon(
                      CupertinoIcons.person_fill,
                      size: size * 0.48,
                      color: ApplePalette.accent(context),
                    ),
                  ),
                )
              : Center(
                  child: Icon(
                    CupertinoIcons.person_fill,
                    size: size * 0.48,
                    color: ApplePalette.accent(context),
                  ),
                ),
        ),
      ),
    );

    return AppleSpringTap(
      onTap: onTap,
      pressedScale: 0.88,
      child: useInlineTier
          ? DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dark ? const Color(0x28FFFFFF) : const Color(0x16000000),
                border: Border.all(
                  color: dark ? const Color(0x30FFFFFF) : const Color(0x1E000000),
                  width: 0.7,
                ),
              ),
              child: inner,
            )
          : LiquidGlass(
              style: AppleGlass.droplet(cs),
              borderRadius: BorderRadius.circular(size),
              child: inner,
            ),
    );
  }
}

/// Crisp Apple Music vector Glyphs for prism_ui's real jelly-droplet FloatingNavigationBar.
abstract final class AppleDockGlyphs {
  static const home = Glyph([
    GlyphPath('M 3.5 11.2 L 12 4.0 L 20.5 11.2'),
    GlyphPath('M 5.8 9.6 L 5.8 19.2 C 5.8 19.9 6.3 20.4 7.0 20.4 L 17.0 20.4 C 17.7 20.4 18.2 19.9 18.2 19.2 L 18.2 9.6'),
    GlyphPath('M 10.0 20.4 L 10.0 15.0 C 10.0 14.3 10.5 13.8 11.2 13.8 L 12.8 13.8 C 13.5 13.8 14.0 14.3 14.0 15.0 L 14.0 20.4', role: GlyphRole.detail),
  ]);

  static const discover = Glyph([
    GlyphBox(4.0, 4.0, 10.8, 10.8, 2.4),
    GlyphBox(13.2, 4.0, 20.0, 10.8, 2.4),
    GlyphBox(4.0, 13.2, 10.8, 20.0, 2.4),
    GlyphBox(13.2, 13.2, 20.0, 20.0, 2.4),
  ]);

  static const library = Glyph([
    GlyphBox(4.4, 7.6, 19.6, 20.0, 3.0),
    GlyphPath('M 7.2 4.8 L 16.8 4.8', role: GlyphRole.line),
    GlyphPath('M 10.4 16.4 L 10.4 11.4 L 15.2 10.4 L 15.2 15.2', role: GlyphRole.detail),
    GlyphCircle(9.3, 16.4, 1.35, role: GlyphRole.detail, solid: true),
    GlyphCircle(14.1, 15.3, 1.35, role: GlyphRole.detail, solid: true),
  ]);
}

enum MeluneFooterIconKind { lyrics, comments, audioFx, outputHub, queue }

/// 1:1 thin-stroke vector recreation of MELUNE v2.9.1's signature 4 NowPlaying footer icons:
/// - Lyrics: sleek quoted-lines glyph (`“≡`)
/// - Comments: crisp outline speech bubble (with floating count pill)
/// - Audio FX: luminous twin-sparkle star (`✦`)
/// - Queue: Apple Music stacked lines with eighth-note (`≡♪`)
class MeluneFooterIcon extends StatelessWidget {
  const MeluneFooterIcon({
    super.key,
    required this.kind,
    this.active = false,
    this.size = 24,
  });

  final MeluneFooterIconKind kind;
  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _MeluneFooterIconPainter(
        kind: kind,
        color: active ? const Color(0xFF0E1016) : const Color(0xCCFFFFFF),
      ),
    );
  }
}

class _MeluneFooterIconPainter extends CustomPainter {
  const _MeluneFooterIconPainter({required this.kind, required this.color});
  final MeluneFooterIconKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (kind) {
      case MeluneFooterIconKind.lyrics:
        // Quoted-lines glyph (“≡) matching v2.9.1 screenshot
        canvas.drawCircle(Offset(5.2 * s, 7.6 * s), 1.45 * s, fill);
        canvas.drawPath(
          Path()
            ..moveTo(6.5 * s, 7.6 * s)
            ..quadraticBezierTo(6.6 * s, 10.6 * s, 4.4 * s, 11.4 * s),
          stroke..strokeWidth = 1.55 * s,
        );
        canvas.drawCircle(Offset(9.4 * s, 7.6 * s), 1.45 * s, fill);
        canvas.drawPath(
          Path()
            ..moveTo(10.7 * s, 7.6 * s)
            ..quadraticBezierTo(10.8 * s, 10.6 * s, 8.6 * s, 11.4 * s),
          stroke..strokeWidth = 1.55 * s,
        );
        stroke.strokeWidth = 2.0 * s;
        canvas.drawLine(Offset(13.2 * s, 8.0 * s), Offset(20.0 * s, 8.0 * s), stroke);
        canvas.drawLine(Offset(13.2 * s, 12.2 * s), Offset(20.0 * s, 12.2 * s), stroke);
        canvas.drawLine(Offset(4.2 * s, 16.4 * s), Offset(20.0 * s, 16.4 * s), stroke);
        canvas.drawLine(Offset(4.2 * s, 20.2 * s), Offset(14.8 * s, 20.2 * s), stroke);
        break;

      case MeluneFooterIconKind.comments:
        // Sleek outline speech bubble
        final bubble = Path()
          ..moveTo(12.0 * s, 4.2 * s)
          ..cubicTo(16.8 * s, 4.2 * s, 20.4 * s, 7.4 * s, 20.4 * s, 11.5 * s)
          ..cubicTo(20.4 * s, 15.6 * s, 16.8 * s, 18.8 * s, 12.0 * s, 18.8 * s)
          ..cubicTo(10.6 * s, 18.8 * s, 9.2 * s, 18.5 * s, 8.0 * s, 18.0 * s)
          ..lineTo(4.2 * s, 19.6 * s)
          ..lineTo(5.3 * s, 16.1 * s)
          ..cubicTo(4.2 * s, 14.8 * s, 3.6 * s, 13.2 * s, 3.6 * s, 11.5 * s)
          ..cubicTo(3.6 * s, 7.4 * s, 7.2 * s, 4.2 * s, 12.0 * s, 4.2 * s)
          ..close();
        canvas.drawPath(bubble, stroke);
        break;

      case MeluneFooterIconKind.audioFx:
        // Twin sparkles star (✦) matching v2.9.1 screenshot
        Path star(double cx, double cy, double r) => Path()
          ..moveTo(cx, cy - r)
          ..quadraticBezierTo(cx, cy, cx + r, cy)
          ..quadraticBezierTo(cx, cy, cx, cy + r)
          ..quadraticBezierTo(cx, cy, cx - r, cy)
          ..quadraticBezierTo(cx, cy, cx, cy - r)
          ..close();
        canvas.drawPath(star(10.2 * s, 11.0 * s, 6.2 * s), stroke);
        canvas.drawPath(star(17.6 * s, 16.8 * s, 3.3 * s), stroke);
        break;

      case MeluneFooterIconKind.outputHub:
        // Apple AirPlay / Multi-Device Audio Output Hub icon (concentric sound waves + cast triangle)
        canvas.drawArc(
          Rect.fromCircle(center: Offset(12.0 * s, 11.2 * s), radius: 7.4 * s),
          math.pi * 0.78,
          math.pi * 1.44,
          false,
          stroke,
        );
        canvas.drawArc(
          Rect.fromCircle(center: Offset(12.0 * s, 11.2 * s), radius: 4.1 * s),
          math.pi * 0.80,
          math.pi * 1.40,
          false,
          stroke,
        );
        canvas.drawCircle(Offset(12.0 * s, 11.2 * s), 1.4 * s, fill);
        final tri = Path()
          ..moveTo(12.0 * s, 14.5 * s)
          ..lineTo(16.2 * s, 20.0 * s)
          ..lineTo(7.8 * s, 20.0 * s)
          ..close();
        canvas.drawPath(tri, fill);
        break;

      case MeluneFooterIconKind.queue:
        // Stacked lines + eighth note (≡♪) matching v2.9.1 screenshot
        canvas.drawLine(Offset(3.8 * s, 6.4 * s), Offset(16.5 * s, 6.4 * s), stroke);
        canvas.drawLine(Offset(3.8 * s, 11.2 * s), Offset(13.2 * s, 11.2 * s), stroke);
        canvas.drawLine(Offset(3.8 * s, 16.0 * s), Offset(11.0 * s, 16.0 * s), stroke);
        // Music note on right
        canvas.drawCircle(Offset(15.2 * s, 17.6 * s), 2.3 * s, stroke);
        canvas.drawPath(
          Path()
            ..moveTo(17.5 * s, 17.4 * s)
            ..lineTo(17.5 * s, 10.2 * s)
            ..lineTo(20.6 * s, 11.2 * s),
          stroke,
        );
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _MeluneFooterIconPainter old) =>
      old.kind != kind || old.color != color;
}

/// Pure Apple Music expanding pill scrubber (ZERO vertical thumb bar!).
/// Idle: sleek 5.5px translucent bar. Dragging: expands smoothly to 10.5px luminous glow pill.
/// Supports embedded chorus climax highlight zone.
class AppleScrubber extends StatefulWidget {
  const AppleScrubber({
    super.key,
    required this.ratio,
    required this.onChanged,
    required this.onChangeEnd,
    this.climaxStartRatio,
    this.climaxEndRatio,
  });

  final double ratio;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final double? climaxStartRatio;
  final double? climaxEndRatio;

  @override
  State<AppleScrubber> createState() => _AppleScrubberState();
}

class _AppleScrubberState extends State<AppleScrubber> {
  bool _dragging = false;
  double _localRatio = 0;

  double _ratioFromDx(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final activeRatio = (_dragging ? _localRatio : widget.ratio).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) {
            final next = _ratioFromDx(d.localPosition.dx, w);
            setState(() {
              _dragging = true;
              _localRatio = next;
            });
            widget.onChanged(next);
          },
          onHorizontalDragUpdate: (d) {
            final next = _ratioFromDx(d.localPosition.dx, w);
            setState(() => _localRatio = next);
            widget.onChanged(next);
          },
          onHorizontalDragEnd: (_) {
            final finalVal = _localRatio;
            setState(() => _dragging = false);
            widget.onChangeEnd(finalVal);
          },
          onTapDown: (d) {
            final next = _ratioFromDx(d.localPosition.dx, w);
            setState(() {
              _dragging = true;
              _localRatio = next;
            });
            widget.onChanged(next);
          },
          onTapUp: (d) {
            final next = _ratioFromDx(d.localPosition.dx, w);
            setState(() => _dragging = false);
            widget.onChangeEnd(next);
          },
          onTapCancel: () => setState(() => _dragging = false),
          child: SizedBox(
            height: 28,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                height: _dragging ? 10.5 : 5.5,
                width: w,
                decoration: BoxDecoration(
                  color: const Color(0x36FFFFFF),
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: _dragging
                      ? const [
                          BoxShadow(
                            color: Color(0x33FFFFFF),
                            blurRadius: 12,
                          ),
                        ]
                      : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Subtle embedded chorus climax zone
                    if (widget.climaxStartRatio != null &&
                        widget.climaxEndRatio != null &&
                        widget.climaxEndRatio! > widget.climaxStartRatio!)
                      Positioned(
                        left: w * widget.climaxStartRatio!.clamp(0.0, 1.0),
                        width: math.max(
                          6,
                          w *
                              (widget.climaxEndRatio!.clamp(0.0, 1.0) -
                                  widget.climaxStartRatio!.clamp(0.0, 1.0)),
                        ),
                        top: 0,
                        bottom: 0,
                        child: const ColoredBox(color: Color(0x45FFFFFF)),
                      ),
                    // Luminous progress fill
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: activeRatio,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: _dragging
                              ? const Color(0xFFFFFFFF)
                              : const Color(0xDCFFFFFF),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Live animated 3-bar audio wave badge (shown over MiniPlayer cover & active track row).
class AppleEqualizerWave extends StatefulWidget {
  const AppleEqualizerWave({
    super.key,
    required this.playing,
    this.color = Colors.white,
    this.size = 14,
  });

  final bool playing;
  final Color color;
  final double size;

  @override
  State<AppleEqualizerWave> createState() => _AppleEqualizerWaveState();
}

class _AppleEqualizerWaveState extends State<AppleEqualizerWave>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(AppleEqualizerWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.playing && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) {
        final t = _ctrl.value * math.pi * 2;
        final h1 = widget.playing ? 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t)) : 0.32;
        final h2 = widget.playing
            ? 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t + 2.1))
            : 0.55;
        final h3 = widget.playing
            ? 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t + 4.2))
            : 0.38;
        final barW = math.max(2.0, widget.size * 0.20);
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(barW, widget.size * h1),
              _bar(barW, widget.size * h2),
              _bar(barW, widget.size * h3),
            ],
          ),
        );
      },
    );
  }

  Widget _bar(double w, double h) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(
      color: widget.color,
      borderRadius: BorderRadius.circular(99),
    ),
  );
}

/// Exact MELUNE v2.9.1 Pure-Vector Crescent-Moon Musical Note Emblem (`PureToneMark.vue`).
/// Moonlit Sapphire radial+linear liquid glass emblem with exact SVG path geometry (108×108).
class MeluneBrandMark extends StatelessWidget {
  const MeluneBrandMark({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.235;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          begin: Alignment(-0.7, -0.9),
          end: Alignment(0.7, 0.9),
          stops: [0.0, 0.5, 1.0],
          colors: [
            Color(0xFF3456BE),
            Color(0xFF1A2D70),
            Color(0xFF0B1336),
          ],
        ),
        border: Border.all(
          color: const Color(0x4CFFFFFF),
          width: 0.6,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x520E1740),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: CustomPaint(
          size: Size.square(size),
          painter: const _MelunePureToneMarkPainter(),
        ),
      ),
    );
  }
}

class _MelunePureToneMarkPainter extends CustomPainter {
  const _MelunePureToneMarkPainter();

  Path _buildNoteMoonPath(double s, double dyOffset) {
    final p = Path();
    // Exact geometry translated from PureToneMark.vue (viewBox 0 0 108 108)
    double x(double v) => v * s;
    double y(double v) => (v + dyOffset) * s;

    p.moveTo(x(53.16), y(54.41));
    p.lineTo(x(53.16), y(30.16));
    p.cubicTo(x(53.16), y(26.58), x(56.11), y(24.05), x(59.70), y(24.79));
    p.cubicTo(x(67.93), y(26.47), x(75.31), y(31.01), x(79.32), y(37.44));
    p.cubicTo(x(81.00), y(40.18), x(80.05), y(43.77), x(77.21), y(45.14));
    p.cubicTo(x(74.78), y(46.30), x(71.93), y(45.46), x(70.35), y(43.35));
    p.cubicTo(x(67.61), y(39.66), x(64.34), y(37.44), x(61.17), y(36.49));
    p.lineTo(x(61.17), y(67.92));
    // Outer crescent moon arc (radius 15.40, largeArc=true, clockwise=true)
    p.arcToPoint(
      Offset(x(30.39), y(67.36)),
      radius: Radius.circular(15.40 * s),
      largeArc: true,
      clockwise: true,
    );
    // Inner crescent cutout arc (radius 11.18, largeArc=true, clockwise=false)
    p.arcToPoint(
      Offset(x(44.55), y(52.57)),
      radius: Radius.circular(11.18 * s),
      largeArc: true,
      clockwise: false,
    );
    // Closing crescent rim arc back to stem (radius 15.40, largeArc=false, clockwise=true)
    p.arcToPoint(
      Offset(x(53.16), y(54.41)),
      radius: Radius.circular(15.40 * s),
      largeArc: false,
      clockwise: true,
    );
    p.close();
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Soft top-left moonlit glow + bottom-right violet aura
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.32, -0.72),
          radius: 0.95,
          colors: [Color(0x5CA6CCFF), Color(0x146A95F7), Color(0x006A95F7)],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0.68, 0.72),
          radius: 0.75,
          colors: [Color(0x407B6BFF), Color(0x007B6BFF)],
        ).createShader(rect),
    );

    final s = size.width / 108.0;
    // Subtle drop shadow glyph (+1.8px Y)
    canvas.drawPath(
      _buildNoteMoonPath(s, 1.8),
      Paint()
        ..color = const Color(0x57040922)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    // Pure luminous white crescent musical note glyph
    canvas.drawPath(
      _buildNoteMoonPath(s, 0.0),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Hairline separator matching iOS 26 inset lists.
class AppleHairline extends StatelessWidget {
  const AppleHairline({super.key, this.indent = 0});
  final double indent;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.only(left: indent),
      height: 0.5,
      color: ApplePalette.hairline(context),
    );
  }
}
