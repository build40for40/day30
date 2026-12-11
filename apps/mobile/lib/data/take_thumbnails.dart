import 'dart:typed_data';

import 'package:photo_manager/photo_manager.dart';

/// Still pictures of camera roll videos, for the take grid.
abstract interface class TakeThumbnails {
  /// An encoded image (JPEG or PNG) of the video with this platform id. Null
  /// when the video is gone or the phone can't draw one.
  Future<Uint8List?> thumbnail(String platformId);
}

class PhotoManagerTakeThumbnails implements TakeThumbnails {
  const PhotoManagerTakeThumbnails();

  /// 9:16, big enough for a third of a phone's width at 3x.
  static const _size = ThumbnailSize(360, 640);

  @override
  Future<Uint8List?> thumbnail(String platformId) async {
    final asset = await AssetEntity.fromId(platformId);
    return asset?.thumbnailDataWithSize(_size, quality: 80);
  }
}
