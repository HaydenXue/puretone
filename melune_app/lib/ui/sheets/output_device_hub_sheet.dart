import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/desktop/desktop_window_bridge.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/dlna_cast_sheet.dart';
import 'package:melune_v3/ui/sheets/melune_connect_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Clean, Focused MELUNE Connect 2.0 Device Handoff & Output Sheet:
/// - 100% centered on MELUNE Multi-Device Relay (Phone <-> PC <-> Tablet <-> TV).
/// - Zero confusing Audio Quality / USB DAC / AudioFX clutter!
/// - Auto-wakes bidirectional LAN responder + ephemeral UDP radar scan on open.
/// - Single understated secondary row at the bottom for DLNA TV / Speaker casting.
Future<void> showOutputDeviceHubSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.68, 0.88]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _OutputDeviceHubSheet(),
    ),
  );
}

class _OutputDeviceHubSheet extends StatefulWidget {
  const _OutputDeviceHubSheet();

  @override
  State<_OutputDeviceHubSheet> createState() => _OutputDeviceHubSheetState();
}

class _OutputDeviceHubSheetState extends State<_OutputDeviceHubSheet> {
  final MeluneConnectService _connect = MeluneConnectService.instance;
  bool _scanning = false;
  bool _scrubbingRemote = false;
  double _remoteScrubRatio = 0;
  bool _draggingRemoteVol = false;
  double _remoteVolDraft = 0.8;
  double _preMuteRemoteVol = 0.8;
  bool _editingLocalName = false;
  final TextEditingController _localNameCtrl = TextEditingController();
  final FocusNode _localNameFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _connect.addListener(_onUpdate);
    Future.delayed(const Duration(milliseconds: 180), () async {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      await _connect.ensureHostReadyForDiscovery(app);
      if (mounted) unawaited(_scanNearby());
    });
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _scanNearby() async {
    if (_scanning) return;
    final app = MeluneAppScope.of(context);
    setState(() => _scanning = true);
    try {
      await _connect.discoverPeers(app: app);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _scanAndPairDevice(MeluneAppState app) async {
    MeluneNativeSystem.instance.haptic('light');
    final scan = await MeluneNativeSystem.instance.scanQrCode();
    if (!mounted || scan.cancelled || scan.content.isEmpty) return;
    final res = await _connect.pairFromQrUrl(scan.content);
    app.showToast(res.message);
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

  @override
  void dispose() {
    _connect.removeListener(_onUpdate);
    _localNameCtrl.dispose();
    _localNameFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);
    final song = app.currentSong;
    final isMobileOs = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    final isWindowsPc = DesktopWindowBridge.instance.isWindowsDesktop;
    final dlnaCasting = app.dlnaState['casting'] == true;
    final dlnaName = (app.dlnaState['deviceName'] ?? '').toString();

    final extraPeers = _connect.discoveredPeers.where((p) {
      final host = (p['hostIp'] ?? p['host'] ?? '').toString().trim();
      final devId = (p['deviceId'] ?? '').toString().trim();
      if (devId.isNotEmpty && devId == _connect.deviceId) return false;
      return host.isNotEmpty && host != _connect.remoteIp;
    }).toList();

    final remoteTitle = (_connect.remoteSnapshot['title'] ?? '').toString().trim();
    final remoteArtist = (_connect.remoteSnapshot['artist'] ?? '').toString().trim();
    final remotePlaying = _connect.remoteSnapshot['isPlaying'] == true;
    final remotePosMs =
        (_connect.remoteSnapshot['positionMs'] as num?)?.toInt() ??
            (((_connect.remoteSnapshot['positionSec'] as num?)?.toDouble() ?? 0) * 1000)
                .round();
    final remoteDurMs =
        (_connect.remoteSnapshot['durationMs'] as num?)?.toInt() ?? 0;
    final rawVol = (_connect.remoteSnapshot['volume'] as num?)?.toDouble();
    final liveRemoteVol = rawVol != null
        ? (rawVol > 1.0 ? (rawVol / 100.0).clamp(0.0, 1.0) : rawVol.clamp(0.0, 1.0))
        : _remoteVolDraft;
    final effectiveVol = _draggingRemoteVol ? _remoteVolDraft : liveRemoteVol;
    final curRemotePosMs = _scrubbingRemote && remoteDurMs > 0
        ? (remoteDurMs * _remoteScrubRatio).round()
        : remotePosMs;
    final remoteRatio = remoteDurMs > 0
        ? (curRemotePosMs / remoteDurMs).clamp(0.0, 1.0)
        : 0.0;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.84,
      child: ListView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          18,
          10,
          18,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const AppleSheetGrabber(),
          const SizedBox(height: 12),

          // Focused Header: 弥音接力 Protagonist
          Row(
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
                  color: Color(0xFFFFFFFF),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('connect.title', '弥音接力'),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    Text(
                      song != null
                          ? '本机播放中 · ${song.title}'
                          : '手机 · 电脑 · 平板 · 电视局域网无缝接力',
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
                icon: CupertinoIcons.refresh,
                size: 34,
                iconSize: 15,
                onTap: () {
                  MeluneNativeSystem.instance.haptic('light');
                  _scanNearby();
                },
              ),
              const SizedBox(width: 8),
              AppleGlassCircleButton(
                icon: CupertinoIcons.xmark,
                size: 34,
                iconSize: 14,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 0. Local Device Identity Card (Edition-Locked Icon + Custom Rename, Fixes #150)
          Container(
            key: const ValueKey('connect_local_identity_card'),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        _platformIcon(_connect.localPlatformTag),
                        size: 18,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  _connect.deviceName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: ApplePalette.label(context),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  _connect.localPlatformLabel,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 1.5),
                          Text(
                            _connect.hostRunning && _connect.hostIp != '127.0.0.1'
                                ? '本机在线 · ${_connect.hostIp}:${_connect.hostPort} · PIN ${_connect.hostPin}'
                                : '本机名称会在局域网配对中向其他设备展示',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPillButton(
                      key: const ValueKey('connect_rename_btn'),
                      label: _editingLocalName ? '收起' : '重命名',
                      height: 28,
                      horizontalPadding: 10,
                      fontSize: 11.5,
                      onTap: () {
                        setState(() {
                          _editingLocalName = !_editingLocalName;
                          if (_editingLocalName) {
                            _localNameCtrl.text = _connect.deviceName;
                          }
                        });
                        if (_editingLocalName) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _localNameFocus.requestFocus();
                          });
                        }
                      },
                    ),
                  ],
                ),
                if (_editingLocalName) ...[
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
                            key: const ValueKey('connect_rename_input'),
                            controller: _localNameCtrl,
                            focusNode: _localNameFocus,
                            style: TextStyle(
                              fontSize: 13,
                              color: ApplePalette.label(context),
                            ),
                            cursorColor: accent,
                            backgroundCursorColor: const Color(0x00000000),
                            onSubmitted: (v) async {
                              if (v.trim().isEmpty) return;
                              await _connect.setCustomDeviceName(v, app: app);
                              if (mounted) {
                                setState(() => _editingLocalName = false);
                              }
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        key: const ValueKey('connect_rename_save_btn'),
                        label: '保存',
                        accentFill: true,
                        height: 32,
                        horizontalPadding: 12,
                        fontSize: 12,
                        onTap: () async {
                          final v = _localNameCtrl.text.trim();
                          if (v.isEmpty) return;
                          await _connect.setCustomDeviceName(v, app: app);
                          if (mounted) {
                            setState(() => _editingLocalName = false);
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 1. Active Paired MELUNE Device Hero Card
          if (_connect.hasPairedRemote) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _connect.remoteOnline
                      ? accent.withValues(alpha: 0.42)
                      : ApplePalette.cardBorder(context),
                  width: 1.0,
                ),
              ),
              child: Column(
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
                          _platformIcon(
                            _connect.remotePlatform,
                            _connect.remoteDeviceName,
                          ),
                          size: 20,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  margin: const EdgeInsets.only(right: 6),
                                  decoration: BoxDecoration(
                                    color: _connect.remoteOnline
                                        ? const Color(0xFF30D158)
                                        : const Color(0xFFFF9F0A),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    _connect.remoteDeviceName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              remoteTitle.isNotEmpty
                                  ? '${remotePlaying ? '正在播放' : '已暂停'} · $remoteTitle${remoteArtist.isNotEmpty ? ' — $remoteArtist' : ''}'
                                  : '${_connect.remoteOnline ? '局域网在线' : '等待重连'} · ${_connect.remoteIp}:${_connect.remotePort}',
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
                        icon: CupertinoIcons.backward_fill,
                        size: 30,
                        iconSize: 13,
                        onTap: () => _connect.sendRemoteCommand('prev'),
                      ),
                      const SizedBox(width: 5),
                      AppleGlassCircleButton(
                        icon: remotePlaying
                            ? CupertinoIcons.pause_fill
                            : CupertinoIcons.play_fill,
                        size: 34,
                        iconSize: 15,
                        onTap: () => _connect.sendRemoteCommand('toggle'),
                      ),
                      const SizedBox(width: 5),
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.forward_fill,
                        size: 30,
                        iconSize: 13,
                        onTap: () => _connect.sendRemoteCommand('next'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Interactive Remote Playback Progress Scrubber (theme-adaptive Light/Dark contrast!)
                  Column(
                    key: const ValueKey('connect_remote_scrubber'),
                    children: [
                      _RemoteVolumeTrack(
                        value: remoteRatio,
                        accent: accent,
                        onChanged: (v) {
                          setState(() {
                            _scrubbingRemote = true;
                            _remoteScrubRatio = v;
                          });
                        },
                        onChangeEnd: (v) {
                          setState(() => _scrubbingRemote = false);
                          if (remoteDurMs > 0) {
                            final targetSec = (remoteDurMs * v) / 1000.0;
                            unawaited(
                              _connect.sendRemoteCommand(
                                'seek',
                                value: targetSec,
                              ),
                            );
                          }
                        },
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            formatClockMs(curRemotePosMs),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            formatClockMs(remoteDurMs),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Interactive Remote Volume Control Bar
                  Row(
                    key: const ValueKey('connect_remote_volume'),
                    children: [
                      AppleSpringTap(
                        onTap: () {
                          final next = effectiveVol > 0.01
                              ? 0.0
                              : _preMuteRemoteVol.clamp(0.15, 1.0);
                          if (effectiveVol > 0.01) {
                            _preMuteRemoteVol = effectiveVol;
                          }
                          setState(() => _remoteVolDraft = next);
                          unawaited(
                            _connect.sendRemoteCommand('volume', value: next),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            effectiveVol <= 0.01
                                ? CupertinoIcons.speaker_slash_fill
                                : (effectiveVol < 0.5
                                    ? CupertinoIcons.speaker_1_fill
                                    : CupertinoIcons.speaker_2_fill),
                            size: 16,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                      Expanded(
                        child: _RemoteVolumeTrack(
                          value: effectiveVol,
                          accent: accent,
                          onChanged: (v) {
                            setState(() {
                              _draggingRemoteVol = true;
                              _remoteVolDraft = v;
                            });
                          },
                          onChangeEnd: (v) {
                            if (v > 0.01) _preMuteRemoteVol = v;
                            setState(() {
                              _draggingRemoteVol = false;
                              _remoteVolDraft = v;
                            });
                            unawaited(
                              _connect.sendRemoteCommand('volume', value: v),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 36,
                        child: Text(
                          '${(effectiveVol * 100).round()}%',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.arrow_up_right_circle_fill,
                          label: context.tr('connect.pushToRemote', '推送到它播'),
                          accentFill: true,
                          height: 36,
                          fontSize: 12.5,
                          onTap: () async {
                            final r = await _connect.pushCurrentTrackToRemote(app);
                            app.showToast(r.message);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.arrow_down_left_circle_fill,
                          label: context.tr('connect.pullToLocal', '拉取回本机'),
                          height: 36,
                          fontSize: 12.5,
                          onTap: () async {
                            final r = await _connect.pullRemoteTrackToLocal(app);
                            app.showToast(r.message);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        key: const ValueKey('connect_unpair_remote_btn'),
                        icon: CupertinoIcons.xmark_circle,
                        label: '断开',
                        height: 36,
                        horizontalPadding: 10,
                        fontSize: 12,
                        onTap: () async {
                          await _connect.unpairRemote();
                          app.showToast('已断开并移除该远端设备');
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 1.5 Connected Inbound Devices List with Disconnect / Delete (#150)
          if (_connect.connectedClients.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '已连入本机设备 (${_connect.connectedClients.length})',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              key: const ValueKey('connect_connected_clients_section'),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < _connect.connectedClients.length; i++) ...[
                    Builder(
                      builder: (_) {
                        final c = _connect.connectedClients[i];
                        final cid = (c['deviceId'] ?? '').toString().trim();
                        final cname = (c['deviceName'] ?? '弥音设备').toString();
                        final cplat = (c['platform'] ?? '').toString();
                        final cip = (c['hostIp'] ?? '').toString();
                        final label = MeluneConnectService.deviceLabelForPlatform(cplat);
                        return _RadarDeviceRow(
                          icon: _platformIcon(cplat, cname),
                          iconColor: const Color(0xFF30D158),
                          title: cname,
                          subtitle:
                              '$label · 已连接${cip.isNotEmpty ? ' · $cip' : ''}',
                          onlineDot: true,
                          actionLabel: '断开',
                          onAction: () =>
                              _connect.disconnectClient(cid, app: app),
                          onTap: () =>
                              _connect.disconnectClient(cid, app: app),
                        );
                      },
                    ),
                    if (i < _connect.connectedClients.length - 1)
                      const AppleHairline(indent: 62),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 2. Nearby MELUNE Devices Radar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Text(
                  _scanning
                      ? context.tr('connect.scanning', '正在扫描同一 Wi-Fi 下的弥音设备…')
                      : context.tr('connect.nearbyDevices', '附近弥音设备'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const Spacer(),
                if (_connect.hostRunning && _connect.hostIp != '127.0.0.1')
                  Text(
                    '本机 ${_connect.hostIp} · PIN ${_connect.hostPin}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          if (extraPeers.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: ApplePalette.subtleFill(context),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          CupertinoIcons.dot_radiowaves_left_right,
                          size: 18,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _scanning
                              ? '正在搜索局域网内的电脑、手机、平板与电视端弥音…'
                              : '暂未扫到其他弥音设备。请确认双方在同一 Wi-Fi 网段，或直接扫码 / 输入 PIN 配对。',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (isWindowsPc) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: AppleGlassPillButton(
                        icon: CupertinoIcons.shield_fill,
                        label: '一键放行 Windows 防火墙',
                        height: 30,
                        horizontalPadding: 12,
                        fontSize: 11.5,
                        onTap: () async {
                          final ok = await DesktopWindowBridge.instance
                              .allowConnectFirewall();
                          app.showToast(
                            ok ? '已添加弥音接力防火墙放行规则，正在重新扫描' : '未完成防火墙授权',
                          );
                          if (ok) unawaited(_scanNearby());
                        },
                      ),
                    ),
                  ],
                ],
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < extraPeers.length; i++) ...[
                    _RadarDeviceRow(
                      icon: _platformIcon(
                        (extraPeers[i]['platform'] ?? '').toString(),
                        (extraPeers[i]['deviceName'] ?? '').toString(),
                      ),
                      iconColor: accent,
                      title: (extraPeers[i]['deviceName'] ??
                              extraPeers[i]['hostIp'] ??
                              '弥音设备')
                          .toString(),
                      subtitle:
                          '${MeluneConnectService.deviceLabelForPlatform((extraPeers[i]['platform'] ?? '').toString())} · ${extraPeers[i]['hostIp']}:${extraPeers[i]['port'] ?? 43828}',
                      onlineDot: true,
                      actionLabel: '一键接力',
                      accentAction: true,
                      onAction: () async {
                        final ip = (extraPeers[i]['hostIp'] ?? '').toString().trim();
                        final port =
                            (extraPeers[i]['port'] as num?)?.toInt() ?? 43828;
                        final secret =
                            MeluneConnectService.deriveAccountConnectSecret(
                              app.account?.userid,
                            );
                        if (secret.isNotEmpty) {
                          final auto = await _connect.tryAutoPairWithPeer(
                            ip: ip,
                            port: port,
                            accountSecret: secret,
                            fallbackName:
                                (extraPeers[i]['deviceName'] ?? '').toString(),
                          );
                          if (auto.ok) {
                            app.showToast(auto.message);
                            return;
                          }
                        }
                        if (!context.mounted) return;
                        Navigator.of(context).maybePop();
                        showMeluneConnectSheet(
                          context,
                          initialIp: ip,
                          initialPort: port,
                        );
                      },
                      onTap: () {
                        final ip = (extraPeers[i]['hostIp'] ?? '').toString().trim();
                        final port =
                            (extraPeers[i]['port'] as num?)?.toInt() ?? 43828;
                        Navigator.of(context).maybePop();
                        showMeluneConnectSheet(
                          context,
                          initialIp: ip,
                          initialPort: port,
                        );
                      },
                    ),
                    if (i < extraPeers.length - 1) const AppleHairline(indent: 62),
                  ],
                ],
              ),
            ),

          const SizedBox(height: 16),

          // 3. Primary Connect Actions (compact labels guaranteed zero overflow at 360px!)
          Row(
            children: [
              if (isMobileOs) ...[
                Expanded(
                  child: AppleGlassPillButton(
                    icon: CupertinoIcons.qrcode_viewfinder,
                    label: context.tr('connect.scanQr', '扫码配对设备'),
                    accentFill: true,
                    height: 42,
                    horizontalPadding: 10,
                    fontSize: 12.5,
                    onTap: () => _scanAndPairDevice(app),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: AppleGlassPillButton(
                  icon: CupertinoIcons.qrcode,
                  label: context.tr('connect.hostQrNas', '本机码与 NAS'),
                  accentFill: !isMobileOs,
                  height: 42,
                  horizontalPadding: 10,
                  fontSize: 12.5,
                  onTap: () {
                    Navigator.of(context).maybePop();
                    showMeluneConnectSheet(context);
                  },
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // 4. Low-key Secondary Entry: DLNA TV / Speaker Casting
          AppleSpringTap(
            pressedScale: 0.988,
            onTap: () {
              Navigator.of(context).maybePop();
              showDlnaCastSheet(context);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: ApplePalette.subtleFill(context),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.tv,
                    size: 16,
                    color: dlnaCasting
                        ? accent
                        : ApplePalette.secondaryLabel(context),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      dlnaCasting && dlnaName.isNotEmpty
                          ? 'DLNA 正在投屏：$dlnaName'
                          : context.tr('connect.dlnaRow', 'DLNA 无线投屏（电视 / 音箱）'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: dlnaCasting
                            ? accent
                            : ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 13,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RadarDeviceRow extends StatelessWidget {
  const _RadarDeviceRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
    required this.onTap,
    this.accentAction = false,
    this.onlineDot = false,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback onTap;
  final bool accentAction;
  final bool onlineDot;

  @override
  Widget build(BuildContext context) {
    return AppleSpringTap(
      pressedScale: 0.985,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 18, color: iconColor),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (onlineDot)
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: const BoxDecoration(
                            color: Color(0xFF30D158),
                            shape: BoxShape.circle,
                          ),
                        ),
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle,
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
            const SizedBox(width: 8),
            AppleGlassPillButton(
              label: actionLabel,
              accentFill: accentAction,
              height: 30,
              horizontalPadding: 12,
              fontSize: 11.5,
              onTap: onAction,
            ),
          ],
        ),
      ),
    );
  }
}

class _RemoteVolumeTrack extends StatefulWidget {
  const _RemoteVolumeTrack({
    required this.value,
    required this.accent,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final double value;
  final Color accent;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  State<_RemoteVolumeTrack> createState() => _RemoteVolumeTrackState();
}

class _RemoteVolumeTrackState extends State<_RemoteVolumeTrack> {
  bool _dragging = false;
  double _last = 0;

  @override
  Widget build(BuildContext context) {
    final v = widget.value.clamp(0.0, 1.0);
    return SizedBox(
      height: 26,
      child: LayoutBuilder(
        builder: (_, c) {
          final w = c.maxWidth;
          double ratioAt(double dx) => w <= 0 ? 0.0 : (dx / w).clamp(0.0, 1.0);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              final r = ratioAt(d.localPosition.dx);
              _last = r;
              widget.onChangeEnd(r);
            },
            onHorizontalDragStart: (d) {
              final r = ratioAt(d.localPosition.dx);
              _last = r;
              setState(() => _dragging = true);
              widget.onChanged(r);
            },
            onHorizontalDragUpdate: (d) {
              final r = ratioAt(d.localPosition.dx);
              _last = r;
              widget.onChanged(r);
            },
            onHorizontalDragEnd: (_) {
              setState(() => _dragging = false);
              widget.onChangeEnd(_last);
            },
            onHorizontalDragCancel: () => setState(() => _dragging = false),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                height: _dragging ? 8.0 : 5.5,
                width: w,
                decoration: BoxDecoration(
                  color: ApplePalette.subtleFill(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                clipBehavior: Clip.antiAlias,
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: v,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: widget.accent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
