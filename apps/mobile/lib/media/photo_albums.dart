import 'package:photo_manager/photo_manager.dart';

/// The albums in Photos on iOS. Albums hold references to camera roll
/// videos, so adding a video to one copies nothing.
abstract interface class PhotoAlbums {
  /// False under limited photo access, where iOS won't let the app make or
  /// change albums.
  Future<bool> canEdit();

  /// The id of the creator's own album called [name], if there is one.
  Future<String?> find(String name);

  /// Makes an empty album called [name] and returns its id.
  Future<String> create(String name);

  /// The camera roll ids of the videos in the album.
  Future<List<String>> contents(String albumId);

  /// Appends the videos to the album in the order given.
  Future<void> add(String albumId, List<String> videoIds);

  /// Takes the videos out of the album. They stay in the camera roll.
  Future<void> remove(String albumId, List<String> videoIds);
}

class PhotoManagerAlbums implements PhotoAlbums {
  const PhotoManagerAlbums();

  static const _regularAlbums = PMPathFilter(
    darwin: PMDarwinPathFilter(
      type: [PMDarwinAssetCollectionType.album],
      subType: [PMDarwinAssetCollectionSubtype.albumRegular],
    ),
  );

  @override
  Future<bool> canEdit() async =>
      await PhotoManager.getPermissionState(
        requestOption: const PermissionRequestOption(),
      ) ==
      PermissionState.authorized;

  @override
  Future<String?> find(String name) async {
    final albums = await PhotoManager.getAssetPathList(
      hasAll: false,
      type: RequestType.video,
      pathFilterOption: _regularAlbums,
    );
    for (final album in albums) {
      if (album.name == name) return album.id;
    }
    return null;
  }

  @override
  Future<String> create(String name) async {
    final album = await PhotoManager.editor.darwin.createAlbum(name);
    if (album == null) throw StateError("Photos didn't make the album $name");
    return album.id;
  }

  @override
  Future<List<String>> contents(String albumId) async {
    final album = await _album(albumId);
    final count = await album.assetCountAsync;
    if (count == 0) return [];
    final videos = await album.getAssetListRange(start: 0, end: count);
    return [for (final video in videos) video.id];
  }

  @override
  Future<void> add(String albumId, List<String> videoIds) async {
    final album = await _album(albumId);
    for (final video in await _videos(videoIds)) {
      await PhotoManager.editor.copyAssetToPath(
        asset: video,
        pathEntity: album,
      );
    }
  }

  @override
  Future<void> remove(String albumId, List<String> videoIds) async {
    final videos = await _videos(videoIds);
    if (videos.isEmpty) return;
    await PhotoManager.editor.darwin.removeAssetsInAlbum(
      videos,
      await _album(albumId),
    );
  }

  static Future<AssetPathEntity> _album(String id) =>
      AssetPathEntity.fromId(id, type: RequestType.video);

  static Future<List<AssetEntity>> _videos(List<String> ids) async => [
    for (final id in ids) ?await AssetEntity.fromId(id),
  ];
}
