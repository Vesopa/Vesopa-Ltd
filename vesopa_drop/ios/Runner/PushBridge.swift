import Flutter
import UIKit
import UserNotifications

/// The iPhone and iPad half of order notifications (Dart: lib/data/push.dart).
///
/// Apple gives the app a token for this device; Dart hands it to the server for
/// each order the device follows, and the server (drop_push.js) sends Apple the
/// notification. It needs aps-environment in Runner.entitlements and the Push
/// Notifications capability on the App ID, and nothing from a third party.
///
/// Nothing here asks for permission unless Dart says `ask`, and the device is
/// registered with Apple only once the person has said yes.
@MainActor
final class PushBridge {
  static let shared = PushBridge()

  private var channel: FlutterMethodChannel?

  /// Dart has called: its own end of the channel is there and hears us.
  private var heard = false

  /// Dart has a page to open an order over (`opened`). Until then a tap waits.
  private var ready = false
  private var launchedBy: String?
  private var lastTap: String?

  /// `token` calls waiting for Apple, which answers through the app delegate.
  private var waiting: [Int: FlutterResult] = [:]
  private var calls = 0

  /// The token Dart has, and whether it was sent away without one.
  private var given: String?
  private var owed = false

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "vesopa_drop/push", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    self.channel = channel
    // Cards left from before the app was closed are followed from the start.
    if #available(iOS 16.2, *) { LiveActivities.shared.findCards() }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    if !heard {
      heard = true
      if #available(iOS 16.2, *) {
        LiveActivities.shared.listen { [weak self] order, token in
          let token: Any = token ?? NSNull()
          self?.tell("live.token", ["order": order, "token": token])
        }
      }
    }
    switch call.method {
    case "status":
      status(result)
    case "ask":
      ask(result)
    case "token":
      token(result)
    case "settings":
      openSettings()
      result(nil)
    case "opened":
      ready = true
      result(launchedBy)
      launchedBy = nil
    case "live":
      guard #available(iOS 16.2, *), let args = call.arguments as? [String: Any] else {
        result(false)
        return
      }
      Task { result(await LiveActivities.shared.show(args)) }
    case "live.stop":
      guard #available(iOS 16.2, *) else {
        result(nil)
        return
      }
      Task {
        await LiveActivities.shared.stop()
        result(nil)
      }
    case "forget":
      UIApplication.shared.unregisterForRemoteNotifications()
      given = nil
      owed = false
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Permission

  private func status(_ result: @escaping FlutterResult) {
    let live = cardsAllowed
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let permission = PushBridge.word(for: settings.authorizationStatus)
      DispatchQueue.main.async { result(["permission": permission, "live": live] as [String: Any]) }
    }
  }

  private var cardsAllowed: Bool {
    if #available(iOS 16.2, *) { return LiveActivities.shared.allowed }
    return false
  }

  private nonisolated static func word(for status: UNAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: return "ask"
    case .denied: return "denied"
    case .authorized, .provisional, .ephemeral: return "granted"
    @unknown default: return "denied"
    }
  }

  /// iOS shows its question once only; after that this is the answer it has.
  private func ask(_ result: @escaping FlutterResult) {
    // Somebody who closed a card and now asks for live updates wants it back.
    if #available(iOS 16.2, *) { LiveActivities.shared.wantedAgain() }
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
      DispatchQueue.main.async {
        // Straight away, so the token is there when Dart asks for it.
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        result(granted)
      }
    }
  }

  private func openSettings() {
    var address = UIApplication.openSettingsURLString
    // This app's own notification page, where iOS has one.
    if #available(iOS 16.0, *) { address = UIApplication.openNotificationSettingsURLString }
    if let url = URL(string: address) { UIApplication.shared.open(url) }
  }

  // MARK: This device's token

  private func token(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let granted = PushBridge.word(for: settings.authorizationStatus) == "granted"
      DispatchQueue.main.async {
        guard granted else {
          result(nil)
          return
        }
        self.register(result)
      }
    }
  }

  private func register(_ result: @escaping FlutterResult) {
    calls += 1
    let call = calls
    waiting[call] = result
    UIApplication.shared.registerForRemoteNotifications()
    // With no connection Apple answers neither yes nor no. Dart is told there
    // is none, and gets it later as a new one.
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: 15_000_000_000)
      guard let self, let late = self.waiting.removeValue(forKey: call) else { return }
      self.owed = true
      late(nil)
    }
  }

  func registered(_ deviceToken: Data) {
    let token = deviceToken.hex
    let device = ["kind": "apns", "token": token]
    let replies = waiting.values
    waiting = [:]
    if !replies.isEmpty {
      for reply in replies { reply(device) }
    } else if owed || (given != nil && given != token) {
      tell("token", device)
    } else {
      // Nobody has asked for it yet (`ask` registers ahead).
      return
    }
    given = token
    owed = false
  }

  func notRegistered(_ error: Error) {
    NSLog("[vesopa] not registered for notifications: \(error.localizedDescription)")
    let replies = waiting.values
    waiting = [:]
    for reply in replies { reply(nil) }
  }

  // MARK: Notifications and taps

  /// One came in while the app is open: that order's page can look again.
  func arrived(_ notification: UNNotification) {
    guard let order = order(in: notification) else { return }
    tell("arrived", order)
  }

  /// iOS hands the tap that launched the app to the scene and to the app
  /// delegate, so the second time is ignored. A later notification about the
  /// same order has the same identifier but not the same time.
  func tapped(_ response: UNNotificationResponse) {
    let notification = response.notification
    let tap = "\(notification.request.identifier) \(notification.date.timeIntervalSince1970)"
    guard tap != lastTap else { return }
    lastTap = tap
    if let order = order(in: notification) { open(order) }
  }

  /// `vesopadrop://order/<public id>`, from the live card. Any app or web page
  /// can open such a link, and an order that is opened is followed and may offer
  /// Pay: so only an order that has a live card on this device.
  func opened(_ links: Set<UIOpenURLContext>) {
    guard #available(iOS 16.2, *) else { return }
    for link in links {
      if let order = OrderLink.order(in: link.url), LiveActivities.shared.has(order) { open(order) }
    }
  }

  private func order(in notification: UNNotification) -> String? {
    guard let id = notification.request.content.userInfo["order"] as? String, OrderLink.valid(id) else { return nil }
    return id
  }

  private func open(_ order: String) {
    if ready {
      tell("open", order)
    } else {
      launchedBy = order
    }
  }

  // MARK: To Dart

  /// iOS may have woken the app for a moment only, for a card's new token: it
  /// is asked to wait until Dart has passed it on.
  private func tell(_ method: String, _ arguments: Any) {
    guard heard, let channel else { return }
    let time = MoreTime()
    channel.invokeMethod(method, arguments: arguments) { _ in time.done() }
  }
}

@MainActor
private final class MoreTime {
  private var task = UIBackgroundTaskIdentifier.invalid

  init() {
    task = UIApplication.shared.beginBackgroundTask(withName: "order") { [weak self] in
      MainActor.assumeIsolated { self?.done() }
    }
  }

  func done() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}

extension Data {
  /// Lower-case hex, as Apple's address and the server's check want it.
  var hex: String { map { String(format: "%02x", $0) }.joined() }
}
