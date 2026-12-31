// what the comma 3X's own screen adds round the speed: the ADJUSTED box, the SLA badge, the curve slowing badges and
// the green light / lead departing / stopped circle
// ported from sunnypilot selfdrive/ui/sunnypilot/onroad/{hud_renderer,speed_limit,smart_cruise_control,circular_alerts}.py
//
// all layout at 1080p reference, scaled by screenHeight/1080. Display only: the comma's taps are not copied.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/common/app_clock.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/speed_limit_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

const badgeGreen = Color(0xFF00FF00);
const badgeAmber = Color(0xFFFFB000);
const badgeWidth = 160.0;
const badgeHeight = 54.0;

/// the right edge of the MAX box and the speed limit sign
const _signsRight = 500.0;

/// too narrow for the curve badges to fit between the speed limit sign and the speed, as they do on the comma
bool isNarrowRoad(double width, double scale) => width / 2 / scale - 340 < _signsRight;

/// black text on a green, amber or grey box
class CommaBadge extends StatelessWidget {
  final String text;
  final Color color;
  final double scale;

  const CommaBadge({super.key, required this.text, required this.color, required this.scale});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: badgeHeight * scale,
      constraints: BoxConstraints(minWidth: badgeWidth * scale),
      padding: EdgeInsets.symmetric(horizontal: 12 * scale),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(0.2 * badgeHeight * scale / 2)),
      child: Center(
        widthFactor: 1,
        child: Text(
          text,
          maxLines: 1,
          style: TextStyle(color: Colors.black.withValues(alpha: color.a), fontSize: 42 * scale, fontWeight: FontWeight.bold, height: 1.0),
        ),
      ),
    );
  }
}

/// under MAX: the speed Speed Limit Assist is holding the truck to, while that is not the set speed
class AdjustedSpeedBox extends StatelessWidget {
  final double speed;
  final bool driverOverride;
  final double width;
  final double scale;

  const AdjustedSpeedBox({super.key, required this.speed, required this.driverOverride, required this.width, required this.scale});

  static const gap = 20.0;
  static const height = 170.0;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width * scale,
      height: height * scale,
      padding: EdgeInsets.symmetric(horizontal: 6 * scale),
      decoration: BoxDecoration(
        color: HudColors.blackTranslucent,
        borderRadius: BorderRadius.circular(0.35 * height * scale / 2),
        border: Border.all(color: HudColors.borderTranslucent, width: 6 * scale),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'ADJUSTED',
              style: TextStyle(
                color: driverOverride ? HudColors.override_ : HudColors.engaged,
                fontSize: 32 * scale,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${speed.round()}',
              style: TextStyle(
                color: driverOverride ? HudColors.override_ : badgeGreen,
                fontSize: 90 * scale,
                fontWeight: FontWeight.bold,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// SCC-V, SCC-M and CURVE: shown while turned on, flashing while slowing the truck. In the comma's place, left of the
/// speed; on a screen too narrow for that they sit in a row under it
class SmartCruiseBadges extends StatelessWidget {
  final UIState uiState;
  final double scale;

  const SmartCruiseBadges({super.key, required this.uiState, required this.scale});

  static const _fromCenter = 260.0;
  static const _lowest = 185.0;  // centre of the first badge
  static const _step = 60.0;


  @override
  Widget build(BuildContext context) {
    final st = uiState;
    final now = appNow();
    final badges = [
      for (final (name, on, active) in [
        ('SCC-V', st.visionCurveOn, st.visionCurveActive),
        ('SCC-M', st.mapCurveOn, st.mapCurveActive),
        ('CURVE', st.curveOn, st.curveActive),
      ])
        if (on)
          CommaBadge(
            key: ValueKey('badge$name'),
            text: name,
            scale: scale,
            color: (st.cruiseOverride ? HudColors.override_ : badgeGreen).withValues(alpha: preActiveAlpha(active, now)),
          ),
    ];
    if (badges.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(builder: (context, constraints) {
      final center = constraints.maxWidth / 2 / scale;
      if (isNarrowRoad(constraints.maxWidth, scale)) {
        // under the speed, and right of anything under the speed limit sign
        final rowWidth = badges.length * badgeWidth + (badges.length - 1) * 12;
        return Stack(
          children: [
            Positioned(
              top: 340 * scale,
              left: max(_signsRight, center - rowWidth / 2) * scale,
              child: Row(
                children: [
                  for (final (i, b) in badges.indexed) ...[if (i > 0) SizedBox(width: 12 * scale), b],
                ],
              ),
            ),
          ],
        );
      }
      return Stack(
        children: [
          for (final (i, b) in badges.indexed)
            Positioned(
              left: (center - _fromCenter - badgeWidth / 2) * scale,
              top: (_lowest - i * _step - badgeHeight / 2) * scale,
              child: b,
            ),
        ],
      );
    });
  }
}

/// "1:05"
String formatStoppedTime(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// right of centre: the light has turned green, the car ahead has left, or how long the truck has been stopped
class CircularAlert extends StatelessWidget {
  final UIState uiState;
  final double scale;

  const CircularAlert({super.key, required this.uiState, required this.scale});

  static const _radius = 250.0;
  static const _fromRight = 440.0;

  @override
  Widget build(BuildContext context) {
    final st = uiState;
    final now = appNow();
    final alert = st.roadAlertAt(now);
    final stopped = alert == null ? st.stoppedFor(now) : null;
    if (st.alertSize != 0 || (alert == null && stopped == null)) return const SizedBox.shrink();

    // on for 0.4 s of every second, as on the comma
    final white = stopped != null || now.millisecondsSinceEpoch % 1000 < 400;
    final ring = white ? const Color(0x4BFFFFFF) : const Color(0x4B00FF00);
    final text = white ? Colors.white : const Color(0xBE00FF00);
    TextStyle style(double size, Color color) =>
        TextStyle(color: color, fontSize: size * scale, fontWeight: FontWeight.bold, height: 1.15);

    final circle = Container(
      width: 2 * _radius * scale,
      height: 2 * _radius * scale,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xBE000000),
        border: Border.all(color: ring, width: 15 * scale, strokeAlign: BorderSide.strokeAlignCenter),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: stopped != null
            ? [
                Text('STOPPED', style: style(80, const Color(0xF0FFAF03))),
                Text(formatStoppedTime(stopped), style: style(100, Colors.white)),
              ]
            : [
                Image.asset(
                  alert == RoadAlert.greenLight ? 'assets/icons/green_light.png' : 'assets/icons/lead_depart.png',
                  height: 165 * scale,
                ),
                SizedBox(height: 14 * scale),
                Text(
                  alert == RoadAlert.greenLight ? 'GREEN\nLIGHT' : 'LEAD VEHICLE\nDEPARTING',
                  textAlign: TextAlign.center,
                  style: style(48, text),
                ),
              ],
      ),
    );

    return LayoutBuilder(builder: (context, constraints) {
      // smaller and lower on a narrow screen, clear of the curve badges
      final narrow = isNarrowRoad(constraints.maxWidth, scale);
      return Stack(
        children: [
          Positioned(
            key: const ValueKey('circularAlert'),
            right: (_fromRight - _radius) * scale,
            top: 0,
            bottom: 0,
            child: Center(
              child: Transform.translate(
                offset: Offset(0, (narrow ? 90 : 20) * scale),
                child: Transform.scale(scale: narrow ? 0.7 : 1, child: circle),
              ),
            ),
          ),
        ],
      );
    });
  }
}
