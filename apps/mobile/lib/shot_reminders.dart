import 'clock.dart';
import 'data/database.dart';
import 'data/projects_repository.dart';
import 'shot_notifications.dart';

class ShotReminders {
  ShotReminders(this.notifications, this.clock);

  final ShotNotifications notifications;
  final Clock clock;
  Future<void> _pending = Future.value();

  /// Replace this project's alarms. If a write fails, keep the prior alarms.
  Future<bool> save({
    required ProjectsRepository projects,
    required String creatorId,
    required int projectId,
    required Map<int, DateTime> times,
  }) => _serial(() async {
    final shots = {
      for (final shot in await projects.shots(projectId)) shot.id: shot,
    };
    if (times.entries.any(
      (entry) =>
          shots[entry.key]?.status != ShotStatus.toDo ||
          !entry.value.isAfter(clock.now()),
    )) {
      throw StateError('A reminder time or shot changed.');
    }
    if (times.isNotEmpty && !await notifications.requestPermission()) {
      return false;
    }
    final prior = {
      for (final link in await notifications.pending())
        if (link.creatorId == creatorId && link.projectId == projectId)
          link.shotId,
    };
    try {
      for (final entry in times.entries) {
        await _schedule(creatorId, shots[entry.key]!, entry.value);
      }
      for (final id in prior.difference(times.keys.toSet())) {
        await notifications.cancel(id);
      }
      await projects.replaceShotReminders(projectId, times);
    } on Object catch (error, stack) {
      for (final id in {...prior, ...times.keys}) {
        final shot = shots[id];
        final saved = shot?.reminderAt;
        try {
          if (prior.contains(id) &&
              shot?.status == ShotStatus.toDo &&
              saved != null &&
              saved.isAfter(clock.now())) {
            await _schedule(creatorId, shot!, saved);
          } else {
            await notifications.cancel(id);
          }
        } on Object {
          // Continue restoring the other shots if the platform is unavailable.
        }
      }
      Error.throwWithStackTrace(error, stack);
    }
    return true;
  });

  Future<void> cancelMissing(String creatorId, Set<int> remaining) =>
      _serial(() async {
        for (final link in await notifications.pending()) {
          if (link.creatorId == creatorId && !remaining.contains(link.shotId)) {
            await notifications.cancel(link.shotId);
          }
        }
      });

  Future<void> keepCreator(String? creatorId) => _serial(() async {
    for (final link in await notifications.pending()) {
      if (link.creatorId != creatorId) await notifications.cancel(link.shotId);
    }
  });

  Future<void> _schedule(String creatorId, Shot shot, DateTime when) {
    final phoneTime = clock.onPhone(when);
    if (!phoneTime.isAfter(clock.phoneNow())) {
      throw StateError('Choose a reminder time in the future.');
    }
    return notifications.schedule(
      ShotReminderLink(creatorId, shot.projectId, shot.id),
      phoneTime,
      title: 'Film ${shot.title}',
      body: shot.nudge ?? shot.description ?? 'Open this shot in Shotlist.',
    );
  }

  Future<T> _serial<T>(Future<T> Function() task) {
    final run = _pending.then((_) => task());
    _pending = run.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return run;
  }
}
