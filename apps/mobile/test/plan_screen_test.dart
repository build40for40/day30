import 'package:day30/clock.dart';
import 'package:day30/data/database.dart';
import 'package:day30/data/memories_repository.dart';
import 'package:day30/data/project_plan.dart';
import 'package:day30/data/projects_repository.dart';
import 'package:day30/data/speech.dart';
import 'package:day30/plan_screen.dart';
import 'package:day30/templates.dart';
import 'package:day30/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  final clock = Clock(phone: () => DateTime.utc(2026, 12, 11, 12));
  final template = Template.fromJson(fakeFormatJson());
  late AppDatabase db;
  late MemoriesRepository memories;
  late FakeSpeech speech;
  late List<String?> done;

  setUp(() {
    db = memoryDatabase();
    memories = MemoriesRepository(db, clock);
    speech = FakeSpeech();
    done = [];
  });

  tearDown(() => db.close());

  Future<void> showPlan(WidgetTester tester, {String? initialPlan}) async {
    // A phone, so the test sees what a creator would.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: shotlistTheme(),
        home: Scaffold(
          body: PlanScreen(
            template: template,
            speech: speech,
            memories: memories,
            initialPlan: initialPlan,
            onDone: done.add,
          ),
        ),
      ),
    );
    // The screen's read of the memories needs real time to come back.
    await tester.runAsync(memories.all);
    await tester.pumpAndSettle();
  }

  String planText(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const Key('plan-text')))
      .controller!
      .text;

  String micState(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('mic-state'))).data!;

  Future<void> tapMic(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('mic')));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the picked template and a mic waiting', (tester) async {
    await showPlan(tester);

    expect(find.text('DAY IN THE LIFE'), findsOneWidget);
    expect(find.text('3 shots, about 11 seconds'), findsOneWidget);
    expect(micState(tester), 'Tap to talk');
    expect(find.byKey(const Key('mic-idle')), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('Build my shots'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    expect(speech.prepares, 0, reason: 'no permission prompt before a tap');
  });

  testWidgets('words appear while listening, and stop on a tap', (
    tester,
  ) async {
    await showPlan(tester);

    await tapMic(tester);
    expect(micState(tester), 'Listening. Tap to stop');
    expect(find.byKey(const Key('mic-listening')), findsOneWidget);

    speech.say('Matcha run');
    await tester.pump();
    expect(planText(tester), 'Matcha run');

    speech.say('Matcha run then the gym');
    await tester.pump();
    expect(planText(tester), 'Matcha run then the gym');

    await tapMic(tester);
    expect(speech.stops, 1);
    expect(speech.listening, isFalse);
    expect(micState(tester), 'Tap to talk');
    expect(planText(tester), 'Matcha run then the gym');
  });

  testWidgets('talking again adds to what is already there', (tester) async {
    await showPlan(tester);

    await tapMic(tester);
    speech.say('Matcha run');
    await tester.pump();
    await tapMic(tester);

    await tapMic(tester);
    speech.say('then the gym');
    await tester.pump();

    expect(planText(tester), 'Matcha run then the gym');
    await tapMic(tester);
  });

  testWidgets('keeps listening when the phone pauses by itself', (
    tester,
  ) async {
    await showPlan(tester);

    await tapMic(tester);
    speech.say('Matcha run');
    await tester.pump();
    speech.pause();
    await tester.pumpAndSettle();
    speech.say('then the gym');
    await tester.pump();

    expect(micState(tester), 'Listening. Tap to stop');
    expect(speech.listening, isTrue);
    expect(planText(tester), 'Matcha run then the gym');
    expect(find.byKey(const Key('plan-message')), findsNothing);
    await tapMic(tester);
  });

  testWidgets('the words can be fixed by typing, which stops the mic', (
    tester,
  ) async {
    await showPlan(tester);

    await tapMic(tester);
    speech.say('Macha run');
    await tester.pump();
    await tester.enterText(find.byKey(const Key('plan-text')), 'Matcha run');
    await tester.pumpAndSettle();

    expect(speech.listening, isFalse);
    expect(micState(tester), 'Tap to talk');
    expect(planText(tester), 'Matcha run');

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();
    expect(done, ['Matcha run']);
  });

  testWidgets('skip hands back nothing, even with words written', (
    tester,
  ) async {
    await showPlan(tester);
    await tester.enterText(find.byKey(const Key('plan-text')), 'Matcha run');

    await tester.tap(find.byKey(const Key('plan-skip')));
    await tester.pumpAndSettle();

    expect(done, [null]);
  });

  testWidgets('done hands back the text, trimmed, and only once', (
    tester,
  ) async {
    await showPlan(tester);
    await tester.enterText(
      find.byKey(const Key('plan-text')),
      '  Beach day, golden hour at the pier  ',
    );

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();

    expect(done, ['Beach day, golden hour at the pier']);
  });

  testWidgets('done with nothing written counts as a skip', (tester) async {
    await showPlan(tester);

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();

    expect(done, [null]);
  });

  testWidgets('done while still listening stops the mic first', (tester) async {
    await showPlan(tester);
    await tapMic(tester);
    speech.say('Matcha run');
    await tester.pump();

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();

    expect(speech.stops, 1);
    expect(done, ['Matcha run']);
  });

  testWidgets('opens with a plan already kept', (tester) async {
    await showPlan(tester, initialPlan: 'Matcha run');

    expect(planText(tester), 'Matcha run');
  });

  testWidgets('shows what we remember as chips', (tester) async {
    await memories.apply(const [
      AddMemory('Films before work'),
      AddMemory('Skincare and matcha'),
    ]);

    await showPlan(tester);

    expect(find.text('What we remember about you'), findsOneWidget);
    expect(find.text('Films before work'), findsOneWidget);
    expect(find.text('Skincare and matcha'), findsOneWidget);
  });

  testWidgets('hides the memories row when there are none', (tester) async {
    await showPlan(tester);

    expect(find.text('What we remember about you'), findsNothing);
    expect(find.byKey(const Key('plan-memories')), findsNothing);
  });

  testWidgets('mic permission denied says so and leaves typing working', (
    tester,
  ) async {
    speech.readiness = SpeechReadiness.denied;
    await showPlan(tester);

    await tapMic(tester);

    expect(find.byKey(const Key('plan-message')), findsOneWidget);
    expect(find.textContaining("can't use the mic"), findsOneWidget);
    expect(micState(tester), 'Tap to talk');
    expect(speech.listening, isFalse);

    await tester.enterText(find.byKey(const Key('plan-text')), 'Matcha run');
    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();
    expect(done, ['Matcha run']);
  });

  testWidgets('no speech recognition says so and leaves typing working', (
    tester,
  ) async {
    speech.readiness = SpeechReadiness.unavailable;
    await showPlan(tester);

    await tapMic(tester);

    expect(find.textContaining("can't turn speech into words"), findsOneWidget);
    expect(speech.listening, isFalse);

    await tester.enterText(find.byKey(const Key('plan-text')), 'Matcha run');
    expect(planText(tester), 'Matcha run');
  });

  testWidgets('speech failing midway keeps the words and says so', (
    tester,
  ) async {
    await showPlan(tester);
    await tapMic(tester);
    speech.say('Matcha run');
    await tester.pump();

    speech.fail();
    await tester.pumpAndSettle();

    expect(find.textContaining("Didn't catch that"), findsOneWidget);
    expect(micState(tester), 'Tap to talk');
    expect(planText(tester), 'Matcha run');
  });

  testWidgets('the plan handed back is kept with the project', (tester) async {
    await addFormat(db);
    final projectId = await ProjectsRepository(db, clock).start(template);
    final plans = ProjectPlans(db);
    await showPlan(tester);
    await tapMic(tester);
    speech.say('Matcha run then the gym');
    await tester.pump();

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => plans.save(projectId, done.single));

    expect(
      await tester.runAsync(() => plans.read(projectId)),
      'Matcha run then the gym',
    );
  });
}
