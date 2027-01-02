import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Built-in KuGou Listen Together (弥音一起听 · 众乐房) Apple Liquid Glass Sheet.
/// Uses official `/youth/v2/genting/recommend`, `/rmservice/v1/group/*`, and `/youth/v1/genting/*`.
Future<void> showListenTogetherSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.86, 0.94]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _ListenTogetherSheet(),
    ),
  );
}

class _ListenTogetherSheet extends StatefulWidget {
  const _ListenTogetherSheet();

  @override
  State<_ListenTogetherSheet> createState() => _ListenTogetherSheetState();
}

class _ListenTogetherSheetState extends State<_ListenTogetherSheet> {
  static String _activeRoomId = '';
  static String _activeRoomName = '';

  final TextEditingController _roomIdCtrl = TextEditingController();
  final TextEditingController _createNameCtrl = TextEditingController();
  final TextEditingController _chatCtrl = TextEditingController();

  bool _loadingRooms = true;
  bool _busy = false;
  List<Map<String, dynamic>> _rooms = const [];
  List<Map<String, dynamic>> _members = const [];
  List<Map<String, dynamic>> _chats = const [];
  Map<String, dynamic> _roomInfo = const {};
  Timer? _roomPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_activeRoomId.isNotEmpty) {
        _refreshActiveRoom();
        _startRoomPoller();
      } else {
        _loadRecommendedRooms();
      }
    });
  }

  @override
  void dispose() {
    _roomPollTimer?.cancel();
    _roomIdCtrl.dispose();
    _createNameCtrl.dispose();
    _chatCtrl.dispose();
    super.dispose();
  }

  void _startRoomPoller() {
    _roomPollTimer?.cancel();
    _roomPollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_activeRoomId.isNotEmpty && mounted) {
        unawaited(_refreshActiveRoom());
      }
    });
  }

  Future<void> _loadRecommendedRooms() async {
    setState(() => _loadingRooms = true);
    final list = await KugouApi.instance.getListenTogetherRoomList(pageSize: 18);
    if (mounted) {
      setState(() {
        _rooms = list;
        _loadingRooms = false;
      });
    }
  }

  Future<void> _refreshActiveRoom() async {
    if (_activeRoomId.isEmpty) return;
    final res = await Future.wait([
      KugouApi.instance.getListenTogetherRoomInfo(_activeRoomId),
      KugouApi.instance.getListenTogetherRoomMembers(_activeRoomId),
      KugouApi.instance.getListenTogetherChatHistory(_activeRoomId),
    ]);
    if (!mounted) return;
    setState(() {
      _roomInfo = res[0] as Map<String, dynamic>;
      _members = res[1] as List<Map<String, dynamic>>;
      _chats = res[2] as List<Map<String, dynamic>>;
    });
  }

  Future<void> _createRoom(MeluneAppState app) async {
    if (_busy) return;
    setState(() => _busy = true);
    final res = await KugouApi.instance.createListenTogetherRoom(
      roomName: _createNameCtrl.text.trim(),
      privacy: 2,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    app.showToast(res.message);
    if (res.ok && res.roomId.isNotEmpty) {
      setState(() {
        _activeRoomId = res.roomId;
        _activeRoomName = _createNameCtrl.text.trim().isNotEmpty
            ? _createNameCtrl.text.trim()
            : '${app.account?.nickname ?? '我'} 的众乐房';
      });
      _startRoomPoller();
      unawaited(_refreshActiveRoom());
    }
  }

  Future<void> _joinRoom(MeluneAppState app, String roomId, {String name = ''}) async {
    final clean = roomId.trim();
    if (clean.isEmpty || _busy) return;
    setState(() => _busy = true);
    final res = await KugouApi.instance.joinListenTogetherRoom(clean);
    if (!mounted) return;
    setState(() => _busy = false);
    app.showToast(res.message);
    if (res.ok) {
      setState(() {
        _activeRoomId = clean;
        _activeRoomName = name.isNotEmpty ? name : '众乐房 #$clean';
      });
      _startRoomPoller();
      unawaited(_refreshActiveRoom());
    }
  }

  Future<void> _leaveRoom(MeluneAppState app) async {
    if (_activeRoomId.isEmpty) return;
    final id = _activeRoomId;
    _roomPollTimer?.cancel();
    await KugouApi.instance.leaveListenTogetherRoom(id);
    if (!mounted) return;
    setState(() {
      _activeRoomId = '';
      _activeRoomName = '';
      _members = const [];
      _chats = const [];
      _roomInfo = const {};
    });
    app.showToast('已退出众乐房');
    unawaited(_loadRecommendedRooms());
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.90,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 14, 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [accent, const Color(0xFFFF5E7E)],
                    ),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    CupertinoIcons.person_2_fill,
                    size: 18,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _activeRoomId.isNotEmpty ? _activeRoomName : '弥音一起听 · 众乐房',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18.5,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        _activeRoomId.isNotEmpty
                            ? '房间号 $_activeRoomId · ${_members.length} 人在线'
                            : '酷狗官方众乐房协议 · 实时同频听歌与聊天',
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
          Expanded(
            child: _activeRoomId.isNotEmpty
                ? _buildActiveRoom(context, app)
                : _buildLobby(context, app),
          ),
        ],
      ),
    );
  }

  Widget _buildLobby(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        18,
        4,
        18,
        MediaQuery.paddingOf(context).bottom + 26,
      ),
      children: [
        // Create / Join Card
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: ApplePalette.groupedCard(context),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: ApplePalette.cardBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '创建或加入房间',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _FieldBox(
                      controller: _createNameCtrl,
                      hint: '输入房间名称（留空使用默认）',
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassPillButton(
                    label: _busy ? '创建中…' : '创建房间',
                    accentFill: true,
                    height: 40,
                    horizontalPadding: 14,
                    fontSize: 12.5,
                    onTap: () => _createRoom(app),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _FieldBox(
                      controller: _roomIdCtrl,
                      hint: '输入好友分享的房间号 ID',
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppleGlassPillButton(
                    label: '加入房间',
                    height: 40,
                    horizontalPadding: 14,
                    fontSize: 12.5,
                    onTap: () => _joinRoom(app, _roomIdCtrl.text),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Text(
              '热门公开众乐房',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(context),
              ),
            ),
            const Spacer(),
            AppleGlassPillButton(
              icon: CupertinoIcons.refresh,
              label: '换一批',
              height: 28,
              horizontalPadding: 10,
              fontSize: 11.5,
              onTap: _loadRecommendedRooms,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_loadingRooms)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 36),
            child: Center(child: ActivityIndicator()),
          )
        else if (_rooms.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(
                app.isLoggedIn ? '暂未拉取到公开房间，可直接上方创建专属房间' : '请先登录酷狗账号后加入众乐房',
                style: TextStyle(
                  fontSize: 13,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
            ),
          )
        else
          ..._rooms.map((r) {
            final rid = (r['roomid'] ?? r['room_id'] ?? r['groupid'] ?? '').toString();
            final title = (r['introduction'] ?? r['room_name'] ?? r['title'] ?? '音乐众乐房').toString();
            final online = r['online_num'] ?? r['member_count'] ?? r['count'] ?? 1;
            return AppleSpringTap(
              pressedScale: 0.985,
              onTap: () => _joinRoom(app, rid, name: title),
              child: Container(
                margin: const EdgeInsets.only(bottom: 9),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: ApplePalette.groupedCard(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        CupertinoIcons.headphones,
                        size: 20,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            '$online 人正在一起听 · ID $rid',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 15,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildActiveRoom(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    final intro = (_roomInfo['introduction'] ?? _activeRoomName).toString();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        intro,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        '${_members.length} 位听友在房间内',
                        style: TextStyle(
                          fontSize: 12,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.doc_on_doc,
                  label: '复制房号',
                  height: 30,
                  horizontalPadding: 10,
                  fontSize: 11.5,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: _activeRoomId));
                    app.showToast('已复制房间号：$_activeRoomId');
                  },
                ),
                const SizedBox(width: 6),
                AppleGlassPillButton(
                  label: '退出',
                  height: 30,
                  horizontalPadding: 10,
                  fontSize: 11.5,
                  onTap: () => _leaveRoom(app),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _chats.isEmpty
              ? Center(
                  child: Text(
                    '房间聊天区 · 发送一条消息与大家打招呼',
                    style: TextStyle(
                      fontSize: 13,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                )
              : ListView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                  itemCount: _chats.length,
                  itemBuilder: (ctx, i) {
                    final m = _chats[i];
                    final nick = (m['nickname'] ?? m['user_name'] ?? '听友').toString();
                    final text = (m['alert'] ?? m['content'] ?? m['message'] ?? '').toString();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: RichText(
                        text: TextSpan(
                          children: [
                            TextSpan(
                              text: '$nick：',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: accent,
                              ),
                            ),
                            TextSpan(
                              text: text,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            8,
            18,
            MediaQuery.paddingOf(context).bottom + 14,
          ),
          child: Row(
            children: [
              Expanded(
                child: _FieldBox(
                  controller: _chatCtrl,
                  hint: '发送消息到众乐房…',
                ),
              ),
              const SizedBox(width: 8),
              AppleGlassPillButton(
                label: '发送',
                accentFill: true,
                height: 40,
                horizontalPadding: 16,
                fontSize: 13,
                onTap: () async {
                  final text = _chatCtrl.text.trim();
                  if (text.isEmpty) return;
                  _chatCtrl.clear();
                  final ok = await KugouApi.instance.sendListenTogetherChat(
                    roomId: _activeRoomId,
                    message: text,
                  );
                  if (ok) unawaited(_refreshActiveRoom());
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FieldBox extends StatelessWidget {
  const _FieldBox({required this.controller, required this.hint});
  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: controller,
        style: TextStyle(fontSize: 13.5, color: ApplePalette.label(context)),
        decoration: InputDecoration.collapsed(hintText: hint),
      ),
    );
  }
}
