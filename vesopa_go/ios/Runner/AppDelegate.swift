import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import MusicKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var nsd: GoNsd?
  private var castFind: GoNsd?
  private var teya: TeyaBridge?
  private var appleMusic: AnyObject?
  private var audioRoute: GoAudioRoute?
  private var deviceInfo: FlutterMethodChannel?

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
      castFind = GoNsd(messenger: registrar.messenger(), channelName: "com.vesopa.go/castfind", type: "_googlecast._tcp.")
    }
    // Teya card machines through Teya's own SDK, pairing code (TeyaBridge.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TeyaBridge") {
      teya = TeyaBridge(messenger: registrar.messenger())
    }
    // Which iPhone or iPad this is, for the card payments log
    // (lib/payments/stripe_tap.dart); Android answers the same on this channel.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GoDeviceInfo") {
      let channel = FlutterMethodChannel(name: "com.vesopa.go/device", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "deviceInfo" else { return result(FlutterMethodNotImplemented) }
        var sys = utsname()
        uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { raw in
          String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        result(["model": model, "sdk": UIDevice.current.systemVersion])
      }
      deviceInfo = channel
    }
    // Vesopa Play: this device's speaker (AirPlay, Bluetooth) and volume (GoAudioRoute below).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GoAudioRoute") {
      audioRoute = GoAudioRoute(messenger: registrar.messenger())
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
    // MPMusicPlayerController's errors while playing (owner, 2026-12-20: "error
    // code showing while playing"), in words; the code stays, for support.
    let code = "(\(e.domain) \(e.code))"
    if e.domain == MPErrorDomain {
      switch MPError.Code(rawValue: e.code) {
      case .permissionDenied: return "Allow Apple Music for Vesopa Go in Settings > Vesopa Go > Media & Apple Music. \(code)"
      case .cloudServiceCapabilityMissing: return "This Apple ID has no Apple Music subscription on this device. Open the Music app and sign in. \(code)"
      case .networkConnectionFailed, .requestTimedOut: return "Apple Music could not be reached. Check the Wi-Fi and press play again. \(code)"
      case .notFound, .notSupported: return "That is not available to play on Apple Music here. Choose another. \(code)"
      case .cancelled: return "Another song was chosen before this one started. \(code)"
      default: break
      }
    }
    if e.domain == "MPMusicPlayerControllerErrorDomain" {
      return "Apple Music could not start that song. Press play again, or choose another. \(code)"
    }
    if e.domain == "ICError" || e.domain == "SSErrorDomain" {
      return "Apple Music could not check the subscription just now. Open the Music app once, then try again. \(code)"
    }
    return "Apple Music could not do that: \(text) \(code)"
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

  private let type: String

  /// [type] "_googlecast._tcp." finds Google TVs and Chromecasts
  /// (lib/play/cast.dart, 2026-12-20) on its own channel.
  init(messenger: FlutterBinaryMessenger, channelName: String = "com.vesopa.go/nsd", type: String = "_vesopago._tcp.") {
    channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    self.type = type
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "discover":
        self.stop()
        let b = NetServiceBrowser()
        b.delegate = self
        self.browser = b
        b.searchForServices(ofType: self.type, inDomain: "local.")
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
          "host": host, "port": sender.port, "service": sender.name, "txt": txt,
        ])
        return
      }
    }
  }
}


/// Where this iPhone or iPad plays (owner, 2026-12-20: "speaker connection ...
/// Bluetooth speaker can be shown ... sound control"): Apple's own speaker
/// picker (AirPlay and paired Bluetooth speakers; Apple lets no app pair or
/// list Bluetooth speakers itself), the speaker in use, and the volume.
/// Dart side: lib/play/audio_route.dart.
final class GoAudioRoute {
  private let channel: FlutterMethodChannel
  private var picker: AVRoutePickerView?
  private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.vesopa.go/audioroute", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async { self?.handle(call, result) }
    }
  }

  private var window: UIWindow? {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let session = AVAudioSession.sharedInstance()
    switch call.method {
    case "pick":
      guard let window = window else { result(false); return }
      let p = picker ?? AVRoutePickerView(frame: CGRect(x: -100, y: -100, width: 44, height: 44))
      p.prioritizesVideoDevices = false
      if p.superview == nil { window.addSubview(p) }
      picker = p
      // The picker opens from its own button: press it.
      if let button = p.subviews.compactMap({ $0 as? UIButton }).first {
        button.sendActions(for: .touchUpInside)
        result(true)
      } else {
        result(false)
      }
    case "route":
      let out = session.currentRoute.outputs.first
      let kind: String
      switch out?.portType {
      case .some(.bluetoothA2DP), .some(.bluetoothLE), .some(.bluetoothHFP): kind = "bluetooth"
      case .some(.airPlay): kind = "airplay"
      case .some(.headphones), .some(.usbAudio), .some(.carAudio): kind = "wired"
      default: kind = "device"
      }
      result(["name": out?.portName ?? "", "kind": kind, "volume": Double(session.outputVolume)])
    case "setVolume":
      let v = Float((call.arguments as? [String: Any])?["volume"] as? Double ?? 0.5)
      if volumeView.superview == nil { window?.addSubview(volumeView) }
      // Apple's way for an app to change the volume: its own volume view's slider.
      if let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first {
        slider.setValue(max(0, min(1, v)), animated: false)
        slider.sendActions(for: .valueChanged)
        result(true)
      } else {
        result(false)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
