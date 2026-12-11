import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/data/reminders.dart';
import 'package:day30/templates.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late Clock clock;
  late ProjectsRepository projects;
  late FakeReminders phone;
  late ShotReminders reminders;
  late int projectId;
  late List<Shot> shots;

  DateTime today(int hour, [int minute = 0]) =>
      DateTime(2026, 12, 11, hour, minute);

  setUp(() async {
    db = memoryDatabase();
    clock = Clock(phone: () => today(7));
    projects = ProjectsRepository(db, clock);
    phone = FakeReminders();
    reminders = ShotReminders(phone, projects, clock);
    await addFormat(db);
    projectId = await projects.start(
      Template.fromJson(fakeFormatJson(times: ['07:30', '08:45', '18:00'])),
    );
    shots = await projects.shots(projectId);
  });

  tearDown(() => db.close());

  Future<void> fill(Shot shot) async {
    final roll = FakeCameraRoll()..add(fakeVideo('ph-${shot.id}'));
    final asset = await MediaRepository(
      db,
      roll,
      clock,
    ).record('ph-${shot.id}');
    await projects.addTake(shot.id, asset!.id);
  }

  test('books one reminder per shot, saying its title and nudge', () async {
    expect(await reminders.book(projectId), isTrue);

    expect(phone.booked.keys, [for (final shot in shots) shot.id]);
    expect(phone.booked.values.map((r) => r.at), [
      today(7, 30),
      today(8, 45),
      today(18),
    ]);
    final hook = phone.booked[shots.first.id]!;
    expect(hook.title, "Hook: today's promise");
    expect(hook.body, "Morning light's soft. Say today's promise first");
    expect(hook.shotId, shots.first.id);
    expect(hook.projectId, projectId);
  });

  test('skips shots whose time has passed', () async {
    clock = Clock(phone: () => today(12));
    reminders = ShotReminders(phone, projects, clock);

    await reminders.book(projectId);

    expect(phone.booked.keys, [shots.last.id]);
  });

  test('books at phone time, so a moved clock brings reminders in', () async {
    clock.moveAhead(const Duration(hours: 1));

    await reminders.book(projectId);

    // The app reads 08:00, so the hook has passed and the rest are an hour
    // nearer on the phone.
    expect(phone.booked.keys, [shots[1].id, shots[2].id]);
    expect(phone.booked.values.map((r) => r.at), [today(7, 45), today(17)]);

    clock.reset();
    await reminders.book(projectId);

    expect(phone.booked.values.map((r) => r.at), [
      today(7, 30),
      today(8, 45),
      today(18),
    ]);
  });

  test('skips shots that are filmed, skipped or have no time', () async {
    await fill(shots[0]);
    await (db.update(db.shots)..where((s) => s.id.equals(shots[1].id))).write(
      const ShotsCompanion(status: Value(ShotStatus.skipped)),
    );
    await (db.update(db.shots)..where((s) => s.id.equals(shots[2].id))).write(
      const ShotsCompanion(reminderAt: Value(null)),
    );

    expect(await reminders.book(projectId), isTrue);

    expect(phone.booked, isEmpty);
    expect(phone.asks, 0, reason: 'nothing to book, so nothing to ask');
  });

  test("filling a shot cancels its reminder and leaves the others", () async {
    await reminders.book(projectId);

    await fill(shots[1]);
    await reminders.filled(shots[1].id);

    expect(phone.booked.keys, [shots[0].id, shots[2].id]);

    // Booking again doesn't bring it back.
    await reminders.book(projectId);
    expect(phone.booked.keys, [shots[0].id, shots[2].id]);
  });

  test('rebooking replaces what was booked, for this project only', () async {
    final other = await projects.start(
      Template.fromJson(fakeFormatJson(times: [null, null, '21:00'])),
    );
    await reminders.book(other);
    await reminders.book(projectId);
    await reminders.book(projectId);

    expect(phone.booked, hasLength(4));

    await reminders.cancel(projectId);

    expect(phone.booked.values.map((r) => r.projectId), [other]);
  });

  test('books nothing when notifications are not allowed', () async {
    phone.allowed = false;

    expect(await reminders.book(projectId), isFalse);
    expect(phone.booked, isEmpty);
    expect(await reminders.remindSoon(projectId), isNull);
    expect(phone.booked, isEmpty);

    phone.allowed = true;
    expect(await reminders.book(projectId), isTrue);
    expect(phone.booked, hasLength(3));
  });

  test('tapping a reminder names its shot', () async {
    await reminders.book(projectId);
    final taps = <ReminderTap>[];
    final listening = phone.taps.listen(taps.add);

    phone.tap(shots[1].id);

    expect(taps, [ReminderTap(projectId: projectId, shotId: shots[1].id)]);
    await listening.cancel();
  });

  test('a tap survives the trip through the notification', () {
    const tap = ReminderTap(projectId: 4, shotId: 17);

    expect(ReminderTap.tryParse(tap.payload), tap);
    expect(ReminderTap.tryParse(null), isNull);
    expect(ReminderTap.tryParse('not ours'), isNull);
    expect(ReminderTap.tryParse('{"shot":"17"}'), isNull);
  });

  test('says which reminder opened the app', () async {
    expect(await phone.launchTap(), isNull);

    phone.launch = const ReminderTap(projectId: 4, shotId: 17);

    expect((await phone.launchTap())!.shotId, 17);
  });

  test('falls back to a line of its own when a shot has no nudge', () async {
    final id = await projects.create(
      formatId: 'day-in-the-life',
      formatVersion: 1,
      title: 'Day in the life, 11 Dec',
      shots: [NewShot(title: 'Coffee', reminderAt: today(9))],
    );

    await reminders.book(id);

    expect(phone.booked.values.single.title, 'Coffee');
    expect(phone.booked.values.single.body, isNotEmpty);
  });

  group('test panel', () {
    test('reminds of the next shot to do in 10 seconds', () async {
      await reminders.book(projectId);
      await fill(shots[0]);
      await reminders.filled(shots[0].id);
      clock.moveAhead(const Duration(hours: 3));
      final tools = reminderTestTools(reminders, projectId);

      await tools.first.run();

      final soon = phone.booked.values.singleWhere((r) => r.id != r.shotId);
      expect(soon.shotId, shots[1].id);
      expect(soon.title, 'Commute time-lapse');
      expect(soon.at, today(7).add(const Duration(seconds: 10)));
      expect(phone.booked, hasLength(3), reason: 'real reminders stay booked');

      await reminders.filled(shots[1].id);
      expect(phone.booked.keys, [shots[2].id]);
    });

    test('does nothing once every shot is done', () async {
      for (final shot in shots) {
        await fill(shot);
      }

      await reminderTestTools(reminders, projectId).first.run();

      expect(phone.booked, isEmpty);
    });

    test('rebooks the reminders', () async {
      await reminderTestTools(reminders, projectId).last.run();

      expect(phone.booked, hasLength(3));
    });
  });
}
