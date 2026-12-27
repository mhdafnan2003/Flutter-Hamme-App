import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The phone's own notification permission for Hamme.
class NotificationPermissionService {
  const NotificationPermissionService();

  static const MethodChannel _channel = MethodChannel('hamme/notifications');

  /// Whether the phone shows our notifications. Null when it can't be read,
  /// e.g. where Firebase isn't set up.
  Future<bool?> isAllowed() async {
    try {
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      return _isOn(settings.authorizationStatus);
    } catch (error) {
      debugPrint('[Push] could not read the permission: $error');
      return null;
    }
  }

  /// Shows the phone's "Allow notifications?" question. Returns at once,
  /// without a question, when the phone won't ask (again).
  Future<bool?> request() async {
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      return _isOn(settings.authorizationStatus);
    } catch (error) {
      debugPrint('[Push] permission request failed: $error');
      return null;
    }
  }

  /// Opens Hamme's notification page in the phone settings.
  Future<void> openPhoneSettings() async {
    try {
      await _channel.invokeMethod<void>('openSettings');
    } catch (error) {
      debugPrint('[Push] could not open the phone settings: $error');
    }
  }

  static bool _isOn(AuthorizationStatus status) =>
      status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;
}
