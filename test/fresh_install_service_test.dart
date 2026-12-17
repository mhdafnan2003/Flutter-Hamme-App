import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/services/fresh_install_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const storage = FlutterSecureStorage();
  const savedLogin = {'access_token': 'old-access', 'refresh_token': 'old-ref'};

  FreshInstallService service() =>
      FreshInstallService(secureStorage: storage);

  test('a fresh install clears a login left in the Keychain', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues(Map.of(savedLogin));

    expect(await service().resetIfFreshInstall(), isTrue);

    expect(await storage.read(key: 'access_token'), isNull);
    expect(await storage.read(key: 'refresh_token'), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(FreshInstallService.initializedKey), isTrue);
  });

  test('an app update keeps the user signed in', () async {
    // Earlier versions always wrote preferences on their first launch.
    SharedPreferences.setMockInitialValues({
      'installation_initialized_v1': true,
      'onboarding_complete': true,
    });
    FlutterSecureStorage.setMockInitialValues(Map.of(savedLogin));

    expect(await service().resetIfFreshInstall(), isFalse);

    expect(await storage.read(key: 'access_token'), 'old-access');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(FreshInstallService.initializedKey), isTrue);
  });

  test('later launches never clear the login', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await service().resetIfFreshInstall();

    // The user signs in during the first session.
    await storage.write(key: 'access_token', value: 'new-access');

    expect(await service().resetIfFreshInstall(), isFalse);
    expect(await storage.read(key: 'access_token'), 'new-access');
  });
}
