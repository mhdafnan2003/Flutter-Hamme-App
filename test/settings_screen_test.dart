import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/features/profile/data/datasources/profile_remote_data_source.dart';
import 'package:hamme_app/features/profile/domain/repositories/profile_repository.dart';
import 'package:hamme_app/features/profile/presentation/screens/profile_screen.dart';
import 'package:hamme_app/features/settings/presentation/screens/community_guidelines_screen.dart';
import 'package:hamme_app/features/settings/presentation/screens/notifications_settings_screen.dart';
import 'package:hamme_app/features/settings/presentation/screens/pause_link_screen.dart';
import 'package:hamme_app/models/app_user.dart';
import 'package:hamme_app/models/auth_session.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/providers/profile_providers.dart';
import 'package:hamme_app/routes/route_paths.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedInAuthController extends AuthController {
  @override
  Future<AuthSession?> build() async => const AuthSession(
    user: AppUser(
      id: 'user-1',
      name: 'Harshit',
      email: '',
      instagramId: 'harshit',
      shareCode: 'harshit42',
    ),
    accessToken: 'access',
  );
}

/// Link pause backed by a value; [failNextSave] makes the next save throw.
class _FakeProfileRepository implements ProfileRepository {
  _FakeProfileRepository({this.paused = false});

  bool paused;
  bool failNextSave = false;
  final saves = <bool>[];
  Completer<void>? saveGate;

  @override
  Future<bool> getLinkPaused() async => paused;

  @override
  Future<bool> setLinkPaused(bool value) async {
    saves.add(value);
    await saveGate?.future;
    if (failNextSave) {
      failNextSave = false;
      throw Exception('offline');
    }
    paused = value;
    return paused;
  }

  @override
  Future<AppUser> getMe() => throw UnimplementedError();

  @override
  Future<AppUser> getPublicProfile(String shareCode) =>
      throw UnimplementedError();
}

void main() {
  setUpAll(() {
    dotenv.loadFromString(envString: 'SHOW_DEV_LOGOUT_BUTTON=false');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<ProviderContainer> pumpProfile(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(_SignedInAuthController.new),
      ],
    );
    addTearDown(container.dispose);
    // In the app the router keeps the signed-in session alive.
    container.listen(authControllerProvider, (_, _) {});
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('profile shows the name, poll handle and every setting', (
    tester,
  ) async {
    await pumpProfile(tester);

    expect(find.text('Harshit'), findsOneWidget);
    expect(find.text('@harshit42'), findsOneWidget);
    expect(find.text('Follow us on instagram'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Hamme Pro'), findsOneWidget);
    expect(find.text('Pause my link'), findsOneWidget);
    expect(find.text('Appearance'), findsNothing);

    await tester.scrollUntilVisible(find.text('Delete account'), 200);
    expect(find.text('More'), findsOneWidget);
    expect(find.text('I need help'), findsOneWidget);
    // Kept for App Review 1.2 even though the design leaves them out.
    expect(find.text('Community guidelines'), findsOneWidget);
    expect(find.text('Blocked users'), findsOneWidget);
    expect(find.text('Safety resources'), findsOneWidget);
    expect(find.text('Terms of use'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(find.text('Contact us'), findsNothing);
    expect(find.text('Report a safety concern'), findsNothing);
  });

  testWidgets('community guidelines open in the app', (tester) async {
    final router = GoRouter(
      initialLocation: RoutePaths.profile,
      routes: [
        GoRoute(
          path: RoutePaths.profile,
          builder: (_, _) => const ProfileScreen(),
        ),
        GoRoute(
          path: RoutePaths.communityGuidelines,
          builder: (_, _) => const CommunityGuidelinesScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_SignedInAuthController.new),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Community guidelines'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Community guidelines'));
    await tester.pumpAndSettle();

    expect(find.text('Zero tolerance'), findsOneWidget);
    expect(find.text('Not allowed on Hamme'), findsOneWidget);
  });

  testWidgets('I need help falls back to showing the address without a mail '
      'app', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const urlLauncher = MethodChannel('plugins.flutter.io/url_launcher');
    final launchedUrls = <String>[];
    messenger.setMockMethodCallHandler(urlLauncher, (call) async {
      launchedUrls.add((call.arguments as Map)['url'] as String);
      return false; // No mail app can take it.
    });
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(urlLauncher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await pumpProfile(tester);
    await tester.scrollUntilVisible(find.text('I need help'), 200);
    await tester.tap(find.text('I need help'));
    await tester.pumpAndSettle();

    final mail = Uri.parse(launchedUrls.single);
    expect(mail.scheme, 'mailto');
    expect(mail.path, 'support@hamme.app');
    expect(mail.query, startsWith('subject=Hamme%20support&body='));
    final body = Uri.decodeComponent(mail.query);
    expect(body, contains('safety concern'));
    expect(body, contains('Share code: harshit42'));
    expect(body, contains('User ID: user-1'));

    expect(find.text('Contact Hamme'), findsOneWidget);
    await tester.tap(find.text('Copy email'));
    await tester.pumpAndSettle();
    expect(find.text('Contact Hamme'), findsNothing);
    expect(find.text('Email address copied.'), findsOneWidget);
  });

  testWidgets('Follow us on instagram opens Hamme\'s Instagram', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const urlLauncher = MethodChannel('plugins.flutter.io/url_launcher');
    final launchedUrls = <String>[];
    messenger.setMockMethodCallHandler(urlLauncher, (call) async {
      if (call.method == 'launch') {
        launchedUrls.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(urlLauncher, null));

    await pumpProfile(tester);
    await tester.tap(find.text('Follow us on instagram'));
    await tester.pumpAndSettle();

    expect(launchedUrls.single, startsWith('https://www.instagram.com/'));
  });

  testWidgets('notifications show two switches; New reactions also sets '
      'matches', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: NotificationsSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reminders to post'), findsOneWidget);
    expect(find.text('New reactions'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(2));

    await tester.tap(find.byType(Switch).last);
    await tester.pump();

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('settings_message_notifications'), isFalse);
    expect(preferences.getBool('settings_match_notifications'), isFalse);
    expect(preferences.getBool('settings_reminder_notifications'), isTrue);

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(preferences.getBool('settings_reminder_notifications'), isFalse);
  });

  testWidgets('delete account asks for confirmation', (tester) async {
    await pumpProfile(tester);

    await tester.scrollUntilVisible(find.text('Delete account'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();

    expect(find.text('Delete account?'), findsOneWidget);
    expect(
      find.textContaining('This permanently deletes your profile'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Delete account?'), findsNothing);
  });

  group('pause my link', () {
    Future<_FakeProfileRepository> pumpPause(
      WidgetTester tester, {
      bool paused = false,
    }) async {
      final repository = _FakeProfileRepository(paused: paused);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [profileRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(home: PauseLinkScreen()),
        ),
      );
      await tester.pumpAndSettle();
      return repository;
    }

    bool switchValue(WidgetTester tester) =>
        tester.widget<Switch>(find.byType(Switch)).value;

    testWidgets('shows the saved state and saves a change', (tester) async {
      final repository = await pumpPause(tester);
      expect(find.text('Stop receiving reactions'), findsOneWidget);
      expect(switchValue(tester), isFalse);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(repository.saves, [true]);
      expect(switchValue(tester), isTrue);
    });

    testWidgets('flips at once and rolls back when saving fails', (
      tester,
    ) async {
      final repository =
          await pumpPause(tester)
            ..failNextSave = true
            ..saveGate = Completer<void>();

      await tester.tap(find.byType(Switch));
      await tester.pump();
      // Optimistic: on before the server answers.
      expect(switchValue(tester), isTrue);

      repository.saveGate!.complete();
      await tester.pumpAndSettle();

      expect(switchValue(tester), isFalse);
      expect(
        find.text('Could not pause your link. Please try again.'),
        findsOneWidget,
      );
    });
  });

  group('linkPausedFrom', () {
    test('reads the user object, the top level, and defaults to false', () {
      expect(
        ProfileRemoteDataSource.linkPausedFrom({
          'user': {'linkPaused': true},
        }),
        isTrue,
      );
      expect(
        ProfileRemoteDataSource.linkPausedFrom({'linkPaused': true}),
        isTrue,
      );
      expect(
        ProfileRemoteDataSource.linkPausedFrom({
          'user': {'id': 'u'},
        }),
        isFalse,
      );
      expect(ProfileRemoteDataSource.linkPausedFrom(null), isFalse);
    });
  });
}
