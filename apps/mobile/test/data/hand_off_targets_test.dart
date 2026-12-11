import 'dart:io';
import 'dart:ui';

import 'package:day30/data/hand_off_targets.dart';
import 'package:day30/media/project_album.dart';
import 'package:day30/media/video_stitcher.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fakes.dart';

void main() {
  late FakeCameraRoll roll;
  late FakePhotoAlbums albums;
  late FakeClipSharer clipSharer;
  late FakeVideoStitcher stitcher;
  late FakeVideoSharer videoSharer;
  late Directory sandbox;
  late PhoneHandOffTargets phone;
  late List<HandOffClip> clips;
  var photos = true;

  setUp(() async {
    photos = true;
    roll = FakeCameraRoll();
    albums = FakePhotoAlbums();
    clipSharer = FakeClipSharer();
    stitcher = FakeVideoStitcher();
    videoSharer = FakeVideoSharer();
    sandbox = await Directory.systemTemp.createTemp('hand-off-targets-test-');
    phone = PhoneHandOffTargets(
      cameraRoll: roll,
      clipSharer: clipSharer,
      album: ProjectAlbum(albums: albums, platform: TargetPlatform.iOS),
      stitcher: stitcher,
      videoSaver: FakeVideoSaver(),
      videoSharer: videoSharer,
      tempRoot: () async => sandbox,
      photoAccess: () async => photos,
    );
    clips = [];
    for (final id in ['hook', 'coffee']) {
      roll.add(fakeVideo(id));
      roll.files[id] = await File(p.join(sandbox.path, 'roll', '$id.MOV'))
          .create(recursive: true);
      clips.add(
        HandOffClip(id: id, name: id, length: const Duration(seconds: 3)),
      );
    }
  });

  tearDown(() => sandbox.delete(recursive: true));

  test('can share a video', () {
    expect(phone.canShareVideo, isTrue);
  });

  test('exports the clips into an album named after the project', () async {
    final result = await phone.exportClips(clips, title: 'Day in the life');

    expect(result.sent, isTrue);
    expect(albums.albums, {
      'Shotlist: Day in the life': ['hook', 'coffee'],
    });
    expect(clipSharer.shared.single, ['hook.mov', 'coffee.mov']);
  });

  test('asks for the camera roll first and sends nothing without it', () async {
    photos = false;

    for (final send in [
      () => phone.exportClips(clips, title: 'Day in the life'),
      () => phone.shareVideo(clips, title: 'Day in the life'),
    ]) {
      await expectLater(send(), throwsA(isA<HandOffFailed>()));
    }
    expect(albums.albums, isEmpty);
    expect(clipSharer.shared, isEmpty);
    expect(videoSharer.shared, isEmpty);
  });

  test('both point the share sheet where they were told to', () async {
    const origin = Rect.fromLTWH(20, 700, 350, 48);

    await phone.exportClips(
      clips,
      title: 'Day in the life',
      shareOrigin: origin,
    );
    await phone.shareVideo(
      clips,
      title: 'Day in the life',
      shareOrigin: origin,
    );

    expect(clipSharer.origins, [origin]);
    expect(videoSharer.origins, [origin]);
  });

  test('a closed share sheet comes back as dismissed from both', () async {
    clipSharer.dismiss = true;
    videoSharer.dismiss = true;

    for (final result in [
      await phone.exportClips(clips, title: 'Day in the life'),
      await phone.shareVideo(clips, title: 'Day in the life'),
    ]) {
      expect(result.sent, isFalse);
      expect(result.missing, isEmpty);
    }
  });

  test('a take gone from the camera roll comes back by id from both', () async {
    roll.videos.remove('coffee');
    roll.files.remove('coffee');

    final exported = await phone.exportClips(clips, title: 'Day in the life');
    final shared = await phone.shareVideo(clips, title: 'Day in the life');

    expect(exported.missing, ['coffee']);
    expect(shared.missing, ['coffee']);
    expect(clipSharer.shared, isEmpty);
    expect(stitcher.clips, isNull);
  });

  test('anything else that goes wrong is a HandOffFailed', () async {
    roll.files['coffee'] = File(p.join(sandbox.path, 'nowhere', 'coffee.MOV'));
    stitcher.error = const StitchException('encoder gave up');

    await expectLater(
      phone.exportClips(clips, title: 'Day in the life'),
      throwsA(isA<HandOffFailed>()),
    );
    await expectLater(
      phone.shareVideo(clips, title: 'Day in the life'),
      throwsA(isA<HandOffFailed>()),
    );
  });

  test('Share video reports downloading and joining as one bar', () async {
    roll.downloadSteps = const [0.5];
    stitcher.progressSteps = const [0.5, 1];
    final progress = <double>[];

    final result = await phone.shareVideo(
      clips,
      title: 'Day in the life',
      onProgress: progress.add,
    );

    expect(result.sent, isTrue);
    expect(
      progress,
      pairwiseCompare(
        <double>[0, 0.075, 0.15, 0.225, 0.3, 0.65, 1, 1, 1],
        (double expected, double actual) => (expected - actual).abs() < 1e-9,
        'close to',
      ),
    );
  });
}
