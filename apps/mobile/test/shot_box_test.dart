import 'dart:async';

import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/gallery_import.dart';
import 'package:day30/data/media_repository.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/data/recent_videos.dart';
import 'package:day30/data/shot_camera.dart';
import 'package:day30/shot_box.dart';
import 'package:day30/templates.dart';
import 'package:day30/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// A stop timer the test fires by hand.
class HandTimer implements Timer {
  HandTimer(this.after, this._stop);

  final Duration after;
  final void Function() _stop;
  bool cancelled = false;
  bool fired = false;

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    _stop();
  }

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled && !fired;

  @override
  int get tick => fired ? 1 : 0;
}

class TestGalleryImport implements GalleryImport {
  final targets = <Duration?>[];
  String? result;
  Exception? error;

  @override
  Future<String?> pick(Duration? target) async {
    targets.add(target);
    if (error case final error?) throw error;
    return result;
  }
}

void main() {
  final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
  final template = Template.fromJson(fakeFormatJson());
  late AppDatabase db;
  late ProjectsRepository projects;
  late FakeCameraRoll cameraRoll;
  late MediaRepository media;
  late FakeShotCamera camera;
  late FakeRecentVideos recents;
  late TestGalleryImport galleryImport;
  late List<HandTimer> timers;
  late List<Shot> shots;
  late int filled;

  setUp(() async {
    db = memoryDatabase();
    projects = ProjectsRepository(db, clock);
    cameraRoll = FakeCameraRoll();
    media = MediaRepository(db, cameraRoll, clock);
    camera = FakeShotCamera()..onSaved = (id) => cameraRoll.add(fakeVideo(id));
    recents = FakeRecentVideos();
    galleryImport = TestGalleryImport();
    timers = [];
    filled = 0;
    await addFormat(db);
    shots = await projects.shots(await projects.start(template));
  });

  tearDown(() => db.close());

  void addToRoll(String id, {Duration duration = const Duration(seconds: 4)}) {
    cameraRoll.add(fakeVideo(id));
    recents.videos.add(RecentVideo(id: id, duration: duration));
  }

  Future<void> showBox(WidgetTester tester, {int shot = 0}) async {
    // A phone, so anything that doesn't fit at 390 wide fails the test.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: ShotBoxScreen(
          shot: shots[shot],
          projects: projects,
          media: media,
          camera: camera,
          recents: recents,
          galleryImport: galleryImport,
          onFilled: () => filled++,
          createTimer: (after, stop) {
            final timer = HandTimer(after, stop);
            timers.add(timer);
            return timer;
          },
        ),
      ),
    );
    await tester.pump();
  }

  /// Lets the screen's database writes, which need real time, finish.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 50 && filled == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }

  testWidgets('focuses where tapped and locks and unlocks focus', (
    tester,
  ) async {
    camera.supported = (focus: true, zoom: null, exposure: null);
    await showBox(tester);
    const tap = Offset(125, 380);
    await tester.tapAt(tap);
    await tester.pump();

    expect(camera.focusPoint!.dx, closeTo(tap.dx / 390, 0.001));
    expect(camera.focusPoint!.dy, closeTo(tap.dy / 844, 0.001));
    expect(find.byKey(const Key('focus-point')), findsOneWidget);

    await tester.tap(find.byTooltip('Lock focus'));
    await tester.pump();
    expect(camera.focusLocked, isTrue);
    expect(find.byTooltip('Unlock focus'), findsOneWidget);

    await tester.tapAt(const Offset(240, 390));
    await tester.pump();
    expect(camera.focusPoint!.dx, closeTo(tap.dx / 390, 0.001));

    await tester.tap(find.byTooltip('Unlock focus'));
    await tester.pump();
    expect(camera.focusLocked, isFalse);
    expect(find.byKey(const Key('focus-point')), findsNothing);
  });

  testWidgets('uses lens ranges and shows the applied zoom and exposure', (
    tester,
  ) async {
    camera.supported = (
      focus: false,
      zoom: (min: 1.0, max: 3.0),
      exposure: (min: -2.0, max: 2.0),
    );
    await showBox(tester);

    final zoom = find.byKey(const Key('camera-zoom'));
    final exposure = find.byKey(const Key('camera-exposure'));
    expect(tester.widget<Slider>(zoom).min, 1);
    expect(tester.widget<Slider>(exposure).min, -2);
    expect(find.byKey(const Key('focus-lock')), findsNothing);

    await tester.tapAt(tester.getTopRight(zoom) + const Offset(-2, 24));
    await tester.tapAt(tester.getTopRight(exposure) + const Offset(-2, 24));
    await tester.pump();
    expect(camera.zoom, 3);
    expect(camera.exposure, 2);
    expect(find.text('Zoom 3.0×'), findsOneWidget);
    expect(find.text('Exposure +2.0 EV'), findsOneWidget);
  });

  testWidgets('a failed camera adjustment leaves recording available', (
    tester,
  ) async {
    camera.supported = (focus: true, zoom: null, exposure: null);
    camera.controlError = const ShotCameraException('Focus is unavailable');
    await showBox(tester);

    await tester.tapAt(const Offset(125, 380));
    await tester.pump();
    expect(find.text("Couldn't focus here."), findsOneWidget);
    expect(find.byKey(const Key('focus-point')), findsNothing);
    expect(find.byKey(const Key('camera-zoom')), findsNothing);
    expect(find.byKey(const Key('import-media')), findsOneWidget);

    await tester.tap(find.byKey(const Key('record-button')));
    await tester.pump();
    expect(camera.recording, isTrue);
  });

  testWidgets('shows the shot number, direction and duration', (tester) async {
    await showBox(tester, shot: 1);

    expect(find.text('Shot 2'), findsOneWidget);
    expect(find.text('Commute time-lapse'), findsOneWidget);
    expect(
      find.text('Prop the phone and let the journey rush past.'),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('shot-duration'))).data,
      contains('4 seconds'),
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('duration-pill')),
        matching: find.text('4s'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
    expect(find.byKey(const Key('record-button')), findsOneWidget);
    expect(camera.isOpen, isTrue);
  });

  testWidgets('the camera takes over the whole screen', (tester) async {
    final modes = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
          modes.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await showBox(tester);

    expect(find.byType(AppBar), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('camera-preview'))),
      const Rect.fromLTWH(0, 0, 390, 844),
    );
    expect(find.byKey(const Key('close-shot-box')), findsOneWidget);
    expect(modes, ['SystemUiMode.immersiveSticky']);

    await tester.pumpWidget(const SizedBox());

    expect(modes.last, 'SystemUiMode.edgeToEdge');
  });

  testWidgets('lays the camera roll out as a sideways strip', (tester) async {
    addToRoll('roll-1');
    addToRoll('roll-2', duration: const Duration(seconds: 75));
    await showBox(tester);

    final first = tester.getRect(find.byKey(const Key('recent-video-roll-1')));
    final second = tester.getRect(find.byKey(const Key('recent-video-roll-2')));
    final importTile = tester.getRect(find.byKey(const Key('import-media')));
    expect(first.width, 64);
    expect(first.width / first.height, closeTo(9 / 16, 0.001));
    expect(first.left, Brand.margin);
    expect(second.left - first.right, 8);
    expect(importTile.left - second.right, 8);
    expect(second.top, first.top);
    expect(find.text('0:04'), findsOneWidget);
    expect(find.text('1:15'), findsOneWidget);
    expect(
      first.top,
      greaterThan(tester.getRect(find.byKey(const Key('record-button'))).top),
    );
  });

  testWidgets('imports media as a take when the gallery is empty', (
    tester,
  ) async {
    cameraRoll.add(fakeVideo('imported'));
    galleryImport.result = 'imported';
    await showBox(tester);

    await tester.tap(find.byTooltip('Import a photo or video'));
    await settle(tester);

    expect(galleryImport.targets, [shots.first.targetDuration]);
    expect(filled, 1);
    final takes = await tester.runAsync(
      () => projects.chosenTakes(shots.first.projectId),
    );
    expect(takes?.single.asset.platformId, 'imported');
  });

  testWidgets('picker cancellation leaves the shot unchanged', (tester) async {
    await showBox(tester);

    await tester.tap(find.byTooltip('Import a photo or video'));
    await tester.pumpAndSettle();

    expect(galleryImport.targets, hasLength(1));
    expect(filled, 0);
    expect(find.byKey(const Key('shot-box-status')), findsNothing);
  });

  testWidgets('offers a retry when the import fails', (tester) async {
    galleryImport.error = const FormatException('bad file');
    await showBox(tester);

    final tile = find.byTooltip('Import a photo or video');
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't import that file"), findsOneWidget);
    expect(filled, 0);

    galleryImport.error = null;
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(galleryImport.targets, hasLength(2));
    expect(find.textContaining("Couldn't import that file"), findsNothing);
  });

  testWidgets('tapping a camera roll video fills the box', (tester) async {
    addToRoll('roll-1');
    addToRoll('roll-2');
    await showBox(tester, shot: 1);

    await tester.tap(find.byKey(const Key('recent-video-roll-2')));
    await settle(tester);

    expect(filled, 1);
    final takes = (await tester.runAsync(() => projects.takes(shots[1].id)))!;
    expect(takes, hasLength(1));
    expect(takes.single.chosen, isTrue);
    final asset = (await tester.runAsync(
      () => media.asset(takes.single.assetId),
    ))!;
    expect(asset.platformId, 'roll-2');
    final shot = (await tester.runAsync(
      () => projects.shots(shots[1].projectId),
    ))![1];
    expect(shot.status, ShotStatus.filmed);
    expect(camera.starts, 0);
  });

  testWidgets('filming a take saves it and fills the box', (tester) async {
    await showBox(tester);

    await tester.tap(find.byKey(const Key('record-button')));
    await tester.pump();
    expect(camera.recording, isTrue);
    expect(find.text('Filming, stops at 3s'), findsOneWidget);
    expect(filled, 0);

    await tester.tap(find.byKey(const Key('record-button')));
    await settle(tester);

    expect(camera.recording, isFalse);
    expect(timers.single.cancelled, isTrue);
    expect(cameraRoll.videos.keys, ['fake-take-1']);
    expect(filled, 1);
    final takes = (await tester.runAsync(() => projects.takes(shots[0].id)))!;
    final asset = (await tester.runAsync(
      () => media.asset(takes.single.assetId),
    ))!;
    expect(asset.platformId, 'fake-take-1');
  });

  testWidgets('filming stops by itself at the target duration', (tester) async {
    await showBox(tester);

    await tester.tap(find.byKey(const Key('record-button')));
    await tester.pump();
    expect(timers.single.after, const Duration(seconds: 3));
    expect(camera.recording, isTrue);

    timers.single.fire();
    await settle(tester);

    expect(camera.recording, isFalse);
    expect(camera.stops, 1);
    expect(filled, 1);
    final takes = (await tester.runAsync(() => projects.takes(shots[0].id)))!;
    expect(takes, hasLength(1));
  });

  testWidgets('the default timer stops filming too', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: ShotBoxScreen(
          shot: shots[0],
          projects: projects,
          media: media,
          camera: camera,
          recents: recents,
          onFilled: () => filled++,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('record-button')));
    await tester.pump(const Duration(milliseconds: 2900));
    expect(camera.recording, isTrue);
    await tester.pump(const Duration(milliseconds: 200));
    await settle(tester);

    expect(camera.recording, isFalse);
    expect(filled, 1);
  });

  testWidgets('says so when the camera roll is off limits, and tries again', (
    tester,
  ) async {
    recents.denied = true;
    addToRoll('roll-1');
    await showBox(tester);

    expect(find.byKey(const Key('camera-roll-denied')), findsOneWidget);
    expect(find.textContaining("can't see your camera roll"), findsOneWidget);
    expect(find.byKey(const Key('recent-video-roll-1')), findsNothing);
    expect(find.byTooltip('Import a photo or video'), findsOneWidget);
    expect(find.byKey(const Key('record-button')), findsOneWidget);

    await tester.tap(find.text('Open settings'));
    expect(recents.settingsOpened, 1);

    recents.denied = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(recents.requests, 2);
    expect(find.byKey(const Key('camera-roll-denied')), findsNothing);
    expect(find.byKey(const Key('recent-video-roll-1')), findsOneWidget);
  });

  testWidgets('says so when the camera is off limits, and tries again', (
    tester,
  ) async {
    camera.openError = const ShotCameraException('no', denied: true);
    addToRoll('roll-1');
    await showBox(tester);

    expect(find.byKey(const Key('camera-denied')), findsOneWidget);
    expect(find.byKey(const Key('record-button')), findsNothing);
    expect(find.byKey(const Key('recent-video-roll-1')), findsOneWidget);

    camera.openError = null;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('camera-denied')), findsNothing);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
  });

  testWidgets("a clip the camera roll can't find doesn't fill the box", (
    tester,
  ) async {
    recents.videos.add(
      const RecentVideo(id: 'gone', duration: Duration(seconds: 2)),
    );
    await showBox(tester);

    await tester.tap(find.byKey(const Key('recent-video-gone')));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }

    expect(filled, 0);
    expect(find.textContaining("couldn't find that clip"), findsOneWidget);
  });

  testWidgets('flips between the back and front camera', (tester) async {
    await showBox(tester);

    await tester.tap(find.byKey(const Key('flip-camera')));
    await tester.pump();
    await tester.pump();

    expect(camera.flips, 1);
    expect(camera.isOpen, isTrue);
    expect(find.byKey(const Key('fake-camera-preview-front')), findsOneWidget);
  });

  testWidgets("doesn't flip mid take", (tester) async {
    await showBox(tester);

    await tester.tap(find.byKey(const Key('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('flip-camera')));
    await tester.pump();

    expect(camera.recording, isTrue);
    expect(camera.flips, 0);
  });

  testWidgets('a phone with one camera has no flip button', (tester) async {
    camera.canFlip = false;
    await showBox(tester);

    expect(find.byKey(const Key('record-button')), findsOneWidget);
    expect(find.byKey(const Key('flip-camera')), findsNothing);
  });

  testWidgets("a permission prompt doesn't open the camera twice", (
    tester,
  ) async {
    camera.openGate = Completer();
    await showBox(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    camera.openGate!.complete();
    await tester.pump();
    await tester.pump();

    expect(camera.opens, 1);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
  });

  testWidgets('the camera closed while opening opens again on return', (
    tester,
  ) async {
    camera.openGate = Completer();
    await showBox(tester);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    camera.openGate!.complete();
    await tester.pump();
    await tester.pump();

    expect(camera.opens, 2);
    expect(camera.isOpen, isTrue);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
  });

  testWidgets('turns the camera off when the screen closes', (tester) async {
    await showBox(tester);
    expect(camera.isOpen, isTrue);

    await tester.pumpWidget(const SizedBox());

    expect(camera.isOpen, isFalse);
  });
}
