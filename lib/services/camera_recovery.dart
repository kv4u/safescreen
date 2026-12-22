// Deciding when a camera has died and how often to try reopening it.
//
// A webcam stops delivering frames after sleep, after being unplugged, or when
// another program takes it. The screen protects throughout; this only decides
// when to reconnect. Pure Dart, so the policy is unit-tested.

class CameraRecovery {
  /// One missed frame is normal. This many in a row, about two seconds, is not.
  static const int failuresBeforeReconnect = 5;

  static const Duration _firstDelay = Duration(seconds: 1);
  static const Duration _maxDelay = Duration(seconds: 10);

  int _failures = 0;
  Duration _delay = _firstDelay;

  /// A usable frame arrived.
  void frameArrived() {
    _failures = 0;
    _delay = _firstDelay;
  }

  /// No frame arrived. Returns [shouldReconnect].
  bool frameMissed() {
    _failures++;
    return shouldReconnect;
  }

  /// True once enough frames in a row are missing to call the camera lost.
  bool get shouldReconnect => _failures >= failuresBeforeReconnect;

  /// The camera was reopened. It still has to deliver a frame before the
  /// back-off resets, so one that opens but stays silent is not hammered.
  void reopened() => _failures = 0;

  /// How long to wait before the next attempt, doubling up to ten seconds.
  Duration nextDelay() {
    final Duration current = _delay;
    final Duration doubled = _delay * 2;
    _delay = doubled > _maxDelay ? _maxDelay : doubled;
    return current;
  }
}
