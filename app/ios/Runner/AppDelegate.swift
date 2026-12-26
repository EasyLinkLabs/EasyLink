import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var discovery: AppleDiscovery?
  private var motionPhotos: MotionPhotoChannel?
  private var shares: ShareBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    discovery = AppleDiscovery(messenger: engineBridge.applicationRegistrar.messenger())
    motionPhotos = MotionPhotoChannel(messenger: engineBridge.applicationRegistrar.messenger())
    ThumbnailChannel.register(engineBridge.applicationRegistrar.messenger())
    shares = ShareBridge(engineBridge.applicationRegistrar.messenger())
    let settings = FlutterMethodChannel(name: "io.easylinklabs.easylink/settings",
        binaryMessenger: engineBridge.applicationRegistrar.messenger())
    settings.setMethodCallHandler { call, reply in
      if call.method == "keepScreenOn" {
        UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) == true
        reply(nil)
        return
      }
      guard call.method == "open" else { reply(FlutterMethodNotImplemented); return }
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        reply(FlutterError(code: "unavailable", message: nil, details: nil))
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        if opened { reply(nil) }
        else { reply(FlutterError(code: "unavailable", message: nil, details: nil)) }
      }
    }
  }
}
