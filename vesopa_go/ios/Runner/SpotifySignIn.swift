import Flutter
import SpotifyiOS
import UIKit

/// Vesopa Play: the Spotify app on this iPhone or iPad connects the venue's
/// account (owner, 2026-12-23: "Spotify should be connected using the app"),
/// through Spotify's own SDK. It gives a code; the back office exchanges it.
/// With no Spotify app the answer is NO_APP and Dart uses the web sign-in.
/// Dart side: lib/play/spotify_device.dart. Android: SpotifySignIn.kt.
final class SpotifySignIn: NSObject, SPTSessionManagerDelegate {
  /// SceneDelegate hands Spotify's answer here.
  static weak var shared: SpotifySignIn?

  private let channel: FlutterMethodChannel
  private var manager: SPTSessionManager?
  private var waiting: FlutterResult?
  private var redirect: URL?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.vesopa.go/spotify", binaryMessenger: messenger)
    super.init()
    SpotifySignIn.shared = self
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "installed" {
        // The scheme is in Info.plist, LSApplicationQueriesSchemes.
        result(URL(string: "spotify:").map { UIApplication.shared.canOpenURL($0) } ?? false)
        return
      }
      guard call.method == "authorize" else { result(FlutterMethodNotImplemented); return }
      self?.authorize(call.arguments as? [String: Any] ?? [:], result)
    }
  }

  private func authorize(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard let clientId = args["clientId"] as? String, let back = args["redirect"] as? String, let url = URL(string: back) else {
      result(FlutterError(code: "args", message: "clientId and redirect", details: nil)); return
    }
    let configuration = SPTConfiguration(clientID: clientId, redirectURL: url)
    // Being set, it makes the SDK ask for a code a server may exchange. It is
    // never called: the back office does the exchange (shouldRequestAccessToken).
    configuration.tokenSwapURL = URL(string: "https://backoffice.vesopaepos.com/till/play/spotify/finish")
    let m = SPTSessionManager(configuration: configuration, delegate: self)
    guard m.isSpotifyAppInstalled else {
      result(FlutterError(code: "NO_APP", message: "Spotify is not on this device", details: nil)); return
    }
    // Asked again before the first was answered: the first is over.
    finish(FlutterError(code: "CANCELED", message: "Asked again", details: nil))
    waiting = result
    redirect = url
    manager = m
    m.alwaysShowAuthorizationDialog = true  // a shared device: always show whose account it is
    m.initiateSession(withRawScope: (args["scopes"] as? [String] ?? []).joined(separator: " "), options: .clientOnly, campaign: nil)
  }

  private func finish(_ answer: Any?) {
    let w = waiting
    waiting = nil
    DispatchQueue.main.async { w?(answer) }
  }

  /// True when [url] is Spotify's answer to a question asked here.
  func handle(_ url: URL) -> Bool {
    guard waiting != nil, let manager, let redirect, url.scheme == redirect.scheme, url.host == redirect.host else { return false }
    let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    if q.first(where: { $0.name == "error" })?.value == "access_denied" {
      finish(FlutterError(code: "CANCELED", message: "Not allowed", details: nil))
      return true
    }
    _ = manager.application(UIApplication.shared, open: url, options: [:])
    return true
  }

  // The selector in full: were it to match only nearly, the SDK would not ask
  // and would try the exchange itself.
  @objc(sessionManager:shouldRequestAccessTokenWithAuthorizationCode:)
  func sessionManager(manager: SPTSessionManager, shouldRequestAccessTokenWith code: String) -> Bool {
    finish(code)
    return false
  }

  func sessionManager(manager: SPTSessionManager, didInitiate session: SPTSession) {}

  func sessionManager(manager: SPTSessionManager, didFailWith error: Error) {
    finish(FlutterError(code: "SPOTIFY", message: error.localizedDescription, details: nil))
  }
}
