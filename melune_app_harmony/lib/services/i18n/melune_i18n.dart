import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:melune_v3/state/melune_app_state.dart';

/// Zero-dependency real-time 3-language engine for MELUNE (`简体中文 / 繁體中文 / English`):
/// - Resolves `system | zh-CN | zh-TW | en` cleanly to Flutter `Locale` for `PrismApp`.
/// - Instant hot-switch across Mobile, Tablet, Car, TV & PC with zero restart required!
abstract final class MeluneI18n {
  static Locale? resolveLocale(String pref) {
    switch (pref) {
      case 'zh-CN':
        return const Locale('zh', 'CN');
      case 'zh-TW':
        return const Locale('zh', 'TW');
      case 'en':
        return const Locale('en', 'US');
      default:
        return null; // follow OS locale
    }
  }

  static String effectiveCode(String pref, [Locale? activeLocale]) {
    if (pref == 'zh-CN' || pref == 'zh-TW' || pref == 'en') return pref;
    final loc = activeLocale ?? ui.PlatformDispatcher.instance.locale;
    final lang = loc.languageCode.toLowerCase();
    if (lang == 'en') return 'en';
    if (lang == 'zh') {
      final script = (loc.scriptCode ?? '').toLowerCase();
      final country = (loc.countryCode ?? '').toUpperCase();
      if (script == 'hant' ||
          country == 'TW' ||
          country == 'HK' ||
          country == 'MO') {
        return 'zh-TW';
      }
      return 'zh-CN';
    }
    return 'zh-CN';
  }

  static String tr(String pref, String key, {Locale? locale, String? fallback}) {
    final code = effectiveCode(pref, locale);
    final entry = _dict[key];
    if (entry != null) {
      return switch (code) {
        'en' => entry.$3,
        'zh-TW' => entry.$2,
        _ => entry.$1,
      };
    }
    return fallback ?? key;
  }

  /// Tuple: (zh-CN, zh-TW, en)
  static const Map<String, (String, String, String)> _dict = {
    // Brand & Common
    'app.name': ('弥音', '彌音', 'MELUNE'),
    'app.fullName': ('弥音 · MELUNE', '彌音 · MELUNE', 'MELUNE'),
    'app.tvName': ('弥音 TV', '彌音 TV', 'MELUNE TV'),
    'app.carName': ('弥音车机', '彌音車機', 'MELUNE Car'),
    'app.slogan': ('音乐终会停止，余音却可以绵延。', '音樂終會停止，餘音卻可以綿延。', 'Music fades, yet the echo lingers.'),
    'common.refresh': ('刷新', '重新整理', 'Refresh'),
    'common.syncing': ('同步中…', '同步中…', 'Syncing…'),
    'common.cancel': ('取消', '取消', 'Cancel'),
    'common.confirm': ('确定', '確定', 'Confirm'),
    'common.create': ('创建', '建立', 'Create'),
    'common.close': ('关闭', '關閉', 'Close'),
    'common.back': ('返回', '返回', 'Back'),
    'common.clear': ('清空', '清空', 'Clear'),
    'common.all': ('全部', '全部', 'All'),
    'common.playAll': ('播放全部', '播放全部', 'Play All'),
    'common.shuffle': ('随机播放', '隨機播放', 'Shuffle'),
    'common.playNow': ('立即播放', '立即播放', 'Play Now'),
    'common.viewAll': ('查看全部', '查看全部', 'View All'),
    'common.waitingPlay': ('弥音 · 等待播放', '彌音 · 等待播放', 'MELUNE · Ready to Play'),
    'common.tapToPlay': ('点击曲目开始高解析聆听', '點擊曲目開始高解析聆聽', 'Pick a track to start listening'),
    'common.login': ('登录酷狗', '登入酷狗', 'Sign In'),
    'common.loginAccount': ('登录酷狗账号', '登入酷狗帳號', 'Sign In'),

    // Primary Navigation
    'nav.home': ('主页', '首頁', 'Home'),
    'nav.discover': ('发现', '探索', 'Discover'),
    'nav.library': ('资料库', '資料庫', 'Library'),
    'nav.search': ('搜索', '搜尋', 'Search'),
    'nav.radio': ('漫游电台', '漫遊電台', 'Radio'),
    'nav.daily': ('每日推荐', '每日推薦', 'Daily Mix'),
    'nav.rankings': ('排行榜', '排行榜', 'Charts'),
    'nav.newSongs': ('新歌速递', '新歌速遞', 'New Releases'),
    'nav.local': ('本地音乐', '本機音樂', 'Local Music'),
    'nav.cloud': ('音乐云盘', '音樂雲端', 'Cloud Disk'),
    'nav.recent': ('最近播放', '最近播放', 'Recent'),
    'nav.replay': ('听歌档案', '聽歌檔案', 'Replay'),
    'nav.connect': ('弥音接力', '彌音接力', 'Connect'),
    'nav.plugins': ('扩展插件', '擴充外掛', 'Extensions'),
    'nav.settings': ('偏好设置', '偏好設定', 'Settings'),
    'nav.nowPlaying': ('正在播放', '正在播放', 'Now Playing'),
    'nav.drivingLyrics': ('驾驶歌词', '駕駛歌詞', 'Lyrics'),

    // PC Sidebar Sections & Inspector
    'pc.secDiscover': ('发现音乐', '探索音樂', 'Discover'),
    'pc.secMyMusic': ('我的音乐', '我的音樂', 'My Music'),
    'pc.secConnect': ('多端互联', '多端互聯', 'Continuity'),
    'pc.playlists': ('歌单', '歌單', 'Playlists'),
    'pc.created': ('自建', '自建', 'Created'),
    'pc.collected': ('收藏', '收藏', 'Saved'),
    'pc.myFavorites': ('我喜欢的音乐', '我喜歡的音樂', 'Favorites'),
    'pc.searchPlaceholder': ('搜索歌曲、歌手、专辑或歌单… (Ctrl+F)', '搜尋歌曲、歌手、專輯或歌單… (Ctrl+F)', 'Search songs, artists, albums… (Ctrl+F)'),
    'pc.tabLyrics': ('歌词', '歌詞', 'Lyrics'),
    'pc.tabQueue': ('待播', '待播', 'Up Next'),
    'pc.tabComments': ('评论', '評論', 'Comments'),
    'pc.tabSimilar': ('相似', '相似', 'Similar'),
    'pc.refreshRecs': ('刷新推荐', '更新推薦', 'Refresh'),
    'pc.personalStation': ('私人漫游电台', '私人漫遊電台', 'Personal Station'),
    'pc.officialCharts': ('官方排行榜', '官方排行榜', 'Official Charts'),
    'pc.exitStage': ('退出舞台', '退出舞台', 'Exit Stage'),
    'pc.floatingLyricShort': ('词', '詞', 'CC'),
    'pc.greetingMorning': ('早上好', '早安', 'Good Morning'),
    'pc.greetingAfternoon': ('下午好', '午安', 'Good Afternoon'),
    'pc.greetingEvening': ('晚上好', '晚安', 'Good Evening'),

    // Unified Native Landscape / Fullscreen Stage Styles (NO "封面视界"!)
    'stage.split': ('双栏', '雙欄', 'Split'),
    'stage.lyricsCenter': ('纯歌词', '純歌詞', 'Lyrics'),
    'stage.vinyl': ('黑胶', '黑膠', 'Vinyl'),
    'stage.coverFlow': ('3D 画廊', '3D 畫廊', '3D Flow'),
    'stage.standbyClock': ('时钟', '時鐘', 'Clock'),
    'stage.galleryWall': ('画墙', '畫牆', 'Gallery'),
    'stage.portrait': ('竖屏', '直屏', 'Portrait'),
    'stage.queue': ('队列', '佇列', 'Queue'),
    'stage.flipClock': ('机械翻页', '機械翻頁', 'Flip'),
    'stage.auroraClock': ('极光数字', '極光數字', 'StandBy'),

    // Personal Center & 5 Settings Categories
    'center.archive': ('档案', '檔案', 'Archive'),
    'center.plugins': ('插件', '外掛', 'Plugins'),
    'center.settings': ('设置', '設定', 'Settings'),
    'settings.catAppearance': ('外观', '外觀', 'Appearance'),
    'settings.catAudio': ('音频', '音訊', 'Audio'),
    'settings.catLyrics': ('歌词', '歌詞', 'Lyrics'),
    'settings.catSystem': ('系统', '系統', 'System'),
    'settings.catAbout': ('关于', '關於', 'About'),
    'settings.languageTitle': ('界面语言', '介面語言', 'App Language'),
    'settings.languageSub': ('选择软件界面显示语言（立即生效，无需重启）', '選擇軟體介面顯示語言（立即生效，無需重啟）', 'Choose interface language (applies immediately)'),
    'settings.langSystem': ('跟随系统', '跟隨系統', 'System'),
    'settings.themeTitle': ('外观模式', '外觀模式', 'Theme Mode'),
    'settings.themeSystem': ('跟随系统', '跟隨系統', 'Auto'),
    'settings.themeLight': ('浅色', '淺色', 'Light'),
    'settings.themeDark': ('深色', '深色', 'Dark'),
    'settings.accentTitle': ('主题强调色', '主題強調色', 'Accent Color'),
    'settings.aboutContributorsTitle': ('开源共建 · Open Source', '開源共建 · Open Source', 'Open Source Community'),
    'settings.aboutContributorsBody': (
      '感谢每一位提交 Issue、反馈建议与贡献代码的社区成员，欢迎共同建设纯净优雅的弥音开源生态。',
      '感謝每一位提交 Issue、回饋建議與貢獻程式碼的社群成員，歡迎共同建設純淨優雅的彌音開源生態。',
      'Thank you to every community member who submits issues, feedback, and pull requests to build MELUNE together.',
    ),
    'settings.goodFirstIssue': ('新手任务', '新手任務', 'Good First Issues'),
    'settings.contributorsList': ('贡献者榜', '貢獻者榜', 'Contributors'),
    'settings.githubStar': ('Star 开源', 'Star 開源', 'GitHub Star'),
    'settings.website': ('官方网站', '官方網站', 'Website'),
    'settings.pluginRepo': ('插件源', '外掛源', 'Plugins'),

    // Connect 2.0 Remote Hub
    'connect.title': ('弥音接力', '彌音接力', 'MELUNE Connect'),
    'connect.pushToRemote': ('推送到它播', '推送到它播', 'Hand Off'),
    'connect.pullToLocal': ('拉取回本机', '拉取回本機', 'Pull Here'),
    'connect.nearbyDevices': ('附近弥音设备', '附近彌音裝置', 'Nearby MELUNE Devices'),
    'connect.scanning': ('正在扫描同一 Wi-Fi 下的弥音设备…', '正在掃描同一 Wi-Fi 下的彌音裝置…', 'Scanning Wi-Fi for MELUNE devices…'),
    'connect.scanQr': ('扫码配对设备', '掃碼配對裝置', 'Scan QR'),
    'connect.hostQrNas': ('本机码与 NAS', '本機碼與 NAS', 'My QR & NAS'),
    'connect.dlnaRow': ('DLNA 无线投屏（电视 / 音箱）', 'DLNA 無線投屏（電視 / 音箱）', 'DLNA Cast (TV / Speaker)'),
    'connect.remoteVolume': ('远端音量', '遠端音量', 'Remote Volume'),

    // Audio FX
    'audioFx.title': ('音效与音质', '音效與音質', 'Audio & EQ'),
    'audioFx.songFx': ('歌曲音效', '歌曲音效', 'Song FX'),
    'audioFx.spatial': ('空间音效', '空間音效', 'Spatial'),
    'audioFx.transitions': ('响度过渡', '響度過渡', 'Loudness'),
    'audioFx.eq': ('均衡器', '等化器', 'Equalizer'),
  };
}

extension MeluneI18nContext on BuildContext {
  String tr(String key, [String? fallback]) {
    final app = MeluneAppScope.maybeOf(this);
    final locale = Localizations.maybeLocaleOf(this);
    return MeluneI18n.tr(
      app?.appLanguage ?? 'system',
      key,
      locale: locale,
      fallback: fallback,
    );
  }
}
