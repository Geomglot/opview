// signal test: does what is on the screen disturb the Wi-Fi?
//
// On an EV Play head unit (2027-01-01) the Wi-Fi signal dropped by 6 dB and the link all but stopped whenever Detailed
// was showing, and recovered as soon as something else was. This shows a fixed series of screens, each for the same
// time, with a line in the connection log at each change; the log already has the signal every 2 s.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:opview/selfdrive/ui/details/rv.dart';

const signalTestStepTime = Duration(seconds: 20);

enum SignalTestStep {
  classic('Classic'),
  detailed('Detailed'),
  frozen('Detailed, a still picture: nothing is redrawn'),
  covered('Detailed drawn but covered by a plain dark screen'),
  plain('plain dark screen only'),
  light('Detailed, grey instead of near black'),
  noCamera('Detailed without the camera'),
  classicAgain('Classic again');

  final String label;
  const SignalTestStep(this.label);
}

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
  final _picture = GlobalKey();
  ui.Image? _still;
  int _step = 0;
  Timer? _timer;

  SignalTestStep get _now => SignalTestStep.values[_step];

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _still?.dispose();
    super.dispose();
  }

  void _begin() {
    widget.log('signal test ${_step + 1}/${SignalTestStep.values.length}: ${_now.label}');
    _timer = Timer(signalTestStepTime, _next);
  }

  Future<void> _next() async {
    if (_step == SignalTestStep.values.length - 1) return _end(finished: true);
    if (SignalTestStep.values[_step + 1] == SignalTestStep.frozen) await _takeStill();
    if (!mounted) return;
    setState(() => _step++);
    _begin();
  }

  Future<void> _takeStill() async {
    try {
      final boundary = _picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: MediaQuery.devicePixelRatioOf(context));
      if (mounted) {
        _still = image;
      } else {
        image.dispose();
      }
    } catch (e) {
      debugPrint('[opview] no still picture: $e');
      widget.log('signal test: no still picture, Detailed stays live in the next step');
    }
  }

  void _end({required bool finished}) {
    _timer?.cancel();
    widget.log('signal test ${finished ? 'finished' : 'stopped'}');
    widget.onEnd(finished: finished);
  }

  Widget _detailed({bool camera = true}) =>
      RepaintBoundary(key: _picture, child: widget.detailed(context, camera: camera));

  Widget _screen() {
    switch (_now) {
      case SignalTestStep.classic:
      case SignalTestStep.classicAgain:
        return widget.classic(context);
      case SignalTestStep.detailed:
        return _detailed();
      case SignalTestStep.frozen:
        final still = _still;
        return still == null ? _detailed() : RawImage(image: still, fit: BoxFit.fill);
      case SignalTestStep.covered:
        // a hair of Detailed is left at the edge, so the renderer cannot skip what is underneath
        return Stack(fit: StackFit.expand, children: [
          _detailed(),
          const Padding(padding: EdgeInsets.all(1), child: ColoredBox(color: Rv.bg)),
        ]);
      case SignalTestStep.plain:
        return const ColoredBox(color: Rv.bg);
      case SignalTestStep.light:
        return ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            0.7, 0, 0, 0, 77, //
            0, 0.7, 0, 0, 77, //
            0, 0, 0.7, 0, 77, //
            0, 0, 0, 1, 0,
          ]),
          child: _detailed(),
        );
      case SignalTestStep.noCamera:
        return _detailed(camera: false);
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
        IgnorePointer(child: _screen()),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            margin: EdgeInsets.only(bottom: 70 * unit),
            padding: EdgeInsets.symmetric(horizontal: 14 * unit, vertical: 8 * unit),
            decoration: BoxDecoration(color: Rv.raised, borderRadius: BorderRadius.circular(8 * unit)),
            child: Text('Signal test ${_step + 1} of ${SignalTestStep.values.length} · tap to stop',
                style: TextStyle(color: Rv.text, fontSize: 16 * unit)),
          ),
        ),
      ]),
    );
  }
}
