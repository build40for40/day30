import 'dart:io';

import 'package:photo_manager/photo_manager.dart';

/// What we keep to recognise a video when its platform id stops resolving.
class Fingerprint {
  Fingerprint({
    required DateTime takenAt,
    required this.duration,
    required this.sizeBytes,
    required this.fileName,
  }) : takenAt = DateTime.fromMillisecondsSinceEpoch(
         takenAt.millisecondsSinceEpoch ~/ 1000 * 1000,
         isUtc: true,
       );

  /// To the second, which is all the camera roll and the database keep.
  final DateTime takenAt;
  final Duration duration;
  final int sizeBytes;
  final String fileName;

  @override
  bool operator ==(Object other) =>
      other is Fingerprint &&
      other.takenAt == takenAt &&
      other.duration == duration &&
      other.sizeBytes == sizeBytes &&
      other.fileName == fileName;

  @override
  int get hashCode => Object.hash(takenAt, duration, sizeBytes, fileName);
}

class CameraRollVideo {
  const CameraRollVideo({required this.id, required this.fingerprint});

  /// `localIdentifier` on iOS, the MediaStore `_id` on Android.
  final String id;
  final Fingerprint fingerprint;
}

abstract interface class CameraRoll {
  /// Null when the video was deleted or the app can no longer see it.
  Future<CameraRollVideo?> find(String id);

  /// Videos that might be the one with [fingerprint]: taken around the same
  /// time with about the same length. The caller checks the whole fingerprint.
  Future<List<CameraRollVideo>> candidates(Fingerprint fingerprint);

  /// The video's original file, downloaded from iCloud first when the phone
  /// only keeps a preview. [onProgress] hears how far that download is, from
  /// 0 to 1. Null when the video is gone or won't download.
  Future<File?> originalFile(
    String id, {
    void Function(double progress)? onProgress,
  });
}

class PhotoManagerCameraRoll implements CameraRoll {
  const PhotoManagerCameraRoll();

  static const _slack = Duration(seconds: 1);

  @override
  Future<CameraRollVideo?> find(String id) async {
    final asset = await AssetEntity.fromId(id);
    return asset == null ? null : _video(asset);
  }

  @override
  Future<List<CameraRollVideo>> candidates(Fingerprint fingerprint) async {
    final filter = FilterOptionGroup(
      videoOption: FilterOption(
        durationConstraint: DurationConstraint(
          min: fingerprint.duration > _slack
              ? fingerprint.duration - _slack
              : Duration.zero,
          max: fingerprint.duration + _slack,
        ),
      ),
      createTimeCond: DateTimeCond(
        min: fingerprint.takenAt.subtract(_slack),
        max: fingerprint.takenAt.add(_slack),
      ),
    );
    final count = await PhotoManager.getAssetCount(
      filterOption: filter,
      type: RequestType.video,
    );
    if (count == 0) return [];
    final assets = await PhotoManager.getAssetListRange(
      start: 0,
      end: count,
      filterOption: filter,
      type: RequestType.video,
    );
    return Future.wait(assets.map(_video));
  }

  @override
  Future<File?> originalFile(
    String id, {
    void Function(double progress)? onProgress,
  }) async {
    final asset = await AssetEntity.fromId(id);
    if (asset == null) return null;
    final handler = onProgress != null && Platform.isIOS
        ? PMProgressHandler()
        : null;
    final progress = handler?.stream.listen(
      (state) => onProgress!(state.progress),
    );
    try {
      return await asset.loadFile(isOrigin: true, progressHandler: handler);
    } finally {
      await progress?.cancel();
    }
  }

  static Future<CameraRollVideo> _video(AssetEntity asset) async =>
      CameraRollVideo(
        id: asset.id,
        fingerprint: Fingerprint(
          takenAt: asset.createDateTime,
          duration: asset.videoDuration,
          sizeBytes: await asset.fileSize,
          fileName: await asset.titleAsync,
        ),
      );
}
