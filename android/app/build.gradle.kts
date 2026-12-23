plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

import java.util.Base64
import java.util.Properties

// Push notifications (Firebase Cloud Messaging) need google-services.json,
// which isn't committed to the repo (each developer/CI environment adds their
// own from the Firebase console). Only apply the plugin once that file
// exists, so a missing file fails with a clear message instead of a cryptic
// Gradle sync error.
val hasGoogleServicesJson = file("google-services.json").exists()
if (hasGoogleServicesJson) {
    apply(plugin = "com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("keystore/key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(keystorePropertiesFile.inputStream())
}

val releaseSigningProperties = listOf(
    "storeFile",
    "storePassword",
    "keyAlias",
    "keyPassword",
)
val hasReleaseSigningConfig = keystorePropertiesFile.exists() &&
    releaseSigningProperties.all { !keystoreProperties.getProperty(it).isNullOrBlank() }
val isReleaseBuild = gradle.startParameter.taskNames.any {
    it.contains("release", ignoreCase = true)
}

if (isReleaseBuild && !hasReleaseSigningConfig) {
    throw GradleException(
        "Release signing is not configured. Add android/keystore/key.properties and the matching " +
            "upload keystore; release builds must never fall back to the debug key."
    )
}

// Google Maps (Sender hints map) needs an Android API key. It comes only from
// the build's dart-defines, e.g.
//   flutter build appbundle --dart-define=GOOGLE_MAPS_ANDROID_API_KEY=AIza...
// so the Dart side (lib/core/config/maps_config.dart) sees the same value and
// shows a plain location card instead of the map when it's missing. Never
// commit the key. Restrict it in Google Cloud to this package + signing SHA-1.
val dartDefines: Map<String, String> = (project.findProperty("dart-defines") as String?)
    ?.split(",")
    ?.mapNotNull { encoded ->
        runCatching { String(Base64.getDecoder().decode(encoded)) }.getOrNull()
    }
    ?.mapNotNull { entry ->
        val separator = entry.indexOf('=')
        if (separator <= 0) null else entry.substring(0, separator) to entry.substring(separator + 1)
    }
    ?.toMap()
    ?: emptyMap()
val googleMapsAndroidApiKey = dartDefines["GOOGLE_MAPS_ANDROID_API_KEY"].orEmpty()

android {
    namespace = "com.hamme.app"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        // Required by flutter_local_notifications (push notification display).
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.hamme.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["googleMapsApiKey"] = googleMapsAndroidApiKey
    }

    signingConfigs {
        if (hasReleaseSigningConfig) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseSigningConfig) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
