import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/data/test_fills.dart';
import 'package:day30/shot_grid.dart';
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
  late TestFills fills;
  late int projectId;

  setUp(() async {
    db = memoryDatabase();
    projects = ProjectsRepository(db, clock);
    fills = TestFills(db, projects, clock.now);
    await addFormat(db);
    projectId = await projects.start(template);
  });

  tearDown(() => db.close());

  Future<void> showGrid(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: Scaffold(
          body: ShotGrid(
            projects: projects,
            projectId: projectId,
            template: template,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lets drift finish cancelling the grid's query before the test ends.
  Future<void> closeGrid(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  String shown(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  testWidgets('shows a box per shot in order, all empty', (tester) async {
    await showGrid(tester);

    expect(find.text('DAY IN THE LIFE'), findsOneWidget);
    expect(shown(tester, 'shots-done'), '0 of 3 shots');
    expect(shown(tester, 'seconds-done'), '0s of 11s');
    expect(find.text('Empty'), findsNWidgets(3));
    expect(find.text('Next'), findsOneWidget);
    final first = tester.getTopLeft(find.byKey(const Key('shot-box-1')));
    final second = tester.getTopLeft(find.byKey(const Key('shot-box-2')));
    final third = tester.getTopLeft(find.byKey(const Key('shot-box-3')));
    expect(first.dy, second.dy);
    expect(second.dy, third.dy);
    expect(first.dx < second.dx && second.dx < third.dx, isTrue);
    expect(
      find.descendant(
        of: find.byKey(const Key('shot-box-1')),
        matching: find.text("Hook: today's promise"),
      ),
      findsOneWidget,
    );

    await closeGrid(tester);
  });

  testWidgets('counts every fill and every removal', (tester) async {
    await showGrid(tester);

    await tester.runAsync(() => fills.fillNext(projectId));
    await tester.pumpAndSettle();
    expect(shown(tester, 'shots-done'), '1 of 3 shots');
    expect(shown(tester, 'seconds-done'), '3s of 11s');
    expect(find.text('1 clip'), findsOneWidget);

    await tester.runAsync(() => fills.fillNext(projectId));
    await tester.pumpAndSettle();
    expect(shown(tester, 'shots-done'), '2 of 3 shots');
    expect(shown(tester, 'seconds-done'), '7s of 11s');

    await tester.runAsync(() => fills.emptyLast(projectId));
    await tester.pumpAndSettle();
    expect(shown(tester, 'shots-done'), '1 of 3 shots');
    expect(shown(tester, 'seconds-done'), '3s of 11s');
    expect(find.text('Empty'), findsNWidgets(2));

    await closeGrid(tester);
  });

  testWidgets('says takes once a box holds more than one', (tester) async {
    final shot = (await projects.shots(projectId)).first;
    await fills.fillNext(projectId);
    final extra = await db
        .into(db.assets)
        .insert(
          AssetsCompanion.insert(
            platformId: 'second-take',
            takenAt: clock.now(),
            duration: const Duration(seconds: 3),
            sizeBytes: 0,
            fileName: 'IMG_0002.MOV',
            recordedAt: clock.now(),
          ),
        );
    await projects.addTake(shot.id, extra);

    await showGrid(tester);

    expect(find.text('2 takes'), findsOneWidget);
    expect(shown(tester, 'shots-done'), '1 of 3 shots');

    await closeGrid(tester);
  });

  testWidgets('shows the chosen take in a filled box', (tester) async {
    await fills.fillNext(projectId);
    final thumbnails = FakeTakeThumbnails();
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: Scaffold(
          body: ShotGrid(
            projects: projects,
            projectId: projectId,
            template: template,
            thumbnails: thumbnails,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('shot-take-1')), findsOneWidget);
    expect(find.byKey(const Key('shot-take-2')), findsNothing);
    expect(thumbnails.asked, hasLength(1));
    expect(find.text("Hook: today's promise"), findsNothing);
    expect(find.text('1 clip'), findsOneWidget);

    await closeGrid(tester);
  });

  testWidgets('says when the chosen clip is missing', (tester) async {
    await fills.fillNext(projectId);
    await db
        .update(db.assets)
        .write(const AssetsCompanion(missing: Value(true)));
    await showGrid(tester);

    expect(find.text('Clip missing, tap to refill'), findsOneWidget);

    await closeGrid(tester);
  });
}
