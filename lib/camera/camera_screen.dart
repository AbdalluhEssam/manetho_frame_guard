import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
// ignore: deprecated_member_use  (3.50 prefers package:material_ui; material.dart keeps this repo buildable on any Flutter 3.x)
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../analysis/check_registry.dart';
import '../analysis/frame_analyzer.dart';
import '../analysis/quality_gate.dart';
import '../analysis/roi.dart';
import '../ui/camera_palette.dart';
import '../ui/metric_chip.dart';
import 'frame_stream.dart';
import 'lifecycle_policy.dart';
import 'photo_library.dart';

/// Preview, live verdicts, and a capture button the quality gate unlocks.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  final QualityGate _gate = QualityGate();

  CameraController? _controller;
  FrameStream? _stream;
  AnalysisReport? _report;
  FrameStreamStats _stats = FrameStreamStats.empty;
  bool _gateOpen = false;
  bool _capturing = false;

  /// True while the app is not in front, so the stream is stopped on purpose
  /// rather than by a failure.
  bool _suspended = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_shutdown());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (cameraLifecycleAction(state)) {
      case CameraLifecycleAction.resume:
        unawaited(_resumeStream());
      case CameraLifecycleAction.suspend:
        unawaited(_suspendStream());
      case CameraLifecycleAction.ignore:
        break;
    }
  }

  /// Stops the camera stream while the app is not in front.
  ///
  /// The gate is reset on the way down, not on the way up: a verdict from
  /// before the app was backgrounded must not leave the capture button
  /// unlocked when it comes back, because nothing was analysed in between.
  Future<void> _suspendStream() async {
    if (_suspended) return;
    _suspended = true;
    _resetGate();
    try {
      await _stream?.stop();
    } on CameraException {
      // The platform may already have released the camera for us.
    }
  }

  /// Starts the stream again when the app comes back.
  ///
  /// Uses [FrameStream.start] rather than `resume`: `stop()` cancels the
  /// accelerometer subscription, and only `start()` subscribes again.
  Future<void> _resumeStream() async {
    if (!_suspended) return;
    _suspended = false;
    final stream = _stream;
    if (stream == null) {
      // The app came back before the camera finished opening. `_start` checks
      // `_suspended` when it completes and leaves the stream stopped, so the
      // next resume handles it.
      return;
    }
    try {
      await stream.start();
    } on CameraException catch (error) {
      if (!mounted) return;
      setState(() => _error = _cameraErrorMessage(error));
    }
  }

  /// Tears the stream down before the controller, in that order.
  ///
  /// stopImageStream() on an already disposed controller throws, so the two
  /// cannot be fired in parallel.
  Future<void> _shutdown() async {
    final stream = _stream;
    final controller = _controller;
    controller?.removeListener(_onCameraStateChanged);
    _stream = null;
    _controller = null;
    try {
      await stream?.stop();
    } on CameraException {
      // The platform side is already gone; nothing left to stop.
    }
    try {
      await controller?.dispose();
    } on CameraException {
      // Same.
    }
  }

  Future<void> _start() async {
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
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
      try {
        await stream.start();
      } on Object {
        // Without this the camera stays open and a retry fails with "in use".
        await controller.dispose();
        rethrow;
      }
      if (!mounted) {
        await stream.stop();
        await controller.dispose();
        return;
      }
      if (_suspended) {
        // Backgrounded while the camera was opening: do not leave the stream
        // running behind a paused UI.
        await stream.stop();
      }
      setState(() {
        _controller = controller;
        _stream = stream;
      });
      controller.addListener(_onCameraStateChanged);
    } on CameraException catch (error) {
      if (!mounted) return;
      setState(() => _error = _cameraErrorMessage(error));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = 'Camera failed to start: $error');
    }
  }

  /// Turns the plugin's error codes into something a person can act on.
  String _cameraErrorMessage(CameraException error) {
    switch (error.code) {
      case 'CameraAccessDenied':
      case 'CameraAccessDeniedWithoutPrompt':
      case 'CameraAccessRestricted':
        return 'Camera permission is off. Turn it on for Frame Guard in Settings, '
            'then tap Try again.';
      default:
        return 'Camera error: ${error.description ?? error.code}';
    }
  }

  void _onCameraStateChanged() {
    if (_controller?.value.isStreamingImages == false && _report != null) {
      _resetGate();
    }
  }

  void _resetGate() {
    _gate.reset();
    if (!mounted) return;
    setState(() {
      _gateOpen = false;
      _report = null;
    });
  }

  void _onUpdate(FrameStreamUpdate update) {
    if (!mounted ||
        _suspended ||
        _controller?.value.isStreamingImages != true) {
      return;
    }
    final decision = _gate.update(update.report, update.at);
    setState(() {
      _report = update.report;
      _stats = update.stats;
      _gateOpen = decision.isOpen;
    });
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isStreamingImages ||
        !_gateOpen ||
        _capturing ||
        _suspended) {
      return;
    }
    setState(() => _capturing = true);
    final report = _report;
    try {
      final shot = await _takeStill(controller);
      final directory = await getApplicationDocumentsDirectory();
      final name = 'frame_guard_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final saved = await File(shot.path).copy('${directory.path}/$name');
      if (!mounted) return;
      final libraryResult = await savePhotoToLibrary(saved.path);
      if (!mounted) return;
      await _showResultDialog(saved.path, report, libraryResult);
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
        try {
          await _stream?.resume();
        } on CameraException catch (error) {
          // The stream did not come back, so nothing is being analysed any
          // more. Close the gate: leaving it open would keep the button
          // enabled on a frame that is no longer being checked.
          _resetGate();
          if (mounted) {
            _showSnack(
              'Preview stream did not restart: ${error.description ?? error.code}',
            );
          }
        }
      }
    }
  }

  Future<void> _showResultDialog(
    String path,
    AnalysisReport? report,
    PhotoLibraryResult libraryResult,
  ) {
    final destination = Platform.isIOS ? 'Photos' : 'Gallery';
    var saving = false;
    return showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final savedToLibrary = libraryResult == PhotoLibraryResult.saved;
          final location = switch (libraryResult) {
            PhotoLibraryResult.saved when Platform.isIOS =>
              'Find it in your Photos library.',
            PhotoLibraryResult.saved =>
              'Find it in the Frame Guard album in Gallery.',
            PhotoLibraryResult.permissionDenied =>
              'Your photo is saved in Frame Guard. Allow '
                  '${Platform.isIOS ? 'Photos' : 'storage'} access in Settings '
                  'to add it to $destination.',
            PhotoLibraryResult.failed =>
              'Your photo is saved in Frame Guard. You can try adding it to $destination again.',
          };
          return AlertDialog(
            title: Text(
              savedToLibrary ? 'Saved to $destination' : 'Photo saved',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(location),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(path),
                      cacheWidth: 720,
                      height: 180,
                      width: double.infinity,
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('Frame at capture', style: theme.textTheme.titleSmall),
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
              if (!savedToLibrary)
                TextButton(
                  onPressed: saving
                      ? null
                      : () async {
                          setDialogState(() => saving = true);
                          final result = await savePhotoToLibrary(path);
                          if (!context.mounted) return;
                          setDialogState(() {
                            libraryResult = result;
                            saving = false;
                          });
                        },
                  child: Text(saving ? 'Saving…' : 'Save to $destination'),
                ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final error = _error;
    return Scaffold(
      body: SafeArea(
        child: error != null
            ? _errorView(error)
            : controller == null || !controller.value.isInitialized
            ? const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Opening camera',
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final scrollable =
                      constraints.maxHeight < 500 ||
                      MediaQuery.textScalerOf(context).scale(14) > 21;
                  final viewfinder = _viewfinder(controller);
                  final body = Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Frame Guard',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        _statusBanner(),
                        const SizedBox(height: 10),
                        if (scrollable)
                          SizedBox(height: 260, child: viewfinder)
                        else
                          Expanded(child: viewfinder),
                        const SizedBox(height: 10),
                        _bottomPanel(),
                      ],
                    ),
                  );
                  return scrollable ? SingleChildScrollView(child: body) : body;
                },
              ),
      ),
    );
  }

  Widget _viewfinder(CameraController controller) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Center(
        child: Transform.scale(
          // Enlarge the preview while keeping the entire 60% analysis region
          // visible within the original bounds.
          scale: 1.35,
          child: CameraPreview(
            controller,
            child: IgnorePointer(
              child: FractionallySizedBox(
                widthFactor: kDefaultCropFraction,
                heightFactor: kDefaultCropFraction,
                child: CustomPaint(
                  painter: _FramingGuide(
                    _gateOpen && !_capturing
                        ? CameraPalette.ready
                        : CameraPalette.text,
                  ),
                ),
              ),
            ),
          ),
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
            const Icon(
              Icons.no_photography_outlined,
              size: 40,
              color: CameraPalette.muted,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                _gate.reset();
                final shutdown = _shutdown();
                setState(() {
                  _error = null;
                  _report = null;
                  _gateOpen = false;
                  _stats = FrameStreamStats.empty;
                });
                await shutdown;
                if (mounted) await _start();
              },
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusBanner() {
    final failures = _report?.failures;
    final failure = failures != null && failures.isNotEmpty
        ? failures.first
        : null;
    final (title, hint, icon, color) = switch ((
      _capturing,
      failure,
      _gateOpen,
    )) {
      (true, _, _) => (
        'Saving photo',
        'Keep the app open.',
        Icons.camera_alt_outlined,
        CameraPalette.muted,
      ),
      (_, _, true) => (
        'Ready to capture',
        failure?.message ?? 'Keep the phone steady and tap Capture.',
        Icons.check_circle_outline,
        CameraPalette.ready,
      ),
      (_, final failure?, _) => (
        'Adjust the frame',
        failure.message,
        Icons.error_outline,
        CameraPalette.warning,
      ),
      _ when _report != null => (
        'Hold steady',
        'Checking that the frame stays clear.',
        Icons.hourglass_empty,
        CameraPalette.muted,
      ),
      _ => (
        'Frame the inscription',
        'Center the lettering inside the guide.',
        Icons.center_focus_weak,
        CameraPalette.muted,
      ),
    };
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 20, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  title,
                  style: textTheme.titleSmall?.copyWith(color: color),
                ),
              ),
              Text(hint, style: textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bottomPanel() {
    final shortMotion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final target = _gate.openAfterCleanFrames;
    final cleanFrames = _gate.cleanFrames.clamp(0, target);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 6.0;
            final twoColumns =
                constraints.maxWidth >= 260 &&
                MediaQuery.textScalerOf(context).scale(14) <= 21;
            final tileWidth = twoColumns
                ? (constraints.maxWidth - gap) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final check in kFrameChecks)
                  SizedBox(
                    width: tileWidth,
                    child: MetricChip(
                      label: check.label,
                      result: _report?.resultFor(check.id),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        if (_report != null) ...[
          Text(
            _stats.debugLine,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: CameraPalette.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          onPressed: _gateOpen && !_capturing ? _capture : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            disabledBackgroundColor: CameraPalette.panel,
            disabledForegroundColor: CameraPalette.muted,
            animationDuration: shortMotion,
          ),
          icon: AnimatedSwitcher(
            duration: shortMotion,
            child: Icon(
              _gateOpen || _capturing
                  ? Icons.camera_alt_outlined
                  : Icons.lock_outline,
              key: ValueKey(_gateOpen || _capturing),
              size: 20,
            ),
          ),
          label: Text(
            _capturing
                ? 'Saving…'
                : _gateOpen
                ? 'Capture'
                : 'Capture unlocks when all ${kFrameChecks.length} checks pass',
            textAlign: TextAlign.center,
          ),
        ),
        Visibility(
          visible: !_gateOpen && !_capturing,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '($cleanFrames/$target clean frames)',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: CameraPalette.muted),
            ),
          ),
        ),
      ],
    );
  }
}

/// Brackets mark the centred region used by the frame checks.
class _FramingGuide extends CustomPainter {
  const _FramingGuide(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 2.0;
    const arm = 16.0;
    final left = inset;
    final top = inset;
    final right = size.width - inset;
    final bottom = size.height - inset;
    final corners = Path()
      ..moveTo(left, top + arm)
      ..lineTo(left, top)
      ..lineTo(left + arm, top)
      ..moveTo(right - arm, top)
      ..lineTo(right, top)
      ..lineTo(right, top + arm)
      ..moveTo(right, bottom - arm)
      ..lineTo(right, bottom)
      ..lineTo(right - arm, bottom)
      ..moveTo(left + arm, bottom)
      ..lineTo(left, bottom)
      ..lineTo(left, bottom - arm);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 4
      ..color = CameraPalette.background;
    canvas.drawPath(corners, stroke);
    stroke
      ..strokeWidth = 2
      ..color = color;
    canvas.drawPath(corners, stroke);
  }

  @override
  bool shouldRepaint(covariant _FramingGuide oldDelegate) =>
      color != oldDelegate.color;
}
