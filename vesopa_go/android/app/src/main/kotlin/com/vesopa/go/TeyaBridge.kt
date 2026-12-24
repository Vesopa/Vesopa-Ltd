package com.vesopa.go

import android.os.Handler
import android.os.Looper
import com.teya.sdkutilities.Logger
import com.teya.unifiedepossdk.PaymentStateDetails
import com.teya.unifiedepossdk.PaymentStateSubscription
import com.teya.unifiedepossdk.RefundResultDetails
import com.teya.unifiedepossdk.RefundResultSubscription
import com.teya.unifiedepossdk.TeyaPosLinkSDK
import com.teya.unifiedepossdk.models.GatewayPaymentId
import com.teya.unifiedepossdk.poslink.PosLinkSDK
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Teya card machines through Teya's official Unified ePOS SDK (POSLink),
 * owner 2026-12-17. Go and the Teya machine are separate devices; with
 * Vesopa's pairing credentials (sent by the back office, /api/till/teya/config
 * `sdk`), [PosLinkSDK.setup] shows a pairing code the merchant types on the
 * machine (Menu, POS integrations, Integrated mode, Enter pairing code).
 *
 * Names follow Teya's published API (com.teya.epos:unified-sdk 1.10.0); the
 * Swift bridge (ios/Runner/TeyaBridge.swift) answers the same calls, so the
 * Dart side (lib/payments/teya_sdk_mobile.dart) is one for both.
 *
 *   com.vesopa.go/teya         init, setup, link, pay, cancel, resubscribe, refund, unpair
 *   com.vesopa.go/teya/events  every payment state, as a map, while Go listens
 */
class TeyaBridge(messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private var sdk: PosLinkSDK? = null
    private var key: String? = null
    private var sink: EventChannel.EventSink? = null
    private val payments = HashMap<String, PaymentStateSubscription>()
    private val logs = ArrayDeque<String>()

    private val logger = object : Logger {
        override fun d(message: String) = keep("D", message)
        override fun i(message: String) = keep("I", message)
        override fun w(message: String) = keep("W", message)
        override fun e(message: String) = keep("E", message)
    }

    /**
     * Teya's SDK logs its requests whole, with Vesopa's client secret and the
     * tokens it is given (seen 2026-12-23): never kept, as staff can read this
     * log. The same words are hidden on iPhone (TeyaBridge.swift).
     */
    private val secrets = Regex(
        "((?:client_secret|access_token|refresh_token|id_token)\"?\\s*[=:]\\s*\"?|Authorization:\\s*(?:Bearer|Basic)?\\s*)[^\\s\"&,}]+",
        RegexOption.IGNORE_CASE,
    )

    private fun keep(level: String, message: String) {
        val safe = secrets.replace(message, "$1****")
        synchronized(logs) {
            logs.addLast("$level $safe")
            while (logs.size > 300) logs.removeFirst()
        }
    }

    init {
        MethodChannel(messenger, "com.vesopa.go/teya").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "init" -> {
                        val id = call.argument<String>("clientId") ?: ""
                        val secret = call.argument<String>("clientSecret") ?: ""
                        val production = call.argument<Boolean>("production") ?: false
                        val instance = call.argument<String>("eposInstanceId")
                        val k = "$id|$production|$instance"
                        if (id.isEmpty() || secret.isEmpty()) {
                            result.error("config", "No Teya app credentials from the back office.", null)
                        } else {
                            if (sdk == null || key != k) {
                                sdk = TeyaPosLinkSDK(
                                    authConfig = PosLinkSDK.AuthConfig.Managed(clientId = id, clientSecret = secret),
                                    isProductionEnv = production,
                                    eposInstanceId = instance,
                                    logger = logger,
                                )
                                key = k
                            }
                            result.success(link())
                        }
                    }
                    "link" -> result.success(link())
                    "setup" -> {
                        val s = sdk ?: return@setMethodCallHandler result.error("init", "Teya is not started.", null)
                        var answered = false
                        s.setup(
                            onFailure = { failure ->
                                main.post {
                                    if (!answered) {
                                        answered = true
                                        result.success(mapOf(
                                            "ok" to false,
                                            "reason" to failure.reason.name,
                                            "message" to failure.debugErrorMessage,
                                        ))
                                    }
                                }
                            },
                            onSuccess = {
                                main.post {
                                    if (!answered) {
                                        answered = true
                                        result.success(mapOf("ok" to true, "link" to link()))
                                    }
                                }
                            },
                        )
                    }
                    "pay" -> {
                        val s = sdk ?: return@setMethodCallHandler result.error("init", "Teya is not started.", null)
                        val id = call.argument<String>("transactionId") ?: ""
                        val amount = (call.argument<Number>("amount") ?: 0).toInt()
                        val tip = call.argument<Number>("tip")?.toInt()
                        val currency = call.argument<String>("currency") ?: "GBP"
                        val sub = s.transactionsApi.makePayment(
                            transactionId = id,
                            amount = amount,
                            currency = currency,
                            tip = tip,
                        )
                        follow(id, sub)
                        result.success(stateMap(sub.currentState))
                    }
                    "resubscribe" -> {
                        val s = sdk ?: return@setMethodCallHandler result.error("init", "Teya is not started.", null)
                        val id = call.argument<String>("transactionId") ?: ""
                        s.transactionsApi.subscribeToPayment(
                            transactionId = id,
                            onSuccess = { sub ->
                                main.post {
                                    follow(id, sub)
                                    result.success(stateMap(sub.currentState))
                                }
                            },
                            onFailure = { failure ->
                                main.post { result.success(mapOf("ok" to false, "message" to failure.toString())) }
                            },
                        )
                    }
                    "cancel" -> {
                        val id = call.argument<String>("transactionId") ?: ""
                        val sub = payments[id] ?: return@setMethodCallHandler result.success(mapOf("result" to "PaymentNotYetCreated"))
                        sub.cancelPayment { info ->
                            main.post {
                                result.success(mapOf("result" to info.result.name, "message" to info.debugErrorMessage))
                            }
                        }
                    }
                    "refund" -> {
                        val s = sdk ?: return@setMethodCallHandler result.error("init", "Teya is not started.", null)
                        val paymentId = call.argument<String>("paymentId") ?: ""
                        val amount = (call.argument<Number>("amount") ?: 0).toInt()
                        val currency = call.argument<String>("currency") ?: "GBP"
                        val sub = s.transactionsApi.refundPayment(
                            paymentId = GatewayPaymentId(paymentId),
                            amount = amount,
                            currency = currency,
                        )
                        sub.subscribe(object : RefundResultSubscription.RefundResultListener {
                            override fun onRefundResult(refundResult: RefundResultDetails) {
                                main.post {
                                    result.success(mapOf(
                                        "result" to refundResult.result.name,
                                        "refundId" to refundResult.gatewayRefundId?.id,
                                        "message" to refundResult.debugErrorMessage,
                                    ))
                                }
                            }
                        })
                    }
                    "unpair" -> {
                        sdk?.clearDeviceLink()
                        result.success(true)
                    }
                    "logs" -> result.success(synchronized(logs) { logs.joinToString("\n") })
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("teya", e.message ?: e.toString(), null)
            }
        }
        EventChannel(messenger, "com.vesopa.go/teya/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sink = events
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
    }

    private fun link(): Map<String, Any?>? {
        val s = sdk ?: return null
        val store = s.linkedStore
        val terminal = s.linkedTerminal
        if (store == null && terminal == null) return null
        return mapOf(
            "store" to store?.let { mapOf("id" to it.id, "name" to it.name) },
            "terminal" to terminal?.let { mapOf("id" to it.id, "name" to it.name, "serialNumber" to it.serialNumber) },
        )
    }

    private fun follow(id: String, sub: PaymentStateSubscription) {
        payments[id] = sub
        sub.subscribe(object : PaymentStateSubscription.PaymentStateChangeListener {
            override fun onPaymentStateChanged(state: PaymentStateDetails) {
                main.post {
                    sink?.success(stateMap(state))
                    if (state.isFinal) {
                        sub.unsubscribe(this)
                        payments.remove(id)
                    }
                }
            }
        })
    }

    private fun stateMap(state: PaymentStateDetails): Map<String, Any?> {
        val m = state.metadata
        return mapOf(
            "transactionId" to state.eposTransactionId,
            "state" to state.state.name,
            "inProgress" to state.inProgressState?.name,
            "reason" to state.reason?.name,
            "final" to state.isFinal,
            "amount" to state.amount,
            "tip" to state.tip,
            "currency" to state.currency,
            "gatewayPaymentId" to state.gatewayPaymentId?.id,
            "receiptText" to m?.receiptText,
            "last4" to m?.card?.last4,
            "brand" to m?.card?.brand?.name,
            "authCode" to m?.authorisationCode,
            "terminalId" to m?.terminalId,
            "debug" to state.debugErrorMessage,
        )
    }
}
