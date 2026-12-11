import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/camera_roll.dart';
import '../data/hand_off_targets.dart';
import 'clip_sharer.dart';
import 'project_album.dart';

class ExportResult {
  const ExportResult({
    required this.clips,
    required this.album,
    required this.sent,
  });

  final int clips;
  final AlbumOutcome album;

  /// False when the creator closed the share sheet without picking anywhere.
  final bool sent;
}

/// Some chosen takes aren't in the camera roll any more, or won't download.
class MissingClips implements Exception {
  const MissingClips(this.ids);

  /// Their camera roll ids.
  final List<String> ids;

  @override
  String toString() => 'MissingClips: ${ids.join(', ')}';
}

/// Export clips on the hand off screen: the chosen takes in a Photos album
/// on iOS, then every take as its own file in the share sheet, named in grid
/// order so Files, Dropbox and Drive keep it.
class ExportClips {
  ExportClips({
    required this._cameraRoll,
    required this._sharer,
    this._album = const ProjectAlbum(),
    this._tempRoot = getTemporaryDirectory,
  });

  final CameraRoll _cameraRoll;
  final ClipSharer _sharer;
  final ProjectAlbum _album;
  final Future<Directory> Function() _tempRoot;

  /// Sends [clips] in the order given, each named [HandOffClip.name] plus
  /// its original's extension, with the album named after [title].
  /// [onProgress] hears how far copying the takes out has got, from 0 to 1.
  /// Throws [MissingClips] before touching anything when a take is gone.
  Future<ExportResult> run(
    String title,
    List<HandOffClip> clips, {
    ValueChanged<double>? onProgress,
    Rect? shareOrigin,
  }) async {
    final missing = [
      for (final clip in clips)
        if (await _cameraRoll.find(clip.id) == null) clip.id,
    ];
    if (missing.isNotEmpty) throw MissingClips(missing);

    final album = await _album.fill(title, [for (final clip in clips) clip.id]);

    final folder = await Directory(
      p.join((await _tempRoot()).path, 'export-clips'),
    ).create(recursive: true).then((root) => root.createTemp('project-'));
    try {
      final files = <File>[];
      for (final (index, clip) in clips.indexed) {
        final original = await _cameraRoll.file(
          clip.id,
          onDownload: onProgress == null
              ? null
              : (progress) => onProgress((index + progress) / clips.length),
        );
        if (original == null) throw MissingClips([clip.id]);
        final name = '${clip.name}${_extension(original.path)}';
        files.add(await original.copy(p.join(folder.path, name)));
        onProgress?.call((index + 1) / clips.length);
      }
      final sent = await _sharer.share(files, origin: shareOrigin);
      return ExportResult(clips: files.length, album: album, sent: sent);
    } finally {
      await folder.delete(recursive: true);
    }
  }

  static String _extension(String path) {
    final extension = p.extension(path).toLowerCase();
    return extension.isEmpty ? '.mp4' : extension;
  }
}
