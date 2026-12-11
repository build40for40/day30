import 'dart:io';
import 'dart:ui';

import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';

import '../data/camera_roll.dart';
import '../data/hand_off_targets.dart';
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
  /// Completes once the share sheet has closed, with false when the creator
  /// closed it without picking anywhere. [origin] is where the sheet points
  /// from on an iPad.
  Future<bool> share(File video, {Rect? origin});
}

class SharePlusVideoSharer implements VideoSharer {
  const SharePlusVideoSharer();

  @override
  Future<bool> share(File video, {Rect? origin}) async {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(video.path, mimeType: 'video/mp4')],
        sharePositionOrigin: origin,
      ),
    );
    // Unavailable means the phone can't say what the creator picked.
    return result.status != ShareResultStatus.dismissed;
  }
}

enum ShareVideoStage { downloading, stitching, saving, sharing }

typedef ShareVideoProgress = void Function(
  ShareVideoStage stage,
  double fraction,
);

class NothingToShare implements Exception {
  const NothingToShare();

  @override
  String toString() => 'NothingToShare: no clips to join';
}

/// A chosen take whose video the camera roll can no longer give us.
class MissingTake implements Exception {
  const MissingTake(this.id);

  /// Its camera roll id.
  final String id;

  @override
  String toString() => 'MissingTake: no video for $id';
}

/// Joins a project's chosen takes into one video, saves it to the camera
/// roll and opens the share sheet with it.
class ShareVideo {
  ShareVideo({
    required this._cameraRoll,
    required this._stitcher,
    required this._tempDir,
    this._saver = const PhotoManagerVideoSaver(),
    this._sharer = const SharePlusVideoSharer(),
  });

  final CameraRoll _cameraRoll;
  final VideoStitcher _stitcher;
  final Future<Directory> Function() _tempDir;
  final VideoSaver _saver;
  final VideoSharer _sharer;

  /// Joins [clips] in the order given, each cut to its
  /// [HandOffClip.length], into a video named after [title]. Returns the
  /// video and whether the creator picked somewhere in the share sheet.
  /// Throws [NothingToShare], [MissingTake] or [StitchException], and saves
  /// and shares nothing when it does.
  Future<({File video, bool sent})> share(
    String title,
    List<HandOffClip> clips, {
    bool withAudio = true,
    ShareVideoProgress? onProgress,
    Rect? shareOrigin,
  }) async {
    if (clips.isEmpty) throw const NothingToShare();

    final takes = <StitchClip>[];
    for (final (index, clip) in clips.indexed) {
      onProgress?.call(ShareVideoStage.downloading, index / clips.length);
      final file = await _cameraRoll.file(
        clip.id,
        onDownload: (fraction) => onProgress?.call(
          ShareVideoStage.downloading,
          (index + fraction) / clips.length,
        ),
      );
      if (file == null) throw MissingTake(clip.id);
      takes.add(StitchClip(path: file.path, duration: clip.length));
    }

    final dir = Directory(p.join((await _tempDir()).path, 'share_video'));
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final name = '${_fileName(title)}.mp4';

    onProgress?.call(ShareVideoStage.stitching, 0);
    final video = await _stitcher.stitch(
      takes,
      p.join(dir.path, name),
      withAudio: withAudio,
      onProgress: (fraction) =>
          onProgress?.call(ShareVideoStage.stitching, fraction),
    );

    onProgress?.call(ShareVideoStage.saving, 0);
    await _saver.save(video, title: name);
    onProgress?.call(ShareVideoStage.sharing, 0);
    return (
      video: video,
      sent: await _sharer.share(video, origin: shareOrigin),
    );
  }

  static String _fileName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
    return cleaned.isEmpty ? 'Shotlist' : cleaned;
  }
}
