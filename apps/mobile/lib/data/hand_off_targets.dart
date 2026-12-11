import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:characters/characters.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import '../media/clip_sharer.dart';
import '../media/export_clips.dart';
import '../media/project_album.dart';
import '../media/share_video.dart';
import '../media/video_stitcher.dart';
import 'camera_roll.dart';

/// One chosen take on its way out of the app.
class HandOffClip {
  const HandOffClip({required this.id, required this.name, this.length});

  /// The take's camera roll id (`localIdentifier` on iOS, the MediaStore
  /// `_id` on Android).
  final String id;

  /// What Export clips calls the file, without an extension:
  /// `01 Hook, today's promise`. See [clipName].
  final String name;

  /// How long the shot runs, which Share video cuts the take to, from its
  /// start. Null keeps the whole take.
  final Duration? length;

  @override
  bool operator ==(Object other) =>
      other is HandOffClip &&
      other.id == id &&
      other.name == name &&
      other.length == length;

  @override
  int get hashCode => Object.hash(id, name, length);

  @override
  String toString() => 'HandOffClip($id, $name, $length)';
}

/// The file name that carries a clip's place in the grid out of the app:
/// its [number] (from 1) padded so that names sort in grid order, then the
/// shot's [title] with anything a file system refuses taken out.
/// `clipName(1, "Hook: today's promise")` is `01 Hook, today's promise`.
///
/// [of] is how many clips are going, so a grid of 100 or more pads to three
/// digits.
String clipName(int number, String title, {int of = 0}) {
  final width = '$of'.length < 2 ? 2 : '$of'.length;
  var words = title
      .replaceAll(RegExp(r'\s*:\s+'), ', ')
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (words.characters.length > 60) {
    words = words.characters.take(60).toString().trim();
  }
  words = words.replaceAll(RegExp(r'^\.+|[. ]+$'), '');
  final place = '$number'.padLeft(width, '0');
  return words.isEmpty ? place : '$place $words';
}

/// How a hand off ended when the phone didn't refuse it.
class HandOffResult {
  /// The share sheet took the files and the creator picked somewhere for
  /// them to go (or the phone can't tell us whether they did).
  const HandOffResult.sent() : sent = true, missing = const [];

  /// The share sheet opened and the creator closed it without picking.
  const HandOffResult.dismissed() : sent = false, missing = const [];

  /// The camera roll no longer has these ids, so nothing was sent.
  const HandOffResult.missing(this.missing) : sent = false;

  final bool sent;
  final List<String> missing;
}

/// The share sheet or the camera roll couldn't be reached at all: access
/// was refused, or the phone turned the request down.
class HandOffFailed implements Exception {
  const HandOffFailed(this.reason);

  final String reason;

  @override
  String toString() => 'HandOffFailed: $reason';
}

/// Share video was asked for where joining takes isn't built yet. The
/// screen checks [HandOffTargets.canShareVideo] first, so seeing this means
/// something called [HandOffTargets.shareVideo] without looking.
class ShareVideoNotBuilt implements Exception {
  const ShareVideoNotBuilt();

  @override
  String toString() =>
      "ShareVideoNotBuilt: joining takes on the phone isn't built yet";
}

/// The two ways out of the app for a finished project. Both end in the
/// system share sheet, where the creator picks the app: Shotlist never
/// posts anything itself. See "Handing off" in ARCHITECTURE.md.
///
/// Clips are always given in grid order. Both calls are all or nothing:
/// when the camera roll has lost a clip the result names it and nothing is
/// sent. They throw [HandOffFailed] when the phone refuses.
abstract interface class HandOffTargets {
  /// Whether [shareVideo] can do its job here. Where it can't, the screen
  /// says so instead of offering the button.
  bool get canShareVideo;

  /// Export clips: on iOS a Photos album named after [title] first, then
  /// every clip as its own file, named [HandOffClip.name] plus the
  /// original's extension, sent through the share sheet together.
  /// [shareOrigin] is where the share sheet points from on an iPad.
  Future<HandOffResult> exportClips(
    List<HandOffClip> clips, {
    required String title,
    Rect? shareOrigin,
  });

  /// Share video: the clips joined into one 9:16 MP4 called [title], each
  /// cut to its [HandOffClip.length], saved to the camera roll and sent
  /// through the share sheet. [onProgress] hears how far the joining has
  /// got, from 0 to 1. [shareOrigin] is where the share sheet points from on
  /// an iPad.
  ///
  /// Throws [ShareVideoNotBuilt] when [canShareVideo] is false.
  Future<HandOffResult> shareVideo(
    List<HandOffClip> clips, {
    required String title,
    void Function(double progress)? onProgress,
    Rect? shareOrigin,
  });
}

/// The real thing: [ExportClips] and [ShareVideo] over the camera roll,
/// Photos and the share sheet.
///
/// None of this can be proven without a phone. See "To check on a real
/// phone" in ARCHITECTURE.md.
class PhoneHandOffTargets implements HandOffTargets {
  const PhoneHandOffTargets({
    this._cameraRoll = const PhotoManagerCameraRoll(),
    this._clipSharer = const SharePlusClipSharer(),
    this._album = const ProjectAlbum(),
    this._stitcher,
    this._videoSaver = const PhotoManagerVideoSaver(),
    this._videoSharer = const SharePlusVideoSharer(),
    this._tempRoot = getTemporaryDirectory,
    this._photoAccess = askForPhotoAccess,
  });

  final CameraRoll _cameraRoll;
  final ClipSharer _clipSharer;
  final ProjectAlbum _album;
  final VideoStitcher? _stitcher;
  final VideoSaver _videoSaver;
  final VideoSharer _videoSharer;
  final Future<Directory> Function() _tempRoot;
  final Future<bool> Function() _photoAccess;

  /// How much of Share video's bar getting the takes out of the camera roll
  /// fills. Joining them fills the rest.
  static const _downloading = 0.3;

  @override
  bool get canShareVideo => true;

  Future<void> _needPhotos() async {
    if (!await _photoAccess()) {
      throw const HandOffFailed("Shotlist can't see the camera roll");
    }
  }

  @override
  Future<HandOffResult> exportClips(
    List<HandOffClip> clips, {
    required String title,
    Rect? shareOrigin,
  }) async {
    await _needPhotos();
    final exporter = ExportClips(
      cameraRoll: _cameraRoll,
      sharer: _clipSharer,
      album: _album,
      tempRoot: _tempRoot,
    );
    try {
      final result = await exporter.run(title, clips, shareOrigin: shareOrigin);
      return result.sent
          ? const HandOffResult.sent()
          : const HandOffResult.dismissed();
    } on MissingClips catch (missing) {
      return HandOffResult.missing(missing.ids);
    } catch (error) {
      throw HandOffFailed('$error');
    }
  }

  @override
  Future<HandOffResult> shareVideo(
    List<HandOffClip> clips, {
    required String title,
    void Function(double progress)? onProgress,
    Rect? shareOrigin,
  }) async {
    await _needPhotos();
    final sharer = ShareVideo(
      cameraRoll: _cameraRoll,
      stitcher: _stitcher ?? _sharedStitcher,
      tempDir: _tempRoot,
      saver: _videoSaver,
      sharer: _videoSharer,
    );
    try {
      final result = await sharer.share(
        title,
        clips,
        shareOrigin: shareOrigin,
        onProgress: onProgress == null
            ? null
            : (stage, fraction) => onProgress(switch (stage) {
                ShareVideoStage.downloading => fraction * _downloading,
                ShareVideoStage.stitching =>
                  _downloading + fraction * (1 - _downloading),
                ShareVideoStage.saving || ShareVideoStage.sharing => 1,
              }),
      );
      return result.sent
          ? const HandOffResult.sent()
          : const HandOffResult.dismissed();
    } on MissingTake catch (missing) {
      return HandOffResult.missing([missing.id]);
    } catch (error) {
      throw HandOffFailed('$error');
    }
  }
}

/// One for the whole app, since it owns the channel's handler.
final _sharedStitcher = MethodChannelVideoStitcher();

/// Asks for the camera roll and says whether the app may read it. iOS
/// limited access counts, and the album step then skips itself.
Future<bool> askForPhotoAccess() async =>
    (await PhotoManager.requestPermissionExtend()).hasAccess;

/// Remembers what it was asked to do, standing in for the phone in tests.
class FakeHandOffTargets implements HandOffTargets {
  @override
  bool canShareVideo = true;

  /// Every Export clips, as its title and the clips in the order given.
  final exported = <({String title, List<HandOffClip> clips})>[];

  /// Every Share video, as its title and the clips in the order given.
  final videos = <({String title, List<HandOffClip> clips})>[];

  /// Ids the pretend camera roll has lost.
  final gone = <String>{};

  /// Set to make the next calls fail the way a refused permission does.
  HandOffFailed? failure;

  /// Set to have the creator close the share sheet without picking.
  bool dismiss = false;

  /// What the pretend joiner reports to `onProgress`, in order.
  List<double> progress = const [0.5, 1];

  /// Set to keep Share video joining, after its [progress] has been
  /// reported, until this completes.
  Completer<void>? joining;

  /// The share origin each call was given, in order.
  final origins = <Rect?>[];

  HandOffResult? _refusal(List<HandOffClip> clips) {
    if (failure case final failure?) throw failure;
    final missing = [
      for (final clip in clips)
        if (gone.contains(clip.id)) clip.id,
    ];
    return missing.isEmpty ? null : HandOffResult.missing(missing);
  }

  @override
  Future<HandOffResult> exportClips(
    List<HandOffClip> clips, {
    required String title,
    Rect? shareOrigin,
  }) async {
    origins.add(shareOrigin);
    if (_refusal(clips) case final refusal?) return refusal;
    if (dismiss) return const HandOffResult.dismissed();
    exported.add((title: title, clips: List.of(clips)));
    return const HandOffResult.sent();
  }

  @override
  Future<HandOffResult> shareVideo(
    List<HandOffClip> clips, {
    required String title,
    void Function(double progress)? onProgress,
    Rect? shareOrigin,
  }) async {
    if (!canShareVideo) throw const ShareVideoNotBuilt();
    origins.add(shareOrigin);
    if (_refusal(clips) case final refusal?) return refusal;
    for (final step in progress) {
      onProgress?.call(step);
    }
    await joining?.future;
    if (failure case final failure?) throw failure;
    if (dismiss) return const HandOffResult.dismissed();
    videos.add((title: title, clips: List.of(clips)));
    return const HandOffResult.sent();
  }
}
