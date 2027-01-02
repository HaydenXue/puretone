import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/services/sync/webdav_sync_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:qr/qr.dart';

/// Pure Native Two-Column Desktop MELUNE Connect 2.0 Workbench (`PcConnectView`):
/// - Left Rail (`344px`): Local PC identity + Rename + HD Pairing QR + 6-digit PIN + NIC selector + Windows Firewall fix
/// - Right Pane (`Expanded`): Segmented Desktop Deck (`遥控与已连设备 | 局域网雷达 | 无损 NAS & WebDAV`)
class PcConnectView extends StatefulWidget {
  const PcConnectView({super.key, required this.pc});

  final PcWorkspaceState pc;

  @override
  State<PcConnectView> createState() => _PcConnectViewState();
}

class _PcConnectViewState extends State<PcConnectView> {
  final MeluneConnectService _svc = MeluneConnectService.instance;
  int _rightTab = 0; // 0 = 遥控与连接, 1 = 附近雷达, 2 = NAS & WebDAV

  final TextEditingController _renameCtrl = TextEditingController();
  final FocusNode _renameFocus = FocusNode();
  bool _editingName = false;

  final TextEditingController _ipCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController(text: '43828');
  final TextEditingController _pinCtrl = TextEditingController();
  final FocusNode _ipFocus = FocusNode();
  final FocusNode _portFocus = FocusNode();
  final FocusNode _pinFocus = FocusNode();
  bool _pairingBusy = false;

  final TextEditingController _nasQueryCtrl = TextEditingController();
  final FocusNode _nasQueryFocus = FocusNode();

  WebDavConfig _wdCfg = const WebDavConfig();
  final TextEditingController _wdUrlCtrl = TextEditingController();
  final TextEditingController _wdUserCtrl = TextEditingController();
  final TextEditingController _wdPassCtrl = TextEditingController();
  final FocusNode _wdUrlFocus = FocusNode();
  final FocusNode _wdUserFocus = FocusNode();
  final FocusNode _wdPassFocus = FocusNode();
  bool _wdBusy = false;

  @override
  void initState() {
    super.initState();
    _svc.addListener(_onSvc);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      await _svc.ensureHostReadyForDiscovery(app);
      unawaited(_svc.discoverPeers(app: app));
      final cfg = await WebDavSyncService.instance.loadConfig();
      if (mounted) {
        setState(() {
          _wdCfg = cfg;
          _wdUrlCtrl.text = cfg.endpointUrl;
          _wdUserCtrl.text = cfg.username;
          _wdPassCtrl.text = cfg.password;
        });
      }
    });
  }

  void _onSvc() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _svc.removeListener(_onSvc);
    _renameCtrl.dispose();
    _renameFocus.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _pinCtrl.dispose();
    _ipFocus.dispose();
    _portFocus.dispose();
    _pinFocus.dispose();
    _nasQueryCtrl.dispose();
    _nasQueryFocus.dispose();
    _wdUrlCtrl.dispose();
    _wdUserCtrl.dispose();
    _wdPassCtrl.dispose();
    _wdUrlFocus.dispose();
    _wdUserFocus.dispose();
    _wdPassFocus.dispose();
    super.dispose();
  }

  Future<void> _submitManualPair(MeluneAppState app) async {
    final ip = _ipCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 43828;
    final pin = _pinCtrl.text.trim();
    if (ip.isEmpty || pin.length < 4) {
      app.showToast('请填写对端局域网 IP 与配对 PIN 码');
      return;
    }
    setState(() => _pairingBusy = true);
    final res = await _svc.pairWithPeer(ip: ip, port: port, pin: pin);
    if (!mounted) return;
    setState(() => _pairingBusy = false);
    app.showToast(res.message);
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);

    return Column(
      key: const ValueKey('pc_connect_view'),
      children: [
        // Responsive Top Header (zero overflow on narrow windows)
        LayoutBuilder(
          builder: (_, box) {
            final narrow = box.maxWidth < 740;
            final titleBlock = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '弥音接力 2.0',
                      style: TextStyle(
                        fontSize: narrow ? 22 : 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: (_svc.hostRunning
                                ? const Color(0xFF30D158)
                                : ApplePalette.tertiaryLabel(context))
                            .withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6.5,
                            height: 6.5,
                            decoration: BoxDecoration(
                              color: _svc.hostRunning
                                  ? const Color(0xFF30D158)
                                  : ApplePalette.tertiaryLabel(context),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _svc.hostRunning
                                ? '局域网服务在线 · ${_svc.hostIp}:${_svc.hostPort}'
                                : '接力服务未启动',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _svc.hostRunning
                                  ? const Color(0xFF30D158)
                                  : ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '手机 / 平板 / 电脑 / TV 局域网扫码互控 · 同账号免密直连 · 无损 NAS 串流与 WebDAV 同步',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            );
            final fwBtn = AppleGlassPillButton(
              icon: CupertinoIcons.shield_lefthalf_fill,
              label: '一键放行 Windows 防火墙',
              height: 34,
              horizontalPadding: 13,
              fontSize: 12,
              onTap: () async {
                final ok =
                    await DesktopWindowBridge.instance.allowConnectFirewall();
                app.showToast(
                  ok
                      ? '已请求放行弥音局域网端口（UDP 43827 / TCP）'
                      : '当前环境无需或未能自动添加防火墙规则',
                );
              },
            );
            return Padding(
              padding: EdgeInsets.fromLTRB(
                narrow ? 20 : 28,
                narrow ? 18 : 22,
                narrow ? 20 : 28,
                14,
              ),
              child: narrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        titleBlock,
                        const SizedBox(height: 10),
                        fwBtn,
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: titleBlock),
                        const SizedBox(width: 14),
                        fwBtn,
                      ],
                    ),
            );
          },
        ),
        const AppleHairline(),

        // Two-Column Desktop Workbench Body
        Expanded(
          child: LayoutBuilder(
            builder: (ctx, box) {
              final leftRail = _buildLocalHostRail(context, app, dark, accent);
              final rightDeck = _buildRightDeck(context, app, dark, accent);
              if (box.maxWidth < 860) {
                return ListView(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 120),
                  children: [
                    leftRail,
                    const SizedBox(height: 18),
                    rightDeck,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 346,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 18, 16, 120),
                      physics: const BouncingScrollPhysics(),
                      child: leftRail,
                    ),
                  ),
                  Container(width: 0.75, color: ApplePalette.hairline(context)),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(22, 18, 28, 120),
                      physics: const BouncingScrollPhysics(),
                      child: rightDeck,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildLocalHostRail(
    BuildContext context,
    MeluneAppState app,
    bool dark,
    Color accent,
  ) {
    final pairingUrl = _svc.pairingUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Local Identity & Service Switch Card
        _ConnectCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      CupertinoIcons.desktopcomputer,
                      size: 19,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: _editingName
                        ? Row(
                            children: [
                              Expanded(
                                child: _CompactField(
                                  controller: _renameCtrl,
                                  focusNode: _renameFocus,
                                  placeholder: '输入设备名称',
                                ),
                              ),
                              const SizedBox(width: 6),
                              AppleGlassPillButton(
                                label: '保存',
                                accentFill: true,
                                height: 30,
                                horizontalPadding: 10,
                                fontSize: 11.5,
                                onTap: () async {
                                  await _svc.setCustomDeviceName(
                                    _renameCtrl.text,
                                    app: app,
                                  );
                                  if (mounted) {
                                    setState(() => _editingName = false);
                                  }
                                },
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      _svc.deviceName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: () {
                                        _renameCtrl.text = _svc.deviceName;
                                        setState(() => _editingName = true);
                                        _renameFocus.requestFocus();
                                      },
                                      child: Icon(
                                        CupertinoIcons.pencil,
                                        size: 13.5,
                                        color: ApplePalette.tertiaryLabel(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '本机设备 · ${_svc.localPlatformLabel}',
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
              Row(
                children: [
                  Expanded(
                    child: AppleGlassPillButton(
                      icon: _svc.hostRunning
                          ? CupertinoIcons.stop_circle
                          : CupertinoIcons.play_circle_fill,
                      label: _svc.hostRunning ? '停止本机服务' : '启动局域网接力服务',
                      accentFill: !_svc.hostRunning,
                      height: 34,
                      fontSize: 12,
                      onTap: () => unawaited(
                        _svc.hostRunning
                            ? _svc.stopHost(app)
                            : _svc.startHost(app),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // HD Pairing QR & PIN Card
        _ConnectCard(
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    '手机扫码配对本机',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const Spacer(),
                  if (_svc.hostRunning)
                    AppleGlassPillButton(
                      icon: CupertinoIcons.refresh,
                      label: '刷新 PIN',
                      height: 26,
                      horizontalPadding: 9,
                      fontSize: 11,
                      onTap: () => unawaited(_svc.rotatePin(app)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: 186,
                height: 186,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF000000).withValues(alpha: 0.16),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: _svc.hostRunning && pairingUrl.isNotEmpty
                    ? CustomPaint(
                        size: const Size.square(162),
                        painter: _ConnectQrPainter(pairingUrl),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.qrcode,
                            size: 40,
                            color: accent,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            '启动服务后生成配对码',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF5A6275),
                            ),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 14),
              if (_svc.hostRunning) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '地址 ${_svc.hostIp}:${_svc.hostPort}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontFeatures: const [FontFeature.tabularFigures()],
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '配对 PIN：${_svc.hostPin.isNotEmpty ? _svc.hostPin : '----'}',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                                color: accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                      AppleGlassPillButton(
                        icon: CupertinoIcons.doc_on_doc,
                        label: '复制',
                        height: 28,
                        horizontalPadding: 10,
                        fontSize: 11.5,
                        onTap: () {
                          Clipboard.setData(
                            ClipboardData(
                              text:
                                  '${_svc.hostIp}:${_svc.hostPort} (PIN: ${_svc.hostPin})',
                            ),
                          );
                          app.showToast('已复制局域网地址与 PIN 码');
                        },
                      ),
                    ],
                  ),
                ),
                if (_svc.candidateHostIps.length > 1) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '监听网卡切换（多网卡防 VPN 误选）：',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final ip in _svc.candidateHostIps)
                        AppleGlassPillButton(
                          label: ip,
                          accentFill: ip == _svc.hostIp,
                          height: 26,
                          horizontalPadding: 9,
                          fontSize: 11,
                          onTap: () => unawaited(
                            _svc.selectPreferredHostIp(app, ip),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRightDeck(
    BuildContext context,
    MeluneAppState app,
    bool dark,
    Color accent,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 3-Segment Desktop Tab Switcher
        Row(
          children: [
            for (final t in [
              (0, '遥控与已连设备 (${_svc.connectedClients.length})'),
              (1, '局域网雷达 (${_svc.discoveredPeers.length})'),
              (2, '无损 NAS & WebDAV'),
            ]) ...[
              AppleGlassPillButton(
                label: t.$2,
                accentFill: _rightTab == t.$1,
                height: 34,
                horizontalPadding: 14,
                fontSize: 12.5,
                onTap: () {
                  setState(() => _rightTab = t.$1);
                  if (t.$1 == 1) unawaited(_svc.discoverPeers(app: app));
                  if (t.$1 == 2 && _svc.hasPairedRemote) {
                    unawaited(_svc.fetchRemoteNasTracks());
                  }
                },
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 16),

        switch (_rightTab) {
          0 => _buildControlAndClientsTab(context, app, dark, accent),
          1 => _buildRadarTab(context, app, dark, accent),
          _ => _buildNasAndWebDavTab(context, app, dark, accent),
        },
      ],
    );
  }

  Widget _buildControlAndClientsTab(
    BuildContext context,
    MeluneAppState app,
    bool dark,
    Color accent,
  ) {
    final snap = _svc.remoteSnapshot;
    final track = snap['currentSong'] is Map
        ? Map<String, dynamic>.from(snap['currentSong'] as Map)
        : const <String, dynamic>{};
    final remotePlaying = snap['isPlaying'] == true;
    final remotePosMs = (snap['positionMs'] as num?)?.toInt() ?? 0;
    final remoteDurMs = (snap['durationMs'] as num?)?.toInt() ?? 0;
    final remoteVol = ((snap['volume'] as num?)?.toDouble() ?? 0.8).clamp(0.0, 1.0);
    final posRatio =
        remoteDurMs > 0 ? (remotePosMs / remoteDurMs).clamp(0.0, 1.0) : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Paired Remote Control Deck
        _ConnectCard(
          child: !_svc.hasPairedRemote
              ? Row(
                  children: [
                    Icon(
                      CupertinoIcons.link_circle,
                      size: 32,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '尚未连接远端弥音设备',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '可通过左侧二维码让手机/平板反向接入本机，或在「局域网雷达」与下方手动输入 IP+PIN 配对其他设备。',
                            style: TextStyle(
                              fontSize: 12,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: _svc.remoteOnline
                                ? const Color(0xFF30D158)
                                : const Color(0xFFFF9F0A),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '已连接：${_svc.remoteDeviceName} (${_svc.remoteIp}:${_svc.remotePort})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        AppleGlassPillButton(
                          label: '断开连接',
                          height: 28,
                          horizontalPadding: 11,
                          fontSize: 11.5,
                          onTap: () => unawaited(_svc.unpairRemote()),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        MeluneArtwork(
                          url: (track['coverUrl'] ?? '').toString(),
                          size: 56,
                          radius: 12,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (track['title'] ?? '等待对端播放曲目').toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                (track['artist'] ?? _svc.remoteDeviceName)
                                    .toString(),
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
                        AppleGlassPillButton(
                          icon: CupertinoIcons.backward_fill,
                          label: '上一首',
                          height: 34,
                          horizontalPadding: 11,
                          fontSize: 11.5,
                          onTap: () => unawaited(_svc.sendRemoteCommand('prev')),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassPillButton(
                          icon: remotePlaying
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill,
                          label: remotePlaying ? '暂停' : '播放',
                          accentFill: true,
                          height: 36,
                          horizontalPadding: 14,
                          fontSize: 12,
                          onTap: () =>
                              unawaited(_svc.sendRemoteCommand('togglePlay')),
                        ),
                        const SizedBox(width: 8),
                        AppleGlassPillButton(
                          icon: CupertinoIcons.forward_fill,
                          label: '下一首',
                          height: 34,
                          horizontalPadding: 11,
                          fontSize: 11.5,
                          onTap: () => unawaited(_svc.sendRemoteCommand('next')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // Interactive Remote Progress + Volume Bars
                    Row(
                      children: [
                        Text(
                          formatClockMs(remotePosMs),
                          style: TextStyle(
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _InteractiveBar(
                            value: posRatio,
                            accent: accent,
                            onSeek: (r) {
                              if (remoteDurMs > 0) {
                                unawaited(
                                  _svc.sendRemoteCommand(
                                    'seek',
                                    value: (remoteDurMs * r).round(),
                                  ),
                                );
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          formatClockMs(remoteDurMs),
                          style: TextStyle(
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                        const SizedBox(width: 20),
                        Icon(
                          CupertinoIcons.volume_up,
                          size: 14,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 96,
                          child: _InteractiveBar(
                            value: remoteVol,
                            accent: accent,
                            onSeek: (r) => unawaited(
                              _svc.sendRemoteCommand('volume', value: r),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        AppleGlassPillButton(
                          icon: CupertinoIcons.arrow_up_right_circle,
                          label: '将本机当前曲目接力到对端',
                          height: 32,
                          horizontalPadding: 13,
                          fontSize: 12,
                          onTap: () async {
                            final r = await _svc.pushCurrentTrackToRemote(app);
                            app.showToast(r.message);
                          },
                        ),
                        AppleGlassPillButton(
                          icon: CupertinoIcons.arrow_down_left_circle,
                          label: '拉取对端歌曲到本机继续播',
                          height: 32,
                          horizontalPadding: 13,
                          fontSize: 12,
                          onTap: () async {
                            final r = await _svc.pullRemoteTrackToLocal(app);
                            app.showToast(r.message);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 16),

        // Manual IP + Port + PIN Pairing Card
        _ConnectCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '手动输入局域网地址配对',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 42,
                    child: _CompactField(
                      controller: _ipCtrl,
                      focusNode: _ipFocus,
                      placeholder: '对端 IP（如 192.168.1.25）',
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 88,
                    child: _CompactField(
                      controller: _portCtrl,
                      focusNode: _portFocus,
                      placeholder: '端口',
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 112,
                    child: _CompactField(
                      controller: _pinCtrl,
                      focusNode: _pinFocus,
                      placeholder: '6 位 PIN',
                    ),
                  ),
                  const SizedBox(width: 10),
                  AppleGlassPillButton(
                    icon: CupertinoIcons.link,
                    label: _pairingBusy ? '配对中…' : '立即配对',
                    accentFill: true,
                    height: 34,
                    horizontalPadding: 14,
                    fontSize: 12,
                    onTap: () {
                      if (!_pairingBusy) unawaited(_submitManualPair(app));
                    },
                  ),
                ],
              ),
            ],
          ),
        ),

        if (_svc.connectedClients.isNotEmpty) ...[
          const SizedBox(height: 16),
          _ConnectCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '已接入本机的设备（${_svc.connectedClients.length}）',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 10),
                for (final c in _svc.connectedClients)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.device_phone_portrait,
                          size: 16,
                          color: accent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${c['deviceName'] ?? '弥音设备'} · ${MeluneConnectService.deviceLabelForPlatform((c['platform'] ?? '').toString())}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        AppleGlassPillButton(
                          label: '断开',
                          height: 28,
                          horizontalPadding: 10,
                          fontSize: 11.5,
                          onTap: () => unawaited(
                            _svc.disconnectClient(
                              (c['deviceId'] ?? c['clientId'] ?? '').toString(),
                              app: app,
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
      ],
    );
  }

  Widget _buildRadarTab(
    BuildContext context,
    MeluneAppState app,
    bool dark,
    Color accent,
  ) {
    final peers = _svc.discoveredPeers;
    return _ConnectCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '同一 Wi-Fi / 局域网内的弥音设备',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
              AppleGlassPillButton(
                icon: CupertinoIcons.refresh,
                label: _svc.scanning ? '雷达扫描中…' : '重新扫描',
                height: 30,
                horizontalPadding: 12,
                fontSize: 12,
                onTap: () => unawaited(_svc.discoverPeers(app: app)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (peers.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 34),
              child: Center(
                child: Text(
                  '暂未发现其他在线弥音设备，请确认两端在同一路由器下并已开启弥音接力。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ),
            )
          else
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final p in peers)
                  SizedBox(
                    width: 280,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: ApplePalette.hairline(context),
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            CupertinoIcons.device_laptop,
                            size: 20,
                            color: accent,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (p['deviceName'] ?? '弥音设备').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${p['ip']}:${p['port']}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ApplePalette.tertiaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          AppleGlassPillButton(
                            label: '连接',
                            accentFill: true,
                            height: 28,
                            horizontalPadding: 11,
                            fontSize: 11.5,
                            onTap: () async {
                              final ip = (p['ip'] ?? '').toString();
                              final port =
                                  (p['port'] as num?)?.toInt() ?? 43828;
                              final secret = MeluneConnectService
                                  .deriveAccountConnectSecret(
                                app.account?.userid,
                              );
                              if (secret.isNotEmpty) {
                                final autoRes = await _svc.tryAutoPairWithPeer(
                                  ip: ip,
                                  port: port,
                                  accountSecret: secret,
                                  fallbackName:
                                      (p['deviceName'] ?? '').toString(),
                                );
                                if (autoRes.ok) {
                                  app.showToast(autoRes.message);
                                  setState(() => _rightTab = 0);
                                  return;
                                }
                              }
                              _ipCtrl.text = ip;
                              _portCtrl.text = '$port';
                              setState(() => _rightTab = 0);
                              app.showToast('已自动填入设备 IP，请输入对端 6 位 PIN 码完成配对');
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildNasAndWebDavTab(
    BuildContext context,
    MeluneAppState app,
    bool dark,
    Color accent,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ConnectCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '对端无损 NAS 曲库（${_svc.remoteNasTracks.length}）',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    width: 180,
                    child: _CompactField(
                      controller: _nasQueryCtrl,
                      focusNode: _nasQueryFocus,
                      placeholder: '筛选 NAS 曲目…',
                      onChanged: (q) =>
                          unawaited(_svc.fetchRemoteNasTracks(query: q)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassPillButton(
                    icon: CupertinoIcons.refresh,
                    label: '刷新',
                    height: 32,
                    horizontalPadding: 11,
                    fontSize: 12,
                    onTap: () => unawaited(
                      _svc.fetchRemoteNasTracks(query: _nasQueryCtrl.text),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!_svc.hasPairedRemote)
                Text(
                  '配对另一台存有本地无损音乐库的弥音设备后，即可直接免下载串流播放其 FLAC / WAV / DSD 文件。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                )
              else if (_svc.remoteNasTracks.isEmpty)
                Text(
                  _svc.loadingNas ? '正在拉取对端无损 NAS 目录…' : '对端暂未共享本地音乐曲目',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                )
              else
                Column(
                  children: [
                    for (final t in _svc.remoteNasTracks.take(15))
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () =>
                              unawaited(_svc.playRemoteNasTrack(app, t)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Icon(
                                  CupertinoIcons.music_note_2,
                                  size: 15,
                                  color: accent,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '${t['title'] ?? '未知曲目'} — ${t['artist'] ?? ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                                Text(
                                  (t['format'] ?? '').toString().toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: accent,
                                  ),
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
        ),
        const SizedBox(height: 16),
        _ConnectCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'WebDAV 跨端云同步（坚果云 / Alist / Nextcloud）',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 12),
              _CompactField(
                controller: _wdUrlCtrl,
                focusNode: _wdUrlFocus,
                placeholder: 'WebDAV 服务器地址（如 https://dav.jianguoyun.com/dav/MELUNE/）',
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _CompactField(
                      controller: _wdUserCtrl,
                      focusNode: _wdUserFocus,
                      placeholder: '账号 / 邮箱',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _CompactField(
                      controller: _wdPassCtrl,
                      focusNode: _wdPassFocus,
                      placeholder: '应用专用密码',
                      obscureText: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  AppleGlassPillButton(
                    icon: CupertinoIcons.cloud_upload,
                    label: _wdBusy ? '同步中…' : '保存并立即双向同步',
                    accentFill: true,
                    height: 34,
                    horizontalPadding: 14,
                    fontSize: 12,
                    onTap: () async {
                      if (_wdBusy) return;
                      setState(() => _wdBusy = true);
                      final nextCfg = WebDavConfig(
                        enabled: true,
                        endpointUrl: _wdUrlCtrl.text.trim(),
                        username: _wdUserCtrl.text.trim(),
                        password: _wdPassCtrl.text,
                        lastSyncAt: _wdCfg.lastSyncAt,
                      );
                      await WebDavSyncService.instance.saveConfig(nextCfg);
                      final res = await WebDavSyncService.instance
                          .syncNow(app, nextCfg);
                      if (mounted) {
                        setState(() {
                          _wdBusy = false;
                          _wdCfg = res.updatedConfig;
                        });
                        app.showToast(res.message);
                      }
                    },
                  ),
                  const SizedBox(width: 10),
                  AppleGlassPillButton(
                    label: '测试连通性',
                    height: 34,
                    horizontalPadding: 13,
                    fontSize: 12,
                    onTap: () async {
                      final probe = WebDavConfig(
                        enabled: true,
                        endpointUrl: _wdUrlCtrl.text.trim(),
                        username: _wdUserCtrl.text.trim(),
                        password: _wdPassCtrl.text,
                      );
                      final r =
                          await WebDavSyncService.instance.testConnection(probe);
                      app.showToast(r.message);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ConnectCard extends StatelessWidget {
  const _ConnectCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: dark ? const Color(0x10FFFFFF) : const Color(0xB0FFFFFF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: ApplePalette.hairline(context),
          width: 0.75,
        ),
      ),
      child: child,
    );
  }
}

class _CompactField extends StatefulWidget {
  const _CompactField({
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    this.obscureText = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final bool obscureText;
  final ValueChanged<String>? onChanged;

  @override
  State<_CompactField> createState() => _CompactFieldState();
}

class _CompactFieldState extends State<_CompactField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_tick);
    widget.focusNode.addListener(_tick);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_tick);
    widget.focusNode.removeListener(_tick);
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: dark ? const Color(0x16FFFFFF) : const Color(0x0E0B0D14),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: widget.focusNode.hasFocus
              ? accent.withValues(alpha: 0.65)
              : ApplePalette.hairline(context),
          width: 0.8,
        ),
      ),
      alignment: Alignment.centerLeft,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (widget.controller.text.isEmpty)
            IgnorePointer(
              child: Text(
                widget.placeholder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: ApplePalette.tertiaryLabel(context),
                ),
              ),
            ),
          EditableText(
            controller: widget.controller,
            focusNode: widget.focusNode,
            obscureText: widget.obscureText,
            style: DefaultTextStyle.of(context).style.copyWith(
              fontSize: 12.5,
              color: ApplePalette.label(context),
            ),
            cursorColor: accent,
            backgroundCursorColor: const Color(0x00000000),
            onChanged: widget.onChanged,
          ),
        ],
      ),
    );
  }
}

class _InteractiveBar extends StatelessWidget {
  const _InteractiveBar({
    required this.value,
    required this.accent,
    required this.onSeek,
  });

  final double value;
  final Color accent;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, box) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            if (box.maxWidth > 0) {
              onSeek((d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0));
            }
          },
          child: SizedBox(
            height: 18,
            child: Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: Container(
                  height: 5,
                  color: ApplePalette.subtleFill(context),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: value.clamp(0.0, 1.0),
                    child: Container(color: accent),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConnectQrPainter extends CustomPainter {
  const _ConnectQrPainter(this.data);
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    try {
      final qr =
          QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M);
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
  bool shouldRepaint(covariant _ConnectQrPainter oldDelegate) =>
      oldDelegate.data != data;
}
