// Deciding when the user has been gone long enough to lock Windows.
//
// Pure Dart, so the timing is unit-tested without a camera or a real lock.

import 'gaze_detector_service.dart';

class AbsenceLock {
  AbsenceLock({required this.after});

  /// How long nobody must be seen before locking. Zero means never.
  final Duration after;

  /// How long before locking the countdown is shown.
  static const Duration warning = Duration(seconds: 20);

  /// A longer pause than this between updates means the PC slept or the app
  /// stalled. That time was not observed, so it does not count as absence.
  /// Otherwise waking the PC could lock it again straight after sign-in.
  static const Duration _maxGap = Duration(seconds: 5);

  DateTime? _absentSince;
  DateTime? _lastUpdate;
  DateTime? _unknownSince;
  bool _fired = false;

  /// Feed regularly. Returns true exactly once per absence, when it is time to
  /// lock.
  ///
  /// Only [Presence.absent] counts. A camera that cannot see is not proof that
  /// anyone left, so it restarts the wait once it lasts longer than a few
  /// dropped frames.
  bool update(Presence presence, DateTime now) {
    final DateTime? last = _lastUpdate;
    _lastUpdate = now;
    if (last != null &&
        (now.isBefore(last) || now.difference(last) > _maxGap)) {
      _absentSince = null;
    }

    switch (presence) {
      case Presence.present:
        _fired = false;
        _absentSince = null;
        _unknownSince = null;
        return false;
      case Presence.unknown:
        final DateTime blindSince = _unknownSince ??= now;
        if (now.difference(blindSince) > _maxGap) _absentSince = null;
        return false;
      case Presence.absent:
        _unknownSince = null;
    }

    final DateTime since = _absentSince ??= now;
    if (after <= Duration.zero || _fired) return false;
    if (now.difference(since) < after) return false;
    _fired = true;
    return true;
  }

  /// Whole seconds until Windows locks, during the final [warning] period.
  /// Null at any other time.
  int? secondsLeft(DateTime now) {
    final DateTime? since = _absentSince;
    if (since == null || after <= Duration.zero || _fired) return null;
    final Duration left = after - now.difference(since);
    if (left > warning) return null;
    return left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
  }
}
