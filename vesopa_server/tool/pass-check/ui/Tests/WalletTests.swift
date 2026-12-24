// Wallet as a member uses it, on an iPhone simulator: is the "tied to your
// Apple Account" screen shown, does the card go in, does it say Hold Near
// Reader. Nothing here fails the run: it writes down what was on the screen.
import XCTest

final class WalletTests: XCTestCase {
  let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp/out"
  let env = ProcessInfo.processInfo.environment
  let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
  let wallet = XCUIApplication(bundleIdentifier: "com.apple.Passbook")
  let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  let sheet = XCUIApplication(bundleIdentifier: "com.apple.PassbookUIService")

  override func setUp() { continueAfterFailure = true }

  func note(_ s: String) {
    print("SEEN \(s)")
    let p = "\(out)/seen.txt"
    let old = (try? String(contentsOfFile: p, encoding: .utf8)) ?? ""
    try? (old + s + "\n").write(toFile: p, atomically: true, encoding: .utf8)
  }

  // One reading of the whole screen, so nothing can change half way through it.
  func labels(_ app: XCUIApplication) -> [String] {
    let tree = app.debugDescription
    let r = try! NSRegularExpression(pattern: "(StaticText|Button|Link|Alert|NavigationBar)[^\\n]*?label: '([^\\n]*?)'")
    let ns = tree as NSString
    var seen = Set<String>()
    return r.matches(in: tree, range: NSRange(location: 0, length: ns.length)).prefix(80).compactMap {
      let t = ns.substring(with: $0.range(at: 1)) + ":" + ns.substring(with: $0.range(at: 2))
      return seen.insert(t).inserted ? t : nil
    }
  }

  func look(_ name: String) {
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    note("## \(name)")
    for (n, app) in [("safari", safari), ("wallet", wallet), ("sheet", sheet), ("board", board)] where app.state == .runningForeground {
      note("[\(n)] \(labels(app))")
    }
  }

  @discardableResult func press(_ words: [String], wait: TimeInterval = 4) -> Bool {
    let end = Date().addingTimeInterval(wait)
    repeat {
      for app in [sheet, wallet, safari, board] where app.state == .runningForeground {
        for w in words {
          let b = app.buttons.matching(NSPredicate(format: "label ==[c] %@", w)).firstMatch
          if b.exists && b.isHittable { b.tap(); note("pressed '\(w)'"); return true }
        }
      }
      usleep(400_000)
    } while Date() < end
    return false
  }

  /// Our page or PassKit's: the lock link pressed in Safari, then what follows.
  func lockScreen(_ name: String, page: String) {
    guard let u = URL(string: page) else { return }
    safari.launch(); sleep(4)
    let field = safari.textFields.firstMatch
    XCUIDevice.shared.system.open(u); sleep(5)
    let link = safari.links["LOCK"].firstMatch
    if !link.waitForExistence(timeout: 12) { // typed, as a person would
      look("\(name)-0-no-page")
      if field.exists { field.tap(); safari.typeText(page + "\n"); sleep(6) }
    }
    note("\(name): link on the page \(link.waitForExistence(timeout: 10))")
    look("\(name)-1-page")
    if link.exists { link.tap(); note("\(name): lock link tapped") }
    sleep(3); look("\(name)-2-just-tapped"); sleep(8); look("\(name)-2b-after-tap")
    if press(["Open"], wait: 2) { sleep(6); look("\(name)-3-opened") }
    if press(["Continue", "Agree", "Next"], wait: 3) { sleep(8); look("\(name)-4-after-continue") }
    safari.terminate(); wallet.terminate(); sleep(1)
  }

  /// A card opened, added, and then looked at in Wallet.
  func addCard(_ name: String, card: String) {
    guard let u = URL(string: card) else { return }
    wallet.terminate()
    XCUIDevice.shared.system.open(u); sleep(10); look("\(name)-1-offered")
    note("\(name): Add pressed \(press(["Add"], wait: 8))")
    sleep(6); look("\(name)-2-after-add")
    press(["OK", "Done", "Close"], wait: 1)
    safari.terminate()
    wallet.launch(); sleep(5); press(["Continue", "Not Now", "OK"], wait: 2); look("\(name)-3-in-wallet")
    let c = wallet.cells.firstMatch.exists ? wallet.cells.firstMatch : wallet.otherElements.matching(NSPredicate(format: "label CONTAINS[c] 'Pontardawe'")).firstMatch
    if c.exists && c.isHittable { c.tap(); sleep(4); look("\(name)-4-card-open") }
    let said = wallet.debugDescription.range(of: "hold near", options: .caseInsensitive) != nil
    note("\(name): HOLD NEAR READER \(said)")
    wallet.terminate(); sleep(1)
  }

  func test1_control_lock() { if env["CARD"] == nil { lockScreen("control-lock", page: "http://localhost:8099/control.html") } }
  func test2_our_lock() { if env["CARD"] == nil { lockScreen("our-lock", page: "http://localhost:8099/ours.html") } }
  func test3_card() {
    guard let card = env["CARD"] ?? env["OUR_CARD"], !card.isEmpty else { return }
    addCard(env["NAME"] ?? "tap-card", card: card)
    let tree = try? String(contentsOfFile: "\(out)/seen.txt", encoding: .utf8)
    note("\(env["NAME"] ?? "tap-card"): PASS DISABLED \(tree?.contains("Pass Disabled") ?? false)")
  }
}
