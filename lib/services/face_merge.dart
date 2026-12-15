// Combining the faces two detectors found into one honest count.
//
// SafeScreen runs two face models on every frame. The close-range model gives
// the user's head pose; the longer-range one exists only to notice someone
// standing farther back, who is too small in the picture for the first to see.
// The same face will usually be found by both, so before counting, duplicates
// have to be merged. Getting that wrong in either direction is costly:
//
//   * Failing to merge the user's own face makes every frame look like a
//     shoulder surfer, and the screen never reveals.
//   * Merging too eagerly hides a real second person.
//
// Pure Dart on purpose, like the rest of the decision logic, so it is covered
// by unit tests without a camera or a model.

import 'dart:math' as math;

/// An axis-aligned face rectangle in any consistent unit (pixels, normally).
class FaceBox {
  const FaceBox(this.left, this.top, this.right, this.bottom);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get area => math.max(0.0, width) * math.max(0.0, height);
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;

  bool containsPoint(double x, double y) =>
      x >= left && x <= right && y >= top && y <= bottom;

  /// Intersection over union, 0 when the boxes do not overlap or are empty.
  double iou(FaceBox other) {
    final double iw = math.min(right, other.right) - math.max(left, other.left);
    final double ih = math.min(bottom, other.bottom) - math.max(top, other.top);
    if (iw <= 0 || ih <= 0) return 0;
    final double inter = iw * ih;
    final double union = area + other.area - inter;
    return union <= 0 ? 0 : inter / union;
  }
}

/// Overlap at or above this is the same face, whatever the sizes.
const double kSameFaceIou = 0.3;

/// A box whose centre sits inside the other counts as the same face only if
/// the two are of comparable size, so a small face is not swallowed by a large
/// one it merely overlaps.
const double kSameFaceMinAreaRatio = 0.25;

/// Whether two detections describe the same face.
bool isSameFace(FaceBox a, FaceBox b) {
  if (a.area <= 0 || b.area <= 0) return false;
  if (a.iou(b) >= kSameFaceIou) return true;
  final double ratio = math.min(a.area, b.area) / math.max(a.area, b.area);
  if (ratio < kSameFaceMinAreaRatio) return false;
  return a.containsPoint(b.centerX, b.centerY) ||
      b.containsPoint(a.centerX, a.centerY);
}

/// The number of distinct faces across both detectors' results.
///
/// Never lower than the larger of the two lists' own distinct counts, and each
/// detector's boxes are assumed not to duplicate one another (each already
/// ran its own non-maximum suppression).
int countDistinctFaces(List<FaceBox> primary, List<FaceBox> secondary) {
  final List<FaceBox> distinct = List<FaceBox>.of(primary);
  for (final FaceBox candidate in secondary) {
    final bool known = distinct.any((FaceBox f) => isSameFace(f, candidate));
    if (!known) distinct.add(candidate);
  }
  return distinct.length;
}
