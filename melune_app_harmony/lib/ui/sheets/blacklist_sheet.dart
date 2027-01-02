import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Built-in Official KuGou Content Blacklist Manager (`relationuser.kugou.com`).
Future<void> showBlacklistSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.80, 0.92]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _BlacklistSheet(),
    ),
  );
}

class _BlacklistSheet extends StatefulWidget {
  const _BlacklistSheet();

  @override
  State<_BlacklistSheet> createState() => _BlacklistSheetState();
}

class _BlacklistSheetState extends State<_BlacklistSheet> {
  String _tab = 'song'; // 'song' | 'singer'
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final app = MeluneAppScope.of(context);
      await app.refreshBlacklist();
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final items = _tab == 'song' ? app.blacklistedSongs : app.blacklistedArtists;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.88,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '官方黑名单管理',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        '已屏蔽的歌曲与歌手将与酷狗云端实时同步，不再推荐',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.xmark,
                  size: 36,
                  iconSize: 15,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: AppleGlassSegmentBar<String>(
              value: _tab,
              segments: [
                ('song', '屏蔽歌曲 (${app.blacklistedSongs.length})'),
                ('singer', '屏蔽歌手 (${app.blacklistedArtists.length})'),
              ],
              onChanged: (v) => setState(() => _tab = v),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: ActivityIndicator())
                : items.isEmpty
                    ? Center(
                        child: Text(
                          _tab == 'song'
                              ? '暂未屏蔽任何歌曲（在歌曲菜单 ··· 中可一键屏蔽）'
                              : '暂未屏蔽任何歌手',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      )
                    : ListView.builder(
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          18,
                          4,
                          18,
                          MediaQuery.paddingOf(context).bottom + 24,
                        ),
                        itemCount: items.length,
                        itemBuilder: (ctx, i) {
                          final item = items[i];
                          final key = (item['key'] ?? '').toString();
                          final name = (item['name'] ?? key).toString();
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: ApplePalette.groupedCard(context),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: ApplePalette.cardBorder(context),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _tab == 'song'
                                      ? CupertinoIcons.music_note_2
                                      : CupertinoIcons.person_crop_circle,
                                  size: 19,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                                AppleGlassPillButton(
                                  label: '移出',
                                  height: 28,
                                  horizontalPadding: 11,
                                  fontSize: 11.5,
                                  onTap: () => unawaited(
                                    app.unblockBlacklistItem(_tab, key),
                                  ),
                                ),
                              ],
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
