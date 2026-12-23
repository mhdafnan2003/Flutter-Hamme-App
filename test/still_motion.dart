import 'package:flutter_test/flutter_test.dart';

/// Turns on the phone's reduced-motion setting for one test. The attention
/// effects loop for ever, so `pumpAndSettle` never ends while they run, and
/// measured positions would depend on the moment.
void useStillMotion(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}
