import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/dlna_cast_sheet.dart';
import 'package:melune_v3/ui/sheets/melune_connect_sheet.dart';
import 'package:prism_ui/prism_ui.dart';

/// Apple Control Center AirPlay Minimal Device Radar:
/// - Deferred 220ms network discovery so the sheet glides open at 120Hz with zero stutter.
/// - Top Current Output Hero (active speaker/USB DAC/DLNA + sample rate + 1-tap USB 直通).
/// - Unified Nearby Castable Devices Radar (LAN MELUNE peers + DLNA TVs & speakers).
/// - Bottom compact dual actions: `扫码连接设备` (real ZXing scanner) & `接力与 NAS`.
Future<void> showOutputDeviceHubSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.64, 0.86]),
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
  bool _castingBusy = false;
  List<DlnaDeviceItem> _dlnaDevices = const [];

  @override
  void initState() {
    super.initState();
    _connect.addListener(_onUpdate);
    // Defer LAN & SSDP discovery until sheet entrance settles for 120fps opening
    Future.delayed(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      unawaited(_connect.bindApp(app));
      unawaited(_scanNearby());
    });
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _scanNearby() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final results = await Future.wait<dynamic>([
        _connect.discoverPeers(),
        MeluneNativePlayer.instance.dlnaStartDiscovery(timeoutMs: 3000),
      ]);
      if (!mounted) return;
      final foundDlna = results[1] as List<DlnaDeviceItem>;
      if (foundDlna.isNotEmpty) {
        setState(() => _dlnaDevices = foundDlna);
      }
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

  Future<void> _castToDlna(MeluneAppState app, DlnaDeviceItem device) async {
    if (_castingBusy) return;
    final song = app.currentSong;
    if (song == null) {
      app.showToast('请先播放一首歌曲再投屏');
      return;
    }
    if (song.isLocal) {
      app.showToast('暂仅支持将在线/云盘曲目直投至 DLNA 设备');
      return;
    }
    setState(() => _castingBusy = true);
    try {
      ResolvedPlayStream? st;
      if (song.isCloud) {
        st = await KugouApi.instance.getCloudSongUrl(song);
      }
      st ??= await KugouApi.instance.resolveSongStream(song, app.preferredQuality);
      st ??= await app.pluginHub.resolveAudioFromPlugins(song, app.preferredQuality);
      if (st == null || st.url.isEmpty) {
        app.showToast('无法解析音频直链，请稍后重试');
        return;
      }
      final res = await MeluneNativePlayer.instance.dlnaCastTrack(
        udn: device.udn,
        url: st.url,
        song: song,
        headers: st.headers,
        isTrial: st.isTrial,
      );
      app.showToast(
        res.ok
            ? '已投屏至「${device.name}」'
            : (res.error.isNotEmpty ? res.error : '投屏失败'),
      );
    } finally {
      if (mounted) setState(() => _castingBusy = false);
    }
  }

  @override
  void dispose() {
    _connect.removeListener(_onUpdate);
    MeluneNativePlayer.instance.dlnaStopDiscovery();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);
    final usbActive = app.exclusiveAudioStatus['active'] == true;
    final usbName = (app.exclusiveAudioStatus['deviceName'] ?? '').toString();
    final usbRate = (app.exclusiveAudioStatus['sampleRate'] as num?)?.toInt() ?? 0;
    final dlnaCasting = app.dlnaState['casting'] == true;
    final dlnaName = (app.dlnaState['deviceName'] ?? '').toString();

    final mergedDlna = <DlnaDeviceItem>[
      ..._dlnaDevices,
      ...app.dlnaDevices.where((d) => !_dlnaDevices.any((e) => e.udn == d.udn)),
    ];
    final extraPeers = _connect.discoveredPeers.where((p) {
      final host = (p['hostIp'] ?? p['host'] ?? '').toString().trim();
      return host.isNotEmpty &&
          host != _connect.hostIp &&
          host != _connect.remoteIp;
    }).toList();

    final activeTitle = dlnaCasting && dlnaName.isNotEmpty
        ? 'DLNA · $dlnaName'
        : (usbActive && usbName.isNotEmpty ? 'USB DAC · $usbName' : '本机扬声器 / 耳机');
    final specLabel = app.audioSpec.displayLabel.isNotEmpty
        ? app.audioSpec.displayLabel
        : app.preferredQuality.label;
    final activeSubtitle = dlnaCasting
        ? '正在局域网无线投屏播放 · 轻点进入声学调节'
        : (usbActive
            ? '硬件直通独占 · ${usbRate > 0 ? '${(usbRate / 1000).toStringAsFixed(1)}kHz' : specLabel}'
            : '$specLabel · ${app.exclusiveAudioMode ? '插外置 DAC 自动独占直通' : '系统音频输出 · 点按调音效'}');

    final hasNearby =
        _connect.hasPairedRemote || extraPeers.isNotEmpty || mergedDlna.isNotEmpty;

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

          // Minimal AirPlay Header
          Row(
            children: [
              Text(
                '音频输出',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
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

          // 1. Current Active Audio Output Hero Card
          AppleSpringTap(
            pressedScale: 0.985,
            onTap: () {
              Navigator.of(context).maybePop();
              showAudioEffectSheet(context);
            },
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: accent.withValues(alpha: 0.35),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: app.isPlaying
                        ? AppleEqualizerWave(playing: true, color: accent, size: 18)
                        : Icon(
                            usbActive
                                ? CupertinoIcons.hifispeaker_fill
                                : (dlnaCasting
                                    ? CupertinoIcons.tv_fill
                                    : CupertinoIcons.headphones),
                            size: 21,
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
                                activeTitle,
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
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '当前',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2.5),
                        Text(
                          activeSubtitle,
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
                    label: app.exclusiveAudioMode ? '直通开' : 'USB 直通',
                    accentFill: app.exclusiveAudioMode,
                    height: 30,
                    horizontalPadding: 11,
                    fontSize: 11.5,
                    onTap: () => app.setExclusiveAudioMode(!app.exclusiveAudioMode),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 2. Unified Nearby Castable Devices Radar Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Text(
                  _scanning ? '正在探测附近设备…' : '附近可投射设备',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Navigator.of(context).maybePop();
                    showDlnaCastSheet(context);
                  },
                  child: Text(
                    'DLNA 手动探测 ›',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          if (!hasNearby)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Row(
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
                          ? '正在同一 Wi-Fi 下检索弥音设备与 DLNA 电视 / 音箱…'
                          : '暂未发现局域网设备，可点下方「扫码连接」直接配对电脑或电视端弥音',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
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
                  // Paired MELUNE Connect Device
                  if (_connect.hasPairedRemote) ...[
                    _RadarDeviceRow(
                      icon: CupertinoIcons.desktopcomputer,
                      iconColor: const Color(0xFF3456BE),
                      title: _connect.remoteDeviceName,
                      subtitle:
                          '弥音接力 · ${_connect.remoteOnline ? '在线' : '待连接'} (${_connect.remoteIp})',
                      onlineDot: _connect.remoteOnline,
                      actionLabel: '推送播',
                      accentAction: true,
                      onAction: () async {
                        final r = await _connect.pushCurrentTrackToRemote(app);
                        app.showToast(r.message);
                      },
                      onTap: () {
                        Navigator.of(context).maybePop();
                        showMeluneConnectSheet(context);
                      },
                    ),
                    if (extraPeers.isNotEmpty || mergedDlna.isNotEmpty)
                      const AppleHairline(indent: 62),
                  ],

                  // Discovered LAN MELUNE Peers
                  for (var i = 0; i < extraPeers.length; i++) ...[
                    _RadarDeviceRow(
                      icon: CupertinoIcons.dot_radiowaves_left_right,
                      iconColor: const Color(0xFF0A84FF),
                      title: (extraPeers[i]['deviceName'] ??
                              extraPeers[i]['hostIp'] ??
                              extraPeers[i]['host'] ??
                              '弥音设备')
                          .toString(),
                      subtitle:
                          '局域网弥音 · ${extraPeers[i]['hostIp'] ?? extraPeers[i]['host']}:${extraPeers[i]['port'] ?? 43828}',
                      actionLabel: '直连',
                      onAction: () async {
                        final ip = (extraPeers[i]['hostIp'] ?? extraPeers[i]['host'] ?? '').toString().trim();
                        final port = (extraPeers[i]['port'] as num?)?.toInt() ?? 43828;
                        final secret = MeluneConnectService.deriveAccountConnectSecret(
                          app.account?.userid,
                        );
                        if (secret.isNotEmpty) {
                          final auto = await _connect.tryAutoPairWithPeer(
                            ip: ip,
                            port: port,
                            accountSecret: secret,
                            fallbackName: (extraPeers[i]['deviceName'] ?? '').toString(),
                          );
                          app.showToast(auto.message);
                          if (auto.ok) return;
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
                        Navigator.of(context).maybePop();
                        showMeluneConnectSheet(context);
                      },
                    ),
                    if (i < extraPeers.length - 1 || mergedDlna.isNotEmpty)
                      const AppleHairline(indent: 62),
                  ],

                  // Discovered DLNA TVs & Speakers
                  for (var i = 0; i < mergedDlna.length; i++) ...[
                    _RadarDeviceRow(
                      icon: CupertinoIcons.tv,
                      iconColor: const Color(0xFF5856D6),
                      title: mergedDlna[i].name,
                      subtitle: mergedDlna[i].host.isNotEmpty
                          ? 'DLNA 投屏 · ${mergedDlna[i].host}'
                          : 'DLNA / UPnP 渲染器',
                      actionLabel: _castingBusy ? '投屏中' : '投屏',
                      onAction: () => _castToDlna(app, mergedDlna[i]),
                      onTap: () {
                        Navigator.of(context).maybePop();
                        showDlnaCastSheet(context);
                      },
                    ),
                    if (i < mergedDlna.length - 1) const AppleHairline(indent: 62),
                  ],
                ],
              ),
            ),

          const SizedBox(height: 16),

          // 3. Bottom Compact Dual Actions
          Row(
            children: [
              Expanded(
                child: AppleGlassPillButton(
                  icon: CupertinoIcons.qrcode_viewfinder,
                  label: '扫码连接设备',
                  accentFill: true,
                  height: 42,
                  fontSize: 13,
                  onTap: () => _scanAndPairDevice(app),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppleGlassPillButton(
                  icon: CupertinoIcons.dot_radiowaves_left_right,
                  label: '接力与 NAS',
                  height: 42,
                  fontSize: 13,
                  onTap: () {
                    Navigator.of(context).maybePop();
                    showMeluneConnectSheet(context);
                  },
                ),
              ),
            ],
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
                      if (onlineDot) ...[
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: const BoxDecoration(
                            color: Color(0xFF30D158),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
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
