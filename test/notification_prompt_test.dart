import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/services/notification_permission_service.dart';
import 'package:hamme_app/core/services/push_notification_service.dart';
import 'package:hamme_app/features/home/presentation/screens/home_screen.dart';
import 'package:hamme_app/features/matches/presentation/screens/matches_screen.dart';
import 'package:hamme_app/features/notifications/presentation/widgets/notification_prompt_host.dart';
import 'package:hamme_app/features/notifications/presentation/widgets/notification_prompt_sheet.dart';
import 'package:hamme_app/features/profile/presentation/screens/profile_screen.dart';
import 'package:hamme_app/features/shared/presentation/widgets/hamme_bottom_nav_bar.dart';
import 'package:hamme_app/features/shared/presentation/widgets/attention_effects.dart';
import 'package:hamme_app/models/app_user.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:hamme_app/models/interaction_type.dart';
import 'package:hamme_app/providers/notification_permission_providers.dart';
import 'package:hamme_app/providers/push_notification_providers.dart';
import 'package:hamme_app/providers/settings_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safety_test_fakes.dart';
import 'still_motion.dart';

/// A phone whose notification permission is a value. Its question, when it
/// [canAsk], is answered with [answer] after a person's reaction time.
class _FakePhone implements NotificationPermissionService {
  _FakePhone(this.allowed);

  bool? allowed;
  bool canAsk = true;
  bool answer = true;
  int questions = 0;
  int settingsOpened = 0;

  @override
  Future<bool?> isAllowed() async => allowed;

  @override
  Future<bool?> request() async {
    if (!canAsk) return allowed;
    questions++;
    // The controller measures real time.
    sleep(const Duration(milliseconds: 420));
    return allowed = answer;
  }

  @override
  Future<void> openPhoneSettings() async => settingsOpened++;
}

class _FakePush implements PushNotificationService {
  int registrations = 0;

  @override
  Future<void> registerToken() async => registrations++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSettings extends NotificationSettingsController {
  _FakeSettings(super.ref);

  @override
  Future<void> setNewReactions(bool value) async =>
      state = state.copyWith(messages: value, matches: value);

  @override
  Future<void> setReminders(bool value) async =>
      state = state.copyWith(reminders: value);
}

void main() {
  late _FakePush push;
  final boundaryKey = GlobalKey();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString:
          'SHARE_LINK_BASE=https://example.test/poll\n'
          'SHOW_DEV_LOGOUT_BUTTON=false',
    );
    push = _FakePush();
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    _FakePhone phone,
    Widget home, {
    Size size = const Size(393, 852),
    double textScale = 1,
    List<MatchRecord> matches = const [],
  }) async {
    await tester.runAsync(() async {
      await (FontLoader('Nunito')..addFont(
        rootBundle.load('assets/fonts/Nunito-VariableFont_wght.ttf'),
      )).load();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    useStillMotion(tester);
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ...testSafetyOverrides(
          repository: FakeSafetyRepository(),
          matches: matches,
        ),
        notificationPermissionServiceProvider.overrideWithValue(phone),
        pushNotificationServiceProvider.overrideWithValue(push),
        notificationSettingsProvider.overrideWith(_FakeSettings.new),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    padding: const EdgeInsets.only(top: 59, bottom: 34),
                    viewPadding: const EdgeInsets.only(top: 59, bottom: 34),
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: child!,
                ),
            home: home,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Widget shareTab({bool onShareTab = true}) => NotificationPromptHost(
    onShareTab: onShareTab,
    child: Scaffold(
      body: const HomeScreen(),
      bottomNavigationBar: HammeBottomNavBar(currentIndex: 0, onTap: (_) {}),
    ),
  );

  /// RENDER_UI=1 saves a picture to compare with the design.
  Future<void> render(WidgetTester tester, String name) async {
    if (Platform.environment['RENDER_UI'] != '1') return;
    await tester.runAsync(() async {
      for (final element in find.byType(Image).evaluate()) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory(
        '${Directory.systemTemp.path}/hamme-ui-review',
      );
      await directory.create(recursive: true);
      await File(
        '${directory.path}/notifications-$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  final sheet = find.byType(NotificationPromptSheet);
  final banner = find.byKey(const Key('turn-on-notifications'));

  Future<void> waitForSheet(WidgetTester tester) async {
    await tester.pump(NotificationPromptHost.delay);
    await tester.pumpAndSettle();
  }

  testWidgets('the sheet rises after 3 seconds, laid out like the design', (
    tester,
  ) async {
    final phone = _FakePhone(false);
    await pump(tester, phone, shareTab());

    await tester.pump(const Duration(milliseconds: 2500));
    expect(sheet, findsNothing);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(sheet, findsOneWidget);
    expect(tester.getTopLeft(sheet).dy, closeTo(195, 2));
    final circle = tester.getRect(
      find.byKey(const Key('notification-prompt-circle')),
    );
    expect(circle.center.dx, 196.5);
    expect(circle.top, closeTo(235, 2));
    final allow = tester.getRect(find.text('Allow'));
    expect(allow.center.dy, closeTo(763, 3));
    expect(
      find.ancestor(
        of: find.text('Allow'),
        matching: find.byType(PopShimmerEffect),
      ),
      findsOneWidget,
    );
    expect(phone.questions, 0);
    expect(tester.takeException(), isNull);
    await render(tester, 'sheet');
  });

  testWidgets('Allow asks the phone and registers for pushes', (tester) async {
    final phone = _FakePhone(false);
    await pump(tester, phone, shareTab());
    await waitForSheet(tester);

    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();

    expect(sheet, findsNothing);
    expect(phone.questions, 1);
    expect(phone.settingsOpened, 0);
    expect(push.registrations, 1);
  });

  testWidgets('Allow opens the phone settings when it was refused before', (
    tester,
  ) async {
    final phone = _FakePhone(false)..canAsk = false;
    final container = await pump(tester, phone, shareTab());
    await waitForSheet(tester);
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(phone.settingsOpened, 1);
    expect(container.read(notificationsOffProvider), isTrue);

    // Turned on there; the app notices when it comes back.
    phone.allowed = true;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(container.read(notificationsOffProvider), isFalse);
    expect(push.registrations, 1);
  });

  testWidgets('the sheet can be swiped away and does not return at once', (
    tester,
  ) async {
    final phone = _FakePhone(false);
    await pump(tester, phone, shareTab());
    await waitForSheet(tester);
    await tester.fling(sheet, const Offset(0, 500), 2000);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(phone.questions, 0);

    await waitForSheet(tester);
    expect(sheet, findsNothing);
  });

  test('the sheet returns once after a few days, then never', () async {
    expect(await NotificationPromptHistory.isDue(), isTrue);
    await NotificationPromptHistory.markShown();
    expect(await NotificationPromptHistory.isDue(), isFalse);

    final preferences = await SharedPreferences.getInstance();
    Future<void> daysPass() => preferences.setInt(
      'notification_prompt_shown_at_ms',
      DateTime.now()
          .subtract(NotificationPromptHistory.repeatAfter)
          .millisecondsSinceEpoch,
    );
    await daysPass();
    expect(await NotificationPromptHistory.isDue(), isTrue);
    await NotificationPromptHistory.markShown();
    await daysPass();
    expect(await NotificationPromptHistory.isDue(), isFalse);

    // A new onboarding on the same phone starts over.
    await NotificationPromptHistory.clear();
    expect(await NotificationPromptHistory.isDue(), isTrue);
  });

  for (final (name, allowed) in [('on', true), ('unknown', null)]) {
    testWidgets('no sheet and no banner while the permission is $name', (
      tester,
    ) async {
      await pump(tester, _FakePhone(allowed), shareTab());
      await waitForSheet(tester);
      expect(sheet, findsNothing);
      await pump(tester, _FakePhone(allowed), const MatchesScreen());
      expect(banner, findsNothing);
    });
  }

  testWidgets('waits while another tab or page is in view', (tester) async {
    final phone = _FakePhone(false);
    await pump(tester, phone, shareTab(onShareTab: false));
    await waitForSheet(tester);
    expect(sheet, findsNothing);

    await pump(tester, phone, shareTab());
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    await waitForSheet(tester);
    expect(sheet, findsNothing);

    navigator.pop();
    await tester.pumpAndSettle();
    await waitForSheet(tester);
    expect(sheet, findsOneWidget);
  });

  final matches = [
    for (var i = 0; i < 5; i++)
      MatchRecord(
        id: 'match-$i',
        type: InteractionType.values.first,
        matchedUser: AppUser(
          id: 'user-$i',
          name: 'Taylor Lee',
          email: '',
          instagramId: 'taylor',
          shareCode: 'taylor$i',
        ),
        createdAt: DateTime(2026),
      ),
  ];

  testWidgets('Matches shows the banner above the list', (tester) async {
    final phone = _FakePhone(false);
    await pump(tester, phone, const MatchesScreen(), matches: matches);

    expect(find.text('Get notified when you get new matches'), findsOneWidget);
    final card = tester.getRect(banner);
    expect(card.size, const Size(353, 99));
    expect(card.top, closeTo(132, 1));
    final photo = tester.getRect(find.byKey(const Key('match-avatar')).first);
    expect(photo.top - card.bottom, closeTo(24, 1));
    await render(tester, 'matches');

    await tester.tap(find.byType(CupertinoSwitch));
    await tester.pumpAndSettle();
    expect(phone.questions, 1);
    expect(banner, findsNothing);
  });

  testWidgets('Profile shows the banner, which stays when refused', (
    tester,
  ) async {
    final phone = _FakePhone(false)..answer = false;
    await pump(tester, phone, const ProfileScreen());

    expect(
      find.text('Get notified when you get new reactions'),
      findsOneWidget,
    );
    final card = tester.getRect(banner);
    expect(
      card.top,
      greaterThan(tester.getRect(find.text('Follow us on instagram')).bottom),
    );
    expect(card.bottom, lessThan(tester.getRect(find.text('Settings')).top));
    await render(tester, 'profile');

    await tester.tap(find.byType(CupertinoSwitch));
    await tester.pumpAndSettle();
    expect(phone.questions, 1);
    expect(banner, findsOneWidget);
    expect(
      tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).value,
      isFalse,
    );
  });

  testWidgets('the app switch alone also shows and hides the banner', (
    tester,
  ) async {
    final phone = _FakePhone(true);
    final container = await pump(tester, phone, const ProfileScreen());
    final settings = container.read(notificationSettingsProvider.notifier);
    expect(banner, findsNothing);

    // Only the story reminders: reactions still arrive.
    await settings.setReminders(false);
    await tester.pumpAndSettle();
    expect(banner, findsNothing);

    await settings.setNewReactions(false);
    await tester.pumpAndSettle();
    expect(banner, findsOneWidget);

    await tester.tap(banner);
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
    expect(container.read(notificationSettingsProvider).messages, isTrue);
    expect(container.read(notificationSettingsProvider).matches, isTrue);
    expect(container.read(notificationSettingsProvider).reminders, isFalse);
    expect(phone.questions, 0);
  });

  for (final (size, scale) in [
    (const Size(320, 568), 1.0),
    (const Size(360, 800), 1.0),
    (const Size(320, 568), 2.0),
    (const Size(393, 852), 2.0),
  ]) {
    testWidgets('fits $size at text size $scale', (tester) async {
      await pump(
        tester,
        _FakePhone(false),
        const MatchesScreen(),
        size: size,
        textScale: scale,
      );
      expect(banner, findsOneWidget);
      expect(tester.takeException(), isNull);
      await render(tester, 'matches-empty-${size.width.round()}-$scale');

      await pump(
        tester,
        _FakePhone(false),
        const ProfileScreen(),
        size: size,
        textScale: scale,
      );
      expect(tester.takeException(), isNull);

      await pump(
        tester,
        _FakePhone(false),
        shareTab(),
        size: size,
        textScale: scale,
      );
      await waitForSheet(tester);
      expect(sheet, findsOneWidget);
      await tester.ensureVisible(find.text('Allow'));
      await tester.pumpAndSettle();
      expect(find.text('Allow').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await render(tester, 'sheet-${size.width.round()}-$scale');
    });
  }
}
