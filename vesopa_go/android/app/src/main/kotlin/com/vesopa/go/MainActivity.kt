package com.vesopa.go

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * A FlutterFragmentActivity (audio_service's AudioServiceFragmentActivity, so
 * Vesopa Play's media notification shares this engine), not a FlutterActivity: fingerprint and face
 * sign-in (local_auth) need the fragment host, and Stripe's sheets need it too.
 *
 * `com.vesopa.go/device` answers what Go asks about this device: whether it is
 * a TV, its NFC, battery saving and its Android id. Dojo's Tap to Pay on Pocket
 * was taken out on 2026-11-18 (owner: "Remove DOJO Tap to Pay SDK completely");
 * Tap to Pay on this device is Vesopa Tap to Pay, through Stripe's Terminal SDK.
 */
class MainActivity : AudioServiceFragmentActivity() {

    private var spotifySignIn: SpotifySignIn? = null
    private var castBridge: CastBridge? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (spotifySignIn?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun isTelevision(): Boolean {
        val pm = packageManager
        if (pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) return true
        if (pm.hasSystemFeature("amazon.hardware.fire_tv")) return true
        val ui = getSystemService(Context.UI_MODE_SERVICE) as? android.app.UiModeManager
        if (ui?.currentModeType == android.content.res.Configuration.UI_MODE_TYPE_TELEVISION) return true
        // Android TV boxes that call themselves tablets: no touch screen,
        // and a D-pad to move with (owner, 2026-11-18).
        val config = resources.configuration
        val noTouch = !pm.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN) ||
            config.touchscreen == android.content.res.Configuration.TOUCHSCREEN_NOTOUCH
        val dpad = config.navigation == android.content.res.Configuration.NAVIGATION_DPAD
        return noTouch && dpad
    }

    // Stripe's Identity and card sheets register for results here, as Android
    // allows only while the activity is created (packages/stripe_onboarding).
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        com.vesopa.stripe_onboarding.StripeOnboarding.onActivityCreate(this)
    }

    // Google Cast's Intent to Join (CastBridge.kt). Only its own link becomes
    // this activity's intent; every other one goes on as before.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (CastBridge.isJoin(intent)) setIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        castBridge?.join(intent)
    }

    override fun onDestroy() {
        castBridge?.close()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The venue's screens finding each other on the Wi-Fi (GoNsd.kt).
        GoNsd(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        GoNsd(applicationContext, flutterEngine.dartExecutor.binaryMessenger, "com.vesopa.go/castfind", "_googlecast._tcp.")
        // Teya card machines through Teya's own SDK, pairing code (TeyaBridge.kt).
        TeyaBridge(flutterEngine.dartExecutor.binaryMessenger)
        // Vesopa Play: the Spotify app connects the venue's account (SpotifySignIn.kt).
        spotifySignIn = SpotifySignIn(this, flutterEngine.dartExecutor.binaryMessenger)
        // Vesopa Play: a TV through Google's Cast framework (CastBridge.kt).
        castBridge?.close()
        castBridge = CastBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        // Google Wallet Smart Tap: Go reads a member's Wallet card by NFC (SmartTapBridge.kt).
        SmartTapBridge(flutterEngine.dartExecutor.binaryMessenger)
        // This device's settings (lib/ui/device_prefs.dart, lib/ui/tv.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.vesopa.go/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "deviceInfo" -> result.success(mapOf(
                    "model" to "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}",
                    "sdk" to android.os.Build.VERSION.SDK_INT,
                    "nfc" to nfcState(),
                    // A television (Android TV, Google TV, Fire TV): a remote, no
                    // touch, no browser. Go opens as a screen there (lib/ui/tv.dart).
                    "tv" to isTelevision(),
                    // What the device really has, so Go offers only what it can
                    // do (owner, 2026-11-19: a TV with no camera offered "Scan
                    // your pass" and "Tap member card").
                    "camera" to packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY),
                    "nfcHardware" to packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_NFC),
                    "touch" to packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_TOUCHSCREEN),
                    // For the phone's remote, "About this screen" (owner, 2026-11-27):
                    // the Android version, and the name the TV was given in its own
                    // settings (Settings > Device Preferences > About > Device name).
                    "release" to android.os.Build.VERSION.RELEASE,
                    "deviceName" to (try {
                        android.provider.Settings.Global.getString(contentResolver, "device_name")
                    } catch (_: Exception) { null }),
                    "brand" to android.os.Build.BRAND,
                    // For Tap to Pay problems (2026-12-17): Stripe needs a recent
                    // security patch and refuses to run with developer options on.
                    "securityPatch" to android.os.Build.VERSION.SECURITY_PATCH,
                    "developerOptions" to (try {
                        android.provider.Settings.Global.getInt(contentResolver, android.provider.Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1
                    } catch (_: Exception) { null }),
                ))
                "isIgnoringBatteryOptimizations" -> {
                    val power = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                    result.success(power.isIgnoringBatteryOptimizations(packageName))
                }
                "openBatterySettings" -> open(result, Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                "openNfcSettings" -> open(result, Intent(android.provider.Settings.ACTION_NFC_SETTINGS))
                // Vesopa Play: this device's speaker (owner, 2026-12-20: "Bluetooth speaker
                // can be shown"). Android's own output switcher (Bluetooth speakers,
                // Cast and the phone), the speaker in use, and the media volume.
                "pickOutput" -> {
                    var shown = false
                    if (android.os.Build.VERSION.SDK_INT >= 34) {
                        shown = try { android.media.MediaRouter2.getInstance(this).showSystemOutputSwitcher() } catch (_: Exception) { false }
                    }
                    if (!shown) {
                        try {
                            sendBroadcast(Intent("com.android.systemui.action.LAUNCH_MEDIA_OUTPUT_DIALOG")
                                .setPackage("com.android.systemui").putExtra("package_name", packageName))
                            shown = android.os.Build.VERSION.SDK_INT >= 30
                        } catch (_: Exception) {}
                    }
                    if (!shown) {
                        try { startActivity(Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS)); shown = true } catch (_: Exception) {}
                    }
                    result.success(shown)
                }
                "audioRoute" -> {
                    val audio = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val outs = audio.getDevices(android.media.AudioManager.GET_DEVICES_OUTPUTS)
                    val bt = outs.firstOrNull { it.type == android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it.type == android.media.AudioDeviceInfo.TYPE_BLE_SPEAKER || it.type == android.media.AudioDeviceInfo.TYPE_BLE_HEADSET }
                    val wired = outs.firstOrNull { it.type == android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES || it.type == android.media.AudioDeviceInfo.TYPE_USB_HEADSET }
                    val stream = android.media.AudioManager.STREAM_MUSIC
                    val max = audio.getStreamMaxVolume(stream).coerceAtLeast(1)
                    result.success(mapOf(
                        "name" to (bt?.productName?.toString() ?: wired?.productName?.toString() ?: ""),
                        "kind" to (if (bt != null) "bluetooth" else if (wired != null) "wired" else "device"),
                        "volume" to audio.getStreamVolume(stream).toDouble() / max,
                    ))
                }
                // Every speaker connected to this device now, for Vesopa Play's
                // list (owner, 2026-12-23). Android lets no app choose between
                // them: its own output switcher does (pickOutput).
                "audioOutputs" -> {
                    val audio = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val seen = LinkedHashMap<String, String>()
                    for (d in audio.getDevices(android.media.AudioManager.GET_DEVICES_OUTPUTS)) {
                        val kind = when (d.type) {
                            android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                            android.media.AudioDeviceInfo.TYPE_BLE_SPEAKER,
                            android.media.AudioDeviceInfo.TYPE_BLE_HEADSET,
                            android.media.AudioDeviceInfo.TYPE_HEARING_AID -> "bluetooth"
                            android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                            android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET,
                            android.media.AudioDeviceInfo.TYPE_USB_HEADSET,
                            android.media.AudioDeviceInfo.TYPE_USB_DEVICE -> "wired"
                            android.media.AudioDeviceInfo.TYPE_HDMI,
                            android.media.AudioDeviceInfo.TYPE_HDMI_ARC -> "hdmi"
                            else -> null
                        } ?: continue
                        val name = d.productName?.toString()?.trim().orEmpty()
                        // A wired or HDMI output is called after the phone itself.
                        val shown = if (kind != "bluetooth" && name == android.os.Build.MODEL) "" else name
                        seen.putIfAbsent("$kind|$shown", kind)
                    }
                    result.success(seen.map { (k, kind) -> mapOf("name" to k.substringAfter("|"), "kind" to kind) })
                }
                "setMediaVolume" -> {
                    val audio = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val stream = android.media.AudioManager.STREAM_MUSIC
                    val max = audio.getStreamMaxVolume(stream)
                    val v = (call.argument<Double>("volume") ?: 0.5).coerceIn(0.0, 1.0)
                    try { audio.setStreamVolume(stream, Math.round(v * max).toInt(), 0) } catch (_: SecurityException) {}
                    result.success(true)
                }
                // Wi-Fi and Bluetooth, from Network and hardware (the same button iPhone and iPad have).
                "openWifiSettings" -> open(result, Intent(android.provider.Settings.ACTION_WIFI_SETTINGS))
                "openBluetoothSettings" -> open(result, Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS))
                // The same answer after a reinstall (one per phone, app signing key and
                // user), so a reinstalled phone keeps its Go licence (2026-10-30).
                "androidId" -> result.success(
                    android.provider.Settings.Secure.getString(contentResolver, android.provider.Settings.Secure.ANDROID_ID)
                )
                // The TV's own volume, from Vesopa Go on a phone (owner,
                // 2026-11-27: "mute, sound options" as Google TV's remote): up,
                // down or mute on the media stream, with the system's own bar.
                "volume" -> {
                    val audio = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val stream = android.media.AudioManager.STREAM_MUSIC
                    val direction = when (call.argument<String>("action")) {
                        "up" -> android.media.AudioManager.ADJUST_RAISE
                        "down" -> android.media.AudioManager.ADJUST_LOWER
                        "mute" -> android.media.AudioManager.ADJUST_TOGGLE_MUTE
                        else -> android.media.AudioManager.ADJUST_SAME
                    }
                    try {
                        audio.adjustStreamVolume(stream, direction, android.media.AudioManager.FLAG_SHOW_UI)
                    } catch (_: SecurityException) {
                        // Do Not Disturb can refuse a mute; the level still answers.
                    }
                    val max = audio.getStreamMaxVolume(stream).coerceAtLeast(1)
                    result.success(mapOf(
                        "level" to (audio.getStreamVolume(stream) * 100 / max),
                        "muted" to audio.isStreamMute(stream),
                    ))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun open(result: MethodChannel.Result, intent: Intent) {
        try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            result.success(null)
        } catch (e: Exception) {
            result.error("unavailable", e.message, null)
        }
    }

    private fun nfcState(): String {
        val nfc = android.nfc.NfcAdapter.getDefaultAdapter(this) ?: return "none"
        return if (nfc.isEnabled) "on" else "off"
    }
}
