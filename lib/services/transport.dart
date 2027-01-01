// Transport layer abstraction
// Handles connection to the device

import 'dart:async';

/// Transport connection state
enum TransportState {
  disconnected,
  connecting,
  connected,
  failed,
}

/// Totals since the connection was made, for the connection log and for telling a stalled data channel from a lost link
class LinkStats {
  final int packets;
  final int lost;
  final int framesDecoded;
  final int framesDropped;
  final int? roundTripMs;

  const LinkStats({this.packets = 0, this.lost = 0, this.framesDecoded = 0, this.framesDropped = 0, this.roundTripMs});
}

/// Abstract transport interface
abstract class Transport {
  /// Stream of incoming data messages
  Stream<String> get dataStream;

  /// Stream of connection state changes
  Stream<TransportState> get stateStream;

  /// Video renderer (if supported by transport)
  /// Returns null if transport doesn't support video
  dynamic get videoRenderer;

  /// Connect to a host
  Future<void> connect(String host, {String camera = 'road'});

  /// Send a message to the device; false when there is no open channel to send it on.
  /// Nothing confirms that it arrived.
  bool send(String message);

  /// How the video is arriving; null when not connected or not known
  Future<LinkStats?> stats();

  /// Close current connection
  Future<void> close();

  /// Clean up resources
  Future<void> dispose();
}
