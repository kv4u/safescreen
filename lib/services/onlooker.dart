// Sorting the user from everyone else in the picture, and judging whether
// anyone else is facing the screen.
//
// Pure Dart, so it is unit-tested without a camera or a model.

import 'face_merge.dart';
import 'head_pose_estimator.dart';

/// One detected face: where it is, and which way it points if that was
/// measurable.
class FaceReading {
  const FaceReading(this.box, this.pose);

  final FaceBox box;

  /// Null when the keypoints were missing or degenerate.
  final HeadPose? pose;
}

/// An onlooker counts as turned away only beyond this yaw.
///
/// Deliberately wide. The camera sits on the screen, so someone reading it
/// points roughly at the camera, but keypoints on a small face are noisy: a
/// person standing well back and looking straight at the camera measured up to
/// 18 degrees off in testing.
const double kOnlookerTurnedAwayDeg = 35.0;

/// Faces narrower than this fraction of the picture are too small for their
/// direction to be believed.
const double kMinReadableFaceWidth = 0.03;

/// Whether [face] may be looking at the screen. Anything that cannot be
/// measured counts as facing it: not knowing must protect.
bool mayBeFacingScreen(FaceReading face, {required double frameWidth}) {
  final HeadPose? pose = face.pose;
  if (pose == null || !pose.yaw.isFinite || frameWidth <= 0) return true;
  if (face.box.width / frameWidth < kMinReadableFaceWidth) return true;
  return pose.yaw.abs() <= kOnlookerTurnedAwayDeg;
}

/// Everyone in one frame, sorted into the user and the rest.
class SceneReading {
  const SceneReading({
    required this.faceCount,
    required this.user,
    required this.onlookerFacing,
  });

  final int faceCount;

  /// The largest face, which is the one nearest the screen. Null when nobody
  /// was found, or when the largest face was missed by the close-range model
  /// that supplies head pose: a smaller face must not stand in for the user.
  final FaceReading? user;

  /// Whether anyone other than the user may be facing the screen.
  final bool onlookerFacing;
}

/// Combines both models' results. [close] supplies the user's head pose;
/// [wide] only adds people.
SceneReading readScene(
  List<FaceReading> close,
  List<FaceReading> wide, {
  required double frameWidth,
}) {
  if (close.isEmpty) {
    return SceneReading(
      faceCount: wide.length,
      user: null,
      onlookerFacing: wide.isNotEmpty,
    );
  }

  final FaceReading user = close.reduce(
    (FaceReading a, FaceReading b) => b.box.area > a.box.area ? b : a,
  );
  // Both models' readings of an onlooker are kept, so if either says the
  // person faces the screen, that is believed.
  final List<FaceReading> others = <FaceReading>[
    ...close.where((FaceReading f) => !identical(f, user)),
    ...wide.where((FaceReading f) => !isSameFace(f.box, user.box)),
  ];

  return SceneReading(
    faceCount: countDistinctFaces(
      close.map((FaceReading f) => f.box).toList(),
      wide.map((FaceReading f) => f.box).toList(),
    ),
    user:
        others.any((FaceReading f) => f.box.area > user.box.area) ? null : user,
    onlookerFacing: others.any(
      (FaceReading f) => mayBeFacingScreen(f, frameWidth: frameWidth),
    ),
  );
}
