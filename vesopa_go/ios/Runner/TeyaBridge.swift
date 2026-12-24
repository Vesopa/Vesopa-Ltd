import Flutter
import TeyaUnifiedEposSDK
import UIKit

/// Teya card machines through Teya's official Unified ePOS SDK (POSLink),
/// owner 2026-12-17. The same calls as the Android bridge (TeyaBridge.kt), so
/// lib/payments/teya_sdk_mobile.dart is one for both. With Vesopa's pairing
/// credentials (from the back office, /api/till/teya/config `sdk`), setup
/// shows a pairing code the merchant types on the card machine (Menu, POS
/// integrations, Integrated mode, Enter pairing code).
///
/// Names are the SDK's own Swift names (TeyaUnifiedEposSDK 1.10.0 header):
/// TeyaPosLinkSDKKt.initialize, PosLinkSDK.setup(onFailure:onSuccess:),
/// transactionsApi.makePayment(transactionId:amount:currency:tip:purchaseData:tabContext:),
/// TeyaPaymentStateSubscription.subscribe(listener:) / cancelPayment(onResult:),
/// transactionsApi.refundPayment(paymentId:amount:currency:allocatedLineItems:)
/// and subscribe(refundListener:), clearDeviceLink().
final class TeyaBridge: NSObject, FlutterStreamHandler {
  private let channel: FlutterMethodChannel
  private let events: FlutterEventChannel
  private var sink: FlutterEventSink?
  private var sdk: PosLinkSDK?
  private var key: String?
  private var payments: [String: TeyaPaymentStateSubscription] = [:]
  private var listeners: [String: PaymentListener] = [:]
  private var refunds: [RefundListener] = []
  private let logger = TeyaLog()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.vesopa.go/teya", binaryMessenger: messenger)
    events = FlutterEventChannel(name: "com.vesopa.go/teya/events", binaryMessenger: messenger)
    super.init()
    events.setStreamHandler(self)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    sink = eventSink
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "init":
      let id = args["clientId"] as? String ?? ""
      let secret = args["clientSecret"] as? String ?? ""
      let production = args["production"] as? Bool ?? false
      let instance = args["eposInstanceId"] as? String
      if id.isEmpty || secret.isEmpty {
        result(FlutterError(code: "config", message: "No Teya app credentials from the back office.", details: nil))
        return
      }
      let k = "\(id)|\(production)|\(instance ?? "")"
      if sdk == nil || key != k {
        sdk = TeyaPosLinkSDKKt.initialize(
          authConfig: PosLinkSDKAuthConfigManaged(clientId: id, clientSecret: secret),
          isProductionEnv: production,
          eposInstanceId: instance,
          logger: logger
        )
        key = k
      }
      result(link())
    case "link":
      result(link())
    case "setup":
      guard let s = sdk else { return notStarted(result) }
      var answered = false
      s.setup(
        onFailure: { failure in
          DispatchQueue.main.async {
            guard !answered else { return }
            answered = true
            result(["ok": false, "reason": failure.reason.name, "message": failure.debugErrorMessage as Any])
          }
        },
        onSuccess: { [weak self] in
          DispatchQueue.main.async {
            guard !answered else { return }
            answered = true
            result(["ok": true, "link": self?.link() as Any])
          }
        }
      )
    case "pay":
      guard let s = sdk else { return notStarted(result) }
      let id = args["transactionId"] as? String ?? ""
      let amount = (args["amount"] as? NSNumber)?.int32Value ?? 0
      let tip = (args["tip"] as? NSNumber).map { KotlinInt(int: $0.int32Value) }
      let currency = args["currency"] as? String ?? "GBP"
      let sub = s.transactionsApi.makePayment(
        transactionId: id, amount: amount, currency: currency, tip: tip, purchaseData: nil, tabContext: nil)
      follow(id, sub)
      result(TeyaBridge.stateMap(sub.currentState))
    case "resubscribe":
      guard let s = sdk else { return notStarted(result) }
      let id = args["transactionId"] as? String ?? ""
      s.transactionsApi.subscribeToPayment(
        transactionId: id,
        onSuccess: { [weak self] sub in
          DispatchQueue.main.async {
            self?.follow(id, sub)
            result(TeyaBridge.stateMap(sub.currentState))
          }
        },
        onFailure: { failure in
          DispatchQueue.main.async { result(["ok": false, "message": failure.description]) }
        }
      )
    case "cancel":
      let id = args["transactionId"] as? String ?? ""
      guard let sub = payments[id] else { return result(["result": "PaymentNotYetCreated"]) }
      sub.cancelPayment { info in
        DispatchQueue.main.async {
          result(["result": info.result.name, "message": info.debugErrorMessage as Any])
        }
      }
    case "refund":
      guard let s = sdk else { return notStarted(result) }
      let paymentId = args["paymentId"] as? String ?? ""
      let amount = (args["amount"] as? NSNumber)?.int32Value ?? 0
      let currency = args["currency"] as? String ?? "GBP"
      let sub = s.transactionsApi.refundPayment(
        paymentId: TeyaGatewayPaymentId(id: paymentId), amount: amount, currency: currency, allocatedLineItems: nil)
      let listener = RefundListener()
      listener.done = { [weak self, weak listener] details in
        DispatchQueue.main.async {
          result([
            "result": details.result.name,
            "refundId": details.gatewayRefundId?.id as Any,
            "message": details.debugErrorMessage as Any,
          ])
          self?.refunds.removeAll { $0 === listener }
        }
      }
      refunds.append(listener)
      sub.subscribe(refundListener: listener)
    case "unpair":
      sdk?.clearDeviceLink()
      result(true)
    case "logs":
      result(logger.text())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func notStarted(_ result: FlutterResult) {
    result(FlutterError(code: "init", message: "Teya is not started.", details: nil))
  }

  private func link() -> [String: Any]? {
    guard let s = sdk else { return nil }
    let store = s.linkedStore
    let terminal = s.linkedTerminal
    if store == nil && terminal == nil { return nil }
    var out: [String: Any] = [:]
    if let st = store { out["store"] = ["id": st.id, "name": st.name] }
    if let t = terminal { out["terminal"] = ["id": t.id, "name": t.name, "serialNumber": t.serialNumber] }
    return out
  }

  private func follow(_ id: String, _ sub: TeyaPaymentStateSubscription) {
    payments[id] = sub
    let listener = PaymentListener()
    listener.changed = { [weak self, weak listener] state in
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.sink?(TeyaBridge.stateMap(state))
        if state.isFinal {
          if let l = listener { sub.unsubscribe(listener: l) }
          self.payments.removeValue(forKey: id)
          self.listeners.removeValue(forKey: id)
        }
      }
    }
    listeners[id] = listener
    _ = sub.subscribe(listener: listener)
  }

  static func stateMap(_ state: TeyaPaymentStateDetails) -> [String: Any] {
    let m = state.metadata
    return [
      "transactionId": state.eposTransactionId,
      "state": state.state.name,
      "inProgress": state.inProgressState?.name as Any,
      "reason": state.reason?.name as Any,
      "final": state.isFinal,
      "amount": state.amount,
      "tip": state.tip?.int32Value as Any,
      "currency": state.currency,
      "gatewayPaymentId": state.gatewayPaymentId?.id as Any,
      "receiptText": m?.receiptText as Any,
      "last4": m?.card?.last4 as Any,
      "brand": m?.card?.brand.name as Any,
      "authCode": m?.authorisationCode as Any,
      "terminalId": m?.terminalId as Any,
      "debug": state.debugErrorMessage as Any,
    ]
  }
}

private final class PaymentListener: NSObject, TeyaPaymentStateChangeListener {
  var changed: ((TeyaPaymentStateDetails) -> Void)?
  func onPaymentStateChanged(state: TeyaPaymentStateDetails) { changed?(state) }
}

private final class RefundListener: NSObject, TeyaRefundResultListener {
  var done: ((TeyaRefundResultDetails) -> Void)?
  func onRefundResult(refundResult: TeyaRefundResultDetails) { done?(refundResult) }
}

/// Teya's own log lines, kept for "Teya logs" in Settings (the last 300).
private final class TeyaLog: NSObject, TeyaSDKLogger {
  private var lines: [String] = []
  private let lock = NSLock()

  /// Teya's SDK logs its requests whole, with Vesopa's client secret and the
  /// tokens it is given (seen 2026-12-23): never kept, as staff can read this
  /// log. The same words are hidden on Android (TeyaBridge.kt).
  private static let secrets = try? NSRegularExpression(
    pattern: "((?:client_secret|access_token|refresh_token|id_token)\"?\\s*[=:]\\s*\"?|Authorization:\\s*(?:Bearer|Basic)?\\s*)[^\\s\"&,}]+",
    options: [.caseInsensitive])

  private static func hide(_ message: String) -> String {
    guard let r = secrets else { return "(not kept)" }
    return r.stringByReplacingMatches(
      in: message, range: NSRange(message.startIndex..., in: message), withTemplate: "$1****")
  }

  private func keep(_ level: String, _ message: String) {
    let safe = TeyaLog.hide(message)
    lock.lock()
    lines.append("\(level) \(safe)")
    if lines.count > 300 { lines.removeFirst(lines.count - 300) }
    lock.unlock()
  }

  func text() -> String {
    lock.lock()
    defer { lock.unlock() }
    return lines.joined(separator: "\n")
  }

  func d(message: String) { keep("D", message) }
  func i(message: String) { keep("I", message) }
  func w(message: String) { keep("W", message) }
  func e(message: String) { keep("E", message) }
}
