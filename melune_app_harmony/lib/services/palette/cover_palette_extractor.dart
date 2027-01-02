import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Vibrant Apple Music style 4-stop album color extractor with hue separation
/// so fluid backdrops stay rich, luminous, and never wash into flat mud.
abstract final class CoverPaletteExtractor {
  /// Original MELUNE v2.9.1 signature nocturnal sapphire palette (`coverPalette.ts`).
  static const List<Color> defaultPalette = [
    Color(0xFF28469E),
    Color(0xFF1A2D70),
    Color(0xFF0B1336),
    Color(0xFF16255C),
  ];

  static final Map<String, List<Color>> _cache = {};

  static Future<List<Color>> extractFromUrl(String url) async {
    final clean = url.trim();
    if (clean.isEmpty) return defaultPalette;
    final hit = _cache[clean];
    if (hit != null) return hit;

    try {
      final image = await _decodeNetworkImage(clean);
      if (image == null) return defaultPalette;
      final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      if (byteData == null) return defaultPalette;
      final palette = _analyzePixels(byteData.buffer.asUint8List());
      _cache[clean] = palette;
      return palette;
    } catch (_) {
      return defaultPalette;
    }
  }

  static Future<ui.Image?> _decodeNetworkImage(String url) async {
    final completer = Completer<ui.Image?>();
    final provider = ResizeImage(NetworkImage(url), width: 32, height: 32);
    final stream = provider.resolve(const ImageConfiguration());
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(info.image.clone());
      },
      onError: (_, _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    stream.addListener(listener);
    return completer.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () {
        stream.removeListener(listener);
        return null;
      },
    );
  }

  /// Perceptual accent clamping so buttons, active capsules & CTA cards stay crisp
  /// and vivid on BOTH dark & light modes — eliminating muddy olive/mustard-yellow washes!
  static Color clampAccentForUi(Color raw, ui.Brightness brightness) {
    final hsl = HSLColor.fromColor(raw);
    final dark = brightness == ui.Brightness.dark;
    var hue = hsl.hue;
    var sat = hsl.saturation;
    var lit = hsl.lightness;

    // Neutralize muddy yellow-green / dull olive hues (46°..78°) into warm Apple amber or rich sapphire
    if (hue >= 46 && hue <= 78) {
      if (sat < 0.36) {
        return dark ? const Color(0xFF6B96FF) : const Color(0xFF3456BE);
      }
      hue = hue < 62 ? 38.0 : 148.0;
    }

    if (sat < 0.16) {
      // Near-achromatic monochrome cover -> fallback to MELUNE Moonlit Sapphire
      return dark ? const Color(0xFF6B96FF) : const Color(0xFF3456BE);
    }

    sat = sat.clamp(dark ? 0.56 : 0.52, dark ? 0.88 : 0.84);
    lit = lit.clamp(dark ? 0.58 : 0.38, dark ? 0.70 : 0.50);
    return HSLColor.fromAHSL(1.0, hue, sat, lit).toColor();
  }

  static List<Color> _analyzePixels(Uint8List rgba) {
    final buckets = <int, _ColorBucket>{};
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final a = rgba[i + 3];
      if (a < 180) continue;
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      final maxC = math.max(r, math.max(g, b));
      final minC = math.min(r, math.min(g, b));
      final chroma = maxC - minC;
      final luma = (0.299 * r + 0.587 * g + 0.114 * b);
      if (luma < 14 || luma > 246) continue;
      final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
      final weight = 1.0 + (chroma / 255.0) * 5.0;
      final bucket = buckets.putIfAbsent(key, _ColorBucket.new);
      bucket.r += r * weight;
      bucket.g += g * weight;
      bucket.b += b * weight;
      bucket.w += weight;
    }
    if (buckets.isEmpty) return defaultPalette;
    final sorted = buckets.values.toList()..sort((a, b) => b.w.compareTo(a.w));

    final chosen = <HSLColor>[];
    for (final b in sorted) {
      final c = Color.fromARGB(
        255,
        (b.r / b.w).round().clamp(0, 255),
        (b.g / b.w).round().clamp(0, 255),
        (b.b / b.w).round().clamp(0, 255),
      );
      final hsl = HSLColor.fromColor(c);
      final distinct = chosen.every((prev) {
        final dh = (prev.hue - hsl.hue).abs();
        final hueDiff = math.min(dh, 360 - dh);
        return hueDiff > 30 || (prev.lightness - hsl.lightness).abs() > 0.22;
      });
      if (distinct) {
        chosen.add(
          hsl
              .withSaturation(hsl.saturation.clamp(0.42, 0.90))
              .withLightness(hsl.lightness.clamp(0.28, 0.58)),
        );
      }
      if (chosen.length >= 4) break;
    }

    if (chosen.isEmpty) return defaultPalette;
    final primary = chosen.first;
    while (chosen.length < 4) {
      final idx = chosen.length;
      final shift = idx == 1 ? 38.0 : (idx == 2 ? -42.0 : 145.0);
      chosen.add(
        primary
            .withHue((primary.hue + shift + 360) % 360)
            .withSaturation((primary.saturation * (idx == 2 ? 0.85 : 1.05)).clamp(0.38, 0.88))
            .withLightness((primary.lightness + (idx == 1 ? 0.08 : -0.10)).clamp(0.20, 0.58)),
      );
    }
    return chosen.map((h) => h.toColor()).toList(growable: false);
  }
}

class _ColorBucket {
  double r = 0;
  double g = 0;
  double b = 0;
  double w = 0;
}
