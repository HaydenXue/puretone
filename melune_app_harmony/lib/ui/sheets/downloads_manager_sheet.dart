import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Built-in Lossless Download Manager Sheet (`Music/MELUNE`, embedded ID3/FLAC tags, covers & lyrics).
Future<void> showDownloadsManagerSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.80, 0.92]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _DownloadsManagerSheet(),
    ),
  );
}

class _DownloadsManagerSheet extends StatelessWidget {
  const _DownloadsManagerSheet();

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);
    final active = app.activeDownloads.values.toList();
    final done = app.completedDownloads;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.88,
      child: ListView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          18,
          10,
          18,
          MediaQuery.paddingOf(context).bottom + 26,
        ),
        children: [
          const AppleSheetGrabber(),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '无损离线下载管理',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    Text(
                      '自动写入 ID3 / FLAC 标签、高清封面与同步歌词 · 存至 Music/MELUNE',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
              AppleGlassPillButton(
                icon: CupertinoIcons.folder_fill,
                label: '打开目录',
                height: 32,
                horizontalPadding: 11,
                fontSize: 11.5,
                onTap: () => MeluneNativeSystem.instance.openFolder(),
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.xmark,
                size: 34,
                iconSize: 14,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (active.isNotEmpty) ...[
            Text(
              '正在下载 (${active.length})',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 8),
            ...active.map((d) {
              final pct = ((d['progress'] as num?)?.toDouble() ?? 0).clamp(0, 100);
              final id = (d['taskId'] ?? '').toString();
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            (d['title'] ?? d['fileName'] ?? '正在下载曲目').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        Text(
                          '${pct.round()}%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassPillButton(
                          label: '取消',
                          height: 26,
                          horizontalPadding: 9,
                          fontSize: 11,
                          onTap: () => MeluneNativeSystem.instance.cancelAudioDownload(id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: SizedBox(
                        height: 5,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: ApplePalette.subtleFill(context)),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: pct / 100.0,
                              child: ColoredBox(color: accent),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 12),
          ],

          Text(
            '已完成记录 (${done.length})',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 8),
          if (done.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                children: [
                  Icon(
                    CupertinoIcons.arrow_down_circle,
                    size: 38,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '暂无下载记录',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '在任意歌曲菜单点「下载无损」即可带封面与歌词直存到 Music/MELUNE',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ),
            )
          else
            ...done.map(
              (item) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      size: 19,
                      color: const Color(0xFF30D158),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (item['title'] ?? item['fileName'] ?? '已下载音轨').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            (item['savedPath'] ?? 'Music/MELUNE').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
