// the Detailed view: small camera, data cards, and the driving model in use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart';
import 'package:opview/selfdrive/ui/details/rv.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/onroad/developer_ui.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/pip_layout.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'golden/mock_ui_state.dart';

void main() {
  Future<void> show(WidgetTester tester, UIState st, {Size size = const Size(1920, 1080), OnroadLayout layout = OnroadLayout.detailed}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: AugmentedRoadView(uiState: st, settings: AppSettings()..layout = layout),
    ));
  }

  String? model(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('detailsModel'))).data;

  for (final size in const [Size(2160, 1080), Size(1920, 1080), Size(1024, 600), Size(2400, 1000), Size(1280, 800), Size(800, 1700)]) {
    testWidgets('fits a ${size.width.round()} x ${size.height.round()} screen, with the camera smaller', (tester) async {
      await show(tester, createMockUIState(), size: size);
      expect(tester.takeException(), isNull);
      final camera = tester.getSize(find.byKey(const ValueKey('detailsCamera')));
      expect(camera.width / camera.height, closeTo(2, 0.02));
      expect(camera.width * camera.height, lessThan(0.3 * size.width * size.height));
      expect(find.byKey(const ValueKey('detailsCard_STEERING')), findsOneWidget);
    });
  }

  testWidgets('shows every card and both graphs on a head unit', (tester) async {
    await show(tester, createMockUIState());
    for (final card in ['STEERING', 'SPEED LIMIT', 'LONGITUDINAL', 'LEAD', 'DRIVER & ROAD']) {
      expect(find.byKey(ValueKey('detailsCard_$card')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('detailsTrace_LAT ACCEL · 10 s')), findsOneWidget);
    expect(find.byKey(const ValueKey('detailsTrace_ACCEL · 10 s')), findsOneWidget);
    expect(find.byKey(const ValueKey('detailsGapBar')), findsOneWidget);
  });

  testWidgets('the small camera is the 3X screen, not the floating window', (tester) async {
    await show(tester, createMockUIState());
    final camera = find.byKey(const ValueKey('detailsCamera'));
    expect(find.descendant(of: camera, matching: find.byType(HudRenderer)), findsOneWidget);
    expect(find.descendant(of: camera, matching: find.byType(PipLayout)), findsNothing);
  });

  for (final size in const [Size(1920, 1080), Size(1024, 600), Size(2400, 1000), Size(800, 1700)]) {
    testWidgets('the Driver card has the confidence, in the ball\'s colours, at ${size.width.round()} wide', (tester) async {
      for (final (status, confidence, text, color) in [
        (UIStatus.engaged, 0.9, '90%', Rv.accent), (UIStatus.engaged, 0.4, '40%', Rv.orange), (UIStatus.engaged, 0.1, '10%', Rv.red),
        (UIStatus.disengaged, 0.9, '\u2013', Rv.text),
      ]) {
        final st = createMockUIState()
          ..status = status
          ..confidenceSeen = true
          ..confidenceFiltered = confidence;
        await tester.pumpWidget(const SizedBox());
        await show(tester, st, size: size);
        final card = find.byKey(const ValueKey('detailsCard_DRIVER & ROAD'));
        if (size.height > size.width) await tester.scrollUntilVisible(card, 200, scrollable: find.byType(Scrollable).last);
        expect(find.descendant(of: card, matching: find.text('Curvature')), findsOneWidget);
        final label = find.text('Confidence');
        expect(label, findsOneWidget);
        final row = find.ancestor(of: label, matching: find.byType(Row)).first;
        final value = tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text))).last;
        expect(value.data, text);
        expect(value.style!.color, color);
        expect(tester.takeException(), isNull);
      }
    });
  }

  UIState following() => UIState()
    ..isConnected = true
    ..applyOpviewParams({'IsMetric': true, 'DevUIInfo': 3})
    ..applyCarState({'vEgo': 20.0, 'steeringAngleDeg': 2.5})
    ..applyControlsState({'curvature': 0.002, 'lateralControlState': {'torqueState': {'saturated': false}}})
    ..applyRadarState({'leadOne': {'present': true, 'dRel': 40.0, 'vRel': -5.0, 'yRel': 0.0}})
    ..applyLateralTorqueParameters({'valid': true, 'frictionCoefficientFiltered': 0.0712, 'latAccelFactorFiltered': 2.8})
    ..applyGps({'altitude': 226.3, 'bearingDeg': 45.0}, external: false, valid: true);

  for (final size in const [Size(1920, 1080), Size(1024, 600), Size(2400, 1000), Size(800, 1700)]) {
    testWidgets('the cards have the developer figures, so the small camera does not, at ${size.width.round()} wide', (tester) async {
      // openpilot is off: the 3X shows them then too
      await show(tester, following(), size: size);
      expect(find.byType(DeveloperUi), findsNothing);
      final cards = find.byType(DetailsView);
      for (final figure in ['2.5\u00B0', '\u2013 / 0.80', '0.071', '2.80', 'NE 45\u00B0', '226 m']) {
        expect(find.descendant(of: cards, matching: find.text(figure)), findsOneWidget, reason: figure);
      }
      await tester.scrollUntilVisible(find.byKey(const ValueKey('detailsCard_LEAD')), 200, scrollable: find.byType(Scrollable).last)
          .catchError((_) {}); // only the upright layout scrolls
      for (final figure in ['40', '54 km/h']) {
        expect(find.descendant(of: find.byKey(const ValueKey('detailsCard_LEAD')), matching: find.text(figure)), findsOneWidget, reason: figure);
      }
    });
  }

  testWidgets('the speed limit card: the limit, where it is from, and the speed Assist is holding', (tester) async {
    final st = following()
      ..applyOpviewParams({'IsMetric': true, 'SpeedLimitMode': 3})
      ..applyLongitudinalPlanSP({
        'speedLimit': {
          'resolver': {'speedLimit': 40 / 3.6, 'speedLimitLast': 40 / 3.6, 'speedLimitFinalLast': 42 / 3.6, 'speedLimitOffset': 2 / 3.6,
            'speedLimitValid': true, 'speedLimitLastValid': true, 'source': 'map'},
          'assist': {'state': 'active', 'active': true, 'vTarget': 42 / 3.6},
        },
      });
    final card = find.byKey(const ValueKey('detailsCard_SPEED LIMIT'));
    Finder on(String text) => find.descendant(of: card, matching: find.text(text));
    await show(tester, st);
    for (final text in ['40', '42', '+2', 'map', 'holding', 'SLA']) {
      expect(on(text), findsOneWidget, reason: text);
    }
    st
      ..slaPaused = true
      ..slaActive = false
      ..speedLimitAheadValid = true
      ..speedLimitAhead = 60 / 3.6
      ..speedLimitAheadDistance = 190;
    for (var i = 0; i < 4; i++) {
      st.notifyNow(); // the cards redraw on every fourth update
    }
    await show(tester, st);
    expect(on('60 in 190 m'), findsOneWidget);
    expect(on('SLA OFF'), findsOneWidget);
    expect(on('42'), findsNothing);
  });

  testWidgets('a car that steers by angle gets its own figures', (tester) async {
    await show(tester, following()
      ..applyCarState({'steeringTorqueEps': -3.25})
      ..applyCarControl({'latActive': true})
      ..applyControlsState({'lateralControlState': {'angleState': {'steeringAngleDesiredDeg': 7.5}}}));
    expect(find.text('Truck torque'), findsOneWidget);
    expect(find.text('7.5\u00B0'), findsOneWidget);
    expect(find.text('Friction'), findsNothing);
  });

  testWidgets('the full screen still shows the developer figures', (tester) async {
    await show(tester, following(), layout: OnroadLayout.classic);
    expect(find.byKey(const ValueKey('developerColumn')), findsOneWidget);
    expect(find.byKey(const ValueKey('developerBar')), findsOneWidget);
  });

  testWidgets('names the driving model, and marks the big one', (tester) async {
    final st = createMockUIState()..applyOpviewParams({'ModelName': 'Small One', 'BigModelName': 'Big One'});
    await show(tester, st);
    expect(model(tester), 'Small One');
    expect(find.byKey(const ValueKey('detailsBigModel')), findsNothing);
    st.bigModelDriving = true;
    await show(tester, st);
    expect(model(tester), 'Big One');
    expect(find.byKey(const ValueKey('detailsBigModel')), findsOneWidget);
  });

  testWidgets('a comma that does not name the model shows a dash', (tester) async {
    await show(tester, createMockUIState());
    expect(model(tester), '–');
  });

  for (final size in const [Size(1920, 1080), Size(1024, 600), Size(800, 1700)]) {
    testWidgets('a small or mid alert is on the small camera, clear of the cards, at ${size.width.round()} wide', (tester) async {
      for (final alertSize in [1, 2]) {
        await show(tester, createMockUIState(alertText1: 'Turning Right', alertText2: 'now', alertSize: alertSize), size: size);
        expect(find.text('Turning Right'), findsOneWidget);
        final banner = tester.getRect(find.ancestor(of: find.text('Turning Right'), matching: find.byType(Container)).first);
        final camera = tester.getRect(find.byKey(const ValueKey('detailsCamera')));
        expect(camera.contains(banner.topLeft) && camera.contains(banner.bottomRight), isTrue);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('a full alert covers the whole screen, and shows once', (tester) async {
    await show(tester, createMockUIState(alertText1: 'TAKE CONTROL IMMEDIATELY', alertText2: 'now', alertSize: 3, alertStatus: 2));
    final text = find.text('TAKE CONTROL IMMEDIATELY');
    expect(text, findsOneWidget);
    expect(tester.getSize(find.ancestor(of: text, matching: find.byType(Container)).first), const Size(1920, 1080));
  });

  test('sizes follow the smaller side of the screen', () {
    expect(detailsScale(const Size(960, 600)), 1);
    expect(detailsScale(const Size(1920, 1080)), 1.8);
  });

  group('target steering angle', () {
    UIState steering({required double torque, double? sent, double control = 0}) => UIState()
      ..applyOpviewParams({'CarBrand': 'rivian', 'CarFlags': 2})
      ..applyCarControl({'latActive': true, 'actuators': {'steeringAngleDeg': control}})
      ..applyCarOutput({'actuatorsOutput': {'torque': torque, 'torqueOutputCan': torque, if (sent != null) 'steeringAngleDeg': sent}});

    test('GV and AP: the angle sent to the truck, while steering by angle', () {
      expect(steering(torque: 0, sent: 5.9).targetAngle, 5.9);
      expect(steering(torque: 0.3, sent: 5.9).targetAngle, isNull);
    });
    test('a comma that sends neither gets no made-up 0', () => expect(steering(torque: 0).targetAngle, isNull));
    test('older branches: the angle in carControl', () => expect(steering(torque: 0, control: 3.5).targetAngle, 3.5));
    test('nothing while not steering', () {
      expect((steering(torque: 0, sent: 5.9)..applyCarControl({'latActive': false})).targetAngle, isNull);
    });
  });
}
