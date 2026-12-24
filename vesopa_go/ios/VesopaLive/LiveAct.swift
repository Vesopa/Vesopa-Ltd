import AppIntents
import Foundation
import Security

/// The live boxes' buttons, and how the phone talks to Vesopa when Vesopa Go
/// itself is closed. In both targets: the extension draws the button, and iOS
/// runs it in Vesopa Go's own process, in the background, without opening it.

/// A press of Start, Ready, Served, Customer, Music, Stop... The server made and
/// signed the action (`t`), so the press carries no sign-in of its own; the box
/// changes when the server's next push says so.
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
    let status = await LiveWire.post(api: api, "/live/act", ["t": act])
    // Once more when the Wi-Fi dropped it, or the TV did not answer (503): the
    // action is safe to send twice.
    if status == 0 || status >= 500 {
      try? await Task.sleep(nanoseconds: 1_000_000_000)
      await LiveWire.post(api: api, "/live/act", ["t": act])
    }
    return .result()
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
    return load()
  }

  func change(_ edit: (inout Kept) -> Void) {
    lock.lock()
    defer { lock.unlock() }
    let before = load()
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

  private func load() -> Kept {
    if let memory { return memory }
    var query = item
    query[kSecReturnData as String] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    let kept = (found as? Data).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
    // Not before the first unlock after a restart: ask again next time.
    if status == errSecSuccess || status == errSecItemNotFound { memory = kept }
    return kept
  }
}
