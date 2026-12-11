import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late ProjectsRepository projects;
  late int shotId;
  late int assetId;

  setUp(() async {
    db = memoryDatabase();
    final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
    final roll = FakeCameraRoll()..add(fakeVideo('ph-1'));
    projects = ProjectsRepository(db, clock);
    await addFormat(db);
    final projectId = await projects.create(
      formatId: 'day-in-the-life',
      formatVersion: 1,
      title: 'Day in the life, 11 Dec',
      shots: const [NewShot(title: 'Hook')],
    );
    shotId = (await projects.shots(projectId)).single.id;
    assetId = (await MediaRepository(db, roll, clock).record('ph-1'))!.id;
  });

  tearDown(() => db.close());

  test('deleting a project deletes its shots and takes', () async {
    await projects.addTake(shotId, assetId);

    await db.delete(db.projects).go();

    expect(await db.select(db.shots).get(), isEmpty);
    expect(await db.select(db.takes).get(), isEmpty);
    expect(await db.select(db.assets).get(), hasLength(1));
  });

  test('a shot never has two chosen takes', () async {
    await projects.addTake(shotId, assetId);

    expect(
      db
          .into(db.takes)
          .insert(
            TakesCompanion.insert(
              shotId: shotId,
              assetId: assetId,
              chosen: const Value(true),
              createdAt: DateTime.utc(2026, 12, 11),
            ),
          ),
      throwsA(isA<SqliteException>()),
    );
  });
}
