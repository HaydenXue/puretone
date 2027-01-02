import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:melune_v3/services/palette/cover_palette_extractor.dart';

/// Vyrbe 1.7.5 主页取色流水线的 Dart 复刻（纯自研实现，不依赖原 APK 资产）：
///
/// 1. 封面缩到 24×24，过滤 alpha > 128 的像素；
/// 2. 按 `3R + 6G + B` 亮度升序排序，等距取 k 个初始中心（结果确定、无随机抖动）；
/// 3. 做 6 轮 **BT.601 感知加权 k-means**（0.30ΔR² + 0.59ΔG² + 0.11ΔB²），簇按占比降序输出；
/// 4. 同一批像素按 **BT.709** 求平均亮度，归一化到 [0,1]；
/// 5. 用 HSV 从主色里挑 `V×S` 最大的当强调色（`V×0.7`、`S≥0.86`），再按 `±28°/±56°`
///    派生 4 色色板；
/// 6. 暴露 `veilAlpha = clamp((luma - 0.42) × 0.75, 0, 1)`，供主页「模糊封面 + 动态遮罩」用。
class VyrbePaletteResult {
  const VyrbePaletteResult({
    required this.clusters,
    required this.colors,
    required this.accent,
    required this.avgLuma,
  });

  /// 按簇占比降序聚类主色（原汁原味的 k-means 结果）。
  final List<Color> clusters;

  /// 给 UI 渐变/卡片用的 4 色色板（已做明度/饱和度限幅）。
  final List<Color> colors;

  /// HSV 派生强调色（已过 [`CoverPaletteExtractor.clampAccentForUi`]）。
  final Color accent;

  /// BT.709 平均亮度，0 = 全黑封面，1 = 全白封面。
  final double avgLuma;

  /// 主页遮罩不透明度：封面越亮，遮罩越重，保证浅色文字对比度。
  double get veilAlpha => VyrbePaletteExtractor.veilAlphaFor(avgLuma);

  Color get dominant => clusters.isNotEmpty ? clusters.first : colors.first;
}

abstract final class VyrbePaletteExtractor {
  /// 文档里解出的无封面兜底四色。
  static const List<Color> fallbackClusters = [
    Color(0xFF425C86),
    Color(0xFF7A4C98),
    Color(0xFF2E7D6B),
    Color(0xFFB4683A),
  ];

  static final Map<String, VyrbePaletteResult> _cache = {};

  /// 采样边长：文档里主页用 24×24（576 像素），4 色场景用 20×20。这里统一 24，
  /// 像素量足够且缓存键更简单。
  static const int _sampleSize = 24;

  static const double _wR = 0.30;
  static const double _wG = 0.59;
  static const double _wB = 0.11;
  static const int _iterations = 6;

  static VyrbePaletteResult get fallback {
    final accent = CoverPaletteExtractor.clampAccentForUi(
      fallbackClusters.first,
      ui.Brightness.dark,
    );
    return VyrbePaletteResult(
      clusters: fallbackClusters,
      colors: fallbackClusters,
      accent: accent,
      avgLuma: 0.42,
    );
  }

  static double veilAlphaFor(double luma) =>
      ((luma - 0.42) * 0.75).clamp(0.0, 1.0);

  static Future<VyrbePaletteResult> extractFromUrl(
    String url, {
    ui.Brightness brightness = ui.Brightness.dark,
    int k = 4,
  }) async {
    final clean = url.trim();
    if (clean.isEmpty) return fallback;
    final hit = _cache[clean];
    if (hit != null) return hit;

    try {
      final image = await _decode(clean);
      if (image == null) return fallback;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      image.dispose();
      if (byteData == null) return fallback;
      final result = analyzePixels(
        byteData.buffer.asUint8List(),
        brightness: brightness,
        k: k,
      );
      _cache[clean] = result;
      return result;
    } catch (_) {
      return fallback;
    }
  }

  static Future<ui.Image?> _decode(String url) async {
    final ImageProvider provider;
    if (url.startsWith('http://') || url.startsWith('https://')) {
      provider = ResizeImage(
        NetworkImage(url),
        width: _sampleSize,
        height: _sampleSize,
      );
    } else {
      var path = url;
      if (path.startsWith('file://')) path = path.substring(7);
      final file = File(path);
      if (!file.existsSync()) return null;
      provider = ResizeImage(
        FileImage(file),
        width: _sampleSize,
        height: _sampleSize,
      );
    }

    final completer = Completer<ui.Image?>();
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

  /// 纯算法入口（不碰图片解码，方便调试/单测）。
  static VyrbePaletteResult analyzePixels(
    Uint8List rgba, {
    ui.Brightness brightness = ui.Brightness.dark,
    int k = 4,
  }) {
    final points = <int>[];
    var lumaSum = 0.0;
    var pixelCount = 0;
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final a = rgba[i + 3];
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      pixelCount++;
      lumaSum += 0.2126 * r + 0.7152 * g + 0.0722 * b;
      if (a <= 128) continue;
      points.add((0xFF000000) | (r << 16) | (g << 8) | b);
    }
    if (pixelCount == 0) return fallback;
    final avgLuma = (lumaSum / (pixelCount * 255)).clamp(0.0, 1.0);

    final source = points.isNotEmpty ? points : <int>[];
    if (source.isEmpty) {
      return VyrbePaletteResult(
        clusters: fallbackClusters,
        colors: fallbackClusters,
        accent: CoverPaletteExtractor.clampAccentForUi(
          fallbackClusters.first,
          brightness,
        ),
        avgLuma: avgLuma,
      );
    }

    final clusters = _weightedKMeans(source, math.max(2, k));
    final colors = _deriveUiPalette(clusters, brightness);
    final accentRaw = _pickAccent(clusters);
    return VyrbePaletteResult(
      clusters: clusters,
      colors: colors,
      accent: CoverPaletteExtractor.clampAccentForUi(accentRaw, brightness),
      avgLuma: avgLuma,
    );
  }

  /// 感知加权 k-means：亮度排序做确定性初始化，固定 6 轮，按簇占比降序返回。
  static List<Color> _weightedKMeans(List<int> pixels, int k) {
    final sorted = List<int>.from(pixels)
      ..sort((a, b) => _lumaKey(a).compareTo(_lumaKey(b)));
    final n = sorted.length;
    final centers = List<List<double>>.generate(k, (i) {
      final idx = (n - 1) * i ~/ math.max(k - 1, 1);
      return _toRgb(sorted[idx]);
    });
    final assign = List<int>.filled(n, 0);

    for (var round = 0; round < _iterations; round++) {
      for (var p = 0; p < n; p++) {
        final rgb = _toRgb(sorted[p]);
        var best = 0;
        var bestD = double.infinity;
        for (var c = 0; c < k; c++) {
          final d = _wR * math.pow(rgb[0] - centers[c][0], 2) +
              _wG * math.pow(rgb[1] - centers[c][1], 2) +
              _wB * math.pow(rgb[2] - centers[c][2], 2);
          // 距离相等时取编号较大的簇，与文档一致
          if (d <= bestD) {
            bestD = d;
            best = c;
          }
        }
        assign[p] = best;
      }
      for (var c = 0; c < k; c++) {
        var sr = 0.0, sg = 0.0, sb = 0.0;
        var count = 0;
        for (var p = 0; p < n; p++) {
          if (assign[p] != c) continue;
          final rgb = _toRgb(sorted[p]);
          sr += rgb[0];
          sg += rgb[1];
          sb += rgb[2];
          count++;
        }
        if (count > 0) centers[c] = [sr / count, sg / count, sb / count];
      }
    }

    final counts = List<int>.filled(k, 0);
    for (final c in assign) {
      counts[c]++;
    }
    final order = List<int>.generate(k, (i) => i)
      ..sort((a, b) => counts[b].compareTo(counts[a]));
    final out = <Color>[];
    for (final c in order) {
      if (counts[c] == 0) continue;
      out.add(
        Color.fromARGB(
          255,
          centers[c][0].round().clamp(0, 255),
          centers[c][1].round().clamp(0, 255),
          centers[c][2].round().clamp(0, 255),
        ),
      );
    }
    return out.isEmpty ? fallbackClusters : out;
  }

  static int _lumaKey(int argb) {
    final r = (argb >> 16) & 0xFF;
    final g = (argb >> 8) & 0xFF;
    final b = argb & 0xFF;
    return 3 * r + 6 * g + b;
  }

  static List<double> _toRgb(int argb) => <double>[
        ((argb >> 16) & 0xFF).toDouble(),
        ((argb >> 8) & 0xFF).toDouble(),
        (argb & 0xFF).toDouble(),
      ];

  /// HSV 挑 `V × S` 最大者，压到 `V×0.7`、`S≥0.86` 当强调色（文档 §7）。
  static Color _pickAccent(List<Color> clusters) {
    var best = clusters.first;
    var bestScore = -1.0;
    for (final c in clusters) {
      final hsv = HSVColor.fromColor(c);
      final score = hsv.value * hsv.saturation;
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    final hsv = HSVColor.fromColor(best);
    return hsv
        .withValue((hsv.value * 0.7).clamp(0.45, 0.92))
        .withSaturation(math.max(hsv.saturation, 0.86))
        .toColor();
  }

  /// 4 色色板：基色取自聚类主色，按 `+28° / -28° / +56°` 补足并做明度限幅，
  /// 保证深色玻璃 UI 上既能看出封面色相、又不会糊成一团。
  static List<Color> _deriveUiPalette(List<Color> clusters, ui.Brightness b) {
    final dark = b == ui.Brightness.dark;
    final chosen = <HSLColor>[];
    for (final c in clusters) {
      final hsl = HSLColor.fromColor(c);
      final ok = chosen.every((prev) {
        final dh = (prev.hue - hsl.hue).abs();
        final hueDiff = math.min(dh, 360 - dh);
        return hueDiff > 30 || (prev.lightness - hsl.lightness).abs() > 0.22;
      });
      if (!ok) continue;
      chosen.add(
        hsl
            .withSaturation(hsl.saturation.clamp(0.42, 0.92))
            .withLightness(
              hsl.lightness.clamp(dark ? 0.26 : 0.30, dark ? 0.58 : 0.62),
            ),
      );
      if (chosen.length >= 4) break;
    }
    if (chosen.isEmpty) {
      return fallbackClusters;
    }
    final primary = chosen.first;
    const shifts = [28.0, -28.0, 56.0];
    const scales = [1.05, 0.8, 0.95];
    var guard = 0;
    while (chosen.length < 4 && guard < 12) {
      final i = (chosen.length - 1) % shifts.length;
      final candidate = primary
          .withHue((primary.hue + shifts[i] + 360) % 360)
          .withSaturation(
            (primary.saturation * scales[i] * 0.92).clamp(0.38, 0.90),
          )
          .withLightness(
            (primary.lightness + (i == 1 ? -0.06 : 0.05))
                .clamp(dark ? 0.24 : 0.30, dark ? 0.58 : 0.62),
          );
      final ok = chosen.every((prev) {
        final dh = (prev.hue - candidate.hue).abs();
        final hueDiff = math.min(dh, 360 - dh);
        return hueDiff > 24 || (prev.lightness - candidate.lightness).abs() > 0.18;
      });
      guard++;
      if (ok) chosen.add(candidate);
    }
    while (chosen.length < 4) {
      chosen.add(chosen.last);
    }
    return chosen.map((h) => h.toColor()).toList(growable: false);
  }
}
