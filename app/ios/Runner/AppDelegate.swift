import CoreLocation
import Flutter
import UIKit
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // local notifications are shown (and tapped) through this delegate
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    WorkmanagerPlugin.registerLaunchHandlers()
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.ostapyrih.kestrel.inbox-check",
      frequency: NSNumber(value: 15 * 60)
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KeepAlivePlugin") {
      KeepAlivePlugin.register(with: registrar)
    }
  }
}

/// Keeps Kestrel running in the background while an RNode is connected, the
/// way navigation and Meshtastic do: background location updates at the
/// coarsest accuracy, with the blue status-bar indicator. Kestrel never reads
/// the positions; the updates only keep the process (and its internet link)
/// alive. Started from Dart when LoRa connects, stopped when it goes away.
final class KeepAlivePlugin: NSObject, FlutterPlugin, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var wanted = false
  private var running = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.ostapyrih.kestrel/keepalive",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(KeepAlivePlugin(), channel: channel)
  }

  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    manager.distanceFilter = CLLocationDistanceMax
    manager.pausesLocationUpdatesAutomatically = false
    manager.activityType = .other
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      wanted = true
      apply()
      result(status())
    case "stop":
      wanted = false
      apply()
      result(nil)
    case "status":
      result(status())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func status() -> String {
    switch manager.authorizationStatus {
    case .notDetermined: return "undecided"
    case .denied, .restricted: return "denied"
    default: return running ? "running" : "allowed"
    }
  }

  private func apply() {
    if !wanted {
      if running {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        running = false
      }
      return
    }
    switch manager.authorizationStatus {
    case .notDetermined:
      // asked once; the answer comes back through the delegate
      manager.requestWhenInUseAuthorization()
    case .authorizedWhenInUse, .authorizedAlways:
      if !running {
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        running = true
      }
    default:
      break
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    apply()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
