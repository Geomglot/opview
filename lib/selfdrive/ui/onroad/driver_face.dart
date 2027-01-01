// The driver's face at the bottom of the comma 3X's screen: it turns as the driver's head does, and is bright while the
// camera is watching. Ported from openpilot selfdrive/ui/onroad/driver_state.py

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

const _button = 192.0;
const _image = 144.0;
const _arcLength = 133.0;

const _face = [
  [-5.98, -51.20], [-17.64, -49.14], [-23.81, -46.40], [-29.98, -40.91], [-32.04, -37.49], [-34.10, -32.00], [-36.16, -21.03],
  [-36.16, 6.40], [-35.47, 10.51], [-32.73, 19.43], [-29.30, 26.29], [-24.50, 33.83], [-19.01, 41.37], [-14.21, 46.17],
  [-12.16, 47.54], [-4.61, 49.60], [4.99, 49.60], [12.53, 47.54], [14.59, 46.17], [19.39, 41.37], [24.87, 33.83],
  [29.67, 26.29], [33.10, 19.43], [35.84, 10.51], [36.53, 6.40], [36.53, -21.03], [34.47, -32.00], [32.42, -37.49],
  [30.36, -40.91], [24.19, -46.40], [18.02, -49.14], [6.36, -51.20], [-5.98, -51.20],
];
const _faceDepth = 8.0;

/// the face's outline about the icon's centre, in comma 3X pixels, turned by [pose] (pitch, yaw, roll in radians)
List<Offset> driverFaceOutline(List<double> pose, double fade) {
  final a = [for (final v in pose) v * (1 - fade)];
  final (sinY, sinX, sinZ) = (sin(a[0]), sin(a[1]), sin(a[2]));
  final (cosY, cosX, cosZ) = (cos(a[0]), cos(a[1]), cos(a[2]));
  final r = [
    [cosX * cosZ, cosX * sinZ, -sinX],
    [-sinY * sinX * cosZ - cosY * sinZ, -sinY * sinX * sinZ + cosY * cosZ, -sinY * cosX],
    [cosY * sinX * cosZ - sinY * sinZ, cosY * sinX * sinZ + sinY * cosZ, cosY * cosX],
  ];
  return [
    for (final [x, y] in _face)
      () {
        double turned(int i) => r[i][0] * x + r[i][1] * y + r[i][2] * _faceDepth;
        final z = turned(2) * (1 - fade) + _faceDepth * fade;
        return Offset(turned(0), turned(1)) * ((z - _faceDepth) / 120 + 1);
      }(),
  ];
}

class DriverFace extends StatelessWidget {
  final UIState uiState;
  final double scale;

  /// raised by this much, clear of the developer figures along the bottom
  final double lift;

  const DriverFace({super.key, required this.uiState, required this.scale, this.lift = 0});

  @override
  Widget build(BuildContext context) {
    final st = uiState;
    if (!st.shows(ScreenPart.driverFace) || !st.driverFaceSeen || st.alertSize != 0) return const SizedBox.shrink();
    final edge = uiBorderSize * scale;
    return Positioned(
      key: const ValueKey('driverFace'),
      left: st.driverOnRight ? null : edge,
      right: st.driverOnRight ? edge : null,
      bottom: edge + lift * scale,
      width: _button * scale,
      height: _button * scale,
      child: CustomPaint(
        foregroundPainter: _FacePainter(st, scale),
        child: DecoratedBox(
          decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x46000000)),
          child: Center(
            child: Image.asset('assets/icons/driver_face.png',
                width: _image * scale, height: _image * scale, opacity: AlwaysStoppedAnimation(st.dmActive ? 0.65 : 0.2)),
          ),
        ),
      ),
    );
  }
}

class _FacePainter extends CustomPainter {
  final UIState st;
  final double scale;
  final int _version;

  _FacePainter(this.st, this.scale) : _version = st.version;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(Path()..addPolygon(driverFaceOutline(st.driverPose, st.driverFaceFade), true),
        line..strokeWidth = 5.2..color = Colors.white.withValues(alpha: st.dmActive ? 0.65 : 0.2));

    // how far the head is turned: a bulge to the side, and one up or down; thicker while it moves
    final on = st.enabled;
    line.color = (on ? const Color(0xFF1AF242) : const Color(0xFF8B8B8B)).withValues(alpha: 0.4 * (1 - st.driverFaceFade));
    double turned(int i) => sin(st.driverPose[i] * (1 - st.driverFaceFade));
    void bulge(int axis, Rect Function(double d) box, double start) {
      final d = -turned(axis) * _arcLength / 2;
      if (d == 0) return;
      line.strokeWidth = 6.7 + 12 * min(1.0, st.driverPoseChange[axis] * 5);
      canvas.drawArc(box(d), start, pi, false, line);
    }

    const r = _arcLength / 2;
    bulge(1, (d) => Rect.fromLTRB(min(d, 0), -r, max(d, 0), r), turned(1) > 0 ? pi / 2 : -pi / 2);
    bulge(0, (d) => Rect.fromLTRB(-r, min(d, 0), r, max(d, 0)), turned(0) > 0 ? pi : 0);
  }

  @override
  bool shouldRepaint(_FacePainter old) => old._version != _version || old.scale != scale;
}
