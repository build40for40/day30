import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'data/database.dart';
import 'data/projects_repository.dart';
import 'data/take_thumbnails.dart';
import 'templates.dart';
import 'theme.dart';

/// A project's shot grid: the summary bar, then one box per shot, three
/// across. It follows the database, so a box fills the moment a take lands.
class ShotGrid extends StatefulWidget {
  const ShotGrid({
    super.key,
    required this.projects,
    required this.projectId,
    required this.template,
    this.thumbnails,
    this.onOpen,
    this.onReminders,
    this.onHandOff,
  });

  final ProjectsRepository projects;
  final int projectId;
  final Template template;

  /// Draws each filled box's chosen take. Null leaves filled boxes as flat
  /// tint.
  final TakeThumbnails? thumbnails;

  /// Called with the box the creator tapped. Null leaves the boxes inert.
  final ValueChanged<ShotBox>? onOpen;
  final ValueChanged<List<Shot>>? onReminders;

  /// Called from the hand off button, which only works once every box is
  /// filled. Null leaves the button out.
  final VoidCallback? onHandOff;

  @override
  State<ShotGrid> createState() => _ShotGridState();
}

class _ShotGridState extends State<ShotGrid> {
  late final Stream<List<ShotBox>> _grid = widget.projects.watchGrid(
    widget.projectId,
  );

  /// One request per video, kept so a rebuild doesn't ask the phone again.
  final _pictures = <String, Future<Uint8List?>>{};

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
    return StreamBuilder(
      stream: _grid,
      builder: (context, snapshot) {
        final boxes = snapshot.data;
        if (boxes == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final next = boxes.indexWhere((box) => !box.filled);
        return ListView(
          padding: const EdgeInsets.fromLTRB(Brand.margin, 8, Brand.margin, 32),
          children: [
            SummaryBar(
              title: widget.template.name,
              boxes: boxes,
              flavour: flavour,
            ),
            const SizedBox(height: 16),
            if (widget.onReminders != null) ...[
              OutlinedButton.icon(
                onPressed: () =>
                    widget.onReminders!([for (final box in boxes) box.shot]),
                icon: const Icon(Icons.notifications_none_rounded),
                label: const Text('Shot reminders'),
              ),
              const SizedBox(height: 12),
            ],
            GridView.count(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 4 / 5,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final (index, box) in boxes.indexed)
                  FutureBuilder(
                    future: _picture(box),
                    builder: (context, picture) => ShotBoxTile(
                      number: index + 1,
                      box: box,
                      flavour: flavour,
                      next: index == next,
                      thumbnail: picture.data,
                      onTap: widget.onOpen == null
                          ? null
                          : () => widget.onOpen!(box),
                    ),
                  ),
              ],
            ),
            if (widget.onHandOff != null) ...[
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('hand-off'),
                onPressed: next == -1 ? widget.onHandOff : null,
                child: const Text('Hand off clips'),
              ),
              if (next != -1)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Fill every box first.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// The poster panel at the top of the grid: how many shots are done and how
/// many seconds of the video they cover, with one segment per shot.
class SummaryBar extends StatelessWidget {
  const SummaryBar({
    super.key,
    required this.title,
    required this.boxes,
    required this.flavour,
  });

  final String title;
  final List<ShotBox> boxes;
  final Flavour flavour;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final done = boxes.where((box) => box.filled).length;
    final meta = text.labelMedium?.copyWith(color: flavour.ink);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: flavour.tint,
        borderRadius: BorderRadius.circular(Brand.panelRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: Brand.posterTitle.copyWith(color: flavour.ink),
          ),
          const SizedBox(height: 16),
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
          const SizedBox(height: 8),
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

  static int _seconds(Iterable<ShotBox> boxes) => boxes.fold(
    0,
    (total, box) => total + (box.shot.targetDuration?.inSeconds ?? 0),
  );
}

/// One box of the grid, as `brand.json` draws it. Empty is White with a
/// dashed border, the next one to film has a solid border and a Next tag,
/// and a filled one takes the template's tint. The hook wears Strawberry in
/// every template.
class ShotBoxTile extends StatelessWidget {
  const ShotBoxTile({
    super.key,
    required this.number,
    required this.box,
    required this.flavour,
    this.next = false,
    this.thumbnail,
    this.onTap,
  });

  final int number;
  final ShotBox box;
  final Flavour flavour;

  /// Whether this is the first box still to film.
  final bool next;

  /// The chosen take as an encoded picture. A filled box without one keeps
  /// the flat tint.
  final Uint8List? thumbnail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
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
    final meta = text.labelMedium?.copyWith(
      color: coloured ? wears.ink : Brand.graphite,
    );
    final seconds = shot.targetDuration?.inSeconds;
    final radius = BorderRadius.circular(Brand.rowRadius);
    return Semantics(
      container: true,
      button: onTap != null,
      label:
          'Shot $number, ${shot.title}, '
          '${seconds == null ? '' : '$seconds seconds, '}'
          '${missing ? 'clip missing, tap to refill' : takesLabel(box.takes)}'
          '${next ? ', next to film' : ''}',
      excludeSemantics: true,
      child: CustomPaint(
        foregroundPainter: box.filled
            ? null
            : next
            ? _Border(color: wears.ink, width: 2, radius: Brand.rowRadius)
            : _Border(
                color: hook ? wears.ink : Brand.graphite,
                width: 1.5,
                radius: Brand.rowRadius,
                dashed: true,
              ),
        child: Material(
          key: Key('shot-box-$number'),
          color: coloured ? wears.tint : Brand.white,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: thumbnail != null && !missing
                ? _Framed(
                    number: number,
                    picture: thumbnail!,
                    ink: wears.ink,
                    meta: meta,
                    seconds: seconds,
                    takes: box.takes,
                  )
                : Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text('$number', style: meta?.copyWith(color: ink)),
                            const Spacer(),
                            if (box.filled)
                              _Tick(ink: wears.ink)
                            else if (next)
                              _NextTag(flavour: wears, onTint: hook),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Text(
                            missing
                                ? 'Clip missing, tap to refill'
                                : shot.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.3,
                              fontWeight: FontWeight.w500,
                              color: ink,
                            ),
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              seconds == null ? '' : '${seconds}s',
                              style: meta,
                            ),
                            Text(takesLabel(box.takes), style: meta),
                          ],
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

/// A filled box: the chosen take inside a 4px frame of the tint, with the
/// number and tick on the picture and the duration and take count under it.
class _Framed extends StatelessWidget {
  const _Framed({
    required this.number,
    required this.picture,
    required this.ink,
    required this.meta,
    required this.seconds,
    required this.takes,
  });

  final int number;
  final Uint8List picture;
  final Color ink;
  final TextStyle? meta;
  final int? seconds;
  final int takes;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Column(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    picture,
                    key: Key('shot-take-$number'),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                  Positioned(
                    top: 4,
                    left: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: const ShapeDecoration(
                        color: Brand.white,
                        shape: StadiumBorder(),
                      ),
                      child: Text('$number', style: meta?.copyWith(color: ink)),
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Container(
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Brand.white,
                      ),
                      padding: const EdgeInsets.all(2),
                      child: _Tick(ink: ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(seconds == null ? '' : '${seconds}s', style: meta),
                Text(takesLabel(takes), style: meta),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tick extends StatelessWidget {
  const _Tick({required this.ink});

  final Color ink;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(shape: BoxShape.circle, color: ink),
      child: const Icon(Icons.check_rounded, size: 14, color: Brand.white),
    );
  }
}

class _NextTag extends StatelessWidget {
  const _NextTag({required this.flavour, this.onTint = false});

  /// Whether the box behind is already the tint, as the hook's is.
  final bool onTint;

  final Flavour flavour;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: ShapeDecoration(
        color: onTint ? Brand.white : flavour.tint,
        shape: const StadiumBorder(),
      ),
      child: Text(
        'Next',
        style: TextStyle(
          fontSize: 12,
          height: 1.3,
          fontWeight: FontWeight.w600,
          color: flavour.ink,
        ),
      ),
    );
  }
}

/// A rounded border drawn inside the box's edge, solid or dashed.
class _Border extends CustomPainter {
  const _Border({
    required this.color,
    required this.width,
    required this.radius,
    this.dashed = false,
  });

  final Color color;
  final double width;
  final double radius;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(width / 2),
          Radius.circular(radius - width / 2),
        ),
      );
    if (!dashed) {
      canvas.drawPath(outline, paint);
      return;
    }
    const dash = 5.0;
    const gap = 4.0;
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += dash + gap) {
        canvas.drawPath(metric.extractPath(at, at + dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Border old) =>
      old.color != color ||
      old.width != width ||
      old.radius != radius ||
      old.dashed != dashed;
}

/// "Empty", "1 clip" or "3 takes".
String takesLabel(int takes) => switch (takes) {
  0 => 'Empty',
  1 => '1 clip',
  _ => '$takes takes',
};
