import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/core/widgets/app_close_circle_button.dart';
import 'package:hamme_app/features/onboarding/presentation/screens/pro_screen.dart';
import 'package:hamme_app/features/play/presentation/widgets/match_success_overlay.dart';
import 'package:hamme_app/features/sender_hints/presentation/widgets/who_is_this_dialog.dart';
import 'package:hamme_app/models/interaction_result.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/providers/billing_providers.dart';
import 'package:hamme_app/routes/route_paths.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safety_test_fakes.dart';

class _FakeStore extends BillingController {
  @override
  BillingState build() => const BillingState();

  static int buyCalls = 0;

  /// The user closes the store's payment sheet.
  static bool cancelled = false;

  @override
  Future<void> buyPro() async {
    buyCalls++;
    // The store always takes a moment to answer.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!cancelled) state = state.copyWith(isPro: true);
  }
}

void main() {
  setUp(() {
    _FakeStore.buyCalls = 0;
    _FakeStore.cancelled = false;
  });

  final question = find.byType(WhoIsThisDialog);
  final whoSentThis = find.byKey(const Key('reveal-button'));

  // The real new-match overlay (pushed over the pages, like Play does) and the
  // real Pro page. Only the store is fake.
  Future<void> pumpMatch(
    WidgetTester tester, {
    String? name = 'Mia',
    Size size = const Size(393, 852),
  }) async {
    SharedPreferences.setMockInitialValues({
      if (name != null) 'onboarding_name': name,
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await (FontLoader('Nunito')..addFont(
        rootBundle.load('assets/fonts/Nunito-VariableFont_wght.ttf'),
      )).load();
    });
    final match = testAnonymousMatch('a1');
    final router = GoRouter(
      initialLocation: '/play',
      routes: [
        GoRoute(
          path: '/play',
          builder:
              (context, _) => Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed:
                          () => Navigator.of(context, rootNavigator: true).push(
                            PageRouteBuilder<void>(
                              pageBuilder:
                                  (overlayContext, _, _) => MatchSuccessOverlay(
                                    result: InteractionResult(
                                      interaction: testVote('a1'),
                                      matched: true,
                                      match: match,
                                    ),
                                    currentUserImageUrl: null,
                                    onDismiss:
                                        () =>
                                            Navigator.of(overlayContext).pop(),
                                  ),
                            ),
                          ),
                      child: const Text('show match'),
                    ),
                    TextButton(
                      onPressed: () => context.push('/pro'),
                      child: const Text('Play Now'),
                    ),
                  ],
                ),
              ),
        ),
        GoRoute(
          path: '/pro',
          builder:
              (_, state) => ProScreen(
                isOnboarding: false,
                startPurchase: state.uri.queryParameters['buy'] == '1',
              ),
        ),
        GoRoute(
          path: RoutePaths.senderHints,
          builder: (_, _) => const Scaffold(body: Text('HINTS PAGE')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(SignedOutAuthController.new),
          billingControllerProvider.overrideWith(_FakeStore.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          // The light on the Pro button never ends, so pumpAndSettle would wait.
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await settle(tester);
  }

  Finder closePro() => find.descendant(
    of: find.byType(ProScreen),
    matching: find.bySemanticsLabel('Close'),
  );

  Future<void> openMatchThenPro(WidgetTester tester) async {
    await tap(tester, find.text('show match'));
    await tap(tester, whoSentThis);
    expect(find.byType(ProScreen).hitTestable(), findsOneWidget);
  }

  testWidgets('backing out of Pro asks above the match, NO stays there', (
    tester,
  ) async {
    await pumpMatch(tester);
    await openMatchThenPro(tester);
    await tap(tester, closePro());

    expect(find.byType(ProScreen), findsNothing);
    expect(question.hitTestable(), findsOneWidget);
    expect(find.textContaining('Mia!!! are you sure'), findsOneWidget);
    expect(find.text('I WANT TO KNOW').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tap(tester, find.text('NO'));
    expect(question, findsNothing);
    expect(whoSentThis.hitTestable(), findsOneWidget);

    // Closing the match never asks.
    await tap(tester, find.byType(AppCloseCircleButton));
    expect(find.byType(MatchSuccessOverlay), findsNothing);
    expect(question, findsNothing);
  });

  testWidgets('I WANT TO KNOW starts the payment, buying opens the hints', (
    tester,
  ) async {
    await pumpMatch(tester);
    await openMatchThenPro(tester);
    await tap(tester, closePro());
    expect(_FakeStore.buyCalls, 0);

    // Cancelling the payment stays on Pro; closing it asks again.
    _FakeStore.cancelled = true;
    await tap(tester, find.text('I WANT TO KNOW'));
    expect(_FakeStore.buyCalls, 1);
    expect(find.byType(ProScreen).hitTestable(), findsOneWidget);
    expect(question, findsNothing);

    await tap(tester, closePro());
    expect(question, findsOneWidget);
    _FakeStore.cancelled = false;
    await tap(tester, find.text('I WANT TO KNOW'));
    await settle(tester);
    expect(_FakeStore.buyCalls, 2);
    expect(find.byType(ProScreen), findsNothing);
    expect(question, findsNothing);
    expect(find.text('HINTS PAGE').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('buying Pro at the first visit goes straight to the hints', (
    tester,
  ) async {
    await pumpMatch(tester);
    await openMatchThenPro(tester);
    await tap(tester, find.text('Continue'));
    await settle(tester);
    expect(question, findsNothing);
    expect(find.text('HINTS PAGE').hitTestable(), findsOneWidget);
  });

  testWidgets('Pro opened from elsewhere never asks', (tester) async {
    await pumpMatch(tester);
    await tap(tester, find.text('Play Now'));
    expect(find.byType(ProScreen), findsOneWidget);
    await tap(tester, closePro());
    expect(find.byType(ProScreen), findsNothing);
    expect(question, findsNothing);
  });

  testWidgets('works without a saved name on a small phone', (tester) async {
    await pumpMatch(tester, name: null, size: const Size(320, 568));
    await openMatchThenPro(tester);
    await tap(tester, closePro());
    expect(find.textContaining('Are you sure'), findsOneWidget);
    expect(find.text('NO').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
