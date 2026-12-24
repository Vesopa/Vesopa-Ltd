package com.vesopa.go

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.TextView
import com.google.android.gms.cast.tv.CastReceiverContext
import com.google.android.gms.cast.tv.CastReceiverOptions
import com.google.android.gms.cast.tv.ReceiverOptionsProvider
import com.google.android.gms.tasks.Tasks
import org.json.JSONObject

/**
 * Cast Connect on a TV that has Vesopa Go (named in AndroidManifest.xml). A TV
 * with no web view says no, and Google opens the ordinary web page there.
 */
class CastScreenOptions : ReceiverOptionsProvider {
    override fun getOptions(context: Context): CastReceiverOptions = CastReceiverOptions.Builder(context)
        .setCastAppId(CAST_APP)
        .setStatusText("Vesopa Play")
        .setCustomNamespaces(listOf(CAST_WORDS))
        .setLaunchRequestChecker { Tasks.forResult(WebView.getCurrentWebViewPackage() != null) }
        .build()
}

/**
 * What a TV with Vesopa Go opens when it is cast to (owner, 2026-12-24: "for
 * the cast and TV we have the app"): Kitchen Display, Customer Display or the
 * music, sent by a phone, a tablet or an iPad. Nobody signs in on the TV: the
 * screen comes with its own key, as it does on a Chromecast.
 *
 * The screens are the ones a Chromecast shows (go.vesopa.com/app/cast/google,
 * web/site/app/cast/google/index.html), so both always look the same. Google's
 * script for Chromecasts is left out of the page here: this activity hears the
 * phone instead, and hands over what it says.
 */
class CastScreenActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var note: TextView
    private var page: WebView? = null
    private var cast: CastReceiverContext? = null
    private var failed = false
    private var ready = false
    private var waiting: String? = null

    private val heard = CastReceiverContext.MessageReceivedListener { _, _, message -> main.post { show(message) } }
    private val events = object : CastReceiverContext.EventCallback() {
        override fun onStopApplication() { main.post { finish() } } // "Stop showing" on the phone
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        note = TextView(this).apply {
            setText(R.string.cast_opening)
            setTextColor(Color.parseColor("#F5F5F0"))
            textSize = 28f
            gravity = Gravity.CENTER
        }
        val room = FrameLayout(this).apply { setBackgroundColor(Color.parseColor("#111111")) }
        room.addView(note, FrameLayout.LayoutParams(-1, -1))
        setContentView(room)
        val web = try { WebView(this) } catch (_: Exception) { return finish() } // being updated just now
        page = web
        web.visibility = View.INVISIBLE
        web.setBackgroundColor(Color.parseColor("#111111"))
        web.isFocusable = false
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true // the last screen comes back by itself
            mediaPlaybackRequiresUserGesture = false // the venue's adverts
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            allowFileAccess = false
            allowContentAccess = false
        }
        web.webViewClient = Client()
        room.addView(web, FrameLayout.LayoutParams(-1, -1))
        web.loadUrl(PAGE)
        try {
            CastReceiverContext.initInstance(applicationContext)
            cast = CastReceiverContext.getInstance()?.also {
                it.setMessageReceivedListener(CAST_WORDS, heard)
                it.registerEventCallback(events)
            }
        } catch (_: Exception) {
            // Opened on a device without Google Cast: the last screen, if any.
        }
    }

    override fun onStart() {
        super.onStart()
        cast?.start()
        page?.onResume()
    }

    override fun onStop() {
        cast?.stop()
        page?.onPause()
        super.onStop()
    }

    @Suppress("DEPRECATION")
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
            View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        cast?.removeMessageReceivedListener(CAST_WORDS)
        cast?.unregisterEventCallback(events)
        page?.destroy()
        page = null
        super.onDestroy()
    }

    /** {type:'show', role, token, api}: read and written again, so only data goes into the page. */
    private fun show(message: String) {
        val said = try { JSONObject(message) } catch (_: Exception) { return }
        if (said.optString("type") != "show") return
        waiting = said.toString()
        hand()
    }

    private fun hand() {
        val words = waiting ?: return
        if (!ready) return
        waiting = null
        page?.evaluateJavascript("window.vesopaShow && vesopaShow($words)", null)
    }

    private inner class Client : WebViewClient() {
        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
            if (request.url.host == "www.gstatic.com" && request.url.path?.startsWith("/cast/") == true)
                WebResourceResponse("application/javascript", "utf-8", ByteArray(0).inputStream())
            else null

        /** Vesopa's own page and nothing else, and the page's own way to say "close": Stop, on the phone's notification. */
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val to = request.url
            if (to.scheme == "vesopago" && to.host == "tv" && to.path == "/stop") {
                finish()
                return true
            }
            return to.scheme != "https" || to.host != HOST
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame) again()
        }

        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
            if (request.isForMainFrame) again()
        }

        private fun again() {
            if (failed) return
            failed = true
            ready = false
            page?.visibility = View.INVISIBLE
            note.setText(R.string.cast_no_internet)
            main.postDelayed({ failed = false; page?.loadUrl(PAGE) }, 5_000)
        }

        override fun onPageFinished(view: WebView, url: String) {
            if (failed) return
            ready = true
            view.visibility = View.VISIBLE
            hand()
        }

        /** A TV short of memory stops a web page now and then: open it again. */
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            ready = false
            page = null
            view.destroy()
            recreate()
            return true
        }
    }

    companion object {
        private const val HOST = "go.vesopa.com"
        private const val PAGE = "https://$HOST/app/cast/google/"
    }
}
