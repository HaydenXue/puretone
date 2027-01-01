import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/widgets/plugin_panel_renderer.dart';

/// Full-canvas desktop workspace for any installed `melune-ext/v1` plugin (`PcRouteKind.pluginPage`):
/// Renders all 24 declarative UI blocks natively via `PluginPanelRenderer` inside the PC center island.
class PcPluginPageView extends StatefulWidget {
  const PcPluginPageView({
    super.key,
    required this.pc,
    required this.pluginId,
  });

  final PcWorkspaceState pc;
  final String pluginId;

  @override
  State<PcPluginPageView> createState() => _PcPluginPageViewState();
}

class _PcPluginPageViewState extends State<PcPluginPageView> {
  bool _loading = true;
  String _error = '';
  List<dynamic> _blocks = const [];
  String _lastLoadedPluginId = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lastLoadedPluginId != widget.pluginId) {
      _lastLoadedPluginId = widget.pluginId;
      unawaited(_loadPanel());
    }
  }

  @override
  void didUpdateWidget(covariant PcPluginPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginId != widget.pluginId) {
      _lastLoadedPluginId = widget.pluginId;
      unawaited(_loadPanel());
    }
  }

  Future<void> _loadPanel() async {
    if (!mounted) return;
    final app = MeluneAppScope.of(context);
    final hub = app.pluginHub;
    final item = hub.installed
        .where((p) => p.manifest.id == widget.pluginId)
        .firstOrNull;
    if (item == null) {
      setState(() {
        _loading = false;
        _error = '未找到已安装的扩展插件 (${widget.pluginId})';
        _blocks = const [];
      });
      return;
    }
    if (!item.enabled) {
      setState(() {
        _loading = false;
        _error = '';
        _blocks = const [];
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final res = await hub.renderPanel(widget.pluginId);
      if (!mounted || widget.pluginId != _lastLoadedPluginId) return;
      final rawBlocks = res?['blocks'];
      setState(() {
        _blocks = rawBlocks is List ? rawBlocks : const [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted || widget.pluginId != _lastLoadedPluginId) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _handleAction(
    String actionId, [
    Map<String, dynamic>? payload,
  ]) async {
    final app = MeluneAppScope.of(context);
    final hub = app.pluginHub;
    await hub.invokePanelAction(
      widget.pluginId,
      actionId,
      payload ?? const <String, dynamic>{},
    );
    await _loadPanel();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final hub = app.pluginHub;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final item = hub.installed
        .where((p) => p.manifest.id == widget.pluginId)
        .firstOrNull;

    if (item == null) {
      return Center(
        key: const ValueKey('pc_plugin_page_missing'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.cube_box,
              size: 40,
              color: ApplePalette.tertiaryLabel(context),
            ),
            const SizedBox(height: 12),
            Text(
              '该扩展尚未安装或已被卸载',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 14),
            AppleGlassPillButton(
              icon: CupertinoIcons.chevron_back,
              label: '返回扩展插件中心',
              accentFill: true,
              height: 36,
              horizontalPadding: 16,
              fontSize: 12.5,
              onTap: () => widget.pc.goTo(PcRouteKind.plugins),
            ),
          ],
        ),
      );
    }

    final visual = resolvePluginVisual(item.manifest);

    return ListView(
      key: ValueKey('pc_plugin_page_${item.manifest.id}'),
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 124),
      physics: const BouncingScrollPhysics(),
      children: [
        // Top Apple-grade Plugin Header Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: dark ? const Color(0x14FFFFFF) : const Color(0xC0FFFFFF),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: dark ? const Color(0x20FFFFFF) : const Color(0x180B0D14),
              width: 0.85,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: visual.gradient,
                  ),
                  borderRadius: BorderRadius.circular(13),
                  boxShadow: [
                    BoxShadow(
                      color: visual.gradient.first.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: Icon(visual.icon, size: 22, color: const Color(0xFFFFFFFF)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.manifest.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: dark ? 0.22 : 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'v${item.manifest.version}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.manifest.description.isNotEmpty
                          ? item.manifest.description
                          : '${visual.categoryLabel} · ${item.manifest.author}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AppleGlassPillButton(
                icon: CupertinoIcons.refresh,
                label: _loading ? '刷新中…' : '刷新面板',
                height: 34,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () => unawaited(_loadPanel()),
              ),
              const SizedBox(width: 8),
              AppleGlassPillButton(
                label: item.enabled ? '已启用' : '已停用',
                accentFill: item.enabled,
                height: 34,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () async {
                  await hub.toggleEnabled(item.manifest.id, !item.enabled);
                  await _loadPanel();
                },
              ),
              const SizedBox(width: 8),
              AppleGlassPillButton(
                icon: CupertinoIcons.cube_box,
                label: '扩展中心',
                height: 34,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () => widget.pc.goTo(PcRouteKind.plugins),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Body States
        if (!item.enabled)
          _PluginPageStatusBox(
            icon: CupertinoIcons.pause_circle,
            title: '该扩展当前处于停用状态',
            subtitle: '启用后即可在 Windows 原生 QuickJS-ng 沙盒中加载交互界面与后台能力。',
            actionLabel: '立即启用并打开',
            onAction: () async {
              await hub.toggleEnabled(item.manifest.id, true);
              await _loadPanel();
            },
          )
        else if (_loading && _blocks.isEmpty)
          const _PluginPageStatusBox(
            icon: CupertinoIcons.sparkles,
            title: '正在沙盒中初始化扩展页面…',
            subtitle: '首次运行会自动编译扩展脚本并同步账号与播放上下文。',
          )
        else if (_error.isNotEmpty && _blocks.isEmpty)
          _PluginPageStatusBox(
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            title: '扩展页面加载遇到异常',
            subtitle: _error,
            actionLabel: '重试加载',
            onAction: () => unawaited(_loadPanel()),
          )
        else if (_blocks.isEmpty)
          _PluginPageStatusBox(
            icon: CupertinoIcons.checkmark_seal_fill,
            title: '${item.manifest.name} 已在后台就绪运行',
            subtitle: hub.isSandboxAvailable
                ? '该扩展以音频解灰 / 歌词净化 / 后台钩子能力为主，未声明独立页面区块；其能力会在播放、搜索或右键菜单中自动生效。'
                : '当前运行环境不支持本地 JS 沙盒执行。',
            actionLabel: '重新检测面板',
            onAction: () => unawaited(_loadPanel()),
          )
        else
          AnimatedOpacity(
            opacity: _loading ? 0.65 : 1.0,
            duration: PcPrismMotion.micro,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: PluginPanelRenderer(
                pluginId: item.manifest.id,
                blocks: _blocks,
                onAction: _handleAction,
              ),
            ),
          ),
      ],
    );
  }
}

class _PluginPageStatusBox extends StatelessWidget {
  const _PluginPageStatusBox({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
      decoration: BoxDecoration(
        color: dark ? const Color(0x0EFFFFFF) : const Color(0x98FFFFFF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: dark ? const Color(0x18FFFFFF) : const Color(0x140B0D14),
          width: 0.8,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 34, color: ApplePalette.accent(context)),
          const SizedBox(height: 12),
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            AppleGlassPillButton(
              label: actionLabel!,
              accentFill: true,
              height: 34,
              horizontalPadding: 16,
              fontSize: 12.5,
              onTap: onAction!,
            ),
          ],
        ],
      ),
    );
  }
}
