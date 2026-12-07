import 'frame_check.dart';
import 'frame_analyzer.dart';

/// What the gate decided for one analysed frame.
class GateDecision {
  const GateDecision({
    required this.isOpen,
    required this.changed,
    required this.failures,
    required this.cleanFrames,
    required this.badFrames,
  });

  final bool isOpen;

  /// True on the frame the gate opened or closed, so the UI can react once.
  final bool changed;

  /// Failing checks, most urgent first.
  final List<CheckResult> failures;

  final int cleanFrames;
  final int badFrames;
}

/// Dwell and hysteresis over the per-frame results.
///
/// Opens when every check has passed for [openAfterCleanFrames] consecutive
/// analysed frames AND the frame has been clean for at least [dwell]. Closes
/// after [closeAfterBadFrames] consecutive failing frames. Asymmetric on
/// purpose: slow to open, so the button does not flicker on a lucky frame,
/// slower to close, so one noisy frame does not kill a good shot.
///
/// Pure state machine over (report, time): no camera, no clock of its own, so
/// it is unit tested with a fake timeline.
class QualityGate {
  QualityGate({
    this.openAfterCleanFrames = kDefaultOpenAfterCleanFrames,
    this.closeAfterBadFrames = kDefaultCloseAfterBadFrames,
    this.dwell = kDefaultDwell,
  });

  final int openAfterCleanFrames;
  final int closeAfterBadFrames;
  final Duration dwell;

  bool _isOpen = false;
  int _cleanFrames = 0;
  int _badFrames = 0;
  DateTime? _cleanSince;

  bool get isOpen => _isOpen;
  int get cleanFrames => _cleanFrames;
  int get badFrames => _badFrames;

  GateDecision update(AnalysisReport report, DateTime at) {
    final wasOpen = _isOpen;
    if (report.allPassed) {
      _badFrames = 0;
      _cleanFrames++;
      _cleanSince ??= at;
      final dwellSatisfied = at.difference(_cleanSince!) >= dwell;
      if (!_isOpen &&
          _cleanFrames >= openAfterCleanFrames &&
          dwellSatisfied) {
        _isOpen = true;
      }
    } else {
      _cleanFrames = 0;
      _cleanSince = null;
      _badFrames++;
      if (_isOpen && _badFrames >= closeAfterBadFrames) {
        _isOpen = false;
      }
    }
    return GateDecision(
      isOpen: _isOpen,
      changed: _isOpen != wasOpen,
      failures: report.failures,
      cleanFrames: _cleanFrames,
      badFrames: _badFrames,
    );
  }

  void reset() {
    _isOpen = false;
    _cleanFrames = 0;
    _badFrames = 0;
    _cleanSince = null;
  }
}

/// Eight consecutive clean analysed frames: about 0.8 s of good frames at
/// 10 analyses per second.
const int kDefaultOpenAfterCleanFrames = 8;

/// Three consecutive failing frames to close: a single noisy frame is ignored.
const int kDefaultCloseAfterBadFrames = 3;

/// Plus half a second of clean frames, whichever is longer.
const Duration kDefaultDwell = Duration(milliseconds: 500);
