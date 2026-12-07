import 'package:flutter_test/flutter_test.dart';
import 'package:manetho_frame_guard/analysis/frame_analyzer.dart';
import 'package:manetho_frame_guard/analysis/frame_check.dart';
import 'package:manetho_frame_guard/analysis/quality_gate.dart';

CheckResult _result(String id, int severity, bool passed) => CheckResult(
      id: id,
      label: id,
      passed: passed,
      value: 0,
      unit: '',
      message: passed ? '$id ok' : '$id bad',
      severity: severity,
    );

AnalysisReport _report({bool brightness = true, bool tilt = true}) =>
    AnalysisReport(
      results: [
        _result('brightness', 0, brightness),
        _result('blur', 1, true),
        _result('glare', 2, true),
        _result('tilt', 3, tilt),
      ],
      roiWidth: 320,
      roiHeight: 240,
      elapsedMicros: 1000,
    );

void main() {
  final start = DateTime(2026, 12, 7, 12);

  test('starts closed', () {
    final gate = QualityGate();
    expect(gate.isOpen, isFalse);
  });

  test('needs both 8 clean frames and 500 ms of dwell', () {
    final gate = QualityGate();
    var open = false;
    // 8 clean frames 50 ms apart: 350 ms of dwell, so still closed.
    for (var i = 0; i < 8; i++) {
      open = gate
          .update(_report(), start.add(Duration(milliseconds: 50 * i)))
          .isOpen;
    }
    expect(open, isFalse, reason: '8 frames but only 350 ms of dwell');

    // The 10th frame is at 450 ms, still short of 500 ms.
    open = gate
        .update(_report(), start.add(const Duration(milliseconds: 450)))
        .isOpen;
    expect(open, isFalse);

    // The 11th frame is at 500 ms: both conditions hold.
    final decision =
        gate.update(_report(), start.add(const Duration(milliseconds: 500)));
    expect(decision.isOpen, isTrue);
    expect(decision.changed, isTrue);
  });

  test('one failing frame does not close an open gate', () {
    final gate = QualityGate();
    var at = start;
    for (var i = 0; i < 20; i++) {
      gate.update(_report(), at);
      at = at.add(const Duration(milliseconds: 100));
    }
    expect(gate.isOpen, isTrue);

    expect(gate.update(_report(brightness: false), at).isOpen, isTrue);
    expect(gate.update(_report(), at).isOpen, isTrue);
    expect(gate.update(_report(brightness: false), at).isOpen, isTrue);
    expect(gate.update(_report(brightness: false), at).isOpen, isTrue);
    final closed = gate.update(_report(brightness: false), at);
    expect(closed.isOpen, isFalse,
        reason: 'third consecutive bad frame closes it');
    expect(closed.changed, isTrue);
  });

  test('one bad frame resets the clean streak', () {
    final gate = QualityGate();
    var at = start;
    for (var i = 0; i < 7; i++) {
      gate.update(_report(), at);
      at = at.add(const Duration(milliseconds: 100));
    }
    gate.update(_report(tilt: false), at);
    at = at.add(const Duration(milliseconds: 100));
    final decision = gate.update(_report(), at);
    expect(decision.isOpen, isFalse);
    expect(decision.cleanFrames, 1);
  });

  test('a failing report carries the reasons in severity order', () {
    final gate = QualityGate();
    final decision = gate.update(_report(brightness: false, tilt: false), start);
    expect(decision.failures.map((f) => f.id).toList(), ['brightness', 'tilt']);
  });

  test('reset closes the gate and clears the streaks', () {
    final gate = QualityGate();
    var at = start;
    for (var i = 0; i < 20; i++) {
      gate.update(_report(), at);
      at = at.add(const Duration(milliseconds: 100));
    }
    expect(gate.isOpen, isTrue);
    gate.reset();
    expect(gate.isOpen, isFalse);
    expect(gate.cleanFrames, 0);
  });

  test('the default gate constants are the documented ones', () {
    final gate = QualityGate();
    expect(gate.openAfterCleanFrames, 8);
    expect(gate.closeAfterBadFrames, 3);
    expect(gate.dwell, const Duration(milliseconds: 500));
  });
}
