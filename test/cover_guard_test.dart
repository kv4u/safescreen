import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/cover_guard.dart';

void main() {
  final DateTime start = DateTime(2026, 1, 1, 12);
  DateTime at(int ms) => start.add(Duration(milliseconds: ms));

  test('leaves a cover that fits alone', () {
    final CoverGuard g = CoverGuard();
    for (int i = 0; i < 20; i++) {
      expect(g.shouldFit(fits: true, now: at(i * 500)), isFalse);
    }
  });

  test('refits on the first check that finds a gap', () {
    final CoverGuard g = CoverGuard();
    expect(g.shouldFit(fits: true, now: at(0)), isFalse);
    expect(g.shouldFit(fits: false, now: at(500)), isTrue);
  });

  test('slows down but never gives up when refitting does not work', () {
    final CoverGuard g = CoverGuard(quickAttempts: 3);
    final List<int> fits = <int>[
      for (int ms = 0; ms <= 20000; ms += 500)
        if (g.shouldFit(fits: false, now: at(ms))) ms,
    ];
    expect(fits, <int>[0, 500, 1000, 6000, 11000, 16000]);
  });

  test('a later change gets a quick response again', () {
    final CoverGuard g = CoverGuard(quickAttempts: 1);
    expect(g.shouldFit(fits: false, now: at(0)), isTrue);
    expect(g.shouldFit(fits: false, now: at(500)), isFalse);
    expect(g.shouldFit(fits: true, now: at(1000)), isFalse);
    expect(g.shouldFit(fits: false, now: at(1500)), isTrue);
  });

  test('a new blackout starts fresh', () {
    final CoverGuard g = CoverGuard(quickAttempts: 1);
    expect(g.shouldFit(fits: false, now: at(0)), isTrue);
    g.reset();
    expect(g.shouldFit(fits: false, now: at(500)), isTrue);
  });

  test('a clock set backwards does not stall refitting', () {
    final CoverGuard g = CoverGuard(quickAttempts: 1);
    expect(g.shouldFit(fits: false, now: at(0)), isTrue);
    expect(g.shouldFit(fits: false, now: at(-3600000)), isTrue);
  });
}
