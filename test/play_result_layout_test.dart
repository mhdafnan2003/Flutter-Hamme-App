import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/widgets/app_close_circle_button.dart';
import 'package:hamme_app/features/interactions/domain/repositories/interaction_repository.dart';
import 'package:hamme_app/features/shared/presentation/widgets/attention_effects.dart';
import 'package:hamme_app/features/play/presentation/screens/play_screen.dart';
import 'package:hamme_app/features/matches/presentation/screens/matches_screen.dart';
import 'package:hamme_app/features/matches/presentation/screens/match_reply_screen.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:hamme_app/features/play/presentation/widgets/match_success_overlay.dart';
import 'package:hamme_app/features/shared/presentation/widgets/hamme_bottom_nav_bar.dart';
import 'package:hamme_app/models/interaction_record.dart';
import 'package:hamme_app/models/interaction_result.dart';
import 'package:hamme_app/models/interaction_type.dart';
import 'package:hamme_app/models/play_limit_status.dart';
import 'package:hamme_app/models/vote_response.dart';
import 'package:hamme_app/providers/interaction_providers.dart';
import 'package:hamme_app/providers/billing_providers.dart';
import 'package:hamme_app/providers/play_limit_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safety_test_fakes.dart';
import 'social_launcher_fake.dart';

class _UnrestrictedLimit extends PlayLimitStatusNotifier {
  @override
  Future<PlayLimitStatus> build() async => PlayLimitStatus.unrestricted;
}

class _CooldownLimit extends PlayLimitStatusNotifier {
  @override
  Future<PlayLimitStatus> build() async => PlayLimitStatus(
    limited: true,
    isPro: false,
    viewsLeft: 0,
    maxCards: 20,
    resetAt: DateTime.now().add(const Duration(minutes: 3)),
    cooldownMinutes: 3,
  );
}

class _PendingRepository implements InteractionRepository {
  final pending = Completer<VoteResponse>();
  final calls = <String>[];
  @override
  Future<VoteResponse> respondToInteraction({
    String? targetUserId,
    String? interactionId,
    required InteractionType type,
    bool rewind = false,
  }) {
    calls.add('${interactionId ?? targetUserId}:$rewind');
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpScreen(
    WidgetTester tester,
    Widget screen,
    Size size, {
    double scale = 1,
    bool queue = false,
    bool cooldown = false,
    bool pro = false,
    _PendingRepository? repository,
    List<MatchRecord> matches = const [],
    List<InteractionRecord>? votes,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      await (FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      )).load();
      await (FontLoader('Nunito')..addFont(
        rootBundle.load('assets/fonts/Nunito-VariableFont_wght.ttf'),
      )).load();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...testSafetyOverrides(
            repository: FakeSafetyRepository(),
            matches: matches,
            votes:
                votes ??
                (queue
                    ? [
                      testVote('v1', from: 'u1').copyWith(
                        fromUserName: 'Aneet padda',
                        fromUserUsername: 'anei.pey',
                      ),
                    ]
                    : []),
          ),
          playLimitStatusProvider.overrideWith(
            cooldown ? _CooldownLimit.new : _UnrestrictedLimit.new,
          ),
          if (pro) isProProvider.overrideWithValue(true),
          interactionRepositoryProvider.overrideWithValue(
            repository ?? _PendingRepository(),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Nunito'),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  padding: const EdgeInsets.only(top: 59, bottom: 34),
                  viewPadding: const EdgeInsets.only(top: 59, bottom: 34),
                ),
                child: RepaintBoundary(
                  key: const Key('visual-boundary'),
                  child: child!,
                ),
              ),
          home: screen,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    if (!const bool.fromEnvironment('UI_SCREENSHOTS')) return;
    debugDisableShadows = false;
    final context = tester.element(find.byKey(const Key('visual-boundary')));
    await tester.runAsync(() async {
      for (final image in tester.widgetList<Image>(find.byType(Image))) {
        await precacheImage(image.image, context);
      }
    });
    void repaint(RenderObject object) {
      object.markNeedsPaint();
      object.visitChildren(repaint);
    }

    repaint(
      tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('visual-boundary')),
      ),
    );
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('visual-boundary')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory(
        '${Directory.systemTemp.path}/hamme-ui-review',
      )..createSync(recursive: true);
      File(
        '${directory.path}/app-$name.png',
      ).writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
    debugDisableShadows = true;
  }

  testWidgets(
    'Pro bypasses stale cooldown and rewind opens the poll directly',
    (tester) async {
      final repository = _PendingRepository();
      await pumpScreen(
        tester,
        const PlayScreen(),
        const Size(393, 852),
        queue: true,
        cooldown: true,
        pro: true,
        repository: repository,
      );
      expect(find.text('Play Now'), findsNothing);
      expect(find.text('Friend'), findsOneWidget);
      await tester.tap(find.text('Friend'));
      await tester.pump();
      expect(find.text('Not a Match!'), findsOneWidget);
      expect(find.byType(BounceEffect), findsOneWidget);
      expect(find.byType(PopShimmerEffect), findsOneWidget);
      await tester.tap(find.text('Rewind'));
      await tester.pump();
      expect(find.text('Not a Match!'), findsNothing);
      expect(find.text('Friend'), findsOneWidget);
      await tester.tap(find.text('Frenemy'));
      await tester.pump();
      expect(repository.calls, ['u1:false']);
      repository.pending.complete((
        result: InteractionResult(
          interaction: testVote('v1', from: 'u1'),
          matched: false,
        ),
        cardLimitStatus: PlayLimitStatus.unrestricted,
      ));
      await tester.pump();
      expect(repository.calls, ['u1:false', 'v1:true']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    },
  );

  for (final size in [
    const Size(393, 852),
    const Size(320, 640),
    const Size(320, 480),
  ]) {
    testWidgets(
      'non-match rewind and next profile fit at $size with actual Nunito',
      (tester) async {
        await pumpScreen(
          tester,
          Scaffold(
            body: const PlayScreen(),
            bottomNavigationBar: HammeBottomNavBar(
              currentIndex: 1,
              onTap: (_) {},
            ),
          ),
          size,
          queue: true,
        );
        expect(tester.takeException(), isNull);
        if (size.width == 393) {
          final card = tester.getRect(
            find.byKey(const Key('play-queue-front-card')),
          );
          expect(card.topLeft, const Offset(24, 260));
          expect(card.size, const Size(345, 187));
          expect(
            tester.getRect(find.byKey(const Key('play-queue-avatar'))).top,
            207,
          );
        }
        await screenshot(tester, 'queue-${size.width.toInt()}');
        await tester.ensureVisible(find.text('Friend'));
        await tester.tap(find.text('Friend'));
        await tester.pump();
        expect(find.text('Not a Match!'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await screenshot(
          tester,
          'nonmatch-${size.width.toInt()}-${size.height.toInt()}',
        );
        await tester.ensureVisible(find.text('See next profile'));
        expect(find.text('See next profile').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final (name, vote, link, label) in [
    (
      'Instagram when both are there',
      testVote('v1', from: 'u1').copyWith(
        fromUserInstagramId: 'ava.insta',
        fromUserSnapchatId: 'ava_snap',
      ),
      'instagram://user?username=ava.insta',
      "Open Voter u1's Instagram",
    ),
    (
      'Snapchat when it is the only one',
      testVote('v1', from: 'u1').copyWith(fromUserSnapchatId: 'ava_snap'),
      'snapchat://add/ava_snap',
      "Open Voter u1's Snapchat",
    ),
    ('nothing without an account', testVote('v1', from: 'u1'), null, null),
    (
      'nothing for an anonymous voter',
      testVote('v1', anonymous: true).copyWith(
        fromUserInstagramId: 'ava.insta',
        fromUserSnapchatId: 'ava_snap',
      ),
      null,
      null,
    ),
  ]) {
    testWidgets('tapping the photo or name opens $name', (tester) async {
      final semantics = tester.ensureSemantics();
      final opened = recordOpenedLinks(appInstalled: true);
      await pumpScreen(
        tester,
        const PlayScreen(),
        const Size(393, 852),
        votes: [vote],
      );
      final photo = find.byKey(const Key('play-queue-avatar'));
      if (label == null) {
        expect(find.bySemanticsLabel(RegExp('^Open ')), findsNothing);
      } else {
        expect(
          tester.getSemantics(find.bySemanticsLabel(label)),
          isSemantics(label: label, isButton: true, hasTapAction: true),
        );
      }
      // The whole round photo reacts, also near its edge.
      for (final spot in [
        tester.getCenter(photo),
        tester.getRect(photo).centerRight - const Offset(4, 0),
        if (vote.metadata == null)
          tester.getCenter(find.byKey(const Key('play-queue-name'))),
      ]) {
        opened.clear();
        await tester.tapAt(spot);
        await tester.pump();
        expect(opened, [if (link != null) link]);
      }
      expect(find.text('Friend'), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
      if (vote.metadata != null) await screenshot(tester, 'queue-anonymous');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('a new match opens Snapchat and closing it shows the next card', (
    tester,
  ) async {
    final opened = recordOpenedLinks(appInstalled: true);
    await pumpScreen(
      tester,
      const PlayScreen(),
      const Size(393, 852),
      votes: [
        testVote('v1', from: 'u1').copyWith(fromUserSnapchatId: 'ava_snap'),
        testVote('v2', from: 'u2'),
      ],
    );
    expect(find.text('Voter u1'), findsWidgets);
    await tester.tap(find.text('Crush'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Voter u1 also chose Crush.'), findsOneWidget);
    await tester.tap(find.text('Reply'));
    await tester.pump();
    expect(opened, ['snapchat://add/ava_snap']);

    await tester.tap(find.byType(AppCloseCircleButton));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('It’s a Match!'), findsNothing);
    expect(find.text('Voter u2'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  for (final size in [const Size(360, 852), const Size(320, 480)]) {
    testWidgets('success content and close remain usable at $size', (
      tester,
    ) async {
      var dismissed = false;
      final match = testNamedMatch('m1', userId: 'u1', name: 'Ava');
      await pumpScreen(
        tester,
        MatchSuccessOverlay(
          result: InteractionResult(
            interaction: testVote('v1', from: 'u1'),
            matched: true,
            match: match,
          ),
          currentUserImageUrl: null,
          onDismiss: () => dismissed = true,
        ),
        size,
      );
      expect(tester.takeException(), isNull);
      await screenshot(
        tester,
        'success-${size.width.toInt()}-${size.height.toInt()}',
      );
      expect(find.byType(AppCloseCircleButton).hitTestable(), findsOneWidget);
      await tester.tap(find.byType(AppCloseCircleButton));
      expect(dismissed, isTrue);
      // Reply replaced both old buttons; the close button is the way on.
      expect(find.text('Try Another Profile'), findsNothing);
      expect(find.text('Share this match with friends'), findsNothing);
      await tester.ensureVisible(find.text('Reply'));
      expect(find.text('Reply').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final size in [const Size(393, 852), const Size(320, 480)]) {
    testWidgets('anonymous success offers only Reveal (l4nUs) at $size', (
      tester,
    ) async {
      final match = testAnonymousMatch('a1');
      await pumpScreen(
        tester,
        MatchSuccessOverlay(
          result: InteractionResult(
            interaction: testVote('v1', from: 'u1'),
            matched: true,
            match: match,
          ),
          currentUserImageUrl: null,
          onDismiss: () {},
        ),
        size,
      );
      expect(tester.takeException(), isNull);
      await screenshot(
        tester,
        'success-anonymous-${size.width.toInt()}-${size.height.toInt()}',
      );
      expect(find.byKey(const Key('anonymous-avatar-blur')), findsOneWidget);
      expect(find.text('Try Another Profile'), findsNothing);
      expect(find.text('Share this match with friends'), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('reveal-button')));
      expect(
        find.byKey(const Key('reveal-button')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byType(AppCloseCircleButton).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final size in [const Size(393, 852), const Size(320, 480)]) {
    testWidgets('cooldown card and upgrade remain reachable at $size', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        Scaffold(
          body: const PlayScreen(),
          bottomNavigationBar: HammeBottomNavBar(
            currentIndex: 1,
            onTap: (_) {},
          ),
        ),
        size,
        cooldown: true,
      );
      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('You’ve seen all 20 free profiles\n'),
        findsOneWidget,
      );
      await screenshot(tester, 'cooldown-${size.width.toInt()}');
      await tester.ensureVisible(find.text('Play Now'));
      expect(find.text('Play Now').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('report sheet shows the design icons', (tester) async {
    await pumpScreen(
      tester,
      const PlayScreen(),
      const Size(393, 852),
      queue: true,
    );
    await tester.tap(find.byTooltip('Report or block Aneet padda'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final row = tester.getRect(find.text('Report user'));
    expect(row.left, 70);
    // Closer than a pixel to the design (672 and 736).
    expect(row.center.dy, closeTo(717, 1));
    expect(tester.getRect(find.text('Block user')).center.dy, closeTo(781, 1));
    await screenshot(tester, 'report-sheet');
    // A tap outside closes it.
    await tester.tapAt(const Offset(200, 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Report user'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('matches empty and populated render with actual fonts', (
    tester,
  ) async {
    await pumpScreen(tester, const MatchesScreen(), const Size(393, 852));
    await screenshot(tester, 'matches-empty');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await pumpScreen(
      tester,
      const MatchesScreen(),
      const Size(393, 852),
      matches: [
        testNamedMatch('m1', userId: 'u1', name: 'Christina'),
        testAnonymousMatch('a1'),
      ],
    );
    await screenshot(tester, 'matches-populated');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reply renders with actual fonts and images', (tester) async {
    await pumpScreen(
      tester,
      MatchReplyScreen(
        match: testNamedMatch('m1', userId: 'u1', name: 'Ava'),
        currentUserImageUrl: null,
      ),
      const Size(393, 852),
    );
    await screenshot(tester, 'reply-393');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('large text preserves play voting and result controls', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      const PlayScreen(),
      const Size(320, 480),
      scale: 1.5,
      queue: true,
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Friend'));
    await tester.tap(find.text('Friend'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('See next profile'));
    expect(find.text('See next profile').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
