import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manetho_frame_guard/camera/photo_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'com.manetho.manetho_frame_guard/photo_library',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const path = '/photos/frame_guard.jpg';

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('publishes the original file and reports a successful save', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'savePhoto');
      expect(call.arguments, path);
      return null;
    });

    expect(await savePhotoToLibrary(path), PhotoLibraryResult.saved);
  });

  test('keeps a denied permission distinct from a failed write', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'permission_denied');
    });
    expect(await savePhotoToLibrary(path), PhotoLibraryResult.permissionDenied);

    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'save_failed');
    });
    expect(await savePhotoToLibrary(path), PhotoLibraryResult.failed);
  });
}
