import 'dart:math' as math;
import 'dart:typed_data';

/// Builders for the synthetic frames the metric tests run on.
///
/// Everything is deterministic: same call, same bytes, so a failing test means
/// a real change in the maths, not noise.

/// Uniform grey frame.
Uint8List solid(int width, int height, int level) =>
    Uint8List(width * height)..fillRange(0, width * height, level);

/// A frame that is [leftLevel] on the left half and [rightLevel] on the right.
/// Used for the "mean hides a clipped half" case.
Uint8List splitHalf(int width, int height, int leftLevel, int rightLevel) {
  final out = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      out[y * width + x] = x < width ~/ 2 ? leftLevel : rightLevel;
    }
  }
  return out;
}

/// Hard-edged checkerboard: lots of sharp transitions, like engraved lettering
/// at 320x240. This is the "in focus" fixture.
Uint8List sharpCheckerboard(
  int width,
  int height, {
  int cell = 4,
  int low = 40,
  int high = 210,
}) {
  final out = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final dark = ((x ~/ cell) + (y ~/ cell)) % 2 == 0;
      out[y * width + x] = dark ? low : high;
    }
  }
  return out;
}

/// A soft gradient: no edges at all, which is what an out-of-focus frame looks
/// like to a Laplacian. This is the "blurred" fixture.
Uint8List smoothRamp(int width, int height, {int from = 60, int to = 190}) {
  final out = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final t = (x + y) / (width + height);
      out[y * width + x] = (from + (to - from) * t).round();
    }
  }
  return out;
}

/// Blurred edges: a checkerboard low-pass filtered with a box of [radius],
/// i.e. the same subject, out of focus.
Uint8List blurredCheckerboard(
  int width,
  int height, {
  int cell = 4,
  int low = 40,
  int high = 210,
  int radius = 6,
}) {
  final sharp =
      sharpCheckerboard(width, height, cell: cell, low: low, high: high);
  final out = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var sum = 0;
      var count = 0;
      for (var dy = -radius; dy <= radius; dy++) {
        final sy = y + dy;
        if (sy < 0 || sy >= height) continue;
        for (var dx = -radius; dx <= radius; dx++) {
          final sx = x + dx;
          if (sx < 0 || sx >= width) continue;
          sum += sharp[sy * width + sx];
          count++;
        }
      }
      out[y * width + x] = (sum / count).round();
    }
  }
  return out;
}

/// A mid-grey frame with a bright disc in it: a lamp reflection or a specular
/// highlight on metal.
Uint8List glareBlob(
  int width,
  int height, {
  required int radius,
  required int centerX,
  required int centerY,
  int background = 120,
  int blobLevel = 255,
}) {
  final out = solid(width, height, background);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final dx = x - centerX;
      final dy = y - centerY;
      if (dx * dx + dy * dy <= radius * radius) {
        out[y * width + x] = blobLevel;
      }
    }
  }
  return out;
}

/// A one-pixel-wide bright line: a thin specular streak (a scratch, a lamp
/// edge, a gap in a frame). Tiny area, long run.
Uint8List glareStreak(
  int width,
  int height, {
  required int column,
  required int startRow,
  required int endRow,
  int background = 120,
}) {
  final out = solid(width, height, background);
  for (var y = math.max(0, startRow); y < math.min(height, endRow); y++) {
    out[y * width + column] = 255;
  }
  return out;
}

/// A camera-sized Y plane with a padded row stride, as Android delivers it.
Uint8List paddedYPlane({
  required int frameWidth,
  required int frameHeight,
  required int rowPadding,
  int background = 0,
}) {
  final stride = frameWidth + rowPadding;
  final out = Uint8List(stride * frameHeight);
  out.fillRange(0, out.length, background);
  return out;
}

/// Paints [level] into the centre crop of a padded plane.
void paintCentreCrop(
  Uint8List plane, {
  required int frameWidth,
  required int frameHeight,
  required int rowPadding,
  required int level,
  double cropFraction = 0.6,
}) {
  final stride = frameWidth + rowPadding;
  final cropWidth = math.max(1, (frameWidth * cropFraction).round());
  final cropHeight = math.max(1, (frameHeight * cropFraction).round());
  final left = (frameWidth - cropWidth) ~/ 2;
  final top = (frameHeight - cropHeight) ~/ 2;
  for (var y = top; y < top + cropHeight; y++) {
    for (var x = left; x < left + cropWidth; x++) {
      plane[y * stride + x] = level;
    }
  }
}
