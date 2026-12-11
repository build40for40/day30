import 'dart:async';

import 'package:day30/camera_grid.dart';
import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/data/shot_camera.dart';
import 'package:day30/data/test_fills.dart';
import 'package:day30/templates.dart';
import 'package:day30/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/take_fakes.dart';

/// A stop timer the test fires by hand.
class HandTimer implements Timer {
  HandTimer(this.after, this._stop);

  final Duration after;
  final void Function() _stop;
  bool cancelled = false;
  bool fired = false;

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    _stop();
  }

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled && !fired;

  @override
  int get tick => fired ? 1 : 0;
}

void main() {
  final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
  final template = Template.fromJson(fakeFormatJson());
  late AppDatabase db;
  late ProjectsRepository projects;
  late FakeCameraRoll cameraRoll;
  late MediaRepository media;
  late FakeShotCamera camera;
  late FakeTakeThumbnails thumbnails;
  late TestFills fills;
  late List<HandTimer> timers;
  late int projectId;
  late List<Shot> rollPicks;
  late List<ShotBox> takesOpened;
  late int handOffs;
  late int settingsOpened;

  setUp(() async {
    db = memoryDatabase();
    projects = ProjectsRepository(db, clock);
    cameraRoll = FakeCameraRoll();
    media = MediaRepository(db, cameraRoll, clock);
    camera = FakeShotCamera()..onSaved = (id) => cameraRoll.add(fakeVideo(id));
    thumbnails = FakeTakeThumbnails();
    fills = TestFills(db, projects, clock.now);
    timers = [];
    rollPicks = [];
    takesOpened = [];
    handOffs = 0;
    settingsOpened = 0;
    await addFormat(db);
    projectId = await projects.start(template);
  });

  tearDown(() => db.close());

  String shown(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  /// Lets the database, which needs real time, catch up with the screen.
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 300));
      if (until != null && until()) return;
      if (until == null && i >= 3) return;
    }
    if (until != null) fail('The screen never got there');
  }

  Future<void> showScreen(WidgetTester tester) async {
    // A phone, so anything that doesn't fit at 390 wide fails the test.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: CameraGridScreen(
          projects: projects,
          media: media,
          projectId: projectId,
          template: template,
          camera: camera,
          thumbnails: thumbnails,
          onPickFromRoll: rollPicks.add,
          onOpenTakes: takesOpened.add,
          onHandOff: () => handOffs++,
          onOpenSettings: () => settingsOpened++,
          createTimer: (after, stop) {
            final timer = HandTimer(after, stop);
            timers.add(timer);
            return timer;
          },
        ),
      ),
    );
    await settle(
      tester,
      until: () => find.byKey(const Key('shots-done')).evaluate().isNotEmpty,
    );
    // Thumbnails and the strip's scroll to the current shot.
    await settle(tester);
  }

  /// Lets drift finish cancelling the grid's query before the test ends.
  Future<void> closeScreen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  Future<void> fill(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.runAsync(() => fills.fillNext(projectId));
    }
    await settle(tester);
  }

  Future<void> tapRecord(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('record-button')));
    await tester.pump();
    await tester.pump();
  }

  bool isCurrent(int number) =>
      find.byKey(Key('strip-current-$number')).evaluate().isNotEmpty;

  testWidgets('lays the summary and the shots over the camera', (tester) async {
    await showScreen(tester);

    expect(camera.opens, 1);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
    expect(shown(tester, 'shots-done'), '0 of 3 shots');
    expect(shown(tester, 'seconds-done'), '0s of 11s');
    for (final number in [1, 2, 3]) {
      expect(find.byKey(Key('strip-box-$number')), findsOneWidget);
    }
    expect(find.byKey(const Key('hand-off')), findsNothing);

    // The camera view is the whole 9:16 frame, as wide as the phone.
    final view = tester.getSize(find.byKey(const Key('camera-view')));
    expect(view.width, 390);
    expect(view.width / view.height, closeTo(9 / 16, 0.001));

    // The summary sits on top of it, the record button bottom centre, the
    // strip between them.
    final summary = tester.getRect(find.byKey(const Key('summary-bar')));
    final record = tester.getRect(find.byKey(const Key('record-button')));
    final strip = tester.getRect(find.byKey(const Key('shot-strip')));
    final direction = tester.getRect(find.byKey(const Key('shot-direction')));
    expect(summary.top, lessThan(60));
    expect(summary.left, 16);
    expect(summary.right, 390 - 16);
    expect(record.center.dx, 195);
    expect(record.bottom, lessThanOrEqualTo(844));
    expect(record.top, greaterThan(844 * 2 / 3));
    expect(strip.bottom, lessThanOrEqualTo(record.top));
    expect(direction.bottom, lessThanOrEqualTo(strip.top));
    expect(tester.takeException(), isNull);

    await closeScreen(tester);
  });

  testWidgets('counts shots filled elsewhere, live', (tester) async {
    await fill(tester, 1);
    await showScreen(tester);

    expect(shown(tester, 'shots-done'), '1 of 3 shots');
    expect(shown(tester, 'seconds-done'), '3s of 11s');
    expect(find.byKey(const Key('strip-take-1')), findsOneWidget);
    expect(find.byKey(const Key('strip-tick-1')), findsOneWidget);
    expect(find.byKey(const Key('strip-tick-2')), findsNothing);

    await fill(tester, 1);
    expect(shown(tester, 'shots-done'), '2 of 3 shots');
    expect(shown(tester, 'seconds-done'), '7s of 11s');
    // The current shot was filled from outside, so it moved on.
    expect(isCurrent(3), isTrue);

    await closeScreen(tester);
  });

  testWidgets('starts on the first empty shot', (tester) async {
    await fill(tester, 1);
    await showScreen(tester);

    expect(isCurrent(2), isTrue);
    expect(isCurrent(1), isFalse);
    expect(shown(tester, 'shot-direction'), 'Commute time-lapse');
    expect(find.text('Shot 2'), findsOneWidget);
    expect(shown(tester, 'shot-duration'), '4s');

    await closeScreen(tester);
  });

  testWidgets('filming fills the current shot and moves on', (tester) async {
    await showScreen(tester);
    expect(isCurrent(1), isTrue);

    await tapRecord(tester);
    expect(camera.recording, isTrue);
    expect(shown(tester, 'shot-duration'), 'Stops at 3s');

    await tapRecord(tester);
    await settle(tester, until: () => isCurrent(2));

    expect(camera.stops, 1);
    expect(timers.single.cancelled, isTrue);
    expect(shown(tester, 'shots-done'), '1 of 3 shots');
    expect(shown(tester, 'shot-direction'), 'Commute time-lapse');
    final shots = await tester.runAsync(() => projects.shots(projectId));
    final takes = await tester.runAsync(() => projects.takes(shots!.first.id));
    expect(takes, hasLength(1));
    final asset = await tester.runAsync(
      () => media.asset(takes!.single.assetId),
    );
    expect(asset!.platformId, 'fake-take-1');

    await closeScreen(tester);
  });

  testWidgets("stops by itself at the shot's length", (tester) async {
    await showScreen(tester);

    await tapRecord(tester);
    expect(timers.single.after, const Duration(seconds: 3));
    expect(camera.stops, 0);

    timers.single.fire();
    await settle(tester, until: () => isCurrent(2));

    expect(camera.stops, 1);
    expect(shown(tester, 'shots-done'), '1 of 3 shots');

    // The next take stops at the next shot's length.
    await tapRecord(tester);
    expect(timers.last.after, const Duration(seconds: 4));
    timers.last.fire();
    await settle(tester, until: () => isCurrent(3));
    expect(shown(tester, 'shots-done'), '2 of 3 shots');

    await closeScreen(tester);
  });

  testWidgets('tapping a box in the strip makes it the current shot', (
    tester,
  ) async {
    await showScreen(tester);

    await tester.tap(find.byKey(const Key('strip-box-3')));
    await tester.pump();

    expect(isCurrent(3), isTrue);
    expect(isCurrent(1), isFalse);
    expect(shown(tester, 'shot-direction'), 'Sign-off, walking');

    // Filming fills the one picked, then goes back for the first empty one.
    await tapRecord(tester);
    await tapRecord(tester);
    await settle(tester, until: () => isCurrent(1));
    final shots = await tester.runAsync(() => projects.shots(projectId));
    expect(await tester.runAsync(() => projects.takes(shots!.last.id)), [
      isA<Take>(),
    ]);
    expect(await tester.runAsync(() => projects.takes(shots!.first.id)), []);

    await closeScreen(tester);
  });

  testWidgets('offers hand off once every shot is filled', (tester) async {
    await fill(tester, 2);
    await showScreen(tester);
    expect(find.byKey(const Key('hand-off')), findsNothing);

    await tapRecord(tester);
    await tapRecord(tester);
    await settle(
      tester,
      until: () => find.byKey(const Key('hand-off')).evaluate().isNotEmpty,
    );

    expect(shown(tester, 'shots-done'), '3 of 3 shots');
    expect(find.byKey(const Key('record-button')), findsNothing);
    expect(
      shown(tester, 'shot-direction'),
      "That's a wrap. Every shot's in the bag.",
    );
    await tester.tap(find.byKey(const Key('hand-off')));
    expect(handOffs, 1);

    // A filled shot can still be picked for another take.
    await tester.tap(find.byKey(const Key('strip-box-2')));
    await tester.pump();
    expect(isCurrent(2), isTrue);
    expect(find.byKey(const Key('record-button')), findsOneWidget);
    expect(find.byKey(const Key('hand-off')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await closeScreen(tester);
  });

  testWidgets('hands the current shot to the camera roll picker', (
    tester,
  ) async {
    await fill(tester, 1);
    await showScreen(tester);

    await tester.tap(find.byKey(const Key('camera-roll')));
    expect(rollPicks.single.title, 'Commute time-lapse');

    await closeScreen(tester);
  });

  testWidgets('opens the takes of a filled box', (tester) async {
    await fill(tester, 1);
    await showScreen(tester);

    await tester.longPress(find.byKey(const Key('strip-box-1')));
    await tester.pump();
    expect(takesOpened.single.shot.title, "Hook: today's promise");
    expect(isCurrent(2), isTrue);

    // An empty box has no takes to open.
    await tester.longPress(find.byKey(const Key('strip-box-3')));
    await tester.pump();
    expect(takesOpened, hasLength(1));

    // A tap picks the filled box, and a second tap opens its takes.
    await tester.tap(find.byKey(const Key('strip-box-1')));
    await tester.pump();
    expect(isCurrent(1), isTrue);
    expect(takesOpened, hasLength(1));
    await tester.tap(find.byKey(const Key('strip-box-1')));
    await tester.pump();
    expect(takesOpened, hasLength(2));

    await closeScreen(tester);
  });

  testWidgets('says so when the camera is not allowed', (tester) async {
    camera.openError = const ShotCameraException('No', denied: true);
    await showScreen(tester);

    expect(find.byKey(const Key('camera-denied')), findsOneWidget);
    expect(find.byKey(const Key('record-button')), findsNothing);
    expect(find.byKey(const Key('fake-camera-preview')), findsNothing);

    await tester.tap(find.text('Open settings'));
    expect(settingsOpened, 1);

    // The strip and the camera roll still work.
    await tester.tap(find.byKey(const Key('strip-box-2')));
    await tester.pump();
    expect(isCurrent(2), isTrue);
    await tester.tap(find.byKey(const Key('camera-roll')));
    expect(rollPicks.single.title, 'Commute time-lapse');

    camera.openError = null;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(camera.opens, 2);
    expect(find.byKey(const Key('camera-denied')), findsNothing);
    expect(find.byKey(const Key('record-button')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await closeScreen(tester);
  });

  testWidgets('says so when the camera fails', (tester) async {
    camera.openError = const ShotCameraException('Broken');
    await showScreen(tester);

    expect(find.byKey(const Key('camera-broken')), findsOneWidget);
    expect(find.text('Open settings'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);

    await closeScreen(tester);
  });

  testWidgets('closes the camera behind another app and reopens it', (
    tester,
  ) async {
    await showScreen(tester);
    await tapRecord(tester);
    expect(camera.recording, isTrue);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(camera.isOpen, isFalse);
    expect(timers.single.cancelled, isTrue);

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.pump();
    expect(camera.isOpen, isTrue);
    expect(camera.opens, 2);
    // The dropped take filled nothing.
    expect(shown(tester, 'shots-done'), '0 of 3 shots');
    expect(isCurrent(1), isTrue);

    await closeScreen(tester);
    expect(camera.isOpen, isFalse);
  });

  testWidgets('keeps the current shot in view in a long strip', (tester) async {
    final long = Template.fromJson({
      ...fakeFormatJson(),
      'shots': [
        for (var i = 0; i < 12; i++)
          {
            'title': 'Shot number ${i + 1} with a long direction to film',
            'description': '',
            'seconds': 2,
            'anchor': i == 0 ? 'hook' : 'middle',
          },
      ],
    });
    projectId = await projects.start(long);
    await fill(tester, 9);
    await showScreen(tester);

    expect(isCurrent(10), isTrue);
    final box = tester.getRect(find.byKey(const Key('strip-box-10')));
    expect(box.left, greaterThanOrEqualTo(0));
    expect(box.right, lessThanOrEqualTo(390));
    expect(shown(tester, 'shots-done'), '9 of 12 shots');
    expect(tester.takeException(), isNull);

    await closeScreen(tester);
  });
}
