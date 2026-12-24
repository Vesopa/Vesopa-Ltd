import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Notifications (lib/data/go_push.dart): the Google Services plugin turns
// google-services.json into the resources Firebase reads at start-up. Without
// the file the plugin fails the build rather than doing without, so it is
// applied only when the file is there: go-android.yml fetches it from the
// "vesopa" Firebase project; a build without it (a PC, the PR build check)
// runs as before, with no notifications. The file is gitignored.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

// The Vesopa upload key, for Play: android/key.properties (storeFile,
// storePassword, keyAlias, keyPassword), written by .github/workflows/go-android.yml
// from the repository's secrets and never committed. Without it a release is
// signed with the debug key, which Play refuses: fine for a local try only.
val keyProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "com.vesopa.go"
    // 37 at least (minSdk and targetSdk are unchanged, so no device is left out).
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.vesopa.go"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // 26: secure storage, NFC and biometric sign-in.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keyProperties.isEmpty) return@create
            keyAlias = keyProperties.getProperty("keyAlias")
            keyPassword = keyProperties.getProperty("keyPassword")
            storeFile = file(keyProperties.getProperty("storeFile"))
            storePassword = keyProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (keyProperties.isEmpty) "debug" else "release")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}


dependencies {
    // Teya's official Unified ePOS SDK, POSLink with pairing credentials
    // (owner, 2026-12-17): Teya on Android through Teya's own SDK, as the
    // certified Windows till does. Callback API; bridge in TeyaBridge.kt.
    implementation("com.teya.epos:unified-sdk:1.10.0")
    // Teya's SDK brings OkHttp 5.3.2 (through Ktor's OkHttp engine), which
    // raises OkHttp for the whole app; an older okhttp-tls (4.x, used by the
    // Stripe Terminal SDK) then points at okhttp3.internal.Util, gone in 5,
    // and R8 stops the release build. okhttp-tls in step with OkHttp: same
    // public API (HandshakeCertificates, HeldCertificate).
    implementation("com.squareup.okhttp3:okhttp-tls:5.3.2")
    // Spotify's own sign-in library, for SpotifySignIn.kt: the version
    // spotify_sdk_android 4.3.4 brings (its plugin keeps it to itself).
    implementation("com.spotify.android:auth:5.0.0")
    // Stripe Terminal for VesopaGoApplication: skip the Tap to Pay process and
    // nothing more (Stripe's Tap to Pay on Android guide).
    // Same version the build pins for the plugin (android/build.gradle.kts).
    implementation("com.stripe:stripeterminal-taptopay:5.8.2")
    // Google Cast (owner, 2026-12-24), as Google's guides ask. The phone: the
    // sender framework, Cast Connect and Intent to Join (CastBridge.kt). The TV:
    // Vesopa Go opens itself when it is cast to (CastScreenActivity.kt).
    implementation("com.google.android.gms:play-services-cast-framework:23.0.0")
    implementation("com.google.android.gms:play-services-cast-tv:21.1.1")
}
