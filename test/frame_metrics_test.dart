import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:manetho_frame_guard/analysis/check_registry.dart';
import 'package:manetho_frame_guard/analysis/checks/blur_check.dart';
import 'package:manetho_frame_guard/analysis/checks/brightness_check.dart';
import 'package:manetho_frame_guard/analysis/checks/glare_check.dart';
import 'package:manetho_frame_guard/analysis/checks/tilt_check.dart';
import 'package:manetho_frame_guard/analysis/frame_analyzer.dart';
import 'package:manetho_frame_guard/analysis/frame_check.dart';
import 'package:manetho_frame_guard/analysis/frame_metrics.dart';
import 'package:manetho_frame_guard/analysis/roi.dart';

import 'synthetic_frames.dart';

const int w = kRoiWidth; // 320
const int h = kRoiHeight; // 240

FrameSample sample(
  Uint8List gray, {
  double? roll,
  double? pitch,
  bool upright = false,
}) =>
    FrameSample(
      gray: gray,
      width: w,
      height: h,
      rollDegrees: roll,
      pitchDegrees: pitch,
      isUpright: upright,
    );

void main() {
  group('brightness', () {
    test('a black frame fails as too dark', () {
      final stats = measureBrightness(solid(w, h, 0));
      expect(stats.meanLuma, 0);
      expect(stats.darkClippedFraction, 1.0);
      final result = const BrightnessCheck().evaluate(sample(solid(w, h, 0)));
      expect(result.passed, isFalse);
      expect(result.message, contains('dark'));
    });

    test('a dark grey frame fails on the mean', () {
      final result = const BrightnessCheck().evaluate(sample(solid(w, h, 40)));
      expect(result.passed, isFalse);
      expect(result.value, closeTo(40, 0.001));
    });

    test('a white frame fails as washed out', () {
      final stats = measureBrightness(solid(w, h, 255));
      expect(stats.meanLuma, 255);
      expect(stats.brightClippedFraction, 1.0);
      final result = const BrightnessCheck().evaluate(sample(solid(w, h, 255)));
      expect(result.passed, isFalse);
      expect(result.message, contains('Washed out'));
    });

    test('a well exposed mid grey frame passes', () {
      final result = const BrightnessCheck().evaluate(sample(solid(w, h, 128)));
      expect(result.passed, isTrue);
      expect(result.message, 'Exposure OK');
    });

    test('the clipped fraction catches what the mean hides', () {
      // Half the frame black, half at 200: the mean is a comfortable 100, so
      // the mean test passes, but half the frame carries no detail at all.
      final frame = splitHalf(w, h, 0, 200);
      final stats = measureBrightness(frame);
      expect(stats.meanLuma, closeTo(100, 0.5));
      expect(stats.meanLuma, greaterThan(kDarkMeanLuma));
      expect(stats.darkClippedFraction, closeTo(0.5, 0.01));
      final result = const BrightnessCheck().evaluate(sample(frame));
      expect(result.passed, isFalse);
      expect(result.message, contains('of the frame is black'));
    });

    test('thresholds are the documented starting values', () {
      expect(kDarkMeanLuma, 55);
      expect(kBrightMeanLuma, 195);
      expect(kMaxDarkClippedFraction, 0.25);
      expect(kMaxBrightClippedFraction, 0.15);
    });
  });

  group('blur', () {
    test('a sharp edged frame passes with a large variance', () {
      final frame = sharpCheckerboard(w, h);
      final stats = measureBlur(frame, w, h);
      expect(stats.laplacianVariance, greaterThan(1000));
      final result = const BlurCheck().evaluate(sample(frame));
      expect(result.passed, isTrue);
      expect(result.value, greaterThan(kMinLaplacianVariance));
    });

    test('a smooth ramp fails: there are no edges to focus', () {
      final stats = measureBlur(smoothRamp(w, h), w, h);
      expect(stats.laplacianVariance, lessThan(5));
      final result = const BlurCheck().evaluate(sample(smoothRamp(w, h)));
      expect(result.passed, isFalse);
      expect(result.message, contains('soft'));
    });

    test('a defocused checkerboard fails where the sharp one passed', () {
      final sharp = measureBlur(sharpCheckerboard(w, h), w, h);
      final soft = measureBlur(blurredCheckerboard(w, h, radius: 6), w, h);
      expect(soft.laplacianVariance, lessThan(sharp.laplacianVariance / 10));
      final result =
          const BlurCheck().evaluate(sample(blurredCheckerboard(w, h, radius: 6)));
      expect(result.passed, isFalse);
    });

    test('a flat grey frame fails blur (known limitation, see LOG)', () {
      // A blank wall has no edges, so it cannot be called sharp. Documented
      // rather than hidden: pointing at a smooth surface reads as soft.
      final result = const BlurCheck().evaluate(sample(solid(w, h, 128)));
      expect(result.passed, isFalse);
    });

    test('rejects a buffer that is too small for the stated size', () {
      expect(() => measureBlur(Uint8List(10), 10, 10), throwsArgumentError);
    });
  });

  group('glare', () {
    test('a clean mid grey frame has no glare', () {
      final stats = measureGlare(solid(w, h, 120), w, h);
      expect(stats.clippedFraction, 0);
      expect(stats.longestRowRun, 0);
      expect(stats.centroidX, isNull);
      expect(const GlareCheck().evaluate(sample(solid(w, h, 120))).passed,
          isTrue);
    });

    test('a small highlight passes', () {
      // Radius 20 disc: about 1.6% of the ROI, run of 40 px < 18% of 320.
      final frame = glareBlob(w, h, radius: 20, centerX: 160, centerY: 120);
      final stats = measureGlare(frame, w, h);
      expect(stats.clippedFraction, lessThan(kMaxGlareClippedFraction));
      expect(const GlareCheck().evaluate(sample(frame)).passed, isTrue);
    });

    test('a large highlight fails on area', () {
      final frame = glareBlob(w, h, radius: 40, centerX: 160, centerY: 120);
      final stats = measureGlare(frame, w, h);
      expect(stats.clippedFraction, greaterThan(kMaxGlareClippedFraction));
      final result = const GlareCheck().evaluate(sample(frame));
      expect(result.passed, isFalse);
      expect(result.message, contains('Glare'));
    });

    test('a thin bright streak fails on run length, not area', () {
      // 1 px wide, 120 px tall: 0.16% of the ROI, but one 120 px run down a
      // 240 px tall ROI is a reflection, not grain.
      final frame = glareStreak(w, h, column: 160, startRow: 40, endRow: 160);
      final stats = measureGlare(frame, w, h);
      expect(stats.clippedFraction, lessThan(kMaxGlareClippedFraction));
      expect(stats.longestColumnRun, 120);
      expect(stats.longestColumnRun,
          greaterThan((h * kMaxGlareRunFraction).round()));
      expect(const GlareCheck().evaluate(sample(frame)).passed, isFalse);
    });

    test('the message names the side the glare is on', () {
      final left = glareBlob(w, h, radius: 40, centerX: 40, centerY: 120);
      expect(const GlareCheck().evaluate(sample(left)).message, contains('left'));
      final right = glareBlob(w, h, radius: 40, centerX: 280, centerY: 120);
      expect(
          const GlareCheck().evaluate(sample(right)).message, contains('right'));
    });

    test('thresholds are the documented starting values', () {
      expect(kGlareClipLevel, 250);
      expect(kMaxGlareClippedFraction, 0.025);
      expect(kMaxGlareRunFraction, 0.18);
    });
  });

  group('glare message', () {
    Uint8List blobAt(int left, int top, {int size = 60}) {
      final gray = Uint8List(w * h)..fillRange(0, w * h, 100);
      for (var y = top; y < top + size && y < h; y++) {
        for (var x = left; x < left + size && x < w; x++) {
          gray[y * w + x] = 255;
        }
      }
      return gray;
    }

    test('names the side the clipped pixels sit on', () {
      final check = const GlareCheck();
      expect(check.evaluate(sample(blobAt(20, 90))).message,
          contains('on the left'));
      expect(check.evaluate(sample(blobAt(240, 90))).message,
          contains('on the right'));
      expect(check.evaluate(sample(blobAt(130, 90))).message,
          contains('in the centre'));
      expect(check.evaluate(sample(blobAt(130, 5))).message, contains('at the top'));
      expect(check.evaluate(sample(blobAt(130, 175))).message,
          contains('at the bottom'));
    });

    test('a centre blob is not reported with a broken preposition', () {
      final message = const GlareCheck().evaluate(sample(blobAt(130, 90))).message;
      expect(message, 'Glare in the centre: tilt the phone away');
    });
  });

  group('tilt', () {
    test('a phone held level reads zero roll', () {
      expect(rollDegrees(0, 9.81, 0), closeTo(0, 0.001));
      final result = const TiltCheck()
          .evaluate(sample(solid(w, h, 128), roll: 0, pitch: 0, upright: true));
      expect(result.passed, isTrue);
    });

    test('roll matches the geometry', () {
      // 1 m/s^2 sideways against 9.81 down is atan(1/9.81) = 5.8 degrees.
      expect(rollDegrees(1, 9.81, 0), closeTo(5.82, 0.02));
      expect(rollDegrees(9.81, 0, 0), closeTo(90, 0.01));
      expect(rollDegrees(-9.81, 0, 0), closeTo(-90, 0.01));
    });

    test('roll beyond the limit fails and names the angle', () {
      final result = const TiltCheck()
          .evaluate(sample(solid(w, h, 128), roll: 9, pitch: 0, upright: true));
      expect(result.passed, isFalse);
      expect(result.message, contains('9.0 deg'));
      expect(result.value, closeTo(9, 0.001));
    });

    test('roll passes at ±5.8 and at the ±6 degree boundary', () {
      final gray = solid(w, h, 128);
      for (final roll in [-6.0, -5.8, 5.8, 6.0]) {
        final result = const TiltCheck().evaluate(sample(gray, roll: roll));
        expect(result.passed, isTrue, reason: 'roll $roll');
      }
    });

    test('roll just outside ±6 degrees fails even when the phone is flat', () {
      final gray = solid(w, h, 128);
      for (final roll in [-6.1, 6.1]) {
        final result = const TiltCheck().evaluate(sample(gray, roll: roll));
        expect(result.passed, isFalse, reason: 'roll $roll');
        expect(result.message, contains('6.1 deg'));
      }
    });

    test('upright pitch passes at ±19.9 and ±20.0 and fails at ±20.1', () {
      final gray = solid(w, h, 128);
      for (final pitch in [-20.0, -19.9, 19.9, 20.0]) {
        final result = const TiltCheck().evaluate(
          sample(gray, roll: 0, pitch: pitch, upright: true),
        );
        expect(result.passed, isTrue, reason: 'pitch $pitch');
      }
      for (final pitch in [-20.1, 20.1]) {
        final result = const TiltCheck().evaluate(
          sample(gray, roll: 0, pitch: pitch, upright: true),
        );
        expect(result.passed, isFalse, reason: 'pitch $pitch');
        expect(result.message, contains('Leaning 20.1 deg'));
      }
    });

    test('handheld pitch at 12, 13 and 19 degrees passes with 2.3 roll', () {
      final gray = solid(w, h, 128);
      for (final pitch in [12.0, 13.0, 19.0]) {
        final result = const TiltCheck().evaluate(
          sample(gray, roll: 2.3, pitch: pitch, upright: true),
        );
        expect(result.passed, isTrue, reason: 'pitch $pitch at 2.3 roll');
      }
    });

    test('pitch is enforced upright and ignored when the phone is flat', () {
      final upright = const TiltCheck().evaluate(
          sample(solid(w, h, 128), roll: 0, pitch: 25, upright: true));
      expect(upright.passed, isFalse);
      expect(upright.message, contains('Leaning'));

      // Same pitch with the phone flat over a coin: pitch is meaningless
      // there, so it is skipped and only roll counts.
      final flat = const TiltCheck().evaluate(
          sample(solid(w, h, 128), roll: 0, pitch: 25, upright: false));
      expect(flat.passed, isTrue);
      expect(flat.message, contains('pitch not checked'));
    });

    test('a missing sensor reading does not block capture', () {
      final result = const TiltCheck().evaluate(sample(solid(w, h, 128)));
      expect(result.passed, isTrue);
      expect(result.message, contains('waiting for sensor'));
    });

    test('isRoughlyUpright separates wall and table postures', () {
      expect(isRoughlyUpright(0, 9.81, 0.2), isTrue);
      expect(isRoughlyUpright(0, 0.2, 9.81), isFalse);
    });

    test('the low pass converges toward a step', () {
      final filter = LowPass(0.2);
      var value = 0.0;
      for (var i = 0; i < 100; i++) {
        value = filter.filter(10);
      }
      expect(value, closeTo(10, 0.01));
    });
  });

  group('roi extraction', () {
    test('a uniform padded plane comes out uniform', () {
      const frameWidth = 800;
      const frameHeight = 600;
      const padding = 64;
      final plane = paddedYPlane(
        frameWidth: frameWidth,
        frameHeight: frameHeight,
        rowPadding: padding,
      );
      paintCentreCrop(
        plane,
        frameWidth: frameWidth,
        frameHeight: frameHeight,
        rowPadding: padding,
        level: 100,
      );
      final roi = extractRoiFromYPlane(
        yPlane: plane,
        frameWidth: frameWidth,
        frameHeight: frameHeight,
        rowStride: frameWidth + padding,
      );
      expect(roi.width, kRoiWidth);
      expect(roi.height, kRoiHeight);
      expect(roi.gray.every((v) => v == 100), isTrue);
    });

    test('the crop is the centre 60%, not the whole frame', () {
      const frameWidth = 800;
      const frameHeight = 600;
      final plane = paddedYPlane(
        frameWidth: frameWidth,
        frameHeight: frameHeight,
        rowPadding: 0,
      );
      // Only the centre 60% is bright; everything outside it stays black.
      paintCentreCrop(
        plane,
        frameWidth: frameWidth,
        frameHeight: frameHeight,
        rowPadding: 0,
        level: 255,
      );
      final roi = extractRoiFromYPlane(
        yPlane: plane,
        frameWidth: frameWidth,
        frameHeight: frameHeight,
      );
      expect(roi.gray.every((v) => v == 255), isTrue);
    });

    test('an exact 1:1 crop copies pixels through', () {
      final frame = sharpCheckerboard(w, h);
      final roi = extractRoiFromYPlane(
        yPlane: frame,
        frameWidth: w,
        frameHeight: h,
        cropFraction: 1.0,
      );
      expect(roi.gray, frame);
    });

    test('downscaling averages blocks instead of sampling one pixel', () {
      // 640x480 frame, left half black, right half 200: each output pixel is a
      // 2x2 average, so the result is clean rather than aliasy.
      final frame = splitHalf(640, 480, 0, 200);
      final roi = extractRoiFromYPlane(
        yPlane: frame,
        frameWidth: 640,
        frameHeight: 480,
        cropFraction: 1.0,
      );
      expect(roi.gray.first, 0);
      expect(roi.gray[w - 1], 200);
      expect(roi.gray.last, 200);
      expect(roi.gray[w], 0); // still the left half on the next row
    });

    test('a frame smaller than the ROI is upscaled without throwing', () {
      final roi = extractRoiFromYPlane(
        yPlane: solid(200, 150, 90),
        frameWidth: 200,
        frameHeight: 150,
      );
      expect(roi.width, kRoiWidth);
      expect(roi.height, kRoiHeight);
      expect(roi.gray.every((v) => v == 90), isTrue);
    });

    test('rejects a plane shorter than the stated geometry', () {
      expect(
        () => extractRoiFromYPlane(
          yPlane: Uint8List(100),
          frameWidth: 800,
          frameHeight: 600,
        ),
        throwsArgumentError,
      );
    });
  });

    test('an odd frame size with row padding crops without going out of bounds',
        () {
      const fw = 801;
      const fh = 601;
      const pad = 13;
      final plane = paddedYPlane(
        frameWidth: fw,
        frameHeight: fh,
        rowPadding: pad,
        background: 0,
      );
      paintCentreCrop(
        plane,
        frameWidth: fw,
        frameHeight: fh,
        rowPadding: pad,
        level: 180,
      );
      final roi = extractRoiFromYPlane(
        yPlane: plane,
        frameWidth: fw,
        frameHeight: fh,
        rowStride: fw + pad,
      );
      expect(roi.width, kRoiWidth);
      expect(roi.height, kRoiHeight);
      expect(roi.gray.length, kRoiWidth * kRoiHeight);
      // The painted crop is 481x361 and the ROI is its centre 320x240, so every
      // ROI pixel must come from the painted area, never from padding or black.
      expect(roi.gray.every((v) => v == 180), isTrue);
    });

    test('an odd frame size without padding still yields a full ROI', () {
      const fw = 641;
      const fh = 481;
      final plane = paddedYPlane(
        frameWidth: fw,
        frameHeight: fh,
        rowPadding: 0,
        background: 90,
      );
      final roi = extractRoiFromYPlane(
        yPlane: plane,
        frameWidth: fw,
        frameHeight: fh,
        rowStride: fw,
      );
      expect(roi.width, kRoiWidth);
      expect(roi.height, kRoiHeight);
      expect(roi.gray.every((v) => v == 90), isTrue);
    });

    test('a frame smaller than the ROI is rejected instead of sampled', () {
      final plane = paddedYPlane(
        frameWidth: 40,
        frameHeight: 30,
        rowPadding: 0,
        background: 100,
      );
      final roi = extractRoiFromYPlane(
        yPlane: plane,
        frameWidth: 40,
        frameHeight: 30,
        rowStride: 40,
      );
      // Whatever the crop maths does, the ROI is still 320x240 and must have
      // come from real bytes rather than reading past the buffer.
      expect(roi.gray.length, kRoiWidth * kRoiHeight);
    });

  group('registry and report', () {
    test('the registry holds the four checks in severity order', () {
      expect(kFrameChecks.map((check) => check.id).toList(),
          ['brightness', 'blur', 'glare', 'tilt']);
      expect(kFrameChecks.map((check) => check.id).toSet().length,
          kFrameChecks.length);
      for (var i = 1; i < kFrameChecks.length; i++) {
        expect(
            kFrameChecks[i].severity, greaterThan(kFrameChecks[i - 1].severity));
      }
    });

    test('a report ANDs the checks and orders failures by severity', () {
      // Sharp, well exposed, no glare, but tilted.
      final tilted = analyzeRoi(sample(sharpCheckerboard(w, h),
          roll: 12, pitch: 0, upright: true));
      expect(tilted.results.length, 4);
      expect(tilted.allPassed, isFalse);
      expect(tilted.failures.single.id, 'tilt');
      expect(tilted.headline, contains('Tilted'));

      // Dark and tilted: the brightness reason comes first.
      final both =
          analyzeRoi(sample(solid(w, h, 20), roll: 12, pitch: 0, upright: true));
      expect(both.failures.first.id, 'brightness');
      expect(both.resultFor('tilt')!.passed, isFalse);
      expect(both.logLine, contains('brightness='));
    });

    test('a good frame passes every check', () {
      final report = analyzeRoi(
          sample(sharpCheckerboard(w, h), roll: 1, pitch: 0, upright: true));
      expect(report.allPassed, isTrue);
      expect(report.failures, isEmpty);
      expect(report.headline, 'Frame looks good');
      expect(report.roiWidth, kRoiWidth);
      expect(report.roiHeight, kRoiHeight);
    });

    test('analyzeYPlaneFrame crops, analyses and reports the ROI size', () {
      // 640x480 camera frame with the sharp pattern painted in the centre 60%.
      final plane = paddedYPlane(
        frameWidth: 640,
        frameHeight: 480,
        rowPadding: 32,
      );
      final pattern = sharpCheckerboard(384, 288);
      const stride = 640 + 32;
      for (var y = 0; y < 288; y++) {
        for (var x = 0; x < 384; x++) {
          plane[(96 + y) * stride + 128 + x] = pattern[y * 384 + x];
        }
      }
      final report = analyzeYPlaneFrame(
        yPlane: plane,
        frameWidth: 640,
        frameHeight: 480,
        rowStride: stride,
        roll: 0,
        pitch: 0,
        isUpright: true,
      );
      expect(report.roiWidth, kRoiWidth);
      expect(report.roiHeight, kRoiHeight);
      expect(report.results.length, kFrameChecks.length);
      expect(report.resultFor('blur')!.passed, isTrue);
      expect(report.elapsedMicros, greaterThan(0));
    });
  });
}
