/// Google Maps API key for Android, from the build's dart-defines:
///
///   flutter build appbundle --dart-define=GOOGLE_MAPS_ANDROID_API_KEY=AIza...
///
/// android/app/build.gradle.kts reads the same dart-define into the manifest.
/// Only whether it is set is used here; without it the Sender hints screen
/// draws an OpenStreetMap map on Android instead (see [kOsmTileUrlTemplate]).
/// iOS uses Apple Maps, which needs no key.
const bool kGoogleMapsAndroidKeyConfigured =
    String.fromEnvironment('GOOGLE_MAPS_ANDROID_API_KEY') != '';

/// Raster tiles for the OpenStreetMap fallback map (Android without a Google
/// Maps key). The public OSM servers are used under their tile usage policy
/// (https://operations.osmfoundation.org/policies/tiles/): no `{s}`
/// subdomains, an app-identifying User-Agent, default caching and visible
/// attribution. Swap this for a hosted tile provider's URL if usage grows.
const String kOsmTileUrlTemplate =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// Attribution text and link required by the OpenStreetMap licence.
const String kOsmAttributionText = '© OpenStreetMap contributors';
const String kOsmCopyrightUrl = 'https://www.openstreetmap.org/copyright';

/// Package name sent in the tile requests' User-Agent.
const String kOsmUserAgentPackageName = 'com.hamme.app';
