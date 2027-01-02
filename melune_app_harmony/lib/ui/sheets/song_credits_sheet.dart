import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Built-in Song Production Credits & Acoustic Archive Sheet (`/kmr/v2/audio`).
Future<void> showSongCreditsSheet(BuildContext context, Song song) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.76, 0.90]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: _SongCreditsSheet(song: song),
    ),
  );
}

class _SongCreditsSheet extends StatefulWidget {
  const _SongCreditsSheet({required this.song});
  final Song song;

  @override
  State<_SongCreditsSheet> createState() => _SongCreditsSheetState();
}

class _SongCreditsSheetState extends State<_SongCreditsSheet> {
  bool _loading = true;
  Map<String, dynamic> _data = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final res = await KugouApi.instance.getSongCredits(widget.song);
      if (mounted) {
        setState(() {
          _data = res;
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    final specs = (_data['specs'] is List)
        ? (_data['specs'] as List).map((e) => '$e').toList()
        : <String>[];
    final authors = (_data['authors'] is List)
        ? (_data['authors'] as List)
            .whereType<Map>()
            .map((m) => Map<String, String>.from(
                  m.map((k, v) => MapEntry('$k', '$v')),
                ))
            .toList()
        : <Map<String, String>>[];

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.84,
      child: ListView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          18,
          10,
          18,
          MediaQuery.paddingOf(context).bottom + 26,
        ),
        children: [
          const AppleSheetGrabber(),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '制作人员与曲目档案',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
              AppleGlassCircleButton(
                icon: CupertinoIcons.xmark,
                size: 36,
                iconSize: 15,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            child: Row(
              children: [
                MeluneArtwork(url: widget.song.hdCoverUrl, size: 64, radius: 14),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.song.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${widget.song.artist} · ${widget.song.album}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: ActivityIndicator()),
            )
          else ...[
            if (specs.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final sp in specs)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: accent.withValues(alpha: 0.30)),
                      ),
                      child: Text(
                        sp,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],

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
                  _CreditRow(label: '专辑', value: widget.song.album),
                  if ((_data['publishDate'] ?? '').toString().isNotEmpty)
                    _CreditRow(label: '发行日期', value: '${_data['publishDate']}'),
                  if ((_data['company'] ?? '').toString().isNotEmpty)
                    _CreditRow(label: '唱片公司', value: '${_data['company']}'),
                  if ((_data['language'] ?? '').toString().isNotEmpty)
                    _CreditRow(label: '语种', value: '${_data['language']}'),
                  _CreditRow(
                    label: '曲目时长',
                    value: '${widget.song.durationSec ~/ 60}:${(widget.song.durationSec % 60).toString().padLeft(2, '0')}',
                  ),
                  if (widget.song.hash.isNotEmpty)
                    _CreditRow(
                      label: '音频 Hash',
                      value: widget.song.hash.length > 16
                          ? '${widget.song.hash.substring(0, 16)}…'
                          : widget.song.hash,
                    ),
                ],
              ),
            ),

            if (authors.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '演职人员 · Credits',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Column(
                  children: [
                    for (final a in authors)
                      _CreditRow(
                        label: a['role'] ?? '参与',
                        value: a['name'] ?? '',
                      ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _CreditRow extends StatelessWidget {
  const _CreditRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ApplePalette.label(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
