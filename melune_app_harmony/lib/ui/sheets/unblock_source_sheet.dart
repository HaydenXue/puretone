import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/lx/lx_source_manager.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Multi-Source Unblock & Switch Audio Source Sheet:
/// Scans all active `melune-ext/v1` audio resolver plugins for alternate streams
/// and lets the user switch immediately or pin a preferred source for this track.
Future<void> showUnblockSourceSheet(BuildContext context, Song song) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.70, 0.88]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: _UnblockSourceSheet(song: song),
    ),
  );
}

class _UnblockSourceSheet extends StatefulWidget {
  const _UnblockSourceSheet({required this.song});
  final Song song;

  @override
  State<_UnblockSourceSheet> createState() => _UnblockSourceSheetState();
}

class _UnblockSourceSheetState extends State<_UnblockSourceSheet> {
  bool _loading = true;
  bool _pinSource = true;
  List<AudioSourceCandidate> _candidates = const [];

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() => _loading = true);
    final app = MeluneAppScope.of(context);
    try {
      // 商店音源插件 + 内置洛雪（.js）源一起列，两边都是「给定这首歌 → 一个可播地址」。
      final lxCands = LxSourceManager.instance.candidatesFor(
        widget.song,
        quality: app.preferredQuality,
      );
      List<AudioSourceCandidate> fromPlugins = const [];
      if (app.pluginHub.activeAudioResolvers.isNotEmpty) {
        fromPlugins = await app.pluginHub.searchAudioCandidatesFromPlugins(
          widget.song,
          app.preferredQuality,
        );
      }
      if (!mounted) return;
      setState(() => _candidates = [...lxCands, ...fromPlugins]);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final hasResolvers = app.pluginHub.activeAudioResolvers.isNotEmpty ||
        LxSourceManager.instance.candidatesFor(widget.song).isNotEmpty;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.82,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 18, 10),
            child: Row(
              children: [
                MeluneArtwork(url: widget.song.coverUrl, size: 42, radius: 10),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '解灰与切换音源',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        '${widget.song.title} · ${widget.song.artist}',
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
                  icon: CupertinoIcons.refresh,
                  label: '重搜',
                  height: 32,
                  horizontalPadding: 11,
                  fontSize: 12,
                  onTap: _scan,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '记住此曲首选音源（下次自动生效）',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ),
                Switch(
                  value: _pinSource,
                  onChanged: (v) => setState(() => _pinSource = v),
                ),
              ],
            ),
          ),
          const AppleHairline(indent: 20),
          Expanded(
            child: !hasResolvers
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.cube_box_fill,
                            size: 36,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '尚未启用任何外部音源扩展',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '可前往「档案 → 插件」导入洛雪（.js）音源，或在扩展商店安装「自定音源」等音源扩展后使用换源与解灰。',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : _loading
                    ? Center(
                        child: Text(
                          '正在向已启用的音源插件并发检索候选…',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      )
                    : _candidates.isEmpty
                        ? Center(
                            child: Text(
                              '未在当前插件音源中匹配到替代流',
                              style: TextStyle(
                                fontSize: 14,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          )
                        : ListView.separated(
                            physics: const BouncingScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              16,
                              12,
                              16,
                              MediaQuery.paddingOf(context).bottom + 24,
                            ),
                            itemCount: _candidates.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (ctx, i) {
                              final c = _candidates[i];
                              return AppleSpringTap(
                                onTap: () async {
                                  Navigator.of(context).maybePop();
                                  await app.playFromCandidate(
                                    c,
                                    targetSong: widget.song,
                                    pinSource: _pinSource,
                                  );
                                },
                                pressedScale: 0.985,
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: ApplePalette.groupedCard(context),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: ApplePalette.cardBorder(context)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: ApplePalette.accent(context)
                                                        .withValues(alpha: 0.16),
                                                    borderRadius: BorderRadius.circular(6),
                                                  ),
                                                  child: Text(
                                                    c.sourceName,
                                                    style: TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight: FontWeight.w800,
                                                      color: ApplePalette.accent(context),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  c.quality,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: ApplePalette.secondaryLabel(context),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 5),
                                            Text(
                                              c.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: ApplePalette.label(context),
                                              ),
                                            ),
                                            Text(
                                              c.artist,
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
                                      Icon(
                                        CupertinoIcons.play_circle_fill,
                                        size: 28,
                                        color: ApplePalette.accent(context),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
