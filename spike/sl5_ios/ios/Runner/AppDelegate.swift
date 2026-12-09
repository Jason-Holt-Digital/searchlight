import Flutter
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
    let messenger = engineBridge.pluginRegistry.registrar(forPlugin: "sl5")!.messenger()
    FlutterMethodChannel(name: "sl5/device", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "keepAwake":
        UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
        result(nil)
      case "state":
        UIDevice.current.isBatteryMonitoringEnabled = true
        let thermal = ["nominal", "fair", "serious", "critical"][ProcessInfo.processInfo.thermalState.rawValue]
        result([
          "battery": UIDevice.current.batteryLevel,
          "batteryState": UIDevice.current.batteryState.rawValue,
          "thermal": thermal,
          "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled,
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
