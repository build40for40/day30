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
}
