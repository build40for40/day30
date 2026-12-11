import 'package:flutter/material.dart';

import 'data/database.dart';
import 'data/projects_repository.dart';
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
  });

  final ProjectsRepository projects;
  final int projectId;
  final Template template;

  @override
  State<ShotGrid> createState() => _ShotGridState();
}

class _ShotGridState extends State<ShotGrid> {
  late final Stream<List<ShotBox>> _grid = widget.projects.watchGrid(
    widget.projectId,
  );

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
        return ListView(
          padding: const EdgeInsets.fromLTRB(Brand.margin, 8, Brand.margin, 32),
          children: [
            SummaryBar(
              title: widget.template.name,
              boxes: boxes,
              flavour: flavour,
            ),
            const SizedBox(height: 16),
            GridView.count(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.78,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final (index, box) in boxes.indexed)
                  ShotBoxTile(number: index + 1, box: box, flavour: flavour),
              ],
            ),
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
            style: TextStyle(
              fontSize: 34,
              height: 1,
              letterSpacing: -0.68,
              fontWeight: FontWeight.w800,
              color: flavour.ink,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '$done of ${boxes.length} shots done',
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
          const SizedBox(height: 8),
          Semantics(
            label: '$done of ${boxes.length} shots done',
            child: Row(
              spacing: 4,
              children: [
                for (final box in boxes)
                  Expanded(
                    child: Container(
                      height: 8,
                      decoration: ShapeDecoration(
                        color: box.filled ? flavour.pop : Brand.white,
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
              ],
            ),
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

/// One box of the grid. An empty box sits on Mist with a ring; a filled one
/// is White with a tick. The hook wears Strawberry in every template.
class ShotBoxTile extends StatelessWidget {
  const ShotBoxTile({
    super.key,
    required this.number,
    required this.box,
    required this.flavour,
  });

  final int number;
  final ShotBox box;
  final Flavour flavour;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shot = box.shot;
    final hook = shot.anchor == TimeAnchor.hook;
    final ink = hook ? Flavour.strawberry.ink : flavour.ink;
    final background = hook
        ? Flavour.strawberry.tint
        : box.filled
        ? Brand.white
        : Brand.mist;
    final meta = text.labelMedium?.copyWith(
      color: hook ? Flavour.strawberry.ink : Brand.graphite,
    );
    final seconds = shot.targetDuration?.inSeconds;
    return Semantics(
      container: true,
      label:
          'Shot $number, ${shot.title}, '
          '${seconds == null ? '' : '$seconds seconds, '}${takesLabel(box.takes)}',
      excludeSemantics: true,
      child: Container(
        key: Key('shot-box-$number'),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(Brand.rowRadius),
          border: Border.all(color: box.filled ? ink : Brand.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _Mark(filled: box.filled, ink: ink),
                const SizedBox(width: 6),
                Text('$number', style: meta?.copyWith(color: ink)),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Text(
                shot.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: hook ? Flavour.strawberry.ink : Brand.clapper,
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(seconds == null ? '' : '${seconds}s', style: meta),
                Text(takesLabel(box.takes), style: meta),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The brand's shot circle: a ring when to do, filled with a tick when done.
class _Mark extends StatelessWidget {
  const _Mark({required this.filled, required this.ink});

  final bool filled;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? ink : null,
        border: Border.all(color: ink, width: 2),
      ),
      child: filled
          ? const Icon(Icons.check_rounded, size: 14, color: Brand.white)
          : null,
    );
  }
}

/// "Empty", "1 clip" or "3 takes".
String takesLabel(int takes) => switch (takes) {
  0 => 'Empty',
  1 => '1 clip',
  _ => '$takes takes',
};
