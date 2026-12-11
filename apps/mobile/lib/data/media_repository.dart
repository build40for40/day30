import 'package:drift/drift.dart';

import '../clock.dart';
import 'camera_roll.dart';
import 'database.dart';

/// Camera roll videos the app knows about, kept by platform id and
/// fingerprint rather than copied.
class MediaRepository {
  MediaRepository(this._db, this._cameraRoll, this._clock);

  final AppDatabase _db;
  final CameraRoll _cameraRoll;
  final Clock _clock;

  /// Remembers a video that was imported or just saved to the camera roll.
  /// Null when the camera roll can't find it.
  Future<Asset?> record(String platformId) async {
    final video = await _cameraRoll.find(platformId);
    if (video == null) return null;
    final fingerprint = video.fingerprint;
    return _db
        .into(_db.assets)
        .insertReturning(
          AssetsCompanion.insert(
            platformId: video.id,
            takenAt: fingerprint.takenAt,
            duration: fingerprint.duration,
            sizeBytes: fingerprint.sizeBytes,
            fileName: fingerprint.fileName,
            recordedAt: _clock.now(),
          ),
          onConflict: DoUpdate(
            (_) => AssetsCompanion(
              takenAt: Value(fingerprint.takenAt),
              duration: Value(fingerprint.duration),
              sizeBytes: Value(fingerprint.sizeBytes),
              fileName: Value(fingerprint.fileName),
              missing: const Value(false),
            ),
            target: [_db.assets.platformId],
          ),
        );
  }

  Future<Asset> asset(int assetId) =>
      (_db.select(_db.assets)..where((a) => a.id.equals(assetId))).getSingle();

  /// The asset's video in the camera roll. Marks the asset missing when it's
  /// gone, and found again when it's back.
  Future<CameraRollVideo?> resolve(int assetId) async {
    final row = await asset(assetId);
    final video = await _cameraRoll.find(row.platformId);
    if ((video == null) != row.missing) {
      await _setMissing(assetId, video == null);
    }
    return video;
  }

  /// Looks for a missing asset's video by its fingerprint, and points the
  /// asset at it. Returns whether it was found.
  Future<bool> rematch(int assetId) async {
    final row = await asset(assetId);
    final fingerprint = _fingerprint(row);
    final candidates = await _cameraRoll.candidates(fingerprint);
    for (final video in candidates) {
      if (video.fingerprint != fingerprint) continue;
      final taken = await (_db.select(
        _db.assets,
      )..where((a) => a.platformId.equals(video.id))).getSingleOrNull();
      if (taken != null && taken.id != assetId) continue;
      await (_db.update(_db.assets)..where((a) => a.id.equals(assetId))).write(
        AssetsCompanion(
          platformId: Value(video.id),
          missing: const Value(false),
        ),
      );
      return true;
    }
    return false;
  }

  Future<void> _setMissing(int assetId, bool missing) =>
      (_db.update(_db.assets)..where((a) => a.id.equals(assetId))).write(
        AssetsCompanion(missing: Value(missing)),
      );

  static Fingerprint _fingerprint(Asset row) => Fingerprint(
    takenAt: row.takenAt,
    duration: row.duration,
    sizeBytes: row.sizeBytes,
    fileName: row.fileName,
  );
}
