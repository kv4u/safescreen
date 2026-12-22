import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/pause_controller.dart';

void main() {
  late PauseController p;
  late DateTime now;
  late int changes;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    changes = 0;
    p =
        PauseController()
          ..clock = (() => now)
          ..setProtecting(true)
          ..addListener(() => changes++);
  });

  void later(Duration d) {
    now = now.add(d);
    p.checkExpiry();
  }

  const Duration quarter = Duration(minutes: 15);

  test('cannot pause when protection is not running', () {
    p.setProtecting(false);
    p.pauseFor(quarter);
    expect(p.isPaused, isFalse);
  });

  test('ends by itself when the time is up', () {
    p.pauseFor(quarter);
    later(quarter - const Duration(seconds: 1));
    expect(p.isPaused, isTrue);
    later(const Duration(seconds: 1));
    expect(p.isPaused, isFalse);
    expect(changes, 2);
  });

  test('ends after sleeping past the time', () {
    p.pauseFor(quarter);
    later(const Duration(hours: 9));
    expect(p.isPaused, isFalse);
  });

  test('setting the clock back ends it instead of stretching it', () {
    p.pauseFor(quarter);
    later(const Duration(hours: -2));
    expect(p.isPaused, isFalse);
  });

  test('can be ended early', () {
    p.pauseFor(quarter);
    p.resume();
    expect(p.isPaused, isFalse);
  });

  test('pausing again counts from now', () {
    p.pauseFor(quarter);
    later(const Duration(minutes: 10));
    p.pauseFor(quarter);
    later(const Duration(minutes: 10));
    expect(p.isPaused, isTrue);
  });

  test('stopping protection clears the pause', () {
    p.pauseFor(quarter);
    p.setProtecting(false);
    p.setProtecting(true);
    expect(p.isPaused, isFalse);
  });

  test('a pause must have a length', () {
    p.pauseFor(Duration.zero);
    expect(p.isPaused, isFalse);
  });
}
