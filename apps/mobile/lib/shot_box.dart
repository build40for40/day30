import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/database.dart';
import 'data/gallery_import.dart';
import 'data/media_repository.dart';
import 'data/projects_repository.dart';
import 'data/recent_videos.dart';
import 'data/shot_camera.dart';
import 'theme.dart';

/// Makes the timer that stops a take at the shot's length. Tests pass their
/// own to fire it by hand.
typedef StopTimer = Timer Function(Duration after, void Function() stop);

/// One shot, opened from its box in the grid, as a full screen camera: the
/// live picture edge to edge with what to film and for how long laid over
/// it, and recent camera roll videos along the bottom to pick from instead.
/// Either way the clip becomes a take of the shot and [onFilled] is called,
/// so the caller can go back to the grid.
class ShotBoxScreen extends StatefulWidget {
  const ShotBoxScreen({
    super.key,
    required this.shot,
    required this.projects,
    required this.media,
    required this.camera,
    required this.recents,
    this.galleryImport = const PhoneGalleryImport(),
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
  final GalleryImport galleryImport;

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

  /// Bumped whenever the camera is asked for again, so an answer to an
  /// older ask is ignored.
  int _cameraAsk = 0;

  /// Whether the app went into the background, as opposed to a permission
  /// prompt passing over it.
  bool _wentAway = false;

  bool _filming = false;

  /// Starting or saving a take, or putting a clip in the box.
  bool _busy = false;

  // Android's picker can background this route without cancelling the import.
  bool _importing = false;

  bool get _occupied => _busy || _importing;
  String? _status;
  String? _problem;
  Timer? _stopTimer;
  CameraControls? _controls;
  Offset? _focusPoint;
  bool _focusLocked = false;
  double _zoom = 1;
  double _exposure = 0;
  bool _adjusting = false;

  bool get _canAdjust => _camera == _Camera.ready && !_occupied && !_adjusting;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: _pause, onResume: _resume);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // One permission prompt at a time: Android drops a second request made
    // while the first is still on screen.
    _openCamera().whenComplete(() {
      if (mounted) _loadRoll();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _stopTimer?.cancel();
    widget.camera.close();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _openCamera() => _useCamera(widget.camera.open);

  Future<void> _flip() async {
    if (_occupied || _filming || _camera != _Camera.ready) return;
    setState(() => _problem = null);
    await _useCamera(widget.camera.flip);
  }

  Future<void> _useCamera(Future<void> Function() action) async {
    final ask = ++_cameraAsk;
    setState(() {
      _camera = _Camera.opening;
      _controls = null;
      _focusPoint = null;
      _focusLocked = false;
      _adjusting = false;
    });
    _Camera result;
    try {
      await action();
      result = widget.camera.isOpen ? _Camera.ready : _Camera.opening;
    } on ShotCameraException catch (error) {
      result = error.denied ? _Camera.denied : _Camera.broken;
    }
    if (!mounted || ask != _cameraAsk) return;
    setState(() => _camera = result);
    if (result == _Camera.ready) {
      final controls = await widget.camera.controls();
      if (!mounted || ask != _cameraAsk) return;
      setState(() {
        _controls = controls;
        _zoom = _within(1, controls.zoom);
        _exposure = _within(0, controls.exposure);
      });
    }
  }

  static double _within(double value, CameraRange? range) =>
      range == null ? value : value.clamp(range.min, range.max);

  Future<void> _adjust<T>(
    Future<T> Function() change,
    void Function(T) apply,
    String errorMessage,
  ) async {
    if (!_canAdjust) return;
    final ask = _cameraAsk;
    setState(() => _adjusting = true);
    try {
      final value = await change();
      if (!mounted || ask != _cameraAsk) return;
      setState(() {
        apply(value);
        _problem = null;
      });
    } on Exception {
      if (!mounted || ask != _cameraAsk) return;
      setState(() => _problem = errorMessage);
    } finally {
      if (mounted && ask == _cameraAsk) setState(() => _adjusting = false);
    }
  }

  void _focus(Offset point) => _adjust(
    () => widget.camera.focusAt(point),
    (_) => _focusPoint = point,
    "Couldn't focus here.",
  );

  void _toggleFocusLock() {
    final locked = !_focusLocked;
    _adjust(() => widget.camera.setFocusLocked(locked), (_) {
      _focusLocked = locked;
      if (!locked) _focusPoint = null;
    }, "Couldn't change focus lock.");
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
    _wentAway = true;
    _cameraAsk++;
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
  /// A permission prompt also resumes the app, while the camera it asked
  /// for is still opening, so only coming back from the background counts.
  void _resume() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (!_wentAway) return;
    _wentAway = false;
    _openCamera();
    if (!_importing && (_roll == _Roll.denied || _roll == _Roll.broken)) {
      _loadRoll();
    }
  }

  Future<void> _startFilming() async {
    if (_occupied || _filming || _camera != _Camera.ready) return;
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
    if (_occupied || _filming) return;
    setState(() {
      _busy = true;
      _problem = null;
      _status = 'Adding your clip';
    });
    await _fill(video.id);
  }

  Future<void> _import() async {
    if (_occupied || _filming) return;
    setState(() {
      _importing = true;
      _problem = null;
    });
    try {
      final id = await widget.galleryImport.pick(widget.shot.targetDuration);
      if (mounted && id != null) await _fill(id);
    } on CameraRollDenied {
      if (mounted) {
        setState(() => _problem = 'Allow Photos access in Settings to import.');
      }
    } on Exception {
      if (mounted) {
        setState(() => _problem = "Couldn't import that file. Try again.");
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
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
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Brand.clapper,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _cameraLayer(),
            Align(alignment: Alignment.topCenter, child: _top(context)),
            Align(alignment: Alignment.bottomCenter, child: _bottom(context)),
          ],
        ),
      ),
    );
  }

  Widget _cameraLayer() {
    switch (_camera) {
      case _Camera.ready:
        return KeyedSubtree(
          key: const Key('camera-preview'),
          child: widget.camera.preview(
            onFocus: _canAdjust && _controls?.focus == true && !_focusLocked
                ? _focus
                : null,
            focusPoint: _focusPoint,
          ),
        );
      case _Camera.opening:
        return const Center(
          child: CircularProgressIndicator(color: Brand.white),
        );
      case _Camera.denied:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(Brand.margin),
            child: _Explain(
              key: const Key('camera-denied'),
              message:
                  "Shotlist can't use your camera yet. Allow the camera and "
                  'microphone and you can film this shot here.',
              onRetry: _openCamera,
              onSettings: widget.recents.openSettings,
            ),
          ),
        );
      case _Camera.broken:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(Brand.margin),
            child: _Explain(
              key: const Key('camera-broken'),
              message:
                  "The camera didn't open. You can still pick a clip from "
                  'your camera roll below.',
              onRetry: _openCamera,
            ),
          ),
        );
    }
  }

  /// Close, then what to film over a scrim that keeps it readable on any
  /// footage.
  Widget _top(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shot = widget.shot;
    final seconds = shot.targetDuration?.inSeconds;
    final description = shot.description;
    return _Scrim(
      from: Alignment.topCenter,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, Brand.margin, 32),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                key: const Key('close-shot-box'),
                tooltip: 'Back to your shots',
                color: Brand.white,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.maybePop(context),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Shot ${shot.position + 1}',
                            style: _onFootage(text.labelMedium, Brand.mist),
                          ),
                          if (seconds != null || _filming) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: _Pill(
                                key: const Key('duration-pill'),
                                label: !_filming
                                    ? '${seconds}s'
                                    : seconds == null
                                    ? 'Filming'
                                    : 'Filming, stops at ${seconds}s',
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        shot.title,
                        key: const Key('shot-direction'),
                        style: _onFootage(text.headlineMedium, Brand.white),
                      ),
                      if (description != null && description.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          description,
                          style: _onFootage(text.bodyMedium, Brand.white),
                        ),
                      ],
                      if (seconds != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Aim for ${_secondsLabel(seconds)}. '
                          "We'll stop filming for you.",
                          key: const Key('shot-duration'),
                          style: _onFootage(text.labelMedium, Brand.mist),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What's happening, the record button with the flip beside it, and the
  /// camera roll strip under them.
  Widget _bottom(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final message = _problem ?? (_importing ? 'Importing your media' : _status);
    final canFilm = _camera == _Camera.opening || _camera == _Camera.ready;
    final canFlip = canFilm && widget.camera.canFlip;
    return _Scrim(
      from: Alignment.bottomCenter,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 32, bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 32,
                child: Center(
                  child: Semantics(
                    liveRegion: true,
                    child: message == null
                        ? const SizedBox.shrink()
                        : Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            margin: const EdgeInsets.symmetric(
                              horizontal: Brand.margin,
                            ),
                            decoration: ShapeDecoration(
                              color: _problem != null
                                  ? Flavour.strawberry.tint
                                  : Brand.clapper,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              message,
                              key: const Key('shot-box-status'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelMedium?.copyWith(
                                color: _problem != null
                                    ? Flavour.strawberry.ink
                                    : Brand.white,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              if (_camera == _Camera.ready && _controls?.zoom != null)
                _cameraSlider(
                  label: 'Zoom',
                  format: (value) => '${value.toStringAsFixed(1)}×',
                  range: _controls!.zoom!,
                  value: _zoom,
                  onCommit: (value) => _adjust(
                    () async {
                      await widget.camera.setZoom(value);
                      return value;
                    },
                    (value) => _zoom = value,
                    "Couldn't change zoom.",
                  ),
                ),
              if (_camera == _Camera.ready && _controls?.exposure != null)
                _cameraSlider(
                  label: 'Exposure',
                  format: (value) =>
                      '${value > 0 ? '+' : ''}${value.toStringAsFixed(1)} EV',
                  range: _controls!.exposure!,
                  value: _exposure,
                  onCommit: (value) => _adjust(
                    () => widget.camera.setExposure(value),
                    (value) => _exposure = value,
                    "Couldn't change exposure.",
                  ),
                ),
              const SizedBox(height: 8),
              if (canFilm)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 80,
                      child:
                          _camera == _Camera.ready && _controls?.focus == true
                          ? Center(
                              child: IconButton(
                                key: const Key('focus-lock'),
                                tooltip: _focusLocked
                                    ? 'Unlock focus'
                                    : 'Lock focus',
                                isSelected: _focusLocked,
                                color: Brand.white,
                                selectedIcon: const Icon(Icons.lock_rounded),
                                icon: const Icon(Icons.lock_open_rounded),
                                onPressed: _canAdjust ? _toggleFocusLock : null,
                              ),
                            )
                          : null,
                    ),
                    RecordButton(
                      filming: _filming,
                      onPressed: _camera != _Camera.ready || _occupied
                          ? null
                          : _filming
                          ? _stopFilming
                          : _startFilming,
                    ),
                    const SizedBox(width: 32),
                    if (canFlip)
                      IconButton(
                        key: const Key('flip-camera'),
                        tooltip: 'Flip the camera',
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          backgroundColor: Brand.clapper.withValues(alpha: 0.5),
                          foregroundColor: Brand.white,
                          disabledBackgroundColor: Brand.clapper.withValues(
                            alpha: 0.3,
                          ),
                          disabledForegroundColor: Brand.silver,
                        ),
                        icon: const Icon(Icons.cameraswitch_rounded),
                        onPressed:
                            _camera != _Camera.ready || _occupied || _filming
                            ? null
                            : _flip,
                      )
                    else
                      const SizedBox(width: 48),
                  ],
                ),
              const SizedBox(height: 16),
              _strip(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cameraSlider({
    required String label,
    required String Function(double) format,
    required CameraRange range,
    required double value,
    required ValueChanged<double> onCommit,
  }) => _CameraSlider(
    label: label,
    format: format,
    range: range,
    value: value,
    onCommit: _canAdjust ? onCommit : null,
  );

  Widget _strip(BuildContext context) {
    final importTile = _ImportTile(
      onTap: _occupied || _filming ? null : _import,
    );
    switch (_roll) {
      case _Roll.loading:
        return const SizedBox(
          height: RecentVideoTile.height,
          child: Center(child: CircularProgressIndicator(color: Brand.white)),
        );
      case _Roll.denied:
      case _Roll.broken:
        final denied = _roll == _Roll.denied;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
          child: Row(
            children: [
              Expanded(
                child: _Explain(
                  key: Key(
                    denied ? 'camera-roll-denied' : 'camera-roll-broken',
                  ),
                  message: denied
                      ? "Shotlist can't see your camera roll."
                      : "Your camera roll didn't load.",
                  onRetry: _loadRoll,
                  onSettings: denied ? widget.recents.openSettings : null,
                ),
              ),
              const SizedBox(width: 8),
              importTile,
            ],
          ),
        );
      case _Roll.ready:
        return SizedBox(
          height: RecentVideoTile.height,
          child: ListView.separated(
            key: const Key('camera-roll-strip'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
            itemCount: _videos.length + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (index == _videos.length) return importTile;
              final video = _videos[index];
              return RecentVideoTile(
                video: video,
                onTap: _occupied || _filming ? null : () => _pick(video),
              );
            },
          ),
        );
    }
  }
}

/// Clapper fading to clear behind [child], starting at [from], so white
/// type reads on any footage. Taps go through it.
class _CameraSlider extends StatefulWidget {
  const _CameraSlider({
    required this.label,
    required this.format,
    required this.range,
    required this.value,
    this.onCommit,
  });

  final String label;
  final String Function(double) format;
  final CameraRange range;
  final double value;
  final ValueChanged<double>? onCommit;

  @override
  State<_CameraSlider> createState() => _CameraSliderState();
}

class _CameraSliderState extends State<_CameraSlider> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final value = _dragValue ?? widget.value;
    final readout = '${widget.label} ${widget.format(value)}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Brand.margin),
      child: Row(
        children: [
          SizedBox(
            width: 124,
            child: ExcludeSemantics(
              child: Text(
                readout,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: Brand.white),
              ),
            ),
          ),
          Expanded(
            child: Slider(
              key: ValueKey('camera-${widget.label.toLowerCase()}'),
              min: widget.range.min,
              max: widget.range.max,
              value: value.clamp(widget.range.min, widget.range.max),
              activeColor: Brand.white,
              inactiveColor: Brand.silver,
              semanticFormatterCallback: (value) =>
                  '${widget.label} ${widget.format(value)}',
              onChanged: widget.onCommit == null
                  ? null
                  : (value) => setState(() => _dragValue = value),
              onChangeEnd: (value) {
                setState(() => _dragValue = null);
                widget.onCommit?.call(value);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Scrim extends StatelessWidget {
  const _Scrim({required this.from, required this.child});

  final Alignment from;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: from,
                  end: -from,
                  colors: [
                    Brand.clapper.withValues(alpha: 0.7),
                    Brand.clapper.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

TextStyle? _onFootage(TextStyle? style, Color color) => style?.copyWith(
  color: color,
  shadows: [Shadow(color: Brand.clapper.withValues(alpha: 0.6), blurRadius: 8)],
);

/// The brand's record button: a Strawberry circle in a White ring, and the
/// one thing in the app that floats. While filming it shrinks to a square,
/// and tapping it stops the take.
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

class _ImportTile extends StatelessWidget {
  const _ImportTile({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: RecentVideoTile.width,
    height: RecentVideoTile.height,
    child: IconButton(
      key: const Key('import-media'),
      tooltip: 'Import a photo or video',
      onPressed: onTap,
      icon: const Icon(Icons.add_rounded),
      style: IconButton.styleFrom(
        backgroundColor: Brand.clapper.withValues(alpha: 0.7),
        foregroundColor: Brand.white,
        disabledBackgroundColor: Brand.clapper.withValues(alpha: 0.3),
        disabledForegroundColor: Brand.silver,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Brand.rowRadius),
          side: const BorderSide(color: Brand.silver),
        ),
      ),
    ),
  );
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
      width: double.infinity,
      padding: const EdgeInsets.all(16),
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
