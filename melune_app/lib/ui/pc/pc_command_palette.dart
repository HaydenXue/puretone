import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:prism_ui/prism_ui.dart';

class _SpotlightEntry {
  const _SpotlightEntry({
    required this.category,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onExecute,
    this.badge,
  });

  final String category;
  final String title;
  final String subtitle;
  final IconData icon;
  final String? badge;
  final VoidCallback onExecute;
}

/// Global Apple Spotlight-inspired Liquid Glass Command Palette (`Ctrl + K`):
/// Instant 0ms keyboard-first search across songs, playlists, installed plugins,
/// settings panes, taskbar/desktop lyrics toggles, audio quality & glass modes!
class PcCommandPaletteOverlay extends StatefulWidget {
  const PcCommandPaletteOverlay({
    super.key,
    required this.pc,
    required this.onDismiss,
  });

  final PcWorkspaceState pc;
  final VoidCallback onDismiss;

  @override
  State<PcCommandPaletteOverlay> createState() =>
      _PcCommandPaletteOverlayState();
}

class _PcCommandPaletteOverlayState extends State<PcCommandPaletteOverlay>
    with SingleTickerProviderStateMixin {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  late final AnimationController _revealCtrl = AnimationController(
    vsync: this,
    duration: PcPrismMotion.popover,
  )..forward();
  late final Animation<double> _revealCurve = CurvedAnimation(
    parent: _revealCtrl,
    curve: PcPrismMotion.springPop,
  );
  late final Animation<double> _revealScale = Tween<double>(
    begin: 0.96,
    end: 1.0,
  ).animate(_revealCurve);
  String _query = '';
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _revealCtrl.dispose();
    _ctrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  List<_SpotlightEntry> _buildEntries(
    BuildContext context,
    MeluneAppState app,
  ) {
    final bridge = DesktopWindowBridge.instance;
    final dark = ApplePalette.isDark(context);
    final q = _query.trim().toLowerCase();

    final all = <_SpotlightEntry>[
      // 1. High-frequency Desktop Commands
      _SpotlightEntry(
        category: '快捷指令',
        title: bridge.taskbarLyricsVisible.value
            ? '关闭 Windows 任务栏左侧歌词'
            : '开启 Windows 任务栏左侧歌词',
        subtitle: '在 Windows 11 任务栏左侧空白区显示 KRC 逐字高亮歌词与悬停播控',
        icon: CupertinoIcons.text_quote,
        badge: '任务栏歌词',
        onExecute: () {
          final next = !bridge.taskbarLyricsVisible.value;
          unawaited(
            bridge.setTaskbarLyrics(
              visible: next,
              line: app.liveLyricNotifier.value.isNotEmpty
                  ? app.liveLyricNotifier.value
                  : (app.currentSong?.title ?? '弥音 · MELUNE'),
              subLine: app.currentSong?.artist ?? '',
              isPlaying: app.isPlaying,
              accentArgb: ApplePalette.accent(context).toARGB32(),
              persistPrefs: true,
            ),
          );
          app.showToast(next ? '已开启 Windows 任务栏左侧歌词' : '已关闭任务栏歌词');
        },
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: bridge.desktopLyricsVisible.value ? '关闭桌面悬浮歌词' : '开启桌面悬浮歌词',
        subtitle: '原生 GDI+ 分层透明悬浮窗，支持拖拽定位与点击穿透锁定',
        icon: CupertinoIcons.captions_bubble_fill,
        badge: '悬浮歌词',
        onExecute: () {
          final next = !bridge.desktopLyricsVisible.value;
          unawaited(
            bridge.setDesktopLyrics(
              visible: next,
              line: app.liveLyricNotifier.value.isNotEmpty
                  ? app.liveLyricNotifier.value
                  : (app.currentSong?.title ?? '弥音 · MELUNE'),
              subLine: app.currentSong?.artist ?? '',
              accentArgb: ApplePalette.accent(context).toARGB32(),
            ),
          );
        },
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: '切换桌面液态玻璃材质',
        subtitle: '在「系统毛玻璃透叠 / 专辑液态玻璃 / 纯色」间循环切换',
        icon: CupertinoIcons.sparkles,
        badge: bridge.windowBackdropMode.value.toUpperCase(),
        onExecute: () {
          const order = ['acrylic', 'album', 'solid'];
          final idx = order.indexOf(bridge.windowBackdropMode.value);
          final next = order[(idx + 1) % order.length];
          unawaited(bridge.setWindowBackdrop(next));
          final label = switch (next) {
            'acrylic' => '系统毛玻璃透叠 (Win11 DWM)',
            'album' => '专辑液态玻璃',
            _ => '纯净纯色',
          };
          app.showToast('液态玻璃已切换为：$label');
        },
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: dark ? '切换浅色冰川液态外观' : '切换深色暗夜液态外观',
        subtitle: '同步切换 Win32 标题栏深浅色与全站液态玻璃光照',
        icon: dark ? CupertinoIcons.sun_max_fill : CupertinoIcons.moon_fill,
        onExecute: () {
          final next = dark ? ThemeMode.light : ThemeMode.dark;
          app.setThemeMode(next);
          unawaited(bridge.setDarkMode(next == ThemeMode.dark));
        },
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: '展开沉浸全屏影院',
        subtitle: '双栏 / 纯歌词 / 黑胶 / 3D 画廊 / 时钟 / 画墙 6 种模式',
        icon: CupertinoIcons.arrow_up_left_arrow_down_right,
        onExecute: () {
          if (app.currentSong != null) widget.pc.setImmersiveOpen(true);
        },
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: '打开迷你悬浮播放小窗 (Mini-Player)',
        subtitle: '小巧液态玻璃封面卡片 + 实时歌词 + 悬停播控',
        icon: CupertinoIcons.macwindow,
        onExecute: () => unawaited(bridge.setMiniMode(true)),
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: '切换音质为无损 FLAC',
        subtitle: '优先请求母带 / 无损原码音频直连播放',
        icon: CupertinoIcons.waveform,
        onExecute: () => app.setPreferredQuality(AudioQuality.flac),
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: '进入弥音接力 2.0',
        subtitle: '局域网手机 / 平板 / TV 跨端一键推歌与遥控',
        icon: CupertinoIcons.link,
        onExecute: () => widget.pc.goTo(PcRouteKind.connect),
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: '打开扩展插件中心',
        subtitle: '管理已安装插件、订阅社区源与本地导入扩展包',
        icon: CupertinoIcons.cube_box_fill,
        onExecute: () => widget.pc.goTo(PcRouteKind.plugins),
      ),
      _SpotlightEntry(
        category: '快捷指令',
        title: '打开偏好设置',
        subtitle: '外观质感、桌面与任务栏歌词、音质音效与更新通道',
        icon: CupertinoIcons.gear_solid,
        onExecute: () => widget.pc.goTo(PcRouteKind.settings),
      ),

      // 2. Installed Plugins (direct full-canvas page launch!)
      for (final p in app.pluginHub.installed)
        _SpotlightEntry(
          category: '已装扩展',
          title: p.manifest.name,
          subtitle: p.manifest.description.isNotEmpty
              ? p.manifest.description
              : '打开扩展专属页面 · v${p.manifest.version}',
          icon: resolvePluginVisual(p.manifest).icon,
          badge: p.enabled ? '插件页' : '已停用',
          onExecute: () => widget.pc.openPluginPage(p.manifest.id),
        ),

      // 3. User Playlists
      for (final pl in app.userPlaylists.take(16))
        _SpotlightEntry(
          category: '我的歌单',
          title: pl.isFavorite ? '我喜欢的音乐' : pl.name,
          subtitle: '${pl.songCount} 首曲目 · 0ms 本地快照秒开',
          icon: pl.isFavorite
              ? CupertinoIcons.heart_fill
              : CupertinoIcons.music_note_list,
          onExecute: () => widget.pc.openPlaylist(pl),
        ),

      // 4. Recent & Cached Tracks
      for (final s in app.recentPlays.take(12))
        _SpotlightEntry(
          category: '最近播放',
          title: s.title,
          subtitle: s.album.isNotEmpty ? '${s.artist} · ${s.album}' : s.artist,
          icon: CupertinoIcons.play_circle_fill,
          onExecute: () => unawaited(app.playQueue([s, ...app.recentPlays.where((x) => x.id != s.id)], 0)),
        ),
    ];

    if (q.isEmpty) return all.take(10).toList();

    final matched = all
        .where(
          (e) =>
              e.title.toLowerCase().contains(q) ||
              e.subtitle.toLowerCase().contains(q) ||
              e.category.toLowerCase().contains(q) ||
              (e.badge?.toLowerCase().contains(q) ?? false),
        )
        .take(12)
        .toList();

    // Always append direct online search shortcut for any non-empty query!
    matched.add(
      _SpotlightEntry(
        category: '在线曲库搜索',
        title: '搜索「${_query.trim()}」',
        subtitle: '立即在全网曲库检索歌曲、歌手、专辑与歌单',
        icon: CupertinoIcons.search,
        badge: 'Enter',
        onExecute: () {
          final kw = _query.trim();
          app.recordSearchHistory(kw);
          widget.pc.openSearch(kw);
        },
      ),
    );
    return matched;
  }

  void _runEntry(_SpotlightEntry entry) {
    widget.onDismiss();
    entry.onExecute();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final entries = _buildEntries(context, app);
    if (_selected >= entries.length) {
      _selected = entries.isEmpty ? 0 : entries.length - 1;
    }

    return Stack(
      key: const ValueKey('pc_command_palette'),
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onDismiss,
          child: ColoredBox(
            color: dark ? const Color(0x7804060C) : const Color(0x400B0D14),
          ),
        ),
        Align(
          alignment: const Alignment(0, -0.32),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 590, maxHeight: 490),
              child: FadeTransition(
                opacity: _revealCurve,
                child: ScaleTransition(
                  scale: _revealScale,
                  child: Focus(
                  onKeyEvent: (_, ev) {
                    if (ev is! KeyDownEvent && ev is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (ev.logicalKey == LogicalKeyboardKey.escape) {
                      widget.onDismiss();
                      return KeyEventResult.handled;
                    }
                    if (ev.logicalKey == LogicalKeyboardKey.arrowDown &&
                        entries.isNotEmpty) {
                      setState(() => _selected = (_selected + 1) % entries.length);
                      return KeyEventResult.handled;
                    }
                    if (ev.logicalKey == LogicalKeyboardKey.arrowUp &&
                        entries.isNotEmpty) {
                      setState(
                        () => _selected =
                            (_selected - 1 + entries.length) % entries.length,
                      );
                      return KeyEventResult.handled;
                    }
                    if ((ev.logicalKey == LogicalKeyboardKey.enter ||
                            ev.logicalKey == LogicalKeyboardKey.numpadEnter) &&
                        entries.isNotEmpty) {
                      _runEntry(entries[_selected]);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: PcGlassSurface(
                    borderRadius: 22,
                    blurSigma: 0,
                    backgroundColor: dark
                        ? const Color(0xF0131724)
                        : const Color(0xF5FFFFFF),
                    borderColor: dark
                        ? const Color(0x36FFFFFF)
                        : const Color(0xA8FFFFFF),
                    shadows: [
                      BoxShadow(
                        color: const Color(0xFF000000)
                            .withValues(alpha: dark ? 0.44 : 0.16),
                        blurRadius: 22,
                        offset: const Offset(0, 12),
                      ),
                    ],
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Search Input Bar
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 16, 12),
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.search,
                                size: 18,
                                color: accent,
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    if (_query.isEmpty)
                                      IgnorePointer(
                                        child: Text(
                                          '输入歌曲、歌单、插件或指令（如「任务栏歌词」「液态玻璃」）…',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: ApplePalette.tertiaryLabel(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                    EditableText(
                                      key: const ValueKey(
                                        'pc_command_palette_input',
                                      ),
                                      controller: _ctrl,
                                      focusNode: _inputFocus,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: ApplePalette.label(context),
                                      ),
                                      cursorColor: accent,
                                      backgroundCursorColor:
                                          const Color(0x00000000),
                                      onChanged: (v) => setState(() {
                                        _query = v;
                                        _selected = 0;
                                      }),
                                      onSubmitted: (_) {
                                        if (entries.isNotEmpty) {
                                          _runEntry(entries[_selected]);
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: ApplePalette.subtleFill(context),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'ESC',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.tertiaryLabel(context),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const AppleHairline(),
                        // Results List
                        Flexible(
                          child: ListView.builder(
                            shrinkWrap: true,
                            padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                            itemCount: entries.length,
                            itemBuilder: (_, idx) {
                              final item = entries[idx];
                              final active = idx == _selected;
                              return MouseRegion(
                                cursor: SystemMouseCursors.click,
                                onEnter: (_) => setState(() => _selected = idx),
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _runEntry(item),
                                  child: AnimatedContainer(
                                    duration: PcPrismMotion.press,
                                    curve: PcPrismMotion.easeApple,
                                    margin:
                                        const EdgeInsets.symmetric(vertical: 1.5),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 9,
                                    ),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? accent.withValues(
                                              alpha: dark ? 0.22 : 0.13,
                                            )
                                          : const Color(0x00000000),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: active
                                            ? accent.withValues(
                                                alpha: dark ? 0.36 : 0.26,
                                              )
                                            : const Color(0x00000000),
                                        width: 0.75,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 30,
                                          height: 30,
                                          decoration: BoxDecoration(
                                            color: active
                                                ? accent.withValues(
                                                    alpha: dark ? 0.28 : 0.18,
                                                  )
                                                : ApplePalette.subtleFill(
                                                    context,
                                                  ),
                                            borderRadius:
                                                BorderRadius.circular(8.5),
                                          ),
                                          alignment: Alignment.center,
                                          child: Icon(
                                            item.icon,
                                            size: 15,
                                            color: active
                                                ? accent
                                                : ApplePalette.secondaryLabel(
                                                    context,
                                                  ),
                                          ),
                                        ),
                                        const SizedBox(width: 11),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                item.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: ApplePalette.label(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                item.subtitle,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: ApplePalette
                                                      .secondaryLabel(context),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ApplePalette.subtleFill(
                                              context,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            item.badge ?? item.category,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: active
                                                  ? accent
                                                  : ApplePalette.tertiaryLabel(
                                                      context,
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
