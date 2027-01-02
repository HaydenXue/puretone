import 'dart:convert';
import 'dart:math' as math;

import 'package:melune_v3/ui/widgets/melune_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/song_action_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:qr/qr.dart';

/// Complete 120Hz Native Apple Music Liquid Glass Renderer for all 24 `melune-ext/v1`
/// declarative UI blocks (1:1 parity with MELUNE v2.9.1 `PluginPanelRenderer.vue`).
class PluginPanelRenderer extends StatelessWidget {
  const PluginPanelRenderer({
    super.key,
    required this.pluginId,
    required this.blocks,
    required this.onAction,
  });

  final String pluginId;
  final List<dynamic> blocks;
  final Future<void> Function(String actionId, [Map<String, dynamic>? payload]) onAction;

  @override
  Widget build(BuildContext context) {
    return _PluginPanelRendererBody(
      pluginId: pluginId,
      blocks: blocks,
      onAction: onAction,
    );
  }
}

class _PluginPanelRendererBody extends StatefulWidget {
  const _PluginPanelRendererBody({
    required this.pluginId,
    required this.blocks,
    required this.onAction,
  });

  final String pluginId;
  final List<dynamic> blocks;
  final Future<void> Function(String actionId, [Map<String, dynamic>? payload]) onAction;

  @override
  State<_PluginPanelRendererBody> createState() => _PluginPanelRendererBodyState();
}

class _PluginPanelRendererBodyState extends State<_PluginPanelRendererBody>
    with SingleTickerProviderStateMixin {
  final Map<String, TextEditingController> _inputCtrls = {};
  final Map<String, String> _lastServerInputs = {};
  final Map<String, bool> _obscureState = {};
  final Map<String, bool> _collapsibleOpen = {};
  String _busyActionKey = '';

  late final AnimationController _indeterminateCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void initState() {
    super.initState();
    _syncBlockState(widget.blocks);
  }

  @override
  void didUpdateWidget(covariant _PluginPanelRendererBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginId != widget.pluginId) {
      for (final c in _inputCtrls.values) {
        c.dispose();
      }
      _inputCtrls.clear();
      _lastServerInputs.clear();
      _obscureState.clear();
      _collapsibleOpen.clear();
    }
    _syncBlockState(widget.blocks);
  }

  @override
  void dispose() {
    _indeterminateCtrl.dispose();
    for (final c in _inputCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _syncBlockState(List<dynamic> rawBlocks) {
    for (var i = 0; i < rawBlocks.length; i++) {
      final raw = rawBlocks[i];
      if (raw is! Map) continue;
      final blk = Map<String, dynamic>.from(raw);
      final type = (blk['type'] ?? '').toString().trim();
      final id = (blk['id'] ?? '${type}_$i').toString();

      if (type == 'search-bar' || type == 'text-input') {
        final incoming = (blk['value'] ?? '').toString();
        if (!_inputCtrls.containsKey(id)) {
          _inputCtrls[id] = TextEditingController(text: incoming);
          _lastServerInputs[id] = incoming;
        } else if (_lastServerInputs[id] != incoming) {
          _inputCtrls[id]!.text = incoming;
          _lastServerInputs[id] = incoming;
        }
        if (type == 'text-input' && !_obscureState.containsKey(id)) {
          _obscureState[id] = blk['obscure'] == true || blk['password'] == true;
        }
      } else if (type == 'collapsible') {
        _collapsibleOpen.putIfAbsent(id, () => blk['defaultOpen'] == true);
        if (blk['blocks'] is List) {
          _syncBlockState(blk['blocks'] as List);
        }
      }
    }
  }

  Future<void> _dispatch(
    String actionId, {
    Map<String, dynamic>? payload,
    String key = '',
    bool allowWhileBusy = false,
  }) async {
    final cleanAction = actionId.trim();
    if (cleanAction.isEmpty) return;
    if (_busyActionKey.isNotEmpty && !allowWhileBusy) return;
    MeluneNativeSystem.instance.haptic('light');
    if (_busyActionKey.isNotEmpty && allowWhileBusy) {
      await widget.onAction(cleanAction, payload);
      return;
    }
    setState(() => _busyActionKey = key.isNotEmpty ? key : cleanAction);
    try {
      await widget.onAction(cleanAction, payload);
    } finally {
      if (mounted) {
        setState(() => _busyActionKey = '');
      }
    }
  }

  String _pickAction(Map<String, dynamic> m) =>
      (m['action'] ?? m['actionId'] ?? '').toString().trim();

  Map<String, dynamic>? _pickPayload(Map<String, dynamic> m) {
    final raw = m['payload'];
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  IconData? _resolveNamedIcon(String? raw) {
    final name = (raw ?? '').trim().toLowerCase();
    if (name.isEmpty) return null;
    switch (name) {
      case 'play':
      case 'player-play':
        return CupertinoIcons.play_fill;
      case 'pause':
        return CupertinoIcons.pause_fill;
      case 'refresh':
      case 'sync':
      case 'reload':
        return CupertinoIcons.refresh;
      case 'search':
        return CupertinoIcons.search;
      case 'wand':
      case 'sparkles':
      case 'magic':
        return CupertinoIcons.sparkles;
      case 'check':
      case 'done':
        return CupertinoIcons.checkmark;
      case 'edit':
      case 'pencil':
        return CupertinoIcons.pencil;
      case 'copy':
        return CupertinoIcons.doc_on_doc;
      case 'trash':
      case 'delete':
        return CupertinoIcons.trash;
      case 'download':
        return CupertinoIcons.arrow_down_to_line;
      case 'upload':
        return CupertinoIcons.arrow_up_doc;
      case 'plus':
      case 'add':
        return CupertinoIcons.plus;
      case 'settings':
      case 'gear':
        return CupertinoIcons.gear_alt_fill;
      case 'music':
      case 'note':
        return CupertinoIcons.music_note;
      case 'heart':
      case 'favorite':
        return CupertinoIcons.heart_fill;
      case 'star':
        return CupertinoIcons.star_fill;
      case 'globe':
      case 'world':
      case 'link':
        return CupertinoIcons.globe;
      case 'folder':
        return CupertinoIcons.folder_fill;
      case 'qrcode':
      case 'qr':
        return CupertinoIcons.qrcode;
      case 'shield':
        return CupertinoIcons.shield_lefthalf_fill;
      case 'info':
        return CupertinoIcons.info_circle;
      case 'warning':
      case 'alert':
        return CupertinoIcons.exclamationmark_triangle_fill;
      case 'chevron-right':
        return CupertinoIcons.chevron_right;
      default:
        return CupertinoIcons.circle_grid_hex;
    }
  }

  LinearGradient _bannerGradient(BuildContext context, String tone) {
    final dark = ApplePalette.isDark(context);
    switch (tone.toLowerCase()) {
      case 'indigo':
        return dark
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF28265E), Color(0xFF1B1C3A), Color(0xFF161822)],
              )
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFE8EAFF), Color(0xFFF3F4FF), Color(0xFFFFFFFF)],
              );
      case 'emerald':
      case 'green':
        return dark
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF12382B), Color(0xFF142925), Color(0xFF141920)],
              )
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFE5F9F0), Color(0xFFF2FCF7), Color(0xFFFFFFFF)],
              );
      case 'rose':
      case 'red':
        return dark
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF4B1829), Color(0xFF2E1722), Color(0xFF181822)],
              )
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFFE9EE), Color(0xFFFFF4F6), Color(0xFFFFFFFF)],
              );
      case 'teal':
      case 'cyan':
        return dark
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF113542), Color(0xFF142736), Color(0xFF141822)],
              )
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFE4F7FA), Color(0xFFF2FBFC), Color(0xFFFFFFFF)],
              );
      default:
        return ApplePalette.heroBlueGradient(context);
    }
  }

  ({Color bg, Color fg}) _toneColors(BuildContext context, String tone) {
    final dark = ApplePalette.isDark(context);
    switch (tone.toLowerCase()) {
      case 'success':
      case 'green':
      case 'emerald':
        return (
          bg: const Color(0xFF34C759).withValues(alpha: dark ? 0.22 : 0.13),
          fg: dark ? const Color(0xFF4ADE80) : const Color(0xFF15803D),
        );
      case 'warning':
      case 'amber':
      case 'orange':
        return (
          bg: const Color(0xFFFF9F0A).withValues(alpha: dark ? 0.22 : 0.14),
          fg: dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309),
        );
      case 'error':
      case 'danger':
      case 'red':
      case 'rose':
        return (
          bg: const Color(0xFFFF3B30).withValues(alpha: dark ? 0.22 : 0.12),
          fg: dark ? const Color(0xFFFF6961) : const Color(0xFFD93025),
        );
      case 'accent':
      case 'blue':
      case 'indigo':
        final acc = ApplePalette.accent(context);
        return (
          bg: acc.withValues(alpha: dark ? 0.22 : 0.13),
          fg: acc,
        );
      default:
        return (
          bg: ApplePalette.subtleFill(context),
          fg: ApplePalette.secondaryLabel(context),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return _buildBlockList(context, widget.blocks, nested: false);
  }

  Widget _buildBlockList(BuildContext context, List<dynamic> list, {required bool nested}) {
    if (list.isEmpty) return const SizedBox.shrink();
    final children = <Widget>[];
    for (var i = 0; i < list.length; i++) {
      final raw = list[i];
      if (raw is! Map) continue;
      final blk = Map<String, dynamic>.from(raw);
      final w = _buildSingleBlock(context, blk, i, nested: nested);
      if (w is SizedBox && w.width == 0 && w.height == 0) continue;
      if (children.isNotEmpty) {
        children.add(SizedBox(height: nested ? 10 : 12));
      }
      children.add(w);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _buildSingleBlock(
    BuildContext context,
    Map<String, dynamic> blk,
    int index, {
    required bool nested,
  }) {
    final type = (blk['type'] ?? '').toString().trim().toLowerCase();
    switch (type) {
      case 'hero-banner':
        return _buildHeroBanner(context, blk);
      case 'compact-header':
        return _buildCompactHeader(context, blk);
      case 'hero-stat':
        return _buildHeroStat(context, blk);
      case 'notice':
        return _buildNotice(context, blk);
      case 'button-row':
        return _buildButtonRow(context, blk, index);
      case 'action-list':
        return _buildActionList(context, blk, nested: nested);
      case 'track-list':
        return _buildTrackList(context, blk, nested: nested);
      case 'media-grid':
        return _buildMediaGrid(context, blk);
      case 'tile-grid':
        return _buildTileGrid(context, blk, index);
      case 'segmented':
        return _buildSegmented(context, blk, index);
      case 'filter-chips':
        return _buildFilterChips(context, blk, index);
      case 'toggle':
        return _buildToggle(context, blk, index);
      case 'stepper':
        return _buildStepper(context, blk, index);
      case 'search-bar':
        return _buildSearchBar(context, blk, index);
      case 'text-input':
        return _buildTextInput(context, blk, index);
      case 'file-picker':
        return _buildFilePicker(context, blk, index);
      case 'kv-grid':
        return _buildKvGrid(context, blk);
      case 'collapsible':
        return _buildCollapsible(context, blk, index);
      case 'progress':
        return _buildProgress(context, blk);
      case 'steps':
        return _buildSteps(context, blk);
      case 'calendar':
        return _buildCalendar(context, blk);
      case 'qr-card':
        return _buildQrCard(context, blk, index);
      case 'copy-code':
        return _buildCopyCode(context, blk);
      case 'badge-list':
        return _buildBadgeList(context, blk, index);
      default:
        return _buildUnknownFallback(context, blk);
    }
  }

  // ==================== 1. HERO-BANNER ====================
  Widget _buildHeroBanner(BuildContext context, Map<String, dynamic> blk) {
    final title = (blk['title'] ?? '').toString();
    final subtitle = (blk['subtitle'] ?? blk['description'] ?? '').toString();
    final description = blk['subtitle'] != null ? (blk['description'] ?? '').toString() : '';
    final badge = (blk['badge'] ?? '').toString();
    final avatarUrl = (blk['avatarUrl'] ?? blk['coverUrl'] ?? '').toString();
    final isCover = blk['avatarUrl'] == null && blk['coverUrl'] != null;
    final compact = blk['compact'] == true;
    final tone = (blk['tone'] ?? 'accent').toString();
    final stats = _asMapList(blk['stats']);

    final primary = blk['primaryAction'] is Map
        ? Map<String, dynamic>.from(blk['primaryAction'] as Map)
        : null;
    final secondary = blk['secondaryAction'] is Map
        ? Map<String, dynamic>.from(blk['secondaryAction'] as Map)
        : null;
    final extraActions = _asMapList(blk['actions']);

    if (compact) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          gradient: _bannerGradient(context, tone),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: ApplePalette.cardBorder(context)),
        ),
        child: Row(
          children: [
            if (avatarUrl.isNotEmpty) ...[
              MeluneArtwork(
                url: avatarUrl,
                size: 38,
                radius: isCover ? 10 : 19,
                circular: !isCover,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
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
                      if (badge.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        _buildSmallPill(context, badge, tone: 'accent'),
                      ],
                    ],
                  ),
                  if (subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (secondary != null) ...[
              const SizedBox(width: 6),
              _buildActionPill(context, secondary, key: 'hero-sec', height: 32, fontSize: 11.5),
            ],
            if (primary != null) ...[
              const SizedBox(width: 6),
              _buildActionPill(
                context,
                primary,
                key: 'hero-pri',
                accentFill: true,
                height: 32,
                fontSize: 11.5,
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: _bannerGradient(context, tone),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: ApplePalette.cardBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (avatarUrl.isNotEmpty) ...[
                MeluneArtwork(
                  url: avatarUrl,
                  size: isCover ? 56 : 46,
                  radius: isCover ? 13 : 23,
                  circular: !isCover,
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.25,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    if (description.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          description,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (badge.isNotEmpty) ...[
                const SizedBox(width: 8),
                _buildSmallPill(context, badge, tone: 'accent'),
              ],
            ],
          ),
          if (stats.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                for (var i = 0; i < stats.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                      decoration: BoxDecoration(
                        color: ApplePalette.isDark(context)
                            ? const Color(0x16FFFFFF)
                            : const Color(0xB8FFFFFF),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: ApplePalette.cardBorder(context)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (stats[i]['label'] ?? '').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            (stats[i]['value'] ?? '').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (primary != null || secondary != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                if (primary != null)
                  Expanded(
                    child: _buildActionPill(
                      context,
                      primary,
                      key: 'hero-primary',
                      accentFill: true,
                      height: 40,
                      fontSize: 13.5,
                    ),
                  ),
                if (primary != null && secondary != null) const SizedBox(width: 8),
                if (secondary != null)
                  _buildActionPill(
                    context,
                    secondary,
                    key: 'hero-secondary',
                    height: 40,
                    fontSize: 13.5,
                  ),
              ],
            ),
          ] else if (extraActions.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < extraActions.length; i++)
                  _buildActionPill(
                    context,
                    extraActions[i],
                    key: 'hero-act-$i',
                    accentFill: i == 0 || extraActions[i]['variant'] == 'primary',
                    height: 36,
                    fontSize: 12.5,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ==================== 2. COMPACT-HEADER ====================
  Widget _buildCompactHeader(BuildContext context, Map<String, dynamic> blk) {
    final title = (blk['title'] ?? '').toString();
    final subtitle = (blk['subtitle'] ?? '').toString();
    final badge = (blk['badge'] ?? '').toString();
    final coverUrl = (blk['coverUrl'] ?? '').toString();
    final tone = (blk['tone'] ?? 'accent').toString();
    final backAction = blk['backAction'] is Map
        ? Map<String, dynamic>.from(blk['backAction'] as Map)
        : null;
    final primary = blk['primaryAction'] is Map
        ? Map<String, dynamic>.from(blk['primaryAction'] as Map)
        : (blk['action'] is Map ? Map<String, dynamic>.from(blk['action'] as Map) : null);
    final secondary = blk['secondaryAction'] is Map
        ? Map<String, dynamic>.from(blk['secondaryAction'] as Map)
        : null;
    final actions = _asMapList(blk['actions']);

    if (coverUrl.isNotEmpty || backAction != null) {
      return Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          gradient: _bannerGradient(context, tone),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: ApplePalette.cardBorder(context)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (backAction != null) ...[
              Row(
                children: [
                  AppleGlassPillButton(
                    icon: CupertinoIcons.chevron_back,
                    label: (backAction['label'] ?? '返回').toString(),
                    height: 30,
                    horizontalPadding: 11,
                    fontSize: 12,
                    onTap: () => _dispatch(
                      _pickAction(backAction),
                      payload: _pickPayload(backAction),
                      key: 'compact-back',
                      allowWhileBusy: true,
                    ),
                  ),
                  const Spacer(),
                  if (badge.isNotEmpty) _buildSmallPill(context, badge, tone: 'accent'),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                MeluneArtwork(url: coverUrl, size: 70, radius: 15),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (primary != null || secondary != null) ...[
              const SizedBox(height: 13),
              Row(
                children: [
                  if (primary != null)
                    Expanded(
                      child: _buildActionPill(
                        context,
                        primary,
                        key: 'compact-pri',
                        accentFill: true,
                        defaultIcon: CupertinoIcons.play_fill,
                        height: 38,
                        fontSize: 13,
                      ),
                    ),
                  if (primary != null && secondary != null) const SizedBox(width: 8),
                  if (secondary != null)
                    _buildActionPill(
                      context,
                      secondary,
                      key: 'compact-sec',
                      height: 38,
                      fontSize: 13,
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    if (badge.isNotEmpty) ...[
                      const SizedBox(width: 7),
                      _buildSmallPill(context, badge, tone: 'accent'),
                    ],
                  ],
                ),
                if (subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (secondary != null) ...[
            const SizedBox(width: 6),
            _buildActionPill(context, secondary, key: 'ch-sec', height: 33, fontSize: 12),
          ],
          if (primary != null) ...[
            const SizedBox(width: 6),
            _buildActionPill(
              context,
              primary,
              key: 'ch-pri',
              accentFill: true,
              height: 33,
              fontSize: 12,
            ),
          ],
          if (primary == null && secondary == null && actions.isNotEmpty)
            for (var i = 0; i < actions.length; i++) ...[
              const SizedBox(width: 6),
              _buildActionPill(
                context,
                actions[i],
                key: 'ch-act-$i',
                accentFill: i == actions.length - 1,
                height: 33,
                fontSize: 12,
              ),
            ],
        ],
      ),
    );
  }

  // ==================== 3. HERO-STAT ====================
  Widget _buildHeroStat(BuildContext context, Map<String, dynamic> blk) {
    final label = (blk['label'] ?? '').toString();
    final value = (blk['value'] ?? '').toString();
    final unit = (blk['unit'] ?? '').toString();
    final sub = (blk['sub'] ?? blk['trend'] ?? blk['hint'] ?? '').toString();
    final badge = (blk['badge'] ?? '').toString();
    final items = _asMapList(blk['items']);

    return _panelCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label.isNotEmpty || value.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (label.isNotEmpty)
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      const SizedBox(height: 4),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: Text(
                              value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.6,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                          if (unit.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            Text(
                              unit,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (sub.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          sub,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (badge.isNotEmpty) _buildSmallPill(context, badge, tone: 'accent'),
              ],
            ),
          if (items.isNotEmpty) ...[
            if (label.isNotEmpty || value.isNotEmpty) const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: items.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: items.length == 1 ? 1 : (items.length == 3 ? 3 : 2),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: items.length == 3 ? 1.55 : 2.2,
              ),
              itemBuilder: (ctx, i) {
                final it = items[i];
                final u = (it['unit'] ?? '').toString();
                final tr = (it['trend'] ?? it['hint'] ?? '').toString();
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        (it['label'] ?? '').toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        u.isNotEmpty ? '${it['value'] ?? ''} $u' : (it['value'] ?? '').toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      if (tr.isNotEmpty)
                        Text(
                          tr,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: ApplePalette.accent(context),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  // ==================== 4. NOTICE ====================
  Widget _buildNotice(BuildContext context, Map<String, dynamic> blk) {
    final tone = (blk['tone'] ?? 'info').toString();
    final title = (blk['title'] ?? '').toString();
    final text = (blk['text'] ?? blk['message'] ?? '').toString();
    final action = blk['action'] is Map
        ? Map<String, dynamic>.from(blk['action'] as Map)
        : null;
    final palette = _toneColors(context, tone);
    final icon = switch (tone.toLowerCase()) {
      'success' => CupertinoIcons.checkmark_circle_fill,
      'warning' => CupertinoIcons.exclamationmark_triangle_fill,
      'error' => CupertinoIcons.xmark_circle_fill,
      _ => CupertinoIcons.info_circle_fill,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(icon, size: 16, color: palette.fg),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                  ),
                if (text.isNotEmpty)
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: tone == 'info' ? ApplePalette.secondaryLabel(context) : palette.fg,
                    ),
                  ),
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: 8),
            _buildActionPill(context, action, key: 'notice-act', height: 30, fontSize: 11.5),
          ],
        ],
      ),
    );
  }

  // ==================== 5. BUTTON-ROW ====================
  Widget _buildButtonRow(BuildContext context, Map<String, dynamic> blk, int index) {
    final buttons = _asMapList(blk['buttons']);
    if (buttons.isEmpty) return const SizedBox.shrink();

    Widget buildBtn(Map<String, dynamic> btn, int bi) {
      final variant = (btn['variant'] ?? 'secondary').toString().toLowerCase();
      final id = (btn['id'] ?? 'btn_${index}_$bi').toString();
      final label = (btn['label'] ?? '执行').toString();
      final actionId = _pickAction(btn);
      final payload = _pickPayload(btn);
      final disabled = btn['disabled'] == true;
      final allowWhileBusy = btn['allowWhileBusy'] == true;
      final busy = btn['loading'] == true || _busyActionKey == id;
      final icon = _resolveNamedIcon(btn['icon']?.toString());

      final isPrimary = variant == 'primary';
      final isDanger = variant == 'danger';
      final accent = ApplePalette.accent(context);
      final bg = isPrimary
          ? accent
          : isDanger
              ? const Color(0x1FFF3B30)
              : ApplePalette.subtleFill(context);
      final fg = isPrimary
          ? ApplePalette.accentForeground(accent)
          : isDanger
              ? const Color(0xFFFF453A)
              : ApplePalette.label(context);

      return Opacity(
        opacity: (disabled || (_busyActionKey.isNotEmpty && !allowWhileBusy && !busy)) ? 0.5 : 1.0,
        child: AppleSpringTap(
          onTap: disabled
              ? null
              : () => _dispatch(
                    actionId,
                    payload: payload,
                    key: id,
                    allowWhileBusy: allowWhileBusy,
                  ),
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy) ...[
                  Icon(CupertinoIcons.arrow_2_circlepath, size: 15, color: fg),
                  const SizedBox(width: 6),
                ] else if (icon != null) ...[
                  Icon(icon, size: 15, color: fg),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (buttons.length <= 3) {
      return Row(
        children: [
          for (var i = 0; i < buttons.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: buildBtn(buttons[i], i)),
          ],
        ],
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < buttons.length; i++)
          IntrinsicWidth(child: buildBtn(buttons[i], i)),
      ],
    );
  }

  // ==================== 6. ACTION-LIST ====================
  Widget _buildActionList(BuildContext context, Map<String, dynamic> blk, {required bool nested}) {
    final title = (blk['title'] ?? '').toString();
    final items = _asMapList(blk['items']);
    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        Container(
          decoration: BoxDecoration(
            color: nested ? ApplePalette.subtleFill(context) : ApplePalette.groupedCard(context),
            borderRadius: BorderRadius.circular(nested ? 16 : 20),
            border: Border.all(color: ApplePalette.cardBorder(context)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                _buildActionListItem(context, items[i], i),
                if (i < items.length - 1) const AppleHairline(indent: 14),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActionListItem(BuildContext context, Map<String, dynamic> item, int i) {
    final id = (item['id'] ?? 'act_$i').toString();
    final title = (item['title'] ?? '').toString();
    final subtitle = (item['subtitle'] ?? item['sub'] ?? '').toString();
    final trailing = (item['value'] ?? item['trailing'] ?? '').toString();
    final badge = (item['badge'] ?? '').toString();
    final badgeTone = (item['badgeTone'] ?? '').toString();
    final icon = _resolveNamedIcon(item['icon']?.toString());
    final actionId = _pickAction(item);
    final payload = _pickPayload(item);
    final actionLabel = (item['actionLabel'] ?? '').toString();
    final isDanger = item['danger'] == true || item['variant'] == 'danger';
    final isSecondary = item['variant'] == 'secondary';
    final disabled = item['disabled'] == true;

    String? secActionId;
    Map<String, dynamic>? secPayload;
    String secLabel = '';
    final rawSec = item['secondaryAction'];
    if (rawSec is String && rawSec.trim().isNotEmpty) {
      secActionId = rawSec.trim();
      secLabel = (item['secondaryLabel'] ?? '操作').toString();
      if (item['secondaryPayload'] is Map) {
        secPayload = Map<String, dynamic>.from(item['secondaryPayload'] as Map);
      }
    } else if (rawSec is Map) {
      final sm = Map<String, dynamic>.from(rawSec);
      secActionId = _pickAction(sm);
      secPayload = _pickPayload(sm);
      secLabel = (sm['label'] ?? '操作').toString();
    }

    final hasInlineBtn = actionId.isNotEmpty && (actionLabel.isNotEmpty || isDanger || secActionId != null);

    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 18,
              color: isDanger ? const Color(0xFFFF453A) : ApplePalette.accent(context),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: isDanger ? const Color(0xFFFF453A) : ApplePalette.label(context),
                        ),
                      ),
                    ),
                    if (badge.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      _buildSmallPill(context, badge, tone: badgeTone),
                    ],
                  ],
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2.5),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(
              trailing,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ],
          if (secActionId != null && secActionId.isNotEmpty) ...[
            const SizedBox(width: 8),
            AppleGlassPillButton(
              label: secLabel,
              height: 30,
              horizontalPadding: 11,
              fontSize: 11.5,
              onTap: disabled
                  ? () {}
                  : () => _dispatch(secActionId!, payload: secPayload, key: 'act-sec:$id'),
            ),
          ],
          if (hasInlineBtn) ...[
            const SizedBox(width: 6),
            AppleSpringTap(
              onTap: disabled
                  ? null
                  : () => _dispatch(actionId, payload: payload, key: 'act:$id'),
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: isDanger
                      ? const Color(0x1FFF3B30)
                      : isSecondary
                          ? ApplePalette.subtleFill(context)
                          : ApplePalette.accent(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Text(
                  actionLabel.isNotEmpty ? actionLabel : (isDanger ? '删除' : '执行'),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: isDanger
                        ? const Color(0xFFFF453A)
                        : isSecondary
                            ? ApplePalette.label(context)
                            : ApplePalette.accentForeground(ApplePalette.accent(context)),
                  ),
                ),
              ),
            ),
          ] else if (actionId.isNotEmpty) ...[
            const SizedBox(width: 6),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ],
        ],
      ),
    );

    if (!hasInlineBtn && actionId.isNotEmpty && !disabled) {
      return AppleSpringTap(
        pressedScale: 0.985,
        onTap: () => _dispatch(actionId, payload: payload, key: 'act:$id'),
        child: rowContent,
      );
    }
    return rowContent;
  }

  // ==================== 7. TRACK-LIST ====================
  Widget _buildTrackList(BuildContext context, Map<String, dynamic> blk, {required bool nested}) {
    final title = (blk['title'] ?? '').toString();
    final emptyText = (blk['emptyText'] ?? '暂无曲目').toString();
    final rawItems = blk['items'] ?? blk['tracks'];
    final items = _asMapList(rawItems);
    final app = MeluneAppScope.maybeOf(context);
    final accent = ApplePalette.accent(context);

    final convertedSongs = <Song>[
      for (final item in items)
        KugouApi.fromPluginTrack(item, defaultPluginId: widget.pluginId),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        if (items.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            decoration: BoxDecoration(
              color: ApplePalette.subtleFill(context),
              borderRadius: BorderRadius.circular(16),
            ),
            alignment: Alignment.center,
            child: Text(
              emptyText,
              style: TextStyle(
                fontSize: 12.5,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: nested ? ApplePalette.subtleFill(context) : ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(nested ? 16 : 20),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  _buildTrackListRow(
                    context,
                    items[i],
                    convertedSongs,
                    i,
                    app,
                    accent,
                  ),
                  if (i < items.length - 1) const AppleHairline(indent: 68),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTrackListRow(
    BuildContext context,
    Map<String, dynamic> item,
    List<Song> convertedSongs,
    int idx,
    MeluneAppState? app,
    Color accent,
  ) {
    final song = convertedSongs[idx];
    final id = (item['id'] ?? 'tr_$idx').toString();
    final actionId = _pickAction(item);
    final payload = _pickPayload(item);
    final active = item['active'] == true ||
        (app?.currentSong != null &&
            (app!.currentSong!.id == song.id ||
                (song.hash.isNotEmpty &&
                    app.currentSong!.hash.toLowerCase() == song.hash.toLowerCase())));
    final hasChecked = item['checked'] is bool;
    final checked = item['checked'] == true;
    final rank = (item['rank'] as num?)?.toInt();
    final badge = (item['badge'] ?? '').toString();
    final badgeTone = (item['badgeTone'] ?? '').toString();
    final durationText = (item['durationText'] ?? '').toString();
    final secRaw = item['secondaryAction'];
    final secAction = secRaw is Map ? Map<String, dynamic>.from(secRaw) : null;

    return Container(
      color: active ? accent.withValues(alpha: ApplePalette.isDark(context) ? 0.14 : 0.08) : null,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: [
          Expanded(
            child: AppleSpringTap(
              pressedScale: 0.985,
              onTap: () {
                if (actionId.isNotEmpty) {
                  _dispatch(actionId, payload: payload ?? item, key: 'track:$id');
                } else if (app != null) {
                  MeluneNativeSystem.instance.haptic('light');
                  app.playQueue(convertedSongs, idx);
                }
              },
              child: Row(
                children: [
                  if (hasChecked) ...[
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: checked ? accent : null,
                        border: checked
                            ? null
                            : Border.all(
                                color: ApplePalette.tertiaryLabel(context),
                                width: 1.5,
                              ),
                      ),
                      alignment: Alignment.center,
                      child: checked
                          ? Icon(
                              CupertinoIcons.checkmark,
                              size: 12,
                              color: ApplePalette.accentForeground(accent),
                            )
                          : null,
                    ),
                    const SizedBox(width: 9),
                  ],
                  if (rank != null && rank > 0) ...[
                    SizedBox(
                      width: 22,
                      child: Text(
                        '$rank',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: rank <= 3 ? accent : ApplePalette.tertiaryLabel(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Stack(
                    children: [
                      MeluneSongArtwork(song: song, size: 44, radius: 10),
                      if (active)
                        Positioned.fill(
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0x70000000),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: const Icon(
                              CupertinoIcons.play_fill,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: active ? accent : ApplePalette.label(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          song.album.isNotEmpty
                              ? '${song.artist} · ${song.album}'
                              : song.artist,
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
            ),
          ),
          if (badge.isNotEmpty) ...[
            const SizedBox(width: 6),
            _buildSmallPill(context, badge, tone: badgeTone),
          ],
          if (durationText.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(
              durationText,
              style: TextStyle(
                fontSize: 11,
                color: ApplePalette.tertiaryLabel(context),
              ),
            ),
          ],
          if (secAction != null) ...[
            const SizedBox(width: 6),
            AppleGlassPillButton(
              icon: _resolveNamedIcon(secAction['icon']?.toString()),
              label: (secAction['label'] ?? '操作').toString(),
              height: 28,
              horizontalPadding: 10,
              fontSize: 11,
              onTap: () => _dispatch(
                _pickAction(secAction),
                payload: _pickPayload(secAction),
                key: 'track-sub:$id',
              ),
            ),
          ] else if (app != null) ...[
            const SizedBox(width: 4),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => showSongActionSheet(context, song),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 2, 6),
                child: Icon(
                  CupertinoIcons.ellipsis,
                  size: 16,
                  color: ApplePalette.tertiaryLabel(context),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==================== 8. MEDIA-GRID ====================
  Widget _buildMediaGrid(BuildContext context, Map<String, dynamic> blk) {
    final title = (blk['title'] ?? '').toString();
    final emptyText = (blk['emptyText'] ?? '暂无项目').toString();
    final cols = ((blk['columns'] as num?)?.toInt() ?? 2).clamp(2, 3);
    final circle = blk['circle'] == true;
    final items = _asMapList(blk['items']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        if (items.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            decoration: BoxDecoration(
              color: ApplePalette.subtleFill(context),
              borderRadius: BorderRadius.circular(16),
            ),
            alignment: Alignment.center,
            child: Text(
              emptyText,
              style: TextStyle(
                fontSize: 12.5,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: items.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 14,
              crossAxisSpacing: 12,
              childAspectRatio: circle ? 0.78 : 0.74,
            ),
            itemBuilder: (ctx, i) {
              final it = items[i];
              final id = (it['id'] ?? 'm_$i').toString();
              final itemTitle = (it['title'] ?? '').toString();
              final itemSub = (it['subtitle'] ?? '').toString();
              final badge = (it['badge'] ?? '').toString();
              final img = (it['coverUrl'] ?? it['image'] ?? '').toString();
              final act = _pickAction(it);
              final payload = _pickPayload(it);

              return AppleSpringTap(
                pressedScale: 0.96,
                onTap: act.isEmpty
                    ? null
                    : () => _dispatch(act, payload: payload, key: 'media:$id'),
                child: Column(
                  crossAxisAlignment: circle ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 1,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(circle ? 999 : 14),
                            child: img.startsWith('http')
                                ? MeluneNetworkImage(
                                    imageUrl: img,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, _, _) => _mediaPlaceholder(itemTitle),
                                  )
                                : _mediaPlaceholder(itemTitle),
                          ),
                          if (!circle && badge.isNotEmpty)
                            Positioned(
                              right: 6,
                              bottom: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xB80C0E16),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  badge,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      itemTitle,
                      maxLines: itemSub.isNotEmpty ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: circle ? TextAlign.center : TextAlign.left,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    if (itemSub.isNotEmpty)
                      Text(
                        itemSub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: circle ? TextAlign.center : TextAlign.left,
                        style: TextStyle(
                          fontSize: 11,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _mediaPlaceholder(String title) {
    final letter = title.trim().isNotEmpty ? title.trim().substring(0, 1).toUpperCase() : 'M';
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3456BE), Color(0xFF6366F1)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );
  }

  // ==================== 9. TILE-GRID ====================
  Widget _buildTileGrid(BuildContext context, Map<String, dynamic> blk, int index) {
    final title = (blk['title'] ?? '').toString();
    final cols = ((blk['columns'] as num?)?.toInt() ?? 3).clamp(2, 3);
    final items = _asMapList(blk['items']);
    if (items.isEmpty) return const SizedBox.shrink();
    final accent = ApplePalette.accent(context);

    final hasRichContent = items.any(
      (e) =>
          (e['value'] ?? '').toString().isNotEmpty ||
          (e['subtitle'] ?? '').toString().isNotEmpty,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: hasRichContent ? (cols == 2 ? 1.8 : 1.15) : (cols == 2 ? 3.2 : 2.15),
          ),
          itemBuilder: (ctx, i) {
            final it = items[i];
            final id = (it['id'] ?? 'tile_${index}_$i').toString();
            final label = (it['label'] ?? '').toString();
            final value = (it['value'] ?? '').toString();
            final sub = (it['subtitle'] ?? '').toString();
            final active = it['active'] == true;
            final disabled = it['disabled'] == true;
            final icon = _resolveNamedIcon(it['icon']?.toString());
            final tone = (it['tone'] ?? it['color'] ?? '').toString();
            final act = _pickAction(it);
            final payload = _pickPayload(it);

            final palette = tone.isNotEmpty ? _toneColors(context, tone) : null;
            final bg = active
                ? accent.withValues(alpha: ApplePalette.isDark(context) ? 0.20 : 0.13)
                : (palette?.bg ?? ApplePalette.subtleFill(context));
            final fg = active
                ? accent
                : (palette?.fg ?? ApplePalette.label(context));

            return Opacity(
              opacity: disabled ? 0.45 : 1.0,
              child: AppleSpringTap(
                onTap: (disabled || act.isEmpty)
                    ? null
                    : () => _dispatch(act, payload: payload, key: 'tile:$id', allowWhileBusy: true),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: active ? accent.withValues(alpha: 0.48) : ApplePalette.cardBorder(context),
                    ),
                  ),
                  child: hasRichContent
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (icon != null) ...[
                                  Icon(icon, size: 14, color: fg),
                                  const SizedBox(width: 5),
                                ],
                                Expanded(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (value.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                value,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: fg,
                                ),
                              ),
                            ],
                            if (sub.isNotEmpty)
                              Text(
                                sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                          ],
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (it['loading'] == true) ...[
                              Icon(CupertinoIcons.arrow_2_circlepath, size: 13, color: fg),
                              const SizedBox(width: 5),
                            ] else if (icon != null) ...[
                              Icon(icon, size: 14, color: fg),
                              const SizedBox(width: 5),
                            ],
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: fg,
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  // ==================== 10. SEGMENTED ====================
  Widget _buildSegmented(BuildContext context, Map<String, dynamic> blk, int index) {
    final id = (blk['id'] ?? 'seg_$index').toString();
    final label = (blk['label'] ?? '').toString();
    final value = (blk['value'] ?? '').toString();
    final actionId = _pickAction(blk);
    final options = _asMapList(blk['options']);
    if (options.isEmpty) return const SizedBox.shrink();

    final segments = <(String, String)>[];
    for (final opt in options) {
      final v = (opt['id'] ?? opt['value'] ?? '').toString();
      final l = (opt['label'] ?? v).toString();
      final badge = (opt['badge'] ?? '').toString();
      segments.add((v, badge.isNotEmpty ? '$l $badge' : l));
    }
    final activeVal = segments.any((s) => s.$1 == value) ? value : segments.first.$1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label.isNotEmpty) _blockHeading(context, label),
        if (segments.length <= 4)
          AppleGlassSegmentBar<String>(
            value: activeVal,
            segments: segments,
            onChanged: (next) {
              if (next == value) return;
              _dispatch(
                actionId,
                payload: {'id': id, 'value': next},
                key: 'seg:$id:$next',
              );
            },
          )
        else
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: segments.length,
              separatorBuilder: (_, _) => const SizedBox(width: 7),
              itemBuilder: (_, i) {
                final (v, l) = segments[i];
                final isAct = v == activeVal;
                return AppleGlassPillButton(
                  label: l,
                  height: 34,
                  horizontalPadding: 13,
                  fontSize: 12.5,
                  accentFill: isAct,
                  onTap: () {
                    if (v != value) {
                      _dispatch(actionId, payload: {'id': id, 'value': v}, key: 'seg:$id:$v');
                    }
                  },
                );
              },
            ),
          ),
      ],
    );
  }

  // ==================== 11. FILTER-CHIPS ====================
  Widget _buildFilterChips(BuildContext context, Map<String, dynamic> blk, int index) {
    final title = (blk['title'] ?? blk['label'] ?? '').toString();
    final blockAction = _pickAction(blk);
    final multi = blk['multi'] == true;
    final currentVal = blk['value']?.toString() ?? '';
    final currentValues = blk['values'] is List
        ? (blk['values'] as List).map((e) => e.toString()).toSet()
        : <String>{if (currentVal.isNotEmpty) currentVal};
    final items = _asMapList(blk['items'] ?? blk['options']);
    if (items.isEmpty) return const SizedBox.shrink();
    final accent = ApplePalette.accent(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (var i = 0; i < items.length; i++)
              () {
                final chip = items[i];
                final chipId = (chip['id'] ?? chip['value'] ?? 'chip_$i').toString();
                final label = (chip['label'] ?? chipId).toString();
                final count = chip['count']?.toString() ?? '';
                final active = chip['active'] == true || currentValues.contains(chipId);
                final chipAction = _pickAction(chip).isNotEmpty ? _pickAction(chip) : blockAction;
                final chipPayload = _pickPayload(chip);

                return AppleSpringTap(
                  onTap: chipAction.isEmpty
                      ? null
                      : () {
                          if (_pickAction(chip).isNotEmpty) {
                            _dispatch(
                              chipAction,
                              payload: chipPayload ?? {'id': chipId, 'value': chipId},
                              key: 'chip:$index:$chipId',
                              allowWhileBusy: chip['allowWhileBusy'] == true,
                            );
                          } else if (multi) {
                            final nextSet = Set<String>.from(currentValues);
                            if (nextSet.contains(chipId)) {
                              nextSet.remove(chipId);
                            } else {
                              nextSet.add(chipId);
                            }
                            _dispatch(
                              chipAction,
                              payload: {'value': chipId, 'values': nextSet.toList()},
                              key: 'chip:$index:$chipId',
                            );
                          } else {
                            _dispatch(
                              chipAction,
                              payload: {'value': chipId},
                              key: 'chip:$index:$chipId',
                            );
                          }
                        },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                    decoration: BoxDecoration(
                      color: active ? accent : ApplePalette.subtleFill(context),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      count.isNotEmpty ? '$label $count' : label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: active
                            ? ApplePalette.accentForeground(accent)
                            : ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                );
              }(),
          ],
        ),
      ],
    );
  }

  // ==================== 12. TOGGLE ====================
  Widget _buildToggle(BuildContext context, Map<String, dynamic> blk, int index) {
    final id = (blk['id'] ?? 'toggle_$index').toString();
    final label = (blk['label'] ?? '').toString();
    final sub = (blk['sub'] ?? blk['subtitle'] ?? '').toString();
    final value = blk['value'] == true;
    final actionId = _pickAction(blk);
    final payload = _pickPayload(blk);

    return _panelCard(
      context,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch(
            value: value,
            onChanged: (next) => _dispatch(
              actionId,
              payload: {...?payload, 'id': id, 'value': next},
              key: 'toggle:$id',
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 13. STEPPER (Wizard Steps OR Numeric +/- Stepper) ====================
  Widget _buildStepper(BuildContext context, Map<String, dynamic> blk, int index) {
    // Format A: v2.9.1 Horizontal Visual Wizard Stepper (`steps: [{label, status}]`, `activeIndex`)
    if (blk['steps'] is List) {
      final steps = _asMapList(blk['steps']);
      final activeIndex = (blk['activeIndex'] as num?)?.toInt() ?? 0;
      final accent = ApplePalette.accent(context);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: ApplePalette.groupedCard(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: ApplePalette.cardBorder(context)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (var i = 0; i < steps.length; i++)
              Expanded(
                child: () {
                  final st = steps[i];
                  final status = (st['status'] ?? '').toString().toLowerCase();
                  final isDone = status == 'done' || status == 'success';
                  final isErr = status == 'error' || status == 'failed';
                  final isActive = status == 'active' || (!isDone && !isErr && i == activeIndex);
                  final dotBg = isActive
                      ? accent
                      : isDone
                          ? const Color(0x2634C759)
                          : isErr
                              ? const Color(0x26FF3B30)
                              : ApplePalette.subtleFill(context);
                  final dotFg = isActive
                      ? ApplePalette.accentForeground(accent)
                      : isDone
                          ? const Color(0xFF34C759)
                          : isErr
                              ? const Color(0xFFFF453A)
                              : ApplePalette.tertiaryLabel(context);

                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(color: dotBg, shape: BoxShape.circle),
                        alignment: Alignment.center,
                        child: isDone
                            ? Icon(CupertinoIcons.checkmark, size: 12, color: dotFg)
                            : Text(
                                '${i + 1}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: dotFg,
                                ),
                              ),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          (st['label'] ?? '').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isActive
                                ? accent
                                : isDone
                                    ? const Color(0xFF34C759)
                                    : isErr
                                        ? const Color(0xFFFF453A)
                                        : ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ),
                    ],
                  );
                }(),
              ),
          ],
        ),
      );
    }

    // Format B: Numeric +/- Stepper (`label, subtitle, value, min, max, step, unit, actionId`)
    final id = (blk['id'] ?? 'stepper_$index').toString();
    final label = (blk['label'] ?? '').toString();
    final subtitle = (blk['subtitle'] ?? blk['sub'] ?? '').toString();
    final num val = (blk['value'] as num?) ?? 0;
    final num minVal = (blk['min'] as num?) ?? -999999;
    final num maxVal = (blk['max'] as num?) ?? 999999;
    final num step = (blk['step'] as num?) ?? 1;
    final unit = (blk['unit'] ?? '').toString();
    final actionId = _pickAction(blk);

    String fmtNum(num n) {
      if (n is int || n == n.roundToDouble()) return '${n.round()}';
      return n.toStringAsFixed(1);
    }

    final canDec = val - step >= minVal - 1e-9;
    final canInc = val + step <= maxVal + 1e-9;

    return _panelCard(
      context,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: ApplePalette.subtleFill(context),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _stepperBtn(
                  context,
                  icon: CupertinoIcons.minus,
                  enabled: canDec,
                  onTap: () {
                    final next = (val - step).clamp(minVal, maxVal);
                    _dispatch(actionId, payload: {'id': id, 'value': next}, key: 'step:$id:-');
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    unit.isNotEmpty ? '${fmtNum(val)} $unit' : fmtNum(val),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(context),
                    ),
                  ),
                ),
                _stepperBtn(
                  context,
                  icon: CupertinoIcons.plus,
                  enabled: canInc,
                  onTap: () {
                    final next = (val + step).clamp(minVal, maxVal);
                    _dispatch(actionId, payload: {'id': id, 'value': next}, key: 'step:$id:+');
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepperBtn(
    BuildContext context, {
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.35,
      child: AppleSpringTap(
        onTap: enabled ? onTap : null,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: ApplePalette.groupedCard(context),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 15, color: ApplePalette.label(context)),
        ),
      ),
    );
  }

  // ==================== 14. SEARCH-BAR ====================
  Widget _buildSearchBar(BuildContext context, Map<String, dynamic> blk, int index) {
    final id = (blk['id'] ?? 'search-bar_$index').toString();
    final ctrl = _inputCtrls.putIfAbsent(
      id,
      () => TextEditingController(text: (blk['value'] ?? '').toString()),
    );
    final placeholder = (blk['placeholder'] ?? '搜索…').toString();
    final submitLabel = (blk['submitLabel'] ?? blk['buttonLabel'] ?? '').toString();
    final actionId = _pickAction(blk);
    final clearAction = (blk['clearAction'] ?? '').toString().trim();

    Future<void> submit() async {
      final txt = ctrl.text.trim();
      await _dispatch(
        actionId,
        payload: {'id': id, 'query': txt, 'value': txt},
        key: 'search:$id',
      );
    }

    return Row(
      children: [
        Expanded(
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: ApplePalette.subtleFill(context),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.search,
                  size: 16,
                  color: ApplePalette.tertiaryLabel(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: ctrl,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => submit(),
                    style: TextStyle(fontSize: 13.5, color: ApplePalette.label(context)),
                    decoration: InputDecoration.collapsed(hintText: placeholder),
                  ),
                ),
                if (ctrl.text.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      ctrl.clear();
                      setState(() {});
                      final act = clearAction.isNotEmpty ? clearAction : actionId;
                      if (act.isNotEmpty) {
                        _dispatch(
                          act,
                          payload: {'id': id, 'query': '', 'value': ''},
                          key: 'search-clear:$id',
                        );
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(
                        CupertinoIcons.xmark_circle_fill,
                        size: 16,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (submitLabel.isNotEmpty) ...[
          const SizedBox(width: 8),
          AppleGlassPillButton(
            label: submitLabel,
            accentFill: true,
            height: 40,
            horizontalPadding: 15,
            fontSize: 13,
            onTap: submit,
          ),
        ],
      ],
    );
  }

  // ==================== 15. TEXT-INPUT ====================
  Widget _buildTextInput(BuildContext context, Map<String, dynamic> blk, int index) {
    final id = (blk['id'] ?? 'text-input_$index').toString();
    final ctrl = _inputCtrls.putIfAbsent(
      id,
      () => TextEditingController(text: (blk['value'] ?? '').toString()),
    );
    final label = (blk['label'] ?? '').toString();
    final placeholder = (blk['placeholder'] ?? '').toString();
    final hint = (blk['hint'] ?? '').toString();
    final multiline = blk['multiline'] == true;
    final rows = ((blk['rows'] as num?)?.toInt() ?? 4).clamp(2, 10);
    final isSecret = blk['obscure'] == true || blk['password'] == true;
    final obscured = _obscureState[id] ?? isSecret;
    final clearable = blk['clearable'] == true;
    final submitLabel = (blk['submitLabel'] ?? (multiline ? '提交' : '保存')).toString();
    final actionId = _pickAction(blk);

    Future<void> submit() async {
      final txt = ctrl.text.trim();
      await _dispatch(actionId, payload: {'id': id, 'value': txt}, key: 'input:$id');
    }

    return _panelCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label.isNotEmpty) ...[
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (multiline) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              decoration: BoxDecoration(
                color: ApplePalette.subtleFill(context),
                borderRadius: BorderRadius.circular(16),
              ),
              child: TextField(
                controller: ctrl,
                maxLines: rows,
                minLines: rows,
                onChanged: (_) => setState(() {}),
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: ApplePalette.label(context),
                ),
                decoration: InputDecoration.collapsed(hintText: placeholder),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (clearable && ctrl.text.isNotEmpty) ...[
                  AppleGlassPillButton(
                    label: '清空',
                    height: 35,
                    horizontalPadding: 14,
                    fontSize: 12.5,
                    onTap: () {
                      ctrl.clear();
                      setState(() {});
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                AppleGlassPillButton(
                  label: submitLabel,
                  accentFill: true,
                  height: 35,
                  horizontalPadding: 18,
                  fontSize: 12.5,
                  onTap: submit,
                ),
              ],
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(
                      color: ApplePalette.subtleFill(context),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ctrl,
                            obscureText: obscured,
                            onSubmitted: (_) => submit(),
                            style: TextStyle(
                              fontSize: 13.5,
                              color: ApplePalette.label(context),
                            ),
                            decoration: InputDecoration.collapsed(hintText: placeholder),
                          ),
                        ),
                        if (isSecret)
                          GestureDetector(
                            onTap: () => setState(() => _obscureState[id] = !obscured),
                            child: Icon(
                              obscured ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
                              size: 16,
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppleGlassPillButton(
                  label: submitLabel,
                  accentFill: true,
                  height: 40,
                  horizontalPadding: 15,
                  fontSize: 13,
                  onTap: submit,
                ),
              ],
            ),
          if (hint.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              hint,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: ApplePalette.tertiaryLabel(context),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==================== 16. FILE-PICKER ====================
  Widget _buildFilePicker(BuildContext context, Map<String, dynamic> blk, int index) {
    final id = (blk['id'] ?? 'file_$index').toString();
    final label = (blk['label'] ?? '导入文件').toString();
    final subtitle = (blk['subtitle'] ?? blk['hint'] ?? '').toString();
    final buttonLabel = (blk['buttonLabel'] ?? '选择文件').toString();
    final actionId = _pickAction(blk);
    final payload = _pickPayload(blk);

    List<String>? parseExtensions() {
      final rawExt = blk['extensions'];
      if (rawExt is List) {
        return rawExt
            .map((e) => e.toString().replaceFirst('.', '').trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      final accept = (blk['accept'] ?? '').toString().trim();
      if (accept.isNotEmpty) {
        return accept
            .split(',')
            .map((e) => e.trim().replaceFirst('.', ''))
            .where((e) => e.isNotEmpty && !e.contains('/'))
            .toList();
      }
      return null;
    }

    return _panelCard(
      context,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          AppleGlassPillButton(
            icon: CupertinoIcons.arrow_up_doc,
            label: buttonLabel,
            accentFill: true,
            height: 36,
            horizontalPadding: 14,
            fontSize: 12.5,
            onTap: () async {
              // 允许一次选多个文件：插件契约还是「一次一份 {name,content}」，
              // 所以这里对每个文件各派发一次，插件不用改也能吃到批量导入。
              final pick = await MeluneNativeSystem.instance.pickFileTextMulti(
                extensions: parseExtensions(),
                maxSelect: 50,
              );
              if (pick.cancelled) return;
              final usable = pick.files.where((f) => f.text.trim().isNotEmpty).toList();
              if (usable.isEmpty) {
                if (context.mounted) {
                  final firstError = pick.files
                      .where((f) => f.error.isNotEmpty)
                      .map((f) => f.error)
                      .firstOrNull;
                  MeluneAppScope.maybeOf(context)?.showToast(
                    firstError ?? '所选文件内容为空',
                  );
                }
                return;
              }
              for (var i = 0; i < usable.length; i++) {
                final file = usable[i];
                await _dispatch(
                  actionId,
                  payload: {
                    ...?payload,
                    'id': id,
                    'name': file.name,
                    'fileName': file.name,
                    'content': file.text,
                    'index': i,
                    'total': usable.length,
                  },
                  key: 'file-picker:$id:$i',
                );
              }
            },
          ),
        ],
      ),
    );
  }

  // ==================== 17. KV-GRID ====================
  Widget _buildKvGrid(BuildContext context, Map<String, dynamic> blk) {
    final title = (blk['title'] ?? '').toString();
    final cols = ((blk['columns'] as num?)?.toInt() ?? 2).clamp(2, 3);
    final items = _asMapList(blk['items']);
    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            mainAxisExtent: 68,
          ),
          itemBuilder: (ctx, i) {
            final it = items[i];
            final k = (it['label'] ?? it['key'] ?? '').toString();
            final v = (it['value'] ?? '').toString();
            final isAccent = it['accent'] == true;
            final isMuted = it['muted'] == true;
            final copyable = it['copyable'] == true;

            final card = Opacity(
              opacity: isMuted ? 0.65 : 1.0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            k,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                        if (copyable)
                          Icon(
                            CupertinoIcons.doc_on_doc,
                            size: 12,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      v,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: isAccent ? ApplePalette.accent(context) : ApplePalette.label(context),
                      ),
                    ),
                  ],
                ),
              ),
            );

            if (!copyable) return card;
            return AppleSpringTap(
              onTap: () async {
                MeluneNativeSystem.instance.haptic('light');
                await Clipboard.setData(ClipboardData(text: v));
                if (context.mounted) {
                  MeluneAppScope.maybeOf(context)?.showToast('已复制：$k');
                }
              },
              child: card,
            );
          },
        ),
      ],
    );
  }

  // ==================== 18. COLLAPSIBLE (Recursive!) ====================
  Widget _buildCollapsible(BuildContext context, Map<String, dynamic> blk, int index) {
    final id = (blk['id'] ?? 'collapsible_$index').toString();
    final title = (blk['title'] ?? '').toString();
    final summary = (blk['summary'] ?? blk['subtitle'] ?? blk['badge'] ?? '').toString();
    final textContent = (blk['content'] ?? blk['text'] ?? '').toString();
    final nestedBlocks = blk['blocks'] is List ? blk['blocks'] as List : const [];
    final isOpen = _collapsibleOpen[id] ?? (blk['defaultOpen'] == true);

    return _panelCard(
      context,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              MeluneNativeSystem.instance.haptic('selection');
              setState(() => _collapsibleOpen[id] = !isOpen);
            },
            child: Row(
              children: [
                Expanded(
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
                if (summary.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  _buildSmallPill(context, summary),
                ],
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: isOpen ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(
                    CupertinoIcons.chevron_down,
                    size: 16,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
          if (isOpen) ...[
            const SizedBox(height: 11),
            const AppleHairline(),
            const SizedBox(height: 11),
            if (textContent.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(bottom: nestedBlocks.isNotEmpty ? 10 : 0),
                child: Text(
                  textContent,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ),
            if (nestedBlocks.isNotEmpty) _buildBlockList(context, nestedBlocks, nested: true),
          ],
        ],
      ),
    );
  }

  // ==================== 19. PROGRESS ====================
  Widget _buildProgress(BuildContext context, Map<String, dynamic> blk) {
    final label = (blk['label'] ?? '').toString();
    final detail = (blk['detail'] ?? blk['sub'] ?? blk['hint'] ?? '').toString();
    final tone = (blk['tone'] ?? 'accent').toString().toLowerCase();
    final indeterminate = blk['indeterminate'] == true;

    double ratio = 0;
    String rightText = '';
    if (blk['current'] != null && blk['total'] != null) {
      final cur = (blk['current'] as num?)?.toDouble() ?? 0;
      final tot = (blk['total'] as num?)?.toDouble() ?? 0;
      ratio = tot > 0 ? (cur / tot).clamp(0.0, 1.0) : 0.0;
      rightText = '${cur.round()} / ${tot.round()} · ${(ratio * 100).round()}%';
    } else {
      final rawVal = blk['value'] ?? blk['percent'];
      final raw = (rawVal is num ? rawVal.toDouble() : double.tryParse('$rawVal')) ?? 0.0;
      ratio = raw > 1.0 ? (raw / 100.0).clamp(0.0, 1.0) : raw.clamp(0.0, 1.0);
      rightText = indeterminate ? '处理中…' : '${(ratio * 100).round()}%';
    }

    final barColor = switch (tone) {
      'success' => const Color(0xFF34C759),
      'warning' => const Color(0xFFFF9F0A),
      'error' => const Color(0xFFFF3B30),
      _ => ApplePalette.accent(context),
    };

    return _panelCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                rightText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: barColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: SizedBox(
              height: 7,
              width: double.infinity,
              child: ColoredBox(
                color: ApplePalette.subtleFill(context),
                child: indeterminate
                    ? AnimatedBuilder(
                        animation: _indeterminateCtrl,
                        builder: (ctx, _) {
                          final alignX = -1.4 + _indeterminateCtrl.value * 2.8;
                          return Align(
                            alignment: Alignment(alignX, 0),
                            child: FractionallySizedBox(
                              widthFactor: 0.36,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: barColor,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            ),
                          );
                        },
                      )
                    : FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: ratio,
                        child: Container(
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==================== 20. STEPS ====================
  Widget _buildSteps(BuildContext context, Map<String, dynamic> blk) {
    final title = (blk['title'] ?? '').toString();
    final items = _asMapList(blk['items']);
    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        Container(
          decoration: BoxDecoration(
            color: ApplePalette.groupedCard(context),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: ApplePalette.cardBorder(context)),
          ),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                () {
                  final st = items[i];
                  final label = (st['label'] ?? st['title'] ?? '').toString();
                  final detail = (st['detail'] ?? st['subtitle'] ?? '').toString();
                  final status = (st['status'] ?? 'pending').toString().toLowerCase();
                  final isDone = status == 'done' || status == 'success' || status == 'already';
                  final isErr = status == 'error' || status == 'failed';
                  final isActive = status == 'active' || status == 'running';

                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(
                      children: [
                        if (isDone)
                          const Icon(
                            CupertinoIcons.checkmark_circle_fill,
                            size: 17,
                            color: Color(0xFF34C759),
                          )
                        else if (isErr)
                          const Icon(
                            CupertinoIcons.exclamationmark_circle_fill,
                            size: 17,
                            color: Color(0xFFFF453A),
                          )
                        else if (isActive)
                          Icon(
                            CupertinoIcons.arrow_2_circlepath,
                            size: 16,
                            color: ApplePalette.accent(context),
                          )
                        else
                          Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.symmetric(horizontal: 4.5),
                            decoration: BoxDecoration(
                              color: ApplePalette.tertiaryLabel(context),
                              shape: BoxShape.circle,
                            ),
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: ApplePalette.label(context),
                            ),
                          ),
                        ),
                        if (detail.isNotEmpty || status == 'skipped') ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              detail.isNotEmpty ? detail : '已跳过',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isErr
                                    ? const Color(0xFFFF453A)
                                    : isDone
                                        ? const Color(0xFF34C759)
                                        : ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }(),
                if (i < items.length - 1) const AppleHairline(indent: 14),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ==================== 21. CALENDAR ====================
  Widget _buildCalendar(BuildContext context, Map<String, dynamic> blk) {
    final title = (blk['title'] ?? '签到日历').toString();
    final accent = ApplePalette.accent(context);
    var cells = _asMapList(blk['cells']);

    // Build calendar cells automatically if plugin passed year/month + activeDates/checkedDates!
    if (cells.isEmpty) {
      final now = DateTime.now();
      final year = (blk['year'] as num?)?.toInt() ?? now.year;
      final month = ((blk['month'] as num?)?.toInt() ?? now.month).clamp(1, 12);
      final rawDates = blk['activeDates'] ?? blk['checkedDates'] ?? const [];
      final checkedDays = <int>{};
      if (rawDates is List) {
        for (final d in rawDates) {
          if (d is num) {
            checkedDays.add(d.toInt());
          } else if (d is String) {
            final parsed = DateTime.tryParse(d);
            if (parsed != null && parsed.year == year && parsed.month == month) {
              checkedDays.add(parsed.day);
            } else {
              final dayOnly = int.tryParse(d.split('-').last);
              if (dayOnly != null) checkedDays.add(dayOnly);
            }
          }
        }
      }
      final firstDay = DateTime(year, month, 1);
      final daysInMonth = DateTime(year, month + 1, 0).day;
      final leadingBlanks = (firstDay.weekday - 1).clamp(0, 6);
      cells = [
        for (var b = 0; b < leadingBlanks; b++) {'empty': true, 'key': 'blank_$b'},
        for (var day = 1; day <= daysInMonth; day++)
          {
            'empty': false,
            'key': '$year-$month-$day',
            'day': day,
            'isToday': year == now.year && month == now.month && day == now.day,
            'isClaimed': checkedDays.contains(day),
            'isFuture': DateTime(year, month, day).isAfter(DateTime(now.year, now.month, now.day)),
          },
      ];
    }

    const weekLabels = ['一', '二', '三', '四', '五', '六', '日'];
    return _panelCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ApplePalette.label(context),
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '已签',
                    style: TextStyle(fontSize: 10.5, color: ApplePalette.tertiaryLabel(context)),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: accent, width: 1.5),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '今日',
                    style: TextStyle(fontSize: 10.5, color: ApplePalette.tertiaryLabel(context)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final w in weekLabels)
                Expanded(
                  child: Center(
                    child: Text(
                      w,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: cells.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 6,
              crossAxisSpacing: 4,
              childAspectRatio: 1.15,
            ),
            itemBuilder: (ctx, i) {
              final c = cells[i];
              if (c['empty'] == true) return const SizedBox.shrink();
              final day = (c['day'] ?? '').toString();
              final isClaimed = c['isClaimed'] == true;
              final isFailed = c['isFailed'] == true;
              final isToday = c['isToday'] == true;
              final isFuture = c['isFuture'] == true;

              return Center(
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isClaimed
                        ? accent
                        : isFailed
                            ? const Color(0x24FF3B30)
                            : isToday
                                ? ApplePalette.subtleFill(context)
                                : null,
                    border: (!isClaimed && isToday)
                        ? Border.all(color: accent, width: 1.5)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    day,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: (isClaimed || isToday) ? FontWeight.w700 : FontWeight.w500,
                      color: isClaimed
                          ? ApplePalette.accentForeground(accent)
                          : isFailed
                              ? const Color(0xFFFF453A)
                              : isToday
                                  ? accent
                                  : isFuture
                                      ? ApplePalette.tertiaryLabel(context).withValues(alpha: 0.45)
                                      : ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // ==================== 22. QR-CARD ====================
  Widget _buildQrCard(BuildContext context, Map<String, dynamic> blk, int index) {
    final id = (blk['id'] ?? 'qr_$index').toString();
    final title = (blk['title'] ?? '').toString();
    final subtitle = (blk['subtitle'] ?? '').toString();
    final statusText = (blk['statusText'] ?? '').toString();
    final imageUrl = (blk['imageUrl'] ?? blk['dataUrl'] ?? '').toString().trim();
    final qrData = (blk['qrData'] ?? blk['value'] ?? '').toString().trim();
    final actionId = _pickAction(blk);
    final actionLabel = (blk['actionLabel'] ?? '').toString();
    final payload = _pickPayload(blk);

    Uint8List? decodedDataUrl;
    if (imageUrl.startsWith('data:image')) {
      try {
        final b64 = imageUrl.contains('base64,') ? imageUrl.split('base64,').last.trim() : '';
        if (b64.isNotEmpty) decodedDataUrl = base64Decode(b64);
      } catch (_) {}
    }

    Widget qrVisual;
    if (decodedDataUrl != null) {
      qrVisual = Image.memory(decodedDataUrl, width: 164, height: 164, fit: BoxFit.contain);
    } else if (imageUrl.startsWith('http')) {
      qrVisual = MeluneNetworkImage(
        imageUrl: imageUrl,
        width: 164,
        height: 164,
        fit: BoxFit.contain,
      );
    } else if (qrData.isNotEmpty) {
      qrVisual = CustomPaint(
        size: const Size(164, 164),
        painter: _PluginQrPainter(qrData),
      );
    } else {
      qrVisual = const SizedBox(
        width: 164,
        height: 164,
        child: Center(
          child: Text('生成二维码中…', style: TextStyle(fontSize: 12, color: Color(0xFF666666))),
        ),
      );
    }

    return _panelCard(
      context,
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          if (title.isNotEmpty) ...[
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: qrVisual,
          ),
          if (statusText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              statusText,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: ApplePalette.accent(context),
              ),
            ),
          ],
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ],
          if (actionId.isNotEmpty) ...[
            const SizedBox(height: 12),
            AppleGlassPillButton(
              label: actionLabel.isNotEmpty ? actionLabel : '刷新二维码',
              height: 35,
              horizontalPadding: 16,
              fontSize: 12.5,
              onTap: () => _dispatch(
                actionId,
                payload: payload,
                key: 'qr:$id',
                allowWhileBusy: true,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==================== 23. COPY-CODE ====================
  Widget _buildCopyCode(BuildContext context, Map<String, dynamic> blk) {
    final label = (blk['label'] ?? '复制代码').toString();
    final code = (blk['code'] ?? blk['value'] ?? '').toString();
    final hint = (blk['hint'] ?? '').toString();

    return _panelCard(
      context,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  code,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: ApplePalette.label(context),
                  ),
                ),
                if (hint.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          AppleGlassPillButton(
            icon: CupertinoIcons.doc_on_doc,
            label: '复制',
            accentFill: true,
            height: 34,
            horizontalPadding: 14,
            fontSize: 12.5,
            onTap: () async {
              if (code.isEmpty) return;
              MeluneNativeSystem.instance.haptic('light');
              await Clipboard.setData(ClipboardData(text: code));
              if (context.mounted) {
                MeluneAppScope.maybeOf(context)?.showToast('已复制到剪贴板');
              }
            },
          ),
        ],
      ),
    );
  }

  // ==================== 24. BADGE-LIST ====================
  Widget _buildBadgeList(BuildContext context, Map<String, dynamic> blk, int index) {
    final title = (blk['title'] ?? '').toString();
    final items = _asMapList(blk['items']);
    if (items.isEmpty) return const SizedBox.shrink();
    final accent = ApplePalette.accent(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) _blockHeading(context, title),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < items.length; i++)
              () {
                final it = items[i];
                final label = (it['label'] ?? '').toString();
                final active = it['active'] == true;
                final tone = (it['tone'] ?? it['color'] ?? '').toString();
                final act = _pickAction(it);
                final payload = _pickPayload(it);
                final palette = tone.isNotEmpty ? _toneColors(context, tone) : null;

                final pill = Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                  decoration: BoxDecoration(
                    color: active
                        ? accent
                        : (palette?.bg ?? ApplePalette.subtleFill(context)),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? ApplePalette.accentForeground(accent)
                          : (palette?.fg ?? ApplePalette.label(context)),
                    ),
                  ),
                );

                if (act.isEmpty) return pill;
                return AppleSpringTap(
                  onTap: () => _dispatch(act, payload: payload, key: 'badge:$index:$i'),
                  child: pill,
                );
              }(),
          ],
        ),
      ],
    );
  }

  // ==================== UNKNOWN BLOCK GRACEFUL FALLBACK ====================
  Widget _buildUnknownFallback(BuildContext context, Map<String, dynamic> blk) {
    final text = (blk['text'] ?? blk['message'] ?? blk['subtitle'] ?? blk['title'] ?? blk['label'] ?? '')
        .toString()
        .trim();
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.4,
          color: ApplePalette.secondaryLabel(context),
        ),
      ),
    );
  }

  // ==================== INTERNAL HELPERS ====================
  Widget _panelCard(
    BuildContext context, {
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(14),
  }) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ApplePalette.cardBorder(context)),
      ),
      child: child,
    );
  }

  Widget _blockHeading(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: ApplePalette.secondaryLabel(context),
        ),
      ),
    );
  }

  Widget _buildSmallPill(BuildContext context, String text, {String tone = ''}) {
    final palette = _toneColors(context, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: palette.fg,
        ),
      ),
    );
  }

  Widget _buildActionPill(
    BuildContext context,
    Map<String, dynamic> act, {
    required String key,
    bool accentFill = false,
    IconData? defaultIcon,
    double height = 36,
    double fontSize = 12.5,
  }) {
    final label = (act['label'] ?? '执行').toString();
    final actionId = _pickAction(act);
    final payload = _pickPayload(act);
    final disabled = act['disabled'] == true;
    final allowWhileBusy = act['allowWhileBusy'] == true;
    final busy = act['loading'] == true || _busyActionKey == key;
    final icon = busy
        ? CupertinoIcons.arrow_2_circlepath
        : (_resolveNamedIcon(act['icon']?.toString()) ?? defaultIcon);

    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: AppleGlassPillButton(
        icon: icon,
        label: label,
        accentFill: accentFill,
        height: height,
        horizontalPadding: 14,
        fontSize: fontSize,
        onTap: disabled
            ? () {}
            : () => _dispatch(
                  actionId,
                  payload: payload,
                  key: key,
                  allowWhileBusy: allowWhileBusy,
                ),
      ),
    );
  }
}

class _PluginQrPainter extends CustomPainter {
  _PluginQrPainter(this.data);
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    try {
      final qr = QrCode.fromData(
        data: data,
        errorCorrectLevel: QrErrorCorrectLevel.M,
      );
      final img = QrImage(qr);
      final count = math.max(1, img.moduleCount);
      final cell = size.width / count;
      final paint = Paint()..color = const Color(0xFF111114);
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
  bool shouldRepaint(covariant _PluginQrPainter old) => old.data != data;
}
