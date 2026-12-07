import Flutter
import Photos
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "com.manetho.manetho_frame_guard/photo_library",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "savePhoto" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let path = call.arguments as? String, FileManager.default.isReadableFile(atPath: path)
      else {
        result(FlutterError(code: "save_failed", message: "A photo file is required.", details: nil))
        return
      }

      let photo = URL(fileURLWithPath: path)
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
        guard status == .authorized || status == .limited else {
          DispatchQueue.main.async {
            result(FlutterError(code: "permission_denied", message: "Photos access was denied.", details: nil))
          }
          return
        }
        PHPhotoLibrary.shared().performChanges {
          PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: photo, options: nil)
        } completionHandler: { success, error in
          DispatchQueue.main.async {
            if success {
              result(nil)
            } else {
              result(FlutterError(code: "save_failed", message: error?.localizedDescription, details: nil))
            }
          }
        }
      }
    }
  }
}
