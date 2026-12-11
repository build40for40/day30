import 'dart:async';

import 'package:camera/camera.dart';
import 'package:day30/data/shot_camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A controller that never reaches the plugin. [initialize] waits for
/// [gate], the way it waits on a permission prompt.
class FakeController extends CameraController {
  FakeController(CameraDescription description, {this.gate})
    : super(description, ResolutionPreset.veryHigh);

  final Future<void>? gate;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    await gate;
    value = value.copyWith(
      isInitialized: true,
      previewSize: const Size(1920, 1080),
    );
  }

  @override
  Future<void> lockCaptureOrientation([DeviceOrientation? orientation]) async {}

  @override
  Future<void> prepareForVideoRecording() async {}

  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }
}

const back = CameraDescription(
  name: '0',
  lensDirection: CameraLensDirection.back,
  sensorOrientation: 90,
);
const front = CameraDescription(
  name: '1',
  lensDirection: CameraLensDirection.front,
  sensorOrientation: 270,
);

void main() {
  late List<FakeController> made;
  late Completer<void> gate;

  setUp(() {
    made = [];
    gate = Completer();
  });

  PluginShotCamera camera({List<CameraDescription> lenses = const [back]}) =>
      PluginShotCamera(
        cameras: () async => lenses,
        newController: (description) {
          final controller = FakeController(
            description,
            gate: made.isEmpty ? gate.future : null,
          );
          made.add(controller);
          return controller;
        },
      );

  test('opening again while opening waits for the same camera', () async {
    final shot = camera();

    final first = shot.open();
    final second = shot.open();
    gate.complete();
    await Future.wait([first, second]);

    expect(made, hasLength(1));
    expect(shot.isOpen, isTrue);
  });

  test('closing while opening lets go of the late camera first', () async {
    final shot = camera();

    final stale = shot.open();
    await pumpEventQueue();
    expect(made, hasLength(1));

    final closed = shot.close();
    final reopened = shot.open();
    await pumpEventQueue();
    expect(made, hasLength(1));

    gate.complete();
    await Future.wait([stale, closed, reopened]);

    expect(made, hasLength(2));
    expect(made.first.disposed, isTrue);
    expect(made.last.disposed, isFalse);
    expect(shot.isOpen, isTrue);
  });

  test('flips to the other side, and only with a camera there', () async {
    gate.complete();
    final shot = camera(lenses: [back, front]);
    await shot.open();
    expect(shot.canFlip, isTrue);

    await shot.flip();

    expect(made.last.description, front);
    expect(made.first.disposed, isTrue);
    expect(shot.isOpen, isTrue);

    final single = camera();
    await single.open();
    expect(single.canFlip, isFalse);
  });
}
