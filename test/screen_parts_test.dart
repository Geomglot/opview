// choosing the parts of the comma's screen: the picture, and that every part follows its choice

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/onroad/comma_badges.dart';
import 'package:opview/selfdrive/ui/onroad/exp_button.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/speed_source.dart';
import 'package:opview/selfdrive/ui/settings/screen_parts.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'golden/mock_ui_state.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void screen(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// a comma with all its optional parts off, and something for every part to show
  UIState comma({bool on = false}) => createMockUIState()
    ..applyOpviewParams({
      'IsMetric': true, 'HideVEgoUI': !on, 'DevUIInfo': on ? 3 : 0, 'ChevronInfo': on ? 4 : 0, 'RocketFuel': on, 'RainbowMode': on,
      'GpsBadgeEnabled': on, 'TrueVEgoUI': true, 'ShowTurnSignals': on, 'BlindSpot': on, 'RoadNameToggle': on,
    })
    ..applyLongitudinalPlanSP({'smartCruiseControl': {'vision': {'enabled': true}}})
    ..applyDriverStateV2({'leftDriverData': {'faceOrientation': [0.1, 0.1, 0.0]}})
    ..roadName = 'Main Street'
    ..leftBlinker = true
    ..latActive = true;

  Finder painted(bool Function(CustomPainter?) test) => find.byWidgetPredicate((w) => w is CustomPaint && test(w.painter));
  final drawnBy = <ScreenPart, Finder>{
    ScreenPart.maxSpeed: find.text('MAX'),
    ScreenPart.speed: find.descendant(of: find.byType(HudRenderer), matching: find.text('km/h')),
    ScreenPart.roadName: find.text('Main Street'),
    ScreenPart.wheel: find.byType(ExpButton),
    ScreenPart.curveBadges: find.byKey(const ValueKey('badgeSCC-V')),
    ScreenPart.signals: find.byWidgetPredicate((w) => w is Image && '${w.image}'.contains('turn_signal')),
    ScreenPart.developerColumn: find.byKey(const ValueKey('developerColumn')),
    ScreenPart.developerBar: find.byKey(const ValueKey('developerBar')),
    ScreenPart.driverFace: find.byKey(const ValueKey('driverFace')),
    ScreenPart.accelerationBar: painted((p) => p is AccelerationBarPainter),
  };

  for (final commaOn in [true, false]) {
    for (final MapEntry(key: part, value: finder) in drawnBy.entries) {
      testWidgets('${part.name} can be shown and hidden with the comma\'s own parts ${commaOn ? 'on' : 'off'}', (tester) async {
        screen(tester, const Size(2160, 1080));
        for (final on in [true, false]) {
          final settings = AppSettings()..parts = {part: on};
          await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: comma(on: commaOn), settings: settings)));
          expect(finder, on ? findsWidgets : findsNothing);
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  test('the lead figures: as the comma has them, or all where only the app has them on', () {
    final st = comma()..vEgo = 20;
    expect(leadFigureLines(st, 40, 0), isEmpty);
    st.partChoices = {ScreenPart.leadFigures: true};
    expect(leadFigureLines(st, 40, 0), hasLength(3));
    st.chevronInfo = 1;
    expect(leadFigureLines(st, 40, 0), ['40 m']);
    st.partChoices = {ScreenPart.leadFigures: false};
    expect(leadFigureLines(st, 40, 0), isEmpty);
  });

  test('the GPS/WHEEL badge can be turned on here while it is off on the comma', () {
    final st = comma();
    st.applyCarState({'vEgo': 20.0});
    expect(st.gpsBadge.source, SpeedSource.none);
    st.partChoices = {ScreenPart.speedSource: true};
    st.applyCarState({'vEgo': 20.0});
    expect(st.gpsBadge.source, SpeedSource.wheelNoGps);
  });

  test('every part is in the picture once, and no two overlap', () {
    final parts = ScreenPartsPicture.spots.map((s) => s.$1).toList();
    expect(parts.whereType<ScreenPart>().toSet(), ScreenPart.values.toSet());
    expect(parts.length, ScreenPart.values.length + 1);
    final rects = [for (final s in ScreenPartsPicture.spots) s.$3];
    for (var i = 0; i < rects.length; i++) {
      expect((Offset.zero & ScreenPartsPicture.size).intersect(rects[i]), rects[i]);
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), isFalse, reason: '${ScreenPartsPicture.spots[i].$2} and ${ScreenPartsPicture.spots[j].$2}');
      }
    }
  });

  group('the picture', () {
    Future<AppSettings> open(WidgetTester tester, UIState? st, {Size size = const Size(1920, 1080)}) async {
      screen(tester, size);
      final settings = AppSettings();
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) => TextButton(onPressed: () => showScreenPartsDialog(context, settings, comma: st), child: const Text('open'))),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return settings;
    }

    Future<void> tap(WidgetTester tester, String part) async {
      await tester.tap(find.byKey(ValueKey('part_$part')));
      await tester.pump();
    }

    for (final size in const [Size(1920, 1080), Size(1024, 600), Size(800, 1280), Size(1400, 700)]) {
      testWidgets('fits ${size.width.round()} x ${size.height.round()}', (tester) async {
        await open(tester, comma(), size: size);
        expect(tester.takeException(), isNull);
        final box = tester.getRect(find.byKey(const ValueKey('screenPartsPicture')));
        expect((Offset.zero & size).intersect(box), box);
      });
    }

    testWidgets('a tap turns a part the other way from the comma, and a second follows the comma again', (tester) async {
      final settings = await open(tester, comma());
      await tap(tester, 'path');
      expect(settings.parts, {ScreenPart.path: true}, reason: 'off on the comma, on here');
      await tap(tester, 'wheel');
      expect(settings.parts, {ScreenPart.path: true, ScreenPart.wheel: false});
      await tap(tester, 'path');
      expect(settings.parts, {ScreenPart.wheel: false});
      await tester.tap(find.byKey(const ValueKey('partsReset')));
      await tester.pump();
      expect(settings.parts, isEmpty);
    });

    testWidgets('before the comma is known, taps go through on, off and following it', (tester) async {
      final settings = await open(tester, null);
      await tap(tester, 'path');
      expect(settings.parts, {ScreenPart.path: true});
      await tap(tester, 'path');
      expect(settings.parts, {ScreenPart.path: false});
      await tap(tester, 'path');
      expect(settings.parts, isEmpty);
    });

    testWidgets('the limit and the bottom bar keep their own settings', (tester) async {
      final settings = await open(tester, comma());
      await tap(tester, 'speedLimit');
      expect(settings.speedLimitDisplay, SpeedLimitDisplay.off);
      await tap(tester, 'bottomBar');
      expect(settings.bottomBar, BottomBar.torque);
      expect(settings.parts, isEmpty);
    });
  });
}
