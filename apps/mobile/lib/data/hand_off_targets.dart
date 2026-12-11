import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';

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
  if (words.length > 60) words = words.substring(0, 60).trim();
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
  /// Whether [shareVideo] can do its job here. False until the native
  /// joiner lands, and the screen says so instead of offering the button.
  bool get canShareVideo;

  /// Export clips: every clip as its own file, named [HandOffClip.name]
  /// plus the original's extension, sent through the share sheet together.
  Future<HandOffResult> exportClips(List<HandOffClip> clips);

  /// Share video: the clips joined into one 9:16 MP4 called [title], each
  /// cut to its [HandOffClip.length], saved to the camera roll and sent
  /// through the share sheet. [onProgress] hears how far the joining has
  /// got, from 0 to 1.
  ///
  /// Throws [ShareVideoNotBuilt] when [canShareVideo] is false.
  Future<HandOffResult> shareVideo(
    List<HandOffClip> clips, {
    required String title,
    void Function(double progress)? onProgress,
  });
}

/// The real thing: `photo_manager` to read the takes out of the camera
/// roll, `share_plus` for the share sheet.
///
/// None of this can be proven without a phone. See "To check on a real
/// phone" in ARCHITECTURE.md.
class PhoneHandOffTargets implements HandOffTargets {
  const PhoneHandOffTargets();

  /// Joining takes needs native code on each platform (the `VideoStitcher`
  /// in ARCHITECTURE.md), which isn't built. When it is, it plugs in here
  /// and in [shareVideo], and nothing in the screen has to change.
  @override
  bool get canShareVideo => false;

  /// Each take is copied out of the camera roll into a temporary folder
  /// under its numbered name, and the copies go to the share sheet together.
  /// The folder is emptied before each export and once the sheet closes.
  ///
  /// The copy keeps the original's extension (an iPhone's `.MOV` stays
  /// `.MOV`): the file isn't re-encoded, so calling it `.mp4` would be
  /// wrong.
  ///
  /// On iOS reading a take can mean downloading the original from iCloud,
  /// with no progress shown. The copies need as much free space as the
  /// takes themselves until the sheet closes.
  ///
  /// Unproven on a phone: which apps show up in the sheet for several
  /// videos, and whether each keeps the names.
  @override
  Future<HandOffResult> exportClips(List<HandOffClip> clips) async {
    Directory? folder;
    try {
      final assets = <AssetEntity>[];
      final missing = <String>[];
      for (final clip in clips) {
        final asset = await AssetEntity.fromId(clip.id);
        asset == null ? missing.add(clip.id) : assets.add(asset);
      }
      if (missing.isNotEmpty) return HandOffResult.missing(missing);

      folder = Directory(
        p.join((await getTemporaryDirectory()).path, 'export-clips'),
      );
      if (folder.existsSync()) await folder.delete(recursive: true);
      await folder.create(recursive: true);

      final files = <XFile>[];
      for (final (index, clip) in clips.indexed) {
        final original = await assets[index].originFile;
        if (original == null) return HandOffResult.missing([clip.id]);
        final name = '${clip.name}${p.extension(original.path)}';
        final copy = await original.copy(p.join(folder.path, name));
        files.add(XFile(copy.path, name: name));
      }
      final result = await SharePlus.instance.share(
        ShareParams(
          files: files,
          fileNameOverrides: [for (final file in files) file.name],
        ),
      );
      // "Unavailable" means the phone can't say what the creator did with
      // the sheet, which is counted as sent.
      return result.status == ShareResultStatus.dismissed
          ? const HandOffResult.dismissed()
          : const HandOffResult.sent();
    } catch (error) {
      throw HandOffFailed('$error');
    } finally {
      try {
        if (folder != null && folder.existsSync()) {
          await folder.delete(recursive: true);
        }
      } on FileSystemException {
        // The next export clears it.
      }
    }
  }

  @override
  Future<HandOffResult> shareVideo(
    List<HandOffClip> clips, {
    required String title,
    void Function(double progress)? onProgress,
  }) => throw const ShareVideoNotBuilt();
}

/// Remembers what it was asked to do, standing in for the phone in tests.
/// Unlike the phone, it can share a video.
class FakeHandOffTargets implements HandOffTargets {
  @override
  bool canShareVideo = true;

  /// Every Export clips, as the clips in the order given.
  final exported = <List<HandOffClip>>[];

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

  HandOffResult? _refusal(List<HandOffClip> clips) {
    if (failure case final failure?) throw failure;
    final missing = [
      for (final clip in clips)
        if (gone.contains(clip.id)) clip.id,
    ];
    return missing.isEmpty ? null : HandOffResult.missing(missing);
  }

  @override
  Future<HandOffResult> exportClips(List<HandOffClip> clips) async {
    if (_refusal(clips) case final refusal?) return refusal;
    if (dismiss) return const HandOffResult.dismissed();
    exported.add(List.of(clips));
    return const HandOffResult.sent();
  }

  @override
  Future<HandOffResult> shareVideo(
    List<HandOffClip> clips, {
    required String title,
    void Function(double progress)? onProgress,
  }) async {
    if (!canShareVideo) throw const ShareVideoNotBuilt();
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
