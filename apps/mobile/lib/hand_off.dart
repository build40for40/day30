import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import 'data/database.dart';
import 'data/hand_off_targets.dart';
import 'data/media_repository.dart';
import 'data/projects_repository.dart';
import 'templates.dart';
import 'theme.dart';

/// What the hand off needs from `projects` that `ProjectsRepository` doesn't
/// have yet: the project itself, and marking it handed off.
class HandOffProjects {
  HandOffProjects(this._db);

  final AppDatabase _db;

  Future<Project> project(int projectId) => (_db.select(
    _db.projects,
  )..where((p) => p.id.equals(projectId))).getSingle();

  Future<void> markHandedOff(int projectId) =>
      (_db.update(_db.projects)..where((p) => p.id.equals(projectId))).write(
        const ProjectsCompanion(status: Value(ProjectStatus.handedOff)),
      );
}

/// One shot as the hand off sees it: its chosen take, if it has one, and
/// whether that take's video is still in the camera roll.
class HandOffShot {
  const HandOffShot({
    required this.number,
    required this.shot,
    this.chosen,
    this.missing = false,
  });

  final int number;
  final Shot shot;
  final ChosenTake? chosen;

  /// The chosen take's video has gone from the camera roll.
  final bool missing;

  bool get empty => chosen == null;
  bool get ready => chosen != null && !missing;
}

/// The last screen of a project: the chosen takes in shot order, saved to a
/// camera roll album and then sent on to another app. Nothing is posted from
/// here.
///
/// The export options stay off until the album has been saved: the album is
/// the hand off that's known to work, and it's what the creator picks from
/// inside the other app.
class HandOffScreen extends StatefulWidget {
  const HandOffScreen({
    super.key,
    required this.projects,
    required this.handOffs,
    required this.media,
    required this.targets,
    required this.projectId,
    required this.template,
  });

  final ProjectsRepository projects;
  final HandOffProjects handOffs;
  final MediaRepository media;
  final HandOffTargets targets;
  final int projectId;
  final Template template;

  @override
  State<HandOffScreen> createState() => _HandOffScreenState();
}

typedef _Plan = ({Project project, List<HandOffShot> shots});

class _HandOffScreenState extends State<HandOffScreen> {
  late Future<_Plan> _plan = _load();
  bool _busy = false;
  bool _saved = false;
  String? _problem;

  Future<_Plan> _load() async {
    final project = await widget.handOffs.project(widget.projectId);
    final chosen = {
      for (final take in await widget.projects.chosenTakes(widget.projectId))
        take.shot.id: take,
    };
    final shots = <HandOffShot>[];
    for (final (index, shot) in (await widget.projects.shots(
      widget.projectId,
    )).indexed) {
      final take = chosen[shot.id];
      shots.add(
        HandOffShot(
          number: index + 1,
          shot: shot,
          chosen: take,
          missing:
              take != null && await widget.media.resolve(take.asset.id) == null,
        ),
      );
    }
    return (project: project, shots: shots);
  }

  /// Runs [send] with the chosen takes' camera roll ids in shot order. True
  /// when it went through. If the camera roll has lost a clip since the
  /// list was drawn, the list is read again so the row says so.
  Future<bool> _handOff(
    _Plan plan,
    String problem,
    Future<List<String>> Function(List<String> ids) send,
  ) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    var done = false;
    String? failed;
    try {
      final missing = await send([
        for (final shot in plan.shots) shot.chosen!.asset.platformId,
      ]);
      done = missing.isEmpty;
    } on HandOffFailed {
      failed = problem;
    }
    if (!mounted) return false;
    setState(() {
      _busy = false;
      _problem = failed;
      if (!done && failed == null) _plan = _load();
    });
    return done;
  }

  Future<void> _save(_Plan plan) async {
    final saved = await _handOff(
      plan,
      "Couldn't save the album. Check Shotlist can add to your "
      'camera roll and try again.',
      (ids) => widget.targets.saveToAlbum(plan.project.title, ids),
    );
    if (!saved) return;
    await widget.handOffs.markHandedOff(widget.projectId);
    if (mounted) setState(() => _saved = true);
  }

  Future<void> _export(_Plan plan, ExportDestination destination) => _handOff(
    plan,
    "Couldn't open the share sheet. Have another go.",
    (ids) => widget.targets.send(ids, destination),
  );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _plan,
      builder: (context, snapshot) {
        final plan = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done || plan == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final text = Theme.of(context).textTheme;
        final shots = plan.shots;
        final ready = shots.isNotEmpty && shots.every((shot) => shot.ready);
        final saved = _saved || plan.project.status == ProjectStatus.handedOff;
        final empty = [
          for (final shot in shots)
            if (shot.empty) shot.number,
        ];
        final missing = [
          for (final shot in shots)
            if (shot.missing) shot.number,
        ];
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
                  WrapPoster(
                    title: plan.project.title,
                    shots: shots,
                    flavour: Flavour.named(widget.template.flavour),
                  ),
                  if (empty.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      '${_shotNumbers(empty)} still empty. Fill '
                      '${empty.length == 1 ? 'it' : 'them'} in the grid '
                      'and come back.',
                      key: const Key('shots-empty'),
                    ),
                  ],
                  if (missing.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      missing.length == 1
                          ? "The clip for shot ${missing.single} isn't in "
                                'your camera roll any more. Pick another '
                                'take in the grid and come back.'
                          : "The clips for ${_shotNumbers(missing, verb: false)} "
                                "aren't in your camera roll any more. Pick "
                                'other takes in the grid and come back.',
                      key: const Key('clips-missing'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  for (final shot in shots) HandOffRow(shot: shot),
                  if (ready)
                    SizedBox(
                      height: 44,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Running time', style: text.titleMedium),
                          Text(
                            runningTime(_total(shots)),
                            key: const Key('running-time'),
                            style: text.titleMedium,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (ready)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Brand.margin,
                  8,
                  Brand.margin,
                  16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_problem case final problem?) ...[
                      Text(
                        problem,
                        key: const Key('hand-off-problem'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ] else if (saved) ...[
                      Text(
                        'Your ${shots.length == 1 ? 'clip is' : '${shots.length} clips are'} '
                        'in your camera roll, in shot order, in the album '
                        '"${plan.project.title}".',
                        key: const Key('album-saved'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    FilledButton(
                      key: const Key('save-to-album'),
                      onPressed: _busy || saved ? null : () => _save(plan),
                      child: Text(saved ? 'Album saved' : 'Save to an album'),
                    ),
                    const SizedBox(height: 20),
                    Text('Export to', style: text.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      saved
                          ? 'Opens your share sheet with the clips in shot '
                                'order. Pick the app there.'
                          : 'Save the album first, then send your clips on.',
                      key: const Key('export-hint'),
                      style: text.labelMedium,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      spacing: 8,
                      children: [
                        for (final destination in const [
                          ExportDestination.instagram,
                          ExportDestination.tiktok,
                          ExportDestination.capcut,
                        ])
                          Expanded(
                            child: OutlinedButton(
                              key: Key('export-${destination.name}'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                disabledForegroundColor: Brand.graphite,
                                side: BorderSide(
                                  color: saved && !_busy
                                      ? Brand.clapper
                                      : Brand.hairline,
                                ),
                              ),
                              onPressed: saved && !_busy
                                  ? () => _export(plan, destination)
                                  : null,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(destination.label),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  static Duration _total(List<HandOffShot> shots) => shots.fold(
    Duration.zero,
    (total, shot) => total + (shot.chosen?.asset.duration ?? Duration.zero),
  );
}

/// The poster panel over the hand off list: "That's a wrap" with every
/// segment filled, or how far there is to go when a shot isn't ready.
class WrapPoster extends StatelessWidget {
  const WrapPoster({
    super.key,
    required this.title,
    required this.shots,
    required this.flavour,
  });

  /// The project's title, which is also the album's name.
  final String title;
  final List<HandOffShot> shots;
  final Flavour flavour;

  @override
  Widget build(BuildContext context) {
    final meta = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: flavour.ink);
    final ready = shots.where((shot) => shot.ready).length;
    final wrapped = shots.isNotEmpty && ready == shots.length;
    final progress =
        '$ready of ${shots.length} ${shots.length == 1 ? 'shot' : 'shots'}';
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
            (wrapped ? "That's a wrap" : 'Not a wrap yet').toUpperCase(),
            key: const Key('poster-title'),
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
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: meta,
                ),
              ),
              const SizedBox(width: 12),
              Text(progress, key: const Key('shots-ready'), style: meta),
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            label: '$progress ready',
            child: Row(
              spacing: 4,
              children: [
                for (final shot in shots)
                  Expanded(
                    child: Container(
                      key: Key('segment-${shot.number}'),
                      height: 6,
                      decoration: ShapeDecoration(
                        color: shot.ready ? flavour.pop : Brand.white,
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
}

/// The brand's hand off row: shot number, name, and the chosen take's
/// length. A shot that can't go says why where the length would be.
class HandOffRow extends StatelessWidget {
  const HandOffRow({super.key, required this.shot});

  final HandOffShot shot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = theme.textTheme.labelMedium;
    final chosen = shot.chosen;
    return Container(
      key: Key('hand-off-row-${shot.number}'),
      height: 44,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Brand.hairline)),
      ),
      child: Row(
        children: [
          SizedBox(width: 28, child: Text('${shot.number}', style: meta)),
          Expanded(
            child: Text(
              shot.shot.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          if (chosen == null)
            Text('Empty', style: meta)
          else if (shot.missing)
            Text(
              'Clip missing',
              style: meta?.copyWith(color: theme.colorScheme.error),
            )
          else
            Text(runningTime(chosen.asset.duration), style: meta),
        ],
      ),
    );
  }
}

/// "4s", or "1m 05s" from a minute up. Rounded to the second.
String runningTime(Duration length) {
  final seconds = (length.inMilliseconds / 1000).round();
  if (seconds < 60) return '${seconds}s';
  return '${seconds ~/ 60}m ${(seconds % 60).toString().padLeft(2, '0')}s';
}

/// "Shot 2 is", "Shots 2 and 3 are" or "Shots 2, 5 and 7 are". Without
/// [verb], in lower case for the middle of a sentence: "shots 2 and 3".
String _shotNumbers(List<int> numbers, {bool verb = true}) {
  final list = numbers.length == 1
      ? '${numbers.single}'
      : '${numbers.take(numbers.length - 1).join(', ')} and ${numbers.last}';
  final many = numbers.length > 1;
  return verb
      ? '${many ? 'Shots' : 'Shot'} $list ${many ? 'are' : 'is'}'
      : '${many ? 'shots' : 'shot'} $list';
}
