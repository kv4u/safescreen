import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/stop_lock.dart';

void main() {
  final DateTime t0 = DateTime(2026, 1, 1, 12);
  late StopLock lock;
  setUp(() => lock = StopLock());

  test('never stops unless asked to', () {
    expect(lock.update(t0, locked: true), isFalse);
  });

  test('waits until Windows is really locked, then stops once', () {
    lock.begin(t0, accepted: true);
    expect(lock.update(t0, locked: false), isFalse);
    expect(lock.isWaiting, isTrue);
    expect(lock.update(t0, locked: true), isTrue);
    expect(lock.update(t0, locked: true), isFalse);
    expect(lock.refused, isFalse);
  });

  test('a refused request is reported and never stops by itself', () {
    lock.begin(t0, accepted: false);
    expect(lock.refused, isTrue);
    expect(lock.update(t0, locked: false), isFalse);
  });

  test('a lock that never comes counts as refused', () {
    lock.begin(t0, accepted: true);
    expect(lock.update(t0.add(StopLock.timeout), locked: false), isFalse);
    expect(lock.refused, isTrue);
    expect(lock.isWaiting, isFalse);
  });

  test('a lock seen after sleeping past the timeout still counts', () {
    lock.begin(t0, accepted: true);
    expect(lock.update(t0.add(const Duration(hours: 8)), locked: true), isTrue);
  });
}
