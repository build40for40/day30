import 'dart:convert';

import 'package:day30/api.dart';
import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/formats_repository.dart';
import 'package:day30/templates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late FormatsRepository formats;

  Api apiAnswering(http.Response response) => Api(
    base: Uri.parse('https://day30.build40for40.com/api/v1'),
    tokens: FakeTokenSource(),
    client: MockClient((_) async => response),
  );

  http.Response serving(List<Map<String, Object?>> served) =>
      http.Response(jsonEncode({'formats': served}), 200);

  setUp(() {
    db = memoryDatabase();
    formats = FormatsRepository(
      db,
      Clock(phone: () => DateTime.utc(2026, 12, 11, 12)),
    );
  });

  tearDown(() => db.close());

  test('saves what the Worker serves, in its order', () async {
    final latest = await formats.latest(
      apiAnswering(
        serving([
          fakeFormatJson(id: 'talking-head', name: 'Talking head'),
          fakeFormatJson(),
        ]),
      ),
    );

    expect(latest.map((template) => template.id), [
      'talking-head',
      'day-in-the-life',
    ]);
    expect((await formats.all()).map((f) => f.id), [
      'talking-head',
      'day-in-the-life',
    ]);
  });

  test('replaces a saved format when its version moves on', () async {
    await formats.save([Template.fromJson(fakeFormatJson())]);
    await formats.latest(apiAnswering(serving([fakeFormatJson(version: 2)])));

    expect((await formats.all()).single.version, 2);
  });

  test(
    "falls back to the saved formats when the Worker can't be reached",
    () async {
      await formats.save([Template.fromJson(fakeFormatJson())]);

      final latest = await formats.latest(
        apiAnswering(http.Response('{}', 503)),
      );

      expect(latest.single.name, 'Day in the life');
    },
  );

  test('passes the error on when nothing was ever saved', () async {
    await expectLater(
      formats.latest(apiAnswering(http.Response('{}', 503))),
      throwsA(isA<ApiException>()),
    );
  });
}
