// what the comma 3X's screen draws beyond the badges: developer figures, the driver's face, lead figures, the GPS/WHEEL
// badge, the acceleration bar and the path's width

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/comma_badges.dart';
import 'package:opview/selfdrive/ui/onroad/developer_ui.dart';
import 'package:opview/selfdrive/ui/onroad/driver_face.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/speed_source.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';

UIState following() => UIState()
  ..applyOpviewParams({'IsMetric': true, 'DevUIInfo': 3, 'ChevronInfo': 4, 'OpenpilotLongitudinalControl': true})
  ..applyCarState({'vEgo': 20.0, 'aEgo': -0.04, 'steeringAngleDeg': 2.5})
  ..applyControlsState({'curvature': 0.002, 'desiredCurvature': 0.001, 'lateralControlState': {'torqueState': {'saturated': false}}})
  ..applyRadarState({'leadOne': {'present': true, 'dRel': 40.0, 'vRel': -5.0, 'yRel': 0.0}})
  ..applyCarControl({'latActive': true});

String text(List<DeveloperFigure> figures) => figures.map((f) => '${f.label} ${f.value} ${f.unit}'.trim()).join(', ');

void main() {
  group('developer figures', () {
    test('the column', () {
      final st = following();
      expect(text(developerColumn(st)),
          'REL DIST 40 m, REL SPEED -18 km/h, REAL STEER 2.5\u00B0, DESIRED L.A. 0.40 m/s^2, ACTUAL L.A. 0.80 m/s^2');
      expect(developerColumn(st)[1].color, const Color(0xFFE62937)); // closing at over 10 mph
      expect(developerColumn(st)[2].color, const Color(0xFF00FF00)); // openpilot is steering
      st.applyOpviewParams({'IsMetric': false});
      expect(developerColumn(st)[1].value, '-11');
      expect(developerColumn(st)[1].unit, 'mph');
    });

    test('sideways acceleration leaves out what the road tilt gives', () {
      final st = following()..applyVehicleParameters({'roll': 0.02}, valid: true);
      expect(developerColumn(st).last.value, '0.60');
      st.applyVehicleParameters({'roll': 0.02}, valid: false);
      expect(developerColumn(st).last.value, '0.80');
    });

    test('without a lead or steering', () {
      final st = following()
        ..applyRadarState({'leadOne': {'present': false}})
        ..applyCarControl({'latActive': false});
      expect(developerColumn(st).map((f) => f.value), ['-', '-', '2.5\u00B0', '-', '0.80']);
    });

    test('the bar, with what the comma has learned in green', () {
      final st = following();
      expect(text(developerBar(st)), 'ACC. 0.0 m/s^2, L.S. 54 km/h');
      st.applyLateralTorqueParameters({'valid': true, 'frictionCoefficientFiltered': 0.0712, 'latAccelFactorFiltered': 2.8});
      expect(text(developerBar(st)), 'ACC. 0.0 m/s^2, L.S. 54 km/h, FRIC. 0.071, L.A.F. 2.800');
      expect(developerBar(st).last.color, const Color(0xFF00FF00));
      st.applyOpviewParams({'IsMetric': true, 'TorqueOverrideFriction': 0.1, 'TorqueOverrideLatAccelFactor': 2.5});
      expect(developerBar(st).last.value, '2.500');
      expect(developerBar(st).last.color, Colors.white);
      st.applyGps({'altitude': 226.34, 'bearingDeg': 45.0, 'speed': 20.0}, external: false, valid: true);
      expect(developerBar(st).last.value, '226.3');
    });

    test('an angle car shows its angles and the heading', () {
      final st = following()
        ..applyControlsState({'lateralControlState': {'angleState': {'steeringAngleDesiredDeg': 3.21}}})
        ..applyGps({'bearingDeg': 267.0}, external: false, valid: true);
      expect(developerColumn(st)[3].label, 'DESIRED STEER');
      expect(developerColumn(st)[3].value, '3.2\u00B0');
      expect(text(developerBar(st)), contains('B.D. W | 267\u00B0'));
      expect(formatBearing(null), 'OFF | -');
    });

    testWidgets('drawn where the comma is set to, and nowhere on an older branch', (tester) async {
      Future<void> show(UIState st, [Size size = const Size(2100, 1020)]) => tester.pumpWidget(MaterialApp(
          home: Center(child: SizedBox.fromSize(size: size, child: DeveloperUi(uiState: st, scale: 0.3)))));
      final column = find.byKey(const ValueKey('developerColumn')), bar = find.byKey(const ValueKey('developerBar'));
      for (final (setting, right, bottom) in [(0, 0, 0), (1, 0, 1), (2, 1, 0), (3, 1, 1)]) {
        await show(following()..applyOpviewParams({'DevUIInfo': setting}));
        expect(column, findsNWidgets(right));
        expect(bar, findsNWidgets(bottom));
      }
      await show(UIState()..applyOpviewParams({'IsMetric': true}));
      expect(column, findsNothing);
      expect(bar, findsNothing);
      await show(following(), const Size(200, 300)); // too narrow for the bar: it shrinks
      expect(tester.takeException(), isNull);
    });
  });

  group('GPS or WHEEL', () {
    final start = DateTime(2026);
    DateTime at(num seconds) => start.add(Duration(milliseconds: (seconds * 1000).round()));
    SpeedSourceTracker tracker() => SpeedSourceTracker()..applyParams({'GpsBadgeEnabled': true, 'GpsBadgeSpeedAccMax': 15, 'GpsBadgeMatchTol': 10, 'GpsBadgeDebounce': 15, 'GpsBadgeGpsHold': 50});

    test('needs the setting and the true speed', () {
      final t = tracker()..update(shown: 20, wheelSpeed: false, now: at(0));
      expect(t.source, SpeedSource.none);
      t.update(shown: 20, wheelSpeed: true, now: at(0));
      expect(t.source, SpeedSource.wheelNoGps);
      t..applyParams({})..update(shown: 20, wheelSpeed: true, now: at(1));
      expect(t.source, SpeedSource.none);
    });

    // one second is 20 updates
    void drive(SpeedSourceTracker t, num from, num to, double shown) {
      for (var i = (from * 20).round(); i < (to * 20).round(); i++) {
        t.update(shown: shown, wheelSpeed: true, now: at(i / 20));
      }
    }

    test('turns green only after agreeing for a moment, and holds through poor GPS', () {
      final t = tracker()..update(shown: 20, wheelSpeed: true, now: at(0));
      t.applyGps(speed: 20.1, speedAccuracy: 0.5, now: at(1));
      drive(t, 1, 2.45, 20);
      expect(t.source, SpeedSource.wheelNoGps);
      drive(t, 2.45, 2.5, 20);
      expect(t.source, SpeedSource.gps);
      t.applyGps(speed: 25, speedAccuracy: 9, now: at(3)); // too rough to count
      drive(t, 3, 6, 20);
      expect(t.source, SpeedSource.gps);
      drive(t, 6, 7.6, 20);
      expect(t.source, SpeedSource.wheelNoGps);
    });

    test('says WHEEL when they differ, and does not flicker at the edge', () {
      final t = tracker()..applyGps(speed: 20, speedAccuracy: 0.5, now: at(0));
      t.update(shown: 20, wheelSpeed: true, now: at(0));
      expect(t.source, SpeedSource.gps);
      drive(t, 0, 2, 20.4);
      expect(t.source, SpeedSource.gps); // 1.4 kph out: inside the 2 kph it takes to leave
      drive(t, 2, 3.5, 21);
      expect(t.source, SpeedSource.wheelDiffers);
    });

    testWidgets('sits beside the speed, which stays centred', (tester) async {
      final st = UIState()..applyOpviewParams({'IsMetric': false, 'TrueVEgoUI': true, 'GpsBadgeEnabled': true})..applyCarState({'vEgo': 20.0});
      Future<void> show() => tester.pumpWidget(MaterialApp(home: Scaffold(body: HudRenderer(uiState: st, scale: 0.3))));
      await show();
      expect(find.text('WHEEL'), findsOneWidget);
      expect(tester.getCenter(find.text('45')).dx, closeTo(400, 0.5));
      st.applyOpviewParams({'HideVEgoUI': true});
      await show();
      expect(find.text('45'), findsNothing);
    });
  });

  test('GPS: the better receiver wins, and its position is not needed', () {
    final st = UIState()
      ..applyGps({'altitude': 100.0, 'horizontalAccuracy': 2.0, 'bearingDeg': 10.0, 'bearingAccuracyDeg': 180.0}, external: true, valid: true)
      ..applyGps({'altitude': 50.0}, external: false, valid: true);
    expect(st.gpsAltitude, 100);
    expect(st.gpsBearing, isNull);
    st.applyGps({}, external: true, valid: false);
    expect(st.gpsSeen, isFalse);
    st.applyGps({'altitude': 50.0}, external: false, valid: true);
    expect(st.gpsAltitude, 50);
  });

  test('messages reach the state, with the valid flag', () {
    final st = UIState(), adapter = CerealAdapter();
    void send(String type, Map data, {bool valid = true}) =>
        adapter.apply(st, jsonEncode({'type': type, 'logMonoTime': 1, 'valid': valid, 'data': data}));
    send('vehicleParameters', {'roll': 0.03});
    expect(st.roadRoll, 0.03);
    send('vehicleParameters', {'roll': 0.03}, valid: false);
    expect(st.roadRoll, 0);
    send('lateralTorqueParameters', {'valid': true, 'frictionCoefficientFiltered': 0.1});
    expect(st.friction, 0.1);
    send('gpsLocation', {'altitude': 90.0});
    expect(st.gpsAltitude, 90);
    send('driverStateV2', {'leftDriverData': {'faceOrientation': [0.0, 0.5, 0.0]}});
    expect(st.driverFaceSeen, isTrue);
  });

  group('lead figures', () {
    test('as the comma is set', () {
      final st = following();
      expect(leadFigureLines(st, 40, -5), ['40 m', '54 km/h', '2.0 s']);
      expect(leadFigureLines(st..chevronInfo = 1, 40, -5), ['40 m']);
      expect(leadFigureLines(st..chevronInfo = 2, 40, -5), ['54 km/h']);
      expect(leadFigureLines(st..chevronInfo = 3, 40, -5), ['2.0 s']);
      expect(leadFigureLines(st..isMetric = false..chevronInfo = 4, 40, -5), ['131 ft', '34 mph', '2.0 s']);
      expect(leadFigureLines(st..vEgo = 0, 40, 0).last, '---');
    });
  });

  test('the path narrows while openpilot is not steering, only on branches whose screen does that', () {
    final st = UIState()..applyOpviewParams({'OpenpilotLongitudinalControl': true});
    void run() {
      for (var i = 0; i < 40; i++) {
        st.applyModelV2(<String, dynamic>{});
      }
    }
    run();
    expect(st.pathHalfWidth, closeTo(0.4, 0.001));
    st.applySelfdriveStateSP({'mads': {'state': 'enabled', 'enabled': true, 'available': true}});
    run();
    expect(st.pathHalfWidth, closeTo(0.9, 0.001));
    st..applySelfdriveStateSP({'mads': {'state': 'paused', 'enabled': true, 'available': true}})..applyOpviewParams({});
    run();
    expect(st.pathHalfWidth, closeTo(0.9, 0.001));
  });

  test('the acceleration bar grows with acceleration and never fills the side', () {
    expect(AccelerationBarPainter.extent(0), 0);
    expect(AccelerationBarPainter.extent(0.1), 0);
    expect(AccelerationBarPainter.extent(-1), closeTo(0.75, 1e-9));
    expect(AccelerationBarPainter.extent(50), lessThan(0.85));
  });

  test('the rainbow runs along the path with time', () {
    final (a, stops) = rainbowGradient(DateTime.fromMillisecondsSinceEpoch(0));
    final (b, _) = rainbowGradient(DateTime.fromMillisecondsSinceEpoch(1000));
    expect(a.length, stops.length);
    expect(a.first, isNot(b.first));
    expect(a.first.a, closeTo(0.8, 0.01));
    expect(a.last.a, closeTo(0.56, 0.01));
  });

  group("the driver's face", () {
    // worked out with the 3X's own driver_state.py: the points at 0, 8, 16 and 25 of the outline
    test('turns with the head as on the 3X, less as it fades', () {
      for (final (pose, fade, want) in [
        ([0.0, 0.5, 0.0], 0.0, [[-8.792, -49.559], [-29.723, 8.935], [0.55, 50.184], [32.111, -23.928]]),
        ([0.3, -0.4, 0.1], 0.0, [[-6.382, -46.513], [-32.195, 8.217], [13.248, 49.358], [28.605, -17.918]]),
        ([0.3, -0.4, 0.1], 0.5, [[-6.598, -50.363], [-33.763, 10.273], [9.113, 48.91], [34.709, -21.689]]),
      ]) {
        final got = driverFaceOutline(pose, fade);
        for (final (i, n) in [0, 8, 16, 25].indexed) {
          expect(got[n].dx, closeTo(want[i][0], 0.002));
          expect(got[n].dy, closeTo(want[i][1], 0.002));
        }
      }
    });

    testWidgets("is on the driver's side, above the developer bar, and gives way to an alert", (tester) async {
      final st = UIState()..applyDriverStateV2({'leftDriverData': {'faceOrientation': [0.0, 0.1, 0.0]}});
      Future<void> show() => tester.pumpWidget(MaterialApp(home: Stack(children: [DriverFace(uiState: st, scale: 0.5, lift: st.developerUiBottom ? developerBarLift : 0)])));
      final face = find.byKey(const ValueKey('driverFace'));
      await show();
      expect(tester.getRect(face), const Rect.fromLTWH(15, 600 - 15 - 96, 96, 96));
      st..developerUi = 1..driverOnRight = true;
      await show();
      expect(tester.getRect(face), const Rect.fromLTWH(800 - 15 - 96, 600 - 45 - 96, 96, 96));
      st.alertSize = 1;
      await show();
      expect(face, findsNothing);
    });
  });
}
