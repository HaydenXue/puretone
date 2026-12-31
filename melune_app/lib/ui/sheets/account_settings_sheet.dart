import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_login_dialog.dart';
import 'package:melune_v3/ui/pc/pc_shell.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/sheets/profile_stats_tab.dart';
import 'package:melune_v3/ui/sheets/settings_panel_tab.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:qr/qr.dart';

/// Opens the 3-Tab Apple Music Liquid Glass Personal Center (`档案 / 插件 / 设置`)
/// with a completely frameless native grabber + centered full-width segment bar header.
Future<void> showAccountSettingsSheet(BuildContext context, {int initialTab = 0}) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.88, 0.96]),
    builder: (sheetCtx) => MeluneAppScope(
      state: app,
      child: _PersonalCenterSheet(initialTab: initialTab),
    ),
  );
}

/// Opens the Unified Single-Surface 4-Mode KuGou Login experience.
/// Automatically routes to the Centered Desktop Frosted QR Modal (`showPcLoginDialog`)
/// on Windows / macOS / Linux PC (zero mobile sheets or "只有一台手机？" copy on PC!).
Future<void> showLoginSheet(BuildContext context) {
  final inPcShell = context.findAncestorWidgetOfExactType<MelunePcShell>() != null;
  final isWideDesktop =
      MeluneEditionConfig.isDesktopOs && MediaQuery.sizeOf(context).width >= 680;
  if (inPcShell || isWideDesktop) {
    return showPcLoginDialog(context);
  }
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.88]),
    builder: (sheetCtx) => MeluneAppScope(
      state: app,
      child: const _FullLoginSheetBody(),
    ),
  );
}

/// Compatibility alias for `showLoginSheet`.
Future<void> showKugouLoginSheet(BuildContext context) => showLoginSheet(context);

class _PersonalCenterSheet extends StatefulWidget {
  const _PersonalCenterSheet({this.initialTab = 0});
  final int initialTab;

  @override
  State<_PersonalCenterSheet> createState() => _PersonalCenterSheetState();
}

class _PersonalCenterSheetState extends State<_PersonalCenterSheet> {
  late int _tab = widget.initialTab.clamp(0, 2); // 0=档案, 1=插件, 2=设置

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final allowPlugins = MeluneEditionConfig.supportsPlugins;
    final effectiveTab = (!allowPlugins && _tab == 1) ? 2 : _tab;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.96,
      child: Column(
        children: [
          const SizedBox(height: 10),
          // Frameless native top drag grabber ONLY (zero protruding × close button!)
          const AppleSheetGrabber(),
          // Centered Full-Width Segment Bar (TV Edition hides Plugins tab!)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: AppleGlassSegmentBar<int>(
              value: effectiveTab,
              onChanged: (v) {
                MeluneNativeSystem.instance.haptic('selection');
                setState(() => _tab = v);
                if (v == 1 && allowPlugins) app.pluginHub.refreshStore();
              },
              segments: allowPlugins
                  ? [
                      (0, context.tr('center.archive', '档案')),
                      (1, context.tr('center.plugins', '插件')),
                      (2, context.tr('center.settings', '设置')),
                    ]
                  : [
                      (0, context.tr('center.archive', '档案')),
                      (2, context.tr('center.settings', '设置')),
                    ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: effectiveTab,
              children: [
                const ProfileStatsTab(),
                if (allowPlugins) const PluginHubTab() else const SizedBox.shrink(),
                SettingsPanelTab(
                  onSwitchToPlugins: allowPlugins
                      ? () {
                          setState(() => _tab = 1);
                          app.pluginHub.refreshStore();
                        }
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== UNIFIED SINGLE-SURFACE 4-MODE LOGIN SHEET ====================

enum _LoginMode { wechat, sms, password, qr }

class _FullLoginSheetBody extends StatefulWidget {
  const _FullLoginSheetBody();

  @override
  State<_FullLoginSheetBody> createState() => _FullLoginSheetBodyState();
}

class _FullLoginSheetBodyState extends State<_FullLoginSheetBody> {
  _LoginMode _mode = _LoginMode.wechat;
  bool _submitting = false;
  String _errorMsg = '';
  bool _showRiskRescue = false;

  // WeChat state
  KugouWxSession? _wxSession;
  Uint8List? _wxQrBytes;
  bool _wxLoading = false;
  bool _wxShowQr = true;
  String _wxStatus = '';
  int _wxPollSeq = 0;

  // SMS & Password state
  final TextEditingController _mobileCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _userCtrl = TextEditingController();
  final TextEditingController _pwdCtrl = TextEditingController();
  int _smsCountdown = 0;
  Timer? _smsTimer;

  // KuGou QR state
  KugouQrSession? _qrSession;
  Uint8List? _qrImageBytes;
  String _qrStatus = '正在生成酷狗登录二维码…';
  Timer? _qrTimer;

  @override
  void dispose() {
    _stopAllPolling();
    _smsTimer?.cancel();
    _mobileCtrl.dispose();
    _codeCtrl.dispose();
    _userCtrl.dispose();
    _pwdCtrl.dispose();
    super.dispose();
  }

  void _stopAllPolling() {
    _wxPollSeq += 1;
    _qrTimer?.cancel();
    _qrTimer = null;
  }

  void _switchMode(_LoginMode next) {
    _stopAllPolling();
    MeluneNativeSystem.instance.haptic('selection');
    setState(() {
      _mode = next;
      _errorMsg = '';
      _showRiskRescue = false;
    });
    if (next == _LoginMode.qr) {
      _initKugouQr();
    } else if (next == _LoginMode.wechat) {
      _loadWxQrAuto();
    }
  }

  void _loadWxQrAuto() {
    unawaited(_ensureWxSession().then((sess) {
      if (sess != null && mounted && _mode == _LoginMode.wechat) {
        unawaited(_startWxPoll(sess.uuid));
      }
    }));
  }

  Future<KugouWxSession?> _ensureWxSession() async {
    if (_wxSession != null) return _wxSession;
    setState(() {
      _wxLoading = true;
      _errorMsg = '';
      _wxStatus = '正在向微信开放平台申请登录凭证…';
    });
    final sess = await KugouApi.instance.createWxLogin();
    if (!mounted) return null;
    if (sess == null) {
      setState(() {
        _wxLoading = false;
        _wxStatus = '';
        _errorMsg = '获取微信二维码失败，请检查网络或改用其他登录方式';
      });
      return null;
    }
    setState(() {
      _wxSession = sess;
      _wxQrBytes = base64Decode(sess.rawBase64);
      _wxLoading = false;
    });
    return sess;
  }

  Future<void> _startWxPoll(String uuid) async {
    final mySeq = ++_wxPollSeq;
    setState(() => _wxStatus = '等待你在微信中点击「允许」确认授权…');
    while (mounted && mySeq == _wxPollSeq && _mode == _LoginMode.wechat) {
      final res = await KugouApi.instance.checkWxLogin(uuid);
      if (!mounted || mySeq != _wxPollSeq) return;
      if (res.errCode == 405 && res.wxCode.isNotEmpty) {
        setState(() => _wxStatus = '微信已授权，正在登录酷狗账号…');
        final login = await KugouApi.instance.loginByOpenPlat(res.wxCode);
        if (!mounted || mySeq != _wxPollSeq) return;
        if (login.account != null) {
          await MeluneAppScope.of(context).commitLogin(login.account!);
          if (mounted) Navigator.of(context).maybePop();
          return;
        }
        setState(() {
          _errorMsg = login.message;
          _wxStatus = '';
        });
        return;
      } else if (res.errCode == 404) {
        setState(() => _wxStatus = '已扫码，请在微信中确认授权…');
      } else if (res.errCode == 402 || res.errCode == 403) {
        setState(() {
          _wxSession = null;
          _wxQrBytes = null;
          _wxStatus = res.errCode == 403 ? '已取消微信授权，请重试' : '二维码已过期，请重新点击登录';
        });
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1400));
    }
  }

  Future<void> _handleWeChatOneTap({required bool shareMode}) async {
    _wxSession = null;
    _wxQrBytes = null;
    final sess = await _ensureWxSession();
    if (sess == null || !mounted) return;
    unawaited(_startWxPoll(sess.uuid));
    final res = shareMode
        ? await MeluneNativeSystem.instance.shareQrToWeChat(sess.rawBase64)
        : await MeluneNativeSystem.instance.launchWeChatScanWithQr(sess.rawBase64);
    if (!mounted) return;
    if (res.launched) {
      MeluneAppScope.of(context).showToast(
        shareMode ? '请发给文件传输助手并长按识别登录' : '已存相册首张并唤起微信扫一扫',
      );
    } else {
      setState(() {
        _wxShowQr = true;
        _errorMsg = res.message.isNotEmpty ? res.message : '可直接用另一台设备微信扫码下方二维码';
      });
    }
  }

  Future<void> _sendSms() async {
    final mobile = _mobileCtrl.text.trim();
    if (mobile.length < 11) {
      setState(() => _errorMsg = '请输入正确的 11 位手机号');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = '';
      _showRiskRescue = false;
    });
    final res = await KugouApi.instance.sendSmsCode(mobile);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (res.ok) {
      MeluneAppScope.of(context).showToast('短信验证码已发送');
      setState(() => _smsCountdown = 60);
      _smsTimer?.cancel();
      _smsTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() {
          _smsCountdown -= 1;
          if (_smsCountdown <= 0) t.cancel();
        });
      });
    } else {
      setState(() {
        _errorMsg = res.message;
        _showRiskRescue = res.message.contains('安全') ||
            res.message.contains('验证') ||
            res.message.contains('风险');
      });
    }
  }

  Future<void> _submitSms() async {
    final mobile = _mobileCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    if (mobile.length < 11 || code.isEmpty) {
      setState(() => _errorMsg = '请填写手机号与验证码');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = '';
      _showRiskRescue = false;
    });
    final res = await KugouApi.instance.loginBySms(mobile, code);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (res.account != null) {
      await MeluneAppScope.of(context).commitLogin(res.account!);
      if (mounted) Navigator.of(context).maybePop();
    } else {
      setState(() {
        _errorMsg = res.message;
        _showRiskRescue = res.message.contains('安全') ||
            res.message.contains('验证') ||
            res.message.contains('风险');
      });
    }
  }

  Future<void> _submitPassword() async {
    final user = _userCtrl.text.trim();
    final pwd = _pwdCtrl.text;
    if (user.isEmpty || pwd.isEmpty) {
      setState(() => _errorMsg = '请输入酷狗账号/手机号与密码');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = '';
      _showRiskRescue = false;
    });
    final res = await KugouApi.instance.loginByPassword(user, pwd);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (res.account != null) {
      await MeluneAppScope.of(context).commitLogin(res.account!);
      if (mounted) Navigator.of(context).maybePop();
    } else {
      setState(() {
        _errorMsg = res.message;
        _showRiskRescue = res.isRiskControl;
      });
    }
  }

  /// Risk-control WebView verification fallback via native `openWebLogin`.
  Future<void> _launchWebCaptchaFallback() async {
    MeluneNativeSystem.instance.haptic('light');
    final res = await MeluneNativeSystem.instance.openWebLogin({
      'url': 'https://www.kugou.com/',
      'title': '酷狗网页安全验证',
      'cookieUrls': [
        'https://www.kugou.com/',
        'https://m.kugou.com/',
        'https://login-user.kugou.com/',
      ],
      'requiredCookieGroups': [
        ['t', 'KugooID'],
        ['token', 'userid'],
      ],
    });
    if (!mounted) return;
    final cookies = res['cookies'] is Map
        ? Map<String, dynamic>.from(res['cookies'] as Map)
        : const <String, dynamic>{};
    final tok = (cookies['t'] ?? cookies['token'] ?? '').toString().trim();
    final uid = (cookies['KugooID'] ?? cookies['userid'] ?? '').toString().trim();
    if (res['ok'] == true && tok.isNotEmpty && uid.isNotEmpty) {
      await MeluneAppScope.of(context).commitLogin(
        AccountProfile(userid: uid, token: tok, nickname: '弥音用户'),
      );
      if (mounted) Navigator.of(context).maybePop();
      return;
    }
    if (res['cancelled'] != true) {
      setState(() {
        _errorMsg = (res['error'] ?? '网页未获取到酷狗会话凭证，建议改用微信一键或扫码登录').toString();
      });
    }
  }

  Future<void> _initKugouQr() async {
    _qrTimer?.cancel();
    setState(() {
      _qrSession = null;
      _qrImageBytes = null;
      _qrStatus = '正在生成酷狗二维码…';
    });
    final sess = await KugouApi.instance.createLoginQr();
    if (!mounted) return;
    if (sess == null) {
      setState(() => _qrStatus = '生成二维码失败，点击刷新重试');
      return;
    }
    Uint8List? imgBytes;
    if (sess.rawBase64.isNotEmpty) {
      try {
        final clean = sess.rawBase64.contains('base64,')
            ? sess.rawBase64.split('base64,').last
            : sess.rawBase64;
        imgBytes = base64Decode(clean.trim());
      } catch (_) {}
    }
    setState(() {
      _qrSession = sess;
      _qrImageBytes = imgBytes;
      _qrStatus = '使用酷狗音乐 App 扫码确认登录';
    });
    _qrTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final poll = await KugouApi.instance.checkLoginQr(sess.key);
      if (!mounted) return;
      if (poll.status == 0) {
        _qrTimer?.cancel();
        setState(() => _qrStatus = '二维码已过期，请点击刷新');
      } else if (poll.status == 2) {
        setState(() => _qrStatus = '已扫码，请在酷狗 App 内点击确认…');
      } else if (poll.status == 4 && poll.token.isNotEmpty) {
        _qrTimer?.cancel();
        await MeluneAppScope.of(context).commitLogin(
          AccountProfile(
            userid: poll.userid,
            token: poll.token,
            nickname: poll.nickname.isNotEmpty ? poll.nickname : '弥音用户',
            avatarUrl: poll.avatarUrl,
          ),
        );
        if (mounted) Navigator.of(context).maybePop();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // Unified Single-Surface Sheet (ZERO double-boxed inner dark container or gray bottom seam!)
    return AppleGlassSheetSurface(
      maxHeightFactor: 0.88,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.paddingOf(context).bottom + 30,
              ),
              physics: const BouncingScrollPhysics(),
              child: Column(
                children: [
                  // Crescent-Moon MeluneBrandMark (size 40) + Clean Title Header
                  Row(
                    children: [
                      const MeluneBrandMark(size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '登录酷狗账号',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            Text(
                              '纯端侧直连加密登录 · 凭证仅保存在本机沙盒',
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
                  const SizedBox(height: 16),

                  // 4-Mode Switcher
                  AppleGlassSegmentBar<_LoginMode>(
                    value: _mode,
                    onChanged: _switchMode,
                    segments: const [
                      (_LoginMode.wechat, '微信'),
                      (_LoginMode.sms, '验证码'),
                      (_LoginMode.password, '密码'),
                      (_LoginMode.qr, '扫码'),
                    ],
                  ),
                  const SizedBox(height: 20),

                  if (_mode == _LoginMode.wechat) _buildWeChatPane(context),
                  if (_mode == _LoginMode.sms) _buildSmsPane(context),
                  if (_mode == _LoginMode.password) _buildPasswordPane(context),
                  if (_mode == _LoginMode.qr) _buildKugouQrPane(context),

                  if (_errorMsg.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: const Color(0x1CFF453A),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _errorMsg,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: Color(0xFFFF453A),
                            ),
                          ),
                          if (_showRiskRescue) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                AppleGlassPillButton(
                                  label: '改用微信一键登录',
                                  height: 32,
                                  horizontalPadding: 12,
                                  fontSize: 12,
                                  accentFill: true,
                                  onTap: () => _switchMode(_LoginMode.wechat),
                                ),
                                AppleGlassPillButton(
                                  label: '改用酷狗扫码',
                                  height: 32,
                                  horizontalPadding: 12,
                                  fontSize: 12,
                                  onTap: () => _switchMode(_LoginMode.qr),
                                ),
                                AppleGlassPillButton(
                                  icon: CupertinoIcons.globe,
                                  label: '网页安全验证登录',
                                  height: 32,
                                  horizontalPadding: 12,
                                  fontSize: 12,
                                  onTap: _launchWebCaptchaFallback,
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWeChatPane(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Column(
      children: [
        Container(
          width: 54,
          height: 54,
          decoration: const BoxDecoration(
            color: Color(0xFF07C160),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: const Icon(
            CupertinoIcons.chat_bubble_2_fill,
            size: 26,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '微信扫码登录（需另一台设备拍码）',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 8),
        // Clear WeChat Open SDK camera-only notice (Fixes #154!)
        Container(
          key: const ValueKey('wechat_camera_only_notice'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: dark ? const Color(0x22FF9F0A) : const Color(0x18FF9500),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: dark ? const Color(0x48FF9F0A) : const Color(0x40FF9500),
              width: 0.8,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1.5),
                child: Icon(
                  CupertinoIcons.exclamationmark_triangle_fill,
                  size: 15,
                  color: Color(0xFFFF9F0A),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '微信安全限制：此登录码仅支持使用另一台设备（副机/平板/电脑）微信摄像头扫一扫，不支持相册选图或长按识别。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_wxShowQr && _wxQrBytes != null) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              boxShadow: AppleSurfaceTokens.elevatedShadows(context),
            ),
            child: Image.memory(_wxQrBytes!, width: 184, height: 184),
          ),
          const SizedBox(height: 10),
        ] else ...[
          AppleGlassPillButton(
            icon: CupertinoIcons.qrcode,
            label: _wxLoading ? '正在获取微信登录码…' : '显示微信登录二维码（供副机拍码）',
            height: 40,
            fontSize: 13,
            onTap: _wxLoading ? () {} : _loadWxQrAuto,
          ),
          const SizedBox(height: 10),
        ],
        if (_wxStatus.isNotEmpty) ...[
          Text(
            _wxStatus,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: ApplePalette.accent(context),
            ),
          ),
          const SizedBox(height: 12),
        ],
        SizedBox(
          width: double.infinity,
          child: AppleGlassPillButton(
            key: const ValueKey('wechat_switch_sms_btn'),
            icon: CupertinoIcons.chat_bubble_text_fill,
            label: '只有一台手机？改用手机验证码登录',
            accentFill: true,
            height: 44,
            fontSize: 13.5,
            onTap: () => _switchMode(_LoginMode.sms),
          ),
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            Expanded(
              child: AppleGlassPillButton(
                icon: CupertinoIcons.share,
                label: '转发到电脑/副机拍码',
                height: 39,
                fontSize: 12.5,
                onTap: () => _handleWeChatOneTap(shareMode: true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppleGlassPillButton(
                icon: CupertinoIcons.qrcode,
                label: '改用酷狗扫码',
                height: 39,
                fontSize: 12.5,
                onTap: () => _switchMode(_LoginMode.qr),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSmsPane(BuildContext context) {
    return Column(
      children: [
        _LoginField(
          controller: _mobileCtrl,
          keyboardType: TextInputType.phone,
          hint: '输入 11 位中国大陆手机号',
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _LoginField(
                controller: _codeCtrl,
                keyboardType: TextInputType.number,
                hint: '输入 6 位短信验证码',
              ),
            ),
            const SizedBox(width: 8),
            AppleGlassPillButton(
              label: _smsCountdown > 0 ? '${_smsCountdown}s' : '获取验证码',
              height: 44,
              horizontalPadding: 14,
              fontSize: 13,
              onTap: _smsCountdown > 0 || _submitting ? () {} : _sendSms,
            ),
          ],
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: AppleGlassPillButton(
            label: _submitting ? '登录中…' : '验证码登录',
            accentFill: true,
            height: 46,
            onTap: _submitting ? () {} : _submitSms,
          ),
        ),
      ],
    );
  }

  Widget _buildPasswordPane(BuildContext context) {
    return Column(
      children: [
        _LoginField(
          controller: _userCtrl,
          hint: '酷狗号 / 手机号 / 邮箱',
        ),
        const SizedBox(height: 10),
        _LoginField(
          controller: _pwdCtrl,
          obscureText: true,
          hint: '输入登录密码',
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: AppleGlassPillButton(
            label: _submitting ? '登录中…' : '密码登录',
            accentFill: true,
            height: 46,
            onTap: _submitting ? () {} : _submitPassword,
          ),
        ),
        const SizedBox(height: 12),
        AppleGlassPillButton(
          icon: CupertinoIcons.globe,
          label: '遇到人机滑块？使用网页安全验证登录',
          height: 36,
          horizontalPadding: 14,
          fontSize: 12,
          onTap: _launchWebCaptchaFallback,
        ),
      ],
    );
  }

  Widget _buildKugouQrPane(BuildContext context) {
    return Column(
      children: [
        if (_qrImageBytes != null)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Image.memory(
              _qrImageBytes!,
              width: 192,
              height: 192,
              fit: BoxFit.contain,
            ),
          )
        else if (_qrSession != null && _qrSession!.qrUrl.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: CustomPaint(
              size: const Size(188, 188),
              painter: _LoginQrCodePainter(_qrSession!.qrUrl),
            ),
          )
        else
          SizedBox(
            height: 192,
            child: Center(
              child: Icon(
                CupertinoIcons.qrcode,
                size: 46,
                color: ApplePalette.tertiaryLabel(context),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Text(
          _qrStatus,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppleGlassPillButton(
              icon: CupertinoIcons.refresh,
              label: '刷新二维码',
              height: 38,
              fontSize: 13,
              onTap: _initKugouQr,
            ),
            if (_qrSession != null && _qrSession!.qrUrl.isNotEmpty) ...[
              const SizedBox(width: 10),
              AppleGlassPillButton(
                icon: CupertinoIcons.arrow_up_right_square,
                label: '打开授权页',
                height: 38,
                fontSize: 13,
                accentFill: true,
                onTap: () => MeluneNativeSystem.instance.openExternalUrl(_qrSession!.qrUrl),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _LoginField extends StatelessWidget {
  const _LoginField({
    required this.controller,
    required this.hint,
    this.obscureText = false,
    this.keyboardType,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscureText;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(14),
      ),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        keyboardType: keyboardType,
        style: TextStyle(fontSize: 14, color: ApplePalette.label(context)),
        decoration: InputDecoration.collapsed(hintText: hint),
      ),
    );
  }
}

class _LoginQrCodePainter extends CustomPainter {
  _LoginQrCodePainter(this.data);
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    final qr = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final img = QrImage(qr);
    final count = img.moduleCount;
    final cell = size.width / count;
    final paint = Paint()..color = const Color(0xFF000000);
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (img.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.3, cell + 0.3),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LoginQrCodePainter old) => old.data != data;
}
