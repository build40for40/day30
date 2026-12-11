import 'data/tables.dart';

/// A time of day, as templates write it: 24 hour "HH:MM".
class ShotTime {
  const ShotTime(this.hour, this.minute);

  /// Null when [text] isn't a time, so a template we can't read still loads.
  static ShotTime? tryParse(Object? text) {
    if (text is! String) return null;
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text);
    if (match == null) return null;
    final hour = int.parse(match[1]!);
    final minute = int.parse(match[2]!);
    return hour < 24 && minute < 60 ? ShotTime(hour, minute) : null;
  }

  final int hour;
  final int minute;

  /// This time on the day of [day].
  DateTime on(DateTime day) =>
      DateTime(day.year, day.month, day.day, hour, minute);

  @override
  bool operator ==(Object other) =>
      other is ShotTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);

  @override
  String toString() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

/// One shot in a [Template]: what to film and for how long.
class TemplateShot {
  const TemplateShot({
    required this.title,
    required this.description,
    required this.duration,
    this.anchor,
    this.motion,
    this.place,
    this.at,
    this.nudge,
  });

  factory TemplateShot.fromJson(Map<String, Object?> json) => TemplateShot(
    title: json['title'] as String,
    description: json['description'] as String,
    duration: Duration(seconds: json['seconds'] as int),
    anchor: TimeAnchor.values.asNameMap()[json['anchor']],
    motion: ShotMotion.values.asNameMap()[json['motion']],
    place: ShotPlace.values.asNameMap()[json['place']],
    at: ShotTime.tryParse(json['at']),
    nudge: json['nudge'] as String?,
  );

  final String title;
  final String description;
  final Duration duration;
  final TimeAnchor? anchor;
  final ShotMotion? motion;
  final ShotPlace? place;

  /// The time of day to film it, which sets the shot's reminder.
  final ShotTime? at;

  /// What the reminder says, like "go to the window for good light".
  final String? nudge;

  Map<String, Object?> toJson() => {
    'title': title,
    'description': description,
    'seconds': duration.inSeconds,
    'anchor': anchor?.name,
    'motion': motion?.name,
    'place': place?.name,
    'at': ?at?.toString(),
    'nudge': ?nudge,
  };
}

/// A template as the Worker serves it: a fixed, ordered list of shots.
class Template {
  const Template({
    required this.id,
    required this.version,
    required this.name,
    required this.summary,
    required this.flavour,
    required this.shots,
  });

  factory Template.fromJson(Map<String, Object?> json) => Template(
    id: json['id'] as String,
    version: json['version'] as int,
    name: json['name'] as String,
    summary: json['summary'] as String,
    flavour: json['flavour'] as String,
    shots: [
      for (final shot in json['shots'] as List)
        TemplateShot.fromJson(shot as Map<String, Object?>),
    ],
  );

  final String id;
  final int version;
  final String name;
  final String summary;

  /// The brand accent this format wears, like `tangerine`.
  final String flavour;
  final List<TemplateShot> shots;

  Duration get runningTime =>
      shots.fold(Duration.zero, (total, shot) => total + shot.duration);

  Map<String, Object?> toJson() => {
    'id': id,
    'version': version,
    'name': name,
    'summary': summary,
    'flavour': flavour,
    'shots': [for (final shot in shots) shot.toJson()],
  };
}
