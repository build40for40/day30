import 'package:day30/data/tables.dart';
import 'package:day30/templates.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  test('reads a format and its shots', () {
    final format = Template.fromJson(fakeFormatJson());

    expect(format.id, 'day-in-the-life');
    expect(format.version, 1);
    expect(format.flavour, 'tangerine');
    expect(format.shots, hasLength(3));
    expect(format.shots.first.duration, const Duration(seconds: 3));
    expect(format.shots.first.anchor, TimeAnchor.hook);
    expect(format.shots.last.motion, ShotMotion.moving);
    expect(format.shots.last.place, ShotPlace.outdoor);
    expect(format.runningTime, const Duration(seconds: 11));
  });

  test('survives a round trip through JSON', () {
    final format = Template.fromJson(fakeFormatJson());

    expect(Template.fromJson(format.toJson()).toJson(), fakeFormatJson());
  });

  test("leaves out a basket tag it doesn't know", () {
    final json = fakeFormatJson();
    ((json['shots'] as List).first as Map<String, Object?>)['motion'] = 'drone';

    expect(Template.fromJson(json).shots.first.motion, isNull);
  });

  test('reads a time of day and a nudge for each shot that has them', () {
    final json = fakeFormatJson(times: ['07:30', null, '18:00']);
    final format = Template.fromJson(json);

    expect(format.shots.map((s) => s.at), [
      const ShotTime(7, 30),
      null,
      const ShotTime(18, 0),
    ]);
    expect(format.shots.first.nudge, startsWith("Morning light's soft"));
    expect(format.shots[1].nudge, isNull);
    expect(
      format.shots.first.at!.on(DateTime(2026, 12, 11, 15, 4)),
      DateTime(2026, 12, 11, 7, 30),
    );
    expect(Template.fromJson(format.toJson()).toJson(), json);
  });

  test('loads a template saved before shots had times', () {
    final json = fakeFormatJson();
    final format = Template.fromJson(json);

    expect(format.shots.every((s) => s.at == null && s.nudge == null), isTrue);
    expect((format.toJson()['shots'] as List).first, isNot(contains('at')));
  });

  test("leaves out a time it can't read", () {
    for (final time in ['25:00', '08:60', 'noon', '', 8]) {
      final json = fakeFormatJson(times: ['07:30', null, null]);
      ((json['shots'] as List).first as Map<String, Object?>)['at'] = time;

      expect(Template.fromJson(json).shots.first.at, isNull, reason: '$time');
    }
  });
}
