import 'package:flutter/foundation.dart';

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

/// A project's chosen takes as a Photos album on iOS, like "Shotlist: Day in
/// the life, 11 Dec". The first step of Export clips. It never throws: when
/// Photos says no, the outcome says so and the export carries on.
class ProjectAlbum {
  const ProjectAlbum({
    this._albums = const PhotoManagerAlbums(),
    this._platform,
  });

  final PhotoAlbums _albums;
  final TargetPlatform? _platform;

  static String nameFor(String projectTitle) => 'Shotlist: $projectTitle';

  /// Puts the videos with [videoIds] in the project's album, in the order
  /// given, making the album or reusing the one already there.
  Future<AlbumOutcome> fill(String projectTitle, List<String> videoIds) async {
    if ((_platform ?? defaultTargetPlatform) != TargetPlatform.iOS) {
      return AlbumOutcome.skipped;
    }
    final name = nameFor(projectTitle);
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
