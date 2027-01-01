// asking the comma for a lighter or better picture, from how late the data is

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/video_quality.dart';

void main() {
  late VideoQualityControl q;
  setUp(() => q = VideoQualityControl()..started());

  /// [n] quick readings; the requests made
  List<VideoQuality> quick(int n) => [
        for (var i = 0; i < n; i++) q.reading(worstGapMs: 60, roundTripMs: 5, packets: 80),
      ].whereType<VideoQuality>().toList();

  test('starts low, says so three times in all, and goes up a step at a time', () {
    expect(VideoQualityControl().started(), VideoQuality.low);
    expect(quick(4), [VideoQuality.low, VideoQuality.low]);
    expect(quick(1), [VideoQuality.med]);
    expect(quick(4), [VideoQuality.med, VideoQuality.med]);
    expect(quick(1), [VideoQuality.high]);
    expect(quick(50), [VideoQuality.high, VideoQuality.high]);
  });

  test('a late link goes straight back to low, and the next step up takes twice as long', () {
    quick(10);
    expect(q.reading(worstGapMs: 900, roundTripMs: 1154, packets: 116), VideoQuality.low);
    quick(9);
    expect(q.quality, VideoQuality.low);
    quick(1);
    expect(q.quality, VideoQuality.med);
  });

  test('stopped data lowers it at once, and is not counted twice by the next reading', () {
    quick(5);
    expect(q.stalled(), VideoQuality.low);
    expect(q.stalled(), isNull);
    q.reading(worstGapMs: 1600);
    quick(10);
    expect(q.quality, VideoQuality.med);
  });

  test('in between is neither: no step up, no step down', () {
    quick(5);
    for (var i = 0; i < 30; i++) {
      q.reading(worstGapMs: 450, roundTripMs: 200, packets: 100);
    }
    expect(q.quality, VideoQuality.med);
  });

  test('a round trip that has gone missing holds it; one never given does not', () {
    quick(1);
    for (var i = 0; i < 30; i++) {
      q.reading(worstGapMs: 60, packets: 80);
    }
    expect(q.quality, VideoQuality.low);
    q.started();
    for (var i = 0; i < 5; i++) {
      q.reading(worstGapMs: 60, packets: 80);
    }
    expect(q.quality, VideoQuality.med);
  });

  test('lost packets lower it; the odd negative count WebRTC gives does no harm', () {
    quick(5);
    expect(q.reading(worstGapMs: 60, roundTripMs: 5, packets: 148, lost: -1), VideoQuality.med);
    expect(q.reading(worstGapMs: 60, roundTripMs: 5, packets: 80, lost: 20), VideoQuality.low);
  });

  test('on a link that stays late the request for low is sent again now and then', () {
    final asked = [for (var i = 0; i < 12; i++) q.reading(worstGapMs: 3000)].whereType<VideoQuality>();
    expect(asked, isNotEmpty);
    expect(asked.toSet(), {VideoQuality.low});
    expect(asked.length, inInclusiveRange(4, 8));
  });

  test('the driveway log of 2027-01-01: never leaves low', () {
    // longest gap and round trip of the session from 10:31:44
    for (final (gap, rtt) in [(293, 7), (50, 3), (453, 310), (1051, null), (882, 1154), (2218, null), (2335, 5195), (3393, null)]) {
      q.reading(worstGapMs: gap, roundTripMs: rtt, packets: 100);
      expect(q.quality, VideoQuality.low);
    }
  });
}
