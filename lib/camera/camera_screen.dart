import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
// ignore: deprecated_member_use  (3.50 prefers package:material_ui; material.dart keeps this repo buildable on any Flutter 3.x)
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../analysis/check_registry.dart';
import '../analysis/frame_analyzer.dart';
import '../analysis/frame_check.dart';
import '../analysis/quality_gate.dart';
import '../ui/metric_chip.dart';
import 'frame_stream.dart';

/// Preview, live verdicts, and a capture button the quality gate unlocks.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  final QualityGate _gate = QualityGate();

  CameraController? _controller;
  FrameStream? _stream;
  AnalysisReport? _report;
  FrameStreamStats _stats = FrameStreamStats.empty;
  bool _gateOpen = false;
  bool _capturing = false;
  String? _error;
  String? _savedPath;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    final stream = _stream;
    final controller = _controller;
    if (stream != null) unawaited(stream.stop());
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() => _error = 'No camera on this device.');
        return;
      }
      final description = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        description,
        // 1080p stream: the still is a real photo, and the analysis only ever
        // reads a 60% centre crop of it. Drop to medium if the preview stutters.
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      try {
        await controller.setFocusMode(FocusMode.auto);
      } on CameraException {
        // Some devices refuse the focus call; the default mode is fine.
      }
      final stream = FrameStream(controller: controller, onUpdate: _onUpdate);
      await stream.start();
      if (!mounted) {
        await stream.stop();
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _stream = stream;
      });
    } on CameraException catch (error) {
      setState(() {
        _error = 'Camera error: ${error.description ?? error.code}';
      });
    }
  }

  void _onUpdate(FrameStreamUpdate update) {
    final decision = _gate.update(update.report, update.at);
    if (!mounted) return;
    setState(() {
      _report = update.report;
      _stats = update.stats;
      _gateOpen = decision.isOpen;
    });
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || _capturing) return;
    setState(() => _capturing = true);
    final report = _report;
    try {
      final shot = await _takeStill(controller);
      final directory = await getApplicationDocumentsDirectory();
      final name = 'frame_guard_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final saved = await File(shot.path).copy('${directory.path}/$name');
      if (!mounted) return;
      setState(() => _savedPath = saved.path);
      await _showResultDialog(saved.path, report);
    } on CameraException catch (error) {
      if (mounted) {
        _showSnack('Capture failed: ${error.description ?? error.code}');
      }
    } on FileSystemException catch (error) {
      if (mounted) _showSnack('Could not save the still: ${error.message}');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  /// Takes the full-resolution still, not the ROI.
  ///
  /// A few devices refuse a still while the image stream is running; on those
  /// the stream is paused for the shot and restarted after it.
  Future<XFile> _takeStill(CameraController controller) async {
    try {
      return await controller.takePicture();
    } on CameraException {
      await _stream?.pause();
      try {
        return await controller.takePicture();
      } finally {
        await _stream?.resume();
      }
    }
  }

  Future<void> _showResultDialog(String path, AnalysisReport? report) {
    return showDialog<void>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: const Text('Captured'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Full-resolution still saved to:'),
                const SizedBox(height: 4),
                SelectableText(path, style: theme.textTheme.bodySmall),
                const SizedBox(height: 16),
                Text('Metric values at capture', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                if (report != null)
                  ...report.results.map(
                    (result) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text('${result.label}: ${result.valueText}'),
                    ),
                  )
                else
                  const Text('No frame report available.'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final report = _report;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_error != null)
              _errorView(_error!)
            else if (controller == null || !controller.value.isInitialized)
              const Center(child: CircularProgressIndicator())
            else
              Center(child: CameraPreview(controller)),
            if (_error == null) ...[
              Positioned(top: 12, left: 12, right: 12, child: _statusBanner(report)),
              Positioned(left: 0, right: 0, bottom: 0, child: _bottomPanel(report)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _errorView(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography, size: 48, color: Colors.white54),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                setState(() => _error = null);
                unawaited(_start());
              },
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusBanner(AnalysisReport? report) {
    final String text;
    final Color color;
    if (_gateOpen) {
      text = 'Frame is good - hold still and capture';
      color = kPassColor;
    } else if (report == null) {
      text = 'Point the phone at the surface';
      color = Colors.white70;
    } else {
      text = report.headline;
      color = kFailColor;
    }
    final progress = report == null
        ? ''
        : '  (${_gate.cleanFrames}/8 clean frames)';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.8)),
      ),
      child: Row(
        children: [
          Icon(_gateOpen ? Icons.check_circle : Icons.info_outline,
              color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _gateOpen ? text : '$text$progress',
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bottomPanel(AnalysisReport? report) {
    final theme = Theme.of(context);
    final failures = report?.failures ?? const <CheckResult>[];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: 0.75),
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (report == null)
            Text(
              'Waiting for the first analysed frame...',
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final result in report.results) MetricChip(result: result),
              ],
            ),
          if (failures.length > 1) ...[
            const SizedBox(height: 8),
            for (final failure in failures.skip(1))
              Text(
                '- ${failure.message}',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
              ),
          ],
          const SizedBox(height: 8),
          Text(
            _stats.debugLine,
            style: theme.textTheme.labelSmall?.copyWith(color: Colors.white38),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _gateOpen && !_capturing ? _capture : null,
            icon: _capturing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.camera_alt),
            label: Text(
              _gateOpen
                  ? 'Capture'
                  : 'Capture unlocks when all ${kFrameChecks.length} checks pass',
            ),
          ),
          if (_savedPath != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Last saved: $_savedPath',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: Colors.white54),
              ),
            ),
        ],
      ),
    );
  }
}
