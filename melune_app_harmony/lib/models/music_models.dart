import 'package:flutter/foundation.dart';

enum GlassPreset {
  off('off', '关闭'),
  frosted('frosted', '柔雾磨砂'),
  liquid('liquid', '液态玻璃'),
  crystal('crystal', '晶透水滴');

  const GlassPreset(this.id, this.label);
  final String id;
  final String label;

  static GlassPreset fromId(String? raw) {
    return GlassPreset.values.firstWhere(
      (g) => g.id == raw,
      orElse: () => GlassPreset.crystal,
    );
  }
}

enum KeepScreenOnMode {
  off('off', '关闭'),
  lyrics('lyrics', '仅歌词页'),
  both('both', '播放与歌词');

  const KeepScreenOnMode(this.id, this.label);
  final String id;
  final String label;

  static KeepScreenOnMode fromId(String? raw) {
    return KeepScreenOnMode.values.firstWhere(
      (m) => m.id == raw,
      orElse: () => KeepScreenOnMode.lyrics,
    );
  }
}

enum AccentPreference {
  dynamicAlbum('dynamic-album', '专辑动态取色'),
  moonlitIndigo('moonlit-indigo', '弥音静谧蓝'),
  appleRed('apple-red', '经典苹果红'),
  monochrome('monochrome', '极简黑白');

  const AccentPreference(this.id, this.label);
  final String id;
  final String label;

  static AccentPreference fromId(String? raw) {
    return AccentPreference.values.firstWhere(
      (a) => a.id == raw,
      orElse: () => AccentPreference.dynamicAlbum,
    );
  }
}

enum PlaylistSortMode {
  defaultOrder('default', '默认顺序'),
  newest('newest', '最新添加'),
  oldest('oldest', '最早添加'),
  title('title', '按歌名'),
  artist('artist', '按歌手');

  const PlaylistSortMode(this.id, this.label);
  final String id;
  final String label;

  static PlaylistSortMode fromId(String? raw) {
    return PlaylistSortMode.values.firstWhere(
      (m) => m.id == raw,
      orElse: () => PlaylistSortMode.defaultOrder,
    );
  }
}

@immutable
class SongArtistRef {
  const SongArtistRef({required this.id, required this.name});
  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};

  factory SongArtistRef.fromJson(Map<String, dynamic> j) => SongArtistRef(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
  );
}

enum AudioQuality {
  standard('128', '标准 128k', '128'),
  high320('320', '高品 320k', '320'),
  flac('flac', '无损 FLAC', 'flac'),
  hiRes('high', 'Hi-Res 母带', 'high');

  const AudioQuality(this.id, this.label, this.apiValue);
  final String id;
  final String label;
  final String apiValue;

  static AudioQuality fromId(String? raw) {
    return AudioQuality.values.firstWhere(
      (q) => q.id == raw || q.apiValue == raw,
      orElse: () => AudioQuality.flac,
    );
  }
}

enum PlayMode {
  sequence('sequence', '顺序播放'),
  shuffle('shuffle', '随机播放'),
  repeatOne('repeat-one', '单曲循环');

  const PlayMode(this.id, this.label);
  final String id;
  final String label;

  PlayMode get next => switch (this) {
    PlayMode.sequence => PlayMode.shuffle,
    PlayMode.shuffle => PlayMode.repeatOne,
    PlayMode.repeatOne => PlayMode.sequence,
  };

  static PlayMode fromId(String? raw) {
    return PlayMode.values.firstWhere(
      (m) => m.id == raw,
      orElse: () => PlayMode.sequence,
    );
  }
}

@immutable
class EqPresetDef {
  const EqPresetDef({
    required this.id,
    required this.label,
    required this.bands,
  });

  final String id;
  final String label;
  final List<double> bands;
}

const kEqBandLabels = <String>[
  '31',
  '62',
  '125',
  '250',
  '500',
  '1k',
  '2k',
  '4k',
  '8k',
  '16k',
];

const kEqPresets = <EqPresetDef>[
  EqPresetDef(id: 'flat', label: '原声直出', bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqPresetDef(id: 'pop', label: '流行现场', bands: [-1.0, 1.5, 3.0, 2.5, 0.5, -0.5, 1.0, 2.5, 3.0, 2.0]),
  EqPresetDef(id: 'rock', label: '摇滚张力', bands: [3.5, 2.5, 1.0, -1.0, -0.5, 1.5, 3.0, 3.5, 3.5, 2.5]),
  EqPresetDef(id: 'classical', label: '古典大厅', bands: [2.5, 2.0, 1.0, 0.0, -0.5, -0.5, 0.5, 2.0, 3.0, 3.5]),
  EqPresetDef(id: 'jazz', label: '午夜爵士', bands: [2.0, 1.5, 0.5, 1.5, -1.0, -0.5, 1.0, 2.0, 2.5, 2.0]),
  EqPresetDef(id: 'vocal', label: '清澈人声', bands: [-2.0, -1.0, 0.0, 2.0, 3.5, 3.5, 2.0, 0.5, -0.5, -1.0]),
  EqPresetDef(id: 'bass', label: '澎湃低音', bands: [5.0, 4.5, 3.5, 1.5, 0.0, -0.5, 0.0, 0.5, 1.0, 1.0]),
  EqPresetDef(id: 'electronic', label: '电音脉冲', bands: [4.0, 3.0, 1.0, 0.0, -1.5, 1.0, 2.5, 3.5, 4.0, 3.5]),
  EqPresetDef(id: 'late-night', label: '深夜轻柔', bands: [1.5, 1.0, 0.5, 0.0, -0.5, -1.0, -1.5, -1.5, -2.0, -2.5]),
];

@immutable
class Song {
  const Song({
    required this.id,
    required this.hash,
    required this.title,
    required this.artist,
    this.artists = const [],
    this.album = '',
    this.durationSec = 0,
    this.coverUrl = '',
    this.hash320,
    this.hashFlac,
    this.hashHigh,
    this.mixSongId,
    this.fileId,
    this.addedAt,
    this.albumId,
    this.authorId,
    this.isVip = false,
    this.isGray = false,
    this.isCloud = false,
    this.localUri,
    this.relativePath,
    this.folder,
    this.fileFormat,
    this.sourcePluginId,
    this.sourcePlatform,
    this.resolvedUrl,
    this.streamHeaders,
    this.isLiveStream = false,
    this.extra,
  });

  final String id;
  final String hash;
  final String title;
  final String artist;
  final List<SongArtistRef> artists;
  final String album;
  final int durationSec;
  final String coverUrl;
  final String? hash320;
  final String? hashFlac;
  final String? hashHigh;
  final int? mixSongId;
  final int? fileId;
  final int? addedAt;
  final String? albumId;
  final String? authorId;
  final bool isVip;
  final bool isGray;
  final bool isCloud;
  final String? localUri;
  final String? relativePath;
  final String? folder;
  final String? fileFormat;
  final String? sourcePluginId;
  final String? sourcePlatform;
  final String? resolvedUrl;
  final Map<String, String>? streamHeaders;
  final bool isLiveStream;
  final Map<String, dynamic>? extra;

  bool get isLocal => (localUri ?? '').isNotEmpty;
  bool get isPluginSource => (sourcePluginId ?? '').isNotEmpty;

  /// All non-empty hashes on this track (128 / 320 / flac / high) lowercased.
  List<String> get allHashesLower {
    final out = <String>[];
    for (final h in [hash, hash320, hashFlac, hashHigh]) {
      final s = (h ?? '').trim().toLowerCase();
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }
    return out;
  }

  /// Normalized `title|artist` comparison key for cross-hash favorite matching.
  String get normalizedMatchKey {
    final t = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final a = artist.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (t.isEmpty) return '';
    return '$t|$a';
  }

  /// Parsed list of individual artist refs (falls back to splitting `artist` string).
  List<SongArtistRef> get resolvedArtists {
    if (artists.isNotEmpty) return artists;
    final parts = artist
        .split(RegExp(r'\s*[/、,&，]\s*'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e != '未知歌手')
        .toList();
    if (parts.isEmpty) return const [];
    return [
      for (var i = 0; i < parts.length; i++)
        SongArtistRef(
          id: i == 0 ? (authorId ?? '') : '',
          name: parts[i],
        ),
    ];
  }

  List<AudioQuality> get availableQualities {
    if (isLocal || isCloud || isPluginSource) return AudioQuality.values;
    final out = <AudioQuality>[AudioQuality.standard];
    if ((hash320 ?? '').isNotEmpty) out.add(AudioQuality.high320);
    if ((hashFlac ?? '').isNotEmpty) out.add(AudioQuality.flac);
    if ((hashHigh ?? '').isNotEmpty) out.add(AudioQuality.hiRes);
    return out;
  }

  String get bestQualityBadge {
    if (isLiveStream) return 'LIVE';
    if ((fileFormat ?? '').isNotEmpty) return fileFormat!.toUpperCase();
    if ((hashHigh ?? '').isNotEmpty) return 'Hi-Res';
    if ((hashFlac ?? '').isNotEmpty) return 'FLAC';
    if ((hash320 ?? '').isNotEmpty) return '320K';
    return '128K';
  }

  String hashForQuality(AudioQuality q) {
    switch (q) {
      case AudioQuality.hiRes:
        return (hashHigh?.isNotEmpty == true)
            ? hashHigh!
            : (hashFlac?.isNotEmpty == true)
                ? hashFlac!
                : (hash320?.isNotEmpty == true ? hash320! : hash);
      case AudioQuality.flac:
        return (hashFlac?.isNotEmpty == true)
            ? hashFlac!
            : (hash320?.isNotEmpty == true ? hash320! : hash);
      case AudioQuality.high320:
        return (hash320?.isNotEmpty == true) ? hash320! : hash;
      case AudioQuality.standard:
        return hash;
    }
  }

  /// Returns ONLY the exact tier hash without falling back to a lower bitrate hash.
  /// Empty string means caller should resolve higher tiers via `/v6/priv_url`.
  String exactHashForQuality(AudioQuality q) {
    switch (q) {
      case AudioQuality.hiRes:
        return (hashHigh ?? '').trim();
      case AudioQuality.flac:
        return (hashFlac ?? '').trim();
      case AudioQuality.high320:
        return (hash320 ?? '').trim();
      case AudioQuality.standard:
        return hash.trim();
    }
  }

  String get hdCoverUrl {
    if (coverUrl.isEmpty) return '';
    return coverUrl
        .replaceAll('{size}', '720')
        .replaceAll('/240/', '/720/')
        .replaceAll('/400/', '/720/')
        .replaceAll('/480/', '/720/');
  }

  Song copyWith({
    String? hash,
    String? title,
    String? artist,
    List<SongArtistRef>? artists,
    String? album,
    int? durationSec,
    String? coverUrl,
    int? fileId,
    int? addedAt,
    String? albumId,
    String? authorId,
    String? resolvedUrl,
    Map<String, String>? streamHeaders,
    String? sourcePlatform,
  }) => Song(
    id: id,
    hash: hash ?? this.hash,
    title: title ?? this.title,
    artist: artist ?? this.artist,
    artists: artists ?? this.artists,
    album: album ?? this.album,
    durationSec: durationSec ?? this.durationSec,
    coverUrl: coverUrl ?? this.coverUrl,
    hash320: hash320,
    hashFlac: hashFlac,
    hashHigh: hashHigh,
    mixSongId: mixSongId,
    fileId: fileId ?? this.fileId,
    addedAt: addedAt ?? this.addedAt,
    albumId: albumId ?? this.albumId,
    authorId: authorId ?? this.authorId,
    isVip: isVip,
    isGray: isGray,
    isCloud: isCloud,
    localUri: localUri,
    relativePath: relativePath,
    folder: folder,
    fileFormat: fileFormat,
    sourcePluginId: sourcePluginId,
    sourcePlatform: sourcePlatform ?? this.sourcePlatform,
    resolvedUrl: resolvedUrl ?? this.resolvedUrl,
    streamHeaders: streamHeaders ?? this.streamHeaders,
    isLiveStream: isLiveStream,
    extra: extra,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'hash': hash,
    'title': title,
    'artist': artist,
    if (artists.isNotEmpty) 'artists': artists.map((a) => a.toJson()).toList(),
    'album': album,
    'durationSec': durationSec,
    'duration': durationSec,
    'coverUrl': coverUrl,
    'hash320': hash320,
    'hashFlac': hashFlac,
    'hashHigh': hashHigh,
    'mixSongId': mixSongId,
    'fileId': fileId,
    if (addedAt != null) 'addedAt': addedAt,
    'albumId': albumId,
    'authorId': authorId,
    'isVip': isVip,
    'isGray': isGray,
    'isCloud': isCloud,
    if (localUri != null) 'localUri': localUri,
    if (relativePath != null) 'relativePath': relativePath,
    if (folder != null) 'folder': folder,
    if (fileFormat != null) 'fileFormat': fileFormat,
    if (sourcePluginId != null) 'sourcePluginId': sourcePluginId,
    if (sourcePlatform != null) 'sourcePlatform': sourcePlatform,
    if (resolvedUrl != null) 'resolvedUrl': resolvedUrl,
    if (streamHeaders != null) 'streamHeaders': streamHeaders,
    if (isLiveStream) 'isLiveStream': true,
    if (extra != null) 'extra': extra,
  };

  factory Song.fromJson(Map<String, dynamic> j) => Song(
    id: (j['id'] ?? '').toString(),
    hash: (j['hash'] ?? '').toString(),
    title: (j['title'] ?? '未知歌曲').toString(),
    artist: (j['artist'] ?? '未知歌手').toString(),
    artists: j['artists'] is List
        ? (j['artists'] as List)
            .whereType<Map>()
            .map((m) => SongArtistRef.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : const [],
    album: (j['album'] ?? '').toString(),
    durationSec: (j['durationSec'] as num?)?.toInt() ?? (j['duration'] as num?)?.toInt() ?? 0,
    coverUrl: (j['coverUrl'] ?? '').toString(),
    hash320: j['hash320']?.toString(),
    hashFlac: j['hashFlac']?.toString(),
    hashHigh: j['hashHigh']?.toString(),
    mixSongId: (j['mixSongId'] as num?)?.toInt(),
    fileId: (j['fileId'] as num?)?.toInt(),
    addedAt: (j['addedAt'] as num?)?.toInt(),
    albumId: j['albumId']?.toString(),
    authorId: j['authorId']?.toString(),
    isVip: j['isVip'] == true,
    isGray: j['isGray'] == true,
    isCloud: j['isCloud'] == true,
    localUri: j['localUri']?.toString(),
    relativePath: j['relativePath']?.toString(),
    folder: j['folder']?.toString(),
    fileFormat: j['fileFormat']?.toString(),
    sourcePluginId: j['sourcePluginId']?.toString(),
    sourcePlatform: j['sourcePlatform']?.toString(),
    resolvedUrl: j['resolvedUrl']?.toString(),
    streamHeaders: j['streamHeaders'] is Map
        ? (j['streamHeaders'] as Map).map((k, v) => MapEntry('$k', '$v'))
        : null,
    isLiveStream: j['isLiveStream'] == true,
    extra: j['extra'] is Map ? Map<String, dynamic>.from(j['extra'] as Map) : null,
  );
}

@immutable
class FmStationItem {
  const FmStationItem({
    required this.id,
    required this.name,
    this.subtitle = '',
    this.coverUrl = '',
    this.category = '精选',
    this.mode = 'normal',
    this.fmType = 2,
  });

  final String id;
  final String name;
  final String subtitle;
  final String coverUrl;
  final String category;
  final String mode;
  final int fmType;
}

@immutable
class SongClimaxRange {
  const SongClimaxRange({required this.startMs, required this.endMs});
  final int startMs;
  final int endMs;
}

@immutable
class PlaylistSummary {
  const PlaylistSummary({
    required this.id,
    required this.name,
    this.globalCollectionId = '',
    this.listId,
    this.coverUrl = '',
    this.songCount = 0,
    this.creator = '',
    this.intro = '',
    this.isFavorite = false,
    this.isCollected = false,
    this.isPrivate = false,
    this.isLocalCustom = false,
    this.createGid = '',
    this.totalVer = 0,
  });

  final String id;
  final String name;
  final String globalCollectionId;
  final int? listId;
  final String coverUrl;
  final int songCount;
  final String creator;
  final String intro;
  final bool isFavorite;
  final bool isCollected;
  final bool isPrivate;
  final bool isLocalCustom;
  final String createGid;
  final int totalVer;
}

@immutable
class RankChartSummary {
  const RankChartSummary({
    required this.rankId,
    required this.name,
    this.intro = '',
    this.updateFrequency = '',
    this.coverUrl = '',
    this.zone = '热门榜',
    this.previewSongs = const [],
    this.platform = 'kugou',
  });

  final int rankId;
  final String name;
  final String intro;
  final String updateFrequency;
  final String coverUrl;
  final String zone;
  final List<String> previewSongs;

  /// 榜单归属平台：kugou / netease / qq / kuwo。详情页与取曲都按它分流。
  final String platform;

  RankChartSummary copyWith({
    String? intro,
    String? updateFrequency,
    String? coverUrl,
    String? zone,
    List<String>? previewSongs,
  }) {
    return RankChartSummary(
      rankId: rankId,
      name: name,
      intro: intro ?? this.intro,
      updateFrequency: updateFrequency ?? this.updateFrequency,
      coverUrl: coverUrl ?? this.coverUrl,
      zone: zone ?? this.zone,
      previewSongs: previewSongs ?? this.previewSongs,
      platform: platform,
    );
  }

  Map<String, dynamic> toJson() => {
    'rankId': rankId,
    'name': name,
    'intro': intro,
    'freq': updateFrequency,
    'cover': coverUrl,
    'zone': zone,
    'preview': previewSongs,
    'platform': platform,
  };

  factory RankChartSummary.fromJson(Map<String, dynamic> j) =>
      RankChartSummary(
        rankId: (j['rankId'] as num?)?.toInt() ?? 0,
        name: (j['name'] ?? '').toString(),
        intro: (j['intro'] ?? '').toString(),
        updateFrequency: (j['freq'] ?? '').toString(),
        coverUrl: (j['cover'] ?? '').toString(),
        zone: (j['zone'] ?? '热门榜').toString(),
        previewSongs: (j['preview'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        platform: (j['platform'] ?? 'kugou').toString(),
      );
}

@immutable
class ArtistSummary {
  const ArtistSummary({
    required this.authorId,
    required this.name,
    this.avatarUrl = '',
    this.songCount = 0,
    this.albumCount = 0,
    this.fansCount = 0,
    this.intro = '',
    this.birthday = '',
    this.isFollowed = false,
  });

  final String authorId;
  final String name;
  final String avatarUrl;
  final int songCount;
  final int albumCount;
  final int fansCount;
  final String intro;
  final String birthday;
  final bool isFollowed;
}

@immutable
class AlbumSummary {
  const AlbumSummary({
    required this.albumId,
    required this.name,
    this.artist = '',
    this.authorId = '',
    this.coverUrl = '',
    this.publishDate = '',
    this.language = '',
    this.intro = '',
  });

  final String albumId;
  final String name;
  final String artist;
  final String authorId;
  final String coverUrl;
  final String publishDate;
  final String language;
  final String intro;
}

@immutable
class LyricWord {
  const LyricWord({
    required this.startMs,
    required this.durationMs,
    required this.text,
  });

  final int startMs;
  final int durationMs;
  final String text;

  int get endMs => startMs + durationMs;
}

@immutable
class LyricLine {
  const LyricLine({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.translation,
    this.romanization,
    this.words,
  });

  final int startMs;
  final int endMs;
  final String text;
  final String? translation;
  final String? romanization;
  final List<LyricWord>? words;

  bool get hasWords => words != null && words!.isNotEmpty;
}

@immutable
class ParsedLyrics {
  const ParsedLyrics({
    required this.lines,
    this.isWordByWord = false,
    this.hasTranslation = false,
    this.hasRomanization = false,
    this.sourceLabel = '酷狗原版',
  });

  static const empty = ParsedLyrics(lines: []);

  final List<LyricLine> lines;
  final bool isWordByWord;
  final bool hasTranslation;
  final bool hasRomanization;
  final String sourceLabel;
}

@immutable
class SongComment {
  const SongComment({
    required this.id,
    required this.userName,
    required this.content,
    this.tid = '',
    this.specialId = '',
    this.avatarUrl = '',
    this.likeCount = 0,
    this.liked = false,
    this.replyCount = 0,
    this.replyToUser = '',
    this.location = '',
    this.isVip = false,
    this.timeLabel = '',
    this.isHot = false,
  });

  final String id;
  final String tid;
  final String specialId;
  final String userName;
  final String content;
  final String avatarUrl;
  final int likeCount;
  final bool liked;
  final int replyCount;
  final String replyToUser;
  final String location;
  final bool isVip;
  final String timeLabel;
  final bool isHot;

  SongComment copyWith({bool? liked, int? likeCount}) => SongComment(
    id: id,
    tid: tid,
    specialId: specialId,
    userName: userName,
    content: content,
    avatarUrl: avatarUrl,
    likeCount: likeCount ?? this.likeCount,
    liked: liked ?? this.liked,
    replyCount: replyCount,
    replyToUser: replyToUser,
    location: location,
    isVip: isVip,
    timeLabel: timeLabel,
    isHot: isHot,
  );
}

@immutable
class LoginDeviceItem {
  const LoginDeviceItem({
    required this.mid,
    required this.name,
    this.app = '酷狗音乐',
    this.location = '',
    this.loginType = '',
    this.lastTime = '',
    this.tokenTag = '',
    this.appId = '',
    this.clientVer = '',
    this.isCurrent = false,
  });

  final String mid;
  final String name;
  final String app;
  final String location;
  final String loginType;
  final String lastTime;
  final String tokenTag;
  final String appId;
  final String clientVer;
  final bool isCurrent;
}

@immutable
class AccountProfile {
  const AccountProfile({
    required this.userid,
    required this.token,
    this.t1 = '',
    this.nickname = '弥音听众',
    this.avatarUrl = '',
    this.vipType = 0,
    this.vipToken = '',
    this.vipExpireText = '',
    this.listenDurationMin = 0,
    this.registerTime = 0,
    this.pGrade = 0,
    this.gender = -1,
    this.province = '',
    this.city = '',
    this.friends = 0,
    this.follows = 0,
    this.fans = 0,
    this.visitors = 0,
  });

  final String userid;
  final String token;
  final String t1;
  final String nickname;
  final String avatarUrl;
  final int vipType;
  final String vipToken;
  final String vipExpireText;
  final int listenDurationMin;
  final int registerTime;
  final int pGrade;
  final int gender;
  final String province;
  final String city;
  final int friends;
  final int follows;
  final int fans;
  final int visitors;

  bool get isLoggedIn => userid.isNotEmpty && userid != '0' && token.isNotEmpty;
  bool get isVip => vipType > 0 || vipExpireText.isNotEmpty;

  String get listenDurationLabel {
    if (listenDurationMin <= 0) return '--';
    final days = listenDurationMin ~/ 1440;
    final hours = (listenDurationMin % 1440) ~/ 60;
    final rem = listenDurationMin % 60;
    if (days > 0) return hours > 0 ? '$days天$hours时' : '$days天';
    if (hours > 0) return rem > 0 ? '$hours时$rem分' : '$hours小时';
    return '$rem分钟';
  }

  String get musicAgeLabel {
    if (registerTime <= 0) return '--';
    final start = DateTime.fromMillisecondsSinceEpoch(
      registerTime > 100000000000 ? registerTime : registerTime * 1000,
    );
    final now = DateTime.now();
    var years = now.year - start.year;
    var months = now.month - start.month;
    var days = now.day - start.day;
    if (days < 0) {
      months -= 1;
      days += 30;
    }
    if (months < 0) {
      years -= 1;
      months += 12;
    }
    if (years < 0) return '--';
    if (years > 0) return '$years年$months月';
    return '$months月$days天';
  }

  String get regionShortTag =>
      province.replaceAll(RegExp(r'[省市自治区特别行政区]+$'), '').trim();

  String get genderLabel =>
      gender == 1 ? '男' : (gender == 0 || gender == 2 ? '女' : '');

  AccountProfile copyWith({
    String? nickname,
    String? avatarUrl,
    int? vipType,
    String? vipToken,
    String? vipExpireText,
    int? listenDurationMin,
    int? registerTime,
    int? pGrade,
    int? gender,
    String? province,
    String? city,
    int? friends,
    int? follows,
    int? fans,
    int? visitors,
  }) => AccountProfile(
    userid: userid,
    token: token,
    t1: t1,
    nickname: nickname ?? this.nickname,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    vipType: vipType ?? this.vipType,
    vipToken: vipToken ?? this.vipToken,
    vipExpireText: vipExpireText ?? this.vipExpireText,
    listenDurationMin: listenDurationMin ?? this.listenDurationMin,
    registerTime: registerTime ?? this.registerTime,
    pGrade: pGrade ?? this.pGrade,
    gender: gender ?? this.gender,
    province: province ?? this.province,
    city: city ?? this.city,
    friends: friends ?? this.friends,
    follows: follows ?? this.follows,
    fans: fans ?? this.fans,
    visitors: visitors ?? this.visitors,
  );

  Map<String, dynamic> toJson() => {
    'userid': userid,
    'token': token,
    't1': t1,
    'nickname': nickname,
    'avatarUrl': avatarUrl,
    'vipType': vipType,
    'vipToken': vipToken,
    'vipExpireText': vipExpireText,
    'listenDurationMin': listenDurationMin,
    'registerTime': registerTime,
    'pGrade': pGrade,
    'gender': gender,
    'province': province,
    'city': city,
    'friends': friends,
    'follows': follows,
    'fans': fans,
    'visitors': visitors,
  };

  factory AccountProfile.fromJson(Map<String, dynamic> j) {
    int pInt(dynamic v, [int d = 0]) {
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v.trim()) ?? d;
      return d;
    }

    return AccountProfile(
      userid: (j['userid'] ?? '').toString(),
      token: (j['token'] ?? '').toString(),
      t1: (j['t1'] ?? '').toString(),
      nickname: (j['nickname'] ?? '弥音听众').toString(),
      avatarUrl: (j['avatarUrl'] ?? '').toString(),
      vipType: pInt(j['vipType']),
      vipToken: (j['vipToken'] ?? '').toString(),
      vipExpireText: (j['vipExpireText'] ?? '').toString(),
      listenDurationMin: pInt(j['listenDurationMin']),
      registerTime: pInt(j['registerTime']),
      pGrade: pInt(j['pGrade']),
      gender: pInt(j['gender'], -1),
      province: (j['province'] ?? '').toString(),
      city: (j['city'] ?? '').toString(),
      friends: pInt(j['friends']),
      follows: pInt(j['follows']),
      fans: pInt(j['fans']),
      visitors: pInt(j['visitors']),
    );
  }
}

@immutable
class AudioSpecInfo {
  const AudioSpecInfo({
    this.codec = '',
    this.sampleRate = 0,
    this.bitDepth = 0,
    this.bitrateKbps = 0,
    this.channels = 2,
  });

  final String codec;
  final int sampleRate;
  final int bitDepth;
  final int bitrateKbps;
  final int channels;

  String get displayLabel {
    final parts = <String>[];
    if (codec.isNotEmpty) parts.add(codec.toUpperCase());
    if (sampleRate > 0) {
      final khz = (sampleRate / 1000).toStringAsFixed(sampleRate % 1000 == 0 ? 0 : 1);
      parts.add('${khz}kHz');
    }
    if (bitDepth > 16) parts.add('${bitDepth}bit');
    if (parts.isEmpty && bitrateKbps > 0) parts.add('${bitrateKbps}kbps');
    return parts.join(' · ');
  }
}

@immutable
class LocalCustomPlaylist {
  const LocalCustomPlaylist({
    required this.id,
    required this.name,
    this.intro = '',
    this.coverUrl = '',
    this.songs = const [],
    this.createdAt = 0,
  });

  final String id;
  final String name;
  final String intro;
  final String coverUrl;
  final List<Song> songs;
  final int createdAt;

  PlaylistSummary toSummary() => PlaylistSummary(
    id: id,
    name: name,
    coverUrl: coverUrl.isNotEmpty
        ? coverUrl
        : (songs.isNotEmpty ? songs.first.coverUrl : ''),
    songCount: songs.length,
    creator: '本地多源歌单',
    intro: intro,
    isLocalCustom: true,
  );

  LocalCustomPlaylist copyWith({
    String? name,
    String? intro,
    String? coverUrl,
    List<Song>? songs,
  }) => LocalCustomPlaylist(
    id: id,
    name: name ?? this.name,
    intro: intro ?? this.intro,
    coverUrl: coverUrl ?? this.coverUrl,
    songs: songs ?? this.songs,
    createdAt: createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'intro': intro,
    'coverUrl': coverUrl,
    'createdAt': createdAt,
    'songs': songs.map((s) => s.toJson()).toList(),
  };

  factory LocalCustomPlaylist.fromJson(Map<String, dynamic> j) => LocalCustomPlaylist(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? '新建歌单').toString(),
    intro: (j['intro'] ?? '').toString(),
    coverUrl: (j['coverUrl'] ?? '').toString(),
    createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
    songs: j['songs'] is List
        ? (j['songs'] as List)
            .whereType<Map>()
            .map((m) => Song.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : const [],
  );
}

@immutable
class SongEffectOption {
  const SongEffectOption({
    required this.id,
    required this.label,
    required this.subtitle,
    this.apiKey = '',
  });

  final String id;
  final String label;
  final String subtitle;
  final String apiKey;
}

const kSongEffectOptions = <SongEffectOption>[
  SongEffectOption(id: 'off', label: '原声', subtitle: '无损直出原曲', apiKey: ''),
  SongEffectOption(id: 'piano', label: '钢琴', subtitle: '清透钢琴伴奏', apiKey: 'piano'),
  SongEffectOption(id: 'vocal', label: '人声', subtitle: '纯净清唱人声', apiKey: 'acappella'),
  SongEffectOption(id: 'accompany', label: '伴奏', subtitle: '消除人声 KTV 伴奏', apiKey: 'acappella'),
  SongEffectOption(id: 'subwoofer', label: '骨笛', subtitle: '国风空灵器乐', apiKey: 'subwoofer'),
  SongEffectOption(id: 'ancient', label: '尤克里里', subtitle: '轻快海岛弹唱', apiKey: 'ancient'),
  SongEffectOption(id: 'surnay', label: '唢呐', subtitle: '高燃民族乐器', apiKey: 'surnay'),
  SongEffectOption(id: 'dj', label: 'DJ 律动', subtitle: '派对电音混音', apiKey: 'dj'),
];

@immutable
class SpatialEffectItem {
  const SpatialEffectItem({
    required this.id,
    required this.name,
    this.subtitle = '',
    this.author = '',
    this.iconUrl = '',
    this.irsUrl = '',
    this.useCount = 0,
    this.isLocal = false,
  });

  final String id;
  final String name;
  final String subtitle;
  final String author;
  final String iconUrl;
  final String irsUrl;
  final int useCount;
  final bool isLocal;
}

@immutable
class HeadphoneBrandItem {
  const HeadphoneBrandItem({required this.id, required this.name, this.iconUrl = ''});
  final String id;
  final String name;
  final String iconUrl;
}

@immutable
class HeadphoneModelItem {
  const HeadphoneModelItem({
    required this.id,
    required this.name,
    this.brandName = '',
    this.irsUrl = '',
  });
  final String id;
  final String name;
  final String brandName;
  final String irsUrl;
}

@immutable
class DlnaDeviceItem {
  const DlnaDeviceItem({
    required this.udn,
    required this.name,
    this.host = '',
    this.manufacturer = '',
  });

  final String udn;
  final String name;
  final String host;
  final String manufacturer;
}

@immutable
class CloudDiskQuota {
  const CloudDiskQuota({this.usedBytes = 0, this.totalBytes = 0, this.totalCount = 0});
  final int usedBytes;
  final int totalBytes;
  final int totalCount;

  double get ratio => totalBytes > 0 ? (usedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  String get usedLabel => _fmtBytes(usedBytes);
  String get totalLabel => totalBytes > 0 ? _fmtBytes(totalBytes) : '云端空间';

  static String _fmtBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).round()} KB';
  }
}

@immutable
class HotSearchTabItem {
  const HotSearchTabItem({required this.title, required this.keywords});
  final String title;
  final List<String> keywords;
}

@immutable
class AudioSourceCandidate {
  const AudioSourceCandidate({
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.artist,
    this.album = '',
    this.quality = 'FLAC',
    this.durationSec = 0,
    this.url,
    this.headers,
    this.rawCandidate,
  });

  final String sourceId;
  final String sourceName;
  final String title;
  final String artist;
  final String album;
  final String quality;
  final int durationSec;
  final String? url;
  final Map<String, String>? headers;
  final Map<String, dynamic>? rawCandidate;
}
