package com.vesopa.go

import com.vesopa.go.smarttap.SmartTapSession
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Google Wallet Smart Tap, the reader's side (smarttap/SmartTapSession.java),
 * for lib/nfc/smart_tap.dart. Dart owns the NFC session and sends each APDU;
 * this keeps the one tap's keys between the steps.
 */
class SmartTapBridge(messenger: BinaryMessenger) {
    private var session: SmartTapSession? = null

    init {
        MethodChannel(messenger, "com.vesopa.go/smarttap").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "commands" -> result.success(mapOf(
                        "selectOse" to SmartTapSession.SELECT_OSE,
                        "selectSmartTap" to SmartTapSession.SELECT_SMART_TAP,
                        "getAdditional" to SmartTapSession.GET_ADDITIONAL_DATA,
                    ))
                    "oseListsSmartTap" -> result.success(
                        SmartTapSession.oseListsSmartTap(call.argument<ByteArray>("answer")))
                    "negotiate" -> {
                        val s = SmartTapSession(
                            call.argument<ByteArray>("key")!!,
                            (call.argument<Number>("keyVersion") ?: 1).toLong(),
                            call.argument<Number>("collectorId")!!.toLong(),
                        )
                        session = s
                        result.success(s.negotiate(call.argument<ByteArray>("answer")))
                    }
                    "getData" -> result.success(session!!.getData(call.argument<ByteArray>("answer")))
                    "hasMore" -> result.success(SmartTapSession.hasMore(call.argument<ByteArray>("answer")))
                    "value" -> {
                        val answers = call.argument<List<ByteArray>>("answers")!!
                        val s = session!!
                        session = null
                        result.success(s.redemptionValue(*answers.toTypedArray()))
                    }
                    "reset" -> { session = null; result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                session = null
                result.error("smart_tap", e.message ?: e.toString(), null)
            }
        }
    }
}
