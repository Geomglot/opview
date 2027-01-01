// Detailed: the comma 3X's screen in a small window, with everything the comma sends in cards around it
//
//   row 1: STEERING (wider) | SPEED LIMIT          | the comma 3X's screen, small
//   row 2: LONGITUDINAL | LEAD | DRIVER & ROAD
//   strip: the driving model in use, the road, and the comma's health
//
// on a screen taller than it is wide: the camera on top and the cards under it, scrolling
//
// The cards, the grid and their look are ported from RiView by Gerrylum and contributors
// (https://github.com/gerrylum/RiView), whose Details view grew out of the first Detailed layout here.
// Every size is an Rv token times `k`; each card shows what its own height has room for

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/details/rv.dart';
import 'package:opview/selfdrive/ui/onroad/alert_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/clock_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/developer_ui.dart' show formatBearing;
import 'package:opview/selfdrive/ui/onroad/exp_button.dart' show angleColor, torqueColor;
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/readouts.dart';
import 'package:opview/selfdrive/ui/onroad/speed_limit_renderer.dart' show SpeedLimitSign, formatAheadDistance;
import 'package:opview/selfdrive/ui/onroad/throttled.dart';
import 'package:opview/selfdrive/ui/onroad/view_button.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';

// what a card's parts take, in tokens (times k): its padding and title row over the body, a _kv row (its text, s4
// above and below, its line), and the least a chart or a scale is drawn in
const _chrome = 2 * Rv.cardPad + Rv.chip + Rv.s12;
// a _kv row: its s4 padding above and below, a 15 pt line and its 1 px top border
const _kvRow = 2 * Rv.s4 + 15 + 1;
const _plot = Rv.s40;

/// a caps label over a large figure: the display size, or the figure size where a card is short
double _figures(bool large) {
  final big = large ? Rv.display : Rv.figure;
  return Rv.label.fontSize! * Rv.label.height! + Rv.s4 + big.fontSize! * big.height!;
}

/// the multiplier for every token: 1 on a 960 x 600 screen
double detailsScale(Size s) => s.width >= s.height ? min(s.width / 960, s.height / 600) : s.width / 420;

/// the first row is the STEERING and SPEED LIMIT cards and the camera, the second LONGITUDINAL and LEAD under the
/// cards, and DRIVER & ROAD under the camera
Widget _grid({required double k, required double aspect, required Widget wide, required Widget side, required List<Widget> bottom}) {
  return LayoutBuilder(builder: (context, c) {
    final gap = Rv.s8 * k;
    final least = min((_chrome + _figures(false) + Rv.s8 + 2 * _kvRow) * k, (c.maxHeight - gap) / 2);
    // the camera takes up to half the width and 0.41 of the height; the row below keeps at least a card's least
    final top = (0.5 * (c.maxWidth - gap) / aspect).clamp(least, max(least, min(0.41 * c.maxHeight, c.maxHeight - gap - least))).toDouble();
    final right = min(top * aspect, 0.5 * (c.maxWidth - gap));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: top,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: wide), SizedBox(width: gap), SizedBox(width: right, child: side)]),
      ),
      SizedBox(height: gap),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < bottom.length; i++) ...[
            if (i > 0) SizedBox(width: gap),
            if (i == bottom.length - 1) SizedBox(width: right, child: bottom[i]) else Expanded(child: bottom[i]),
          ],
        ]),
      ),
    ]);
  });
}

// -- colours --

const _labelColor = Rv.text3;
const _green = Rv.accent;
const _orange = Rv.orange;
const _blue = Rv.blue;
const _red = Rv.red;
const _dim = Rv.text3;

/// the steering angle scale runs this far each way: a full turn
const detailsAngleRange = 360.0;

/// the following gap bar: red under, orange to, green from
const detailsGapTooClose = 0.8;  // s
const detailsGapClose = 1.4;     // s
const detailsGapScale = 3.0;     // s at the right end of the bar

class DetailsView extends StatelessWidget {
  final UIState uiState;
  final ClockMode clockMode;

  /// the comma 3X's screen, drawn at a given size
  final Widget Function(Size size) cameraBuilder;

  /// a tap on the clock: switches between 12 and 24 hour time
  final VoidCallback? onClockTap;

  /// the button back to Classic; null leaves it out (Replay)
  final VoidCallback? onSwitchView;

  const DetailsView({
    super.key,
    required this.uiState,
    required this.clockMode,
    required this.cameraBuilder,
    this.onClockTap,
    this.onSwitchView,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final size = Size(c.maxWidth, c.maxHeight);
      final k = detailsScale(size);
      // the path on the camera keeps up with the comma; only the cards are slowed to about 5 a second
      final camera = LayoutBuilder(
        builder: (context, c) => ListenableBuilder(listenable: uiState, builder: (context, _) => cameraBuilder(c.biggest)),
      );
      return ColoredBox(
        key: const ValueKey('detailsView'),
        color: Rv.bg,
        child: Stack(fit: StackFit.expand, children: [
          Padding(
            padding: EdgeInsets.all(Rv.s8 * k),
            child: ThrottledByVersion(
              state: uiState,
              builder: (_) => _Cards(st: uiState, k: k, camera: camera, upright: size.height > size.width, clockMode: clockMode, onClockTap: onClockTap, onSwitchView: onSwitchView),
            ),
          ),
          // a full alert covers the whole screen, so it is never missed; the others are on the small camera, clear of the cards
          if (isFullAlert(uiState)) AlertRenderer(uiState: uiState, scale: min(size.height, size.width) / 1080),
        ]),
      );
    });
  }
}

/// "DRIVER & ROAD" -> "Driver & road"
String _sentence(String title) => title[0] + title.substring(1).toLowerCase();

class _Cards extends StatelessWidget {
  final UIState st;

  /// Rv's token sizes times this (Rv.scale)
  final double k;

  final Widget camera;

  /// taller than wide
  final bool upright;
  final ClockMode clockMode;
  final VoidCallback? onClockTap;
  final VoidCallback? onSwitchView;

  const _Cards({required this.st, required this.k, required this.camera, required this.upright, required this.clockMode, this.onClockTap, this.onSwitchView});

  /// [s] at this screen's size, on one line
  TextStyle _ts(TextStyle s, {Color? color}) => s.copyWith(fontSize: s.fontSize! * k, height: 1.0, color: color);

  double get _rowH => _kvRow * k;

  /// the large figures where the body of [h] has room for them and two rows under them
  bool _large(double h) => h >= (_figures(true) + Rv.s8 + 2 * _kvRow) * k;

  @override
  Widget build(BuildContext context) {
    const aspect = 2.0; // the comma 3X's screen, 2160 x 1080
    final window = Center(
      child: AspectRatio(
        aspectRatio: aspect,
        child: ClipRRect(key: const ValueKey('detailsCamera'), borderRadius: BorderRadius.circular(Rv.rCard * k), child: camera),
      ),
    );
    final cards = [_longitudinal(), _lead(), _driverAndRoad()];
    final gap = SizedBox(height: Rv.s8 * k);
    if (upright) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AspectRatio(aspectRatio: aspect, child: window),
        gap,
        _strip(),
        gap,
        Expanded(
          child: ListView(children: [
            for (final card in [_steering(), _speedLimit(), ...cards]) Padding(padding: EdgeInsets.only(bottom: Rv.s8 * k), child: SizedBox(height: 300 * k, child: card)),
          ]),
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: _grid(
          k: k,
          aspect: aspect,
          // STEERING has two columns of figures, SPEED LIMIT one
          wide: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 16, child: _steering()),
            SizedBox(width: Rv.s8 * k),
            Expanded(flex: 9, child: _speedLimit()),
          ]),
          side: window,
          bottom: cards,
        ),
      ),
      gap,
      _strip(),
    ]);
  }

  /// the model that is driving, the road, and the comma's health
  Widget _strip() {
    final name = st.drivingModelName;
    final seen = st.deviceSeen;
    final calibrated = st.calStatus == 'calibrated';
    final readings = [
      ('GEAR', formatGear(st.gearShifter), Rv.text),
      if (st.gpsSeen) ('HEADING', st.gpsBearing == null ? noValue : formatBearing(st.gpsBearing).replaceFirst(' |', ''), Rv.text),
      if (st.gpsSeen) ('ALTITUDE', _altitude(), Rv.text),
      ('CPU', seen ? '${st.cpuTempC.round()}°C' : noValue, Rv.text),
      ('MEM', seen ? '${st.memoryUsagePercent}%' : noValue, Rv.text),
      ('DISK', seen ? '${(100 - st.freeSpacePercent).round()}%' : noValue, Rv.text),
      ('POWER', seen ? '${st.powerDrawW.toStringAsFixed(1)} W' : noValue, Rv.text),
      ('WI-FI', '${networkBars(st.networkStrength)}/4', Rv.text),
      ('CALIB', calibrated ? '100%' : (st.calPerc > 0 ? '${st.calPerc}%' : noValue), calibrated ? _green : _orange),
    ];
    Widget figure(String label, Widget value) => Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(label, style: _ts(Rv.label)), SizedBox(height: Rv.s4 * k), value],
        );
    final value = Rv.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: Rv.figure.fontFeatures);
    final model = Row(children: [
      Flexible(
        child: figure('DRIVING MODEL',
            Text(name.isEmpty ? noValue : name, key: const ValueKey('detailsModel'), maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(value))),
      ),
      if (st.bigModelDriving) ...[SizedBox(width: Rv.s8 * k), _chip('BIG', _blue, key: const ValueKey('detailsBigModel'))],
    ]);
    final figures = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (st.showRoadName && st.roadName.isNotEmpty) ...[
          figure('ROAD', ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 180 * k),
            child: Text(st.roadName, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(value)),
          )),
          SizedBox(width: Rv.s16 * k),
        ],
        for (final (label, text, color) in readings) ...[figure(label, Text(text, style: _ts(value, color: color))), SizedBox(width: Rv.s16 * k)],
        if (clockMode != ClockMode.off)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onClockTap,
            child: ClockText(
              key: const ValueKey('detailsClock'),
              mode: clockMode,
              style: _ts(Rv.title),
              suffixStyle: _ts(Rv.label),
              suffixGap: Rv.s4 * k,
            ),
          ),
      ]),
    );
    final switchView = onSwitchView;
    final button = switchView == null ? null : ViewButton(to: OnroadLayout.classic, unit: k, onTap: switchView);
    return Container(
      key: const ValueKey('detailsStrip'),
      height: (upright ? 2 : 1) * 52 * k,
      padding: EdgeInsets.symmetric(horizontal: Rv.cardPad * k),
      decoration: Rv.cardBox(k),
      child: upright
          ? Column(children: [Expanded(child: Row(children: [Expanded(child: model), if (button != null) button])), Expanded(child: Align(alignment: Alignment.centerLeft, child: figures))])
          : Row(children: [Expanded(flex: 4, child: model), SizedBox(width: Rv.s16 * k), Expanded(flex: 7, child: figures), if (button != null) button]),
    );
  }

  String _altitude() {
    final m = st.gpsAltitude;
    if (m == null) return noValue;
    return st.isMetric ? '${m.round()} m' : '${(m * 3.28084).round()} ft';
  }

  (String, Color) _mode() => switch (st.steeringMode) {
        LateralMode.angle => ('ANGLE', angleColor),
        LateralMode.torque => ('TORQUE', torqueColor),
        null => ('OFF', _dim),
      };

  // -- the cards --

  /// a card whose contents follow [h], the height its body gets
  Widget _fitted(Widget Function(double h) card) =>
      LayoutBuilder(builder: (context, c) => card(c.maxHeight - _chrome * k - 2)); // 2: the card's 1 px border

  Widget _steering() => _fitted((h) {
        final on = st.latActive;
        final (String mode, Color modeColor) = _mode();
        final large = _large(h);
        // what comes first: the figures and their rows; then the angle scale under them; then the graph beside them
        final centering = st.laneCenteringAvailable ? laneCenteringRows(st) : const <(String, String, Color)>[];
        final pairs = [
          [
            ('Rate', '${st.steeringRateDeg.toStringAsFixed(1)}°/s', Rv.text),
            ('Torque cmd', on ? '${(st.torqueOutput * 100).round()}%' : noValue, Rv.text),
          ],
          [
            ('Driver torque', st.steeringTorque.toStringAsFixed(1), Rv.text),
            ('Lat accel', on ? formatAccelPair(st.latAccelWant, st.latAccelGot) : '$noValue / ${_accel(st.latAccelGot)}', Rv.text),
          ],
          // the 3X's FRIC. and L.A.F., green once the comma trusts what it has learned; or its E.T. on cars that do not
          // steer by torque
          if (st.lateralControlKind == 'angleState' || st.lateralControlKind == 'pidState')
            [
              ('Truck torque', st.steeringTorqueEps.abs().toStringAsFixed(1), Rv.text),
              ('Desired angle', on ? formatSteeringAngle(st.desiredSteerDeg) : noValue, Rv.text),
            ]
          else if (st.torqueParamsSeen || st.torqueParamsByHand)
            [
              for (final (label, value) in [('Friction', st.friction.toStringAsFixed(3)), ('Accel factor', st.latAccelFactor.toStringAsFixed(2))])
                (label, value, st.torqueParamsValid && !st.torqueParamsByHand ? _green : Rv.text),
            ],
        ];
        final figures = (_figures(large) + Rv.s8) * k + (pairs.length + (centering.isEmpty ? 0 : 1)) * _rowH;
        final scaleRoom = (Rv.s8 + Rv.label.fontSize! + Rv.s4 + _plot) * k;
        final withScale = h >= figures + scaleRoom;
        final withTrace = h - (withScale ? scaleRoom : 0) >= max(figures, _traceRoom);
        final col = SizedBox(width: Rv.s24 * k);
        final rows = ((h - (_figures(large) + Rv.s8) * k) / _rowH).floor().clamp(0, pairs.length + 1);
        final left = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: _big('TARGET', formatTargetAngle(st), large: large)),
              col,
              Expanded(child: _big('ACTUAL', formatSteeringAngle(st.steeringAngleDeg), color: _blue, large: large)),
            ]),
            SizedBox(height: Rv.s8 * k),
            // as many rows as the card has room for
            for (final [(a, av, ac), (b, bv, bc)] in pairs.take(rows))
              Row(children: [Expanded(child: _kv(a, av, color: ac)), col, Expanded(child: _kv(b, bv, color: bc))]),
            // across both columns: its words are longer than one has room for
            if (rows > pairs.length && centering.isNotEmpty)
              _kv('Centering', centering[1].$2 == noValue ? centering[0].$2 : '${centering[0].$2} · ${centering[1].$2}', color: centering[0].$3),
          ],
        );
        return _card(
          'STEERING',
          [
            _chip(mode, modeColor, solid: true),
            if (on)
              st.lateralSaturated
                  ? _chip('SATURATED', _orange, key: const ValueKey('detailsSaturated'))
                  : _chip('NOT SATURATED', _green),
          ],
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: withTrace
                  ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(flex: 3, child: left),
                      SizedBox(width: Rv.s24 * k),
                      Expanded(flex: 2, child: _trace('LAT ACCEL · 10 s', st.latAccelWantHistory, st.latAccelGotHistory, lo: -2, hi: 2)),
                    ])
                  : left,
            ),
            // across the whole card, under the figures and the graph
            if (withScale) ...[
              SizedBox(height: Rv.s8 * k),
              _legend('STEERING ANGLE', [('▼ target', Rv.text), ('▮ actual', _blue)]),
              SizedBox(height: Rv.s4 * k),
              SizedBox(
                height: _plot * k,
                child: Builder(
                  builder: (context) => CustomPaint(
                    key: const ValueKey('detailsAngleScale'),
                    painter: SteeringAngleScalePainter(
                        target: st.targetAngle,
                        actual: st.steeringAngleDeg,
                        unit: k,
                        fontFamily: DefaultTextStyle.of(context).style.fontFamily),
                  ),
                ),
              ),
            ],
          ]),
        );
      });

  /// the limit and what Speed Limit Assist is doing about it
  Widget _speedLimit() => _fitted((h) {
        final large = _large(h);
        final sign = SpeedLimitSign.from(st);
        final assist = st.speedLimitMode == speedLimitModeAssist;
        final (state, stateColor) = speedLimitAssistWords(st);
        final ahead = st.speedLimitAheadValid && st.speedLimitAhead > 0 && st.speedLimitAhead != st.speedLimit;
        final offset = (st.speedLimitOffset * st.speedConv).round();
        final rows = [
          _kv('Assist', state, color: stateColor),
          // before the others: where only three rows fit, this is the one to keep
          if (ahead) _kv('Ahead', '${(st.speedLimitAhead * st.speedConv).round()} in ${formatAheadDistance(st.speedLimitAheadDistance, st.isMetric)}'),
          _kv('Source', switch (st.speedLimitSource) { 'car' => 'car', 'map' => 'map', _ => noValue }),
          _kv('Offset', sign.hasLimit ? '${offset > 0 ? '+' : ''}$offset' : noValue),
        ];
        final n = ((h - (_figures(large) + Rv.s8) * k) / _rowH).floor().clamp(0, rows.length);
        final unit = st.isMetric ? 'km/h' : 'mph';
        final holding = assist && st.slaActive && st.slaTarget > 0;
        return _card(
          'SPEED LIMIT',
          [if (assist) _chip(st.slaPaused ? 'SLA OFF' : 'SLA', st.slaPaused ? _orange : _green, solid: holding && !st.slaPaused)],
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              // grey: the last limit seen, as on the sign
              Expanded(child: _big('LIMIT', sign.hasLimit ? sign.value : noValue, color: st.speedLimitValid ? Rv.text : _dim, large: large)),
              SizedBox(width: Rv.s16 * k),
              Expanded(child: _big('HOLDING', holding ? '${(st.slaTarget * st.speedConv).round()}' : noValue, unitText: unit, color: holding ? _green : _dim, large: large)),
            ]),
            SizedBox(height: Rv.s8 * k),
            ...rows.take(n),
          ]),
        );
      });

  Widget _longitudinal() => _fitted((h) {
        final pedals = [if (st.gasPressed) 'throttle', if (st.brakePressed) 'brake'];
        final large = _large(h);
        final (liftLabel, liftValue, liftColor) = accelLiftRow(st);
        final rows = [
          _kv('Throttle / brake', pedals.isEmpty ? '— / —' : pedals.join(' + '), color: pedals.isEmpty ? _dim : _orange),
          _kv(liftLabel, liftValue, color: liftColor),
          _kv('Personality', formatPersonality(st.personality)),
        ];
        final top = (_figures(large) + Rv.s8) * k;
        final n = ((h - top) / _rowH).floor().clamp(0, rows.length);
        final used = top + Rv.s8 * k + rows.length * _rowH;
        return _card(
          'LONGITUDINAL',
          [
            _chip(st.cruiseEnabled ? 'ACC ON' : 'ACC OFF', st.cruiseEnabled ? _green : _dim),
            legacySpeedControl(st)
                ? _chip('LEGACY (CHILL)', Rv.text2, key: const ValueKey('detailsLegacy'))
                : _chip('MODEL', _orange, key: const ValueKey('detailsSpeedByModel')),
          ],
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: _big('COMMAND', st.longActive ? _accel(st.accelCommand) : noValue, unitText: 'm/s²', large: large)),
                SizedBox(width: Rv.s24 * k),
                Expanded(child: _big('ACTUAL', _accel(st.aEgo), unitText: 'm/s²', large: large)),
              ]),
              SizedBox(height: Rv.s8 * k),
              ...rows.take(n),
              if (h >= used + _traceRoom) ...[
                SizedBox(height: Rv.s8 * k),
                Expanded(child: _trace('ACCEL · 10 s', st.accelCommandHistory, st.accelActualHistory, lo: -2, hi: 1.5)),
              ],
            ],
          ),
        );
      });

  Widget _lead() => _fitted((h) {
        final lead = st.activeLead; // whether or not openpilot is on, as in the 3X's developer figures
        double numOf(Map<String, dynamic> m, String k) => (m[k] as num?)?.toDouble() ?? 0.0;
        final large = _large(h);
        final dRel = lead == null ? 0.0 : numOf(lead, 'dRel'), vRel = lead == null ? 0.0 : numOf(lead, 'vRel');
        final color = lead == null ? _dim : leadWarnColor(leadWarnLevel(dRel, vRel));
        final speedUnit = st.isMetric ? 'km/h' : 'mph';
        final (distance, distanceUnit) = lead == null ? (noLeadValue, '') : _split(formatLeadDistance(dRel, st.isMetric));
        final gap = lead != null && st.vEgo > 0.5 ? dRel / st.vEgo : null;
        final ttl = lead == null ? null : timeToLead(dRel, vRel);
        final two = st.leadTwo;
        var second = noValue;
        if (lead != null && two != null && isLeadPresent(two) && (numOf(two, 'dRel') - dRel).abs() > 3.0) {
          second = formatLeadDistance(numOf(two, 'dRel'), st.isMetric);
        }
        String or(String v) => lead == null ? noLeadValue : v;
        final rows = [
          _kv('Closing', or(formatLeadRelSpeed(vRel, st.speedConv, speedUnit)), color: lead == null ? _dim : Rv.text),
          _kv('Lead speed', or('${max(0.0, (st.vEgo + vRel) * st.speedConv).round()} $speedUnit'), color: lead == null ? _dim : Rv.text),
          _kv('Time to impact', or(ttl != null && ttl < 99 ? '${ttl.toStringAsFixed(1)} s' : noValue), color: lead == null ? _dim : Rv.text),
          _kv('Second lead', or(second), color: lead == null ? _dim : (second == noValue ? Rv.text : secondLeadTeal)),
        ];
        // the rows that fit, Closing and Time to impact first; then the gap bar under them
        const keep = [0, 2, 1, 3];
        final used = (_figures(large) + Rv.s8) * k;
        final n = ((h - used) / _rowH).floor().clamp(0, rows.length);
        final withBar = h - used - n * _rowH >= (Rv.label.fontSize! + Rv.s4 + _plot) * k;
        return _card(
          'LEAD',
          [if (lead != null) _chip(st.leadRadarRecent ? 'RADAR + VISION' : 'VISION', _blue)],
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: _big('DISTANCE', distance, unitText: distanceUnit, color: color, large: large)),
                SizedBox(width: Rv.s24 * k),
                Expanded(child: _big('GAP', lead == null ? noLeadValue : (gap == null ? noValue : gap.toStringAsFixed(1)),
                    unitText: lead == null ? '' : 's', color: color, large: large)),
              ]),
              SizedBox(height: Rv.s8 * k),
              for (var i = 0; i < rows.length; i++)
                if (keep.indexOf(i) < n) rows[i],
              // the bar stays at the bottom, in line with the chart beside it
              if (withBar) ...[const Spacer(), _gapBar(gap)],
            ],
          ),
        );
      });

  Widget _driverAndRoad() => _fitted((h) {
        final seen = st.dmSeen;
        final attention = st.dmAwarenessPercent.clamp(0.0, 100.0).toDouble();
        final probs = st.laneLineProbs;
        double prob(int i) => i < probs.length ? probs[i].clamp(0.0, 1.0).toDouble() : 0.0;
        final signal = st.leftBlinker ? '◀ SIGNAL' : (st.rightBlinker ? 'SIGNAL ▶' : null);
        final bsm = [if (st.leftBlindspot) 'LEFT', if (st.rightBlindspot) 'RIGHT'];
        // the bars where they fit (with Monitoring), else plain rows; the chips under them where a chip's row is left
        // a _bar: s8 padding above and below, its row, s8, the s8 bar, its 1 px border
        final barsRoom = 3 * (4 * Rv.s8 + 15 + 1) * k + _rowH;
        final bars = h >= barsRoom;
        // Confidence has its own row where there is one, and takes Monitoring's where there is not
        final both = h >= barsRoom + _rowH;
        final curvature = h >= barsRoom + 2 * _rowH;
        final below = h >= barsRoom + 2 * _rowH + Rv.chip * k;
        final attentionValue = seen ? '${attention.round()}%' : noValue;
        final attentionColor = st.dmAwarenessUnfull ? _orange : _green;
        final left = probs.length > 1 ? prob(1).toStringAsFixed(2) : noValue;
        final right = probs.length > 2 ? prob(2).toStringAsFixed(2) : noValue;
        final monitoring = _kv('Monitoring', st.dmPolicy.isEmpty ? noValue : st.dmPolicy);
        final confidence = _confidence();
        return _card(
          'DRIVER & ROAD',
          [
            if (seen) st.dmFaceDetected ? _chip('FACE DETECTED', _green) : _chip('FACE NOT SEEN', _orange),
            // no room under the rows: along the top (which scales to fit), so they can't push the card's rows over
            if (!below && signal != null) _chip(signal, _orange),
            if (!below && bsm.isNotEmpty) _chip('BSM ${bsm.join(' ')}', _orange),
          ],
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: bars
                ? [
                    _bar('Attention', seen ? attention / 100 : 0, attentionColor, attentionValue),
                    confidence,
                    if (both) monitoring,
                    _bar('Left lane line', prob(1), Rv.text, left),
                    _bar('Right lane line', prob(2), Rv.text, right),
                    if (curvature) _kv('Curvature', st.curvature.toStringAsFixed(4)),
                    if (below) ...[
                      // the chips stay at the bottom, in line with the chart beside them
                      const Spacer(),
                      Wrap(
                        spacing: Rv.s8 * k,
                        runSpacing: Rv.s8 * k,
                        children: [
                          if (signal != null) _chip(signal, _orange),
                          if (bsm.isNotEmpty) _chip('BSM ${bsm.join(' ')}', _orange),
                        ],
                      ),
                    ],
                  ]
                : [
                    // as many rows as fit: Attention, Confidence, the lane lines, then Monitoring
                    _kv('Attention', attentionValue, color: attentionColor),
                    if (h >= 2 * _rowH) confidence,
                    if (h >= 5 * _rowH) monitoring,
                    if (h >= 3 * _rowH) _kv('Left lane line', left),
                    if (h >= 4 * _rowH) _kv('Right lane line', right),
                  ],
          ),
        );
      });

  /// how sure the model is that no takeover is coming, in the colours of the comma 4's ball (confidence_ball.py);
  /// it means nothing while openpilot is off
  Widget _confidence() {
    if (!st.confidenceSeen || st.status == UIStatus.disengaged) return _kv('Confidence', noValue);
    final c = st.confidenceFiltered.clamp(0.0, 1.0);
    return _kv('Confidence', '${(c * 100).round()}%', color: c > 0.5 ? _green : (c > 0.2 ? _orange : Rv.red));
  }

  // -- pieces --

  /// the least a _trace takes: its legend, the gap under it, its box's padding and the plot
  double get _traceRoom => (Rv.label.fontSize! + 3 * Rv.s8 + _plot) * k;

  /// a card: its title and chips along the top, then [body] filling the rest; it never scrolls (each card leaves out
  /// what its height has no room for)
  Widget _card(String title, List<Widget> chips, Widget body) {
    return Container(
      key: ValueKey('detailsCard_$title'),
      padding: EdgeInsets.all(Rv.cardPad * k),
      decoration: Rv.cardBox(k),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: Rv.chip * k,
            child: LayoutBuilder(
              builder: (context, c) => Row(children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 0.6 * c.maxWidth),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(_sentence(title), maxLines: 1, softWrap: false, style: _ts(Rv.headline))),
                ),
                SizedBox(width: Rv.s8 * k),
                // the chips scale down rather than push the title
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      for (var i = 0; i < chips.length; i++) ...[if (i > 0) SizedBox(width: Rv.s8 * k), chips[i]],
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          SizedBox(height: Rv.s12 * k),
          Expanded(child: body),
        ],
      ),
    );
  }

  /// a pill: [solid] filled with [color], else tinted with it
  Widget _chip(String text, Color color, {bool solid = false, Key? key}) {
    return Container(
      key: key,
      height: Rv.chip * k,
      padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k),
      decoration: BoxDecoration(color: solid ? color : color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(Rv.rPill)),
      child: Center(widthFactor: 1, child: Text(text, style: _ts(Rv.chipText, color: solid ? Rv.bg : color))),
    );
  }

  /// a large figure (display size if [large], else figure size) with a caps label over it and an optional unit after it
  Widget _big(String label, String value, {String unitText = '', Color color = Rv.text, required bool large}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: _ts(Rv.label))),
        SizedBox(height: Rv.s4 * k),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(value, style: _ts(Rv.figure.copyWith(fontSize: (large ? Rv.display : Rv.figure).fontSize, fontWeight: FontWeight.w700), color: color)),
              if (unitText.isNotEmpty) ...[
                SizedBox(width: Rv.s4 * k),
                Text(unitText, style: _ts(Rv.subtitle)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// one row: the label on the left, the value on the right, a faint line above; each scales down rather than cut off
  Widget _kv(String label, String value, {Color color = Rv.text}) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: Rv.s4 * k),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Rv.line))),
      child: _kvInline(label, value, color),
    );
  }

  /// a row with a bar under it, filled to [frac]
  Widget _bar(String label, double frac, Color color, String value) {
    final r = BorderRadius.circular(Rv.rPill);
    return Container(
      padding: EdgeInsets.symmetric(vertical: Rv.s8 * k),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Rv.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _kvInline(label, value, color),
          SizedBox(height: Rv.s8 * k),
          // a plain bar (no progress indicator) so the card can measure its height
          Container(
            height: Rv.s8 * k,
            decoration: BoxDecoration(color: Rv.raised, borderRadius: r),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: frac.clamp(0.0, 1.0).toDouble(),
              heightFactor: 1,
              child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: r)),
            ),
          ),
        ],
      ),
    );
  }

  /// the label takes what the value leaves (a value up to 60% of the row); each scales down rather than cut off
  Widget _kvInline(String label, String value, Color color) {
    return LayoutBuilder(builder: (context, c) {
      return Row(children: [
        Expanded(
          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: _ts(Rv.subtitle))),
        ),
        SizedBox(width: Rv.s8 * k),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: c.maxWidth * 0.6),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(value, style: _ts(Rv.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: Rv.figure.fontFeatures), color: color)),
          ),
        ),
      ]);
    });
  }

  /// a small caption with a key of what each mark means
  Widget _legend(String title, List<(String, Color)> keys) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: _ts(Rv.label)),
          for (final (text, color) in keys) ...[
            SizedBox(width: Rv.s12 * k),
            Text(text, style: _ts(Rv.label.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0), color: color)),
          ],
        ],
      ),
    );
  }

  /// the last 10 seconds of what openpilot wanted (white, dashed) against what happened (blue)
  Widget _trace(String title, List<double> want, List<double> got, {required double lo, required double hi}) {
    return Column(
      key: ValueKey('detailsTrace_$title'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _legend(title, [('– – want', Rv.text), ('— actual', _blue)]),
        SizedBox(height: Rv.s8 * k),
        Expanded(
          child: Container(
            decoration: BoxDecoration(color: Rv.bg, borderRadius: BorderRadius.circular(Rv.rControl * k)),
            padding: EdgeInsets.symmetric(vertical: Rv.s8 * k),
            child: CustomPaint(
              painter: TracePainter(want: want, got: got, gotColor: _blue, lo: lo, hi: hi, unit: Rv.s2 * k),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _gapBar(double? gap) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _legend('FOLLOWING GAP', const []),
        SizedBox(height: Rv.s4 * k),
        SizedBox(
          height: _plot * k,
          child: Builder(
            builder: (context) => CustomPaint(
              key: const ValueKey('detailsGapBar'),
              painter: FollowingGapPainter(gap: gap, unit: k, fontFamily: DefaultTextStyle.of(context).style.fontFamily),
            ),
          ),
        ),
      ],
    );
  }
}

/// "-0.62"; never "-0.00"
String _accel(double v) {
  final t = v.toStringAsFixed(2);
  return t == '-0.00' ? '0.00' : t;
}

/// "62 ft" -> ("62", "ft")
(String, String) _split(String s) {
  final i = s.indexOf(' ');
  return i < 0 ? (s, '') : (s.substring(0, i), s.substring(i + 1));
}

/// a ruler from a full turn left to a full turn right, squeezed so the few degrees of normal
/// driving still show: a triangle above it where openpilot wants the wheel, and a bar from the
/// centre to where the wheel is
class SteeringAngleScalePainter extends CustomPainter {
  final double? target;  // null: openpilot is not steering
  final double actual;
  final double unit;  // k: the labels' and strokes' multiplier
  final String? fontFamily;  // the app's text font: a TextPainter has no DefaultTextStyle

  const SteeringAngleScalePainter({required this.target, required this.actual, required this.unit, this.fontFamily});

  /// the scale's shape: -1..1 for [deg], square-root spaced (±15° is about a fifth of the way out,
  /// ±90° half way, a full turn at the ends)
  static double squeeze(double deg) {
    final a = deg.abs().clamp(0.0, detailsAngleRange).toDouble();
    final s = sqrt(a / detailsAngleRange);
    return deg < 0 ? -s : s;
  }

  /// where [deg] falls across a scale [width] wide
  static double xFor(double deg, double width) => (squeeze(deg) + 1) / 2 * width;

  /// the labelled ticks, and the small ones between
  static const majorTicks = [0, 15, 45, 90, 180, 270, 360];
  static const minorTicks = [5, 10, 20, 30, 60, 120, 150, 210, 240, 300, 330];
  static const labelled = [0, 15, 45, 90, 180, 360];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    // drawn on a grid 60 high, stretched to the box
    double y(double v) => v / 60 * size.height;
    // where most driving happens, ±45°
    canvas.drawRRect(
      RRect.fromLTRBR(xFor(-45, w), y(10), xFor(45, w), y(38), Radius.circular(y(6))),
      Paint()..color = Colors.white.withValues(alpha: 0.04),
    );
    void tick(double a, bool major) {
      final x = xFor(a, w);
      canvas.drawLine(
        Offset(x, y(major ? 14 : 22)),
        Offset(x, y(36)),
        Paint()
          ..color = Colors.white.withValues(alpha: major ? 0.55 : 0.2)
          ..strokeWidth = Rv.s2 * unit,
      );
    }

    for (final a in minorTicks) {
      tick(-a.toDouble(), false);
      tick(a.toDouble(), false);
    }
    for (final a in majorTicks) {
      tick(-a.toDouble(), true);
      if (a != 0) tick(a.toDouble(), true);
    }
    for (final a in labelled) {
      for (final v in a == 0 ? [0] : [-a, a]) {
        final tp = TextPainter(
          text: TextSpan(text: '${v > 0 ? '+' : ''}$v°', style: Rv.caption.copyWith(color: _labelColor, fontSize: Rv.caption.fontSize! * unit, fontFamily: fontFamily, height: 1.0)),
          textDirection: TextDirection.ltr,
        )..layout();
        var x = xFor(v.toDouble(), w) - tp.width / 2;
        x = x.clamp(0.0, max(0.0, w - tp.width)).toDouble();
        tp.paint(canvas, Offset(x, y(40)));
      }
    }
    // the wheel: a bar from the centre, and a mark at its end
    final zero = xFor(0, w), at = xFor(actual, w);
    canvas.drawRRect(
      RRect.fromLTRBR(min(zero, at), y(24), max(zero, at), y(32), Radius.circular(y(4))),
      Paint()..color = _blue.withValues(alpha: 0.5),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(at - y(3), y(12), at + y(3), y(38), Radius.circular(y(3))),
      Paint()..color = _blue,
    );
    final t = target;
    if (t != null) {
      final x = xFor(t, w);
      canvas.drawPath(
        Path()
          ..moveTo(x, y(14))
          ..lineTo(x - y(8), y(2))
          ..lineTo(x + y(8), y(2))
          ..close(),
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(SteeringAngleScalePainter old) => old.target != target || old.actual != actual || old.unit != unit;
}

/// the time gap to the lead on a 0-3 s bar: red when too close, orange when close, green
/// beyond; a white dot at the current gap, none without a lead
class FollowingGapPainter extends CustomPainter {
  final double? gap;
  final double unit;  // k: the labels' multiplier
  final String? fontFamily;  // the app's text font: a TextPainter has no DefaultTextStyle

  const FollowingGapPainter({required this.gap, required this.unit, this.fontFamily});

  static double xFor(double seconds, double width) => seconds.clamp(0.0, detailsGapScale) / detailsGapScale * width;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    // drawn on a grid 60 high, stretched to the box
    double y(double v) => v / 60 * size.height;
    final top = y(18), h = y(14);
    final r = Radius.circular(h / 2);
    final zones = [
      (0.0, detailsGapTooClose, _red.withValues(alpha: 0.55)),
      (detailsGapTooClose, detailsGapClose, _orange.withValues(alpha: 0.55)),
      (detailsGapClose, detailsGapScale, _green.withValues(alpha: 0.45)),
    ];
    for (final (a, b, color) in zones) {
      final rect = Rect.fromLTRB(xFor(a, w), top, xFor(b, w), top + h);
      canvas.drawRRect(
        RRect.fromRectAndCorners(rect,
            topLeft: a == 0 ? r : Radius.zero,
            bottomLeft: a == 0 ? r : Radius.zero,
            topRight: b == detailsGapScale ? r : Radius.zero,
            bottomRight: b == detailsGapScale ? r : Radius.zero),
        Paint()..color = color,
      );
    }
    for (final s in const [0.5, 1.0, 1.5, 2.0, 2.5]) {
      final tp = TextPainter(
        text: TextSpan(
            text: '${s == s.roundToDouble() ? s.toInt() : s} s',
            style: Rv.caption.copyWith(color: _labelColor, fontSize: Rv.caption.fontSize! * unit, fontFamily: fontFamily, height: 1.0)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(xFor(s, w) - tp.width / 2, y(40)));
    }
    final g = gap;
    if (g != null) {
      final c = Offset(xFor(g, w), top + h / 2);
      canvas.drawCircle(c, y(12), Paint()..color = const Color(0xFF0B0C0D));
      canvas.drawCircle(c, y(9.5), Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(FollowingGapPainter old) => old.gap != gap || old.unit != unit;
}
