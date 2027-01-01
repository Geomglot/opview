// what the driving views and picture-in-picture share: how values are worded, and the small graph

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/onroad/lane_centering.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

/// the comma four's screen, the size the pills and the torque bar are given in
const commaFourWidth = 536.0;
const commaFourHeight = 240.0;

const _dimColor = Color(0xFF6E6E6E);
const _green = Color(0xFF3ADB6D);
const _orange = Color(0xFFFF9A3C);

/// comma four pixel size on a screen: its 536x240 display scaled to fit inside
double commaFourUnit(Size screen) => min(screen.height / commaFourHeight, screen.width / commaFourWidth);

/// shown for a value that is not available right now
const noValue = '–';

String formatTargetAngle(UIState st) {
  final target = st.targetAngle;
  return target == null ? noValue : formatSteeringAngle(target);
}

/// "12.3°", never "-0.0°"
String formatSteeringAngle(double deg) {
  final text = deg.toStringAsFixed(1);
  return '${text == '-0.0' ? '0.0' : text}°';
}

/// Acceleration Control's lift on the model's request. It does nothing while Legacy (Chill) is on.
(String, String, Color) accelLiftRow(UIState st) {
  final lift = st.accelerationLift;
  if (lift == null || !st.longActive) return ('Accel lift', noValue, _dimColor);
  if (st.modelSpeedOff) return ('Accel lift', 'model off', _dimColor);
  return ('Accel lift', formatAccel(lift), lift > 0.005 ? _green : Colors.white);
}

/// "-0.42 m/s²"; never "-0.00"
String formatAccel(double v) {
  final text = v.toStringAsFixed(2);
  return '${text == '-0.00' ? '0.00' : text} m/s²';
}

/// "0.82 / 0.79"
String formatAccelPair(double want, double got) {
  String f(double v) {
    final t = v.toStringAsFixed(2);
    return t == '-0.00' ? '0.00' : t;
  }
  return '${f(want)} / ${f(got)}';
}

/// relaxed / standard / aggressive, capitalised
String formatPersonality(String p) => p.isEmpty ? noValue : '${p[0].toUpperCase()}${p.substring(1)}';

/// P R N D, or the name for anything else
String formatGear(String gear) {
  switch (gear) {
    case 'park':
      return 'P';
    case 'reverse':
      return 'R';
    case 'neutral':
      return 'N';
    case 'drive':
      return 'D';
    case '':
    case 'unknown':
      return noValue;
    default:
      return gear.toUpperCase();
  }
}

/// seconds until the lead is reached at the current closing speed, or null when not closing
double? timeToLead(double dRel, double vRel) => vRel < -0.1 ? dRel / -vRel : null;

/// Wi-Fi / cell strength as 0..4 bars
int networkBars(String strength) {
  switch (strength) {
    case 'poor':
      return 1;
    case 'moderate':
      return 2;
    case 'good':
      return 3;
    case 'great':
      return 4;
    default:
      return 0;
  }
}

/// lead car box and numbers show whenever openpilot is doing something (steering
/// only, cruise only, fully engaged, or overridden), not while disengaged
bool showsLead(UIStatus status) => status != UIStatus.disengaged;

/// shown in each lead pill while there is no lead to report
const noLeadValue = '– –';

/// following time in seconds, or a dash when standing still
String formatLeadGap(double dRel, double vEgo) => vEgo > 0.5 ? '${(dRel / vEgo).toStringAsFixed(1)} s' : '–';

/// speed difference to the lead with its sign: "-3 mph" is closing, "+2 mph" is pulling away
String formatLeadRelSpeed(double vRel, double conv, String speedUnit) {
  final v = (vRel * conv).round();
  return '${v > 0 ? '+' : ''}$v $speedUnit';
}

/// the second lead car. Teal, unlike any warning or border colour, as openpilot only follows the first lead
const secondLeadTeal = Color(0xFF2DD4BF);

/// the speed limit to show, in m/s, or null when there is none
double? speedLimitToShow(UIState st) {
  if (st.speedLimitValid && st.speedLimit > 0) return st.speedLimit;
  if (st.speedLimitLastValid && st.speedLimitLast > 0) return st.speedLimitLast;
  return null;
}

/// what Speed Limit Assist is doing, in words
(String, Color) speedLimitAssistWords(UIState st) {
  if (st.speedLimitMode != speedLimitModeAssist) {
    return (switch (st.speedLimitMode) { speedLimitModeOff => 'off', speedLimitModeWarning => 'warning only', _ => 'info only' }, _dimColor);
  }
  if (st.slaPaused) return ('paused', _orange);
  return switch (st.speedLimitAssistState) {
    'active' => ('holding', _green),
    'adapting' => ('slowing', _green),
    'preActive' => ('confirm', _orange),
    'pending' => ('no limit yet', Colors.white),
    'inactive' => ('stepped aside', _orange),
    _ => ('standby', _dimColor),
  };
}

/// who controls the speed: the model, or the legacy (Chill) planner. Branches with the "Use Legacy (Chill) Speed
/// Control" setting say so in modelSpeedOff and never set experimentalMode; on older ones Experimental is the model.
bool legacySpeedControl(UIState st) => st.hasLegacySpeedSetting ? st.modelSpeedOff : !st.experimentalMode;

/// the Steering card's lane centering rows, from the indicator's latched half second summary
List<(String, String, Color)> laneCenteringRows(UIState st) {
  final lc = st.laneCentering;
  if (!lc.visible) {
    return const [('Centering', noValue, Colors.white), ('Push', noValue, Colors.white)];
  }
  final state = switch (lc.shownState) {
    LaneCenteringState.gated => 'no lines',
    LaneCenteringState.holding => lc.shownSingleLine ? 'clear of line' : 'centered',
    LaneCenteringState.correcting => lc.shownSingleLine ? 'one line' : 'correcting',
  };
  final String where;
  if (lc.shownSingleLine) {
    where = 'line ${lc.shownLineSide > 0 ? 'R' : 'L'}';
  } else {
    final (amount, unit) = lc.offsetParts(isMetric: st.isMetric);
    where = amount.isEmpty ? (unit.isEmpty ? noValue : unit) : '$amount $unit';
  }
  final push = lc.shownState == LaneCenteringState.correcting
      ? '${lc.shownPush >= 0 ? '▶' : '◀'} ${lc.pushText} m/s²'
      : noValue;
  return [
    ('Centering', '$state · $where', lc.shownColor),
    ('Push', push, lc.shownState == LaneCenteringState.correcting ? lc.shownColor : Colors.white),
  ];
}

/// two lines over a fixed range, with a faint zero line
class TracePainter extends CustomPainter {
  final List<double> want;
  final List<double> got;
  final Color gotColor;
  final double lo;
  final double hi;
  final double unit;
  final int _wantLength;
  final double _wantLast;
  final double _gotLast;

  TracePainter({
    required this.want,
    required this.got,
    required this.gotColor,
    required this.lo,
    required this.hi,
    required this.unit,
  })  : _wantLength = want.length,
        _wantLast = want.isEmpty ? 0 : want.last,
        _gotLast = got.isEmpty ? 0 : got.last;

  @override
  void paint(Canvas canvas, Size size) {
    double y(double v) => size.height - ((v.clamp(lo, hi) - lo) / (hi - lo)) * size.height;
    canvas.drawLine(
      Offset(0, y(0)),
      Offset(size.width, y(0)),
      Paint()
        ..color = const Color(0x2EFFFFFF)
        ..strokeWidth = 0.5 * unit,
    );
    // always spread over the full ten seconds, so the newest sample is at the right edge
    final dx = size.width / (UIState.historyLength - 1);
    Path line(List<double> values) {
      final path = Path();
      final start = UIState.historyLength - values.length;
      for (var i = 0; i < values.length; i++) {
        final p = Offset((start + i) * dx, y(values[i]));
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      return path;
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    if (got.length > 1) {
      stroke
        ..color = gotColor
        ..strokeWidth = 1.4 * unit;
      canvas.drawPath(line(got), stroke);
    }
    if (want.length > 1) {
      // dashed: draw every other stretch of the path
      final dash = 2.5 * unit, gap = 2 * unit;
      stroke
        ..color = Colors.white
        ..strokeWidth = 1.1 * unit;
      for (final metric in line(want).computeMetrics()) {
        for (double d = 0; d < metric.length; d += dash + gap) {
          canvas.drawPath(metric.extractPath(d, min(d + dash, metric.length)), stroke);
        }
      }
    }
  }

  @override
  bool shouldRepaint(TracePainter old) =>
      old._wantLength != _wantLength || old._wantLast != _wantLast || old._gotLast != _gotLast || old.unit != unit;
}
