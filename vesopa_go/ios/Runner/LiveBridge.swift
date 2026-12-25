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
/// appear and never change. After Vesopa Go was swiped out of the app switcher
/// iOS wakes nothing: so what stands is said again whenever Go does run.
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
  /// Each box's own token, by its id: which one it was that was swiped away.
  private var own = [String: String]()
  /// The last token of each kind passed on: iOS gives the same one twice.
  private var last = [String: String]()
  /// When everything was last said again.
  private var said = Date.distantPast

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
    follow(OrdersAttributes.self, "orders")
    follow(CastAttributes.self, "cast")
    // Go is on the screen again; and the phone's first unlock after a restart,
    // before which nobody can read who is signed in here (LiveStore).
    for name in [UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification] {
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
        Task { @MainActor in await LiveBridge.shared.again() }
      }
    }
    Task { await again() }
  }

  /// Keeps one box of each kind and tells the server what stands on this phone:
  /// at every launch, when Go comes to the screen, and when the server asks (its
  /// silent push, AppDelegate). A box whose token was lost would never change.
  func again() async {
    guard watching, #available(iOS 17.2, *), Date().timeIntervalSince(said) > 5 else { return }
    said = Date()
    await keepOneOfEach()
    if listening, let channel {
      tell(channel, "boxes", now())
    } else {
      send("/api/push/live", now().merging(["platform": "ios"]) { $1 })
    }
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
      await keepOneOfEach()
      result(now())
    case "stop":
      listening = false
      LiveStore.shared.change {
        $0.venue = nil
        $0.fcm = nil
      }
      // Its orders are no longer this phone's to see: with nobody signed in, none is kept.
      if #available(iOS 17.2, *) { await keepOneOfEach() }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: The boxes

  @available(iOS 17.2, *)
  private func follow<A: ActivityAttributes>(_ kindOf: A.Type, _ kind: String) {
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
    Task {
      for await box in Activity<A>.activityUpdates { await keepOne(kindOf, kind, box) }
    }
  }

  /// One box of a kind: the newest, which is the one the server means. It is
  /// followed first, so that its token is what the server has; then every other
  /// goes from the Lock Screen. Every start and update says when the box is out
  /// of date, later each time. With nobody signed in here, none is kept.
  @available(iOS 17.2, *)
  private func keepOne<A: ActivityAttributes>(_ kindOf: A.Type, _ kind: String, _ new: Activity<A>? = nil) async {
    var all = Activity<A>.activities
    if let new, !all.contains(where: { $0.id == new.id }) { all.append(new) }
    let nobody = LiveStore.shared.readable && LiveStore.shared.kept.venue == nil
    let kept = nobody ? nil : newest(all)
    if let kept { follow(kept, kind) }
    // Nothing but what the server has ended: that goes by itself.
    guard nobody || kept != nil else { return }
    for box in all where box.id != kept?.id {
      ours.insert(box.id)
      await box.end(nil, dismissalPolicy: .immediate)
    }
  }

  /// None that was ended here: it may still be listed for a moment.
  @available(iOS 17.2, *)
  private func newest<A: ActivityAttributes>(_ all: [Activity<A>]) -> Activity<A>? {
    all.filter { stands($0) && !ours.contains($0.id) }.max {
      ($0.content.staleDate ?? .distantPast) < ($1.content.staleDate ?? .distantPast)
    }
  }

  @available(iOS 17.2, *)
  private func keepOneOfEach() async {
    await keepOne(OrdersAttributes.self, "orders")
    await keepOne(CastAttributes.self, "cast")
  }

  @available(iOS 17.2, *)
  private func stands<A: ActivityAttributes>(_ box: Activity<A>) -> Bool {
    box.activityState == .active || box.activityState == .stale
  }

  @available(iOS 17.2, *)
  private func follow<A: ActivityAttributes>(_ box: Activity<A>, _ kind: String) {
    guard seen.insert(box.id).inserted else { return }
    if let token = box.pushToken { changes(kind, box.id, token) }
    Task {
      for await token in box.pushTokenUpdates { changes(kind, box.id, token) }
    }
    Task {
      for await state in box.activityStateUpdates {
        if state == .ended { ours.insert(box.id) }
        guard state == .dismissed else { continue }
        // Swiped away by the person, not ended by the server or by us, nor an
        // order's box that said there was nothing left. When another of its
        // kind still stands, that one goes on.
        let over = (box.content.state as? OrdersAttributes.ContentState)?.live == 0
        let another = Activity<A>.activities.contains { $0.id != box.id && stands($0) }
        if !ours.contains(box.id), !over, !another { changes(kind, box.id, nil) }
        return
      }
    }
  }

  /// The start tokens, and by kind the token of the box that stands, or null for
  /// none. One whose token has not come yet is left out: nothing is known of it.
  @available(iOS 17.2, *)
  private func now() -> [String: Any] {
    var boxes = [String: Any]()
    func look<A: ActivityAttributes>(_ kindOf: A.Type, _ kind: String) {
      // One that came before the first unlock could not be kept then.
      if let token = Activity<A>.pushToStartToken?.hex { LiveStore.shared.change { $0.start[kind] = token } }
      if let box = newest(Activity<A>.activities) {
        if let token = box.pushToken?.hex { boxes[kind] = token }
      } else {
        boxes[kind] = NSNull()
      }
    }
    look(OrdersAttributes.self, "orders")
    look(CastAttributes.self, "cast")
    return ["start": LiveStore.shared.kept.start, "boxes": boxes]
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

  /// The token that changes the box [id], or nil: swiped away, and `was` says
  /// which box that was.
  private func changes(_ kind: String, _ id: String, _ token: Data?) {
    var body: [String: Any] = ["kind": kind]
    if let hex = token?.hex {
      own[id] = hex
      guard !ours.contains(id), last[kind] != hex else { return }
      body["update"] = hex
    } else {
      body["update"] = NSNull()
      if let was = own[id] { body["was"] = was }
    }
    last[kind] = token?.hex
    if listening, let channel {
      tell(channel, "activity", body)
    } else {
      send("/api/push/live/activity", body)
    }
  }

  private func tell(_ channel: FlutterMethodChannel, _ method: String, _ args: [String: Any]) {
    let time = MoreTime()
    channel.invokeMethod(method, arguments: args) { _ in time.done() }
  }

  /// With no Dart to do it: now, and 2, 6 and 15 seconds after. Nothing to say
  /// when nobody is signed in here, or to an older server (404); Dart sends
  /// everything again when it opens.
  private func send(_ path: String, _ body: [String: Any]) {
    let kept = LiveStore.shared.kept
    guard let venue = kept.venue, let fcm = kept.fcm else { return }
    let time = MoreTime()
    Task {
      let whole = body.merging(["token": fcm]) { $1 }
      var status = 0
      for wait: UInt64 in [0, 2, 4, 9] {
        try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
        status = await LiveWire.post(api: kept.api, path, whole, bearer: venue)
        if status != 0 && status < 500 { break }
      }
      // It never got there: the same token is not one already said.
      if status == 0 || status >= 500, let kind = body["kind"] as? String { last[kind] = nil }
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
