import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

/*
 * ORDER UPDATES reach Android through Firebase Cloud Messaging, and the app
 * finds its Firebase project in google-services.json (this folder, for
 * com.vesopa.drop, gitignored, written by the release workflow). Google's plugin
 * stops a build without the file, so it is applied only when there is one: a
 * pull-request build has none, and its app says there are no order
 * notifications on this phone (PushBridge.kt, `status`).
 */
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

/*
 * THE UPLOAD KEY, from android/key.properties (gitignored, written by the
 * release workflow from the GitHub secrets): the one Vesopa upload key every
 * Vesopa Android app is signed with. Play keeps its own app-signing key per
 * app and sees this one only as the upload identity.
 *
 * Without key.properties a release build is signed with the debug key: that is
 * the test APK for testing phones (the pull-request build), never a Play build.
 */
val keyProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "com.vesopaepos.drop"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // The store ID on Google Play (owner, 2026-12-24: "set the bundle id to
        // com.vesopa.drop"). The code's own namespace stays com.vesopaepos.drop.
        applicationId = "com.vesopa.drop"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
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
            // Native debug symbols in the bundle, so Play's crash reports have
            // them and Play does not warn about native code without symbols.
            ndk { debugSymbolLevel = "SYMBOL_TABLE" }
        }
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all { test ->
            // Robolectric needs this from Android 16 on.
            test.jvmArgs("--add-exports=java.base/jdk.internal.access=ALL-UNNAMED")
            // A build machine that cannot reach Maven Central says where else
            // Robolectric finds its copies of Android.
            System.getenv("ROBOLECTRIC_REPO")?.let { test.systemProperty("robolectric.dependency.repo.url", it) }
        }
    }
}

// Flutter copies its assets to where the tests' resources are packed from, and
// does not say so; Gradle stops unless told which comes first.
tasks.matching { it.name == "packageDebugUnitTestForUnitTest" }.configureEach { mustRunAfter("copyFlutterAssetsDebug") }

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Notifications on every Android the app runs on, Live Updates included.
    implementation("androidx.core:core-ktx:1.17.0")
    // Only the road order updates take to the phone (OrderMessages.kt): no
    // analytics. The same version as the club apps.
    implementation(platform("com.google.firebase:firebase-bom:34.3.0"))
    implementation("com.google.firebase:firebase-messaging")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.17")
}

flutter {
    source = "../.."
}
