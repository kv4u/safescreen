import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/face_merge.dart';
import 'package:safe_screen/services/head_pose_estimator.dart';
import 'package:safe_screen/services/onlooker.dart';

const double frameWidth = 1920;

HeadPose pose(double yaw) =>
    HeadPose(yaw: yaw, roll: 0, pitchRatio: 0.6, eyeSpan: 40, tragionSpan: 80);

// Box positions measured on a 1920x1080 test photo.
const FaceBox userBox = FaceBox(680, 352, 973, 645);
const FaceBox userBoxWide = FaceBox(666, 340, 981, 655);
const FaceBox behindBox = FaceBox(1406, 448, 1500, 541);

SceneReading read(List<FaceReading> close, List<FaceReading> wide) =>
    readScene(close, wide, frameWidth: frameWidth);

void main() {
  final FaceReading user = FaceReading(userBox, pose(3));
  final FaceReading userWide = FaceReading(userBoxWide, pose(3));

  group('readScene', () {
    test('the user alone is not their own onlooker', () {
      final SceneReading s = read([user], [userWide]);
      expect(s.faceCount, 1);
      expect(s.user, same(user));
      expect(s.onlookerFacing, isFalse);
    });

    test('the largest face is the user, whatever order they come in', () {
      final FaceReading other = FaceReading(behindBox, pose(0));
      expect(read([other, user], const []).user, same(user));
      expect(read([user, other], const []).user, same(user));
    });

    test('a person behind facing the screen is reported', () {
      final SceneReading s = read(
        [user],
        [userWide, FaceReading(behindBox, pose(-18))],
      );
      expect(s.faceCount, 2);
      expect(s.onlookerFacing, isTrue);
    });

    test('a person behind who is turned away is counted but not facing', () {
      final SceneReading s = read(
        [user],
        [userWide, FaceReading(behindBox, pose(50))],
      );
      expect(s.faceCount, 2);
      expect(s.onlookerFacing, isFalse);
    });

    test('one facing onlooker among several is enough', () {
      final SceneReading s = read(
        [user],
        [
          FaceReading(behindBox, pose(50)),
          FaceReading(const FaceBox(100, 400, 200, 500), pose(5)),
        ],
      );
      expect(s.onlookerFacing, isTrue);
    });

    test('if the models disagree, the one saying "facing" is believed', () {
      final SceneReading s = read(
        [user, FaceReading(behindBox, pose(50))],
        [FaceReading(behindBox, pose(5))],
      );
      expect(s.faceCount, 2);
      expect(s.onlookerFacing, isTrue);
    });

    test('a smaller face never stands in for a larger one', () {
      final SceneReading s = read(
        [FaceReading(behindBox, pose(0))],
        [userWide],
      );
      expect(s.faceCount, 2);
      expect(s.user, isNull);
    });
  });

  group('mayBeFacingScreen fails closed', () {
    test('when there is no pose', () {
      expect(
        mayBeFacingScreen(
          const FaceReading(behindBox, null),
          frameWidth: frameWidth,
        ),
        isTrue,
      );
    });

    test('when the face is too small to judge', () {
      expect(
        mayBeFacingScreen(
          FaceReading(const FaceBox(0, 0, 40, 40), pose(60)),
          frameWidth: frameWidth,
        ),
        isTrue,
      );
    });

    test('when the frame width is unknown', () {
      expect(
        mayBeFacingScreen(FaceReading(behindBox, pose(60)), frameWidth: 0),
        isTrue,
      );
    });
  });
}
