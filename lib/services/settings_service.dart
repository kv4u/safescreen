// Persisted user settings.
//
// Values are cached in memory so widget builds and the detection loop never
// touch disk; `load()` runs once at startup and each setter writes through.

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsService {
  SettingsService._();

  static final SettingsService instance = SettingsService._();

  static const String _kSensitivity = 'sensitivity';
  static const String _kShoulderSurfer = 'detect_shoulder_surfers';
  static const String _kIgnoreFacingAway = 'ignore_onlookers_facing_away';
  static const String _kLockAfter = 'lock_after_minutes';
  static const String _kStopLocks = 'stop_locks_windows';
  static const String _kHideHotkey = 'hide_hotkey';
  static const String _kCamera = 'preferred_camera';
  static const String _kShowPreview = 'show_camera_preview';

  SharedPreferences? _prefs;

  /// 0.0 = lenient, 1.0 = strict.
  double sensitivity = 0.75;

  /// Protect the screen when a second face appears.
  bool detectShoulderSurfers = true;

  /// Let someone else be in view as long as they are clearly turned away.
  /// Off by default: any second face protects.
  bool ignoreOnlookersFacingAway = false;

  /// Choices for [lockAfterMinutes]. Zero is off.
  static const List<int> lockAfterChoices = <int>[0, 1, 2, 5, 10, 15];

  /// Lock Windows after nobody has been at the screen for this many minutes.
  int lockAfterMinutes = 0;

  /// Make Stop protection on the black screen lock Windows first.
  bool stopLocksWindows = false;

  /// Whether the "hide now" shortcut works while protecting.
  bool hideHotkey = true;

  /// The camera to use, as Windows names it. Null picks one automatically.
  String? preferredCamera;

  /// Show the live camera image in the status console.
  ///
  /// Detection is completely unaffected by this — the frames are captured and
  /// analysed either way. It only controls whether the video is drawn. Off is a
  /// reasonable preference for a tool that sits on screen all day: not everyone
  /// wants a live picture of themselves in the corner of their work.
  bool showCameraPreview = true;

  Future<void> load() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      sensitivity = (prefs.getDouble(_kSensitivity) ?? sensitivity).clamp(
        0.0,
        1.0,
      );
      detectShoulderSurfers =
          prefs.getBool(_kShoulderSurfer) ?? detectShoulderSurfers;
      ignoreOnlookersFacingAway =
          prefs.getBool(_kIgnoreFacingAway) ?? ignoreOnlookersFacingAway;
      final int lockAfter = prefs.getInt(_kLockAfter) ?? lockAfterMinutes;
      lockAfterMinutes = lockAfterChoices.contains(lockAfter) ? lockAfter : 0;
      stopLocksWindows = prefs.getBool(_kStopLocks) ?? stopLocksWindows;
      hideHotkey = prefs.getBool(_kHideHotkey) ?? hideHotkey;
      preferredCamera = prefs.getString(_kCamera);
      showCameraPreview = prefs.getBool(_kShowPreview) ?? showCameraPreview;
    } catch (e) {
      // Settings are a convenience; defaults are safe, so a failure here must
      // not stop the app from protecting the screen.
      debugPrint('SafeScreen: could not load settings: $e');
    }
  }

  Future<void> setSensitivity(double value) async {
    sensitivity = value.clamp(0.0, 1.0);
    try {
      await _prefs?.setDouble(_kSensitivity, sensitivity);
    } catch (e) {
      debugPrint('SafeScreen: could not save sensitivity: $e');
    }
  }

  Future<void> setDetectShoulderSurfers(bool value) async {
    detectShoulderSurfers = value;
    try {
      await _prefs?.setBool(_kShoulderSurfer, value);
    } catch (e) {
      debugPrint('SafeScreen: could not save shoulder-surfer setting: $e');
    }
  }

  Future<void> setIgnoreOnlookersFacingAway(bool value) async {
    ignoreOnlookersFacingAway = value;
    try {
      await _prefs?.setBool(_kIgnoreFacingAway, value);
    } catch (e) {
      debugPrint('SafeScreen: could not save onlooker setting: $e');
    }
  }

  Future<void> setLockAfterMinutes(int value) async {
    lockAfterMinutes = value;
    try {
      await _prefs?.setInt(_kLockAfter, value);
    } catch (e) {
      debugPrint('SafeScreen: could not save lock setting: $e');
    }
  }

  Future<void> setStopLocksWindows(bool value) async {
    stopLocksWindows = value;
    try {
      await _prefs?.setBool(_kStopLocks, value);
    } catch (e) {
      debugPrint('SafeScreen: could not save stop setting: $e');
    }
  }

  Future<void> setHideHotkey(bool value) async {
    hideHotkey = value;
    try {
      await _prefs?.setBool(_kHideHotkey, value);
    } catch (e) {
      debugPrint('SafeScreen: could not save shortcut setting: $e');
    }
  }

  Future<void> setPreferredCamera(String? value) async {
    preferredCamera = value;
    try {
      if (value == null) {
        await _prefs?.remove(_kCamera);
      } else {
        await _prefs?.setString(_kCamera, value);
      }
    } catch (e) {
      debugPrint('SafeScreen: could not save camera setting: $e');
    }
  }

  Future<void> setShowCameraPreview(bool value) async {
    showCameraPreview = value;
    try {
      await _prefs?.setBool(_kShowPreview, value);
    } catch (e) {
      debugPrint('SafeScreen: could not save preview setting: $e');
    }
  }
}
