import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

enum _CommentMode { all, hot, newest, hotword }

String _formatCommentText(String raw) {
  return raw
      .replaceAllMapped(RegExp(r'\[em:([^\]]+)\]'), (m) => '[${m.group(1)}]')
      .replaceAll(RegExp(r'\[/?\w+\]'), '')
      .trim();
}

/// Full MELUNE v2.9.1 Parity Comments Sheet in Apple iOS 26/27 Liquid Glass:
/// - 4-tab jelly-droplet mode switcher: 推荐 / 最热 / 最新 / 热词
/// - Real KuGou hotword tag pills
/// - Real comment like toggle + expandable 2nd-level floor replies drawer + reply composer
Future<void> showCommentsSheet(BuildContext context, Song song) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.80, 0.94]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: _CommentsSheet(song: song),
    ),
  );
}

class _CommentsSheet extends StatefulWidget {
  const _CommentsSheet({required this.song});
  final Song song;

  @override
  State<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<_CommentsSheet> {
  final TextEditingController _composer = TextEditingController();
  _CommentMode _mode = _CommentMode.all;
  List<SongComment> _comments = const [];
  List<({String word, int count})> _hotwords = const [];
  String _selectedHotword = '';
  String _specialId = '';
  int _total = 0;
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  SongComment? _replyTarget;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    final mixId = widget.song.mixSongId ?? 0;
    if (mixId <= 0) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (reset) {
      setState(() {
        _loading = true;
        _page = 1;
      });
    } else {
      if (_loadingMore) return;
      setState(() {
        _loadingMore = true;
        _page += 1;
      });
    }

    ({
      List<SongComment> comments,
      int total,
      List<({String word, int count})> hotwords,
      String specialId,
    }) res;

    if (_mode == _CommentMode.hot) {
      res = await KugouApi.instance.getSongCommentsRanked(mixId, mode: 'hot', page: _page);
    } else if (_mode == _CommentMode.newest) {
      res = await KugouApi.instance.getSongCommentsRanked(mixId, mode: 'newest', page: _page);
    } else if (_mode == _CommentMode.hotword && _selectedHotword.isNotEmpty) {
      res = await KugouApi.instance.getSongCommentsByHotword(mixId, _selectedHotword, page: _page);
    } else {
      res = await KugouApi.instance.getSongComments(mixId, page: _page);
      if (reset && res.hotwords.isNotEmpty) {
        _hotwords = res.hotwords;
        if (_selectedHotword.isEmpty) _selectedHotword = res.hotwords.first.word;
      }
    }

    if (!mounted) return;
    setState(() {
      if (res.specialId.isNotEmpty) _specialId = res.specialId;
      if (res.total > 0 && (_mode == _CommentMode.all || _total == 0)) {
        _total = res.total;
      }
      if (reset) {
        _comments = res.comments;
      } else {
        final existing = _comments.map((c) => c.id).toSet();
        _comments = [
          ..._comments,
          ...res.comments.where((c) => !existing.contains(c.id)),
        ];
      }
      _loading = false;
      _loadingMore = false;
    });
  }

  void _switchMode(_CommentMode next) {
    if (_mode == next) return;
    MeluneNativeSystem.instance.haptic('selection');
    setState(() {
      _mode = next;
      if (next == _CommentMode.hotword && _selectedHotword.isEmpty && _hotwords.isNotEmpty) {
        _selectedHotword = _hotwords.first.word;
      }
    });
    _load(reset: true);
  }

  Future<void> _toggleLike(int idx, MeluneAppState app) async {
    if (!app.isLoggedIn) {
      showLoginSheet(context);
      return;
    }
    final c = _comments[idx];
    final spId = c.specialId.isNotEmpty ? c.specialId : _specialId;
    if (spId.isEmpty) return;
    MeluneNativeSystem.instance.haptic('light');
    final nextLiked = !c.liked;
    final nextCount = (c.likeCount + (nextLiked ? 1 : -1)).clamp(0, 99999999);
    setState(() {
      final copy = List<SongComment>.from(_comments);
      copy[idx] = c.copyWith(liked: nextLiked, likeCount: nextCount);
      _comments = copy;
    });
    final res = await KugouApi.instance.toggleCommentLike(
      specialId: spId,
      commentId: c.id,
    );
    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        final copy = List<SongComment>.from(_comments);
        copy[idx] = c;
        _comments = copy;
      });
      if (res.message.isNotEmpty) app.showToast(res.message);
    }
  }

  void _openFloorReplies(SongComment parent) {
    final app = MeluneAppScope.of(context);
    final spId = parent.specialId.isNotEmpty ? parent.specialId : _specialId;
    MeluneNativeSystem.instance.haptic('selection');
    showSheet<void>(
      context: context,
      props: const SheetProps(detents: [0.76, 0.92]),
      builder: (ctx) => MeluneAppScope(
        state: app,
        child: _CommentFloorRepliesSheet(
          song: widget.song,
          parent: parent,
          specialId: spId,
        ),
      ),
    );
  }

  Future<void> _send(MeluneAppState app) async {
    if (!app.isLoggedIn) {
      showLoginSheet(context);
      return;
    }
    final text = _composer.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final target = _replyTarget;
      final res = target != null
          ? await KugouApi.instance.replySongComment(
              song: widget.song,
              specialId: target.specialId.isNotEmpty ? target.specialId : _specialId,
              tid: target.tid.isNotEmpty ? target.tid : target.id,
              content: text,
              replyUserName: target.userName,
              replyContent: target.content,
            )
          : await KugouApi.instance.sendSongComment(
              song: widget.song,
              content: text,
              specialId: _specialId,
            );
      app.showToast(res.message);
      if (res.ok && mounted) {
        _composer.clear();
        setState(() => _replyTarget = null);
        _load(reset: true);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final kbInset = MediaQuery.viewInsetsOf(context).bottom;
    final botPad = MediaQuery.paddingOf(context).bottom;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.88,
      child: Padding(
        padding: EdgeInsets.only(bottom: kbInset),
        child: Column(
          children: [
            const AppleSheetGrabber(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
              child: Row(
                children: [
                  MeluneArtwork(url: widget.song.coverUrl, size: 42, radius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _total > 0 ? '评论 ($_total)' : '歌曲评论',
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
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: AppleGlassSegmentBar<_CommentMode>(
                value: _mode,
                onChanged: _switchMode,
                segments: const [
                  (_CommentMode.all, '推荐'),
                  (_CommentMode.hot, '最热'),
                  (_CommentMode.newest, '最新'),
                  (_CommentMode.hotword, '热词'),
                ],
              ),
            ),

            if (_hotwords.isNotEmpty)
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  physics: const BouncingScrollPhysics(),
                  itemCount: _hotwords.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (ctx, i) {
                    final hw = _hotwords[i];
                    final selected = _mode == _CommentMode.hotword && _selectedHotword == hw.word;
                    return AppleGlassPillButton(
                      label: hw.count > 0 ? '${hw.word} ${hw.count}' : hw.word,
                      height: 30,
                      horizontalPadding: 12,
                      fontSize: 12,
                      accentFill: selected,
                      onTap: () {
                        MeluneNativeSystem.instance.haptic('selection');
                        setState(() {
                          _selectedHotword = hw.word;
                          _mode = _CommentMode.hotword;
                        });
                        _load(reset: true);
                      },
                    );
                  },
                ),
              ),

            const SizedBox(height: 6),
            const AppleHairline(indent: 16),

            Expanded(
              child: _loading
                  ? Center(
                      child: Text(
                        '正在加载精彩评论…',
                        style: TextStyle(
                          fontSize: 14,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    )
                  : _comments.isEmpty
                      ? Center(
                          child: Text(
                            _mode == _CommentMode.hotword && _hotwords.isEmpty
                                ? '该歌曲暂无热词标签'
                                : '暂无评论，快来抢沙发',
                            style: TextStyle(
                              fontSize: 14.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        )
                      : ListView.separated(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          itemCount: _comments.length + 1,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (ctx, idx) {
                            if (idx == _comments.length) {
                              return Center(
                                child: AppleGlassPillButton(
                                  label: _loadingMore ? '加载中…' : '加载更多评论',
                                  height: 36,
                                  fontSize: 13,
                                  onTap: () => _load(reset: false),
                                ),
                              );
                            }
                            final c = _comments[idx];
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
                                      MeluneArtwork(
                                        url: c.avatarUrl,
                                        size: 34,
                                        radius: 17,
                                        circular: true,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    c.userName,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: ApplePalette.label(context),
                                                    ),
                                                  ),
                                                ),
                                                if (c.isHot) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 5.5,
                                                      vertical: 1,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: ApplePalette.accent(context)
                                                          .withValues(alpha: 0.16),
                                                      borderRadius: BorderRadius.circular(5),
                                                    ),
                                                    child: Text(
                                                      '热评',
                                                      style: TextStyle(
                                                        fontSize: 9.5,
                                                        fontWeight: FontWeight.w800,
                                                        color: ApplePalette.accent(context),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            if (c.timeLabel.isNotEmpty || c.location.isNotEmpty)
                                              Text(
                                                [
                                                  if (c.timeLabel.isNotEmpty) c.timeLabel,
                                                  if (c.location.isNotEmpty) c.location,
                                                ].join(' · '),
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: ApplePalette.tertiaryLabel(context),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      AppleSpringTap(
                                        onTap: () => _toggleLike(idx, app),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 4,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '${c.likeCount}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: c.liked
                                                      ? ApplePalette.accent(context)
                                                      : ApplePalette.secondaryLabel(context),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              Icon(
                                                c.liked
                                                    ? CupertinoIcons.hand_thumbsup_fill
                                                    : CupertinoIcons.hand_thumbsup,
                                                size: 14,
                                                color: c.liked
                                                    ? ApplePalette.accent(context)
                                                    : ApplePalette.secondaryLabel(context),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 9),
                                  Text(
                                    _formatCommentText(c.content),
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      height: 1.48,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 9),
                                  Row(
                                    children: [
                                      if (c.replyCount > 0)
                                        AppleSpringTap(
                                          onTap: () => _openFloorReplies(c),
                                          pressedScale: 0.94,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: ApplePalette.accent(context)
                                                  .withValues(alpha: 0.13),
                                              borderRadius: BorderRadius.circular(99),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  '展开 ${c.replyCount} 条回复',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: ApplePalette.accent(context),
                                                  ),
                                                ),
                                                const SizedBox(width: 2),
                                                Icon(
                                                  CupertinoIcons.chevron_right,
                                                  size: 11,
                                                  color: ApplePalette.accent(context),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      const Spacer(),
                                      AppleSpringTap(
                                        onTap: () {
                                          MeluneNativeSystem.instance.haptic('light');
                                          setState(() => _replyTarget = c);
                                        },
                                        child: Text(
                                          '回复',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: ApplePalette.secondaryLabel(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),

            // Bottom Floating Composer Bar
            Container(
              padding: EdgeInsets.fromLTRB(16, 8, 16, botPad + 10),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: ApplePalette.hairline(context), width: 0.5),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_replyTarget != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '正在回复 @${_replyTarget!.userName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: ApplePalette.accent(context),
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => setState(() => _replyTarget = null),
                            child: Icon(
                              CupertinoIcons.xmark_circle_fill,
                              size: 16,
                              color: ApplePalette.tertiaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: LiquidGlass(
                          style: AppleGlass.dropletOf(context),
                          borderRadius: BorderRadius.circular(999),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: TextField(
                              controller: _composer,
                              onSubmitted: (_) => _send(app),
                              decoration: InputDecoration(
                                hintText: _replyTarget != null
                                    ? '回复 @${_replyTarget!.userName}…'
                                    : (app.isLoggedIn ? '写下此刻的听歌感受…' : '登录后发表精彩评论…'),
                                border: const NoInputBorder(),
                                enabledBorder: const NoInputBorder(),
                                focusedBorder: const NoInputBorder(),
                                disabledBorder: const NoInputBorder(),
                                errorBorder: const NoInputBorder(),
                                focusedErrorBorder: const NoInputBorder(),
                                filled: false,
                                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        label: _sending ? '发送中' : '发送',
                        accentFill: true,
                        height: 40,
                        horizontalPadding: 16,
                        fontSize: 13.5,
                        onTap: () => _send(app),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 2nd-Level Comment Floor Replies Drawer (`/mcomment/v1/hot_replylist`).
class _CommentFloorRepliesSheet extends StatefulWidget {
  const _CommentFloorRepliesSheet({
    required this.song,
    required this.parent,
    required this.specialId,
  });

  final Song song;
  final SongComment parent;
  final String specialId;

  @override
  State<_CommentFloorRepliesSheet> createState() => _CommentFloorRepliesSheetState();
}

class _CommentFloorRepliesSheetState extends State<_CommentFloorRepliesSheet> {
  final TextEditingController _composer = TextEditingController();
  List<SongComment> _replies = const [];
  int _total = 0;
  int _page = 1;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  SongComment? _subTarget;

  @override
  void initState() {
    super.initState();
    _total = widget.parent.replyCount;
    _load(reset: true);
  }

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _page = 1;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() {
        _loadingMore = true;
        _page += 1;
      });
    }
    final res = await KugouApi.instance.getCommentFloorReplies(
      specialId: widget.specialId,
      tid: widget.parent.tid.isNotEmpty ? widget.parent.tid : widget.parent.id,
      mixSongId: widget.song.mixSongId,
      page: _page,
    );
    if (!mounted) return;
    setState(() {
      if (res.total > 0) _total = res.total;
      _hasMore = res.hasMore;
      if (reset) {
        _replies = res.replies;
      } else {
        final seen = _replies.map((r) => r.id).toSet();
        _replies = [..._replies, ...res.replies.where((r) => !seen.contains(r.id))];
      }
      _loading = false;
      _loadingMore = false;
    });
  }

  Future<void> _toggleReplyLike(int idx, MeluneAppState app) async {
    if (!app.isLoggedIn) {
      showLoginSheet(context);
      return;
    }
    final r = _replies[idx];
    final spId = r.specialId.isNotEmpty ? r.specialId : widget.specialId;
    if (spId.isEmpty) return;
    final nextLiked = !r.liked;
    final nextCount = (r.likeCount + (nextLiked ? 1 : -1)).clamp(0, 99999999);
    setState(() {
      final copy = List<SongComment>.from(_replies);
      copy[idx] = r.copyWith(liked: nextLiked, likeCount: nextCount);
      _replies = copy;
    });
    final res = await KugouApi.instance.toggleCommentLike(
      specialId: spId,
      commentId: r.id,
    );
    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        final copy = List<SongComment>.from(_replies);
        copy[idx] = r;
        _replies = copy;
      });
    }
  }

  Future<void> _sendReply(MeluneAppState app) async {
    if (!app.isLoggedIn) {
      showLoginSheet(context);
      return;
    }
    final text = _composer.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final target = _subTarget ?? widget.parent;
      final res = await KugouApi.instance.replySongComment(
        song: widget.song,
        specialId: widget.specialId,
        tid: widget.parent.tid.isNotEmpty ? widget.parent.tid : widget.parent.id,
        content: text,
        replyUserName: target.userName,
        replyContent: target.content,
      );
      app.showToast(res.message);
      if (res.ok && mounted) {
        _composer.clear();
        setState(() => _subTarget = null);
        _load(reset: true);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final kbInset = MediaQuery.viewInsetsOf(context).bottom;
    final botPad = MediaQuery.paddingOf(context).bottom;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.86,
      child: Padding(
        padding: EdgeInsets.only(bottom: kbInset),
        child: Column(
          children: [
            const AppleSheetGrabber(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 10),
              child: Row(
                children: [
                  Text(
                    '楼层回复 ($_total)',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const Spacer(),
                  AppleGlassPillButton(
                    label: '返回评论',
                    height: 30,
                    horizontalPadding: 12,
                    fontSize: 12,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            const AppleHairline(indent: 16),
            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  // Original Parent Comment
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: ApplePalette.accent(context).withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: ApplePalette.accent(context).withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            MeluneArtwork(
                              url: widget.parent.avatarUrl,
                              size: 32,
                              radius: 16,
                              circular: true,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.parent.userName,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  if (widget.parent.timeLabel.isNotEmpty)
                                    Text(
                                      widget.parent.timeLabel,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: ApplePalette.tertiaryLabel(context),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _formatCommentText(widget.parent.content),
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.48,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '全部回复',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_loading)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          '正在加载楼中楼回复…',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else if (_replies.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          '暂无更多楼层回复',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ),
                    )
                  else ...[
                    for (var i = 0; i < _replies.length; i++)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: ApplePalette.cardBorder(context)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                MeluneArtwork(
                                  url: _replies[i].avatarUrl,
                                  size: 28,
                                  radius: 14,
                                  circular: true,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _replies[i].userName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                                AppleSpringTap(
                                  onTap: () => _toggleReplyLike(i, app),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${_replies[i].likeCount}',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: _replies[i].liked
                                              ? ApplePalette.accent(context)
                                              : ApplePalette.secondaryLabel(context),
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                      Icon(
                                        _replies[i].liked
                                            ? CupertinoIcons.hand_thumbsup_fill
                                            : CupertinoIcons.hand_thumbsup,
                                        size: 13,
                                        color: _replies[i].liked
                                            ? ApplePalette.accent(context)
                                            : ApplePalette.secondaryLabel(context),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _formatCommentText(_replies[i].content),
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.45,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Text(
                                  [
                                    if (_replies[i].timeLabel.isNotEmpty) _replies[i].timeLabel,
                                    if (_replies[i].location.isNotEmpty) _replies[i].location,
                                  ].join(' · '),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: ApplePalette.tertiaryLabel(context),
                                  ),
                                ),
                                const Spacer(),
                                AppleSpringTap(
                                  onTap: () => setState(() => _subTarget = _replies[i]),
                                  child: Text(
                                    '回复',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    if (_hasMore)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: AppleGlassPillButton(
                            label: _loadingMore ? '加载中…' : '加载更多回复',
                            height: 34,
                            fontSize: 12.5,
                            onTap: () => _load(reset: false),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),

            // Floor Composer
            Container(
              padding: EdgeInsets.fromLTRB(16, 8, 16, botPad + 10),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: ApplePalette.hairline(context), width: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: LiquidGlass(
                      style: AppleGlass.dropletOf(context),
                      borderRadius: BorderRadius.circular(999),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: TextField(
                          controller: _composer,
                          onSubmitted: (_) => _sendReply(app),
                          decoration: InputDecoration(
                            hintText: '回复 @${(_subTarget ?? widget.parent).userName}…',
                            border: const NoInputBorder(),
                            enabledBorder: const NoInputBorder(),
                            focusedBorder: const NoInputBorder(),
                            filled: false,
                            contentPadding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassPillButton(
                    label: _sending ? '发送中' : '发送',
                    accentFill: true,
                    height: 40,
                    horizontalPadding: 16,
                    fontSize: 13.5,
                    onTap: () => _sendReply(app),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
