import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/absence_lock.dart';
import 'package:safe_screen/services/gaze_detector_service.dart';

/// Feeds one update a second and counts how often it asked to lock.
class Sim {
  Sim({Duration after = const Duration(minutes: 1)})
    : lock = AbsenceLock(after: after);

  final AbsenceLock lock;
  DateTime now = DateTime(2026);
  int locks = 0;

  void run(Presence p, int seconds) {
    for (int i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      if (lock.update(p, now)) locks++;
    }
  }
}

void main() {
  group('AbsenceLock', () {
    test('locks only after the full time, and only once', () {
      final Sim s = Sim()..run(Presence.absent, 60);
      expect(s.locks, 0);
      s.run(Presence.absent, 1);
      expect(s.locks, 1);
      s.run(Presence.absent, 600);
      expect(s.locks, 1);
    });

    test('never locks when turned off', () {
      final Sim s = Sim(after: Duration.zero)..run(Presence.absent, 3600);
      expect(s.locks, 0);
      expect(s.lock.secondsLeft(s.now), isNull);
    });

    test('being seen starts the wait again', () {
      final Sim s =
          Sim()
            ..run(Presence.absent, 50)
            ..run(Presence.present, 1)
            ..run(Presence.absent, 50);
      expect(s.locks, 0);
    });

    test('a blind camera never locks, and restarts the wait', () {
      final Sim s =
          Sim()
            ..run(Presence.unknown, 600)
            ..run(Presence.absent, 50)
            ..run(Presence.unknown, 10)
            ..run(Presence.absent, 50);
      expect(s.locks, 0);
    });

    test('a few dropped frames do not restart the wait', () {
      final Sim s = Sim();
      for (int i = 0; i < 7; i++) {
        s
          ..run(Presence.absent, 9)
          ..run(Presence.unknown, 1);
      }
      expect(s.locks, 1);
    });

    test('locks again only after the user has been seen', () {
      final Sim s =
          Sim()
            ..run(Presence.absent, 61)
            ..run(Presence.unknown, 5)
            ..run(Presence.absent, 120);
      expect(s.locks, 1);
      s
        ..run(Presence.present, 1)
        ..run(Presence.absent, 61);
      expect(s.locks, 2);
    });

    test('time asleep does not count', () {
      final Sim s = Sim()..run(Presence.absent, 30);
      s.now = s.now.add(const Duration(hours: 8));
      s.run(Presence.absent, 50);
      expect(s.locks, 0);
    });

    test('counts down only near the end', () {
      final Sim s = Sim()..run(Presence.absent, 31);
      expect(s.lock.secondsLeft(s.now), isNull);
      s.run(Presence.absent, 20);
      expect(s.lock.secondsLeft(s.now), 10);
      s.run(Presence.absent, 10);
      expect(s.lock.secondsLeft(s.now), isNull);
    });
  });

  group('GazeDetectorService.presence', () {
    test('is unknown before any frame', () {
      expect(GazeDetectorService().presence, Presence.unknown);
    });

    test('is absent when nobody is in frame', () {
      final GazeDetectorService d = GazeDetectorService();
      d.observe(const GazeSample.noFace());
      expect(d.presence, Presence.absent);
    });

    test('is present for a face, even one looking away', () {
      final GazeDetectorService d = GazeDetectorService();
      d.observe(const GazeSample(faceCount: 1, yawDeg: 80));
      expect(d.presence, Presence.present);
    });

    test('is unknown when the detector fails', () {
      final GazeDetectorService d = GazeDetectorService();
      d.observe(const GazeSample.noFace());
      d.observeError();
      expect(d.presence, Presence.unknown);
    });

    test('is unknown once frames stop arriving', () {
      final GazeDetectorService d = GazeDetectorService();
      DateTime now = DateTime(2026);
      d.clock = () => now;
      d.observe(const GazeSample.noFace());
      now = now.add(const Duration(seconds: 10));
      expect(d.presence, Presence.unknown);
    });
  });
}
