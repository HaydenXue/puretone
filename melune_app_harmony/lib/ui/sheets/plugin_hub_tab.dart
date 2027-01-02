import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/custom_audio_source_section.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

const Map<String, ({String label, String desc})> _kPluginPermissionMeta = {
  'storage': (label: '隔离本地存储', desc: '仅可读写该扩展专属沙盒配置，无法读取账号凭证'),
  'network': (label: 'HTTPS 网络请求', desc: '允许通过应用网络层访问外部公开接口'),
  'kugou.api': (label: '曲库接口调用', desc: '允许调用白名单曲库与活动查询接口'),
  'kugou.auth': (label: '账号摘要与代签', desc: '读取当前账号昵称/状态并由宿主安全代理调用（不暴露明文 Token）'),
  'kugou.playlist': (label: '云端歌单读写', desc: '允许查询歌单、新建歌单及批量写入曲目（由宿主统一代理同步）'),
  'local.playlist': (label: '本地混合歌单读写', desc: '允许读取、新建并向弥音本地全源歌单写入外部插件曲目'),
  'audio.resolver': (label: '音频源解析扩展', desc: '提供备用候选音源检索与单曲锁定能力'),
  'audio.dsp': (label: '实时音频处理（伴唱）', desc: '允许调节宿主播放器 DSP 分频伴唱/人声抑制参数，停用即恢复原声'),
  'lyric.filter': (label: '歌词净化过滤', desc: '在展示前对歌词文本执行过滤或排版增强'),
  'lyric.style': (label: '歌词视觉预设扩展', desc: '向宿主播放器注册声明式歌词排版样式与视觉参数'),
  'landscape.stage': (label: '横屏舞台扩展', desc: '向横屏播放器注册声明式 120Hz 画布舞台模式'),
  'ui.panel': (label: '扩展控制面板', desc: '在扩展中心展示声明式控制卡片（禁止原始 HTML 注入）'),
  'lifecycle.launch': (label: '启动与登录事件', desc: '允许按扩展内用户开关响应应用启动或登录完成事件'),
  'player.control': (label: '播放控制与队列', desc: '允许读取播放状态、定时暂停或直接播放扩展导入的曲目队列'),
  'media.local': (label: '本机音频只读扫描', desc: '仅通过系统 MediaStore 只读扫描本机音频并本地播放，绝不修改文件'),
  'media.download': (label: '本地音乐保存与下载', desc: '仅将用户主动点选下载的音频与歌词保存至 Music/MELUNE 目录'),
  'device.connect': (label: '多端局域网接力与云同步', desc: '允许开启局域网发现、手机遥控与 WebDAV 同步，停用即休眠'),
  'listen.together': (label: '一起听 · 众乐房同步', desc: '允许加入/创建众乐房、实时同步播控、点歌与聊天，卸载即恢复单机'),
};

typedef PluginVisual = ({IconData icon, List<Color> gradient, String categoryLabel});

PluginVisual resolvePluginVisual(MelunePluginManifest m) {
  final iconKey = m.icon.toLowerCase();
  final bucket = m.normalizedCategory;
  if (iconKey == 'layout-grid' || iconKey == 'mosaic') {
    return (
      icon: CupertinoIcons.square_grid_2x2_fill,
      gradient: const [Color(0xFF6366F1), Color(0xFFEC4899)],
      categoryLabel: '视觉舞台',
    );
  }
  if (iconKey == 'calendar-check') {
    return (
      icon: CupertinoIcons.calendar_today,
      gradient: const [Color(0xFF3456BE), Color(0xFF5D82FF)],
      categoryLabel: '账号工具',
    );
  }
  if (iconKey == 'users-group') {
    return (
      icon: CupertinoIcons.person_2_fill,
      gradient: const [Color(0xFFFF6B4A), Color(0xFFFF375F)],
      categoryLabel: '账号工具',
    );
  }
  if (iconKey == 'microphone' || iconKey == 'karaoke') {
    return (
      icon: CupertinoIcons.mic_fill,
      gradient: const [Color(0xFFF43F5E), Color(0xFFFB7185)],
      categoryLabel: '音频伴唱',
    );
  }
  if (iconKey == 'download') {
    return (
      icon: CupertinoIcons.arrow_down_circle_fill,
      gradient: const [Color(0xFF0EA5E9), Color(0xFF6366F1)],
      categoryLabel: '实用工具',
    );
  }
  if (iconKey == 'devices' || iconKey == 'connect') {
    return (
      icon: CupertinoIcons.device_phone_portrait,
      gradient: const [Color(0xFF007AFF), Color(0xFF5856D6)],
      categoryLabel: '多端互联',
    );
  }
  if (iconKey == 'headphones' || iconKey == 'listen-together') {
    return (
      icon: CupertinoIcons.headphones,
      gradient: const [Color(0xFFA855F7), Color(0xFFEC4899)],
      categoryLabel: '众乐同听',
    );
  }
  if (iconKey == 'radio') {
    return (
      icon: CupertinoIcons.antenna_radiowaves_left_right,
      gradient: const [Color(0xFF0EA5E9), Color(0xFF6366F1)],
      categoryLabel: '开源电台',
    );
  }
  if (iconKey == 'server' || iconKey == 'nas') {
    return (
      icon: CupertinoIcons.tray_full_fill,
      gradient: const [Color(0xFF2563EB), Color(0xFF06B6D4)],
      categoryLabel: '私有曲库',
    );
  }
  if (iconKey == 'netease' || iconKey == 'cloud') {
    return (
      icon: CupertinoIcons.music_note_2,
      gradient: const [Color(0xFFE60026), Color(0xFFFF4B6E)],
      categoryLabel: '网易云源',
    );
  }
  if (iconKey == 'qqmusic' || iconKey == 'qq') {
    return (
      icon: CupertinoIcons.music_note,
      gradient: const [Color(0xFF12B76A), Color(0xFF2DD4BF)],
      categoryLabel: 'QQ 音乐源',
    );
  }
  switch (bucket) {
    case 'source':
      return (
        icon: CupertinoIcons.waveform_circle_fill,
        gradient: const [Color(0xFF0EA5E9), Color(0xFF3456BE)],
        categoryLabel: '音源引擎',
      );
    case 'visual':
      return (
        icon: CupertinoIcons.sparkles,
        gradient: const [Color(0xFF8B5CF6), Color(0xFFEC4899)],
        categoryLabel: '歌词与视觉',
      );
    case 'account':
      return (
        icon: CupertinoIcons.person_crop_circle_fill,
        gradient: const [Color(0xFF3456BE), Color(0xFF6366F1)],
        categoryLabel: '账号与服务',
      );
    default:
      return (
        icon: CupertinoIcons.cube_box_fill,
        gradient: const [Color(0xFF10B981), Color(0xFF0D9488)],
        categoryLabel: '听歌工具',
      );
  }
}

_PluginVisual _resolvePluginVisual(MelunePluginManifest m) => resolvePluginVisual(m);
typedef _PluginVisual = PluginVisual;

typedef _CategoryDef = ({String key, String title, Color dotColor});

const List<_CategoryDef> _kStoreCategoryDefs = [
  (key: 'source', title: '音源引擎', dotColor: Color(0xFF0EA5E9)),
  (key: 'visual', title: '歌词与视觉', dotColor: Color(0xFFA855F7)),
  (key: 'utility', title: '听歌工具', dotColor: Color(0xFF10B981)),
  (key: 'account', title: '账号与服务', dotColor: Color(0xFFF97316)),
];

/// Tab 1 of Personal Center: Authentic MELUNE v2.9.1 `melune-ext/v1` Plugin Hub!
/// - 2-Tab Top Bar (已安装 / 扩展商店) + Refresh + Gear Settings Sheet
/// - Installed Tab: Batch Manage Mode (全选/启用/禁用/导出/二次确认卸载), 4 Category Groups, Detail/Manage Sheet
/// - Store Tab: App Store Spotlight Horizontal Carousel + 4 Colored Category Groups + Pre-Install Security Review Modal
class PluginHubTab extends StatefulWidget {
  const PluginHubTab({super.key});

  @override
  State<PluginHubTab> createState() => _PluginHubTabState();
}

class _PluginHubTabState extends State<PluginHubTab> {
  int _subTab = 0; // 0 = 已安装, 1 = 扩展商店
  String _activeRegistryUrl = 'all';
  String _storeCategory = 'all';
  bool _batchMode = false;
  final Set<String> _selectedIds = {};
  bool _confirmBatchUninstall = false;
  bool _batchBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final hub = MeluneAppScope.of(context).pluginHub;
      if (hub.installed.isEmpty) {
        setState(() => _subTab = 1);
      }
      if (hub.registries.every((r) => r.plugins.isEmpty)) {
        hub.refreshStore();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final hub = app.pluginHub;
    final updatesCount = hub.availableUpdatesCount;

    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            6,
            16,
            MediaQuery.paddingOf(context).bottom + (_batchMode ? 124 : 36),
          ),
          physics: const BouncingScrollPhysics(),
          children: [
            // Top Bar: 2-Tab Segment + Compact Refresh & Gear Circle Buttons
            Row(
              children: [
                Expanded(
                  child: AppleGlassSegmentBar<int>(
                    value: _subTab,
                    onChanged: (v) {
                      MeluneNativeSystem.instance.haptic('selection');
                      setState(() {
                        _subTab = v;
                        _batchMode = false;
                        _selectedIds.clear();
                        _confirmBatchUninstall = false;
                      });
                      if (v == 1) hub.refreshStore();
                    },
                    segments: [
                      (0, hub.installed.isEmpty ? '已安装' : '已安装 ${hub.installed.length}'),
                      (1, '扩展商店'),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.refresh,
                  size: 38,
                  iconSize: 17,
                  badge: updatesCount > 0 ? '$updatesCount' : null,
                  onTap: () async {
                    MeluneNativeSystem.instance.haptic('light');
                    await hub.refreshStore();
                    final n = hub.availableUpdatesCount;
                    app.showToast(n > 0 ? '发现 $n 款插件可独立热更新' : '扩展源已同步，全部均为最新');
                  },
                ),
                const SizedBox(width: 8),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.gear_alt_fill,
                  size: 38,
                  iconSize: 17,
                  onTap: () {
                    MeluneNativeSystem.instance.haptic('selection');
                    _showGearSettingsSheet(context, app);
                  },
                ),
              ],
            ),

            // Desktop JS Sandbox Availability Notice (prevents blank-panel confusion on Windows/macOS)
            if (!hub.isSandboxAvailable) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                decoration: BoxDecoration(
                  color: ApplePalette.accent(context).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: ApplePalette.accent(context).withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      CupertinoIcons.info_circle_fill,
                      size: 16,
                      color: ApplePalette.accent(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '桌面端原生 JS 插件沙盒正在适配（即将上线）。当前可管理与同步扩展源；完整运行扩展面板与歌词/音源脚本请使用 Android / 平板端。',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Safe Mode Banner
            if (hub.safeMode) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0x22FF9F0A),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.shield_lefthalf_fill,
                      size: 16,
                      color: Color(0xFFFF9F0A),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '安全模式已开启：全部插件沙盒已暂停运行',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFFF9F0A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPillButton(
                      label: '退出安全模式',
                      height: 28,
                      horizontalPadding: 10,
                      fontSize: 11,
                      accentFill: true,
                      onTap: () => hub.setSafeMode(false),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),
            // 自定义音源（洛雪 .js 取址脚本 + 多音源顺位）作为插件能力呈现
            const CustomAudioSourceSection(),
            const SizedBox(height: 14),
            if (_subTab == 0)
              _buildInstalledTab(context, app, hub)
            else
              _buildStoreTab(context, app, hub),
          ],
        ),

        // Floating Batch Manage Bar at Bottom
        if (_subTab == 0 && _batchMode && hub.installed.isNotEmpty)
          Positioned(
            left: 14,
            right: 14,
            bottom: MediaQuery.paddingOf(context).bottom + 12,
            child: _buildBatchBar(context, app, hub),
          ),
      ],
    );
  }

  // ==================== INSTALLED TAB ====================
  Widget _buildInstalledTab(BuildContext context, MeluneAppState app, MelunePluginHub hub) {
    final updatesCount = hub.availableUpdatesCount;
    final enabledCount = hub.installed.where((p) => p.enabled && !hub.safeMode).length;

    if (hub.installed.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
        decoration: BoxDecoration(
          color: ApplePalette.groupedCard(context),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: ApplePalette.cardBorder(context)),
        ),
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: ApplePalette.subtleFill(context),
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              child: Icon(
                CupertinoIcons.cube_box,
                size: 26,
                color: ApplePalette.accent(context),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '尚未安装扩展插件',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '完整兼容 melune-ext/v1 沙盒协议，按需安装音源解灰、歌词舞台、听歌工具，未安装零干扰',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
            const SizedBox(height: 16),
            AppleGlassPillButton(
              icon: CupertinoIcons.sparkles,
              label: '前往扩展商店',
              accentFill: true,
              height: 40,
              onTap: () {
                setState(() => _subTab = 1);
                hub.refreshStore();
              },
            ),
          ],
        ),
      );
    }

    // Group installed plugins into 4 category buckets
    final groups = <({ _CategoryDef def, List<InstalledMelunePlugin> items })>[];
    for (final def in _kStoreCategoryDefs) {
      final hits = hub.installed.where((p) => p.manifest.normalizedCategory == def.key).toList();
      if (hits.isNotEmpty) groups.add((def: def, items: hits));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (updatesCount > 0) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '发现 $updatesCount 款插件可独立热更新',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '无需更新弥音软件，插件数据无损保留',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AppleGlassPillButton(
                  label: '全部更新',
                  accentFill: true,
                  height: 33,
                  horizontalPadding: 13,
                  fontSize: 12,
                  onTap: () async {
                    final n = await hub.updateAllAvailable();
                    app.showToast('已完成 $n 款扩展热更新');
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Summary + Batch Manage Toggle
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Text(
                '已安装 ${hub.installed.length} 款 · 运行中 $enabledCount 款',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const Spacer(),
              AppleGlassPillButton(
                label: _batchMode ? '完成' : '管理',
                accentFill: _batchMode,
                height: 30,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () {
                  MeluneNativeSystem.instance.haptic('selection');
                  setState(() {
                    _batchMode = !_batchMode;
                    _selectedIds.clear();
                    _confirmBatchUninstall = false;
                  });
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        for (final g in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: g.def.dotColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text(
                  g.def.title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const Spacer(),
                Text(
                  '${g.items.length}',
                  style: TextStyle(
                    fontSize: 11,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < g.items.length; i++) ...[
                  _buildInstalledRow(context, app, hub, g.items[i]),
                  if (i < g.items.length - 1) const AppleHairline(indent: 68),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildInstalledRow(
    BuildContext context,
    MeluneAppState app,
    MelunePluginHub hub,
    InstalledMelunePlugin p,
  ) {
    final visual = _resolvePluginVisual(p.manifest);
    final selected = _selectedIds.contains(p.manifest.id);
    final update = hub.availableUpdateFor(p.manifest.id);
    final accent = ApplePalette.accent(context);

    final statusText = p.lastError.isNotEmpty
        ? p.lastError
        : hub.safeMode
            ? '安全模式已暂停'
            : !p.enabled
                ? '已停用'
                : MelunePluginHub.isAudioFxEmbeddedPlugin(p.manifest)
                    ? '已内嵌至「音效与音质 → 均衡器」'
                    : p.badgeText.isNotEmpty
                        ? p.badgeText
                        : (p.hasPanel ? '轻点打开扩展面板' : '后台已就绪运行');

    return AppleSpringTap(
      pressedScale: 0.985,
      onTap: () {
        if (_batchMode) {
          MeluneNativeSystem.instance.haptic('selection');
          setState(() {
            _confirmBatchUninstall = false;
            if (selected) {
              _selectedIds.remove(p.manifest.id);
            } else {
              _selectedIds.add(p.manifest.id);
            }
          });
          return;
        }
        MeluneNativeSystem.instance.haptic('light');
        if (p.enabled && !hub.safeMode && MelunePluginHub.isAudioFxEmbeddedPlugin(p.manifest)) {
          Navigator.of(context).maybePop();
          showAudioEffectSheet(context, initialTab: 3);
        } else if (p.enabled && !hub.safeMode && (p.hasPanel || p.loaded)) {
          Navigator.of(context).maybePop();
          Navigator.of(context).push(appleSlideRoute(PluginPanelPage(plugin: p)));
        } else {
          _showPluginManageSheet(context, app, p);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        child: Row(
          children: [
            if (_batchMode) ...[
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? accent : null,
                  border: selected
                      ? null
                      : Border.all(color: ApplePalette.tertiaryLabel(context), width: 1.8),
                ),
                alignment: Alignment.center,
                child: selected
                    ? Icon(
                        CupertinoIcons.checkmark,
                        size: 13,
                        color: ApplePalette.accentForeground(accent),
                      )
                    : null,
              ),
              const SizedBox(width: 10),
            ],
            _PluginIconTile(visual: visual, size: 42),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          p.manifest.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'v${p.manifest.version}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: ApplePalette.tertiaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2.5),
                  Text(
                    statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: p.lastError.isNotEmpty
                          ? const Color(0xFFFF453A)
                          : ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ),
            ),
            if (!_batchMode) ...[
              const SizedBox(width: 6),
              if (update != null)
                AppleGlassPillButton(
                  label: '更新',
                  accentFill: true,
                  height: 30,
                  horizontalPadding: 11,
                  fontSize: 11.5,
                  onTap: () => _showPreInstallReviewSheet(
                    context,
                    app,
                    update,
                    sourceName: p.sourceName,
                    isUpdate: true,
                  ),
                )
              else
                Switch(
                  value: p.enabled && !hub.safeMode,
                  onChanged: hub.safeMode ? null : (v) => hub.toggleEnabled(p.manifest.id, v),
                ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.ellipsis,
                size: 32,
                iconSize: 15,
                onTap: () => _showPluginManageSheet(context, app, p),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBatchBar(BuildContext context, MeluneAppState app, MelunePluginHub hub) {
    final allSelected = _selectedIds.length == hub.installed.length && hub.installed.isNotEmpty;
    final hasSelection = _selectedIds.isNotEmpty && !_batchBusy;

    return LiquidGlass(
      style: AppleGlass.dockOf(context),
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                GestureDetector(
                  onTap: () {
                    MeluneNativeSystem.instance.haptic('selection');
                    setState(() {
                      _confirmBatchUninstall = false;
                      if (allSelected) {
                        _selectedIds.clear();
                      } else {
                        _selectedIds
                          ..clear()
                          ..addAll(hub.installed.map((p) => p.manifest.id));
                      }
                    });
                  },
                  child: Text(
                    allSelected ? '取消全选' : '全选全部',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.accent(context),
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  '已选 ${_selectedIds.length} / ${hub.installed.length} 款',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _batchBtn(
                    context,
                    label: '启用',
                    enabled: hasSelection,
                    onTap: () async {
                      setState(() => _batchBusy = true);
                      await hub.setBatchEnabled(Set.from(_selectedIds), true);
                      if (!mounted) return;
                      setState(() => _batchBusy = false);
                      app.showToast('已批量启用 ${_selectedIds.length} 款插件');
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _batchBtn(
                    context,
                    label: '禁用',
                    enabled: hasSelection,
                    onTap: () async {
                      setState(() => _batchBusy = true);
                      await hub.setBatchEnabled(Set.from(_selectedIds), false);
                      if (!mounted) return;
                      setState(() => _batchBusy = false);
                      app.showToast('已批量禁用 ${_selectedIds.length} 款插件');
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _batchBtn(
                    context,
                    label: '导出',
                    enabled: hasSelection,
                    onTap: () async {
                      setState(() => _batchBusy = true);
                      final targets = hub.installed
                          .where((p) => _selectedIds.contains(p.manifest.id))
                          .toList();
                      final json = hub.exportPluginPackJson(targets);
                      final res = await MeluneNativeSystem.instance.exportTextFile(
                        fileName: 'MELUNE_Plugins_${DateTime.now().millisecondsSinceEpoch}.melune',
                        text: json,
                        mimeType: 'application/json',
                        usePicker: true,
                      );
                      if (!mounted) return;
                      setState(() => _batchBusy = false);
                      app.showToast(res.ok ? '已导出 ${targets.length} 款插件离线包' : res.message);
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _batchBtn(
                    context,
                    label: _confirmBatchUninstall ? '确认卸载' : '卸载',
                    enabled: hasSelection,
                    danger: true,
                    solidDanger: _confirmBatchUninstall,
                    onTap: () async {
                      if (!_confirmBatchUninstall) {
                        MeluneNativeSystem.instance.haptic('medium');
                        setState(() => _confirmBatchUninstall = true);
                        return;
                      }
                      setState(() => _batchBusy = true);
                      final n = await hub.uninstallBatch(Set.from(_selectedIds));
                      if (!mounted) return;
                      setState(() {
                        _batchBusy = false;
                        _selectedIds.clear();
                        _confirmBatchUninstall = false;
                        if (hub.installed.isEmpty) _batchMode = false;
                      });
                      app.showToast('已批量卸载 $n 款插件');
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _batchBtn(
    BuildContext context, {
    required String label,
    required bool enabled,
    required VoidCallback onTap,
    bool danger = false,
    bool solidDanger = false,
  }) {
    final bg = solidDanger
        ? const Color(0xFFFF3B30)
        : danger
            ? const Color(0x22FF3B30)
            : ApplePalette.subtleFill(context);
    final fg = solidDanger
        ? Colors.white
        : danger
            ? const Color(0xFFFF453A)
            : ApplePalette.label(context);
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: AppleSpringTap(
        onTap: enabled ? onTap : null,
        child: Container(
          height: 34,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg),
          ),
        ),
      ),
    );
  }

  // ==================== STORE TAB (MULTI-REGISTRY SOURCE SWITCHER + SPOTLIGHT + 4 GROUPS) ====================
  Widget _buildStoreTab(BuildContext context, MeluneAppState app, MelunePluginHub hub) {
    // Keep active registry selection valid if a custom source was removed
    if (_activeRegistryUrl != 'all' &&
        !hub.registries.any((r) => r.url == _activeRegistryUrl)) {
      _activeRegistryUrl = 'all';
    }

    final allCatalog = <({MelunePluginManifest manifest, String sourceName, bool isOfficial})>[];
    final seen = <String>{};
    for (final reg in hub.registries) {
      if (_activeRegistryUrl != 'all' && reg.url != _activeRegistryUrl) continue;
      for (final m in reg.plugins) {
        if (MelunePluginHub.isBuiltInV3Plugin(m.id)) continue;
        if (seen.add(m.id)) {
          allCatalog.add((manifest: m, sourceName: reg.name, isOfficial: reg.isOfficial));
        }
      }
    }

    final featured = allCatalog.where((e) => e.manifest.featured).toList();
    final spotlight = featured.isNotEmpty ? featured : allCatalog.take(3).toList();

    final catFilters = <(String, String)>[
      ('all', '全部'),
      for (final def in _kStoreCategoryDefs) (def.key, def.title),
    ];

    final visibleGroups = <({_CategoryDef def, List<({MelunePluginManifest manifest, String sourceName, bool isOfficial})> items})>[];
    for (final def in _kStoreCategoryDefs) {
      if (_storeCategory != 'all' && _storeCategory != def.key) continue;
      final hits = allCatalog.where((e) => e.manifest.normalizedCategory == def.key).toList();
      if (hits.isNotEmpty) visibleGroups.add((def: def, items: hits));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Multi-Registry Source Switcher Bar (全部源 / 官方源 / 第三方源 / + 添加源)
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            children: [
              AppleGlassPillButton(
                label: '全部源',
                height: 32,
                horizontalPadding: 13,
                fontSize: 12,
                accentFill: _activeRegistryUrl == 'all',
                onTap: () {
                  MeluneNativeSystem.instance.haptic('selection');
                  setState(() => _activeRegistryUrl = 'all');
                },
              ),
              for (final reg in hub.registries) ...[
                const SizedBox(width: 7),
                AppleGlassPillButton(
                  icon: reg.isOfficial
                      ? CupertinoIcons.checkmark_seal_fill
                      : CupertinoIcons.globe,
                  label: reg.isOfficial ? '官方源' : reg.name,
                  height: 32,
                  horizontalPadding: 12,
                  fontSize: 12,
                  accentFill: _activeRegistryUrl == reg.url,
                  onTap: () {
                    MeluneNativeSystem.instance.haptic('selection');
                    setState(() => _activeRegistryUrl = reg.url);
                  },
                ),
              ],
              const SizedBox(width: 7),
              AppleGlassPillButton(
                icon: CupertinoIcons.plus,
                label: '添加源',
                height: 32,
                horizontalPadding: 11,
                fontSize: 12,
                onTap: () {
                  MeluneNativeSystem.instance.haptic('light');
                  _showGearSettingsSheet(context, app);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // App Store Spotlight Horizontal Carousel
        if (spotlight.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              children: [
                Icon(CupertinoIcons.sparkles, size: 14, color: ApplePalette.accent(context)),
                const SizedBox(width: 5),
                Text(
                  '精选推荐 · SPOTLIGHT',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 142,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: spotlight.length,
              separatorBuilder: (_, _) => const SizedBox(width: 11),
              itemBuilder: (ctx, i) {
                final entry = spotlight[i];
                final m = entry.manifest;
                final visual = _resolvePluginVisual(m);
                final isInst = hub.isInstalled(m.id);
                final hasUp = hub.availableUpdateFor(m.id) != null;
                final actionText = hasUp ? '更新' : (isInst ? '打开' : '获取');

                return Container(
                  width: 242,
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: visual.gradient,
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: const Color(0x36FFFFFF),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            alignment: Alignment.center,
                            child: Icon(visual.icon, size: 21, color: Colors.white),
                          ),
                          const Spacer(),
                          AppleSpringTap(
                            onTap: () => _handleStoreCardTap(
                              context,
                              app,
                              hub,
                              m,
                              entry.sourceName,
                            ),
                            child: Container(
                              height: 30,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                hub.busyPluginId == m.id ? '安装中' : actionText,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF111827),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            m.tagline.isNotEmpty ? m.tagline : m.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              height: 1.3,
                              color: Color(0xDEFFFFFF),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Category Filter Pills
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: catFilters.length,
            separatorBuilder: (_, _) => const SizedBox(width: 7),
            itemBuilder: (_, idx) {
              final (id, label) = catFilters[idx];
              return AppleGlassPillButton(
                label: label,
                height: 32,
                horizontalPadding: 13,
                fontSize: 12,
                accentFill: _storeCategory == id,
                onTap: () {
                  MeluneNativeSystem.instance.haptic('selection');
                  setState(() => _storeCategory = id);
                },
              );
            },
          ),
        ),
        const SizedBox(height: 14),

        if (hub.loadingStore && allCatalog.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 42),
            child: Center(
              child: Text(
                '正在通过国内镜像拉取扩展商店…',
                style: TextStyle(fontSize: 13, color: ApplePalette.secondaryLabel(context)),
              ),
            ),
          )
        else if (visibleGroups.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                Text(
                  hub.registries.any((r) => r.error.isNotEmpty)
                      ? '扩展源拉取失败，请检查网络后重试'
                      : '当前分类暂无可用插件',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 12),
                AppleGlassPillButton(
                  icon: CupertinoIcons.refresh,
                  label: '重试刷新',
                  accentFill: true,
                  height: 36,
                  onTap: hub.refreshStore,
                ),
              ],
            ),
          )
        else
          for (final g in visibleGroups) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 7),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: g.def.dotColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    g.def.title,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${g.items.length}',
                    style: TextStyle(fontSize: 11, color: ApplePalette.tertiaryLabel(context)),
                  ),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < g.items.length; i++) ...[
                    _buildStoreItemRow(context, app, hub, g.items[i]),
                    if (i < g.items.length - 1) const AppleHairline(indent: 68),
                  ],
                ],
              ),
            ),
          ],
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 6, 8),
          child: Text(
            '本地音乐、无损下载、歌单导入、弥音接力、一起听与歌词净化已原生内置于弥音 v3.0，商店仅展示可扩展能力插件。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStoreItemRow(
    BuildContext context,
    MeluneAppState app,
    MelunePluginHub hub,
    ({MelunePluginManifest manifest, String sourceName, bool isOfficial}) entry,
  ) {
    final m = entry.manifest;
    final visual = _resolvePluginVisual(m);
    final isInst = hub.isInstalled(m.id);
    final hasUp = hub.availableUpdateFor(m.id) != null;
    final busy = hub.busyPluginId == m.id;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      child: Row(
        children: [
          _PluginIconTile(visual: visual, size: 42),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        m.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: entry.isOfficial
                            ? ApplePalette.subtleFill(context)
                            : const Color(0x22FF9F0A),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        entry.isOfficial ? '官方' : '第三方',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: entry.isOfficial
                              ? ApplePalette.secondaryLabel(context)
                              : const Color(0xFFFF9F0A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2.5),
                Text(
                  m.tagline.isNotEmpty ? m.tagline : m.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          AppleGlassPillButton(
            label: busy ? '安装中' : (hasUp ? '更新' : (isInst ? '打开' : '获取')),
            accentFill: !isInst || hasUp,
            height: 32,
            horizontalPadding: 14,
            fontSize: 12,
            onTap: busy
                ? () {}
                : () => _handleStoreCardTap(context, app, hub, m, entry.sourceName),
          ),
        ],
      ),
    );
  }

  void _handleStoreCardTap(
    BuildContext context,
    MeluneAppState app,
    MelunePluginHub hub,
    MelunePluginManifest manifest,
    String sourceName,
  ) {
    MeluneNativeSystem.instance.haptic('light');
    final installed = hub.installed.where((p) => p.manifest.id == manifest.id).firstOrNull;
    final hasUpdate = hub.availableUpdateFor(manifest.id) != null;
    if (installed != null && !hasUpdate) {
      Navigator.of(context).maybePop();
      Navigator.of(context).push(appleSlideRoute(PluginPanelPage(plugin: installed)));
      return;
    }
    _showPreInstallReviewSheet(
      context,
      app,
      manifest,
      sourceName: sourceName,
      isUpdate: installed != null,
    );
  }

  // ==================== PRE-INSTALL SECURITY PERMISSION REVIEW MODAL ====================
  void _showPreInstallReviewSheet(
    BuildContext context,
    MeluneAppState app,
    MelunePluginManifest manifest, {
    required String sourceName,
    required bool isUpdate,
  }) {
    final visual = _resolvePluginVisual(manifest);
    showCompactSheet<void>(
      context: context,
      builder: (ctx) => _PreInstallReviewSheet(
        app: app,
        manifest: manifest,
        visual: visual,
        sourceName: sourceName,
        isUpdate: isUpdate,
      ),
    );
  }

  // ==================== SINGLE-PLUGIN DETAIL & MANAGE SHEET ====================
  void _showPluginManageSheet(
    BuildContext context,
    MeluneAppState app,
    InstalledMelunePlugin plugin,
  ) {
    showCompactSheet<void>(
      context: context,
      builder: (ctx) => _PluginManageSheet(
        app: app,
        plugin: plugin,
        onOpenPanel: () {
          Navigator.of(ctx).maybePop();
          Navigator.of(context).maybePop();
          if (MelunePluginHub.isAudioFxEmbeddedPlugin(plugin.manifest)) {
            showAudioEffectSheet(context, initialTab: 3);
          } else {
            Navigator.of(context).push(appleSlideRoute(PluginPanelPage(plugin: plugin)));
          }
        },
      ),
    );
  }

  // ==================== GEAR SETTINGS SHEET (SOURCES, IMPORT/EXPORT, SAFE/DEV MODE) ====================
  void _showGearSettingsSheet(BuildContext context, MeluneAppState app) {
    showCompactSheet<void>(
      context: context,
      builder: (ctx) => _PluginGearSettingsSheet(app: app),
    );
  }
}

// ==================== PRE-INSTALL SECURITY REVIEW SHEET ====================

class _PreInstallReviewSheet extends StatefulWidget {
  const _PreInstallReviewSheet({
    required this.app,
    required this.manifest,
    required this.visual,
    required this.sourceName,
    required this.isUpdate,
  });

  final MeluneAppState app;
  final MelunePluginManifest manifest;
  final _PluginVisual visual;
  final String sourceName;
  final bool isUpdate;

  @override
  State<_PreInstallReviewSheet> createState() => _PreInstallReviewSheetState();
}

class _PreInstallReviewSheetState extends State<_PreInstallReviewSheet> {
  bool _installing = false;
  PluginInstallResult? _lastFailure;

  Future<void> _confirmInstall({bool allowUnverified = false}) async {
    if (_installing) return;
    setState(() {
      _installing = true;
      _lastFailure = null;
    });
    final res = await widget.app.pluginHub.installFromManifest(
      widget.manifest,
      sourceName: widget.sourceName,
      allowUnverified: allowUnverified,
    );
    if (!mounted) return;
    setState(() {
      _installing = false;
      if (!res.ok) _lastFailure = res;
    });
    widget.app.showToast(res.message);
    if (res.ok) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manifest;
    final perms = m.permissions;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.84,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
              physics: const BouncingScrollPhysics(),
              children: [
                Row(
                  children: [
                    _PluginIconTile(visual: widget.visual, size: 48),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.name,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${widget.isUpdate ? '确认热更新' : '安装前权限审查'} · v${m.version} · ${m.author}',
                            style: TextStyle(
                              fontSize: 12,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  m.tagline.isNotEmpty ? m.tagline : m.description,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 12),
                // SHA-256 Verified Pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0x1E34C759),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            CupertinoIcons.checkmark_shield_fill,
                            size: 16,
                            color: Color(0xFF34C759),
                          ),
                          SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              'melune-ext/v1 沙盒隔离运行 · 安装自动校验 SHA-256',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF2FB350),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (m.sha256.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'SHA-256: ${m.sha256}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '声明权限（${perms.length} 项）',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 7),
                Container(
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: perms.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            '该扩展未申请任何敏感宿主权限',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < perms.length; i++) ...[
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      CupertinoIcons.shield_lefthalf_fill,
                                      size: 15,
                                      color: ApplePalette.accent(context),
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _kPluginPermissionMeta[perms[i]]?.label ?? perms[i],
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: ApplePalette.label(context),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _kPluginPermissionMeta[perms[i]]?.desc ?? perms[i],
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              height: 1.35,
                                              color: ApplePalette.secondaryLabel(context),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (i < perms.length - 1) const AppleHairline(indent: 14),
                            ],
                          ],
                        ),
                ),
                if (_lastFailure != null && _lastFailure!.shaMismatch) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0x1FFF453A),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0x44FF453A)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'SHA-256 完整性校验明细',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFFF453A),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '清单期望：${_lastFailure!.expectedSha}\n实际拉取：${_lastFailure!.actualSha}',
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.45,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                        if (widget.app.pluginHub.developerMode) ...[
                          const SizedBox(height: 9),
                          AppleGlassPillButton(
                            icon: CupertinoIcons.exclamationmark_shield_fill,
                            label: '仍信任并安装（开发者模式）',
                            height: 36,
                            fontSize: 12,
                            onTap: _installing
                                ? () {}
                                : () => _confirmInstall(allowUnverified: true),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Text(
                    '免责声明：弥音仅提供开放协议与沙箱运行环境，第三方插件及外部扩展源均由对应开发者独立维护，请仅安装来自可信来源的扩展。',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.45,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              8,
              18,
              MediaQuery.paddingOf(context).bottom + 16,
            ),
            child: Row(
              children: [
                Expanded(
                  child: AppleGlassPillButton(
                    label: '取消',
                    height: 44,
                    onTap: _installing ? () {} : () => Navigator.of(context).maybePop(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppleGlassPillButton(
                    icon: CupertinoIcons.arrow_down_circle_fill,
                    label: _installing
                        ? '校验并安装中…'
                        : (widget.isUpdate ? '确认更新' : '确认安装'),
                    accentFill: true,
                    height: 44,
                    onTap: _installing ? () {} : _confirmInstall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== SINGLE-PLUGIN DETAIL / MANAGE SHEET ====================

class _PluginManageSheet extends StatefulWidget {
  const _PluginManageSheet({
    required this.app,
    required this.plugin,
    required this.onOpenPanel,
  });

  final MeluneAppState app;
  final InstalledMelunePlugin plugin;
  final VoidCallback onOpenPanel;

  @override
  State<_PluginManageSheet> createState() => _PluginManageSheetState();
}

class _PluginManageSheetState extends State<_PluginManageSheet> {
  bool _confirmClear = false;
  bool _checking = false;

  @override
  Widget build(BuildContext context) {
    final hub = widget.app.pluginHub;
    final p = hub.installed.where((e) => e.manifest.id == widget.plugin.manifest.id).firstOrNull ??
        widget.plugin;
    final visual = _resolvePluginVisual(p.manifest);
    final update = hub.availableUpdateFor(p.manifest.id);

    final caps = <String>[
      if (p.hasPanel) '面板',
      if (p.hasAudioResolver) '音源解析',
      if (p.hasSearchProvider) '聚合搜索',
      if (p.hasLyricProvider || p.hasLyricFilter) '歌词增强',
      if (p.hasLandscapeStage) '横屏舞台',
      if (p.hasMediaDownloader) '歌曲下载',
      if (p.hasDeviceConnect) '设备互联',
      if (p.hasLaunchHook) '启动钩子',
    ];

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.86,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Row(
              children: [
                _PluginIconTile(visual: visual, size: 42),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.manifest.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        'v${p.manifest.version} · ${p.manifest.author} · ${p.sourceName}',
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
                Switch(
                  value: p.enabled && !hub.safeMode,
                  onChanged: hub.safeMode
                      ? null
                      : (v) async {
                          await hub.toggleEnabled(p.manifest.id, v);
                          if (mounted) setState(() {});
                        },
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                18,
                6,
                18,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              physics: const BouncingScrollPhysics(),
              children: [
                if (p.enabled && !hub.safeMode && (p.hasPanel || p.loaded || MelunePluginHub.isAudioFxEmbeddedPlugin(p.manifest))) ...[
                  AppleGlassPillButton(
                    icon: MelunePluginHub.isAudioFxEmbeddedPlugin(p.manifest)
                        ? CupertinoIcons.slider_horizontal_3
                        : CupertinoIcons.app_badge,
                    label: MelunePluginHub.isAudioFxEmbeddedPlugin(p.manifest)
                        ? '前往「音效与音质 → 均衡器」使用'
                        : '打开扩展控制面板',
                    accentFill: true,
                    height: 42,
                    onTap: widget.onOpenPanel,
                  ),
                  const SizedBox(height: 12),
                ],

                // Consumer Pin & Actions Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '固定到首页快捷栏',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                Text(
                                  '在首页与个人档案页展示快捷入口胶囊',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: p.pinned,
                            onChanged: (_) async {
                              await hub.togglePinned(p.manifest.id);
                              if (mounted) setState(() {});
                            },
                          ),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: AppleHairline(),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: AppleGlassPillButton(
                              icon: CupertinoIcons.arrow_down_circle,
                              label: _checking
                                  ? '检查中…'
                                  : (update != null ? '升级 v${update.version}' : '检查更新'),
                              accentFill: update != null,
                              height: 36,
                              fontSize: 12.5,
                              onTap: () async {
                                if (update != null) {
                                  final r = await hub.installFromManifest(
                                    update,
                                    sourceName: p.sourceName,
                                  );
                                  widget.app.showToast(r.message);
                                  if (mounted) setState(() {});
                                  return;
                                }
                                setState(() => _checking = true);
                                await hub.refreshStore();
                                if (!mounted) return;
                                setState(() => _checking = false);
                                final next = hub.availableUpdateFor(p.manifest.id);
                                widget.app.showToast(
                                  next != null ? '发现新版 v${next.version}' : '当前已是最新版本',
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: AppleGlassPillButton(
                              icon: CupertinoIcons.share,
                              label: '导出 .melune',
                              height: 36,
                              fontSize: 12.5,
                              onTap: () async {
                                final json = hub.exportPluginBundleJson(p);
                                final res = await MeluneNativeSystem.instance.exportTextFile(
                                  fileName: '${p.manifest.id}_v${p.manifest.version}.melune',
                                  text: json,
                                  mimeType: 'application/json',
                                  usePicker: true,
                                );
                                widget.app.showToast(res.ok ? '已导出离线插件包' : res.message);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: AppleGlassPillButton(
                              icon: CupertinoIcons.tray,
                              label: _confirmClear ? '再次点击确认清空' : '清空插件存储',
                              height: 36,
                              fontSize: 12.5,
                              onTap: () async {
                                if (!_confirmClear) {
                                  setState(() => _confirmClear = true);
                                  return;
                                }
                                await hub.clearPluginStorage(p.manifest.id);
                                if (!mounted) return;
                                setState(() => _confirmClear = false);
                                widget.app.showToast('已清空该插件独立存储数据');
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: AppleSpringTap(
                              onTap: () async {
                                await hub.uninstall(p.manifest.id);
                                widget.app.showToast('已卸载「${p.manifest.name}」');
                                if (context.mounted) Navigator.of(context).maybePop();
                              },
                              child: Container(
                                height: 36,
                                decoration: BoxDecoration(
                                  color: const Color(0x1FFF3B30),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                alignment: Alignment.center,
                                child: const Text(
                                  '卸载扩展',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFFF453A),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Declared Permissions List
                const SizedBox(height: 16),
                Text(
                  '已声明权限（${p.manifest.permissions.length}）',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 7),
                Container(
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: p.manifest.permissions.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            '未申请额外敏感权限',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < p.manifest.permissions.length; i++) ...[
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _kPluginPermissionMeta[p.manifest.permissions[i]]?.label ??
                                          p.manifest.permissions[i],
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _kPluginPermissionMeta[p.manifest.permissions[i]]?.desc ??
                                          p.manifest.permissions[i],
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: ApplePalette.secondaryLabel(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (i < p.manifest.permissions.length - 1)
                                const AppleHairline(indent: 14),
                            ],
                          ],
                        ),
                ),

                // Sandbox Diagnostics & Logs Viewer
                const SizedBox(height: 16),
                Text(
                  '沙盒运行诊断与日志（${p.logs.length}）',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 7),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '运行状态：${p.loaded ? '沙盒运行中' : (hub.safeMode ? '安全模式暂停' : '未加载')} · 能力：${caps.isEmpty ? '基础沙盒' : caps.join(' / ')}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      if (p.manifest.sha256.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'SHA-256：${p.manifest.sha256.length > 16 ? '${p.manifest.sha256.substring(0, 16)}…' : p.manifest.sha256}',
                          style: TextStyle(
                            fontSize: 11,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      const AppleHairline(),
                      const SizedBox(height: 8),
                      if (p.logs.isEmpty)
                        Text(
                          '暂无沙盒日志记录',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        )
                      else
                        for (final line in p.logs.take(15))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              line,
                              style: TextStyle(
                                fontSize: 11,
                                height: 1.35,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ),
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
}

// ==================== GEAR SETTINGS SHEET (REGISTRIES / IMPORT-EXPORT / SAFE & DEV) ====================

class _PluginGearSettingsSheet extends StatefulWidget {
  const _PluginGearSettingsSheet({required this.app});
  final MeluneAppState app;

  @override
  State<_PluginGearSettingsSheet> createState() => _PluginGearSettingsSheetState();
}

class _PluginGearSettingsSheetState extends State<_PluginGearSettingsSheet> {
  final TextEditingController _urlCtrl = TextEditingController();
  bool _adding = false;
  bool _scanning = false;
  bool _importing = false;
  bool _exporting = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _addRegistry() async {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty || _adding) return;
    setState(() => _adding = true);
    final res = await widget.app.pluginHub.addCustomRegistry(raw);
    if (!mounted) return;
    setState(() => _adding = false);
    widget.app.showToast(res.message);
    if (res.ok) _urlCtrl.clear();
  }

  Future<void> _scanQrRegistry() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final res = await MeluneNativeSystem.instance.scanQrCode();
      if (!mounted || res.cancelled || res.content.trim().isEmpty) return;
      final addRes = await widget.app.pluginHub.addCustomRegistry(res.content.trim());
      widget.app.showToast(addRes.message);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _importLocalMelune() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final pick = await MeluneNativeSystem.instance.pickFileText(
        extensions: const ['melune', 'json', 'js', 'txt'],
      );
      if (!mounted || pick.cancelled) return;
      final res = await widget.app.pluginHub.importOfflineBundleText(
        pick.text,
        fallbackName: pick.name.isNotEmpty ? pick.name : '本地导入插件',
      );
      widget.app.showToast(res.message);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _exportAllPack() async {
    final hub = widget.app.pluginHub;
    if (_exporting || hub.installed.isEmpty) return;
    setState(() => _exporting = true);
    try {
      final packJson = hub.exportPluginPackJson(hub.installed);
      final res = await MeluneNativeSystem.instance.exportTextFile(
        fileName: 'MELUNE_AllPlugins_${DateTime.now().millisecondsSinceEpoch}.melune',
        text: packJson,
        mimeType: 'application/json',
        usePicker: true,
      );
      widget.app.showToast(res.ok ? '已导出全部 ${hub.installed.length} 款插件备份' : res.message);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hub = MeluneAppScope.of(context).pluginHub;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.86,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '扩展管理与源',
                        style: TextStyle(
                          fontSize: 18.5,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        '管理订阅源、离线包备份与沙盒安全选项',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.xmark,
                  size: 34,
                  iconSize: 15,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                18,
                6,
                18,
                MediaQuery.paddingOf(context).bottom + 26,
              ),
              physics: const BouncingScrollPhysics(),
              children: [
                // Card 1: Custom Plugin Registries
                Row(
                  children: [
                    Text(
                      '已订阅扩展源 (${hub.registries.length})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                    const Spacer(),
                    AppleGlassPillButton(
                      icon: CupertinoIcons.qrcode_viewfinder,
                      label: _scanning ? '识别中…' : '扫码添源',
                      height: 29,
                      horizontalPadding: 11,
                      fontSize: 11.5,
                      onTap: _scanQrRegistry,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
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
                          Expanded(
                            child: Container(
                              height: 38,
                              padding: const EdgeInsets.symmetric(horizontal: 13),
                              decoration: BoxDecoration(
                                color: ApplePalette.subtleFill(context),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              alignment: Alignment.centerLeft,
                              child: TextField(
                                controller: _urlCtrl,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ApplePalette.label(context),
                                ),
                                decoration: const InputDecoration.collapsed(
                                  hintText: 'https://.../melune-registry.json',
                                ),
                                onSubmitted: (_) => _addRegistry(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          AppleGlassPillButton(
                            label: _adding ? '…' : '添加',
                            accentFill: true,
                            height: 38,
                            horizontalPadding: 15,
                            fontSize: 12.5,
                            onTap: _addRegistry,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        decoration: BoxDecoration(
                          color: ApplePalette.subtleFill(context),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < hub.registries.length; i++) ...[
                              () {
                                final r = hub.registries[i];
                                return Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    r.name,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight: FontWeight.w700,
                                                      color: ApplePalette.label(context),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 1.5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: r.isOfficial
                                                        ? ApplePalette.accent(context).withValues(alpha: 0.16)
                                                        : const Color(0x22FF9F0A),
                                                    borderRadius: BorderRadius.circular(99),
                                                  ),
                                                  child: Text(
                                                    r.isOfficial ? '官方' : '第三方',
                                                    style: TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: r.isOfficial
                                                          ? ApplePalette.accent(context)
                                                          : const Color(0xFFFF9F0A),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${r.plugins.length} 款 · ${r.url}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                color: ApplePalette.tertiaryLabel(context),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      GestureDetector(
                                        onTap: () async {
                                          await Clipboard.setData(ClipboardData(text: r.url));
                                          widget.app.showToast('已复制扩展源地址');
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.all(6),
                                          child: Icon(
                                            CupertinoIcons.doc_on_doc,
                                            size: 15,
                                            color: ApplePalette.secondaryLabel(context),
                                          ),
                                        ),
                                      ),
                                      if (!r.isOfficial)
                                        GestureDetector(
                                          onTap: () => hub.removeCustomRegistry(r.url),
                                          child: const Padding(
                                            padding: EdgeInsets.all(6),
                                            child: Icon(
                                              CupertinoIcons.trash,
                                              size: 15,
                                              color: Color(0xFFFF453A),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              }(),
                              if (i < hub.registries.length - 1) const AppleHairline(indent: 12),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.arrow_counterclockwise,
                          label: '恢复官方默认扩展源',
                          height: 36,
                          fontSize: 12.5,
                          onTap: () async {
                            await hub.restoreDefaultRegistries();
                            widget.app.showToast('已恢复弥音官方默认扩展源');
                          },
                        ),
                      ),
                    ],
                  ),
                ),

                // Card 2: Offline .melune Import & Pack Export
                const SizedBox(height: 16),
                Text(
                  '本地离线包与备份',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '导入本地插件包',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                Text(
                                  '支持 .melune 单包/合集及 .js / .json 源码',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          AppleGlassPillButton(
                            label: _importing ? '导入中…' : '选择文件',
                            height: 33,
                            horizontalPadding: 13,
                            fontSize: 12,
                            onTap: _importLocalMelune,
                          ),
                        ],
                      ),
                      if (hub.installed.isNotEmpty) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 11),
                          child: AppleHairline(),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '导出全部已安装插件',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  Text(
                                    '打包导出全部 ${hub.installed.length} 款扩展为 .melune 离线包',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            AppleGlassPillButton(
                              label: _exporting ? '导出中…' : '导出合集',
                              height: 33,
                              horizontalPadding: 13,
                              fontSize: 12,
                              onTap: _exportAllPack,
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                // Card 3: Safe Mode & Developer Mode
                const SizedBox(height: 16),
                Text(
                  '安全与开发者选项',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '安全模式（Safe Mode）',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                Text(
                                  '一键暂停全部插件运行，排查问题不影响已装数据',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: hub.safeMode,
                            onChanged: hub.setSafeMode,
                          ),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 11),
                        child: AppleHairline(),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '开发者模式（Developer Mode）',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                Text(
                                  '显示插件版本号、SHA-256 指纹与沙盒诊断日志',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: hub.developerMode,
                            onChanged: hub.setDeveloperMode,
                          ),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 11),
                        child: AppleHairline(),
                      ),
                      AppleSpringTap(
                        onTap: () => MeluneNativeSystem.instance.openExternalUrl(
                          'https://github.com/HaydenXue/melune-plugins#readme',
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'melune-ext/v1 插件开发文档',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  Text(
                                    '查看协议规范、沙盒 API 与官方插件起手模板',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              CupertinoIcons.chevron_right,
                              size: 16,
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ],
                        ),
                      ),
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
}

class _PluginIconTile extends StatelessWidget {
  const _PluginIconTile({required this.visual, required this.size});
  final _PluginVisual visual;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: visual.gradient,
        ),
        borderRadius: BorderRadius.circular(size * 0.30),
      ),
      alignment: Alignment.center,
      child: Icon(visual.icon, size: size * 0.50, color: Colors.white),
    );
  }
}
