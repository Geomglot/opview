// how good a picture to ask the comma for
//
// The comma lowers the video rate by itself only when packets are lost. A weak
// Wi-Fi link (an in-dash head unit, 2027-01-01) loses almost nothing: it queues
// the packets, and the driving data waits behind seconds of video. So the app
// decides, from how late the data is: start low, go up one step at a time while
// the link stays quick, and go straight back to low when it does not.

/// the comma's own names (webrtcd's livestreamSettings): about 0.5, 1.5 and 5 Mbit/s
enum VideoQuality { low, med, high }

class VideoQualityControl {
  /// a reading this late means the link cannot keep up
  static const lateGapMs = 700;
  static const lateRoundTripMs = 500;

  /// a reading this quick counts towards a better picture
  static const quickGapMs = 300;
  static const quickRoundTripMs = 100;
  static const quickLoss = 0.02;
  static const lateLoss = 0.1;

  /// quick readings in a row (one every 2 s) before a step up; doubled each time a step up does not last
  static const readingsBeforeRaise = 5;
  static const maxReadingsBeforeRaise = 80;

  /// requests can get lost and are not answered: each is repeated at the next readings
  static const repeats = 2;

  /// while the link is late the request is sent again after this many readings
  static const readingsBeforeResend = 5;

  VideoQuality _quality = VideoQuality.low;
  int _quick = 0;
  int _needed = readingsBeforeRaise;
  int _repeatsLeft = 0;
  int _sinceSend = 0;
  bool _roundTripKnown = false;

  VideoQuality get quality => _quality;

  /// a new session: the comma starts it at its best picture, so ask for low at once
  VideoQuality started() {
    _roundTripKnown = false;
    return _set(VideoQuality.low);
  }

  /// the data has stopped: no need to wait for the next reading. Returns what to ask for, if anything.
  VideoQuality? stalled() {
    if (_quality == VideoQuality.low) {
      _quick = 0;
      return null;
    }
    return _backOff();
  }

  /// a reading of the link; returns what to ask the comma for, if anything
  VideoQuality? reading({required int worstGapMs, int? roundTripMs, int packets = 0, int lost = 0}) {
    if (roundTripMs != null) _roundTripKnown = true;
    final total = packets + lost;
    final loss = total <= 0 || lost <= 0 ? 0.0 : lost / total;
    _sinceSend++;

    if (worstGapMs >= lateGapMs || (roundTripMs ?? 0) >= lateRoundTripMs || loss >= lateLoss) {
      if (_quality != VideoQuality.low) return _backOff();
      _quick = 0;
      return _sinceSend >= readingsBeforeResend ? _set(VideoQuality.low) : _repeat();
    }

    // a round trip that is usually known and now missing means the last one was not answered in time
    final roundTripQuick = roundTripMs == null ? !_roundTripKnown : roundTripMs <= quickRoundTripMs;
    _quick = worstGapMs <= quickGapMs && roundTripQuick && loss <= quickLoss ? _quick + 1 : 0;
    if (_quick >= _needed && _quality != VideoQuality.high) {
      return _set(VideoQuality.values[_quality.index + 1]);
    }
    return _repeat();
  }

  VideoQuality _backOff() {
    _needed = (_needed * 2).clamp(readingsBeforeRaise, maxReadingsBeforeRaise);
    return _set(VideoQuality.low);
  }

  VideoQuality _set(VideoQuality q) {
    _quality = q;
    _quick = 0;
    _sinceSend = 0;
    _repeatsLeft = repeats;
    return q;
  }

  VideoQuality? _repeat() {
    if (_repeatsLeft == 0) return null;
    _repeatsLeft--;
    _sinceSend = 0;
    return _quality;
  }
}
