import 'data/camera_roll.dart';
import 'data/hand_off_targets.dart';
import 'data/recent_videos.dart';
import 'data/reminders.dart';
import 'data/shot_camera.dart';
import 'data/speech.dart';
import 'data/take_thumbnails.dart';

/// Everything the app asks of the phone itself: camera, mic, camera roll
/// and sharing. Tests hand in fakes.
class Phone {
  const Phone({
    this.cameraRoll = const PhotoManagerCameraRoll(),
    this.recents = const PhotoManagerRecentVideos(),
    this.thumbnails = const PhotoManagerTakeThumbnails(),
    this.handOff = const PhoneHandOffTargets(),
    this.camera = _camera,
    this.speech = _speech,
    this.reminders = _reminders,
  });

  final CameraRoll cameraRoll;
  final RecentVideos recents;
  final TakeThumbnails thumbnails;
  final HandOffTargets handOff;

  /// A camera for one visit to a shot box.
  final ShotCamera Function() camera;

  /// A listener for one visit to the plan screen.
  final Speech Function() speech;

  /// The phone's notifications, made once per signed-in creator.
  final Reminders Function() reminders;

  static Reminders _reminders() => PhoneReminders();
  static ShotCamera _camera() => PluginShotCamera();
  static Speech _speech() => PhoneSpeech();
}
