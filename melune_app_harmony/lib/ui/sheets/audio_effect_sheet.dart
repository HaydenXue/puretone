import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/autoeq_profiles.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/dlna_cast_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

enum _AudioFxTab { songEffect, spatial, loudness, eq }
enum _SpatialSubTab { mine, artist, headphone, market }

/// 1:1 MELUNE v2.9.1 `AudioEffectSheet.vue` 4-Tab Flagship Audio Engine & DSP Sheet:
/// - Top: 4-tier Quality Selector (dims unavailable tiers) + Signal Chain Badge + DLNA Cast button
/// - Tab 1: 歌曲音效 (8 KuGou Cloud Magic Track Variant Effects)
/// - Tab 2: 空间音效 (我的 / 艺人 / 耳机品牌型号适配 / 社区市场 + Convolver Wet-Mix + Local IRS Import)
/// - Tab 3: 响度与过渡 (USB DAC Exclusive / Transition & Fade-in / Gain / Loudness / Focus Loss)
/// - Tab 4: 均衡器 (9 Presets + 10-Band Vertical Sliders + Reset)
Future<void> showAudioEffectSheet(
  BuildContext context, {
  int initialTab = 0,
}) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.84, 0.94]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: _AudioEffectSheet(initialTab: initialTab),
    ),
  );
}

class _AudioEffectSheet extends StatefulWidget {
  const _AudioEffectSheet({this.initialTab = 0});

  final int initialTab;

  @override
  State<_AudioEffectSheet> createState() => _AudioEffectSheetState();
}

class _AudioEffectSheetState extends State<_AudioEffectSheet> {
  late _AudioFxTab _tab =
      _AudioFxTab.values[widget.initialTab.clamp(0, _AudioFxTab.values.length - 1)];
  _SpatialSubTab _spatialSub = _SpatialSubTab.mine;
  bool _showSignalDetail = false;

  // Spatial data caches
  bool _loadingSpatial = false;
  ({bool available, bool enabled})? _sysSpatial;
  List<SpatialEffectItem> _localEffects = const [];
  List<SpatialEffectItem> _artistEffects = const [];
  List<SpatialEffectItem> _marketEffects = const [];
  List<HeadphoneBrandItem> _brands = const [];
  HeadphoneBrandItem? _selectedBrand;
  List<HeadphoneModelItem> _models = const [];

  @override
  void initState() {
    super.initState();
    _loadLocalSpatial();
    _loadSysSpatial();
  }

  Future<void> _loadSysSpatial() async {
    final s = await MeluneNativePlayer.instance.getSpatialAudioStatus();
    if (mounted) setState(() => _sysSpatial = s);
  }

  Future<void> _loadLocalSpatial() async {
    final list = await MeluneNativePlayer.instance.listLocalSpatialEffects();
    if (mounted) setState(() => _localEffects = list);
  }

  Future<void> _loadSpatialSub(_SpatialSubTab sub) async {
    setState(() {
      _spatialSub = sub;
      _loadingSpatial = true;
    });
    try {
      switch (sub) {
        case _SpatialSubTab.mine:
          _localEffects = await MeluneNativePlayer.instance.listLocalSpatialEffects();
          break;
        case _SpatialSubTab.artist:
          if (_artistEffects.isEmpty) {
            _artistEffects = await KugouApi.instance.getArtistSpatialEffects();
          }
          break;
        case _SpatialSubTab.headphone:
          if (_brands.isEmpty) {
            _brands = await KugouApi.instance.getHeadphoneBrands();
            if (_brands.isNotEmpty) {
              _selectedBrand = _brands.first;
              _models = await KugouApi.instance.getHeadphoneModels(_brands.first.id);
            }
          }
          break;
        case _SpatialSubTab.market:
          if (_marketEffects.isEmpty) {
            _marketEffects = await KugouApi.instance.getMarketplaceSpatialEffects();
          }
          break;
      }
    } finally {
      if (mounted) setState(() => _loadingSpatial = false);
    }
  }

  Future<void> _selectBrand(HeadphoneBrandItem b) async {
    setState(() {
      _selectedBrand = b;
      _loadingSpatial = true;
    });
    try {
      _models = await KugouApi.instance.getHeadphoneModels(b.id);
    } finally {
      if (mounted) setState(() => _loadingSpatial = false);
    }
  }

  Future<void> _importIrs(MeluneAppState app) async {
    final pick = await MeluneNativeSystem.instance.pickLocalAudioFiles();
    if (pick.cancelled || pick.paths.isEmpty) return;
    final res = await MeluneNativePlayer.instance.importCustomIrs(uri: pick.paths.first);
    if (res.ok) {
      app.showToast('已导入 IRS 脉冲：${res.name}');
      await _loadLocalSpatial();
    } else {
      app.showToast(res.error.isNotEmpty ? res.error : '导入 IRS 失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final confirmedAvail = app.activeSongAvailableQualities;
    final st = app.exclusiveAudioStatus;
    final exActive = st['active'] == true;
    final exDev = (st['deviceName'] ?? '').toString();
    final exSr = (st['sampleRate'] as num?)?.toInt() ?? 0;
    final exBits = (st['bitDepth'] as num?)?.toInt() ?? 0;
    final srcSpec = app.audioSpec.displayLabel.isNotEmpty
        ? app.audioSpec.displayLabel
        : app.activeQuality.label;
    final outSrStr = exSr > 0
        ? '${(exSr / 1000).toStringAsFixed(exSr % 1000 == 0 ? 0 : 1)}kHz'
        : '48kHz';
    final outBitsStr = exBits > 0 ? '$exBits-bit' : '24-bit';

    return FocusScope(
      autofocus: true,
      child: AppleGlassSheetSurface(
        maxHeightFactor: 0.90,
        child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
            child: Row(
              children: [
                Text(
                  context.tr('audioFx.title', '音效与音质'),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AppleSpringTap(
                      onTap: () => setState(() => _showSignalDetail = !_showSignalDetail),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: exActive
                              ? const Color(0x2834C759)
                              : ApplePalette.subtleFill(context),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          srcSpec,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: exActive
                                ? const Color(0xFF34C759)
                                : ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.tv,
                  size: 34,
                  iconSize: 16,
                  onTap: () {
                    Navigator.of(context).maybePop();
                    showDlnaCastSheet(context);
                  },
                ),
              ],
            ),
          ),

          if (_showSignalDetail)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ApplePalette.subtleFill(context),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '信号链路：$srcSpec  →  ${app.activeSpatialEffectName.isNotEmpty ? '空间卷积(${app.activeSpatialEffectName}) → ' : ''}${exActive ? 'Bit-Perfect 直通' : '32-bit 浮点混音'}  →  ${exDev.isNotEmpty ? exDev : '系统音频输出'} ($outSrStr / $outBitsStr)',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
            ),

          // Top 4-Tier Quality Selector — ALL 4 tiers are ALWAYS clickable so users can switch
          // preferred quality & resolve 320K/FLAC/Hi-Res via `/v6/priv_url` even on FM/Search tracks!
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: Row(
              children: [
                for (final q in AudioQuality.values) ...[
                  Expanded(
                    child: _QualityChip(
                      quality: q,
                      selected: app.preferredQuality == q,
                      available: confirmedAvail == null || confirmedAvail.contains(q),
                      onTap: () => app.setPreferredQuality(q),
                    ),
                  ),
                  if (q != AudioQuality.values.last) const SizedBox(width: 6),
                ],
              ],
            ),
          ),

          // 1:1 v2.9.1 4-Tab Bar: 歌曲音效 / 空间音效 / 响度与过渡 / 均衡器
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: AppleGlassSegmentBar<_AudioFxTab>(
              value: _tab,
              onChanged: (next) {
                MeluneNativeSystem.instance.haptic('selection');
                setState(() => _tab = next);
                if (next == _AudioFxTab.spatial && _artistEffects.isEmpty) {
                  _loadSpatialSub(_spatialSub);
                }
              },
              segments: [
                (_AudioFxTab.songEffect, context.tr('audioFx.songFx', '歌曲音效')),
                (_AudioFxTab.spatial, context.tr('audioFx.spatial', '空间音效')),
                (_AudioFxTab.loudness, context.tr('audioFx.transitions', '响度过渡')),
                (_AudioFxTab.eq, context.tr('audioFx.eq', '均衡器')),
              ],
            ),
          ),

          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                18,
                2,
                18,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              child: switch (_tab) {
                _AudioFxTab.songEffect => _buildSongEffectTab(context, app),
                _AudioFxTab.spatial => _buildSpatialTab(context, app),
                _AudioFxTab.loudness => _buildLoudnessTab(context, app),
                _AudioFxTab.eq => _buildEqTab(context, app),
              },
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildSongEffectTab(BuildContext context, MeluneAppState app) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '云端魔法单曲分轨音效（仅作用于当前播放曲目）',
          style: TextStyle(
            fontSize: 12.5,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.35,
          ),
          itemCount: kSongEffectOptions.length,
          itemBuilder: (ctx, i) {
            final opt = kSongEffectOptions[i];
            final active = app.activeSongEffectId == opt.id;
            return AppleSpringTap(
              onTap: () => app.applySongEffect(opt.id),
              pressedScale: 0.96,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: active
                      ? ApplePalette.accent(context).withValues(alpha: 0.16)
                      : ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: active
                        ? ApplePalette.accent(context).withValues(alpha: 0.55)
                        : ApplePalette.cardBorder(context),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            opt.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: active
                                  ? ApplePalette.accent(context)
                                  : ApplePalette.label(context),
                            ),
                          ),
                        ),
                        if (active)
                          Icon(
                            CupertinoIcons.checkmark_circle_fill,
                            size: 16,
                            color: ApplePalette.accent(context),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      opt.subtitle,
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
            );
          },
        ),
      ],
    );
  }

  /// 鸿蒙端的空间音效只有一条路：系统级空间音频。
  /// 卷积（IRS/WAV 干湿比）需要应用拿到 PCM 采样，AVPlayer 不提供，
  /// 所以这里如实展示系统开关状态，并把「不支持」变成可操作的引导。
  Widget _systemSpatialCard(BuildContext context) {
    final s = _sysSpatial;
    final String stateText;
    final Color stateColor;
    final String body;
    if (s == null) {
      stateText = '检测中';
      stateColor = ApplePalette.secondaryLabel(context);
      body = '正在读取系统空间音频状态…';
    } else if (!s.available) {
      stateText = '不支持';
      stateColor = ApplePalette.secondaryLabel(context);
      body = '当前系统未开放空间音频能力（需 HarmonyOS 5.0 以上且设备/耳机支持）。';
    } else if (s.enabled) {
      stateText = '已开启';
      stateColor = const Color(0xFF34C759);
      body = '系统已对当前输出设备开启空间音频，声音由系统做空间化渲染，无需应用介入。';
    } else {
      stateText = '未开启';
      stateColor = const Color(0xFFFF9F0A);
      body = '请到「设置 → 声音和振动 → 空间音频」打开，并佩戴支持空间音频的耳机。';
    }
    return Container(
      padding: const EdgeInsets.all(14),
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
              Expanded(
                child: Text(
                  '系统空间音频',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: stateColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  stateText,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: stateColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.refresh,
                size: 26,
                iconSize: 13,
                onTap: _loadSysSpatial,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '系统空间音频只能引导去设置里开关；下面的卷积声场（IRS/WAV + 干湿比）由弥音自建内核渲染，选中即生效。',
            style: TextStyle(
              fontSize: 11,
              height: 1.35,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpatialTab(BuildContext context, MeluneAppState app) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _systemSpatialCard(context),
        const SizedBox(height: 12),

        // Active Convolver Status & Wet-Mix Slider
        Container(
          padding: const EdgeInsets.all(14),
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
                  Expanded(
                    child: Text(
                      app.activeSpatialEffectName.isNotEmpty
                          ? '当前卷积：${app.activeSpatialEffectName}'
                          : '空间卷积音效：未启用',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: ApplePalette.label(context),
                      ),
                    ),
                  ),
                  if (app.activeSpatialEffectId.isNotEmpty)
                    AppleGlassPillButton(
                      label: '关闭',
                      height: 28,
                      horizontalPadding: 11,
                      fontSize: 11.5,
                      onTap: app.clearSpatialEffect,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '声场干湿比',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Slider(
                      value: app.spatialWetMix.clamp(0.0, 1.0),
                      onChanged: app.setSpatialWetMix,
                    ),
                  ),
                  Text(
                    '${(app.spatialWetMix * 100).round()}%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.accent(context),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4 Spatial Sub-Tabs: 我的 / 艺人 / 耳机 / 市场
        Row(
          children: [
            for (final item in const [
              (_SpatialSubTab.mine, '我的'),
              (_SpatialSubTab.artist, '艺人调音'),
              (_SpatialSubTab.headphone, '耳机适配'),
              (_SpatialSubTab.market, '社区市场'),
            ]) ...[
              Expanded(
                child: AppleGlassPillButton(
                  label: item.$2,
                  height: 32,
                  horizontalPadding: 6,
                  fontSize: 12,
                  accentFill: _spatialSub == item.$1,
                  onTap: () => _loadSpatialSub(item.$1),
                ),
              ),
              if (item.$1 != _SpatialSubTab.market) const SizedBox(width: 6),
            ],
          ],
        ),
        const SizedBox(height: 12),

        if (_spatialSub == _SpatialSubTab.mine) ...[
          Row(
            children: [
              Text(
                '已缓存与自定义脉冲文件 (IRS/WAV)',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const Spacer(),
              AppleGlassPillButton(
                icon: CupertinoIcons.plus,
                label: '导入 IRS',
                height: 30,
                horizontalPadding: 11,
                fontSize: 12,
                onTap: () => _importIrs(app),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_localEffects.isEmpty)
            _emptyHint(context, '内置声场正在生成，稍后下拉刷新；也可以点右上角导入自己的 WAV/IRS。')
          else
            for (final e in _localEffects) _spatialRow(context, app, e),
        ] else if (_spatialSub == _SpatialSubTab.headphone) ...[
          if (_loadingSpatial && _brands.isEmpty)
            _emptyHint(context, '正在加载耳机品牌库…')
          else ...[
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _brands.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (ctx, i) {
                  final b = _brands[i];
                  return AppleGlassPillButton(
                    label: b.name,
                    height: 30,
                    horizontalPadding: 12,
                    fontSize: 12,
                    accentFill: _selectedBrand?.id == b.id,
                    onTap: () => _selectBrand(b),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            if (_loadingSpatial)
              _emptyHint(context, '正在拉取型号频响校正曲线…')
            else if (_models.isEmpty)
              _emptyHint(context, '该品牌暂无可适配型号')
            else
              for (final m in _models)
                _spatialRow(
                  context,
                  app,
                  SpatialEffectItem(
                    id: m.id,
                    name: m.name,
                    subtitle: '${m.brandName} 专属声学补偿曲线',
                    author: m.brandName,
                    irsUrl: m.irsUrl,
                  ),
                ),
          ],
        ] else ...[
          if (_loadingSpatial)
            _emptyHint(context, '正在加载空间音效预设…')
          else ...[
            for (final e in (_spatialSub == _SpatialSubTab.artist ? _artistEffects : _marketEffects))
              _spatialRow(context, app, e),
          ],
        ],
      ],
    );
  }

  Widget _spatialRow(BuildContext context, MeluneAppState app, SpatialEffectItem item) {
    final active = app.activeSpatialEffectId == item.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppleSpringTap(
        onTap: () => app.applySpatialEffect(item),
        pressedScale: 0.985,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: active
                ? ApplePalette.accent(context).withValues(alpha: 0.14)
                : ApplePalette.groupedCard(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? ApplePalette.accent(context).withValues(alpha: 0.48)
                  : ApplePalette.cardBorder(context),
            ),
          ),
          child: Row(
            children: [
              if (item.iconUrl.isNotEmpty) ...[
                MeluneArtwork(url: item.iconUrl, size: 40, radius: 10),
                const SizedBox(width: 10),
              ] else ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    CupertinoIcons.sparkles,
                    size: 18,
                    color: ApplePalette.accent(context),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: active ? ApplePalette.accent(context) : ApplePalette.label(context),
                      ),
                    ),
                    Text(
                      item.subtitle.isNotEmpty ? item.subtitle : item.author,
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
              if (active)
                Icon(
                  CupertinoIcons.checkmark_circle_fill,
                  size: 18,
                  color: ApplePalette.accent(context),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyHint(BuildContext context, String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ApplePalette.cardBorder(context)),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13,
          height: 1.45,
          color: ApplePalette.secondaryLabel(context),
        ),
      ),
    );
  }

  Widget _buildLoudnessTab(BuildContext context, MeluneAppState app) {
    final st = app.exclusiveAudioStatus;
    final exActive = st['active'] == true;
    final exMode = (st['mode'] ?? 'shared').toString();
    final exFallback = (st['fallbackReason'] ?? '').toString();
    final exBadge = !app.exclusiveAudioMode
        ? '未开启'
        : exActive
            ? (exMode == 'android-bit-perfect' ? 'Bit-Perfect 直通' : 'USB 定向直通')
            : (st['isUsbDevice'] == true ? '协商中' : '等待 USB DAC');

    return Column(
      children: [
        _GroupCard(
          title: 'USB DAC 独占 / 位完美直通',
          badge: exBadge,
          badgeHighlight: exActive,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '绕过系统 SRC 重采样与内置 DSP，直连外接小尾巴 / USB DAC 硬件时钟',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.38,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Switch(
                    value: app.exclusiveAudioMode,
                    onChanged: app.setExclusiveAudioMode,
                  ),
                ],
              ),
              if (exFallback.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  exFallback,
                  style: const TextStyle(fontSize: 11, color: Color(0xFFFF9F0A)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _GroupCard(
          title: '切歌过渡与恢复淡入（双 Deck 引擎）',
          badge: switch (app.transitionMode) {
            'rhythm' => '节奏混音',
            'natural' => '自然融合',
            'fade' => '交叉淡化',
            'gapless' => '无缝衔接',
            _ => '已关闭',
          },
          badgeHighlight: app.transitionMode != 'off',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final m in const [
                    ('rhythm', '节奏混音'),
                    ('natural', '自然融合'),
                    ('fade', '交叉淡化'),
                    ('gapless', '无缝衔接'),
                    ('off', '关闭'),
                  ])
                    AppleGlassPillButton(
                      label: m.$2,
                      height: 32,
                      horizontalPadding: 12,
                      fontSize: 12,
                      accentFill: app.transitionMode == m.$1,
                      onTap: () => app.setTransitionMode(m.$1),
                    ),
                ],
              ),
              if (app.transitionMode != 'off') ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      '混音重叠时长',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${(app.transitionDurationMs / 1000).toStringAsFixed(1)} 秒',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.accent(context),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                AppleGlassSegmentBar<int>(
                  value: const [1500, 2500, 4000, 6000].contains(app.transitionDurationMs)
                      ? app.transitionDurationMs
                      : 2500,
                  onChanged: app.setTransitionDurationMs,
                  segments: const [
                    (1500, '1.5s'),
                    (2500, '2.5s'),
                    (4000, '4.0s'),
                    (6000, '6.0s'),
                  ],
                ),
                if (app.transitionMode == 'rhythm' || app.transitionMode == 'natural') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '智能节拍对齐 (Beat Sync)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      Switch(
                        value: app.transitionBeatSync,
                        onChanged: app.setTransitionBeatSync,
                      ),
                    ],
                  ),
                ],
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '暂停恢复平滑淡入（防止突兀爆音）',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ApplePalette.label(context),
                      ),
                    ),
                  ),
                  Switch(
                    value: app.playbackFadeInEnabled,
                    onChanged: app.setPlaybackFadeInEnabled,
                  ),
                ],
              ),
              if (app.playbackFadeInEnabled) ...[
                const SizedBox(height: 6),
                AppleGlassSegmentBar<int>(
                  value: const [300, 500, 1000, 1600].contains(app.playbackFadeInMs)
                      ? app.playbackFadeInMs
                      : 500,
                  onChanged: app.setPlaybackFadeInMs,
                  segments: const [
                    (300, '0.3s'),
                    (500, '0.5s'),
                    (1000, '1.0s'),
                    (1600, '1.6s'),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '忽略短暂通知提示音焦点打断',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ApplePalette.label(context),
                      ),
                    ),
                  ),
                  Switch(
                    value: app.ignoreBriefFocusLoss,
                    onChanged: app.setIgnoreBriefFocusLoss,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _GroupCard(
          title: '增益补偿与双向响度保护',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '输出增益补偿',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const SizedBox(height: 6),
              AppleGlassSegmentBar<double>(
                value: app.outputGainDb,
                onChanged: app.setOutputGainDb,
                segments: const [
                  (0.0, '0 dB'),
                  (2.5, '+2.5 dB'),
                  (4.5, '+4.5 dB'),
                  (6.0, '+6.0 dB'),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '双向响度保护 (ReplayGain)',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const SizedBox(height: 6),
              AppleGlassSegmentBar<String>(
                value: app.levelingPreset,
                onChanged: app.setLevelingPreset,
                segments: const [
                  ('off', '关闭'),
                  ('balanced', '均衡 (-11)'),
                  ('night', '夜间 (-18)'),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEqTab(BuildContext context, MeluneAppState app) {
    final activeAutoEq = kCuratedAutoEqProfiles
        .where((p) => 'autoeq:${p.id}' == app.eqPresetId || p.id == app.eqPresetId)
        .firstOrNull;
    final badgeLabel = activeAutoEq != null
        ? activeAutoEq.model
        : (kEqPresets.where((p) => p.id == app.eqPresetId).firstOrNull?.label ?? '自定义');

    return Column(
      children: [
        if (app.pluginHub.hasAutoEqPlugin) const EmbeddedAutoEqCard(),
        _GroupCard(
          title: '10 段原生硬件均衡器 (EQ)',
          badge: badgeLabel,
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final p in kEqPresets)
                AppleGlassPillButton(
                  label: p.label,
                  height: 31,
                  horizontalPadding: 11,
                  fontSize: 12,
                  accentFill: app.eqPresetId == p.id,
                  onTap: () => app.applyEqPreset(p),
                ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 162,
            child: Row(
              children: [
                for (var i = 0; i < 10; i++)
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          app.eqBands[i] >= 0
                              ? '+${app.eqBands[i].toStringAsFixed(0)}'
                              : app.eqBands[i].toStringAsFixed(0),
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: Slider(
                              value: ((app.eqBands[i] + 12.0) / 24.0).clamp(0.0, 1.0),
                              onChanged: (v) => app.updateEqBand(i, v * 24.0 - 12.0),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          kEqBandLabels[i],
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: AppleGlassPillButton(
              icon: CupertinoIcons.refresh,
              label: '一键复位平直',
              height: 32,
              horizontalPadding: 12,
              fontSize: 12,
              onTap: () => app.applyEqPreset(kEqPresets.first),
            ),
          ),
        ],
      ),
        ),
      ],
    );
  }
}

class _QualityChip extends StatelessWidget {
  const _QualityChip({
    required this.quality,
    required this.selected,
    required this.available,
    required this.onTap,
  });

  final AudioQuality quality;
  final bool selected;
  final bool available;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final shortLabel = switch (quality) {
      AudioQuality.standard => '128K',
      AudioQuality.high320 => '320K',
      AudioQuality.flac => 'FLAC',
      AudioQuality.hiRes => 'Hi-Res',
    };

    return Opacity(
      opacity: available ? 1.0 : 0.62,
      child: AppleSpringTap(
        onTap: onTap,
        pressedScale: 0.94,
        child: Container(
          height: 36,
          decoration: BoxDecoration(
            color: selected
                ? accent
                : ApplePalette.groupedCard(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? accent : ApplePalette.cardBorder(context),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            shortLabel,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: selected
                  ? ApplePalette.accentForeground(accent)
                  : ApplePalette.label(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.title,
    required this.child,
    this.badge = '',
    this.badgeHighlight = false,
  });

  final String title;
  final Widget child;
  final String badge;
  final bool badgeHighlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ApplePalette.cardBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
              if (badge.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: badgeHighlight
                        ? const Color(0x2834C759)
                        : ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeHighlight
                          ? const Color(0xFF34C759)
                          : ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}
