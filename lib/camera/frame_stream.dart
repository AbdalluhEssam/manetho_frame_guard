import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../analysis/frame_analyzer.dart';
import '../analysis/frame_metrics.dart';
import '../analysis/roi.dart';

/// Analyse every Nth preview frame. The gate needs 8 clean analysed frames,
/// not 30, and the analysis is the expensive part.
const int kDefaultAnalyseEveryNthFrame = 3;

/// A frame that takes longer than this is abandoned so the stream cannot wedge.
///
/// Isolate.run cannot be cancelled, so the work still finishes and its result is
/// dropped; what matters is that the busy flag is released and the next frame
/// gets analysed instead of the preview freezing on a stale verdict.
const Duration kAnalysisTimeout = Duration(seconds: 2);

/// One-pole coefficient for the accelerometer. At the 20 ms game interval this
/// settles in about 100 ms: faster than a hand moves, slow enough to stop the
/// tilt chip flickering.
const double kOrientationLowPassAlpha = 0.2;

/// Live counters, shown on the debug line and copied into the log.
class FrameStreamStats {
  const FrameStreamStats({
    required this.previewFrames,
    required this.analysedFrames,
    required this.droppedFrames,
    required this.previewFps,
    required this.analysisFps,
    required this.lastAnalysisMicros,
  });

  final int previewFrames;
  final int analysedFrames;

  /// Frames skipped because the previous analysis had not finished yet.
  final int droppedFrames;

  final double previewFps;
  final double analysisFps;
  final int lastAnalysisMicros;

  static const FrameStreamStats empty = FrameStreamStats(
    previewFrames: 0,
    analysedFrames: 0,
    droppedFrames: 0,
    previewFps: 0,
    analysisFps: 0,
    lastAnalysisMicros: 0,
  );

  String get debugLine =>
      'Preview ${previewFps.toStringAsFixed(0)} fps | '
      'Analysis ${analysisFps.toStringAsFixed(1)} fps\n'
      '${(lastAnalysisMicros / 1000).toStringAsFixed(1)} ms/frame | '
      'Dropped $droppedFrames';
}

/// One analysed frame plus the counters at that moment.
class FrameStreamUpdate {
  const FrameStreamUpdate({
    required this.report,
    required this.stats,
    required this.at,
  });

  final AnalysisReport report;
  final FrameStreamStats stats;
  final DateTime at;
}

/// The camera image stream, throttled and fed to a background isolate.
///
/// Owns three things the UI should not: the image stream subscription, the
/// accelerometer subscription, and the back-pressure that stops the analysis
/// queue growing when the phone is slower than the camera.
class FrameStream {
  FrameStream({
    required this.controller,
    required this.onUpdate,
    this.analyseEveryNthFrame = kDefaultAnalyseEveryNthFrame,
    this.cropFraction = kDefaultCropFraction,
  });

  final CameraController controller;
  final ValueChanged<FrameStreamUpdate> onUpdate;
  final int analyseEveryNthFrame;
  final double cropFraction;

  // The controller owns the image-stream subscription; stopImageStream()
  // cancels it, so there is nothing to cancel here.
  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;

  final LowPass _lowPassX = LowPass(kOrientationLowPassAlpha);
  final LowPass _lowPassY = LowPass(kOrientationLowPassAlpha);
  final LowPass _lowPassZ = LowPass(kOrientationLowPassAlpha);

  double? _roll;
  double? _pitch;
  bool _isUpright = false;

  bool _busy = false;
  bool _running = false;
  int _streamGeneration = 0;
  int _previewFrames = 0;
  int _analysedFrames = 0;
  int _droppedFrames = 0;
  int _windowPreviewFrames = 0;
  int _windowAnalysedFrames = 0;
  DateTime? _windowStart;
  double _previewFps = 0;
  double _analysisFps = 0;
  int _lastAnalysisMicros = 0;

  bool get isRunning => _running;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _windowStart = DateTime.now();
    _accelerometerSubscription = accelerometerEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen(_onAccelerometer, onError: (Object _) {
      // A device without an accelerometer still gets the other three checks.
      _roll = null;
      _pitch = null;
    });
    try {
      await controller.startImageStream(_onImage);
    } on Object {
      // A failed start must not leave the sensor subscription behind, or a
      // retry would stack a second one.
      _running = false;
      await _accelerometerSubscription?.cancel();
      _accelerometerSubscription = null;
      rethrow;
    }
  }

  /// Stops analysing without tearing down the controller. Used around a still
  /// capture on devices that refuse one while streaming.
  Future<void> pause() async {
    if (!_running) return;
    _running = false;
    _streamGeneration++;
    if (controller.value.isStreamingImages) {
      await controller.stopImageStream();
    }
  }

  Future<void> resume() async {
    if (_running) return;
    _running = true;
    try {
      await controller.startImageStream(_onImage);
    } on Object {
      _running = false;
      rethrow;
    }
  }

  Future<void> stop() async {
    _running = false;
    _streamGeneration++;
    await _accelerometerSubscription?.cancel();
    _accelerometerSubscription = null;
    if (controller.value.isStreamingImages) {
      await controller.stopImageStream();
    }
  }

  void _onAccelerometer(AccelerometerEvent event) {
    final x = _lowPassX.filter(event.x);
    final y = _lowPassY.filter(event.y);
    final z = _lowPassZ.filter(event.z);
    _roll = rollDegrees(x, y, z);
    _pitch = pitchDegrees(x, y, z);
    _isUpright = isRoughlyUpright(x, y, z);
  }

  void _onImage(CameraImage image) {
    if (!_running) return;
    _previewFrames++;
    _windowPreviewFrames++;
    _rollWindow(DateTime.now());

    if (_busy) {
      _droppedFrames++;
      return;
    }
    if (_previewFrames % analyseEveryNthFrame != 0) return;

    final plane = _grayPlaneOf(image);
    if (plane == null) return;

    _busy = true;
    final at = DateTime.now();
    final generation = _streamGeneration;
    analyzeFrameInBackground(
      YPlaneFrame(
        yPlane: plane.bytes,
        width: plane.width,
        height: plane.height,
        rowStride: plane.rowStride,
        roll: _roll,
        pitch: _pitch,
        isUpright: _isUpright,
      ),
    ).timeout(kAnalysisTimeout).then((report) {
      // A pause or stop invalidates work started by the previous stream.
      if (!_running || generation != _streamGeneration) return;
      _analysedFrames++;
      _windowAnalysedFrames++;
      _lastAnalysisMicros = report.elapsedMicros;
      onUpdate(
        FrameStreamUpdate(report: report, stats: _stats(), at: at),
      );
    }).catchError((Object error) {
      // One bad frame (or one timed out frame) must not kill the stream; the
      // next one is 100 ms away.
      _droppedFrames++;
    }).whenComplete(() {
      _busy = false;
    });
  }

  FrameStreamStats _stats() => FrameStreamStats(
        previewFrames: _previewFrames,
        analysedFrames: _analysedFrames,
        droppedFrames: _droppedFrames,
        previewFps: _previewFps,
        analysisFps: _analysisFps,
        lastAnalysisMicros: _lastAnalysisMicros,
      );

  void _rollWindow(DateTime now) {
    final start = _windowStart;
    if (start == null) {
      _windowStart = now;
      return;
    }
    final elapsed = now.difference(start);
    if (elapsed.inMilliseconds < 1000) return;
    final seconds = elapsed.inMicroseconds / 1e6;
    _previewFps = _windowPreviewFrames / seconds;
    _analysisFps = _windowAnalysedFrames / seconds;
    _windowPreviewFrames = 0;
    _windowAnalysedFrames = 0;
    _windowStart = now;
  }

  /// Pulls a grayscale buffer out of the camera frame.
  ///
  /// YUV420 and NV21 give the luma plane for free, which is why the controller
  /// asks for yuv420 on both platforms. A single-plane BGRA frame (the iOS
  /// default) has to be converted, which costs a full-frame pass: the note in
  /// docs/LOG.md says what that would cost and why it is only a fallback.
  _GrayPlane? _grayPlaneOf(CameraImage image) {
    if (image.planes.isEmpty) return null;
    final group = image.format.group;
    final first = image.planes.first;
    if (image.planes.length >= 3 ||
        group == ImageFormatGroup.yuv420 ||
        group == ImageFormatGroup.nv21) {
      return _GrayPlane(
        bytes: first.bytes,
        width: image.width,
        height: image.height,
        rowStride: first.bytesPerRow,
      );
    }
    if (group == ImageFormatGroup.jpeg) {
      // A JPEG frame cannot be read as luma without decoding it. Skip the frame
      // rather than analyse compressed bytes as if they were pixels.
      return null;
    }
    if (group == ImageFormatGroup.bgra8888 || first.bytesPerPixel == 4) {
      if (first.bytes.length < first.bytesPerRow * image.height) return null;
      return _bgraToLuma(
        first.bytes,
        image.width,
        image.height,
        first.bytesPerRow,
      );
    }
    // Unknown layout: only trust it as a tight 8-bit plane when it is large
    // enough to be one. Guessing would produce confident nonsense.
    if (first.bytes.length < first.bytesPerRow * image.height) return null;
    return _GrayPlane(
      bytes: first.bytes,
      width: image.width,
      height: image.height,
      rowStride: first.bytesPerRow,
    );
  }

  _GrayPlane _bgraToLuma(Uint8List bgra, int width, int height, int rowStride) {
    final out = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      final rowStart = y * rowStride;
      final outStart = y * width;
      for (var x = 0; x < width; x++) {
        final i = rowStart + x * 4;
        if (i + 2 >= bgra.length) break;
        // Integer luma, BT.601 weights: 0.114 B + 0.587 G + 0.299 R.
        out[outStart + x] =
            (bgra[i] * 29 + bgra[i + 1] * 150 + bgra[i + 2] * 77) >> 8;
      }
    }
    return _GrayPlane(
      bytes: out,
      width: width,
      height: height,
      rowStride: width,
    );
  }
}

class _GrayPlane {
  const _GrayPlane({
    required this.bytes,
    required this.width,
    required this.height,
    required this.rowStride,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int rowStride;
}
