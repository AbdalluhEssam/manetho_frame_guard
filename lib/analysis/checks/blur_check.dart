import '../frame_check.dart';
import '../frame_metrics.dart';

// Thresholds are constants at the top of the check so a tune is a one-line
// diff. Scale dependent: only valid for the 320x240 ROI.

/// Fail below this Laplacian variance. Sharp engraved edges at 320x240 land
/// well above 150 on the synthetic fixtures; soft or out-of-focus frames sit
/// near zero.
const double kMinLaplacianVariance = 90;

/// Secondary signal, not used for the decision: below this mean |Laplacian|
/// the frame has almost no edge energy at all, which is worth seeing in the
/// log next to a variance that looks acceptable.
const double kLowEdgeEnergyMeanAbsLaplacian = 2.0;

/// Blurred or out of focus, from the variance of the 4-neighbour Laplacian.
class BlurCheck extends FrameCheck {
  const BlurCheck();

  @override
  String get id => 'blur';

  @override
  String get label => 'Sharpness';

  @override
  int get severity => 1;

  @override
  CheckResult evaluate(FrameSample sample) {
    final stats = measureBlur(sample.gray, sample.width, sample.height);
    final detail = 'variance ${stats.laplacianVariance.toStringAsFixed(1)}, '
        'mean |L| ${stats.meanAbsLaplacian.toStringAsFixed(2)}';
    final passed = stats.laplacianVariance >= kMinLaplacianVariance;
    return CheckResult(
      id: id,
      label: label,
      passed: passed,
      value: stats.laplacianVariance,
      unit: '',
      message: passed ? 'Sharp enough' : 'Hold steady: frame is soft',
      severity: severity,
      detail: detail,
    );
  }
}
