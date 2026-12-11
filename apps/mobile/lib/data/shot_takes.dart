import 'package:drift/drift.dart';

import 'database.dart';

/// A take and the camera roll video it points at.
class TakeClip {
  const TakeClip({required this.take, required this.asset});

  final Take take;
  final Asset asset;
}

/// One shot and its takes, oldest first, so take 1 stays take 1.
class ShotWithTakes {
  const ShotWithTakes({required this.shot, required this.takes});

  final Shot shot;
  final List<TakeClip> takes;

  TakeClip? get chosen {
    for (final clip in takes) {
      if (clip.take.chosen) return clip;
    }
    return null;
  }
}

/// Follows one shot's takes for the take picker. Lives here rather than in
/// `ProjectsRepository` so screens built side by side don't share a file.
class ShotTakes {
  const ShotTakes(this._db);

  final AppDatabase _db;

  /// The shot and its takes, sent again whenever the shot, one of its takes
  /// or one of their assets changes. Null when the shot doesn't exist.
  Stream<ShotWithTakes?> watch(int shotId) {
    final query =
        _db.select(_db.shots).join([
            leftOuterJoin(_db.takes, _db.takes.shotId.equalsExp(_db.shots.id)),
            leftOuterJoin(
              _db.assets,
              _db.assets.id.equalsExp(_db.takes.assetId),
            ),
          ])
          ..where(_db.shots.id.equals(shotId))
          ..orderBy([OrderingTerm.asc(_db.takes.id)]);
    return query.watch().map((rows) {
      if (rows.isEmpty) return null;
      return ShotWithTakes(
        shot: rows.first.readTable(_db.shots),
        takes: [
          for (final row in rows)
            if (row.readTableOrNull(_db.takes) case final take?)
              TakeClip(take: take, asset: row.readTable(_db.assets)),
        ],
      );
    });
  }
}
