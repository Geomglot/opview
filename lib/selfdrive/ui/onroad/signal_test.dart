// signal test: which part of Detailed disturbs the Wi-Fi?
//
// On an EV Play head unit (2027-01-01) the Wi-Fi signal drops by 6 dB and the link all but stops whenever Detailed can
// be seen. A first test showed that it is the picture and not the work: Detailed drawn in full behind a plain screen
// does no harm, a still picture of it does, and neither its greys nor the camera matter. This one shows its boxes, its
// text and its sharp edges apart, with a plain screen in between for the link to recover. The connection log gets a
// line at each change; it already has the signal every 2 s.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/details/rv.dart';

enum SignalTestScreen {
  classic('Classic'),
  detailed('Detailed'),
  plain('plain dark screen'),
  boxes('the boxes without text'),
  text('the text without boxes'),
  blurred('Detailed, slightly blurred'),
  faint('Detailed, low contrast'),
  cardColor("the cards' grey over the whole screen");

  final String label;
  const SignalTestScreen(this.label);
}

const _rest = (SignalTestScreen.plain, 8);

/// the screens in turn, and how many seconds each
const signalTestSteps = [
  (SignalTestScreen.classic, 15),
  (SignalTestScreen.detailed, 20),
  _rest,
  (SignalTestScreen.boxes, 20),
  _rest,
  (SignalTestScreen.text, 20),
  _rest,
  (SignalTestScreen.blurred, 20),
  _rest,
  (SignalTestScreen.faint, 20),
  _rest,
  (SignalTestScreen.cardColor, 20),
  _rest,
  (SignalTestScreen.classic, 15),
];

/// every colour times [gain] plus [offset], cut off at black and white
ColorFilter _levels(double gain, double offset) => ColorFilter.matrix([
      gain, 0, 0, 0, offset, //
      0, gain, 0, 0, offset, //
      0, 0, gain, 0, offset, //
      0, 0, 0, 1, 0,
    ]);

/// goes through the steps in place of the driving display; a tap stops it
class SignalTest extends StatefulWidget {
  final WidgetBuilder classic;

  /// Detailed, with or without its camera
  final Widget Function(BuildContext context, {required bool camera}) detailed;
  final void Function(String line) log;

  /// finished is false when the test was stopped by a tap
  final void Function({required bool finished}) onEnd;

  const SignalTest({super.key, required this.classic, required this.detailed, required this.log, required this.onEnd});

  @override
  State<SignalTest> createState() => _SignalTestState();
}

class _SignalTestState extends State<SignalTest> {
  int _step = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _begin() {
    final (screen, seconds) = signalTestSteps[_step];
    widget.log('signal test ${_step + 1}/${signalTestSteps.length}: ${screen.label}');
    _timer = Timer(Duration(seconds: seconds), _next);
  }

  void _next() {
    if (_step == signalTestSteps.length - 1) return _end(finished: true);
    setState(() => _step++);
    _begin();
  }

  void _end({required bool finished}) {
    _timer?.cancel();
    widget.log('signal test ${finished ? 'finished' : 'stopped'}');
    widget.onEnd(finished: finished);
  }

  Widget _screen(BuildContext context) {
    // the camera does not matter, and its picture would blur the comparison
    Widget cards() => widget.detailed(context, camera: false);
    switch (signalTestSteps[_step].$1) {
      case SignalTestScreen.classic:
        return widget.classic(context);
      case SignalTestScreen.detailed:
        return widget.detailed(context, camera: true);
      case SignalTestScreen.plain:
        return const ColoredBox(color: Rv.bg);
      case SignalTestScreen.boxes:
        // everything at least as bright as a card becomes white, then the whole is brought down to a card's grey
        return ColorFiltered(
          colorFilter: _levels(Rv.card.b, 0),
          child: ColorFiltered(colorFilter: _levels(1 / Rv.card.r, 0), child: cards()),
        );
      case SignalTestScreen.text:
        // the background, the cards and the bars on them all fall below black
        return ColorFiltered(colorFilter: _levels(1.25, -64), child: cards());
      case SignalTestScreen.blurred:
        final sigma = 2 / MediaQuery.devicePixelRatioOf(context);
        return ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma), child: cards());
      case SignalTestScreen.faint:
        return ColorFiltered(colorFilter: _levels(0.25, 10), child: cards());
      case SignalTestScreen.cardColor:
        return const ColoredBox(color: Rv.card);
    }
  }

  @override
  Widget build(BuildContext context) {
    final unit = MediaQuery.sizeOf(context).shortestSide / 600;
    return GestureDetector(
      key: const ValueKey('signalTest'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _end(finished: false),
      child: Stack(fit: StackFit.expand, children: [
        IgnorePointer(child: _screen(context)),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            margin: EdgeInsets.only(bottom: 70 * unit),
            padding: EdgeInsets.symmetric(horizontal: 14 * unit, vertical: 8 * unit),
            decoration: BoxDecoration(color: Rv.raised, borderRadius: BorderRadius.circular(8 * unit)),
            child: Text('Signal test ${_step + 1} of ${signalTestSteps.length} · tap to stop',
                style: TextStyle(color: Rv.text, fontSize: 16 * unit)),
          ),
        ),
      ]),
    );
  }
}
