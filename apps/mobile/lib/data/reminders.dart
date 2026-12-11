import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../clock.dart';
import '../debug_panel.dart' show TestTool;
import '../theme.dart';
import 'database.dart';
import 'projects_repository.dart';

/// One notification to book with the phone.
class Reminder {
  const Reminder({
    required this.id,
    required this.projectId,
    required this.shotId,
    required this.title,
    required this.body,
    required this.at,
  });

  /// The phone's handle for it: booking the same id again replaces it.
  final int id;
  final int projectId;
  final int shotId;
  final String title;
  final String body;

  /// When it shows, by the phone's own clock (`clock.onPhone(...)`).
  final DateTime at;

  ReminderTap get tap => ReminderTap(projectId: projectId, shotId: shotId);
}

/// The creator tapped a reminder: which shot's box to open.
class ReminderTap {
  const ReminderTap({required this.projectId, required this.shotId});

  /// Null when [payload] isn't one of ours.
  static ReminderTap? tryParse(String? payload) {
    if (payload == null) return null;
    try {
      final json = jsonDecode(payload);
      if (json case {'project': final int project, 'shot': final int shot}) {
        return ReminderTap(projectId: project, shotId: shot);
      }
    } on FormatException {
      // Not ours.
    }
    return null;
  }

  final int projectId;
  final int shotId;

  /// What travels with the notification, so a tap can name its shot.
  String get payload => jsonEncode({'project': projectId, 'shot': shotId});

  @override
  bool operator ==(Object other) =>
      other is ReminderTap &&
      other.projectId == projectId &&
      other.shotId == shotId;

  @override
  int get hashCode => Object.hash(projectId, shotId);

  @override
  String toString() => 'ReminderTap(project $projectId, shot $shotId)';
}

/// The phone's notifications, as far as reminders need them.
abstract class Reminders {
  /// Asks the creator to allow notifications. False when they said no.
  Future<bool> allow();

  /// Books [reminder] to show at its time, replacing any with the same id.
  Future<void> book(Reminder reminder);

  Future<void> cancel(int id);

  /// Cancels every reminder still waiting for one of the project's shots.
  Future<void> cancelProject(int projectId);

  /// Sent each time the creator taps a reminder while the app is running.
  Stream<ReminderTap> get taps;

  /// The reminder the creator tapped to open the app, if that's how it
  /// started. [taps] never carries this one.
  Future<ReminderTap?> launchTap();
}

/// Reminders through `flutter_local_notifications`.
class PhoneReminders implements Reminders {
  PhoneReminders([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _taps = StreamController<ReminderTap>.broadcast();
  Future<void>? _ready;

  Future<void> _start() => _ready ??= _plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      // Permission is asked for in [allow], when there's a reminder to book.
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    ),
    onDidReceiveNotificationResponse: (response) {
      final tap = ReminderTap.tryParse(response.payload);
      if (tap != null) _taps.add(tap);
    },
  );

  @override
  Future<bool> allow() async {
    await _start();
    final allowed = switch (defaultTargetPlatform) {
      TargetPlatform.android =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission(),
      TargetPlatform.iOS =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true),
      _ => false,
    };
    return allowed ?? false;
  }

  @override
  Future<void> book(Reminder reminder) async {
    await _start();
    try {
      await _plugin.zonedSchedule(
        id: reminder.id,
        title: reminder.title,
        body: reminder.body,
        payload: reminder.tap.payload,
        // A moment in time, so the phone's time zone doesn't come into it.
        scheduledDate: tz.TZDateTime.from(reminder.at, tz.UTC),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'shot-reminders',
            'Shot reminders',
            channelDescription: "A nudge when it's time to film a shot",
            importance: Importance.high,
            priority: Priority.high,
            color: Flavour.lemon.pop,
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        // Close enough for a nudge, and needs no exact alarm permission.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } on ArgumentError {
      // Its time passed while we were booking it. Nothing to show.
    }
  }

  @override
  Future<void> cancel(int id) async {
    await _start();
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> cancelProject(int projectId) async {
    await _start();
    for (final pending in await _plugin.pendingNotificationRequests()) {
      if (ReminderTap.tryParse(pending.payload)?.projectId == projectId) {
        await _plugin.cancel(id: pending.id);
      }
    }
  }

  @override
  Stream<ReminderTap> get taps => _taps.stream;

  @override
  Future<ReminderTap?> launchTap() async {
    await _start();
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch == null || !launch.didNotificationLaunchApp) return null;
    return ReminderTap.tryParse(launch.notificationResponse?.payload);
  }
}

/// Reminders held in memory, standing in for the phone in tests.
class FakeReminders implements Reminders {
  FakeReminders({this.allowed = true, this.launch});

  /// What the creator answers when asked to allow notifications.
  bool allowed;

  /// The reminder that opened the app, if any.
  ReminderTap? launch;
  int asks = 0;

  /// What's booked and still waiting, by id.
  final booked = <int, Reminder>{};
  final _taps = StreamController<ReminderTap>.broadcast(sync: true);

  /// Taps the reminder with [id], as the creator would once it has shown.
  void tap(int id) => _taps.add(booked.remove(id)!.tap);

  @override
  Future<bool> allow() async {
    asks++;
    return allowed;
  }

  @override
  Future<void> book(Reminder reminder) async => booked[reminder.id] = reminder;

  @override
  Future<void> cancel(int id) async => booked.remove(id);

  @override
  Future<void> cancelProject(int projectId) async =>
      booked.removeWhere((_, reminder) => reminder.projectId == projectId);

  @override
  Stream<ReminderTap> get taps => _taps.stream;

  @override
  Future<ReminderTap?> launchTap() async => launch;
}

/// Books a project's shots as reminders: one for each shot that's still to
/// do and whose time is still ahead.
class ShotReminders {
  ShotReminders(this._reminders, this._projects, this._clock);

  final Reminders _reminders;
  final ProjectsRepository _projects;
  final Clock _clock;

  /// Books the project's reminders afresh, dropping any booked before, so
  /// call it again whenever the shots or the clock change. False when there
  /// were reminders to book and the creator hasn't allowed notifications.
  Future<bool> book(int projectId) async {
    await _reminders.cancelProject(projectId);
    final now = _clock.now();
    final due = [
      for (final shot in await _projects.shots(projectId))
        if (shot.status == ShotStatus.toDo &&
            (shot.reminderAt?.isAfter(now) ?? false))
          shot,
    ];
    if (due.isEmpty) return true;
    if (!await _reminders.allow()) return false;
    for (final shot in due) {
      await _reminders.book(_reminder(shot, _clock.onPhone(shot.reminderAt!)));
    }
    return true;
  }

  /// The shot got a take or was skipped, so its reminder has nothing to say.
  Future<void> filled(int shotId) async {
    await _reminders.cancel(shotId);
    await _reminders.cancel(_soonId(shotId));
  }

  /// Drops every reminder of the project, for when it's handed off.
  Future<void> cancel(int projectId) => _reminders.cancelProject(projectId);

  /// Shows the reminder of the project's next shot to do [after] a moment,
  /// whatever its time, leaving its real reminder booked. Null when every
  /// shot is done or notifications aren't allowed.
  Future<Shot?> remindSoon(
    int projectId, {
    Duration after = const Duration(seconds: 10),
  }) async {
    final shots = await _projects.shots(projectId);
    final next = shots.where((s) => s.status == ShotStatus.toDo).firstOrNull;
    if (next == null || !await _reminders.allow()) return null;
    await _reminders.book(
      _reminder(next, _clock.phoneNow().add(after), id: _soonId(next.id)),
    );
    return next;
  }

  Reminder _reminder(Shot shot, DateTime at, {int? id}) => Reminder(
    id: id ?? shot.id,
    projectId: shot.projectId,
    shotId: shot.id,
    title: reminderTitle(shot),
    body: reminderBody(shot),
    at: at,
  );
}

/// A try-out reminder sits beside the shot's real one instead of replacing
/// it. Shot ids start at 1, so the negatives are free.
int _soonId(int shotId) => -shotId;

/// The reminder's headline: the shot, as its box names it.
String reminderTitle(Shot shot) => shot.title;

/// What the reminder says: the shot's nudge, or a line that fits any shot.
String reminderBody(Shot shot) {
  final nudge = shot.nudge?.trim() ?? '';
  return nudge.isEmpty ? 'Good moment for this one. Phone out' : nudge;
}

/// Tools for the test panel of an open project, so a reminder can be tried
/// without waiting for its time.
List<TestTool> reminderTestTools(ShotReminders reminders, int projectId) => [
  (
    label: 'Remind me of the next shot in 10 seconds',
    run: () async {
      await reminders.remindSoon(projectId);
    },
  ),
  (
    label: 'Rebook reminders',
    run: () async {
      await reminders.book(projectId);
    },
  ),
];
