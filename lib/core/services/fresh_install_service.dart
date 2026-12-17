import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Makes a reinstall start from a clean slate.
///
/// SharedPreferences is removed with the app (and Android backup of it is
/// turned off in the manifest), but the iOS Keychain — where
/// flutter_secure_storage keeps the login tokens — survives an uninstall.
/// Without this, a reinstall signed straight back into the old profile.
///
/// Must run before anything reads the tokens (the auth bootstrap).
class FreshInstallService {
  FreshInstallService({required FlutterSecureStorage secureStorage})
    : _secureStorage = secureStorage;

  final FlutterSecureStorage _secureStorage;

  static const String initializedKey = 'fresh_install_reset_done_v1';

  /// Returns true when this launch was treated as a fresh install and the
  /// saved login was cleared.
  Future<bool> resetIfFreshInstall() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(initializedKey) ?? false) return false;

    // An install that ran an earlier version already has preferences (every
    // version writes some on its first launch). That is an app update, not a
    // reinstall: keep the user signed in.
    final isFreshInstall = prefs.getKeys().isEmpty;
    if (isFreshInstall) {
      debugPrint('[FreshInstall] new installation: clearing saved login');
      try {
        await _secureStorage.deleteAll();
      } catch (e) {
        // A Keychain/Keystore item we cannot delete is no reason to block
        // startup; the auth bootstrap drops tokens the server rejects.
        debugPrint('[FreshInstall] could not clear secure storage: $e');
      }
    }
    await prefs.setBool(initializedKey, true);
    return isFreshInstall;
  }
}
