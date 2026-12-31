// steering wheel / experimental mode button, top right (display only, not tappable)
// ported from openpilot selfdrive/ui/onroad/exp_button.py with the sunnypilot
// Rivian angle/torque tint from selfdrive/ui/sunnypilot/onroad/lateral_mode.py
//
// all layout at 1080p reference, scaled by screenHeight/1080.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

const _borderSize = 30.0;
const _buttonSize = 192.0;
const _iconSize = 144.0;

const angleColor = Color(0xFF3ADB6D);   // green
const torqueColor = Color(0xFF4D9DFF);  // blue

/// tint for the wheel, or null when MADS is not steering an angle-capable Rivian
Color? wheelTint(LateralMode? mode) => switch (mode) {
      LateralMode.angle => angleColor,
      LateralMode.torque => torqueColor,
      null => null,
    };

class ExpButton extends StatelessWidget {
  final UIState uiState;
  final double scale;

  const ExpButton({super.key, required this.uiState, required this.scale});

  @override
  Widget build(BuildContext context) {
    // branches with the Legacy (Chill) setting have no Experimental mode, and with it went this button; the comma then
    // shows a wheel only on a Rivian that can steer by angle (steering_mode_button.py)
    if (uiState.hasLegacySpeedSetting) return _steeringModeWheel();

    final exp = uiState.experimentalMode;
    final alpha = (uiState.engageable || uiState.enabled) ? 255 : 180;
    final tint = wheelTint(uiState.lateralMode);
    final iconColor = (tint != null && !exp ? tint : Colors.white).withAlpha(alpha);
    final size = _buttonSize * scale;

    return Positioned(
      top: _borderSize * scale,
      right: _borderSize * scale,
      width: size,
      height: size,
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xA6000000),
          // tinting the coloured experimental icon is invisible, so it gets a ring instead
          border: tint != null && exp ? Border.all(color: tint.withAlpha(alpha), width: 8 * scale) : null,
        ),
        alignment: Alignment.center,
        child: Image.asset(
          exp ? 'assets/icons/experimental.png' : 'assets/icons/chffr_wheel.png',
          width: _iconSize * scale,
          height: _iconSize * scale,
          color: iconColor,
          colorBlendMode: BlendMode.modulate,
        ),
      ),
    );
  }

  /// turns with the steering wheel; green for angle, blue for torque, white on override, dim while disengaged
  Widget _steeringModeWheel() {
    if (!uiState.angleCapable) return const SizedBox.shrink();
    final steering = uiState.status == UIStatus.engaged || uiState.status == UIStatus.latOnly;
    final tint = (steering ? wheelTint(uiState.lateralMode) : null) ?? Colors.white;
    return Positioned(
      key: const ValueKey('steeringModeWheel'),
      top: _borderSize * scale,
      right: _borderSize * scale,
      width: _buttonSize * scale,
      height: _buttonSize * scale,
      child: Container(
        decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xA6000000)),
        alignment: Alignment.center,
        child: Transform.rotate(
          angle: -uiState.steeringAngleDeg * pi / 180,
          child: Image.asset(
            'assets/icons/comma_wheel.png',
            width: 128 * scale,
            height: 128 * scale,
            color: tint.withValues(alpha: uiState.status == UIStatus.disengaged ? 0.32 : 1.0),
            colorBlendMode: BlendMode.modulate,
          ),
        ),
      ),
    );
  }
}
