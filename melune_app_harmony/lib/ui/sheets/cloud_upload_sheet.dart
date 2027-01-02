import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// Native KuGou Cloud Disk Upload Sheet (`云盘上传`):
/// - Supports Android system multi-file picker (`ACTION_OPEN_DOCUMENT`)
/// - Also supports one-tap batch selection from local scanned lossless audio
/// - Streams 1MB chunks with MD5 instant-upload (秒传) & live progress bar
Future<void> showCloudUploadSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.76, 0.92]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _CloudUploadSheet(),
    ),
  );
}

class _UploadTaskItem {
  _UploadTaskItem({required this.uri, required this.label});
  final String uri;
  String label;
  String status = '排队中';
  int percent = 0;
  bool done = false;
  bool failed = false;
  bool instant = false;
}

class _CloudUploadSheet extends StatefulWidget {
  const _CloudUploadSheet();

  @override
  State<_CloudUploadSheet> createState() => _CloudUploadSheetState();
}

class _CloudUploadSheetState extends State<_CloudUploadSheet> {
  final List<_UploadTaskItem> _tasks = [];
  bool _uploading = false;
  bool _showLocalPicker = false;
  final Set<String> _selectedLocalUris = {};

  Future<void> _pickFilesAndUpload() async {
    final picked = await MeluneNativeSystem.instance.pickLocalAudioFiles();
    if (!mounted || picked.cancelled || picked.paths.isEmpty) return;
    _enqueueUris(picked.paths);
  }

  void _enqueueUris(List<String> uris) {
    setState(() {
      for (final u in uris) {
        final name = Uri.decodeFull(u).split(RegExp(r'[/\\]')).last;
        _tasks.add(_UploadTaskItem(uri: u, label: name.isNotEmpty ? name : '音频文件'));
      }
      _showLocalPicker = false;
    });
    if (!_uploading) _pumpQueue();
  }

  Future<void> _pumpQueue() async {
    _uploading = true;
    final app = MeluneAppScope.of(context);
    var anyOk = false;

    for (final task in _tasks) {
      if (task.done || task.failed) continue;
      if (!mounted) break;
      setState(() {
        task.status = '计算 MD5 与音频信息…';
        task.percent = 3;
      });

      final probe = await MeluneNativeSystem.instance.probeUploadAudioFile(task.uri);
      if (!mounted) break;
      if (probe['ok'] != true) {
        setState(() {
          task.failed = true;
          task.status = (probe['error'] ?? '读取文件失败').toString();
        });
        continue;
      }
      if (probe['supported'] != true) {
        setState(() {
          task.failed = true;
          task.status = '不支持的格式 .${probe['ext']}';
        });
        continue;
      }
      if (probe['tooLarge'] == true) {
        setState(() {
          task.failed = true;
          task.status = '超过 100MB 云盘上限';
        });
        continue;
      }

      setState(() {
        task.label = (probe['fileName'] ?? task.label).toString();
      });

      final res = await KugouApi.instance.uploadCloudTrackStepByStep(
        fileMd5: (probe['md5'] ?? '').toString(),
        fileSizeBytes: (probe['sizeBytes'] as num?)?.toInt() ?? 0,
        ext: (probe['ext'] ?? 'mp3').toString(),
        fileName: task.label,
        title: (probe['title'] ?? '').toString(),
        artist: (probe['artist'] ?? '').toString(),
        durationMs: (probe['durationMs'] as num?)?.toInt() ?? 0,
        bitrateKbps: (probe['bitrateKbps'] as num?)?.toInt() ?? 320,
        readSlice: (offset, length) => MeluneNativeSystem.instance.readUploadFileSlice(
          pathOrUri: task.uri,
          offset: offset,
          length: length,
        ),
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            task.percent = p.percent;
            task.status = switch (p.stage) {
              'matching' => '匹配官方曲库信息…',
              'auth' => '申请云盘上传授权…',
              'initiating' => '检查云端秒传通道…',
              'uploading' => '分片上传中 ${p.percent}%',
              'completing' => '合并校验分片…',
              'instant' => '命中云端秒传！',
              'committing' => '写入酷狗音乐云盘…',
              _ => '处理中 ${p.percent}%',
            };
          });
        },
      );
      if (!mounted) break;
      setState(() {
        task.done = res.ok;
        task.failed = !res.ok;
        task.instant = res.instantUpload;
        task.percent = res.ok ? 100 : task.percent;
        task.status = res.message;
      });
      if (res.ok) anyOk = true;
    }

    _uploading = false;
    if (anyOk && mounted) {
      await app.refreshCloudSongs();
      app.showToast('云盘曲库已刷新');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.86,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppleSheetGrabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
            child: Row(
              children: [
                Text(
                  '上传到酷狗音乐云盘',
                  style: TextStyle(
                    fontSize: 19,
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
          Flexible(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(20, 4, 20, bottomPad + 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.cloud_upload_fill,
                          label: '选本地音频文件',
                          accentFill: true,
                          height: 44,
                          onTap: _pickFilesAndUpload,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.folder_fill,
                          label: _showLocalPicker ? '返回队列' : '从本地曲库选',
                          height: 44,
                          onTap: () async {
                            if (!_showLocalPicker && app.localSongs.isEmpty) {
                              await app.refreshLocalAudio(requestPermission: true);
                            }
                            if (mounted) {
                              setState(() => _showLocalPicker = !_showLocalPicker);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '支持 MP3 / FLAC / WAV / M4A / AAC / OGG / APE（单文件 ≤ 100MB，自动 MD5 云端秒传）',
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (_showLocalPicker) ...[
                    if (app.localSongs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: Text(
                            '未扫描到本地无损音轨，可直接点击左上角选择系统文件',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      if (_selectedLocalUris.isNotEmpty) ...[
                        SizedBox(
                          width: double.infinity,
                          child: AppleGlassPillButton(
                            icon: CupertinoIcons.cloud_upload_fill,
                            label: '开始上传已选 ${_selectedLocalUris.length} 首',
                            accentFill: true,
                            height: 42,
                            onTap: () {
                              final list = _selectedLocalUris.toList();
                              _selectedLocalUris.clear();
                              _enqueueUris(list);
                            },
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Container(
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < app.localSongs.take(40).length; i++) ...[
                              () {
                                final s = app.localSongs[i];
                                final uri = s.localUri ?? '';
                                final picked = _selectedLocalUris.contains(uri);
                                return AppleSpringTap(
                                  onTap: () {
                                    if (uri.isEmpty) return;
                                    setState(() {
                                      if (picked) {
                                        _selectedLocalUris.remove(uri);
                                      } else {
                                        _selectedLocalUris.add(uri);
                                      }
                                    });
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 11,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          picked
                                              ? CupertinoIcons.checkmark_circle_fill
                                              : CupertinoIcons.circle,
                                          size: 20,
                                          color: picked
                                              ? accent
                                              : ApplePalette.tertiaryLabel(context),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                s.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: ApplePalette.label(context),
                                                ),
                                              ),
                                              Text(
                                                s.artist,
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
                                );
                              }(),
                              if (i < app.localSongs.take(40).length - 1)
                                const AppleHairline(indent: 44),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ] else if (_tasks.isEmpty) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 18),
                      decoration: BoxDecoration(
                        color: ApplePalette.groupedCard(context),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            CupertinoIcons.cloud_upload,
                            size: 38,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '上传队列为空',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '上传后的无损曲目将自动同步到你的酷狗账号云盘，手机与电脑无缝漫游',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    for (final t in _tasks)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ApplePalette.groupedCard(context),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    t.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                                if (t.instant)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '秒传',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              t.status,
                              style: TextStyle(
                                fontSize: 12,
                                color: t.failed
                                    ? const Color(0xFFFF453A)
                                    : (t.done
                                        ? const Color(0xFF30D158)
                                        : ApplePalette.secondaryLabel(context)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: SizedBox(
                                height: 4,
                                width: double.infinity,
                                child: ColoredBox(
                                  color: ApplePalette.subtleFill(context),
                                  child: FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: (t.percent / 100.0).clamp(0.0, 1.0),
                                    child: ColoredBox(
                                      color: t.failed
                                          ? const Color(0xFFFF453A)
                                          : (t.done ? const Color(0xFF30D158) : accent),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
