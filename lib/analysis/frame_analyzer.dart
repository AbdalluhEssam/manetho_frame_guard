import 'dart:isolate';
import 'dart:typed_data';

import 'check_registry.dart';
import 'frame_check.dart';
import 'roi.dart';

/// Everything one analysed frame produces.
class AnalysisReport {
  const AnalysisReport({
    required this.results,
    required this.roiWidth,
    required this.roiHeight,
    required this.elapsedMicros,
  });

  final List<CheckResult> results;
  final int roiWidth;
  final int roiHeight;

  /// Crop + downscale + all four checks, measured on the analysing isolate.
  final int elapsedMicros;

  bool get allPassed => results.every((result) => result.passed);

  /// Failing results, most urgent first.
  List<CheckResult> get failures {
    final failing = results.where((result) => !result.passed).toList()
      ..sort((a, b) => a.severity.compareTo(b.severity));
    return failing;
  }

  /// One line for the banner.
  String get headline => allPassed ? 'Frame looks good' : failures.first.message;

  /// The value of a metric by id, for the capture summary.
  CheckResult? resultFor(String id) {
    for (final result in results) {
      if (result.id == id) return result;
    }
    return null;
  }

  /// 'brightness=61 blur=214 glare=0.4% tilt=2.1 deg' - one line for the log.
  String get logLine => results
      .map((result) => '${result.id}=${result.valueText}')
      .join(' ');
}

/// Runs every registered check over an already-extracted ROI.
///
/// Pure CPU, no IO, no plugin: this is the function the unit tests drive and
/// the one that runs inside the isolate.
AnalysisReport analyzeRoi(FrameSample sample) {
  final stopwatch = Stopwatch()..start();
  final results = <CheckResult>[
    for (final check in kFrameChecks) check.evaluate(sample),
  ];
  stopwatch.stop();
  return AnalysisReport(
    results: results,
    roiWidth: sample.width,
    roiHeight: sample.height,
    elapsedMicros: stopwatch.elapsedMicroseconds,
  );
}

/// Crop, downscale, then analyse. This is the isolate entry point, so it takes
/// plain sendable values instead of a FrameSample.
AnalysisReport analyzeYPlaneFrame({
  required Uint8List yPlane,
  required int frameWidth,
  required int frameHeight,
  required int rowStride,
  double? roll,
  double? pitch,
  bool isUpright = false,
  double cropFraction = kDefaultCropFraction,
  int roiWidth = kRoiWidth,
  int roiHeight = kRoiHeight,
}) {
  final stopwatch = Stopwatch()..start();
  final roi = extractRoiFromYPlane(
    yPlane: yPlane,
    frameWidth: frameWidth,
    frameHeight: frameHeight,
    rowStride: rowStride,
    cropFraction: cropFraction,
    outWidth: roiWidth,
    outHeight: roiHeight,
  );
  final report = analyzeRoi(
    FrameSample(
      gray: roi.gray,
      width: roi.width,
      height: roi.height,
      rollDegrees: roll,
      pitchDegrees: pitch,
      isUpright: isUpright,
    ),
  );
  stopwatch.stop();
  return AnalysisReport(
    results: report.results,
    roiWidth: report.roiWidth,
    roiHeight: report.roiHeight,
    elapsedMicros: stopwatch.elapsedMicroseconds,
  );
}

/// One frame of work, packaged so it can be handed to a background isolate.
class YPlaneFrame {
  const YPlaneFrame({
    required this.yPlane,
    required this.width,
    required this.height,
    required this.rowStride,
    this.roll,
    this.pitch,
    this.isUpright = false,
  });

  final Uint8List yPlane;
  final int width;
  final int height;
  final int rowStride;
  final double? roll;
  final double? pitch;
  final bool isUpright;
}

/// Runs [analyzeYPlaneFrame] on a background isolate so the preview thread
/// never does pixel maths.
Future<AnalysisReport> analyzeFrameInBackground(YPlaneFrame frame) {
  return Isolate.run(
    () => analyzeYPlaneFrame(
      yPlane: frame.yPlane,
      frameWidth: frame.width,
      frameHeight: frame.height,
      rowStride: frame.rowStride,
      roll: frame.roll,
      pitch: frame.pitch,
      isUpright: frame.isUpright,
    ),
  );
}
