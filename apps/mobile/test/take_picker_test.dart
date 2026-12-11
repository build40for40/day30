import 'package:day30/clock.dart';
import 'package:day30/data/camera_roll.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/data/shot_takes.dart';
import 'package:day30/take_picker.dart';
import 'package:day30/templates.dart';
import 'package:day30/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/take_fakes.dart';

void main() {
  final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
  final template = Template.fromJson(fakeFormatJson());
  late AppDatabase db;
  late ProjectsRepository projects;
  late FakeCameraRoll cameraRoll;
  late MediaRepository media;
  late FakeTakeThumbnails thumbnails;
  late Shot shot;
  var addTakeTaps = 0;
  var doneTaps = 0;

  setUp(() async {
    db = memoryDatabase();
    projects = ProjectsRepository(db, clock);
    cameraRoll = FakeCameraRoll();
    media = MediaRepository(db, cameraRoll, clock);
    thumbnails = FakeTakeThumbnails();
    addTakeTaps = 0;
    doneTaps = 0;
    await addFormat(db);
    final projectId = await projects.start(template);
    shot = (await projects.shots(projectId))[1];
  });

  tearDown(() => db.close());

  /// Puts a video in the camera roll and adds it to the shot as a take.
  Future<int> film(String id, {required int seconds}) async {
    cameraRoll.add(
      CameraRollVideo(
        id: id,
        fingerprint: Fingerprint(
          takenAt: DateTime.utc(2026, 12, 11, 9, 30),
          duration: Duration(seconds: seconds),
          sizeBytes: 1000,
          fileName: '$id.MOV',
        ),
      ),
    );
    final asset = await media.record(id);
    return projects.addTake(shot.id, asset!.id);
  }

  Future<void> showPicker(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: TakePickerScreen(
          projects: projects,
          media: media,
          shotTakes: ShotTakes(db),
          thumbnails: thumbnails,
          shotId: shot.id,
          flavour: Flavour.named(template.flavour),
          onAddTake: () => addTakeTaps++,
          onDone: () => doneTaps++,
        ),
      ),
    );
    await settle(tester);
  }

  /// Lets drift finish cancelling the picker's query before the test ends.
  Future<void> closePicker(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  Finder tile(int number) => find.byKey(Key('take-$number'));
  Finder ring(int number) => find.byKey(Key('take-$number-ring'));

  testWidgets('shows the takes in order with the chosen one marked', (
    tester,
  ) async {
    await film('a', seconds: 5);
    final second = await film('b', seconds: 4);
    await film('c', seconds: 6);
    await projects.chooseTake(second);

    await showPicker(tester);

    expect(find.text('Shot 2'), findsOneWidget);
    expect(find.text('Commute time-lapse'), findsOneWidget);
    expect(
      find.text('Prop the phone and let the journey rush past.'),
      findsOneWidget,
    );
    expect(find.text('4 seconds. 3 takes? Tap your favourite.'), findsOne);
    expect(find.text('Take 1, 0:05'), findsOneWidget);
    expect(find.text('Take 2, 0:04'), findsOneWidget);
    expect(find.text('Take 3, 0:06'), findsOneWidget);

    final first = tester.getRect(tile(1));
    final middle = tester.getRect(tile(2));
    final last = tester.getRect(tile(3));
    expect(first.top, middle.top);
    expect(middle.top, last.top);
    expect(middle.left - first.right, 4);
    expect(last.left - middle.right, 4);
    expect(first.width / first.height, closeTo(9 / 16, 0.001));

    expect(ring(2), findsOneWidget);
    expect(ring(1), findsNothing);
    expect(ring(3), findsNothing);
    final border =
        (tester.widget<DecoratedBox>(ring(2)).decoration as BoxDecoration)
                .border!
            as Border;
    expect(border.top.width, 3);
    expect(border.top.color, Flavour.tangerine.ink);
    expect(
      find.descendant(of: tile(2), matching: find.text('Chosen')),
      findsOneWidget,
    );
    expect(find.text('Chosen'), findsOneWidget);
    expect(
      find.descendant(of: tile(2), matching: find.byIcon(Icons.check_rounded)),
      findsOneWidget,
    );
    expect(find.text('Keep take 2'), findsOneWidget);

    expect(thumbnails.asked, unorderedEquals(['a', 'b', 'c']));
    expect(find.byKey(const Key('take-1-thumbnail')), findsOneWidget);
    expect(find.text('Clip missing'), findsNothing);

    await closePicker(tester);
  });

  testWidgets('tapping another take chooses it', (tester) async {
    await film('a', seconds: 5);
    await film('b', seconds: 4);
    await showPicker(tester);
    expect(ring(1), findsOneWidget);

    await tester.tap(tile(2));
    await settle(tester);

    expect(ring(2), findsOneWidget);
    expect(ring(1), findsNothing);
    expect(find.text('Keep take 2'), findsOneWidget);
    final takes = await tester.runAsync(() => projects.takes(shot.id));
    expect([for (final take in takes!) take.chosen], [false, true]);

    await tester.tap(find.byKey(const Key('keep-take')));
    expect(doneTaps, 1);

    await closePicker(tester);
  });

  testWidgets('removing a take asks first and picks another', (tester) async {
    await film('a', seconds: 5);
    await film('b', seconds: 4);
    await showPicker(tester);

    await tester.tap(find.byKey(const Key('remove-take-1')));
    await settle(tester);
    expect(find.text('Remove take 1?'), findsOneWidget);
    expect(find.textContaining('stays in your camera roll'), findsOneWidget);
    expect(find.textContaining("can't undo"), findsOneWidget);

    await tester.tap(find.text('Keep it'));
    await settle(tester);
    expect(find.text('Take 2, 0:04'), findsOneWidget);

    await tester.tap(find.byKey(const Key('remove-take-1')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-remove')));
    await settle(tester);

    // The take that was second is now the only one, and chosen.
    expect(find.text('Take 1, 0:04'), findsOneWidget);
    expect(find.textContaining('Take 2'), findsNothing);
    expect(ring(1), findsOneWidget);
    expect(find.textContaining("there's nothing to pick"), findsOneWidget);
    // The video is still in the camera roll.
    expect(cameraRoll.videos.keys, containsAll(['a', 'b']));

    await closePicker(tester);
  });

  testWidgets('removing the last take empties the shot', (tester) async {
    await film('a', seconds: 5);
    await showPicker(tester);

    await tester.tap(find.byKey(const Key('remove-take-1')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-remove')));
    await settle(tester);

    expect(find.textContaining('Take 1'), findsNothing);
    expect(find.textContaining('No takes yet'), findsOneWidget);
    expect(find.text('Film a take'), findsOneWidget);
    expect(find.text('Back to the grid'), findsOneWidget);
    final left = await tester.runAsync(() async {
      final takes = await projects.takes(shot.id);
      final shots = await projects.shots(shot.projectId);
      return (takes.length, shots[1].status);
    });
    expect(left, (0, ShotStatus.toDo));

    await closePicker(tester);
  });

  testWidgets('says when a clip has left the camera roll', (tester) async {
    await film('a', seconds: 5);
    await film('b', seconds: 4);
    cameraRoll.videos.remove('b');

    await showPicker(tester);

    expect(
      find.descendant(of: tile(2), matching: find.text('Clip missing')),
      findsOneWidget,
    );
    expect(find.text('Clip missing'), findsOneWidget);
    expect(tester.widget<Material>(tile(2)).color, Flavour.lemon.tint);
    expect(
      tester.widget<Text>(find.text('Clip missing')).style!.color,
      Flavour.lemon.ink,
    );
    expect(find.byKey(const Key('take-2-thumbnail')), findsNothing);
    expect(find.byKey(const Key('take-1-thumbnail')), findsOneWidget);
    expect(thumbnails.asked, ['a']);
    // Still labelled, and still there to choose or remove.
    expect(find.text('Take 2, 0:04'), findsOneWidget);
    expect(find.byKey(const Key('remove-take-2')), findsOneWidget);

    await closePicker(tester);
  });

  testWidgets('a clip flagged missing shows as missing', (tester) async {
    final takeId = await film('a', seconds: 5);
    final take = (await projects.takes(shot.id)).single;
    expect(take.id, takeId);
    await (db.update(db.assets)..where((a) => a.id.equals(take.assetId))).write(
      const AssetsCompanion(missing: Value(true)),
    );
    cameraRoll.videos.remove('a');

    await showPicker(tester);

    expect(find.text('Clip missing'), findsOneWidget);
    expect(thumbnails.asked, isEmpty);

    await closePicker(tester);
  });

  testWidgets('a new take shows up while the picker is open', (tester) async {
    await film('a', seconds: 5);
    await showPicker(tester);
    expect(find.textContaining('Take 2'), findsNothing);

    await tester.tap(find.byKey(const Key('add-take')));
    expect(addTakeTaps, 1);
    // One transaction, so the picker's query runs again once, after both
    // writes, rather than in between them where the test's two clocks
    // would wait on each other.
    await tester.runAsync(() => db.transaction(() => film('b', seconds: 7)));
    await settle(tester);

    expect(find.text('Take 2, 0:07'), findsOneWidget);
    expect(find.text('4 seconds. 2 takes? Tap your favourite.'), findsOne);
    // The first take stays chosen.
    expect(ring(1), findsOneWidget);
    expect(ring(2), findsNothing);

    await closePicker(tester);
  });
}

/// The picker's taps write to a real database, which finishes on real time,
/// so give it a moment between pumps.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}
