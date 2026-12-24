// Why will Apple Wallet not take this pass? An iPhone says nothing; PassKit's
// own reader, on a Mac or in the iPhone simulator, gives the reason.
//     check a.pkpass b.pkpass
import Foundation
import PassKit

func say(_ e: NSError, _ depth: Int = 1) {
  let pad = String(repeating: "  ", count: depth)
  print("\(pad)\(e.domain) \(e.code): \(e.localizedDescription)")
  for (k, v) in e.userInfo where k != NSUnderlyingErrorKey && k != NSLocalizedDescriptionKey { print("\(pad)  \(k) = \(v)") }
  if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError { say(u, depth + 1) }
}

for path in CommandLine.arguments.dropFirst() {
  let name = (path as NSString).lastPathComponent
  do {
    let pass = try PKPass(data: Data(contentsOf: URL(fileURLWithPath: path)))
    print("ACCEPTED \(name)  \(pass.passTypeIdentifier) \(pass.organizationName)")
  } catch {
    print("REFUSED  \(name)")
    say(error as NSError)
  }
}
