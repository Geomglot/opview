// the signal test: every screen in turn, each with a line in the log, and out again

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/onroad/signal_test.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late UIState st;
  late List<String> log;

  Future<void> open(WidgetTester tester, {Size size = const Size(1024, 600), bool start = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    log = [];
    final settings = AppSettings();
    await tester.pumpWidget(MaterialApp(
      home: ListenableBuilder(
        listenable: Listenable.merge([st, settings]),
        builder: (_, __) => AugmentedRoadView(uiState: st, settings: settings, onLog: log.add, onShareLog: () {}),
      ),
    ));
    await tester.longPressAt(Offset(size.width / 2, size.height / 2));
    await tester.pumpAndSettle();
    if (!start) return;
    await tester.ensureVisible(find.byKey(const ValueKey('signalTestButton')));
    await tester.tap(find.byKey(const ValueKey('signalTestButton')));
    await tester.pumpAndSettle();
  }

  Future<void> nextStep(WidgetTester tester, int step) async {
    await tester.pump(Duration(seconds: signalTestSteps[step].$2));
    await tester.pump();
  }

  setUp(() => st = UIState()..isConnected = true);

  for (final size in const [Size(1920, 1080), Size(1024, 600), Size(800, 1700)]) {
    testWidgets('goes through every screen and back to the driving display, $size', (tester) async {
      await open(tester, size: size);
      expect(find.byKey(const ValueKey('signalTest')), findsOneWidget);
      for (var i = 1; i < signalTestSteps.length; i++) {
        await nextStep(tester, i - 1);
        expect(tester.takeException(), isNull);
        final screen = signalTestSteps[i].$1;
        expect(log.last, 'signal test ${i + 1}/${signalTestSteps.length}: ${screen.label}');
        const noCards = {SignalTestScreen.classic, SignalTestScreen.plain, SignalTestScreen.cardColor};
        expect(find.byKey(const ValueKey('detailsView')), noCards.contains(screen) ? findsNothing : findsOneWidget);
      }
      await nextStep(tester, signalTestSteps.length - 1);
      expect(log.last, 'signal test finished');
      expect(find.byKey(const ValueKey('signalTest')), findsNothing);
      expect(find.textContaining('Signal test finished'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 11));
    });
  }

  testWidgets('a tap stops it, and the settings are in the log', (tester) async {
    await open(tester);
    await tester.tapAt(const Offset(500, 300));
    await tester.pump();
    expect(find.byKey(const ValueKey('signalTest')), findsNothing);
    expect(log, containsAll(['settings opened', 'settings closed']));
    expect(log.last, 'signal test stopped');
  });

  testWidgets('ends when the truck moves, and is not offered then', (tester) async {
    await open(tester);
    st.vEgo = 3;
    st.notifyNow();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('signalTest')), findsNothing);
    expect(log.last, 'signal test stopped: the truck is moving');
    await open(tester, start: false);
    expect(find.byKey(const ValueKey('shareLog')), findsOneWidget);
    expect(find.byKey(const ValueKey('signalTestButton')), findsNothing);
  });
}
