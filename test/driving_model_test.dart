import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

void main() {
  test('names the model that is driving, and follows a change during the drive', () {
    final s = UIState()..applyOpviewParams({'ModelName': 'Small One', 'BigModelName': 'Big One'});
    s.applyModelV2({'big': false});
    expect(s.drivingModelName, 'Small One');
    s.applyModelV2({'big': true});
    expect(s.drivingModelName, 'Big One');
    s.applyModelV2({'big': false});
    expect(s.drivingModelName, 'Small One');
  });

  test('a big model the comma cannot name still shows as the big model', () {
    final s = UIState()..applyOpviewParams({'ModelName': 'Small One', 'BigModelName': null});
    s.applyModelV2({'big': true});
    expect(s.drivingModelName, 'Big model');
  });

  test('an older comma branch sends no names', () {
    final s = UIState()..applyOpviewParams({'IsMetric': true});
    s.applyModelV2(<String, dynamic>{});
    expect(s.drivingModelName, isEmpty);
  });
}
