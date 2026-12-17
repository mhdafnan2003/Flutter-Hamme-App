import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/presentation/screens/account_suspended_screen.dart';
import '../features/auth/presentation/screens/terms_acceptance_screen.dart';
import '../features/onboarding/presentation/screens/community_rules_screen.dart';
import '../features/onboarding/presentation/screens/dob_screen.dart';
import '../features/onboarding/presentation/screens/name_screen.dart';
import '../features/home/presentation/screens/home_screen.dart';
import '../features/home/presentation/screens/share_playing_screen.dart';
import '../features/home/presentation/screens/share_preview_screen.dart';
import '../features/inbox/presentation/screens/inbox_screen.dart';
import '../features/matches/presentation/screens/matches_screen.dart';
import '../features/play/presentation/screens/play_screen.dart';
import '../features/onboarding/presentation/screens/profile_upload_screen.dart';
import '../features/onboarding/presentation/screens/pro_screen.dart';
import '../features/onboarding/presentation/screens/social_media_screen.dart';
import '../features/onboarding/presentation/screens/splash_screen.dart';
import '../features/profile/presentation/screens/profile_screen.dart';
import '../features/safety/presentation/screens/blocked_users_screen.dart';
import '../features/sender_hints/presentation/screens/sender_hints_screen.dart';
import '../models/match_record.dart';
import '../features/settings/presentation/screens/community_guidelines_screen.dart';
import '../features/settings/presentation/screens/notifications_settings_screen.dart';
import '../features/settings/presentation/screens/pause_link_screen.dart';
import '../features/shared/presentation/screens/main_shell.dart';
import '../providers/auth_providers.dart';
import '../providers/onboarding_providers.dart';
import 'route_paths.dart';

class RouterTransitionNotifier extends ChangeNotifier {
  final Ref _ref;

  RouterTransitionNotifier(this._ref) {
    _ref.listen<AuthStatus>(authStatusProvider, (_, __) {
      notifyListeners();
    });
    _ref.listen<AsyncValue<bool>>(onboardingCompletionProvider, (_, __) {
      notifyListeners();
    });
    _ref.listen<bool>(currentUserTermsAcceptedProvider, (_, __) {
      notifyListeners();
    });
    _ref.listen<AsyncValue<bool>>(accountSuspendedProvider, (_, __) {
      notifyListeners();
    });
  }
}

/// Decides where a navigation to [path] must go instead (null = allowed).
///
/// [termsAccepted] is false while the signed-in user still has to agree to
/// the current terms; they are held on the terms gate, except during the
/// sign-up hand-off (the account was created after agreeing on the
/// community rules step). [accountSuspended] shows the suspension notice
/// and nothing else.
String? resolveAuthRedirect({
  required AuthStatus authStatus,
  required bool onboardingComplete,
  required String path,
  required bool termsAccepted,
  required bool accountSuspended,
}) {
  if (accountSuspended) {
    return path == RoutePaths.accountSuspended
        ? null
        : RoutePaths.accountSuspended;
  }

  // The guidelines can be read at any time: during sign-up, from the terms
  // gate and from Settings.
  if (path == RoutePaths.communityGuidelines) return null;

  final isLoading = authStatus == AuthStatus.loading;
  final isOnboardingRoute = path.startsWith('/onboarding');
  final isAuthenticated = authStatus == AuthStatus.authenticated;
  final signedInHome = termsAccepted ? '/home' : RoutePaths.termsGate;

  if (isLoading) {
    return path == '/splash' || isOnboardingRoute ? null : '/splash';
  }

  if (path == '/splash') {
    return isAuthenticated ? signedInHome : '/onboarding/dob';
  }

  if (isAuthenticated && isOnboardingRoute) {
    final isAccountCreationHandoff =
        !onboardingComplete &&
        (path == '/onboarding/social_media' || path == '/onboarding/pro');
    return isAccountCreationHandoff ? null : signedInHome;
  }

  if (!isAuthenticated && !isOnboardingRoute) {
    return '/onboarding/dob';
  }

  if (!termsAccepted) {
    return path == RoutePaths.termsGate ? null : RoutePaths.termsGate;
  }

  if (path == RoutePaths.termsGate || path == RoutePaths.accountSuspended) {
    return '/home';
  }

  return null;
}

/// Exposed so code without a `BuildContext` (e.g. push notification tap
/// handling) can still navigate via `rootNavigatorKey.currentContext`.
final rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouterProvider = Provider<GoRouter>((ref) {
  final listenable = RouterTransitionNotifier(ref);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/splash',
    overridePlatformDefaultLocation: true,
    refreshListenable: listenable,
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/home'),
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/onboarding/dob', builder: (_, _) => const DobScreen()),
      GoRoute(
        path: RoutePaths.onboardingCommunityRules,
        builder: (_, _) => const CommunityRulesScreen(),
      ),
      GoRoute(path: '/onboarding/name', builder: (_, _) => const NameScreen()),
      GoRoute(
        path: '/onboarding/profile_upload',
        builder: (_, _) => const ProfileUploadScreen(),
      ),
      GoRoute(
        path: '/onboarding/social_media',
        builder: (_, _) => const SocialMediaScreen(),
      ),
      GoRoute(path: '/onboarding/pro', builder: (_, _) => const ProScreen()),
      GoRoute(
        path: '/pro',
        builder: (_, _) => const ProScreen(isOnboarding: false),
      ),
      GoRoute(
        path: RoutePaths.profile,
        builder: (_, _) => const ProfileScreen(),
      ),
      // Settings now live on the Profile page.
      GoRoute(
        path: RoutePaths.settings,
        redirect: (_, _) => RoutePaths.profile,
      ),
      GoRoute(
        path: RoutePaths.notifications,
        builder: (_, _) => const NotificationsSettingsScreen(),
      ),
      GoRoute(
        path: RoutePaths.pauseLink,
        builder: (_, _) => const PauseLinkScreen(),
      ),
      GoRoute(
        path: RoutePaths.communityGuidelines,
        builder: (_, _) => const CommunityGuidelinesScreen(),
      ),
      GoRoute(
        path: RoutePaths.blockedUsers,
        builder: (_, _) => const BlockedUsersScreen(),
      ),
      GoRoute(
        path: RoutePaths.termsGate,
        builder: (_, _) => const TermsAcceptanceScreen(),
      ),
      GoRoute(
        path: RoutePaths.accountSuspended,
        builder: (_, _) => const AccountSuspendedScreen(),
      ),
      GoRoute(path: '/matches', builder: (_, _) => const MatchesScreen()),
      GoRoute(
        path: RoutePaths.senderHints,
        // Opened with the match as `extra`; without it (e.g. a restored
        // route) there is nothing to show, so go back to the matches list.
        redirect: (_, state) => state.extra is MatchRecord ? null : '/matches',
        builder:
            (_, state) => SenderHintsScreen(match: state.extra! as MatchRecord),
      ),
      StatefulShellRoute.indexedStack(
        builder:
            (context, state, navigationShell) =>
                MainShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/play', builder: (_, _) => const PlayScreen()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/inbox', builder: (_, _) => const InboxScreen()),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/share',
        pageBuilder:
            (context, state) => CustomTransitionPage<void>(
              key: state.pageKey,
              opaque: false,
              transitionDuration: const Duration(milliseconds: 180),
              reverseTransitionDuration: const Duration(milliseconds: 160),
              child: const SharePreviewScreen(),
              transitionsBuilder:
                  (context, animation, secondaryAnimation, child) =>
                      FadeTransition(opacity: animation, child: child),
            ),
      ),
      GoRoute(
        path: '/share/playing',
        builder: (context, state) {
          final autoShare = state.uri.queryParameters['autoShare'] == 'true';
          final platform = state.uri.queryParameters['platform'];
          return SharePlayingScreen(autoShare: autoShare, platform: platform);
        },
      ),
    ],
    errorBuilder:
        (context, state) => Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'This link could not be opened.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    state.error?.toString() ??
                        'The requested page was not found.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () => context.go('/home'),
                    child: const Text('Go home'),
                  ),
                ],
              ),
            ),
          ),
        ),
    redirect: (_, state) {
      final authStatus = ref.read(authStatusProvider);
      final authState = ref.read(authControllerProvider);
      final onboardingComplete =
          ref.read(onboardingCompletionProvider).value ?? false;
      final termsAccepted = ref.read(currentUserTermsAcceptedProvider);
      final accountSuspended =
          ref.read(accountSuspendedProvider).valueOrNull ?? false;
      final isLoading = authStatus == AuthStatus.loading;
      final path = state.matchedLocation;

      debugPrint(
        '[Router] redirect check: path=$path, isLoading=$isLoading, '
        'hasSession=${authState.valueOrNull != null}, '
        'authStatus=$authStatus, onboardingComplete=$onboardingComplete, '
        'termsAccepted=$termsAccepted, accountSuspended=$accountSuspended',
      );

      return resolveAuthRedirect(
        authStatus: authStatus,
        onboardingComplete: onboardingComplete,
        path: path,
        termsAccepted: termsAccepted,
        accountSuspended: accountSuspended,
      );
    },
  );
});
