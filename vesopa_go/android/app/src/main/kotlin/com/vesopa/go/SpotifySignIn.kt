package com.vesopa.go

import android.app.Activity
import android.content.Intent
import com.spotify.sdk.android.auth.AuthorizationClient
import com.spotify.sdk.android.auth.AuthorizationRequest
import com.spotify.sdk.android.auth.AuthorizationResponse
import com.spotify.sdk.android.auth.app.SpotifyNativeAuthUtil
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Vesopa Play: the Spotify app on this device connects the venue's account
 * (owner, 2026-12-23: "Spotify should be connected using the app"), through
 * Spotify's own auth library. It gives a code; the back office exchanges it.
 * With no Spotify app the answer is NO_APP and Dart uses the web sign-in, so
 * the library's own browser is never opened.
 * Dart side: lib/play/spotify_device.dart. iPhone: ios/Runner/SpotifySignIn.swift.
 */
class SpotifySignIn(private val activity: Activity, messenger: BinaryMessenger) {
    private var waiting: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "com.vesopa.go/spotify").setMethodCallHandler { call, result ->
            if (call.method == "installed") return@setMethodCallHandler result.success(SpotifyNativeAuthUtil.isSpotifyInstalled(activity))
            if (call.method != "authorize") return@setMethodCallHandler result.notImplemented()
            val clientId = call.argument<String>("clientId")
            val redirect = call.argument<String>("redirect")
            if (clientId.isNullOrEmpty() || redirect.isNullOrEmpty()) {
                return@setMethodCallHandler result.error("args", "clientId and redirect", null)
            }
            if (!SpotifyNativeAuthUtil.isSpotifyInstalled(activity)) {
                return@setMethodCallHandler result.error("NO_APP", "Spotify is not on this device", null)
            }
            // Asked again before the first was answered: the first is over.
            finish { it.error("CANCELED", "Asked again", null) }
            waiting = result
            val request = AuthorizationRequest.Builder(clientId, AuthorizationResponse.Type.CODE, redirect)
                .setState(call.argument<String>("state"))
                .setScopes((call.argument<List<String>>("scopes") ?: emptyList()).toTypedArray())
                .setShowDialog(true) // a shared device: always show whose account it is
                .build()
            try {
                AuthorizationClient.openLoginActivity(activity, REQUEST, request)
            } catch (e: Exception) {
                finish { it.error("SPOTIFY", e.message, null) }
            }
        }
    }

    private fun finish(say: (MethodChannel.Result) -> Unit) {
        val w = waiting ?: return
        waiting = null
        say(w)
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val r = AuthorizationClient.getResponse(resultCode, data)
        finish {
            when {
                r.type == AuthorizationResponse.Type.CODE && !r.code.isNullOrEmpty() -> it.success(r.code)
                r.type == AuthorizationResponse.Type.ERROR && r.error != "access_denied" -> it.error("SPOTIFY", r.error, null)
                else -> it.error("CANCELED", "Closed", null)
            }
        }
        return true
    }

    private companion object {
        // Not the spotify_sdk plugin's own (1337).
        const val REQUEST = 4712
    }
}
