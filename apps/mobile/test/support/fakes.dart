import 'dart:convert';
import 'dart:io';

import 'package:day30/api.dart';
import 'package:day30/auth/session_tokens.dart';
import 'package:day30/auth/token_store.dart';
import 'package:day30/data/camera_roll.dart';
import 'package:day30/data/database.dart';
import 'package:day30/media/share_video.dart';
import 'package:day30/media/video_stitcher.dart';
import 'package:drift/native.dart';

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

  /// What [file] hands back for each id. Ids not here have no file.
  final files = <String, File>{};

  /// Fractions [file] reports as if downloading from iCloud.
  List<double> downloadSteps = const [];

  @override
  Future<File?> file(
    String id, {
    void Function(double fraction)? onDownload,
  }) async {
    final file = files[id];
    if (file != null) downloadSteps.forEach(onDownload ?? (_) {});
    return file;
  }
}

/// Records what it was asked to stitch, and writes an empty file there.
class FakeVideoStitcher implements VideoStitcher {
  FakeVideoStitcher({List<String>? log}) : log = log ?? [];

  final List<String> log;
  List<StitchClip>? clips;
  bool? withAudio;
  StitchException? error;
  List<double> progressSteps = const [];

  @override
  Future<File> stitch(
    List<StitchClip> clips,
    String outputPath, {
    bool withAudio = true,
    void Function(double fraction)? onProgress,
  }) async {
    log.add('stitch');
    this.clips = clips;
    this.withAudio = withAudio;
    if (error != null) throw error!;
    progressSteps.forEach(onProgress ?? (_) {});
    return File(outputPath).writeAsBytes(const []);
  }
}

class FakeVideoSaver implements VideoSaver {
  FakeVideoSaver({List<String>? log}) : log = log ?? [];

  final List<String> log;
  final saved = <(String path, String title)>[];

  @override
  Future<void> save(File video, {required String title}) async {
    log.add('save');
    saved.add((video.path, title));
  }
}

class FakeVideoSharer implements VideoSharer {
  FakeVideoSharer({List<String>? log}) : log = log ?? [];

  final List<String> log;
  final shared = <String>[];

  @override
  Future<void> share(File video) async {
    log.add('share');
    shared.add(video.path);
  }
}

/// Day in the life as the Worker serves it, cut down to three shots. With
/// [times], one time of day per shot (null for a shot without one), each
/// with a nudge.
Map<String, Object?> fakeFormatJson({
  String id = 'day-in-the-life',
  String name = 'Day in the life',
  int version = 1,
  List<String?>? times,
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
      if (times?[0] != null) ...{
        'at': times![0],
        'nudge': "Morning light's soft. Say today's promise first",
      },
    },
    {
      'title': 'Commute time-lapse',
      'description': 'Prop the phone and let the journey rush past.',
      'seconds': 4,
      'anchor': 'middle',
      'motion': 'moving',
      'place': 'outdoor',
      if (times?[1] != null) ...{
        'at': times![1],
        'nudge': "Heading out? Prop the phone and let it roll",
      },
    },
    {
      'title': 'Sign-off, walking',
      'description': 'One line to camera on your way out.',
      'seconds': 4,
      'anchor': 'ending',
      'motion': 'moving',
      'place': 'outdoor',
      if (times?[2] != null) ...{
        'at': times![2],
        'nudge': "Heading home. One line to camera as you go",
      },
    },
  ],
};
