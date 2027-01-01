// The GPS/WHEEL badge beside the speed: does the speed shown agree with GPS?
// ported from sunnypilot selfdrive/ui/sunnypilot/onroad/speed_renderer.py

/// gps: agrees with GPS. wheelDiffers: GPS is good and says something else. wheelNoGps: no GPS speed to compare with
enum SpeedSource { none, gps, wheelDiffers, wheelNoGps }

const _kphToMs = 1 / 3.6;
const _gpsMinSpeed = 10 * _kphToMs; // GPS speed is too noisy below this
const _leaveMatch = 1 * _kphToMs; // leave gps this much beyond the tolerance that enters it

class SpeedSourceTracker {
  // the comma's own settings for the badge (opviewParams)
  bool enabled = false;
  double accuracyMax = 1.5; // m/s
  double matchToleranceKph = 1.0;
  int debounce = 30; // updates in a row, at 20 a second like the comma's screen
  Duration gpsHold = const Duration(seconds: 5);

  SpeedSource source = SpeedSource.none;
  SpeedSource _candidate = SpeedSource.none;
  int _candidateFor = 0;

  double? _gpsSpeed;
  DateTime? _gpsSpeedAt;

  void applyParams(Map<String, dynamic> data) {
    double tenths(String key, double fallback) => ((data[key] as num?)?.toDouble() ?? fallback * 10) / 10;
    enabled = data['GpsBadgeEnabled'] as bool? ?? false;
    accuracyMax = tenths('GpsBadgeSpeedAccMax', 1.5);
    matchToleranceKph = tenths('GpsBadgeMatchTol', 1.0);
    debounce = (tenths('GpsBadgeDebounce', 1.5) * 20).round();
    gpsHold = Duration(milliseconds: (tenths('GpsBadgeGpsHold', 5.0) * 1000).round());
  }

  /// a GPS message: its speed is kept for [gpsHold], so a moment of poor accuracy does not drop the badge
  void applyGps({required double speed, required double speedAccuracy, required DateTime now}) {
    if (speed > 0 && speedAccuracy <= accuracyMax) {
      _gpsSpeed = speed;
      _gpsSpeedAt = now;
    }
  }

  /// with each carState, 20 a second. [shown]: the speed on screen, m/s. [wheelSpeed]: it comes from the wheels ("True vEgo"), the only time the badge means anything
  ///
  /// [on]: the badge is shown, which this app can decide for itself; null follows the comma
  void update({required double shown, required bool wheelSpeed, required DateTime now, bool? on}) {
    final raw = _raw(shown, wheelSpeed && (on ?? enabled), now);
    if (raw == source) {
      _candidate = raw;
      _candidateFor = 0;
      return;
    }
    // showing or hiding the badge is immediate; only a change between its states waits
    if (raw == SpeedSource.none || source == SpeedSource.none) {
      source = _candidate = raw;
      _candidateFor = 0;
      return;
    }
    if (raw != _candidate) {
      _candidate = raw;
      _candidateFor = 0;
    }
    if (++_candidateFor >= debounce) {
      source = raw;
      _candidateFor = 0;
    }
  }

  SpeedSource _raw(double shown, bool wheelSpeed, DateTime now) {
    if (!wheelSpeed) return SpeedSource.none;
    final at = _gpsSpeedAt;
    if (at == null || now.difference(at) > gpsHold || shown < _gpsMinSpeed) return SpeedSource.wheelNoGps;
    final tolerance = matchToleranceKph * _kphToMs + (source == SpeedSource.gps ? _leaveMatch : 0);
    return (shown - _gpsSpeed!).abs() <= tolerance ? SpeedSource.gps : SpeedSource.wheelDiffers;
  }
}
