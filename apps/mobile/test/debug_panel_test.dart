import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:day30/clock.dart';
import 'package:day30/debug_panel.dart';

void main() {
  testWidgets('the test panel moves the clock and the banner says so', (
    tester,
  ) async {
    final clock = Clock(phone: () => DateTime(2026, 11, 30, 9));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [DebugButton(clock: clock)]),
          body: TestClockBanner(clock: clock),
        ),
      ),
    );
    expect(find.byKey(const Key('test-clock')), findsNothing);

    await tester.tap(find.byKey(const Key('test-panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+1 hour'));
    await tester.pump();

    expect(clock.skew, const Duration(hours: 1));
    expect(find.textContaining('App 10:00:00'), findsOneWidget);
    expect(find.text('Test clock: 1 h ahead of the phone.'), findsOneWidget);

    await tester.tap(find.text('Reset'));
    await tester.pump();

    expect(clock.skew, Duration.zero);
    expect(find.byKey(const Key('test-clock')), findsNothing);
  });

  testWidgets('a test tool closes the panel and runs', (tester) async {
    var runs = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              DebugButton(
                clock: Clock(phone: () => DateTime(2026, 12, 11, 9)),
                tools: [(label: 'Share video', run: () async => runs++)],
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('test-panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share video'));
    await tester.pumpAndSettle();

    expect(runs, 1);
    expect(find.text('Test panel'), findsNothing);
  });
}
