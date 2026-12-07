// Sweeps the blur threshold against a range of synthetic subjects, so the
// constant in blur_check.dart is chosen from numbers rather than a guess.
//
// Run: dart run tool/threshold_sweep.dart
//
// ignore_for_file: avoid_print

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:manetho_frame_guard/analysis/frame_metrics.dart';
import 'package:manetho_frame_guard/analysis/roi.dart';

const int frameWidth = 1440;
const int frameHeight = 1080;
const int rowPadding = 64;

Uint8List _subject({required int stroke, required int background, required int ink, int seed = 7}) {
  final random = math.Random(seed);
  final stride = frameWidth + rowPadding;
  final plane = Uint8List(stride * frameHeight)
    ..fillRange(0, stride * frameHeight, background);
  for (var band = 0; band < 18; band++) {
    final top = 60 + band * 52;
    var x = 80 + random.nextInt(40);
    while (x < frameWidth - 100) {
      final width = stroke + random.nextInt(stroke);
      for (var y = top; y < top + 34; y++) {
        final row = y * stride;
        for (var dx = 0; dx < width; dx++) {
          plane[row + x + dx] = ink;
        }
      }
      x += width + stroke + random.nextInt(stroke * 2);
    }
  }
  return plane;
}

Uint8List _blur(Uint8List plane, int radius) {
  if (radius == 0) return plane;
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

Uint8List _noise(Uint8List plane, int amplitude, {int seed = 3}) {
  final random = math.Random(seed);
  final out = Uint8List.fromList(plane);
  for (var i = 0; i < out.length; i++) {
    out[i] = (out[i] + random.nextInt(amplitude * 2 + 1) - amplitude).clamp(0, 255);
  }
  return out;
}

void main() {
  final cases = <String, Uint8List>{
    'high contrast, sharp': _subject(stroke: 12, background: 70, ink: 200),
    'high contrast, blur r=4': _blur(_subject(stroke: 12, background: 70, ink: 200), 4),
    'high contrast, blur r=8': _blur(_subject(stroke: 12, background: 70, ink: 200), 8),
    'high contrast, blur r=14': _blur(_subject(stroke: 12, background: 70, ink: 200), 14),
    'low contrast, sharp': _subject(stroke: 12, background: 100, ink: 140),
    'low contrast, blur r=8': _blur(_subject(stroke: 12, background: 100, ink: 140), 8),
    'fine strokes, sharp': _subject(stroke: 4, background: 70, ink: 200),
    'fine strokes, blur r=8': _blur(_subject(stroke: 4, background: 70, ink: 200), 8),
    'high contrast, sharp + noise 12': _noise(_subject(stroke: 12, background: 70, ink: 200), 12),
    'blank wall (no edges)': Uint8List((frameWidth + rowPadding) * frameHeight)..fillRange(0, (frameWidth + rowPadding) * frameHeight, 110),
  };

  print('variant                        | variance | mean|L| | verdict at 90');
  print('-------------------------------+----------+---------+---------------');
  for (final entry in cases.entries) {
    final roi = extractRoiFromYPlane(
      yPlane: entry.value,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      rowStride: frameWidth + rowPadding,
    );
    final stats = measureBlur(roi.gray, roi.width, roi.height);
    print('${entry.key.padRight(30)} | '
        '${stats.laplacianVariance.toStringAsFixed(0).padLeft(8)} | '
        '${stats.meanAbsLaplacian.toStringAsFixed(1).padLeft(7)} | '
        '${stats.laplacianVariance >= 90 ? 'pass' : 'FAIL'}');
  }
}
