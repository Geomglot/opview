// data watchdog: notices the telemetry going quiet
//
// the data channel can stall on its own: the comma keeps sending video but no
// cereal messages arrive, and the overlay freezes. webrtcd sends opviewParams
// every second and deviceState twice a second, so any gap longer than
// [staleAfter] means the data has stopped, even while parked.
//
// Rebuilding the session is costly on a poor Wi-Fi link: the picture goes too,
// and the new session can take 6 s or more to start (drive of 2027-01-01). So
// a stalled session is given time to recover, longest while its video plays.

/// what the connection manager should do after a check
enum WatchdogAction { none, stale, restart }

class DataWatchdog {
  /// no data for this long: show that the overlay is paused
  static const staleAfter = Duration(milliseconds: 1500);

  /// no data for this long while the video still plays: rebuild the session
  static const restartAfter = Duration(seconds: 12);

  /// the same when the video has stopped as well: the whole link is gone
  static const restartAfterNoVideo = Duration(seconds: 6);

  /// how long a new session may take to bring its first message: webrtcd itself
  /// gives up on a connection after 15 s
  static const firstDataWithin = Duration(seconds: 15);

  /// after rebuilds that bring nothing back, so a comma that has stopped sending is not hammered
  static const maxRestartAfter = Duration(seconds: 30);

  final DateTime Function() _now;
  DateTime _last;
  int _restarts = 0;
  bool _stale = false;
  bool _seenData = false;  // since the session started

  DataWatchdog({DateTime Function()? now})
      : _now = now ?? DateTime.now,
        _last = (now ?? DateTime.now)();

  /// whether the overlay is currently showing old data
  bool get stale => _stale;

  /// rebuilds in a row that have not brought data back
  int get restarts => _restarts;

  /// how long without data before the next rebuild
  Duration restartLimit({required bool videoPlaying}) {
    if (_seenData) return videoPlaying ? restartAfter : restartAfterNoVideo;
    return _restarts < 2 ? firstDataWithin : maxRestartAfter;
  }

  /// a session has just been set up: start timing from now
  void connected() {
    _last = _now();
    _seenData = false;
  }

  /// a message arrived; returns true when this ends a stale spell
  bool onData() {
    _last = _now();
    _seenData = true;
    _restarts = 0;
    final wasStale = _stale;
    _stale = false;
    return wasStale;
  }

  /// called every half second or so while connected
  WatchdogAction check({required bool videoPlaying}) {
    final gap = _now().difference(_last);
    if (gap >= restartLimit(videoPlaying: videoPlaying)) {
      _restarts++;
      _last = _now();  // time the next rebuild from this one
      _stale = true;
      return WatchdogAction.restart;
    }
    if (gap >= staleAfter && !_stale) {
      _stale = true;
      return WatchdogAction.stale;
    }
    return WatchdogAction.none;
  }
}
