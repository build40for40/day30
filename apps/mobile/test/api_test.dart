import 'dart:convert';

import 'package:day30/api.dart';
import 'package:day30/format_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

void main() {
  late FakeTokenSource tokens;
  late List<http.Request> requests;

  Api apiAnswering(List<http.Response> responses) => Api(
    base: Uri.parse('https://day30.build40for40.com/api/v1'),
    tokens: tokens,
    client: MockClient((request) async {
      requests.add(request);
      return responses.removeAt(0);
    }),
  );

  http.Response ok(Map<String, Object?> body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

  setUp(() {
    tokens = FakeTokenSource();
    requests = [];
  });

  test('sends the access token and reads who the creator is', () async {
    final me = await apiAnswering([
      ok({'user_id': 'user_fake01'}),
    ]).me();

    expect(me.userId, 'user_fake01');
    expect(requests.single.url.path, '/api/v1/me');
    expect(requests.single.headers['Authorization'], 'Bearer token-1');
  });

  test('refreshes once on a 401 and tries again', () async {
    final me = await apiAnswering([
      http.Response('{}', 401),
      ok({'user_id': 'user_fake01'}),
    ]).me();

    expect(me.userId, 'user_fake01');
    expect(tokens.refreshes, 1);
    expect(requests.last.headers['Authorization'], 'Bearer token-2');
  });

  test(
    'signs the creator out when the refreshed token is refused too',
    () async {
      final api = apiAnswering([
        http.Response('{}', 401),
        http.Response('{}', 401),
      ]);

      await expectLater(
        api.me(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.error,
            'error',
            ApiError.signedOut,
          ),
        ),
      );
      expect(tokens.wasRejected, isTrue);
    },
  );

  test('never calls the Worker while signed out', () async {
    tokens.signedIn = false;

    await expectLater(
      apiAnswering([]).me(),
      throwsA(
        isA<ApiException>().having((e) => e.error, 'error', ApiError.signedOut),
      ),
    );
    expect(requests, isEmpty);
  });

  test('turns a server error into an ApiException', () async {
    await expectLater(
      apiAnswering([http.Response('oops', 503)]).me(),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 503)),
    );
  });

  test('reads the templates in the order the Worker serves them', () async {
    final formats = await apiAnswering([
      ok({
        'formats': [
          fakeFormatJson(),
          fakeFormatJson(id: 'voice-over', name: 'Voice over'),
        ],
      }),
    ]).formats();

    expect(requests.single.url.path, '/api/v1/formats');
    expect(formats.map((format) => format.id), [
      'day-in-the-life',
      'voice-over',
    ]);
  });

  test("treats templates it can't read as a server error", () async {
    final api = apiAnswering([
      ok({
        'formats': [
          {'id': 'broken'},
        ],
      }),
    ]);

    await expectLater(
      api.formats(),
      throwsA(
        isA<ApiException>().having((e) => e.error, 'error', ApiError.server),
      ),
    );
  });

  test(
    'posts the idea and repeats the same brief after token refresh',
    () async {
      final plan =
          await apiAnswering([http.Response('{}', 401), ok(fakeReelPlan)]).plan(
            'Pack mugs at my ceramics studio 🏺',
            ReelFormat.dayInTheLifeTalkingHead,
          );

      expect(requests.map((request) => request.method), ['POST', 'POST']);
      expect(requests.first.url.path, '/api/v1/plan');
      expect(jsonDecode(utf8.decode(requests.first.bodyBytes)), {
        'idea': 'Pack mugs at my ceramics studio 🏺',
        'format': 'day-in-the-life-talking-head',
      });
      expect(requests.last.bodyBytes, requests.first.bodyBytes);
      expect(requests.last.headers['Authorization'], 'Bearer token-2');
      expect(plan.durationMs, 15500);
      expect(plan.shots[1].range, '0:03–0:06.5');
      expect(plan.toClipboardText(), contains('0:03–0:06.5 · 3.5s'));
      expect(
        plan.toClipboardText(),
        contains('instagram.com/reel/DeKKrnwOYEO/'),
      );
    },
  );
}
