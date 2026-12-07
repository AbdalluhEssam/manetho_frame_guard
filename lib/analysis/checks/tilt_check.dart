import '../frame_check.dart';

// Thresholds are constants at the top of the check so a tune is a one-line
// diff.

/// Fail when the phone is rolled more than this far off level.
const double kMaxRollDegrees = 6.0;

/// Fail when the top of the phone leans toward or away from the subject by
/// more than this. More forgiving than roll: a wall inscription survives a bit
/// of lean, and pitch is only enforced while the phone is upright anyway.
const double kMaxPitchDegrees = 20.0;

/// Roll and pitch from the accelerometer, not from image analysis.
///
/// Image-based tilt (Hough lines or edge orientation on the text baseline) is
/// the better answer for a tilted inscription and the next thing to try; it was
/// cut for time. Cost of this choice: with the phone flat over a coin the pitch
/// angle means nothing, so pitch is skipped there and only roll is enforced.
class TiltCheck extends FrameCheck {
  const TiltCheck();

  @override
  String get id => 'tilt';

  @override
  String get label => 'Level';

  @override
  int get severity => 3;

  @override
  CheckResult evaluate(FrameSample sample) {
    final roll = sample.rollDegrees;
    final pitch = sample.pitchDegrees;
    if (roll == null) {
      // No sensor reading yet. Do not block capture on a missing sensor.
      return CheckResult(
        id: id,
        label: label,
        passed: true,
        value: 0,
        unit: 'deg',
        message: 'Level: waiting for sensor',
        severity: severity,
        detail: 'no accelerometer reading yet',
      );
    }
    final rollOff = roll.abs() > kMaxRollDegrees;
    final pitchOff =
        sample.isUpright && pitch != null && pitch.abs() > kMaxPitchDegrees;
    final passed = !rollOff && !pitchOff;

    final message = !passed
        ? (rollOff
              ? 'Tilted ${roll.abs().toStringAsFixed(1)} deg: level the phone'
              : 'Leaning ${pitch!.abs().toStringAsFixed(1)} deg: hold the phone square')
        : (sample.isUpright ? 'Level' : 'Level (pitch not checked)');

    return CheckResult(
      id: id,
      label: label,
      passed: passed,
      value: roll.abs(),
      unit: 'deg',
      message: message,
      severity: severity,
      detail:
          'roll ${roll.toStringAsFixed(1)} deg, '
          'pitch ${pitch?.toStringAsFixed(1) ?? '-'} deg, '
          'upright: ${sample.isUpright}',
    );
  }
}
