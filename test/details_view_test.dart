// the Details view: small camera, data cards, and the driving model in use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/pip_layout.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'golden/mock_ui_state.dart';

void main() {
  Future<void> show(WidgetTester tester, UIState st, {Size size = const Size(1920, 1080)}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: AugmentedRoadView(uiState: st, settings: AppSettings()..layout = OnroadLayout.details),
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
    for (final card in ['STEERING', 'LONGITUDINAL', 'LEAD', 'DRIVER & ROAD']) {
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

  testWidgets('an alert covers the whole width, not only the small camera, and shows once', (tester) async {
    await show(tester, createMockUIState(alertText1: 'TAKE CONTROL', alertText2: 'now', alertSize: 2, alertStatus: 2));
    expect(find.text('TAKE CONTROL'), findsOneWidget);
    expect(tester.getCenter(find.text('TAKE CONTROL')).dx, closeTo(960, 2));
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
