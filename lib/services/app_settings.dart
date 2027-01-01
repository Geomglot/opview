// app settings — viewer-side choices that live on this device, not on the comma
// stored with shared_preferences

import 'package:flutter/foundation.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/system_service.dart' as system;
import 'package:shared_preferences/shared_preferences.dart';

/// clock on the driving display
enum ClockMode { off, system, h12, h24 }

/// speed limit choices, in the order the settings menu offers them
String speedLimitDisplayLabel(SpeedLimitDisplay d) {
  switch (d) {
    case SpeedLimitDisplay.auto:
      return 'Auto';
    case SpeedLimitDisplay.always:
      return 'Always';
    case SpeedLimitDisplay.off:
      return 'Off';
  }
}

/// which driving display to draw: the comma 3X's own screen, or that in small with the driving data in cards around it
enum OnroadLayout { classic, detailed }

String onroadLayoutLabel(OnroadLayout layout) {
  switch (layout) {
    case OnroadLayout.classic:
      return 'Classic';
    case OnroadLayout.detailed:
      return 'Detailed';
  }
}

/// what sits at the bottom centre of the comma's screen. Auto: lane centering while it is turned on in
/// the comma's settings, the torque bar otherwise
enum BottomBar { torque, laneCentering, auto, off }

String bottomBarLabel(BottomBar b) {
  switch (b) {
    case BottomBar.torque:
      return 'Torque';
    case BottomBar.laneCentering:
      return 'Lane centering';
    case BottomBar.auto:
      return 'Auto';
    case BottomBar.off:
      return 'Off';
  }
}

/// the chosen parts as they are saved, and as Replay's option has them: speed:off, wheel:on
List<String> partNames(Map<ScreenPart, bool> parts) =>
    [for (final p in ScreenPart.values) if (parts[p] case final on?) '${p.name}:${on ? 'on' : 'off'}'];

/// the other way; a name this build does not know is left out
Map<ScreenPart, bool> partsFromNames(Iterable<String> names) => {
      for (final p in ScreenPart.values)
        if (names.contains('${p.name}:on')) p: true else if (names.contains('${p.name}:off')) p: false,
    };

/// the next choice for a tap on the bottom bar, wrapping round
BottomBar nextBottomBar(BottomBar b) => BottomBar.values[(b.index + 1) % BottomBar.values.length];

/// what the views were saved as by builds before there were only two; Enhanced, and anything else, opens Classic
const _oldLayoutNames = {'details': OnroadLayout.detailed};

const _layoutKey = 'onroad_layout';
const _speedLimitKey = 'speed_limit_display';
const _roadNameKey = 'show_road_name';  // from before the parts were chosen together
const _partsKey = 'screen_parts';
const _brightnessKey = 'screen_brightness';
const _pipKey = 'picture_in_picture';
// a new key: 'clock_mode', from before the clock was always shown, could still say off
const _clock24Key = 'clock_24_hour';
const _bottomBarKey = 'bottom_bar_classic';  // from when each view had its own

/// the dimmest the brightness slider goes: still readable at night
const minBrightness = 0.05;

class AppSettings extends ChangeNotifier {
  /// the clock is always shown; this picks 12 or 24 hour time
  ClockMode clockMode = ClockMode.h12;
  OnroadLayout layout = OnroadLayout.classic;
  SpeedLimitDisplay speedLimitDisplay = SpeedLimitDisplay.auto;

  /// parts of the comma's screen turned on or off here; one that is not in it is as the comma has it
  Map<ScreenPart, bool> parts = const {};

  /// shrink to a floating window on Home while connected; off: Home stops the stream as before
  bool pictureInPicture = true;

  /// this app's screen brightness while it is open, 0.05..1; null follows the head unit
  double? brightness;

  /// the last brightness set by hand, for the slider while Auto is on
  double manualBrightness = 0.6;

  BottomBar bottomBar = BottomBar.off;

  /// read saved settings; unknown or missing values keep the defaults
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    speedLimitDisplay = _byName(SpeedLimitDisplay.values, prefs.getString(_speedLimitKey), SpeedLimitDisplay.auto);
    final savedParts = prefs.getStringList(_partsKey);
    parts = savedParts == null
        ? {if (prefs.getBool(_roadNameKey) == false) ScreenPart.roadName: false}
        : partsFromNames(savedParts);
    pictureInPicture = prefs.getBool(_pipKey) ?? true;
    clockMode = (prefs.getBool(_clock24Key) ?? false) ? ClockMode.h24 : ClockMode.h12;
    final savedBrightness = prefs.getDouble(_brightnessKey);
    brightness = savedBrightness == null || savedBrightness < 0 ? null : savedBrightness.clamp(minBrightness, 1.0).toDouble();
    if (savedBrightness != null && savedBrightness >= 0) manualBrightness = brightness!;
    system.setAppBrightness(brightness);
    bottomBar = _byName(BottomBar.values, prefs.getString(_bottomBarKey), BottomBar.off);
    final savedLayout = prefs.getString(_layoutKey);
    layout = _oldLayoutNames[savedLayout] ?? _byName(OnroadLayout.values, savedLayout, OnroadLayout.classic);
    notifyListeners();
  }

  /// 12 or 24 hour time for the clock
  Future<void> setClock24Hour(bool value) async {
    final mode = value ? ClockMode.h24 : ClockMode.h12;
    if (mode == clockMode) return;
    clockMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_clock24Key, value);
  }

  Future<void> setSpeedLimitDisplay(SpeedLimitDisplay value) async {
    if (value == speedLimitDisplay) return;
    speedLimitDisplay = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_speedLimitKey, value.name);
  }

  /// [value] null: follow the head unit's brightness (Auto)
  Future<void> setBrightness(double? value) async {
    final v = value?.clamp(minBrightness, 1.0).toDouble();
    if (v == brightness) return;
    brightness = v;
    if (v != null) manualBrightness = v;
    notifyListeners();
    system.setAppBrightness(v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_brightnessKey, v ?? -1);
  }

  /// [on] null: as the comma has it
  Future<void> setPart(ScreenPart part, bool? on) => _setParts({...parts, if (on != null) part: on}..removeWhere((p, _) => p == part && on == null));

  Future<void> resetParts() => _setParts(const {});

  Future<void> _setParts(Map<ScreenPart, bool> value) async {
    if (mapEquals(value, parts)) return;
    parts = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_partsKey, partNames(value));
  }

  Future<void> setPictureInPicture(bool value) async {
    if (value == pictureInPicture) return;
    pictureInPicture = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_pipKey, value);
  }

  Future<void> setBottomBar(BottomBar value) async {
    if (value == bottomBar) return;
    bottomBar = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_bottomBarKey, value.name);
  }

  Future<void> setLayout(OnroadLayout value) async {
    if (value == layout) return;
    layout = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_layoutKey, value.name);
  }
}

T _byName<T extends Enum>(List<T> values, String? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}
