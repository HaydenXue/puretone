import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Native iOS 26/27 Add-to-Playlist Sheet supporting BOTH KuGou cloud playlists & local multi-source playlists.
Future<void> showAddToPlaylistSheet(BuildContext context, Song song) =>
    showAddSongsToPlaylistSheet(context, [song]);

Future<void> showAddSongsToPlaylistSheet(BuildContext context, List<Song> songs) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.68, 0.86]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: _AddToPlaylistSheet(songs: songs),
    ),
  );
}

class _AddToPlaylistSheet extends StatelessWidget {
  const _AddToPlaylistSheet({required this.songs});
  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final ownLists = app.userPlaylists.where((p) => !p.isCollected && p.listId != null).toList();
    final localLists = app.localCustomPlaylists;
    final labelText = songs.length == 1
        ? '《${songs.first.title}》'
        : '${songs.length} 首歌曲';

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.78,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '添加到歌单',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        '将 $labelText 收藏至目标歌单',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const AppleHairline(indent: 20),
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              children: [
                if (localLists.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      '本地多源歌单',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                  for (final lp in localLists)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppleSpringTap(
                        onTap: () async {
                          Navigator.of(context).maybePop();
                          final added = await app.addTracksToLocalCustomPlaylist(lp.id, songs);
                          app.showToast(
                            added > 0
                                ? '已加入本地歌单「${lp.name}」($added 首)'
                                : '曲目已在「${lp.name}」中',
                          );
                        },
                        pressedScale: 0.98,
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: ApplePalette.groupedCard(context),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: ApplePalette.cardBorder(context)),
                          ),
                          child: Row(
                            children: [
                              MeluneArtwork(url: lp.coverUrl, size: 46, radius: 10),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      lp.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                    Text(
                                      '本地多源 · ${lp.songs.length} 首',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: ApplePalette.secondaryLabel(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                CupertinoIcons.plus_circle_fill,
                                size: 22,
                                color: ApplePalette.accent(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '酷狗云端歌单',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ),
                if (!app.isLoggedIn)
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: ApplePalette.groupedCard(context),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: ApplePalette.cardBorder(context)),
                    ),
                    child: Column(
                      children: [
                        Text(
                          '登录后可将曲目同步至酷狗云端歌单',
                          style: TextStyle(
                            fontSize: 14,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                        const SizedBox(height: 12),
                        AppleGlassPillButton(
                          label: '立即登录',
                          accentFill: true,
                          onTap: () {
                            Navigator.of(context).maybePop();
                            showLoginSheet(context);
                          },
                        ),
                      ],
                    ),
                  )
                else if (ownLists.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        '暂无可写入的云端自建歌单',
                        style: TextStyle(
                          fontSize: 14,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                  )
                else
                  for (final pl in ownLists)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppleSpringTap(
                        onTap: () async {
                          Navigator.of(context).maybePop();
                          var okCount = 0;
                          for (final s in songs) {
                            final ok = await app.addSongToUserPlaylist(pl, s);
                            if (ok) okCount++;
                          }
                          if (songs.length > 1) {
                            app.showToast('已加入「${pl.name}」$okCount/${songs.length} 首');
                          }
                        },
                        pressedScale: 0.98,
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: ApplePalette.groupedCard(context),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: ApplePalette.cardBorder(context)),
                          ),
                          child: Row(
                            children: [
                              MeluneArtwork(url: pl.coverUrl, size: 46, radius: 10),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      pl.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${pl.songCount} 首歌曲',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: ApplePalette.secondaryLabel(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                CupertinoIcons.plus_circle_fill,
                                size: 22,
                                color: ApplePalette.accent(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
