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
/// way navigation and Meshtastic do. Kestrel never reads the positions; the
/// updates only keep the process (and its internet link) alive. Started from
/// Dart when LoRa connects, stopped when it goes away.
///
/// iOS 17+: a `CLBackgroundActivitySession` plus `CLLocationUpdate` live
/// updates, Apple's way for a "While Using" app to keep receiving location in
/// the background; the session is what shows the blue indicator. Older iOS:
/// coarse `CLLocationManager` updates with background updates allowed.
/// Either must start while the app is in front, so a start that came in the
/// background (a Bluetooth reconnect) waits until the app is next active.
final class KeepAlivePlugin: NSObject, FlutterPlugin, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var wanted = false
  private var running = false
  private var session: AnyObject?
  private var updates: Task<Void, Never>?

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
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(becameActive),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      wanted = true
      apply()
      result(nil)
    case "stop":
      wanted = false
      apply()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func apply() {
    guard wanted else {
      stopUpdates()
      return
    }
    switch manager.authorizationStatus {
    case .notDetermined:
      // asked once; the answer comes back through the delegate
      manager.requestWhenInUseAuthorization()
    case .authorizedWhenInUse, .authorizedAlways:
      if !running && UIApplication.shared.applicationState == .active {
        startUpdates()
      }
    default:
      break
    }
  }

  private func startUpdates() {
    running = true
    if #available(iOS 17.0, *) {
      session = CLBackgroundActivitySession()
      updates = Task {
        do {
          for try await _ in CLLocationUpdate.liveUpdates() {
            if Task.isCancelled { break }
          }
        } catch {}
      }
    } else {
      manager.allowsBackgroundLocationUpdates = true
      manager.showsBackgroundLocationIndicator = true
      manager.startUpdatingLocation()
    }
  }

  private func stopUpdates() {
    guard running else { return }
    running = false
    if #available(iOS 17.0, *) {
      updates?.cancel()
      updates = nil
      (session as? CLBackgroundActivitySession)?.invalidate()
      session = nil
    } else {
      manager.stopUpdatingLocation()
      manager.allowsBackgroundLocationUpdates = false
    }
  }

  @objc private func becameActive() {
    apply()
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    switch manager.authorizationStatus {
    case .denied, .restricted: stopUpdates()
    default: apply()
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
