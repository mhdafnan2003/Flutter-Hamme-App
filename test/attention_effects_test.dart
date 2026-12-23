import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/features/play/presentation/widgets/play_cooldown_view.dart';
import 'package:hamme_app/features/shared/presentation/widgets/attention_effects.dart';
import 'package:hamme_app/models/play_limit_status.dart';

void main() {
  const box = Key('box');

  Future<void> pump(
    WidgetTester tester,
    Widget effect, {
    bool reduceMotion = false,
    bool visible = true,
  }) => tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(enabled: visible, child: Center(child: effect)),
      ),
    ),
  );

  Widget button(VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: const SizedBox(
      key: box,
      width: 200,
      height: 50,
      child: ColoredBox(color: Colors.purple),
    ),
  );

  final effects = <String, Widget Function(Widget)>{
    'bounce': (child) => BounceEffect(child: child),
    'pop': (child) => PopEffect(child: child),
    'grow and shake': (child) => GrowShakeEffect(child: child),
    'pop and light':
        (child) => PopShimmerEffect(
          borderRadius: BorderRadius.circular(25),
          child: child,
        ),
    'shimmer':
        (child) => ShimmerEffect(
          borderRadius: BorderRadius.circular(25),
          child: child,
        ),
  };

  testWidgets('the photo goes up 4 points and comes back', (tester) async {
    await pump(tester, BounceEffect(child: button(() {})));
    final rest = tester.getTopLeft(find.byKey(box)).dy;
    await tester.pump(AttentionEffects.bounceTime ~/ 2);
    expect(
      rest - tester.getTopLeft(find.byKey(box)).dy,
      closeTo(AttentionEffects.bounceHeight, 0.1),
    );
    await tester.pump(AttentionEffects.bounceTime ~/ 2);
    expect(tester.getTopLeft(find.byKey(box)).dy, closeTo(rest, 0.1));
  });

  testWidgets('the button pops to 1.05 and comes back', (tester) async {
    await pump(tester, PopEffect(child: button(() {})));
    double width() => tester.getRect(find.byKey(box)).width;
    expect(width(), closeTo(200, 0.1));
    await tester.pump(const Duration(milliseconds: 330));
    expect(width(), closeTo(200 * 0.986, 0.1));
    await tester.pump(const Duration(milliseconds: 160));
    expect(width(), closeTo(200 * 1.05, 0.1));
    await tester.pump(const Duration(milliseconds: 600));
    expect(width(), closeTo(200, 0.1));
  });

  testWidgets('"Who sent this" grows by 10%, shakes twice and rests', (
    tester,
  ) async {
    await pump(tester, GrowShakeEffect(child: button(() {})));
    // Length and tilt of the button's top edge.
    (double, double) edge() {
      final line =
          tester.getTopRight(find.byKey(box)) -
          tester.getTopLeft(find.byKey(box));
      return (line.distance, line.direction * 180 / math.pi);
    }

    var now = 0;
    for (final (at, width, tilt) in [
      (0, 200.0, 0.0),
      (450, 220.0, -2.0),
      (570, 220.0, 2.0),
      (700, 220.0, -2.0),
      (830, 220.0, 2.0),
      (1400, 200.0, 0.0),
      (1990, 200.0, 0.0),
    ]) {
      await tester.pump(Duration(milliseconds: at - now));
      now = at;
      expect(edge().$1, closeTo(width, 0.1), reason: 'width at $at ms');
      expect(edge().$2, closeTo(tilt, 0.05), reason: 'tilt at $at ms');
    }
  });

  testWidgets('stands still with Reduce Motion on an iPhone', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester, GrowShakeEffect(child: button(() {})));
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
  });

  testWidgets('the light crosses the button only during its sweep', (
    tester,
  ) async {
    final paint = find.descendant(
      of: find.byType(ShimmerEffect),
      matching: find.byType(CustomPaint),
    );
    await pump(tester, effects['shimmer']!(button(() {})));
    expect(paint, isNot(paints..clipRRect()));
    await tester.pump(AttentionEffects.shimmerSweep ~/ 2);
    expect(
      paint,
      paints
        ..clipRRect()
        ..rect(),
    );
    await tester.pump(AttentionEffects.shimmerSweep);
    expect(paint, isNot(paints..clipRRect()));
  });

  testWidgets('no light while the purchase is running', (tester) async {
    await pump(
      tester,
      ShimmerEffect(
        borderRadius: BorderRadius.circular(25),
        enabled: false,
        child: button(() {}),
      ),
    );
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
  });

  for (final MapEntry(key: name, value: wrap) in effects.entries) {
    testWidgets('$name keeps the size and the tap', (tester) async {
      var taps = 0;
      await pump(tester, wrap(button(() => taps++)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.getSize(find.byKey(box)), const Size(200, 50));
      await tester.tap(find.byKey(box));
      expect(taps, 1);
    });

    testWidgets('$name stands still with reduced motion or when hidden', (
      tester,
    ) async {
      int running() => SchedulerBinding.instance.transientCallbackCount;
      final child = button(() {});
      await pump(tester, wrap(child));
      expect(running(), greaterThan(0));
      await tester.pump(const Duration(milliseconds: 300));

      await pump(tester, wrap(child), visible: false);
      await tester.pump();
      expect(running(), 0);

      await pump(tester, wrap(child));
      expect(running(), greaterThan(0));

      await pump(tester, wrap(child), reduceMotion: true);
      await tester.pump();
      expect(running(), 0);
      final rect = tester.getRect(find.byKey(box));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.getRect(find.byKey(box)), rect);
      expect(rect.size, const Size(200, 50));
    });
  }

  testWidgets('the waiting page moves its photo and its Pro button', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayCooldownView(
            status: PlayLimitStatus(
              limited: true,
              isPro: false,
              viewsLeft: 0,
              maxCards: 20,
              resetAt: DateTime.now().add(const Duration(minutes: 60)),
              cooldownMinutes: 60,
            ),
            onCooldownEnd: () {},
          ),
        ),
      ),
    );
    expect(find.byType(BounceEffect), findsOneWidget);
    expect(find.byType(PopShimmerEffect), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
