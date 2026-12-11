import 'dart:convert';

import 'package:drift/drift.dart';

import '../api.dart';
import '../clock.dart';
import '../templates.dart';
import 'database.dart';

/// The formats the Worker served, kept on the phone so the picker still
/// works offline.
class FormatsRepository {
  FormatsRepository(this._db, this._clock);

  final AppDatabase _db;
  final Clock _clock;

  /// The Worker's formats, saved as they arrive. When the Worker can't be
  /// reached, the saved ones, or the error if nothing was ever saved.
  Future<List<Template>> latest(Api api) async {
    try {
      final formats = await api.formats();
      await save(formats);
      return formats;
    } on ApiException catch (e) {
      if (e.error == ApiError.signedOut) rethrow;
      final saved = await all();
      if (saved.isEmpty) rethrow;
      return saved;
    }
  }

  Future<void> save(List<Template> formats) => _db.batch(
    (batch) => batch.insertAllOnConflictUpdate(_db.formats, [
      for (final format in formats)
        FormatsCompanion.insert(
          id: format.id,
          version: format.version,
          name: format.name,
          definition: jsonEncode(format),
          fetchedAt: _clock.now(),
        ),
    ]),
  );

  /// The saved formats, in the order they were first served.
  Future<List<Template>> all() async {
    final rows = await (_db.select(
      _db.formats,
    )..orderBy([(f) => OrderingTerm.asc(f.rowId)])).get();
    return [
      for (final row in rows)
        Template.fromJson(jsonDecode(row.definition) as Map<String, Object?>),
    ];
  }
}
