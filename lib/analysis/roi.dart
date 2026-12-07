import 'dart:math' as math;
import 'dart:typed_data';

/// Analysis resolution. Every threshold in `lib/analysis/checks/` is tied to
/// this size: change it and the numbers mean nothing.
const int kRoiWidth = 320;
const int kRoiHeight = 240;

/// Centre crop, as a fraction of the frame. A fixed 320x240 crop is a tiny
/// window on a 1440x1080 stream (about 2% of the frame), which misses a coin
/// filling the preview; cropping 60% of the frame first and then downscaling
/// to 320x240 keeps the same analysis cost and tracks the subject.
const double kDefaultCropFraction = 0.6;

/// A downscaled grayscale region of one frame.
class RoiImage {
  const RoiImage({
    required this.gray,
    required this.width,
    required this.height,
  });

  final Uint8List gray;
  final int width;
  final int height;

  int get pixelCount => width * height;
}

/// Cuts the centre crop out of a camera Y plane and box-averages it down to
/// [outWidth] x [outHeight].
///
/// [rowStride] is the camera plane's `bytesPerRow`, which on Android is usually
/// larger than the frame width because rows are padded.
///
/// Box averaging (not nearest neighbour) is used on purpose: it is stable when
/// the downscale factor is not an integer, at the cost of some low-pass that
/// the blur threshold has to account for. That trade-off is in docs/LOG.md.
RoiImage extractRoiFromYPlane({
  required Uint8List yPlane,
  required int frameWidth,
  required int frameHeight,
  int? rowStride,
  double cropFraction = kDefaultCropFraction,
  int outWidth = kRoiWidth,
  int outHeight = kRoiHeight,
}) {
  final stride = rowStride ?? frameWidth;
  if (frameWidth <= 0 || frameHeight <= 0) {
    throw ArgumentError('Frame size must be positive, got ${frameWidth}x$frameHeight');
  }
  if (cropFraction <= 0 || cropFraction > 1) {
    throw ArgumentError.value(cropFraction, 'cropFraction', 'Must be in (0, 1]');
  }
  if (yPlane.length < stride * frameHeight) {
    throw ArgumentError(
      'Y plane holds ${yPlane.length} bytes, need ${stride * frameHeight} '
      'for ${frameWidth}x$frameHeight at stride $stride',
    );
  }

  final cropWidth = math.max(1, (frameWidth * cropFraction).round());
  final cropHeight = math.max(1, (frameHeight * cropFraction).round());
  final cropLeft = (frameWidth - cropWidth) ~/ 2;
  final cropTop = (frameHeight - cropHeight) ~/ 2;

  // Source column/row boundaries for each output pixel. Repeated values mean
  // the crop is smaller than the output, in which case the max() below turns
  // the sample into nearest neighbour.
  final xs = Int32List(outWidth + 1);
  for (var ox = 0; ox <= outWidth; ox++) {
    xs[ox] = cropLeft + (ox * cropWidth) ~/ outWidth;
  }
  final ys = Int32List(outHeight + 1);
  for (var oy = 0; oy <= outHeight; oy++) {
    ys[oy] = cropTop + (oy * cropHeight) ~/ outHeight;
  }

  final out = Uint8List(outWidth * outHeight);
  for (var oy = 0; oy < outHeight; oy++) {
    final y0 = ys[oy];
    final y1 = math.max(ys[oy] + 1, ys[oy + 1]);
    final outRow = oy * outWidth;
    for (var ox = 0; ox < outWidth; ox++) {
      final x0 = xs[ox];
      final x1 = math.max(xs[ox] + 1, xs[ox + 1]);
      var sum = 0;
      var count = 0;
      for (var y = y0; y < y1; y++) {
        final rowStart = y * stride;
        for (var x = x0; x < x1; x++) {
          sum += yPlane[rowStart + x];
          count++;
        }
      }
      out[outRow + ox] = (sum / count).round().clamp(0, 255);
    }
  }
  return RoiImage(gray: out, width: outWidth, height: outHeight);
}
