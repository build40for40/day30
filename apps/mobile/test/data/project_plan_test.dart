import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/project_plan.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/templates.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
  late AppDatabase db;
  late ProjectPlans plans;
  late int projectId;

  setUp(() async {
    db = memoryDatabase();
    plans = ProjectPlans(db);
    await addFormat(db);
    projectId = await ProjectsRepository(
      db,
      clock,
    ).start(Template.fromJson(fakeFormatJson()));
  });

  tearDown(() => db.close());

  test('a new project has no plan', () async {
    expect(await plans.read(projectId), isNull);
  });

  test('keeps the plan with the project, trimmed', () async {
    await plans.save(projectId, '  Matcha run, then the gym haul \n');

    expect(await plans.read(projectId), 'Matcha run, then the gym haul');
    final project = await (db.select(db.projects)).getSingle();
    expect(project.idea, 'Matcha run, then the gym haul');
  });

  test('a later plan replaces the earlier one', () async {
    await plans.save(projectId, 'Matcha run');
    await plans.save(projectId, 'Beach day instead');

    expect(await plans.read(projectId), 'Beach day instead');
  });

  test('skipping leaves no plan, and clears an earlier one', () async {
    await plans.save(projectId, 'Matcha run');
    await plans.save(projectId, null);
    expect(await plans.read(projectId), isNull);

    await plans.save(projectId, 'Matcha run');
    await plans.save(projectId, '   ');
    expect(await plans.read(projectId), isNull);
  });

  test("only touches its own project's plan", () async {
    final other = await ProjectsRepository(
      db,
      clock,
    ).start(Template.fromJson(fakeFormatJson()));
    await plans.save(projectId, 'Matcha run');

    expect(await plans.read(other), isNull);
  });

  test("won't save to a project that isn't there", () async {
    expect(() => plans.save(999, 'Matcha run'), throwsArgumentError);
    expect(await plans.read(999), isNull);
  });
}
