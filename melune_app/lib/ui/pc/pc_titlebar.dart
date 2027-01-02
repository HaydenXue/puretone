import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 1:1 Flutter native port of original MELUNE PC `DesktopTitlebar.vue` (46px frameless bar):
/// - Drag anywhere on empty space to move native Win32 window; double-click toggles maximize
/// - Left: BrandMark + 弥音 + Version Pill + Sidebar Collapse + Back / Forward history buttons
/// - Center: 360px Liquid Glass inline Search Pill with live suggestion trigger
/// - Right: MiniPlayer toggle + Dark/Light toggle + Liquid Glass Account Capsule + Win32 Min/Max/Close
class PcTitlebar extends StatefulWidget {
  const PcTitlebar({
    super.key,
    required this.pc,
    required this.searchController,
    required this.searchFocusNode,
    required this.onSuggestionsChanged,
  });

  final PcWorkspaceState pc;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final ValueChanged<List<String>> onSuggestionsChanged;

  @override
  State<PcTitlebar> createState() => _PcTitlebarState();
}

class _PcTitlebarState extends State<PcTitlebar> {
  Timer? _suggestDebounce;

  @override
  void initState() {
    super.initState();
    widget.searchFocusNode.addListener(_onFocusChange);
    widget.searchController.addListener(_onTextChange);
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    widget.searchFocusNode.removeListener(_onFocusChange);
    widget.searchController.removeListener(_onTextChange);
    super.dispose();
  }

  void _onFocusChange() {
    if (widget.searchFocusNode.hasFocus) {
      if (widget.pc.activePopover != PcPopoverKind.searchSuggest) {
        widget.pc.togglePopover(PcPopoverKind.searchSuggest);
      }
    }
  }

  void _onTextChange() {
    if (mounted) setState(() {});
    final kw = widget.searchController.text.trim();
    _suggestDebounce?.cancel();
    if (kw.isEmpty) {
      widget.onSuggestionsChanged(const []);
      return;
    }
    _suggestDebounce = Timer(const Duration(milliseconds: 200), () async {
      final list = await KugouApi.instance.getSearchSuggest(kw);
      if (mounted && widget.searchController.text.trim() == kw) {
        widget.onSuggestionsChanged(list);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final bridge = DesktopWindowBridge.instance;
    final hasQuery = widget.searchController.text.trim().isNotEmpty;
    final narrowWin = MediaQuery.sizeOf(context).width < 960;

    return SizedBox(
      key: const ValueKey('pc_titlebar'),
      height: 46,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Background-only drag & double-click maximize layer so child buttons NEVER
          // enter Flutter's 300ms DoubleTapGestureRecognizer delay arena (0ms click response!)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => unawaited(bridge.startDrag()),
              onDoubleTap: () => unawaited(bridge.toggleMaximize()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 10, 0),
            child: Row(
            children: [
              // LEFT: Brand + Version Pill + Sidebar Toggle + History Back/Forward
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => widget.pc.goTo(PcRouteKind.home),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MeluneBrandMark(size: 22),
                      const SizedBox(width: 8),
                      Text(
                        context.tr('app.name', '弥音'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              _TitlebarIconButton(
                icon: CupertinoIcons.sidebar_left,
                active: !widget.pc.sidebarCollapsed,
                tooltip: '折叠/展开侧边栏',
                onTap: widget.pc.toggleSidebar,
              ),
              const SizedBox(width: 4),
              _TitlebarIconButton(
                icon: CupertinoIcons.chevron_back,
                enabled: widget.pc.canGoBack,
                tooltip: '后退',
                onTap: widget.pc.goBack,
              ),
              _TitlebarIconButton(
                icon: CupertinoIcons.chevron_forward,
                enabled: widget.pc.canGoForward,
                tooltip: '前进',
                onTap: widget.pc.goForward,
              ),

              const SizedBox(width: 10),
              const Spacer(),

              // CENTER: Responsive Floating Glass Search Pill (shrinks cleanly down to 140px on narrow windows)
              Flexible(
                flex: 3,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 368, minWidth: 136),
                  child: SizedBox(
                    height: 32,
                    child: AnimatedContainer(
                      duration: PcPrismMotion.micro,
                      curve: PcPrismMotion.easeApple,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: widget.searchFocusNode.hasFocus
                            ? (dark ? const Color(0x26FFFFFF) : const Color(0xEEFFFFFF))
                            : (dark ? const Color(0x18FFFFFF) : const Color(0xBEFFFFFF)),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: widget.searchFocusNode.hasFocus
                              ? accent.withValues(alpha: 0.72)
                              : (dark ? const Color(0x24FFFFFF) : const Color(0x88FFFFFF)),
                          width: widget.searchFocusNode.hasFocus ? 1.1 : 0.85,
                        ),
                        boxShadow: widget.searchFocusNode.hasFocus
                            ? [
                                BoxShadow(
                                  color: accent.withValues(alpha: dark ? 0.24 : 0.14),
                                  blurRadius: 14,
                                  spreadRadius: -2,
                                ),
                              ]
                            : null,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            CupertinoIcons.search,
                            size: 14,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                if (!hasQuery)
                                  IgnorePointer(
                                    child: Text(
                                      narrowWin
                                          ? context.tr('pc.searchShort', '搜索音乐…')
                                          : context.tr(
                                              'pc.searchPlaceholder',
                                              '搜索歌曲、歌手、专辑或歌单… (Ctrl+F)',
                                            ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: ApplePalette.tertiaryLabel(context),
                                      ),
                                    ),
                                  ),
                                EditableText(
                                  controller: widget.searchController,
                                  focusNode: widget.searchFocusNode,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: ApplePalette.label(context),
                                  ),
                                  cursorColor: accent,
                                  backgroundCursorColor: const Color(0x00000000),
                                  onSubmitted: (q) {
                                    final clean = q.trim();
                                    if (clean.isEmpty) return;
                                    widget.searchFocusNode.unfocus();
                                    app.recordSearchHistory(clean);
                                    widget.pc.openSearch(clean);
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (hasQuery)
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () {
                                  widget.searchController.clear();
                                  widget.onSuggestionsChanged(const []);
                                },
                                child: Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  size: 14,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            )
                          else if (!narrowWin)
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                key: const ValueKey('pc_titlebar_spotlight_btn'),
                                onTap: widget.pc.toggleCommandPalette,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: dark
                                        ? const Color(0x1CFFFFFF)
                                        : const Color(0x120B0D14),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: dark
                                          ? const Color(0x1EFFFFFF)
                                          : const Color(0x120B0D14),
                                      width: 0.6,
                                    ),
                                  ),
                                  child: Text(
                                    'Ctrl K',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.tertiaryLabel(context),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              const Spacer(),
              const SizedBox(width: 8),

              // RIGHT: Inspector Toggle + MiniMode + Theme Toggle + Account Glass Capsule + Win32 Window Controls
              _TitlebarIconButton(
                icon: CupertinoIcons.sidebar_right,
                active: widget.pc.inspectorOpen,
                tooltip: widget.pc.inspectorOpen ? '收起右侧歌词/待播栏' : '展开右侧歌词/待播栏',
                onTap: () => widget.pc.setInspectorOpen(!widget.pc.inspectorOpen),
              ),
              const SizedBox(width: 2),
              _TitlebarIconButton(
                icon: CupertinoIcons.macwindow,
                tooltip: '迷你悬浮播放窗',
                onTap: () => unawaited(bridge.setMiniMode(true)),
              ),
              const SizedBox(width: 2),
              _TitlebarIconButton(
                icon: dark ? CupertinoIcons.sun_max_fill : CupertinoIcons.moon_fill,
                tooltip: dark ? '切换浅色外观' : '切换深色外观',
                onTap: () {
                  final next = dark ? ThemeMode.light : ThemeMode.dark;
                  app.setThemeMode(next);
                  unawaited(bridge.setDarkMode(next == ThemeMode.dark));
                },
              ),
              const SizedBox(width: 6),

              // Liquid Glass Account Capsule (isolated to overlayRevision for 0ms clicks!)
              ValueListenableBuilder<int>(
                valueListenable: widget.pc.overlayRevision,
                builder: (_, _, _) => _TitlebarAccountCapsule(
                  active: widget.pc.activePopover == PcPopoverKind.account,
                  avatarUrl: app.account?.avatarUrl ?? '',
                  nickname: app.isLoggedIn ? app.account!.nickname : '登录酷狗',
                  compact: narrowWin,
                  onTap: () => widget.pc.togglePopover(PcPopoverKind.account),
                ),
              ),

              const SizedBox(width: 10),
              Container(
                width: 1,
                height: 16,
                color: ApplePalette.hairline(context),
              ),
              const SizedBox(width: 6),

              // Win32 Native Window Controls (Min / Max / Red-hover Close)
              _WinControlBtn(
                icon: CupertinoIcons.minus,
                onTap: () => unawaited(bridge.minimize()),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: bridge.isMaximized,
                builder: (_, maxed, _) => _WinControlBtn(
                  icon: maxed
                      ? CupertinoIcons.rectangle_on_rectangle
                      : CupertinoIcons.square,
                  iconSize: 12,
                  onTap: () => unawaited(bridge.toggleMaximize()),
                ),
              ),
              _WinControlBtn(
                icon: CupertinoIcons.xmark,
                isClose: true,
                onTap: () => unawaited(bridge.closeWindow()),
              ),
            ],
          ),
        ),
        ],
      ),
    );
  }
}

class _TitlebarIconButton extends StatefulWidget {
  const _TitlebarIconButton({
    required this.icon,
    required this.onTap,
    this.active = false,
    this.enabled = true,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final bool enabled;
  final String? tooltip;

  @override
  State<_TitlebarIconButton> createState() => _TitlebarIconButtonState();
}

class _TitlebarIconButtonState extends State<_TitlebarIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    final color = !widget.enabled
        ? ApplePalette.tertiaryLabel(context).withValues(alpha: 0.4)
        : (widget.active ? accent : ApplePalette.secondaryLabel(context));

    return MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: PcPrismMotion.micro,
          curve: PcPrismMotion.easeApple,
          width: 30,
          height: 28,
          decoration: BoxDecoration(
            color: _hovered && widget.enabled
                ? (dark ? const Color(0x1EFFFFFF) : const Color(0x140B0D14))
                : (widget.active
                    ? accent.withValues(alpha: dark ? 0.14 : 0.10)
                    : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(8.5),
          ),
          alignment: Alignment.center,
          child: Icon(widget.icon, size: 15, color: color),
        ),
      ),
    );
  }
}

class _WinControlBtn extends StatefulWidget {
  const _WinControlBtn({
    required this.icon,
    required this.onTap,
    this.isClose = false,
    this.iconSize = 13.5,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool isClose;
  final double iconSize;

  @override
  State<_WinControlBtn> createState() => _WinControlBtnState();
}

class _WinControlBtnState extends State<_WinControlBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final bg = _hovered
        ? (widget.isClose
            ? const Color(0xFFE81123)
            : (dark ? const Color(0x1CFFFFFF) : const Color(0x140B0D14)))
        : const Color(0x00000000);
    final fg = _hovered && widget.isClose
        ? const Color(0xFFFFFFFF)
        : ApplePalette.secondaryLabel(context);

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
          width: 34,
          height: 28,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(7.5),
          ),
          alignment: Alignment.center,
          child: Icon(widget.icon, size: widget.iconSize, color: fg),
        ),
      ),
    );
  }
}

class _TitlebarAccountCapsule extends StatefulWidget {
  const _TitlebarAccountCapsule({
    required this.active,
    required this.avatarUrl,
    required this.nickname,
    required this.onTap,
    this.compact = false,
  });

  final bool active;
  final String avatarUrl;
  final String nickname;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<_TitlebarAccountCapsule> createState() => _TitlebarAccountCapsuleState();
}

class _TitlebarAccountCapsuleState extends State<_TitlebarAccountCapsule> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final bg = widget.active
        ? accent.withValues(alpha: dark ? 0.24 : 0.16)
        : (_hovered
            ? (dark ? const Color(0x24FFFFFF) : const Color(0xE8FFFFFF))
            : (dark ? const Color(0x18FFFFFF) : const Color(0xC2FFFFFF)));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        key: const ValueKey('pc_account_capsule'),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: PcPrismMotion.micro,
          curve: PcPrismMotion.easeApple,
          height: 30,
          padding: EdgeInsets.fromLTRB(4, 0, widget.compact ? 4 : 10, 0),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: widget.active
                  ? accent.withValues(alpha: 0.48)
                  : (dark ? const Color(0x24FFFFFF) : const Color(0x88FFFFFF)),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.avatarUrl.isNotEmpty)
                MeluneArtwork(
                  url: widget.avatarUrl,
                  size: 22,
                  radius: 11,
                  circular: true,
                )
              else
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    CupertinoIcons.person_fill,
                    size: 12,
                    color: accent,
                  ),
                ),
              if (!widget.compact) ...[
                const SizedBox(width: 7),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 92),
                  child: Text(
                    widget.nickname,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ApplePalette.label(context),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
