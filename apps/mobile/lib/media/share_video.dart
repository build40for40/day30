import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';

import '../data/camera_roll.dart';
import '../data/database.dart';
import '../data/projects_repository.dart';
import 'video_stitcher.dart';

abstract interface class VideoSaver {
  Future<void> save(File video, {required String title});
}

class PhotoManagerVideoSaver implements VideoSaver {
  const PhotoManagerVideoSaver();

  @override
  Future<void> save(File video, {required String title}) =>
      PhotoManager.editor.saveVideo(video, title: title);
}

abstract interface class VideoSharer {
  /// Completes once the share sheet has closed.
  Future<void> share(File video);
}

class SharePlusVideoSharer implements VideoSharer {
  const SharePlusVideoSharer();

  @override
  Future<void> share(File video) => SharePlus.instance.share(
    ShareParams(files: [XFile(video.path, mimeType: 'video/mp4')]),
  );
}

enum ShareVideoStage { downloading, stitching, saving, sharing }

typedef ShareVideoProgress = void Function(
  ShareVideoStage stage,
  double fraction,
);

class NothingToShare implements Exception {
  const NothingToShare();

  @override
  String toString() => 'NothingToShare: no shot has a chosen take';
}

/// A chosen take whose video the camera roll can no longer give us.
class MissingTake implements Exception {
  const MissingTake(this.shot);

  final Shot shot;

  @override
  String toString() => 'MissingTake: no video for "${shot.title}"';
}

/// Joins a project's chosen takes into one video, saves it to the camera
/// roll and opens the share sheet with it.
class ShareVideo {
  ShareVideo({
    required this._projects,
    required this._cameraRoll,
    required this._stitcher,
    required this._tempDir,
    this._saver = const PhotoManagerVideoSaver(),
    this._sharer = const SharePlusVideoSharer(),
  });

  final ProjectsRepository _projects;
  final CameraRoll _cameraRoll;
  final VideoStitcher _stitcher;
  final Future<Directory> Function() _tempDir;
  final VideoSaver _saver;
  final VideoSharer _sharer;

  /// Returns the stitched file. Throws [NothingToShare], [MissingTake] or
  /// [StitchException], and saves and shares nothing when it does.
  Future<File> share(
    Project project, {
    bool withAudio = true,
    ShareVideoProgress? onProgress,
  }) async {
    final takes = await _projects.chosenTakes(project.id);
    if (takes.isEmpty) throw const NothingToShare();

    final clips = <StitchClip>[];
    for (final (index, take) in takes.indexed) {
      onProgress?.call(ShareVideoStage.downloading, index / takes.length);
      final file = await _cameraRoll.file(
        take.asset.platformId,
        onDownload: (fraction) => onProgress?.call(
          ShareVideoStage.downloading,
          (index + fraction) / takes.length,
        ),
      );
      if (file == null) throw MissingTake(take.shot);
      clips.add(
        StitchClip(path: file.path, duration: take.shot.targetDuration),
      );
    }

    final dir = Directory(p.join((await _tempDir()).path, 'share_video'));
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final name = '${_fileName(project.title)}.mp4';

    onProgress?.call(ShareVideoStage.stitching, 0);
    final video = await _stitcher.stitch(
      clips,
      p.join(dir.path, name),
      withAudio: withAudio,
      onProgress: (fraction) =>
          onProgress?.call(ShareVideoStage.stitching, fraction),
    );

    onProgress?.call(ShareVideoStage.saving, 0);
    await _saver.save(video, title: name);
    onProgress?.call(ShareVideoStage.sharing, 0);
    await _sharer.share(video);
    return video;
  }

  static String _fileName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
    return cleaned.isEmpty ? 'Shotlist' : cleaned;
  }
}
