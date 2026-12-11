import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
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

  test('finds the newest project', () async {
    expect(await projects.latest(), isNull);
    await project(['Hook']);
    final newest = await project(['Hook']);

    expect((await projects.latest())!.id, newest);
  });
}
