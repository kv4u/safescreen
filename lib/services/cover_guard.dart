// Decides when to refit the blackout to the desktop.
//
// The blackout used to be measured once, when it appeared, so a monitor plugged
// in afterwards stayed readable. It is now checked for as long as it is up.
//
// Pure Dart, so the pacing can be unit-tested.

class CoverGuard {
  CoverGuard({
    this.quickAttempts = 6,
    this.slowInterval = const Duration(seconds: 5),
  });

  /// Refits made on consecutive checks before slowing down.
  final int quickAttempts;

  /// Pace after that. Something Windows will not allow should not make the
  /// window twitch twice a second, but it is never given up on: a gap in the
  /// cover is a readable screen.
  final Duration slowInterval;

  int _attempts = 0;
  DateTime? _last;

  /// Call on every check while the blackout is up. True means refit now.
  bool shouldFit({required bool fits, required DateTime now}) {
    if (fits) {
      reset();
      return false;
    }
    final DateTime? last = _last;
    if (_attempts >= quickAttempts &&
        last != null &&
        now.difference(last).abs() < slowInterval) {
      return false;
    }
    _attempts++;
    _last = now;
    return true;
  }

  /// Call when a new blackout goes up.
  void reset() {
    _attempts = 0;
    _last = null;
  }
}
