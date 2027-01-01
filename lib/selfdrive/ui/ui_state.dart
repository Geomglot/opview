// UI state — the single source of truth
// ported from openpilot selfdrive/ui/ui_state.py
//
// one ChangeNotifier, fed by telemetry parser.
// data-driven refresh: notifyListeners on modelV2 arrival.

import 'dart:math' as math;

import 'package:opview/common/app_clock.dart';
import 'package:flutter/foundation.dart';
import 'package:opview/selfdrive/ui/onroad/lane_centering.dart';
import 'package:opview/selfdrive/ui/onroad/speed_source.dart';

// -- constants --

const uiBorderSize = 30;
const setSpeedNA = 255;
const kmToMile = 0.621371;
const msToKph = 3.6;
const msToMph = 2.23694;

// -- engagement status (matches ui_state.py UIStatus) --

enum UIStatus { disengaged, engaged, override_, latOnly, longOnly }

// -- sunnypilot (speed_limit/common.py Mode, lateral_mode.py) --

/// the parts of the comma's screen that can be shown or hidden here, whatever the comma's own setting
enum ScreenPart {
  speed, maxSpeed, speedSource, roadName, wheel, curveBadges, signals, leadFigures, developerColumn, developerBar, driverFace, accelerationBar, path
}

/// SpeedLimitMode param: 0 off, 1 information, 2 warning, 3 assist
const speedLimitModeOff = 0;
const speedLimitModeWarning = 2;
const speedLimitModeAssist = 3;

/// opendbc RivianFlags.ANGLE_HARNESS
const rivianAngleHarnessFlag = 2;

/// consecutive zero-CAN-torque carOutput samples before calling it angle steering.
/// the device uses 10 frames at 100 Hz (0.1 s); webrtcd sends carOutput at 20 Hz for opview
const zeroTorqueHold = 3;

/// mici torque_bar.py DEFAULT_MAX_LAT_ACCEL, m/s^2
const defaultMaxLatAccel = 3.0;

/// how the wheel icon is tinted while MADS steers an angle-capable Rivian
enum LateralMode { angle, torque }

/// longitudinalPlanSP.e2eAlerts, shown in a circle for a moment
enum RoadAlert { greenLight, leadDeparting }

/// the app's speed limit setting: auto shows it once the comma has sent a limit
/// this drive, always shows it (dashes without data), off never shows it
enum SpeedLimitDisplay { auto, always, off }

// -- state --

class UIState extends ChangeNotifier {
  // engagement
  UIStatus status = UIStatus.disengaged;
  bool started = false;

  // carState
  double vEgo = 0.0;
  double vEgoCluster = 0.0;
  double vCruiseCluster = 0.0;
  bool vEgoClusterSeen = false;
  double steeringAngleDeg = 0.0;

  // carState, for the Detailed layout
  double aEgo = 0.0;
  double steeringRateDeg = 0.0;
  double steeringTorque = 0.0;   // driver torque, in the car's own CAN units
  double steeringTorqueEps = 0.0;  // what the truck's steering motor reports
  bool steeringPressed = false;  // the driver is turning the wheel
  bool gasPressed = false;
  bool brakePressed = false;
  String gearShifter = '';
  bool cruiseEnabled = false;

  // carControl.actuators.steeringAngleDeg: the angle openpilot is asking for. Cars that
  // steer by torque alone leave it at 0; the Rivian branches always fill it in
  double targetSteeringAngleDeg = 0.0;
  bool _controlAngleSeen = false;

  /// carOutput.actuatorsOutput.steeringAngleDeg: the angle sent to the truck. GV and AP leave carControl's at 0
  /// and say it here; null on comma branches that do not send it
  double? sentSteeringAngleDeg;

  /// the angle openpilot is steering to; null when it is not steering by angle, or the comma does not say
  double? get targetAngle {
    if (!latActive) return null;
    if (sentSteeringAngleDeg != null && steeringMode == LateralMode.angle) return sentSteeringAngleDeg;
    return _controlAngleSeen || targetSteeringAngleDeg != 0 ? targetSteeringAngleDeg : null;
  }

  // selfdriveState
  bool enabled = false;
  bool engageable = false;
  bool experimentalMode = false;
  /// opviewParams OpenpilotLongitudinalControl, sent by branches without Experimental mode (null on older ones),
  /// whose screen uses the wide camera at low speed whenever openpilot controls longitudinal
  bool? openpilotLongitudinal;
  String alertText1 = '';
  String alertText2 = '';
  int alertSize = 0;     // 0=none, 1=small, 2=mid, 3=full
  int alertStatus = 0;   // 0=normal, 1=userPrompt, 2=critical
  String openpilotState = '';
  String personality = '';  // relaxed / standard / aggressive

  // controlsState
  double vCruiseDEPRECATED = 0.0;
  double curvature = 0.0;
  double desiredCurvature = 0.0;
  String lateralControlKind = '';  // which lateralControlState is set, e.g. 'torqueState'
  bool lateralSaturated = false;
  double desiredSteerDeg = 0.0;  // angleState / pidState steeringAngleDesiredDeg

  // carOutput.actuatorsOutput.torque, -1..1
  double torqueOutput = 0.0;

  // what the comma 3X's own screen is set to draw (opviewParams); all off on branches that do not say
  bool hideSpeed = false;        // HideVEgoUI
  int developerUi = 0;           // DevUIInfo: 0 off, 1 along the bottom, 2 down the right, 3 both
  int chevronInfo = 0;           // ChevronInfo: under the lead car, 0 off, 1 distance, 2 speed, 3 time gap, 4 all
  bool accelerationBar = false;  // RocketFuel
  bool rainbowPath = false;      // RainbowMode
  bool get developerUiBottom => shows(ScreenPart.developerBar);
  bool get developerUiRight => shows(ScreenPart.developerColumn);

  /// the figures under a lead car: as the comma has them, or all of them where only this app has them on
  int get leadFigures => !shows(ScreenPart.leadFigures) ? 0 : (chevronInfo == 0 ? 4 : chevronInfo);

  /// parts turned on or off in this app (AppSettings.parts); the rest are as the comma has them
  Map<ScreenPart, bool> partChoices = const {};

  bool shows(ScreenPart part) => partChoices[part] ?? commaShows(part);

  /// as set on the comma; true for what it has no setting for
  bool commaShows(ScreenPart part) => switch (part) {
        ScreenPart.speed => !hideSpeed,
        ScreenPart.speedSource => gpsBadge.enabled,
        ScreenPart.signals => showTurnSignals || showBlindSpot,
        ScreenPart.leadFigures => chevronInfo != 0,
        ScreenPart.developerColumn => developerUi == 2 || developerUi == 3,
        ScreenPart.developerBar => developerUi == 1 || developerUi == 3,
        ScreenPart.accelerationBar => accelerationBar,
        ScreenPart.path => rainbowPath,
        ScreenPart.roadName => roadNameToggle,
        ScreenPart.maxSpeed || ScreenPart.wheel || ScreenPart.curveBadges || ScreenPart.driverFace => true,
      };

  /// the acceleration bar's value: aEgo smoothed as on the comma
  double accelerationBarValue = 0.0;

  /// how far the lead figures have faded in, 0..1
  double leadFiguresFade = 0.0;

  /// half the width the path is drawn at, metres: narrow while openpilot is not steering
  double pathHalfWidth = 0.9;

  // lateralTorqueParameters: the learned steering values, or the ones set by hand
  bool torqueParamsSeen = false;
  bool torqueParamsValid = false;
  double _learnedFriction = 0.0, _learnedLatAccelFactor = 0.0;
  double? _handFriction, _handLatAccelFactor;
  bool get torqueParamsByHand => _handFriction != null && _handLatAccelFactor != null;
  double get friction => torqueParamsByHand ? _handFriction! : _learnedFriction;
  double get latAccelFactor => torqueParamsByHand ? _handLatAccelFactor! : _learnedLatAccelFactor;

  /// vehicleParameters.roll: the road's sideways tilt, radians
  double roadRoll = 0.0;

  // gpsLocation / gpsLocationExternal, whichever the comma has; null without a valid one
  double? gpsAltitude;
  double? gpsBearing;
  bool gpsSeen = false;
  bool _externalGps = false;
  final gpsBadge = SpeedSourceTracker();

  // driverStateV2: which way the driver's face points, as the 3X's face icon shows it (driver_state.py)
  bool driverFaceSeen = false;
  bool driverOnRight = false;
  double driverFaceFade = 0.0;  // 0 while the camera watches the driver, 0.5 while it does not
  List<double> driverPose = [0, 0, 0];
  List<double> driverPoseChange = [0, 0, 0];

  // driverMonitoringState
  /// connected, but no telemetry for a moment: the overlay is showing old data
  bool dataStale = false;

  bool dmSeen = false;
  bool dmActive = false;             // camera-based monitoring is running
  bool dmFaceDetected = false;
  double dmAwarenessPercent = 100.0;
  double dmRotationDeg = 90.0;       // which way the head is turned, smoothed; 90 = straight ahead
  String dmPolicy = '';              // which monitoring policy is in charge, e.g. 'vision'

  // modelV2.meta.disengagePredictions: largest value of each list (the comma sends
  // them on branches whose webrtcd includes them)
  bool confidenceSeen = false;
  double brakeDisengageProb = 0.0;
  double steerOverrideProb = 0.0;
  double confidenceFiltered = 1.0;  // smoothed, 0..1

  // modelV2 — raw lists from cereal
  List<double> pathX = [];
  List<double> pathY = [];
  List<double> pathZ = [];
  List<List<double>> laneLineX = [[], [], [], []];
  List<List<double>> laneLineY = [[], [], [], []];
  List<List<double>> laneLineZ = [[], [], [], []];
  List<double> laneLineProbs = [0, 0, 0, 0];
  List<List<double>> roadEdgeX = [[], []];
  List<List<double>> roadEdgeY = [[], []];
  List<List<double>> roadEdgeZ = [[], []];
  List<double> roadEdgeStds = [0, 0];
  List<double> accelerationX = [];

  // liveCalibration
  List<double> rpyCalib = [];
  List<double> wideFromDeviceEuler = [];
  String calStatus = '';
  int calPerc = 0;
  List<double> calibHeight = [];

  // radarState
  Map<String, dynamic>? leadOne;
  Map<String, dynamic>? leadTwo;

  /// when the lead last had a radar match; radard re-matches 20 times a second and
  /// the match drops out briefly, so the Detailed badge holds it for [leadRadarHold]
  DateTime? leadRadarSeenAt;
  static const leadRadarHold = Duration(seconds: 1);

  /// time source, replaceable in tests
  DateTime Function() clock = () => appNow();  // in Replay, the time in the drive

  // longitudinalPlan
  bool allowThrottle = true;

  // throttle blend — smooth fade between throttle/no-throttle path colors
  // first-order filter: tau=0.25s, updated at modelV2 rate (~20Hz)
  double throttleBlend = 1.0; // 1.0 = full throttle colors, 0.0 = no-throttle

  // deviceState / roadCameraState — for camera intrinsics lookup
  String deviceType = '';

  // deviceState, for the Detailed layout's device health
  bool deviceSeen = false;
  double cpuTempC = 0.0;        // hottest core
  int memoryUsagePercent = 0;
  double freeSpacePercent = 100.0;
  String networkStrength = 'unknown';  // unknown / poor / moderate / good / great
  double powerDrawW = 0.0;
  String sensor = '';

  // is_metric (default true, like stock); replaced by the device's IsMetric once opviewParams arrives
  bool isMetric = true;

  // opviewParams — device settings sent by webrtcd (dys-a) once a second
  bool paramsSeen = false;
  int speedLimitMode = speedLimitModeOff;
  bool roadNameToggle = false;
  bool forceTorqueSteer = false;
  bool trueVEgoUI = false;
  bool liveSpeedCorrection = false;
  int cruiseSpeedOffsetKph = 0;
  bool showTurnSignals = false;
  bool showBlindSpot = false;
  bool laneCenteringEnabled = false;

  // selfdriveStateSP.mads + onroadEvents — sunnypilot border colours
  bool madsSeen = false;
  String madsState = 'disabled';
  bool madsEnabled = false;
  bool madsAvailable = false;
  bool overrideLongitudinal = false;

  // carState turn signals / blind spot
  bool leftBlinker = false;
  bool rightBlinker = false;
  bool leftBlindspot = false;
  bool rightBlindspot = false;
  DateTime? leftSignalSince;   // when the blinker came on, for the arrow pulse
  DateTime? rightSignalSince;

  // longitudinalPlanSP.speedLimit — speeds in m/s
  double speedLimit = 0.0;
  double speedLimitLast = 0.0;
  double speedLimitOffset = 0.0;
  bool speedLimitValid = false;
  bool speedLimitLastValid = false;
  double speedLimitFinalLast = 0.0;
  String speedLimitSource = 'none';
  String speedLimitAssistState = 'disabled';
  /// longitudinalPlanSP.modelSpeedOff: "Use Legacy (Chill) Speed Control" is on and openpilot controls the speed,
  /// so the planner holds the set speed and leaves the model out. Absent on older branches, which reads as off.
  bool modelSpeedOff = false;
  /// the branch sends modelSpeedOff, so it has the Legacy (Chill) setting and no longer sets experimentalMode
  bool hasLegacySpeedSetting = false;
  /// longitudinalPlanSP.accelerationControlBoostRequested: Acceleration Control's lift on the model's request, m/s²;
  /// null where the branch does not send it
  double? accelerationLift;

  /// Speed Limit Assist is holding the speed, to [slaTarget] (m/s); [speedSource] is what the planner is following
  bool slaActive = false;
  double slaTarget = 0.0;
  String speedSource = '';

  /// smart cruise slowing for curves: turned on, and slowing the truck now
  bool visionCurveOn = false;
  bool visionCurveActive = false;
  bool mapCurveOn = false;
  bool mapCurveActive = false;
  bool curveOn = false;
  bool curveActive = false;

  /// the light turned green or the car ahead left: the comma says so once, and shows it for [roadAlertHold]
  RoadAlert? _roadAlert;
  DateTime? _roadAlertSince;
  static const roadAlertHold = Duration(seconds: 3);

  RoadAlert? roadAlertAt(DateTime now) {
    final since = _roadAlertSince;
    return since != null && now.difference(since) < roadAlertHold ? _roadAlert : null;
  }

  // the driving models: the comma's own, and the big one on a chestnut, phone or Jetson; modelV2.big says which is driving
  String smallModelName = '';
  String bigModelName = '';
  bool bigModelDriving = false;

  /// the model driving now, or '' from a comma that does not say
  String get drivingModelName {
    if (!bigModelDriving) return smallModelName;
    return bigModelName.isEmpty ? 'Big model' : bigModelName;
  }

  // opviewParams: Speed Limit Assist paused by a tap on the comma's sign, and the comma's stopped timer setting
  bool slaPaused = false;
  bool stoppedTimer = false;

  /// carState.standstill: since when
  DateTime? stoppedSince;

  /// how long the truck has been stopped, while the comma's stopped timer is turned on
  Duration? stoppedFor(DateTime now) {
    final since = stoppedSince;
    return stoppedTimer && since != null ? now.difference(since) : null;
  }

  /// carControl.cruiseControl.override: the driver's foot has taken over the speed
  bool cruiseOverride = false;

  // modelDataV2SP + modelV2.laneLineStds: Blendful's centre line
  // the values are the last ones with any trust, so the line can fade out where it was
  double blendfulTrust = 0.0;
  double blendfulFade = 0.0;        // 0..1
  double blendfulLeftProb = 0.0;
  double blendfulRightProb = 0.0;
  double blendfulLaneWidth = 0.0;
  List<double> laneLineStds = [];

  /// a speed limit has arrived at some point since connecting
  bool speedLimitSeen = false;

  // liveMapDataSP — speeds in m/s, distance in m
  bool speedLimitAheadValid = false;
  double speedLimitAhead = 0.0;
  double speedLimitAheadDistance = 0.0;
  String roadName = '';

  // carParams / carControl / carOutput — for the Rivian angle/torque wheel tint
  String brand = '';
  int carFlags = 0;
  bool latActive = false;
  bool longActive = false;
  double accelCommand = 0.0;  // carControl.actuators.accel, m/s^2
  int _zeroTorqueCount = zeroTorqueHold;
  LateralMode? lateralMode;

  // carControlSP.laneCentering — the lane centering indicator
  bool laneCenteringSeen = false;
  final laneCentering = LaneCenteringIndicator();

  // the last ten seconds of lateral and longitudinal acceleration, one sample per
  // modelV2 (about 20 a second), oldest first; for the Detailed layout's traces
  final latAccelWantHistory = <double>[];
  final latAccelGotHistory = <double>[];
  final accelCommandHistory = <double>[];
  final accelActualHistory = <double>[];

  // active camera: 'road' or 'wideRoad' (cameraTarget in connection_manager.dart)
  String streamType = 'road';

  // connection state — drives "Connecting..." overlay + screen wake lock
  bool isConnected = false;

  // rolling status log shown on the connecting overlay (newest last)
  final List<String> connectionLog = [];
  static const _maxLogLines = 8;

  void addConnectionStatus(String msg) {
    connectionLog.add(msg);
    if (connectionLog.length > _maxLogLines) connectionLog.removeAt(0);
  }

  /// monotonic version counter — incremented on each notify.
  /// used by painters to detect state changes in shouldRepaint.
  int version = 0;

  /// notify listeners and bump version
  void _notify() {
    version++;
    notifyListeners();
  }

  /// force immediate notify (for connection state changes)
  void notifyNow() {
    _notify();
  }

  // -- apply methods: one per cereal service --

  void applyCarState(Map<String, dynamic> data) {
    vEgo = (data['vEgo'] as num?)?.toDouble() ?? 0.0;
    vEgoCluster = (data['vEgoCluster'] as num?)?.toDouble() ?? 0.0;
    vCruiseCluster = (data['vCruiseCluster'] as num?)?.toDouble() ?? 0.0;
    if (!vEgoClusterSeen && vEgoCluster != 0.0) vEgoClusterSeen = true;
    steeringAngleDeg = (data['steeringAngleDeg'] as num?)?.toDouble() ?? 0.0;
    final left = data['leftBlinker'] as bool? ?? false;
    final right = data['rightBlinker'] as bool? ?? false;
    if (left && !leftBlinker) leftSignalSince = appNow();
    if (right && !rightBlinker) rightSignalSince = appNow();
    leftBlinker = left;
    rightBlinker = right;
    leftBlindspot = data['leftBlindspot'] as bool? ?? false;
    rightBlindspot = data['rightBlindspot'] as bool? ?? false;
    aEgo = (data['aEgo'] as num?)?.toDouble() ?? 0.0;
    steeringRateDeg = (data['steeringRateDeg'] as num?)?.toDouble() ?? 0.0;
    steeringTorque = (data['steeringTorque'] as num?)?.toDouble() ?? 0.0;
    gasPressed = data['gasPressed'] as bool? ?? false;
    brakePressed = data['brakePressed'] as bool? ?? false;
    gearShifter = data['gearShifter'] as String? ?? '';
    steeringTorqueEps = (data['steeringTorqueEps'] as num?)?.toDouble() ?? 0.0;
    steeringPressed = data['steeringPressed'] as bool? ?? false;
    gpsBadge.update(shown: _shownSpeedMs, on: shows(ScreenPart.speedSource), wheelSpeed: trueVEgoUI, now: appNow());
    final cruise = data['cruiseState'];
    cruiseEnabled = cruise is Map && cruise['enabled'] == true;
    stoppedSince = data['standstill'] == true ? stoppedSince ?? appNow() : null;
    // no notify — picked up on next modelV2
  }

  void applySelfdriveState(Map<String, dynamic> data) {
    enabled = data['enabled'] as bool? ?? false;
    engageable = data['engageable'] as bool? ?? false;
    experimentalMode = data['experimentalMode'] as bool? ?? false;
    alertText1 = data['alertText1'] as String? ?? '';
    alertText2 = data['alertText2'] as String? ?? '';
    alertSize = _alertSizeFromString(data['alertSize']);
    alertStatus = _alertStatusFromString(data['alertStatus']);
    openpilotState = data['state'] as String? ?? '';
    personality = data['personality'] as String? ?? '';

    // update engagement status
    started = true;
    _updateStatus();
    // no notify — picked up on next modelV2
  }

  void applyControlsState(Map<String, dynamic> data) {
    vCruiseDEPRECATED = (data['vCruiseDEPRECATED'] as num?)?.toDouble() ?? 0.0;
    curvature = (data['curvature'] as num?)?.toDouble() ?? 0.0;
    desiredCurvature = (data['desiredCurvature'] as num?)?.toDouble() ?? 0.0;
    final lat = data['lateralControlState'];
    lateralControlKind = (lat is Map && lat.isNotEmpty) ? '${lat.keys.first}' : '';
    final latState = (lat is Map && lat.isNotEmpty) ? lat.values.first : null;
    lateralSaturated = latState is Map && latState['saturated'] == true;
    desiredSteerDeg = latState is Map ? (latState['steeringAngleDesiredDeg'] as num?)?.toDouble() ?? 0.0 : 0.0;
    // no notify — picked up on next modelV2
  }

  void applyModelV2(Map<String, dynamic> data) {
    _fillDoubles(pathX, data['position']?['x']);
    _fillDoubles(pathY, data['position']?['y']);
    _fillDoubles(pathZ, data['position']?['z']);

    final lanes = data['laneLines'] as List? ?? [];
    for (int i = 0; i < 4 && i < lanes.length; i++) {
      _fillDoubles(laneLineX[i], lanes[i]['x']);
      _fillDoubles(laneLineY[i], lanes[i]['y']);
      _fillDoubles(laneLineZ[i], lanes[i]['z']);
    }
    _fillDoublesFixed(laneLineProbs, data['laneLineProbs'], 4);
    _fillDoubles(laneLineStds, data['laneLineStds']);
    bigModelDriving = data['big'] == true;

    final edges = data['roadEdges'] as List? ?? [];
    for (int i = 0; i < 2 && i < edges.length; i++) {
      _fillDoubles(roadEdgeX[i], edges[i]['x']);
      _fillDoubles(roadEdgeY[i], edges[i]['y']);
      _fillDoubles(roadEdgeZ[i], edges[i]['z']);
    }
    _fillDoublesFixed(roadEdgeStds, data['roadEdgeStds'], 2);
    _fillDoubles(accelerationX, data['acceleration']?['x']);

    // confidence (mici confidence_ball.py)
    final predictions = data['meta']?['disengagePredictions'];
    if (predictions is Map) {
      confidenceSeen = true;
      brakeDisengageProb = _largest(predictions['brakeDisengageProbs']);
      steerOverrideProb = _largest(predictions['steerOverrideProbs']);
    }
    // first-order filter, tau 0.5 s at ~20 Hz
    confidenceFiltered += 0.09 * (confidenceTarget - confidenceFiltered);

    // smooth throttle blend: first-order filter (tau=0.25s at ~20Hz → k≈0.167)
    const k = 0.167; // dt / (tau + dt) = 0.05 / (0.25 + 0.05)
    // branches without Experimental mode no longer say whether throttle is allowed; their path is never grey
    final target = allowThrottle || openpilotLongitudinal != null ? 1.0 : 0.0;
    throttleBlend = throttleBlend + k * (target - throttleBlend);

    accelerationBarValue += (aEgo - accelerationBarValue) / 5;
    leadFiguresFade = isLeadPresent(leadOne) || isLeadPresent(leadTwo)
        ? math.min(1.0, leadFiguresFade + 0.1)
        : math.max(0.0, leadFiguresFade - 0.05);
    // first-order filter, tau 0.1 s at 20 Hz; the branches that narrow the path are the ones without Experimental mode
    pathHalfWidth += (openpilotLongitudinal == null || lateralActive ? 0.9 - pathHalfWidth : 0.4 - pathHalfWidth) / 3;

    _recordHistory();
    _notify();  // data-driven: render on modelV2 arrival
  }

  void applyLiveCalibration(Map<String, dynamic> data) {
    _fillDoubles(rpyCalib, data['rpyCalib']);
    _fillDoubles(wideFromDeviceEuler, data['wideFromDeviceEuler']);
    calStatus = data['calStatus'] as String? ?? '';
    calPerc = (data['calPerc'] as num?)?.toInt() ?? calPerc;
    _fillDoubles(calibHeight, data['height']);
    // no notify — picked up on next modelV2
  }

  void applyRadarState(Map<String, dynamic> data) {
    leadOne = data['leadOne'] as Map<String, dynamic>?;
    leadTwo = data['leadTwo'] as Map<String, dynamic>?;
    if (isLeadPresent(leadOne) && leadOne!['radar'] == true) leadRadarSeenAt = clock();
    // no notify — picked up on next modelV2
  }

  void applyLongitudinalPlan(Map<String, dynamic> data) {
    allowThrottle = data['allowThrottle'] as bool? ?? true;
    // no notify — picked up on next modelV2
  }

  void applyDeviceState(Map<String, dynamic> data) {
    deviceType = data['deviceType'] as String? ?? '';
    started = data['started'] as bool? ?? started;
    deviceSeen = true;
    final temps = data['cpuTempC'];
    if (temps is List && temps.isNotEmpty) {
      cpuTempC = temps.map((t) => (t as num?)?.toDouble() ?? 0.0).reduce(math.max);
    }
    memoryUsagePercent = (data['memoryUsagePercent'] as num?)?.toInt() ?? memoryUsagePercent;
    freeSpacePercent = (data['freeSpacePercent'] as num?)?.toDouble() ?? freeSpacePercent;
    networkStrength = data['networkStrength'] as String? ?? 'unknown';
    powerDrawW = (data['powerDrawW'] as num?)?.toDouble() ?? powerDrawW;
    // no notify — picked up on next modelV2
  }

  void applyRoadCameraState(Map<String, dynamic> data) {
    sensor = data['sensor'] as String? ?? '';
    // no notify — picked up on next modelV2
  }

  /// engagement status; once sunnypilot's MADS state has arrived, follow
  /// sunnypilot ui_state.py UIStateSP.update_status
  void _updateStatus() {
    final override = openpilotState == 'preEnabled' || openpilotState == 'overriding';
    if (!madsSeen) {
      status = override ? UIStatus.override_ : (enabled ? UIStatus.engaged : UIStatus.disengaged);
      return;
    }
    if (openpilotState == 'preEnabled') {
      status = UIStatus.override_;
    } else if (openpilotState == 'overriding' && (!madsAvailable || overrideLongitudinal)) {
      status = UIStatus.override_;
    } else if (madsState == 'paused' || madsState == 'overriding') {
      status = UIStatus.override_;
    } else if (!madsAvailable) {
      status = enabled ? UIStatus.engaged : UIStatus.disengaged;
    } else if (madsEnabled && enabled) {
      status = UIStatus.engaged;
    } else if (madsEnabled) {
      status = UIStatus.latOnly;
    } else if (enabled) {
      status = UIStatus.longOnly;
    } else {
      status = UIStatus.disengaged;
    }
  }

  // -- sunnypilot apply methods --

  void applySelfdriveStateSP(Map<String, dynamic> data) {
    final mads = data['mads'] as Map<String, dynamic>? ?? const {};
    madsSeen = true;
    madsState = mads['state'] as String? ?? 'disabled';
    madsEnabled = mads['enabled'] as bool? ?? false;
    madsAvailable = mads['available'] as bool? ?? false;
    _updateStatus();
    // no notify — picked up on next modelV2
  }

  /// onroadEvents is a list of events; only overrideLongitudinal matters here
  void applyOnroadEvents(List<dynamic> events) {
    overrideLongitudinal = events.any((e) => e is Map && e['overrideLongitudinal'] == true);
    _updateStatus();
  }

  void applyOpviewParams(Map<String, dynamic> data) {
    paramsSeen = true;
    isMetric = data['IsMetric'] as bool? ?? isMetric;
    speedLimitMode = (data['SpeedLimitMode'] as num?)?.toInt() ?? speedLimitModeOff;
    roadNameToggle = data['RoadNameToggle'] as bool? ?? false;
    forceTorqueSteer = data['RivianForceTorqueSteer'] as bool? ?? false;
    trueVEgoUI = data['TrueVEgoUI'] as bool? ?? false;
    liveSpeedCorrection = data['SPLiveSpeedCorrectionEnabled'] as bool? ?? false;
    cruiseSpeedOffsetKph = (data['SPCruiseSpeedOffset'] as num?)?.toInt() ?? 0;
    showTurnSignals = data['ShowTurnSignals'] as bool? ?? false;
    showBlindSpot = data['BlindSpot'] as bool? ?? false;
    laneCenteringEnabled = data['LaneCenteringEnabled'] as bool? ?? false;
    smallModelName = data['ModelName'] as String? ?? '';
    bigModelName = data['BigModelName'] as String? ?? '';
    slaPaused = data['SpeedLimitAssistPaused'] as bool? ?? false;
    stoppedTimer = data['StandstillTimer'] as bool? ?? false;
    hideSpeed = data['HideVEgoUI'] as bool? ?? false;
    developerUi = (data['DevUIInfo'] as num?)?.toInt() ?? 0;
    chevronInfo = (data['ChevronInfo'] as num?)?.toInt() ?? 0;
    accelerationBar = data['RocketFuel'] as bool? ?? false;
    rainbowPath = data['RainbowMode'] as bool? ?? false;
    gpsBadge.applyParams(data);
    _handFriction = (data['TorqueOverrideFriction'] as num?)?.toDouble();
    _handLatAccelFactor = (data['TorqueOverrideLatAccelFactor'] as num?)?.toDouble();
    // car make and flags (carParams is only published every ~50 s)
    brand = data['CarBrand'] as String? ?? brand;
    carFlags = (data['CarFlags'] as num?)?.toInt() ?? carFlags;
    openpilotLongitudinal = data['OpenpilotLongitudinalControl'] as bool?;
    // no notify — picked up on next modelV2
  }

  void applyLongitudinalPlanSP(Map<String, dynamic> data) {
    final sl = data['speedLimit'] as Map<String, dynamic>? ?? const {};
    final resolver = sl['resolver'] as Map<String, dynamic>? ?? const {};
    final assist = sl['assist'] as Map<String, dynamic>? ?? const {};
    speedLimit = (resolver['speedLimit'] as num?)?.toDouble() ?? 0.0;
    speedLimitLast = (resolver['speedLimitLast'] as num?)?.toDouble() ?? 0.0;
    speedLimitOffset = (resolver['speedLimitOffset'] as num?)?.toDouble() ?? 0.0;
    speedLimitValid = resolver['speedLimitValid'] as bool? ?? false;
    speedLimitLastValid = resolver['speedLimitLastValid'] as bool? ?? false;
    speedLimitFinalLast = (resolver['speedLimitFinalLast'] as num?)?.toDouble() ?? 0.0;
    speedLimitSource = resolver['source'] as String? ?? 'none';
    speedLimitAssistState = assist['state'] as String? ?? 'disabled';
    slaActive = assist['active'] as bool? ?? false;
    slaTarget = (assist['vTarget'] as num?)?.toDouble() ?? 0.0;
    speedSource = data['longitudinalPlanSource'] as String? ?? '';
    final smart = data['smartCruiseControl'];
    bool flag(String part, String name) => smart is Map && smart[part] is Map && smart[part][name] == true;
    visionCurveOn = flag('vision', 'enabled');
    visionCurveActive = flag('vision', 'active');
    mapCurveOn = flag('map', 'enabled');
    mapCurveActive = flag('map', 'active');
    curveOn = flag('curve', 'enabled');
    curveActive = flag('curve', 'active') || flag('curve', 'governorActive');
    final alerts = data['e2eAlerts'];
    if (alerts is Map && (alerts['greenLightAlert'] == true || alerts['leadDepartAlert'] == true)) {
      _roadAlert = alerts['greenLightAlert'] == true ? RoadAlert.greenLight : RoadAlert.leadDeparting;
      _roadAlertSince = appNow();
    }
    modelSpeedOff = data['modelSpeedOff'] as bool? ?? false;
    hasLegacySpeedSetting = data.containsKey('modelSpeedOff');
    accelerationLift = (data['accelerationControlBoostRequested'] as num?)?.toDouble();
    if ((speedLimitValid && speedLimit > 0) || (speedLimitLastValid && speedLimitLast > 0)) speedLimitSeen = true;
    // no notify — picked up on next modelV2
  }

  /// blendful.py: the line fades in and out as Blendful starts and stops trusting the lane lines
  void applyModelDataV2SP(Map<String, dynamic> data) {
    final trust = (data['blendfulTrust'] as num?)?.toDouble() ?? 0.0;
    // first-order filter, tau 0.3 s at 20 Hz
    blendfulFade += 0.143 * ((trust > 0 ? 1.0 : 0.0) - blendfulFade);
    if (trust <= 0) return;  // keep the last values for the fade out
    blendfulTrust = trust;
    blendfulLeftProb = (data['blendfulLeftProb'] as num?)?.toDouble() ?? 0.0;
    blendfulRightProb = (data['blendfulRightProb'] as num?)?.toDouble() ?? 0.0;
    blendfulLaneWidth = (data['blendfulLaneWidth'] as num?)?.toDouble() ?? 0.0;
    // no notify; picked up on next modelV2
  }

  void applyLiveMapDataSP(Map<String, dynamic> data) {
    speedLimitAheadValid = data['speedLimitAheadValid'] as bool? ?? false;
    speedLimitAhead = (data['speedLimitAhead'] as num?)?.toDouble() ?? 0.0;
    speedLimitAheadDistance = (data['speedLimitAheadDistance'] as num?)?.toDouble() ?? 0.0;
    roadName = data['roadName'] as String? ?? '';
    // no notify — picked up on next modelV2
  }

  void applyCarParams(Map<String, dynamic> data) {
    brand = data['brand'] as String? ?? '';
    carFlags = (data['flags'] as num?)?.toInt() ?? 0;
  }

  /// mici driver_state.py get_driver_data + _update_state
  void applyLateralTorqueParameters(Map<String, dynamic> data) {
    torqueParamsSeen = true;
    torqueParamsValid = data['valid'] == true;
    _learnedFriction = (data['frictionCoefficientFiltered'] as num?)?.toDouble() ?? 0.0;
    _learnedLatAccelFactor = (data['latAccelFactorFiltered'] as num?)?.toDouble() ?? 0.0;
  }

  /// [valid]: the message's own flag, as the comma's screen checks it
  void applyVehicleParameters(Map<String, dynamic> data, {required bool valid}) {
    roadRoll = valid ? (data['roll'] as num?)?.toDouble() ?? 0.0 : 0.0;
  }

  /// [external]: from the better receiver some commas have, which wins over the other
  void applyGps(Map<String, dynamic> data, {required bool external, required bool valid}) {
    if (!external && _externalGps) return;
    if (external) _externalGps = valid;
    gpsSeen = valid;
    if (!valid) {
      gpsAltitude = gpsBearing = null;
      return;
    }
    double of(String key) => (data[key] as num?)?.toDouble() ?? 0.0;
    // the external receiver says how sure it is; 0 there means no position
    gpsAltitude = external && of('horizontalAccuracy') == 0 ? null : of('altitude');
    gpsBearing = of('bearingAccuracyDeg') == 180 ? null : of('bearingDeg');
    gpsBadge.applyGps(speed: of('speed'), speedAccuracy: of('speedAccuracy'), now: appNow());
  }

  void applyDriverStateV2(Map<String, dynamic> data) {
    final face = (data[driverOnRight ? 'rightDriverData' : 'leftDriverData'] as Map?)?['faceOrientation'];
    if (face is! List || face.length < 3) return;
    driverFaceSeen = true;
    driverFaceFade = (driverFaceFade + 0.2 * ((dmActive ? 0.0 : 0.5) - driverFaceFade)).clamp(0.0, 1.0).toDouble();
    const up = [0.9, 0.4, 0.4], down = [0.7, 0.4, 0.4];
    for (var i = 0; i < 3; i++) {
      final v = (face[i] as num?)?.toDouble() ?? 0.0;
      final scaled = v * (v < 0 ? down[i] : up[i]);
      driverPoseChange[i] = (driverPose[i] - scaled).abs();
      driverPose[i] = 0.8 * scaled + 0.2 * driverPose[i];
    }
  }

  void applyDriverMonitoringState(Map<String, dynamic> data) {
    dmSeen = true;
    var pitch = 0.0, yaw = 0.0;
    final vision = data['visionPolicyState'];
    if (vision is Map) {
      // current openpilot: one state per monitoring policy
      dmActive = data['activePolicy'] == 'vision';
      dmPolicy = data['activePolicy'] as String? ?? '';
      dmFaceDetected = vision['faceDetected'] as bool? ?? false;
      dmAwarenessPercent = (vision['awarenessPercent'] as num?)?.toDouble() ?? 100.0;
      final pose = vision['pose'];
      if (pose is Map) {
        pitch = (pose['pitch'] as num?)?.toDouble() ?? 0.0;
        yaw = (pose['yaw'] as num?)?.toDouble() ?? 0.0;
      }
    } else {
      // older openpilot: flat fields and no head pose
      dmActive = data['isActiveMode'] as bool? ?? true;
      dmFaceDetected = data['faceDetected'] as bool? ?? false;
      dmAwarenessPercent = ((data['awarenessStatus'] as num?)?.toDouble() ?? 1.0) * 100;
    }

    // the device adds 6 degrees of upward pitch and undoes the yaw sign flip
    final isRhd = data['isRHD'] as bool? ?? false;
    driverOnRight = isRhd;
    pitch += 6 * math.pi / 180;
    yaw *= isRhd ? 1 : -1;
    final target = math.atan2(pitch * 2, yaw) * 180 / math.pi;
    // smooth, turning the short way round
    final diff = (target - dmRotationDeg + 180) % 360 - 180;
    dmRotationDeg += 0.35 * diff;
  }

  /// attention has started to run down (driver_state.py AWARENESS_UNFULL_PERCENT)
  bool get dmAwarenessUnfull => dmActive && dmAwarenessPercent < 95;

  void applyCarControl(Map<String, dynamic> data) {
    latActive = data['latActive'] as bool? ?? false;
    longActive = data['longActive'] as bool? ?? false;
    cruiseOverride = data['cruiseControl']?['override'] == true;
    accelCommand = (data['actuators']?['accel'] as num?)?.toDouble() ?? 0.0;
    targetSteeringAngleDeg = (data['actuators']?['steeringAngleDeg'] as num?)?.toDouble() ?? 0.0;
    if (targetSteeringAngleDeg != 0) _controlAngleSeen = true;
  }

  /// lane_centering_indicator.py: shown while lane centering is on and steering
  void applyCarControlSP(Map<String, dynamic> data) {
    final lc = data['laneCentering'];
    if (lc is! Map<String, dynamic>) return;  // a branch without lane centering
    laneCenteringSeen = true;
    if (!(paramsSeen && laneCenteringEnabled && latActive)) {
      laneCentering.hide();
      return;
    }
    laneCentering.update(LaneCenteringSample.fromJson(lc), vEgo, clock());
  }

  /// lane centering is on and its data is arriving, whether or not it is steering now
  bool get laneCenteringAvailable => laneCenteringSeen && paramsSeen && laneCenteringEnabled;

  bool get angleCapable => brand == 'rivian' && (carFlags & rivianAngleHarnessFlag) != 0;

  /// lateral_mode.py: on an angle-capable Rivian while MADS steers, the car sends no CAN
  /// torque when it steers on its angle channel
  void applyCarOutput(Map<String, dynamic> data) {
    final out = data['actuatorsOutput'];
    torqueOutput = out is Map ? ((out['torque'] as num?)?.toDouble() ?? 0.0) : 0.0;
    sentSteeringAngleDeg = out is Map ? (out['steeringAngleDeg'] as num?)?.toDouble() : null;
    if (!angleCapable || !latActive) {
      lateralMode = null;
      return;
    }
    if (forceTorqueSteer) {
      _zeroTorqueCount = 0;
      lateralMode = LateralMode.torque;
      return;
    }
    final actuators = data['actuatorsOutput'] as Map<String, dynamic>? ?? const {};
    final torque = (actuators['torqueOutputCan'] as num?)?.toDouble() ?? 0.0;
    if (torque == 0) {
      _zeroTorqueCount = _zeroTorqueCount + 1 > zeroTorqueHold ? zeroTorqueHold : _zeroTorqueCount + 1;
    } else {
      _zeroTorqueCount = 0;
    }
    lateralMode = _zeroTorqueCount >= zeroTorqueHold ? LateralMode.angle : LateralMode.torque;
  }

  // -- derived values --

  /// the radar's primary lead car, or null when there is none
  Map<String, dynamic>? get activeLead {
    final lead = leadOne;
    return isLeadPresent(lead) ? lead : null;
  }

  /// the lead has been matched to a radar track within the last [leadRadarHold]
  bool get leadRadarRecent {
    final seen = leadRadarSeenAt;
    return activeLead != null && seen != null && clock().difference(seen) <= leadRadarHold;
  }

  /// how openpilot is steering right now, or null when it is not steering.
  /// an angle-capable Rivian switches between the two while driving; other cars
  /// report the controller they use
  LateralMode? get steeringMode {
    if (!latActive) return null;
    if (lateralMode != null) return lateralMode;
    if (lateralControlKind == 'angleState') return LateralMode.angle;
    if (lateralControlKind == 'torqueState') return LateralMode.torque;
    return null;
  }

  /// steering effort for the torque bar, -1..1 (mici torque_bar.py).
  /// angle and curvature control have no torque, so the device estimates it from
  /// lateral acceleration; it also removes road roll, which opview is not sent
  double get torqueBarValue {
    if (lateralControlKind == 'angleState' || lateralControlKind == 'curvatureState') {
      if (!latActive) return 0.0;
      final desiredLateralAccel = desiredCurvature * vEgo * vEgo;
      return (desiredLateralAccel / defaultMaxLatAccel).clamp(-1.0, 1.0).toDouble();
    }
    return (-torqueOutput).clamp(-1.0, 1.0).toDouble();
  }

  /// speed conversion for the current unit
  double get speedConv => isMetric ? msToKph : msToMph;

  /// show the speed limit sign (speed_limit.py: SpeedLimitMode != off)
  bool get showSpeedLimit => paramsSeen && speedLimitMode != speedLimitModeOff;

  /// the speed limit sign or pill, under the app's speed limit setting; never while
  /// speed limits are turned off on the comma
  bool speedLimitVisible(SpeedLimitDisplay setting) {
    if (setting == SpeedLimitDisplay.off || !showSpeedLimit) return false;
    if (setting == SpeedLimitDisplay.always || speedLimitSeen) return true;
    return (speedLimitValid && speedLimit > 0) || (speedLimitLastValid && speedLimitLast > 0);
  }

  /// show the road name pill (road_name.py)

  /// show the road name pill: turned on in the app, and the comma's maps have a name for this road
  bool get showRoadName => shows(ScreenPart.roadName) && roadName.isNotEmpty;

  /// display speed in current unit (km/h or mph); sunnypilot speed_renderer.py:
  /// the dash speed unless "Always Display True Speed" is on, then the wheel speed,
  /// less the learned over-read when live speed correction is on
  double get displaySpeed => math.max(0.0, _shownSpeedMs * (isMetric ? msToKph : msToMph));

  double get _shownSpeedMs {
    double v;
    if (vEgoClusterSeen && !trueVEgoUI) {
      v = vEgoCluster;
    } else if (liveSpeedCorrection) {
      v = vEgo - cruiseSpeedOffsetKph / msToKph;
    } else {
      v = vEgo;
    }
    return math.max(0.0, v);
  }

  /// openpilot is steering, going by MADS where the car has it (ui_state.py lateral_active)
  bool get lateralActive =>
      madsSeen && madsAvailable ? madsEnabled && madsState != 'paused' : status == UIStatus.engaged || status == UIStatus.latOnly;

  /// raw cruise speed in kph (before unit conversion)
  double get _rawSetSpeed => vCruiseCluster != 0.0 ? vCruiseCluster : vCruiseDEPRECATED;

  /// is cruise actively set
  bool get isCruiseSet => _rawSetSpeed > 0 && _rawSetSpeed < setSpeedNA;

  /// cruise set speed in current unit
  double get setSpeed {
    final s = _rawSetSpeed;
    if (!isCruiseSet) return s;
    return isMetric ? s : s * kmToMile;
  }

  /// the speed Speed Limit Assist holds the truck to, in the current unit, while that is not the set speed: below it,
  /// or above it while the limit is what the planner follows (hud_renderer.py _draw_adjusted_speed); null otherwise
  double? get adjustedSpeed {
    if (!isCruiseSet || !slaActive) return null;
    final v = slaTarget * speedConv;
    final below = v > 0 && v < setSpeed - 0.5;
    final above = v > setSpeed + 0.5 && speedSource == 'speedLimitAssist';
    return below || above ? v : null;
  }

  /// the path is coloured by the speed change the model plans (green speeding up, orange slowing), as on the comma:
  /// whenever openpilot controls the speed on branches without Experimental mode, else in that mode
  bool get pathShowsAcceleration => openpilotLongitudinal ?? experimentalMode;

  /// is cruise available (not -1)
  bool get isCruiseAvailable => _rawSetSpeed != -1;

  /// how confident the driving model is that no takeover is coming, 0..1
  /// (confidence_ball.py): steering only counts steer overrides, cruise only
  /// counts brake disengages, engaged counts both
  double get confidenceTarget {
    switch (status) {
      case UIStatus.latOnly:
        return 1 - steerOverrideProb;
      case UIStatus.longOnly:
        return 1 - brakeDisengageProb;
      case UIStatus.disengaged:
      case UIStatus.engaged:
      case UIStatus.override_:
        return (1 - brakeDisengageProb) * (1 - steerOverrideProb);
    }
  }

  /// sideways acceleration openpilot wants and what the car is doing, m/s^2, from
  /// controlsState's curvatures, less what the road's tilt gives, as the 3X's developer figures count it;
  /// the same in angle and torque mode
  double get latAccelWant => desiredCurvature * vEgo * vEgo - roadRoll * 9.81;
  double get latAccelGot => curvature * vEgo * vEgo - roadRoll * 9.81;

  /// samples kept for the Detailed layout's traces: ten seconds at the model rate
  static const historyLength = 200;

  void _recordHistory() {
    void push(List<double> list, double v) {
      list.add(v.isFinite ? v : 0.0);
      if (list.length > historyLength) list.removeAt(0);
    }
    push(latAccelWantHistory, latActive ? latAccelWant : 0.0);
    push(latAccelGotHistory, latAccelGot);
    push(accelCommandHistory, longActive ? accelCommand : 0.0);
    push(accelActualHistory, aEgo);
  }

  // -- helpers --

  /// the largest number in a list, 0 for none
  double _largest(dynamic list) {
    var m = 0.0;
    if (list is List) {
      for (final v in list) {
        final d = (v as num?)?.toDouble() ?? 0.0;
        if (d > m) m = d;
      }
    }
    return m;
  }

  /// Clear [target] and refill from [source] — reuses the existing list.
  void _fillDoubles(List<double> target, dynamic source) {
    target.clear();
    if (source is List) {
      for (final e in source) {
        target.add((e as num?)?.toDouble() ?? 0.0);
      }
    }
  }

  /// Clear [target] and refill from [source], ensuring exactly [n] elements.
  void _fillDoublesFixed(List<double> target, dynamic source, int n) {
    target.clear();
    if (source is List) {
      for (int i = 0; i < n && i < source.length; i++) {
        target.add((source[i] as num?)?.toDouble() ?? 0.0);
      }
    }
    while (target.length < n) {
      target.add(0.0);
    }
  }

  int _alertSizeFromString(dynamic v) {
    if (v is int) return v;
    if (v is String) {
      switch (v) {
        case 'none': return 0;
        case 'small': return 1;
        case 'mid': return 2;
        case 'full': return 3;
      }
    }
    return 0;
  }

  int _alertStatusFromString(dynamic v) {
    if (v is int) return v;
    if (v is String) {
      switch (v) {
        case 'normal': return 0;
        case 'userPrompt': return 1;
        case 'critical': return 2;
      }
    }
    return 0;
  }

}

/// whether a radarState lead (leadOne/leadTwo) reports a car. Upstream
/// openpilot calls the flag `status`; newer cereal (comma four forks) renamed it
/// to `present`. Accept either.
bool isLeadPresent(Map<String, dynamic>? lead) =>
    lead != null && (lead['present'] == true || lead['status'] == true);
