import 'package:flutter/cupertino.dart';
import 'package:melune_v3/services/lx/lx_source_manager.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/sheets/custom_audio_source_sheet.dart';

/// 「自定义音源」入口：整块能力只保留这一行，点进去是洛雪脚本 + 多音源顺位同一个面板。
///
/// 以前洛雪脚本、顺位各占一行（设置页还有两张卡），而商店里的音源插件
/// （自定音源 / 全源引擎）本来就把这两件事当自己的活，结果是三套入口管一件事。
/// 现在收敛成插件页里的一个条目，插件与内置引擎共用同一份顺位。
class CustomAudioSourceSection extends StatelessWidget {
  const CustomAudioSourceSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);
    final pluginCount = app.pluginHub.activeAudioResolvers.length;

    final labelMap = <String, String>{
      'kugou': '酷狗官方',
      'local': '本地无损',
      'cloud': '音乐云盘',
      'lx': '洛雪音源',
      for (final p in app.pluginHub.activeAudioResolvers) p.manifest.id: p.manifest.name,
    };
    var firstLabel = '酷狗官方';
    for (final id in app.audioSourcePriority) {
      if (labelMap.containsKey(id)) {
        firstLabel = labelMap[id]!;
        break;
      }
    }

    return Container(
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(18),
      ),
      clipBehavior: Clip.antiAlias,
      child: AppleSpringTap(
        pressedScale: 0.985,
        onTap: () {
          MeluneNativeSystem.instance.haptic('light');
          showCustomAudioSourceSheet(context);
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF6366F1), Color(0xFF4338CA)],
                  ),
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  CupertinoIcons.bolt_fill,
                  size: 16,
                  color: Color(0xFFFFFFFF),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '自定义音源',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    Text(
                      pluginCount == 0
                          ? '洛雪 .js 脚本 · 多音源顺位'
                          : '洛雪 .js 脚本 · 多音源顺位 · $pluginCount 个音源插件',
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
              ListenableBuilder(
                listenable: LxSourceManager.instance,
                builder: (context, _) {
                  final n = LxSourceManager.instance.sources
                      .where((e) => e.enabled)
                      .length;
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      n > 0 ? '$firstLabel · $n 脚本' : '$firstLabel · 未导入',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: 4),
              Icon(
                CupertinoIcons.chevron_forward,
                size: 15,
                color: ApplePalette.tertiaryLabel(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
