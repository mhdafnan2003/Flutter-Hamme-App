import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'routes/app_router.dart';
import 'utils/popups/app_snack_bar.dart';
import 'utils/theme/theme.dart';
import 'providers/deferred_interaction_provider.dart';
import 'providers/interaction_providers.dart';
import 'providers/billing_providers.dart';
import 'providers/settings_providers.dart';
import 'providers/push_notification_providers.dart';
import 'core/services/consumed_reveal_tokens.dart';
import 'core/services/deep_link_parser.dart';
import 'core/services/install_referrer_service.dart';

class HammeApp extends ConsumerStatefulWidget {
  const HammeApp({super.key});

  @override
  ConsumerState<HammeApp> createState() => _HammeAppState();
}

class _HammeAppState extends ConsumerState<HammeApp> {
  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  final InstallReferrerService _installReferrerService =
      InstallReferrerService();
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  bool _referrerChecked = false;

  @override
  void initState() {
    super.initState();
    _initDeepLinks();
    _initInstallReferrer();
    _initPushNotifications();
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    super.dispose();
  }

  void _initDeepLinks() {
    _appLinks = AppLinks();

    // Since app_links 6, uriLinkStream also delivers the link that launched
    // the app (Android and iOS buffer it until the first listen). Reading
    // getInitialLink() as well handled every cold-start link twice, and
    // getInitialLink() keeps returning that same link for the life of the
    // process. Listen to the stream only: each link arrives exactly once.
    _linkSubscription = _appLinks.uriLinkStream.listen(
      (uri) => unawaited(_handleDeepLink(uri)),
      onError: (Object e) => debugPrint('[DeepLink] stream error: $e'),
    );
  }

  Future<void> _handleDeepLink(Uri uri) async {
    debugPrint('[DeepLink] Incoming: $uri');
    final payload = parseDeepLink(uri);
    if (payload == null || payload.isEmpty) return;
    await _applyDeferredPayload(payload, source: 'DeepLink');
  }

  /// Hands a link's data to the deferred providers that act on it once the
  /// user is signed in. A reveal token this install already used is dropped.
  Future<void> _applyDeferredPayload(
    DeepLinkPayload payload, {
    required String source,
    bool keepExistingToken = false,
  }) async {
    final token = payload.token;
    final tokenUsed =
        token != null && await ConsumedRevealTokens.contains(token);
    if (!mounted) return;
    if (tokenUsed) {
      debugPrint('[$source] ignoring already used reveal token');
    } else if (token != null) {
      final existing = ref.read(deferredInteractionTokenProvider);
      if (!keepExistingToken || existing == null) {
        ref.read(deferredInteractionTokenProvider.notifier).state = token;
      }
    }
    if (payload.shareCode != null) {
      ref.read(deferredShareCodeProvider.notifier).state = payload.shareCode;
    }
    if (payload.type != null) {
      ref.read(deferredInteractionTypeProvider.notifier).state = payload.type;
    }
    debugPrint(
      '[$source] parsed: code=${payload.shareCode} '
      'type=${payload.type?.name} token=${token != null}',
    );
  }

  Future<void> _initPushNotifications() async {
    try {
      final pushService = ref.read(pushNotificationServiceProvider);
      await pushService.initialize();
      await pushService.handleInitialMessage();
    } catch (e) {
      debugPrint('[Push] initialization skipped: $e');
    }
  }

  // Play returns the same install referrer on every launch for the life of the
  // install, but its reveal token is only valid for minutes after the web vote.
  // Replaying it re-sent POST /interactions/finalize (and with it "It's a
  // match!" pushes) on every cold start. Apply it only shortly after it is
  // first seen; the window still covers a relaunch mid-onboarding.
  static const String _referrerMarkerKey = 'install_referrer_marker';
  static const String _referrerFirstSeenKey = 'install_referrer_first_seen_ms';
  static const Duration _referrerReplayWindow = Duration(minutes: 30);

  Future<bool> _isFreshReferrer(InstallReferrerPayload payload) async {
    final marker = '${payload.token}|${payload.shareCode}|${payload.type}';
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      final firstSeen = prefs.getInt(_referrerFirstSeenKey);
      if (prefs.getString(_referrerMarkerKey) == marker && firstSeen != null) {
        return now - firstSeen <= _referrerReplayWindow.inMilliseconds;
      }
      await prefs.setString(_referrerMarkerKey, marker);
      await prefs.setInt(_referrerFirstSeenKey, now);
    } catch (e) {
      debugPrint('[InstallReferrer] could not track replays: $e');
    }
    return true;
  }

  Future<void> _initInstallReferrer() async {
    if (_referrerChecked) return;
    _referrerChecked = true;

    final payload = await _installReferrerService.readPayload();
    if (payload == null || !payload.hasUsefulData) return;
    if (!await _isFreshReferrer(payload)) {
      debugPrint('[InstallReferrer] ignoring replayed referrer');
      return;
    }

    // Only apply the install referrer token if no live deep-link token is
    // already set. The Play Store caches the referrer permanently, so it would
    // otherwise overwrite a fresh token delivered via deep link after the user
    // clears app data and polls again. A token already finalized is dropped.
    await _applyDeferredPayload(
      DeepLinkPayload(
        token: _nonEmpty(payload.token),
        shareCode: _nonEmpty(payload.shareCode),
        type: parseInteractionType(payload.type),
      ),
      source: 'InstallReferrer',
      keepExistingToken: true,
    );
  }

  static String? _nonEmpty(String? value) =>
      value == null || value.isEmpty ? null : value;

  @override
  Widget build(BuildContext context) {
    ref.watch(billingControllerProvider);
    // Initialize the deferred interaction finalizer to listen for tokens
    ref.watch(deferredInteractionFinalizerProvider);
    ref.listen<String?>(deferredInteractionErrorProvider, (_, message) {
      if (message == null || message.isEmpty) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final messenger = _scaffoldMessengerKey.currentState;
        if (messenger == null) return;
        AppSnackBar.showOn(
          messenger,
          message,
          type: AppSnackBarType.error,
          duration: const Duration(seconds: 5),
        );
        ref.read(deferredInteractionErrorProvider.notifier).state = null;
      });
    });

    return MaterialApp.router(
      title: 'Hamme',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      theme: TAppTheme.lightTheme,
      darkTheme: TAppTheme.darkTheme,
      themeMode: ref.watch(themeModeProvider),
      routerConfig: ref.watch(appRouterProvider),
    );
  }
}
