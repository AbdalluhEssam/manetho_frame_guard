// Measures the analysis pipeline on this machine.
//
// This is NOT a phone measurement: it runs on a desktop CPU in the Dart VM.
// Its job is to (a) give real numbers for the thresholds and the cost of one
// frame, and (b) show whether the thresholds survive the real downscale path.
//
// Run: dart run tool/benchmark_analysis.dart
//
// ignore_for_file: avoid_print

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:manetho_frame_guard/analysis/frame_analyzer.dart';
import 'package:manetho_frame_guard/analysis/roi.dart';

const int frameWidth = 1440;
const int frameHeight = 1080;
const int rowPadding = 64;

/// A synthetic "engraved lettering" frame at camera resolution: dark stone with
/// bright strokes of varying width, like raised letters lit from the side.
Uint8List _engravedFrame({int strokeWidth = 12, int seed = 7}) {
  final random = math.Random(seed);
  final stride = frameWidth + rowPadding;
  final plane = Uint8List(stride * frameHeight)..fillRange(0, stride * frameHeight, 70);
  // Horizontal bands of "letters": vertical strokes with random gaps.
  for (var band = 0; band < 18; band++) {
    final top = 60 + band * 52;
    var x = 80 + random.nextInt(40);
    while (x < frameWidth - 100) {
      final width = strokeWidth + random.nextInt(strokeWidth);
      for (var y = top; y < top + 34; y++) {
        final row = y * stride;
        for (var dx = 0; dx < width; dx++) {
          plane[row + x + dx] = 200;
        }
      }
      x += width + strokeWidth + random.nextInt(strokeWidth * 2);
    }
  }
  return plane;
}

/// The same frame, out of focus: box blurred with the given radius.
Uint8List _blur(Uint8List plane, int radius) {
  final stride = frameWidth + rowPadding;
  final out = Uint8List(plane.length);
  for (var y = 0; y < frameHeight; y++) {
    for (var x = 0; x < frameWidth; x++) {
      var sum = 0;
      var count = 0;
      for (var dy = -radius; dy <= radius; dy += 2) {
        final sy = y + dy;
        if (sy < 0 || sy >= frameHeight) continue;
        final row = sy * stride;
        for (var dx = -radius; dx <= radius; dx += 2) {
          final sx = x + dx;
          if (sx < 0 || sx >= frameWidth) continue;
          sum += plane[row + sx];
          count++;
        }
      }
      out[y * stride + x] = (sum / count).round();
    }
  }
  return out;
}

/// A dark copy: the frame underexposed by a factor.
Uint8List _scale(Uint8List plane, double factor) {
  final out = Uint8List(plane.length);
  for (var i = 0; i < plane.length; i++) {
    out[i] = (plane[i] * factor).round().clamp(0, 255);
  }
  return out;
}

/// A glare copy: a bright disc burnt into the frame, like a lamp reflection.
Uint8List _addGlare(Uint8List plane, {int radius = 90}) {
  final stride = frameWidth + rowPadding;
  final out = Uint8List.fromList(plane);
  const cx = frameWidth ~/ 2;
  const cy = frameHeight ~/ 2;
  for (var y = cy - radius; y <= cy + radius; y++) {
    for (var x = cx - radius; x <= cx + radius; x++) {
      final dx = x - cx;
      final dy = y - cy;
      if (dx * dx + dy * dy <= radius * radius) {
        out[y * stride + x] = 255;
      }
    }
  }
  return out;
}

AnalysisReport _run(Uint8List plane, {double roll = 0, bool upright = true}) =>
    analyzeYPlaneFrame(
      yPlane: plane,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      rowStride: frameWidth + rowPadding,
      roll: roll,
      pitch: 0,
      isUpright: upright,
    );

void _printReport(String name, AnalysisReport report) {
  final parts = report.results.map((r) {
    final state = r.passed ? 'pass' : 'FAIL';
    return '${r.label} $state (${r.valueText})';
  }).join(', ');
  print('${name.padRight(22)} $parts');
  for (final result in report.results) {
    print('   ${result.id.padRight(11)} ${result.detail}');
  }
  print('   headline: ${report.headline}');
}

Future<void> main() async {
  print('== Analysis pipeline benchmark (desktop Dart VM, NOT a phone) ==');
  print('frame: ${frameWidth}x$frameHeight, stride ${frameWidth + rowPadding}, '
      'ROI: ${kRoiWidth}x$kRoiHeight from a ${(kDefaultCropFraction * 100).round()}% centre crop');
  print('');

  final sharp = _engravedFrame();
  final soft = _blur(sharp, 6);
  final dark = _scale(sharp, 0.25);
  final glare = _addGlare(sharp);

  print('== Metric values on the synthetic fixtures ==');
  _printReport('sharp (in focus)', _run(sharp));
  print('');
  _printReport('soft (out of focus)', _run(soft));
  print('');
  _printReport('dark (25% exposure)', _run(dark));
  print('');
  _printReport('glare (lamp blob)', _run(glare));
  print('');
  _printReport('sharp but tilted 9 deg', _run(sharp, roll: 9));
  print('');

  // Warm up, then time.
  for (var i = 0; i < 20; i++) {
    _run(sharp);
  }
  const runs = 60;
  final samples = <int>[];
  for (var i = 0; i < runs; i++) {
    final report = _run(sharp);
    samples.add(report.elapsedMicros);
  }
  samples.sort();
  final total = samples.reduce((a, b) => a + b);
  print('== Cost of one frame (crop + downscale + 4 checks) ==');
  print('runs: $runs  mean: ${(total / runs / 1000).toStringAsFixed(2)} ms  '
      'median: ${(samples[runs ~/ 2] / 1000).toStringAsFixed(2)} ms  '
      'p95: ${(samples[(runs * 0.95).floor()] / 1000).toStringAsFixed(2)} ms  '
      'max: ${(samples.last / 1000).toStringAsFixed(2)} ms');
  print('headroom at 10 analyses/s: '
      '${(100000 / (total / runs)).toStringAsFixed(1)}x');

  // Isolate round trip: the whole point is that this runs off the UI thread.
  final frame = YPlaneFrame(
    yPlane: sharp,
    width: frameWidth,
    height: frameHeight,
    rowStride: frameWidth + rowPadding,
    roll: 0,
    pitch: 0,
    isUpright: true,
  );
  await analyzeFrameInBackground(frame); // warm up the first spawn
  final roundTrips = <int>[];
  for (var i = 0; i < 15; i++) {
    final watch = Stopwatch()..start();
    await analyzeFrameInBackground(frame);
    watch.stop();
    roundTrips.add(watch.elapsedMicroseconds);
  }
  roundTrips.sort();
  print('');
  print('== Isolate.run round trip (spawn + copy + analyse) ==');
  print('runs: ${roundTrips.length}  median: '
      '${(roundTrips[roundTrips.length ~/ 2] / 1000).toStringAsFixed(2)} ms  '
      'max: ${(roundTrips.last / 1000).toStringAsFixed(2)} ms');
}
