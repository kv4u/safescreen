import 'package:flutter_test/flutter_test.dart';
import 'package:safe_screen/services/face_merge.dart';

// Boxes below are what the two models actually returned on a 1920x1080 test
// photo of a user seated close to the camera with a second person well behind.
const FaceBox userClose = FaceBox(680, 352, 973, 645);
const FaceBox userWide = FaceBox(666, 340, 981, 655);
const FaceBox personBehind = FaceBox(1406, 448, 1500, 541);

void main() {
  group('countDistinctFaces', () {
    test('the same single face from both models counts once', () {
      expect(countDistinctFaces([userClose], [userWide]), 1);
    });

    test('a person only the wide model found is counted', () {
      expect(countDistinctFaces([userClose], [userWide, personBehind]), 2);
    });

    test('both models finding both people counts two', () {
      expect(
        countDistinctFaces([userClose, personBehind], [userWide, personBehind]),
        2,
      );
    });

    test('the wide model finding nothing leaves the primary count', () {
      expect(countDistinctFaces([userClose], const []), 1);
    });

    test('the wide model alone seeing faces never lowers the count', () {
      expect(countDistinctFaces([userClose, personBehind], const []), 2);
    });

    test('three people count three', () {
      const FaceBox third = FaceBox(100, 100, 190, 190);
      expect(
        countDistinctFaces([userClose], [userWide, personBehind, third]),
        3,
      );
    });
  });

  group('isSameFace', () {
    test('a model-sized difference in the box is still the same face', () {
      expect(isSameFace(userClose, userWide), isTrue);
    });

    test('faces side by side are different', () {
      expect(isSameFace(userClose, personBehind), isFalse);
    });

    test('a face adjacent to another, touching, is different', () {
      expect(
        isSameFace(
          const FaceBox(0, 0, 100, 100),
          const FaceBox(100, 0, 200, 100),
        ),
        isFalse,
      );
    });

    test('a small face inside a much larger box is not swallowed', () {
      expect(isSameFace(userClose, const FaceBox(780, 450, 830, 500)), isFalse);
    });

    test('degenerate boxes are never the same as anything', () {
      expect(isSameFace(const FaceBox(5, 5, 5, 5), userClose), isFalse);
    });
  });
}
