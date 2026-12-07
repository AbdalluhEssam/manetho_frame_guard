import '../frame_check.dart';
import '../frame_metrics.dart';

// Thresholds are constants at the top of the check so a tune is a one-line
// diff. Percentages are of the 320x240 ROI.

/// A pixel above this level is treated as a specular highlight.
const int kGlareClipLevel = 250;

/// Fail above this fraction of clipped pixels.
const double kMaxGlareClippedFraction = 0.025;

/// Fail when one unbroken run is longer than this fraction of the ROI width
/// (for rows) or height (for columns). A spotlight or a glass reflection is
/// one blob; scattered grain highlights never produce a long run.
const double kMaxGlareRunFraction = 0.18;

/// Specular clipping from a lamp, a window or a shiny surface.
class GlareCheck extends FrameCheck {
  const GlareCheck();

  @override
  String get id => 'glare';

  @override
  String get label => 'Glare';

  @override
  int get severity => 2;

  @override
  CheckResult evaluate(FrameSample sample) {
    final stats = measureGlare(
      sample.gray,
      sample.width,
      sample.height,
      clippedLevel: kGlareClipLevel,
    );
    final maxRunFraction = kMaxGlareRunFraction;
    final runLimitX = (sample.width * maxRunFraction).round();
    final runLimitY = (sample.height * maxRunFraction).round();
    final longRun = stats.longestRowRun > runLimitX ||
        stats.longestColumnRun > runLimitY;
    final tooMuch = stats.clippedFraction > kMaxGlareClippedFraction;
    final passed = !longRun && !tooMuch;

    return CheckResult(
      id: id,
      label: label,
      passed: passed,
      value: stats.clippedFraction,
      unit: '%',
      message: passed ? 'No glare' : 'Glare ${_where(stats)}: tilt the phone away',
      severity: severity,
      detail: 'clipped ${(stats.clippedFraction * 100).toStringAsFixed(2)}%, '
          'longest run ${stats.longestRowRun}px across / '
          '${stats.longestColumnRun}px down',
    );
  }

  /// Names the side the clipped pixels sit on, so the message is actionable.
  String _where(GlareStats stats) {
    final x = stats.centroidX;
    final y = stats.centroidY;
    if (x == null || y == null) return 'on the subject';
    final horizontal =
        x < 0.38 ? 'on the left' : (x > 0.62 ? 'on the right' : null);
    final vertical = y < 0.38 ? 'at the top' : (y > 0.62 ? 'at the bottom' : null);
    if (horizontal != null) return horizontal;
    return vertical ?? 'in the centre';
  }
}
