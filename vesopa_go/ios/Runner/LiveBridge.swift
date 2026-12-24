import ActivityKit
import Flutter
import UIKit

/// The live boxes' tokens (VesopaLive draws the boxes; the server starts,
/// changes and ends them). iOS gives this phone one token to start each kind of
/// box, and each box that starts one more to change it: the server needs both.
///
/// While Vesopa Go is open they go to Dart (lib/data/go_live.dart), which sends
/// them. But a box starts on a sleeping phone with Vesopa Go closed: iOS then
/// wakes the app for a moment with no Flutter in it, so this sends the token
/// itself, with the sign-in Dart left in LiveStore. Without that the box would
/// appear and never change.
///
/// iOS 17.2 and later; before it nothing can be started from the server.
@MainActor
final class LiveBridge {
  static let shared = LiveBridge()

  private var channel: FlutterMethodChannel?
  /// Dart is there and has asked to be told.
  private var listening = false
  private var watching = false
  private var seen = Set<String>()
  /// Boxes ended here, so their end is nobody swiping them away.
  private var ours = Set<String>()
  /// The last token of each kind passed on: iOS gives the same one twice.
  private var last = [String: String]()

  func attach(messenger: FlutterBinaryMessenger) {
    let c = FlutterMethodChannel(name: "com.vesopa.go/live", binaryMessenger: messenger)
    c.setMethodCallHandler { [weak self] call, result in
      Task { @MainActor in await self?.handle(call, result) }
    }
    channel = c
  }

  /// From the first moment of every launch, also the ones nobody sees.
  func watch() {
    guard !watching, #available(iOS 17.2, *) else { return }
    watching = true
    follow(OrdersAttributes.self, "orders") { $0.live == 0 }
    follow(CastAttributes.self, "cast") { _ in false }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) async {
    switch call.method {
    case "listen":
      let args = call.arguments as? [String: Any] ?? [:]
      LiveStore.shared.change {
        $0.api = args["api"] as? String
        $0.venue = args["venue"] as? String
        $0.fcm = args["fcm"] as? String
      }
      watch()
      guard #available(iOS 17.2, *) else { result(nil); return }
      listening = true
      result(["start": LiveStore.shared.kept.start, "running": running()] as [String: Any])
    case "stop":
      listening = false
      LiveStore.shared.change {
        $0.venue = nil
        $0.fcm = nil
      }
      if #available(iOS 17.2, *) { await endAll() }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: The boxes

  @available(iOS 17.2, *)
  private func follow<A: ActivityAttributes>(
    _ kindOf: A.Type, _ kind: String, over: @escaping (A.ContentState) -> Bool
  ) {
    if let token = Activity<A>.pushToStartToken { starts(kind, token) }
    Task {
      for await token in Activity<A>.pushToStartTokenUpdates { starts(kind, token) }
    }
    // The sequence can stay silent when the token was already there as it
    // began (Apple, before iOS 26): look once more.
    Task {
      try? await Task.sleep(nanoseconds: 5_000_000_000)
      if let token = Activity<A>.pushToStartToken { starts(kind, token) }
    }
    for box in Activity<A>.activities { follow(box, kind, over: over) }
    Task {
      for await box in Activity<A>.activityUpdates where !seen.contains(box.id) {
        // One box of a kind: a new one takes the place of any older.
        for old in Activity<A>.activities where old.id != box.id {
          ours.insert(old.id)
          await old.end(nil, dismissalPolicy: .immediate)
        }
        follow(box, kind, over: over)
      }
    }
  }

  @available(iOS 17.2, *)
  private func follow<A: ActivityAttributes>(
    _ box: Activity<A>, _ kind: String, over: @escaping (A.ContentState) -> Bool
  ) {
    guard seen.insert(box.id).inserted else { return }
    if let token = box.pushToken { changes(kind, token) }
    Task {
      for await token in box.pushTokenUpdates { changes(kind, token) }
    }
    Task {
      for await state in box.activityStateUpdates {
        if state == .ended { ours.insert(box.id) }
        guard state == .dismissed else { continue }
        // Swiped away by the person, not ended by the server or by us.
        if !ours.contains(box.id), !over(box.content.state) { changes(kind, nil) }
        return
      }
    }
  }

  @available(iOS 17.2, *)
  private func running() -> [[String: String]] {
    func of<A: ActivityAttributes>(_ kindOf: A.Type, _ kind: String) -> [[String: String]] {
      Activity<A>.activities.compactMap { box in
        guard box.activityState == .active || box.activityState == .stale, let token = box.pushToken else { return nil }
        return ["kind": kind, "update": token.hex]
      }
    }
    return of(OrdersAttributes.self, "orders") + of(CastAttributes.self, "cast")
  }

  /// Signed out of the venue: its orders are no longer this phone's to see.
  @available(iOS 17.2, *)
  private func endAll() async {
    func end<A: ActivityAttributes>(_ kindOf: A.Type) async {
      for box in Activity<A>.activities {
        ours.insert(box.id)
        await box.end(nil, dismissalPolicy: .immediate)
      }
    }
    await end(OrdersAttributes.self)
    await end(CastAttributes.self)
  }

  // MARK: The tokens

  /// The token that starts this kind of box, when it is a new one.
  private func starts(_ kind: String, _ token: Data) {
    guard LiveStore.shared.kept.start[kind] != token.hex else { return }
    LiveStore.shared.change { $0.start[kind] = token.hex }
    let start = LiveStore.shared.kept.start
    if listening, let channel {
      tell(channel, "start", start)
    } else {
      send("/api/push/live", ["platform": "ios", "start": start])
    }
  }

  /// The token that changes the box that runs, or nil: swiped away.
  private func changes(_ kind: String, _ token: Data?) {
    guard token == nil || last[kind] != token?.hex else { return }
    last[kind] = token?.hex
    let update: Any = token?.hex ?? NSNull()
    if listening, let channel {
      tell(channel, "activity", ["kind": kind, "update": update])
    } else {
      send("/api/push/live/activity", ["kind": kind, "update": update])
    }
  }

  private func tell(_ channel: FlutterMethodChannel, _ method: String, _ args: [String: Any]) {
    let time = MoreTime()
    channel.invokeMethod(method, arguments: args) { _ in time.done() }
  }

  /// With no Dart to do it. Nothing to say when nobody is signed in here, or
  /// to an older server (404); Dart sends everything again when it opens.
  private func send(_ path: String, _ body: [String: Any]) {
    let kept = LiveStore.shared.kept
    guard let venue = kept.venue, let fcm = kept.fcm else { return }
    let time = MoreTime()
    Task {
      let whole = body.merging(["token": fcm]) { $1 }
      for wait: UInt64 in [0, 2, 6] {
        try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
        let status = await LiveWire.post(api: kept.api, path, whole, bearer: venue)
        if status != 0 && status < 500 { break }
      }
      time.done()
    }
  }
}

/// iOS lets a sleeping app finish what it is doing, if it says so.
@MainActor
private final class MoreTime {
  private var task = UIBackgroundTaskIdentifier.invalid

  init() {
    task = UIApplication.shared.beginBackgroundTask(withName: "live") { [weak self] in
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
  fileprivate var hex: String { map { String(format: "%02x", $0) }.joined() }
}
