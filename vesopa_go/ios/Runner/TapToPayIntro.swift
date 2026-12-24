import Flutter
import ProximityReader
import UIKit

/// Apple's own screens that teach Tap to Pay on iPhone (owner, 2026-12-24: "Apple
/// default tap to pay introduction screen"): ProximityReaderDiscovery, iOS 18
/// and later. Answers when the person has closed it: 'shown', 'ipad' (Tap to
/// Pay is on an iPhone only) or 'none' where iOS has none, and Dart shows Go's
/// own guide. Dart side: lib/ui/apple_tap_guide.dart.
final class TapToPayIntro {
  private let channel: FlutterMethodChannel
  private var showing: AnyObject?  // Apple's object lives while its sheet is up

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.vesopa.go/taptopayintro", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "show" else { result(FlutterMethodNotImplemented); return }
      Task { @MainActor in result(await self?.show() ?? "none") }
    }
  }

  @MainActor
  private func show() async -> String {
    guard UIDevice.current.userInterfaceIdiom == .phone else { return "ipad" }
    guard #available(iOS 18.0, *), let top = Self.top() else { return "none" }
    let discovery = ProximityReaderDiscovery()
    showing = discovery
    defer { showing = nil }
    do {
      let content = try await discovery.content(for: .payment(.howToTap))
      try await discovery.presentContent(content, from: top)
    } catch {
      return "none"
    }
    // Apple's terms may come next: not until this sheet has gone.
    while top.presentedViewController != nil {
      try? await Task.sleep(nanoseconds: 250_000_000)
    }
    return "shown"
  }

  @MainActor
  private static func top() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
    var top = window?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }
}
