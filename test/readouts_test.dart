// what the driving views and picture-in-picture share: the data behind them, and how values are worded

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/common/app_clock.dart';
import 'package:opview/common/transformations.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/pip_layout.dart';
import 'package:opview/selfdrive/ui/onroad/readouts.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'golden/mock_ui_state.dart';

void main() {
  test('comma four pixel size fits its 536x240 screen inside any screen', () {
    expect(commaFourUnit(const Size(536, 240)), 1.0);
    // wide screens are limited by height, tall ones by width
    expect(commaFourUnit(const Size(1920, 720)), closeTo(3.0, 1e-9));
    expect(commaFourUnit(const Size(1024, 768)), closeTo(1024 / 536, 1e-9));
  });

  group('torqueBarValue', () {
    test('torque control: the car output torque, sign flipped', () {
      final s = UIState();
      s.applyControlsState({'lateralControlState': {'torqueState': {}}});
      s.applyCarOutput({'actuatorsOutput': {'torque': 0.4}});
      expect(s.torqueBarValue, closeTo(-0.4, 1e-9));
    });

    test('angle control: desired lateral acceleration over 3 m/s2, only while steering', () {
      final s = UIState();
      s.applyCarState({'vEgo': 20.0});
      s.applyControlsState({'desiredCurvature': 0.003, 'lateralControlState': {'angleState': {}}});
      expect(s.torqueBarValue, 0.0);
      s.applyCarControl({'latActive': true});
      expect(s.torqueBarValue, closeTo(0.003 * 400 / 3, 1e-9));
    });

    test('is limited to -1..1', () {
      final s = UIState();
      s.applyCarOutput({'actuatorsOutput': {'torque': -3.0}});
      expect(s.torqueBarValue, 1.0);
    });
  });

  group('driver monitoring', () {

    test('current openpilot message: policy, face, awareness and head direction', () {
      final s = UIState();
      expect(s.dmSeen, false);
      const msg = '{"type": "driverMonitoringState", "data": {"activePolicy": "vision", "isRHD": false, '
          '"visionPolicyState": {"faceDetected": true, "awarenessPercent": 80.0, "pose": {"pitch": 0.0, "yaw": 0.3}}}}';
      final adapter = CerealAdapter();
      for (var i = 0; i < 60; i++) {
        adapter.apply(s, msg);
      }
      expect(s.dmSeen, true);
      expect(s.dmActive, true);
      expect(s.dmFaceDetected, true);
      expect(s.dmAwarenessPercent, 80.0);
      expect(s.dmAwarenessUnfull, true);
      // 6 degrees of pitch are added and the yaw sign flipped, then atan2(2 * pitch, yaw)
      final expected = atan2(2 * 6 * pi / 180, -0.3) * 180 / pi;
      expect(s.dmRotationDeg, closeTo(expected, 0.5));
    });

    test('looking straight ahead points the cone up', () {
      final s = UIState();
      for (var i = 0; i < 60; i++) {
        s.applyDriverMonitoringState({
          'activePolicy': 'vision',
          'visionPolicyState': {'faceDetected': true, 'awarenessPercent': 100.0, 'pose': {'pitch': 0.0, 'yaw': 0.0}},
        });
      }
      expect(s.dmRotationDeg, closeTo(90, 0.5));
      expect(s.dmAwarenessUnfull, false);
    });

    test('a policy other than vision is not active', () {
      final s = UIState();
      s.applyDriverMonitoringState({'activePolicy': 'wheeltouch', 'visionPolicyState': {'awarenessPercent': 10.0}});
      expect(s.dmActive, false);
      expect(s.dmAwarenessUnfull, false);
    });

    test('older openpilot message with flat fields still works', () {
      final s = UIState();
      s.applyDriverMonitoringState({'faceDetected': true, 'isActiveMode': true, 'awarenessStatus': 0.5});
      expect(s.dmActive, true);
      expect(s.dmFaceDetected, true);
      expect(s.dmAwarenessPercent, 50.0);
      expect(s.dmAwarenessUnfull, true);
    });
  });

  group('steering readout', () {
    test('angles have one decimal and no negative zero', () {
      expect(formatSteeringAngle(12.34), '12.3°');
      expect(formatSteeringAngle(-3.26), '-3.3°');
      expect(formatSteeringAngle(-0.04), '0.0°');
      expect(formatSteeringAngle(0), '0.0°');
    });

    test('steering angle and target angle are read from the car messages', () {
      final s = UIState();
      s.applyCarState({'steeringAngleDeg': -12.5});
      expect(s.steeringAngleDeg, -12.5);
      s.applyCarControl({'latActive': true, 'actuators': {'steeringAngleDeg': 7.5}});
      expect(s.targetSteeringAngleDeg, 7.5);
      s.applyCarControl({'latActive': false});
      expect(s.targetSteeringAngleDeg, 0.0);
    });

    test('mode: nothing when not steering, else the Rivian mode or the controller in use', () {
      final s = UIState();
      s.lateralControlKind = 'torqueState';
      expect(s.steeringMode, isNull);
      s.latActive = true;
      expect(s.steeringMode, LateralMode.torque);
      s.lateralControlKind = 'angleState';
      expect(s.steeringMode, LateralMode.angle);
      // an angle-capable Rivian's own inference wins
      s.lateralMode = LateralMode.torque;
      expect(s.steeringMode, LateralMode.torque);
    });
  });

  group('lead car', () {
    test('lead info shows in every state except disengaged', () {
      for (final s in UIStatus.values) {
        expect(showsLead(s), s != UIStatus.disengaged, reason: '$s');
      }
    });

    test('urgency rises as the lead gets closer or we close faster', () {
      expect(leadWarnLevel(60, 0), 0.0);          // far away
      expect(leadWarnLevel(60, -20), 0.0);        // far away, however fast we close
      expect(leadWarnLevel(30, 0), closeTo(0.25, 1e-9));
      expect(leadWarnLevel(30, -5), closeTo(0.75, 1e-9));
      expect(leadWarnLevel(30, 5), closeTo(0.25, 1e-9));  // pulling away adds nothing
      expect(leadWarnLevel(5, -10), 1.0);         // limited to 1
    });

    test('colour runs white, orange, red', () {
      expect(leadWarnColor(0.0).toARGB32(), 0xFFFFFFFF);
      expect(leadWarnColor(0.5).toARGB32(), 0xFFFF9A3C);
      expect(leadWarnColor(1.0).toARGB32(), 0xFFFF3B3B);
    });

    test('distance in metres or feet', () {
      expect(formatLeadDistance(32.4, true), '32 m');
      expect(formatLeadDistance(32.0, false), '105 ft');
    });

    test('time gap, with a dash when standing still', () {
      expect(formatLeadGap(30, 20), '1.5 s');
      expect(formatLeadGap(30, 0), '–');
    });

    test('speed difference carries its sign', () {
      expect(formatLeadRelSpeed(-2, msToMph, 'mph'), '-4 mph');
      expect(formatLeadRelSpeed(1, msToKph, 'km/h'), '+4 km/h');
      expect(formatLeadRelSpeed(0, msToMph, 'mph'), '0 mph');
    });

    test('active lead is the radar lead only while it reports one', () {
      final s = UIState();
      expect(s.activeLead, isNull);
      s.applyRadarState({'leadOne': {'status': false, 'dRel': 20.0}});
      expect(s.activeLead, isNull);
      s.applyRadarState({'leadOne': {'status': true, 'dRel': 20.0}});
      expect(s.activeLead, isNotNull);
    });

    test('newer cereal names the lead flag present instead of status', () {
      final s = UIState();
      s.applyRadarState({'leadOne': {'present': false, 'dRel': 20.0}});
      expect(s.activeLead, isNull);
      s.applyRadarState({'leadOne': {'present': true, 'dRel': 20.0}});
      expect(s.activeLead, isNotNull);
      expect(isLeadPresent(null), isFalse);
    });

    test('a radarState with Infinity in it still arrives', () {
      final s = UIState();
      const msg = '{"type": "radarState", "data": {"leadOne": {"present": true, '
          '"dRel": 20.0, "vRel": -1.0, "aLeadTau": Infinity, "aLeadK": -Infinity}}}';
      CerealAdapter().apply(s, msg);
      expect(s.activeLead, isNotNull);
      expect(s.activeLead!['dRel'], 20.0);
      expect(s.activeLead!['aLeadTau'], isNull);
    });
  });

  test('picture-in-picture alert colour by severity', () {
    expect(pipAlertColor(1), const Color(0xF1DA6F25));
    expect(pipAlertColor(2), const Color(0xF1C92231));
    expect(pipAlertColor(0), isNot(pipAlertColor(1)));
  });

  test('border colours cover every engagement state', () {
    final colours = {for (final status in UIStatus.values) pipBorderColor(status)};
    expect(colours.length, UIStatus.values.length);
  });

  test('picture-in-picture frames the camera as Classic does, without the border inset', () {
    // Classic at 1920x1080: zoom 1.1 inside a 30 px border
    final tici = deviceCameras[('tici', 'ar0231')]!.fcam;
    final classic = calcFrameTransform(
      camera: tici, calibration: viewFrameFromDeviceFrame, deviceZoom: 1.1, scale: 1.0,
      x: 30, y: 30, w: 1860, h: 1020,
    );
    final full = calcFrameTransform(
      camera: tici, calibration: viewFrameFromDeviceFrame, deviceZoom: 1.1, scale: 1.0,
      x: 0, y: 0, w: 1920, h: 1080,
    );
    expect(full.zoom, closeTo(classic.zoom, 1e-9));
    expect(full.videoWidth, closeTo(classic.videoWidth, 1e-6));
  });

  test('the radar label goes by the time in the drive, which Replay sets, not by how long drawing takes', () {
    var time = DateTime.utc(2026, 1, 1);
    appNow = () => time;
    addTearDown(() => appNow = DateTime.now);
    final st = UIState()..applyRadarState({'leadOne': {'present': true, 'dRel': 40.0, 'vRel': 0.0, 'yRel': 0.0, 'radar': true}});
    expect(st.leadRadarRecent, isTrue);
    time = time.add(const Duration(milliseconds: 1100));
    expect(st.leadRadarRecent, isFalse);
  });

  group('confidence', () {
    test('the target follows the disengage predictions for the active mode', () {
      final s = createMockUIState();
      s.applyModelV2({
        'meta': {
          'disengagePredictions': {
            'brakeDisengageProbs': [0.1, 0.4],
            'steerOverrideProbs': [0.2, 0.05],
          },
        },
      });
      expect(s.confidenceSeen, true);
      s.status = UIStatus.engaged;
      expect(s.confidenceTarget, closeTo(0.6 * 0.8, 1e-9));
      s.status = UIStatus.latOnly;
      expect(s.confidenceTarget, closeTo(0.8, 1e-9));
      s.status = UIStatus.longOnly;
      expect(s.confidenceTarget, closeTo(0.6, 1e-9));
    });

    test('the shown value eases towards the target rather than jumping', () {
      final s = createMockUIState()..status = UIStatus.engaged;
      final bad = {
        'meta': {
          'disengagePredictions': {'brakeDisengageProbs': [0.9], 'steerOverrideProbs': [0.0]},
        },
      };
      s.applyModelV2(bad);
      expect(s.confidenceFiltered, lessThan(1.0));
      expect(s.confidenceFiltered, greaterThan(0.5));
      for (var i = 0; i < 100; i++) {
        s.applyModelV2(bad);
      }
      expect(s.confidenceFiltered, closeTo(0.1, 0.01));
    });
  });

  group('formatting', () {
    test('acceleration, never -0.00', () {
      expect(formatAccel(-0.4249), '-0.42 m/s²');
      expect(formatAccel(-0.001), '0.00 m/s²');
      expect(formatAccelPair(0.824, -0.001), '0.82 / 0.00');
    });

    test('personality and gear', () {
      expect(formatPersonality('standard'), 'Standard');
      expect(formatPersonality(''), noValue);
      expect(formatGear('drive'), 'D');
      expect(formatGear('park'), 'P');
      expect(formatGear('unknown'), noValue);
      expect(formatGear('sport'), 'SPORT');
    });


    test('time to the lead only while closing', () {
      expect(timeToLead(30, -5), closeTo(6.0, 1e-9));
      expect(timeToLead(30, 0), isNull);
      expect(timeToLead(30, 2), isNull);
    });

    test('network bars', () {
      expect(networkBars('great'), 4);
      expect(networkBars('poor'), 1);
      expect(networkBars('unknown'), 0);
    });
  });

  group('data', () {
    test('speed limit: current, else the last known, else none', () {
      final s = UIState();
      expect(speedLimitToShow(s), isNull);
      s.speedLimitLastValid = true;
      s.speedLimitLast = 20;
      expect(speedLimitToShow(s), 20);
      s.speedLimitValid = true;
      s.speedLimit = 25;
      expect(speedLimitToShow(s), 25);
    });

    test('new car, control and device fields are read', () {
      final s = UIState();
      final a = CerealAdapter();
      a.apply(s, '{"type": "carState", "data": {"aEgo": -0.4, "steeringRateDeg": 3.2, "steeringTorque": 0.5, '
          '"gasPressed": true, "brakePressed": false, "gearShifter": "drive", "cruiseState": {"enabled": true}}}');
      a.apply(s, '{"type": "carControl", "data": {"latActive": true, "longActive": true, '
          '"actuators": {"accel": -0.6, "steeringAngleDeg": 4.0}}}');
      a.apply(s, '{"type": "selfdriveState", "data": {"enabled": true, "personality": "relaxed"}}');
      a.apply(s, '{"type": "controlsState", "data": {"curvature": 0.002, "desiredCurvature": 0.003, '
          '"lateralControlState": {"torqueState": {"saturated": true}}}}');
      a.apply(s, '{"type": "deviceState", "data": {"cpuTempC": [55.0, 61.5, 58.0], "memoryUsagePercent": 48, '
          '"freeSpacePercent": 28.0, "networkStrength": "good", "powerDrawW": 6.1}}');
      a.apply(s, '{"type": "liveCalibration", "data": {"calStatus": "calibrating", "calPerc": 42}}');
      expect(s.aEgo, -0.4);
      expect(s.steeringRateDeg, 3.2);
      expect(s.gasPressed, true);
      expect(s.gearShifter, 'drive');
      expect(s.cruiseEnabled, true);
      expect(s.longActive, true);
      expect(s.accelCommand, -0.6);
      expect(s.personality, 'relaxed');
      expect(s.lateralSaturated, true);
      expect(s.cpuTempC, 61.5);
      expect(s.memoryUsagePercent, 48);
      expect(s.networkStrength, 'good');
      expect(s.calPerc, 42);
    });

    test('radar match is held for a second so the badge does not flicker', () {
      var now = DateTime(2026, 10, 9, 12);
      final s = UIState()..clock = () => now;
      Map<String, dynamic> lead(bool radar) => {'leadOne': {'present': true, 'dRel': 30.0, 'radar': radar}};
      expect(s.leadRadarRecent, false);
      s.applyRadarState(lead(true));
      expect(s.leadRadarRecent, true);
      // the match drops out briefly: still shown as radar
      now = now.add(const Duration(milliseconds: 400));
      s.applyRadarState(lead(false));
      expect(s.leadRadarRecent, true);
      // a full second without a match: vision only
      now = now.add(const Duration(milliseconds: 700));
      s.applyRadarState(lead(false));
      expect(s.leadRadarRecent, false);
      // and never with no lead at all
      s.applyRadarState(lead(true));
      s.applyRadarState({'leadOne': {'present': false}});
      expect(s.leadRadarRecent, false);
    });

    test('sideways acceleration comes from the curvatures', () {
      final s = UIState()
        ..vEgo = 20
        ..curvature = 0.002
        ..desiredCurvature = 0.0025;
      expect(s.latAccelGot, closeTo(0.8, 1e-9));
      expect(s.latAccelWant, closeTo(1.0, 1e-9));
    });

    test('history keeps ten seconds, newest last', () {
      final s = UIState();
      for (var i = 0; i < UIState.historyLength + 30; i++) {
        s.aEgo = i.toDouble();
        s.applyModelV2({});
      }
      expect(s.accelActualHistory.length, UIState.historyLength);
      expect(s.accelActualHistory.last, (UIState.historyLength + 29).toDouble());
      // nothing commanded while openpilot is not in control of speed
      expect(s.accelCommandHistory.every((v) => v == 0), true);
    });
  });

  group('Legacy (Chill) speed control and Acceleration Control', () {
    test('an older branch without the fields reads as the model on, with no lift to show', () {
      final st = createMockUIState()..longActive = true;
      st.applyLongitudinalPlanSP({});
      expect(st.modelSpeedOff, isFalse);
      expect(setSpeedColor(st, HudColors.white), HudColors.white);
      expect(accelLiftRow(st).$2, noValue);
      expect(st.hasLegacySpeedSetting, isFalse);
    });

    test('the badge: the setting where the branch has it, otherwise experimentalMode', () {
      final st = createMockUIState(experimentalMode: true);
      expect(legacySpeedControl(st), isFalse);
      st.experimentalMode = false;
      expect(legacySpeedControl(st), isTrue);
      st.applyLongitudinalPlanSP({'modelSpeedOff': false});
      expect(legacySpeedControl(st), isFalse, reason: 'these branches never set experimentalMode');
      st.applyLongitudinalPlanSP({'modelSpeedOff': true});
      expect(legacySpeedControl(st), isTrue);
    });

    test('light blue, dim while cruise is not set', () {
      final st = createMockUIState()..applyLongitudinalPlanSP({'modelSpeedOff': true});
      expect(setSpeedColor(st, HudColors.white), HudColors.modelOff);
      st.vCruiseCluster = 0;
      expect(setSpeedColor(st, HudColors.darkGrey), HudColors.modelOffDim);
    });

    test('the lift row: a dash unless openpilot is controlling the speed', () {
      final st = createMockUIState()..applyLongitudinalPlanSP({'accelerationControlBoostRequested': 0.15});
      expect(accelLiftRow(st).$2, noValue);
      st.longActive = true;
      expect(accelLiftRow(st).$2, formatAccel(0.15));
    });
  });

  group('what Speed Limit Assist is doing', () {
    UIState limit(int mode, String state) => UIState()
      ..speedLimitMode = mode
      ..speedLimitAssistState = state;
    test('the mode, when it is not Assist', () {
      expect(speedLimitAssistWords(limit(0, 'disabled')).$1, 'off');
      expect(speedLimitAssistWords(limit(1, 'disabled')).$1, 'info only');
      expect(speedLimitAssistWords(limit(2, 'disabled')).$1, 'warning only');
    });
    test('each state has its own words, and a pause comes first', () {
      final words = {for (final s in ['disabled', 'inactive', 'preActive', 'pending', 'adapting', 'active']) speedLimitAssistWords(limit(3, s)).$1};
      expect(words.length, 6);
      expect(speedLimitAssistWords(limit(3, 'active')..slaPaused = true).$1, 'paused');
    });
  });
}
