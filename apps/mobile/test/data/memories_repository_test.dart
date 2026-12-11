import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/memories_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late Clock clock;
  late MemoriesRepository memories;

  setUp(() {
    db = memoryDatabase();
    clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
    memories = MemoriesRepository(db, clock);
  });

  tearDown(() => db.close());

  test('applies added, updated and forgotten memories', () async {
    await memories.apply([
      const AddMemory('Films skincare on TikTok'),
      const AddMemory('Posts at 7pm'),
    ]);
    final [skincare, sevenPm] = await memories.all();

    final session = await db
        .into(db.sessions)
        .insert(
          SessionsCompanion.insert(
            kind: SessionKind.planning,
            startedAt: clock.now(),
          ),
        );
    clock.moveAhead(const Duration(hours: 1));
    await memories.apply([
      UpdateMemory(skincare.id, 'Films skincare and GRWM on TikTok'),
      ForgetMemory(sevenPm.id),
      const AddMemory('Audience is mostly students'),
    ], sessionId: session);

    final [updated, added] = await memories.all();
    expect(updated.content, 'Films skincare and GRWM on TikTok');
    expect(updated.createdAt.isAtSameMomentAs(skincare.createdAt), isTrue);
    expect(updated.updatedAt.isAtSameMomentAs(clock.now()), isTrue);
    expect(added.content, 'Audience is mostly students');
    expect(added.sessionId, session);
  });
}
