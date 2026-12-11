import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/media_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  final now = DateTime.utc(2026, 12, 11, 12);
  late AppDatabase db;
  late FakeCameraRoll roll;
  late MediaRepository media;

  setUp(() {
    db = memoryDatabase();
    roll = FakeCameraRoll();
    media = MediaRepository(db, roll, Clock(phone: () => now));
  });

  tearDown(() => db.close());

  test('records a camera roll video by id and fingerprint', () async {
    roll.add(fakeVideo('ph-1', fileName: 'IMG_0042.MOV', sizeBytes: 5120));

    final asset = await media.record('ph-1');

    expect(asset!.platformId, 'ph-1');
    expect(asset.fileName, 'IMG_0042.MOV');
    expect(asset.sizeBytes, 5120);
    expect(asset.duration, const Duration(seconds: 4));
    expect(
      asset.takenAt.isAtSameMomentAs(DateTime.utc(2026, 12, 11, 9, 30)),
      isTrue,
    );
    expect(asset.recordedAt.isAtSameMomentAs(now), isTrue);
    expect(asset.missing, isFalse);
  });

  test('records the same video once', () async {
    roll.add(fakeVideo('ph-1'));

    final first = await media.record('ph-1');
    final second = await media.record('ph-1');

    expect(second!.id, first!.id);
    expect(await db.select(db.assets).get(), hasLength(1));
  });

  test("won't record a video the camera roll can't find", () async {
    expect(await media.record('ph-gone'), isNull);
  });

  test('marks an asset missing when its video is gone, and back', () async {
    roll.add(fakeVideo('ph-1'));
    final asset = (await media.record('ph-1'))!;

    roll.videos.clear();
    expect(await media.resolve(asset.id), isNull);
    expect((await media.asset(asset.id)).missing, isTrue);

    roll.add(fakeVideo('ph-1'));
    expect((await media.resolve(asset.id))!.id, 'ph-1');
    expect((await media.asset(asset.id)).missing, isFalse);
  });

  test('re-matches a missing asset by its fingerprint', () async {
    roll.add(fakeVideo('ph-old'));
    final asset = (await media.record('ph-old'))!;
    roll.videos.clear();
    await media.resolve(asset.id);

    roll
      ..add(fakeVideo('ph-other', sizeBytes: 999))
      ..add(fakeVideo('ph-new'));

    expect(await media.rematch(asset.id), isTrue);
    final found = await media.asset(asset.id);
    expect(found.platformId, 'ph-new');
    expect(found.missing, isFalse);
  });

  test(
    'leaves an asset missing when nothing matches its fingerprint',
    () async {
      roll.add(fakeVideo('ph-old'));
      final asset = (await media.record('ph-old'))!;
      roll.videos.clear();
      await media.resolve(asset.id);

      roll.add(fakeVideo('ph-other', fileName: 'IMG_9999.MOV'));

      expect(await media.rematch(asset.id), isFalse);
      expect((await media.asset(asset.id)).platformId, 'ph-old');
    },
  );
}
