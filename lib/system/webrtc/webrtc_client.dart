// WebRTC client — PeerConnection, data channel, H264 preference
// ported from dashy web/src/js/core/webrtc.js
//
// creates a recvonly video connection with a data channel.
// H264 preferred for hardware decode on mobile.
// exposes video renderer + raw data stream.

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:opview/services/transport.dart' show LinkStats;
import 'package:opview/system/webrtc/webrtcd_api.dart';

class WebRTCClient {
  RTCPeerConnection? _pc;
  RTCDataChannel? _dataChannel;
  RTCVideoRenderer _renderer = RTCVideoRenderer();
  bool _rendererUsed = false;

  /// what puts the video on the screen. Every session gets its own: one carried over to the next
  /// session could stay on its old picture for good, although the new video arrived and was decoded
  RTCVideoRenderer get videoRenderer => _renderer;

  int _connectGen = 0; // generation counter — stale connects bail out

  // data channel messages as a stream
  final _dataController = StreamController<String>.broadcast();
  Stream<String> get dataStream => _dataController.stream;

  // connection state
  final _stateController = StreamController<RTCPeerConnectionState>.broadcast();
  Stream<RTCPeerConnectionState> get stateStream => _stateController.stream;

  /// safe to repeat: a renderer that is ready already does nothing
  Future<void> init() => _renderer.initialize();

  @visibleForTesting
  void show(MediaStream stream) {
    _rendererUsed = true;
    _renderer.srcObject = stream;
  }

  /// connect to webrtcd on the given host
  /// only one connection at a time — newer connect() cancels any in-flight one
  Future<void> connect(String host, {String camera = 'road'}) async {
    final gen = ++_connectGen;
    await _cleanup();
    await init();
    if (gen != _connectGen) return; // superseded by newer connect

    // create peer connection — no ICE servers needed for LAN
    _pc = await createPeerConnection({'iceServers': []});

    // data channel for cereal messages. Unordered and never re-sent: the default
    // (ordered, reliable) holds every later message back behind one lost Wi-Fi
    // packet until it is re-sent, so the display froze and then caught up in a
    // burst. A late telemetry message is useless anyway; the next one replaces it
    _dataChannel = await _pc!.createDataChannel('data', dataChannelConfig());
    _setupDataChannel(_dataChannel!);

    // also handle server-created data channel (fallback)
    _pc!.onDataChannel = (channel) {
      _dataChannel = channel;
      _setupDataChannel(channel);
    };

    // video: recvonly
    _pc!.onTrack = (event) {
      if (gen == _connectGen && event.track.kind == 'video' && event.streams.isNotEmpty) show(event.streams[0]);
    };

    // connection state changes — ignore if superseded
    _pc!.onConnectionState = (state) {
      if (gen == _connectGen) _stateController.add(state);
    };

    // add recvonly video transceiver
    await _pc!.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );

    // create offer, prefer H264
    final offer = await _pc!.createOffer();
    if (gen != _connectGen) return;
    offer.sdp = preferH264(offer.sdp!);
    await _pc!.setLocalDescription(offer);
    if (gen != _connectGen) return;

    // exchange SDP with webrtcd
    final answer = await postStream(host, offer.sdp!, camera: camera);
    if (gen != _connectGen) return;
    await _pc!.setRemoteDescription(
      RTCSessionDescription(answer['sdp'] as String, answer['type'] as String),
    );
  }

  /// send a message to webrtcd; false without an open data channel
  bool send(String message) {
    final dc = _dataChannel;
    if (dc == null || dc.state != RTCDataChannelState.RTCDataChannelOpen) return false;
    dc.send(RTCDataChannelMessage(message)).catchError((_) {}); // closed meanwhile
    return true;
  }

  /// how the video is arriving, or null without a connection
  Future<LinkStats?> stats() async {
    final pc = _pc;
    if (pc == null) return null;
    try {
      return linkStatsFrom([for (final r in await pc.getStats()) (r.type, r.values)]);
    } catch (_) {
      return null; // closed meanwhile
    }
  }

  /// close current connection; the next one can be made right away
  Future<void> close() {
    _connectGen++; // invalidate any in-flight connect
    return _cleanup();
  }

  /// listen on data channel for cereal messages
  void _setupDataChannel(RTCDataChannel dc) {
    dc.onMessage = (msg) {
      try {
        final text = msg.isBinary ? utf8.decode(msg.binary) : msg.text;
        if (text.isNotEmpty) {
          _dataController.add(text);
        }
      } catch (_) {}
    };
  }

  Future<void> _cleanup() async {
    // grab + null references first so concurrent calls no-op
    final pc = _pc;
    final dc = _dataChannel;
    _pc = null;
    _dataChannel = null;
    final used = _rendererUsed ? _renderer : null;
    if (used != null) {
      _renderer = RTCVideoRenderer();
      _rendererUsed = false;
      used.srcObject = null; // before its connection closes
    }
    dc?.close();
    await pc?.close();
    used?.dispose().catchError((_) {}); // the next session does not wait for it
  }

  Future<void> dispose() async {
    _connectGen++;
    await _cleanup();
    await _renderer.dispose();
    await _dataController.close();
    await _stateController.close();
  }
}

/// the figures the app uses, from WebRTC's reports (type, values)
LinkStats linkStatsFrom(List<(String, Map<dynamic, dynamic>)> reports) {
  // some platforms give numbers as text
  num? number(Object? v) => v is num ? v : num.tryParse('$v');
  int count(Map<dynamic, dynamic> v, String key) => number(v[key])?.toInt() ?? 0;
  Map<dynamic, dynamic> video = const {};
  num? roundTrip;
  for (final (type, values) in reports) {
    if (type == 'inbound-rtp' && (values['kind'] ?? values['mediaType']) == 'video') video = values;
    if (type == 'candidate-pair' && values['state'] == 'succeeded') roundTrip = number(values['currentRoundTripTime']) ?? roundTrip;
  }
  return LinkStats(
    packets: count(video, 'packetsReceived'),
    lost: count(video, 'packetsLost'),
    framesDecoded: count(video, 'framesDecoded'),
    framesDropped: count(video, 'framesDropped'),
    roundTripMs: roundTrip == null ? null : (roundTrip * 1000).round(),
  );
}

// -- SDP rewriting (webrtc.js:302-337) --

/// reorder SDP to prefer H264 over VP8/VP9
String preferH264(String sdp) {
  final lines = sdp.split('\r\n');
  int mLineIndex = -1;
  final h264Payloads = <String>[];

  // find m=video line and H264 payload types
  for (int i = 0; i < lines.length; i++) {
    if (lines[i].startsWith('m=video')) {
      mLineIndex = i;
    } else if (lines[i].contains('H264/90000')) {
      final match = RegExp(r'a=rtpmap:(\d+) H264/90000').firstMatch(lines[i]);
      if (match != null) h264Payloads.add(match.group(1)!);
    }
  }

  if (mLineIndex == -1 || h264Payloads.isEmpty) return sdp;

  // find associated RTX payloads (apt= and rtpmap are on separate SDP lines)
  // step 1: collect all rtx payload types
  final rtxMap = <String, String>{}; // rtx payload → apt payload
  for (final line in lines) {
    final fmtp = RegExp(r'a=fmtp:(\d+) apt=(\d+)').firstMatch(line);
    if (fmtp != null) rtxMap[fmtp.group(1)!] = fmtp.group(2)!;
  }
  // step 2: keep only rtx payloads that point to our H264 payloads
  final rtxPayloads = <String>[];
  for (final entry in rtxMap.entries) {
    if (h264Payloads.contains(entry.value)) {
      // verify it's actually rtx/90000
      final isRtx = lines.any((l) => l.contains('a=rtpmap:${entry.key} rtx/90000'));
      if (isRtx) rtxPayloads.add(entry.key);
    }
  }

  // reorder m-line: H264 payloads first
  final allH264 = [...h264Payloads, ...rtxPayloads];
  final parts = lines[mLineIndex].split(' ');
  final others = parts.sublist(3).where((p) => !allH264.contains(p));
  lines[mLineIndex] = [...parts.sublist(0, 3), ...allH264, ...others].join(' ');

  return lines.join('\r\n');
}

/// how the telemetry data channel is opened: unordered, and a lost message is dropped
RTCDataChannelInit dataChannelConfig() => RTCDataChannelInit()
  ..ordered = false
  ..maxRetransmits = 0;
