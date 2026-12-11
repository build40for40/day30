import 'package:drift/drift.dart';

import '../clock.dart';
import 'database.dart';

/// Folders and tags the creator sorts assets with. They stay in the app.
class LabelsRepository {
  LabelsRepository(this._db, this._clock);

  final AppDatabase _db;
  final Clock _clock;

  /// Creates a folder, inside [parentId] if given. Returns its id.
  Future<int> createFolder(String name, {int? parentId}) => _db
      .into(_db.folders)
      .insert(
        FoldersCompanion.insert(
          name: name,
          parentId: Value(parentId),
          createdAt: _clock.now(),
        ),
      );

  Future<List<Folder>> subfolders(int? parentId) =>
      (_db.select(_db.folders)
            ..where(
              (f) => parentId == null
                  ? f.parentId.isNull()
                  : f.parentId.equals(parentId),
            )
            ..orderBy([(f) => OrderingTerm.asc(f.name)]))
          .get();

  Future<void> addToFolder(int assetId, int folderId) => _db
      .into(_db.assetFolders)
      .insert(
        AssetFoldersCompanion.insert(assetId: assetId, folderId: folderId),
        mode: InsertMode.insertOrIgnore,
      );

  Future<void> removeFromFolder(int assetId, int folderId) =>
      (_db.delete(_db.assetFolders)..where(
            (af) => af.assetId.equals(assetId) & af.folderId.equals(folderId),
          ))
          .go();

  Future<List<Asset>> assetsInFolder(int folderId) {
    final query = _db.select(_db.assets).join([
      innerJoin(
        _db.assetFolders,
        _db.assetFolders.assetId.equalsExp(_db.assets.id),
      ),
    ])..where(_db.assetFolders.folderId.equals(folderId));
    return query.map((row) => row.readTable(_db.assets)).get();
  }

  /// Tags the asset with [name], creating the tag the first time it's used.
  Future<void> tag(int assetId, String name) => _db.transaction(() async {
    final tag = await _db
        .into(_db.tags)
        .insertReturning(
          TagsCompanion.insert(name: name),
          onConflict: DoUpdate(
            (old) => TagsCompanion.custom(name: old.name),
            target: [_db.tags.name],
          ),
        );
    await _db
        .into(_db.assetTags)
        .insert(
          AssetTagsCompanion.insert(assetId: assetId, tagId: tag.id),
          mode: InsertMode.insertOrIgnore,
        );
  });

  Future<void> untag(int assetId, int tagId) => (_db.delete(
    _db.assetTags,
  )..where((at) => at.assetId.equals(assetId) & at.tagId.equals(tagId))).go();

  Future<List<Tag>> tagsOf(int assetId) {
    final query =
        _db.select(_db.tags).join([
            innerJoin(
              _db.assetTags,
              _db.assetTags.tagId.equalsExp(_db.tags.id),
            ),
          ])
          ..where(_db.assetTags.assetId.equals(assetId))
          ..orderBy([OrderingTerm.asc(_db.tags.name)]);
    return query.map((row) => row.readTable(_db.tags)).get();
  }
}
