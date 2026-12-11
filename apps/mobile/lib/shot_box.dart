import 'dart:async';

import 'package:flutter/material.dart';

import 'data/database.dart';
import 'data/media_repository.dart';
import 'data/projects_repository.dart';
import 'data/recent_videos.dart';
import 'data/shot_camera.dart';
import 'theme.dart';

/// Makes the timer that stops a take at the shot's length. Tests pass their
/// own to fire it by hand.
typedef StopTimer = Timer Function(Duration after, void Function() stop);

/// One shot, opened from its box in the grid: what to film and for how long,
/// the camera to film it with, and recent camera roll videos to pick from
/// instead. Either way the clip becomes a take of the shot and [onFilled] is
/// called, so the caller can go back to the grid.
class ShotBoxScreen extends StatefulWidget {
  const ShotBoxScreen({
    super.key,
    required this.shot,
    required this.projects,
    required this.media,
    required this.camera,
    required this.recents,
    required this.onFilled,
    this.recentCount = 30,
    this.createTimer = Timer.new,
  });

  final Shot shot;
  final ProjectsRepository projects;
  final MediaRepository media;

  /// Opened when the screen appears and closed when it goes.
  final ShotCamera camera;
  final RecentVideos recents;

  /// Called once a clip has landed in the box as a take.
  final VoidCallback onFilled;

  /// How many camera roll videos the strip offers.
  final int recentCount;
  final StopTimer createTimer;

  @override
  State<ShotBoxScreen> createState() => _ShotBoxScreenState();
}

enum _Camera { opening, ready, denied, broken }

enum _Roll { loading, ready, denied, broken }

class _ShotBoxScreenState extends State<ShotBoxScreen> {
  late final AppLifecycleListener _lifecycle;

  _Camera _camera = _Camera.opening;
  _Roll _roll = _Roll.loading;
  List<RecentVideo> _videos = const [];

  bool _filming = false;

  /// Starting or saving a take, or putting a clip in the box.
  bool _busy = false;
  String? _status;
  String? _problem;
  Timer? _stopTimer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: _pause, onResume: _resume);
    _openCamera();
    _loadRoll();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _stopTimer?.cancel();
    widget.camera.close();
    super.dispose();
  }

  Future<void> _flip() async {
    if (_busy || _filming || _camera != _Camera.ready) return;
    setState(() => _camera = _Camera.opening);
    _Camera result;
    try {
      await widget.camera.flip();
      result = _Camera.ready;
    } on ShotCameraException catch (error) {
      result = error.denied ? _Camera.denied : _Camera.broken;
    }
    if (!mounted) {
      await widget.camera.close();
      return;
    }
    setState(() => _camera = result);
  }

  Future<void> _openCamera() async {
    setState(() => _camera = _Camera.opening);
    _Camera result;
    try {
      await widget.camera.open();
      result = _Camera.ready;
    } on ShotCameraException catch (error) {
      result = error.denied ? _Camera.denied : _Camera.broken;
    }
    if (!mounted) {
      // The screen closed while the camera was still opening.
      await widget.camera.close();
      return;
    }
    setState(() => _camera = result);
  }

  Future<void> _loadRoll() async {
    setState(() => _roll = _Roll.loading);
    var videos = const <RecentVideo>[];
    _Roll result;
    try {
      videos = await widget.recents.latest(widget.recentCount);
      result = _Roll.ready;
    } on CameraRollDenied {
      result = _Roll.denied;
    } on Exception {
      result = _Roll.broken;
    }
    if (!mounted) return;
    setState(() {
      _videos = videos;
      _roll = result;
    });
  }

  /// The camera can't stay on behind another app, so a take in progress is
  /// dropped.
  void _pause() {
    _stopTimer?.cancel();
    _stopTimer = null;
    widget.camera.close();
    setState(() {
      _filming = false;
      _busy = false;
      _status = null;
      _camera = _Camera.opening;
    });
  }

  /// Back from another app, maybe from Settings with access switched on.
  void _resume() {
    if (_camera != _Camera.ready) _openCamera();
    if (_roll == _Roll.denied || _roll == _Roll.broken) _loadRoll();
  }

  Future<void> _startFilming() async {
    if (_busy || _filming || _camera != _Camera.ready) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await widget.camera.start();
    } on ShotCameraException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = "The camera wouldn't start. Have another go.";
      });
      return;
    }
    if (!mounted) return;
    final target = widget.shot.targetDuration;
    if (target != null && target > Duration.zero) {
      _stopTimer = widget.createTimer(target, _stopFilming);
    }
    setState(() {
      _busy = false;
      _filming = true;
    });
  }

  Future<void> _stopFilming() async {
    if (!_filming || _busy) return;
    _stopTimer?.cancel();
    _stopTimer = null;
    setState(() {
      _filming = false;
      _busy = true;
      _status = 'Saving your take';
    });
    final String id;
    try {
      id = await widget.camera.stop();
    } on ShotCameraException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = null;
        _problem = "That take didn't save. Have another go.";
      });
      return;
    }
    if (!mounted) return;
    await _fill(id);
  }

  Future<void> _pick(RecentVideo video) async {
    if (_busy || _filming) return;
    setState(() {
      _busy = true;
      _problem = null;
      _status = 'Adding your clip';
    });
    await _fill(video.id);
  }

  /// Remembers the camera roll video and adds it to the shot as a take.
  Future<void> _fill(String platformId) async {
    var filled = false;
    try {
      final asset = await widget.media.record(platformId);
      if (asset != null) {
        await widget.projects.addTake(widget.shot.id, asset.id);
        filled = true;
      }
    } on Exception {
      filled = false;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = null;
      _problem = filled ? null : "We couldn't find that clip. Try another.";
    });
    if (filled) widget.onFilled();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shot = widget.shot;
    final seconds = shot.targetDuration?.inSeconds;
    final description = shot.description;
    return Scaffold(
      appBar: AppBar(
        title: Text('Shot ${shot.position + 1}', style: text.titleMedium),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Brand.margin,
                0,
                Brand.margin,
                12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    shot.title,
                    key: const Key('shot-direction'),
                    style: text.headlineMedium,
                  ),
                  if (description != null && description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(description, style: text.bodyMedium),
                  ],
                  if (seconds != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Aim for ${_secondsLabel(seconds)}. '
                      "We'll stop filming for you.",
                      key: const Key('shot-duration'),
                      style: text.labelMedium,
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(child: _preview(context, seconds)),
                    if (_camera == _Camera.opening || _camera == _Camera.ready)
                      Positioned(
                        bottom: 12,
                        child: RecordButton(
                          filming: _filming,
                          onPressed: _camera != _Camera.ready || _busy
                              ? null
                              : _filming
                              ? _stopFilming
                              : _startFilming,
                        ),
                      ),
                    if (_camera == _Camera.ready && !_filming)
                      Positioned(
                        right: 12,
                        bottom: 20,
                        child: SwitchCameraButton(
                          onPressed: _busy ? null : _flip,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: 32,
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _problem ?? _status ?? '',
                    key: const Key('shot-box-status'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelMedium?.copyWith(
                      color: _problem != null
                          ? Flavour.strawberry.ink
                          : Brand.graphite,
                    ),
                  ),
                ),
              ),
            ),
            _strip(context),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _preview(BuildContext context, int? seconds) {
    switch (_camera) {
      case _Camera.denied:
        return _Explain(
          key: const Key('camera-denied'),
          message:
              "Shotlist can't use your camera yet. Allow the camera and "
              'microphone and you can film this shot here.',
          onRetry: _openCamera,
          onSettings: widget.recents.openSettings,
        );
      case _Camera.broken:
        return _Explain(
          key: const Key('camera-broken'),
          message:
              "The camera didn't open. You can still pick a clip from "
              'your camera roll below.',
          onRetry: _openCamera,
        );
      case _Camera.opening:
      case _Camera.ready:
        return Center(
          child: AspectRatio(
            aspectRatio: 9 / 16,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Brand.panelRadius),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Brand.mist),
                  if (_camera == _Camera.ready)
                    widget.camera.preview()
                  else
                    const Center(
                      child: CircularProgressIndicator(color: Brand.graphite),
                    ),
                  if (seconds != null || _filming)
                    Align(
                      alignment: Alignment.topLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: _Pill(
                          key: const Key('duration-pill'),
                          label: !_filming
                              ? '${seconds}s'
                              : seconds == null
                              ? 'Filming'
                              : 'Filming, stops at ${seconds}s',
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
    }
  }

  Widget _strip(BuildContext context) {
    final text = Theme.of(context).textTheme;
    switch (_roll) {
      case _Roll.loading:
        return const SizedBox(
          height: RecentVideoTile.height,
          child: Center(
            child: CircularProgressIndicator(color: Brand.graphite),
          ),
        );
      case _Roll.denied:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
          child: _Explain(
            key: const Key('camera-roll-denied'),
            message:
                "Shotlist can't see your camera roll yet. Allow access to "
                'your videos and your recent clips show up here.',
            onRetry: _loadRoll,
            onSettings: widget.recents.openSettings,
          ),
        );
      case _Roll.broken:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
          child: _Explain(
            key: const Key('camera-roll-broken'),
            message: "Your camera roll didn't load.",
            onRetry: _loadRoll,
          ),
        );
      case _Roll.ready:
        if (_videos.isEmpty) {
          return SizedBox(
            height: RecentVideoTile.height,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
                child: Text(
                  'No videos in your camera roll yet. Film this one and '
                  "it's your first.",
                  textAlign: TextAlign.center,
                  style: text.labelMedium,
                ),
              ),
            ),
          );
        }
        return SizedBox(
          height: RecentVideoTile.height,
          child: ListView.separated(
            key: const Key('camera-roll-strip'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
            itemCount: _videos.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final video = _videos[index];
              return RecentVideoTile(
                video: video,
                onTap: _busy || _filming ? null : () => _pick(video),
              );
            },
          ),
        );
    }
  }
}

/// The brand's record button: a Strawberry circle in a White ring, and the
/// one thing in the app that floats. While filming it shrinks to a square,
/// and tapping it stops the take.
/// Flips between the back and the front camera.
class SwitchCameraButton extends StatelessWidget {
  const SwitchCameraButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filled(
      key: const Key('switch-camera'),
      tooltip: 'Switch camera',
      style: IconButton.styleFrom(
        backgroundColor: Brand.clapper.withValues(alpha: 0.55),
        foregroundColor: Brand.white,
        minimumSize: const Size.square(48),
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.cameraswitch_rounded),
    );
  }
}

class RecordButton extends StatelessWidget {
  const RecordButton({super.key, required this.filming, this.onPressed});

  final bool filming;

  /// Null shows the button switched off.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: filming ? 'Stop filming' : 'Start filming',
      excludeSemantics: true,
      child: GestureDetector(
        key: const Key('record-button'),
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          width: 80,
          height: 80,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Brand.white,
            boxShadow: [
              BoxShadow(
                color: Brand.clapper.withValues(alpha: 0.25),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: AnimatedContainer(
            duration: still ? Duration.zero : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            width: filming ? 32 : 72,
            height: filming ? 32 : 72,
            decoration: BoxDecoration(
              color: enabled ? Flavour.strawberry.pop : Flavour.strawberry.tint,
              borderRadius: BorderRadius.circular(filming ? 8 : 36),
            ),
          ),
        ),
      ),
    );
  }
}

/// One video in the camera roll strip: a 9:16 thumbnail, 64 wide, with its
/// length in a Clapper pill.
class RecentVideoTile extends StatelessWidget {
  const RecentVideoTile({super.key, required this.video, this.onTap});

  static const width = 64.0;
  static const height = width * 16 / 9;

  final RecentVideo video;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final thumbnail = video.thumbnail;
    const placeholder = ColoredBox(
      color: Brand.mist,
      child: Center(
        child: Icon(Icons.videocam_rounded, size: 24, color: Brand.silver),
      ),
    );
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: 'Camera roll clip, ${_secondsLabel(video.duration.inSeconds)}',
      excludeSemantics: true,
      child: GestureDetector(
        key: Key('recent-video-${video.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Brand.rowRadius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (thumbnail == null)
                  placeholder
                else
                  Image.memory(
                    thumbnail,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => placeholder,
                  ),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: _Pill(label: clipLength(video.duration)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// White Meta text on a Clapper pill, for a length of time on top of footage.
class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: const ShapeDecoration(
        color: Brand.clapper,
        shape: StadiumBorder(),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: Brand.white),
      ),
    );
  }
}

/// A plain message on Mist with a way to try again, for when the phone says
/// no to the camera or the camera roll.
class _Explain extends StatelessWidget {
  const _Explain({
    super.key,
    required this.message,
    required this.onRetry,
    this.onSettings,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Brand.mist,
        borderRadius: BorderRadius.circular(Brand.panelRadius),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: onRetry,
                  child: const Text('Try again'),
                ),
                if (onSettings != null)
                  TextButton(
                    onPressed: onSettings,
                    child: const Text('Open settings'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "0:04" or "1:15".
String clipLength(Duration duration) {
  final seconds = duration.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String _secondsLabel(int seconds) =>
    seconds == 1 ? '1 second' : '$seconds seconds';
