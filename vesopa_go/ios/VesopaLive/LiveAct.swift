import ActivityKit
import AppIntents
import Foundation
import Security

/// The live boxes' buttons, and how the phone talks to Vesopa when Vesopa Go
/// itself is closed. In both targets: the extension draws the button, and iOS
/// runs it in Vesopa Go's own process, in the background, without opening it.

/// A press of Start, Ready, Served, Customer, Music, Stop... The server made and
/// signed the action (`t`), so the press carries no sign-in of its own. The box
/// of an order changes at once here; the server's next push has the last word.
///
/// Public: a release build does not find it otherwise.
@available(iOS 17.0, *)
public struct LiveActIntent: LiveActivityIntent {
  public static let title: LocalizedStringResource = "Vesopa Go"
  public static let isDiscoverable: Bool = false

  @Parameter(title: "Action")
  var act: String

  public init() {}

  init(_ act: String) {
    self.act = act
  }

  public func perform() async throws -> some IntentResult {
    let api = LiveStore.shared.kept.api
    let pressed = Date()
    var status = await LiveWire.post(api: api, "/live/act", ["t": act])
    // Once more when the Wi-Fi dropped it, or the TV did not answer (503): the
    // action is safe to send twice.
    if status == 0 || status >= 500 {
      try? await Task.sleep(nanoseconds: 1_000_000_000)
      status = await LiveWire.post(api: api, "/live/act", ["t": act])
    }
    if #available(iOS 17.2, *) { await show(status, pressed) }
    return .result()
  }

  /// The order's box says what the press did, also when no push can reach it.
  /// With no answer it stays as it is, to be pressed again.
  @available(iOS 17.2, *)
  private func show(_ status: Int, _ pressed: Date) async {
    guard let box = Activity<OrdersAttributes>.activities.first(where: { $0.content.state.act == act }) else { return }
    // A little before the press, so that the server's own push is always the later.
    let at = pressed.addingTimeInterval(-5)
    var next = box.content.state
    next.act = ""
    if (200..<300).contains(status) {
      // Served, and nothing else is live: the box has done its work. Its last
      // words say so, or its end would be taken for a swipe (LiveBridge).
      if next.stage >= 2, next.live <= 1 {
        next.live = 0
        return await box.end(ActivityContent(state: next, staleDate: nil), dismissalPolicy: .immediate)
      }
      if next.stage < 2 { next.stage += 1 }
      await box.update(ActivityContent(state: next, staleDate: box.content.staleDate), alertConfiguration: nil, timestamp: at)
    } else if status == 401 {
      // The button has run out: the box is out of date, and says so.
      await box.update(ActivityContent(state: next, staleDate: pressed), alertConfiguration: nil, timestamp: at)
    }
  }
}

enum LiveWire {
  /// As apiBase in lib/config/constants.dart. A build made with another
  /// VESOPA_API_BASE says so when it opens (LiveStore).
  static let home = "https://go.vesopaepos.com"

  /// The answer's status, 0 when there was none.
  @discardableResult
  static func post(api: String?, _ path: String, _ body: [String: Any], bearer: String? = nil) async -> Int {
    guard let url = URL(string: (api ?? home) + path),
      let json = try? JSONSerialization.data(withJSONObject: body)
    else { return 0 }
    var req = URLRequest(url: url, timeoutInterval: 12)
    req.httpMethod = "POST"
    req.httpBody = json
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    if let bearer { req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
    let answer = try? await URLSession.shared.data(for: req)
    return (answer?.1 as? HTTPURLResponse)?.statusCode ?? 0
  }
}

/// What the phone must still know when a box starts while Vesopa Go is closed:
/// where Vesopa is, the venue's sign-in, and this phone's own tokens. In the
/// keychain, readable on a locked phone (that is when the box starts), and
/// never carried to another phone by a backup.
final class LiveStore {
  struct Kept: Codable, Equatable {
    var api: String?
    var venue: String?
    var fcm: String?
    /// ActivityKit's push-to-start tokens by kind, "orders" and "cast".
    var start: [String: String] = [:]
  }

  static let shared = LiveStore()

  private let lock = NSLock()
  private var memory: Kept?
  private let item: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "com.vesopa.go.live",
    kSecAttrAccount as String: "live",
  ]

  var kept: Kept {
    lock.lock()
    defer { lock.unlock() }
    return load() ?? Kept()
  }

  /// False between a restart and the first unlock: who is signed in here is not
  /// known then, which is not the same as nobody.
  var readable: Bool {
    lock.lock()
    defer { lock.unlock() }
    return load() != nil
  }

  /// Nothing while it cannot be read, or an empty sign-in would be written over
  /// the good one. LiveBridge says everything again after the unlock.
  func change(_ edit: (inout Kept) -> Void) {
    lock.lock()
    defer { lock.unlock() }
    guard let before = load() else { return }
    var next = before
    edit(&next)
    guard next != before else { return }
    memory = next
    guard let data = try? JSONEncoder().encode(next) else { return }
    let value: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    if SecItemUpdate(item as CFDictionary, value as CFDictionary) == errSecItemNotFound {
      SecItemAdd(item.merging(value) { $1 } as CFDictionary, nil)
    }
  }

  private func load() -> Kept? {
    if let memory { return memory }
    var query = item
    query[kSecReturnData as String] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    // Not before the first unlock after a restart: ask again next time.
    if status == errSecInteractionNotAllowed { return nil }
    let kept = (found as? Data).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
    if status == errSecSuccess || status == errSecItemNotFound { memory = kept }
    return kept
  }
}
