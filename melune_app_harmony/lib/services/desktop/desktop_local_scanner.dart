import 'dart:io';

import 'package:melune_v3/models/music_models.dart';

/// Pure-Dart cross-platform desktop local lossless audio scanner for Windows / macOS / Linux.
/// Recursively discovers `.flac`, `.wav`, `.mp3`, `.m4a`, `.alac`, `.aac`, `.ogg`, `.opus`,
/// `.dsf`, `.dff`, `.aiff` tracks in the user's Music folders without requiring native C++ plugins.
class DesktopLocalScanner {
  static const Set<String> supportedExtensions = {
    'flac',
    'wav',
    'mp3',
    'm4a',
    'alac',
    'aac',
    'ogg',
    'opus',
    'dsf',
    'dff',
    'aiff',
  };

  static bool isSupportedAudioPath(String path) {
    final clean = path.trim();
    final dot = clean.lastIndexOf('.');
    if (dot < 0 || dot >= clean.length - 1) return false;
    final ext = clean.substring(dot + 1).toLowerCase();
    return supportedExtensions.contains(ext);
  }

  static List<String> defaultMusicDirectories() {
    final dirs = <String>[];
    final env = Platform.environment;
    if (Platform.isWindows) {
      final profile = (env['USERPROFILE'] ?? '').trim();
      if (profile.isNotEmpty) {
        dirs.add('$profile\\Music');
        dirs.add('$profile\\Music\\MELUNE');
        dirs.add('$profile\\Downloads\\MELUNE');
      }
    } else {
      final home = (env['HOME'] ?? '').trim();
      if (home.isNotEmpty) {
        dirs.add('$home/Music');
        dirs.add('$home/Music/MELUNE');
      }
    }
    return dirs.where((d) => Directory(d).existsSync()).toSet().toList();
  }

  static ({String artist, String title}) parseFilenameMeta(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final stem = (dot > 0 ? fileName.substring(0, dot) : fileName).trim();
    final parts = stem.split(RegExp(r'\s+[-–—]\s+'));
    if (parts.length >= 2 && parts[0].trim().isNotEmpty && parts[1].trim().isNotEmpty) {
      return (artist: parts[0].trim(), title: parts.sublist(1).join(' - ').trim());
    }
    return (artist: '本地无损', title: stem.isNotEmpty ? stem : '未知曲目');
  }

  static Future<({List<Song> tracks, List<Map<String, dynamic>> rawTracks})> scanDirectories(
    List<String> directories, {
    int maxTracks = 2500,
  }) async {
    final roots = directories.isNotEmpty ? directories : defaultMusicDirectories();
    final seenPaths = <String>{};
    final tracks = <Song>[];
    final rawTracks = <Map<String, dynamic>>[];

    for (final rootPath in roots) {
      final dir = Directory(rootPath);
      if (!await dir.exists()) continue;
      try {
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (tracks.length >= maxTracks) break;
          if (entity is! File) continue;
          final fullPath = entity.path;
          if (!isSupportedAudioPath(fullPath)) continue;
          final normKey = fullPath.toLowerCase();
          if (!seenPaths.add(normKey)) continue;

          final sep = Platform.pathSeparator;
          final segments = fullPath.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).toList();
          final fileName = segments.isNotEmpty ? segments.last : fullPath;
          final folder = segments.length >= 2 ? segments[segments.length - 2] : 'Music';
          final ext = fileName.contains('.')
              ? fileName.substring(fileName.lastIndexOf('.') + 1).toUpperCase()
              : 'AUDIO';
          final meta = parseFilenameMeta(fileName);
          int sizeBytes = 0;
          try {
            sizeBytes = await entity.length();
          } catch (_) {}

          final id = 'desk_${fullPath.hashCode.toUnsigned(32).toRadixString(16)}';
          final uri = fullPath.startsWith('file://') ? fullPath : Uri.file(fullPath).toString();
          final relPath = fullPath.startsWith(rootPath)
              ? fullPath.substring(rootPath.length).replaceFirst(RegExp('^[$sep/\\\\]+'), '')
              : fileName;

          tracks.add(
            Song(
              id: id,
              hash: '',
              title: meta.title,
              artist: meta.artist,
              album: folder,
              durationSec: 0,
              coverUrl: '',
              localUri: fullPath,
              relativePath: relPath,
              folder: folder,
              fileFormat: ext,
            ),
          );
          rawTracks.add({
            'id': id,
            'path': fullPath,
            'uri': uri,
            'title': meta.title,
            'artist': meta.artist,
            'album': folder,
            'duration': 0,
            'sizeBytes': sizeBytes,
            'format': ext,
            'folder': folder,
            'relativePath': relPath,
          });
        }
      } catch (_) {}
    }

    tracks.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return (tracks: tracks, rawTracks: rawTracks);
  }
}
