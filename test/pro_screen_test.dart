import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/features/onboarding/presentation/screens/pro_screen.dart';
import 'package:hamme_app/features/onboarding/presentation/widgets/went_pro_today.dart';
import 'package:hamme_app/providers/billing_providers.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/models/auth_session.dart';
import 'package:hamme_app/models/app_user.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedInAuth extends AuthController {
  @override
  Future<AuthSession?> build() async => const AuthSession(
    accessToken: 'token',
    user: AppUser(
      id: 'guest',
      name: 'Guest',
      email: '',
      instagramId: 'guest',
      shareCode: 'share',
      termsVersion: 1,
    ),
  );
}

class _FakeBillingController extends BillingController {
  bool get pro => state.isPro;

  int confirmations = 0;
  int dismissals = 0;

  @override
  BillingState build() => const BillingState();

  @override
  Future<bool> restorePurchases() async {
    state = state.copyWith(restoreRequired: true);
    return false;
  }

  @override
  Future<bool> confirmRestore() async {
    confirmations++;
    state = state.copyWith(restoreRequired: false);
    return false;
  }

  @override
  void dismissRestore() {
    dismissals++;
    state = state.copyWith(restoreRequired: false);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpProScreen(
    WidgetTester tester, {
    required Size size,
    EdgeInsets padding = EdgeInsets.zero,
    _FakeBillingController? controller,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_SignedInAuth.new),
          billingControllerProvider.overrideWith(
            () => controller ?? _FakeBillingController(),
          ),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              padding: padding,
              disableAnimations: true,
            ),
            child: const ProScreen(),
          ),
        ),
      ),
    );
    // The app router initializes auth before the paywall is opened.
    await ProviderScope.containerOf(
      tester.element(find.byType(ProScreen)),
    ).read(authControllerProvider.future);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('restore asks before linking and cancel leaves Pro unchanged', (
    tester,
  ) async {
    final controller = _FakeBillingController();
    await pumpProScreen(
      tester,
      size: const Size(393, 852),
      controller: controller,
    );
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restore your Pro subscription?'), findsOneWidget);
    expect(
      find.textContaining('You will not be charged again.'),
      findsOneWidget,
    );
    expect(controller.confirmations, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.dismissals, 1);
    expect(controller.confirmations, 0);
    expect(controller.pro, isFalse);
  });

  testWidgets('linking uses explicit Restore Pro confirmation', (tester) async {
    final controller = _FakeBillingController();
    await pumpProScreen(
      tester,
      size: const Size(393, 852),
      controller: controller,
    );
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore Pro'));
    await tester.pumpAndSettle();
    expect(controller.confirmations, 1);
    expect(controller.dismissals, 0);
    expect(find.text('Restore your Pro subscription?'), findsNothing);
  });

  testWidgets('matches the reference Pro content and CTA size', (tester) async {
    await pumpProScreen(tester, size: const Size(393, 852));

    expect(find.text('Unlock Unlimited'), findsOneWidget);
    expect(find.text('Access '), findsOneWidget);
    expect(find.text('See who reacted to you'), findsOneWidget);
    expect(find.text('Unlimited Rewinds'), findsOneWidget);
    expect(find.text('Unlimited Play'), findsOneWidget);
    expect(find.text('Priority Profile'), findsNothing);
    expect(find.text('Subscribe'), findsOneWidget);
    expect(find.text('Hamme Pro Weekly · Loading price…'), findsOneWidget);
    expect(tester.getRect(find.text('Privacy')).bottom, lessThanOrEqualTo(852));
    expect(tester.getRect(find.text('Restore')).bottom, lessThanOrEqualTo(852));
    expect(tester.getRect(find.text('Terms')).bottom, lessThanOrEqualTo(852));
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position
          .maxScrollExtent,
      closeTo(0, 0.001),
    );
    expect(tester.getSize(find.byType(ElevatedButton)), const Size(345, 62));
    final subscribe = tester.widget<ElevatedButton>(
      find.byType(ElevatedButton),
    );
    expect(subscribe.style?.side?.resolve({}), BorderSide.none);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps footer visible without scrolling on a shorter phone', (
    tester,
  ) async {
    await pumpProScreen(
      tester,
      size: const Size(393, 740),
      padding: const EdgeInsets.only(top: 59, bottom: 34),
    );

    expect(tester.getRect(find.text('Privacy')).bottom, lessThanOrEqualTo(740));
    expect(tester.getRect(find.text('Restore')).bottom, lessThanOrEqualTo(740));
    expect(tester.getRect(find.text('Terms')).bottom, lessThanOrEqualTo(740));
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position
          .maxScrollExtent,
      closeTo(0, 0.001),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps legal links pinned on an extremely short viewport', (
    tester,
  ) async {
    await pumpProScreen(
      tester,
      size: const Size(320, 480),
      padding: const EdgeInsets.only(top: 24, bottom: 16),
    );

    expect(find.text('Unlock Unlimited'), findsOneWidget);
    expect(find.text('Subscribe'), findsOneWidget);
    final privacyBefore = tester.getRect(find.text('Privacy'));
    expect(privacyBefore.bottom, lessThanOrEqualTo(480));
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Privacy')), privacyBefore);
    expect(tester.getRect(find.text('Terms')).bottom, lessThanOrEqualTo(480));
    expect(tester.takeException(), isNull);
  });

  String circleLetters(WidgetTester tester) =>
      tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(WentProToday),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data!)
          .where((text) => text.length == 1)
          .join();

  testWidgets('varies only the circle letters, once per opening', (
    tester,
  ) async {
    final openings = <String>[];
    for (var i = 0; i < 4; i++) {
      await pumpProScreen(tester, size: const Size(393, 852));
      expect(find.text('1000+ went PRO today'), findsOneWidget);
      final letters = circleLetters(tester);
      expect(letters.length, 5);
      expect(letters.split('').toSet().length, 5);

      // Nothing changes while the page stays open.
      final page = tester.element(find.byType(ProScreen));
      ProviderScope.containerOf(
        page,
      ).read(billingControllerProvider.notifier).dismissRestore();
      page.markNeedsBuild();
      await tester.pump(const Duration(seconds: 5));
      expect(circleLetters(tester), letters);
      openings.add(letters);
      await tester.pumpWidget(const SizedBox());
    }
    for (var i = 1; i < openings.length; i++) {
      expect(openings[i], isNot(openings[i - 1]));
    }
  });

  for (final padding in const [
    EdgeInsets.only(top: 20),
    EdgeInsets.only(top: 24, bottom: 24),
  ]) {
    testWidgets('fits everything on a 320x568 phone with $padding', (
      tester,
    ) async {
      await pumpProScreen(tester, size: const Size(320, 568), padding: padding);
      final footerTop = tester.getRect(find.text('Restore')).top;
      for (final text in [
        find.text('1000+ went PRO today'),
        find.text('Subscribe'),
        find.text('Hamme Pro Weekly · Loading price…'),
        find.textContaining('Auto-renews weekly until cancelled.'),
      ]) {
        expect(text.hitTestable(), findsOneWidget);
        expect(tester.getRect(text).bottom, lessThanOrEqualTo(footerTop));
      }
      expect(find.byKey(const Key('pro-close')).hitTestable(), findsOneWidget);
      expect(find.text('Restore').hitTestable(), findsOneWidget);
      expect(
        tester.getSize(find.byType(ElevatedButton)).height,
        greaterThanOrEqualTo(48),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
