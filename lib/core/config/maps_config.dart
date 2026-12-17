/// Google Maps API key for Android, from the build's dart-defines:
///
///   flutter build appbundle --dart-define=GOOGLE_MAPS_ANDROID_API_KEY=AIza...
///
/// android/app/build.gradle.kts reads the same dart-define into the manifest.
/// Only whether it is set is used here; without it the Sender hints screen
/// shows a plain location card instead of a map on Android. iOS uses Apple
/// Maps, which needs no key.
const bool kGoogleMapsAndroidKeyConfigured =
    String.fromEnvironment('GOOGLE_MAPS_ANDROID_API_KEY') != '';
