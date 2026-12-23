import 'package:apple_maps_flutter/apple_maps_flutter.dart' as apple;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as osm;
import 'package:google_maps_flutter/google_maps_flutter.dart' as google;
import 'package:latlong2/latlong.dart' as latlong;

import '../../../../core/config/maps_config.dart';
import '../../../../core/utils/link_launcher.dart';
import '../../domain/sender_hints.dart';

const Color _circleStroke = Color(0xFFEC43E8);
const Color _circleFill = Color(0x40EC43E8);

/// Shown behind OpenStreetMap tiles until they load, or for good when they
/// can't (offline): the circle still sits on a calm, neutral surface.
const Color _osmBackground = Color(0xFFECEDF1);

/// Shows the approximate area a vote came from as a soft circle on a map:
/// Apple Maps on iOS (no key needed); on Android, Google Maps when its key is
/// configured, otherwise OpenStreetMap. Never a pin: the circle is wider than
/// the backend's 0.05° rounding, so it can't point at a street or building.
///
/// Returns false from [canShow] when no map can be drawn (no coordinates or an
/// unsupported platform); callers then show the location card alone.
class SenderHintsMap extends StatelessWidget {
  const SenderHintsMap({super.key, required this.location});

  final SenderLocationHints location;

  /// A zoom at which a ~4 km circle fills a fair part of a 353 × 160 map.
  static const double _zoom = 10;

  /// Lets tests serve OpenStreetMap tiles without the network.
  @visibleForTesting
  static osm.TileProvider Function()? debugOsmTileProvider;

  static bool canShow(SenderLocationHints? location) {
    if (location == null || !location.hasCoordinates) return false;
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => true,
      TargetPlatform.android => true,
      _ => false,
    };
  }

  @override
  Widget build(BuildContext context) {
    final latitude = location.latitude!;
    final longitude = location.longitude!;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final center = apple.LatLng(latitude, longitude);
      return apple.AppleMap(
        initialCameraPosition: apple.CameraPosition(
          target: center,
          zoom: _zoom,
        ),
        compassEnabled: false,
        rotateGesturesEnabled: false,
        scrollGesturesEnabled: false,
        zoomGesturesEnabled: false,
        pitchGesturesEnabled: false,
        myLocationEnabled: false,
        circles: {
          apple.Circle(
            circleId: apple.CircleId('sender-area'),
            center: center,
            radius: location.radiusMeters,
            fillColor: _circleFill,
            strokeColor: _circleStroke,
            strokeWidth: 2,
          ),
        },
      );
    }

    if (!kGoogleMapsAndroidKeyConfigured) {
      return _OsmSenderMap(
        center: latlong.LatLng(latitude, longitude),
        radiusMeters: location.radiusMeters,
        zoom: _zoom,
      );
    }

    final center = google.LatLng(latitude, longitude);
    return google.GoogleMap(
      initialCameraPosition: google.CameraPosition(target: center, zoom: _zoom),
      compassEnabled: false,
      mapToolbarEnabled: false,
      myLocationEnabled: false,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      rotateGesturesEnabled: false,
      scrollGesturesEnabled: false,
      zoomGesturesEnabled: false,
      tiltGesturesEnabled: false,
      liteModeEnabled: true,
      circles: {
        google.Circle(
          circleId: const google.CircleId('sender-area'),
          center: center,
          radius: location.radiusMeters,
          fillColor: _circleFill,
          strokeColor: _circleStroke,
          strokeWidth: 2,
        ),
      },
    );
  }
}

/// A static OpenStreetMap preview: no gestures, same camera and circle as the
/// Apple and Google maps, and the attribution the OSM licence asks for.
class _OsmSenderMap extends StatelessWidget {
  const _OsmSenderMap({
    required this.center,
    required this.radiusMeters,
    required this.zoom,
  });

  final latlong.LatLng center;
  final double radiusMeters;
  final double zoom;

  @override
  Widget build(BuildContext context) {
    return osm.FlutterMap(
      key: const Key('sender-hints-osm-map'),
      options: osm.MapOptions(
        initialCenter: center,
        initialZoom: zoom,
        maxZoom: 19,
        backgroundColor: _osmBackground,
        interactionOptions: const osm.InteractionOptions(
          flags: osm.InteractiveFlag.none,
        ),
      ),
      children: [
        osm.TileLayer(
          urlTemplate: kOsmTileUrlTemplate,
          userAgentPackageName: kOsmUserAgentPackageName,
          maxNativeZoom: 19,
          tileProvider: SenderHintsMap.debugOsmTileProvider?.call(),
        ),
        osm.CircleLayer(
          circles: [
            osm.CircleMarker(
              point: center,
              radius: radiusMeters,
              useRadiusInMeter: true,
              color: _circleFill,
              borderColor: _circleStroke,
              borderStrokeWidth: 2,
            ),
          ],
        ),
        osm.SimpleAttributionLayer.singleLink(
          text: kOsmAttributionText,
          textStyle: const TextStyle(fontSize: 10),
          backgroundColor: const Color(0xB3FFFFFF),
          foregroundColor: const Color(0xFF3C3C43),
          onTap: () => openExternalLink(context, kOsmCopyrightUrl),
        ),
      ],
    );
  }
}
