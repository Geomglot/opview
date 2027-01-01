// HUD renderer — speed display + MAX cruise box
// ported from openpilot selfdrive/ui/onroad/hud_renderer.py
//
// all layout at 1080p reference, scaled by screenHeight/1080.
// one widget, two draw sections: set speed box + current speed.

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/selfdrive/ui/onroad/comma_badges.dart';
import 'package:opview/selfdrive/ui/onroad/exp_button.dart';
import 'package:opview/selfdrive/ui/onroad/road_name_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/speed_limit_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/turn_signal_renderer.dart';

// -- constants (hud_renderer.py) --

const _headerHeight = 300.0;
const _setSpeedWidthMetric = 200.0;
const _setSpeedWidthImperial = 172.0;
const _setSpeedHeight = 204.0;
const _fontCurrentSpeed = 176.0;
const _fontSpeedUnit = 66.0;
const _fontMaxSpeed = 40.0;
const _fontSetSpeed = 90.0;

// -- colors (hud_renderer.py:37-51) --

class HudColors {
  static const white = Color(0xFFFFFFFF);
  static const disengaged = Color(0xFF919B95);
  static const override_ = Color(0xFF919B95);
  static const engaged = Color(0xFF80D8A6);
  static const grey = Color(0xFFA6A6A6);
  static const darkGrey = Color(0xFF727272);
  static const blackTranslucent = Color(0xA6000000);
  static const whiteTranslucent = Color(0xC8FFFFFF);
  static const borderTranslucent = Color(0x4BFFFFFF);
  static const headerGradientStart = Color(0x72000000);
  static const headerGradientEnd = Color(0x00000000);
  // set speed while "Use Legacy (Chill) Speed Control" is on (model_speed_button.py MODEL_OFF_COLOR / MODEL_OFF_DIM_COLOR)
  static const modelOff = Color(0xFF7DC8FF);
  static const modelOffDim = Color(0x807DC8FF);
}

/// the set speed number's colour: light blue while "Use Legacy (Chill) Speed Control" is on (dim while cruise is not set),
/// as on the device; [normal] otherwise
Color setSpeedColor(UIState st, Color normal) =>
    !st.modelSpeedOff ? normal : (st.isCruiseSet ? HudColors.modelOff : HudColors.modelOffDim);

class HudRenderer extends StatelessWidget {
  final UIState uiState;
  final double scale;

  /// the app's speed limit setting, for the speed limit sign
  final SpeedLimitDisplay speedLimitDisplay;

  const HudRenderer({
    super.key,
    required this.uiState,
    required this.scale,
    this.speedLimitDisplay = SpeedLimitDisplay.auto,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        _headerGradient(),
        if (uiState.shows(ScreenPart.maxSpeed)) ...[
          if (uiState.isCruiseAvailable) _setSpeedBox(),
          if (uiState.adjustedSpeed case final speed?) _adjustedSpeedBox(speed),
        ],
        if (uiState.shows(ScreenPart.speed)) _currentSpeed(),
        if (uiState.shows(ScreenPart.wheel)) ExpButton(uiState: uiState, scale: scale),
        // sunnypilot extras (sunnypilot/onroad/hud_renderer.py render order)
        RoadNameRenderer(uiState: uiState, scale: scale),
        Positioned.fill(child: SpeedLimitRenderer(uiState: uiState, scale: scale, display: speedLimitDisplay)),
        if (uiState.shows(ScreenPart.curveBadges)) Positioned.fill(child: SmartCruiseBadges(uiState: uiState, scale: scale)),
        Positioned.fill(child: TurnSignalRenderer(uiState: uiState, scale: scale)),
        if (uiState.shows(ScreenPart.accelerationBar)) Positioned.fill(child: CustomPaint(painter: AccelerationBarPainter(uiState.accelerationBarValue, scale))),
      ],
    );
  }

  /// top gradient bar: black → transparent
  Widget _headerGradient() {
    return Positioned(
      top: 0, left: 0, right: 0,
      height: _headerHeight * scale,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [HudColors.headerGradientStart, HudColors.headerGradientEnd],
          ),
        ),
      ),
    );
  }

  double get _setSpeedWidth => uiState.isMetric ? _setSpeedWidthMetric : _setSpeedWidthImperial;
  double get _setSpeedLeft => 60.0 + (_setSpeedWidthImperial - _setSpeedWidth) / 2;

  Widget _adjustedSpeedBox(double speed) {
    return Positioned(
      left: _setSpeedLeft * scale,
      top: (45 + _setSpeedHeight + AdjustedSpeedBox.gap) * scale,
      child: AdjustedSpeedBox(speed: speed, driverOverride: uiState.cruiseOverride, width: _setSpeedWidth, scale: scale),
    );
  }

  /// MAX speed box: rounded rect with border, "MAX" + speed value
  Widget _setSpeedBox() {
    // colors depend on engagement status
    Color maxColor = HudColors.grey;
    Color speedColor = HudColors.darkGrey;
    if (uiState.isCruiseSet) {
      speedColor = HudColors.white;
      switch (uiState.status) {
        case UIStatus.engaged: maxColor = HudColors.engaged;
        case UIStatus.disengaged: maxColor = HudColors.disengaged;
        case UIStatus.override_: maxColor = HudColors.override_;
        case UIStatus.latOnly:
        case UIStatus.longOnly: break; // grey, as on the device
      }
      // Speed Limit Assist is holding the speed: green, or grey while the driver overrides
      if (uiState.slaActive) {
        maxColor = uiState.cruiseOverride ? HudColors.override_ : HudColors.engaged;
        speedColor = uiState.cruiseOverride ? HudColors.override_ : badgeGreen;
      }
    }

    final speedText = uiState.isCruiseSet ? '${uiState.setSpeed.round()}' : '\u2013';

    return Positioned(
      left: _setSpeedLeft * scale,
      top: 45 * scale,
      child: Container(
        width: _setSpeedWidth * scale,
        height: _setSpeedHeight * scale,
        decoration: BoxDecoration(
          color: HudColors.blackTranslucent,
          borderRadius: BorderRadius.circular(0.35 * _setSpeedHeight * scale / 2),
          border: Border.all(color: HudColors.borderTranslucent, width: 6 * scale),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('MAX',
              style: TextStyle(
                color: maxColor,
                fontSize: _fontMaxSpeed * scale,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
            Text(speedText,
              style: TextStyle(
                color: setSpeedColor(uiState, speedColor),
                fontSize: _fontSetSpeed * scale,
                fontWeight: FontWeight.bold,
                height: 1.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// current speed: big bold number, centered.
  /// device (hud_renderer.py) centres the number at y=180 and the unit at y=290 on screen,
  /// i.e. 150 and 260 inside the border, below the road name
  Widget _currentSpeed() {
    final speedText = '${uiState.displaySpeed.round()}';
    final unitText = uiState.isMetric ? 'km/h' : 'mph';

    return Stack(
      children: [
        Positioned(
          top: (150 - _fontCurrentSpeed / 2) * scale,
          left: 0,
          right: 0,
          child: Row(children: [
            const Expanded(child: SizedBox.shrink()),
            Text(speedText,
              style: TextStyle(
                color: HudColors.white,
                fontSize: _fontCurrentSpeed * scale,
                fontWeight: FontWeight.bold,
                height: 1.0,
              ),
            ),
            // beside the number, which stays centred
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: SpeedSourceBadge(source: uiState.gpsBadge.source, scale: scale),
              ),
            ),
          ]),
        ),
        Positioned(
          top: (260 - _fontSpeedUnit / 2) * scale,
          left: 0,
          right: 0,
          child: Text(unitText,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: HudColors.whiteTranslucent,
              fontSize: _fontSpeedUnit * scale,
              fontWeight: FontWeight.w500,
              height: 1.0,
            ),
          ),
        ),
      ],
    );
  }
}
