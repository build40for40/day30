import 'package:drift/drift.dart';

import '../clock.dart';
import '../templates.dart';
import 'database.dart';

class NewShot {
  const NewShot({
    required this.title,
    this.description,
    this.targetDuration,
    this.anchor,
    this.motion,
    this.place,
    this.nudge,
    this.reminderAt,
  });

  final String title;
  final String? description;
  final Duration? targetDuration;
  final TimeAnchor? anchor;
  final ShotMotion? motion;
  final ShotPlace? place;
  final String? nudge;
  final DateTime? reminderAt;
}

class ChosenTake {
  const ChosenTake({
    required this.shot,
    required this.take,
    required this.asset,
  });

  final Shot shot;
  final Take take;
  final Asset asset;
}

/// One box of the shot grid: a shot and how many takes it holds.
class ShotBox {
  const ShotBox({required this.shot, required this.takes, this.chosen});

  final Shot shot;
  final int takes;

  /// The video of the take the creator chose, when the box has one.
  final Asset? chosen;

  bool get filled => takes > 0;
}

/// Projects, their shot lists and the takes filmed for each shot.
class ProjectsRepository {
  ProjectsRepository(this._db, this._clock);

  final AppDatabase _db;
  final Clock _clock;

  /// Creates a project with [shots] in the order given. Returns its id.
  Future<int> create({
    required String formatId,
    required int formatVersion,
    required String title,
    String? idea,
    String? script,
    DateTime? shootDate,
    required List<NewShot> shots,
  }) => _db.transaction(() async {
    final projectId = await _db
        .into(_db.projects)
        .insert(
          ProjectsCompanion.insert(
            formatId: formatId,
            formatVersion: formatVersion,
            title: title,
            idea: Value(idea),
            script: Value(script),
            shootDate: Value(shootDate),
            status: ProjectStatus.planning,
            createdAt: _clock.now(),
          ),
        );
    await _db.batch(
      (batch) => batch.insertAll(_db.shots, [
        for (final (position, shot) in shots.indexed)
          ShotsCompanion.insert(
            projectId: projectId,
            position: position,
            title: shot.title,
            description: Value(shot.description),
            targetDuration: Value(shot.targetDuration),
            anchor: Value(shot.anchor),
            motion: Value(shot.motion),
            place: Value(shot.place),
            nudge: Value(shot.nudge),
            reminderAt: Value(shot.reminderAt),
            status: ShotStatus.toDo,
          ),
      ]),
    );
    return projectId;
  });

  /// Starts a project from [template], one shot per template shot, titled
  /// with today's date like "Day in the life, 11 Dec". The template must
  /// already be saved in `formats`.
  Future<int> start(Template template) => create(
    formatId: template.id,
    formatVersion: template.version,
    title: '${template.name}, ${_shortDate(_clock.now())}',
    shots: [
      for (final shot in template.shots)
        NewShot(
          title: shot.title,
          description: shot.description,
          targetDuration: shot.duration,
          anchor: shot.anchor,
          motion: shot.motion,
          place: shot.place,
        ),
    ],
  );

  /// The newest project of this format that hasn't been handed off, for
  /// carrying on where the creator left off.
  Future<Project?> latestOpen(String formatId) =>
      (_db.select(_db.projects)
            ..where(
              (p) =>
                  p.formatId.equals(formatId) &
                  p.status.equalsValue(ProjectStatus.handedOff).not(),
            )
            ..orderBy([(p) => OrderingTerm.desc(p.id)])
            ..limit(1))
          .getSingleOrNull();

  /// The project's shot grid in order, sent again whenever a shot or one of
  /// its takes changes.
  Stream<List<ShotBox>> watchGrid(int projectId) {
    final takes = _db.takes.id.count();
    final query =
        _db.select(_db.shots).join([
            leftOuterJoin(
              _db.takes,
              _db.takes.shotId.equalsExp(_db.shots.id),
              useColumns: false,
            ),
          ])
          ..addColumns([takes])
          ..where(_db.shots.projectId.equals(projectId))
          ..groupBy([_db.shots.id])
          ..orderBy([OrderingTerm.asc(_db.shots.position)]);
    return query.watch().asyncMap((rows) async {
      final chosen = {
        for (final take in await chosenTakes(projectId))
          take.shot.id: take.asset,
      };
      return [
        for (final row in rows)
          ShotBox(
            shot: row.readTable(_db.shots),
            takes: row.read(takes)!,
            chosen: chosen[row.readTable(_db.shots).id],
          ),
      ];
    });
  }

  Future<List<Shot>> shots(int projectId) =>
      (_db.select(_db.shots)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([(s) => OrderingTerm.asc(s.position)]))
          .get();

  /// IDs of planned reminders for shots that still need filming.
  Stream<Set<int>> watchReminderShotIds() =>
      (_db.select(_db.shots)..where(
            (shot) =>
                shot.reminderAt.isNotNull() &
                shot.status.equalsValue(ShotStatus.toDo),
          ))
          .watch()
          .map((shots) => {for (final shot in shots) shot.id});

  Future<void> replaceShotReminders(int projectId, Map<int, DateTime> times) =>
      _db.transaction(() async {
        final inProject = _db.update(_db.shots)
          ..where((shot) => shot.projectId.equals(projectId));
        await inProject.write(const ShotsCompanion(reminderAt: Value(null)));
        for (final entry in times.entries) {
          final changed =
              await (_db.update(_db.shots)..where(
                    (shot) =>
                        shot.projectId.equals(projectId) &
                        shot.id.equals(entry.key) &
                        shot.status.equalsValue(ShotStatus.toDo),
                  ))
                  .write(ShotsCompanion(reminderAt: Value(entry.value)));
          if (changed != 1) throw StateError('Shot is no longer available');
        }
      });

  /// Puts the project's shots in the order of [shotIds], which must name
  /// every one of them exactly once.
  Future<void> reorderShots(int projectId, List<int> shotIds) =>
      _db.transaction(() async {
        final current = {for (final shot in await shots(projectId)) shot.id};
        if (shotIds.length != current.length || !current.containsAll(shotIds)) {
          throw ArgumentError.value(
            shotIds,
            'shotIds',
            "isn't a reordering of project $projectId's shots",
          );
        }
        for (final (position, id) in shotIds.indexed) {
          await (_db.update(_db.shots)..where((s) => s.id.equals(id))).write(
            ShotsCompanion(position: Value(position)),
          );
        }
      });

  /// Adds a take of [assetId] to the shot and marks the shot filmed. A shot's
  /// first take is chosen, so a shot with one take needs no pick.
  Future<int> addTake(int shotId, int assetId, {String? note}) =>
      _db.transaction(() async {
        final hasChosen =
            await (_db.select(_db.takes)
                  ..where((t) => t.shotId.equals(shotId) & t.chosen)
                  ..limit(1))
                .getSingleOrNull() !=
            null;
        final takeId = await _db
            .into(_db.takes)
            .insert(
              TakesCompanion.insert(
                shotId: shotId,
                assetId: assetId,
                chosen: Value(!hasChosen),
                note: Value(note),
                createdAt: _clock.now(),
              ),
            );
        await (_db.update(_db.shots)..where((s) => s.id.equals(shotId))).write(
          const ShotsCompanion(status: Value(ShotStatus.filmed)),
        );
        return takeId;
      });

  /// Removes a take. If it was the chosen one, the newest take left becomes
  /// chosen; if it was the last, the shot goes back to to do.
  Future<void> removeTake(int takeId) => _db.transaction(() async {
    final take = await (_db.select(
      _db.takes,
    )..where((t) => t.id.equals(takeId))).getSingle();
    await (_db.delete(_db.takes)..where((t) => t.id.equals(takeId))).go();
    final left = await takes(take.shotId);
    if (left.isEmpty) {
      await (_db.update(_db.shots)..where((s) => s.id.equals(take.shotId)))
          .write(const ShotsCompanion(status: Value(ShotStatus.toDo)));
    } else if (take.chosen) {
      await chooseTake(left.last.id);
    }
  });

  Future<List<Take>> takes(int shotId) =>
      (_db.select(_db.takes)
            ..where((t) => t.shotId.equals(shotId))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get();

  /// Makes [takeId] the one take chosen for its shot.
  Future<void> chooseTake(int takeId) => _db.transaction(() async {
    final take = await (_db.select(
      _db.takes,
    )..where((t) => t.id.equals(takeId))).getSingle();
    await (_db.update(_db.takes)..where(
          (t) => t.shotId.equals(take.shotId) & t.id.equals(takeId).not(),
        ))
        .write(const TakesCompanion(chosen: Value(false)));
    await (_db.update(_db.takes)..where((t) => t.id.equals(takeId))).write(
      const TakesCompanion(chosen: Value(true)),
    );
  });

  /// The chosen take of each shot that has one, in shot order: what the
  /// handoff sends to an editor.
  Future<List<ChosenTake>> chosenTakes(int projectId) async {
    final query =
        _db.select(_db.shots).join([
            innerJoin(
              _db.takes,
              _db.takes.shotId.equalsExp(_db.shots.id) & _db.takes.chosen,
            ),
            innerJoin(_db.assets, _db.assets.id.equalsExp(_db.takes.assetId)),
          ])
          ..where(_db.shots.projectId.equals(projectId))
          ..orderBy([OrderingTerm.asc(_db.shots.position)]);
    final rows = await query.get();
    return [
      for (final row in rows)
        ChosenTake(
          shot: row.readTable(_db.shots),
          take: row.readTable(_db.takes),
          asset: row.readTable(_db.assets),
        ),
    ];
  }

  Future<Project> project(int projectId) => (_db.select(
    _db.projects,
  )..where((p) => p.id.equals(projectId))).getSingle();

  /// Deletes the project with its plan, shots and takes, so its template
  /// starts afresh. The videos stay in the camera roll and in `assets`.
  Future<void> abandon(int projectId) =>
      (_db.delete(_db.projects)..where((p) => p.id.equals(projectId))).go();
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _shortDate(DateTime date) => '${date.day} ${_months[date.month - 1]}';
