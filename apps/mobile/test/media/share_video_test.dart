import 'dart:io';

import 'package:day30/data/hand_off_targets.dart';
import 'package:day30/media/share_video.dart';
import 'package:day30/media/video_stitcher.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  const title = 'Day in the life: 11/12';
  late FakeCameraRoll roll;
  late Directory temp;
  late List<String> log;
  late FakeVideoStitcher stitcher;
  late FakeVideoSaver saver;
  late FakeVideoSharer sharer;
  late ShareVideo shareVideo;

  setUp(() async {
    roll = FakeCameraRoll();
    temp = await Directory.systemTemp.createTemp('share_video_test');
    log = [];
    stitcher = FakeVideoStitcher(log: log);
    saver = FakeVideoSaver(log: log);
    sharer = FakeVideoSharer(log: log);
    shareVideo = ShareVideo(
      cameraRoll: roll,
      stitcher: stitcher,
      tempDir: () async => temp,
      saver: saver,
      sharer: sharer,
    );
  });

  tearDown(() => temp.delete(recursive: true));

  /// A clip per entry, each in the camera roll as `video-<name>`.
  List<HandOffClip> filmed(List<(String, Duration?)> shots) {
    final clips = <HandOffClip>[];
    for (final (name, length) in shots) {
      final id = 'video-$name';
      roll.add(fakeVideo(id));
      roll.files[id] = File('/originals/$name.mov');
      clips.add(HandOffClip(id: id, name: name, length: length));
    }
    return clips;
  }

  test(
    'stitches the clips in the order given, each cut to its length',
    () async {
      final clips = filmed([
        ('Coffee', const Duration(milliseconds: 2500)),
        ('Hook', const Duration(seconds: 3)),
        ('Sign-off', null),
      ]);

      await shareVideo.share(title, clips);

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
    final clips = filmed([('Hook', const Duration(seconds: 3))]);

    await shareVideo.share(title, clips, withAudio: false);

    expect(stitcher.withAudio, isFalse);
  });

  test('saves the video to the camera roll, then shares it', () async {
    final clips = filmed([('Hook', const Duration(seconds: 3))]);

    final result = await shareVideo.share(title, clips);

    expect(log, ['stitch', 'save', 'share']);
    expect(saver.saved, [(result.video.path, 'Day in the life 1112.mp4')]);
    expect(sharer.shared, [result.video.path]);
    expect(result.video.path, startsWith(temp.path));
    expect(result.sent, isTrue);
  });

  test('says when the creator closes the share sheet without picking, '
      'keeping the saved video', () async {
    final clips = filmed([('Hook', const Duration(seconds: 3))]);
    sharer.dismiss = true;

    final result = await shareVideo.share(title, clips);

    expect(result.sent, isFalse);
    expect(saver.saved, hasLength(1));
  });

  test('reports downloads across the takes, then stitching', () async {
    final clips = filmed([
      ('Hook', const Duration(seconds: 3)),
      ('Coffee', const Duration(seconds: 3)),
    ]);
    roll.downloadSteps = [0.5];
    stitcher.progressSteps = [0.5, 1];
    final progress = <(ShareVideoStage, double)>[];

    await shareVideo.share(
      title,
      clips,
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

  test('names the clip whose take is gone, and stitches nothing', () async {
    final clips = filmed([
      ('Hook', const Duration(seconds: 3)),
      ('Coffee', const Duration(seconds: 3)),
    ]);
    roll.files.remove('video-Coffee');

    await expectLater(
      shareVideo.share(title, clips),
      throwsA(isA<MissingTake>().having((e) => e.id, 'id', 'video-Coffee')),
    );
    expect(log, isEmpty);
  });

  test('saves and shares nothing when stitching fails', () async {
    final clips = filmed([('Hook', const Duration(seconds: 3))]);
    stitcher.error = const StitchException('encoder gave up');

    await expectLater(
      shareVideo.share(title, clips),
      throwsA(isA<StitchException>()),
    );
    expect(log, ['stitch']);
  });

  test('has nothing to share without a clip', () async {
    await expectLater(
      shareVideo.share(title, const []),
      throwsA(isA<NothingToShare>()),
    );
    expect(log, isEmpty);
  });
}
