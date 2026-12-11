import 'dart:io';

import 'package:day30/data/hand_off_targets.dart';
import 'package:day30/media/export_clips.dart';
import 'package:day30/media/project_album.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fakes.dart';

void main() {
  const title = 'Day in the life, 11 Dec';
  late FakeCameraRoll roll;
  late FakePhotoAlbums albums;
  late FakeClipSharer sharer;
  late Directory sandbox;

  setUp(() async {
    roll = FakeCameraRoll();
    albums = FakePhotoAlbums();
    sharer = FakeClipSharer();
    sandbox = await Directory.systemTemp.createTemp('export-clips-test-');
  });

  tearDown(() => sandbox.delete(recursive: true));

  ExportClips exporter(TargetPlatform platform) => ExportClips(
    cameraRoll: roll,
    sharer: sharer,
    album: ProjectAlbum(albums: albums, platform: platform),
    tempRoot: () async => Directory(p.join(sandbox.path, 'tmp')),
  );

  /// A clip per name, `video-1`, `video-2` and so on, each in the camera
  /// roll as an iPhone `.MOV`.
  Future<List<HandOffClip>> filmed(List<String> names) async {
    final clips = <HandOffClip>[];
    for (final (index, name) in names.indexed) {
      final id = 'video-${index + 1}';
      roll.add(fakeVideo(id));
      roll.files[id] = await File(p.join(sandbox.path, 'roll', '$id.MOV'))
          .create(recursive: true);
      clips.add(HandOffClip(id: id, name: name));
    }
    return clips;
  }

  test('shares every clip in the order given, named with its own '
      'extension', () async {
    final clips = await filmed([
      "01 Hook, today's promise",
      '02 Commute',
      '03 Coffee',
    ]);
    roll.files['video-3'] = await File(p.join(sandbox.path, 'roll', 'video-3'))
        .create(recursive: true);
    roll.downloadSteps = const [0.5];
    final progress = <double>[];

    final result = await exporter(TargetPlatform.android)
        .run(title, clips, onProgress: progress.add);

    expect(sharer.shared.single, [
      "01 Hook, today's promise.mov",
      '02 Commute.mov',
      '03 Coffee.mp4',
    ]);
    expect(result.clips, 3);
    expect(result.sent, isTrue);
    expect(progress, [0.5 / 3, 1 / 3, 1.5 / 3, 2 / 3, 2.5 / 3, 1]);
  });

  test(
    'puts the takes in a Photos album named after the project on iOS',
    () async {
      final clips = await filmed(['01 Hook', '02 Coffee', '03 Commute']);

      final result = await exporter(TargetPlatform.iOS).run(title, clips);

      expect(result.album, AlbumOutcome.created);
      expect(albums.albums, {
        'Shotlist: Day in the life, 11 Dec': ['video-1', 'video-2', 'video-3'],
      });
      expect(sharer.shared, hasLength(1));
    },
  );

  test('still shares when Photos fails to make the album', () async {
    final clips = await filmed(['01 Hook', '02 Coffee']);
    albums.fails = true;

    final result = await exporter(TargetPlatform.iOS).run(title, clips);

    expect(result.album, AlbumOutcome.refused);
    expect(sharer.shared.single, hasLength(2));
  });

  test(
    'says when the creator closes the share sheet without picking',
    () async {
      final clips = await filmed(['01 Hook', '02 Coffee']);
      sharer.dismiss = true;

      final result = await exporter(TargetPlatform.android).run(title, clips);

      expect(result.sent, isFalse);
      expect(sharer.folders.single.existsSync(), isFalse);
    },
  );

  test('empties the temporary folder once the share sheet closes', () async {
    final clips = await filmed(['01 Hook', '02 Coffee']);

    await exporter(TargetPlatform.android).run(title, clips);

    expect(sharer.folders.single.existsSync(), isFalse);
    expect(roll.files['video-1']!.existsSync(), isTrue);
  });

  test("names the clips that aren't in the camera roll", () async {
    final clips = await filmed(['01 Hook', '02 Coffee', '03 Commute']);
    roll.videos.remove('video-2');

    await expectLater(
      exporter(TargetPlatform.iOS).run(title, clips),
      throwsA(isA<MissingClips>().having((e) => e.ids, 'ids', ['video-2'])),
    );
    expect(albums.albums, isEmpty);
    expect(sharer.shared, isEmpty);
  });
}
