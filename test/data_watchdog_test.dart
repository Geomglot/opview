// telemetry watchdog: flags a stalled data channel, then rebuilds the session

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/data_watchdog.dart';

void main() {
  group('DataWatchdog', () {
    late DateTime now;
    late DataWatchdog w;
    void wait(int ms) => now = now.add(Duration(milliseconds: ms));

    setUp(() {
      now = DateTime(2026, 10, 10, 20);
      w = DataWatchdog(now: () => now);
      w.connected();
    });

    WatchdogAction check({bool video = true}) => w.check(videoPlaying: video);

    /// half-second checks until the session is rebuilt; how long that took
    int msToRestart({bool video = true}) {
      var waited = 0;
      while (check(video: video) != WatchdogAction.restart) {
        wait(500);
        waited += 500;
      }
      return waited;
    }

    test('quiet while data flows', () {
      for (var i = 0; i < 20; i++) {
        wait(500);
        w.onData();
        expect(check(), WatchdogAction.none);
      }
      expect(w.stale, false);
    });

    test('flags stale after 1.5 s, once', () {
      w.onData();
      wait(1000);
      expect(check(), WatchdogAction.none);
      wait(600);
      expect(check(), WatchdogAction.stale);
      expect(w.stale, true);
      wait(500);
      expect(check(), WatchdogAction.none);  // already flagged
    });

    test('a stall gets 12 s to recover while the video plays, 6 s when it has stopped too', () {
      w.onData();
      expect(msToRestart(), 12000);
      w.connected();
      w.onData();
      expect(msToRestart(video: false), 6000);
    });

    test('a new session gets 15 s to bring its first data, then longer after two that did not', () {
      final gaps = <int>[];
      for (var i = 0; i < 4; i++) {
        gaps.add(msToRestart(video: false));
        w.connected();
      }
      expect(gaps, [15000, 15000, 30000, 30000]);
    });

    test('data coming back clears the flag and the backoff', () {
      wait(15000);
      expect(check(), WatchdogAction.restart);
      expect(w.restarts, 1);
      w.connected();
      expect(w.onData(), true);  // ends a stale spell
      expect(w.stale, false);
      expect(w.restarts, 0);
      expect(w.onData(), false);
    });
  });

  testWidgets('the tag shows only while connected and stale', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = UIState()..isConnected = true;
    for (final layout in OnroadLayout.values) {
      final settings = AppSettings()..layout = layout;
      state.dataStale = false;
      await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: state, settings: settings)));
      expect(find.byKey(const ValueKey('dataPausedTag')), findsNothing);
      state.dataStale = true;
      await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: state, settings: settings)));
      expect(find.byKey(const ValueKey('dataPausedTag')), findsOneWidget, reason: '$layout');
      expect(tester.takeException(), isNull);
    }
  });
}
