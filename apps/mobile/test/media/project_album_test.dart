import 'package:day30/media/project_album.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  const title = 'Day in the life, 11 Dec';
  const name = 'Shotlist: Day in the life, 11 Dec';
  late FakePhotoAlbums albums;

  setUp(() => albums = FakePhotoAlbums());

  ProjectAlbum album(TargetPlatform platform) =>
      ProjectAlbum(albums: albums, platform: platform);

  test('makes an album named after the project, in grid order', () async {
    final outcome = await album(TargetPlatform.iOS)
        .fill(title, ['video-2', 'video-1', 'video-3']);

    expect(outcome, AlbumOutcome.created);
    expect(albums.albums, {
      name: ['video-2', 'video-1', 'video-3'],
    });
  });

  test('skips the album on Android', () async {
    final outcome = await album(TargetPlatform.android)
        .fill(title, ['video-1']);

    expect(outcome, AlbumOutcome.skipped);
    expect(albums.albums, isEmpty);
  });

  test('reuses the album and refills it when other takes are chosen', () async {
    final ios = album(TargetPlatform.iOS);
    await ios.fill(title, ['video-1', 'video-2', 'video-3']);

    expect(
      await ios.fill(title, ['video-1', 'video-2', 'video-3']),
      AlbumOutcome.unchanged,
    );
    expect(
      await ios.fill(title, ['video-1', 'video-4', 'video-3']),
      AlbumOutcome.updated,
    );
    expect(albums.albums, {
      name: ['video-1', 'video-4', 'video-3'],
    });
  });

  test('leaves the album out under limited access', () async {
    albums.editable = false;

    final outcome = await album(TargetPlatform.iOS).fill(title, ['video-1']);

    expect(outcome, AlbumOutcome.refused);
    expect(albums.albums, isEmpty);
  });
}
