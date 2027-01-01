// choosing what the comma's screen shows: a picture of it, where a tap on a part turns it on or off
// The idea and the look are from RiView by Gerrylum and contributors (https://github.com/gerrylum/RiView)

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/details/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';

const _off = Color(0xFF8C8C8C);

/// a tap on [part]: the other way round from what shows now. Back to what the comma has, it follows the comma again.
/// While it is not known what the comma has, the taps go through on, off and following the comma
void tapScreenPart(AppSettings settings, ScreenPart part, UIState? comma) {
  final chosen = settings.parts[part];
  if (comma == null || !comma.paramsSeen) {
    settings.setPart(part, switch (chosen) { null => true, true => false, false => null });
    return;
  }
  final has = comma.commaShows(part);
  final next = !(chosen ?? has);
  settings.setPart(part, next == has ? null : next);
}

/// "As on the comma", or how many parts differ
String screenPartsSummary(Map<ScreenPart, bool> parts) =>
    parts.isEmpty ? 'As on the comma' : '${parts.length} changed';

Future<void> showScreenPartsDialog(BuildContext context, AppSettings settings, {UIState? comma}) => showDialog<void>(
      context: context,
      builder: (context) {
        final screen = MediaQuery.sizeOf(context);
        final k = min(screen.width / 960, screen.height / 600).clamp(0.5, 3.0).toDouble();
        final width = min(screen.width * 0.9, (screen.height * 0.94 - 130 * k) * ScreenPartsPicture.size.aspectRatio);
        TextStyle ts(TextStyle s) => s.copyWith(fontSize: s.fontSize! * k);
        return Dialog(
          backgroundColor: Rv.card,
          insetPadding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.rCard * k)),
          child: Padding(
            padding: EdgeInsets.all(Rv.s12 * k),
            child: SizedBox(
              width: width,
              child: ListenableBuilder(
                listenable: settings,
                builder: (context, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: Text('Screen parts', style: ts(Rv.headline))),
                    TextButton(
                      key: const ValueKey('partsReset'),
                      onPressed: settings.parts.isEmpty ? null : settings.resetParts,
                      child: Text('Reset to the comma', style: TextStyle(fontSize: Rv.caption.fontSize! * k)),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close, color: Rv.text2, size: Rv.s20 * k, semanticLabel: 'Close'),
                    ),
                  ]),
                  SizedBox(height: Rv.s8 * k),
                  AspectRatio(
                    aspectRatio: ScreenPartsPicture.size.aspectRatio,
                    child: ScreenPartsPicture(settings: settings, comma: comma),
                  ),
                  SizedBox(height: Rv.s8 * k),
                  Text('Tap a part to show or hide it. A dot marks what differs from the comma. Alerts always show.',
                      textAlign: TextAlign.center, style: ts(Rv.caption)),
                ]),
              ),
            ),
          ),
        );
      },
    );

/// the comma 3X's screen at half size, with each part outlined where it is drawn
class ScreenPartsPicture extends StatelessWidget {
  final AppSettings settings;

  /// what the comma has on; null, or no settings from it yet: not known
  final UIState? comma;

  const ScreenPartsPicture({super.key, required this.settings, this.comma});

  static const size = Size(1080, 540);

  /// null is the speed limit sign, which has its own setting
  static const spots = <(ScreenPart?, String, Rect)>[
    (ScreenPart.path, 'Rainbow path', Rect.fromLTWH(440, 272, 200, 62)),
    (ScreenPart.maxSpeed, 'MAX', Rect.fromLTWH(44, 38, 102, 102)),
    (null, 'Limit', Rect.fromLTWH(154, 38, 102, 102)),
    (ScreenPart.curveBadges, 'Curve badges', Rect.fromLTWH(330, 38, 104, 90)),
    (ScreenPart.roadName, 'Road name', Rect.fromLTWH(430, 8, 220, 30)),
    (ScreenPart.speed, 'Speed', Rect.fromLTWH(444, 46, 150, 106)),
    (ScreenPart.speedSource, 'GPS', Rect.fromLTWH(602, 60, 76, 52)),
    (ScreenPart.signals, 'Signals', Rect.fromLTWH(444, 160, 192, 56)),
    (ScreenPart.wheel, 'Wheel', Rect.fromLTWH(950, 26, 100, 100)),
    (ScreenPart.accelerationBar, 'Accel bar', Rect.fromLTWH(18, 190, 76, 150)),
    (ScreenPart.developerColumn, 'Developer figures', Rect.fromLTWH(950, 150, 112, 318)),
    (ScreenPart.leadFigures, 'Lead figures', Rect.fromLTWH(480, 342, 120, 66)),
    (ScreenPart.driverFace, 'Driver', Rect.fromLTWH(30, 372, 100, 100)),
    (ScreenPart.developerBar, 'Developer figures', Rect.fromLTWH(18, 484, 1044, 40)),
  ];

  /// where the bottom bar goes: a tap moves to its next choice, as on the screen itself
  static const _bottomBar = Rect.fromLTWH(360, 418, 360, 56);

  @override
  Widget build(BuildContext context) {
    final known = comma != null && comma!.paramsSeen;
    return FittedBox(
      child: Container(
        key: const ValueKey('screenPartsPicture'),
        width: size.width,
        height: size.height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF2B3238),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFF178044), width: 12),
        ),
        // the spots are measured from the outside of the border
        child: Transform.translate(
          offset: const Offset(-12, -12),
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: size.width,
            maxWidth: size.width,
            minHeight: size.height,
            maxHeight: size.height,
            child: Stack(children: [
              const Positioned.fill(child: CustomPaint(painter: _RoadPainter())),
              for (final (part, label, rect) in spots)
                Positioned.fromRect(
                  rect: rect,
                  child: part == null
                      ? _spot('speedLimit', label, settings.speedLimitDisplay != SpeedLimitDisplay.off, false,
                          () => settings.setSpeedLimitDisplay(
                              settings.speedLimitDisplay == SpeedLimitDisplay.off ? SpeedLimitDisplay.auto : SpeedLimitDisplay.off))
                      : _spot(part.name, label, settings.parts[part] ?? (known ? comma!.commaShows(part) : null),
                          settings.parts.containsKey(part), () => tapScreenPart(settings, part, comma), oneLine: rect.height < 60),
                ),
              Positioned.fromRect(
                rect: _bottomBar,
                child: _spot('bottomBar', 'Bottom bar: ${bottomBarLabel(settings.bottomBar).toLowerCase()}', settings.bottomBar != BottomBar.off, false,
                    () => settings.setBottomBar(nextBottomBar(settings.bottomBar))),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// [on] null: as the comma has it, which is not known here
  Widget _spot(String key, String label, bool? on, bool changed, VoidCallback onTap, {bool oneLine = false}) {
    final color = switch (on) { true => Rv.blue, false => _off, null => Rv.text2 };
    return Material(
      color: switch (on) { true => const Color(0x403D8BFF), false => const Color(0x99000000), null => const Color(0x26FFFFFF) },
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: color, width: 2.5)),
      child: InkWell(
        key: ValueKey('part_$key'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Center(
            child: Text(
              '${changed ? '\u2022 ' : ''}$label${on == false && key != 'bottomBar' ? '${oneLine ? ' ' : '\n'}off' : ''}',
              maxLines: 3,
              textAlign: TextAlign.center,
              style: TextStyle(color: on == false ? const Color(0xFFBFBFBF) : Colors.white, fontSize: 18, fontWeight: FontWeight.w700, height: 1.1),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoadPainter extends CustomPainter {
  const _RoadPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.46, h * 0.46)
        ..lineTo(w * 0.54, h * 0.46)
        ..lineTo(w * 0.74, h)
        ..lineTo(w * 0.26, h)
        ..close(),
      Paint()..color = const Color(0xFF454C52),
    );
  }

  @override
  bool shouldRepaint(_RoadPainter old) => false;
}
