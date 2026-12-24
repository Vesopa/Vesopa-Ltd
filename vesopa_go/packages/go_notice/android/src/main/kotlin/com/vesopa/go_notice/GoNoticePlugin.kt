package com.vesopa.go_notice

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONException
import org.json.JSONObject

/**
 * ../../../../../../../lib/go_notice.dart. It needs no activity: Firebase's
 * background isolate has an engine of its own, and this is attached to that too.
 */
class GoNoticePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var context: Context? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "com.vesopa.go/notice").also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        context = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val app = context ?: return result.success(null)
        when (call.method) {
            "show" -> {
                val notice = try { JSONObject(call.arguments as? String ?: "") } catch (_: JSONException) { null }
                result.success(notice != null && LiveNotice.show(app, notice))
            }
            "over" -> {
                val id = call.argument<String>("id")
                val tv = call.argument<String>("tv")
                val at = call.argument<Number>("at")?.toLong() ?: 0L
                if (id != null) LiveNotice.over(app, id, at)
                if (tv != null) LiveNotice.overOn(app, tv)
                result.success(null)
            }
            "role" -> result.success((call.arguments as? String)?.let { LiveNotice.role(app, it) })
            else -> result.notImplemented()
        }
    }
}
