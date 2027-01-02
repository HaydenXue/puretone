import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:flutter/services.dart';
import 'package:melune_v3/config/compliance_clauses.dart';
import 'package:melune_v3/services/update/ota_update_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/services/native/native_bridges.dart';

/// 与上游 beta.9 同源的合规确认判定（鸿蒙层 1:1 移植，逻辑未改）：
/// 首次安装必须确认；之后每次版本号变化也要重新确认。
bool shouldShowComplianceDisclaimer({
  required String acceptedVersion,
  required String currentVersion,
}) {
  final cleanCurrent = currentVersion
      .trim()
      .replaceFirst(RegExp(r'^v', caseSensitive: false), '');
  if (cleanCurrent.isEmpty) return false;
  final cleanAccepted = acceptedVersion
      .trim()
      .replaceFirst(RegExp(r'^v', caseSensitive: false), '');
  if (cleanAccepted.isEmpty) return true;
  return cleanAccepted != cleanCurrent;
}

/// 启动守卫（鸿蒙移植版）：
/// 1. prefs 解析完成后，按 `shouldShowComplianceDisclaimer` 弹阻断式合规声明；
/// 2. 上游同款还会顺手跑 OTA 静默检查 —— 鸿蒙线当前「屏蔽在线更新」，
///    所以这里用 [kMeluneStartupAutoUpdateCheck] 关掉，逻辑位保留待以后打开。
const bool kMeluneStartupAutoUpdateCheck = false;

class MeluneStartupGuards extends StatefulWidget {
  const MeluneStartupGuards({
    super.key,
    required this.child,
    this.active = true,
    this.autoCheckDelay = const Duration(milliseconds: 2500),
  });

  /// 启动页淡出后才置 true：避免合规弹窗压在品牌启动页上面。
  final bool active;

  final Widget child;
  final Duration autoCheckDelay;

  /// 阻断弹窗关闭时广播，方便 TV / 键盘壳层重新抢回焦点（对齐上游 Issue #158）。
  static final ValueNotifier<int> modalDismissedSignal = ValueNotifier<int>(0);

  @override
  State<MeluneStartupGuards> createState() => _MeluneStartupGuardsState();
}

class _MeluneStartupGuardsState extends State<MeluneStartupGuards> {
  MeluneAppState? _boundApp;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = MeluneAppScope.of(context);
    if (!identical(_boundApp, app)) {
      _boundApp?.removeListener(_evaluateStartupGuards);
      _boundApp = app;
      app.addListener(_evaluateStartupGuards);
      _evaluateStartupGuards();
    }
  }

  @override
  void dispose() {
    _boundApp?.removeListener(_evaluateStartupGuards);
    super.dispose();
  }

  bool _needsCompliance(MeluneAppState app) {
    if (!widget.active) return false;
    if (!app.prefsHydrated) return false;
    return shouldShowComplianceDisclaimer(
      acceptedVersion: app.complianceAcceptedVersion,
      currentVersion: OtaUpdateService.currentVersion,
    );
  }

  void _evaluateStartupGuards() {
    if (!mounted) return;
    final app = _boundApp;
    if (app == null || !app.prefsHydrated) return;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final showDisclaimer = _needsCompliance(app);

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (showDisclaimer)
          MeluneComplianceDisclaimerDialog(
            version: OtaUpdateService.currentVersion,
            onAccept: () {
              MeluneNativeSystem.instance.haptic('success');
              app.acceptComplianceDisclaimer(OtaUpdateService.currentVersion);
              MeluneStartupGuards.modalDismissedSignal.value++;
            },
            onDecline: () => SystemNavigator.pop(),
          ),
      ],
    );
  }
}

/// 阻断式「开源合规与法律免责声明」弹窗：8 条条款 + 同意 / 退出。
/// 视觉走弥音自己的 Liquid Glass 语言（上游那版依赖 PcGlassSurface / Surface，鸿蒙层没有）。
class MeluneComplianceDisclaimerDialog extends StatefulWidget {
  const MeluneComplianceDisclaimerDialog({
    super.key,
    required this.version,
    required this.onAccept,
    required this.onDecline,
  });

  final String version;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  State<MeluneComplianceDisclaimerDialog> createState() =>
      _MeluneComplianceDisclaimerDialogState();
}

class _MeluneComplianceDisclaimerDialogState
    extends State<MeluneComplianceDisclaimerDialog> {
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final maxW = MediaQuery.sizeOf(context).width >= 760 ? 580.0 : 430.0;
    final maxH = MediaQuery.sizeOf(context).height * 0.46;
    final cardContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const MeluneBrandMark(size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '开源合规与法律免责声明',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '弥音 · MELUNE ${widget.version} · 共 ${kMeluneComplianceClauses.length} 条 · 更新后首次启动确认',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          constraints: BoxConstraints(maxHeight: maxH),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: dark ? const Color(0x52090B12) : const Color(0xFFF3F5FA),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: ApplePalette.hairline(context), width: 0.8),
          ),
          child: SingleChildScrollView(
            controller: _scrollCtrl,
            physics: const BouncingScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < kMeluneComplianceClauses.length; i++) ...[
                  if (i > 0) const SizedBox(height: 13),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        margin: const EdgeInsets.only(top: 1, right: 8),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: dark ? 0.22 : 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              kMeluneComplianceClauses[i].title.replaceFirst(
                                RegExp(r'^\d+\.\s*'),
                                '',
                              ),
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              kMeluneComplianceClauses[i].body,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.55,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                '继续使用即表示已阅读并同意全部 ${kMeluneComplianceClauses.length} 项条款',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: ApplePalette.tertiaryLabel(context),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => unawaited(
                MeluneNativeSystem.instance.openExternalUrl(kMeluneGithubRepoUrl),
              ),
              child: Text(
                '查看开源仓库 (GitHub) ›',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              flex: 4,
              child: AppleGlassPillButton(
                label: '不同意',
                height: 44,
                fontSize: 13,
                horizontalPadding: 12,
                onTap: widget.onDecline,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 6,
              child: AppleGlassPillButton(
                key: const ValueKey('compliance_accept_btn'),
                icon: CupertinoIcons.checkmark_shield_fill,
                label: '同意并继续',
                accentFill: true,
                height: 44,
                fontSize: 13.5,
                horizontalPadding: 12,
                onTap: widget.onAccept,
              ),
            ),
          ],
        ),
      ],
    );

    // 弹窗挂在 MaterialApp.builder 的 Stack 里，没有 Material 祖先 —— 缺 Material
    // 时 Flutter 会给所有 Text 画黄色双下划线。这里自带一层透明 Material 兜住排版。
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: const ValueKey('compliance_disclaimer_modal'),
        color: const Color(0xA605070D),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final cardMaxW = constraints.maxWidth - 36 < maxW
                  ? constraints.maxWidth - 36
                  : maxW;
              return Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: cardMaxW),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.96, end: 1),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      builder: (ctx, t, child) => Opacity(
                        opacity: ((t - 0.96) / 0.04).clamp(0.0, 1.0),
                        child: Transform.scale(scale: t, child: child),
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: ApplePalette.sheetBg(context),
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(
                            color: ApplePalette.hairline(context),
                            width: 0.9,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0x66000000)
                                  .withValues(alpha: dark ? 0.55 : 0.22),
                              blurRadius: 32,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: cardContent,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
