import 'dart:convert';

import 'package:day30/api.dart';
import 'package:day30/auth/auth_browser.dart';
import 'package:day30/auth/auth_controller.dart';
import 'package:day30/auth/workos_client.dart';
import 'package:day30/clock.dart';
import 'package:day30/data/creator_database.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/recent_videos.dart';
import 'package:day30/data/shot_camera.dart';
import 'package:day30/data/speech.dart';
import 'package:day30/format_plan.dart';
import 'package:day30/main.dart';
import 'package:day30/phone.dart';
import 'package:day30/shot_reminders.dart';
import 'package:drift/native.dart';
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

  Widget app({
    int formatsStatus = 200,
    Future<http.Response> Function(http.Request)? onPlan,
    ShotReminders? reminders,
  }) {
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
        if (request.url.path == '/api/v1/plan' && onPlan != null) {
          return onPlan(request);
        }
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
    addTearDown(database.dispose);
    return Day30App(
      auth: auth,
      api: api,
      clock: Clock(phone: () => now),
      database: database,
      reminders: reminders,
      phone: Phone(
        speech: FakeSpeech.new,
        camera: FakeShotCamera.new,
        recents: FakeRecentVideos(),
      ),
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

  testWidgets('sets daytime reminders and opens the shot from a notification', (
    tester,
  ) async {
    final phone = FakeShotNotifications();
    final morning = DateTime(2026, 12, 11, 7);
    store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
    await tester.pumpWidget(
      app(reminders: ShotReminders(phone, Clock(phone: () => morning))),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Day in the life'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shot reminders'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save reminders'));
    await tester.pumpAndSettle();

    expect(phone.scheduled.values.map((entry) => entry.at.hour), [8, 13, 18]);
    final commute = phone.scheduled.values.elementAt(1);
    phone.opened.value = commute.link;
    await tester.pumpAndSettle();
    expect(
      find.text('Prop the phone and let the journey rush past.'),
      findsOneWidget,
    );

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-out')));
    await tester.pumpAndSettle();
    expect(phone.scheduled, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    phone.opened.dispose();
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

  testWidgets(
    'uses a chosen format and shows the hook, script and timed shots',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      store.tokens = fakeTokens(expiresAt: now.add(const Duration(minutes: 5)));
      var count = 0;
      const idea = 'Pack mugs at my ceramics studio';
      await tester.pumpWidget(
        app(
          onPlan: (request) async {
            count++;
            expect(request.method, 'POST');
            expect(jsonDecode(utf8.decode(request.bodyBytes)), {
              'idea': idea,
              'format': 'day-in-the-life-talking-head',
            });
            return http.Response.bytes(
              utf8.encode(jsonEncode(fakeReelPlan)),
              200,
              headers: {'Content-Type': 'application/json; charset=utf-8'},
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pick a template'), findsOneWidget);
      await tester.tap(find.text('Format Scraper'));
      await tester.pumpAndSettle();

      final submit = find.text('Build my Reel plan');
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Add a Reel idea to get started.'), findsOneWidget);
      expect(count, 0);

      await tester.tap(find.byType(DropdownButtonFormField<ReelFormat>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day in the life + talking head').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('reel-idea-field')), idea);
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(count, 1);
      expect(find.text('15.5s · 5 shots'), findsOneWidget);
      expect(
        find.text('Two packing methods. One protects the handle.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Read the script'));
      await tester.pumpAndSettle();
      expect(find.text(fakeReelPlan['script'] as String), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('reel-plan')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reel-shot-2')));
      await tester.pumpAndSettle();
      expect(find.text('0:03–0:06.5 · 3.5s · Jump cut'), findsOneWidget);
      expect(
        find.text('Overhead. Lower the mug into the empty box.'),
        findsOneWidget,
      );
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('reel-plan')),
        const Offset(0, 520),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use these shots'));
      await tester.pumpAndSettle();
      expect(find.text('0 of 5 shots'), findsOneWidget);
      expect(find.text('Mug to camera'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
