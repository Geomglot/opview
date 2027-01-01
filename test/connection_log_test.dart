// the connection log, the WebRTC figures in it, and the connection manager's patience with a stalled link

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/settings/settings_dialog.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/connection_log.dart';
import 'package:opview/services/connection_manager.dart';
import 'package:opview/services/discovery.dart';
import 'package:opview/services/transport.dart';
import 'package:opview/system/webrtc/webrtc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoDiscovery implements Discovery {
  @override
  Stream<DiscoveredDevice> get devices => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  void dispose() {}
}

/// connects at once; the test sends the data, the states and the video
class _Link implements Transport {
  final data = StreamController<String>.broadcast();
  final states = StreamController<TransportState>.broadcast();
  int connects = 0;
  int frames = 0;
  bool videoPlays = true;
  bool open = true;
  final sent = <String>[];
  @override
  Stream<String> get dataStream => data.stream;
  @override
  Stream<TransportState> get stateStream => states.stream;
  @override
  dynamic get videoRenderer => null;
  @override
  Future<void> connect(String host, {String camera = 'road'}) async => connects++;
  @override
  bool send(String message) {
    if (open) sent.add(message);
    return open;
  }
  @override
  Future<LinkStats?> stats() async => LinkStats(packets: frames * 20, framesDecoded: videoPlays ? frames += 40 : frames);
  @override
  Future<void> close() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('log files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('georivview_log'));
    tearDown(() => dir.deleteSync(recursive: true));
    ConnectionLog log(DateTime at) => ConnectionLog(header: 'build 1', dir: () async => dir.path, now: () => at);

    test('lines are kept with their time, under the build they came from', () async {
      final l = log(DateTime(2027, 1, 1, 8, 43, 33, 500));
      l.add('data is back');
      await l.flush();
      final text = (dir.listSync().single as File).readAsStringSync();
      expect(text, startsWith('GeoRivView build 1, started 2027-01-01 08:43:33'));
      expect(text, contains('08:43:33.5 data is back'));
    });

    test('only the newest app starts are kept, and nothing else in the folder is touched', () async {
      final other = File('${dir.path}/other.txt')..writeAsStringSync('x');
      for (var i = 0; i < connectionLogsKept + 3; i++) {
        final l = log(DateTime(2027, 1, 1, 8, i))..add('start $i');
        await l.flush();
      }
      final names = [for (final f in dir.listSync()) f.uri.pathSegments.last]..sort();
      expect(names.where((n) => n.startsWith('connection-')).length, connectionLogsKept);
      expect(names, isNot(contains('connection-2027-01-01T08-02-00.txt')));
      expect(names, contains('connection-2027-01-01T08-12-00.txt'));
      expect(other.existsSync(), isTrue);
    });

    test('sharing puts all of them in one file, oldest first, and can be repeated', () async {
      await (log(DateTime(2027, 1, 1, 8))..add('first drive')).flush();
      final l = log(DateTime(2027, 1, 1, 9))..add('second drive');
      await l.export();
      final text = File((await l.export())!).readAsStringSync();
      expect('first drive'.allMatches(text).length, 1);
      expect(text.indexOf('first drive'), lessThan(text.indexOf('second drive')));
    });

    test('without a folder (a desktop, a test) nothing fails', () async {
      final l = ConnectionLog(header: 'x', dir: () async => null)..add('a');
      await l.flush();
      expect(await l.export(), isNull);
    });
  });

  test('the figures come out of WebRTC reports, numbers or text', () {
    final s = linkStatsFrom([
      ('inbound-rtp', {'kind': 'audio', 'packetsReceived': 9}),
      ('inbound-rtp', {'kind': 'video', 'packetsReceived': 1200, 'packetsLost': '7', 'framesDecoded': 300, 'framesDropped': 2}),
      ('candidate-pair', {'state': 'failed', 'currentRoundTripTime': 9.0}),
      ('candidate-pair', {'state': 'succeeded', 'currentRoundTripTime': 0.0124}),
    ]);
    expect((s.packets, s.lost, s.framesDecoded, s.framesDropped, s.roundTripMs), (1200, 7, 300, 2, 12));
    expect(linkStatsFrom([]).roundTripMs, isNull);
  });

  test('a line gives what arrived since the last one', () {
    const before = LinkStats(packets: 1000, lost: 5, framesDecoded: 200);
    const now = LinkStats(packets: 1400, lost: 45, framesDecoded: 220, framesDropped: 3, roundTripMs: 80);
    expect(describeLink(now, before, messages: 12, worstGapMs: 1900, wifi: (rssi: -71, linkMbps: 24, frequencyMhz: 2437)),
        'wifi -71 dBm 24 Mbit/s 2437 MHz | video packets 400 lost 40 frames 20 dropped 3 | data messages 12 longest gap 1900 ms | round trip 80 ms');
  });

  test('app load: slow frames and late timers, started again after each reading', () {
    final load = AppLoad()
      ..addFrame(const Duration(milliseconds: 8), const Duration(milliseconds: 9))
      ..addFrame(const Duration(milliseconds: 12), const Duration(milliseconds: 70))
      ..addLate(const Duration(milliseconds: 340));
    expect(load.take(), 'frames 2 slow 1 build 12 ms draw 70 ms late 340 ms');
    expect(load.take(), 'frames 0 slow 0 build 0 ms draw 0 ms late 0 ms');
  });

  // real time: the manager runs on real timers, so these wait for the limits themselves
  group('a stalled link', () {
    setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('org.dragonpilot.opview/wake_lock'), (_) async => null));

    Future<(ConnectionManager, _Link, UIState)> connected() async {
      SharedPreferences.setMockInitialValues({'last_known_host': 'comma.local'});
      final link = _Link();
      final ui = UIState();
      final cm = ConnectionManager(ui, discovery: _NoDiscovery(), transport: link)..start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(link.connects, 1);
      link.data.add('{"type":"deviceState","data":{}}');
      return (cm, link, ui);
    }

    test('keeps its session for 11 s while the video plays, and recovers in it', () async {
      final (cm, link, ui) = await connected();
      link.states.add(TransportState.disconnected);
      await Future<void>.delayed(const Duration(seconds: 11));
      expect(link.connects, 1);
      expect(ui.isConnected, isTrue);
      expect(ui.dataStale, isTrue);
      link.data.add('{"type":"deviceState","data":{}}');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ui.dataStale, isFalse);
      await cm.dispose();
    });

    test('a slow first message is noted with its time, next to the readings', () async {
      SharedPreferences.setMockInitialValues({'last_known_host': 'comma.local'});
      final dir = Directory.systemTemp.createTempSync('georivview_log');
      final link = _Link();
      final log = ConnectionLog(header: 'x', dir: () async => dir.path);
      final cm = ConnectionManager(UIState(), discovery: _NoDiscovery(), transport: link, log: log)..start();
      await Future<void>.delayed(const Duration(milliseconds: 2800));  // one reading has been taken by now
      link.data.add('{"type":"deviceState","data":{}}');
      await Future<void>.delayed(const Duration(milliseconds: 2000));
      await cm.dispose();
      await log.flush();
      final text = (dir.listSync().single as File).readAsStringSync();
      expect('first data'.allMatches(text).length, 1);
      expect(text, contains('data messages 1 '));
      expect(text, contains('frames 40 dropped 0'));
      dir.deleteSync(recursive: true);
    });

    test('asks for the light picture with the first data, and switches camera without a new session', () async {
      final (cm, link, ui) = await connected();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(link.sent, ['{"type":"livestreamSettings","data":{"quality":"low"}}']);
      link.sent.clear();
      ui.openpilotLongitudinal = true;  // parked: the comma's screen shows the wide camera
      link.data.add('{"type":"deviceState","data":{}}');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      const wide = '{"type":"livestreamCameraSwitch","data":{"camera":"wideRoad"}}';
      expect(link.sent, [wide]);
      expect(ui.streamType, 'wideRoad');
      await Future<void>.delayed(const Duration(milliseconds: 4500));
      expect(link.sent.where((m) => m == wide).length, 3);
      expect(link.connects, 1);
      await cm.dispose();
    });

    test('without an open channel the camera switch makes a new session, as before', () async {
      final (cm, link, ui) = await connected();
      link.open = false;
      ui.openpilotLongitudinal = true;
      link.data.add('{"type":"deviceState","data":{}}');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(ui.streamType, 'wideRoad');
      expect(link.connects, 2);
      await cm.dispose();
    });

    test('a session ended by the comma is rebuilt, and the screen draws again for its new video', () async {
      final (cm, link, ui) = await connected();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      var drawn = 0;
      ui.addListener(() {
        if (link.connects == 2) drawn++;
      });
      link.data.add('{"type":"disconnect","data":"device streaming has been stopped."}');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(link.connects, 2);
      expect(drawn, greaterThan(0));
      await cm.dispose();
    });

    test('with the video stopped as well, is rebuilt after 6 s', () async {
      final (cm, link, _) = await connected();
      link.videoPlays = false;
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(link.connects, 1);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(link.connects, 2);
      await cm.dispose();
    });
  });

  for (final size in const [Size(1920, 1080), Size(1024, 600), Size(800, 1700)]) {
    testWidgets('a button on each view leads to the other, $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final st = UIState()..isConnected = true;
      final settings = AppSettings();
      await tester.pumpWidget(MaterialApp(
        home: ListenableBuilder(listenable: settings, builder: (_, __) => AugmentedRoadView(uiState: st, settings: settings)),
      ));
      for (final to in [OnroadLayout.detailed, OnroadLayout.classic]) {
        await tester.tap(find.byKey(const ValueKey('viewButton')));
        await tester.pump();
        expect(settings.layout, to);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('Replay, which draws the screen into a video, has no button', (tester) async {
    for (final layout in OnroadLayout.values) {
      await tester.pumpWidget(MaterialApp(
        home: AugmentedRoadView(uiState: UIState()..isConnected = true, settings: AppSettings()..layout = layout, videoChild: const SizedBox()),
      ));
      expect(find.byKey(const ValueKey('viewButton')), findsNothing);
    }
  });

  testWidgets('Settings shares the log', (tester) async {
    tester.view.physicalSize = const Size(1024, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var shared = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showSettingsDialog(context, AppSettings(), build: 'x', onShareLog: () => shared++),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('shareLog')));
    await tester.tap(find.byKey(const ValueKey('shareLog')));
    expect(shared, 1);
  });
}
