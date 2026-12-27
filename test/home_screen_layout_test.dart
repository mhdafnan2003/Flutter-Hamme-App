import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:hamme_app/features/home/presentation/screens/home_screen.dart';
import 'package:hamme_app/features/shared/presentation/widgets/hamme_bottom_nav_bar.dart';
import 'package:hamme_app/models/auth_session.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/utils/constants/image_strings.dart';
import 'package:hamme_app/utils/constants/text_strings.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'still_motion.dart';

class _SignedOutAuthController extends AuthController {
  @override
  Future<AuthSession?> build() async => null;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString: 'SHARE_LINK_BASE=https://example.test/poll',
    );
  });

  Future<void> pumpHome(WidgetTester tester, Size size) async {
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
          authControllerProvider.overrideWith(_SignedOutAuthController.new),
        ],
        child: MaterialApp(
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: const EdgeInsets.only(top: 59, bottom: 34),
                  viewPadding: const EdgeInsets.only(top: 59, bottom: 34),
                ),
                child: child!,
              ),
          home: Scaffold(
            body: const HomeScreen(),
            bottomNavigationBar: HammeBottomNavBar(
              currentIndex: 0,
              onTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the Figma home sections and two visible tabs', (
    tester,
  ) async {
    await pumpHome(tester, const Size(393, 852));

    expect(find.text('Step 1: Copy your link'), findsOneWidget);
    expect(find.text('Step 2: Share link to your story'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Inbox'), findsNothing);
    expect(tester.getCenter(find.text('Share')).dx, closeTo(113, 0.1));
    expect(tester.getCenter(find.text('Play')).dx, closeTo(285, 0.1));
    // No pencil on the card; the profile opens from the top bar.
    expect(find.bySemanticsLabel('Edit profile'), findsNothing);
    expect(find.text('Share!').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the Share action above navigation on a shorter phone', (
    tester,
  ) async {
    await pumpHome(tester, const Size(393, 740));

    final shareBottom = tester.getRect(find.text('Share!')).bottom;
    final navTop = tester.getRect(find.byType(HammeBottomNavBar)).top;
    expect(shareBottom, lessThan(navTop));
    expect(find.text('Share!').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the saved social handle without a duplicate prefix', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboarding_name': 'Taylor',
      'onboarding_username': '@taylor',
      'onboarding_social_platform': TTexts.socialSnapchat,
    });
    await pumpHome(tester, const Size(393, 852));
    expect(find.text('@taylor'), findsOneWidget);
    expect(find.text('Taylor'), findsOneWidget);
    final name = tester.getRect(find.text('Taylor'));
    final handle = tester.getRect(find.text('@taylor'));
    expect(name.height, closeTo(27, 0.1));
    expect(handle.height, closeTo(16, 0.1));
    expect(handle.top, closeTo(name.bottom, 0.1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('hides the username Hamme made up for a skipped handle', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'onboarding_name': 'Taylor',
      'onboarding_username': 'user1798383694904',
      'onboarding_social_platform': '',
    });
    await pumpHome(tester, const Size(393, 852));
    expect(find.text('Taylor'), findsOneWidget);
    expect(find.textContaining('user1798383694904'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows no social icon on the photo', (tester) async {
    SharedPreferences.setMockInitialValues({
      'onboarding_name': 'Taylor',
      'onboarding_username': '@taylor',
      'onboarding_social_platform': TTexts.socialInstagram,
    });
    await pumpHome(tester, const Size(393, 852));
    expect(find.text('@taylor'), findsOneWidget);
    for (final icon in [TImages.instagramIcon, TImages.snapchatIcon]) {
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Image && widget.image == AssetImage(icon),
        ),
        findsNothing,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap anywhere on the photo opens the gallery directly', (
    tester,
  ) async {
    final pickerCalls = <MethodCall>[];
    const picker = MethodChannel('plugins.flutter.io/image_picker');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(picker, (call) async {
      pickerCalls.add(call);
      return null; // The user closes the gallery without a pick.
    });
    addTearDown(() => messenger.setMockMethodCallHandler(picker, null));

    for (final size in const [Size(393, 852), Size(320, 568)]) {
      pickerCalls.clear();
      await pumpHome(tester, size);
      final photo = tester.getRect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Change profile photo',
        ),
      );
      expect(photo.size, const Size(120, 120));
      // The photo sticks out 53 px above the card: its upper part must react
      // to taps as well as the lower part on the card.
      for (final dy in [10.0, 40.0, 60.0, 110.0]) {
        await tester.tapAt(Offset(photo.center.dx, photo.top + dy));
        await tester.pumpAndSettle();
      }
      expect(pickerCalls.map((call) => call.method), [
        for (var i = 0; i < 4; i++) 'pickImage',
      ]);
      for (final call in pickerCalls) {
        expect((call.arguments as Map)['source'], ImageSource.gallery.index);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('keeps the photo and card where the design has them', (
    tester,
  ) async {
    Future<(double, double)> tops(Size size) async {
      await pumpHome(tester, size);
      final photo = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'Change profile photo',
      );
      return (
        tester.getRect(photo).top,
        tester.getRect(find.text('Step 1: Copy your link')).top,
      );
    }

    final tall = await tops(const Size(393, 852));
    expect(tall.$1, closeTo(149.8, 0.5));
    expect(tall.$2, closeTo(451.4, 0.5));
    final short = await tops(const Size(320, 568));
    expect(short.$1, closeTo(123, 0.5));
    expect(short.$2, closeTo(389, 0.5));
  });

  testWidgets('keeps Share reachable by scrolling on a narrow short phone', (
    tester,
  ) async {
    await pumpHome(tester, const Size(320, 568));
    await tester.scrollUntilVisible(
      find.text('Share!'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Share!').hitTestable(), findsOneWidget);
    expect(
      tester.getRect(find.text('Share!')).bottom,
      lessThan(tester.getRect(find.byType(HammeBottomNavBar)).top),
    );
    expect(tester.takeException(), isNull);
  });
}
