import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/features/shared/presentation/widgets/get_new_reactions_button.dart';
import 'package:hamme_app/features/shared/presentation/widgets/share_highlight.dart';

/// Tabs plus one page pushed on top of them, like Matches in the app.
GoRouter _router() => GoRouter(
  initialLocation: '/play',
  routes: [
    GoRoute(
      path: '/matches',
      builder:
          (_, _) => const Scaffold(
            body: Column(children: [Text('Matches'), GetNewReactionsButton()]),
          ),
    ),
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => Scaffold(body: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/home',
              builder:
                  (_, _) => const SingleChildScrollView(
                    child: ShareHighlightGlow(child: Text('Share card')),
                  ),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/play',
              builder: (_, _) => const Center(child: GetNewReactionsButton()),
            ),
          ],
        ),
      ],
    ),
  ],
);

bool _outlined(WidgetTester tester) => tester
    .widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(ShareHighlightGlow),
        matching: find.byType(DecoratedBox),
      ),
    )
    .any((box) => (box.decoration as BoxDecoration).border != null);

bool _glowing(WidgetTester tester) =>
    (tester
                .widget<DecoratedBox>(find.byKey(const Key('share-highlight')))
                .decoration
            as BoxDecoration)
        .boxShadow !=
    null;

void main() {
  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    bool reduceMotion = false,
  }) async {
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduceMotion),
                child: child!,
              ),
        ),
      ),
    );
    await tester.pump();
    return router;
  }

  /// The button's own loop never ends, so wait a fixed time instead: longer
  /// than a page change and the whole glow.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> tapButton(WidgetTester tester) async {
    await tester.tap(find.byType(GetNewReactionsButton));
    // Tab change, first frame of the Share tab, then half of the glow.
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('opens Share and glows once for about two seconds', (
    tester,
  ) async {
    final router = await pumpApp(tester);
    await tapButton(tester);
    expect(find.text('Share card').hitTestable(), findsOneWidget);
    expect(_glowing(tester), isTrue);

    await tester.pump(const Duration(milliseconds: 1100));
    expect(_glowing(tester), isFalse);
    expect(_outlined(tester), isFalse);

    // A normal tab change later does not start it again.
    router.go('/play');
    await settle(tester);
    router.go('/home');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(_glowing(tester), isFalse);
    await settle(tester);

    // Another tap on the button does.
    router.go('/play');
    await settle(tester);
    await tapButton(tester);
    expect(_glowing(tester), isTrue);
    await settle(tester);
  });

  testWidgets('leaves a page that was pushed on top of the tabs', (
    tester,
  ) async {
    final router = await pumpApp(tester);
    router.push('/matches');
    await settle(tester);
    expect(find.text('Matches'), findsOneWidget);
    await tapButton(tester);
    await settle(tester);
    expect(find.text('Matches'), findsNothing);
    expect(find.text('Share card').hitTestable(), findsOneWidget);
    expect(router.canPop(), isFalse);
  });

  testWidgets('shows a still outline with reduced motion', (tester) async {
    await pumpApp(tester, reduceMotion: true);
    await tapButton(tester);
    expect(_glowing(tester), isFalse);
    expect(_outlined(tester), isTrue);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(_outlined(tester), isFalse);
  });
}
