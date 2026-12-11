import 'dart:typed_data';

import 'package:photo_manager/photo_manager.dart';

/// A camera roll video as the strip shows it.
class RecentVideo {
  const RecentVideo({required this.id, required this.duration, this.thumbnail});

  /// `localIdentifier` on iOS, the MediaStore `_id` on Android: what
  /// `MediaRepository.record` takes.
  final String id;
  final Duration duration;

  /// Encoded image bytes (JPEG), or null when the phone couldn't make one.
  final Uint8List? thumbnail;
}

/// Thrown when the creator hasn't let the app see their camera roll.
class CameraRollDenied implements Exception {
  const CameraRollDenied();

  @override
  String toString() => "CameraRollDenied: the app can't see the camera roll";
}

/// The newest videos in the camera roll, for picking a clip without leaving
/// the app.
abstract interface class RecentVideos {
  /// Up to [count] videos, newest first, asking for access if it hasn't been
  /// given yet. Throws [CameraRollDenied] when the creator says no.
  Future<List<RecentVideo>> latest(int count);

  /// Opens the phone's settings for this app, where access can be switched
  /// back on once the system stops asking.
  Future<void> openSettings();
}

class PhotoManagerRecentVideos implements RecentVideos {
  const PhotoManagerRecentVideos();

  /// Twice the strip's 64 by 114 thumbnail, so it stays sharp on most phones.
  static const _thumbnail = ThumbnailSize(128, 228);

  @override
  Future<List<RecentVideo>> latest(int count) async {
    final state = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.video,
          mediaLocation: false,
        ),
      ),
    );
    if (!state.hasAccess) throw const CameraRollDenied();
    final filter = FilterOptionGroup(
      orders: [const OrderOption(type: OrderOptionType.createDate, asc: false)],
    );
    final total = await PhotoManager.getAssetCount(
      filterOption: filter,
      type: RequestType.video,
    );
    if (total == 0) return [];
    final assets = await PhotoManager.getAssetListRange(
      start: 0,
      end: total < count ? total : count,
      filterOption: filter,
      type: RequestType.video,
    );
    return Future.wait([
      for (final asset in assets)
        asset
            .thumbnailDataWithSize(_thumbnail, quality: 80)
            .then<Uint8List?>((bytes) => bytes, onError: (_) => null)
            .then(
              (bytes) => RecentVideo(
                id: asset.id,
                duration: asset.videoDuration,
                thumbnail: bytes,
              ),
            ),
    ]);
  }

  @override
  Future<void> openSettings() => PhotoManager.openSetting();
}

/// Recent videos held in memory, standing in for photo_manager in tests.
class FakeRecentVideos implements RecentVideos {
  FakeRecentVideos([List<RecentVideo>? videos]) : videos = videos ?? [];

  /// Newest first.
  final List<RecentVideo> videos;

  /// Set to make [latest] throw [CameraRollDenied], as if the creator said no.
  bool denied = false;
  int requests = 0;
  int settingsOpened = 0;

  @override
  Future<List<RecentVideo>> latest(int count) async {
    requests++;
    if (denied) throw const CameraRollDenied();
    return videos.take(count).toList();
  }

  @override
  Future<void> openSettings() async => settingsOpened++;
}
