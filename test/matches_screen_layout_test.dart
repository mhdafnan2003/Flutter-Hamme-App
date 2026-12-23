import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/widgets/animated_spoiler.dart';
import 'package:hamme_app/core/widgets/anonymous_photo.dart';
import 'package:hamme_app/features/matches/presentation/screens/matches_screen.dart';
import 'package:hamme_app/features/shared/presentation/widgets/get_new_reactions_button.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safety_test_fakes.dart';
import 'still_motion.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpMatches(
    WidgetTester tester,
    Size size, {
    List<MatchRecord> matches = const [],
    double textScale = 1,
    bool settle = true,
    FakeSafetyRepository? repository,
  }) async {
    await tester.runAsync(() async {
      await (FontLoader('Nunito')..addFont(
        rootBundle.load('assets/fonts/Nunito-VariableFont_wght.ttf'),
      )).load();
    });
    tester.view.devicePixelRatio = 1;
    useStillMotion(tester);
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...testSafetyOverrides(
            repository: repository ?? FakeSafetyRepository(),
            matches: matches,
          ),
        ],
        child: MaterialApp(
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: const EdgeInsets.only(top: 59, bottom: 34),
                  viewPadding: const EdgeInsets.only(top: 59, bottom: 34),
                  textScaler: TextScaler.linear(textScale),
                ),
                child: child!,
              ),
          home: const MatchesScreen(),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  testWidgets('places the empty page like the design', (tester) async {
    await pumpMatches(tester, const Size(393, 852));

    final title = tester.getRect(find.byKey(const Key('matches-empty-title')));
    expect(title.center.dy, closeTo(310, 3));
    final first = tester.getRect(find.byKey(const Key('matches-skeleton-0')));
    expect(first.left, 48);
    expect(first.top, closeTo(160, 1));
    expect(first.size, const Size(297, 56));
    final last = tester.getRect(find.byKey(const Key('matches-skeleton-8')));
    expect(last.top, closeTo(736, 2));
    final button = tester.getRect(find.byType(GetNewReactionsButton));
    expect(button.left, closeTo(28, 1));
    expect(button.center.dy, closeTo(624, 4));

    expect(find.text('Go play to find yours'), findsNothing);
    expect(find.text('Matches vanish after 24 hours'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blurs the empty rows more towards the bottom', (tester) async {
    await pumpMatches(tester, const Size(393, 852));

    final blurs = [
      for (var i = 0; i < 9; i++)
        (tester
                    .widget<Container>(find.byKey(Key('matches-skeleton-$i')))
                    .decoration!
                as BoxDecoration)
            .boxShadow!
            .single
            .blurRadius,
    ];
    expect(blurs.first, 0);
    expect(blurs.toSet().length, inInclusiveRange(3, 4));
    expect(blurs, [...blurs]..sort());
  });

  testWidgets('matches populated row geometry', (tester) async {
    await pumpMatches(
      tester,
      const Size(393, 852),
      matches: [testNamedMatch('match-1', userId: 'user-1', name: 'Christina')],
    );

    final avatar = tester.getRect(find.byKey(const Key('match-avatar')));
    final close = tester.getRect(find.byKey(const Key('match-close')));
    expect(avatar.topLeft, const Offset(24, 141));
    expect(avatar.size, const Size(52, 52));
    expect(close.topLeft, const Offset(329, 147));
    expect(close.size, const Size(40, 40));
    expect(find.text('Christina'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (size, textScale) in const [
    (Size(320, 568), 1.0),
    (Size(320, 568), 2.0),
    (Size(393, 852), 2.0),
    (Size(852, 393), 1.0),
  ]) {
    testWidgets('keeps the button reachable at $size, text x$textScale', (
      tester,
    ) async {
      await pumpMatches(tester, size, textScale: textScale);

      final button = find.byType(GetNewReactionsButton);
      if (size.height > 500 && textScale == 1) {
        expect(button.hitTestable(), findsOneWidget);
      }
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      expect(
        tester
            .getRect(
              find.text(
                'A match happens when someone\npicks the same option as you',
              ),
            )
            .bottom,
        lessThan(tester.getRect(button).top),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shows the account the person really added', (tester) async {
    MatchRecord match(String id, {String instagram = '', String snap = ''}) {
      final base = testNamedMatch(id, userId: 'user-$id', name: 'Name $id');
      return base.copyWith(
        matchedUser: base.matchedUser.copyWith(
          instagramId: instagram,
          snapchatId: snap,
          shareCode: 'code$id',
        ),
      );
    }

    await pumpMatches(
      tester,
      const Size(393, 852),
      matches: [
        match('1', snap: 'only.ghost'),
        match('2', instagram: 'snapper'),
        match('3', instagram: 'both.ig', snap: 'both.ghost'),
        match('4'),
      ],
    );
    expect(find.text('snap: only.ghost'), findsOneWidget);
    // A name that merely contains "snap" is still an Instagram account.
    expect(find.text('ig: snapper'), findsOneWidget);
    expect(find.text('ig: both.ig'), findsOneWidget);
    expect(find.text('@code4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows an anonymous row with a grey photo and purple text', (
    tester,
  ) async {
    await pumpMatches(
      tester,
      const Size(393, 852),
      matches: [testAnonymousMatch('a1')],
      settle: false,
    );
    final colors = [
      for (final cover in tester.widgetList<AnimatedSpoiler>(
        find.byType(AnimatedSpoiler),
      ))
        cover.particleColor,
    ];
    expect(colors, const [Color(0xFF9A66FF), Color(0xFF9A66FF)]);
    expect(find.byType(AnonymousPhoto), findsOneWidget);
    expect(find.textContaining('Anonymous'), findsNothing);
    expect(find.textContaining('@'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a removed match is gone for good, and back if saving failed', (
    tester,
  ) async {
    final repository = FakeSafetyRepository()..error = Exception('offline');
    await pumpMatches(
      tester,
      const Size(393, 852),
      matches: [testNamedMatch('match-1', userId: 'user-1', name: 'Christina')],
      repository: repository,
    );

    await tester.tap(find.byKey(const Key('match-close')));
    await tester.pumpAndSettle();
    expect(find.text('Christina'), findsOneWidget);
    expect(
      find.text("Couldn't remove this match. Please try again."),
      findsOneWidget,
    );

    repository.error = null;
    await tester.tap(find.byKey(const Key('match-close')));
    await tester.pumpAndSettle();
    expect(find.text('Christina'), findsNothing);
    expect(repository.calls, ['hideMatch:match-1', 'hideMatch:match-1']);
  });

  testWidgets('shows the empty page after the last match is closed', (
    tester,
  ) async {
    await pumpMatches(
      tester,
      const Size(393, 852),
      matches: [testNamedMatch('match-1', userId: 'user-1', name: 'Christina')],
    );
    expect(find.text('Matches vanish after 24 hours'), findsOneWidget);
    expect(find.byType(GetNewReactionsButton), findsNothing);

    await tester.tap(find.byKey(const Key('match-close')));
    await tester.pumpAndSettle();
    expect(find.byType(GetNewReactionsButton), findsOneWidget);
    expect(find.text('Matches vanish after 24 hours'), findsNothing);
  });
}
