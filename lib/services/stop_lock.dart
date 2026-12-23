// Making the black screen's Stop button lock Windows before it stops.
//
// LockWorkStation only asks for a lock, and Windows carries it out a moment
// later. Taking the black screen down straight away would show the desktop in
// between, so this waits until the lock is seen. Pure Dart, unit-tested.

class StopLock {
  /// How long to wait for the lock before treating it as refused.
  static const Duration timeout = Duration(seconds: 10);

  DateTime? _since;
  bool _refused = false;

  bool get isWaiting => _since != null;

  /// Windows did not lock, for example because an administrator has disabled
  /// it. The Stop button must then simply stop: with a dead camera there would
  /// be no other way past the black screen.
  bool get refused => _refused;

  /// The user asked to stop. [accepted] is whether Windows took the request.
  void begin(DateTime now, {required bool accepted}) {
    if (accepted) {
      _since = now;
    } else {
      _refused = true;
    }
  }

  /// Feed regularly. Returns true once, when it is safe to stop.
  bool update(DateTime now, {required bool locked}) {
    final DateTime? since = _since;
    if (since == null) return false;
    if (locked) {
      _since = null;
      return true;
    }
    if (now.isBefore(since) || now.difference(since) >= timeout) {
      _since = null;
      _refused = true;
    }
    return false;
  }
}
