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

  final transcript = find.byKey(const Key('plan-transcript'));
  final transcriptText = find.byKey(const Key('plan-transcript-text'));
  final typedPlan = find.byKey(const Key('plan-text'));

  String shown(WidgetTester tester) =>
      tester.widget<Text>(transcriptText).data!;

  bool canBuild(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const Key('plan-done'))).enabled;

  Future<void> tapMic(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('mic')));
    await tester.pumpAndSettle();
  }

  Future<void> say(WidgetTester tester, String words) async {
    speech.say(words);
    await tester.pumpAndSettle();
  }

  testWidgets('shows the picked template and a mic, with nothing else said', (
    tester,
  ) async {
    await showPlan(tester);

    expect(find.text('DAY IN THE LIFE'), findsOneWidget);
    expect(find.text('3 shots, about 11 seconds'), findsOneWidget);
    expect(find.byKey(const Key('mic-idle')), findsOneWidget);
    expect(find.bySemanticsLabel('Start talking'), findsOneWidget);
    expect(transcript, findsNothing);
    expect(typedPlan, findsNothing);
    expect(find.text('Build my shots'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    expect(speech.prepares, 0, reason: 'no permission prompt before a tap');
  });

  testWidgets('the transcript waits for the first words', (tester) async {
    await showPlan(tester);

    await tapMic(tester);
    expect(find.byKey(const Key('mic-listening')), findsOneWidget);
    expect(find.bySemanticsLabel('Stop listening'), findsOneWidget);
    expect(transcript, findsNothing);

    await say(tester, 'Matcha run');
    expect(shown(tester), 'Matcha run');
    await tapMic(tester);
  });

  testWidgets('a long ramble keeps the newest words in view', (tester) async {
    await showPlan(tester);
    await tapMic(tester);

    final ramble = List.filled(30, 'matcha run then the gym').join(' ');
    await say(tester, ramble);

    final box = tester.getRect(transcript);
    expect(shown(tester), ramble, reason: 'the whole plan is kept');
    expect(box.height, lessThanOrEqualTo(3 * 24 + 0.5));
    expect(tester.getRect(transcriptText).bottom, closeTo(box.bottom, 0.5));
    await tapMic(tester);
  });

  testWidgets('the transcript stays after the mic stops', (tester) async {
    await showPlan(tester);
    await tapMic(tester);
    await say(tester, 'Matcha run then the gym');

    await tapMic(tester);

    expect(speech.stops, 1);
    expect(speech.listening, isFalse);
    expect(find.byKey(const Key('mic-idle')), findsOneWidget);
    expect(shown(tester), 'Matcha run then the gym');
  });

  testWidgets('talking again adds to what is already there', (tester) async {
    await showPlan(tester);

    await tapMic(tester);
    await say(tester, 'Matcha run');
    await tapMic(tester);

    await tapMic(tester);
    await say(tester, 'then the gym');

    expect(shown(tester), 'Matcha run then the gym');
    await tapMic(tester);
  });

  testWidgets('keeps listening when the phone pauses by itself', (
    tester,
  ) async {
    await showPlan(tester);

    await tapMic(tester);
    await say(tester, 'Matcha run');
    speech.pause();
    await tester.pumpAndSettle();
    await say(tester, 'then the gym');

    expect(find.byKey(const Key('mic-listening')), findsOneWidget);
    expect(speech.listening, isTrue);
    expect(shown(tester), 'Matcha run then the gym');
    expect(find.byKey(const Key('plan-message')), findsNothing);
    await tapMic(tester);
  });

  testWidgets('build my shots waits for words, then hands them back once', (
    tester,
  ) async {
    await showPlan(tester);
    expect(canBuild(tester), isFalse);

    await tapMic(tester);
    await say(tester, '  Beach day, golden hour at the pier  ');
    await tapMic(tester);
    expect(canBuild(tester), isTrue);

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();

    expect(done, ['Beach day, golden hour at the pier']);
  });

  testWidgets('skip hands back nothing, even with words said', (tester) async {
    await showPlan(tester);
    await tapMic(tester);
    await say(tester, 'Matcha run');

    await tester.tap(find.byKey(const Key('plan-skip')));
    await tester.pumpAndSettle();

    expect(done, [null]);
  });

  testWidgets('done while still listening stops the mic first', (tester) async {
    await showPlan(tester);
    await tapMic(tester);
    await say(tester, 'Matcha run');

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();

    expect(speech.stops, 1);
    expect(done, ['Matcha run']);
  });

  testWidgets('opens with a plan already kept', (tester) async {
    await showPlan(tester, initialPlan: 'Matcha run');

    expect(shown(tester), 'Matcha run');
    expect(canBuild(tester), isTrue);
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

  testWidgets('mic denied says so and gives a field to type in', (
    tester,
  ) async {
    speech.readiness = SpeechReadiness.denied;
    await showPlan(tester);

    await tapMic(tester);

    expect(find.byKey(const Key('plan-message')), findsOneWidget);
    expect(find.textContaining("can't use the mic"), findsOneWidget);
    expect(find.byKey(const Key('mic-idle')), findsOneWidget);
    expect(speech.listening, isFalse);

    await tester.enterText(typedPlan, 'Matcha run');
    await tester.pump();
    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();
    expect(done, ['Matcha run']);
  });

  testWidgets('no speech recognition says so and gives a field too', (
    tester,
  ) async {
    speech.readiness = SpeechReadiness.unavailable;
    await showPlan(tester);

    await tapMic(tester);

    expect(find.textContaining("can't turn speech into words"), findsOneWidget);
    expect(typedPlan, findsOneWidget);
    expect(speech.listening, isFalse);
  });

  testWidgets('speech failing midway keeps the words and says so', (
    tester,
  ) async {
    await showPlan(tester);
    await tapMic(tester);
    await say(tester, 'Matcha run');

    speech.fail();
    await tester.pumpAndSettle();

    expect(find.textContaining("Didn't catch that"), findsOneWidget);
    expect(find.byKey(const Key('mic-idle')), findsOneWidget);
    expect(shown(tester), 'Matcha run');
    expect(typedPlan, findsNothing);
  });

  testWidgets('the plan handed back is kept with the project', (tester) async {
    await addFormat(db);
    final projectId = await ProjectsRepository(db, clock).start(template);
    final plans = ProjectPlans(db);
    await showPlan(tester);
    await tapMic(tester);
    await say(tester, 'Matcha run then the gym');

    await tester.tap(find.byKey(const Key('plan-done')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => plans.save(projectId, done.single));

    expect(
      await tester.runAsync(() => plans.read(projectId)),
      'Matcha run then the gym',
    );
  });
}
