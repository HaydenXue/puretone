import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/palette/vyrbe_palette.dart';
import 'package:melune_v3/ui/widgets/melune_network_image.dart';

/// Vyrbe 式主页背景：**模糊封面（backdrop）+ 随平均亮度变化的遮罩（veil）**。
///
/// - backdrop 提供封面的色相与纹理；
/// - veil 由封面的 BT.709 平均亮度决定：封面越亮，遮罩越重，
///   保证浅色文字/图标永远有对比度；封面越暗，遮罩越透，保留氛围；
/// - 底部再叠一层渐隐到画布色，让长列表滚到底时不会突然变花。
class VyrbeHomeBackdrop extends StatelessWidget {
  const VyrbeHomeBackdrop({
    super.key,
    required this.coverUrl,
    required this.avgLuma,
    required this.tint,
    required this.canvasColor,
    required this.dark,
  });

  final String coverUrl;
  final double avgLuma;
  final Color tint;
  final Color canvasColor;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final veil = VyrbePaletteExtractor.veilAlphaFor(avgLuma);
    final veilColor = dark
        ? const Color(0xFF000000).withValues(alpha: 0.16 + veil * 0.62)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.46 + (1.0 - avgLuma) * 0.26);

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // backdrop：低分辨率封面直接上模糊，开销可控
          Opacity(
            opacity: dark ? 0.62 : 0.52,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: 46,
                sigmaY: 46,
                tileMode: TileMode.decal,
              ),
              child: MeluneNetworkImage(
                imageUrl: coverUrl,
                fit: BoxFit.cover,
                memCacheWidth: 360,
                memCacheHeight: 360,
              ),
            ),
          ),
          // 主色轻轻染一层，让背板往当前强调色偏
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  tint.withValues(alpha: dark ? 0.26 : 0.16),
                  tint.withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.55],
              ),
            ),
          ),
          ColoredBox(color: veilColor),
          // 底部往画布色渐隐
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  canvasColor.withValues(alpha: 0.0),
                  canvasColor.withValues(alpha: 0.85),
                  canvasColor,
                ],
                stops: const [0.42, 0.82, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
