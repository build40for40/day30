import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import '../media/video_stitcher.dart';
import 'recent_videos.dart';

abstract interface class GalleryImport {
  /// Opens the phone picker and returns a camera roll video ID. A photo
  /// becomes a still video so it works everywhere a filmed take does.
  /// Null means the creator cancelled the picker.
  Future<String?> pick(Duration? target);
}

class PhoneGalleryImport implements GalleryImport {
  const PhoneGalleryImport();

  @override
  Future<String?> pick(Duration? target) async {
    final selected = await ImagePicker().pickMedia(requestFullMetadata: false);
    if (selected == null) return null;
    if (Platform.isIOS &&
        !(await PhotoManager.getPermissionState(
          requestOption: const PermissionRequestOption(),
        )).hasAccess) {
      // Photos can add an item with add-only access, but Shotlist also needs
      // to read it back to attach it to the shot and export it later.
      throw const CameraRollDenied();
    }
    final file = File(selected.path);
    final mimeType = selected.mimeType ?? lookupMimeType(file.path);
    if (mimeType?.startsWith('video/') ?? false) {
      final saved = await PhotoManager.editor.saveVideo(
        file,
        title: 'shotlist_${p.basename(file.path)}',
      );
      return saved.id;
    }
    if (!(mimeType?.startsWith('image/') ?? false)) {
      throw const FormatException('Unsupported photo or video');
    }

    final temp = await (await getTemporaryDirectory()).createTemp('still_');
    try {
      final video = await MethodChannelVideoStitcher.shared.stillVideo(
        file.path,
        p.join(temp.path, 'photo.mp4'),
        duration: target != null && target > Duration.zero
            ? target
            : const Duration(seconds: 3),
      );
      final saved = await PhotoManager.editor.saveVideo(
        video,
        title: 'shotlist_${p.basenameWithoutExtension(file.path)}.mp4',
      );
      return saved.id;
    } finally {
      await temp.delete(recursive: true);
    }
  }
}
