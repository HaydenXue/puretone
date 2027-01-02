import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Native Android DLNA / UPnP Wireless Cast Sheet:
/// Discovers LAN TVs & speakers via SSDP, supports direct IP probing, casts active track,
/// and controls remote play/pause/stop/volume.
Future<void> showDlnaCastSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.76, 0.90]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _DlnaCastSheet(),
    ),
  );
}

class _DlnaCastSheet extends StatefulWidget {
  const _DlnaCastSheet();

  @override
  State<_DlnaCastSheet> createState() => _DlnaCastSheetState();
}

class _DlnaCastSheetState extends State<_DlnaCastSheet> {
  final TextEditingController _hostCtrl = TextEditingController();
  bool _scanning = false;
  bool _castingBusy = false;
  List<DlnaDeviceItem> _devices = const [];
  double _volume = 60;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    MeluneNativePlayer.instance.dlnaStopDiscovery();
    super.dispose();
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final found = await MeluneNativePlayer.instance.dlnaStartDiscovery(timeoutMs: 3600);
      if (mounted) {
        setState(() {
          if (found.isNotEmpty) _devices = found;
        });
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _probeManualIp(MeluneAppState app) async {
    final host = _hostCtrl.text.trim();
    if (host.isEmpty) return;
    setState(() => _scanning = true);
    try {
      final res = await MeluneNativePlayer.instance.dlnaProbeDevice(host);
      if (!mounted) return;
      if (res.ok && res.device != null) {
        final d = res.device!;
        setState(() {
          _devices = [d, ..._devices.where((e) => e.udn != d.udn)];
        });
        _hostCtrl.clear();
        app.showToast('已发现设备：${d.name}');
      } else {
        app.showToast(res.error.isNotEmpty ? res.error : '未在该 IP 发现 DLNA 渲染器');
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _castTo(MeluneAppState app, DlnaDeviceItem device) async {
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
      app.showToast(res.ok ? '已投屏至「${device.name}」' : (res.error.isNotEmpty ? res.error : '投屏失败'));
    } finally {
      if (mounted) setState(() => _castingBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final merged = <DlnaDeviceItem>[
      ..._devices,
      ...app.dlnaDevices.where((d) => !_devices.any((e) => e.udn == d.udn)),
    ];
    final isCasting = app.dlnaState['casting'] == true || app.dlnaState['connected'] == true;
    final activeDeviceName = (app.dlnaState['deviceName'] ?? '').toString();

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
          Row(
            children: [
              Icon(CupertinoIcons.tv, size: 22, color: ApplePalette.accent(context)),
              const SizedBox(width: 8),
              Text(
                'DLNA 无线投屏',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
              AppleGlassPillButton(
                icon: CupertinoIcons.refresh,
                label: _scanning ? '搜索中…' : '重新扫描',
                height: 34,
                horizontalPadding: 12,
                fontSize: 12.5,
                onTap: _scan,
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (isCasting) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ApplePalette.accent(context).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: ApplePalette.accent(context).withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '正在投屏：${activeDeviceName.isNotEmpty ? activeDeviceName : '远程设备'}',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      AppleGlassPillButton(
                        label: '停止投屏',
                        height: 30,
                        horizontalPadding: 12,
                        fontSize: 12,
                        onTap: () => MeluneNativePlayer.instance.dlnaControl('stop'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.play_fill,
                        size: 40,
                        iconSize: 18,
                        onTap: () => MeluneNativePlayer.instance.dlnaControl('play'),
                      ),
                      const SizedBox(width: 14),
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.pause_fill,
                        size: 40,
                        iconSize: 18,
                        onTap: () => MeluneNativePlayer.instance.dlnaControl('pause'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        CupertinoIcons.speaker_2_fill,
                        size: 16,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Slider(
                          value: (_volume / 100.0).clamp(0.0, 1.0),
                          onChanged: (v) {
                            setState(() => _volume = (v * 100).roundToDouble());
                            MeluneNativePlayer.instance.dlnaSetVolume(_volume.round());
                          },
                        ),
                      ),
                      Text(
                        '${_volume.round()}%',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Discovered LAN Devices
          Text(
            '局域网可用音箱 / 电视 (${merged.length})',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
          const SizedBox(height: 8),
          if (merged.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(context)),
              ),
              child: Column(
                children: [
                  Icon(
                    CupertinoIcons.wifi,
                    size: 32,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _scanning ? '正在局域网广播发现 DLNA 设备…' : '暂未发现同网段 DLNA 设备',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '请确认电视或音箱与手机处于同一 Wi-Fi，或在下方输入设备 IP 直连',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.tertiaryLabel(context),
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
              child: Column(
                children: [
                  for (var i = 0; i < merged.length; i++) ...[
                    if (i > 0) const AppleHairline(indent: 52),
                    AppleSpringTap(
                      onTap: _castingBusy ? null : () => _castTo(app, merged[i]),
                      pressedScale: 0.985,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.hifispeaker_fill,
                              size: 20,
                              color: ApplePalette.accent(context),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    merged[i].name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  Text(
                                    '${merged[i].manufacturer} · ${merged[i].host}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            AppleGlassPillButton(
                              label: _castingBusy ? '连接中' : '投屏',
                              accentFill: true,
                              height: 30,
                              horizontalPadding: 12,
                              fontSize: 12,
                              onTap: () => _castTo(app, merged[i]),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

          const SizedBox(height: 16),
          Text(
            '手动输入设备 IP 探测',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: TextField(
                    controller: _hostCtrl,
                    onSubmitted: (_) => _probeManualIp(app),
                    decoration: const InputDecoration(
                      hintText: '例如 192.168.1.108',
                      border: NoInputBorder(),
                      enabledBorder: NoInputBorder(),
                      focusedBorder: NoInputBorder(),
                      filled: false,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AppleGlassPillButton(
                label: '探测',
                accentFill: true,
                height: 44,
                horizontalPadding: 16,
                fontSize: 13.5,
                onTap: () => _probeManualIp(app),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
