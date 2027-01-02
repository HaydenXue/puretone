import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';

/// Opens the artist detail page cleanly for ANY song:
/// - Multi-artist collaborations present a compact single-surface picker sheet.
/// - Missing `authorId` automatically falls back to `KugouApi.instance.searchArtists(name)`!
Future<void> openArtistFromSong(BuildContext context, Song song) async {
  final refs = song.resolvedArtists;
  if (refs.isEmpty) {
    MeluneAppScope.maybeOf(context)?.showToast('暂无该曲目的歌手信息');
    return;
  }
  if (refs.length == 1) {
    await _resolveAndPushArtist(context, refs.first, fallbackAvatar: song.coverUrl);
    return;
  }

  final picked = await showCompactSheet<SongArtistRef>(
    context: context,
    builder: (ctx) => AppleGlassSheetSurface(
      compact: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          10,
          18,
          MediaQuery.paddingOf(ctx).bottom + 18,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppleSheetGrabber(),
            const SizedBox(height: 12),
            Text(
              '选择要查看的歌手',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(ctx),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: ApplePalette.groupedCard(ctx),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ApplePalette.cardBorder(ctx)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < refs.length; i++) ...[
                    if (i > 0) const AppleHairline(indent: 48),
                    AppleSpringTap(
                      onTap: () => Navigator.of(ctx).pop(refs[i]),
                      pressedScale: 0.985,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.person_fill,
                              size: 18,
                              color: ApplePalette.accent(ctx),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                refs[i].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.label(ctx),
                                ),
                              ),
                            ),
                            Icon(
                              CupertinoIcons.chevron_right,
                              size: 14,
                              color: ApplePalette.tertiaryLabel(ctx),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  if (picked != null && context.mounted) {
    await _resolveAndPushArtist(context, picked, fallbackAvatar: song.coverUrl);
  }
}

Future<void> _resolveAndPushArtist(
  BuildContext context,
  SongArtistRef ref, {
  String fallbackAvatar = '',
}) async {
  final app = MeluneAppScope.maybeOf(context);
  if (ref.id.isNotEmpty) {
    if (!context.mounted) return;
    await Navigator.of(context).push(
      appleSlideRoute(
        ArtistDetailPage(
          artist: ArtistSummary(
            authorId: ref.id,
            name: ref.name,
            avatarUrl: fallbackAvatar,
          ),
        ),
      ),
    );
    return;
  }

  app?.showToast('正在查找歌手「${ref.name}」…');
  final found = await KugouApi.instance.searchArtists(ref.name);
  if (!context.mounted) return;
  if (found.isEmpty) {
    app?.showToast('未找到歌手「${ref.name}」的主页');
    return;
  }
  final exact = found.where((a) => a.name.toLowerCase() == ref.name.toLowerCase()).firstOrNull;
  final target = exact ?? found.first;
  await Navigator.of(context).push(
    appleSlideRoute(ArtistDetailPage(artist: target)),
  );
}
