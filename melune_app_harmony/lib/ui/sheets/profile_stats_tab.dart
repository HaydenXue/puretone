import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/pages/detail_pages.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/plugin_hub_tab.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Tab 0 of Personal Center: Authentic MELUNE v2.9.1 Profile, Multi-Account Switcher,
/// Apple Music Replay Stats (KPIs + 24h Individual Tappable Rhythm Bars with Green Dashed
/// Average Line + 7-Day View + Top 5 Podium) & Shareable Thermal Listening Receipt!
class ProfileStatsTab extends StatefulWidget {
  const ProfileStatsTab({super.key});

  @override
  State<ProfileStatsTab> createState() => _ProfileStatsTabState();
}

class _ProfileStatsTabState extends State<ProfileStatsTab> {
  bool _showAccountSwitcher = false;
  String _dfidShort = '';

  // 0 = 今日 24h 节律 (24 individual tappable bars), 1 = 近 7 天分布
  int _chartMode = 0;
  int _selectedHour = DateTime.now().hour;
  int _selectedDayIdx = 6;

  @override
  void initState() {
    super.initState();
    _loadDfid();
  }

  Future<void> _loadDfid() async {
    final dev = await KugouApi.instance.ensureDeviceIdentity();
    if (!mounted) return;
    setState(() {
      _dfidShort = dev.dfid.length > 8 ? dev.dfid.substring(0, 8) : dev.dfid;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final pinned = app.pluginHub.pinnedPlugins;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        6,
        16,
        MediaQuery.paddingOf(context).bottom + 36,
      ),
      physics: const BouncingScrollPhysics(),
      children: [
        _buildAccountHeroCard(context, app),
        if (pinned.isNotEmpty) ...[
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 7),
            child: Text(
              '首页快捷扩展',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: ApplePalette.secondaryLabel(context),
              ),
            ),
          ),
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: pinned.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final p = pinned[i];
                final visual = resolvePluginVisual(p.manifest);
                final text = p.badgeText.isNotEmpty
                    ? '${p.manifest.name} · ${p.badgeText}'
                    : p.manifest.name;
                return AppleSpringTap(
                  onTap: () {
                    Navigator.of(context).maybePop();
                    Navigator.of(context).push(
                      appleSlideRoute(PluginPanelPage(plugin: p)),
                    );
                  },
                  child: LiquidGlass(
                    style: AppleGlass.droplet(
                      ctx.colorScheme,
                      app.glassPreset,
                    ),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.fromLTRB(7, 0, 13, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: visual.gradient,
                              ),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              visual.icon,
                              size: 12.5,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            text,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(ctx),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 16),
        _buildReplayStatsCard(context, app),
      ],
    );
  }

  // ==================== MOONLIT BLUE DUAL-MODE ACCOUNT HERO CARD ====================
  Widget _buildAccountHeroCard(BuildContext context, MeluneAppState app) {
    final acc = app.account;
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: ApplePalette.heroBlueGradient(context),
              ),
            ),
          ),
          if (app.isLoggedIn && (acc?.avatarUrl ?? '').isNotEmpty)
            Positioned.fill(
              child: Opacity(
                opacity: dark ? 0.22 : 0.12,
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                  child: MeluneArtwork(url: acc!.avatarUrl, size: 360, radius: 0),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: dark ? const Color(0x2A7C98FF) : const Color(0x243456BE),
              ),
            ),
            child: !app.isLoggedIn || acc == null
                ? _buildLoggedOutHero(context)
                : _buildLoggedInHero(context, app, acc, accent, dark),
          ),
        ],
      ),
    );
  }

  Widget _buildLoggedOutHero(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return Column(
      children: [
        Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(17),
          ),
          alignment: Alignment.center,
          child: Icon(CupertinoIcons.star_circle_fill, size: 28, color: accent),
        ),
        const SizedBox(height: 12),
        Text(
          '登录酷狗账号',
          style: TextStyle(
            fontSize: 18.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '同步红心收藏、自建歌单、每日推荐、音乐云盘与听歌档案，支持微信一键 / 验证码 / 密码 / 扫码登录',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.45,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: AppleGlassPillButton(
            icon: CupertinoIcons.person_crop_circle_badge_checkmark,
            label: '立即登录',
            accentFill: true,
            height: 44,
            onTap: () => showLoginSheet(context),
          ),
        ),
      ],
    );
  }

  Widget _buildLoggedInHero(
    BuildContext context,
    MeluneAppState app,
    AccountProfile acc,
    Color accent,
    bool dark,
  ) {
    final metaParts = <String>[
      'UID ${acc.userid}',
      if (acc.genderLabel.isNotEmpty || acc.regionShortTag.isNotEmpty)
        [if (acc.genderLabel.isNotEmpty) acc.genderLabel, if (acc.regionShortTag.isNotEmpty) acc.regionShortTag]
            .join('·'),
      if (acc.vipExpireText.isNotEmpty) '至 ${acc.vipExpireText}',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Identity Row — Pure Apple ID Minimalist Business Card (58px luminous avatar + Devices + Switcher)
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: dark ? const Color(0x52FFFFFF) : const Color(0x3A3456BE),
                  width: 1.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: dark ? 0.28 : 0.16),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: MeluneArtwork(url: acc.avatarUrl, size: 58, circular: true),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          acc.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.35,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      if (acc.isVip) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFF453A), Color(0xFFFF9F0A)],
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'VIP',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                      if (_dfidShort.isNotEmpty && _dfidShort != '-') ...[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                          decoration: BoxDecoration(
                            color: dark ? const Color(0x1EFFFFFF) : const Color(0x123456BE),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'DFID',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    metaParts.join(' · '),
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
            const SizedBox(width: 6),
            // Devices Icon Button
            AppleGlassCircleButton(
              icon: CupertinoIcons.device_phone_portrait,
              size: 35,
              iconSize: 15,
              onTap: () => _showLoginDevicesSheet(context, app),
            ),
            const SizedBox(width: 6),
            // Collapsible Multi-Account Switcher Pill (holds "+ 新增账号" & Logout)
            AppleGlassPillButton(
              label: '切换',
              icon: _showAccountSwitcher
                  ? CupertinoIcons.chevron_up
                  : CupertinoIcons.chevron_down,
              height: 35,
              horizontalPadding: 11,
              fontSize: 12,
              onTap: () {
                MeluneNativeSystem.instance.haptic('selection');
                setState(() => _showAccountSwitcher = !_showAccountSwitcher);
              },
            ),
          ],
        ),

        // Collapsible Multi-Account Switcher Drawer
        if (_showAccountSwitcher) ...[
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: dark ? const Color(0x18FFFFFF) : const Color(0xB8FFFFFF),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < app.accounts.length; i++) ...[
                  () {
                    final item = app.accounts[i];
                    final isCurrent = item.userid == acc.userid;
                    return AppleSpringTap(
                      onTap: () {
                        app.switchAccount(item);
                        setState(() => _showAccountSwitcher = false);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        child: Row(
                          children: [
                            MeluneArtwork(url: item.avatarUrl, size: 32, circular: true),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.nickname,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                                      color: isCurrent ? accent : ApplePalette.label(context),
                                    ),
                                  ),
                                  Text(
                                    item.vipExpireText.isNotEmpty
                                        ? 'VIP · ${item.vipExpireText}'
                                        : 'UID ${item.userid}',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (isCurrent)
                              Icon(CupertinoIcons.checkmark_circle_fill, size: 18, color: accent),
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () => app.removeAccount(item.userid),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  CupertinoIcons.trash,
                                  size: 15,
                                  color: ApplePalette.tertiaryLabel(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }(),
                  const AppleHairline(),
                ],
                Row(
                  children: [
                    Expanded(
                      child: AppleSpringTap(
                        onTap: () => showLoginSheet(context),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(CupertinoIcons.plus, size: 14, color: accent),
                              const SizedBox(width: 4),
                              Text(
                                '新增账号',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Container(width: 0.5, height: 22, color: ApplePalette.hairline(context)),
                    Expanded(
                      child: AppleSpringTap(
                        onTap: () {
                          setState(() => _showAccountSwitcher = false);
                          app.logout();
                        },
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 10),
                          child: Center(
                            child: Text(
                              '退出当前账号',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFFF453A),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],

        // Official 3-Column Metrics Strip
        const SizedBox(height: 14),
        const AppleHairline(),
        const SizedBox(height: 11),
        Row(
          children: [
            _HeroMetricCell(value: acc.listenDurationLabel, label: '官方累计听歌'),
            Container(width: 0.5, height: 26, color: ApplePalette.hairline(context)),
            _HeroMetricCell(value: acc.musicAgeLabel, label: '酷狗乐龄'),
            Container(width: 0.5, height: 26, color: ApplePalette.hairline(context)),
            _HeroMetricCell(
              value: acc.pGrade > 0 ? 'Lv.${acc.pGrade}' : '--',
              label: '听歌等级',
            ),
          ],
        ),
        const SizedBox(height: 10),
        const AppleHairline(),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _SocialMeta('好友', acc.friends),
            _SocialMeta('关注', acc.follows),
            _SocialMeta('粉丝', acc.fans),
            _SocialMeta('访客', acc.visitors),
          ],
        ),
      ],
    );
  }

  // ==================== UNIFIED APPLE MUSIC REPLAY STATS CARD ====================
  Widget _buildReplayStatsCard(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    final todayMins = (app.todayListenSeconds / 60).round();
    final totalHours = app.totalListenSeconds / 3600.0;
    final totalHoursLabel = totalHours >= 10
        ? '${totalHours.toStringAsFixed(0)}h'
        : '${totalHours.toStringAsFixed(1)}h';
    final favArtist = app.favoriteArtistName;
    final top5 = app.topPlayedSongs.take(5).toList();
    final maxPlayCount = top5.isNotEmpty ? math.max(1, top5.first.count) : 1;

    // Build 24h series (0..23)
    final hourlyMins = List<int>.generate(
      24,
      (h) => ((app.todayHourlySeconds[h] ?? 0) / 60).round(),
    );
    final hourlyMax = math.max(10, hourlyMins.fold<int>(0, math.max));
    final activeHourList = hourlyMins.where((m) => m > 0).toList();
    final hourlyAvg = activeHourList.isEmpty
        ? 0.0
        : activeHourList.reduce((a, b) => a + b) / activeHourList.length;

    // Build 7d series
    final now = DateTime.now();
    final weekDays = <({String shortLabel, String fullLabel, int mins, bool isToday})>[];
    for (var d = 6; d >= 0; d--) {
      final dt = now.subtract(Duration(days: d));
      final k =
          '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
      final mins = ((app.dailyListenSeconds[k] ?? 0) / 60).round();
      weekDays.add((
        shortLabel: d == 0 ? '今天' : '${dt.month}/${dt.day}',
        fullLabel: '${dt.month}月${dt.day}日',
        mins: mins,
        isToday: d == 0,
      ));
    }
    final weekMax = math.max(15, weekDays.fold<int>(0, (m, e) => math.max(m, e.mins)));
    final weekSum = weekDays.fold<int>(0, (s, e) => s + e.mins);
    final weekAvg = weekSum / 7.0;

    final safeHour = _selectedHour.clamp(0, 23);
    final safeDay = _selectedDayIdx.clamp(0, 6);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: ApplePalette.cardBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header + Receipt Button
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(CupertinoIcons.chart_bar_fill, size: 18, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '听歌统计',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    Text(
                      'REPLAY INSIGHTS',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
              AppleGlassPillButton(
                icon: CupertinoIcons.doc_plaintext,
                label: '听歌小票',
                height: 33,
                horizontalPadding: 12,
                fontSize: 12,
                active: true,
                onTap: () => showListeningReceiptSheet(context, app),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Top 3 KPI Bento Strip
          Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(
              color: ApplePalette.subtleFill(context),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                _KpiTile(
                  value: '$todayMins 分钟',
                  label: '今日听歌',
                  icon: CupertinoIcons.flame_fill,
                  iconColor: const Color(0xFFFF375F),
                ),
                Container(width: 0.5, height: 30, color: ApplePalette.hairline(context)),
                _KpiTile(
                  value: totalHoursLabel,
                  label: '累计 ${app.totalPlayCount} 首',
                  icon: CupertinoIcons.clock_fill,
                  iconColor: const Color(0xFF0A84FF),
                ),
                Container(width: 0.5, height: 30, color: ApplePalette.hairline(context)),
                _KpiTile(
                  value: favArtist,
                  label: '最爱歌手',
                  icon: CupertinoIcons.person_fill,
                  iconColor: const Color(0xFFFF9F0A),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Chart Mode Switcher
          AppleGlassSegmentBar<int>(
            value: _chartMode,
            onChanged: (v) {
              MeluneNativeSystem.instance.haptic('selection');
              setState(() => _chartMode = v);
            },
            segments: const [
              (0, '今日 24h 节律'),
              (1, '近 7 天分布'),
            ],
          ),
          const SizedBox(height: 14),

          // Primary Headline + Active Selected Tooltip Callout
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _chartMode == 0 ? '今日累计聆听' : '近 7 天日均聆听',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _chartMode == 0
                          ? _formatMinutesPretty(todayMins)
                          : _formatMinutesPretty(weekAvg.round()),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: ApplePalette.label(context),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: ApplePalette.subtleFill(context),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ApplePalette.cardBorder(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _chartMode == 0
                          ? '${safeHour.toString().padLeft(2, '0')}:00 – ${((safeHour + 1) % 24).toString().padLeft(2, '0')}:00'
                          : weekDays[safeDay].fullLabel,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: ApplePalette.secondaryLabel(context),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _chartMode == 0
                          ? '${safeHour.toString().padLeft(2, '0')}:00 · ${hourlyMins[safeHour]} 分钟'
                          : '${weekDays[safeDay].mins} 分钟',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Interactive Chart Area with Y-Axis Tick Labels & Green Dashed Average Line!
          if (_chartMode == 0)
            _build24HourChart(context, hourlyMins, hourlyMax, hourlyAvg, safeHour, accent)
          else
            _build7DayChart(context, weekDays, weekMax, weekAvg, safeDay, accent),

          // Top 5 Most Played Tracks Podium List
          if (top5.isNotEmpty) ...[
            const SizedBox(height: 18),
            const AppleHairline(),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  '常听单曲榜 TOP ${top5.length}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
                const Spacer(),
                Text(
                  '轻点立即播放',
                  style: TextStyle(
                    fontSize: 11,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < top5.length; i++) ...[
              _buildPodiumTrackTile(context, app, top5, i, maxPlayCount, accent),
              if (i < top5.length - 1) const SizedBox(height: 7),
            ],
          ],
        ],
      ),
    );
  }

  Widget _build24HourChart(
    BuildContext context,
    List<int> hourlyMins,
    int maxM,
    double avgM,
    int selectedHour,
    Color accent,
  ) {
    final avgRatio = (avgM > 0 && maxM > 0) ? (avgM / maxM).clamp(0.08, 0.92) : 0.0;

    return Column(
      children: [
        SizedBox(
          height: 142,
          child: Row(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _ChartGridAndAvgPainter(
                          gridColor: ApplePalette.hairline(context),
                          avgRatio: avgRatio,
                          avgColor: const Color(0xFF34C759),
                        ),
                      ),
                    ),
                    if (avgRatio > 0)
                      Positioned(
                        left: 0,
                        bottom: (142 * avgRatio).clamp(14.0, 122.0),
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: ApplePalette.groupedCard(context).withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: const Color(0xFF34C759).withValues(alpha: 0.45),
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              '均值 ${avgM.toStringAsFixed(avgM < 10 ? 1 : 0)} 分',
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF2FB350),
                              ),
                            ),
                          ),
                        ),
                      ),
                    // 24 individual tappable hourly rhythm bars (0..23)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (var h = 0; h < 24; h++)
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    MeluneNativeSystem.instance.haptic('selection');
                                    setState(() => _selectedHour = h);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 1.4),
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: FractionallySizedBox(
                                        heightFactor: hourlyMins[h] > 0
                                            ? (hourlyMins[h] / maxM).clamp(0.08, 1.0)
                                            : 0.04,
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 220),
                                          curve: Curves.easeOutCubic,
                                          width: double.infinity,
                                          decoration: BoxDecoration(
                                            borderRadius: const BorderRadius.vertical(
                                              top: Radius.circular(4),
                                              bottom: Radius.circular(2),
                                            ),
                                            gradient: h == selectedHour
                                                ? LinearGradient(
                                                    begin: Alignment.topCenter,
                                                    end: Alignment.bottomCenter,
                                                    colors: [
                                                      accent,
                                                      accent.withValues(alpha: 0.65),
                                                    ],
                                                  )
                                                : null,
                                            color: h == selectedHour
                                                ? null
                                                : hourlyMins[h] > 0
                                                    ? accent.withValues(alpha: 0.50)
                                                    : ApplePalette.subtleFill(context),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // Right-side Y-axis tick labels
              SizedBox(
                width: 34,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '$maxM分',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                    Text(
                      '${(maxM / 2).round()}分',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                    Text(
                      '0',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(right: 40),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final tick in ['0时', '6时', '12时', '18时', '23时'])
                Text(
                  tick,
                  style: TextStyle(
                    fontSize: 10,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _build7DayChart(
    BuildContext context,
    List<({String shortLabel, String fullLabel, int mins, bool isToday})> days,
    int maxM,
    double avgM,
    int selectedIdx,
    Color accent,
  ) {
    final avgRatio = (avgM > 0 && maxM > 0) ? (avgM / maxM).clamp(0.08, 0.92) : 0.0;

    return Column(
      children: [
        SizedBox(
          height: 142,
          child: Row(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _ChartGridAndAvgPainter(
                          gridColor: ApplePalette.hairline(context),
                          avgRatio: avgRatio,
                          avgColor: const Color(0xFF34C759),
                        ),
                      ),
                    ),
                    if (avgRatio > 0)
                      Positioned(
                        left: 0,
                        bottom: (142 * avgRatio).clamp(14.0, 122.0),
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: ApplePalette.groupedCard(context).withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: const Color(0xFF34C759).withValues(alpha: 0.45),
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              '日均 ${avgM.round()} 分',
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF2FB350),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (var i = 0; i < days.length; i++)
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    MeluneNativeSystem.instance.haptic('selection');
                                    setState(() => _selectedDayIdx = i);
                                  },
                                  child: Align(
                                    alignment: Alignment.bottomCenter,
                                    child: FractionallySizedBox(
                                      heightFactor: days[i].mins > 0
                                          ? (days[i].mins / maxM).clamp(0.09, 1.0)
                                          : 0.05,
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 240),
                                        curve: Curves.easeOutCubic,
                                        width: 24,
                                        decoration: BoxDecoration(
                                          borderRadius: const BorderRadius.vertical(
                                            top: Radius.circular(8),
                                            bottom: Radius.circular(4),
                                          ),
                                          gradient: i == selectedIdx
                                              ? LinearGradient(
                                                  begin: Alignment.topCenter,
                                                  end: Alignment.bottomCenter,
                                                  colors: [
                                                    accent,
                                                    accent.withValues(alpha: 0.65),
                                                  ],
                                                )
                                              : null,
                                          color: i == selectedIdx
                                              ? null
                                              : days[i].isToday
                                                  ? accent.withValues(alpha: 0.55)
                                                  : days[i].mins > 0
                                                      ? accent.withValues(alpha: 0.30)
                                                      : ApplePalette.subtleFill(context),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 34,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '$maxM分',
                      style: TextStyle(fontSize: 9.5, color: ApplePalette.tertiaryLabel(context)),
                    ),
                    Text(
                      '${(maxM / 2).round()}分',
                      style: TextStyle(fontSize: 9.5, color: ApplePalette.tertiaryLabel(context)),
                    ),
                    Text(
                      '0',
                      style: TextStyle(fontSize: 9.5, color: ApplePalette.tertiaryLabel(context)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(right: 40),
          child: Row(
            children: [
              for (var i = 0; i < days.length; i++)
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedDayIdx = i),
                    child: Text(
                      days[i].shortLabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: i == selectedIdx ? FontWeight.w700 : FontWeight.w500,
                        color: i == selectedIdx
                            ? accent
                            : ApplePalette.secondaryLabel(context),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPodiumTrackTile(
    BuildContext context,
    MeluneAppState app,
    List<({Song song, int count})> top5,
    int i,
    int maxCount,
    Color accent,
  ) {
    final item = top5[i];
    final medalBg = switch (i) {
      0 => const Color(0x24FF3B30),
      1 => const Color(0x24FF9500),
      2 => const Color(0x24F59E0B),
      _ => ApplePalette.subtleFill(context),
    };
    final medalFg = switch (i) {
      0 => const Color(0xFFFF453A),
      1 => const Color(0xFFFF9F0A),
      2 => const Color(0xFFD97706),
      _ => ApplePalette.secondaryLabel(context),
    };

    return AppleSpringTap(
      pressedScale: 0.985,
      onTap: () {
        MeluneNativeSystem.instance.haptic('light');
        app.playQueue(top5.map((e) => e.song).toList(), i);
        Navigator.of(context).maybePop();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: ApplePalette.subtleFill(context),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: medalBg,
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              child: Text(
                '${i + 1}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: medalFg,
                ),
              ),
            ),
            const SizedBox(width: 9),
            MeluneArtwork(url: item.song.coverUrl, size: 40, radius: 9),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.label(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${item.count} 次',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: SizedBox(
                      height: 3.5,
                      child: ColoredBox(
                        color: ApplePalette.groupedCard(context),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: (item.count / maxCount).clamp(0.14, 1.0),
                          child: ColoredBox(color: accent.withValues(alpha: 0.75)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.play_fill,
              size: 13,
              color: ApplePalette.tertiaryLabel(context),
            ),
          ],
        ),
      ),
    );
  }

  String _formatMinutesPretty(int mins) {
    if (mins < 60) return '$mins 分钟';
    final h = mins ~/ 60;
    final m = mins % 60;
    return m > 0 ? '$h 小时 $m 分' : '$h 小时';
  }

  void _showLoginDevicesSheet(BuildContext context, MeluneAppState app) {
    showCompactSheet<void>(
      context: context,
      builder: (ctx) => _LoginDevicesSheet(app: app),
    );
  }
}

// ==================== GREEN DASHED AVERAGE LINE & GRID CUSTOM PAINTER ====================

class _ChartGridAndAvgPainter extends CustomPainter {
  const _ChartGridAndAvgPainter({
    required this.gridColor,
    required this.avgRatio,
    required this.avgColor,
  });

  final Color gridColor;
  final double avgRatio;
  final Color avgColor;

  void _drawDashedLine(Canvas canvas, Offset p1, Offset p2, Paint paint, double dash, double gap) {
    final total = (p2 - p1).distance;
    if (total <= 0) return;
    final dir = (p2 - p1) / total;
    double cur = 0;
    while (cur < total) {
      final end = math.min(cur + dash, total);
      canvas.drawLine(p1 + dir * cur, p1 + dir * end, paint);
      cur += dash + gap;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    // Top dashed line, middle dashed line, bottom solid hairline
    _drawDashedLine(canvas, Offset(0, 6), Offset(size.width, 6), gridPaint, 4, 4);
    _drawDashedLine(
      canvas,
      Offset(0, size.height * 0.5),
      Offset(size.width, size.height * 0.5),
      gridPaint,
      4,
      4,
    );
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      gridPaint,
    );

    // Green dashed average line
    if (avgRatio > 0) {
      final y = size.height - (size.height - 6) * avgRatio;
      final avgPaint = Paint()
        ..color = avgColor.withValues(alpha: 0.85)
        ..strokeWidth = 1.4;
      _drawDashedLine(canvas, Offset(0, y), Offset(size.width, y), avgPaint, 5, 4);
    }
  }

  @override
  bool shouldRepaint(covariant _ChartGridAndAvgPainter old) =>
      old.avgRatio != avgRatio || old.gridColor != gridColor || old.avgColor != avgColor;
}

// ==================== SHAREABLE THERMAL LISTENING RECEIPT MODAL ====================

enum _ReceiptPeriod { today, week, all }
enum _ReceiptPaperTheme { paper, noir }

Future<void> showListeningReceiptSheet(BuildContext context, MeluneAppState app) {
  return showCompactSheet<void>(
    context: context,
    builder: (ctx) => _ListeningReceiptSheet(app: app),
  );
}

class _ListeningReceiptSheet extends StatefulWidget {
  const _ListeningReceiptSheet({required this.app});
  final MeluneAppState app;

  @override
  State<_ListeningReceiptSheet> createState() => _ListeningReceiptSheetState();
}

class _ListeningReceiptSheetState extends State<_ListeningReceiptSheet> {
  final GlobalKey _receiptKey = GlobalKey();
  _ReceiptPeriod _period = _ReceiptPeriod.week;
  _ReceiptPaperTheme _theme = _ReceiptPaperTheme.paper;
  bool _saving = false;
  bool _sharing = false;

  Future<String?> _captureBase64Png() async {
    final boundary = _receiptKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final img = await boundary.toImage(pixelRatio: 3.0);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    return base64Encode(data.buffer.asUint8List());
  }

  Future<void> _saveToGallery() async {
    if (_saving) return;
    setState(() => _saving = true);
    MeluneNativeSystem.instance.haptic('medium');
    try {
      final b64 = await _captureBase64Png();
      if (b64 == null) return;
      final res = await MeluneNativeSystem.instance.saveBase64Image(
        base64Image: b64,
        fileName: 'MELUNE_Receipt_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      widget.app.showToast(res.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _shareReceipt() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    MeluneNativeSystem.instance.haptic('light');
    try {
      final b64 = await _captureBase64Png();
      if (b64 == null) return;
      final res = await MeluneNativeSystem.instance.shareImageFile(
        bytesBase64: b64,
        title: '我的弥音听歌小票 · MELUNE',
        text: '来自弥音 MELUNE 的专属听歌小票',
      );
      if (!res.ok && res.error.isNotEmpty) {
        widget.app.showToast(res.error);
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final isNoir = _theme == _ReceiptPaperTheme.noir;
    final paperBg = isNoir ? const Color(0xFF15171E) : const Color(0xFFFAF7F0);
    final outerBg = isNoir ? const Color(0xFF0A0B10) : const Color(0xFFE6E2D8);
    final ink = isNoir ? const Color(0xFFF5F4F0) : const Color(0xFF1B1A17);
    final muted = isNoir ? const Color(0x94F5F4F0) : const Color(0xFF6D685F);
    final ruleColor = isNoir ? const Color(0x30FFFFFF) : const Color(0x361B1A17);

    final topList = app.topPlayedSongs.take(7).toList();
    final fallbackRecent = topList.isEmpty
        ? app.recentPlays.take(6).map((s) => (song: s, count: 1)).toList()
        : topList;

    final int periodMins;
    final int periodPlays;
    final String periodHeader;
    switch (_period) {
      case _ReceiptPeriod.today:
        periodMins = (app.todayListenSeconds / 60).round();
        periodPlays = math.max(fallbackRecent.length, (periodMins / 3.5).round());
        periodHeader = 'TODAY · 今日听歌小票';
        break;
      case _ReceiptPeriod.week:
        final now = DateTime.now();
        var sec = 0;
        for (var d = 0; d < 7; d++) {
          final dt = now.subtract(Duration(days: d));
          final k =
              '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          sec += app.dailyListenSeconds[k] ?? 0;
        }
        periodMins = (sec / 60).round();
        periodPlays = math.max(app.totalPlayCount, fallbackRecent.length);
        periodHeader = 'LAST 7 DAYS · 本周听歌小票';
        break;
      case _ReceiptPeriod.all:
        periodMins = (app.totalListenSeconds / 60).round();
        periodPlays = app.totalPlayCount;
        periodHeader = 'ALL TIME · 常听精选小票';
        break;
    }

    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final orderNo = '${1000 + ((now.day * 73 + periodPlays * 17) % 8999)}';
    final hrs = periodMins ~/ 60;
    final rem = periodMins % 60;
    final durLabel = hrs > 0 ? '${hrs}H ${rem}M' : '$periodMins MIN';

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.90,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Row(
              children: [
                const MeluneBrandMark(size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '弥音听歌小票',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        '热敏纸排印 · 保存高清长图或系统分享',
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
                  size: 34,
                  iconSize: 15,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              child: Column(
                children: [
                  // 3 Periods × 2 Paper Themes Controls
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: AppleGlassSegmentBar<_ReceiptPeriod>(
                          value: _period,
                          onChanged: (v) {
                            MeluneNativeSystem.instance.haptic('selection');
                            setState(() => _period = v);
                          },
                          segments: const [
                            (_ReceiptPeriod.today, '今日'),
                            (_ReceiptPeriod.week, '本周'),
                            (_ReceiptPeriod.all, '常听'),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: AppleGlassSegmentBar<_ReceiptPaperTheme>(
                          value: _theme,
                          onChanged: (v) {
                            MeluneNativeSystem.instance.haptic('selection');
                            setState(() => _theme = v);
                          },
                          segments: const [
                            (_ReceiptPaperTheme.paper, '热敏白'),
                            (_ReceiptPaperTheme.noir, '深夜黑'),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Capturable Thermal Paper Receipt
                  RepaintBoundary(
                    key: _receiptKey,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: outerBg,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: CustomPaint(
                        painter: _SerratedPaperPainter(color: paperBg, isNoir: isNoir),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const MeluneBrandMark(size: 28),
                                  const SizedBox(width: 9),
                                  Text(
                                    'MELUNE RECEIPT',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.4,
                                      color: ink,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(
                                periodHeader,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                  color: muted,
                                ),
                              ),
                              const SizedBox(height: 12),
                              _ReceiptRule(color: ruleColor),
                              const SizedBox(height: 9),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'ORDER #$orderNo',
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: muted),
                                  ),
                                  Text(
                                    dateStr,
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: muted),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                      'LISTENER: ${(app.account?.nickname ?? 'MELUNE USER').toUpperCase()}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: muted),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'TOP: ${app.favoriteArtistName}',
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: muted),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 9),
                              _ReceiptRule(color: ruleColor, solid: true),
                              const SizedBox(height: 7),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 26,
                                    child: Text('NO.', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: muted)),
                                  ),
                                  Expanded(
                                    child: Text('TRACK / ARTIST', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: muted)),
                                  ),
                                  Text('PLAYS', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: muted)),
                                ],
                              ),
                              const SizedBox(height: 7),
                              _ReceiptRule(color: ruleColor),
                              const SizedBox(height: 8),
                              if (fallbackRecent.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 20),
                                  child: Text(
                                    '播放几首心爱曲目即可印制专属听歌小票',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12.5, color: muted),
                                  ),
                                )
                              else
                                for (var i = 0; i < fallbackRecent.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 5),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        SizedBox(
                                          width: 26,
                                          child: Text(
                                            '${i + 1}'.padLeft(2, '0'),
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: muted,
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                fallbackRecent[i].song.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                  color: ink,
                                                ),
                                              ),
                                              Text(
                                                fallbackRecent[i].song.artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 10.5, color: muted),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '${fallbackRecent[i].count}×',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: ink,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              const SizedBox(height: 8),
                              _ReceiptRule(color: ruleColor, solid: true),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'ITEM COUNT',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ink),
                                  ),
                                  Text(
                                    '$periodPlays TRACKS',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ink),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'LISTENING TIME',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ink),
                                  ),
                                  Text(
                                    durLabel,
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ink),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              _ReceiptRule(color: ruleColor),
                              const SizedBox(height: 14),
                              // Stylized Thermal Barcode
                              Center(
                                child: CustomPaint(
                                  size: const Size(210, 38),
                                  painter: _ReceiptBarcodePainter(
                                    seed: '$orderNo-$periodPlays-${fallbackRecent.firstOrNull?.song.title ?? 'melune'}',
                                    color: ink,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'THANK YOU FOR LISTENING',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.2,
                                  color: ink,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '弥音 MELUNE · 纯净无广告音乐播放器',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 10, color: muted),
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
          ),
          // Footer Buttons: Save to Gallery + Native Share
          Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              10,
              18,
              MediaQuery.paddingOf(context).bottom + 14,
            ),
            child: Row(
              children: [
                Expanded(
                  child: AppleGlassPillButton(
                    icon: CupertinoIcons.arrow_down_to_line,
                    label: _saving ? '保存中…' : '保存高清小票',
                    accentFill: true,
                    height: 44,
                    onTap: _saving ? () {} : _saveToGallery,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppleGlassPillButton(
                    icon: CupertinoIcons.share,
                    label: _sharing ? '准备中…' : '系统分享',
                    height: 44,
                    onTap: _sharing ? () {} : _shareReceipt,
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

class _ReceiptRule extends StatelessWidget {
  const _ReceiptRule({required this.color, this.solid = false});
  final Color color;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(double.infinity, 2),
      painter: _ReceiptRulePainter(color: color, solid: solid),
    );
  }
}

class _ReceiptRulePainter extends CustomPainter {
  const _ReceiptRulePainter({required this.color, required this.solid});
  final Color color;
  final bool solid;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = solid ? 1.3 : 1.0;
    if (solid) {
      canvas.drawLine(Offset(0, 1), Offset(size.width, 1), paint);
      return;
    }
    double x = 0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, 1), Offset(math.min(x + 5, size.width), 1), paint);
      x += 9;
    }
  }

  @override
  bool shouldRepaint(covariant _ReceiptRulePainter old) =>
      old.color != color || old.solid != solid;
}

class _SerratedPaperPainter extends CustomPainter {
  const _SerratedPaperPainter({required this.color, required this.isNoir});
  final Color color;
  final bool isNoir;

  @override
  void paint(Canvas canvas, Size size) {
    const toothW = 12.0;
    const toothH = 6.0;
    final path = Path()..moveTo(0, toothH);
    for (double x = 0; x < size.width; x += toothW) {
      path.lineTo(math.min(size.width, x + toothW / 2), 0);
      path.lineTo(math.min(size.width, x + toothW), toothH);
    }
    path.lineTo(size.width, size.height - toothH);
    for (double x = size.width; x > 0; x -= toothW) {
      path.lineTo(math.max(0, x - toothW / 2), size.height);
      path.lineTo(math.max(0, x - toothW), size.height - toothH);
    }
    path.close();

    canvas.drawShadow(
      path,
      isNoir ? const Color(0x99000000) : const Color(0x30000000),
      10,
      false,
    );
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SerratedPaperPainter old) =>
      old.color != color || old.isNoir != isNoir;
}

class _ReceiptBarcodePainter extends CustomPainter {
  const _ReceiptBarcodePainter({required this.seed, required this.color});
  final String seed;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    var hash = 2166136261;
    for (var i = 0; i < seed.length; i++) {
      hash ^= seed.codeUnitAt(i);
      hash = (hash * 16777619) & 0x7FFFFFFF;
    }
    final paint = Paint()..color = color;
    double x = 0;
    var idx = 0;
    while (x < size.width - 2) {
      hash ^= (hash << 13) & 0x7FFFFFFF;
      hash ^= (hash >> 17);
      hash ^= (hash << 5) & 0x7FFFFFFF;
      final bar = ((hash.abs() + idx) % 3) * 1.1 + 1.2;
      final gap = (((hash >> 2).abs() + idx) % 2) * 1.2 + 1.6;
      if (x + bar <= size.width) {
        canvas.drawRect(Rect.fromLTWH(x, 0, bar, size.height), paint);
      }
      x += bar + gap;
      idx++;
    }
  }

  @override
  bool shouldRepaint(covariant _ReceiptBarcodePainter old) =>
      old.seed != seed || old.color != color;
}

// ==================== LOGIN DEVICES SUB-SHEET ====================

class _LoginDevicesSheet extends StatefulWidget {
  const _LoginDevicesSheet({required this.app});
  final MeluneAppState app;

  @override
  State<_LoginDevicesSheet> createState() => _LoginDevicesSheetState();
}

class _LoginDevicesSheetState extends State<_LoginDevicesSheet> {
  List<LoginDeviceItem> _devices = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await KugouApi.instance.getLoginDevices();
    if (!mounted) return;
    setState(() {
      _devices = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppleGlassSheetSurface(
      maxHeightFactor: 0.72,
      child: Column(
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Row(
              children: [
                Text(
                  '登录设备管理',
                  style: TextStyle(
                    fontSize: 18.5,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
                const Spacer(),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.xmark,
                  size: 34,
                  iconSize: 15,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? Center(
                    child: Text(
                      '正在获取登录设备列表…',
                      style: TextStyle(fontSize: 13.5, color: ApplePalette.secondaryLabel(context)),
                    ),
                  )
                : _devices.isEmpty
                    ? Center(
                        child: Text(
                          '暂未获取到其他在线设备',
                          style: TextStyle(fontSize: 13.5, color: ApplePalette.secondaryLabel(context)),
                        ),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          18,
                          4,
                          18,
                          MediaQuery.paddingOf(context).bottom + 24,
                        ),
                        itemCount: _devices.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final d = _devices[i];
                          return Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: ApplePalette.groupedCard(context),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: ApplePalette.cardBorder(context)),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  CupertinoIcons.device_phone_portrait,
                                  size: 22,
                                  color: d.isCurrent
                                      ? ApplePalette.accent(context)
                                      : ApplePalette.secondaryLabel(context),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${d.name}${d.isCurrent ? '（本机）' : ''}',
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: ApplePalette.label(context),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        [
                                          d.app,
                                          if (d.location.isNotEmpty) d.location,
                                          if (d.lastTime.isNotEmpty) d.lastTime,
                                        ].join(' · '),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: ApplePalette.secondaryLabel(context),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!d.isCurrent)
                                  AppleGlassPillButton(
                                    label: '下线',
                                    height: 30,
                                    horizontalPadding: 11,
                                    fontSize: 11.5,
                                    onTap: () async {
                                      final res = await KugouApi.instance.kickLoginDevice(d);
                                      widget.app.showToast(res.message);
                                      if (res.ok) await _load();
                                    },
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

// ==================== SMALL HELPER WIDGETS ====================

class _HeroMetricCell extends StatelessWidget {
  const _HeroMetricCell({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: ApplePalette.label(context),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _SocialMeta extends StatelessWidget {
  const _SocialMeta(this.label, this.count);
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$count',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: ApplePalette.label(context),
          ),
        ),
        const SizedBox(width: 3),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: ApplePalette.secondaryLabel(context),
          ),
        ),
      ],
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.value,
    required this.label,
    required this.icon,
    required this.iconColor,
  });

  final String value;
  final String label;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: ApplePalette.label(context),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 11.5, color: iconColor),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
