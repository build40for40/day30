import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/templates.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late ProjectsRepository projects;
  late MediaRepository media;
  late FakeCameraRoll roll;

  setUp(() async {
    db = memoryDatabase();
    final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
    roll = FakeCameraRoll();
    projects = ProjectsRepository(db, clock);
    media = MediaRepository(db, roll, clock);
    await addFormat(db);
  });

  tearDown(() => db.close());

  Future<int> project(List<String> titles) => projects.create(
    formatId: 'day-in-the-life',
    formatVersion: 1,
    title: 'Day in the life, 11 Dec',
    shots: [for (final title in titles) NewShot(title: title)],
  );

  Future<int> asset(String id) async {
    roll.add(fakeVideo(id));
    return (await media.record(id))!.id;
  }

  test('creates a project with its shots in order', () async {
    final id = await project(['Hook', 'Coffee', 'Commute']);

    final row = await (db.select(
      db.projects,
    )..where((p) => p.id.equals(id))).getSingle();
    expect(row.status, ProjectStatus.planning);

    final shots = await projects.shots(id);
    expect(shots.map((s) => s.title), ['Hook', 'Coffee', 'Commute']);
    expect(shots.map((s) => s.position), [0, 1, 2]);
    expect(shots.every((s) => s.status == ShotStatus.toDo), isTrue);
  });

  test('reorders shots', () async {
    final id = await project(['Hook', 'Coffee', 'Commute']);
    final [hook, coffee, commute] = await projects.shots(id);

    await projects.reorderShots(id, [commute.id, hook.id, coffee.id]);

    final shots = await projects.shots(id);
    expect(shots.map((s) => s.title), ['Commute', 'Hook', 'Coffee']);
  });

  test("won't reorder with shots missing or from elsewhere", () async {
    final id = await project(['Hook', 'Coffee']);
    final other = await project(['Elsewhere']);
    final [hook, _] = await projects.shots(id);
    final [elsewhere] = await projects.shots(other);

    expect(
      () => projects.reorderShots(id, [hook.id]),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => projects.reorderShots(id, [hook.id, elsewhere.id]),
      throwsA(isA<ArgumentError>()),
    );
  });

  test("chooses a shot's first take and marks the shot filmed", () async {
    final id = await project(['Hook']);
    final [hook] = await projects.shots(id);

    final first = await projects.addTake(hook.id, await asset('ph-1'));
    final second = await projects.addTake(hook.id, await asset('ph-2'));

    final takes = await projects.takes(hook.id);
    expect(takes.map((t) => (t.id, t.chosen)), [
      (first, true),
      (second, false),
    ]);
    expect((await projects.shots(id)).single.status, ShotStatus.filmed);
  });

  test('keeps one chosen take per shot', () async {
    final id = await project(['Hook']);
    final [hook] = await projects.shots(id);
    final first = await projects.addTake(hook.id, await asset('ph-1'));
    final second = await projects.addTake(hook.id, await asset('ph-2'));

    await projects.chooseTake(second);

    final takes = await projects.takes(hook.id);
    expect(takes.map((t) => (t.id, t.chosen)), [
      (first, false),
      (second, true),
    ]);
  });

  test('lists the chosen takes in shot order', () async {
    final id = await project(['Hook', 'Coffee', 'Commute']);
    final [hook, coffee, commute] = await projects.shots(id);
    await projects.addTake(commute.id, await asset('ph-commute'));
    await projects.addTake(hook.id, await asset('ph-hook-1'));
    final betterHook = await projects.addTake(
      hook.id,
      await asset('ph-hook-2'),
    );
    await projects.chooseTake(betterHook);
    await projects.reorderShots(id, [commute.id, hook.id, coffee.id]);

    final chosen = await projects.chosenTakes(id);

    expect(chosen.map((c) => (c.shot.title, c.asset.platformId)), [
      ('Commute', 'ph-commute'),
      ('Hook', 'ph-hook-2'),
    ]);
  });

  test('starts a project from a template, titled with the date', () async {
    final template = Template.fromJson(fakeFormatJson());

    final id = await projects.start(template);

    final shots = await projects.shots(id);
    expect(shots.map((s) => s.title), [
      "Hook: today's promise",
      'Commute time-lapse',
      'Sign-off, walking',
    ]);
    expect(shots.first.targetDuration, const Duration(seconds: 3));
    expect(shots.first.anchor, TimeAnchor.hook);
    final row = await projects.latestOpen('day-in-the-life');
    expect(row!.id, id);
    expect(row.title, 'Day in the life, 11 Dec');
  });

  test(
    "starts each shot's reminder at its time today, passed or not",
    () async {
      // The clock in setUp reads noon UTC; the reminders are in phone time.
      final today = DateTime.utc(2026, 12, 11, 12).toLocal();
      final template = Template.fromJson(
        fakeFormatJson(times: ['07:30', null, '23:59']),
      );

      final shots = await projects.shots(await projects.start(template));

      expect(shots.map((s) => s.reminderAt), [
        DateTime(today.year, today.month, today.day, 7, 30),
        null,
        DateTime(today.year, today.month, today.day, 23, 59),
      ]);
      expect(shots.first.nudge, startsWith("Morning light's soft"));
      expect(shots[1].nudge, isNull);
    },
  );

  test('carries on with the newest project that is not handed off', () async {
    final first = await project(['Hook']);
    final second = await project(['Hook']);
    expect((await projects.latestOpen('day-in-the-life'))!.id, second);

    await (db.update(db.projects)..where((p) => p.id.equals(second))).write(
      const ProjectsCompanion(status: Value(ProjectStatus.handedOff)),
    );

    expect((await projects.latestOpen('day-in-the-life'))!.id, first);
    expect(await projects.latestOpen('voice-over'), isNull);
  });

  test('watches the grid fill and empty', () async {
    final id = await project(['Hook', 'Coffee']);
    final grids = <List<int>>[];
    final watching = projects
        .watchGrid(id)
        .listen((grid) => grids.add([for (final box in grid) box.takes]));
    final coffee = (await projects.shots(id)).last;

    await pumpEventQueue();
    final take = await projects.addTake(coffee.id, await asset('a'));
    await pumpEventQueue();
    await projects.addTake(coffee.id, await asset('b'));
    await pumpEventQueue();
    await projects.removeTake(take);
    await pumpEventQueue();
    await watching.cancel();

    expect(grids.first, [0, 0]);
    expect(grids, contains(equals([0, 2])));
    expect(grids.last, [0, 1]);
  });

  test('removing the chosen take chooses the newest one left', () async {
    final id = await project(['Hook']);
    final shot = (await projects.shots(id)).single;
    final first = await projects.addTake(shot.id, await asset('a'));
    await projects.addTake(shot.id, await asset('b'));
    final third = await projects.addTake(shot.id, await asset('c'));

    await projects.removeTake(first);

    final left = await projects.takes(shot.id);
    expect(left.where((t) => t.chosen).single.id, third);
  });

  test('removing the last take puts the shot back to do', () async {
    final id = await project(['Hook']);
    final shot = (await projects.shots(id)).single;
    final take = await projects.addTake(shot.id, await asset('a'));

    await projects.removeTake(take);

    expect((await projects.shots(id)).single.status, ShotStatus.toDo);
  });

  test('reads a project by id', () async {
    await project(['Hook']);
    final id = await project(['Hook']);

    expect((await projects.project(id)).id, id);
  });
}
