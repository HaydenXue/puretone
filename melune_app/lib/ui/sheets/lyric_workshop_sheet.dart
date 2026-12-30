import 'package:flutter/widgets.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/lyric_poster_sheet.dart';
import 'package:prism_ui/prism_ui.dart';

/// 120Hz Apple Music Lyric Typography, Appearance & Timing Workshop Sheet.
Future<void> showLyricWorkshopSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.80, 0.92]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _LyricWorkshopSheet(),
    ),
  );
}

class _LyricWorkshopSheet extends StatelessWidget {
  const _LyricWorkshopSheet();

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final song = app.currentSong;
    final offsetMs = app.lyricOffsetFor(song);
    final offsetStr = offsetMs == 0
        ? '0.0s'
        : '${offsetMs > 0 ? '+' : ''}${(offsetMs / 1000).toStringAsFixed(1)}s';

    final previewHighlight = switch (app.lyricHighlightColor) {
      'accent' => Color.lerp(ApplePalette.accent(context), const Color(0xFFFFFFFF), 0.35)!,
      'gold' => const Color(0xFFFFDF8E),
      'cyan' => const Color(0xFF9DF2FF),
      _ => const Color(0xFFFFFFFF),
    };
    final previewFont = switch (app.lyricFontFamily) {
      'pingfang' => 'PingFang SC',
      'sourcehan' => 'Noto Serif CJK SC',
      'lxgw' => 'serif',
      _ => null,
    };
    final previewAlign =
        app.lyricAlignment == 'center' ? CrossAxisAlignment.center : CrossAxisAlignment.start;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.88,
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          18,
          10,
          18,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppleSheetGrabber(),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '歌词工坊',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
                const Spacer(),
                if (song != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: AppleGlassPillButton(
                      icon: CupertinoIcons.sparkles,
                      label: '歌词海报',
                      height: 32,
                      horizontalPadding: 12,
                      fontSize: 12,
                      accentFill: true,
                      onTap: () {
                        Navigator.of(context).maybePop();
                        showLyricPosterSheet(context, song);
                      },
                    ),
                  ),
                AppleGlassPillButton(
                  label: '重置样式',
                  height: 32,
                  horizontalPadding: 11,
                  fontSize: 12,
                  onTap: app.resetLyricStyle,
                ),
                const SizedBox(width: 8),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.xmark,
                  size: 32,
                  iconSize: 14,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Live 2-Line Preview Card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    app.fluidColors.first.withValues(alpha: 0.85),
                    const Color(0xFF0E1324),
                  ],
                ),
              ),
              child: Column(
                crossAxisAlignment: previewAlign,
                children: [
                  Text(
                    app.liveLyricLine.isNotEmpty
                        ? app.liveLyricLine
                        : '风吹过静谧的夜，旋律与月光同频',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18 * app.lyricFontScale,
                      fontWeight: FontWeight.w800,
                      fontFamily: previewFont,
                      color: previewHighlight,
                    ),
                  ),
                  if (app.showTranslation) ...[
                    const SizedBox(height: 4),
                    Text(
                      '来源：${app.lyrics.sourceLabel.isNotEmpty ? app.lyrics.sourceLabel : '酷狗逐字 KRC'}',
                      style: TextStyle(
                        fontSize: 12 * app.lyricFontScale,
                        fontFamily: previewFont,
                        color: const Color(0xB8FFFFFF),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Typography & Visual Layout
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '渲染模式',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  AppleGlassSegmentBar<String>(
                    value: app.lyricRenderMode,
                    onChanged: app.setLyricRenderMode,
                    segments: const [
                      ('karaoke', '逐字卡拉OK'),
                      ('line', '逐行高亮'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '字号与行距',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  AppleGlassSegmentBar<double>(
                    value: app.lyricFontScale,
                    onChanged: app.setLyricFontScale,
                    segments: const [
                      (0.88, '精致'),
                      (1.0, '标准'),
                      (1.15, '大号'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<String>(
                    value: app.lyricLineSpacing,
                    onChanged: app.setLyricLineSpacing,
                    segments: const [
                      ('compact', '紧凑行距'),
                      ('normal', '标准行距'),
                      ('relaxed', '舒展行距'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '字体与对齐',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final f in const [
                        ('system', '系统默认'),
                        ('pingfang', '现代无衬线'),
                        ('sourcehan', '优雅宋体'),
                        ('lxgw', '文艺衬线'),
                      ])
                        AppleGlassPillButton(
                          label: f.$2,
                          height: 30,
                          horizontalPadding: 11,
                          fontSize: 12,
                          accentFill: app.lyricFontFamily == f.$1,
                          onTap: () => app.setLyricFontFamily(f.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<String>(
                    value: app.lyricAlignment,
                    onChanged: app.setLyricAlignment,
                    segments: const [
                      ('auto', '自动'),
                      ('left', '左对齐'),
                      ('center', '居中'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '高亮色',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final c in const [
                        ('white', '纯白', Color(0xFFFFFFFF)),
                        ('accent', '主题色', Color(0xFF6B96FF)),
                        ('gold', '流金', Color(0xFFFFDF8E)),
                        ('cyan', '冰青', Color(0xFF9DF2FF)),
                      ]) ...[
                        Expanded(
                          child: AppleSpringTap(
                            onTap: () => app.setLyricHighlightColor(c.$1),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: app.lyricHighlightColor == c.$1
                                    ? ApplePalette.accent(context).withValues(alpha: 0.16)
                                    : ApplePalette.subtleFill(context),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: app.lyricHighlightColor == c.$1
                                      ? ApplePalette.accent(context)
                                      : const Color(0x00000000),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    width: 11,
                                    height: 11,
                                    decoration: BoxDecoration(
                                      color: c.$3,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: const Color(0x40000000),
                                        width: 0.7,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    c.$2,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (c.$1 != 'cyan') const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Switches
            Container(
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                children: [
                  _ToggleRow(
                    title: '显示中文翻译',
                    value: app.showTranslation,
                    onChanged: (_) => app.toggleTranslation(),
                  ),
                  const AppleHairline(indent: 16),
                  _ToggleRow(
                    title: '显示罗马音 / 音译',
                    value: app.showRomanization,
                    onChanged: (_) => app.toggleRomanization(),
                  ),
                  const AppleHairline(indent: 16),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '光学景深虚化（消除马赛克伪影）',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.label(context),
                          ),
                        ),
                        const SizedBox(height: 8),
                        AppleGlassSegmentBar<String>(
                          value: app.lyricBlurStrength,
                          onChanged: app.setLyricBlurStrength,
                          segments: const [
                            ('off', '关闭(锐利)'),
                            ('gentle', '轻柔光学'),
                            ('cinema', '电影景深'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const AppleHairline(indent: 16),
                  _ToggleRow(
                    title: '点词跳转播放进度',
                    value: app.lyricSeekMode,
                    onChanged: app.setLyricSeekMode,
                  ),
                  const AppleHairline(indent: 16),
                  _ToggleRow(
                    title: 'AMLL 歌词深度净化（保留逐字高亮）',
                    value: app.amllLyricPurify,
                    onChanged: app.setAmllLyricPurify,
                  ),
                  const AppleHairline(indent: 16),
                  _ToggleRow(
                    title: '智能隐藏词曲制作声明行',
                    value: app.hideCreditsLines,
                    onChanged: (_) => app.toggleHideCredits(),
                  ),
                  const AppleHairline(indent: 16),
                  _ToggleRow(
                    title: '封面下方双行实时预览',
                    value: app.showCoverLyricsPreview,
                    onChanged: (_) => app.toggleCoverLyricsPreview(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Timing Offset
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '时间轴微调',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        offsetStr,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.accent(context),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppleGlassPillButton(
                          label: '-0.5s',
                          height: 36,
                          fontSize: 13,
                          onTap: () => app.adjustLyricOffset(-500),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        label: '重置',
                        height: 36,
                        horizontalPadding: 16,
                        fontSize: 13,
                        onTap: () => app.adjustLyricOffset(0),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppleGlassPillButton(
                          label: '+0.5s',
                          height: 36,
                          fontSize: 13,
                          onTap: () => app.adjustLyricOffset(500),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: ApplePalette.label(context),
              ),
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
