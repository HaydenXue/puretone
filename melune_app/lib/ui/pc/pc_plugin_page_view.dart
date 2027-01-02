import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/widgets/plugin_panel_renderer.dart';

/// Full-canvas desktop workspace for any installed `melune-ext/v1` plugin (`PcRouteKind.pluginPage`):
/// Mirrors Android's `PluginPanelPage` 1:1 — renders BOTH multi-section `sections: [{title, blocks}]`
/// AND top-level `blocks: [...]` payloads via `PluginPanelRenderer`, and auto-refreshes whenever
/// plugin JS calls `ctx.ui.refreshPanel()` (`hub.panelRefreshTick`).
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
  Map<String, dynamic>? _panel;
  String _lastLoadedPluginId = '';
  int _seenRefreshTick = -1;
  MelunePluginHub? _boundHub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hub = MeluneAppScope.of(context).pluginHub;
    if (!identical(_boundHub, hub)) {
      _boundHub?.removeListener(_onHubChanged);
      _boundHub = hub;
      hub.addListener(_onHubChanged);
    }
    _seenRefreshTick = hub.panelRefreshTick;
    if (_lastLoadedPluginId != widget.pluginId) {
      _lastLoadedPluginId = widget.pluginId;
      _panel = null;
      unawaited(_loadPanel());
    }
  }

  @override
  void didUpdateWidget(covariant PcPluginPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginId != widget.pluginId) {
      _lastLoadedPluginId = widget.pluginId;
      _panel = null;
      unawaited(_loadPanel());
    }
  }

  void _onHubChanged() {
    if (!mounted) return;
    final hub = _boundHub;
    if (hub == null) return;
    if (hub.panelRefreshTick != _seenRefreshTick) {
      _seenRefreshTick = hub.panelRefreshTick;
      unawaited(_loadPanel(silent: true));
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _boundHub?.removeListener(_onHubChanged);
    super.dispose();
  }

  Future<void> _loadPanel({bool silent = false}) async {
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
        _panel = null;
      });
      return;
    }
    if (!item.enabled) {
      setState(() {
        _loading = false;
        _error = '';
        _panel = null;
      });
      return;
    }
    if (!silent) {
      setState(() {
        _loading = true;
        _error = '';
      });
    }
    try {
      final res = await hub.renderPanel(widget.pluginId);
      if (!mounted || widget.pluginId != _lastLoadedPluginId) return;
      setState(() {
        _panel = res;
        _loading = false;
        _error = '';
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
    await _loadPanel(silent: true);
  }

  List<Map<String, dynamic>> _extractBlocks(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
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
    final rawSections = (_panel?['sections'] is List)
        ? (_panel!['sections'] as List)
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList()
        : const <Map<String, dynamic>>[];
    final topBlocks = _extractBlocks(_panel?['blocks']);
    final hasAnyBlocks = rawSections.any(
          (s) => _extractBlocks(s['blocks']).isNotEmpty ||
              (s['title'] ?? '').toString().trim().isNotEmpty,
        ) ||
        topBlocks.isNotEmpty;

    final panelTitle = (_panel?['title'] ?? '').toString().trim().isNotEmpty
        ? _panel!['title'].toString().trim()
        : item.manifest.name;
    final panelSubtitle = (_panel?['subtitle'] ?? '').toString().trim().isNotEmpty
        ? _panel!['subtitle'].toString().trim()
        : (item.manifest.description.isNotEmpty
            ? item.manifest.description
            : '${visual.categoryLabel} · ${item.manifest.author}');

    return ListView(
      key: ValueKey('pc_plugin_page_${item.manifest.id}'),
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 124),
      physics: const BouncingScrollPhysics(),
      children: [
        // Responsive Apple-grade Plugin Header Card (gracefully wraps on narrow PC windows!)
        LayoutBuilder(
          builder: (ctx, box) {
            final narrow = box.maxWidth < 680;
            final actionButtons = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AppleGlassPillButton(
                  icon: CupertinoIcons.refresh,
                  label: _loading ? '刷新中…' : '刷新面板',
                  height: 33,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () => unawaited(_loadPanel()),
                ),
                AppleGlassPillButton(
                  label: item.enabled ? '已启用' : '已停用',
                  accentFill: item.enabled,
                  height: 33,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () async {
                    await hub.toggleEnabled(item.manifest.id, !item.enabled);
                    await _loadPanel();
                  },
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.cube_box,
                  label: '扩展中心',
                  height: 33,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () => widget.pc.goTo(PcRouteKind.plugins),
                ),
              ],
            );

            final identityRow = Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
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
                  child: Icon(
                    visual.icon,
                    size: 22,
                    color: const Color(0xFFFFFFFF),
                  ),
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
                              panelTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: narrow ? 18 : 20,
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
                              color:
                                  accent.withValues(alpha: dark ? 0.22 : 0.14),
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
                        panelSubtitle,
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
              ],
            );

            return Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: dark ? const Color(0x14FFFFFF) : const Color(0xC0FFFFFF),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color:
                      dark ? const Color(0x20FFFFFF) : const Color(0x180B0D14),
                  width: 0.85,
                ),
              ),
              child: narrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        identityRow,
                        const SizedBox(height: 12),
                        actionButtons,
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: identityRow),
                        const SizedBox(width: 14),
                        actionButtons,
                      ],
                    ),
            );
          },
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
        else if (_loading && !hasAnyBlocks)
          const _PluginPageStatusBox(
            icon: CupertinoIcons.sparkles,
            title: '正在沙盒中初始化扩展页面…',
            subtitle: '首次运行会自动编译扩展脚本并同步账号与播放上下文。',
          )
        else if (_error.isNotEmpty && !hasAnyBlocks)
          _PluginPageStatusBox(
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            title: '扩展页面加载遇到异常',
            subtitle: _error,
            actionLabel: '重试加载',
            onAction: () => unawaited(_loadPanel()),
          )
        else if (!hasAnyBlocks)
          _PluginPageStatusBox(
            icon: CupertinoIcons.checkmark_seal_fill,
            title: '${item.manifest.name} 已在后台就绪运行',
            subtitle: item.lastError.isNotEmpty
                ? '沙盒诊断：${item.lastError}'
                : (hub.isSandboxAvailable
                    ? '该扩展以音频解灰 / 歌词净化 / 后台钩子能力为主，未声明独立页面区块；其能力会在播放、搜索或右键菜单中自动生效。'
                    : '当前运行环境不支持本地 JS 沙盒执行。'),
            actionLabel: '重新检测面板',
            onAction: () => unawaited(_loadPanel()),
          )
        else
          AnimatedOpacity(
            opacity: _loading ? 0.72 : 1.0,
            duration: PcPrismMotion.micro,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: Column(
                key: ValueKey('pc_plugin_panel_content_${item.manifest.id}'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (topBlocks.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: PluginPanelRenderer(
                        pluginId: item.manifest.id,
                        blocks: topBlocks,
                        onAction: _handleAction,
                      ),
                    ),
                  for (var sIdx = 0; sIdx < rawSections.length; sIdx++) ...[
                    () {
                      final sec = rawSections[sIdx];
                      final secTitle = (sec['title'] ?? '').toString().trim();
                      final secSub = (sec['subtitle'] ?? '').toString().trim();
                      final secBlocks = _extractBlocks(sec['blocks']);
                      if (secTitle.isEmpty && secBlocks.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: sIdx == rawSections.length - 1 ? 0 : 18,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (secTitle.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        secTitle,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.2,
                                          color: ApplePalette.label(context),
                                        ),
                                      ),
                                    ),
                                    if (secSub.isNotEmpty)
                                      Text(
                                        secSub,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: ApplePalette.secondaryLabel(
                                            context,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (secBlocks.isNotEmpty)
                              PluginPanelRenderer(
                                pluginId: item.manifest.id,
                                blocks: secBlocks,
                                onAction: _handleAction,
                              ),
                          ],
                        ),
                      );
                    }(),
                  ],
                ],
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
