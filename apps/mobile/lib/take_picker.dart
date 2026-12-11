import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'data/media_repository.dart';
import 'data/projects_repository.dart';
import 'data/shot_takes.dart';
import 'data/take_thumbnails.dart';
import 'theme.dart';

/// One shot's takes as the brand's take grid: tap one to choose it. It
/// follows the database, so a new take shows up the moment it lands.
class TakePickerScreen extends StatefulWidget {
  const TakePickerScreen({
    super.key,
    required this.projects,
    required this.media,
    required this.shotTakes,
    required this.thumbnails,
    required this.shotId,
    required this.flavour,
    required this.onAddTake,
    this.onDone,
  });

  final ProjectsRepository projects;
  final MediaRepository media;
  final ShotTakes shotTakes;
  final TakeThumbnails thumbnails;
  final int shotId;

  /// The format's accent: its ink rings and ticks the chosen take.
  final Flavour flavour;

  /// Called when the creator wants another take. The caller opens the camera.
  final VoidCallback onAddTake;

  /// Called by the primary button. Null goes back to the screen before.
  final VoidCallback? onDone;

  @override
  State<TakePickerScreen> createState() => _TakePickerScreenState();
}

class _TakePickerScreenState extends State<TakePickerScreen> {
  late final Stream<ShotWithTakes?> _shot = widget.shotTakes.watch(
    widget.shotId,
  );

  void _done() {
    final onDone = widget.onDone;
    if (onDone != null) {
      onDone();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _remove(int number, TakeClip clip) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => _RemoveDialog(number: number),
    );
    if (sure != true) return;
    await widget.projects.removeTake(clip.take.id);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: _shot,
      builder: (context, snapshot) {
        final waiting = snapshot.connectionState == ConnectionState.waiting;
        final shot = snapshot.data;
        return Scaffold(
          appBar: AppBar(title: Text(pickerTitle(shot?.takes.length ?? 0))),
          body: SafeArea(
            child: waiting
                ? const Center(child: CircularProgressIndicator())
                : shot == null
                ? const Padding(
                    padding: EdgeInsets.all(Brand.margin),
                    child: Text("This shot isn't on the list any more."),
                  )
                : _body(context, shot),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, ShotWithTakes data) {
    final text = Theme.of(context).textTheme;
    final shot = data.shot;
    final takes = data.takes;
    final chosenIndex = takes.indexWhere((clip) => clip.take.chosen);
    final description = shot.description;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Brand.margin,
              8,
              Brand.margin,
              16,
            ),
            children: [
              Text(
                'Shot ${shot.position + 1}',
                key: const Key('shot-number'),
                style: text.labelMedium,
              ),
              const SizedBox(height: 4),
              Text(shot.title, style: text.headlineMedium),
              if (description != null) ...[
                const SizedBox(height: 4),
                Text(description),
              ],
              const SizedBox(height: 8),
              Text(
                takesPrompt(takes.length, shot.targetDuration),
                key: const Key('takes-prompt'),
                style: text.bodyMedium?.copyWith(color: Brand.graphite),
              ),
              const SizedBox(height: 16),
              _TakeGrid(
                children: [
                  for (final (index, clip) in takes.indexed)
                    TakeTile(
                      key: ValueKey(clip.take.id),
                      number: index + 1,
                      clip: clip,
                      flavour: widget.flavour,
                      media: widget.media,
                      thumbnails: widget.thumbnails,
                      onChoose: () => widget.projects.chooseTake(clip.take.id),
                      onRemove: () => _remove(index + 1, clip),
                    ),
                ],
              ),
              if (takes.length > 1) ...[
                const SizedBox(height: 12),
                Text(
                  'The takes you pass on stay in your camera roll.',
                  style: text.labelMedium,
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Brand.margin, 8, Brand.margin, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton(
                key: const Key('add-take'),
                onPressed: widget.onAddTake,
                child: Text(takes.isEmpty ? 'Film a take' : 'Add another take'),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('keep-take'),
                onPressed: _done,
                child: Text(
                  // One clip is no choice, so there's nothing to "keep".
                  chosenIndex < 0 || takes.length == 1
                      ? 'Back to the grid'
                      : 'Keep take ${chosenIndex + 1}',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Three across with 4px gaps, like an Instagram grid.
class _TakeGrid extends StatelessWidget {
  const _TakeGrid({required this.children});

  static const _gap = 4.0;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = ((constraints.maxWidth - _gap * 2) / 3).floorToDouble();
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (final child in children)
              SizedBox(
                width: width,
                child: AspectRatio(aspectRatio: 9 / 16, child: child),
              ),
          ],
        );
      },
    );
  }
}

/// One take: its thumbnail, or "Clip missing" when the video has left the
/// camera roll, with its number and length. The chosen one wears the ring.
class TakeTile extends StatefulWidget {
  const TakeTile({
    super.key,
    required this.number,
    required this.clip,
    required this.flavour,
    required this.media,
    required this.thumbnails,
    required this.onChoose,
    required this.onRemove,
  });

  final int number;
  final TakeClip clip;
  final Flavour flavour;
  final MediaRepository media;
  final TakeThumbnails thumbnails;
  final VoidCallback onChoose;
  final VoidCallback onRemove;

  @override
  State<TakeTile> createState() => _TakeTileState();
}

class _TakeTileState extends State<TakeTile> {
  /// Whether the camera roll was asked and no longer has the video.
  bool _gone = false;
  Uint8List? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    Uint8List? image;
    var gone = false;
    try {
      // Also updates the asset's missing flag, which the screen follows.
      final video = await widget.media.resolve(widget.clip.asset.id);
      gone = video == null;
      if (video != null) image = await widget.thumbnails.thumbnail(video.id);
    } on Object {
      // No picture: the tile keeps its plain backing.
    }
    if (!mounted) return;
    setState(() {
      _gone = gone;
      _image = image;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final take = widget.clip.take;
    final asset = widget.clip.asset;
    final missing = asset.missing || _gone;
    final ink = widget.flavour.ink;
    final image = _image;
    final label = 'Take ${widget.number}, ${clipLength(asset.duration)}';
    final radius = BorderRadius.circular(Brand.rowRadius);
    return Semantics(
      container: true,
      button: true,
      selected: take.chosen,
      label:
          'Take ${widget.number}, ${asset.duration.inSeconds} seconds'
          '${missing ? ', clip missing' : ''}',
      child: Material(
        key: Key('take-${widget.number}'),
        color: missing ? Flavour.lemon.tint : Brand.mist,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: radius),
        child: InkWell(
          onTap: take.chosen ? null : widget.onChoose,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (missing)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      'Clip missing',
                      textAlign: TextAlign.center,
                      style: text.labelMedium?.copyWith(
                        color: Flavour.lemon.ink,
                      ),
                    ),
                  ),
                )
              else if (image != null)
                Image.memory(
                  image,
                  key: Key('take-${widget.number}-thumbnail'),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox(),
                ),
              if (take.chosen)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: Key('take-${widget.number}-ring'),
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(color: ink, width: 3),
                      ),
                    ),
                  ),
                ),
              if (take.chosen)
                Positioned(
                  left: 8,
                  top: 8,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: ink,
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: Brand.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: ShapeDecoration(
                          color: widget.flavour.tint,
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          'Chosen',
                          style: text.labelMedium?.copyWith(color: ink),
                        ),
                      ),
                    ],
                  ),
                ),
              Positioned(
                left: 6,
                right: 6,
                bottom: 6,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: ShapeDecoration(
                        color: missing ? Flavour.lemon.tint : Brand.clapper,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        label,
                        style: text.labelMedium?.copyWith(
                          color: missing ? Flavour.lemon.ink : Brand.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton(
                  key: Key('remove-take-${widget.number}'),
                  tooltip: 'Remove take ${widget.number}',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: widget.onRemove,
                  icon: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: missing ? Flavour.lemon.ink : Brand.clapper,
                    ),
                    child: const Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: Brand.white,
                    ),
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

class _RemoveDialog extends StatelessWidget {
  const _RemoveDialog({required this.number});

  final int number;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      backgroundColor: Brand.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Brand.panelRadius),
        side: const BorderSide(color: Brand.hairline),
      ),
      title: Text('Remove take $number?', style: text.titleMedium),
      content: const Text(
        "It leaves this shot and you can't undo that here. "
        'The video stays in your camera roll.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep it'),
        ),
        TextButton(
          key: const Key('confirm-remove'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Remove take'),
        ),
      ],
    );
  }
}

/// "0:04", the way a camera roll shows a clip's length.
String clipLength(Duration length) {
  final seconds = (length.inMilliseconds / 1000).round();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The screen's title. One clip is nothing to pick from, so it doesn't ask.
String pickerTitle(int takes) => takes == 1 ? 'Your take' : 'Pick a take';

/// The line under the direction: how long the shot runs and what to do with
/// the takes it holds. A shot with one clip needs no pick.
String takesPrompt(int takes, Duration? target) {
  final seconds = target?.inSeconds;
  final length = seconds == null
      ? ''
      : '$seconds ${seconds == 1 ? 'second' : 'seconds'}. ';
  return length +
      switch (takes) {
        0 => 'No takes yet. Film one to fill this shot.',
        1 => "One clip, so there's nothing to pick.",
        _ => '$takes takes? Tap your favourite.',
      };
}
