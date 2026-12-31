// The comma 3X's developer figures: a column down the right side and a bar along the bottom, as "Developer UI" on the
// comma is set. Ported from sunnypilot selfdrive/ui/sunnypilot/onroad/developer_ui

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

const developerBarHeight = 61.0;

/// how far the bar along the bottom lifts what sits above it
const developerBarLift = 60.0;

const _green = Color(0xFF00FF00);
const _orange = Color(0xFFFFBC00);
const _red = Color(0xFFE62937); // raylib's RED
const _overriding = Color(0xFF919B95);

typedef DeveloperFigure = ({String label, String value, String unit, Color color});

DeveloperFigure _figure(String label, String value, [String unit = '', Color color = Colors.white]) =>
    (label: label, value: value, unit: unit, color: color);

/// -0.00 reads as 0.00
String _fixed(double v, int digits) {
  final t = v.toStringAsFixed(digits);
  return double.parse(t) == 0 && t.startsWith('-') ? t.substring(1) : t;
}

double _of(Map<String, dynamic>? lead, String key) => (lead?[key] as num?)?.toDouble() ?? 0.0;

/// "NE" for 45
String compassPoint(double bearing) {
  if (bearing <= 22.5 || bearing >= 337.5) return 'N';
  if (bearing < 67.5) return 'NE';
  if (bearing <= 112.5) return 'E';
  if (bearing < 157.5) return 'SE';
  if (bearing <= 202.5) return 'S';
  if (bearing < 247.5) return 'SW';
  if (bearing <= 292.5) return 'W';
  return 'NW';
}

/// "NE | 45\u00B0"
String formatBearing(double? bearing) => bearing == null ? 'OFF | -' : '${compassPoint(bearing)} | ${bearing.round()}\u00B0';

List<DeveloperFigure> developerColumn(UIState st) {
  final lead = isLeadPresent(st.leadOne) ? st.leadOne : null;
  final dRel = _of(lead, 'dRel'), vRel = _of(lead, 'vRel');
  final angle = st.steeringAngleDeg.abs();
  final steering = !st.latActive ? Colors.white : (st.steeringPressed ? _overriding : _green);
  Color byAngle(Color otherwise) => angle > 180 ? _red : (angle > 90 ? _orange : otherwise);
  return [
    _figure('REL DIST', lead == null ? '-' : _fixed(dRel, 0), 'm',
        lead == null ? Colors.white : (dRel < 5 ? _red : (dRel < 15 ? _orange : Colors.white))),
    _figure('REL SPEED', lead == null ? '-' : _fixed(vRel * st.speedConv, 0), st.isMetric ? 'km/h' : 'mph', _closing(lead, vRel)),
    _figure('REAL STEER', '${_fixed(st.steeringAngleDeg, 1)}\u00B0', '', byAngle(steering)),
    if (st.lateralControlKind == 'torqueState')
      _figure('DESIRED L.A.', st.latActive ? _fixed(st.latAccelWant, 2) : '-', 'm/s^2', steering)
    else if (st.lateralControlKind == 'angleState' || st.lateralControlKind == 'pidState')
      _figure('DESIRED STEER', st.latActive ? '${_fixed(st.desiredSteerDeg, 1)}\u00B0' : '-', '',
          st.latActive ? byAngle(_green) : Colors.white),
    _figure('ACTUAL L.A.', _fixed(st.latAccelGot, 2), 'm/s^2', steering),
  ];
}

Color _closing(Map<String, dynamic>? lead, double vRel) =>
    lead == null || vRel >= 0 ? Colors.white : (vRel < -4.4704 ? _red : _orange);

List<DeveloperFigure> developerBar(UIState st) {
  final lead = isLeadPresent(st.leadOne) ? st.leadOne : null;
  final vRel = _of(lead, 'vRel');
  final learned = !st.torqueParamsByHand && st.torqueParamsValid ? _green : Colors.white;
  return [
    _figure('ACC.', _fixed(st.aEgo, 1), 'm/s^2'),
    _figure('L.S.', lead == null ? '-' : _fixed((vRel + st.vEgo) * st.speedConv, 0), st.isMetric ? 'km/h' : 'mph', _closing(lead, vRel)),
    if (st.lateralControlKind == 'torqueState') ...[
      if (st.torqueParamsSeen || st.torqueParamsByHand) ...[
        _figure('FRIC.', _fixed(st.friction, 3), '', learned),
        _figure('L.A.F.', _fixed(st.latAccelFactor, 3), '', learned),
      ],
    ] else ...[
      _figure('E.T.', _fixed(st.steeringTorqueEps.abs(), 1), 'N\u00B7dm'),
      if (st.gpsSeen) _figure('B.D.', formatBearing(st.gpsBearing)),
    ],
    if (st.gpsSeen) _figure('ALT.', st.gpsAltitude == null ? '-' : _fixed(st.gpsAltitude!, 1), 'm'),
  ];
}

class DeveloperUi extends StatelessWidget {
  final UIState uiState;
  final double scale;

  const DeveloperUi({super.key, required this.uiState, required this.scale});

  static const _columnWidth = 184.0;

  TextStyle _style(double size, [Color color = Colors.white]) =>
      TextStyle(color: color, fontSize: size * scale, fontWeight: FontWeight.bold, height: 1.0);

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      if (uiState.developerUiRight)
        Positioned(
          key: const ValueKey('developerColumn'),
          top: 260 * scale,
          right: 0,
          width: (_columnWidth + 40) * scale,
          child: Column(children: [for (final f in developerColumn(uiState)) _inColumn(f)]),
        ),
      if (uiState.developerUiBottom)
        Positioned(
          key: const ValueKey('developerBar'),
          left: 0,
          right: 0,
          bottom: 0,
          height: developerBarHeight * scale,
          child: ColoredBox(
            color: const Color(0x64000000),
            // the comma's screen is wide enough; a narrower one shrinks the row
            child: LayoutBuilder(
              builder: (context, c) => FittedBox(
                fit: BoxFit.scaleDown,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: c.maxWidth),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [for (final f in developerBar(uiState)) _inBar(f)],
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }

  /// the label over the value, with the unit on its side at the right
  Widget _inColumn(DeveloperFigure f) {
    Widget fit(Widget child) => FittedBox(fit: BoxFit.scaleDown, child: child);
    return SizedBox(
      height: 130 * scale,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: _columnWidth * scale,
          child: Column(children: [
            SizedBox(height: 45 * scale, child: Center(child: fit(Text(f.label, style: _style(28))))),
            SizedBox(height: 66 * scale, child: Center(child: fit(Text(f.value, style: _style(60, f.color))))),
          ]),
        ),
        Padding(
          padding: EdgeInsets.only(top: 45 * scale),
          child: SizedBox(
            width: 32 * scale,
            height: 66 * scale,
            child: Center(child: RotatedBox(quarterTurns: 3, child: fit(Text(f.unit, style: _style(28))))),
          ),
        ),
      ]),
    );
  }

  Widget _inBar(DeveloperFigure f) => Padding(
        padding: EdgeInsets.symmetric(horizontal: 12 * scale),
        child: Text.rich(
          TextSpan(style: _style(38), children: [
            TextSpan(text: '${f.label} '),
            TextSpan(text: f.value, style: TextStyle(color: f.color)),
            if (f.unit.isNotEmpty) TextSpan(text: ' ${f.unit}'),
          ]),
          maxLines: 1,
        ),
      );
}
