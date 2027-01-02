import 'package:flutter/cupertino.dart';
import 'package:melune_v3/services/lx/lx_source_manager.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:prism_ui/prism_ui.dart';

/// 洛雪（LX）自定义音源管理面板：导入 .js、启用/停用、看初始化状态。
Future<void> showLxSourcesSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.62, 0.9]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _LxSourcesSheet(),
    ),
  );
}

class _LxSourcesSheet extends StatefulWidget {
  const _LxSourcesSheet();

  @override
  State<_LxSourcesSheet> createState() => _LxSourcesSheetState();
}

class _LxSourcesSheetState extends State<_LxSourcesSheet> {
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

  /// 内置演示源：只为证明「脚本能被沙箱执行 + inited 能解析」，不产出真实歌曲。
  static const String _demoSourceJs = r'''
const { EVENT_NAMES, on, send } = globalThis.lx
on(EVENT_NAMES.request, (data) => {
  if (data.action === 'musicUrl') {
    send(EVENT_NAMES.musicUrl, {
      source: data.source,
      action: 'musicUrl',
      data: { url: 'https://example.com/demo.mp3', quality: '320k' }
    })
    return
  }
  if (data.action === 'lyric') {
    send(EVENT_NAMES.lyric, {
      source: data.source,
      action: 'lyric',
      data: { lyric: '[00:00.00]演示音源', tlyric: '' }
    })
  }
})
send(EVENT_NAMES.inited, {
  status: true,
  name: '弥音演示音源',
  sources: {
    kw: { name: '酷狗', type: 'music', actions: ['musicUrl', 'lyric'], qualitys: ['128k', '320k'] }
  }
})
''';

  Future<void> _importDemo() async {
    if (busy) return;
    setState(() => busy = true);
    MeluneNativeSystem.instance.haptic('light');
    final res = await manager.addSource('弥音演示音源.js', _demoSourceJs);
    if (!mounted) return;
    setState(() => busy = false);
    MeluneAppScope.of(context).showToast(res.message);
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
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return AppleGlassSheetSurface(
      maxHeightFactor: 0.9,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 14, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '洛雪音源（.js）',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '洛雪自定义源只管取播放地址/歌词，不提供搜索',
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
            child: ListenableBuilder(
              listenable: manager,
              builder: (context, _) {
                final list = manager.sources;
                if (list.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 26),
                      child: Text(
                        '还没有导入 .js 音源。\n点下面的「导入 .js 音源」，选一个洛雪兼容脚本（例如安妮独家音源）。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                  itemCount: list.length,
                  itemBuilder: (context, i) =>
                      _buildSourceRow(context, list[i]),
                );
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 12 + bottomInset),
            child: Column(
              children: [
                AppleSpringTap(
                  onTap: _import,
                  child: Container(
                    height: 46,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: ApplePalette.accent(context),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      busy ? '处理中…' : '导入 .js 音源',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                AppleSpringTap(
                  onTap: _importDemo,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      busy ? '' : '载入演示音源（只验证链路，不出歌）',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '取址顺位排在其他音源之后',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceRow(BuildContext context, LxSourceEntry e) {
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
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.bolt_fill,
            size: 18,
            color: ok
                ? ApplePalette.accent(context)
                : ApplePalette.tertiaryLabel(context),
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
}

