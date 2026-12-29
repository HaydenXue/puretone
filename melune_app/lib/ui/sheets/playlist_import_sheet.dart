import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Built-in Cross-Platform Playlist Importer (NetEase / QQ / Qishui / Bilibili / Kuwo / Text).
/// Parses playlist share links or song-line lists, matches against KuGou catalog, and saves
/// directly into a new Cloud Playlist or Local Playlist!
Future<void> showPlaylistImportSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.84, 0.94]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _PlaylistImportSheet(),
    ),
  );
}

class _PlaylistImportSheet extends StatefulWidget {
  const _PlaylistImportSheet();

  @override
  State<_PlaylistImportSheet> createState() => _PlaylistImportSheetState();
}

class _PlaylistImportSheetState extends State<_PlaylistImportSheet> {
  final TextEditingController _inputCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  bool _saveToCloud = true;
  bool _busy = false;
  String _statusText = '';
  List<({String title, String artist})> _parsedEntries = const [];
  List<Song> _matchedSongs = const [];

  @override
  void dispose() {
    _inputCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _parseAndMatch(MeluneAppState app) async {
    final raw = _inputCtrl.text.trim();
    if (raw.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _statusText = '正在解析歌单来源…';
      _parsedEntries = const [];
      _matchedSongs = const [];
    });

    try {
      final entries = <({String title, String artist})>[];
      var detectedName = '';

      // 1. NetEase Cloud Music share URL
      final neMatch = RegExp(r'music\.163\.com/.*[?&]id=(\d+)').firstMatch(raw) ??
          RegExp(r'playlist/(\d+)').firstMatch(raw);
      if (neMatch != null && raw.contains('163.com')) {
        final pid = neMatch.group(1)!;
        final json = await _fetchJson(
          'https://music.163.com/api/v6/playlist/detail?id=$pid&n=500',
          headers: const {'Referer': 'https://music.163.com/'},
        );
        final pl = json['playlist'];
        if (pl is Map) {
          detectedName = (pl['name'] ?? '').toString();
          final tracks = pl['tracks'];
          if (tracks is List) {
            for (final t in tracks) {
              if (t is! Map) continue;
              final title = (t['name'] ?? '').toString().trim();
              final ar = t['ar'] is List
                  ? (t['ar'] as List)
                      .whereType<Map>()
                      .map((a) => (a['name'] ?? '').toString())
                      .where((s) => s.isNotEmpty)
                      .join(' / ')
                  : '';
              if (title.isNotEmpty) entries.add((title: title, artist: ar));
            }
          }
        }
      }

      // 2. QQ Music share URL
      if (entries.isEmpty && raw.contains('qq.com')) {
        final qqMatch = RegExp(r'(?:id=|playlist/|taoge\.html\?id=)(\d+)').firstMatch(raw);
        if (qqMatch != null) {
          final disstid = qqMatch.group(1)!;
          final json = await _fetchJson(
            'https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&disstid=$disstid&format=json',
            headers: const {'Referer': 'https://y.qq.com/'},
          );
          final cdlist = json['cdlist'];
          if (cdlist is List && cdlist.isNotEmpty && cdlist.first is Map) {
            final first = cdlist.first as Map;
            detectedName = (first['dissname'] ?? '').toString();
            final list = first['songlist'];
            if (list is List) {
              for (final s in list) {
                if (s is! Map) continue;
                final title = (s['songname'] ?? '').toString().trim();
                final singer = s['singer'] is List
                    ? (s['singer'] as List)
                        .whereType<Map>()
                        .map((a) => (a['name'] ?? '').toString())
                        .join(' / ')
                    : '';
                if (title.isNotEmpty) entries.add((title: title, artist: singer));
              }
            }
          }
        }
      }

      // 3. Generic URL HTML title/track extraction (Qishui / Kuwo / Bilibili)
      if (entries.isEmpty && RegExp(r'https?://').hasMatch(raw)) {
        final urlMatch = RegExp(r'https?://[^\s]+').firstMatch(raw);
        if (urlMatch != null) {
          final html = await _fetchText(urlMatch.group(0)!);
          // Try JSON-LD or og:title or track markers
          final titleM = RegExp(r'<title[^>]*>(.*?)</title>', dotAll: true).firstMatch(html);
          if (titleM != null) {
            detectedName = titleM.group(1)!.replaceAll(RegExp(r'\s+'), ' ').trim();
          }
          for (final m in RegExp(r'"(?:songName|trackName|name)"\s*:\s*"([^"]{2,60})"').allMatches(html)) {
            final t = m.group(1)!.trim();
            if (t.isNotEmpty && !entries.any((e) => e.title == t)) {
              entries.add((title: t, artist: ''));
            }
            if (entries.length >= 60) break;
          }
        }
      }

      // 4. Plain-text batch lines (`歌名 - 歌手` or `歌手 - 歌名`, one per line)
      if (entries.isEmpty) {
        for (final line in raw.split(RegExp(r'\r?\n'))) {
          final clean = line.replaceFirst(RegExp(r'^\d+[\.\)、]\s*'), '').trim();
          if (clean.length < 2 || clean.startsWith('http')) continue;
          final sep = clean.contains(' - ')
              ? ' - '
              : (clean.contains(' — ') ? ' — ' : null);
          if (sep != null) {
            final parts = clean.split(sep);
            entries.add((title: parts.first.trim(), artist: parts.sublist(1).join(' ').trim()));
          } else {
            entries.add((title: clean, artist: ''));
          }
          if (entries.length >= 100) break;
        }
      }

      if (entries.isEmpty) {
        setState(() {
          _busy = false;
          _statusText = '未能识别到歌单曲目，请粘贴网易云/QQ 歌单链接，或每行输入「歌名 - 歌手」';
        });
        return;
      }

      if (_nameCtrl.text.trim().isEmpty && detectedName.isNotEmpty) {
        _nameCtrl.text = detectedName.replaceAll(RegExp(r'[-|_].*$'), '').trim();
      }

      setState(() {
        _parsedEntries = entries;
        _statusText = '解析到 ${entries.length} 首，正在智能匹配无损音源…';
      });

      final matched = <Song>[];
      final cap = entries.take(60).toList();
      for (var i = 0; i < cap.length; i++) {
        final item = cap[i];
        final kw = '${item.title} ${item.artist}'.trim();
        final hits = await KugouApi.instance.searchSongs(kw, pageSize: 3);
        if (hits.isNotEmpty) {
          matched.add(hits.first);
        }
        if (mounted && (i % 3 == 0 || i == cap.length - 1)) {
          setState(() {
            _matchedSongs = List<Song>.from(matched);
            _statusText = '正在匹配 ${i + 1}/${cap.length}（已成功 ${matched.length} 首）…';
          });
        }
      }

      if (mounted) {
        setState(() {
          _busy = false;
          _statusText = '匹配完成：共匹配到 ${_matchedSongs.length} / ${cap.length} 首曲目';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _statusText = '解析失败：$e';
        });
      }
    }
  }

  Future<void> _commitImport(MeluneAppState app) async {
    if (_matchedSongs.isEmpty || _busy) return;
    final name = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : '导入歌单 ${DateTime.now().month}/${DateTime.now().day}';
    setState(() => _busy = true);
    try {
      if (_saveToCloud && app.isLoggedIn) {
        final created = await KugouApi.instance.createPlaylist(name);
        if (created.ok) {
          await app.refreshHomeData();
          final target = app.userPlaylists
              .where((p) => p.name == name && p.listId != null)
              .firstOrNull;
          if (target?.listId != null) {
            for (final s in _matchedSongs) {
              await KugouApi.instance.addSongToPlaylist(target!.listId!, s);
            }
            await app.refreshHomeData();
            app.showToast('已导入 ${_matchedSongs.length} 首到云端歌单「$name」');
            if (mounted) Navigator.of(context).maybePop();
            return;
          }
        }
      }
      final localPl = await app.createLocalCustomPlaylist(name, intro: '跨平台智能导入');
      await app.addTracksToLocalCustomPlaylist(localPl.id, _matchedSongs);
      app.showToast('已导入 ${_matchedSongs.length} 首到本地歌单「$name」');
      if (mounted) Navigator.of(context).maybePop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Map<String, dynamic>> _fetchJson(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final text = await _fetchText(url, headers: headers);
    final dec = jsonDecode(text);
    return dec is Map ? Map<String, dynamic>.from(dec) : const {};
  }

  Future<String> _fetchText(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await http.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36');
      headers.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 10));
      return await utf8.decodeStream(resp);
    } finally {
      http.close(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.90,
      child: ListView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          18,
          10,
          18,
          MediaQuery.paddingOf(context).bottom + 26,
        ),
        children: [
          const AppleSheetGrabber(),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '跨平台歌单导入',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: ApplePalette.label(context),
                ),
              ),
              const Spacer(),
              AppleGlassCircleButton(
                icon: CupertinoIcons.xmark,
                size: 36,
                iconSize: 15,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '支持网易云音乐 / QQ 音乐 / 汽水 / 酷我分享链接，或直接粘贴多行「歌名 - 歌手」文本批量导入',
            style: TextStyle(
              fontSize: 12.5,
              color: ApplePalette.secondaryLabel(context),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ApplePalette.cardBorder(context)),
            ),
            child: TextField(
              controller: _inputCtrl,
              maxLines: 5,
              style: TextStyle(fontSize: 13.5, color: ApplePalette.label(context)),
              decoration: const InputDecoration.collapsed(
                hintText: '粘贴歌单分享链接，或每行一首：\n晴天 - 周杰伦\n富士山下 - 陈奕迅',
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: ApplePalette.subtleFill(context),
              borderRadius: BorderRadius.circular(13),
            ),
            alignment: Alignment.centerLeft,
            child: TextField(
              controller: _nameCtrl,
              style: TextStyle(fontSize: 13.5, color: ApplePalette.label(context)),
              decoration: const InputDecoration.collapsed(
                hintText: '目标歌单名称（留空自动提取原歌单名）',
              ),
            ),
          ),
          const SizedBox(height: 10),
          AppleGlassSegmentBar<bool>(
            value: _saveToCloud,
            segments: const [
              (true, '导入至酷狗云端歌单'),
              (false, '导入至本机歌单'),
            ],
            onChanged: (v) => setState(() => _saveToCloud = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppleGlassPillButton(
                  icon: CupertinoIcons.wand_stars,
                  label: _busy ? '正在解析匹配…' : '解析并匹配音源',
                  accentFill: _matchedSongs.isEmpty,
                  height: 42,
                  onTap: () => _parseAndMatch(app),
                ),
              ),
              if (_matchedSongs.isNotEmpty) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: AppleGlassPillButton(
                    icon: CupertinoIcons.checkmark_alt,
                    label: '确认导入 (${_matchedSongs.length})',
                    accentFill: true,
                    height: 42,
                    onTap: () => _commitImport(app),
                  ),
                ),
              ],
            ],
          ),
          if (_statusText.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              _statusText,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: accent,
              ),
            ),
          ],
          if (_matchedSongs.isNotEmpty) ...[
            const SizedBox(height: 12),
            ..._matchedSongs.take(15).map(
                  (s) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            CupertinoIcons.checkmark_circle_fill,
                            size: 16,
                            color: const Color(0xFF30D158),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${s.title} — ${s.artist}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            if (_matchedSongs.length > 15 || _parsedEntries.length > 15)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '仅预览前 15 首，确认后将导入全部 ${_matchedSongs.length} 首曲目',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
