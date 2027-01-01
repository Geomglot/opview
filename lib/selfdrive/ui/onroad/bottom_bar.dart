// the bottom bar: the torque bar, the lane centering indicator, or nothing (AppSettings.bottomBar); a tap at the bottom centre of the screen moves to the next choice

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';

/// what a bottom bar choice draws right now
enum BottomBarShown { torque, laneCentering, none }

BottomBarShown shownBottomBar(BottomBar choice, UIState st) {
  switch (choice) {
    case BottomBar.torque:
      return BottomBarShown.torque;
    case BottomBar.laneCentering:
      return BottomBarShown.laneCentering;
    case BottomBar.auto:
      return st.laneCenteringAvailable ? BottomBarShown.laneCentering : BottomBarShown.torque;
    case BottomBar.off:
      return BottomBarShown.none;
  }
}

// torque bar, in comma four pixels (mici torque_bar.py uses a span of 12.7)
const torqueBarSpanDeg = 8.0;
const torqueBarRadius = 1200.0;
const torqueBarInset = 4.0;

/// a tap here moves to the next bottom bar choice: the middle half of the width, the bottom
/// [bottomBarTapHeight] of the height
const bottomBarTapWidth = 0.5;
const bottomBarTapHeight = 0.22;

bool inBottomBarTapZone(Offset p, Size screen) =>
    (p.dx - screen.width / 2).abs() <= screen.width * bottomBarTapWidth / 2 &&
    p.dy >= screen.height * (1 - bottomBarTapHeight);

/// the bottom bar's new choice for a moment after a tap, with a dot for each choice
class BottomBarPill extends StatelessWidget {
  final BottomBar choice;
  final double unit;  // comma four pixels

  const BottomBarPill({super.key, required this.choice, required this.unit});

  @override
  Widget build(BuildContext context) {
    const order = BottomBar.values;
    final i = order.indexOf(choice);
    return Container(
      key: const ValueKey('bottomBarPill'),
      padding: EdgeInsets.fromLTRB(16 * unit, 7 * unit, 16 * unit, 8 * unit),
      decoration: BoxDecoration(
        color: const Color(0xE0101010),
        borderRadius: BorderRadius.circular(14 * unit),
        boxShadow: [BoxShadow(color: const Color(0x73000000), blurRadius: 20 * unit, offset: Offset(0, 4 * unit))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'BOTTOM BAR',
            style: TextStyle(
              color: const Color(0xFF9A9A9A),
              fontSize: 7 * unit,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.6 * unit,
              height: 1.0,
            ),
          ),
          SizedBox(height: 4 * unit),
          Text(
            bottomBarLabel(choice),
            style: TextStyle(color: Colors.white, fontSize: 15 * unit, fontWeight: FontWeight.bold, height: 1.0),
          ),
          SizedBox(height: 6 * unit),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var d = 0; d < order.length; d++) ...[
                if (d > 0) SizedBox(width: 4 * unit),
                Container(
                  width: (d == i ? 14 : 5) * unit,
                  height: 5 * unit,
                  decoration: BoxDecoration(
                    color: d == i ? Colors.white : Colors.white.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(3 * unit),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// -- torque bar (mici/onroad/torque_bar.py) --

/// arc along the bottom of the screen: grey track, filled from the centre towards
/// the side the car is steering, turning orange near the limit
class TorqueBarPainter extends CustomPainter {
  final double value;  // -1..1
  final UIStatus status;
  final double unit;

  const TorqueBarPainter({required this.value, required this.status, required this.unit});

  @override
  void paint(Canvas canvas, Size size) {
    // hidden when nothing is steering
    if (status == UIStatus.disengaged || status == UIStatus.longOnly) return;
    final steering = status == UIStatus.engaged || status == UIStatus.latOnly;

    final mag = value.abs();
    final offset = (_interp(mag, 0.5, 1, 22, 26) + torqueBarInset) * unit;
    final thickness = _interp(mag, 0.5, 1, 14, 56) * unit;
    final radius = torqueBarRadius * unit;
    final midR = radius + thickness / 2;
    final center = Offset(size.width / 2, size.height + radius - offset);
    final arc = Rect.fromCircle(center: center, radius: midR);

    const top = -pi / 2;
    const halfSpan = torqueBarSpanDeg / 2 * pi / 180;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round;

    // track
    final trackAlpha = steering ? _interp(mag, 0.5, 1, 0.25, 0.5) : 0.15;
    paint.color = Color.fromRGBO(255, 255, 255, trackAlpha);
    canvas.drawArc(arc, top - halfSpan, 2 * halfSpan, false, paint);

    // fill
    if (mag > 0.001) {
      final hot = max(0.0, mag - 0.75) * 4;
      paint.color = steering
          ? Color.lerp(const Color(0xE6FFFFFF), const Color(0xFFFF7300), hot)!
          : const Color(0x59FFFFFF);
      canvas.drawArc(arc, top, halfSpan * value, false, paint);
    }

    // centre dot while the bar is thin
    if (mag < 0.5) {
      canvas.drawCircle(
        Offset(center.dx, size.height - offset - thickness / 2),
        5 * unit,
        Paint()..color = const Color(0xE6B6B6B6),
      );
    }
  }

  @override
  bool shouldRepaint(TorqueBarPainter old) =>
      old.value != value || old.status != status || old.unit != unit;
}

/// linear interpolation of [x] from [x0]..[x1] to [y0]..[y1], held at the ends
double _interp(double x, double x0, double x1, double y0, double y1) {
  if (x <= x0) return y0;
  if (x >= x1) return y1;
  return y0 + (y1 - y0) * (x - x0) / (x1 - x0);
}
