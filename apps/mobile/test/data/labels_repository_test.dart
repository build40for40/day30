import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/labels_repository.dart';
import 'package:day30/data/media_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late LabelsRepository labels;
  late MediaRepository media;
  late FakeCameraRoll roll;

  setUp(() {
    db = memoryDatabase();
    final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
    roll = FakeCameraRoll();
    labels = LabelsRepository(db, clock);
    media = MediaRepository(db, roll, clock);
  });

  tearDown(() => db.close());

  Future<int> asset(String id) async {
    roll.add(fakeVideo(id));
    return (await media.record(id))!.id;
  }

  test('nests folders and sorts assets into them', () async {
    final broll = await labels.createFolder('B-roll');
    final london = await labels.createFolder('London', parentId: broll);
    final bus = await asset('ph-bus');
    final tube = await asset('ph-tube');

    await labels.addToFolder(bus, london);
    await labels.addToFolder(tube, london);
    await labels.addToFolder(tube, london);
    await labels.removeFromFolder(bus, london);

    expect((await labels.subfolders(null)).map((f) => f.name), ['B-roll']);
    expect((await labels.subfolders(broll)).map((f) => f.name), ['London']);
    expect((await labels.assetsInFolder(london)).map((a) => a.platformId), [
      'ph-tube',
    ]);
  });

  test('deleting a folder deletes the folders inside it', () async {
    final broll = await labels.createFolder('B-roll');
    await labels.createFolder('London', parentId: broll);

    await (db.delete(db.folders)..where((f) => f.id.equals(broll))).go();

    expect(await db.select(db.folders).get(), isEmpty);
  });

  test('tags assets, sharing a tag between them', () async {
    final bus = await asset('ph-bus');
    final tube = await asset('ph-tube');

    await labels.tag(bus, 'transport');
    await labels.tag(bus, 'outdoor');
    await labels.tag(tube, 'transport');

    expect((await labels.tagsOf(bus)).map((t) => t.name), [
      'outdoor',
      'transport',
    ]);
    expect(await db.select(db.tags).get(), hasLength(2));

    final transport = (await labels.tagsOf(tube)).single;
    await labels.untag(tube, transport.id);
    expect(await labels.tagsOf(tube), isEmpty);
  });
}
