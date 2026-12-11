import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/database.dart';
import 'data/media_repository.dart';
import 'data/projects_repository.dart';
import 'data/shot_camera.dart';
import 'data/take_thumbnails.dart';
import 'shot_box.dart' show RecordButton, StopTimer;
import 'shot_grid.dart' show takesLabel;
import 'templates.dart';
import 'theme.dart';

/// A project's shot grid laid over the camera: the whole 9:16 frame, the
/// summary bar on top of it, the shot boxes in a strip above the record
/// button. Filming fills the current shot and moves on to the next empty
/// one. It follows the database, so a box fills the moment a take lands,
/// whoever put it there.
class CameraGridScreen extends StatefulWidget {
  const CameraGridScreen({
    super.key,
    required this.projects,
    required this.media,
    required this.projectId,
    required this.template,
    required this.camera,
    this.thumbnails,
    this.onPickFromRoll,
    this.onOpenTakes,
    this.onHandOff,
    this.onOpenSettings,
    this.onBack,
    this.createTimer = Timer.new,
  });

  final ProjectsRepository projects;
  final MediaRepository media;
  final int projectId;
  final Template template;

  /// Opened when the screen appears and closed when it goes.
  final ShotCamera camera;

  /// Draws each filled box's chosen take. Null leaves filled boxes as flat
  /// tint.
  final TakeThumbnails? thumbnails;

  /// Called from the Camera roll button with the current shot, for the
  /// caller to show its own way of picking a clip. Null leaves the button
  /// out.
  final ValueChanged<Shot>? onPickFromRoll;

  /// Called when the creator holds a filled box, or taps one that's already
  /// the current shot, so the caller can open the take picker.
  final ValueChanged<ShotBox>? onOpenTakes;

  /// Called from the hand off button, which shows once every box is filled.
  /// Null leaves the button out.
  final VoidCallback? onHandOff;

  /// Opens the phone's settings for this app, where the camera can be
  /// switched back on. Null leaves that button out.
  final VoidCallback? onOpenSettings;

  /// Null leaves the back button out.
  final VoidCallback? onBack;

  /// Makes the timer that stops a take at the shot's length.
  final StopTimer createTimer;

  @override
  State<CameraGridScreen> createState() => _CameraGridScreenState();
}

enum _Camera { opening, ready, denied, broken }

class _CameraGridScreenState extends State<CameraGridScreen> {
  static const _stripGap = 6.0;

  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<List<ShotBox>> _grid;
  final _strip = ScrollController();

  /// One request per video, kept so a rebuild doesn't ask the phone again.
  final _pictures = <String, Future<Uint8List?>>{};

  List<ShotBox>? _boxes;

  /// The shot the creator is on. Null falls back to the first empty one.
  int? _currentId;

  _Camera _camera = _Camera.opening;
  bool _filming = false;

  /// Starting or saving a take.
  bool _busy = false;

  /// The shot the take being filmed belongs to.
  Shot? _filmingShot;
  String? _status;
  String? _problem;
  Timer? _stopTimer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: _pause, onResume: _resume);
    _grid = widget.projects.watchGrid(widget.projectId).listen(_onBoxes);
    _openCamera();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _grid.cancel();
    _stopTimer?.cancel();
    _strip.dispose();
    widget.camera.close();
    super.dispose();
  }

  /// The shot being filmed next: the one picked, or the first empty one.
  /// Null when every box is filled and none is picked.
  ShotBox? get _current {
    final boxes = _boxes;
    if (boxes == null) return null;
    return _find(boxes, _currentId) ?? _nextEmpty(boxes);
  }

  static ShotBox? _find(List<ShotBox> boxes, int? shotId) {
    for (final box in boxes) {
      if (box.shot.id == shotId) return box;
    }
    return null;
  }

  /// The first empty box after [after], or failing that the first empty one.
  static ShotBox? _nextEmpty(List<ShotBox> boxes, {int after = -1}) {
    ShotBox? first;
    for (final (index, box) in boxes.indexed) {
      if (box.filled) continue;
      if (index > after) return box;
      first ??= box;
    }
    return first;
  }

  void _onBoxes(List<ShotBox> boxes) {
    final before = _boxes;
    var currentId = _currentId;
    if (before != null && currentId != null) {
      final was = _find(before, currentId);
      final now = _find(boxes, currentId);
      if (now != null && was != null && now.takes > was.takes) {
        // A take landed in the current shot: on to the next empty one.
        currentId = _nextEmpty(boxes, after: boxes.indexOf(now))?.shot.id;
      }
    }
    setState(() {
      _boxes = boxes;
      _currentId = currentId;
    });
    // Pin the shot shown, so filling an earlier box doesn't move it.
    _currentId ??= _current?.shot.id;
    _showCurrent();
  }

  /// Scrolls the strip so the current shot sits in the middle of it.
  void _showCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final boxes = _boxes;
      final current = _current;
      if (!mounted || boxes == null || current == null || !_strip.hasClients) {
        return;
      }
      final position = _strip.position;
      const step = _StripBox.width + _stripGap;
      final middle =
          Brand.margin + boxes.indexOf(current) * step + _StripBox.width / 2;
      final target = (middle - position.viewportDimension / 2).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((target - position.pixels).abs() < 1) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _strip.jumpTo(target);
      } else {
        _strip.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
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

  /// The camera can't stay on behind another app, so a take in progress is
  /// dropped.
  void _pause() {
    _stopTimer?.cancel();
    _stopTimer = null;
    widget.camera.close();
    setState(() {
      _filming = false;
      _busy = false;
      _filmingShot = null;
      _status = null;
      _camera = _Camera.opening;
    });
  }

  /// Back from another app, maybe from Settings with access switched on.
  void _resume() {
    if (_camera != _Camera.ready) _openCamera();
  }

  Future<void> _startFilming() async {
    final shot = _current?.shot;
    if (shot == null || _busy || _filming || _camera != _Camera.ready) return;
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
    final target = shot.targetDuration;
    if (target != null && target > Duration.zero) {
      _stopTimer = widget.createTimer(target, _stopFilming);
    }
    setState(() {
      _busy = false;
      _filming = true;
      _filmingShot = shot;
    });
  }

  Future<void> _stopFilming() async {
    final shot = _filmingShot;
    if (!_filming || _busy || shot == null) return;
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
        _filmingShot = null;
        _status = null;
        _problem = "That take didn't save. Have another go.";
      });
      return;
    }
    if (!mounted) return;
    await _fill(shot, id);
  }

  /// Remembers the camera roll video and adds it to the shot as a take. The
  /// grid stream then moves the current shot on.
  Future<void> _fill(Shot shot, String platformId) async {
    var filled = false;
    try {
      final asset = await widget.media.record(platformId);
      if (asset != null) {
        await widget.projects.addTake(shot.id, asset.id);
        filled = true;
      }
    } on Exception {
      filled = false;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _filmingShot = null;
      _status = null;
      _problem = filled ? null : "That take didn't save. Have another go.";
    });
  }

  void _tapBox(ShotBox box) {
    if (_filming || _busy) return;
    final openTakes = widget.onOpenTakes;
    if (box.filled && openTakes != null && box.shot.id == _current?.shot.id) {
      openTakes(box);
      return;
    }
    setState(() {
      _currentId = box.shot.id;
      _problem = null;
    });
    _showCurrent();
  }

  Future<Uint8List?>? _picture(ShotBox box) {
    final chosen = box.chosen;
    final thumbnails = widget.thumbnails;
    if (chosen == null || chosen.missing || thumbnails == null) return null;
    return _pictures.putIfAbsent(
      chosen.platformId,
      () => thumbnails.thumbnail(chosen.platformId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final flavour = Flavour.named(widget.template.flavour);
    final boxes = _boxes;
    final current = _current;
    final live = _camera == _Camera.opening || _camera == _Camera.ready;
    final allFilled =
        boxes != null && boxes.isNotEmpty && boxes.every((box) => box.filled);
    final idle = !_filming && !_busy;
    final message = _problem ?? _status;
    return Scaffold(
      backgroundColor: Brand.clapper,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (live)
              SafeArea(
                bottom: false,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: AspectRatio(
                    aspectRatio: 9 / 16,
                    child: ClipRRect(
                      key: const Key('camera-view'),
                      borderRadius: BorderRadius.circular(Brand.panelRadius),
                      child: _camera == _Camera.ready
                          ? widget.camera.preview()
                          : const Center(
                              child: CircularProgressIndicator(
                                color: Brand.white,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Brand.margin,
                      8,
                      Brand.margin,
                      0,
                    ),
                    child: Row(
                      children: [
                        if (widget.onBack != null) ...[
                          _RoundButton(
                            key: const Key('camera-grid-back'),
                            icon: Icons.arrow_back_rounded,
                            label: 'Back',
                            onTap: widget.onBack,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: boxes == null
                              ? const SizedBox(height: 48)
                              : _SlimSummary(boxes: boxes, flavour: flavour),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: live
                        ? const SizedBox()
                        : Padding(
                            padding: const EdgeInsets.all(Brand.margin),
                            child: _camera == _Camera.denied
                                ? _Explain(
                                    key: const Key('camera-denied'),
                                    message:
                                        "Shotlist can't use your camera yet. "
                                        'Allow the camera and microphone and '
                                        'you can film your shots here.',
                                    onRetry: _openCamera,
                                    onSettings: widget.onOpenSettings,
                                  )
                                : _Explain(
                                    key: const Key('camera-broken'),
                                    message:
                                        "The camera didn't open. You can "
                                        'still fill your shots from your '
                                        'camera roll.',
                                    onRetry: _openCamera,
                                  ),
                          ),
                  ),
                  if (message != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Brand.margin,
                          0,
                          Brand.margin,
                          8,
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: _Tag(
                            key: const Key('camera-grid-status'),
                            label: message,
                            ink: _problem != null
                                ? Flavour.strawberry.ink
                                : Brand.clapper,
                          ),
                        ),
                      ),
                    ),
                  if (boxes != null) ...[
                    _Direction(
                      number: current == null
                          ? null
                          : boxes.indexOf(current) + 1,
                      box: current,
                      filming: _filming,
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: _StripBox.height,
                      child: ListView.separated(
                        key: const Key('shot-strip'),
                        controller: _strip,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: Brand.margin,
                        ),
                        itemCount: boxes.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(width: _stripGap),
                        itemBuilder: (context, index) {
                          final box = boxes[index];
                          final openTakes = widget.onOpenTakes;
                          return FutureBuilder(
                            future: _picture(box),
                            builder: (context, picture) => _StripBox(
                              number: index + 1,
                              box: box,
                              flavour: flavour,
                              current: box.shot.id == current?.shot.id,
                              thumbnail: picture.data,
                              onTap: () => _tapBox(box),
                              onLongPress:
                                  box.filled && openTakes != null && idle
                                  ? () => openTakes(box)
                                  : null,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  if (allFilled && widget.onHandOff != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Brand.margin,
                        12,
                        Brand.margin,
                        0,
                      ),
                      child: FilledButton(
                        key: const Key('hand-off'),
                        // Clapper on Clapper would vanish, so it's inverted.
                        style: FilledButton.styleFrom(
                          backgroundColor: Brand.white,
                          foregroundColor: Brand.clapper,
                        ),
                        onPressed: idle ? widget.onHandOff : null,
                        child: const Text('Hand off clips'),
                      ),
                    ),
                  if (current != null) ...[
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Brand.margin,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: widget.onPickFromRoll == null
                                  ? null
                                  : _RollButton(
                                      onTap: idle
                                          ? () => widget.onPickFromRoll!(
                                              current.shot,
                                            )
                                          : null,
                                    ),
                            ),
                          ),
                          if (live)
                            RecordButton(
                              filming: _filming,
                              onPressed: _camera != _Camera.ready || _busy
                                  ? null
                                  : _filming
                                  ? _stopFilming
                                  : _startFilming,
                            ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: live && widget.camera.canFlip
                                  ? IconButton(
                                      key: const Key('flip-camera'),
                                      tooltip: 'Flip the camera',
                                      style: IconButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                        backgroundColor: Brand.clapper
                                            .withValues(alpha: 0.5),
                                        foregroundColor: Brand.white,
                                        disabledBackgroundColor: Brand.clapper
                                            .withValues(alpha: 0.3),
                                        disabledForegroundColor: Brand.silver,
                                      ),
                                      icon: const Icon(
                                        Icons.cameraswitch_rounded,
                                      ),
                                      onPressed:
                                          _camera == _Camera.ready && idle
                                          ? _flip
                                          : null,
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The summary bar without its poster title, slim enough to sit on the
/// camera: one segment per shot, then shots done and seconds filmed. It's a
/// solid tint panel, so it reads over any footage.
class _SlimSummary extends StatelessWidget {
  const _SlimSummary({required this.boxes, required this.flavour});

  final List<ShotBox> boxes;
  final Flavour flavour;

  static int _seconds(Iterable<ShotBox> boxes) => boxes.fold(
    0,
    (total, box) => total + (box.shot.targetDuration?.inSeconds ?? 0),
  );

  @override
  Widget build(BuildContext context) {
    final done = boxes.where((box) => box.filled).length;
    final meta = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: flavour.ink);
    return Container(
      key: const Key('summary-bar'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      decoration: BoxDecoration(
        color: flavour.tint,
        borderRadius: BorderRadius.circular(Brand.panelRadius),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: '$done of ${boxes.length} shots',
            child: Row(
              spacing: 4,
              children: [
                for (final box in boxes)
                  Expanded(
                    child: Container(
                      height: 6,
                      decoration: ShapeDecoration(
                        color: box.filled ? flavour.pop : Brand.white,
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '$done of ${boxes.length} shots',
                key: const Key('shots-done'),
                style: meta,
              ),
              Text(
                '${_seconds(boxes.where((box) => box.filled))}s '
                'of ${_seconds(boxes)}s',
                key: const Key('seconds-done'),
                style: meta,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One line of direction for the current shot: its number, what to film and
/// for how long, White on Clapper so it reads over any footage.
class _Direction extends StatelessWidget {
  const _Direction({
    required this.number,
    required this.box,
    required this.filming,
  });

  final int? number;

  /// Null once every shot is filled and none is picked.
  final ShotBox? box;
  final bool filming;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final box = this.box;
    final seconds = box?.shot.targetDuration?.inSeconds;
    final missing = box?.chosen?.missing ?? false;
    final String line;
    if (box == null) {
      line = "That's a wrap. Every shot's in the bag.";
    } else if (missing) {
      line = 'Clip missing. Film it again or pick another.';
    } else {
      line = box.shot.title;
    }
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: Brand.margin),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Brand.clapper.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(Brand.rowRadius),
      ),
      child: Row(
        children: [
          if (number != null) ...[
            _Tag(key: const Key('shot-number'), label: 'Shot $number'),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              line,
              key: const Key('shot-direction'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.titleMedium?.copyWith(color: Brand.white),
            ),
          ),
          if (box != null && (seconds != null || filming)) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                !filming
                    ? '${seconds}s'
                    : seconds == null
                    ? 'Filming'
                    : 'Stops at ${seconds}s',
                key: const Key('shot-duration'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelMedium?.copyWith(color: Brand.white),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One shot in the strip: its number, a tick or the chosen take once it's
/// filled, and its length. The hook wears Strawberry, and the current shot
/// stands in a White ring.
class _StripBox extends StatelessWidget {
  const _StripBox({
    required this.number,
    required this.box,
    required this.flavour,
    required this.current,
    required this.thumbnail,
    required this.onTap,
    required this.onLongPress,
  });

  static const _ring = 3.0;
  static const width = 64.0 + _ring * 2;
  static const height = 84.0 + _ring * 2;

  final int number;
  final ShotBox box;
  final Flavour flavour;
  final bool current;
  final Uint8List? thumbnail;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final shot = box.shot;
    final hook = shot.anchor == TimeAnchor.hook;
    final missing = box.chosen?.missing ?? false;
    final wears = missing
        ? Flavour.lemon
        : hook
        ? Flavour.strawberry
        : flavour;
    final coloured = hook || box.filled;
    final ink = coloured ? wears.ink : Brand.clapper;
    final meta = Theme.of(context).textTheme.labelMedium?.copyWith(color: ink);
    final seconds = shot.targetDuration?.inSeconds;
    final picture = missing ? null : thumbnail;
    final radius = BorderRadius.circular(Brand.rowRadius - _ring);
    return Semantics(
      container: true,
      button: true,
      selected: current,
      label:
          'Shot $number, ${shot.title}, '
          '${seconds == null ? '' : '$seconds seconds, '}'
          '${missing ? 'clip missing' : takesLabel(box.takes)}'
          '${current ? ', current shot' : ''}',
      excludeSemantics: true,
      child: Container(
        key: current ? Key('strip-current-$number') : null,
        width: width,
        height: height,
        padding: const EdgeInsets.all(_ring),
        decoration: BoxDecoration(
          color: current ? Brand.white : null,
          border: current ? Border.all(color: Brand.clapper, width: 1) : null,
          borderRadius: BorderRadius.circular(Brand.rowRadius),
        ),
        child: Material(
          key: Key('strip-box-$number'),
          color: coloured ? wears.tint : Brand.white,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (picture != null)
                  Image.memory(
                    picture,
                    key: Key('strip-take-$number'),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox(),
                  ),
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _Tag(label: '$number', ink: ink),
                          if (missing)
                            Icon(
                              Icons.error_outline_rounded,
                              size: 20,
                              color: ink,
                            )
                          else if (box.filled)
                            Container(
                              key: Key('strip-tick-$number'),
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: wears.ink,
                                border: Border.all(color: Brand.white),
                              ),
                              child: const Icon(
                                Icons.check_rounded,
                                size: 14,
                                color: Brand.white,
                              ),
                            ),
                        ],
                      ),
                      const Spacer(),
                      if (seconds != null)
                        picture == null
                            ? Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Text('${seconds}s', style: meta),
                              )
                            : _Tag(label: '${seconds}s', ink: ink),
                    ],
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

/// Meta text on a White pill, for words that sit on footage.
class _Tag extends StatelessWidget {
  const _Tag({super.key, required this.label, this.ink = Brand.clapper});

  final String label;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: const ShapeDecoration(
        color: Brand.white,
        shape: StadiumBorder(),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: ink),
      ),
    );
  }
}

/// The way into the camera roll, beside the record button.
class _RollButton extends StatelessWidget {
  const _RollButton({required this.onTap});

  /// Null shows the button switched off.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = onTap == null ? Brand.graphite : Brand.clapper;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: 'Pick from your camera roll',
      excludeSemantics: true,
      child: Material(
        key: const Key('camera-roll'),
        color: Brand.white,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.photo_library_outlined, size: 20, color: ink),
                  const SizedBox(width: 6),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Camera roll',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A 48px White circle with one icon, for a control that sits on footage.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: Brand.white,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, size: 24, color: Brand.clapper),
          ),
        ),
      ),
    );
  }
}

/// A plain message on Mist with a way to try again, for when the phone says
/// no to the camera.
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
