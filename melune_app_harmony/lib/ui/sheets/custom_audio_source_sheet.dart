import 'package:flutter/cupertino.dart';
import 'package:melune_v3/services/lx/lx_source_manager.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:prism_ui/prism_ui.dart';

/// 「自定义音源」面板：洛雪 .js 取址脚本 + 多音源顺位，一处管完。
///
/// 以前这两件事是两棵独立的界面（插件页里两行、设置页里两张卡），而商店里的
/// 音源插件（自定音源 / 全源引擎）本来就把洛雪脚本和顺位当成自己的活 —— 用户看到
/// 的是三套入口。现在只留这一个入口：脚本列表、顺位列表、已装音源插件都在这里，
/// 装没装插件都从这里进。
Future<void> showCustomAudioSourceSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.68, 0.94]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _CustomAudioSourceSheet(),
    ),
  );
}

class _CustomAudioSourceSheet extends StatefulWidget {
  const _CustomAudioSourceSheet();

  @override
  State<_CustomAudioSourceSheet> createState() =>
      _CustomAudioSourceSheetState();
}

class _CustomAudioSourceSheetState extends State<_CustomAudioSourceSheet> {
  final LxSourceManager manager = LxSourceManager.instance;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    manager.load();
  }

  Future<void> _import() async {
    if (busy) return;
    setState(() => busy = true);
    MeluneNativeSystem.instance.haptic('light');
    final res = await manager.importFromPicker();
    if (!mounted) return;
    setState(() => busy = false);
    if (res.message.isNotEmpty && res.message != '已取消') {
      MeluneAppScope.of(context).showToast(res.message);
    }
  }

  Future<void> _reinitAll() async {
    if (busy) return;
    setState(() => busy = true);
    MeluneNativeSystem.instance.haptic('light');
    await manager.initAll();
    if (!mounted) return;
    setState(() => busy = false);
    MeluneAppScope.of(context).showToast(
      '已重新初始化 ${manager.sources.length} 个音源',
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final pluginResolvers = app.pluginHub.activeAudioResolvers;
    final accent = ApplePalette.accent(context);

    final labelMap = <String, String>{
      'kugou': '酷狗官方',
      'local': '本地无损',
      'cloud': '音乐云盘',
      'lx': '洛雪音源（.js）',
      for (final p in pluginResolvers) p.manifest.id: p.manifest.name,
    };
    final orderedIds = <String>[];
    for (final id in app.audioSourcePriority) {
      if (labelMap.containsKey(id) && !orderedIds.contains(id)) {
        orderedIds.add(id);
      }
    }
    for (final id in labelMap.keys) {
      if (!orderedIds.contains(id)) orderedIds.add(id);
    }

    void moveItem(int index, int delta) {
      final target = index + delta;
      if (target < 0 || target >= orderedIds.length) return;
      final next = List<String>.from(orderedIds);
      final moved = next.removeAt(index);
      next.insert(target, moved);
      MeluneNativeSystem.instance.haptic('selection');
      app.setAudioSourcePriority(next);
    }

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.94,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '自定义音源',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '洛雪 .js 取址脚本 + 多音源顺位，插件与内置引擎共用一份顺位',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.arrow_clockwise,
                  size: 36,
                  iconSize: 15,
                  onTap: _reinitAll,
                ),
                const SizedBox(width: 8),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.xmark,
                  size: 36,
                  iconSize: 15,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(14, 0, 14, 26 + bottomInset),
              children: [
                _sectionTitle(context, '洛雪脚本（.js）',
                    '导入洛雪/安妮等兼容脚本，作为取址插件运行'),
                ListenableBuilder(
                  listenable: manager,
                  builder: (context, _) {
                    final list = manager.sources;
                    if (list.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 4,
                        ),
                        child: Text(
                          '还没有导入 .js 音源。点下面「导入 .js 音源」可以一次选多个洛雪兼容脚本。',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.45,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      );
                    }
                    return Column(
                      children: [
                        for (final e in list) _sourceRow(context, e),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                AppleSpringTap(
                  onTap: _import,
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Text(
                      busy ? '处理中…' : '导入 .js 音源（可多选）',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _sectionTitle(
                        context,
                        '多音源顺位',
                        '决定默认解析与自动补位顺序',
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        app.setAudioSourcePriority(
                          const ['kugou', 'local', 'cloud'],
                        );
                        app.showToast('已恢复默认音源顺位');
                      },
                      child: Text(
                        '恢复默认',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
                if (pluginResolvers.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 8),
                    child: Text(
                      '在「扩展商店」装一款音源插件（如自定音源），它也会出现在这个顺位里',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                Container(
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (var i = 0; i < orderedIds.length; i++) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: i == 0
                                      ? accent
                                      : ApplePalette.subtleFill(context),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: i == 0
                                        ? ApplePalette.accentForeground(accent)
                                        : ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  labelMap[orderedIds[i]] ?? orderedIds[i],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                              ),
                              _arrow(
                                context,
                                CupertinoIcons.chevron_up,
                                i > 0,
                                () => moveItem(i, -1),
                              ),
                              const SizedBox(width: 5),
                              _arrow(
                                context,
                                CupertinoIcons.chevron_down,
                                i < orderedIds.length - 1,
                                () => moveItem(i, 1),
                              ),
                            ],
                          ),
                        ),
                        if (i < orderedIds.length - 1)
                          const AppleHairline(indent: 12),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8, left: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 1),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 11.5,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sourceRow(BuildContext context, LxSourceEntry e) {
    final ok = e.status == 'inited';
    final status = e.status == 'error' ? '失败' : (ok ? '就绪' : '未初始化');
    final statusColor = e.status == 'error'
        ? const Color(0xFFFF6B6B)
        : (ok ? const Color(0xFF34C759) : ApplePalette.secondaryLabel(context));
    final detail = ok
        ? [
            if (e.displayName.isNotEmpty) e.displayName,
            if (e.sources.isNotEmpty) e.sources.keys.join('/'),
            if (e.qualitys.isNotEmpty) e.qualitys.join('/'),
          ].join(' · ')
        : (e.error.isEmpty ? e.fileName : e.error);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.bolt_fill,
            size: 18,
            color: ok ? ApplePalette.accent(context) : ApplePalette.tertiaryLabel(context),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        e.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      status,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.3,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          CupertinoSwitch(
            value: e.enabled,
            activeTrackColor: ApplePalette.accent(context),
            onChanged: (v) {
              MeluneNativeSystem.instance.haptic('light');
              manager.setEnabled(e.fileName, v);
            },
          ),
          AppleSpringTap(
            onTap: () async {
              MeluneNativeSystem.instance.haptic('light');
              await manager.removeSource(e.fileName);
            },
            child: Padding(
              padding: const EdgeInsets.only(left: 6, right: 2),
              child: Icon(
                CupertinoIcons.trash,
                size: 17,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _arrow(
    BuildContext context,
    IconData icon,
    bool enabled,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: ApplePalette.subtleFill(context),
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          size: 14,
          color: enabled
              ? ApplePalette.label(context)
              : ApplePalette.tertiaryLabel(context),
        ),
      ),
    );
  }
}
