import 'dart:async';

import 'package:day30/clock.dart';
import 'package:day30/data/camera_roll.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/hand_off_targets.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/hand_off.dart';
import 'package:day30/templates.dart';
import 'package:day30/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
  final template = Template.fromJson(fakeFormatJson());
  late AppDatabase db;
  late ProjectsRepository projects;
  late HandOffProjects handOffs;
  late FakeCameraRoll cameraRoll;
  late MediaRepository media;
  late FakeHandOffTargets targets;
  late int projectId;
  late List<Shot> shots;

  setUp(() async {
    db = memoryDatabase();
    projects = ProjectsRepository(db, clock);
    handOffs = HandOffProjects(db);
    cameraRoll = FakeCameraRoll();
    media = MediaRepository(db, cameraRoll, clock);
    targets = FakeHandOffTargets();
    await addFormat(db);
    projectId = await projects.start(template);
    shots = await projects.shots(projectId);
  });

  tearDown(() => db.close());

  /// Puts a video in the camera roll and adds it to the shot as a take.
  Future<int> film(Shot shot, String id, Duration length) async {
    cameraRoll.add(
      CameraRollVideo(
        id: id,
        fingerprint: Fingerprint(
          takenAt: clock.now(),
          duration: length,
          sizeBytes: 1000,
          fileName: '$id.MOV',
        ),
      ),
    );
    final asset = await media.record(id);
    return projects.addTake(shot.id, asset!.id);
  }

  /// A take for every shot, filmed out of shot order.
  Future<void> filmAll() async {
    await film(shots[2], 'sign-off', const Duration(milliseconds: 4400));
    await film(shots[0], 'hook', const Duration(seconds: 3));
    await film(shots[1], 'commute', const Duration(seconds: 58));
  }

  Future<void> showHandOff(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: Scaffold(
          body: HandOffScreen(
            projects: projects,
            handOffs: handOffs,
            media: media,
            targets: targets,
            projectId: projectId,
            template: template,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  String shown(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  bool enabled(WidgetTester tester, String key) =>
      tester.widget<ButtonStyleButton>(find.byKey(Key(key))).enabled;

  Finder inRow(int number, String text) => find.descendant(
    of: find.byKey(Key('hand-off-row-$number')),
    matching: find.text(text),
  );

  Color segment(WidgetTester tester, int number) =>
      (tester.widget<Container>(find.byKey(Key('segment-$number'))).decoration!
              as ShapeDecoration)
          .color!;

  const clips = [
    HandOffClip(
      id: 'hook',
      name: "01 Hook, today's promise",
      length: Duration(seconds: 3),
    ),
    HandOffClip(
      id: 'commute',
      name: '02 Commute time-lapse',
      length: Duration(seconds: 4),
    ),
    HandOffClip(
      id: 'sign-off',
      name: '03 Sign-off, walking',
      length: Duration(seconds: 4),
    ),
  ];

  Future<ProjectStatus> status(WidgetTester tester) async =>
      (await tester.runAsync(() => projects.project(projectId)))!.status;

  testWidgets('lists the chosen takes in shot order with the total', (
    tester,
  ) async {
    await filmAll();
    // A second take of the hook, picked over the first.
    await projects.chooseTake(
      await film(shots[0], 'hook-2', const Duration(seconds: 2)),
    );

    await showHandOff(tester);

    expect(shown(tester, 'poster-title'), "THAT'S A WRAP");
    expect(shown(tester, 'shots-ready'), '3 of 3 shots');
    for (final number in [1, 2, 3]) {
      expect(segment(tester, number), Flavour.tangerine.pop);
    }
    expect(find.text('They go to your editor in this order.'), findsOneWidget);
    expect(inRow(1, "Hook: today's promise"), findsOneWidget);
    expect(inRow(1, '2s'), findsOneWidget);
    expect(inRow(2, 'Commute time-lapse'), findsOneWidget);
    expect(inRow(2, '58s'), findsOneWidget);
    expect(inRow(3, 'Sign-off, walking'), findsOneWidget);
    expect(inRow(3, '4s'), findsOneWidget);
    final tops = [
      for (final number in [1, 2, 3])
        tester.getTopLeft(find.byKey(Key('hand-off-row-$number'))).dy,
    ];
    expect(tops[0] < tops[1] && tops[1] < tops[2], isTrue);
    expect(tester.getSize(find.byKey(const Key('hand-off-row-1'))).height, 44);
    expect(shown(tester, 'running-time'), '1m 04s');
  });

  testWidgets('offers Share video as the primary and Export clips beside it', (
    tester,
  ) async {
    await filmAll();

    await showHandOff(tester);

    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.byType(OutlinedButton), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Share video'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Export clips'), findsOneWidget);
    expect(enabled(tester, 'share-video'), isTrue);
    expect(enabled(tester, 'export-clips'), isTrue);
    expect(find.byKey(const Key('share-video-soon')), findsNothing);
    for (final key in ['share-video', 'export-clips']) {
      expect(tester.getSize(find.byKey(Key(key))).height, 48);
    }
    expect(find.textContaining('album'), findsNothing);
    for (final app in ['Instagram', 'TikTok', 'CapCut']) {
      expect(find.text(app), findsNothing);
    }
  });

  testWidgets('says Share video is coming soon where it is not built', (
    tester,
  ) async {
    await filmAll();
    targets.canShareVideo = false;

    await showHandOff(tester);

    expect(
      shown(tester, 'share-video-soon'),
      'Share video is coming soon. For now, export your clips and join '
      'them in your editor.',
    );
    expect(enabled(tester, 'share-video'), isFalse);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Export clips'), findsOneWidget);
    expect(enabled(tester, 'export-clips'), isTrue);

    await tester.tap(find.byKey(const Key('share-video')), warnIfMissed: false);
    await settle(tester);
    expect(targets.videos, isEmpty);
    expect(find.byKey(const Key('joining')), findsNothing);

    await tester.tap(find.byKey(const Key('export-clips')));
    await settle(tester);
    expect(targets.exported.single.clips, clips);
    expect(await status(tester), ProjectStatus.handedOff);
  });

  testWidgets('exports the clips numbered in shot order and marks the '
      'project', (tester) async {
    await filmAll();
    await showHandOff(tester);

    await tester.tap(find.byKey(const Key('export-clips')));
    await settle(tester);

    expect(targets.exported, hasLength(1));
    expect(targets.exported.single.title, 'Day in the life, 11 Dec');
    expect(targets.exported.single.clips, clips);
    expect(targets.videos, isEmpty);
    expect(
      shown(tester, 'hand-off-done'),
      'Your 3 clips went out, numbered in shot order.',
    );
    expect(enabled(tester, 'export-clips'), isTrue);
    expect(await status(tester), ProjectStatus.handedOff);
  });

  testWidgets('closing the share sheet without picking marks nothing', (
    tester,
  ) async {
    await filmAll();
    await showHandOff(tester);
    targets.dismiss = true;

    await tester.tap(find.byKey(const Key('export-clips')));
    await settle(tester);

    expect(find.byKey(const Key('hand-off-done')), findsNothing);
    expect(find.byKey(const Key('hand-off-problem')), findsNothing);
    expect(enabled(tester, 'export-clips'), isTrue);
    expect(await status(tester), ProjectStatus.planning);
  });

  testWidgets('shares the video, showing how far the joining has got', (
    tester,
  ) async {
    await filmAll();
    await showHandOff(tester);
    targets.progress = const [0.4];
    targets.joining = Completer<void>();

    await tester.tap(find.byKey(const Key('share-video')));
    await settle(tester);

    expect(shown(tester, 'joining'), 'Joining your takes, 40%');
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('joining-progress')),
          )
          .value,
      0.4,
    );
    expect(enabled(tester, 'share-video'), isFalse);
    expect(enabled(tester, 'export-clips'), isFalse);
    expect(await status(tester), ProjectStatus.planning);

    targets.joining!.complete();
    await settle(tester);

    expect(targets.videos, hasLength(1));
    expect(targets.videos.single.title, 'Day in the life, 11 Dec');
    expect(targets.videos.single.clips, clips);
    expect(targets.exported, isEmpty);
    expect(find.byKey(const Key('joining')), findsNothing);
    expect(
      shown(tester, 'hand-off-done'),
      "Your video went out. It's in your camera roll too.",
    );
    expect(enabled(tester, 'share-video'), isTrue);
    expect(await status(tester), ProjectStatus.handedOff);
  });

  testWidgets('says so when the takes could not be joined', (tester) async {
    await filmAll();
    await showHandOff(tester);
    targets.joining = Completer<void>();

    await tester.tap(find.byKey(const Key('share-video')));
    await settle(tester);
    targets.failure = const HandOffFailed('export session failed');
    targets.joining!.complete();
    await settle(tester);

    expect(
      shown(tester, 'hand-off-problem'),
      "Couldn't join your takes. Have another go.",
    );
    expect(find.byKey(const Key('joining')), findsNothing);
    expect(enabled(tester, 'share-video'), isTrue);
    expect(enabled(tester, 'export-clips'), isTrue);
    expect(targets.videos, isEmpty);
    expect(await status(tester), ProjectStatus.planning);
  });

  testWidgets('points the share sheet at the button that was tapped', (
    tester,
  ) async {
    await filmAll();
    await showHandOff(tester);

    for (final button in ['export-clips', 'share-video']) {
      await tester.tap(find.byKey(Key(button)));
      await settle(tester);
    }

    expect(targets.origins, [
      tester.getRect(find.byKey(const Key('export-clips'))),
      tester.getRect(find.byKey(const Key('share-video'))),
    ]);
  });

  testWidgets('a handed off project can still be sent again', (tester) async {
    await filmAll();
    await handOffs.markHandedOff(projectId);

    await showHandOff(tester);

    expect(enabled(tester, 'share-video'), isTrue);
    expect(enabled(tester, 'export-clips'), isTrue);
  });

  testWidgets('says which shots are still empty and offers nothing', (
    tester,
  ) async {
    await film(shots[0], 'hook', const Duration(seconds: 3));

    await showHandOff(tester);

    expect(shown(tester, 'poster-title'), 'NOT A WRAP YET');
    expect(shown(tester, 'shots-ready'), '1 of 3 shots');
    expect(segment(tester, 1), Flavour.tangerine.pop);
    expect(segment(tester, 2), Brand.white);
    expect(
      shown(tester, 'shots-empty'),
      'Shots 2 and 3 are still empty. Fill them in the grid and come back.',
    );
    expect(inRow(1, '3s'), findsOneWidget);
    expect(inRow(2, 'Empty'), findsOneWidget);
    expect(inRow(3, 'Empty'), findsOneWidget);
    expect(find.byKey(const Key('running-time')), findsNothing);
    expect(find.byKey(const Key('hand-off-order')), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('calls out a chosen take that has left the camera roll', (
    tester,
  ) async {
    await filmAll();
    cameraRoll.videos.remove('commute');

    await showHandOff(tester);

    expect(shown(tester, 'poster-title'), 'NOT A WRAP YET');
    expect(
      shown(tester, 'clips-missing'),
      "The clip for shot 2 isn't in your camera roll any more. Pick "
      'another take in the grid and come back.',
    );
    expect(inRow(2, 'Clip missing'), findsOneWidget);
    expect(inRow(1, '3s'), findsOneWidget);
    expect(segment(tester, 2), Brand.white);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('a clip lost at the last moment is called out, not sent', (
    tester,
  ) async {
    await filmAll();
    await showHandOff(tester);
    cameraRoll.videos.remove('sign-off');
    targets.gone.add('sign-off');

    await tester.tap(find.byKey(const Key('export-clips')));
    await settle(tester);

    expect(targets.exported, isEmpty);
    expect(inRow(3, 'Clip missing'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(await status(tester), ProjectStatus.planning);
  });

  testWidgets('says so when the clips could not be exported', (tester) async {
    await filmAll();
    await showHandOff(tester);
    targets.failure = const HandOffFailed('no access');

    await tester.tap(find.byKey(const Key('export-clips')));
    await settle(tester);

    expect(
      shown(tester, 'hand-off-problem'),
      "Couldn't get your clips to the share sheet. Check Shotlist can see "
      'your camera roll and try again.',
    );
    expect(enabled(tester, 'export-clips'), isTrue);
    expect(await status(tester), ProjectStatus.planning);
  });

  test('clip names carry the grid order and are safe as file names', () {
    expect(clipName(1, "Hook: today's promise"), "01 Hook, today's promise");
    expect(clipName(12, 'Sign-off, walking', of: 12), '12 Sign-off, walking');
    expect(clipName(7, 'Lunch', of: 120), '007 Lunch');
    expect(clipName(2, 'Before/after: "wow"?'), '02 Before after, wow');
    expect(clipName(3, '  '), '03');
    expect(clipName(6, '...'), '06');
    expect(clipName(4, 'Wait for it...'), '04 Wait for it');
    expect(clipName(5, 'a' * 80), '05 ${'a' * 60}');
    expect(clipName(8, '${'a' * 59}👋🏽 hi'), '08 ${'a' * 59}👋🏽');
    final names = [for (var n = 1; n <= 11; n++) clipName(n, 'Shot', of: 11)];
    expect([...names]..sort(), names);
  });

  test('running times read in seconds, then minutes', () {
    expect(runningTime(const Duration(milliseconds: 3400)), '3s');
    expect(runningTime(const Duration(seconds: 59)), '59s');
    expect(runningTime(const Duration(seconds: 60)), '1m 00s');
    expect(runningTime(const Duration(seconds: 125)), '2m 05s');
  });
}

/// Lets the screen's database reads and writes finish, then draws the result.
Future<void> settle(WidgetTester tester) async {
  for (var turn = 0; turn < 5; turn++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}
