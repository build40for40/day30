enum ReelFormat {
  auto('auto', 'Best match'),
  talkingHead('talking-head', 'Talking head'),
  dayInTheLife('day-in-the-life', 'Day in the life'),
  dayInTheLifeTalkingHead(
    'day-in-the-life-talking-head',
    'Day in the life + talking head',
  ),
  voiceover('voiceover', 'Voiceover'),
  personalBrand('personal-brand', 'Personal brand');

  const ReelFormat(this.id, this.label);
  final String id;
  final String label;
}

class ReelPlan {
  const ReelPlan({
    required this.format,
    required this.reason,
    required this.hook,
    required this.openLoop,
    required this.durationMs,
    required this.script,
    required this.shots,
    required this.references,
  });

  factory ReelPlan.fromJson(Map<String, Object?> json) {
    final format = ReelFormat.values.firstWhere(
      (value) => value != ReelFormat.auto && value.id == json['format'],
    );
    final shots = [
      for (final shot in json['shots'] as List<Object?>)
        ReelShot.fromJson(shot as Map<String, Object?>),
    ];
    return ReelPlan(
      format: format,
      reason: json['reason'] as String,
      hook: json['hook'] as String,
      openLoop: json['open_loop'] as String,
      durationMs: json['duration_ms'] as int,
      script: json['script'] as String,
      shots: List.unmodifiable(shots),
      references: List.unmodifiable([
        for (final reference in json['references'] as List<Object?>)
          ReelReference.fromJson(reference as Map<String, Object?>),
      ]),
    );
  }

  final ReelFormat format;
  final String reason;
  final String hook;
  final String openLoop;
  final int durationMs;
  final String script;
  final List<ReelShot> shots;
  final List<ReelReference> references;

  String toClipboardText() => [
    '${format.label} · ${shotSeconds(durationMs)}',
    reason,
    'Hook\n$hook',
    'Open loop\n$openLoop',
    'Script\n$script',
    'Shot list',
    for (final (index, shot) in shots.indexed)
      [
        '${index + 1}. ${shot.title} · ${shot.range} · ${shotSeconds(shot.durationMs)}',
        '${shot.editLabel} · ${shot.audioLabel}',
        shot.direction,
        if (shot.spoken.isNotEmpty) '“${shot.spoken}”',
        if (shot.cue.isNotEmpty) shot.cue,
      ].join('\n'),
    if (references.isNotEmpty)
      [
        'Instagram references',
        for (final reference in references)
          '${reference.id} · ${reference.title}\n${reference.technique}\n${reference.url}',
      ].join('\n'),
  ].join('\n\n');
}

class ReelReference {
  const ReelReference(this.id, this.title, this.url, this.technique);

  factory ReelReference.fromJson(Map<String, Object?> json) => ReelReference(
    json['id'] as String,
    json['title'] as String,
    json['url'] as String,
    json['technique'] as String,
  );

  final String id;
  final String title;
  final String url;
  final String technique;
}

class ReelShot {
  const ReelShot({
    required this.title,
    required this.direction,
    required this.spoken,
    required this.audioLabel,
    required this.editLabel,
    required this.cue,
    required this.startMs,
    required this.endMs,
  });

  factory ReelShot.fromJson(Map<String, Object?> json) => ReelShot(
    title: json['title'] as String,
    direction: json['direction'] as String,
    spoken: json['spoken'] as String,
    audioLabel: switch (json['audio']) {
      'to_camera' => 'To camera',
      'voiceover' => 'Voiceover',
      'natural' => 'Natural sound',
      _ => throw const FormatException('Unknown audio mode'),
    },
    editLabel: switch (json['transition']) {
      'open' => 'Open',
      'jump_cut' => 'Jump cut',
      'cutaway' => 'Cutaway',
      'match_cut' => 'Match cut',
      'hold' => 'Hold',
      'cut' => 'Cut',
      _ => throw const FormatException('Unknown transition'),
    },
    cue: json['cue'] as String,
    startMs: json['start_ms'] as int,
    endMs: json['end_ms'] as int,
  );

  final String title;
  final String direction;
  final String spoken;
  final String audioLabel;
  final String editLabel;
  final String cue;
  final int startMs;
  final int endMs;
  int get durationMs => endMs - startMs;
  String get range => '${_timecode(startMs)}–${_timecode(endMs)}';
}

String shotSeconds(int milliseconds) =>
    '${(milliseconds / 1000).toStringAsFixed(milliseconds % 1000 == 0 ? 0 : 1)}s';

String _timecode(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  final decimal = milliseconds % 1000 ~/ 100;
  final fraction = decimal == 0 ? '' : '.$decimal';
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}$fraction';
}
