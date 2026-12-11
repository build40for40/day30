import 'data/tables.dart';

/// One shot in a [Template]: what to film and for how long.
class TemplateShot {
  const TemplateShot({
    required this.title,
    required this.description,
    required this.duration,
    this.anchor,
    this.motion,
    this.place,
  });

  factory TemplateShot.fromJson(Map<String, Object?> json) => TemplateShot(
    title: json['title'] as String,
    description: json['description'] as String,
    duration: Duration(seconds: json['seconds'] as int),
    anchor: TimeAnchor.values.asNameMap()[json['anchor']],
    motion: ShotMotion.values.asNameMap()[json['motion']],
    place: ShotPlace.values.asNameMap()[json['place']],
  );

  final String title;
  final String description;
  final Duration duration;
  final TimeAnchor? anchor;
  final ShotMotion? motion;
  final ShotPlace? place;

  Map<String, Object?> toJson() => {
    'title': title,
    'description': description,
    'seconds': duration.inSeconds,
    'anchor': anchor?.name,
    'motion': motion?.name,
    'place': place?.name,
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
