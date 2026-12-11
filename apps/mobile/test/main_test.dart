import 'dart:convert';

import 'package:day30/api.dart';
import 'package:day30/auth/auth_browser.dart';
import 'package:day30/auth/auth_controller.dart';
import 'package:day30/auth/workos_client.dart';
import 'package:day30/clock.dart';
import 'package:day30/data/creator_database.dart';
import 'package:day30/data/database.dart';
import 'package:drift/native.dart';
import 'package:day30/data/speech.dart';
import 'package:day30/main.dart';
import 'package:day30/phone.dart';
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
  late CreatorDatabase database;
  late List<String> opened;

  Widget app({int formatsStatus = 200}) {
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
        expect(request.url.path, '/api/v1/formats');
        return http.Response(
          jsonEncode({
            'formats': [fakeFormatJson()],
          }),
          formatsStatus,
        );
      }),
    );
    database = CreatorDatabase(
      auth.states,
      open: (userId) {
        opened.add(userId);
        return AppDatabase(NativeDatabase.memory());
      },
    );
    return Day30App(
      auth: auth,
      api: api,
      clock: Clock(phone: () => now),
      database: database,
      phone: Phone(speech: FakeSpeech.new),
    );
  }

  setUp(() {
    store = MemoryTokenStore();
    browser = ClosedBrowser();
    opened = [];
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

  testWidgets('shows a signed-in creator the templates and signs them out', (
    tester,
  ) async {
    store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Pick a template'), findsOneWidget);
    expect(find.text('Day in the life'), findsOneWidget);
    expect(opened, [fakeUser.id]);
    expect(database.current, isNotNull);

    await tester.tap(find.byKey(const Key('sign-out')));
    await tester.pumpAndSettle();

    expect(find.text('Sign in'), findsOneWidget);
    expect(store.tokens, isNull);
    expect(database.current, isNull);
  });

  testWidgets('offers a retry when the Worker fails', (tester) async {
    store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
    await tester.pumpWidget(app(formatsStatus: 503));
    await tester.pumpAndSettle();

    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('opens a template as a grid and keeps its progress', (
    tester,
  ) async {
    store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('template-day-in-the-life')));
    await tester.pumpAndSettle();
    expect(find.text('Build my shots'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 3 shots'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('hand-off'))).enabled,
      isFalse,
    );

    await tester.tap(find.byKey(const Key('test-panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fill the next box'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 shots'), findsOneWidget);

    await tester.tap(find.byKey(const Key('back-to-templates')));
    await tester.pumpAndSettle();
    expect(find.text('Pick a template'), findsOneWidget);

    await tester.tap(find.byKey(const Key('template-day-in-the-life')));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 shots'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('starts over from the grid after asking', (tester) async {
    store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template-day-in-the-life')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('test-panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fill the next box'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 shots'), findsOneWidget);

    await tester.tap(find.byKey(const Key('project-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('start-over')));
    await tester.pumpAndSettle();
    expect(find.textContaining('camera roll'), findsOneWidget);
    await tester.tap(find.text('Keep going'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 shots'), findsOneWidget);

    await tester.tap(find.byKey(const Key('project-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('start-over')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-start-over')));
    await tester.pumpAndSettle();
    expect(find.text('Pick a template'), findsOneWidget);

    await tester.tap(find.byKey(const Key('template-day-in-the-life')));
    await tester.pumpAndSettle();
    expect(find.text('Build my shots'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 3 shots'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
