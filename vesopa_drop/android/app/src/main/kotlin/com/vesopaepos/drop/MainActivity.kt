package com.vesopaepos.drop

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Android is bringing back an app it had put away, with the intent that
        // first started it: a notification tapped then is not tapped now.
        if (savedInstanceState != null) intent?.removeExtra(OrderNotification.EXTRA_ORDER)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(PushBridge())
    }
}
