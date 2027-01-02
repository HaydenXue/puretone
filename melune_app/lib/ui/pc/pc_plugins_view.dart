import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';

/// Pure Native Multi-Column Desktop Grid Plugin Hub (`PcPluginsView`):
/// 2-3 column desktop card grid + registry source switcher + search + offline bundle import.
class PcPluginsView extends StatefulWidget {
  const PcPluginsView({super.key, required this.pc});

  final PcWorkspaceState pc;

  @override
  State<PcPluginsView> createState() => _PcPluginsViewState();
}

class _PcPluginsViewState extends State<PcPluginsView> {
  int _tab = 0; // 0 = 已安装, 1 = 扩展商店
  String _selectedRegistry = 'all';
  String _query = '';
  bool _showRegistryPanel = false;
  bool _addingRegistry = false;

  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final TextEditingController _regUrlCtrl = TextEditingController();
  final FocusNode _regUrlFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final hub = MeluneAppScope.of(context).pluginHub;
      if (hub.installed.isEmpty) setState(() => _tab = 1);
      if (hub.registries.every((r) => r.plugins.isEmpty)) {
        unawaited(hub.refreshStore());
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _regUrlCtrl.dispose();
    _regUrlFocus.dispose();
    super.dispose();
  }

  Future<void> _importLocalFile(MeluneAppState app) async {
    final res = await DesktopWindowBridge.instance.pickFileText(
      extensions: const ['melune', 'json', 'js'],
    );
    if (res.cancelled) return;
    if (res.error.isNotEmpty) {
      app.showToast(res.error);
      return;
    }
    final imported = await app.pluginHub.importOfflineBundleText(
      res.text,
      fallbackName: res.name.isNotEmpty ? res.name : '离线导入插件',
    );
    app.showToast(imported.message);
    if (imported.ok && mounted) setState(() => _tab = 0);
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final hub = app.pluginHub;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final q = _query.trim().toLowerCase();
    final updates = hub.availableUpdatesCount;

    final installedFiltered = hub.installed.where((p) {
      if (q.isEmpty) return true;
      return p.manifest.name.toLowerCase().contains(q) ||
          p.manifest.description.toLowerCase().contains(q) ||
          p.manifest.id.toLowerCase().contains(q);
    }).toList();

    final storeItems = <({MelunePluginManifest manifest, String sourceName})>[];
    final seenStore = <String>{};
    for (final reg in hub.registries) {
      if (_selectedRegistry != 'all' && reg.url != _selectedRegistry) continue;
      for (final m in reg.plugins) {
        if (!seenStore.add(m.id)) continue;
        if (q.isNotEmpty &&
            !m.name.toLowerCase().contains(q) &&
            !m.description.toLowerCase().contains(q) &&
            !m.id.toLowerCase().contains(q)) {
          continue;
        }
        storeItems.add((manifest: m, sourceName: reg.name));
      }
    }

    return ListView(
      key: const ValueKey('pc_plugins_view'),
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 120),
      physics: const BouncingScrollPhysics(),
      children: [
        // Responsive Top Header + Actions (zero horizontal overflow on narrow windows)
        LayoutBuilder(
          builder: (_, box) {
            final narrow = box.maxWidth < 740;
            final titleCol = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '扩展插件中心',
                  style: TextStyle(
                    fontSize: narrow ? 22 : 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'melune-ext/v1 沙盒扩展生态 · 官方与社区插件源管理',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            );
            final actionWrap = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (updates > 0)
                  AppleGlassPillButton(
                    icon: CupertinoIcons.arrow_up_circle_fill,
                    label: '全部更新 ($updates)',
                    accentFill: true,
                    height: 34,
                    horizontalPadding: 13,
                    fontSize: 12,
                    onTap: () async {
                      final n = await hub.updateAllAvailable();
                      app.showToast('已更新 $n 个扩展');
                    },
                  ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.tray_arrow_down,
                  label: '导入扩展包',
                  height: 34,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () => unawaited(_importLocalFile(app)),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.globe,
                  label: '订阅源 (${hub.registries.length})',
                  accentFill: _showRegistryPanel,
                  height: 34,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () =>
                      setState(() => _showRegistryPanel = !_showRegistryPanel),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.refresh,
                  label: hub.loadingStore ? '刷新中…' : '刷新商店',
                  height: 34,
                  horizontalPadding: 12,
                  fontSize: 12,
                  onTap: () => unawaited(hub.refreshStore()),
                ),
              ],
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [titleCol, const SizedBox(height: 12), actionWrap],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: titleCol),
                const SizedBox(width: 14),
                actionWrap,
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // Responsive Toolbar: Segment Tabs + Source Filter + Search Box
        LayoutBuilder(
          builder: (_, box) {
            final narrowBar = box.maxWidth < 720;
            final pills = Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppleGlassPillButton(
                  label: '已安装 (${hub.installed.length})',
                  accentFill: _tab == 0,
                  height: 34,
                  horizontalPadding: 14,
                  fontSize: 12.5,
                  onTap: () => setState(() => _tab = 0),
                ),
                AppleGlassPillButton(
                  label: '扩展商店 (${storeItems.length})',
                  accentFill: _tab == 1,
                  height: 34,
                  horizontalPadding: 14,
                  fontSize: 12.5,
                  onTap: () => setState(() => _tab = 1),
                ),
                if (_tab == 1 && hub.registries.length > 1) ...[
                  Container(
                    width: 1,
                    height: 18,
                    color: ApplePalette.hairline(context),
                  ),
                  AppleGlassPillButton(
                    label: '全部源',
                    accentFill: _selectedRegistry == 'all',
                    height: 30,
                    horizontalPadding: 11,
                    fontSize: 11.5,
                    onTap: () => setState(() => _selectedRegistry = 'all'),
                  ),
                  for (final reg in hub.registries)
                    AppleGlassPillButton(
                      label: reg.name,
                      accentFill: _selectedRegistry == reg.url,
                      height: 30,
                      horizontalPadding: 11,
                      fontSize: 11.5,
                      onTap: () => setState(() => _selectedRegistry = reg.url),
                    ),
                ],
              ],
            );
            final searchBox = Container(
              width: narrowBar ? double.infinity : 224,
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: dark ? const Color(0x16FFFFFF) : const Color(0x0E0B0D14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _searchFocus.hasFocus
                      ? accent.withValues(alpha: 0.6)
                      : ApplePalette.hairline(context),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.search,
                    size: 13.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (_query.isEmpty)
                          IgnorePointer(
                            child: Text(
                              '搜索扩展名称或简介…',
                              style: TextStyle(
                                fontSize: 12,
                                color: ApplePalette.tertiaryLabel(context),
                              ),
                            ),
                          ),
                        EditableText(
                          controller: _searchCtrl,
                          focusNode: _searchFocus,
                          style: TextStyle(
                            fontSize: 12,
                            color: ApplePalette.label(context),
                          ),
                          cursorColor: accent,
                          backgroundCursorColor: const Color(0x00000000),
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
            if (narrowBar) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  pills,
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: searchBox,
                  ),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: pills),
                const SizedBox(width: 12),
                searchBox,
              ],
            );
          },
        ),

        // Inline Registry Manager Drawer
        if (_showRegistryPanel) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: dark ? const Color(0x12FFFFFF) : const Color(0xB8FFFFFF),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ApplePalette.hairline(context), width: 0.75),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '扩展商店源订阅管理',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 11),
                        decoration: BoxDecoration(
                          color: ApplePalette.subtleFill(context),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: ApplePalette.hairline(context)),
                        ),
                        alignment: Alignment.centerLeft,
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            if (_regUrlCtrl.text.isEmpty)
                              IgnorePointer(
                                child: Text(
                                  '输入第三方扩展源 URL 或 GitHub owner/repo（如 xhd796626-cloud/music-ext-lab）',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: ApplePalette.tertiaryLabel(context),
                                  ),
                                ),
                              ),
                            EditableText(
                              controller: _regUrlCtrl,
                              focusNode: _regUrlFocus,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: ApplePalette.label(context),
                              ),
                              cursorColor: accent,
                              backgroundCursorColor: const Color(0x00000000),
                              onChanged: (_) => setState(() {}),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    AppleGlassPillButton(
                      icon: CupertinoIcons.plus,
                      label: _addingRegistry ? '添加中…' : '添加订阅源',
                      accentFill: true,
                      height: 34,
                      horizontalPadding: 14,
                      fontSize: 12,
                      onTap: () async {
                        if (_addingRegistry) return;
                        setState(() => _addingRegistry = true);
                        final res = await hub.addCustomRegistry(
                          _regUrlCtrl.text.trim(),
                        );
                        if (!mounted) return;
                        setState(() => _addingRegistry = false);
                        app.showToast(res.message);
                        if (res.ok) _regUrlCtrl.clear();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final r in hub.registries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          r.isOfficial
                              ? CupertinoIcons.checkmark_seal_fill
                              : CupertinoIcons.cube_box,
                          size: 14,
                          color: r.isOfficial
                              ? accent
                              : ApplePalette.secondaryLabel(context),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          r.name,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.label(context),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            r.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                        ),
                        if (!r.isOfficial)
                          AppleGlassPillButton(
                            label: '移除',
                            height: 26,
                            horizontalPadding: 9,
                            fontSize: 11,
                            onTap: () => unawaited(hub.removeCustomRegistry(r.url)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],

        // Clean Desktop Runtime Note
        if (!hub.isSandboxAvailable) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: dark ? 0.12 : 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.25), width: 0.7),
            ),
            child: Row(
              children: [
                Icon(CupertinoIcons.info_circle_fill, size: 15, color: accent),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '桌面端已原生内置本地音乐、弥音接力 2.0、歌单导入、歌词净化与桌面歌词；扩展中心支持订阅多仓库源、管理安装包与跨端同步配置。',
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),

        // Multi-Column Responsive Desktop Grid
        if (_tab == 0)
          installedFiltered.isEmpty
              ? _EmptyPluginState(
                  message: '尚未安装任何扩展插件，可前往「扩展商店」按需添加。',
                  actionLabel: '浏览扩展商店',
                  onAction: () => setState(() => _tab = 1),
                )
              : GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 440,
                    mainAxisExtent: 152,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: installedFiltered.length,
                  itemBuilder: (ctx, i) {
                    final item = installedFiltered[i];
                    return _DesktopPluginCard(
                      manifest: item.manifest,
                      sourceTag: item.sourceName,
                      installed: true,
                      enabled: item.enabled,
                      busy: hub.busyPluginId == item.manifest.id,
                      onOpenPage: () =>
                          widget.pc.openPluginPage(item.manifest.id),
                      onToggle: () => unawaited(
                        hub.toggleEnabled(item.manifest.id, !item.enabled),
                      ),
                      onUninstall: () => unawaited(
                        hub.uninstall(item.manifest.id),
                      ),
                    );
                  },
                )
        else
          storeItems.isEmpty
              ? _EmptyPluginState(
                  message: hub.loadingStore
                      ? '正在通过国内镜像拉取扩展商店清单…'
                      : '当前筛选条件下暂无可展示扩展，点击刷新试试。',
                  actionLabel: '重新拉取商店',
                  onAction: () => unawaited(hub.refreshStore()),
                )
              : GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 440,
                    mainAxisExtent: 152,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: storeItems.length,
                  itemBuilder: (ctx, i) {
                    final entry = storeItems[i];
                    final existing = hub.installed
                        .where((p) => p.manifest.id == entry.manifest.id)
                        .firstOrNull;
                    final hasUpdate = existing != null &&
                        existing.manifest.version != entry.manifest.version;
                    return _DesktopPluginCard(
                      manifest: entry.manifest,
                      sourceTag: entry.sourceName,
                      installed: existing != null,
                      hasUpdate: hasUpdate,
                      enabled: existing?.enabled ?? false,
                      busy: hub.busyPluginId == entry.manifest.id,
                      onInstall: () async {
                        final res = await hub.installFromManifest(
                          entry.manifest,
                          sourceName: entry.sourceName,
                        );
                        app.showToast(res.message);
                      },
                      onOpenPage: existing != null
                          ? () => widget.pc.openPluginPage(entry.manifest.id)
                          : null,
                    );
                  },
                ),
      ],
    );
  }
}

class _DesktopPluginCard extends StatelessWidget {
  const _DesktopPluginCard({
    required this.manifest,
    required this.sourceTag,
    required this.installed,
    this.hasUpdate = false,
    this.enabled = false,
    this.busy = false,
    this.onInstall,
    this.onOpenPage,
    this.onToggle,
    this.onUninstall,
  });

  final MelunePluginManifest manifest;
  final String sourceTag;
  final bool installed;
  final bool hasUpdate;
  final bool enabled;
  final bool busy;
  final VoidCallback? onInstall;
  final VoidCallback? onOpenPage;
  final VoidCallback? onToggle;
  final VoidCallback? onUninstall;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final visual = resolvePluginVisual(manifest);

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: dark ? const Color(0x10FFFFFF) : const Color(0xB4FFFFFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ApplePalette.hairline(context), width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: visual.gradient,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  visual.icon,
                  size: 18,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            manifest.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'v${manifest.version}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${visual.categoryLabel} · ${manifest.author}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Text(
              manifest.description.isNotEmpty
                  ? manifest.description
                  : manifest.tagline,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ),
          Row(
            children: [
              Flexible(
                child: Text(
                  sourceTag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 3,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (onOpenPage != null) ...[
                          AppleGlassPillButton(
                            key: ValueKey('pc_open_plugin_${manifest.id}'),
                            icon: CupertinoIcons.arrow_up_right_square,
                            label: '打开页面',
                            accentFill: true,
                            height: 28,
                            horizontalPadding: 10,
                            fontSize: 11.5,
                            onTap: onOpenPage!,
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (onToggle != null) ...[
                          AppleGlassPillButton(
                            label: enabled ? '已启用' : '已停用',
                            accentFill: false,
                            height: 28,
                            horizontalPadding: 9,
                            fontSize: 11.5,
                            onTap: onToggle!,
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (onUninstall != null)
                          AppleGlassPillButton(
                            label: '卸载',
                            height: 28,
                            horizontalPadding: 10,
                            fontSize: 11.5,
                            onTap: onUninstall!,
                          ),
                        if (onInstall != null)
                          AppleGlassPillButton(
                            label: busy
                                ? '安装中…'
                                : (hasUpdate
                                    ? '更新'
                                    : (installed ? '已安装' : '安装')),
                            accentFill: !installed || hasUpdate,
                            height: 28,
                            horizontalPadding: 12,
                            fontSize: 11.5,
                            onTap: () {
                              if (!busy && (!installed || hasUpdate)) {
                                onInstall!();
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmptyPluginState extends StatelessWidget {
  const _EmptyPluginState({
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 56),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.cube_box,
              size: 36,
              color: ApplePalette.tertiaryLabel(context),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              style: TextStyle(
                fontSize: 13,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
            const SizedBox(height: 14),
            AppleGlassPillButton(
              label: actionLabel,
              accentFill: true,
              height: 34,
              horizontalPadding: 16,
              fontSize: 12.5,
              onTap: onAction,
            ),
          ],
        ),
      ),
    );
  }
}
