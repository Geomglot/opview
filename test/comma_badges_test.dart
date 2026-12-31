import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/common/app_clock.dart';
import 'package:opview/selfdrive/ui/onroad/comma_badges.dart';
import 'package:opview/selfdrive/ui/onroad/exp_button.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';

import 'golden/mock_ui_state.dart';

/// a Rivian on km/h with Speed Limit Assist, cruise set to 80 and engaged
UIState _state({int mode = 3, bool paused = false, bool timer = false, int flags = 2}) => UIState()
  ..applyOpviewParams({
    'IsMetric': true, 'SpeedLimitMode': mode, 'CarBrand': 'rivian', 'CarFlags': flags,
    'SpeedLimitAssistPaused': paused, 'StandstillTimer': timer,
  })
  ..applySelfdriveState({'enabled': true, 'state': 'enabled'})
  ..applyCarState({'vEgo': 20.0, 'vCruiseCluster': 80.0});

Map<String, dynamic> _plan({bool active = true, double target = 60 / 3.6, String source = 'speedLimitAssist',
        Map<String, dynamic> smart = const {}, Map<String, dynamic> alerts = const {}, bool? legacy = false}) => {
      'speedLimit': {
        'resolver': {'speedLimit': 60 / 3.6, 'speedLimitLast': 60 / 3.6, 'speedLimitValid': true, 'speedLimitLastValid': true},
        'assist': {'state': active ? 'active' : 'inactive', 'active': active, 'vTarget': target},
      },
      'longitudinalPlanSource': source,
      'smartCruiseControl': smart,
      'e2eAlerts': alerts,
      if (legacy != null) 'modelSpeedOff': legacy,
    };

Future<void> _pump(WidgetTester tester, Widget child, {Size size = const Size(2160, 1080)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
}

Color? _textColor(WidgetTester tester, String text) => tester.widget<Text>(find.text(text)).style?.color;

void main() {
  final realClock = appNow;
  tearDown(() => appNow = realClock);

  group('ADJUSTED box', () {
    test('below the set speed, whatever the planner follows', () {
      expect((_state()..applyLongitudinalPlanSP(_plan(source: 'cruise'))).adjustedSpeed, closeTo(60, 0.01));
    });
    test('above the set speed only while the limit is followed', () {
      expect((_state()..applyLongitudinalPlanSP(_plan(target: 90 / 3.6))).adjustedSpeed, closeTo(90, 0.01));
      expect((_state()..applyLongitudinalPlanSP(_plan(target: 90 / 3.6, source: 'cruise'))).adjustedSpeed, isNull);
    });
    test('hidden at the set speed, with assist off, without cruise, and from an older comma', () {
      expect((_state()..applyLongitudinalPlanSP(_plan(target: 80 / 3.6))).adjustedSpeed, isNull);
      expect((_state()..applyLongitudinalPlanSP(_plan(active: false))).adjustedSpeed, isNull);
      expect((_state()..applyCarState({'vCruiseCluster': 255.0})..applyLongitudinalPlanSP(_plan())).adjustedSpeed, isNull);
      expect((_state()..applyLongitudinalPlanSP({'speedLimit': {'assist': {'state': 'active'}}})).adjustedSpeed, isNull);
    });
    test('in mph', () {
      final st = _state()..isMetric = false..applyLongitudinalPlanSP(_plan(target: 35 / 2.23694));
      expect(st.adjustedSpeed, closeTo(35, 0.01));
    });
  });

  group('MAX box', () {
    testWidgets('green under Speed Limit Assist, grey while the driver overrides, blue for Legacy (Chill)', (tester) async {
      final st = _state()..applyLongitudinalPlanSP(_plan());
      await _pump(tester, HudRenderer(uiState: st, scale: 1));
      expect(_textColor(tester, '80'), badgeGreen);
      expect(find.text('ADJUSTED'), findsOneWidget);

      st.applyCarControl({'cruiseControl': {'override': true}});
      await _pump(tester, HudRenderer(uiState: st, scale: 1));
      expect(_textColor(tester, '80'), HudColors.override_);
      expect(_textColor(tester, 'MAX'), HudColors.override_);

      st.applyCarControl({});
      st.applyLongitudinalPlanSP(_plan(legacy: true));
      await _pump(tester, HudRenderer(uiState: st, scale: 1));
      expect(_textColor(tester, '80'), HudColors.modelOff);
      expect(_textColor(tester, 'MAX'), HudColors.engaged);
    });
  });

  group('SLA badge', () {
    testWidgets('green in Assist mode, amber when paused, absent in the other modes', (tester) async {
      Color? color() => tester.widget<CommaBadge>(find.byKey(const ValueKey('slaBadge'))).color;
      await _pump(tester, HudRenderer(uiState: _state()..applyLongitudinalPlanSP(_plan()), scale: 1));
      expect(find.text('SLA'), findsOneWidget);
      expect(color(), badgeGreen);
      await _pump(tester, HudRenderer(uiState: _state(paused: true)..applyLongitudinalPlanSP(_plan()), scale: 1));
      expect(find.text('SLA OFF'), findsOneWidget);
      expect(color(), badgeAmber);
      await _pump(tester, HudRenderer(uiState: _state(mode: 2)..applyLongitudinalPlanSP(_plan()), scale: 1));
      expect(find.byKey(const ValueKey('slaBadge')), findsNothing);
    });
  });

  group('curve slowing badges', () {
    const all = {
      'vision': {'enabled': true, 'active': false},
      'map': {'enabled': true, 'active': false},
      'curve': {'enabled': true, 'active': false, 'governorActive': true},
    };
    testWidgets('stack upwards on a wide screen, and clear of the sign and speed on a narrow one', (tester) async {
      final st = _state()..applyLongitudinalPlanSP(_plan(smart: all));
      expect(st.curveActive, isTrue);
      await _pump(tester, HudRenderer(uiState: st, scale: 1));
      expect(tester.getCenter(find.text('SCC-V')).dy, greaterThan(tester.getCenter(find.text('SCC-M')).dy));
      expect(tester.getCenter(find.text('SCC-M')).dy, greaterThan(tester.getCenter(find.text('CURVE')).dy));

      await _pump(tester, HudRenderer(uiState: st, scale: 1), size: const Size(1440, 1080));
      final unit = tester.getRect(find.text('km/h'));
      final sla = tester.getRect(find.byKey(const ValueKey('slaBadge')));
      for (final name in ['SCC-V', 'SCC-M', 'CURVE']) {
        final badge = tester.getRect(find.byKey(ValueKey('badge$name')));
        expect(badge.top, greaterThanOrEqualTo(unit.bottom));
        expect(badge.overlaps(sla), isFalse);
      }
    });
    testWidgets('only the ones turned on', (tester) async {
      final st = _state()..applyLongitudinalPlanSP(_plan(smart: {'map': {'enabled': true, 'active': false}}));
      await _pump(tester, HudRenderer(uiState: st, scale: 1));
      expect(find.text('SCC-M'), findsOneWidget);
      expect(find.text('SCC-V'), findsNothing);
    });
  });

  group('circle', () {
    var now = DateTime(2026, 1, 1);
    Future<void> show(WidgetTester tester, UIState st) => _pump(tester, CircularAlert(uiState: st, scale: 1));

    testWidgets('a one-message green light stays three seconds', (tester) async {
      now = DateTime(2026, 1, 1);
      appNow = () => now;
      final st = _state()
        ..applyLongitudinalPlanSP(_plan(alerts: {'greenLightAlert': true}))
        ..applyLongitudinalPlanSP(_plan(alerts: {'greenLightAlert': false}));
      now = now.add(const Duration(milliseconds: 2900));
      await show(tester, st);
      expect(find.text('GREEN\nLIGHT'), findsOneWidget);
      now = now.add(const Duration(milliseconds: 200));
      await show(tester, st);
      expect(find.byKey(const ValueKey('circularAlert')), findsNothing);
    });

    testWidgets('gives way to a normal alert', (tester) async {
      now = DateTime(2026, 1, 1);
      appNow = () => now;
      final st = _state()..applyLongitudinalPlanSP(_plan(alerts: {'leadDepartAlert': true}));
      await show(tester, st);
      expect(find.text('LEAD VEHICLE\nDEPARTING'), findsOneWidget);
      st.alertSize = 1;
      await show(tester, st);
      expect(find.byKey(const ValueKey('circularAlert')), findsNothing);
    });

    testWidgets('stopped timer follows its setting and restarts at each stop', (tester) async {
      now = DateTime(2026, 1, 1);
      appNow = () => now;
      final st = _state(timer: true)..applyCarState({'standstill': true});
      now = now.add(const Duration(seconds: 65));
      st.applyCarState({'standstill': true});
      await show(tester, st);
      expect(find.text('1:05'), findsOneWidget);
      st..applyCarState({'standstill': false})..applyCarState({'standstill': true});
      expect(st.stoppedFor(now), Duration.zero);
      st.stoppedTimer = false;
      await show(tester, st);
      expect(find.byKey(const ValueKey('circularAlert')), findsNothing);
    });
  });

  group('wheel', () {
    Finder wheel() => find.byKey(const ValueKey('steeringModeWheel'));
    testWidgets('on GV and AP only for a Rivian that can steer by angle', (tester) async {
      await _pump(tester, Stack(children: [ExpButton(uiState: _state()..applyLongitudinalPlanSP(_plan()), scale: 1)]));
      expect(wheel(), findsOneWidget);
      await _pump(tester, Stack(children: [ExpButton(uiState: _state(flags: 0)..applyLongitudinalPlanSP(_plan()), scale: 1)]));
      expect(wheel(), findsNothing);
      expect(find.byType(Image), findsNothing);
    });
    testWidgets('older branches keep the Experimental mode button', (tester) async {
      await _pump(tester, Stack(children: [ExpButton(uiState: _state()..applyLongitudinalPlanSP(_plan(legacy: null)), scale: 1)]));
      expect(wheel(), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });
  });

  group('path colour', () {
    test('by planned acceleration when openpilot controls the speed, never grey, on GV and AP', () {
      final st = _state()..applyLongitudinalPlan({'allowThrottle': false});  // the field those branches stopped filling in
      st.applyOpviewParams({'OpenpilotLongitudinalControl': true});
      expect(st.pathShowsAcceleration, isTrue);
      st.applyOpviewParams({'OpenpilotLongitudinalControl': false});
      expect(st.pathShowsAcceleration, isFalse);
      for (var i = 0; i < 40; i++) {
        st.applyModelV2({});
      }
      expect(st.throttleBlend, closeTo(1, 0.01));
    });
    test('older branches follow Experimental mode and the throttle', () {
      final st = _state()..applyLongitudinalPlan({'allowThrottle': false});
      expect(st.pathShowsAcceleration, isFalse);
      for (var i = 0; i < 40; i++) {
        st.applyModelV2({});
      }
      expect(st.throttleBlend, closeTo(0, 0.01));
      st.applySelfdriveState({'experimentalMode': true});
      expect(st.pathShowsAcceleration, isTrue);
    });
  });

  testWidgets('the acceleration colours fade towards the horizon, as on the comma', (tester) async {
    final st = createMockUIState(leadDRel: 0)..openpilotLongitudinal = true;
    st.accelerationX = List.filled(33, 1.0);
    const box = Rect.fromLTWH(0, 0, 400, 400);
    final painter = ModelRendererPainter(
      state: st,
      // straight ahead: x forward, y right, z down onto a 400 px square with the horizon half way up
      carSpaceTransform: const [[200, 200, 0], [200, 0, 200], [1, 0, 0]],
      contentRect: box,
    );
    final alphas = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      for (final i in [0, 1, 2, 3]) {
        st.laneLineProbs[i] = 0;
      }
      st.roadEdgeStds = [1, 1];
      painter.paint(Canvas(recorder), box.size);
      final image = await recorder.endRecording().toImage(400, 400);
      final bytes = (await image.toByteData())!;
      int alphaAt(int y) => [for (var x = 0; x < 400; x++) bytes.getUint8((y * 400 + x) * 4 + 3)].reduce(max);
      return (alphaAt(275), alphaAt(240), alphaAt(215));
    });
    final (near, middle, far) = alphas!;
    expect(near, closeTo(0.4 * 255, 3));  // full strength for the lowest 3/8 of the view
    expect(middle, closeTo(95, 4));  // 0.4 of the way up the view, not half way up the path
    expect(far, lessThan(middle));
    expect(far, greaterThan(0.2 * 255));  // the horizon is only part way through the fade
  });

  group('Blendful centre line', () {
    UIState lanes(Map<String, dynamic> blendful, {List<double> stds = const [1, 0.1, 0.1, 1]}) {
      final st = _state()..laneLineStds = stds;
      st.laneLineY[1] = [-2.0, -2.0];
      st.laneLineY[2] = [1.6, 1.6];
      CerealAdapter().apply(st, '{"type":"modelDataV2SP","data":{${blendful.entries.map((e) => '"${e.key}":${e.value}').join(',')}}}');
      return st;
    }

    test('halfway between two trusted lines', () {
      final c = blendfulCenter(lanes({'blendfulTrust': 0.9, 'blendfulLeftProb': 0.9, 'blendfulRightProb': 0.9}));
      expect(c, hasLength(2));
      expect(c.first, closeTo(-0.2, 1e-6));
    });
    test('half a lane from the only line it trusts', () {
      final c = blendfulCenter(lanes({
        'blendfulTrust': 0.5, 'blendfulLeftProb': 0.9, 'blendfulRightProb': 0.0, 'blendfulLaneWidth': 3.4,
      }));
      expect(c.first, closeTo(-0.3, 0.01));
    });
    test('fades out from where it was, and is empty with nothing sent', () {
      final st = lanes({'blendfulTrust': 0.9, 'blendfulLeftProb': 0.9, 'blendfulRightProb': 0.9});
      final before = st.blendfulFade;
      st.applyModelDataV2SP({'blendfulTrust': 0.0});
      expect(st.blendfulFade, lessThan(before));
      expect(blendfulCenter(st), isNotEmpty);
      expect(blendfulCenter(UIState()), isEmpty);
    });
  });
}
