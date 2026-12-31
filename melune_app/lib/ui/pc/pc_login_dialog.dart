import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_prism_theme.dart';
import 'package:prism_ui/prism_ui.dart' show Surface;
import 'package:qr/qr.dart';

/// Opens the Centered Desktop-Native KuGou Login Modal (`520px` Frosted Optical Glass).
/// Defaults straight to HD WeChat / KuGou QR scanning with pure desktop copy
/// (ZERO mobile "只有一台手机？" / "转发到电脑/副机拍码" leak!).
Future<void> showPcLoginDialog(
  BuildContext context, {
  bool autoLoadQr = true,
}) {
  final app = MeluneAppScope.of(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭登录窗口',
    barrierColor: const Color(0x8A05070D),
    transitionDuration: const Duration(milliseconds: 210),
    pageBuilder: (dialogCtx, _, _) => MeluneAppScope(
      state: app,
      child: Center(
        child: PcLoginDialogBody(
          autoLoadQr: autoLoadQr,
          onClose: () => Navigator.of(dialogCtx).maybePop(),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

enum PcLoginTab { wechatQr, kugouQr, sms, password }

class PcLoginDialogBody extends StatefulWidget {
  const PcLoginDialogBody({
    super.key,
    required this.onClose,
    this.autoLoadQr = true,
    this.initialTab = PcLoginTab.wechatQr,
  });

  final VoidCallback onClose;
  final bool autoLoadQr;
  final PcLoginTab initialTab;

  @override
  State<PcLoginDialogBody> createState() => _PcLoginDialogBodyState();
}

class _PcLoginDialogBodyState extends State<PcLoginDialogBody> {
  late PcLoginTab _tab = widget.initialTab;
  bool _submitting = false;
  String _errorMsg = '';

  // WeChat QR state
  KugouWxSession? _wxSession;
  Uint8List? _wxQrBytes;
  bool _wxLoading = false;
  String _wxStatus = '请使用手机微信「扫一扫」扫描二维码登录';
  int _wxPollSeq = 0;

  // KuGou QR state
  KugouQrSession? _qrSession;
  Uint8List? _qrImageBytes;
  bool _qrLoading = false;
  String _qrStatus = '请使用手机酷狗音乐 App 扫码确认登录';
  Timer? _qrTimer;

  // SMS & Password controllers
  final TextEditingController _mobileCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _userCtrl = TextEditingController();
  final TextEditingController _pwdCtrl = TextEditingController();
  final FocusNode _mobileFocus = FocusNode();
  final FocusNode _codeFocus = FocusNode();
  final FocusNode _userFocus = FocusNode();
  final FocusNode _pwdFocus = FocusNode();
  final FocusNode _dialogKeyFocus = FocusNode();
  int _smsCountdown = 0;
  Timer? _smsTimer;

  @override
  void initState() {
    super.initState();
    if (widget.autoLoadQr) {
      if (_tab == PcLoginTab.wechatQr) {
        unawaited(_loadWeChatQr());
      } else if (_tab == PcLoginTab.kugouQr) {
        unawaited(_loadKugouQr());
      }
    }
  }

  @override
  void dispose() {
    _stopAllPolling();
    _smsTimer?.cancel();
    _mobileCtrl.dispose();
    _codeCtrl.dispose();
    _userCtrl.dispose();
    _pwdCtrl.dispose();
    _mobileFocus.dispose();
    _codeFocus.dispose();
    _userFocus.dispose();
    _pwdFocus.dispose();
    _dialogKeyFocus.dispose();
    super.dispose();
  }

  void _stopAllPolling() {
    _wxPollSeq += 1;
    _qrTimer?.cancel();
    _qrTimer = null;
  }

  void _selectTab(PcLoginTab next) {
    if (_tab == next) return;
    _stopAllPolling();
    setState(() {
      _tab = next;
      _errorMsg = '';
    });
    if (widget.autoLoadQr) {
      if (next == PcLoginTab.wechatQr) {
        unawaited(_loadWeChatQr());
      } else if (next == PcLoginTab.kugouQr) {
        unawaited(_loadKugouQr());
      }
    }
  }

  Future<void> _loadWeChatQr({bool forceRefresh = false}) async {
    if (!forceRefresh && _wxSession != null && _wxQrBytes != null) {
      unawaited(_pollWeChat(_wxSession!.uuid));
      return;
    }
    _stopAllPolling();
    setState(() {
      _wxSession = null;
      _wxQrBytes = null;
      _wxLoading = true;
      _errorMsg = '';
      _wxStatus = '正在生成高清微信登录二维码…';
    });
    final sess = await KugouApi.instance.createWxLogin();
    if (!mounted || _tab != PcLoginTab.wechatQr) return;
    if (sess == null) {
      setState(() {
        _wxLoading = false;
        _wxStatus = '微信二维码获取失败，请点击下方刷新重试';
        _errorMsg = '无法连接微信开放平台，请检查网络或改用酷狗扫码/验证码登录';
      });
      return;
    }
    Uint8List? bytes;
    try {
      bytes = base64Decode(sess.rawBase64);
    } catch (_) {}
    setState(() {
      _wxSession = sess;
      _wxQrBytes = bytes;
      _wxLoading = false;
      _wxStatus = '请使用手机微信「扫一扫」，确认后自动完成登录';
    });
    unawaited(_pollWeChat(sess.uuid));
  }

  Future<void> _pollWeChat(String uuid) async {
    final mySeq = ++_wxPollSeq;
    while (mounted && mySeq == _wxPollSeq && _tab == PcLoginTab.wechatQr) {
      final res = await KugouApi.instance.checkWxLogin(uuid);
      if (!mounted || mySeq != _wxPollSeq) return;
      if (res.errCode == 405 && res.wxCode.isNotEmpty) {
        setState(() => _wxStatus = '微信已确认，正在安全写入酷狗会话…');
        final login = await KugouApi.instance.loginByOpenPlat(res.wxCode);
        if (!mounted || mySeq != _wxPollSeq) return;
        if (login.account != null) {
          await MeluneAppScope.of(context).commitLogin(login.account!);
          if (mounted) widget.onClose();
          return;
        }
        setState(() {
          _errorMsg = login.message;
          _wxStatus = '微信授权已完成，但登录失败，请刷新二维码重试';
        });
        return;
      } else if (res.errCode == 404) {
        setState(() => _wxStatus = '已扫描二维码，请在手机微信中点击「允许」…');
      } else if (res.errCode == 402 || res.errCode == 403) {
        setState(() {
          _wxSession = null;
          _wxQrBytes = null;
          _wxStatus = res.errCode == 403
              ? '已取消授权，请点击刷新重新生成二维码'
              : '二维码已过期，请点击刷新重新生成';
        });
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1400));
    }
  }

  Future<void> _loadKugouQr() async {
    _stopAllPolling();
    setState(() {
      _qrSession = null;
      _qrImageBytes = null;
      _qrLoading = true;
      _errorMsg = '';
      _qrStatus = '正在生成酷狗登录二维码…';
    });
    final sess = await KugouApi.instance.createLoginQr();
    if (!mounted || _tab != PcLoginTab.kugouQr) return;
    if (sess == null) {
      setState(() {
        _qrLoading = false;
        _qrStatus = '二维码生成失败，请点击刷新重试';
      });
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
      _qrLoading = false;
      _qrStatus = '请打开手机酷狗音乐 App 扫码确认登录';
    });
    _qrTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final poll = await KugouApi.instance.checkLoginQr(sess.key);
      if (!mounted || _tab != PcLoginTab.kugouQr) return;
      if (poll.status == 0) {
        _qrTimer?.cancel();
        setState(() => _qrStatus = '二维码已过期，请点击刷新重新生成');
      } else if (poll.status == 2) {
        setState(() => _qrStatus = '已扫码，请在酷狗 App 中点击确认登录…');
      } else if (poll.status == 4 && poll.token.isNotEmpty) {
        _qrTimer?.cancel();
        await MeluneAppScope.of(context).commitLogin(
          AccountProfile(
            userid: poll.userid,
            token: poll.token,
            nickname: poll.nickname.isNotEmpty ? poll.nickname : '弥音听众',
            avatarUrl: poll.avatarUrl,
          ),
        );
        if (mounted) widget.onClose();
      }
    });
  }

  Future<void> _sendSms() async {
    final mobile = _mobileCtrl.text.trim();
    if (mobile.length < 11) {
      setState(() => _errorMsg = '请输入正确的 11 位手机号码');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = '';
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
      setState(() => _errorMsg = res.message);
    }
  }

  Future<void> _submitSms() async {
    final mobile = _mobileCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    if (mobile.length < 11 || code.isEmpty) {
      setState(() => _errorMsg = '请填写手机号与短信验证码');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = '';
    });
    final res = await KugouApi.instance.loginBySms(mobile, code);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (res.account != null) {
      await MeluneAppScope.of(context).commitLogin(res.account!);
      if (mounted) widget.onClose();
    } else {
      setState(() => _errorMsg = res.message);
    }
  }

  Future<void> _submitPassword() async {
    final user = _userCtrl.text.trim();
    final pwd = _pwdCtrl.text;
    if (user.isEmpty || pwd.isEmpty) {
      setState(() => _errorMsg = '请输入酷狗账号/手机号与登录密码');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = '';
    });
    final res = await KugouApi.instance.loginByPassword(user, pwd);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (res.account != null) {
      await MeluneAppScope.of(context).commitLogin(res.account!);
      if (mounted) widget.onClose();
    } else {
      setState(() => _errorMsg = res.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);

    return Focus(
      focusNode: _dialogKeyFocus,
      onKeyEvent: (_, ev) {
        if (ev is KeyDownEvent && ev.logicalKey == LogicalKeyboardKey.escape) {
          widget.onClose();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 590),
        child: PcGlassSurface(
          key: const ValueKey('pc_login_dialog'),
          borderRadius: 24,
          blurSigma: 18,
          backgroundColor:
              dark ? const Color(0xEB141824) : const Color(0xF6FFFFFF),
          borderColor:
              dark ? const Color(0x32FFFFFF) : const Color(0x220B0D14),
          padding: const EdgeInsets.fromLTRB(26, 22, 26, 24),
          child: Surface(
            color: const Color(0x00000000),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    const MeluneBrandMark(size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '登录酷狗账号',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.35,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 2),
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
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: widget.onClose,
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: ApplePalette.subtleFill(context),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            CupertinoIcons.xmark,
                            size: 13.5,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Desktop 4-Mode Tab Strip (QR methods first!)
                Container(
                  height: 36,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: dark
                        ? const Color(0x18FFFFFF)
                        : const Color(0x0E0B0D14),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      for (final item in const [
                        (PcLoginTab.wechatQr, '微信扫码'),
                        (PcLoginTab.kugouQr, '酷狗扫码'),
                        (PcLoginTab.sms, '短信验证'),
                        (PcLoginTab.password, '密码登录'),
                      ])
                        Expanded(
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _selectTab(item.$1),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _tab == item.$1
                                      ? (dark
                                          ? const Color(0x2FFFFFFF)
                                          : const Color(0xFFFFFFFF))
                                      : const Color(0x00000000),
                                  borderRadius: BorderRadius.circular(8.5),
                                  boxShadow: _tab == item.$1
                                      ? [
                                          BoxShadow(
                                            color: const Color(0xFF000000)
                                                .withValues(
                                              alpha: dark ? 0.22 : 0.07,
                                            ),
                                            blurRadius: 8,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Text(
                                  item.$2,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: _tab == item.$1
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _tab == item.$1
                                        ? ApplePalette.label(context)
                                        : ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Main Content Body
                switch (_tab) {
                  PcLoginTab.wechatQr => _buildWeChatQrPane(context, dark, accent),
                  PcLoginTab.kugouQr => _buildKugouQrPane(context, dark, accent),
                  PcLoginTab.sms => _buildSmsPane(context, dark, accent),
                  PcLoginTab.password => _buildPasswordPane(context, dark, accent),
                },

                if (_errorMsg.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x1FFF453A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0x45FF453A),
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      _errorMsg,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFFF6961),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWeChatQrPane(BuildContext context, bool dark, Color accent) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _QrCardFrame(
          loading: _wxLoading,
          imageBytes: _wxQrBytes,
          fallbackQrText: '',
          badgeColor: const Color(0xFF07C160),
          badgeIcon: CupertinoIcons.chat_bubble_2_fill,
          badgeLabel: '微信安全登录',
        ),
        const SizedBox(height: 16),
        Text(
          '微信扫码 · 一键授权同步',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          _wxStatus,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppleGlassPillButton(
              icon: CupertinoIcons.refresh,
              label: _wxLoading ? '获取中…' : '刷新微信二维码',
              height: 34,
              horizontalPadding: 15,
              fontSize: 12.5,
              onTap: () => unawaited(_loadWeChatQr(forceRefresh: true)),
            ),
            const SizedBox(width: 10),
            AppleGlassPillButton(
              icon: CupertinoIcons.qrcode,
              label: '改用酷狗 App 扫码',
              height: 34,
              horizontalPadding: 14,
              fontSize: 12.5,
              onTap: () => _selectTab(PcLoginTab.kugouQr),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildKugouQrPane(BuildContext context, bool dark, Color accent) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _QrCardFrame(
          loading: _qrLoading,
          imageBytes: _qrImageBytes,
          fallbackQrText: _qrSession?.qrUrl ?? '',
          badgeColor: accent,
          badgeIcon: CupertinoIcons.qrcode,
          badgeLabel: '酷狗 App 扫码',
        ),
        const SizedBox(height: 16),
        Text(
          '酷狗音乐 App 扫码登录',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          _qrStatus,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
        const SizedBox(height: 16),
        AppleGlassPillButton(
          icon: CupertinoIcons.refresh,
          label: _qrLoading ? '生成中…' : '刷新二维码',
          height: 34,
          horizontalPadding: 16,
          fontSize: 12.5,
          onTap: () => unawaited(_loadKugouQr()),
        ),
      ],
    );
  }

  Widget _buildSmsPane(BuildContext context, bool dark, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _DesktopInputField(
          label: '中国大陆手机号',
          placeholder: '请输入 11 位手机号',
          controller: _mobileCtrl,
          focusNode: _mobileFocus,
          icon: CupertinoIcons.phone,
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: _DesktopInputField(
                label: '短信验证码',
                placeholder: '请输入 6 位验证码',
                controller: _codeCtrl,
                focusNode: _codeFocus,
                icon: CupertinoIcons.lock_shield,
                onSubmitted: (_) => unawaited(_submitSms()),
              ),
            ),
            const SizedBox(width: 10),
            AppleGlassPillButton(
              label: _smsCountdown > 0 ? '${_smsCountdown}s 后重发' : '获取验证码',
              height: 40,
              horizontalPadding: 14,
              fontSize: 12.5,
              onTap: () {
                if (!_submitting && _smsCountdown <= 0) unawaited(_sendSms());
              },
            ),
          ],
        ),
        const SizedBox(height: 22),
        AppleGlassPillButton(
          icon: CupertinoIcons.checkmark_shield_fill,
          label: _submitting ? '正在验证登录…' : '登录酷狗账号',
          accentFill: true,
          height: 42,
          fontSize: 13.5,
          onTap: () {
            if (!_submitting) unawaited(_submitSms());
          },
        ),
      ],
    );
  }

  Widget _buildPasswordPane(BuildContext context, bool dark, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _DesktopInputField(
          label: '酷狗账号 / 手机号',
          placeholder: '输入手机号、酷狗号或绑定邮箱',
          controller: _userCtrl,
          focusNode: _userFocus,
          icon: CupertinoIcons.person,
        ),
        const SizedBox(height: 14),
        _DesktopInputField(
          label: '登录密码',
          placeholder: '输入账号密码（本地加密直连）',
          controller: _pwdCtrl,
          focusNode: _pwdFocus,
          icon: CupertinoIcons.lock,
          obscureText: true,
          onSubmitted: (_) => unawaited(_submitPassword()),
        ),
        const SizedBox(height: 22),
        AppleGlassPillButton(
          icon: CupertinoIcons.arrow_right_circle_fill,
          label: _submitting ? '正在登录…' : '立即登录',
          accentFill: true,
          height: 42,
          fontSize: 13.5,
          onTap: () {
            if (!_submitting) unawaited(_submitPassword());
          },
        ),
      ],
    );
  }
}

class _QrCardFrame extends StatelessWidget {
  const _QrCardFrame({
    required this.loading,
    required this.imageBytes,
    required this.fallbackQrText,
    required this.badgeColor,
    required this.badgeIcon,
    required this.badgeLabel,
  });

  final bool loading;
  final Uint8List? imageBytes;
  final String fallbackQrText;
  final Color badgeColor;
  final IconData badgeIcon;
  final String badgeLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 204,
          height: 204,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFFFF),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF000000).withValues(alpha: 0.22),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: loading
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(badgeIcon, size: 34, color: badgeColor),
                    const SizedBox(height: 10),
                    const Text(
                      '正在生成二维码…',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF5A6275),
                      ),
                    ),
                  ],
                )
              : imageBytes != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        imageBytes!,
                        width: 176,
                        height: 176,
                        fit: BoxFit.contain,
                      ),
                    )
                  : fallbackQrText.isNotEmpty
                      ? CustomPaint(
                          size: const Size.square(176),
                          painter: _PcQrCodePainter(fallbackQrText),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(badgeIcon, size: 40, color: badgeColor),
                            const SizedBox(height: 8),
                            Text(
                              badgeLabel,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF2C3240),
                              ),
                            ),
                          ],
                        ),
        ),
      ],
    );
  }
}

class _PcQrCodePainter extends CustomPainter {
  const _PcQrCodePainter(this.data);
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    try {
      final qr = QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M);
      final img = QrImage(qr);
      final count = img.moduleCount;
      final cell = size.width / count;
      final paint = Paint()..color = const Color(0xFF0E121B);
      for (var y = 0; y < count; y++) {
        for (var x = 0; x < count; x++) {
          if (img.isDark(y, x)) {
            canvas.drawRect(
              Rect.fromLTWH(x * cell, y * cell, cell + 0.35, cell + 0.35),
              paint,
            );
          }
        }
      }
    } catch (_) {}
  }

  @override
  bool shouldRepaint(covariant _PcQrCodePainter oldDelegate) =>
      oldDelegate.data != data;
}

class _DesktopInputField extends StatefulWidget {
  const _DesktopInputField({
    required this.label,
    required this.placeholder,
    required this.controller,
    required this.focusNode,
    required this.icon,
    this.obscureText = false,
    this.onSubmitted,
  });

  final String label;
  final String placeholder;
  final TextEditingController controller;
  final FocusNode focusNode;
  final IconData icon;
  final bool obscureText;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_DesktopInputField> createState() => _DesktopInputFieldState();
}

class _DesktopInputFieldState extends State<_DesktopInputField> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onState);
    widget.controller.addListener(_onState);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onState);
    widget.controller.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: dark ? const Color(0x16FFFFFF) : const Color(0x0E0B0D14),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: widget.focusNode.hasFocus
                  ? accent.withValues(alpha: 0.72)
                  : ApplePalette.hairline(context),
              width: 0.9,
            ),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 15, color: ApplePalette.tertiaryLabel(context)),
              const SizedBox(width: 9),
              Expanded(
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    if (widget.controller.text.isEmpty)
                      IgnorePointer(
                        child: Text(
                          widget.placeholder,
                          style: TextStyle(
                            fontSize: 13,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ),
                    EditableText(
                      controller: widget.controller,
                      focusNode: widget.focusNode,
                      obscureText: widget.obscureText,
                      style: DefaultTextStyle.of(context).style.copyWith(
                        fontSize: 13.5,
                        color: ApplePalette.label(context),
                      ),
                      cursorColor: accent,
                      backgroundCursorColor: const Color(0x00000000),
                      onSubmitted: widget.onSubmitted,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
