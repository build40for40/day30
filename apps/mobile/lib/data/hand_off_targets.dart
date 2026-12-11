import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';

/// Where the chosen takes can be sent. Shotlist never posts anything itself:
/// every destination ends in another app, with the creator in charge.
enum ExportDestination {
  instagram('Instagram'),
  tiktok('TikTok'),
  capcut('CapCut'),
  shareSheet('Another app');

  const ExportDestination(this.label);

  final String label;
}

/// The album or the share sheet couldn't be reached at all: access to the
/// camera roll was refused, or the phone turned the request down.
class HandOffFailed implements Exception {
  const HandOffFailed(this.reason);

  final String reason;

  @override
  String toString() => 'HandOffFailed: $reason';
}

/// The ways out of the app for a finished project. Clips are named by their
/// camera roll ids (`localIdentifier` on iOS, the MediaStore `_id` on
/// Android), always in shot order.
///
/// Both calls are all or nothing. They return the ids the camera roll could
/// no longer find: when that list isn't empty, nothing was saved or sent.
/// They throw [HandOffFailed] when the phone refuses.
abstract interface class HandOffTargets {
  /// Puts the videos with [ids] into a camera roll album called [album], in
  /// the order given.
  Future<List<String>> saveToAlbum(String album, List<String> ids);

  /// Hands the videos with [ids] to [destination], in the order given.
  Future<List<String>> send(List<String> ids, ExportDestination destination);
}

/// The real thing: `photo_manager` for the album, `share_plus` for sending.
///
/// None of this can be proven without a phone. See "To check on a real
/// phone" in ARCHITECTURE.md.
class PhoneHandOffTargets implements HandOffTargets {
  const PhoneHandOffTargets();

  /// On iOS the album is a real Photos album and the videos are added to it
  /// by reference, one at a time so the album keeps shot order. An album
  /// with the same name is reused, and a video already in it is left alone.
  ///
  /// Android has no albums, only folders, so each video is copied into
  /// `Movies/<album>`, which gallery apps and editors list as an album. The
  /// copies are new files with new ids (the originals stay where they are),
  /// they take up space, and saving the same project twice copies them
  /// twice. They are written in shot order, so a picker sorted by date added
  /// shows them in order or exactly reversed.
  ///
  /// Whether CapCut's, Instagram's or TikTok's picker keeps the album's
  /// order is unproven: they may sort by when each clip was filmed.
  @override
  Future<List<String>> saveToAlbum(String album, List<String> ids) async {
    try {
      final (assets, missing) = await _resolve(ids);
      if (missing.isNotEmpty) return missing;
      if (defaultTargetPlatform == TargetPlatform.android) {
        final folder =
            'Movies/${album.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')}';
        for (final asset in assets) {
          final file = await asset.originFile;
          if (file == null) return [asset.id];
          await PhotoManager.editor.saveVideo(
            file,
            title: await asset.titleAsync,
            relativePath: folder,
          );
        }
        return [];
      }
      final albums = await PhotoManager.getAssetPathList(hasAll: false);
      final path =
          albums.where((path) => path.name == album).firstOrNull ??
          await PhotoManager.editor.darwin.createAlbum(album);
      if (path == null) throw const HandOffFailed("couldn't make the album");
      for (final asset in assets) {
        await PhotoManager.editor.copyAssetToPath(
          asset: asset,
          pathEntity: path,
        );
      }
      return [];
    } on HandOffFailed {
      rethrow;
    } catch (error) {
      throw HandOffFailed('$error');
    }
  }

  /// Every destination opens the system share sheet with the videos in shot
  /// order, and the creator picks the app there. Instagram, TikTok and
  /// CapCut have no documented way for another app to hand them several
  /// clips directly (see "Handing off to editors" in ARCHITECTURE.md), and
  /// `share_plus` can't aim the sheet at one app, so [destination] changes
  /// nothing here yet. It's in the interface so a direct route (TikTok's
  /// Share Kit, a CapCut template link) can be added per app later.
  ///
  /// Unproven on a phone: whether each app shows up in the sheet for several
  /// videos, and whether it keeps their order.
  ///
  /// The share sheet needs files, so each video is read out of the camera
  /// roll first. On iOS that can mean downloading the original from iCloud,
  /// with no progress shown, and both platforms make temporary copies.
  @override
  Future<List<String>> send(
    List<String> ids,
    ExportDestination destination,
  ) async {
    try {
      final (assets, missing) = await _resolve(ids);
      if (missing.isNotEmpty) return missing;
      final files = <XFile>[];
      for (final asset in assets) {
        final file = await asset.originFile;
        if (file == null) return [asset.id];
        files.add(XFile(file.path));
      }
      await SharePlus.instance.share(ShareParams(files: files));
      return [];
    } catch (error) {
      throw HandOffFailed('$error');
    }
  }

  static Future<(List<AssetEntity>, List<String>)> _resolve(
    List<String> ids,
  ) async {
    final assets = <AssetEntity>[];
    final missing = <String>[];
    for (final id in ids) {
      final asset = await AssetEntity.fromId(id);
      asset == null ? missing.add(id) : assets.add(asset);
    }
    return (assets, missing);
  }
}

/// Remembers what it was asked to do, standing in for the phone in tests.
class FakeHandOffTargets implements HandOffTargets {
  /// Every album saved, as its name and the ids in the order given.
  final albums = <({String album, List<String> ids})>[];

  /// Every send, as its destination and the ids in the order given.
  final sent = <({ExportDestination destination, List<String> ids})>[];

  /// Ids the pretend camera roll has lost.
  final gone = <String>{};

  /// Set to make the next calls fail the way a refused permission does.
  HandOffFailed? failure;

  @override
  Future<List<String>> saveToAlbum(String album, List<String> ids) async {
    if (failure case final failure?) throw failure;
    final missing = ids.where(gone.contains).toList();
    if (missing.isEmpty) albums.add((album: album, ids: List.of(ids)));
    return missing;
  }

  @override
  Future<List<String>> send(
    List<String> ids,
    ExportDestination destination,
  ) async {
    if (failure case final failure?) throw failure;
    final missing = ids.where(gone.contains).toList();
    if (missing.isEmpty) {
      sent.add((destination: destination, ids: List.of(ids)));
    }
    return missing;
  }
}
