import 'dart:io';

import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/media/export_clips.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late ProjectsRepository projects;
  late MediaRepository media;
  late FakeCameraRoll roll;
  late FakePhotoAlbums albums;
  late FakeClipSharer sharer;
  late Directory sandbox;

  setUp(() async {
    db = memoryDatabase();
    final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
    roll = FakeCameraRoll();
    albums = FakePhotoAlbums();
    sharer = FakeClipSharer();
    projects = ProjectsRepository(db, clock);
    media = MediaRepository(db, roll, clock);
    sandbox = await Directory.systemTemp.createTemp('export-clips-test-');
    await addFormat(db);
  });

  tearDown(() async {
    await db.close();
    await sandbox.delete(recursive: true);
  });

  ExportClips exporter(TargetPlatform platform) => ExportClips(
    projects: projects,
    cameraRoll: roll,
    albums: albums,
    sharer: sharer,
    platform: platform,
    tempRoot: () async => Directory(p.join(sandbox.path, 'tmp')),
  );

  Future<int> take(int shotId, String videoId) async {
    roll.add(fakeVideo(videoId));
    roll.files[videoId] = await File(
      p.join(sandbox.path, 'roll', '$videoId.MOV'),
    ).create(recursive: true);
    final asset = await media.record(videoId);
    return projects.addTake(shotId, asset!.id);
  }

  /// A project with one take per shot, `video-1`, `video-2` and so on.
  Future<int> filledProject(List<String> titles) async {
    final id = await projects.create(
      formatId: 'day-in-the-life',
      formatVersion: 1,
      title: 'Day in the life, 11 Dec',
      shots: [for (final title in titles) NewShot(title: title)],
    );
    for (final (index, shot) in (await projects.shots(id)).indexed) {
      await take(shot.id, 'video-${index + 1}');
    }
    return id;
  }

  test(
    'shares every chosen take in grid order, named by place and shot',
    () async {
      final id = await filledProject([
        "Hook: today's promise",
        'Coffee',
        'Commute',
      ]);
      final [hook, coffee, commute] = await projects.shots(id);
      await projects.reorderShots(id, [hook.id, commute.id, coffee.id]);
      roll.downloadSteps = const [0.5];
      final progress = <double>[];

      final result = await exporter(TargetPlatform.android)
          .run(id, onProgress: progress.add);

      expect(sharer.shared.single, [
        "01 Hook, today's promise.mov",
        '02 Commute.mov',
        '03 Coffee.mov',
      ]);
      expect(result.clips, 3);
      expect(progress, [0.5 / 3, 1 / 3, 1.5 / 3, 2 / 3, 2.5 / 3, 1]);
    },
  );

  test('makes awkward shot titles safe for any file system', () {
    expect(
      clipFileName(3, ' Before/after: "the" glow-up?* ', extension: '.MOV'),
      '03 Before-after, the glow-up.mov',
    );
    expect(clipFileName(1, '...', extension: ''), '01.mp4');
    expect(
      clipFileName(7, 'Sign-off', extension: '.mp4', count: 120),
      '007 Sign-off.mp4',
    );
    expect(clipFileName(1, 'a' * 100, extension: '.mp4'), '01 ${'a' * 60}.mp4');
  });

  test(
    'puts the takes in a Photos album named after the project on iOS',
    () async {
      final id = await filledProject(['Hook', 'Coffee', 'Commute']);

      final result = await exporter(TargetPlatform.iOS).run(id);

      expect(result.album, AlbumOutcome.created);
      expect(albums.albums, {
        'Shotlist: Day in the life, 11 Dec': ['video-1', 'video-2', 'video-3'],
      });
      expect(sharer.shared, hasLength(1));
    },
  );

  test('skips the album on Android', () async {
    final id = await filledProject(['Hook', 'Coffee']);

    final result = await exporter(TargetPlatform.android).run(id);

    expect(result.album, AlbumOutcome.skipped);
    expect(albums.albums, isEmpty);
    expect(sharer.shared.single, hasLength(2));
  });

  test(
    'reuses the album on re-export and swaps in newly chosen takes',
    () async {
      final id = await filledProject(['Hook', 'Coffee', 'Commute']);
      final ios = exporter(TargetPlatform.iOS);
      await ios.run(id);

      expect((await ios.run(id)).album, AlbumOutcome.unchanged);

      final [_, coffee, _] = await projects.shots(id);
      await projects.chooseTake(await take(coffee.id, 'video-4'));

      expect((await ios.run(id)).album, AlbumOutcome.updated);
      expect(albums.albums, {
        'Shotlist: Day in the life, 11 Dec': ['video-1', 'video-4', 'video-3'],
      });
    },
  );

  test('still shares when limited access keeps the album out', () async {
    final id = await filledProject(['Hook', 'Coffee']);
    albums.editable = false;

    final result = await exporter(TargetPlatform.iOS).run(id);

    expect(result.album, AlbumOutcome.refused);
    expect(albums.albums, isEmpty);
    expect(sharer.shared.single, hasLength(2));
  });

  test('still shares when Photos fails to make the album', () async {
    final id = await filledProject(['Hook', 'Coffee']);
    albums.fails = true;

    final result = await exporter(TargetPlatform.iOS).run(id);

    expect(result.album, AlbumOutcome.refused);
    expect(sharer.shared.single, hasLength(2));
  });

  test('empties the temporary folder once the share sheet closes', () async {
    final id = await filledProject(['Hook', 'Coffee']);

    await exporter(TargetPlatform.android).run(id);

    expect(sharer.folders.single.existsSync(), isFalse);
    expect(roll.files['video-1']!.existsSync(), isTrue);
  });

  test("names the shots whose takes aren't in the camera roll", () async {
    final id = await filledProject(['Hook', 'Coffee', 'Commute']);
    roll.videos.remove('video-2');

    await expectLater(
      exporter(TargetPlatform.iOS).run(id),
      throwsA(isA<MissingClips>().having((e) => e.shots, 'shots', ['Coffee'])),
    );
    expect(albums.albums, isEmpty);
    expect(sharer.shared, isEmpty);
  });
}
