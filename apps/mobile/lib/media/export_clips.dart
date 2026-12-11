import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/camera_roll.dart';
import '../data/projects_repository.dart';
import 'clip_sharer.dart';
import 'photo_albums.dart';

enum AlbumOutcome {
  /// A new album holds the chosen takes.
  created,

  /// The album already existed and its takes were swapped for the chosen
  /// ones, in grid order.
  updated,

  /// The album already held exactly the chosen takes.
  unchanged,

  /// Android, where an album would mean copying every take into a folder.
  skipped,

  /// Photos wouldn't make or change the album, as under limited access.
  refused,
}

class ExportResult {
  const ExportResult({required this.clips, required this.album});

  final int clips;
  final AlbumOutcome album;
}

/// Some chosen takes aren't in the camera roll any more, or won't download.
class MissingClips implements Exception {
  const MissingClips(this.shots);

  final List<String> shots;

  @override
  String toString() => 'MissingClips: ${shots.join(', ')}';
}

/// Export clips on the hand off screen: the chosen takes in a Photos album
/// on iOS, then every take as its own file in the share sheet, named in grid
/// order so Files, Dropbox and Drive keep it.
class ExportClips {
  ExportClips({
    required this._projects,
    required this._cameraRoll,
    required this._albums,
    required this._sharer,
    TargetPlatform? platform,
    this._tempRoot = getTemporaryDirectory,
  }) : _platform = platform ?? defaultTargetPlatform;

  final ProjectsRepository _projects;
  final CameraRoll _cameraRoll;
  final PhotoAlbums _albums;
  final ClipSharer _sharer;
  final TargetPlatform _platform;
  final Future<Directory> Function() _tempRoot;

  /// [onProgress] hears how far copying the takes out has got, from 0 to 1.
  /// Throws [MissingClips] before touching anything when a take is gone.
  Future<ExportResult> run(
    int projectId, {
    ValueChanged<double>? onProgress,
    Rect? shareOrigin,
  }) async {
    final project = await _projects.project(projectId);
    final chosen = await _projects.chosenTakes(projectId);
    final missing = [
      for (final take in chosen)
        if (await _cameraRoll.find(take.asset.platformId) == null)
          take.shot.title,
    ];
    if (missing.isNotEmpty) throw MissingClips(missing);

    final album = await _fillAlbum('Shotlist: ${project.title}', [
      for (final take in chosen) take.asset.platformId,
    ]);

    final folder = await Directory(
      p.join((await _tempRoot()).path, 'export-clips'),
    ).create(recursive: true).then((root) => root.createTemp('project-'));
    try {
      final files = <File>[];
      for (final (index, take) in chosen.indexed) {
        final original = await _cameraRoll.originalFile(
          take.asset.platformId,
          onProgress: onProgress == null
              ? null
              : (progress) => onProgress((index + progress) / chosen.length),
        );
        if (original == null) throw MissingClips([take.shot.title]);
        final name = clipFileName(
          index + 1,
          take.shot.title,
          extension: p.extension(original.path),
          count: chosen.length,
        );
        files.add(await original.copy(p.join(folder.path, name)));
        onProgress?.call((index + 1) / chosen.length);
      }
      await _sharer.share(files, origin: shareOrigin);
      return ExportResult(clips: files.length, album: album);
    } finally {
      await folder.delete(recursive: true);
    }
  }

  Future<AlbumOutcome> _fillAlbum(String name, List<String> videoIds) async {
    if (_platform != TargetPlatform.iOS) return AlbumOutcome.skipped;
    final wanted = videoIds.toSet().toList();
    try {
      if (!await _albums.canEdit()) return AlbumOutcome.refused;
      final existing = await _albums.find(name);
      if (existing == null) {
        await _albums.add(await _albums.create(name), wanted);
        return AlbumOutcome.created;
      }
      final current = await _albums.contents(existing);
      if (setEquals(current.toSet(), wanted.toSet())) {
        return AlbumOutcome.unchanged;
      }
      // Emptied and refilled, since adding only appends and grid order matters.
      await _albums.remove(existing, current);
      await _albums.add(existing, wanted);
      return AlbumOutcome.updated;
    } catch (_) {
      return AlbumOutcome.refused;
    }
  }
}

/// A take's file name, like `01 Hook, today's promise.mov`: its place in the
/// grid, then the shot's title made safe for any file system.
String clipFileName(
  int number,
  String shotTitle, {
  required String extension,
  int count = 0,
}) {
  final width = count.toString().length.clamp(2, 4);
  final title = shotTitle
      .replaceAll(RegExp(r'\s*:\s*'), ', ')
      .replaceAll(RegExp(r'[/\\]'), '-')
      .replaceAll(RegExp(r'[*?"<>|\x00-\x1f\x7f]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s.,-]+|[\s.,]+$'), '');
  final short = title.runes.length > 60
      ? String.fromCharCodes(title.runes.take(60))
            .replaceAll(RegExp(r'[\s.,]+$'), '')
      : title;
  final ext = extension.isEmpty ? '.mp4' : extension.toLowerCase();
  final place = number.toString().padLeft(width, '0');
  return short.isEmpty ? '$place$ext' : '$place $short$ext';
}
