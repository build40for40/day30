import 'dart:convert';

import 'package:day30/api.dart';
import 'package:day30/auth/session_tokens.dart';
import 'package:day30/auth/token_store.dart';
import 'package:day30/data/camera_roll.dart';
import 'package:day30/data/database.dart';
import 'package:day30/shot_notifications.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';

/// An unsigned JWT with just the claims the app reads. Never a real token.
String fakeJwt({required DateTime expiresAt, String sub = 'user_fake01'}) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return [
    part({'alg': 'none', 'typ': 'JWT'}),
    part({'sub': sub, 'exp': expiresAt.millisecondsSinceEpoch ~/ 1000}),
    'fake-signature',
  ].join('.');
}

const fakeUser = AuthUser(
  id: 'user_fake01',
  email: 'creator@example.com',
  firstName: 'Alex',
);

const fakeReelPlan = <String, Object?>{
  'format': 'day-in-the-life-talking-head',
  'reason':
      'Show the studio routine, then take the viewer through the decision.',
  'hook': 'Two packing methods. One protects the handle.',
  'open_loop': 'How will you protect the mug handle?',
  'duration_ms': 15500,
  'script':
      'Two packing methods. One protects the handle.\n'
      'The box leaves room for the handle to move.\n'
      'A padded gap keeps the handle clear.',
  'shots': [
    {
      'title': 'Mug to camera',
      'direction': 'Mid shot at the bench. Hold up the mug.',
      'spoken': 'Two packing methods. One protects the handle.',
      'audio': 'to_camera',
      'transition': 'open',
      'cue': 'Bring the handle close when you say it.',
      'start_ms': 0,
      'end_ms': 3000,
    },
    {
      'title': 'Box test',
      'direction': 'Overhead. Lower the mug into the empty box.',
      'spoken': 'The box leaves room for the handle to move.',
      'audio': 'voiceover',
      'transition': 'jump_cut',
      'cue': 'Enter on the grip changing.',
      'start_ms': 3000,
      'end_ms': 6500,
    },
    {
      'title': 'Pad the box',
      'direction': 'Close-up of hands folding the packing paper.',
      'spoken': '',
      'audio': 'natural',
      'transition': 'cutaway',
      'cue': 'Keep the paper rustle.',
      'start_ms': 6500,
      'end_ms': 9000,
    },
    {
      'title': 'Check the gap',
      'direction': 'Film straight down at the space around the handle.',
      'spoken': '',
      'audio': 'natural',
      'transition': 'hold',
      'cue': 'Let the gap register.',
      'start_ms': 9000,
      'end_ms': 12500,
    },
    {
      'title': 'Show the fix',
      'direction':
          'Return to the bench. Point to the gap before closing the box.',
      'spoken': 'A padded gap keeps the handle clear.',
      'audio': 'to_camera',
      'transition': 'cut',
      'cue': '',
      'start_ms': 12500,
      'end_ms': 15500,
    },
  ],
  'references': [
    {
      'id': 'D06',
      'title': 'An Everglades researcher’s day',
      'technique': 'Introduce the role to camera from inside the real setting.',
      'url': 'https://www.instagram.com/reel/DeKKrnwOYEO/',
    },
  ],
};

SessionTokens fakeTokens({
  required DateTime expiresAt,
  String refreshToken = 'refresh-fake-1',
}) => SessionTokens(
  accessToken: fakeJwt(expiresAt: expiresAt),
  refreshToken: refreshToken,
  user: fakeUser,
);

class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([this.tokens]);

  SessionTokens? tokens;
  int writes = 0;

  @override
  Future<SessionTokens?> read() async => tokens;

  @override
  Future<void> write(SessionTokens tokens) async {
    this.tokens = tokens;
    writes++;
  }

  @override
  Future<void> clear() async => tokens = null;
}

/// Hands out `token-1`, then `token-2` after each refresh.
class FakeTokenSource implements AccessTokenSource {
  int version = 1;
  int refreshes = 0;
  bool signedIn = true;
  bool wasRejected = false;

  @override
  Future<String?> accessToken() async => signedIn ? 'token-$version' : null;

  @override
  Future<String?> refresh() async {
    refreshes++;
    if (!signedIn) return null;
    version++;
    return 'token-$version';
  }

  @override
  Future<void> rejected() async {
    wasRejected = true;
    signedIn = false;
  }
}

AppDatabase memoryDatabase() => AppDatabase(NativeDatabase.memory());

class FakeShotNotifications implements ShotNotifications {
  @override
  final opened = ValueNotifier<ShotReminderLink?>(null);

  final scheduled =
      <int, ({ShotReminderLink link, DateTime at, String title})>{};
  bool allowed = true;
  int? failNextShot;

  @override
  Future<bool> requestPermission() async => allowed;

  @override
  Future<List<ShotReminderLink>> pending() async => [
    for (final entry in scheduled.values) entry.link,
  ];

  @override
  Future<void> cancel(int shotId) async {
    scheduled.remove(shotId);
  }

  @override
  Future<void> schedule(
    ShotReminderLink link,
    DateTime phoneTime, {
    required String title,
    required String body,
  }) async {
    if (link.shotId == failNextShot) {
      failNextShot = null;
      throw StateError('Could not schedule');
    }
    scheduled[link.shotId] = (link: link, at: phoneTime, title: title);
  }
}

Future<void> addFormat(AppDatabase db, {String id = 'day-in-the-life'}) => db
    .into(db.formats)
    .insert(
      FormatsCompanion.insert(
        id: id,
        version: 1,
        name: 'Day in the life',
        definition: '{}',
        fetchedAt: DateTime.utc(2026, 12, 11),
      ),
    );

CameraRollVideo fakeVideo(
  String id, {
  String fileName = 'IMG_0001.MOV',
  int sizeBytes = 1000,
}) => CameraRollVideo(
  id: id,
  fingerprint: Fingerprint(
    takenAt: DateTime.utc(2026, 12, 11, 9, 30),
    duration: const Duration(seconds: 4),
    sizeBytes: sizeBytes,
    fileName: fileName,
  ),
);

/// A camera roll held in memory, standing in for photo_manager.
class FakeCameraRoll implements CameraRoll {
  final videos = <String, CameraRollVideo>{};

  void add(CameraRollVideo video) => videos[video.id] = video;

  @override
  Future<CameraRollVideo?> find(String id) async => videos[id];

  @override
  Future<List<CameraRollVideo>> candidates(Fingerprint fingerprint) async => [
    for (final video in videos.values)
      if (video.fingerprint.takenAt == fingerprint.takenAt) video,
  ];
}

/// Day in the life as the Worker serves it, cut down to three shots.
Map<String, Object?> fakeFormatJson({
  String id = 'day-in-the-life',
  String name = 'Day in the life',
  int version = 1,
}) => {
  'id': id,
  'version': version,
  'name': name,
  'summary': 'Small moments from morning to night.',
  'flavour': 'tangerine',
  'shots': [
    {
      'title': "Hook: today's promise",
      'description': 'Say what today is about, straight to camera.',
      'seconds': 3,
      'anchor': 'hook',
      'motion': 'still',
      'place': 'indoor',
    },
    {
      'title': 'Commute time-lapse',
      'description': 'Prop the phone and let the journey rush past.',
      'seconds': 4,
      'anchor': 'middle',
      'motion': 'moving',
      'place': 'outdoor',
    },
    {
      'title': 'Sign-off, walking',
      'description': 'One line to camera on your way out.',
      'seconds': 4,
      'anchor': 'ending',
      'motion': 'moving',
      'place': 'outdoor',
    },
  ],
};
