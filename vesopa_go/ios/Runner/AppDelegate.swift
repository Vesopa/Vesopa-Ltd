import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import MusicKit
import UIKit

private let silentPush = #selector(
  UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:))

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var nsd: GoNsd?
  private var castFind: GoNsd?
  private var teya: TeyaBridge?
  private var appleMusic: AnyObject?
  private var audioRoute: GoAudioRoute?
  private var spotifySignIn: SpotifySignIn?
  private var tapToPayIntro: TapToPayIntro?
  private var deviceInfo: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // The live boxes' tokens, also when iOS wakes Go with nothing on screen
    // because a box has just started (LiveBridge.swift).
    LiveBridge.shared.watch()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Flutter says it takes no push while it has no plugins, as when iOS wakes the
  /// app with no Flutter in it. The one below is taken then too.
  override func responds(to selector: Selector!) -> Bool {
    selector == silentPush || super.responds(to: selector)
  }

  /// The server has started a box and heard nothing of it (go_live.js): a silent
  /// push that asks what stands on the Lock Screen. Every other is Flutter's.
  override func application(
    _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard userInfo["kind"] as? String == "live.tokens" else {
      // With no plugin to take it, nobody would say it was done.
      guard super.responds(to: silentPush) else { return completionHandler(.noData) }
      return super.application(application, didReceiveRemoteNotification: userInfo, fetchCompletionHandler: completionHandler)
    }
    Task { @MainActor in
      await LiveBridge.shared.again()
      completionHandler(.newData)
    }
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
    // Vesopa Play: the Spotify app connects the venue's account (SpotifySignIn.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SpotifySignIn") {
      spotifySignIn = SpotifySignIn(messenger: registrar.messenger())
    }
    // Apple's own introduction to Tap to Pay on iPhone (TapToPayIntro.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TapToPayIntro") {
      tapToPayIntro = TapToPayIntro(messenger: registrar.messenger())
    }
    // The live boxes for orders and TVs: their tokens go to Dart (LiveBridge.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LiveBridge") {
      LiveBridge.shared.attach(messenger: registrar.messenger())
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
        // Connected on another device: iOS still asks once on this one.
        if MusicAuthorization.currentStatus == .notDetermined { _ = await MusicAuthorization.request() }
        let start = (args["startAt"] as? Int) ?? 0
        try await fill(player, type: type, id: id, libraryId: args["libraryId"] as? String,
                       songs: args["songs"] as? [[String: Any]] ?? [], start: start)
        try await player.play()
        result(nil)
      case "tracks":
        // The songs of a library playlist or album, to choose where to start.
        guard let id = args["libraryId"] as? String, let type = args["type"] as? String else {
          result(FlutterError(code: "args", message: "libraryId and type", details: nil)); return
        }
        let rows = try await libraryRows(type: type, id: id)
        result(rows.map { GoAppleMusic.view(of: $0) })
      case "recent":
        // Albums and playlists played last on this account (radio stations are
        // left out: they are not in the library or the catalogue as a list).
        let rows = try await fetch("/v1/me/recent/played", ["limit": "10"])
        result(rows.map { GoAppleMusic.view(of: $0) }.filter { ["albums", "playlists"].contains($0["type"] as? String ?? "") })
      case "queue":
        // What comes after the song that plays, as far as MusicKit has it.
        var after = false
        var next: [[String: Any]] = []
        let current = player.queue.currentEntry
        for entry in player.queue.entries {
          if after && next.count < 20 { next.append(["name": entry.title, "artist": entry.subtitle ?? ""]) }
          if entry.id == current?.id { after = true }
        }
        result(next)
      case "shuffle":
        player.state.shuffleMode = (args["on"] as? Bool ?? false) ? MusicPlayer.ShuffleMode.songs : MusicPlayer.ShuffleMode.off
        result(nil)
      case "repeat":
        // Spelled in full: a bare .none would be Optional's nil, not "no repeat".
        switch args["mode"] as? String ?? "off" {
        case "track": player.state.repeatMode = MusicPlayer.RepeatMode.one
        case "context": player.state.repeatMode = MusicPlayer.RepeatMode.all
        default: player.state.repeatMode = MusicPlayer.RepeatMode.none
        }
        result(nil)
      case "stop":
        player.stop()
        player.queue = []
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
          "shuffle": player.state.shuffleMode == MusicPlayer.ShuffleMode.songs,
        ]
        if player.state.repeatMode == MusicPlayer.RepeatMode.one {
          s["repeat"] = "track"
        } else if player.state.repeatMode == MusicPlayer.RepeatMode.all {
          s["repeat"] = "context"
        } else {
          s["repeat"] = "off"
        }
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
          if case .musicVideo(let video) = entry.item {
            s["duration"] = video.duration ?? 0
            s["link"] = video.url?.absoluteString ?? ""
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

  // ---- What plays ------------------------------------------------------------
  //
  // Two kinds of id (owner, 2026-12-23: "MusicDataRequest.Error error 1" on the
  // playlist Favorite Songs). Apple's catalogue ids ("1440…", "pl.…") are what
  // MusicCatalogResourceRequest finds. Things that are only in the person's
  // library have ids of their own ("p.…" a playlist, "l.…" an album, "i.…" a
  // song) which the catalogue refuses. The back office gives the catalogue id
  // in "id" when Apple has one, and the library's always in "libraryId".
  // iOS 15 has no library request in MusicKit, so the library is read through
  // Apple Music API with MusicDataRequest, which signs in by itself.

  /// The most songs of one playlist that are queued: five pages.
  private static let mostSongs = 500

  private static func inLibrary(_ id: String) -> Bool {
    return id.hasPrefix("p.") || id.hasPrefix("l.") || id.hasPrefix("i.")
  }

  @MainActor
  private func fill(_ player: ApplicationMusicPlayer, type: String, id: String, libraryId: String?, songs: [[String: Any]], start: Int) async throws {
    let library = libraryId ?? (GoAppleMusic.inLibrary(id) ? id : nil)
    if !songs.isEmpty {
      // Songs from a list: the one tapped, and the rest after it.
      let rows = try await songRows(songs)
      let found = try await tracks(from: rows)
      try queue(player, found, start: start)
      return
    }
    if !GoAppleMusic.inLibrary(id) && start == 0 {
      do {
        try await fillFromCatalogue(player, type: type, id: MusicItemID(id))
        return
      } catch {
        // Gone from the catalogue, or not sold in this country: the library's
        // own copy may still play.
        if library == nil { throw error }
      }
    }
    guard let own = library else { throw NSError(domain: "applemusic", code: 404) }
    let rows: [[String: Any]]
    if type == "songs" {
      rows = try await songRows([["id": id, "libraryId": own]])
    } else {
      rows = try await libraryRows(type: type, id: own)
    }
    if rows.isEmpty { throw NSError(domain: "applemusic", code: 204) }
    let found = try await tracks(from: rows)
    try queue(player, found, start: start)
  }

  @MainActor
  private func fillFromCatalogue(_ player: ApplicationMusicPlayer, type: String, id: MusicItemID) async throws {
    switch type {
    case "albums":
      let r = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: id).response()
      guard let album = r.items.first else { throw NSError(domain: "applemusic", code: 404) }
      player.queue = [album]
    case "playlists":
      let r = try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: id).response()
      guard let playlist = r.items.first else { throw NSError(domain: "applemusic", code: 404) }
      player.queue = [playlist]
    default:
      let r = try await MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: id).response()
      guard let song = r.items.first else { throw NSError(domain: "applemusic", code: 404) }
      player.queue = [song]
    }
  }

  /// [start] counts the rows shown; one that cannot play is passed over.
  @MainActor
  private func queue(_ player: ApplicationMusicPlayer, _ found: [(row: Int, track: Track)], start: Int) throws {
    guard let first = found.first else { throw NSError(domain: "applemusic", code: 404) }
    let from = found.first(where: { $0.row >= start }) ?? first
    let list = found.map { $0.track }
    player.queue = ApplicationMusicPlayer.Queue(for: list, startingAt: from.track)
  }

  /// One GET of Apple Music API, and its "data".
  @MainActor
  private func fetch(_ path: String, _ query: [String: String]) async throws -> [[String: Any]] {
    var address = URLComponents()
    address.scheme = "https"
    address.host = "api.music.apple.com"
    address.path = path
    address.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
    guard let url = address.url else { throw NSError(domain: "applemusic", code: 404) }
    let answer = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
    let json = try JSONSerialization.jsonObject(with: answer.data) as? [String: Any]
    return json?["data"] as? [[String: Any]] ?? []
  }

  /// The songs of a library playlist or album, a hundred at a time.
  @MainActor
  private func libraryRows(type: String, id: String) async throws -> [[String: Any]] {
    let kind = type == "albums" ? "albums" : "playlists"
    let page = 100
    var rows: [[String: Any]] = []
    while rows.count < GoAppleMusic.mostSongs {
      var more: [[String: Any]] = []
      do {
        more = try await fetch("/v1/me/library/\(kind)/\(id)/tracks", ["limit": "\(page)", "offset": "\(rows.count)"])
      } catch let e as MusicDataRequest.Error where e.status == 404 {
        // Apple answers 404, not an empty list, for a playlist with no songs
        // and for a page after the last.
        break
      }
      rows += more
      if more.count < page { break }
    }
    return rows
  }

  /// Songs named by their ids: the library's own rows where there is one.
  @MainActor
  private func songRows(_ songs: [[String: Any]]) async throws -> [[String: Any]] {
    let wanted = songs.prefix(100)
    let own = wanted.compactMap { $0["libraryId"] as? String }
    var byId: [String: [String: Any]] = [:]
    for i in stride(from: 0, to: own.count, by: 25) {
      let ids = own[i..<min(i + 25, own.count)].joined(separator: ",")
      let found = (try? await fetch("/v1/me/library/songs", ["ids": ids])) ?? []
      for row in found { if let id = row["id"] as? String { byId[id] = row } }
    }
    return wanted.map { (song: [String: Any]) -> [String: Any] in
      if let id = song["libraryId"] as? String, let row = byId[id] { return row }
      return ["id": song["id"] as? String ?? "", "type": "songs"]
    }
  }

  /// What each row plays: the catalogue's song where Apple has one (it always
  /// streams), else the library's own (an upload, a bought song). Rows with
  /// neither are left out.
  @MainActor
  private func tracks(from rows: [[String: Any]]) async throws -> [(row: Int, track: Track)] {
    let ids = rows.map { GoAppleMusic.catalogueId(of: $0) }
    var catalogue: [String: Song] = [:]
    let known = ids.compactMap { $0 }
    for i in stride(from: 0, to: known.count, by: 100) {
      let some = known[i..<min(i + 100, known.count)].map { MusicItemID($0) }
      let r = try? await MusicCatalogResourceRequest<Song>(matching: \.id, memberOf: some).response()
      if let r = r { for song in r.items { catalogue[song.id.rawValue] = song } }
    }
    var out: [(row: Int, track: Track)] = []
    for (i, row) in rows.enumerated() {
      if let id = ids[i], let song = catalogue[id], song.playParameters != nil {
        out.append((row: i, track: Track.song(song)))
      } else if let own = GoAppleMusic.track(from: row), own.playParameters != nil {
        out.append((row: i, track: own))
      }
    }
    return out
  }

  private static func catalogueId(of row: [String: Any]) -> String? {
    let attributes = row["attributes"] as? [String: Any]
    let play = attributes?["playParams"] as? [String: Any]
    if let id = play?["catalogId"] as? String, !id.isEmpty { return id }
    if let id = play?["globalId"] as? String, !id.isEmpty { return id }
    if row["type"] as? String == "songs", let id = row["id"] as? String, !id.isEmpty, !inLibrary(id) { return id }
    return nil
  }

  /// One library row as MusicKit's own item, decoded by itself so that one it
  /// does not know leaves the others alone.
  private static func track(from row: [String: Any]) -> Track? {
    guard let data = try? JSONSerialization.data(withJSONObject: ["data": [row]]) else { return nil }
    if let t = try? JSONDecoder().decode(MusicItemCollection<Track>.self, from: data).first { return t }
    if let s = try? JSONDecoder().decode(MusicItemCollection<Song>.self, from: data).first { return Track.song(s) }
    return nil
  }

  /// A row as Dart lists it.
  private static func view(of row: [String: Any]) -> [String: Any] {
    let a = row["attributes"] as? [String: Any] ?? [:]
    let art = a["artwork"] as? [String: Any]
    let image = (art?["url"] as? String ?? "")
      .replacingOccurrences(of: "{w}", with: "600").replacingOccurrences(of: "{h}", with: "600")
      .replacingOccurrences(of: "{c}", with: "bb").replacingOccurrences(of: "{f}", with: "jpg")
    let own = row["id"] as? String ?? ""
    let type = row["type"] as? String ?? "songs"
    // A catalogue row carries its id itself, whatever its kind.
    var v: [String: Any] = [
      "id": catalogueId(of: row) ?? own,
      "type": type.replacingOccurrences(of: "library-", with: ""),
      "name": a["name"] as? String ?? "",
      "artist": a["artistName"] as? String ?? "",
      "image": image,
    ]
    if type.hasPrefix("library-") { v["library_id"] = own }
    return v
  }

  /// Plain words for what went wrong (owner, 2026-12-20: "fix the errors of
  /// Apple Music"): MusicKit's own messages read "The operation couldn't be
  /// completed (applemusic error 404)".
  static func words(for error: Error) -> String {
    let e = error as NSError
    if e.domain == "applemusic" && e.code == 404 { return "That is not available on Apple Music in this country." }
    if e.domain == "applemusic" && e.code == 204 { return "There are no songs in it yet." }
    if MusicAuthorization.currentStatus != .authorized { return "Allow Apple Music for Vesopa Go in Settings > Vesopa Go > Media & Apple Music." }
    if e.domain == NSURLErrorDomain { return "No internet connection to Apple Music. Check the Wi-Fi and try again." }
    // Apple Music API's own answer; as an NSError it is only ever "error 1".
    if let api = error as? MusicDataRequest.Error {
      switch api.status {
      case 401, 403: return "Apple Music asks for the account again. Open Vesopa Play settings and connect Apple Music."
      case 404: return "Apple Music cannot find that any more. Choose another."
      case 429: return "Apple Music is busy just now. Try again in a minute."
      case 500...599: return "Apple Music did not answer properly just now. Try again in a moment."
      default: return "Apple Music would not play that. Choose another. (\(api.status) \(api.code))"
      }
    }
    if let token = error as? MusicTokenRequestError {
      switch token {
      case .userNotSignedIn: return "No Apple account is signed in on this device. Sign in in the Music app, then try again."
      case .permissionDenied: return "Allow Apple Music for Vesopa Go in Settings > Vesopa Go > Media & Apple Music."
      case .privacyAcknowledgementRequired: return "Open the Music app once and accept Apple's notice, then try again."
      default: return "Apple Music could not check the account just now. Open the Music app once, then try again."
      }
    }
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
