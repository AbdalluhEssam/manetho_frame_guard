import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manetho_frame_guard/camera/lifecycle_policy.dart';

void main() {
  test('resumed starts the stream again', () {
    expect(cameraLifecycleAction(AppLifecycleState.resumed),
        CameraLifecycleAction.resume);
  });

  test('every state where the app is not in front stops the stream', () {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      expect(cameraLifecycleAction(state), CameraLifecycleAction.suspend,
          reason: '$state must stop the stream');
    }
  });

  test('no state is left unmapped', () {
    for (final state in AppLifecycleState.values) {
      expect(cameraLifecycleAction(state), isNot(CameraLifecycleAction.ignore));
    }
  });
}
