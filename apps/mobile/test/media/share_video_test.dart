import 'dart:io';

import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/media/share_video.dart';
import 'package:day30/media/video_stitcher.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late ProjectsRepository projects;
  late MediaRepository media;
  late FakeCameraRoll roll;
  late Directory temp;
  late List<String> log;
  late FakeVideoStitcher stitcher;
  late FakeVideoSaver saver;
  late FakeVideoSharer sharer;
  late ShareVideo shareVideo;

  setUp(() async {
    db = memoryDatabase();
    final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
    roll = FakeCameraRoll();
    projects = ProjectsRepository(db, clock);
    media = MediaRepository(db, roll, clock);
    temp = await Directory.systemTemp.createTemp('share_video_test');
    log = [];
    stitcher = FakeVideoStitcher(log: log);
    saver = FakeVideoSaver(log: log);
    sharer = FakeVideoSharer(log: log);
    shareVideo = ShareVideo(
      projects: projects,
      cameraRoll: roll,
      stitcher: stitcher,
      tempDir: () async => temp,
      saver: saver,
      sharer: sharer,
    );
    await addFormat(db);
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  /// A project with a shot per entry, each filmed with one take.
  Future<Project> filmed(List<(String, Duration?)> shots) async {
    final id = await projects.create(
      formatId: 'day-in-the-life',
      formatVersion: 1,
      title: 'Day in the life: 11/12',
      shots: [
        for (final (title, duration) in shots)
          NewShot(title: title, targetDuration: duration),
      ],
    );
    for (final shot in await projects.shots(id)) {
      final platformId = 'video-${shot.title}';
      roll.add(fakeVideo(platformId));
      roll.files[platformId] = File('/originals/${shot.title}.mov');
      await projects.addTake(shot.id, (await media.record(platformId))!.id);
    }
    return projects.project(id);
  }

  test(
    'stitches the chosen takes in grid order with their shot durations',
    () async {
      final project = await filmed([
        ('Hook', const Duration(seconds: 3)),
        ('Coffee', const Duration(milliseconds: 2500)),
        ('Sign-off', null),
      ]);
      final [hook, coffee, signOff] = await projects.shots(project.id);
      await projects.reorderShots(project.id, [coffee.id, hook.id, signOff.id]);

      await shareVideo.share(project);

      expect(stitcher.clips!.map((c) => c.path), [
        '/originals/Coffee.mov',
        '/originals/Hook.mov',
        '/originals/Sign-off.mov',
      ]);
      expect(stitcher.clips!.map((c) => c.duration), [
        const Duration(milliseconds: 2500),
        const Duration(seconds: 3),
        null,
      ]);
      expect(stitcher.withAudio, isTrue);
    },
  );

  test('can leave the sound out', () async {
    final project = await filmed([('Hook', const Duration(seconds: 3))]);

    await shareVideo.share(project, withAudio: false);

    expect(stitcher.withAudio, isFalse);
  });

  test('saves the video to the camera roll, then shares it', () async {
    final project = await filmed([('Hook', const Duration(seconds: 3))]);

    final video = await shareVideo.share(project);

    expect(log, ['stitch', 'save', 'share']);
    expect(saver.saved, [(video.path, 'Day in the life 1112.mp4')]);
    expect(sharer.shared, [video.path]);
    expect(video.path, startsWith(temp.path));
  });

  test('reports downloads across the takes, then stitching', () async {
    final project = await filmed([
      ('Hook', const Duration(seconds: 3)),
      ('Coffee', const Duration(seconds: 3)),
    ]);
    roll.downloadSteps = [0.5];
    stitcher.progressSteps = [0.5, 1];
    final progress = <(ShareVideoStage, double)>[];

    await shareVideo.share(
      project,
      onProgress: (stage, fraction) => progress.add((stage, fraction)),
    );

    expect(progress, [
      (ShareVideoStage.downloading, 0),
      (ShareVideoStage.downloading, 0.25),
      (ShareVideoStage.downloading, 0.5),
      (ShareVideoStage.downloading, 0.75),
      (ShareVideoStage.stitching, 0),
      (ShareVideoStage.stitching, 0.5),
      (ShareVideoStage.stitching, 1),
      (ShareVideoStage.saving, 0),
      (ShareVideoStage.sharing, 0),
    ]);
  });

  test('names the shot whose take is gone, and stitches nothing', () async {
    final project = await filmed([
      ('Hook', const Duration(seconds: 3)),
      ('Coffee', const Duration(seconds: 3)),
    ]);
    roll.files.remove('video-Coffee');

    await expectLater(
      shareVideo.share(project),
      throwsA(isA<MissingTake>().having((e) => e.shot.title, 'shot', 'Coffee')),
    );
    expect(log, isEmpty);
  });

  test('saves and shares nothing when stitching fails', () async {
    final project = await filmed([('Hook', const Duration(seconds: 3))]);
    stitcher.error = const StitchException('encoder gave up');

    await expectLater(
      shareVideo.share(project),
      throwsA(isA<StitchException>()),
    );
    expect(log, ['stitch']);
  });

  test('has nothing to share without a chosen take', () async {
    final id = await projects.create(
      formatId: 'day-in-the-life',
      formatVersion: 1,
      title: 'Empty',
      shots: [const NewShot(title: 'Hook')],
    );

    await expectLater(
      shareVideo.share(await projects.project(id)),
      throwsA(isA<NothingToShare>()),
    );
    expect(log, isEmpty);
  });
}
