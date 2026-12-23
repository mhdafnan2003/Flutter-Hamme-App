import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hamme_app/core/widgets/app_close_circle_button.dart';
import 'package:hamme_app/models/interaction_type.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/features/matches/presentation/screens/match_reply_screen.dart';
import 'package:hamme_app/features/play/presentation/widgets/match_success_overlay.dart';

import 'safety_test_fakes.dart';
import 'social_launcher_fake.dart';
import 'still_motion.dart';

void main() {
  MatchRecord matchWithBothAccounts() {
    final base = testNamedMatch('m1', userId: 'u1', name: 'Ava');
    return base.copyWith(
      matchedUser: base.matchedUser.copyWith(snapchatId: 'sam_snap'),
    );
  }

  Future<void> pumpReply(
    WidgetTester tester,
    Size size, {
    MatchRecord? match,
    double scale = 1,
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
      MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                padding: const EdgeInsets.only(top: 59, bottom: 34),
                viewPadding: const EdgeInsets.only(top: 59, bottom: 34),
              ),
              child: child!,
            ),
        home: MatchReplyScreen(
          match:
              match ?? testNamedMatch('match-1', userId: 'user-1', name: 'Ava'),
          currentUserImageUrl: null,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('places the match card, platform pill, and reply like Figma', (
    tester,
  ) async {
    await pumpReply(
      tester,
      const Size(393, 852),
      match: matchWithBothAccounts(),
    );

    final avatars = tester.getRect(find.byType(MatchAvatarPair));
    final card = tester.getRect(find.byKey(const Key('match-reply-card')));
    final pill = tester.getRect(find.byKey(const Key('match-social-pill')));
    final button = tester.getRect(find.byKey(const Key('match-reply-button')));
    expect(
      tester.getRect(find.byType(AppCloseCircleButton)).topLeft,
      const Offset(333, 78),
    );
    expect(avatars.left, closeTo(84, 0.1));
    expect(avatars.top, closeTo(200, 0.1));
    // The keyed inner card is inset by the 8 px outer border.
    expect(card.left, closeTo(24, 0.1));
    expect(card.top, closeTo(266, 0.1));
    expect(card.width, closeTo(345, 0.1));
    expect(card.height, closeTo(209, 0.1));
    expect(pill.left, closeTo(155, 0.5));
    expect(pill.top, closeTo(531, 0.1));
    expect(pill.width, closeTo(84, 0.1));
    expect(pill.height, closeTo(38, 0.1));
    expect(button.left, closeTo(32, 0.1));
    expect(button.top, closeTo(585, 0.1));
    expect(button.width, closeTo(329, 0.1));
    expect(button.height, closeTo(62, 0.1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps match details usable on a compact phone', (tester) async {
    await pumpReply(tester, const Size(320, 640));

    expect(find.text('Reply'), findsOneWidget);
    expect(find.byKey(const Key('match-social-pill')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('switches the Reply platform when both accounts exist', (
    tester,
  ) async {
    final base = testNamedMatch('m1', userId: 'u1');
    await pumpReply(
      tester,
      const Size(393, 852),
      match: base.copyWith(
        matchedUser: base.matchedUser.copyWith(snapchatId: 'sam_snap'),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Reply on Snapchat'));
    await tester.pump();
    var icon = tester.widget<Image>(
      find.descendant(
        of: find.byType(ElevatedButton),
        matching: find.byType(Image),
      ),
    );
    expect(icon.image, const AssetImage('assets/icons/snap-fill.png'));
    await tester.tap(find.bySemanticsLabel('Reply on Instagram'));
    await tester.pump();
    icon = tester.widget<Image>(
      find.descendant(
        of: find.byType(ElevatedButton),
        matching: find.byType(Image),
      ),
    );
    expect(
      icon.image,
      const AssetImage('assets/icons/insta-outline-white.png'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('one account needs no switch and sits like Figma screen 8', (
    tester,
  ) async {
    await pumpReply(tester, const Size(393, 852));
    expect(find.byKey(const Key('match-social-pill')), findsNothing);
    final card = tester.getRect(find.byKey(const Key('match-reply-card')));
    final button = tester.getRect(find.byKey(const Key('match-reply-button')));
    // 40 px below the card's outer border.
    expect(button.top - card.bottom, closeTo(48, 0.1));
    expect(button.size, const Size(329, 62));
    final style =
        tester
            .widget<ButtonStyleButton>(
              find.descendant(
                of: find.byKey(const Key('match-reply-button')),
                matching: find.bySubtype<ButtonStyleButton>(),
              ),
            )
            .style!;
    expect(style.side?.resolve({}), BorderSide.none);
  });

  testWidgets('Reply opens the right account', (tester) async {
    final opened = recordOpenedLinks(appInstalled: true);
    final both = matchWithBothAccounts();
    Future<void> reply() async {
      await tester.tap(find.text('Reply'));
      await tester.pump();
    }

    await pumpReply(tester, const Size(393, 852), match: both);
    await reply();
    await tester.tap(find.bySemanticsLabel('Reply on Snapchat'));
    await tester.pump();
    await reply();
    await pumpReply(
      tester,
      const Size(393, 852),
      match: both.copyWith(
        matchedUser: both.matchedUser.copyWith(instagramId: ''),
      ),
    );
    await reply();
    expect(opened, [
      'instagram://user?username=sam',
      'snapchat://add/sam_snap',
      'snapchat://add/sam_snap',
    ]);
  });

  testWidgets('Reply explains a match without any account', (tester) async {
    final opened = recordOpenedLinks(appInstalled: true);
    final base = testNamedMatch('m1', userId: 'u1');
    await pumpReply(
      tester,
      const Size(393, 852),
      match: base.copyWith(
        matchedUser: base.matchedUser.copyWith(instagramId: ''),
      ),
    );
    await tester.tap(find.text('Reply'));
    await tester.pump();
    expect(
      find.text('This match hasn’t added an Instagram or Snapchat handle yet.'),
      findsOneWidget,
    );
    expect(opened, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('every match type has its own colors and choice', (tester) async {
    for (final (type, choice, top, main) in [
      (InteractionType.crush, 'Crush', 0xFFCF59E7, 0xFFFF3C9E),
      (InteractionType.friend, 'Friend', 0xFF00D1FF, 0xFF0066FF),
      (InteractionType.frenemy, 'Frenemy', 0xFFA5A5D7, 0xFF676798),
    ]) {
      final theme = MatchThemeConfig.fromType(type);
      expect(theme.bgGradient, [Color(top), Color(main)]);
      expect(theme.solidBorder, Color(main));
      await pumpReply(
        tester,
        const Size(393, 852),
        match: matchWithBothAccounts().copyWith(type: type),
      );
      expect(find.text('Ava also chose $choice.'), findsOneWidget);
      expect(find.text('You both want the same thing.'), findsOneWidget);
    }
  });

  testWidgets('keeps anonymous profiles hidden and offers no Reply', (
    tester,
  ) async {
    await pumpReply(
      tester,
      const Size(320, 480),
      match: testAnonymousMatch('a1'),
      scale: 1.5,
    );
    expect(find.byKey(const Key('match-social-pill')), findsNothing);
    expect(find.text('Reply'), findsNothing);
    expect(find.byType(AppCloseCircleButton).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('close stays tappable above scrolling content on short phones', (
    tester,
  ) async {
    await pumpReply(tester, const Size(320, 480), scale: 1.5);
    expect(find.byType(AppCloseCircleButton).hitTestable(), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -180),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppCloseCircleButton).hitTestable(), findsOneWidget);
    expect(find.text('Reply').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('falls back after available social handles change', (
    tester,
  ) async {
    final base = testNamedMatch('m1', userId: 'u1');
    await pumpReply(
      tester,
      const Size(393, 852),
      match: base.copyWith(
        matchedUser: base.matchedUser.copyWith(snapchatId: 'sam_snap'),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Reply on Snapchat'));
    await tester.pump();
    await pumpReply(tester, const Size(393, 852), match: base);
    final icon = tester.widget<Image>(
      find.descendant(
        of: find.byType(ElevatedButton),
        matching: find.byType(Image),
      ),
    );
    expect(
      icon.image,
      const AssetImage('assets/icons/insta-outline-white.png'),
    );
  });

  testWidgets('empty Instagram handle falls back to registered Snapchat', (
    tester,
  ) async {
    final base = testNamedMatch('m1', userId: 'u1');
    await pumpReply(
      tester,
      const Size(393, 852),
      match: base.copyWith(
        matchedUser: base.matchedUser.copyWith(
          instagramId: ' @ ',
          snapchatId: 'sam_snap',
        ),
      ),
    );
    final icon = tester.widget<Image>(
      find.descendant(
        of: find.byType(ElevatedButton),
        matching: find.byType(Image),
      ),
    );
    expect(icon.image, const AssetImage('assets/icons/snap-fill.png'));
  });
  testWidgets(
    'anonymous match offers Who sent this instead of Reply (design l4nUs)',
    (tester) async {
      await pumpReply(
        tester,
        const Size(393, 852),
        match: testAnonymousMatch('a1'),
      );
      // Same column as a named match: the Who sent this pill takes Reply's place.
      final card = tester.getRect(find.byKey(const Key('match-reply-card')));
      final hints = tester.getRect(find.byKey(const Key('reveal-button')));
      expect(find.text('Reply'), findsNothing);
      expect(find.text('Who sent this'), findsOneWidget);
      expect(find.text('Reveal'), findsNothing);
      expect(find.text('See hints'), findsNothing);
      expect(find.text('PRO'), findsNothing);
      expect(find.byKey(const Key('anonymous-avatar-blur')), findsOneWidget);
      expect(hints.left, closeTo(32, 0.1));
      expect(hints.width, closeTo(329, 0.1));
      expect(hints.height, closeTo(62, 0.1));
      expect(hints.top - card.bottom, closeTo(48, 0.1));
      expect(hints.bottom, lessThanOrEqualTo(852 - 34));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('named matches never show Who sent this', (tester) async {
    await pumpReply(tester, const Size(393, 852));
    expect(find.byKey(const Key('reveal-button')), findsNothing);
    expect(find.byKey(const Key('anonymous-avatar-blur')), findsNothing);
  });
}
