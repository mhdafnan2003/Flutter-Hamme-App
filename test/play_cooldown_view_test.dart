import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/features/play/presentation/screens/play_screen.dart';
import 'package:hamme_app/features/play/presentation/widgets/play_cooldown_view.dart';
import 'package:hamme_app/models/play_limit_status.dart';
import 'package:hamme_app/providers/play_limit_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safety_test_fakes.dart';

PlayLimitStatus _limited(DateTime resetAt) => PlayLimitStatus(
  limited: true,
  isPro: false,
  viewsLeft: 0,
  maxCards: 20,
  resetAt: resetAt,
  cooldownMinutes: 60,
);

/// The server still reports the limit until [open] is set.
class _SlowServer extends PlayLimitStatusNotifier {
  static bool open = false;
  static final _resetAt = DateTime.now();

  @override
  Future<PlayLimitStatus> build() async =>
      open ? PlayLimitStatus.unrestricted : _limited(_resetAt);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpView(
    WidgetTester tester,
    DateTime resetAt,
    VoidCallback onEnd, {
    Size size = const Size(393, 852),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayCooldownView(
            status: _limited(resetAt),
            onCooldownEnd: onEnd,
          ),
        ),
      ),
    );
  }

  testWidgets('a 60 minute wait counts down in hours, then minutes', (
    tester,
  ) async {
    Finder countdown(String pattern) =>
        find.textContaining(RegExp('Play Again in $pattern\$'));

    final now = DateTime.now();
    await pumpView(
      tester,
      now.add(const Duration(minutes: 60, seconds: 5)),
      () {},
    );
    expect(countdown(r'1:00:0\d'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    await pumpView(
      tester,
      now.add(const Duration(minutes: 59, seconds: 59)),
      () {},
    );
    expect(countdown(r'59:5\d'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('at zero it keeps asking and offers Try again', (tester) async {
    var asked = 0;
    await pumpView(
      tester,
      DateTime.now(),
      () => asked++,
      size: const Size(320, 568),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 1);
    expect(find.text('Try again'), findsNothing);

    await tester.pump(const Duration(seconds: 10));
    expect(asked, 2);
    await tester.ensureVisible(find.text('Try again'));
    await tester.pump();
    await tester.tap(find.text('Try again'));
    expect(asked, 3);
    expect(tester.takeException(), isNull);

    // Long after the first minute it still asks, but less often.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    final afterAMinute = asked;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 30));
    }
    expect(asked, afterAMinute + 10);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    expect(asked, afterAMinute + 10);
  });

  testWidgets('play resumes when the server ends the wait', (tester) async {
    _SlowServer.open = false;
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1290, 2796);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...testSafetyOverrides(
            repository: FakeSafetyRepository(),
            votes: [testVote('v1', from: 'u1')],
          ),
          playLimitStatusProvider.overrideWith(_SlowServer.new),
        ],
        child: const MaterialApp(home: PlayScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Two minutes at zero while the server still says no.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    expect(find.byType(PlayCooldownView), findsOneWidget);

    _SlowServer.open = true;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(PlayCooldownView), findsNothing);
    expect(find.text('Friend'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
