import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pc/pc_login_dialog.dart';
import 'package:melune_v3/ui/pc/pc_state.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';

/// Widescreen Multi-Column Desktop Bento Replay & Listening Archive View (`PcReplayView`):
/// 1:1 desktop-native craft matching `DesktopReplayView.vue` (zero stretched mobile cards!).
class PcReplayView extends StatefulWidget {
  const PcReplayView({super.key, required this.pc});

  final PcWorkspaceState pc;

  @override
  State<PcReplayView> createState() => _PcReplayViewState();
}

class _PcReplayViewState extends State<PcReplayView> {
  int _chartMode = 0; // 0 = 今日 24h 节律, 1 = 近 7 天趋势
  int _selectedBar = DateTime.now().hour;
  bool _refreshing = false;

  Future<void> _refreshProfile(MeluneAppState app) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await app.refreshHomeData();
    if (mounted) {
      setState(() => _refreshing = false);
      app.showToast('已同步最新账号档案与统计');
    }
  }

  List<({String label, int sec})> _build7DaySeries(MeluneAppState app) {
    final now = DateTime.now();
    const wk = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final out = <({String label, int sec})>[];
    for (var i = 6; i >= 0; i--) {
      final d = now.subtract(Duration(days: i));
      final key =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      out.add((
        label: i == 0 ? '今日' : wk[(d.weekday - 1).clamp(0, 6)],
        sec: app.dailyListenSeconds[key] ?? 0,
      ));
    }
    return out;
  }

  List<({String name, int count, String coverUrl, String? authorId})>
      _buildTopArtists(MeluneAppState app) {
    final map = <String, ({int count, String cover, String? id})>{};
    for (final e in app.songPlayCounts.entries) {
      final song = app.songArchiveMeta[e.key];
      if (song == null || song.artist.isEmpty || song.artist == '未知歌手') continue;
      final primary = song.artist.split(RegExp(r'\s*[/、,&]\s*')).first.trim();
      if (primary.isEmpty) continue;
      final prev = map[primary];
      map[primary] = (
        count: (prev?.count ?? 0) + e.value,
        cover: (prev?.cover.isNotEmpty == true) ? prev!.cover : song.coverUrl,
        id: prev?.id ?? song.authorId,
      );
    }
    final list = map.entries
        .map((e) => (
              name: e.key,
              count: e.value.count,
              coverUrl: e.value.cover,
              authorId: e.value.id,
            ))
        .toList()
      ..sort((a, b) => b.count.compareTo(a.count));
    return list.take(8).toList();
  }

  String _formatMinutes(int sec) {
    if (sec <= 0) return '0 分钟';
    final min = sec ~/ 60;
    if (min < 60) return '$min 分钟';
    final h = min ~/ 60;
    final rem = min % 60;
    return rem > 0 ? '$h 小时 $rem 分' : '$h 小时';
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final acc = app.account;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final topSongs = app.topPlayedSongs;
    final topArtists = _buildTopArtists(app);
    final sevenDays = _build7DaySeries(app);

    return ListView(
      key: const ValueKey('pc_replay_view'),
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 120),
      physics: const BouncingScrollPhysics(),
      children: [
        // Responsive Page Header (zero overflow on narrow PC windows)
        LayoutBuilder(
          builder: (_, box) {
            final narrow = box.maxWidth < 680;
            final headerInfo = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Replay · 听歌档案',
                  style: TextStyle(
                    fontSize: narrow ? 22 : 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: ApplePalette.label(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '按秒真实记录的本机聆听统计、账号权益总览与年度热敏小票',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.secondaryLabel(context),
                  ),
                ),
              ],
            );
            final actionWrap = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AppleGlassPillButton(
                  icon: CupertinoIcons.refresh,
                  label: _refreshing ? '同步中…' : '刷新档案',
                  height: 34,
                  horizontalPadding: 13,
                  fontSize: 12,
                  onTap: () => unawaited(_refreshProfile(app)),
                ),
                AppleGlassPillButton(
                  icon: CupertinoIcons.person_crop_circle_badge_plus,
                  label: acc != null ? '切换 / 添加账号' : '登录酷狗账号',
                  accentFill: acc == null,
                  height: 34,
                  horizontalPadding: 14,
                  fontSize: 12,
                  onTap: () => showPcLoginDialog(context),
                ),
              ],
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [headerInfo, const SizedBox(height: 10), actionWrap],
              );
            }
            return Row(
              children: [
                Expanded(child: headerInfo),
                const SizedBox(width: 14),
                actionWrap,
              ],
            );
          },
        ),
        const SizedBox(height: 18),

        // Full-Width Desktop Account Identity Banner
        _buildAccountBanner(context, app, acc, dark, accent),
        const SizedBox(height: 16),

        // Responsive 4-Column / 2x2 KPI Strip
        LayoutBuilder(
          builder: (_, box) {
            final kpis = [
              _KpiTile(
                icon: CupertinoIcons.flame_fill,
                tint: const Color(0xFFFF6B4A),
                label: '今日聆听',
                value: _formatMinutes(app.todayListenSeconds),
                footnote: '端侧按秒精确统计',
              ),
              _KpiTile(
                icon: CupertinoIcons.clock_fill,
                tint: const Color(0xFF0A84FF),
                label: '本机累计聆听',
                value: _formatMinutes(app.totalListenSeconds),
                footnote: '共播放 ${app.totalPlayCount} 曲次',
              ),
              _KpiTile(
                icon: CupertinoIcons.heart_fill,
                tint: const Color(0xFFFF375F),
                label: '红心珍藏',
                value: '${app.favoriteSongCount} 首',
                footnote: '${app.userPlaylists.length} 个云端歌单',
              ),
              _KpiTile(
                icon: CupertinoIcons.music_mic,
                tint: const Color(0xFFBF5AF2),
                label: '本命循环歌手',
                value: app.favoriteArtistName,
                footnote: '基于单曲累计播放',
              ),
            ];
            if (box.maxWidth < 820) {
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: kpis[0]),
                      const SizedBox(width: 12),
                      Expanded(child: kpis[1]),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: kpis[2]),
                      const SizedBox(width: 12),
                      Expanded(child: kpis[3]),
                    ],
                  ),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: kpis[0]),
                const SizedBox(width: 12),
                Expanded(child: kpis[1]),
                const SizedBox(width: 12),
                Expanded(child: kpis[2]),
                const SizedBox(width: 12),
                Expanded(child: kpis[3]),
              ],
            );
          },
        ),
        const SizedBox(height: 18),

        // Two-Column Widescreen Bento Analytics Body
        LayoutBuilder(
          builder: (ctx, box) {
            final wide = box.maxWidth >= 780;
            final leftCol = Column(
              children: [
                _buildRhythmChartCard(context, app, sevenDays, dark, accent),
                const SizedBox(height: 16),
                _buildReceiptCard(context, app, topSongs, dark, accent),
              ],
            );
            final rightCol = Column(
              children: [
                _buildTopSongsCard(context, app, topSongs, dark, accent),
                const SizedBox(height: 16),
                _buildTopArtistsCard(context, topArtists, dark, accent),
              ],
            );
            if (!wide) {
              return Column(
                children: [
                  leftCol,
                  const SizedBox(height: 16),
                  rightCol,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 52, child: leftCol),
                const SizedBox(width: 16),
                Expanded(flex: 48, child: rightCol),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildAccountBanner(
    BuildContext context,
    MeluneAppState app,
    AccountProfile? acc,
    bool dark,
    Color accent,
  ) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: dark ? const Color(0x14FFFFFF) : const Color(0xB8FFFFFF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: dark ? const Color(0x22FFFFFF) : const Color(0x180B0D14),
          width: 0.8,
        ),
      ),
      child: acc == null
          ? Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    CupertinoIcons.person_crop_circle,
                    size: 28,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '尚未登录酷狗账号',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '使用手机微信或酷狗 App 扫码，同步红心歌单、音乐云盘、每日推荐与无损 VIP 权益',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                AppleGlassPillButton(
                  icon: CupertinoIcons.qrcode,
                  label: '扫码登录',
                  accentFill: true,
                  height: 38,
                  horizontalPadding: 18,
                  fontSize: 13,
                  onTap: () => showPcLoginDialog(context),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (acc.avatarUrl.isNotEmpty)
                      MeluneArtwork(
                        url: acc.avatarUrl,
                        size: 62,
                        radius: 31,
                        circular: true,
                      )
                    else
                      Container(
                        width: 62,
                        height: 62,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          CupertinoIcons.person_fill,
                          size: 28,
                          color: accent,
                        ),
                      ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                acc.nickname,
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              if (acc.isVip)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFFFF9F0A),
                                        Color(0xFFFF6B00),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'VIP',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFFFFFFF),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              'UID ${acc.userid}',
                              if (acc.genderLabel.isNotEmpty) acc.genderLabel,
                              if (acc.regionShortTag.isNotEmpty) acc.regionShortTag,
                              if (acc.vipExpireText.isNotEmpty) '会员至 ${acc.vipExpireText}',
                            ].join(' · '),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Official Stats Trio (clean horizontal cells, never clipped!)
                    _MiniHeroMetric(label: '官方累计听歌', value: acc.listenDurationLabel),
                    const SizedBox(width: 22),
                    _MiniHeroMetric(label: '酷狗乐龄', value: acc.musicAgeLabel),
                    const SizedBox(width: 22),
                    _MiniHeroMetric(
                      label: '好友 / 关注',
                      value: '${acc.friends} / ${acc.follows}',
                    ),
                    const SizedBox(width: 20),
                    AppleGlassPillButton(
                      label: '退出登录',
                      height: 32,
                      horizontalPadding: 12,
                      fontSize: 12,
                      onTap: () => unawaited(app.logout()),
                    ),
                  ],
                ),
                if (app.accounts.length > 1) ...[
                  const SizedBox(height: 14),
                  const AppleHairline(),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '已保存账号：',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.tertiaryLabel(context),
                        ),
                      ),
                      for (final other in app.accounts)
                        AppleGlassPillButton(
                          label: other.nickname,
                          accentFill: other.userid == acc.userid,
                          height: 28,
                          horizontalPadding: 11,
                          fontSize: 11.5,
                          onTap: () => unawaited(app.switchAccount(other)),
                        ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }

  Widget _buildRhythmChartCard(
    BuildContext context,
    MeluneAppState app,
    List<({String label, int sec})> sevenDays,
    bool dark,
    Color accent,
  ) {
    final is24h = _chartMode == 0;
    final values = is24h
        ? List<int>.generate(24, (h) => app.todayHourlySeconds[h] ?? 0)
        : sevenDays.map((e) => e.sec).toList();
    final labels = is24h
        ? List<String>.generate(24, (h) => '${h.toString().padLeft(2, '0')}时')
        : sevenDays.map((e) => e.label).toList();
    final maxSec = values.fold<int>(60, (a, b) => math.max(a, b));
    final selIdx = _selectedBar.clamp(0, values.length - 1);

    return _BentoPanel(
      title: is24h ? '今日 24 小时听歌节律' : '近 7 天聆听趋势',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppleGlassPillButton(
            label: '今日 24h',
            accentFill: is24h,
            height: 28,
            horizontalPadding: 10,
            fontSize: 11.5,
            onTap: () => setState(() {
              _chartMode = 0;
              _selectedBar = DateTime.now().hour;
            }),
          ),
          const SizedBox(width: 6),
          AppleGlassPillButton(
            label: '近 7 天',
            accentFill: !is24h,
            height: 28,
            horizontalPadding: 10,
            fontSize: 11.5,
            onTap: () => setState(() {
              _chartMode = 1;
              _selectedBar = 6;
            }),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${labels[selIdx]}：${_formatMinutes(values[selIdx])}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
              const Spacer(),
              Text(
                is24h
                    ? '今日合计 ${_formatMinutes(app.todayListenSeconds)}'
                    : '近 7 天合计 ${_formatMinutes(values.fold<int>(0, (a, b) => a + b))}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: ApplePalette.tertiaryLabel(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 136,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < values.length; i++)
                  Expanded(
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      onEnter: (_) => setState(() => _selectedBar = i),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _selectedBar = i),
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: is24h ? 2 : 7),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    height: math.max(
                                      6.0,
                                      (values[i] / maxSec) * 108.0,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selIdx == i
                                          ? accent
                                          : (values[i] > 0
                                              ? accent.withValues(alpha: 0.42)
                                              : (dark
                                                  ? const Color(0x18FFFFFF)
                                                  : const Color(0x120B0D14))),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                is24h
                                    ? (i % 4 == 0 ? '$i' : '')
                                    : labels[i],
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: selIdx == i
                                      ? ApplePalette.label(context)
                                      : ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            ],
                          ),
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

  Widget _buildReceiptCard(
    BuildContext context,
    MeluneAppState app,
    List<({Song song, int count})> topSongs,
    bool dark,
    Color accent,
  ) {
    final now = DateTime.now();
    final receiptText = [
      'MELUNE · 弥音 听歌热敏小票 (${now.year}.${now.month.toString().padLeft(2, '0')}.${now.day.toString().padLeft(2, '0')})',
      '听众：${app.account?.nickname ?? '访客听众'}',
      '累计聆听：${_formatMinutes(app.totalListenSeconds)} · 播放 ${app.totalPlayCount} 次',
      '最爱歌手：${app.favoriteArtistName}',
      if (topSongs.isNotEmpty) '— 单曲循环 TOP 3 —',
      for (var i = 0; i < math.min(3, topSongs.length); i++)
        '0${i + 1}. ${topSongs[i].song.title} - ${topSongs[i].song.artist} (${topSongs[i].count}次)',
    ].join('\n');

    return _BentoPanel(
      title: '热敏听歌小票',
      trailing: AppleGlassPillButton(
        icon: CupertinoIcons.doc_on_doc,
        label: '复制小票文案',
        height: 28,
        horizontalPadding: 11,
        fontSize: 11.5,
        onTap: () {
          Clipboard.setData(ClipboardData(text: receiptText));
          app.showToast('已复制听歌热敏小票文案');
        },
      ),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF0A0C12) : const Color(0xFFFAF8F3),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: ApplePalette.hairline(context),
            width: 0.7,
          ),
        ),
        child: Text(
          receiptText,
          style: TextStyle(
            fontSize: 12,
            height: 1.65,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
      ),
    );
  }

  Widget _buildTopSongsCard(
    BuildContext context,
    MeluneAppState app,
    List<({Song song, int count})> topSongs,
    bool dark,
    Color accent,
  ) {
    final maxCount = topSongs.isNotEmpty ? math.max(1, topSongs.first.count) : 1;
    return _BentoPanel(
      title: '单曲循环榜 TOP ${topSongs.length}',
      trailing: topSongs.isNotEmpty
          ? AppleGlassPillButton(
              icon: CupertinoIcons.play_fill,
              label: '全部播放',
              accentFill: true,
              height: 28,
              horizontalPadding: 11,
              fontSize: 11.5,
              onTap: () => app.playQueue(
                topSongs.map((e) => e.song).toList(),
                0,
                resetSequentialMode: true,
              ),
            )
          : null,
      child: topSongs.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  '多听几首喜欢的歌曲后，这里会自动生成你的专属循环榜单',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < topSongs.length; i++)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => app.playQueue(
                        topSongs.map((e) => e.song).toList(),
                        i,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 24,
                              child: Text(
                                '${i + 1}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: i < 3
                                      ? accent
                                      : ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            ),
                            MeluneArtwork(
                              url: topSongs[i].song.coverUrl,
                              size: 38,
                              radius: 8,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    topSongs[i].song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    topSongs[i].song.artist,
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
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 72,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${topSongs[i].count} 次',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(99),
                                    child: Container(
                                      height: 4,
                                      width: 64,
                                      color: ApplePalette.subtleFill(context),
                                      alignment: Alignment.centerLeft,
                                      child: FractionallySizedBox(
                                        widthFactor:
                                            (topSongs[i].count / maxCount)
                                                .clamp(0.1, 1.0),
                                        child: Container(color: accent),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildTopArtistsCard(
    BuildContext context,
    List<({String name, int count, String coverUrl, String? authorId})> artists,
    bool dark,
    Color accent,
  ) {
    return _BentoPanel(
      title: '常听歌手矩阵',
      child: artists.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  '暂无常听歌手数据',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ),
            )
          : Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final a in artists)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => widget.pc.openArtist(
                        ArtistSummary(
                          authorId: a.authorId ?? '',
                          name: a.name,
                          avatarUrl: a.coverUrl,
                        ),
                      ),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
                        decoration: BoxDecoration(
                          color: ApplePalette.subtleFill(context),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: ApplePalette.hairline(context),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MeluneArtwork(
                              url: a.coverUrl,
                              size: 26,
                              radius: 13,
                              circular: true,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              a.name,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${a.count}次',
                              style: TextStyle(
                                fontSize: 11,
                                color: ApplePalette.tertiaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _MiniHeroMetric extends StatelessWidget {
  const _MiniHeroMetric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: ApplePalette.tertiaryLabel(context),
          ),
        ),
      ],
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.icon,
    required this.tint,
    required this.label,
    required this.value,
    required this.footnote,
  });

  final IconData icon;
  final Color tint;
  final String label;
  final String value;
  final String footnote;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: dark ? const Color(0x10FFFFFF) : const Color(0xB0FFFFFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ApplePalette.hairline(context),
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 14.5, color: tint),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            footnote,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _BentoPanel extends StatelessWidget {
  const _BentoPanel({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: dark ? const Color(0x10FFFFFF) : const Color(0xB0FFFFFF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: ApplePalette.hairline(context),
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}
