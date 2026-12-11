import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/shot_notifications.dart';
import 'package:day30/shot_reminders.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  final now = DateTime(2026, 12, 11, 8);
  const creator = 'user_test';
  late AppDatabase db;
  late Clock clock;
  late ProjectsRepository projects;
  late FakeShotNotifications phone;
  late ShotReminders reminders;
  late int projectId;
  late List<Shot> shots;

  setUp(() async {
    db = memoryDatabase();
    await addFormat(db);
    clock = Clock(phone: () => now);
    projects = ProjectsRepository(db, clock);
    phone = FakeShotNotifications();
    reminders = ShotReminders(phone, clock);
    projectId = await projects.create(
      formatId: 'day-in-the-life',
      formatVersion: 1,
      title: 'Studio day',
      shots: const [
        NewShot(title: 'Open the studio'),
        NewShot(title: 'Mix the glaze'),
        NewShot(title: 'Pack the mugs'),
      ],
    );
    shots = await projects.shots(projectId);
  });
  tearDown(() async {
    phone.opened.dispose();
    await db.close();
  });

  Future<bool> save(Map<int, DateTime> times) => reminders.save(
    projects: projects,
    creatorId: creator,
    projectId: projectId,
    times: times,
  );

  test(
    'uses phone time, replaces old alarms and keeps editable times',
    () async {
      clock.moveAhead(const Duration(hours: 2));
      final first = shots.first.id;
      final last = shots.last.id;
      final morning = DateTime(2026, 12, 11, 11);
      final evening = DateTime(2026, 12, 11, 18);
      expect(await save({first: morning, last: evening}), isTrue);
      expect(phone.scheduled[first]?.at, DateTime(2026, 12, 11, 9));
      final payload = phone.scheduled[last]!.link.encode();
      expect(ShotReminderLink.decode(payload)?.creatorId, creator);
      expect(ShotReminderLink.decode(payload)?.projectId, projectId);
      expect(ShotReminderLink.decode(payload)?.shotId, last);

      expect(await save({last: evening}), isTrue);
      expect(phone.scheduled.keys, [last]);
      final saved = await projects.shots(projectId);
      expect(saved.first.reminderAt, isNull);
      expect(saved.last.reminderAt, evening);

      expect(await save({}), isTrue);
      expect(phone.scheduled, isEmpty);
    },
  );

  test(
    'leaves the schedule alone when notification permission is refused',
    () async {
      phone.allowed = false;
      expect(
        await save({shots.first.id: now.add(const Duration(hours: 1))}),
        isFalse,
      );
      expect(phone.scheduled, isEmpty);
      expect((await projects.shots(projectId)).first.reminderAt, isNull);
    },
  );

  test('keeps prior times when a replacement fails midway', () async {
    final first = shots.first.id;
    final last = shots.last.id;
    final before = now.add(const Duration(hours: 1));
    final after = now.add(const Duration(hours: 2));
    await save({first: before});
    phone.failNextShot = last;

    await expectLater(save({first: after, last: after}), throwsStateError);
    expect(phone.scheduled.keys, [first]);
    expect(phone.scheduled[first]?.at, before);
    expect((await projects.shots(projectId)).first.reminderAt, before);
  });
}
