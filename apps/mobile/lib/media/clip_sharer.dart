import 'dart:io';
import 'dart:ui';

import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

/// Hands files to the system share sheet.
abstract interface class ClipSharer {
  /// Completes once the share sheet has closed. [origin] is where the sheet
  /// points from on an iPad.
  Future<void> share(List<File> files, {Rect? origin});
}

class SharePlusClipSharer implements ClipSharer {
  const SharePlusClipSharer();

  @override
  Future<void> share(List<File> files, {Rect? origin}) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          for (final file in files)
            XFile(file.path, mimeType: videoMimeType(file.path)),
        ],
        sharePositionOrigin: origin,
      ),
    );
  }
}

String videoMimeType(String path) => switch (p.extension(path).toLowerCase()) {
  '.mov' => 'video/quicktime',
  '.m4v' => 'video/x-m4v',
  _ => 'video/mp4',
};
