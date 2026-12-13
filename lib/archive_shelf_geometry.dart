import 'dart:math' as math;
import 'package:flutter/painting.dart';
import 'package:flutter/rendering.dart' show Matrix4;

/// Shared geometry for the 3D Cover Flow shelf and its static loading skeleton.
/// Preserves the exact 30:41 hardcover book proportions while projecting each
/// volume as a solid hardcover cuboid (front cover + exposed spine on the left
/// wing + exposed layered paper page block on the right wing).
abstract final class ArchiveShelfGeometry {
  // A physical bank, not a full-window banner. Keep the same projection and
  // book proportions on phones, tablets and retained browsing panes.
  static const maxViewportWidth = 520.0;
  static const depthX = .66, depthY = -.30, rowStep = 2.5;

  /// Perspective foreshortening coefficient (`m[3, 2]`). Positive values shrink
  /// vertices with `z > 0` (farther) and enlarge vertices with `z < 0` (nearer).
  static const coverFlowPerspective = 0.00185;

  /// Flanking cover inward Y-rotation in radians (~54°).
  static const coverFlowMaxAngle = 54.0 * math.pi / 180.0;

  /// Vertical breathing room around the centered full-size 30:41 book cover,
  /// leaving a compact 28dp strip below for the subtle center reflection.
  static const coverFlowTopPad = 14.0;
  static const coverFlowBottomPad = 28.0;

  static double spineFor(double width) => (width * .045).clamp(15.5, 19.0);
  static double coverFor(double width) => (width * .37).clamp(117.0, 148.0);
  static double bodyHeight(double cover) => cover * 41 / 30;
  static double pitchFor(double width) =>
      (coverFor(width) * .56).clamp(66.0, 84.0);
  static double stackStepFor(double cover) => cover * .33;
  static double footprint(double spine, double cover) => cover;
  static double pullDistance(double cover) => cover * .84;
  static double baseY(double cover, double height) => coverFlowTopPad;
  static double rowHeight(double cover, double height) =>
      height + coverFlowTopPad + coverFlowBottomPad;
  static double railY(double distance) => 0;

  static Offset origin(double cover, double height, double weight) =>
      Offset.zero;

  /// Smoothstep transition from center (`0`) to flank (`1` at `|d| >= 1`).
  static double coverFlowFlankFactor(double distance) {
    final u = distance.abs().clamp(0.0, 1.0);
    return u * u * (3.0 - 2.0 * u);
  }

  /// Continuous C1 horizontal center offset from the viewport center.
  /// Gives the focused cover unobstructed breathing room while letting each
  /// flanking hardcover volume reveal both its cover and its 3D spine/pages.
  static double coverFlowOffsetX(double cover, double distance) {
    final absD = distance.abs();
    if (absD == 0) return 0;
    final firstGap = cover * .70;
    final step = stackStepFor(cover);
    final double offset;
    if (absD >= 1.0) {
      offset = firstGap + (absD - 1.0) * step;
    } else {
      offset = step * absD + (firstGap - step) * (2.0 * absD - absD * absD);
    }
    return distance < 0 ? -offset : offset;
  }

  /// Symmetric inward Y-rotation (`< 0` on left wing, `> 0` on right wing) so
  /// outer edges project slightly nearer/taller and inner edges recede toward
  /// the centered book.
  static double coverFlowAngleY(double distance) {
    if (distance == 0) return 0;
    final t = coverFlowFlankFactor(distance);
    return (distance > 0 ? 1.0 : -1.0) * coverFlowMaxAngle * t;
  }

  /// Scale smoothly tapers from `1.0` at center to `0.86` for immediate
  /// neighbors and down to `0.80` for outer wings.
  static double coverFlowScale(double distance) {
    final absD = distance.abs();
    if (absD == 0) return 1.0;
    final t = coverFlowFlankFactor(absD);
    final farTaper = (absD - 1.0).clamp(0.0, 4.0) * 0.015;
    return 1.0 - 0.14 * t - farTaper;
  }

  /// Subtle depth dimming for recessed flanking volumes (`0` on center book).
  static double coverFlowShadeAlpha(double distance, {required bool dark}) {
    final absD = distance.abs();
    if (absD <= 0.001) return 0.0;
    final t = coverFlowFlankFactor(absD);
    final far = (absD - 1.0).clamp(0.0, 4.0) / 4.0;
    return dark ? (t * 0.22 + far * 0.14) : (t * 0.13 + far * 0.08);
  }

  static final Matrix4 _perspectiveMatrix = Matrix4.identity()
    ..setEntry(3, 2, coverFlowPerspective);

  /// Centered projective 3D transform for the book's front cover plane (`z = 0`):
  /// `T(cx, cy) * P * Ry(angleY) * S(scale, scale, scale) * T(-cx, -cy)`.
  /// Passing [pivotY] lets bottom-aligned books of different heights share one
  /// camera horizon so every bottom edge and reflection sits on the same plane.
  static Matrix4 coverFlowTransform(
    double cover,
    double height,
    double distance, {
    double? pivotY,
  }) {
    if (distance.abs() < 0.0001) return Matrix4.identity();
    final cx = cover * 0.5;
    final cy = pivotY ?? height * 0.5;
    final angleY = coverFlowAngleY(distance);
    final scale = coverFlowScale(distance);
    return Matrix4.identity()
      ..translateByDouble(cx, cy, 0.0, 1.0)
      ..multiply(_perspectiveMatrix)
      ..rotateY(angleY)
      ..scaleByDouble(scale, scale, scale, 1.0)
      ..translateByDouble(-cx, -cy, 0.0, 1.0);
  }

  /// Projective 3D transform mapping local `(0..thickness, 0..height)` onto the
  /// left-wing book's outer spine plane, tucked 1.5px inward (`+x`) behind the
  /// front cover's left edge so separate TransformLayer anti-aliasing can never
  /// expose a hairline seam crack while keeping the visible spine width intact.
  static Matrix4 coverFlowLeftSpineTransform(
    Matrix4 coverMatrix,
    double thickness,
  ) => coverMatrix.clone()
    ..translateByDouble(1.5, 0.0, thickness + 1.0, 1.0)
    ..rotateY(math.pi / 2)
    ..scaleByDouble(
      thickness > 0 ? (thickness + 1.0) / thickness : 1.0,
      1.0,
      1.0,
      1.0,
    );

  /// Projective 3D transform mapping local `(0..thickness, 0..height)` onto the
  /// right-wing book's outer page-block fore-edge, tucked 2px behind the front
  /// cover's 4.5px rounded right corners so the seam and top/bottom corners
  /// join cleanly with zero notch or hairline gap.
  static Matrix4 coverFlowRightPagesTransform(
    Matrix4 coverMatrix,
    double cover,
  ) => coverMatrix.clone()
    ..translateByDouble(cover - 2.0, 0.0, 0.0, 1.0)
    ..rotateY(-math.pi / 2);
}
