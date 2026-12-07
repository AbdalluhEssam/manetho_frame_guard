import '../frame_check.dart';
import '../frame_metrics.dart';

// Thresholds are constants at the top of the check so a tune is a one-line
// diff, and so the numbers can be quoted in the log and on the call.
// All of them are tied to the 320x240 ROI: re-tune if that size changes.

/// Fail dark below this mean luma (0-255).
const double kDarkMeanLuma = 55;

/// Fail washed out above this mean luma.
const double kBrightMeanLuma = 195;

/// Pixel at or below this level counts as crushed to black.
const int kDarkClipLevel = 12;

/// Pixel at or above this level counts as blown out.
const int kBrightClipLevel = 243;

/// Fail if more than this fraction of the ROI is crushed.
const double kMaxDarkClippedFraction = 0.25;

/// Fail if more than this fraction of the ROI is blown out.
const double kMaxBrightClippedFraction = 0.15;

/// Too dark or washed out.
///
/// Two signals: the mean, which describes the whole crop, and the clipped
/// fraction, which catches what the mean hides (half the frame black and half
/// blown averages to a comfortable 128).
class BrightnessCheck extends FrameCheck {
  const BrightnessCheck();

  @override
  String get id => 'brightness';

  @override
  String get label => 'Brightness';

  @override
  int get severity => 0;

  @override
  CheckResult evaluate(FrameSample sample) {
    final stats = measureBrightness(
      sample.gray,
      darkClipLevel: kDarkClipLevel,
      brightClipLevel: kBrightClipLevel,
    );
    final detail = 'mean ${stats.meanLuma.toStringAsFixed(1)}, '
        'dark clip ${(stats.darkClippedFraction * 100).toStringAsFixed(1)}%, '
        'bright clip ${(stats.brightClippedFraction * 100).toStringAsFixed(1)}%';

    final tooDark = stats.meanLuma < kDarkMeanLuma ||
        stats.darkClippedFraction > kMaxDarkClippedFraction;
    if (tooDark) {
      return CheckResult(
        id: id,
        label: label,
        passed: false,
        value: stats.meanLuma,
        unit: '',
        message: stats.darkClippedFraction > kMaxDarkClippedFraction
            ? 'Too dark: ${(stats.darkClippedFraction * 100).round()}% of the frame is black'
            : 'Too dark: add light',
        severity: severity,
        detail: detail,
      );
    }

    final tooBright = stats.meanLuma > kBrightMeanLuma ||
        stats.brightClippedFraction > kMaxBrightClippedFraction;
    if (tooBright) {
      return CheckResult(
        id: id,
        label: label,
        passed: false,
        value: stats.meanLuma,
        unit: '',
        message: stats.brightClippedFraction > kMaxBrightClippedFraction
            ? 'Washed out: ${(stats.brightClippedFraction * 100).round()}% is blown white'
            : 'Too bright: move away from the light',
        severity: severity,
        detail: detail,
      );
    }

    return CheckResult(
      id: id,
      label: label,
      passed: true,
      value: stats.meanLuma,
      unit: '',
      message: 'Exposure OK',
      severity: severity,
      detail: detail,
    );
  }
}
