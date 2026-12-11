import 'package:drift/drift.dart';

import '../clock.dart';
import 'database.dart';

/// One change `POST /memory` asks for.
sealed class MemoryChange {
  const MemoryChange();
}

class AddMemory extends MemoryChange {
  const AddMemory(this.content);

  final String content;
}

class UpdateMemory extends MemoryChange {
  const UpdateMemory(this.id, this.content);

  final int id;
  final String content;
}

class ForgetMemory extends MemoryChange {
  const ForgetMemory(this.id);

  final int id;
}

/// What the agent has learned about the creator.
class MemoriesRepository {
  MemoriesRepository(this._db, this._clock);

  final AppDatabase _db;
  final Clock _clock;

  Future<List<Memory>> all() => (_db.select(
    _db.memories,
  )..orderBy([(m) => OrderingTerm.asc(m.id)])).get();

  /// Applies [changes] all together, crediting new memories to [sessionId].
  /// Changes to memories that no longer exist are skipped.
  Future<void> apply(
    List<MemoryChange> changes, {
    int? sessionId,
  }) => _db.transaction(() async {
    final now = _clock.now();
    for (final change in changes) {
      switch (change) {
        case AddMemory(:final content):
          await _db
              .into(_db.memories)
              .insert(
                MemoriesCompanion.insert(
                  content: content,
                  sessionId: Value(sessionId),
                  createdAt: now,
                  updatedAt: now,
                ),
              );
        case UpdateMemory(:final id, :final content):
          await (_db.update(_db.memories)..where((m) => m.id.equals(id))).write(
            MemoriesCompanion(content: Value(content), updatedAt: Value(now)),
          );
        case ForgetMemory(:final id):
          await (_db.delete(_db.memories)..where((m) => m.id.equals(id))).go();
      }
    }
  });
}
