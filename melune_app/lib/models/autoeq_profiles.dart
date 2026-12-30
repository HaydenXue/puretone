import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';

@immutable
class AutoEqHeadphoneProfile {
  const AutoEqHeadphoneProfile({
    required this.id,
    required this.brand,
    required this.model,
    required this.formFactor,
    required this.bands,
  });

  final String id;
  final String brand;
  final String model;
  final String formFactor; // '入耳 TWS' | '头戴封闭' | '头戴开放' | '有线入耳'
  /// 10-band Harman Target compensation (31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k Hz)
  final List<double> bands;

  String get fullName => '$brand $model';
}

const kCuratedAutoEqProfiles = <AutoEqHeadphoneProfile>[
  AutoEqHeadphoneProfile(
    id: 'airpods-pro-2',
    brand: 'Apple',
    model: 'AirPods Pro 2 (USB-C)',
    formFactor: '入耳 TWS',
    bands: [1.2, 0.5, -0.8, -1.2, -0.4, 0.6, 1.4, 0.8, -0.6, 1.5],
  ),
  AutoEqHeadphoneProfile(
    id: 'airpods-max',
    brand: 'Apple',
    model: 'AirPods Max',
    formFactor: '头戴封闭',
    bands: [0.8, -0.6, -1.5, -0.8, 0.4, 1.8, 2.6, 1.4, -1.2, 0.9],
  ),
  AutoEqHeadphoneProfile(
    id: 'airpods-4-anc',
    brand: 'Apple',
    model: 'AirPods 4 (ANC)',
    formFactor: '入耳 TWS',
    bands: [2.4, 1.2, -0.6, -1.1, -0.3, 0.8, 1.2, 0.5, -0.8, 1.2],
  ),
  AutoEqHeadphoneProfile(
    id: 'earpods-usbc',
    brand: 'Apple',
    model: 'EarPods (USB-C)',
    formFactor: '有线入耳',
    bands: [5.2, 2.8, -1.4, -2.2, -0.8, 0.5, 1.4, 0.6, -1.0, 1.6],
  ),
  AutoEqHeadphoneProfile(
    id: 'sony-wh1000xm5',
    brand: 'Sony',
    model: 'WH-1000XM5',
    formFactor: '头戴封闭',
    bands: [-1.8, -3.4, -4.2, -2.6, -0.5, 1.4, 2.8, 2.2, 0.8, 1.6],
  ),
  AutoEqHeadphoneProfile(
    id: 'sony-wh1000xm4',
    brand: 'Sony',
    model: 'WH-1000XM4',
    formFactor: '头戴封闭',
    bands: [-2.2, -3.8, -4.5, -2.8, -0.4, 1.8, 3.1, 2.0, -0.6, 2.2],
  ),
  AutoEqHeadphoneProfile(
    id: 'sony-wf1000xm5',
    brand: 'Sony',
    model: 'WF-1000XM5',
    formFactor: '入耳 TWS',
    bands: [-0.8, -1.6, -1.8, -0.9, 0.2, 1.2, 1.8, 1.5, 0.4, 1.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'sony-ier-m9',
    brand: 'Sony',
    model: 'IER-M9',
    formFactor: '有线入耳',
    bands: [1.4, 0.6, -0.8, -1.0, 0.3, 1.2, 2.0, 1.6, 0.5, 1.4],
  ),
  AutoEqHeadphoneProfile(
    id: 'senn-hd600',
    brand: 'Sennheiser',
    model: 'HD 600',
    formFactor: '头戴开放',
    bands: [5.6, 3.2, 0.4, -1.2, -0.8, -0.4, -1.2, 0.6, 1.2, 1.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'senn-hd650',
    brand: 'Sennheiser',
    model: 'HD 650 / HD 6XX',
    formFactor: '头戴开放',
    bands: [5.2, 2.6, -0.6, -1.8, -1.0, -0.2, 0.6, 1.5, 1.8, 2.4],
  ),
  AutoEqHeadphoneProfile(
    id: 'senn-hd800s',
    brand: 'Sennheiser',
    model: 'HD 800 S',
    formFactor: '头戴开放',
    bands: [4.8, 2.6, 0.5, -0.8, 0.4, 1.2, 1.6, -1.4, -3.2, -0.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'senn-ie600',
    brand: 'Sennheiser',
    model: 'IE 600',
    formFactor: '有线入耳',
    bands: [-1.2, -0.8, 0.2, 0.6, 0.4, -0.6, -1.4, -2.2, -1.8, 0.4],
  ),
  AutoEqHeadphoneProfile(
    id: 'senn-momentum4',
    brand: 'Sennheiser',
    model: 'MOMENTUM 4 Wireless',
    formFactor: '头戴封闭',
    bands: [-3.2, -2.8, -1.4, -0.4, 0.6, 1.4, 1.8, 1.2, 0.4, 1.2],
  ),
  AutoEqHeadphoneProfile(
    id: 'hifiman-sundara',
    brand: 'HIFIMAN',
    model: 'Sundara',
    formFactor: '头戴开放',
    bands: [4.6, 2.8, 1.0, 0.2, 0.4, 1.5, 0.8, -0.6, -1.4, 0.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'hifiman-edition-xs',
    brand: 'HIFIMAN',
    model: 'Edition XS',
    formFactor: '头戴开放',
    bands: [3.8, 2.2, 0.8, 0.2, 0.6, 2.4, 1.2, -0.8, -1.8, 0.6],
  ),
  AutoEqHeadphoneProfile(
    id: 'hifiman-arya',
    brand: 'HIFIMAN',
    model: 'Arya Organic',
    formFactor: '头戴开放',
    bands: [3.4, 2.0, 0.6, 0.0, 0.5, 1.8, 0.6, -1.6, -2.4, -0.5],
  ),
  AutoEqHeadphoneProfile(
    id: 'beyer-dt770-80',
    brand: 'Beyerdynamic',
    model: 'DT 770 PRO (80Ω)',
    formFactor: '头戴封闭',
    bands: [-0.8, -1.4, 1.6, 0.8, -0.6, 0.8, 1.6, -1.8, -4.2, -1.6],
  ),
  AutoEqHeadphoneProfile(
    id: 'beyer-dt990-250',
    brand: 'Beyerdynamic',
    model: 'DT 990 PRO (250Ω)',
    formFactor: '头戴开放',
    bands: [3.8, 0.6, -2.2, -1.8, 0.4, 1.2, 0.8, -2.2, -5.2, -2.4],
  ),
  AutoEqHeadphoneProfile(
    id: 'beyer-dt900-prox',
    brand: 'Beyerdynamic',
    model: 'DT 900 PRO X',
    formFactor: '头戴开放',
    bands: [2.8, 1.4, -0.4, -0.8, 0.2, 0.8, 1.2, -1.2, -2.6, -0.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'moondrop-blessing3',
    brand: '水月雨',
    model: 'Blessing 3',
    formFactor: '有线入耳',
    bands: [2.4, 1.4, 0.4, 0.0, -0.4, -0.8, -1.2, -0.6, 0.4, 1.0],
  ),
  AutoEqHeadphoneProfile(
    id: 'moondrop-variations',
    brand: '水月雨',
    model: 'Variations 变奏曲',
    formFactor: '有线入耳',
    bands: [-1.2, -0.8, 0.8, 1.2, 0.4, -0.6, -0.8, -0.4, 0.6, 0.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'moondrop-chu2',
    brand: '水月雨',
    model: '竹 II (Chu II)',
    formFactor: '有线入耳',
    bands: [-0.8, -0.6, -0.4, 0.2, 0.4, -0.4, -0.8, -1.0, -0.6, 0.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'truthear-nova',
    brand: 'Truthear',
    model: 'NOVA',
    formFactor: '有线入耳',
    bands: [-0.6, -0.4, 0.2, 0.4, 0.0, -0.4, -0.6, -0.2, 0.4, 0.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'truthear-hexa',
    brand: 'Truthear',
    model: 'HEXA',
    formFactor: '有线入耳',
    bands: [2.6, 1.6, 0.4, -0.2, -0.4, 0.2, 0.6, 0.4, -0.6, 0.8],
  ),
  AutoEqHeadphoneProfile(
    id: 'bose-qc-ultra',
    brand: 'Bose',
    model: 'QuietComfort Ultra',
    formFactor: '头戴封闭',
    bands: [-2.4, -2.6, -1.4, -0.2, 0.6, 1.2, 1.6, 0.8, -0.6, 1.4],
  ),
  AutoEqHeadphoneProfile(
    id: 'ath-m50x',
    brand: '铁三角',
    model: 'ATH-M50x',
    formFactor: '头戴封闭',
    bands: [0.6, -1.8, -2.4, 1.2, 0.8, -0.6, 1.4, -1.2, -2.4, 0.6],
  ),
  AutoEqHeadphoneProfile(
    id: 'akg-k701',
    brand: 'AKG',
    model: 'K701 / K702',
    formFactor: '头戴开放',
    bands: [5.4, 3.4, 1.2, -0.4, -0.2, 0.6, -1.6, 0.4, -1.2, 1.4],
  ),
  AutoEqHeadphoneProfile(
    id: 'focal-clear',
    brand: 'Focal',
    model: 'Clear MG',
    formFactor: '头戴开放',
    bands: [3.6, 1.6, -0.6, -1.0, -0.2, 0.6, 1.4, 0.8, 0.4, 1.2],
  ),
];

/// Seamless inline Harman AutoEQ Headphone Tuner embedded directly inside
/// `音效与音质 -> 均衡器` whenever `melune-autoeq` is installed & enabled.
class EmbeddedAutoEqCard extends StatefulWidget {
  const EmbeddedAutoEqCard({super.key, this.compact = false});

  final bool compact;

  @override
  State<EmbeddedAutoEqCard> createState() => _EmbeddedAutoEqCardState();
}

class _EmbeddedAutoEqCardState extends State<EmbeddedAutoEqCard> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _expanded = false;
  String _selectedBrand = '全部';
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);
    final activeId = app.eqPresetId;
    final matchedActive = kCuratedAutoEqProfiles
        .where((p) => 'autoeq:${p.id}' == activeId || p.id == activeId)
        .firstOrNull;

    final brands = <String>[
      '全部',
      ...{for (final p in kCuratedAutoEqProfiles) p.brand},
    ];
    final q = _query.trim().toLowerCase();
    final filtered = kCuratedAutoEqProfiles.where((p) {
      if (_selectedBrand != '全部' && p.brand != _selectedBrand) return false;
      if (q.isEmpty) return true;
      return p.fullName.toLowerCase().contains(q) ||
          p.formFactor.toLowerCase().contains(q);
    }).toList();

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: EdgeInsets.all(widget.compact ? 11 : 14),
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(widget.compact ? 16 : 20),
        border: Border.all(
          color: matchedActive != null
              ? accent.withValues(alpha: 0.45)
              : ApplePalette.cardBorder(context),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = !_expanded),
            child: Row(
              children: [
                AppleSquircleBadge(
                  icon: CupertinoIcons.headphones,
                  color: accent,
                  size: 30,
                  iconSize: 16,
                  radius: 9,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '发烧友耳机调音库 · Harman AutoEQ',
                        style: TextStyle(
                          fontSize: widget.compact ? 13 : 14,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 1.5),
                      Text(
                        matchedActive != null
                            ? '当前已套用：${matchedActive.fullName}'
                            : '点击展开 ${kCuratedAutoEqProfiles.length} 款主流耳机哈曼补偿曲线',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: matchedActive != null
                              ? accent
                              : ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  _expanded
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.chevron_down,
                  size: 14,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ],
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: 12),
            // Search box
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: ApplePalette.subtleFill(context),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.search,
                    size: 13.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (_searchCtrl.text.isEmpty)
                          IgnorePointer(
                            child: Text(
                              '搜索耳机型号（如 AirPods Pro 2 / HD600 / XM5）',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: ApplePalette.tertiaryLabel(context),
                              ),
                            ),
                          ),
                        EditableText(
                          controller: _searchCtrl,
                          focusNode: _searchFocus,
                          style: TextStyle(
                            fontSize: 12,
                            color: ApplePalette.label(context),
                          ),
                          cursorColor: accent,
                          backgroundCursorColor: const Color(0x00000000),
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ],
                    ),
                  ),
                  if (_query.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _searchCtrl.clear();
                        setState(() => _query = '');
                      },
                      child: Icon(
                        CupertinoIcons.clear_circled_solid,
                        size: 14,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // Brand filter strip
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  for (final b in brands)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: AppleGlassPillButton(
                        label: b,
                        height: 27,
                        horizontalPadding: 10,
                        fontSize: 11.5,
                        accentFill: _selectedBrand == b,
                        onTap: () => setState(() => _selectedBrand = b),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.compact ? 156 : 196),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const BouncingScrollPhysics(),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const AppleHairline(indent: 8),
                itemBuilder: (_, i) {
                  final p = filtered[i];
                  final selected =
                      activeId == 'autoeq:${p.id}' || activeId == p.id;
                  return AppleSpringTap(
                    pressedScale: 0.985,
                    onTap: () {
                      app.applyCustomEqBands(
                        p.bands,
                        presetId: 'autoeq:${p.id}',
                      );
                      unawaited(
                        app.pluginHub.invokePanelAction(
                          'melune-autoeq',
                          'applyProfile',
                          {'id': p.id},
                        ),
                      );
                      app.showToast('已应用 Harman 补偿：${p.fullName}');
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.fullName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: selected
                                        ? accent
                                        : ApplePalette.label(context),
                                  ),
                                ),
                                Text(
                                  '${p.formFactor} · 10 段哈曼目标曲线',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: ApplePalette.tertiaryLabel(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            selected
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.plus_circle,
                            size: 17,
                            color: selected
                                ? accent
                                : ApplePalette.secondaryLabel(context),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
