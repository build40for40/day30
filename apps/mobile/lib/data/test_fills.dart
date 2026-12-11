import 'database.dart';
import 'projects_repository.dart';

/// Fills and empties shot boxes by hand, for the test panel. A fill is a
/// take of a made-up video that isn't in the camera roll.
class TestFills {
  TestFills(this._db, this._projects, this._now);

  final AppDatabase _db;
  final ProjectsRepository _projects;
  final DateTime Function() _now;

  /// Adds a take to the first empty box. False when every box is filled.
  Future<bool> fillNext(int projectId) async {
    for (final shot in await _projects.shots(projectId)) {
      if ((await _projects.takes(shot.id)).isNotEmpty) continue;
      final now = _now();
      final assetId = await _db
          .into(_db.assets)
          .insert(
            AssetsCompanion.insert(
              platformId: 'test-panel-${shot.id}-${now.microsecondsSinceEpoch}',
              takenAt: now,
              duration: shot.targetDuration ?? const Duration(seconds: 3),
              sizeBytes: 0,
              fileName: 'test-panel.mov',
              recordedAt: now,
            ),
          );
      await _projects.addTake(shot.id, assetId);
      return true;
    }
    return false;
  }

  /// Removes every take from the last filled box. False when none is filled.
  Future<bool> emptyLast(int projectId) async {
    final shots = await _projects.shots(projectId);
    for (final shot in shots.reversed) {
      final takes = await _projects.takes(shot.id);
      if (takes.isEmpty) continue;
      for (final take in takes) {
        await _projects.removeTake(take.id);
      }
      return true;
    }
    return false;
  }
}
