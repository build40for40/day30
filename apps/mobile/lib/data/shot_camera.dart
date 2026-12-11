import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';

/// Thrown when the camera can't be used. [denied] means the creator hasn't
/// allowed the camera or the microphone, which they can fix in Settings.
class ShotCameraException implements Exception {
  const ShotCameraException(this.message, {this.denied = false});

  final String message;
  final bool denied;

  @override
  String toString() => 'ShotCameraException: $message';
}

typedef CameraRange = ({double min, double max});
typedef CameraControls = ({
  bool focus,
  CameraRange? zoom,
  CameraRange? exposure,
});

/// The phone's camera, filming vertical 9:16 video into the camera roll. It
/// knows nothing about shots or screens, so any screen can hold one: call
/// [open], show [preview], then [start] and [stop], and [close] when done.
abstract interface class ShotCamera {
  /// Whether [open] has finished and the camera hasn't been closed since.
  bool get isOpen;

  /// Turns the camera on, asking for the camera and microphone if needed.
  /// Throws [ShotCameraException] when it can't. Safe to call when open,
  /// and while opening, when it waits for that open instead of starting
  /// another. If [close] comes first, it returns with the camera closed.
  Future<void> open();

  /// The live picture. It fills whatever box it's given, cropping rather
  /// than stretching: the file is always 9:16, so a taller box shows less
  /// at the sides than gets filmed. Only build it while [isOpen].
  Widget preview({ValueChanged<Offset>? onFocus, Offset? focusPoint});

  /// Controls for the currently open lens. A missing range can't be adjusted.
  Future<CameraControls> controls();

  /// Focus coordinates in the actual preview, from zero to one on each axis.
  Future<void> focusAt(Offset point);
  Future<void> setFocusLocked(bool locked);
  Future<void> setZoom(double zoom);
  Future<double> setExposure(double offset);

  /// Whether the phone has a camera on each side, known once it's open.
  bool get canFlip;

  /// Swaps between the front and back camera, closing and reopening it.
  /// Throws [ShotCameraException] while filming.
  Future<void> flip();

  /// Starts filming a take.
  Future<void> start();

  /// Stops filming, saves the take to the camera roll and returns its
  /// camera roll id, the one `MediaRepository.record` takes.
  Future<String> stop();

  /// Turns the camera off, throwing away a take that's still being filmed.
  /// Safe to call when closed, and while opening.
  Future<void> close();
}

typedef CameraFactory = CameraController Function(CameraDescription camera);

/// The real camera: the `camera` plugin films to a temporary file, and
/// `photo_manager` moves it into the camera roll.
class PluginShotCamera implements ShotCamera {
  PluginShotCamera({
    this._lens = CameraLensDirection.back,
    this._cameras = availableCameras,
    this._newController = _controller1080p,
  });

  final Future<List<CameraDescription>> Function() _cameras;
  final CameraFactory _newController;

  CameraLensDirection _lens;

  /// Which way the camera faces, or will once it opens.
  CameraLensDirection get lens => _lens;

  List<CameraDescription> _found = const [];
  CameraController? _controller;

  /// Bumped by [close], so an open still in flight knows to let go.
  int _generation = 0;

  /// Every open and close runs here one after another. The plugin keeps a
  /// single camera session, so a second controller made while the first is
  /// still opening steals its preview and leaves a blank box.
  Future<void> _queue = Future.value();
  ({int generation, Future<void> done})? _opening;

  // 1080p from a 16:9 sensor, which held upright is 9:16.
  static CameraController _controller1080p(CameraDescription camera) =>
      CameraController(camera, ResolutionPreset.veryHigh);

  @override
  bool get isOpen => _controller?.value.isInitialized ?? false;

  @override
  bool get canFlip =>
      _found.any((c) => c.lensDirection == CameraLensDirection.front) &&
      _found.any((c) => c.lensDirection == CameraLensDirection.back);

  Future<void> _serially(Future<void> Function() task) {
    final done = _queue.then((_) => task());
    _queue = done.catchError((Object _) {});
    return done;
  }

  @override
  Future<void> open() {
    if (isOpen) return Future.value();
    final opening = _opening;
    if (opening != null && opening.generation == _generation) {
      return opening.done;
    }
    final generation = _generation;
    final done = _serially(() => _open(generation));
    final mine = (generation: generation, done: done);
    _opening = mine;
    done.catchError((Object _) {}).whenComplete(() {
      if (identical(_opening, mine)) _opening = null;
    });
    return done;
  }

  Future<void> _open(int generation) async {
    bool stale() => generation != _generation;
    if (stale() || isOpen) return;
    CameraController? controller;
    try {
      _found = await _cameras();
      if (_found.isEmpty) {
        throw const ShotCameraException('This phone has no camera');
      }
      if (stale()) return;
      final camera = _found.firstWhere(
        (camera) => camera.lensDirection == _lens,
        orElse: () => _found.first,
      );
      controller = _newController(camera);
      await controller.initialize();
      if (!stale()) {
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      }
      if (!stale()) await controller.prepareForVideoRecording();
      if (stale()) {
        await controller.dispose();
        return;
      }
      _controller = controller;
    } on CameraException catch (error) {
      await controller?.dispose();
      if (stale()) return;
      throw ShotCameraException(
        error.description ?? error.code,
        denied:
            error.code.startsWith('CameraAccess') ||
            error.code.startsWith('AudioAccess'),
      );
    }
  }

  @override
  Widget preview({ValueChanged<Offset>? onFocus, Offset? focusPoint}) {
    final controller = _controller;
    if (controller == null) return const SizedBox.expand();
    return ValueListenableBuilder<CameraValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final size = value.previewSize;
        if (!value.isInitialized || size == null) {
          return const SizedBox.expand();
        }
        // previewSize is the sensor's, on its side: swap it for an upright
        // phone.
        return ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: size.height,
              height: size.width,
              child: _FocusPreview(
                onFocus: onFocus,
                point: focusPoint,
                child: CameraPreview(controller),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Future<CameraControls> controls() async {
    final controller = _controller;
    if (controller == null) return (focus: false, zoom: null, exposure: null);
    final ranges = await Future.wait([
      _range(controller.getMinZoomLevel, controller.getMaxZoomLevel),
      _range(controller.getMinExposureOffset, controller.getMaxExposureOffset),
    ]);
    return (
      focus: controller.value.focusPointSupported,
      zoom: ranges[0],
      exposure: ranges[1],
    );
  }

  Future<CameraRange?> _range(
    Future<double> Function() minimum,
    Future<double> Function() maximum,
  ) async {
    try {
      final min = await minimum();
      final max = await maximum();
      return min.isFinite && max.isFinite && min < max
          ? (min: min, max: max)
          : null;
    } on Exception {
      return null;
    }
  }

  CameraController get _active =>
      _controller ?? (throw const ShotCameraException("The camera isn't open"));

  @override
  Future<void> focusAt(Offset point) => _active.setFocusPoint(point);

  @override
  Future<void> setFocusLocked(bool locked) =>
      _active.setFocusMode(locked ? FocusMode.locked : FocusMode.auto);

  @override
  Future<void> setZoom(double zoom) => _active.setZoomLevel(zoom);

  @override
  Future<double> setExposure(double offset) =>
      _active.setExposureOffset(offset);

  @override
  Future<void> flip() async {
    if (_controller?.value.isRecordingVideo ?? false) {
      throw const ShotCameraException("Can't flip mid take");
    }
    if (!canFlip) return;
    _lens = _lens == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    await close();
    await open();
  }

  @override
  Future<void> start() async {
    final controller = _controller;
    if (controller == null) {
      throw const ShotCameraException("The camera isn't open");
    }
    try {
      await controller.startVideoRecording();
    } on CameraException catch (error) {
      throw ShotCameraException(error.description ?? error.code);
    }
  }

  @override
  Future<String> stop() async {
    final controller = _controller;
    if (controller == null) {
      throw const ShotCameraException("The camera isn't open");
    }
    final File file;
    try {
      file = File((await controller.stopVideoRecording()).path);
    } on CameraException catch (error) {
      throw ShotCameraException(error.description ?? error.code);
    }
    try {
      final saved = await PhotoManager.editor.saveVideo(
        file,
        title: _title(file.path),
      );
      return saved.id;
    } on Exception catch (error) {
      throw ShotCameraException("Couldn't save to the camera roll: $error");
    } finally {
      // The camera roll has its own copy now.
      try {
        await file.delete();
      } on FileSystemException {
        // The temporary folder is cleared by the system anyway.
      }
    }
  }

  @override
  Future<void> close() {
    _generation++;
    final controller = _controller;
    _controller = null;
    return _serially(() async => controller?.dispose());
  }

  /// The camera roll needs a file name it recognises as a video.
  static String _title(String path) {
    final name = p.basename(path);
    final extension = p.extension(name).toLowerCase();
    final video = extension == '.mp4' || extension == '.mov';
    return 'shotlist_${video ? name : '${p.basenameWithoutExtension(name)}.mp4'}';
  }
}

/// This lives inside the fitted sensor rectangle so taps and indicators follow
/// the preview transform, including the portion cropped off the screen.
class _FocusPreview extends StatelessWidget {
  const _FocusPreview({required this.child, this.onFocus, this.point});

  final Widget child;
  final ValueChanged<Offset>? onFocus;
  final Offset? point;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: onFocus == null
          ? null
          : (tap) => onFocus!(
              Offset(
                (tap.localPosition.dx / bounds.maxWidth).clamp(0.0, 1.0),
                (tap.localPosition.dy / bounds.maxHeight).clamp(0.0, 1.0),
              ),
            ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (point case final point?)
            Positioned(
              left: point.dx * bounds.maxWidth,
              top: point.dy * bounds.maxHeight,
              child: const FractionalTranslation(
                translation: Offset(-0.5, -0.5),
                child: IgnorePointer(
                  child: Icon(
                    Icons.center_focus_strong,
                    key: Key('focus-point'),
                    color: Color(0xffffffff),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// A camera that films nothing, for tests. Each take it "saves" gets the
/// next id from [takeIds], or `fake-take-N` once they run out.
class FakeShotCamera implements ShotCamera {
  FakeShotCamera({List<String>? takeIds}) : takeIds = takeIds ?? [];

  final List<String> takeIds;

  /// Set to make [open] throw, as if the camera couldn't be used.
  ShotCameraException? openError;

  /// Set to hold [open] until it completes, like a permission prompt does.
  Completer<void>? openGate;

  /// Set to false for a phone with one camera.
  @override
  bool canFlip = true;

  /// Called with each id just before [stop] returns it, so a test can put
  /// the video in its fake camera roll the way saving would.
  void Function(String id)? onSaved;

  bool recording = false;
  bool front = false;
  int opens = 0;
  int starts = 0;
  int stops = 0;
  int flips = 0;
  bool _open = false;
  int _generation = 0;

  @override
  bool get isOpen => _open;

  @override
  Future<void> open() async {
    opens++;
    final generation = _generation;
    await openGate?.future;
    if (generation != _generation) return;
    final error = openError;
    if (error != null) throw error;
    _open = true;
  }

  @override
  Widget preview({ValueChanged<Offset>? onFocus, Offset? focusPoint}) =>
      KeyedSubtree(
        key: Key(front ? 'fake-camera-preview-front' : 'fake-camera-preview'),
        child: _FocusPreview(
          onFocus: onFocus,
          point: focusPoint,
          child: const SizedBox.expand(),
        ),
      );

  CameraControls supported = (focus: false, zoom: null, exposure: null);
  ShotCameraException? controlError;
  Offset? focusPoint;
  bool focusLocked = false;
  double zoom = 1;
  double exposure = 0;

  @override
  Future<CameraControls> controls() async => supported;

  @override
  Future<void> focusAt(Offset point) async {
    if (controlError case final error?) throw error;
    focusPoint = point;
  }

  @override
  Future<void> setFocusLocked(bool locked) async {
    if (controlError case final error?) throw error;
    focusLocked = locked;
  }

  @override
  Future<void> setZoom(double value) async {
    if (controlError case final error?) throw error;
    zoom = value;
  }

  @override
  Future<double> setExposure(double value) async {
    if (controlError case final error?) throw error;
    return exposure = value;
  }

  @override
  Future<void> flip() async {
    if (recording) throw const ShotCameraException("Can't flip mid take");
    if (!canFlip) return;
    flips++;
    front = !front;
    await close();
    await open();
  }

  @override
  Future<void> start() async {
    if (!_open) throw const ShotCameraException("The camera isn't open");
    starts++;
    recording = true;
  }

  @override
  Future<String> stop() async {
    if (!recording) throw const ShotCameraException('Nothing is being filmed');
    recording = false;
    final id = stops < takeIds.length
        ? takeIds[stops]
        : 'fake-take-${stops + 1}';
    stops++;
    onSaved?.call(id);
    return id;
  }

  @override
  Future<void> close() async {
    _generation++;
    _open = false;
    recording = false;
  }
}
