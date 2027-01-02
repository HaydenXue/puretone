import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/autoeq_profiles.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';

/// Anchored Liquid Glass Popovers for MELUNE Pure PC Desktop:
/// - Top-Right Account Popover (avatar, VIP badge, multi-account switcher, archive shortcut)
/// - Top-Center Search Suggestions & Hot Search Popover
/// - Bottom-Dock Quality / Playback Speed / Transition Popover
/// - Bottom-Dock Audio FX / Cloud Magic Song Effects / 10-Band EQ Popover
/// - Bottom-Dock Quick Connect Status & Relay Popover
class PcPopoverLayer extends StatelessWidget {
  const PcPopoverLayer({
    super.key,
    required this.pc,
    required this.searchSuggestions,
    required this.onSelectSearchTerm,
  });

  final PcWorkspaceState pc;
  final List<String> searchSuggestions;
  final ValueChanged<String> onSelectSearchTerm;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: pc.overlayRevision,
      builder: (context, _, _) {
        final kind = pc.activePopover;
        if (kind == PcPopoverKind.none) return const SizedBox.shrink();

        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: pc.closeOverlays,
              child: const SizedBox.expand(),
            ),
            switch (kind) {
              PcPopoverKind.account => Positioned(
                  right: 16,
                  top: 50,
                  width: 304,
                  child: _GlassPopoverCard(
                    key: const ValueKey('pop_account'),
                    fromTop: true,
                    child: _AccountPopoverBody(pc: pc),
                  ),
                ),
              PcPopoverKind.searchSuggest => Positioned(
                  top: 50,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: SizedBox(
                      width: 368,
                      child: _GlassPopoverCard(
                        key: const ValueKey('pop_search'),
                        fromTop: true,
                        child: _SearchSuggestBody(
                          pc: pc,
                          suggestions: searchSuggestions,
                          onSelect: onSelectSearchTerm,
                        ),
                      ),
                    ),
                  ),
                ),
              PcPopoverKind.quality => Positioned(
                  left: 244,
                  bottom: 92,
                  width: 320,
                  child: _GlassPopoverCard(
                    key: const ValueKey('pop_quality'),
                    child: _QualityPopoverBody(pc: pc),
                  ),
                ),
              PcPopoverKind.audioFx => Positioned(
                  left: 0,
                  right: 0,
                  bottom: 92,
                  child: Center(
                    child: SizedBox(
                      width: 368,
                      child: _GlassPopoverCard(
                        key: const ValueKey('pop_audiofx'),
                        child: _AudioFxPopoverBody(pc: pc),
                      ),
                    ),
                  ),
                ),
              PcPopoverKind.connect => Positioned(
                  right: pc.inspectorOpen ? 344 : 24,
                  bottom: 92,
                  width: 312,
                  child: _GlassPopoverCard(
                    key: const ValueKey('pop_connect'),
                    child: _ConnectPopoverBody(pc: pc),
                  ),
                ),
              PcPopoverKind.lyricsQuick => Positioned(
                  right: pc.inspectorOpen ? 448 : 136,
                  bottom: 92,
                  width: 308,
                  child: _GlassPopoverCard(
                    key: const ValueKey('pop_lyrics'),
                    child: _LyricsQuickPopoverBody(pc: pc),
                  ),
                ),
              PcPopoverKind.none => const SizedBox.shrink(),
            },
          ],
        );
      },
    );
  }
}

class _GlassPopoverCard extends StatefulWidget {
  const _GlassPopoverCard({
    super.key,
    required this.child,
    this.fromTop = false,
  });
  final Widget child;
  final bool fromTop;

  @override
  State<_GlassPopoverCard> createState() => _GlassPopoverCardState();
}

class _GlassPopoverCardState extends State<_GlassPopoverCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: PcPrismMotion.popover,
  )..forward();
  late final Animation<double> _curve = CurvedAnimation(
    parent: _ctrl,
    curve: PcPrismMotion.springPop,
  );
  late final Animation<double> _scale = Tween<double>(
    begin: 0.96,
    end: 1.0,
  ).animate(_curve);
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: Offset(0, widget.fromTop ? -0.04 : 0.04),
    end: Offset.zero,
  ).animate(_curve);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: _slide,
        child: ScaleTransition(
          scale: _scale,
          alignment:
              widget.fromTop ? Alignment.topCenter : Alignment.bottomCenter,
          child: PcGlassSurface(
            borderRadius: 20,
            blurSigma: 0,
            padding: const EdgeInsets.all(15),
            backgroundColor:
                dark ? const Color(0xF0151822) : const Color(0xF5FFFFFF),
            borderColor:
                dark ? const Color(0x32FFFFFF) : const Color(0x200B0D14),
            shadows: [
              BoxShadow(
                color: const Color(0xFF000000)
                    .withValues(alpha: dark ? 0.42 : 0.14),
                blurRadius: 18,
                offset: const Offset(0, 10),
              ),
            ],
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _AccountPopoverBody extends StatelessWidget {
  const _AccountPopoverBody({required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final acc = app.account;
    final accent = ApplePalette.accent(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (acc != null && acc.avatarUrl.isNotEmpty)
              MeluneArtwork(url: acc.avatarUrl, size: 46, radius: 23, circular: true)
            else
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(CupertinoIcons.person_fill, size: 22, color: accent),
              ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    acc != null ? acc.nickname : '未登录酷狗账号',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    acc != null
                        ? (acc.isVip
                            ? 'VIP ${acc.vipExpireText.isNotEmpty ? '· ${acc.vipExpireText}' : '已开通'}'
                            : '普通用户 · ID ${acc.userid}')
                        : '登录后同步云端歌单与每日推荐',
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
          ],
        ),
        if (acc != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: ApplePalette.subtleFill(context),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              children: [
                _StatCell(label: '已播放', value: '${app.totalPlayCount}'),
                _StatCell(label: '累计分钟', value: '${app.totalListenSeconds ~/ 60}'),
                _StatCell(label: '歌单', value: '${app.userPlaylists.length}'),
              ],
            ),
          ),
        ],
        if (app.accounts.length > 1) ...[
          const SizedBox(height: 10),
          Text(
            '多账号快切',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ),
          const SizedBox(height: 6),
          for (final a in app.accounts)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () {
                  unawaited(app.switchAccount(a));
                  pc.closeOverlays();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      MeluneArtwork(url: a.avatarUrl, size: 24, radius: 12, circular: true),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          a.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: a.userid == acc?.userid ? FontWeight.w700 : FontWeight.w500,
                            color: a.userid == acc?.userid ? accent : ApplePalette.label(context),
                          ),
                        ),
                      ),
                      if (a.userid == acc?.userid)
                        Icon(CupertinoIcons.checkmark, size: 13, color: accent),
                    ],
                  ),
                ),
              ),
            ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppleGlassPillButton(
                label: '听歌档案',
                height: 32,
                fontSize: 12,
                onTap: () => pc.goTo(PcRouteKind.replay),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppleGlassPillButton(
                label: acc != null ? '添加/切换账号' : '立即登录',
                accentFill: true,
                height: 32,
                fontSize: 12,
                onTap: () {
                  pc.closeOverlays();
                  showLoginSheet(context);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchSuggestBody extends StatelessWidget {
  const _SearchSuggestBody({
    required this.pc,
    required this.suggestions,
    required this.onSelect,
  });

  final PcWorkspaceState pc;
  final List<String> suggestions;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);

    if (suggestions.isNotEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '实时联想',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ),
          const SizedBox(height: 6),
          for (final s in suggestions.take(8))
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onSelect(s),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                  child: Row(
                    children: [
                      Icon(CupertinoIcons.search, size: 13, color: ApplePalette.tertiaryLabel(context)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: ApplePalette.label(context)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (app.searchHistory.isNotEmpty) ...[
          Row(
            children: [
              Text(
                '最近搜索',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.tertiaryLabel(context),
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: app.clearSearchHistory,
                child: Text('清除', style: TextStyle(fontSize: 11, color: accent)),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final kw in app.searchHistory.take(8))
                AppleGlassPillButton(
                  label: kw,
                  height: 26,
                  horizontalPadding: 10,
                  fontSize: 11.5,
                  onTap: () => onSelect(kw),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Text(
          '热门热搜',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: ApplePalette.tertiaryLabel(context),
          ),
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final kw in (app.hotKeywords.isNotEmpty
                    ? app.hotKeywords
                    : const ['周杰伦', '陈奕迅', '王菲', '林俊杰', '邓紫棋', '陶喆', '粤语经典'])
                .take(10))
              AppleGlassPillButton(
                label: kw,
                height: 26,
                horizontalPadding: 10,
                fontSize: 11.5,
                onTap: () => onSelect(kw),
              ),
          ],
        ),
      ],
    );
  }
}

class _QualityPopoverBody extends StatelessWidget {
  const _QualityPopoverBody({required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '音质规格',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final q in AudioQuality.values)
              AppleGlassPillButton(
                label: q.label,
                accentFill: app.preferredQuality == q,
                height: 30,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () => app.setPreferredQuality(q),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '播放倍速 · ${app.playbackSpeed}×',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final sp in const [0.75, 1.0, 1.25, 1.5, 2.0])
              AppleGlassPillButton(
                label: '$sp×',
                accentFill: (app.playbackSpeed - sp).abs() < 0.01,
                height: 28,
                horizontalPadding: 11,
                fontSize: 11.5,
                onTap: () => app.setPlaybackSpeed(sp),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '切歌过渡',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final m in const [
              ('off', '关闭'),
              ('gapless', '无缝'),
              ('natural', '自然过渡'),
              ('fade', '淡入淡出'),
              ('rhythm', '节拍混音'),
            ])
              AppleGlassPillButton(
                label: m.$2,
                accentFill: app.transitionMode == m.$1,
                height: 28,
                horizontalPadding: 10,
                fontSize: 11.5,
                onTap: () => app.setTransitionMode(m.$1),
              ),
          ],
        ),
      ],
    );
  }
}

class _AudioFxPopoverBody extends StatelessWidget {
  const _AudioFxPopoverBody({required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '单曲云端魔法音效',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(context),
              ),
            ),
            const Spacer(),
            if (app.activeSongEffectId != 'off')
              AppleGlassPillButton(
                label: '恢复原声',
                accentFill: true,
                height: 24,
                horizontalPadding: 9,
                fontSize: 11,
                onTap: () => unawaited(app.applySongEffect('off')),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final fx in const [
              ('off', '原声'),
              ('vocal', '纯净人声'),
              ('accompany', '伴奏'),
              ('piano', '钢琴版'),
              ('dj', 'DJ 舞曲'),
              ('ancient', '古风'),
              ('surnay', '唢呐'),
            ])
              AppleGlassPillButton(
                label: fx.$2,
                accentFill: app.activeSongEffectId == fx.$1,
                height: 28,
                horizontalPadding: 10,
                fontSize: 11.5,
                onTap: () => unawaited(app.applySongEffect(fx.$1)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        const AppleHairline(),
        const SizedBox(height: 10),
        Text(
          '10 段均衡器预设',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in kEqPresets)
              AppleGlassPillButton(
                label: preset.label,
                accentFill: app.eqPresetId == preset.id,
                height: 28,
                horizontalPadding: 10,
                fontSize: 11.5,
                onTap: () => app.applyEqPreset(preset),
              ),
          ],
        ),
        if (app.pluginHub.hasAutoEqPlugin) ...[
          const SizedBox(height: 12),
          const AppleHairline(),
          const SizedBox(height: 10),
          const EmbeddedAutoEqCard(compact: true),
        ],
      ],
    );
  }
}

class _ConnectPopoverBody extends StatelessWidget {
  const _ConnectPopoverBody({required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final svc = MeluneConnectService.instance;
    return ListenableBuilder(
      listenable: svc,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '弥音接力 2.0',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: (svc.hostRunning || svc.remoteOnline)
                      ? const Color(0x2630D158)
                      : ApplePalette.subtleFill(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  svc.hostRunning ? '服务运行中' : '未开启',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: svc.hostRunning
                        ? const Color(0xFF30D158)
                        : ApplePalette.secondaryLabel(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (svc.hostRunning)
            Text(
              '本机地址：${svc.hostIp}:${svc.hostPort} · PIN ${svc.hostPin}',
              style: TextStyle(
                fontSize: 11.5,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          if (svc.hasPairedRemote) ...[
            const SizedBox(height: 8),
            Text(
              '已配对：${svc.remoteDeviceName} (${svc.remoteOnline ? '在线' : '等待响应'})',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AppleGlassPillButton(
                    label: '推送当前播放',
                    accentFill: true,
                    height: 30,
                    fontSize: 11.5,
                    onTap: () async {
                      final r = await svc.pushCurrentTrackToRemote(app);
                      app.showToast(r.message);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppleGlassPillButton(
                    label: '拉回本机播',
                    height: 30,
                    fontSize: 11.5,
                    onTap: () async {
                      final r = await svc.pullRemoteTrackToLocal(app);
                      app.showToast(r.message);
                    },
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: AppleGlassPillButton(
              label: '打开完整弥音接力工作台',
              height: 32,
              fontSize: 12,
              onTap: () => pc.goTo(PcRouteKind.connect),
            ),
          ),
        ],
      ),
    );
  }
}

class _LyricsQuickPopoverBody extends StatelessWidget {
  const _LyricsQuickPopoverBody({required this.pc});
  final PcWorkspaceState pc;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final bridge = DesktopWindowBridge.instance;
    final accent = ApplePalette.accent(context);
    final song = app.currentSong;
    final curLine = app.liveLyricNotifier.value.isNotEmpty
        ? app.liveLyricNotifier.value
        : (song?.title ?? '弥音 · MELUNE');
    final subLine = song?.artist ?? '';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(CupertinoIcons.text_quote, size: 15, color: accent),
            const SizedBox(width: 7),
            Text(
              '任务栏与桌面歌词',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ValueListenableBuilder<bool>(
          valueListenable: bridge.taskbarLyricsVisible,
          builder: (_, tbVis, _) => Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Windows 任务栏歌词',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    Text(
                      '默认贴合任务栏左侧 · KRC 逐字高亮',
                      style: TextStyle(
                        fontSize: 11,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
              AppleGlassPillButton(
                key: const ValueKey('pc_popover_taskbar_lyrics_toggle'),
                label: tbVis ? '已开启' : '开启',
                accentFill: tbVis,
                height: 28,
                horizontalPadding: 11,
                fontSize: 11.5,
                onTap: () {
                  final next = !tbVis;
                  unawaited(
                    bridge.setTaskbarLyrics(
                      visible: next,
                      line: curLine,
                      subLine: subLine,
                      isPlaying: app.isPlaying,
                      accentArgb: accent.toARGB32(),
                      persistPrefs: true,
                    ),
                  );
                  app.showToast(next ? '已开启 Windows 任务栏左侧歌词' : '已关闭任务栏歌词');
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<String>(
          valueListenable: bridge.taskbarLyricsPosition,
          builder: (_, pos, _) => Row(
            children: [
              for (final p in const [
                ('left', '左侧'),
                ('center', '居中'),
                ('right', '右侧'),
              ]) ...[
                Expanded(
                  child: AppleGlassPillButton(
                    label: p.$2,
                    accentFill: pos == p.$1,
                    height: 26,
                    fontSize: 11,
                    onTap: () => unawaited(
                      bridge.setTaskbarLyrics(
                        position: p.$1,
                        line: curLine,
                        subLine: subLine,
                        isPlaying: app.isPlaying,
                        accentArgb: accent.toARGB32(),
                        persistPrefs: true,
                      ),
                    ),
                  ),
                ),
                if (p.$1 != 'right') const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        const AppleHairline(),
        const SizedBox(height: 10),
        ValueListenableBuilder<bool>(
          valueListenable: bridge.desktopLyricsVisible,
          builder: (_, deskVis, _) => Row(
            children: [
              Expanded(
                child: Text(
                  '桌面独立悬浮歌词窗',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
              AppleGlassPillButton(
                label: deskVis ? '已开启' : '开启',
                accentFill: deskVis,
                height: 28,
                horizontalPadding: 11,
                fontSize: 11.5,
                onTap: () {
                  final next = !deskVis;
                  unawaited(
                    bridge.setDesktopLyrics(
                      visible: next,
                      line: curLine,
                      subLine: subLine,
                      accentArgb: accent.toARGB32(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<bool>(
          valueListenable: bridge.dockLyricsStripEnabled,
          builder: (_, stripOn, _) => Row(
            children: [
              Expanded(
                child: Text(
                  '播放胶囊实时歌词条',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
              AppleGlassPillButton(
                label: stripOn ? '已开启' : '开启',
                accentFill: stripOn,
                height: 28,
                horizontalPadding: 11,
                fontSize: 11.5,
                onTap: () => unawaited(bridge.setDockLyricsStripEnabled(!stripOn)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: AppleGlassPillButton(
            label: '更多任务栏 / 桌面歌词设置 ›',
            height: 30,
            fontSize: 11.5,
            onTap: () => pc.goTo(PcRouteKind.settings, settingsCategory: 4),
          ),
        ),
      ],
    );
  }
}
