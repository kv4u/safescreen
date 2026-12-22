import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/protection_status.dart';

ProtectionStatus describe({
  bool hidden = false,
  bool paused = false,
  bool failed = false,
  bool starting = false,
  bool reconnecting = false,
}) => describeProtection(
  hiddenByUser: hidden,
  paused: paused,
  cameraFailed: failed,
  starting: starting,
  reconnecting: reconnecting,
);

void main() {
  test('protecting only when nothing is wrong', () {
    expect(describe(), ProtectionStatus.protecting);
  });

  test('a failed camera is not reported as starting while retrying', () {
    expect(
      describe(failed: true, starting: true),
      ProtectionStatus.cameraProblem,
    );
  });

  test('a pause is reported even if the camera had failed', () {
    expect(describe(paused: true, failed: true), ProtectionStatus.paused);
  });

  test('losing the camera mid-session is told apart from never opening it', () {
    expect(describe(reconnecting: true), ProtectionStatus.reconnecting);
  });

  test('hiding by hand wins, because the screen is dark either way', () {
    expect(describe(hidden: true, paused: true), ProtectionStatus.hidden);
  });

  test('every state that exposes the screen says so', () {
    for (final ProtectionStatus s in <ProtectionStatus>[
      ProtectionStatus.off,
      ProtectionStatus.paused,
      ProtectionStatus.cameraProblem,
    ]) {
      expect(s.label.toLowerCase(), contains('not protecting'));
    }
  });
}
