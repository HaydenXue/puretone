import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/services/sync/webdav_sync_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:qr/qr.dart';

/// Built-in MELUNE Connect 2.0 Apple Liquid Glass 3-Tab Workbench:
/// 1. 接力遥控 (LAN Host QR Pairing + Radar Discovery + Remote Transport & Track Handoff)
/// 2. 电脑无损 NAS (Browse & Stream PC/Tablet Lossless FLAC/WAV/DSD over LAN)
/// 3. WebDAV 云同步 (Jianguoyun / Alist / Nextcloud Bidirectional Sync)
Future<void> showMeluneConnectSheet(
  BuildContext context, {
  int initialTab = 0,
  String? initialIp,
  int? initialPort,
}) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.88, 0.95]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: _MeluneConnectSheet(
        initialTab: initialTab,
        initialIp: initialIp,
        initialPort: initialPort,
      ),
    ),
  );
}

/// Full-canvas embeddable MELUNE Connect 2.0 3-Tab Workbench (used natively inside
/// PC Desktop `PcConnectView` with ZERO mobile bottom-sheet chrome!).
class MeluneConnectWorkbench extends StatelessWidget {
  const MeluneConnectWorkbench({
    super.key,
    this.initialTab = 0,
    this.initialIp,
    this.initialPort,
  });

  final int initialTab;
  final String? initialIp;
  final int? initialPort;

  @override
  Widget build(BuildContext context) {
    return _MeluneConnectSheet(
      initialTab: initialTab,
      initialIp: initialIp,
      initialPort: initialPort,
      embeddedCanvas: true,
    );
  }
}

class _MeluneConnectSheet extends StatefulWidget {
  const _MeluneConnectSheet({
    this.initialTab = 0,
    this.initialIp,
    this.initialPort,
    this.embeddedCanvas = false,
  });
  final int initialTab;
  final String? initialIp;
  final int? initialPort;
  final bool embeddedCanvas;

  @override
  State<_MeluneConnectSheet> createState() => _MeluneConnectSheetState();
}

class _MeluneConnectSheetState extends State<_MeluneConnectSheet> {
  final MeluneConnectService _svc = MeluneConnectService.instance;
  late int _tab = widget.initialTab.clamp(0, 2);

  // Manual LAN pairing inputs
  late final TextEditingController _ipCtrl =
      TextEditingController(text: widget.initialIp?.trim() ?? '');
  late final TextEditingController _portCtrl =
      TextEditingController(text: '${widget.initialPort ?? 43828}');
  final TextEditingController _pinCtrl = TextEditingController();
  final TextEditingController _nasQueryCtrl = TextEditingController();
  final TextEditingController _renameCtrl = TextEditingController();
  final FocusNode _renameFocus = FocusNode();
  bool _editingDeviceName = false;
  bool _pairingBusy = false;

  // WebDAV state
  WebDavConfig _wdCfg = const WebDavConfig();
  final TextEditingController _wdUrlCtrl = TextEditingController();
  final TextEditingController _wdUserCtrl = TextEditingController();
  final TextEditingController _wdPassCtrl = TextEditingController();
  bool _wdBusy = false;

  @override
  void initState() {
    super.initState();
    _svc.addListener(_onSvcUpdate);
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

  void _onSvcUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _svc.removeListener(_onSvcUpdate);
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _pinCtrl.dispose();
    _nasQueryCtrl.dispose();
    _renameCtrl.dispose();
    _renameFocus.dispose();
    _wdUrlCtrl.dispose();
    _wdUserCtrl.dispose();
    _wdPassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);

    final body = Column(
      children: [
        if (!widget.embeddedCanvas) const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 14, 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [accent, accent.withValues(alpha: 0.72)],
                    ),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    CupertinoIcons.dot_radiowaves_left_right,
                    size: 18,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '弥音接力 2.0',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        _svc.hostRunning
                            ? '局域网服务在线 · ${_svc.hostIp}:${_svc.hostPort}'
                            : '手机 · 平板 · 电脑 · 电视无缝接力与无损串流',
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
                AppleGlassCircleButton(
                  icon: CupertinoIcons.qrcode_viewfinder,
                  size: 36,
                  iconSize: 17,
                  onTap: () => _scanQrAndPair(app),
                ),
                if (!widget.embeddedCanvas) ...[
                  const SizedBox(width: 8),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.xmark,
                    size: 36,
                    iconSize: 15,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: AppleGlassSegmentBar<int>(
              value: _tab,
              segments: const [
                (0, '接力遥控'),
                (1, '无损 NAS'),
                (2, '云同步'),
              ],
              onChanged: (v) {
                setState(() => _tab = v);
                if (v == 1 && _svc.hasPairedRemote && _svc.remoteNasTracks.isEmpty) {
                  unawaited(_svc.fetchRemoteNasTracks());
                }
              },
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: KeyedSubtree(
                key: ValueKey(_tab),
                child: switch (_tab) {
                  0 => _buildRelayTab(context, app),
                  1 => _buildNasTab(context, app),
                  _ => _buildWebDavTab(context, app),
                },
              ),
            ),
          ),
        ],
      );
    if (widget.embeddedCanvas) return body;
    return AppleGlassSheetSurface(
      maxHeightFactor: 0.92,
      child: body,
    );
  }

  IconData _platformIcon(String platform, [String deviceName = '']) {
    final p = '${platform.trim()} ${deviceName.trim()}'.toLowerCase();
    if (p.contains('tv') || p.contains('leanback') || p.contains('电视')) {
      return CupertinoIcons.tv;
    }
    if (p.contains('car') || p.contains('auto') || p.contains('车机')) {
      return CupertinoIcons.car_detailed;
    }
    if (p.contains('tablet') || p.contains('ipad') || p.contains('平板')) {
      return CupertinoIcons.device_laptop;
    }
    if (p.contains('mac')) return CupertinoIcons.device_laptop;
    if (p.contains('win') ||
        p.contains('linux') ||
        p.contains('desktop') ||
        p.contains('pc') ||
        p.contains('电脑')) {
      return CupertinoIcons.desktopcomputer;
    }
    return CupertinoIcons.device_phone_portrait;
  }

  String _resolvedPlatformLabel(String platform, [String deviceName = '']) {
    final combined = '${platform.trim()} ${deviceName.trim()}'.toLowerCase();
    if (combined.contains('tv') || combined.contains('leanback') || combined.contains('电视')) {
      return '电视';
    }
    if (combined.contains('car') || combined.contains('auto') || combined.contains('车机')) {
      return '车机';
    }
    if (combined.contains('tablet') || combined.contains('ipad') || combined.contains('平板')) {
      return '平板';
    }
    return MeluneConnectService.deviceLabelForPlatform(platform);
  }

  Widget _buildRelayTab(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    final remoteLabel = _resolvedPlatformLabel(_svc.remotePlatform, _svc.remoteDeviceName);
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        18,
        4,
        18,
        MediaQuery.paddingOf(context).bottom + 28,
      ),
      children: [
        // 1. Local Phone Host Card + Vector QR Code
        _GlassSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _platformIcon(_svc.localPlatformTag),
                              size: 16,
                              color: accent,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _svc.deviceName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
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
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _svc.localPlatformLabel,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _svc.hostRunning
                              ? '其他弥音设备扫描下方二维码或输入 PIN 即可互控'
                              : '开启后允许电脑 / 平板 / 电视接力本机播放并串流本机曲库',
                          style: TextStyle(
                            fontSize: 12,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassPillButton(
                    label: _editingDeviceName ? '收起' : '重命名',
                    height: 32,
                    horizontalPadding: 10,
                    fontSize: 11.5,
                    onTap: () {
                      setState(() {
                        _editingDeviceName = !_editingDeviceName;
                        if (_editingDeviceName) {
                          _renameCtrl.text = _svc.deviceName;
                        }
                      });
                      if (_editingDeviceName) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _renameFocus.requestFocus();
                        });
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                  AppleGlassPillButton(
                    label: _svc.hostRunning ? '停止' : '开启服务',
                    accentFill: !_svc.hostRunning,
                    height: 32,
                    horizontalPadding: 12,
                    fontSize: 12,
                    onTap: () => _svc.hostRunning
                        ? _svc.stopHost(app)
                        : _svc.startHost(app),
                  ),
                ],
              ),
              if (_editingDeviceName) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: ApplePalette.subtleFill(context),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.45),
                            width: 0.9,
                          ),
                        ),
                        alignment: Alignment.centerLeft,
                        child: EditableText(
                          controller: _renameCtrl,
                          focusNode: _renameFocus,
                          style: TextStyle(
                            fontSize: 13,
                            color: ApplePalette.label(context),
                          ),
                          cursorColor: accent,
                          backgroundCursorColor: const Color(0x00000000),
                          onSubmitted: (v) async {
                            if (v.trim().isEmpty) return;
                            await _svc.setCustomDeviceName(v, app: app);
                            if (mounted) {
                              setState(() => _editingDeviceName = false);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPillButton(
                      label: '保存名称',
                      accentFill: true,
                      height: 32,
                      horizontalPadding: 12,
                      fontSize: 12,
                      onTap: () async {
                        final v = _renameCtrl.text.trim();
                        if (v.isEmpty) return;
                        await _svc.setCustomDeviceName(v, app: app);
                        if (mounted) {
                          setState(() => _editingDeviceName = false);
                        }
                      },
                    ),
                  ],
                ),
              ],
              if (_svc.hostRunning && _svc.pairingUrl.isNotEmpty) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFFFF),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: _VectorQrBox(data: _svc.pairingUrl, size: 96),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '配对 PIN 码',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _svc.hostPin,
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3.0,
                              color: accent,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_svc.hostIp}:${_svc.hostPort}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              AppleGlassPillButton(
                                label: '刷新 PIN',
                                height: 28,
                                horizontalPadding: 10,
                                fontSize: 11.5,
                                onTap: () => _svc.rotatePin(app),
                              ),
                              AppleGlassPillButton(
                                label: '复制地址',
                                height: 28,
                                horizontalPadding: 10,
                                fontSize: 11.5,
                                onTap: () {
                                  Clipboard.setData(
                                    ClipboardData(
                                      text: '${_svc.hostIp}:${_svc.hostPort} PIN:${_svc.hostPin}',
                                    ),
                                  );
                                  app.showToast('已复制局域网接力信息');
                                },
                              ),
                              if (DesktopWindowBridge.instance.isWindowsDesktop)
                                AppleGlassPillButton(
                                  icon: CupertinoIcons.shield_fill,
                                  label: '放行防火墙',
                                  height: 28,
                                  horizontalPadding: 10,
                                  fontSize: 11.5,
                                  onTap: () async {
                                    final ok = await DesktopWindowBridge.instance
                                        .allowConnectFirewall();
                                    app.showToast(
                                      ok
                                          ? '已添加 Windows 防火墙放行规则'
                                          : '未完成防火墙授权',
                                    );
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_svc.candidateHostIps.length > 1) ...[
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: [
                        Text(
                          '监听网卡：',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                        for (final ip in _svc.candidateHostIps)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: AppleGlassPillButton(
                              label: ip,
                              height: 26,
                              horizontalPadding: 10,
                              fontSize: 11,
                              accentFill: ip == _svc.hostIp,
                              onTap: () => _svc.selectPreferredHostIp(app, ip),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (_svc.hostIp.startsWith('10.0.2.') || _svc.hostIp == '127.0.0.1') ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0x22FF9F0A),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0x44FF9F0A), width: 0.7),
                    ),
                    child: Text(
                      '检测到隔离网络地址（${_svc.hostIp}，常见于模拟器 NAT 或未连 Wi-Fi）：请确保手机、电脑或电视处于同一局域网段，或在模拟器中启用桥接网络。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: ApplePalette.label(context),
                      ),
                    ),
                  ),
                ],
                if (_svc.connectedClients.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    '已连入本机的设备 (${_svc.connectedClients.length})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  ..._svc.connectedClients.map((c) {
                    final cid = (c['deviceId'] ?? '').toString();
                    final cname = (c['deviceName'] ?? '弥音设备').toString();
                    final cplat = (c['platform'] ?? '').toString();
                    final cip = (c['hostIp'] ?? '').toString();
                    final online = c['online'] == true;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                        decoration: BoxDecoration(
                          color: ApplePalette.subtleFill(context),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _platformIcon(cplat, cname),
                              size: 16,
                              color: online
                                  ? const Color(0xFF30D158)
                                  : ApplePalette.tertiaryLabel(context),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '$cname · ${_resolvedPlatformLabel(cplat, cname)}${cip.isNotEmpty ? ' ($cip)' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                            ),
                            AppleGlassPillButton(
                              label: '断开移除',
                              height: 26,
                              horizontalPadding: 9,
                              fontSize: 11,
                              onTap: () => _svc.disconnectClient(cid, app: app),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Active Paired Remote Device Control Card
        if (_svc.hasPairedRemote) ...[
          _GlassSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _platformIcon(_svc.remotePlatform, _svc.remoteDeviceName),
                      size: 18,
                      color: _svc.remoteOnline
                          ? const Color(0xFF30D158)
                          : ApplePalette.tertiaryLabel(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _svc.remoteDeviceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            '${_svc.remoteOnline ? '在线' : '等待响应'} · $remoteLabel · ${_svc.remoteIp}:${_svc.remotePort}',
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
                    AppleGlassPillButton(
                      label: '移除记录',
                      height: 28,
                      horizontalPadding: 10,
                      fontSize: 11.5,
                      onTap: () => _svc.unpairRemote(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if ((_svc.remoteSnapshot['title'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      '$remoteLabel正在播放：${_svc.remoteSnapshot['title']} — ${_svc.remoteSnapshot['artist'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ApplePalette.label(context),
                      ),
                    ),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.backward_fill,
                      size: 40,
                      iconSize: 18,
                      onTap: () => _svc.sendRemoteCommand('prev'),
                    ),
                    AppleGlassCircleButton(
                      icon: _svc.remoteSnapshot['isPlaying'] == true
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                      size: 46,
                      iconSize: 21,
                      active: true,
                      onTap: () => _svc.sendRemoteCommand('toggle'),
                    ),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.forward_fill,
                      size: 40,
                      iconSize: 18,
                      onTap: () => _svc.sendRemoteCommand('next'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Clean 2 + 1 responsive button grid — prevents narrow-screen text wrap / misalignment (#137)
                Row(
                  children: [
                    Expanded(
                      child: AppleGlassPillButton(
                        icon: CupertinoIcons.paperplane_fill,
                        label: '推给$remoteLabel',
                        accentFill: true,
                        height: 36,
                        horizontalPadding: 10,
                        fontSize: 12,
                        onTap: () async {
                          final r = await _svc.pushCurrentTrackToRemote(app);
                          app.showToast(r.message);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppleGlassPillButton(
                        icon: CupertinoIcons.arrow_down_to_line,
                        label: '拉回本机播',
                        height: 36,
                        horizontalPadding: 10,
                        fontSize: 12,
                        onTap: () async {
                          final r = await _svc.pullRemoteTrackToLocal(app);
                          app.showToast(r.message);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: AppleGlassPillButton(
                    icon: CupertinoIcons.text_insert,
                    label: '推送当前歌曲为$remoteLabel下一首',
                    height: 34,
                    horizontalPadding: 12,
                    fontSize: 12,
                    onTap: () async {
                      final cur = app.currentSong;
                      if (cur == null) {
                        app.showToast('当前暂无正在播放的歌曲');
                        return;
                      }
                      final r = await _svc.pushTrackNextToRemote(cur);
                      app.showToast(r.message);
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 3. Discovered LAN Peers Radar
        _GlassSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '局域网发现 (${_svc.discoveredPeers.length})',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const Spacer(),
                  AppleGlassPillButton(
                    icon: CupertinoIcons.refresh,
                    label: _svc.scanning ? '扫描中…' : '雷达扫描',
                    height: 30,
                    horizontalPadding: 11,
                    fontSize: 11.5,
                    onTap: () => _svc.discoverPeers(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_svc.discoveredPeers.isEmpty)
                Text(
                  _svc.scanning
                      ? '正在监听局域网 UDP 43827 弥音设备广播…'
                      : '暂未扫描到其他弥音设备，可点右上角扫码或下方手动输入 IP 与 PIN 配对',
                  style: TextStyle(
                    fontSize: 12,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                )
              else
                ..._svc.discoveredPeers.map((p) {
                  final name = (p['deviceName'] ?? '弥音设备').toString();
                  final ip = (p['hostIp'] ?? '').toString();
                  final port = (p['port'] as num?)?.toInt() ?? 43828;
                  final plat = (p['platform'] ?? '').toString();
                  final platLabel = _resolvedPlatformLabel(plat, name);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _platformIcon(plat, name),
                            size: 18,
                            color: accent,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                                Text(
                                  '$platLabel · $ip:$port',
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
                          AppleGlassPillButton(
                            label: '直连',
                            accentFill: true,
                            height: 28,
                            horizontalPadding: 11,
                            fontSize: 11.5,
                            onTap: () async {
                              final secret = MeluneConnectService.deriveAccountConnectSecret(
                                app.account?.userid,
                              );
                              if (secret.isNotEmpty) {
                                final auto = await _svc.tryAutoPairWithPeer(
                                  ip: ip,
                                  port: port,
                                  accountSecret: secret,
                                  fallbackName: name,
                                );
                                app.showToast(auto.message);
                                if (auto.ok) return;
                              }
                              _ipCtrl.text = ip;
                              _portCtrl.text = '$port';
                              app.showToast('已填入 $name 地址，请输入对方 6 位 PIN');
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. Manual IP + PIN Pairing
        _GlassSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '手动输入配对',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: _CompactGlassField(
                      controller: _ipCtrl,
                      hint: '远端局域网 IP（如 192.168.1.8）',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 1,
                    child: _CompactGlassField(
                      controller: _portCtrl,
                      hint: '43828',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _CompactGlassField(
                      controller: _pinCtrl,
                      hint: '输入对方 6 位配对 PIN 码',
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassPillButton(
                    label: _pairingBusy ? '配对中…' : '立即配对',
                    accentFill: true,
                    height: 40,
                    horizontalPadding: 16,
                    fontSize: 13,
                    onTap: () async {
                      if (_pairingBusy) return;
                      final ip = _ipCtrl.text.trim();
                      final port = int.tryParse(_portCtrl.text.trim()) ?? 43828;
                      final pin = _pinCtrl.text.trim();
                      if (ip.isEmpty || pin.length < 4) {
                        app.showToast('请输入完整 IP 与 PIN 码');
                        return;
                      }
                      setState(() => _pairingBusy = true);
                      final r = await _svc.pairWithPeer(
                        ip: ip,
                        port: port,
                        pin: pin,
                      );
                      if (mounted) setState(() => _pairingBusy = false);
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

  Widget _buildNasTab(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    if (!_svc.hasPairedRemote) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.music_albums_fill,
                size: 46,
                color: ApplePalette.tertiaryLabel(context),
              ),
              const SizedBox(height: 12),
              Text(
                '配对电脑或平板后解锁局域网无损 NAS',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '直接串流电脑端本地 FLAC / WAV / DSD 无损母带曲库，无需占用手机存储空间',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const SizedBox(height: 16),
              AppleGlassPillButton(
                label: '前往配对设备',
                accentFill: true,
                onTap: () => setState(() => _tab = 0),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 8),
          child: Row(
            children: [
              Expanded(
                child: _CompactGlassField(
                  controller: _nasQueryCtrl,
                  hint: '搜索 ${_svc.remoteDeviceName} 无损曲库…',
                  onSubmitted: (q) => _svc.fetchRemoteNasTracks(query: q),
                ),
              ),
              const SizedBox(width: 8),
              AppleGlassCircleButton(
                icon: CupertinoIcons.refresh,
                size: 40,
                iconSize: 17,
                onTap: () => _svc.fetchRemoteNasTracks(query: _nasQueryCtrl.text),
              ),
            ],
          ),
        ),
        Expanded(
          child: _svc.loadingNas
              ? const Center(child: ActivityIndicator())
              : _svc.remoteNasTracks.isEmpty
                  ? Center(
                      child: Text(
                        '远端设备暂未共享本地曲库',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    )
                  : ListView.builder(
                      physics: const BouncingScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        18,
                        4,
                        18,
                        MediaQuery.paddingOf(context).bottom + 24,
                      ),
                      itemCount: _svc.remoteNasTracks.length,
                      itemBuilder: (ctx, i) {
                        final t = _svc.remoteNasTracks[i];
                        return AppleSpringTap(
                          pressedScale: 0.985,
                          onTap: () => _svc.playRemoteNasTrack(app, t),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color: ApplePalette.groupedCard(context),
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(
                                color: ApplePalette.cardBorder(context),
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    (t['format'] ?? 'FLAC').toString().toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                      color: accent,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (t['title'] ?? '未知曲目').toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: ApplePalette.label(context),
                                        ),
                                      ),
                                      Text(
                                        '${t['artist'] ?? ''} · ${t['album'] ?? ''}',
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
                                Icon(
                                  CupertinoIcons.play_circle_fill,
                                  size: 24,
                                  color: accent,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildWebDavTab(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        18,
        4,
        18,
        MediaQuery.paddingOf(context).bottom + 28,
      ),
      children: [
        _GlassSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'WebDAV 跨设备云同步',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '兼容坚果云 / Alist / Nextcloud / NAS，与原版弥音 v2.9.1 数据完全互通（不含账号敏感凭据）',
                style: TextStyle(
                  fontSize: 12,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in kWebDavPresets)
                    AppleGlassPillButton(
                      label: preset.label,
                      height: 30,
                      horizontalPadding: 11,
                      fontSize: 11.5,
                      active: _wdCfg.preset == preset.id,
                      onTap: () {
                        setState(() {
                          _wdCfg = _wdCfg.copyWith(
                            preset: preset.id,
                            endpointUrl: preset.placeholderUrl,
                          );
                          _wdUrlCtrl.text = preset.placeholderUrl;
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _CompactGlassField(
                controller: _wdUrlCtrl,
                hint: 'WebDAV 目录地址 (https://...)',
              ),
              const SizedBox(height: 8),
              _CompactGlassField(
                controller: _wdUserCtrl,
                hint: '账号 / 邮箱',
              ),
              const SizedBox(height: 8),
              _CompactGlassField(
                controller: _wdPassCtrl,
                hint: '应用密码',
                obscure: true,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: AppleGlassPillButton(
                      label: _wdBusy ? '测试中…' : '保存并测试',
                      height: 38,
                      fontSize: 13,
                      onTap: () => _runWebDavAction(app, testOnly: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AppleGlassPillButton(
                      icon: CupertinoIcons.arrow_2_circlepath,
                      label: _wdBusy ? '同步中…' : '立即双向同步',
                      accentFill: true,
                      height: 38,
                      fontSize: 13,
                      onTap: () => _runWebDavAction(app, testOnly: false),
                    ),
                  ),
                ],
              ),
              if (_wdCfg.lastSyncSummary.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  '上次同步：${_wdCfg.lastSyncSummary}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _scanQrAndPair(MeluneAppState app) async {
    final scan = await MeluneNativeSystem.instance.scanQrCode();
    if (scan.cancelled || scan.content.isEmpty) return;
    final res = await _svc.pairFromQrUrl(scan.content);
    app.showToast(res.message);
  }

  Future<void> _runWebDavAction(
    MeluneAppState app, {
    required bool testOnly,
  }) async {
    if (_wdBusy) return;
    setState(() => _wdBusy = true);
    try {
      final nextCfg = _wdCfg.copyWith(
        enabled: true,
        endpointUrl: _wdUrlCtrl.text.trim(),
        username: _wdUserCtrl.text.trim(),
        password: _wdPassCtrl.text.trim(),
      );
      await WebDavSyncService.instance.saveConfig(nextCfg);
      _wdCfg = nextCfg;
      if (testOnly) {
        final r = await WebDavSyncService.instance.testConnection(nextCfg);
        app.showToast(r.message);
      } else {
        final r = await WebDavSyncService.instance.syncNow(app, nextCfg);
        app.showToast(r.message);
        final reloaded = await WebDavSyncService.instance.loadConfig();
        if (mounted) setState(() => _wdCfg = reloaded);
      }
    } finally {
      if (mounted) setState(() => _wdBusy = false);
    }
  }
}

class _GlassSectionCard extends StatelessWidget {
  const _GlassSectionCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ApplePalette.cardBorder(context)),
      ),
      child: child,
    );
  }
}

class _CompactGlassField extends StatelessWidget {
  const _CompactGlassField({
    required this.controller,
    required this.hint,
    this.obscure = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: controller,
        obscureText: obscure,
        onSubmitted: onSubmitted,
        style: TextStyle(
          fontSize: 13.5,
          color: ApplePalette.label(context),
        ),
        decoration: InputDecoration.collapsed(hintText: hint),
      ),
    );
  }
}

/// Pure-vector QR matrix painter using `package:qr/qr.dart` (crisp at any DPI!).
class _VectorQrBox extends StatelessWidget {
  const _VectorQrBox({required this.data, this.size = 96});
  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final qr = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final img = QrImage(qr);
    return CustomPaint(
      size: Size.square(size),
      painter: _VectorQrPainter(img),
    );
  }
}

class _VectorQrPainter extends CustomPainter {
  const _VectorQrPainter(this.qrImage);
  final QrImage qrImage;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final cell = size.width / count;
    final paint = Paint()..color = const Color(0xFF0E1016);
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (qrImage.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.25, cell + 0.25),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _VectorQrPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage;
}
