import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/camera_recovery.dart';

bool miss(CameraRecovery r, int times) {
  bool lost = false;
  for (int i = 0; i < times; i++) {
    lost = r.frameMissed();
  }
  return lost;
}

void main() {
  const int limit = CameraRecovery.failuresBeforeReconnect;

  test('a few missed frames do not count as a lost camera', () {
    expect(miss(CameraRecovery(), limit - 1), isFalse);
  });

  test('a run of missed frames does', () {
    expect(miss(CameraRecovery(), limit), isTrue);
  });

  test('one good frame starts the count again', () {
    final CameraRecovery r = CameraRecovery();
    miss(r, limit - 1);
    r.frameArrived();
    expect(miss(r, limit - 1), isFalse);
  });

  test('retries back off to ten seconds and never stop', () {
    final CameraRecovery r = CameraRecovery();
    expect(
      [for (int i = 0; i < 6; i++) r.nextDelay().inSeconds],
      [1, 2, 4, 8, 10, 10],
    );
  });

  test('reopening clears the count but keeps the back-off', () {
    final CameraRecovery r = CameraRecovery();
    miss(r, limit);
    r.nextDelay();
    r.reopened();
    expect(r.shouldReconnect, isFalse);
    expect(r.nextDelay().inSeconds, 2);
  });

  test('a good frame resets the back-off', () {
    final CameraRecovery r = CameraRecovery();
    r.nextDelay();
    r.nextDelay();
    r.frameArrived();
    expect(r.nextDelay().inSeconds, 1);
  });
}
