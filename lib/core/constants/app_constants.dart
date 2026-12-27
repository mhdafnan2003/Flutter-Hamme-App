import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter/foundation.dart';
import 'dart:io' show Platform;

/// Version of the Terms of Use / Community Guidelines users must agree to.
/// Bump together with the backend's `CURRENT_TERMS_VERSION`: every signed-in
/// user with an older (or no) accepted version is asked to agree again.
const int kCurrentTermsVersion = 1;

/// Youngest age onboarding accepts. The App Store listing is rated 18+
/// (App Review 1.2 for anonymous content); Google Play is rated 13+.
int get kMinimumAge => defaultTargetPlatform == TargetPlatform.iOS ? 18 : 13;

/// In-app contact for support and safety reports.
const String kSupportEmail = 'support@hamme.app';

const String kTermsOfUseUrl = 'https://www.hamme.app/terms-of-service';
const String kPrivacyPolicyUrl = 'https://www.hamme.app/privacy-policy';
const String kSafetyResourcesUrl = 'https://www.hamme.app/support';

/// Hamme's Instagram profile, opened by "Follow us on instagram" on the
/// Profile page until an owner sets another one in the admin panel (Settings).
const String kHammeInstagramUrl = 'https://www.instagram.com/hamme.app/';
const String kCommunityGuidelinesUrl =
    'https://www.hamme.app/community-guidelines';

final class AppConstants {
  static String get apiBaseUrl {
    final prod = dotenv.env['API_BASE_URL_PROD'];
    final explicit = dotenv.env['API_BASE_URL'];
    if (kReleaseMode && prod != null && prod.isNotEmpty) return prod;
    if (explicit != null && explicit.isNotEmpty) return explicit;

    final emulator = dotenv.env['API_BASE_URL_EMULATOR'];
    final device = dotenv.env['API_BASE_URL_DEVICE'];
    final web = dotenv.env['API_BASE_URL_WEB'];

    if (kIsWeb && web != null && web.isNotEmpty) return web;
    if (!kIsWeb && Platform.isAndroid) {
      // Real devices should use LAN IP; emulator URL is only fallback.
      if (device != null && device.isNotEmpty) return device;
      if (emulator != null && emulator.isNotEmpty) return emulator;
    }
    if (device != null && device.isNotEmpty) return device;
    return 'http://127.0.0.1:3000/api/v1';
  }

  static String get shareLinkBase =>
      dotenv.env['SHARE_LINK_BASE'] ?? 'https://app.hamme.link/poll';

  static String get appScheme => dotenv.env['APP_SCHEME'] ?? 'hamme';

  static String get appHost => dotenv.env['APP_HOST'] ?? 'app.hamme.link';

  static const String legacyAppHost = 'client-sigma-beryl-15.vercel.app';

  static bool isAppHost(String host) =>
      host == appHost || host == legacyAppHost;

  /// Developer-only control for replaying onboarding from an authenticated
  /// account. This is always disabled in release builds, regardless of env.
  static bool get showDeveloperLogoutButton =>
      !kReleaseMode && dotenv.env['SHOW_DEV_LOGOUT_BUTTON'] == 'true';

  /// The poll link as shown in the app, e.g. "hamme.app/u/govind4k7". Copy and
  /// share [buildUserCopyLink] instead.
  static String buildUserShareLink(String? shareCode) => buildUserShareUrl(
    shareCode,
  ).replaceFirst(RegExp(r'^https?://(www\.)?'), '');

  /// The poll link to copy and share, e.g. "https://hamme.app/u/govind4k7".
  /// Without https:// Snapchat takes a pasted link for a Google search. The
  /// site moves it to its www address.
  static String buildUserCopyLink(String? shareCode) =>
      buildUserShareUrl(shareCode).replaceFirst('://www.', '://');

  /// The full poll address, for code that needs a complete URL.
  static String buildUserShareUrl(String? shareCode) {
    final cleaned = (shareCode ?? '').trim().replaceAll('@', '');
    if (cleaned.isEmpty) {
      return shareLinkBase;
    }
    final base =
        shareLinkBase.endsWith('/')
            ? shareLinkBase.substring(0, shareLinkBase.length - 1)
            : shareLinkBase;
    return '$base/$cleaned';
  }
}
