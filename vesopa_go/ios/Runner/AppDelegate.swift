import Flutter
import MusicKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var nsd: GoNsd?
  private var teya: TeyaBridge?
  private var appleMusic: AnyObject?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The venue's TVs found on the Wi-Fi by Bonjour (GoNsd below).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GoNsd") {
      nsd = GoNsd(messenger: registrar.messenger())
    }
    // Teya card machines through Teya's own SDK, pairing code (TeyaBridge.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TeyaBridge") {
      teya = TeyaBridge(messenger: registrar.messenger())
    }
    // Vesopa Play: Apple Music inside Go with Apple's MusicKit (GoAppleMusic below).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GoAppleMusic") {
      appleMusic = GoAppleMusic(messenger: registrar.messenger())
    }
  }
}

/// Vesopa Play's Apple Music on iPhone and iPad (owner, 2026-12-19: "Apple
/// Music should use the SDK, in the app"): Apple's MusicKit. Apple's own
/// sign-in sheet shows Vesopa Go's icon; ApplicationMusicPlayer plays inside
/// Go, and iOS gives it the lock screen and Control Centre controls (and
/// AirPlay) by itself. Needs the MusicKit app service on com.vesopa.go and
/// NSAppleMusicUsageDescription. Dart side: lib/play/apple_music.dart.
final class GoAppleMusic {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.vesopa.go/applemusic", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      Task { @MainActor in await self?.handle(call, result) }
    }
  }

  @MainActor
  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) async {
    let args = call.arguments as? [String: Any] ?? [:]
    let player = ApplicationMusicPlayer.shared
    do {
      switch call.method {
      case "authorize":
        let status = await MusicAuthorization.request()
        // Spelled out: "\(status)" is not always the bare case name, and Dart
        // compares the word (owner, 2026-12-20: allowed, yet "not allowed").
        let word: String
        switch status {
        case .authorized: word = "authorized"
        case .denied: word = "denied"
        case .restricted: word = "restricted"
        case .notDetermined: word = "notDetermined"
        @unknown default: word = "unknown"
        }
        var answer: [String: Any] = ["status": word]
        if status == .authorized, let dev = args["developerToken"] as? String {
          if #available(iOS 16.0, *) {
            answer["userToken"] = try? await MusicUserTokenProvider().userToken(for: dev, options: .ignoreCache)
          }
        }
        if status == .authorized, let sub = try? await MusicSubscription.current {
          answer["canPlay"] = sub.canPlayCatalogContent
        }
        result(answer)
      case "play":
        guard let id = args["id"] as? String, let type = args["type"] as? String else {
          result(FlutterError(code: "args", message: "id and type", details: nil)); return
        }
        let itemId = MusicItemID(id)
        switch type {
        case "albums":
          let r = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: itemId).response()
          guard let a = r.items.first else { throw NSError(domain: "applemusic", code: 404) }
          player.queue = [a]
        case "playlists":
          let r = try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: itemId).response()
          guard let p = r.items.first else { throw NSError(domain: "applemusic", code: 404) }
          player.queue = [p]
        default:
          let r = try await MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: itemId).response()
          guard let song = r.items.first else { throw NSError(domain: "applemusic", code: 404) }
          player.queue = [song]
        }
        try await player.play()
        result(nil)
      case "pause": player.pause(); result(nil)
      case "resume": try await player.play(); result(nil)
      case "next": try await player.skipToNextEntry(); result(nil)
      case "previous": try await player.skipToPreviousEntry(); result(nil)
      case "seek":
        player.playbackTime = TimeInterval((args["seconds"] as? Double) ?? 0)
        result(nil)
      case "state":
        var s: [String: Any] = [
          "playing": player.state.playbackStatus == .playing,
          "time": player.playbackTime,
        ]
        if let entry = player.queue.currentEntry {
          s["title"] = entry.title
          s["subtitle"] = entry.subtitle ?? ""
          // The poster (owner, 2026-12-20: "picture poster not showing in Apple
          // Music"): a queue entry's artwork is often a musicKit:// address that
          // only Apple's own ArtworkImage can draw, so Flutter's Image.network
          // showed nothing. Prefer the catalog song's artwork (an https address)
          // and pass on only web addresses; Dart falls back to the search art.
          var art: URL? = nil
          if case .song(let song) = entry.item {
            s["duration"] = song.duration ?? 0
            s["link"] = song.url?.absoluteString ?? ""
            art = song.artwork?.url(width: 600, height: 600)
          }
          if art == nil || !(art!.scheme ?? "").hasPrefix("http") { art = entry.artwork?.url(width: 600, height: 600) }
          if let a = art, (a.scheme ?? "").hasPrefix("http") { s["image"] = a.absoluteString }
        }
        result(s)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(FlutterError(code: "applemusic", message: GoAppleMusic.words(for: error), details: nil))
    }
  }

  /// Plain words for what went wrong (owner, 2026-12-20: "fix the errors of
  /// Apple Music"): MusicKit's own messages read "The operation couldn't be
  /// completed (applemusic error 404)".
  static func words(for error: Error) -> String {
    let e = error as NSError
    if e.domain == "applemusic" && e.code == 404 { return "That is not available on Apple Music in this country." }
    if MusicAuthorization.currentStatus != .authorized { return "Allow Apple Music for Vesopa Go in Settings > Vesopa Go > Media & Apple Music." }
    if e.domain == NSURLErrorDomain { return "No internet connection to Apple Music. Check the Wi-Fi and try again." }
    let text = e.localizedDescription
    if text.localizedCaseInsensitiveContains("subscription") || text.localizedCaseInsensitiveContains("privacy") {
      return "This Apple ID cannot play Apple Music: check the subscription in the Music app."
    }
    return "Apple Music could not do that: \(text)"
  }
}

/// The venue's screens finding each other on the Wi-Fi by themselves (owner,
/// 2026-11-27: "use local connection to find out the TV"): Bonjour, as Google
/// TV's remote does. A TV running Kitchen or Customer display announces
/// "_vesopago._tcp" (Android NsdManager, GoNsd.kt); this browses for it and
/// hands each one's IPv4 address, port and device id to Dart
/// (lib/remote/nsd.dart). Declared in Info.plist NSBonjourServices; iOS asks
/// the Local Network question the first time. No multicast entitlement needed.
final class GoNsd: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private let channel: FlutterMethodChannel
  private var browser: NetServiceBrowser?
  private var services: [NetService] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.vesopa.go/nsd", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "discover":
        self.stop()
        let b = NetServiceBrowser()
        b.delegate = self
        self.browser = b
        b.searchForServices(ofType: "_vesopago._tcp.", inDomain: "local.")
        result(true)
      case "stop":
        self.stop()
        result(true)
      case "register", "unregister":
        // A phone or tablet does not announce itself: only TVs (Android) do.
        result(false)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func stop() {
    browser?.stop()
    browser = nil
    services.forEach { $0.stop() }
    services.removeAll()
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    services.append(service)
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    channel.invokeMethod("lost", arguments: ["service": service.name])
    services.removeAll { $0 == service }
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
    channel.invokeMethod("log", arguments: ["line": "search failed \(errorDict)"])
  }

  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    channel.invokeMethod("log", arguments: ["line": "could not resolve \(sender.name) \(errorDict)"])
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    var txt: [String: String] = [:]
    if let data = sender.txtRecordData() {
      for (k, v) in NetService.dictionary(fromTXTRecord: data) {
        txt[k] = String(data: v, encoding: .utf8) ?? ""
      }
    }
    for data in sender.addresses ?? [] {
      let host: String? = data.withUnsafeBytes { raw -> String? in
        guard let base = raw.baseAddress, raw.count >= MemoryLayout<sockaddr_in>.size else { return nil }
        let sa = base.assumingMemoryBound(to: sockaddr.self)
        guard sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
        var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return String(cString: buf)
      }
      if let host = host {
        channel.invokeMethod("found", arguments: [
          "id": txt["id"] ?? "", "name": txt["name"] ?? "", "mode": txt["mode"] ?? "",
          "host": host, "port": sender.port, "service": sender.name,
        ])
        return
      }
    }
  }
}
