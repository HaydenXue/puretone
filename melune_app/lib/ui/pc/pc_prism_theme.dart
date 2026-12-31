import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:prism_ui/prism_ui.dart';

/// 1:1 Flutter native port of original MELUNE v2.9.1 `src/prism/prismTheme.ts`:
/// Zero-backdrop-filter dynamic multi-radial album washes so the PC outer frame,
/// center canvas top 280px, right 320px inspector (full height), and floating dock
/// breathe organically with the active song's cover palette at 0.0ms blur cost.
class PcPrismTokens {
  const PcPrismTokens({
    required this.frameAlphaDark,
    required this.frameAlphaLight,
    required this.sidebarBgDark,
    required this.sidebarBgLight,
    required this.canvasBgDark,
    required this.canvasBgLight,
    required this.inspectorBgDark,
    required this.inspectorBgLight,
    required this.topWashAlphaDark,
    required this.topWashAlphaLight,
    required this.inspectorWashAlphaDark,
    required this.inspectorWashAlphaLight,
    required this.dockGlowAlphaDark,
    required this.dockGlowAlphaLight,
  });

  final double frameAlphaDark;
  final double frameAlphaLight;
  final Color sidebarBgDark;
  final Color sidebarBgLight;
  final Color canvasBgDark;
  final Color canvasBgLight;
  final Color inspectorBgDark;
  final Color inspectorBgLight;
  final double topWashAlphaDark;
  final double topWashAlphaLight;
  final double inspectorWashAlphaDark;
  final double inspectorWashAlphaLight;
  final double dockGlowAlphaDark;
  final double dockGlowAlphaLight;

  static PcPrismTokens resolve(ColorStyle style, {bool reducedTransparency = false}) {
    if (reducedTransparency) {
      return const PcPrismTokens(
        frameAlphaDark: 0.22,
        frameAlphaLight: 0.14,
        sidebarBgDark: Color(0xF511141E),
        sidebarBgLight: Color(0xFAFAFBFD),
        canvasBgDark: Color(0xF70F121A),
        canvasBgLight: Color(0xFCFFFFFF),
        inspectorBgDark: Color(0xF511141E),
        inspectorBgLight: Color(0xFAFAFBFD),
        topWashAlphaDark: 0.22,
        topWashAlphaLight: 0.14,
        inspectorWashAlphaDark: 0.24,
        inspectorWashAlphaLight: 0.14,
        dockGlowAlphaDark: 0.18,
        dockGlowAlphaLight: 0.10,
      );
    }
    switch (style) {
      case ColorStyle.vivid:
        return const PcPrismTokens(
          frameAlphaDark: 0.44,
          frameAlphaLight: 0.28,
          sidebarBgDark: Color(0xAD101320),
          sidebarBgLight: Color(0xC8FAFBFD),
          canvasBgDark: Color(0xB30E121E),
          canvasBgLight: Color(0xD2FFFFFF),
          inspectorBgDark: Color(0xA8101422),
          inspectorBgLight: Color(0xC6FAFBFD),
          topWashAlphaDark: 0.34,
          topWashAlphaLight: 0.22,
          inspectorWashAlphaDark: 0.38,
          inspectorWashAlphaLight: 0.22,
          dockGlowAlphaDark: 0.28,
          dockGlowAlphaLight: 0.16,
        );
      case ColorStyle.soft:
        return const PcPrismTokens(
          frameAlphaDark: 0.24,
          frameAlphaLight: 0.15,
          sidebarBgDark: Color(0xBA11131C),
          sidebarBgLight: Color(0xD4FAFBFD),
          canvasBgDark: Color(0xBD10121B),
          canvasBgLight: Color(0xDCFFFFFF),
          inspectorBgDark: Color(0xB511141E),
          inspectorBgLight: Color(0xD2FAFBFD),
          topWashAlphaDark: 0.18,
          topWashAlphaLight: 0.12,
          inspectorWashAlphaDark: 0.22,
          inspectorWashAlphaLight: 0.13,
          dockGlowAlphaDark: 0.16,
          dockGlowAlphaLight: 0.09,
        );
      case ColorStyle.monochrome:
        return const PcPrismTokens(
          frameAlphaDark: 0.0,
          frameAlphaLight: 0.0,
          sidebarBgDark: Color(0xCC11131A),
          sidebarBgLight: Color(0xE0FAFBFD),
          canvasBgDark: Color(0xD4101218),
          canvasBgLight: Color(0xE8FFFFFF),
          inspectorBgDark: Color(0xCC11131A),
          inspectorBgLight: Color(0xE0FAFBFD),
          topWashAlphaDark: 0.0,
          topWashAlphaLight: 0.0,
          inspectorWashAlphaDark: 0.0,
          inspectorWashAlphaLight: 0.0,
          dockGlowAlphaDark: 0.0,
          dockGlowAlphaLight: 0.0,
        );
      case ColorStyle.tinted:
        return const PcPrismTokens(
          frameAlphaDark: 0.36,
          frameAlphaLight: 0.22,
          sidebarBgDark: Color(0xB310131F),
          sidebarBgLight: Color(0xCCFAFBFD),
          canvasBgDark: Color(0xB80F121C),
          canvasBgLight: Color(0xD6FFFFFF),
          inspectorBgDark: Color(0xAD111522),
          inspectorBgLight: Color(0xCAFAFBFD),
          topWashAlphaDark: 0.28,
          topWashAlphaLight: 0.17,
          inspectorWashAlphaDark: 0.32,
          inspectorWashAlphaLight: 0.18,
          dockGlowAlphaDark: 0.22,
          dockGlowAlphaLight: 0.12,
        );
    }
  }
}

enum PcPrismWashSurface { unifiedWindow, frame, canvas, inspector, dock }

/// Zero-`toImageSync` 120fps Desktop Glass Container (`PcGlassSurface`):
/// - FlClash-style Zero-Lag Optical Glass when `blurSigma == 0` (used on `PcPlayerDock` &
///   scrollable main panels): multi-layer translucent optical gradient + crisp 1px top specular
///   highlight rim + soft depth shadow at **0.0ms** Windows Skia blur cost!
/// - Lightweight clipped `BackdropFilter` ONLY when `blurSigma > 0` on static overlays
///   (popovers, context menus, centered login modal).
class PcGlassSurface extends StatelessWidget {
  const PcGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 20,
    this.blurSigma = 0,
    this.padding,
    this.backgroundColor,
    this.borderColor,
    this.shadows,
    this.showSpecularRim = true,
  });

  final Widget child;
  final double borderRadius;
  final double blurSigma;
  final EdgeInsetsGeometry? padding;
  final Color? backgroundColor;
  final Color? borderColor;
  final List<BoxShadow>? shadows;
  final bool showSpecularRim;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.maybeOf(context);
    final dark = ApplePalette.isDark(context);
    final reduced = app?.glassPreset == GlassPreset.off;
    final effectiveBlur = reduced ? 0.0 : blurSigma;
    final radius = BorderRadius.circular(borderRadius);

    final bg = backgroundColor ??
        (reduced
            ? (dark ? const Color(0xF7141720) : const Color(0xFCFFFFFF))
            : (effectiveBlur > 0.5
                ? (dark ? const Color(0xCC141824) : const Color(0xDCFFFFFF))
                : (dark ? const Color(0xEA141824) : const Color(0xF0FFFFFF))));
    final border = borderColor ??
        (dark
            ? (reduced ? const Color(0x30FFFFFF) : const Color(0x28FFFFFF))
            : (reduced ? const Color(0x240B0D14) : const Color(0x88FFFFFF)));

    final innerChild = padding != null ? Padding(padding: padding!, child: child) : child;

    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: Border.all(color: border, width: 0.9),
        gradient: showSpecularRim && !reduced
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.22, 0.65, 1.0],
                colors: dark
                    ? [
                        Color.alphaBlend(const Color(0x1CFFFFFF), bg),
                        bg,
                        bg,
                        Color.alphaBlend(const Color(0x14000000), bg),
                      ]
                    : [
                        Color.alphaBlend(const Color(0x66FFFFFF), bg),
                        bg,
                        bg,
                        Color.alphaBlend(const Color(0x0A0B0D14), bg),
                      ],
              )
            : null,
      ),
      child: showSpecularRim && !reduced
          ? Stack(
              fit: StackFit.passthrough,
              children: [
                innerChild,
                Positioned(
                  left: borderRadius * 0.45,
                  right: borderRadius * 0.45,
                  top: 0,
                  height: 1.0,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            const Color(0x00FFFFFF),
                            dark
                                ? const Color(0x42FFFFFF)
                                : const Color(0xE6FFFFFF),
                            const Color(0x00FFFFFF),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : innerChild,
    );

    if (effectiveBlur > 0.5) {
      content = ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(
            sigmaX: effectiveBlur,
            sigmaY: effectiveBlur,
            tileMode: TileMode.clamp,
          ),
          child: content,
        ),
      );
    } else {
      content = ClipRRect(borderRadius: radius, child: content);
    }

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: shadows ??
              [
                BoxShadow(
                  color: const Color(0xFF000000)
                      .withValues(alpha: dark ? 0.42 : 0.12),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
        ),
        child: content,
      ),
    );
  }
}

/// Smoothly color-morphing multi-radial album ambient wash matching original MELUNE PC.
class PcPrismWashLayer extends StatelessWidget {
  const PcPrismWashLayer({
    super.key,
    required this.surface,
    required this.colors,
    required this.style,
    required this.enabled,
  });

  final PcPrismWashSurface surface;
  final List<Color> colors;
  final ColorStyle style;
  final bool enabled;

  static (Color, Color, Color) resolvePalette(
    List<Color> fluidColors,
    bool dark,
  ) {
    final fallback0 = dark
        ? const Color(0xFF3A66E0) // Moonlit Sapphire Dark
        : const Color(0xFF527CF0);
    final fallback1 = dark
        ? const Color(0xFF2C48A8)
        : const Color(0xFF7494F4);
    final fallback2 = dark
        ? const Color(0xFF202E76)
        : const Color(0xFF6086E8);

    Color lift(Color raw, Color fb) {
      final hsl = HSLColor.fromColor(raw);
      if (hsl.saturation < 0.06 && hsl.lightness < 0.16) return fb;
      return hsl
          .withSaturation(hsl.saturation.clamp(0.28, dark ? 0.82 : 0.72))
          .withLightness(hsl.lightness.clamp(dark ? 0.34 : 0.48, dark ? 0.62 : 0.68))
          .toColor();
    }

    final c0 = fluidColors.isNotEmpty ? lift(fluidColors[0], fallback0) : fallback0;
    final c1 = fluidColors.length > 1 ? lift(fluidColors[1], fallback1) : fallback1;
    final c2 = fluidColors.length > 2 ? lift(fluidColors[2], fallback2) : fallback2;
    return (c0, c1, c2);
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled || style == ColorStyle.monochrome) {
      return const SizedBox.shrink();
    }
    final dark = ApplePalette.isDark(context);
    final tokens = PcPrismTokens.resolve(style);
    final alpha = switch (surface) {
      PcPrismWashSurface.unifiedWindow =>
        dark ? tokens.topWashAlphaDark * 0.92 : tokens.topWashAlphaLight * 0.95,
      PcPrismWashSurface.frame =>
        dark ? tokens.frameAlphaDark : tokens.frameAlphaLight,
      PcPrismWashSurface.canvas =>
        dark ? tokens.topWashAlphaDark : tokens.topWashAlphaLight,
      PcPrismWashSurface.inspector =>
        dark ? tokens.inspectorWashAlphaDark : tokens.inspectorWashAlphaLight,
      PcPrismWashSurface.dock =>
        dark ? tokens.dockGlowAlphaDark : tokens.dockGlowAlphaLight,
    };
    if (alpha <= 0.004) return const SizedBox.shrink();

    final (c0, c1, c2) = resolvePalette(colors, dark);

    return IgnorePointer(
      child: RepaintBoundary(
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: c0),
          duration: const Duration(milliseconds: 650),
          curve: Curves.easeOutCubic,
          builder: (_, anim0, _) => TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: c1),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (_, anim1, _) => CustomPaint(
              painter: _PrismMultiRadialPainter(
                surface: surface,
                c0: anim0 ?? c0,
                c1: anim1 ?? c1,
                c2: c2,
                alpha: alpha,
              ),
              size: Size.infinite,
            ),
          ),
        ),
      ),
    );
  }
}

class _PrismMultiRadialPainter extends CustomPainter {
  const _PrismMultiRadialPainter({
    required this.surface,
    required this.c0,
    required this.c1,
    required this.c2,
    required this.alpha,
  });

  final PcPrismWashSurface surface;
  final Color c0;
  final Color c1;
  final Color c2;
  final double alpha;

  void _paintOrb(
    Canvas canvas,
    Size size, {
    required Offset centerFrac,
    required double radiusPx,
    required Color color,
    required double opacity,
  }) {
    if (opacity <= 0.002 || radiusPx <= 1) return;
    final center = Offset(size.width * centerFrac.dx, size.height * centerFrac.dy);
    final rect = Rect.fromCircle(center: center, radius: radiusPx);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: opacity.clamp(0.0, 0.9)),
          color.withValues(alpha: (opacity * 0.42).clamp(0.0, 0.9)),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.48, 1.0],
      ).createShader(rect);
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final maxDim = math.max(size.width, size.height);
    switch (surface) {
      case PcPrismWashSurface.unifiedWindow:
        // Apple Music macOS × MELUNE 2.9 continuous full-window ambient flow:
        // fades smoothly from y=0 down to 0% alpha — ZERO fixed-height clip cuts!
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.26, -0.08),
          radiusPx: math.max(size.width * 0.62, size.height * 0.72),
          color: c0,
          opacity: alpha,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.78, -0.02),
          radiusPx: math.max(size.width * 0.50, size.height * 0.62),
          color: c1,
          opacity: alpha * 0.72,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.08, 0.22),
          radiusPx: math.max(size.width * 0.36, size.height * 0.48),
          color: c2,
          opacity: alpha * 0.44,
        );
      case PcPrismWashSurface.frame:
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.18, 0.04),
          radiusPx: maxDim * 0.62,
          color: c0,
          opacity: alpha,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.84, 0.12),
          radiusPx: maxDim * 0.54,
          color: c1,
          opacity: alpha * 0.82,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.46, 0.92),
          radiusPx: maxDim * 0.56,
          color: c2,
          opacity: alpha * 0.72,
        );
      case PcPrismWashSurface.canvas:
        // Exact 1:1 port of buildPrismAmbientWash(..., 'canvas')
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.16, 0.0),
          radiusPx: math.max(size.width * 0.58, 320),
          color: c0,
          opacity: alpha,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.82, 0.08),
          radiusPx: math.max(size.width * 0.48, 280),
          color: c1,
          opacity: alpha * 0.74,
        );
      case PcPrismWashSurface.inspector:
        // Exact 1:1 port of buildPrismAmbientWash(..., 'inspector') — 3 full-height orbs!
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.24, 0.02),
          radiusPx: size.width * 1.15,
          color: c0,
          opacity: alpha,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.88, 0.22),
          radiusPx: size.width * 0.95,
          color: c1,
          opacity: alpha * 0.78,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.50, 0.92),
          radiusPx: size.width * 1.12,
          color: c2,
          opacity: alpha * 0.58,
        );
      case PcPrismWashSurface.dock:
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.28, 0.55),
          radiusPx: size.width * 0.42,
          color: c0,
          opacity: alpha,
        );
        _paintOrb(
          canvas,
          size,
          centerFrac: const Offset(0.74, 0.55),
          radiusPx: size.width * 0.36,
          color: c1,
          opacity: alpha * 0.72,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _PrismMultiRadialPainter oldDelegate) =>
      oldDelegate.surface != surface ||
      oldDelegate.c0 != c0 ||
      oldDelegate.c1 != c1 ||
      oldDelegate.c2 != c2 ||
      (oldDelegate.alpha - alpha).abs() > 0.001;
}
