import 'package:drift/drift.dart';

enum ProjectStatus { planning, shooting, ready, handedOff }

enum ShotStatus { toDo, filmed, skipped }

enum TimeAnchor { hook, middle, ending }

enum ShotMotion { still, moving }

enum ShotPlace { indoor, outdoor }

enum SessionKind { planning, script }

enum IdeaStatus { open, used, dropped }

class DurationConverter extends TypeConverter<Duration, int> {
  const DurationConverter();

  @override
  Duration fromSql(int fromDb) => Duration(milliseconds: fromDb);

  @override
  int toSql(Duration value) => value.inMilliseconds;
}

/// The formats the Worker served, cached so the app works offline.
class Formats extends Table {
  TextColumn get id => text()();
  IntColumn get version => integer()();
  TextColumn get name => text()();

  /// The format as the Worker served it, as JSON.
  TextColumn get definition => text()();
  DateTimeColumn get fetchedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Projects extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get formatId => text().references(Formats, #id)();
  IntColumn get formatVersion => integer()();
  TextColumn get title => text()();
  TextColumn get idea => text().nullable()();
  TextColumn get script => text().nullable()();
  DateTimeColumn get shootDate => dateTime().nullable()();
  TextColumn get status => textEnum<ProjectStatus>()();
  DateTimeColumn get createdAt => dateTime()();
}

@TableIndex(name: 'shots_by_project', columns: {#projectId, #position})
class Shots extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId =>
      integer().references(Projects, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();
  IntColumn get targetDuration =>
      integer().map(const DurationConverter()).nullable()();
  TextColumn get anchor => textEnum<TimeAnchor>().nullable()();
  TextColumn get motion => textEnum<ShotMotion>().nullable()();
  TextColumn get place => textEnum<ShotPlace>().nullable()();

  /// What the reminder says, like "go to the window for good light".
  TextColumn get nudge => text().nullable()();
  DateTimeColumn get reminderAt => dateTime().nullable()();
  TextColumn get status => textEnum<ShotStatus>()();
}

/// A camera roll video we know about. The video itself stays in the camera
/// roll; [takenAt], [duration], [sizeBytes] and [fileName] are its
/// fingerprint, for finding it again when [platformId] stops resolving.
class Assets extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get platformId => text().unique()();
  DateTimeColumn get takenAt => dateTime()();
  IntColumn get duration => integer().map(const DurationConverter())();
  IntColumn get sizeBytes => integer()();
  TextColumn get fileName => text()();
  BoolColumn get missing => boolean().withDefault(const Constant(false))();
  DateTimeColumn get recordedAt => dateTime()();
}

@TableIndex.sql(
  'CREATE UNIQUE INDEX one_chosen_take ON takes (shot_id) WHERE chosen',
)
class Takes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get shotId =>
      integer().references(Shots, #id, onDelete: KeyAction.cascade)();
  IntColumn get assetId =>
      integer().references(Assets, #id, onDelete: KeyAction.cascade)();
  BoolColumn get chosen => boolean().withDefault(const Constant(false))();
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

class Folders extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get parentId => integer().nullable().references(
    Folders,
    #id,
    onDelete: KeyAction.cascade,
  )();
  DateTimeColumn get createdAt => dateTime()();
}

class AssetFolders extends Table {
  IntColumn get assetId =>
      integer().references(Assets, #id, onDelete: KeyAction.cascade)();
  IntColumn get folderId =>
      integer().references(Folders, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {assetId, folderId};
}

class Tags extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
}

class AssetTags extends Table {
  IntColumn get assetId =>
      integer().references(Assets, #id, onDelete: KeyAction.cascade)();
  IntColumn get tagId =>
      integer().references(Tags, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {assetId, tagId};
}

/// A conversation with the agent.
class Sessions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get kind => textEnum<SessionKind>()();
  IntColumn get projectId => integer().nullable().references(
    Projects,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get transcript => text().withDefault(const Constant(''))();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();
}

/// What the agent has learned about the creator.
@DataClassName('Memory')
class Memories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get content => text()();
  IntColumn get sessionId => integer().nullable().references(
    Sessions,
    #id,
    onDelete: KeyAction.setNull,
  )();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
}

class Ideas extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get content => text()();
  TextColumn get status => textEnum<IdeaStatus>()();
  DateTimeColumn get createdAt => dateTime()();
}
