import 'dart:io';

import 'package:camera/camera.dart';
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

/// The phone's camera, filming vertical 9:16 video into the camera roll. It
/// knows nothing about shots or screens, so any screen can hold one: call
/// [open], show [preview], then [start] and [stop], and [close] when done.
abstract interface class ShotCamera {
  /// Whether [open] has finished and the camera hasn't been closed since.
  bool get isOpen;

  /// Turns the camera on, asking for the camera and microphone if needed.
  /// Throws [ShotCameraException] when it can't. Safe to call when open.
  Future<void> open();

  /// The live picture. It fills whatever box it's given, cropping rather
  /// than stretching, so put it in a 9:16 box to see the whole frame.
  /// Only build it while [isOpen].
  Widget preview();

  /// Switches between the back and the front camera. Not while filming.
  /// Throws [ShotCameraException] when the other camera can't be opened.
  Future<void> flip();

  /// Starts filming a take.
  Future<void> start();

  /// Stops filming, saves the take to the camera roll and returns its
  /// camera roll id, the one `MediaRepository.record` takes.
  Future<String> stop();

  /// Turns the camera off, throwing away a take that's still being filmed.
  /// Safe to call when closed.
  Future<void> close();
}

/// The real camera: the `camera` plugin films to a temporary file, and
/// `photo_manager` moves it into the camera roll.
class PluginShotCamera implements ShotCamera {
  PluginShotCamera({this.lens = CameraLensDirection.back});

  /// Which way the camera faces. The back camera to begin with.
  CameraLensDirection lens;

  CameraController? _controller;

  @override
  bool get isOpen => _controller?.value.isInitialized ?? false;

  @override
  Future<void> open() async {
    if (isOpen) return;
    CameraController? controller;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw const ShotCameraException('This phone has no camera');
      }
      final camera = cameras.firstWhere(
        (camera) => camera.lensDirection == lens,
        orElse: () => cameras.first,
      );
      // 1080p from a 16:9 sensor, which held upright is 9:16.
      controller = CameraController(camera, ResolutionPreset.veryHigh);
      await controller.initialize();
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      await controller.prepareForVideoRecording();
      _controller = controller;
    } on CameraException catch (error) {
      await controller?.dispose();
      throw ShotCameraException(
        error.description ?? error.code,
        denied:
            error.code.startsWith('CameraAccess') ||
            error.code.startsWith('AudioAccess'),
      );
    }
  }

  @override
  Future<void> flip() async {
    await close();
    lens = lens == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    await open();
  }

  @override
  Widget preview() {
    final controller = _controller;
    final size = controller?.value.previewSize;
    if (controller == null || size == null) return const SizedBox.expand();
    // previewSize is the sensor's, on its side: swap it for an upright phone.
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: size.height,
          height: size.width,
          child: CameraPreview(controller),
        ),
      ),
    );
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
  Future<void> close() async {
    final controller = _controller;
    _controller = null;
    await controller?.dispose();
  }

  /// The camera roll needs a file name it recognises as a video.
  static String _title(String path) {
    final name = p.basename(path);
    final extension = p.extension(name).toLowerCase();
    final video = extension == '.mp4' || extension == '.mov';
    return 'shotlist_${video ? name : '${p.basenameWithoutExtension(name)}.mp4'}';
  }
}

/// A camera that films nothing, for tests. Each take it "saves" gets the
/// next id from [takeIds], or `fake-take-N` once they run out.
class FakeShotCamera implements ShotCamera {
  FakeShotCamera({List<String>? takeIds}) : takeIds = takeIds ?? [];

  final List<String> takeIds;

  /// Set to make [open] throw, as if the camera couldn't be used.
  ShotCameraException? openError;

  /// Called with each id just before [stop] returns it, so a test can put
  /// the video in its fake camera roll the way saving would.
  void Function(String id)? onSaved;

  bool recording = false;
  int opens = 0;
  int starts = 0;
  int stops = 0;
  int flips = 0;
  bool _open = false;

  @override
  bool get isOpen => _open;

  @override
  Future<void> open() async {
    opens++;
    final error = openError;
    if (error != null) throw error;
    _open = true;
  }

  @override
  Future<void> flip() async {
    flips++;
    final error = openError;
    if (error != null) {
      _open = false;
      throw error;
    }
  }

  @override
  Widget preview() => const SizedBox.expand(key: Key('fake-camera-preview'));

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
    _open = false;
    recording = false;
  }
}
