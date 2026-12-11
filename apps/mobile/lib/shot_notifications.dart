import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// A notification can only open a shot in its original creator's database.
class ShotReminderLink {
  const ShotReminderLink(this.creatorId, this.projectId, this.shotId);

  final String creatorId;
  final int projectId;
  final int shotId;

  String encode() => jsonEncode({
    'kind': 'shot-reminder',
    'creator': creatorId,
    'project': projectId,
    'shot': shotId,
  });

  static ShotReminderLink? decode(String? payload) {
    if (payload == null) return null;
    try {
      if (jsonDecode(payload)
          case {
            'kind': 'shot-reminder',
            'creator': final String creator,
            'project': final int project,
            'shot': final int shot,
          }
          when creator.isNotEmpty && project > 0 && shot > 0) {
        return ShotReminderLink(creator, project, shot);
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}

abstract interface class ShotNotifications {
  ValueNotifier<ShotReminderLink?> get opened;
  Future<bool> requestPermission();
  Future<List<ShotReminderLink>> pending();
  Future<void> cancel(int shotId);
  Future<void> schedule(
    ShotReminderLink link,
    DateTime phoneTime, {
    required String title,
    required String body,
  });
}

class PhoneShotNotifications implements ShotNotifications {
  PhoneShotNotifications() {
    _ready = _initialize();
  }

  final _plugin = FlutterLocalNotificationsPlugin();
  late final Future<bool> _ready;

  @override
  final opened = ValueNotifier<ShotReminderLink?>(null);

  Future<bool> _initialize() async {
    if (kIsWeb ||
        !const [
          TargetPlatform.android,
          TargetPlatform.iOS,
        ].contains(defaultTargetPlatform)) {
      return false;
    }
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_shot_reminder'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: _onTap,
      );
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _onTap(launch?.notificationResponse);
      }
      return true;
    } on Exception {
      return false;
    }
  }

  void _onTap(NotificationResponse? response) {
    opened.value = ShotReminderLink.decode(response?.payload);
  }

  @override
  Future<bool> requestPermission() async {
    if (!await _ready) return false;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return (await android?.requestNotificationsPermission()) ?? false;
    }
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    return (await ios?.requestPermissions(alert: true, sound: true)) ?? false;
  }

  @override
  Future<List<ShotReminderLink>> pending() async {
    if (!await _ready) return [];
    return [
      for (final notification in await _plugin.pendingNotificationRequests())
        ?ShotReminderLink.decode(notification.payload),
    ];
  }

  @override
  Future<void> cancel(int shotId) => _plugin.cancel(id: shotId);

  @override
  Future<void> schedule(
    ShotReminderLink link,
    DateTime phoneTime, {
    required String title,
    required String body,
  }) => _plugin.zonedSchedule(
    id: link.shotId,
    title: title,
    body: body,
    scheduledDate: tz.TZDateTime.from(phoneTime, tz.UTC),
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        'shot-reminders',
        'Shot reminders',
        channelDescription: 'Prompts for shots on the day you’re filming.',
      ),
      iOS: DarwinNotificationDetails(),
    ),
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    payload: link.encode(),
  );
}
