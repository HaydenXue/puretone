import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/update/ota_update_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:prism_ui/prism_ui.dart' show Surface;

/// Pure helper 1:1 aligned with v2.9.1 `ComplianceDisclaimerModal.vue`:
/// requires explicit confirmation on fresh install AND after EVERY app version upgrade.
bool shouldShowComplianceDisclaimer({
  required String acceptedVersion,
  required String currentVersion,
}) {
  final cleanCurrent =
      currentVersion.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
  if (cleanCurrent.isEmpty) return false;
  final cleanAccepted =
      acceptedVersion.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
  if (cleanAccepted.isEmpty) return true;
  return cleanAccepted != cleanCurrent;
}

/// Global 5-Platform Startup Lifecycle Guard (Mobile / Tablet / PC / TV / Car):
/// 1. Shows blocking `MeluneComplianceDisclaimerDialog` on first install & after EVERY upgrade.
/// 2. 2.5 seconds after compliance is accepted, silently checks OTA updates via China 7-mirror
///    racing and presents `MeluneAutoUpdateDialog` when a newer version is available and not ignored.
class MeluneStartupGuards extends StatefulWidget {
  const MeluneStartupGuards({
    super.key,
    required this.child,
    this.autoCheckDelay = const Duration(milliseconds: 2500),
    this.updateCheckerOverride,
  });

  /// Allows existing widget tests to bypass startup modals cleanly; dedicated beta.9 tests
  /// render `MeluneStartupGuards` / dialogs with `disableInTests = false`.
  static bool disableInTests = false;

  final Widget child;
  final Duration autoCheckDelay;
  final Future<({OtaReleaseInfo? release, bool hasUpdate, String message})> Function(
    MeluneAppState app,
  )? updateCheckerOverride;

  @override
  State<MeluneStartupGuards> createState() => _MeluneStartupGuardsState();
}

class _MeluneStartupGuardsState extends State<MeluneStartupGuards> {
  MeluneAppState? _boundApp;
  bool _updateCheckScheduled = false;
  Timer? _updateTimer;
  OtaReleaseInfo? _pendingUpdate;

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
    _updateTimer?.cancel();
    _boundApp?.removeListener(_evaluateStartupGuards);
    super.dispose();
  }

  bool _needsCompliance(MeluneAppState app) {
    if (MeluneStartupGuards.disableInTests) return false;
    if (!app.prefsHydrated) return false;
    return shouldShowComplianceDisclaimer(
      acceptedVersion: app.complianceAcceptedVersion,
      currentVersion: OtaUpdateService.currentVersion,
    );
  }

  void _evaluateStartupGuards() {
    if (!mounted || MeluneStartupGuards.disableInTests) return;
    final app = _boundApp;
    if (app == null || !app.prefsHydrated) return;

    final needsCompliance = _needsCompliance(app);
    if (!needsCompliance && !_updateCheckScheduled && app.autoCheckUpdate) {
      _updateCheckScheduled = true;
      _updateTimer?.cancel();
      _updateTimer = Timer(widget.autoCheckDelay, _runSilentUpdateCheck);
    }
    if (mounted) setState(() {});
  }

  Future<void> _runSilentUpdateCheck() async {
    if (!mounted || MeluneStartupGuards.disableInTests) return;
    final app = _boundApp;
    if (app == null || !app.autoCheckUpdate) return;
    try {
      final res = widget.updateCheckerOverride != null
          ? await widget.updateCheckerOverride!(app)
          : await OtaUpdateService.instance.checkForUpdate(
              channel: app.updateChannel,
              mirrorMode: app.updateMirrorMode,
              customMirror: app.customUpdateMirror,
            );
      if (!mounted) return;
      final rel = res.release;
      if (res.hasUpdate && rel != null) {
        final ignored = app.ignoredUpdateVersion
            .trim()
            .replaceFirst(RegExp(r'^v', caseSensitive: false), '');
        if (ignored.isNotEmpty && ignored == rel.cleanVersion) return;
        setState(() => _pendingUpdate = rel);
      }
    } catch (_) {
      // Silent startup check never interrupts playback on offline/timeout
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final showDisclaimer = _needsCompliance(app);
    final showUpdate = !showDisclaimer && _pendingUpdate != null;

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
            },
            onDecline: () => SystemNavigator.pop(),
          ),
        if (showUpdate)
          MeluneAutoUpdateDialog(
            release: _pendingUpdate!,
            onDismiss: () => setState(() => _pendingUpdate = null),
            onIgnoreVersion: () {
              final ignoredVer = _pendingUpdate?.cleanVersion ?? '';
              if (ignoredVer.isNotEmpty) {
                app.ignoreUpdateVersion(ignoredVer);
              }
              setState(() => _pendingUpdate = null);
              if (ignoredVer.isNotEmpty) {
                app.showToast('已忽略 v$ignoredVer，可在「关于」中手动检查更新');
              }
            },
          ),
      ],
    );
  }
}

/// 1:1 v2.9.1 Version-Keyed Compliance & Legal Disclaimer Modal (supports Mobile/Tablet/PC/TV/Car).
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
  final FocusNode _acceptFocusNode = FocusNode(debugLabel: 'compliance_accept');

  static const List<({String title, String body})> _clauses = [
    (
      title: '1. 开源学习定位与非商业声明',
      body: '弥音（MELUNE）为完全免费、开源的跨平台播放器学习与技术交流项目，不内置任何收费项目、广告或商业分发行为；严禁将本软件用于任何商业用途或非法传播。',
    ),
    (
      title: '2. 音频版权与个人账号合规',
      body: '本软件不托管、不存储、不分发任何受版权保护的音频或歌词文件。在线曲库播放严格基于用户本人合法登录的第三方账号权限，音频与歌词版权归原权利人及平台所有，请支持正版音乐。',
    ),
    (
      title: '3. 本地文件与扩展生态（melune-ext/v1）独立性',
      body: '弥音仅提供开放插件协议与隔离沙箱，任何第三方扩展插件及外部自定义音源均由对应开发者独立维护。用户自行安装和使用第三方插件所产生的一切法律与合规责任由用户自行承担。',
    ),
    (
      title: '4. 隐私保护与凭证安全',
      body: '你的账号凭据、收藏歌单与听歌统计均仅保存在本机（或由你主动配置的个人 WebDAV / 局域网弥音接力设备中），弥音不会向任何作者自建服务器收集或上传个人隐私数据。',
    ),
    (
      title: '5. 免责与版本确认说明',
      body: '为保障合规透明，首次安装及每次版本更新后首次打开均需重新确认本声明。继续使用即表示你已完整阅读、理解并同意上述全部条款；如不同意请点击退出并卸载本软件。',
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && MeluneEditionConfig.isCompiledTv) {
        _acceptFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _acceptFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final isDesktopOs =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final maxW = MediaQuery.sizeOf(context).width >= 760 ? 540.0 : 420.0;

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
                    '弥音 · MELUNE v${widget.version} · 更新后首次启动确认',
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
        Flexible(
          child: Container(
            constraints: const BoxConstraints(maxHeight: 330),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: dark ? const Color(0x52090B12) : const Color(0xFFF3F5FA),
              borderRadius: BorderRadius.circular(AppleSurfaceTokens.radiusCard),
              border: Border.all(
                color: AppleSurfaceTokens.softBorder(context),
                width: 0.8,
              ),
            ),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < _clauses.length; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    Text(
                      _clauses[i].title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _clauses[i].body,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              flex: 4,
              child: AppleGlassPillButton(
                label: '不同意并退出',
                height: 44,
                fontSize: 13.5,
                onTap: widget.onDecline,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 6,
              child: Focus(
                focusNode: _acceptFocusNode,
                autofocus: true,
                onKeyEvent: (_, ev) {
                  if (ev is KeyDownEvent &&
                      (ev.logicalKey == LogicalKeyboardKey.select ||
                          ev.logicalKey == LogicalKeyboardKey.enter ||
                          ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                          ev.logicalKey == LogicalKeyboardKey.gameButtonA ||
                          ev.logicalKey == LogicalKeyboardKey.space)) {
                    widget.onAccept();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Builder(
                  builder: (btnCtx) {
                    final focused = Focus.of(btnCtx).hasFocus;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: focused
                            ? Border.all(
                                color: accent.withValues(alpha: 0.9),
                                width: 2,
                              )
                            : null,
                      ),
                      child: AppleGlassPillButton(
                        key: const ValueKey('compliance_accept_btn'),
                        icon: CupertinoIcons.checkmark_shield_fill,
                        label: '我已阅读并同意',
                        accentFill: true,
                        height: 44,
                        fontSize: 14,
                        onTap: widget.onAccept,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );

    return Surface(
      key: const ValueKey('compliance_disclaimer_modal'),
      color: const Color(0xA605070D),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxW),
              child: isDesktopOs
                  ? PcGlassSurface(
                      borderRadius: AppleSurfaceTokens.radiusSheet,
                      blurSigma: 20,
                      padding: const EdgeInsets.all(22),
                      child: cardContent,
                    )
                  : Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: ApplePalette.sheetBg(context),
                        borderRadius:
                            BorderRadius.circular(AppleSurfaceTokens.radiusSheet),
                        border: Border.all(
                          color: AppleSurfaceTokens.softBorder(context),
                          width: 0.9,
                        ),
                        boxShadow: AppleSurfaceTokens.elevatedShadows(context),
                      ),
                      child: cardContent,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Global 5-Platform Startup Auto-Update Glass Modal (`发现新版本 vX.Y.Z`).
class MeluneAutoUpdateDialog extends StatefulWidget {
  const MeluneAutoUpdateDialog({
    super.key,
    required this.release,
    required this.onDismiss,
    required this.onIgnoreVersion,
  });

  final OtaReleaseInfo release;
  final VoidCallback onDismiss;
  final VoidCallback onIgnoreVersion;

  @override
  State<MeluneAutoUpdateDialog> createState() => _MeluneAutoUpdateDialogState();
}

class _MeluneAutoUpdateDialogState extends State<MeluneAutoUpdateDialog> {
  bool _downloading = false;
  double _progress = 0;
  String _statusText = '';
  StreamSubscription<Map<String, dynamic>>? _dlSub;

  @override
  void dispose() {
    _dlSub?.cancel();
    super.dispose();
  }

  Future<void> _startUpdate(MeluneAppState app) async {
    final rel = widget.release;
    final targetUrl = rel.apkDownloadUrl.isNotEmpty ? rel.apkDownloadUrl : rel.htmlUrl;
    if (!kIsWeb && Platform.isAndroid && rel.apkDownloadUrl.isNotEmpty) {
      setState(() {
        _downloading = true;
        _progress = 0.03;
        _statusText = '正在通过国内加速节点下载安装包…';
      });
      _dlSub?.cancel();
      _dlSub = MeluneNativeSystem.instance.downloadEvents.listen((ev) {
        if (!mounted || ev['kind'] != 'update') return;
        final pct = (ev['progress'] as num?)?.toDouble() ?? 0;
        final done = ev['done'] == true;
        final err = (ev['error'] ?? '').toString().trim();
        setState(() {
          if (pct > 0) _progress = (pct / 100.0).clamp(0.0, 1.0);
          if (err.isNotEmpty) {
            _downloading = false;
            _statusText = '下载失败：$err（可点击跳转浏览器下载）';
          } else if (done) {
            _downloading = false;
            _progress = 1.0;
            _statusText = '下载完成，正在调起系统安装器…';
          }
        });
      });
      final res = await MeluneNativeSystem.instance.downloadAndInstallApk(
        url: rel.apkDownloadUrl,
        versionName: rel.cleanVersion,
        expectedSha256: rel.sha256,
      );
      if (!res.ok && mounted) {
        setState(() {
          _downloading = false;
          _statusText = res.needsInstallPermission
              ? '请先授予「安装未知应用」权限，再点击立即下载安装'
              : '未能启动应用内下载，已改用浏览器打开下载页';
        });
        if (!res.needsInstallPermission) {
          unawaited(MeluneNativeSystem.instance.openExternalUrl(targetUrl));
        }
      }
      return;
    }

    await MeluneNativeSystem.instance.openExternalUrl(targetUrl);
    app.showToast('已打开 ${rel.tagName} 下载页面');
    widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final rel = widget.release;
    final isDesktopOs =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final sizeMb = rel.apkSizeBytes > 0
        ? '${(rel.apkSizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '';

    final cardContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(13),
              ),
              alignment: Alignment.center,
              child: Icon(
                CupertinoIcons.arrow_down_circle_fill,
                size: 23,
                color: accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '发现新版本 ${rel.tagName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      if (rel.isPrerelease) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            'Beta',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (rel.publishedAt.isNotEmpty) rel.publishedAt,
                      if (sizeMb.isNotEmpty) sizeMb,
                      if (rel.checkedVia.isNotEmpty) rel.checkedVia,
                    ].join(' · '),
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
        const SizedBox(height: 14),
        Flexible(
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 260),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: dark ? const Color(0x52090B12) : const Color(0xFFF3F5FA),
              borderRadius: BorderRadius.circular(AppleSurfaceTokens.radiusCard),
              border: Border.all(
                color: AppleSurfaceTokens.softBorder(context),
                width: 0.8,
              ),
            ),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Text(
                rel.body.isNotEmpty
                    ? rel.body
                    : '本次更新包含多项性能优化、音质与多端体验改进，建议立即更新。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.55,
                  color: ApplePalette.label(context).withValues(alpha: 0.88),
                ),
              ),
            ),
          ),
        ),
        if (_downloading || _statusText.isNotEmpty) ...[
          const SizedBox(height: 12),
          if (_downloading)
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: SizedBox(
                height: 6,
                child: ColoredBox(
                  color: ApplePalette.subtleFill(context),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: _progress.clamp(0.02, 1.0),
                    child: ColoredBox(color: accent),
                  ),
                ),
              ),
            ),
          if (_statusText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              _statusText,
              style: TextStyle(
                fontSize: 11.5,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ],
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: AppleGlassPillButton(
            key: const ValueKey('auto_update_now_btn'),
            icon: CupertinoIcons.cloud_download_fill,
            label: _downloading
                ? '下载中 ${(_progress * 100).round()}%…'
                : '立即更新 ${rel.tagName}',
            accentFill: true,
            height: 44,
            fontSize: 14,
            onTap: _downloading ? () {} : () => _startUpdate(app),
          ),
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            Expanded(
              child: AppleGlassPillButton(
                key: const ValueKey('auto_update_ignore_btn'),
                label: '忽略此版本',
                height: 38,
                fontSize: 12.5,
                onTap: widget.onIgnoreVersion,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppleGlassPillButton(
                key: const ValueKey('auto_update_later_btn'),
                label: '稍后再说',
                height: 38,
                fontSize: 12.5,
                onTap: widget.onDismiss,
              ),
            ),
          ],
        ),
      ],
    );

    return Surface(
      key: const ValueKey('auto_update_modal'),
      color: const Color(0x9605070D),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: isDesktopOs
                  ? PcGlassSurface(
                      borderRadius: AppleSurfaceTokens.radiusSheet,
                      blurSigma: 20,
                      padding: const EdgeInsets.all(22),
                      child: cardContent,
                    )
                  : Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: ApplePalette.sheetBg(context),
                        borderRadius:
                            BorderRadius.circular(AppleSurfaceTokens.radiusSheet),
                        border: Border.all(
                          color: AppleSurfaceTokens.softBorder(context),
                          width: 0.9,
                        ),
                        boxShadow: AppleSurfaceTokens.elevatedShadows(context),
                      ),
                      child: cardContent,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
