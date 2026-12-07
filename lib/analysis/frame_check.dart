import 'dart:typed_data';

/// One analysed frame: the downscaled grayscale ROI plus the phone's
/// orientation at the moment the frame was taken.
///
/// Only the ROI is ever passed around: the full camera frame never leaves the
/// camera callback except as the crop that goes into the isolate.
class FrameSample {
  FrameSample({
    required this.gray,
    required this.width,
    required this.height,
    this.rollDegrees,
    this.pitchDegrees,
    this.isUpright = false,
  }) {
    if (gray.length < width * height) {
      throw ArgumentError(
        'ROI buffer holds ${gray.length} bytes, expected ${width * height}',
      );
    }
  }

  /// Tightly packed 8-bit luma, row major.
  final Uint8List gray;
  final int width;
  final int height;

  /// From the accelerometer, low-pass filtered. Null when no reading arrived.
  final double? rollDegrees;
  final double? pitchDegrees;

  /// Whether the phone was roughly upright when the frame was taken. Pitch is
  /// only enforced when it was; see docs/LOG.md.
  final bool isUpright;
}

/// The outcome of one check on one frame: the boolean the gate uses, the
/// number behind it, and the line the UI shows.
class CheckResult {
  const CheckResult({
    required this.id,
    required this.label,
    required this.passed,
    required this.value,
    required this.unit,
    required this.message,
    required this.severity,
    this.detail,
  });

  final String id;
  final String label;
  final bool passed;

  /// The headline number: mean luma, Laplacian variance, clipped percent, roll.
  final double value;

  /// '', '%' or 'deg'. Kept as a plain string so it survives the isolate hop.
  final String unit;

  /// What the user reads, e.g. 'Too dark', 'Glare on the left'.
  final String message;

  /// Lower is shown first. Order: brightness, blur, glare, tilt.
  final int severity;

  /// Extra numbers for the capture dialog and the log line.
  final String? detail;

  String get valueText {
    switch (unit) {
      case '%':
        return '${(value * 100).toStringAsFixed(1)}%';
      case 'deg':
        return '${value.toStringAsFixed(1)} deg';
      default:
        return value.toStringAsFixed(0);
    }
  }

  @override
  String toString() =>
      '$id: ${passed ? 'pass' : 'FAIL'} ($valueText)${detail == null ? '' : ' [$detail]'}';
}

/// A single frame check.
///
/// Adding a fifth check is: one file in `lib/analysis/checks/`, one import and
/// one list entry in `check_registry.dart`. The analyzer, the gate and the UI
/// all work from the registry, so none of them change.
abstract class FrameCheck {
  const FrameCheck();

  /// Stable machine id, used in the log line and to look a metric up by name.
  String get id;

  /// Human label shown on the chip.
  String get label;

  /// Display and reason ordering; lower is more urgent.
  int get severity;

  /// Runs the check. Must be pure: same sample in, same result out, no IO.
  CheckResult evaluate(FrameSample sample);
}
