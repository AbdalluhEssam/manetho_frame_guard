import 'checks/blur_check.dart';
import 'checks/brightness_check.dart';
import 'checks/glare_check.dart';
import 'checks/tilt_check.dart';
import 'frame_check.dart';

/// The ordered list of checks.
///
/// This list is the single place a check is registered. The analyzer loops it,
/// the overlay renders one chip per result, the gate ANDs the booleans and the
/// capture dialog reads the values by id. Order is severity order: the first
/// failing check is the reason the user sees.
const List<FrameCheck> kFrameChecks = <FrameCheck>[
  BrightnessCheck(),
  BlurCheck(),
  GlareCheck(),
  TiltCheck(),
];
