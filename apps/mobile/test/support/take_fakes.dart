import 'dart:convert';
import 'dart:typed_data';

import 'package:day30/data/take_thumbnails.dart';

/// A 1x1 PNG, so a fake thumbnail is still a picture Flutter can decode.
final onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

/// Thumbnails held in memory, standing in for photo_manager. Every video
/// gets the same one pixel picture unless its id is in [none].
class FakeTakeThumbnails implements TakeThumbnails {
  final none = <String>{};
  final asked = <String>[];

  @override
  Future<Uint8List?> thumbnail(String platformId) async {
    asked.add(platformId);
    return none.contains(platformId) ? null : onePixelPng;
  }
}
