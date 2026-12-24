package com.vesopa.go

import android.app.Application
import com.stripe.stripeterminal.taptopay.TapToPay
import com.vesopa.go_notice.GoChannels

/**
 * Vesopa Go's Application (2026-12-17).
 *
 * Stripe's Tap to Pay on Android runs part of itself in a separate process of
 * this app. Stripe's setup guide: the Application must do nothing in that
 * process. (The Terminal SDK is handed the Application by the Flutter plugin,
 * mek_stripe_terminal's TerminalPlugin, when the activity starts.)
 * Before this, Go used Flutter's default Application, which started Flutter in
 * Stripe's process too. Suspected cause of the Kitchen's phone 5BD3 failing
 * every connect with Stripe's "Unexpected failure" (unexpectedSdkError).
 *
 * A plain Application, not FlutterApplication: the Flutter activity starts
 * Flutter itself, and nothing of Flutter's may run in Stripe's process.
 */
class VesopaGoApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Stripe's Tap to Pay process: nothing of Vesopa Go's may start here.
        if (TapToPay.isInTapToPayProcess()) return
        // A channel for each kind of notification, there before the first one
        // arrives: Firebase starts this process for it with Go closed.
        GoChannels.make(this)
    }
}
