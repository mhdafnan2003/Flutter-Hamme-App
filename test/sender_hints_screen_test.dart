import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/core/utils/app_exception.dart';
import 'package:hamme_app/features/sender_hints/data/sender_hints_remote_data_source.dart';
import 'package:hamme_app/features/sender_hints/domain/sender_hints.dart';
import 'package:hamme_app/features/sender_hints/presentation/screens/sender_hints_screen.dart';
import 'package:hamme_app/features/sender_hints/presentation/widgets/see_hints_button.dart';
import 'package:hamme_app/providers/billing_providers.dart';
import 'package:hamme_app/routes/route_paths.dart';

import 'osm_test_tiles.dart';
import 'safety_test_fakes.dart';
import 'still_motion.dart';

void main() {
  final match = testAnonymousMatch('65f1c0ffee00000000000001');

  Future<void> pumpHints(
    WidgetTester tester,
    Future<SenderHints> Function() load, {
    bool pro = true,
  }) async {
    await tester.runAsync(() async {
      await (FontLoader('Nunito')..addFont(
        rootBundle.load('assets/fonts/Nunito-VariableFont_wght.ttf'),
      )).load();
    });
    tester.view.devicePixelRatio = 1;
    useStillMotion(tester);
    tester.view.physicalSize = const Size(393, 1070);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final router = GoRouter(
      initialLocation: '/start',
      routes: [
        GoRoute(
          path: '/start',
          builder:
              (context, _) => Scaffold(
                body: RevealButton(
                  onPressed: () => openSenderHints(context, match),
                ),
              ),
        ),
        GoRoute(
          path: RoutePaths.senderHints,
          builder:
              (_, state) => SenderHintsScreen(match: state.extra! as dynamic),
        ),
        GoRoute(
          path: '/pro',
          builder: (_, _) => const Scaffold(body: Text('PRO PAGE')),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isProProvider.overrideWithValue(pro),
          senderHintsProvider(match.id).overrideWith((_) => load()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openHints(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('reveal-button')));
    await tester.pumpAndSettle();
  }

  testWidgets('non-Pro users go to the Pro page', (tester) async {
    await pumpHints(
      tester,
      () async => const SenderHints(available: true),
      pro: false,
    );
    expect(find.text('Who sent this'), findsOneWidget);
    expect(find.bySemanticsLabel('Who sent this'), findsOneWidget);
    await openHints(tester);
    expect(find.text('PRO PAGE'), findsOneWidget);
    expect(find.byType(SenderHintsScreen), findsNothing);
  });

  testWidgets('shows real hints and hides every empty row', (tester) async {
    useFakeOsmTiles();
    final sentAt = DateTime(2026, 12, 12, 16, 14);
    await pumpHints(
      tester,
      () async => SenderHints(
        available: true,
        phone: SenderPhoneHints(
          phoneType: 'iPhone',
          osName: 'iOS',
          osVersion: '18.7',
          sentFrom: 'web',
          sentAt: sentAt,
        ),
        location: const SenderLocationHints(
          city: 'Perambra',
          countryName: 'India',
          latitude: 11.6,
          longitude: 75.75,
        ),
      ),
    );
    await openHints(tester);

    expect(find.text('Sender hints'), findsOneWidget);
    expect(find.text('PRO'), findsOneWidget);
    expect(find.text('iPhone'), findsOneWidget);
    expect(find.text('iOS 18.7'), findsOneWidget);
    expect(find.text('Web Browser'), findsOneWidget);
    expect(find.text('12/12/2026, 4:14PM'), findsOneWidget);
    // No ISP database configured → no carrier → no row, never a guess.
    expect(find.text('Carrier/isp'), findsNothing);
    expect(find.text('Perambra, India'), findsOneWidget);
    // Tests run as Android with no Google Maps key: an OpenStreetMap map.
    expect(find.byKey(const Key('sender-hints-map')), findsOneWidget);
    expect(find.byKey(const Key('sender-hints-osm-map')), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    expect(find.text('Report user'), findsOneWidget);
    expect(find.text('Block user'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('older matches say no hints are available', (tester) async {
    await pumpHints(tester, () async => const SenderHints(available: false));
    await openHints(tester);
    expect(find.text('No hints for this match'), findsOneWidget);
    expect(find.text('Phone'), findsNothing);
    expect(find.text('Location'), findsNothing);
    // Safety actions stay available.
    expect(find.text('Report user'), findsOneWidget);
  });

  testWidgets('a server-side PRO_REQUIRED hands over to the Pro page', (
    tester,
  ) async {
    await pumpHints(
      tester,
      () async =>
          throw const AppException(
            'Sender hints need an active Hamme Pro plan.',
            statusCode: 403,
            code: kSenderHintsProRequiredCode,
          ),
    );
    await openHints(tester);
    expect(find.text('PRO PAGE'), findsOneWidget);
  });

  testWidgets('Block user asks for confirmation through the safety flow', (
    tester,
  ) async {
    await pumpHints(tester, () async => const SenderHints(available: false));
    await openHints(tester);
    await tester.tap(find.byKey(const Key('sender-hints-block')));
    await tester.pumpAndSettle();
    expect(
      find.text('Are you sure you want to block this user?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(SenderHintsScreen), findsOneWidget);
  });

  test('parses the API shape and keeps missing values null', () {
    final hints = SenderHints.fromJson({
      'available': true,
      'phone': {
        'phoneType': null,
        'osName': 'Android',
        'osVersion': null,
        'carrier': '',
        'sentFrom': 'web',
        'sentAt': '2026-12-12T10:44:00.000Z',
      },
      'location': {
        'city': null,
        'countryName': 'India',
        'latitude': 11.6,
        'longitude': null,
        'radiusMeters': 4000,
      },
    });
    expect(hints.phone!.phoneType, isNull);
    expect(hints.phone!.version, 'Android');
    expect(hints.phone!.carrier, isNull);
    expect(hints.location!.hasCoordinates, isFalse);
    expect(hints.location!.label, 'India');
  });
}
