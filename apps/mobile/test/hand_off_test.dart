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
    expect(find.text('Save to an album'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
  });

  testWidgets('keeps export off until the album is saved', (tester) async {
    await filmAll();

    await showHandOff(tester);

    expect(enabled(tester, 'save-to-album'), isTrue);
    for (final name in ['instagram', 'tiktok', 'capcut']) {
      expect(enabled(tester, 'export-$name'), isFalse);
    }
    expect(
      shown(tester, 'export-hint'),
      'Save the album first, then send your clips on.',
    );
    await tester.tap(
      find.byKey(const Key('export-capcut')),
      warnIfMissed: false,
    );
    await settle(tester);
    expect(targets.sent, isEmpty);
  });

  testWidgets('saves the album in shot order and marks the project', (
    tester,
  ) async {
    await filmAll();
    await showHandOff(tester);

    await tester.tap(find.byKey(const Key('save-to-album')));
    await settle(tester);

    expect(targets.albums, hasLength(1));
    expect(targets.albums.single.album, 'Day in the life, 11 Dec');
    expect(targets.albums.single.ids, ['hook', 'commute', 'sign-off']);
    expect(
      shown(tester, 'album-saved'),
      'Your 3 clips are in your camera roll, in shot order, in the album '
      '"Day in the life, 11 Dec".',
    );
    expect(find.text('Album saved'), findsOneWidget);
    expect(enabled(tester, 'save-to-album'), isFalse);
    final project = await tester.runAsync(() => handOffs.project(projectId));
    expect(project!.status, ProjectStatus.handedOff);
  });

  for (final destination in [
    ExportDestination.instagram,
    ExportDestination.tiktok,
    ExportDestination.capcut,
  ]) {
    testWidgets('exports to ${destination.label} in shot order', (
      tester,
    ) async {
      await filmAll();
      await showHandOff(tester);
      await tester.tap(find.byKey(const Key('save-to-album')));
      await settle(tester);

      expect(find.text(destination.label), findsOneWidget);
      await tester.tap(find.byKey(Key('export-${destination.name}')));
      await settle(tester);

      expect(targets.sent, hasLength(1));
      expect(targets.sent.single.destination, destination);
      expect(targets.sent.single.ids, ['hook', 'commute', 'sign-off']);
    });
  }

  testWidgets('a handed off project opens with export ready', (tester) async {
    await filmAll();
    await handOffs.markHandedOff(projectId);

    await showHandOff(tester);

    expect(enabled(tester, 'save-to-album'), isFalse);
    expect(enabled(tester, 'export-tiktok'), isTrue);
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
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.text('Export to'), findsNothing);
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
    expect(targets.albums, isEmpty);
  });

  testWidgets('a clip lost at the last moment is called out, not saved', (
    tester,
  ) async {
    await filmAll();
    await showHandOff(tester);
    cameraRoll.videos.remove('sign-off');
    targets.gone.add('sign-off');

    await tester.tap(find.byKey(const Key('save-to-album')));
    await settle(tester);

    expect(targets.albums, isEmpty);
    expect(inRow(3, 'Clip missing'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    final project = await tester.runAsync(() => handOffs.project(projectId));
    expect(project!.status, ProjectStatus.planning);
  });

  testWidgets('says so when the album could not be saved', (tester) async {
    await filmAll();
    await showHandOff(tester);
    targets.failure = const HandOffFailed('no access');

    await tester.tap(find.byKey(const Key('save-to-album')));
    await settle(tester);

    expect(
      shown(tester, 'hand-off-problem'),
      "Couldn't save the album. Check Shotlist can add to your camera roll "
      'and try again.',
    );
    expect(enabled(tester, 'save-to-album'), isTrue);
    expect(enabled(tester, 'export-instagram'), isFalse);
    final project = await tester.runAsync(() => handOffs.project(projectId));
    expect(project!.status, ProjectStatus.planning);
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
