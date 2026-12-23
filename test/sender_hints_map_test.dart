import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/config/maps_config.dart';
import 'package:hamme_app/features/sender_hints/domain/sender_hints.dart';
import 'package:hamme_app/features/sender_hints/presentation/widgets/sender_hints_map.dart';

import 'osm_test_tiles.dart';

void main() {
  const location = SenderLocationHints(
    city: 'Perambra',
    countryName: 'India',
    latitude: 11.6,
    longitude: 75.75,
  );

  group('canShow', () {
    test('needs coordinates', () {
      expect(SenderHintsMap.canShow(null), isFalse);
      expect(
        SenderHintsMap.canShow(const SenderLocationHints(countryName: 'India')),
        isFalse,
      );
    });

    test('Android always has a map (Google or OpenStreetMap)', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(SenderHintsMap.canShow(location), isTrue);
    });

    test('iOS uses Apple Maps', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(SenderHintsMap.canShow(location), isTrue);
    });

    test('other platforms show no map', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(SenderHintsMap.canShow(location), isFalse);
    });
  });

  testWidgets('Android without a Google key draws OpenStreetMap', (
    tester,
  ) async {
    // Tests run as Android and without GOOGLE_MAPS_ANDROID_API_KEY.
    expect(kGoogleMapsAndroidKeyConfigured, isFalse);
    final tiles = useFakeOsmTiles();

    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 353,
            height: 160,
            child: SenderHintsMap(location: location),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sender-hints-osm-map')), findsOneWidget);
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    expect(map.options.initialCenter.latitude, 11.6);
    expect(map.options.initialCenter.longitude, 75.75);
    expect(map.options.initialZoom, 10);
    expect(map.options.maxZoom, lessThanOrEqualTo(19));
    expect(map.options.interactionOptions.flags, InteractiveFlag.none);

    final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tileLayer.urlTemplate, kOsmTileUrlTemplate);
    expect(tileLayer.urlTemplate, isNot(contains('{s}')));
    expect(tileLayer.maxNativeZoom, lessThanOrEqualTo(19));
    expect(
      tileLayer.tileProvider.headers['User-Agent'],
      'flutter_map (com.hamme.app)',
    );
    expect(tiles.requestedUrls, isNotEmpty);
    expect(
      tiles.requestedUrls,
      everyElement(startsWith('https://tile.openstreetmap.org/10/')),
    );

    final circle =
        tester.widget<CircleLayer>(find.byType(CircleLayer)).circles.single;
    expect(circle.useRadiusInMeter, isTrue);
    expect(circle.radius, location.radiusMeters);
    expect(circle.color, const Color(0x40EC43E8));
    expect(circle.borderColor, const Color(0xFFEC43E8));
    expect(circle.borderStrokeWidth, 2);

    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
