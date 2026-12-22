// Temporarily pausing protection, for example to free the camera for a call.
//
// Shared by the tray menu, which asks for a pause, and the protection screen,
// which carries it out. A pause always has an end: a privacy tool that can be
// switched off and forgotten would not protect anyone.

import 'package:flutter/foundation.dart';

class PauseController extends ChangeNotifier {
  static final PauseController instance = PauseController();

  /// Injectable clock, so expiry is testable without real waiting.
  DateTime Function() clock = DateTime.now;

  bool _isProtecting = false;
  DateTime? _startedAt;
  DateTime? _endsAt;

  /// Whether there is a protection session to pause.
  bool get isProtecting => _isProtecting;

  bool get isPaused => _endsAt != null;

  /// When protection starts again, or null when not paused.
  DateTime? get endsAt => _endsAt;

  /// Called as the protection screen opens and closes. Clears any pause.
  void setProtecting(bool value) {
    _isProtecting = value;
    _startedAt = null;
    _endsAt = null;
    notifyListeners();
  }

  /// Does nothing unless protection is running. Pausing again while paused
  /// starts the new duration from now.
  void pauseFor(Duration duration) {
    if (!_isProtecting || duration <= Duration.zero) return;
    final DateTime now = clock();
    _startedAt = now;
    _endsAt = now.add(duration);
    notifyListeners();
  }

  void resume() {
    if (!isPaused) return;
    _startedAt = null;
    _endsAt = null;
    notifyListeners();
  }

  /// Ends the pause if its time is up. Wall-clock time, so a pause that ran
  /// out while the PC slept ends on waking. A clock set back to before the
  /// pause began also ends it, rather than stretching it.
  void checkExpiry() {
    if (!isPaused) return;
    final DateTime now = clock();
    if (!now.isBefore(_endsAt!) || now.isBefore(_startedAt!)) resume();
  }
}
