import 'data/camera_roll.dart';
import 'data/gallery_import.dart';
import 'data/hand_off_targets.dart';
import 'data/recent_videos.dart';
import 'data/shot_camera.dart';
import 'data/speech.dart';
import 'data/take_thumbnails.dart';

/// Everything the app asks of the phone itself: camera, mic, camera roll
/// and sharing. Tests hand in fakes.
class Phone {
  const Phone({
    this.cameraRoll = const PhotoManagerCameraRoll(),
    this.recents = const PhotoManagerRecentVideos(),
    this.galleryImport = const PhoneGalleryImport(),
    this.thumbnails = const PhotoManagerTakeThumbnails(),
    this.handOff = const PhoneHandOffTargets(),
    this.camera = _camera,
    this.speech = _speech,
  });

  final CameraRoll cameraRoll;
  final RecentVideos recents;
  final GalleryImport galleryImport;
  final TakeThumbnails thumbnails;
  final HandOffTargets handOff;

  /// A camera for one visit to a shot box.
  final ShotCamera Function() camera;

  /// The listener the plan screen uses.
  final Speech Function() speech;

  static ShotCamera _camera() => PluginShotCamera();
  // speech_to_text is one plugin per app that keeps the status and error
  // listeners of whichever PhoneSpeech initialised it first, so a second
  // PhoneSpeech never hears its sessions end and never restarts them.
  static final _phoneSpeech = PhoneSpeech();
  static Speech _speech() => _phoneSpeech;
}
