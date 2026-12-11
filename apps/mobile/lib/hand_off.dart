import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import 'data/database.dart';
import 'data/hand_off_targets.dart';
import 'data/media_repository.dart';
import 'data/projects_repository.dart';
import 'templates.dart';
import 'theme.dart';

/// What the hand off needs from `projects` that `ProjectsRepository` doesn't
/// have yet: marking it handed off.
class HandOffProjects {
  HandOffProjects(this._db);

  final AppDatabase _db;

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

/// The last screen of a project: the chosen takes in shot order, and the two
/// ways out. Share video joins them into one video, Export clips sends each
/// as its own numbered file. Both end in the share sheet, and nothing is
/// posted from here.
///
/// Share video is the primary button. Where the phone can't join takes yet
/// ([HandOffTargets.canShareVideo] is false) it's shown switched off with a
/// line saying so, and Export clips is the primary instead.
///
/// The project is marked handed off once either one has gone through the
/// share sheet, not when the creator closes the sheet without picking.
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

  /// How far Share video has got with the joining, while it's joining.
  double? _joining;
  String? _done;
  String? _problem;

  Future<_Plan> _load() async {
    final project = await widget.projects.project(widget.projectId);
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

  /// The chosen takes in grid order, each with the file name that carries
  /// its place and the length its shot runs for.
  static List<HandOffClip> _clips(List<HandOffShot> shots) => [
    for (final shot in shots)
      HandOffClip(
        id: shot.chosen!.asset.platformId,
        name: clipName(shot.number, shot.shot.title, of: shots.length),
        length: shot.shot.targetDuration,
      ),
  ];

  /// Runs [send] and marks the project handed off when it went through,
  /// saying [done]. If the camera roll has lost a clip since the list was
  /// drawn, the list is read again so the row says so.
  Future<void> _handOff({
    required String done,
    required String problem,
    required Future<HandOffResult> Function() send,
  }) async {
    setState(() {
      _busy = true;
      _done = null;
      _problem = null;
    });
    HandOffResult? result;
    String? failed;
    try {
      result = await send();
      if (result.sent) await widget.handOffs.markHandedOff(widget.projectId);
    } on HandOffFailed {
      failed = problem;
    } on ShareVideoNotBuilt {
      failed = "Share video isn't ready yet. Export your clips for now.";
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _joining = null;
      _problem = failed;
      if (result != null && result.sent) _done = done;
      if (result != null && result.missing.isNotEmpty) _plan = _load();
    });
  }

  Future<void> _exportClips(_Plan plan, Rect? origin) {
    final count = plan.shots.length;
    return _handOff(
      done: count == 1
          ? 'Your clip went out, numbered 01.'
          : 'Your $count clips went out, numbered in shot order.',
      problem:
          "Couldn't get your clips to the share sheet. Check Shotlist "
          'can see your camera roll and try again.',
      send: () => widget.targets.exportClips(
        _clips(plan.shots),
        title: plan.project.title,
        shareOrigin: origin,
      ),
    );
  }

  Future<void> _shareVideo(_Plan plan, Rect? origin) {
    setState(() => _joining = 0);
    return _handOff(
      done: "Your video went out. It's in your camera roll too.",
      problem: "Couldn't join your takes. Have another go.",
      send: () => widget.targets.shareVideo(
        _clips(plan.shots),
        title: plan.project.title,
        shareOrigin: origin,
        onProgress: (progress) {
          if (mounted && _joining != null) {
            setState(() => _joining = progress.clamp(0, 1).toDouble());
          }
        },
      ),
    );
  }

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
        final canShareVideo = widget.targets.canShareVideo;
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
                  if (ready) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'They go to your editor in this order.',
                      key: Key('hand-off-order'),
                    ),
                  ],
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
                    if (_joining case final joining?) ...[
                      Text(
                        'Joining your takes, ${(joining * 100).round()}%',
                        key: const Key('joining'),
                        style: text.labelMedium,
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        key: const Key('joining-progress'),
                        value: joining,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(3),
                        color: Brand.clapper,
                        backgroundColor: Brand.hairline,
                      ),
                      const SizedBox(height: 12),
                    ] else if (_problem case final problem?) ...[
                      Text(
                        problem,
                        key: const Key('hand-off-problem'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ] else if (_done case final done?) ...[
                      Text(done, key: const Key('hand-off-done')),
                      const SizedBox(height: 12),
                    ],
                    if (canShareVideo) ...[
                      _fromHere(
                        (origin) => _secondary(
                          key: const Key('export-clips'),
                          label: 'Export clips',
                          onPressed: _busy
                              ? null
                              : () => _exportClips(plan, origin()),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _fromHere(
                        (origin) => FilledButton(
                          key: const Key('share-video'),
                          onPressed: _busy
                              ? null
                              : () => _shareVideo(plan, origin()),
                          child: const Text('Share video'),
                        ),
                      ),
                    ] else ...[
                      Text(
                        'Share video is coming soon. For now, export your '
                        'clips and join them in your editor.',
                        key: const Key('share-video-soon'),
                        style: text.labelMedium,
                      ),
                      const SizedBox(height: 8),
                      _secondary(
                        key: const Key('share-video'),
                        label: 'Share video',
                        onPressed: null,
                      ),
                      const SizedBox(height: 10),
                      _fromHere(
                        (origin) => FilledButton(
                          key: const Key('export-clips'),
                          onPressed: _busy
                              ? null
                              : () => _exportClips(plan, origin()),
                          child: const Text('Export clips'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  /// Builds a button that knows where it sits on screen, which is where the
  /// share sheet points from on an iPad.
  static Widget _fromHere(Widget Function(Rect? Function() origin) button) =>
      Builder(
        builder: (context) => button(() {
          final box = context.findRenderObject();
          return box is RenderBox && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null;
        }),
      );

  /// The brand's secondary button, greyed when it's off.
  static Widget _secondary({
    required Key key,
    required String label,
    required VoidCallback? onPressed,
  }) => OutlinedButton(
    key: key,
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      disabledForegroundColor: Brand.graphite,
      side: BorderSide(
        color: onPressed == null ? Brand.hairline : Brand.clapper,
      ),
    ),
    onPressed: onPressed,
    child: Text(label),
  );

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

  /// The project's title.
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
            style: Brand.posterTitle.copyWith(color: flavour.ink),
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
