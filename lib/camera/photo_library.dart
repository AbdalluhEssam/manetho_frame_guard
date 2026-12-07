import 'package:flutter/services.dart';

enum PhotoLibraryResult { saved, permissionDenied, failed }

const _photoLibrary = MethodChannel(
  'com.manetho.manetho_frame_guard/photo_library',
);

/// Publishes the original file to the system photo library.
Future<PhotoLibraryResult> savePhotoToLibrary(String path) async {
  try {
    await _photoLibrary.invokeMethod<void>('savePhoto', path);
    return PhotoLibraryResult.saved;
  } on PlatformException catch (error) {
    return error.code == 'permission_denied'
        ? PhotoLibraryResult.permissionDenied
        : PhotoLibraryResult.failed;
  } on MissingPluginException {
    return PhotoLibraryResult.failed;
  }
}
