import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/config/compliance_clauses.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/update/ota_update_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_workshop_sheet.dart';
import 'package:prism_ui/prism_ui.dart' show ColorStyle, ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// Pure Native macOS / Apple Music Style Left-Category-Nav Desktop Settings View (`PcSettingsView`):
/// 7 dedicated desktop categories + real-time top search filter + zero mobile-only toggles!
class PcSettingsView extends StatefulWidget {
  const PcSettingsView({
    super.key,
    required this.pc,
    this.initialCategory,
  });

  final PcWorkspaceState pc;
  final int? initialCategory;

  @override
  State<PcSettingsView> createState() => _PcSettingsViewState();
}

class _PcSettingsViewState extends State<PcSettingsView> {
  static const List<({String title, IconData icon, String keywords})> _cats = [
    (
      title: '外观与质感',
      icon: CupertinoIcons.paintbrush_fill,
      keywords: '外观 深色 浅色 跟随系统 强调色 主题 氛围 染色 玻璃 降低透明度 语言 简体 繁体 English',
    ),
    (
      title: '窗口与快捷键',
      icon: CupertinoIcons.keyboard,
      keywords: '窗口 托盘 关闭 最小化 迷你窗 快捷键 键盘 空格 全屏 Ctrl F11 定位',
    ),
    (
      title: '音频与音质',
      icon: CupertinoIcons.waveform,
      keywords: '音频 音质 标准 320 FLAC Hi-Res 无损 切歌 过渡 无缝 淡入淡出 响度 增益 平衡',
    ),
    (
      title: '音效与均衡',
      icon: CupertinoIcons.slider_horizontal_3,
      keywords: '音效 EQ 均衡器 调音 预设 原声 流行 摇滚 人声 空间 蝰蛇 魔法',
    ),
    (
      title: '桌面歌词',
      icon: CupertinoIcons.captions_bubble_fill,
      keywords: '歌词 桌面歌词 悬浮 双行 翻译 罗马音 过滤 制作人 净化 字号 样式 锁定',
    ),
    (
      title: '存储与缓存',
      icon: CupertinoIcons.tray_full_fill,
      keywords: '存储 缓存 清理 上限 本地 音乐 文件夹 扫描 WebDAV 云同步 备份',
    ),
    (
      title: '关于与更新',
      icon: CupertinoIcons.info_circle_fill,
      keywords: '关于 弥音 MELUNE 版本 更新 OTA 镜像 加速 通道 GitHub 官网 免责声明 GPL',
    ),
  ];

  late int _cat = (widget.initialCategory ?? 0).clamp(0, _cats.length - 1);
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';

  // Storage stats
  int _cacheUsedBytes = 0;
  int _snapshotBytes = 0;

  // OTA check state
  bool _checkingOta = false;
  String _otaMsg = '';
  OtaReleaseInfo? _otaRelease;
  bool _otaHasUpdate = false;
  bool _showCompliance = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStorageStats());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _loadStorageStats() async {
    final stats = await MeluneNativePlayer.instance.getAudioCacheStats();
    var snap = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys()) {
        if (k.contains('playlist') || k.contains('recent') || k.contains('queue')) {
          final v = prefs.get(k);
          if (v is String) snap += utf8.encode(v).length;
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cacheUsedBytes = stats.usedBytes;
      _snapshotBytes = snap;
    });
  }

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _checkUpdates(MeluneAppState app) async {
    if (_checkingOta) return;
    setState(() {
      _checkingOta = true;
      _otaMsg = '正在通过国内加速节点检查最新版本…';
    });
    final res = await OtaUpdateService.instance.checkForUpdate(
      channel: app.updateChannel,
      mirrorMode: app.updateMirrorMode,
      customMirror: app.customUpdateMirror,
    );
    if (!mounted) return;
    setState(() {
      _checkingOta = false;
      _otaRelease = res.release;
      _otaHasUpdate = res.hasUpdate;
      _otaMsg = res.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final q = _query.trim().toLowerCase();
    final visibleIndices = <int>[
      for (var i = 0; i < _cats.length; i++)
        if (q.isEmpty ||
            _cats[i].title.toLowerCase().contains(q) ||
            _cats[i].keywords.toLowerCase().contains(q))
          i,
    ];
    final activeCat = visibleIndices.contains(_cat)
        ? _cat
        : (visibleIndices.isNotEmpty ? visibleIndices.first : 0);

    return LayoutBuilder(
      builder: (context, settingsBox) {
        final compactNav = settingsBox.maxWidth < 740;
        final searchBox = Container(
          width: compactNav ? double.infinity : 256,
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
                          '搜索设置项（音质 / 托盘 / 歌词）…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ),
                    EditableText(
                      controller: _searchCtrl,
                      focusNode: _searchFocus,
                      style: DefaultTextStyle.of(context).style.copyWith(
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
              if (_query.isNotEmpty)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
                    },
                    child: Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 13.5,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ),
            ],
          ),
        );

        final detailPane = ListView(
          padding: EdgeInsets.fromLTRB(
            compactNav ? 20 : 26,
            18,
            compactNav ? 20 : 28,
            120,
          ),
          physics: const BouncingScrollPhysics(),
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: switch (activeCat) {
                0 => _buildAppearancePane(context, app),
                1 => _buildWindowShortcutsPane(context, app),
                2 => _buildAudioQualityPane(context, app),
                3 => _buildEffectsEqPane(context, app),
                4 => _buildDesktopLyricsPane(context, app),
                5 => _buildStoragePane(context, app),
                _ => _buildAboutUpdatePane(context, app),
              },
            ),
          ],
        );

        return Column(
          key: const ValueKey('pc_settings_view'),
          children: [
            // Responsive Top Header + Setting Search Input
            Padding(
              padding: EdgeInsets.fromLTRB(
                compactNav ? 20 : 28,
                compactNav ? 18 : 22,
                compactNav ? 20 : 28,
                14,
              ),
              child: compactNav
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '偏好设置',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: ApplePalette.label(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        searchBox,
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '偏好设置',
                                style: TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.6,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '外观质感 · 窗口热键 · 无损解码 · 桌面歌词 · 缓存与更新',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        searchBox,
                      ],
                    ),
            ),
            const AppleHairline(),

            // Narrow: horizontal scrollable category pill strip; Wide: macOS 2-column split!
            if (compactNav) ...[
              SizedBox(
                key: const ValueKey('pc_settings_horizontal_cats'),
                height: 46,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 7,
                  ),
                  itemCount: visibleIndices.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final i = visibleIndices[idx];
                    return AppleGlassPillButton(
                      icon: _cats[i].icon,
                      label: _cats[i].title,
                      accentFill: activeCat == i,
                      height: 32,
                      horizontalPadding: 12,
                      fontSize: 12,
                      onTap: () => setState(() => _cat = i),
                    );
                  },
                ),
              ),
              const AppleHairline(),
              Expanded(child: detailPane),
            ] else
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Left Category Rail
                    SizedBox(
                      width: 204,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 12, 110),
                        children: [
                          for (final i in visibleIndices)
                            _SettingsCategoryBtn(
                              icon: _cats[i].icon,
                              title: _cats[i].title,
                              active: activeCat == i,
                              onTap: () => setState(() => _cat = i),
                            ),
                          if (visibleIndices.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: Text(
                                '未找到匹配设置分类',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Container(width: 0.75, color: ApplePalette.hairline(context)),

                    // Right Detail Settings Pane
                    Expanded(child: detailPane),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildAppearancePane(BuildContext context, MeluneAppState app) {
    final bridge = DesktopWindowBridge.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PaneTitle('外观与质感', '调控 Win11 原生毛玻璃透叠、GPU 液态玻璃折光、动态氛围色与界面语言'),
        _SettingCard(
          children: [
            _ChoiceRow<ThemeMode>(
              title: '明暗外观',
              subtitle: '跟随 Windows 系统深浅主题或手动锁定',
              value: app.themeMode,
              options: const [
                (ThemeMode.system, '跟随系统'),
                (ThemeMode.dark, '深色模式'),
                (ThemeMode.light, '浅色模式'),
              ],
              onChanged: (m) {
                app.setThemeMode(m);
                unawaited(bridge.setDarkMode(m == ThemeMode.dark));
              },
            ),
            const AppleHairline(),
            ValueListenableBuilder<String>(
              valueListenable: bridge.windowBackdropMode,
              builder: (_, mode, _) => _ChoiceRow<String>(
                title: '桌面液态玻璃材质（双引擎）',
                subtitle: 'Win11 DWM 系统硬件毛玻璃与零回读 GPU GLSL 折射棱边自由切换',
                value: mode,
                options: const [
                  ('acrylic', '系统透叠'),
                  ('mica', '云母柔光'),
                  ('album', '专辑液态'),
                  ('solid', '纯净纯色'),
                ],
                onChanged: (m) => unawaited(bridge.setWindowBackdrop(m)),
              ),
            ),
            const AppleHairline(),
            ValueListenableBuilder<bool>(
              valueListenable: bridge.cursorGlassLightEnabled,
              builder: (_, on, _) => _SwitchRow(
                title: '光标液态玻璃追光折射',
                subtitle: '鼠标滑过三栏玻璃岛与播放胶囊边缘时产生柔和 Apple 液态高光追踪（0 Widget 重建）',
                value: on,
                onChanged: (v) => unawaited(bridge.setCursorGlassLightEnabled(v)),
              ),
            ),
            const AppleHairline(),
            ValueListenableBuilder<bool>(
              valueListenable: bridge.dockLyricsStripEnabled,
              builder: (_, on, _) => _SwitchRow(
                title: '底部播放胶囊实时滚动歌词条',
                subtitle: '播放时在底部悬浮胶囊同步显示当前单行歌词，无需展开右侧栏也能一眼看词',
                value: on,
                onChanged: (v) => unawaited(bridge.setDockLyricsStripEnabled(v)),
              ),
            ),
            const AppleHairline(),
            _ChoiceRow<AccentPreference>(
              title: '主题强调色',
              subtitle: '支持实时提取当前歌曲封面主色或锁定经典配色',
              value: app.accentPreference,
              options: const [
                (AccentPreference.dynamicAlbum, '随封面动态'),
                (AccentPreference.moonlitIndigo, '静谧蓝'),
                (AccentPreference.appleRed, '玫瑰红'),
                (AccentPreference.monochrome, '极简黑白'),
              ],
              onChanged: app.setAccentPreference,
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '桌面封面氛围染色',
              subtitle: '顶部无缝氛围层随播放歌曲主色柔和过渡',
              value: app.desktopAmbientTint,
              onChanged: app.setDesktopAmbientTint,
            ),
            const AppleHairline(),
            _ChoiceRow<ColorStyle>(
              title: '氛围饱和强度',
              subtitle: '控制全窗顶部渐变与光晕的浓淡层次',
              value: app.colorStyle,
              options: const [
                (ColorStyle.vivid, '鲜明'),
                (ColorStyle.tinted, '沁润'),
                (ColorStyle.soft, '柔雾'),
                (ColorStyle.monochrome, '极简无色'),
              ],
              onChanged: app.setColorStyle,
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '降低透明度（高对比纯色模式）',
              subtitle: '关闭半透明光学层与弹窗模糊，提升极致清晰度与续航',
              value: app.glassPreset == GlassPreset.off,
              onChanged: (off) =>
                  app.setGlassPreset(off ? GlassPreset.off : GlassPreset.crystal),
            ),
            const AppleHairline(),
            _ChoiceRow<String>(
              title: '界面语言',
              subtitle: '即时切换全局桌面导航与菜单语言',
              value: app.appLanguage,
              options: const [
                ('system', '跟随系统'),
                ('zh-CN', '简体中文'),
                ('zh-TW', '繁體中文'),
                ('en', 'English'),
              ],
              onChanged: app.setAppLanguage,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildWindowShortcutsPane(BuildContext context, MeluneAppState app) {
    final bridge = DesktopWindowBridge.instance;
    const shortcuts = [
      ('Space', '播放 / 暂停当前曲目'),
      ('Ctrl + ← / →', '上一首 / 下一首'),
      ('← / →', '快退 / 快进 5 秒'),
      ('↑ / ↓', '调大 / 调小播放音量'),
      ('M', '快速静音 / 恢复音量'),
      ('L', '收藏 / 取消红心当前歌曲'),
      ('Ctrl + F', '聚焦顶部全局搜索框'),
      ('Ctrl + L', '歌单列表内定位当前播放歌曲'),
      ('Alt + ← / →', '页面历史后退 / 前进'),
      ('F11 / Esc', '切换窗口全屏 / 关闭悬浮浮层'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PaneTitle('窗口与快捷键', '控制 Win32 系统托盘行为、迷你浮窗与全局热键'),
        _SettingCard(
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: bridge.closeToTray,
              builder: (_, toTray, _) => _SwitchRow(
                title: '点击关闭按钮时最小化到系统托盘',
                subtitle: '后台继续无损播放，右键任务栏托盘图标可随时切歌或退出',
                value: toTray,
                onChanged: (v) => unawaited(bridge.setCloseToTray(v)),
              ),
            ),
            const AppleHairline(),
            _ActionRow(
              title: '迷你悬浮播放窗',
              subtitle: '将主窗口收缩为 360px 置顶轻量胶囊窗，适合办公常驻桌面角落',
              buttonLabel: '立即切换迷你窗',
              onTap: () => unawaited(bridge.setMiniMode(true)),
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '默认展开右侧歌词 / 待播面板',
              subtitle: '记住您的侧栏偏好；关闭可获得更宽阔的二栏浏览空间',
              value: widget.pc.inspectorOpen,
              onChanged: widget.pc.setInspectorOpen,
            ),
          ],
        ),
        const SizedBox(height: 18),
        _SettingCard(
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '桌面全局快捷键一览',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
            ),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final sc in shortcuts)
                  SizedBox(
                    width: 320,
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            color: ApplePalette.subtleFill(context),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: ApplePalette.hairline(context),
                              width: 0.7,
                            ),
                          ),
                          child: Text(
                            sc.$1,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            sc.$2,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAudioQualityPane(BuildContext context, MeluneAppState app) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PaneTitle('音频与音质', '设置默认在线串流品质、无缝切歌衔接与响度平衡'),
        _SettingCard(
          children: [
            _ChoiceRow<AudioQuality>(
              title: '默认在线播放音质',
              subtitle: '自动按权益优先解析独立高码率曲目 Hash，无更高档位时平滑降级',
              value: app.preferredQuality,
              options: const [
                (AudioQuality.standard, '标准 128k'),
                (AudioQuality.high320, '高品 320k'),
                (AudioQuality.flac, '无损 FLAC'),
                (AudioQuality.hiRes, 'Hi-Res'),
              ],
              onChanged: app.setPreferredQuality,
            ),
            const AppleHairline(),
            _ChoiceRow<String>(
              title: '切歌平滑过渡',
              subtitle: '在下一首切入时自动执行音量平滑衔接',
              value: app.transitionMode,
              options: const [
                ('off', '关闭'),
                ('gapless', '无缝直切'),
                ('fade', '柔和淡变'),
                ('natural', '自然过渡'),
              ],
              onChanged: app.setTransitionMode,
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '响度平衡（ReplayGain）',
              subtitle: '统一不同专辑母带音量，防止切歌骤响或骤轻',
              value: app.loudnessLeveling,
              onChanged: (v) => app.setLoudnessLeveling(v),
            ),
            const AppleHairline(),
            _ChoiceRow<double>(
              title: '输出前级增益',
              subtitle: '针对高阻抗耳机或低音量曲目适当提升响度储备',
              value: app.outputGainDb,
              options: const [
                (0.0, '0 dB'),
                (2.5, '+2.5 dB'),
                (4.5, '+4.5 dB'),
                (6.0, '+6 dB'),
              ],
              onChanged: app.setOutputGainDb,
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '自动升级 1400px 母带级高清封面',
              subtitle: '播放时自动匹配高分辨率专辑原图用于全屏沉浸舞台',
              value: app.autoMasterCover,
              onChanged: app.setAutoMasterCover,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildEffectsEqPane(BuildContext context, MeluneAppState app) {
    final presets = kEqPresets.take(6).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PaneTitle('音效与均衡', '快速切换 10 段均衡器曲线、云端魔法分轨音效与空间声场'),
        _SettingCard(
          children: [
            _ActionRow(
              title: '完整音效与调音台',
              subtitle: app.activeSongEffectId != 'off'
                  ? '当前已开启云端魔法音效 · 可随时恢复原声或微调 10 段 EQ'
                  : '打开酷狗云端单曲音效、10 段参数均衡器与发烧友 AutoEQ 调音库',
              buttonLabel: '打开调音台',
              onTap: () => showAudioEffectSheet(context),
            ),
            if (app.activeSongEffectId != 'off') ...[
              const AppleHairline(),
              _ActionRow(
                title: '当前云端魔法音效已激活',
                subtitle: '效果编号：${app.activeSongEffectId}',
                buttonLabel: '恢复原声',
                onTap: () => unawaited(app.applySongEffect('off')),
              ),
            ],
            const AppleHairline(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '10 段均衡器快捷预设',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in presets)
                        AppleGlassPillButton(
                          label: p.label,
                          accentFill: app.eqPresetId == p.id,
                          height: 32,
                          horizontalPadding: 13,
                          fontSize: 12,
                          onTap: () => app.applyEqPreset(p),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDesktopLyricsPane(BuildContext context, MeluneAppState app) {
    final bridge = DesktopWindowBridge.instance;
    final accentArgb = ApplePalette.accent(context).toARGB32();
    final curLine = app.liveLyricNotifier.value.isNotEmpty
        ? app.liveLyricNotifier.value
        : (app.currentSong?.title ?? '弥音 · MELUNE');
    final subLine = app.currentSong?.artist ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PaneTitle('桌面与任务栏歌词', '配置 Windows 任务栏左侧 KRC 逐字歌词、独立悬浮歌词与排版净化'),
        _SettingCard(
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: bridge.taskbarLyricsVisible,
              builder: (_, vis, _) => _SwitchRow(
                title: '开启 Windows 任务栏歌词（默认左侧空白区）',
                subtitle: '精准贴合 Windows 11 居中任务栏左侧，支持 KRC 逐字高亮、深浅色自适应与悬停迷你播控',
                value: vis,
                onChanged: (next) => unawaited(
                  bridge.setTaskbarLyrics(
                    visible: next,
                    line: curLine,
                    subLine: subLine,
                    isPlaying: app.isPlaying,
                    accentArgb: accentArgb,
                    persistPrefs: true,
                  ),
                ),
              ),
            ),
            const AppleHairline(),
            ValueListenableBuilder<String>(
              valueListenable: bridge.taskbarLyricsPosition,
              builder: (_, pos, _) => _ChoiceRow<String>(
                title: '任务栏歌词停靠位置',
                subtitle: 'Windows 11 居中任务栏推荐选择「左侧」充分利用左侧空白区',
                value: pos,
                options: const [
                  ('left', '左侧'),
                  ('center', '居中'),
                  ('right', '右侧'),
                ],
                onChanged: (v) => unawaited(
                  bridge.setTaskbarLyrics(
                    position: v,
                    line: curLine,
                    subLine: subLine,
                    isPlaying: app.isPlaying,
                    accentArgb: accentArgb,
                    persistPrefs: true,
                  ),
                ),
              ),
            ),
            const AppleHairline(),
            ValueListenableBuilder<int>(
              valueListenable: bridge.taskbarLyricsWidth,
              builder: (_, w, _) => _ChoiceRow<int>(
                title: '任务栏歌词显示宽度',
                subtitle: '超出宽度时自动跟随歌词进度平滑滚动',
                value: w,
                options: const [
                  (260, '紧凑'),
                  (340, '标准'),
                  (440, '宽幅'),
                  (520, '超宽'),
                ],
                onChanged: (v) => unawaited(
                  bridge.setTaskbarLyrics(
                    width: v,
                    line: curLine,
                    subLine: subLine,
                    isPlaying: app.isPlaying,
                    accentArgb: accentArgb,
                    persistPrefs: true,
                  ),
                ),
              ),
            ),
            const AppleHairline(),
            ValueListenableBuilder<bool>(
              valueListenable: bridge.taskbarLyricsDualLine,
              builder: (_, dual, _) => _SwitchRow(
                title: '任务栏歌词双行模式（含译文/歌手）',
                subtitle: '关闭后改为更大的单行居中高亮展示',
                value: dual,
                onChanged: (v) => unawaited(
                  bridge.setTaskbarLyrics(
                    dualLine: v,
                    line: curLine,
                    subLine: subLine,
                    isPlaying: app.isPlaying,
                    accentArgb: accentArgb,
                    persistPrefs: true,
                  ),
                ),
              ),
            ),
            const AppleHairline(),
            ValueListenableBuilder<bool>(
              valueListenable: bridge.taskbarLyricsLocked,
              builder: (_, locked, _) => _SwitchRow(
                title: '锁定任务栏歌词（鼠标完全穿透）',
                subtitle: '关闭悬停播控浮层，彻底防止误触点击',
                value: locked,
                onChanged: (v) => unawaited(
                  bridge.setTaskbarLyrics(
                    locked: v,
                    line: curLine,
                    subLine: subLine,
                    isPlaying: app.isPlaying,
                    accentArgb: accentArgb,
                    persistPrefs: true,
                  ),
                ),
              ),
            ),
            const AppleHairline(),
            ValueListenableBuilder<bool>(
              valueListenable: bridge.taskbarLyricsAutoHideFullscreen,
              builder: (_, autoHide, _) => _SwitchRow(
                title: '全屏应用 / 游戏时自动隐藏任务栏歌词',
                subtitle: '检测 Windows 全屏独占或演示模式并自动避让，退出全屏后即时恢复',
                value: autoHide,
                onChanged: (v) => unawaited(
                  bridge.setTaskbarLyrics(
                    autoHideFullscreen: v,
                    line: curLine,
                    subLine: subLine,
                    isPlaying: app.isPlaying,
                    accentArgb: accentArgb,
                    persistPrefs: true,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _SettingCard(
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: bridge.desktopLyricsVisible,
              builder: (_, vis, _) => _SwitchRow(
                title: '开启桌面悬浮歌词（Win32 GDI+ 独立浮窗）',
                subtitle: '始终浮于桌面顶层显示实时歌词，支持鼠标拖拽与一键锁定防误触',
                value: vis,
                onChanged: (next) => unawaited(
                  bridge.setDesktopLyrics(
                    visible: next,
                    line: curLine,
                    subLine: subLine,
                    accentArgb: accentArgb,
                  ),
                ),
              ),
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '显示外语歌词中文翻译',
              subtitle: '日/英/韩等双语曲目自动展示内嵌译文行',
              value: app.showTranslation,
              onChanged: (_) => app.toggleTranslation(),
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '显示日/韩语罗马音注音',
              subtitle: '支持 KRC 逐字罗马音跟唱',
              value: app.showRomanization,
              onChanged: (_) => app.toggleRomanization(),
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '智能净化歌词开头制作人/词曲杂项行',
              subtitle: '自动过滤作词、作曲、编曲、混音等非演唱文本',
              value: app.hideCreditsLines,
              onChanged: (_) => app.toggleHideCredits(),
            ),
            const AppleHairline(),
            _ChoiceRow<double>(
              title: '歌词字号比例',
              subtitle: '同步作用于右侧歌词栏与全屏沉浸舞台',
              value: app.lyricFontScale,
              options: const [
                (0.88, '紧凑'),
                (1.0, '标准'),
                (1.15, '大字'),
              ],
              onChanged: app.setLyricFontScale,
            ),
            const AppleHairline(),
            _ActionRow(
              title: '歌词工坊与时间轴偏移微调',
              subtitle: '自定义字体、对齐方式、景深虚化与单曲毫秒级偏移校正',
              buttonLabel: '打开歌词工坊',
              onTap: () => showLyricWorkshopSheet(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStoragePane(BuildContext context, MeluneAppState app) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PaneTitle('存储与缓存', '管理桌面本地音频缓存、歌单快照及多端云同步'),
        _SettingCard(
          children: [
            _ActionRow(
              title: '音频播放缓存',
              subtitle: '当前已占用 ${_fmtBytes(_cacheUsedBytes)} · 歌单元数据快照 ${_fmtBytes(_snapshotBytes)}',
              buttonLabel: '清理缓存',
              onTap: () async {
                await MeluneNativePlayer.instance.clearAudioCache();
                await _loadStorageStats();
                app.showToast('已清理音频缓存');
              },
            ),
            const AppleHairline(),
            _ActionRow(
              title: '本地无损音乐库',
              subtitle: '已扫描 ${app.localSongs.length} 首本机 FLAC / WAV / MP3 曲目，并可共享至弥音接力 NAS',
              buttonLabel: '前往本地音乐',
              onTap: () => widget.pc.goTo(PcRouteKind.local),
            ),
            const AppleHairline(),
            _ActionRow(
              title: 'WebDAV 跨端云同步',
              subtitle: '通过坚果云 / Alist / Nextcloud 双向同步本地歌单、设置与听歌统计',
              buttonLabel: '前往同步中心',
              onTap: () => widget.pc.goTo(PcRouteKind.connect),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAboutUpdatePane(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    final bridge = DesktopWindowBridge.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PaneTitle('关于与更新', '检查新版安装包、配置国内镜像通道与查阅 GPL-3.0 开源合规声明'),
        _SettingCard(
          children: [
            Row(
              children: [
                const MeluneBrandMark(size: 52),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '弥音 · MELUNE',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'v${OtaUpdateService.currentVersion}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '纯粹、静谧、跨端无损的原生高帧率音乐播放器 · GNU GPL-3.0 永久免费开源',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.arrow_clockwise,
                  label: _checkingOta ? '检查中…' : '检查更新',
                  accentFill: true,
                  height: 36,
                  horizontalPadding: 15,
                  fontSize: 12.5,
                  onTap: () {
                    if (!_checkingOta) unawaited(_checkUpdates(app));
                  },
                ),
              ],
            ),
            if (_otaMsg.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ApplePalette.subtleFill(context),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _otaMsg,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    if (_otaHasUpdate && _otaRelease != null)
                      AppleGlassPillButton(
                        label: '前往下载 ${_otaRelease!.tagName}',
                        accentFill: true,
                        height: 30,
                        horizontalPadding: 12,
                        fontSize: 11.5,
                        onTap: () => unawaited(
                          bridge.openExternalUrl(_otaRelease!.htmlUrl),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            const AppleHairline(),
            _ChoiceRow<String>(
              title: '更新通道',
              subtitle: '测试版可抢先体验最新桌面端与跨端接力特性',
              value: app.updateChannel,
              options: const [
                ('stable', '正式版'),
                ('beta', '测试版'),
              ],
              onChanged: app.setUpdateChannel,
            ),
            const AppleHairline(),
            _ChoiceRow<String>(
              title: '更新加速方式',
              subtitle: '国内网络推荐使用 7 节点并发镜像自动竞速',
              value: app.updateMirrorMode,
              options: const [
                ('auto', '国内镜像自动加速'),
                ('direct', 'GitHub 直连'),
              ],
              onChanged: app.setUpdateMirrorMode,
            ),
            const AppleHairline(),
            _SwitchRow(
              title: '启动时自动静默检查更新',
              subtitle: '发现新版时在应用内弹出更新提示',
              value: app.autoCheckUpdate,
              onChanged: app.setAutoCheckUpdate,
            ),
            const AppleHairline(),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                AppleGlassPillButton(
                  icon: CupertinoIcons.star_fill,
                  label: 'GitHub 仓库点 Star',
                  height: 34,
                  horizontalPadding: 14,
                  fontSize: 12,
                  onTap: () => unawaited(
                    bridge.openExternalUrl('https://github.com/HaydenXue/puretone'),
                  ),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.globe,
                  label: '官方网站 melune.eu.cc',
                  height: 34,
                  horizontalPadding: 14,
                  fontSize: 12,
                  onTap: () => unawaited(
                    bridge.openExternalUrl('https://melune.eu.cc'),
                  ),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.doc_text,
                  label: _showCompliance ? '收起免责与合规声明' : '开源合规与免责声明',
                  height: 34,
                  horizontalPadding: 14,
                  fontSize: 12,
                  onTap: () => setState(() => _showCompliance = !_showCompliance),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.doc_on_doc,
                  label: '复制 QQ 交流群 (1136216873)',
                  height: 34,
                  horizontalPadding: 14,
                  fontSize: 12,
                  onTap: () {
                    Clipboard.setData(const ClipboardData(text: '1136216873'));
                    app.showToast('已复制 QQ 交流群号 1136216873');
                  },
                ),
              ],
            ),
            if (_showCompliance) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ApplePalette.subtleFill(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppleSurfaceTokens.softBorder(context),
                    width: 0.75,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < kMeluneComplianceClauses.length; i++) ...[
                      if (i > 0) const SizedBox(height: 11),
                      Text(
                        kMeluneComplianceClauses[i].title,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        kMeluneComplianceClauses[i].body,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.55,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _SettingsCategoryBtn extends StatefulWidget {
  const _SettingsCategoryBtn({
    required this.icon,
    required this.title,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_SettingsCategoryBtn> createState() => _SettingsCategoryBtnState();
}

class _SettingsCategoryBtnState extends State<_SettingsCategoryBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: PcPrismMotion.micro,
          curve: PcPrismMotion.easeApple,
          height: 36,
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: widget.active
                ? accent.withValues(alpha: dark ? 0.22 : 0.14)
                : (_hovered
                    ? (dark ? const Color(0x14FFFFFF) : const Color(0x0D0B0D14))
                    : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: widget.active
                  ? accent.withValues(alpha: dark ? 0.32 : 0.24)
                  : const Color(0x00000000),
              width: 0.75,
            ),
          ),
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 15.5,
                color: widget.active
                    ? accent
                    : ApplePalette.secondaryLabel(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: widget.active ? FontWeight.w700 : FontWeight.w500,
                    color: widget.active
                        ? accent
                        : ApplePalette.label(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaneTitle extends StatelessWidget {
  const _PaneTitle(this.title, this.subtitle);
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12.5,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingCard extends StatelessWidget {
  const _SettingCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: dark ? const Color(0x12FFFFFF) : const Color(0xBAFFFFFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: dark ? const Color(0x1DFFFFFF) : const Color(0x180B0D14),
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => onChanged(!value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 42,
                height: 24,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: value
                      ? accent
                      : (dark ? const Color(0x2AFFFFFF) : const Color(0x260B0D14)),
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 19,
                  height: 19,
                  decoration: const BoxDecoration(
                    color: Color(0xFFFFFFFF),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              color: dark ? const Color(0x16FFFFFF) : const Color(0x0E0B0D14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final opt in options)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => onChanged(opt.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: value == opt.$1
                              ? (dark
                                  ? const Color(0x32FFFFFF)
                                  : const Color(0xFFFFFFFF))
                              : const Color(0x00000000),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          opt.$2,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: value == opt.$1
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: value == opt.$1
                                ? ApplePalette.label(context)
                                : ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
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

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.title,
    required this.subtitle,
    required this.buttonLabel,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String buttonLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          AppleGlassPillButton(
            label: buttonLabel,
            height: 32,
            horizontalPadding: 13,
            fontSize: 12,
            onTap: onTap,
          ),
        ],
      ),
    );
  }
}
