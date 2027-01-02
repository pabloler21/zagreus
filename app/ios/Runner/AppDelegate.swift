import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Recordings outlive the app if the system kills it; the camera plugin recreates this folder.
    try? FileManager.default.removeItem(
      at: FileManager.default.temporaryDirectory.appendingPathComponent("camera"))
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ZagreusVideo")
    else { return }
    let reader = FrameReader()
    let replay = LocalReplay()
    registrar.register(replay, withId: "zagreus/player")
    FlutterMethodChannel(name: "zagreus/frames", binaryMessenger: registrar.messenger())
      .setMethodCallHandler(reader.handle)
    FlutterMethodChannel(name: "zagreus/replay", binaryMessenger: registrar.messenger())
      .setMethodCallHandler(replay.handle)
  }
}
