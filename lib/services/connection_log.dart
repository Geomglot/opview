// connection log: a text file per start of the app, saying how well the stream from the comma arrives
//
// Every two seconds while connected it notes the Wi-Fi signal, the video packets that arrived and were lost, the
// telemetry messages, and how busy the app itself was, so a stutter can be traced to the Wi-Fi or to a head unit that
// cannot keep up. It holds no position, no network names and nothing about the drive. It stays on the device until
// the driver shares it from Settings.

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:opview/services/system_service.dart';
import 'package:opview/services/transport.dart';

/// how many app starts to keep
const connectionLogsKept = 10;

/// a file stops growing here; an hour connected takes about 0.3 MB
const connectionLogMaxBytes = 4 * 1024 * 1024;

const _filePrefix = 'connection-';
const _sharedName = 'georivview-connection-log.txt';

class ConnectionLog {
  final Future<String?> Function() _dir;
  final DateTime Function() _now;
  final String header;

  ConnectionLog({required this.header, Future<String?> Function()? dir, DateTime Function()? now})
      : _dir = dir ?? logDir,
        _now = now ?? DateTime.now;

  File? _file;
  bool _opened = false;
  int _bytes = 0;
  final _pending = StringBuffer();
  Future<void> _writing = Future.value();

  /// add a line; it reaches the file with the next [flush]
  void add(String line) => _pending.writeln('${_stamp(_now())} $line');

  /// write what has been added. Best effort: a full disk must not disturb the stream
  Future<void> flush() => _writing = _writing.then((_) => _write());

  Future<void> _write() async {
    if (_pending.isEmpty) return;
    final text = _pending.toString();
    _pending.clear();
    try {
      if (!_opened) {
        _opened = true;
        await _open();
      }
      final file = _file;
      if (file == null || _bytes > connectionLogMaxBytes) return;
      _bytes += text.length;
      await file.writeAsString(text, mode: FileMode.append);
    } catch (e) {
      debugPrint('[opview] connection log not written: $e');
    }
  }

  Future<void> _open() async {
    final path = await _dir();
    if (path == null) return;
    final dir = Directory(path);
    await dir.create(recursive: true);
    final old = await _files(dir);
    for (final f in old.take((old.length - connectionLogsKept + 1).clamp(0, old.length))) {
      await f.delete();
    }
    final t = _now();
    _file = File('${dir.path}/$_filePrefix${t.toIso8601String().substring(0, 19).replaceAll(':', '-')}.txt');
    await _file!.writeAsString('GeoRivView $header, started $t\n', mode: FileMode.append);
  }

  /// this app's log files, oldest first (the name starts with the date)
  static Future<List<File>> _files(Directory dir) async {
    final files = [
      await for (final f in dir.list())
        if (f is File && f.uri.pathSegments.last.startsWith(_filePrefix)) f,
    ];
    return files..sort((a, b) => a.path.compareTo(b.path));
  }

  /// put every kept log in one file and return its path; null when there is nowhere to keep logs
  Future<String?> export() async {
    add('log shared');
    await flush();
    final path = await _dir();
    if (path == null) return null;
    final out = StringBuffer();
    for (final f in await _files(Directory(path))) {
      out.writeln(await f.readAsString());
    }
    final shared = File('$path/$_sharedName');
    await shared.writeAsString(out.toString());
    return shared.path;
  }
}

String _stamp(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.${t.millisecond ~/ 100}';
}

/// how busy the app is: late timers mean its main thread was held up, slow frames that drawing takes too long
class AppLoad {
  int _frames = 0;
  int _slow = 0;
  Duration _worstBuild = Duration.zero;
  Duration _worstRaster = Duration.zero;
  Duration _worstLate = Duration.zero;
  bool _listening = false;

  /// a frame slower than this cannot keep up with the comma's 20 a second
  static const slowFrame = Duration(milliseconds: 50);

  void start() {
    if (_listening) return;
    _listening = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void stop() {
    if (!_listening) return;
    _listening = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      addFrame(t.buildDuration, t.rasterDuration);
    }
  }

  void addFrame(Duration build, Duration raster) {
    _frames++;
    if (build > slowFrame || raster > slowFrame) _slow++;
    if (build > _worstBuild) _worstBuild = build;
    if (raster > _worstRaster) _worstRaster = raster;
  }

  /// a timer ran [late] after it was due
  void addLate(Duration late) {
    if (late > _worstLate) _worstLate = late;
  }

  /// the figures since the last call, as text
  String take() {
    final text = 'frames $_frames slow $_slow build ${_worstBuild.inMilliseconds} ms draw ${_worstRaster.inMilliseconds} ms '
        'late ${_worstLate.inMilliseconds} ms';
    _frames = _slow = 0;
    _worstBuild = _worstRaster = _worstLate = Duration.zero;
    return text;
  }
}

/// one line on the link: what arrived since [before] (the previous reading in the same session, if any)
String describeLink(LinkStats now, LinkStats? before, {required int messages, required int worstGapMs, WifiReading? wifi}) {
  int since(int Function(LinkStats) f) => f(now) - (before == null ? 0 : f(before));
  final rtt = now.roundTripMs;
  return [
    if (wifi != null) 'wifi ${wifi.rssi} dBm ${wifi.linkMbps} Mbit/s ${wifi.frequencyMhz} MHz' else 'wifi ?',
    'video packets ${since((s) => s.packets)} lost ${since((s) => s.lost)} frames ${since((s) => s.framesDecoded)} '
        'dropped ${since((s) => s.framesDropped)}',
    'data messages $messages longest gap $worstGapMs ms',
    'round trip ${rtt == null ? '?' : '$rtt ms'}',
  ].join(' | ');
}
