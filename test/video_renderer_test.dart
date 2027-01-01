// every video session is shown by a renderer of its own, and the screen moves over to it

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
// ignore: implementation_imports
import 'package:flutter_webrtc/src/native/media_stream_impl.dart';
import 'package:opview/system/webrtc/webrtc_client.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <String>[];

  setUp(() {
    calls.clear();
    var made = 0;
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Event'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      final args = call.arguments as Map? ?? const {};
      switch (call.method) {
        case 'createVideoRenderer':
          final id = ++made;
          messenger.setMockMethodCallHandler(MethodChannel('FlutterWebRTC/Texture$id'), (_) async => null);
          calls.add('create $id');
          return {'textureId': id};
        case 'videoRendererSetSrcObject':
          calls.add('show ${args['textureId']} ${args['streamId']}'.trim());
        case 'videoRendererDispose':
          calls.add('dispose ${args['textureId']}');
      }
      return null;
    });
  });

  Widget screen(WebRTCClient client) =>
      Directionality(textDirection: TextDirection.ltr, child: RTCVideoView(client.videoRenderer));

  testWidgets('a new session gets a new renderer, and the old one is thrown away', (tester) async {
    final client = WebRTCClient();
    await client.init();
    client.show(MediaStreamNative('first', 'a'));
    await tester.pumpWidget(screen(client));
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 1);

    await tester.runAsync(() async {
      await client.close();
      await client.init();
      await Future<void>.delayed(const Duration(milliseconds: 50)); // the old one goes in its own time
    });
    client.show(MediaStreamNative('second', 'b'));
    await tester.pumpWidget(screen(client));
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 2);
    expect(calls, unorderedEquals(['create 1', 'show 1 first', 'show 1', 'dispose 1', 'create 2', 'show 2 second']));
    expect(calls.indexOf('show 1'), lessThan(calls.indexOf('dispose 1')));
    expect(tester.takeException(), isNull);
  });

  test('attempts that never got a picture do not use up renderers', () async {
    final client = WebRTCClient();
    for (var i = 0; i < 3; i++) {
      await client.init();
      await client.close();
    }
    expect(calls, ['create 1']);
  });
}
