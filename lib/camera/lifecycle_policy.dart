import 'package:flutter/widgets.dart';

/// What the camera screen should do when the app lifecycle changes.
enum CameraLifecycleAction {
  /// Nothing to do for this state.
  ignore,

  /// Stop the frame stream and close the gate.
  suspend,

  /// Start the frame stream again.
  resume,
}

/// Maps an [AppLifecycleState] to the action the camera screen takes.
///
/// Pulled out of the widget so the mapping itself is unit testable: the widget
/// around it needs a camera, this function does not.
///
/// `inactive` counts as a suspend because it is what iOS and Android report
/// when the app is partly obscured (control centre, a system dialog, the app
/// switcher). The camera plugin's own example stops the stream there, and a
/// preview that keeps streaming behind a system dialog is both wasteful and a
/// privacy surprise.
CameraLifecycleAction cameraLifecycleAction(AppLifecycleState state) {
  switch (state) {
    case AppLifecycleState.resumed:
      return CameraLifecycleAction.resume;
    case AppLifecycleState.inactive:
    case AppLifecycleState.hidden:
    case AppLifecycleState.paused:
    case AppLifecycleState.detached:
      return CameraLifecycleAction.suspend;
  }
}
