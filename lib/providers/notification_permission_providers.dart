import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/notification_permission_service.dart';
import 'push_notification_providers.dart';
import 'settings_providers.dart';

final notificationPermissionServiceProvider =
    Provider<NotificationPermissionService>(
      (_) => const NotificationPermissionService(),
    );

/// Whether the phone allows our notifications: null until known. Read again
/// whenever the app comes back, e.g. from the phone settings.
class NotificationPermissionController extends StateNotifier<bool?>
    with WidgetsBindingObserver {
  NotificationPermissionController(this._ref) : super(null) {
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
  }

  /// An answer faster than this can't come from a person, so the phone did
  /// not show its question: it was refused before.
  static const _fastestAnswer = Duration(milliseconds: 400);

  final Ref _ref;

  NotificationPermissionService get _service =>
      _ref.read(notificationPermissionServiceProvider);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  Future<void> refresh() async => _apply(await _service.isAllowed());

  /// Asks for the permission, or opens the phone settings when the phone
  /// won't ask again.
  Future<void> turnOn() async {
    final watch = Stopwatch()..start();
    final allowed = await _service.request();
    if (!mounted) return;
    _apply(allowed);
    if (allowed != true && watch.elapsed < _fastestAnswer) {
      await _service.openPhoneSettings();
    }
  }

  void _apply(bool? allowed) {
    if (!mounted || allowed == null) return;
    final turnedOn = allowed && state == false;
    state = allowed;
    // iPhones may only hand out a push token once notifications are allowed.
    if (turnedOn) {
      unawaited(_ref.read(pushNotificationServiceProvider).registerToken());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

final notificationPermissionProvider =
    StateNotifierProvider<NotificationPermissionController, bool?>(
      NotificationPermissionController.new,
    );

/// True when reactions and matches can't reach the user: the phone blocks our
/// notifications, or "New reactions" is off in the app. Turning off only
/// "Reminders to post" doesn't count. False while the permission is unknown
/// and nothing is off in the app.
final notificationsOffProvider = Provider<bool>((ref) {
  final settings = ref.watch(notificationSettingsProvider);
  return ref.watch(notificationPermissionProvider) == false ||
      !settings.messages ||
      !settings.matches;
});

/// Turns on whatever is off: the switch in the app, then the phone's
/// permission.
Future<void> turnOnNotifications(WidgetRef ref) async {
  final settings = ref.read(notificationSettingsProvider);
  final permission = ref.read(notificationPermissionProvider.notifier);
  final needsPermission = ref.read(notificationPermissionProvider) == false;
  if (!settings.messages || !settings.matches) {
    // Shown at once and sent to the server in the background.
    unawaited(
      ref.read(notificationSettingsProvider.notifier).setNewReactions(true),
    );
  }
  if (needsPermission) await permission.turnOn();
}

/// When and how often the "Allow notifications" sheet was shown on this phone.
abstract final class NotificationPromptHistory {
  static const _shownAtKey = 'notification_prompt_shown_at_ms';
  static const _shownCountKey = 'notification_prompt_shown_count';

  /// The sheet after onboarding, and one reminder; from then on only the
  /// banners on Matches and Profile are left.
  static const maxShown = 2;

  /// How long the sheet stays away after it was closed or refused.
  static const repeatAfter = Duration(days: 3);

  static Future<bool> isDue() async {
    final preferences = await SharedPreferences.getInstance();
    final shownAt = preferences.getInt(_shownAtKey);
    if (shownAt == null) return true;
    if ((preferences.getInt(_shownCountKey) ?? 1) >= maxShown) return false;
    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(shownAt),
    );
    // Negative when the phone's clock was moved back.
    return age.isNegative || age >= repeatAfter;
  }

  static Future<void> markShown() async {
    final preferences = await SharedPreferences.getInstance();
    final count = preferences.getInt(_shownCountKey) ?? 0;
    await preferences.setInt(_shownCountKey, count + 1);
    await preferences.setInt(
      _shownAtKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Call when the session ends, so the next onboarding shows the sheet.
  static Future<void> clear() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_shownAtKey);
    await preferences.remove(_shownCountKey);
  }
}
