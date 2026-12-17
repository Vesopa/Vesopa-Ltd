import Flutter
import FirebaseCore
import FirebaseAuth
import UIKit

/// Proving a mobile number with Firebase Authentication (2026-10-13).
///
/// The iPhone half of android/.../PhoneBridge.kt: Firebase texts the code, to
/// any country, and answers a Firebase ID token whose phone_number is the
/// proved number, which the server checks (vesopa_server/src/firebase_phone.js).
///
///   start(phone)               -> {"verification": id} once the text is sent
///   confirm(verification, code) -> idToken
///
/// Firebase is configured from the venue's Info.plist keys (VesopaFirebase*,
/// written by vesopa_loyalty/tool/make_venue_app.py from the venue's
/// GoogleService-Info.plist), so no plist file has to ride in the bundle. A
/// build without them answers "unavailable" and the app keeps the texted code
/// it has always had. Firebase checks the app with a silent push where it can
/// and with a web page otherwise; the page comes back on the
/// app-<GOOGLE_APP_ID> URL scheme the same tool adds.
final class PhoneBridge: NSObject, FlutterSceneLifeCycleDelegate {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "vesopa_loyalty/phone", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "start":
        self.start(phone: args["phone"] as? String ?? "", authDomain: args["authDomain"] as? String ?? "", result: result)
      case "confirm":
        self.confirm(
          verification: args["verification"] as? String ?? "",
          code: args["code"] as? String ?? "",
          result: result)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  /// The web page Firebase checks the app with, coming back on the
  /// app-<GOOGLE_APP_ID> URL scheme (registered with addSceneDelegate).
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    guard FirebaseApp.app() != nil else { return false }
    return URLContexts.contains { Auth.auth().canHandle($0.url) }
  }

  /*
   * FIREBASE'S SILENT PUSH, HANDED OVER BY HAND.
   *
   * Firebase proves the app is genuine with a silent push to it, or with a
   * web check page when that does not come. It finds the push by swizzling the
   * app delegate, which misses when Firebase is configured after launch and
   * the delegate is Flutter's: the check then failed or hung, and no code was
   * texted (owner, 2026-10-23: "phone OTP not working"). So the token and the
   * push are passed to it here, as Firebase's own guide does with swizzling off.
   */

  /// The APNs token, for Firebase as well as for the venue's notifications.
  static func apnsToken(_ token: Data) {
    guard FirebaseApp.app() != nil else { return }
    Auth.auth().setAPNSToken(token, type: .unknown)
  }

  /// True when the push was Firebase's own check, which is then finished with.
  static func handles(notification: [AnyHashable: Any]) -> Bool {
    guard FirebaseApp.app() != nil else { return false }
    return Auth.auth().canHandleNotification(notification)
  }

  /// The check page coming back, for a launch without scenes.
  static func handles(url: URL) -> Bool {
    guard FirebaseApp.app() != nil else { return false }
    return Auth.auth().canHandle(url)
  }

  /// Firebase, configured once from the venue's keys. False when the build has
  /// none. Called at launch too (AppDelegate), so Firebase has the APNs token
  /// and sees its silent push before the first code is asked for.
  @discardableResult
  static func configured() -> Bool {
    if FirebaseApp.app() != nil { return true }
    let info = Bundle.main.infoDictionary ?? [:]
    guard
      let appId = info["VesopaFirebaseAppID"] as? String, !appId.isEmpty,
      let sender = info["VesopaFirebaseSenderID"] as? String, !sender.isEmpty,
      let apiKey = info["VesopaFirebaseAPIKey"] as? String, !apiKey.isEmpty,
      let project = info["VesopaFirebaseProjectID"] as? String, !project.isEmpty
    else { return false }
    let options = FirebaseOptions(googleAppID: appId, gcmSenderID: sender)
    options.apiKey = apiKey
    options.projectID = project
    options.bundleID = Bundle.main.bundleIdentifier ?? ""
    FirebaseApp.configure(options: options)
    return true
  }

  private func start(phone: String, authDomain: String, result: @escaping FlutterResult) {
    guard PhoneBridge.configured() else {
      result(FlutterError(code: "unavailable", message: "Phone sign-in is not set up in this build.", details: nil))
      return
    }
    // The check page, when it is needed, on the venue's own address rather
    // than vesopa.firebaseapp.com (lib/platform/firebase_phone.dart).
    if !authDomain.isEmpty { Auth.auth().customAuthDomain = authDomain }
    PhoneAuthProvider.provider().verifyPhoneNumber(phone, uiDelegate: nil) { id, error in
      if let error {
        // Firebase's own reason, as a short reason code: there is no other
        // texting service to fall back on (owner, 2026-10-25).
        result(PhoneBridge.failure(error, step: "verifyPhoneNumber"))
      } else if let id, !id.isEmpty {
        result(["verification": id])
      } else {
        result(PhoneBridge.failed())
      }
    }
  }

  /// Proofs already made, by verification id: a second confirm of the same
  /// check (a double tap, the venue's server not answering the first time)
  /// answers the proof again instead of failing on the spent code.
  private var proofs: [String: (token: String, at: Date)] = [:]

  /// Firebase ID tokens last an hour; well inside that.
  private static let keepFor: TimeInterval = 50 * 60

  private func kept(_ verification: String) -> String? {
    guard let proof = proofs[verification] else { return nil }
    if Date().timeIntervalSince(proof.at) > PhoneBridge.keepFor {
      proofs[verification] = nil
      return nil
    }
    return proof.token
  }

  private func keep(_ verification: String, _ token: String) {
    let now = Date()
    proofs = proofs.filter { now.timeIntervalSince($0.value.at) <= PhoneBridge.keepFor }
    proofs[verification] = (token: token, at: now)
  }

  private func confirm(verification: String, code: String, result: @escaping FlutterResult) {
    guard PhoneBridge.configured(), !verification.isEmpty else {
      result(FlutterError(code: "expired", message: "That code has expired. Send a new one.", details: nil))
      return
    }
    if let token = kept(verification) {
      result(token)
      return
    }
    guard !code.isEmpty else {
      result(FlutterError(code: "wrong_code", message: "Wrong code. Check it and try again.", details: nil))
      return
    }
    let credential = PhoneAuthProvider.provider().credential(withVerificationID: verification, verificationCode: code)
    Auth.auth().signIn(with: credential) { [weak self] signedIn, error in
      if let error {
        result(PhoneBridge.failure(error, step: "signIn"))
        return
      }
      guard let user = signedIn?.user else {
        result(PhoneBridge.failed())
        return
      }
      user.getIDTokenForcingRefresh(true) { token, error in
        // Firebase is only the proof; the venue's own session signs them in.
        try? Auth.auth().signOut()
        if let token, !token.isEmpty {
          self?.keep(verification, token)
          result(token)
        } else if let error {
          result(PhoneBridge.failure(error, step: "getIDToken"))
        } else {
          result(PhoneBridge.failed())
        }
      }
    }
  }

  private static func failed() -> FlutterError {
    FlutterError(code: "failed", message: "That code did not work. Send a new one.", details: nil)
  }

  /*
   * FIREBASE'S FAILURE AS A SHORT REASON (2026-12-17), the same codes
   * PhoneBridge.kt answers (lib/platform/firebase_phone.dart PhoneReason).
   * Members were shown "could not be checked just now (error 17051)", a
   * number that tells them nothing; the number now goes to the device log
   * and the details, and Dart says what to do next.
   */
  private static func failure(_ error: Error, step: String) -> FlutterError {
    let ns = error as NSError
    NSLog("[PhoneBridge] Firebase phone check failed at %@: %@", step, ns.description)
    let detail = "\(ns.domain) \(ns.code)"
    func answer(_ reason: String, _ message: String) -> FlutterError {
      FlutterError(code: reason, message: message, details: detail)
    }
    if ns.domain == NSURLErrorDomain {
      return answer("network", "No connection. Check your signal.")
    }
    guard ns.domain == "FIRAuthErrorDomain" else {
      return FlutterError(code: "failed", message: "That code did not work. Send a new one.", details: detail)
    }
    switch AuthErrorCode(rawValue: ns.code) {
    case .invalidVerificationCode, .missingVerificationCode:
      return answer("wrong_code", "Wrong code. Check it and try again.")
    case .sessionExpired, .invalidVerificationID, .missingVerificationID:
      return answer("expired", "That code has expired. Send a new one.")
    case .tooManyRequests, .quotaExceeded:
      return answer("too_many", "Too many tries. Wait a few minutes.")
    case .invalidPhoneNumber, .missingPhoneNumber:
      return answer("bad_number", "Check the country and the number.")
    case .networkError, .webNetworkRequestFailed:
      return answer("network", "No connection. Check your signal.")
    case .webContextCancelled:
      return answer("cancelled", "The check was stopped. Try again.")
    case .operationNotAllowed, .appNotAuthorized, .missingAppToken, .notificationNotForwarded,
      .appNotVerified, .missingAppCredential, .invalidAppCredential, .invalidClientID:
      return answer("not_allowed", "Text codes are not working just now. Sign in another way below.")
    default:
      return FlutterError(code: "failed", message: "That code did not work. Send a new one.", details: detail)
    }
  }
}
