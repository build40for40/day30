import 'dart:convert';

import 'package:day30/api.dart';
import 'package:day30/auth/auth_browser.dart';
import 'package:day30/auth/auth_controller.dart';
import 'package:day30/auth/workos_client.dart';
import 'package:day30/clock.dart';
import 'package:day30/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

class ClosedBrowser implements AuthBrowser {
  bool opened = false;

  @override
  Future<Uri?> authenticate(Uri url, String callbackScheme) async {
    opened = true;
    return null;
  }
}

void main() {
  final now = DateTime.utc(2026, 12, 11, 12);
  late MemoryTokenStore store;
  late ClosedBrowser browser;

  Widget app({int meStatus = 200}) {
    final auth = AuthController(
      workos: WorkosClient(
        clientId: 'client_fake',
        redirectUri: Uri.parse('day30://auth/callback'),
        apiBase: Uri.parse('https://api.workos.test'),
        httpClient: MockClient((_) async => http.Response('{}', 500)),
      ),
      browser: browser,
      store: store,
      callbackScheme: 'day30',
      clock: () => now,
    );
    final api = Api(
      base: Uri.parse('https://day30.build40for40.com/api/v1'),
      tokens: auth,
      client: MockClient((request) async {
        expect(request.url.path, '/api/v1/me');
        return http.Response(jsonEncode({'user_id': fakeUser.id}), meStatus);
      }),
    );
    return Day30App(
      auth: auth,
      api: api,
      clock: Clock(phone: () => now),
    );
  }

  setUp(() {
    store = MemoryTokenStore();
    browser = ClosedBrowser();
  });

  testWidgets('asks a new creator to sign in', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Sign in'), findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(browser.opened, isTrue);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('greets a signed-in creator and signs them out', (tester) async {
    store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Hi, Alex'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sign-out')));
    await tester.pumpAndSettle();

    expect(find.text('Sign in'), findsOneWidget);
    expect(store.tokens, isNull);
  });

  testWidgets('offers a retry when the Worker fails', (tester) async {
    store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
    await tester.pumpWidget(app(meStatus: 503));
    await tester.pumpAndSettle();

    expect(find.text('Try again'), findsOneWidget);
  });
}
