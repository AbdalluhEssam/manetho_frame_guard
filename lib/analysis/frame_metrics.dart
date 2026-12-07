import 'dart:math' as math;
import 'dart:typed_data';

/// Pure pixel and orientation maths.
///
/// Deliberately free of Flutter and camera imports so the four metrics can be
/// unit tested with synthetic buffers and timed from a plain Dart script.
/// Every check in `lib/analysis/checks/` is a thin policy layer over these
/// functions: the maths lives here, the thresholds live in the check file.

/// Mean luma plus the fraction of pixels crushed to black or blown to white.
class BrightnessStats {
  const BrightnessStats({
    required this.meanLuma,
    required this.darkClippedFraction,
    required this.brightClippedFraction,
  });

  /// Mean of the ROI, 0-255.
  final double meanLuma;

  /// Fraction of ROI pixels at or below [darkClipLevel].
  final double darkClippedFraction;

  /// Fraction of ROI pixels at or above [brightClipLevel].
  final double brightClippedFraction;

  @override
  String toString() =>
      'BrightnessStats(mean: ${meanLuma.toStringAsFixed(1)}, '
      'darkClip: ${(darkClippedFraction * 100).toStringAsFixed(1)}%, '
      'brightClip: ${(brightClippedFraction * 100).toStringAsFixed(1)}%)';
}

/// Variance of the 4-neighbour Laplacian, the standard "is it sharp" measure.
class BlurStats {
  const BlurStats({
    required this.laplacianVariance,
    required this.meanAbsLaplacian,
  });

  /// Variance of the Laplacian response over interior pixels.
  ///
  /// Scale dependent: only comparable with numbers measured at the same ROI
  /// size (320x240 here).
  final double laplacianVariance;

  /// Mean |Laplacian|. Kept as a secondary signal for very low contrast stone,
  /// where the variance is noisy. Not used for the pass/fail decision.
  final double meanAbsLaplacian;

  @override
  String toString() =>
      'BlurStats(variance: ${laplacianVariance.toStringAsFixed(1)}, '
      'meanAbs: ${meanAbsLaplacian.toStringAsFixed(2)})';
}

/// Specular clipping: how much of the ROI is near-white, and whether it is a
/// blob (one long run) rather than scattered noise.
class GlareStats {
  const GlareStats({
    required this.clippedFraction,
    required this.longestRowRun,
    required this.longestColumnRun,
    required this.centroidX,
    required this.centroidY,
  });

  /// Fraction of ROI pixels above the clip level.
  final double clippedFraction;

  /// Longest unbroken run of clipped pixels inside one row, in pixels.
  final int longestRowRun;

  /// Longest unbroken run of clipped pixels inside one column, in pixels.
  final int longestColumnRun;

  /// Centroid of the clipped pixels, 0..1 across and down the ROI. Null when
  /// nothing is clipped. Used only to name the side in the message.
  final double? centroidX;
  final double? centroidY;

  @override
  String toString() =>
      'GlareStats(clipped: ${(clippedFraction * 100).toStringAsFixed(2)}%, '
      'runRow: $longestRowRun, runCol: $longestColumnRun)';
}

/// Mean luma and clipped fractions, one histogram pass over the ROI.
BrightnessStats measureBrightness(
  Uint8List gray, {
  int darkClipLevel = 12,
  int brightClipLevel = 243,
}) {
  if (gray.isEmpty) {
    throw ArgumentError.value(gray, 'gray', 'ROI must not be empty');
  }
  final histogram = List<int>.filled(256, 0);
  for (var i = 0; i < gray.length; i++) {
    histogram[gray[i]]++;
  }
  var sum = 0;
  for (var level = 0; level < 256; level++) {
    sum += level * histogram[level];
  }
  var darkClipped = 0;
  for (var level = 0; level <= darkClipLevel; level++) {
    darkClipped += histogram[level];
  }
  var brightClipped = 0;
  for (var level = brightClipLevel; level < 256; level++) {
    brightClipped += histogram[level];
  }
  final n = gray.length;
  return BrightnessStats(
    meanLuma: sum / n,
    darkClippedFraction: darkClipped / n,
    brightClippedFraction: brightClipped / n,
  );
}

/// Variance of the 4-neighbour Laplacian, in integer arithmetic.
///
/// L = 4*centre - (up + down + left + right). A flat or soft region gives L
/// near zero everywhere, so the variance collapses; engraved edges give large
/// positive and negative responses, so the variance stays high.
BlurStats measureBlur(Uint8List gray, int width, int height) {
  if (width < 3 || height < 3) {
    throw ArgumentError('ROI must be at least 3x3, got ${width}x$height');
  }
  if (gray.length < width * height) {
    throw ArgumentError(
      'Buffer holds ${gray.length} bytes, expected at least ${width * height}',
    );
  }
  var sum = 0;
  var sumSquares = 0;
  var absSum = 0;
  var count = 0;
  for (var y = 1; y < height - 1; y++) {
    var index = y * width + 1;
    for (var x = 1; x < width - 1; x++, index++) {
      final laplacian = 4 * gray[index] -
          gray[index - 1] -
          gray[index + 1] -
          gray[index - width] -
          gray[index + width];
      sum += laplacian;
      sumSquares += laplacian * laplacian;
      absSum += laplacian.abs();
      count++;
    }
  }
  final mean = sum / count;
  final variance = sumSquares / count - mean * mean;
  return BlurStats(
    laplacianVariance: variance < 0 ? 0 : variance,
    meanAbsLaplacian: absSum / count,
  );
}

/// Clipped fraction, longest run, and centroid of near-white pixels.
///
/// A spotlight or a glass reflection is one contiguous blob, so a long run is a
/// better signal than the plain fraction, which also fires on scattered
/// specular noise from stone grain.
GlareStats measureGlare(
  Uint8List gray,
  int width,
  int height, {
  int clippedLevel = 250,
}) {
  if (gray.length < width * height) {
    throw ArgumentError(
      'Buffer holds ${gray.length} bytes, expected at least ${width * height}',
    );
  }
  var clipped = 0;
  var sumX = 0;
  var sumY = 0;
  var longestRowRun = 0;
  for (var y = 0; y < height; y++) {
    final rowStart = y * width;
    var run = 0;
    for (var x = 0; x < width; x++) {
      if (gray[rowStart + x] > clippedLevel) {
        run++;
        clipped++;
        sumX += x;
        sumY += y;
        if (run > longestRowRun) longestRowRun = run;
      } else {
        run = 0;
      }
    }
  }
  var longestColumnRun = 0;
  for (var x = 0; x < width; x++) {
    var run = 0;
    for (var y = 0; y < height; y++) {
      if (gray[y * width + x] > clippedLevel) {
        run++;
        if (run > longestColumnRun) longestColumnRun = run;
      } else {
        run = 0;
      }
    }
  }
  final total = width * height;
  return GlareStats(
    clippedFraction: clipped / total,
    longestRowRun: longestRowRun,
    longestColumnRun: longestColumnRun,
    centroidX: clipped == 0 ? null : sumX / clipped / width,
    centroidY: clipped == 0 ? null : sumY / clipped / height,
  );
}

double _degrees(double radians) => radians * 180.0 / math.pi;

/// Roll: how far the device's x axis is tilted away from horizontal, in
/// degrees, from the gravity vector.
///
/// Works both upright on a plaque (gravity mostly along y) and flat over a coin
/// (gravity mostly along z), which is why this form is used instead of a
/// screen-orientation-specific formula.
double rollDegrees(double x, double y, double z) =>
    _degrees(math.atan2(x, math.sqrt(y * y + z * z)));

/// Pitch: how far the top of the phone leans toward or away from the subject.
/// Only meaningful while the phone is roughly upright (see [isRoughlyUpright]).
double pitchDegrees(double x, double y, double z) =>
    _degrees(math.atan2(z, math.sqrt(x * x + y * y)));

/// True when gravity runs mostly along the device y axis, i.e. the phone is
/// held upright like a camera pointed at a wall rather than flat over a table.
bool isRoughlyUpright(double x, double y, double z) =>
    y.abs() > z.abs();

/// One-pole low pass, applied per axis to the accelerometer before the angles
/// are computed. Raw accelerometer data is noisy enough to make the tilt chip
/// flicker at 60 Hz.
class LowPass {
  LowPass(this.alpha) : assert(alpha > 0 && alpha <= 1);

  final double alpha;
  double? _value;

  double filter(double sample) {
    final previous = _value;
    final next = previous == null ? sample : previous + alpha * (sample - previous);
    _value = next;
    return next;
  }

  void reset() => _value = null;
}
