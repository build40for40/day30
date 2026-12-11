import 'dart:io';
import 'dart:ui';

import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

/// Hands files to the system share sheet.
abstract interface class ClipSharer {
  /// Completes once the share sheet has closed, with false when the creator
  /// closed it without picking anywhere. [origin] is where the sheet points
  /// from on an iPad.
  Future<bool> share(List<File> files, {Rect? origin});
}

class SharePlusClipSharer implements ClipSharer {
  const SharePlusClipSharer();

  @override
  Future<bool> share(List<File> files, {Rect? origin}) async {
    final names = [for (final file in files) p.basename(file.path)];
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [
          for (final (index, file) in files.indexed)
            XFile(
              file.path,
              name: names[index],
              mimeType: videoMimeType(file.path),
            ),
        ],
        fileNameOverrides: names,
        sharePositionOrigin: origin,
      ),
    );
    // Unavailable means the phone can't say what the creator picked.
    return result.status != ShareResultStatus.dismissed;
  }
}

String videoMimeType(String path) => switch (p.extension(path).toLowerCase()) {
  '.mov' => 'video/quicktime',
  '.m4v' => 'video/x-m4v',
  _ => 'video/mp4',
};
