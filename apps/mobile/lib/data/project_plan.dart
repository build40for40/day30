import 'package:drift/drift.dart';

import 'database.dart';

/// What the creator said they want to film, kept in the project's `idea`.
class ProjectPlans {
  ProjectPlans(this._db);

  final AppDatabase _db;

  /// Keeps [plan] with the project, replacing any earlier one. Null or
  /// blank, as when the creator skipped, clears it.
  Future<void> save(int projectId, String? plan) async {
    final words = plan?.trim() ?? '';
    final changed =
        await (_db.update(
          _db.projects,
        )..where((p) => p.id.equals(projectId))).write(
          ProjectsCompanion(idea: Value(words.isEmpty ? null : words)),
        );
    if (changed == 0) {
      throw ArgumentError.value(projectId, 'projectId', 'No such project');
    }
  }

  /// Null when the creator skipped, or the project doesn't exist.
  Future<String?> read(int projectId) async {
    final project = await (_db.select(
      _db.projects,
    )..where((p) => p.id.equals(projectId))).getSingleOrNull();
    return project?.idea;
  }
}
