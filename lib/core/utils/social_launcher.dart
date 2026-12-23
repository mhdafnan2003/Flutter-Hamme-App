import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/app_user.dart';
import '../../utils/popups/app_snack_bar.dart';

enum SocialPlatform {
  instagram('Instagram'),
  snapchat('Snapchat');

  const SocialPlatform(this.label);

  final String label;

  Uri _appUri(String handle) => switch (this) {
    instagram => Uri.parse('instagram://user?username=$handle'),
    snapchat => Uri.parse('snapchat://add/$handle'),
  };

  Uri _webUri(String handle) => switch (this) {
    instagram => Uri.parse('https://www.instagram.com/$handle/'),
    snapchat => Uri.parse('https://www.snapchat.com/add/$handle'),
  };
}

/// The social accounts a person added, without "@" or spaces around them.
class SocialAccounts {
  SocialAccounts({String? instagram, String? snapchat})
    : _instagram = _clean(instagram),
      _snapchat = _clean(snapchat);

  SocialAccounts.of(AppUser user)
    : this(instagram: user.instagramId, snapchat: user.snapchatId);

  final String _instagram;
  final String _snapchat;

  static String _clean(String? value) =>
      (value ?? '').replaceAll('@', '').trim();

  String handle(SocialPlatform platform) =>
      platform == SocialPlatform.instagram ? _instagram : _snapchat;

  bool has(SocialPlatform platform) => handle(platform).isNotEmpty;

  bool get hasBoth => SocialPlatform.values.every(has);

  /// Instagram first, Snapchat when that is the only one, otherwise null.
  SocialPlatform? get preferred => SocialPlatform.values.where(has).firstOrNull;

  /// Opens the profile in the social app, or on the web when the app is
  /// missing or refuses the link. Returns whether anything opened.
  Future<bool> open(SocialPlatform platform) async {
    if (!has(platform)) return false;
    final handle = Uri.encodeComponent(this.handle(platform));
    return await _tryLaunch(platform._appUri(handle), onlyIfInstalled: true) ||
        await _tryLaunch(platform._webUri(handle));
  }

  /// Like [open], but tells the user when nothing opened.
  Future<void> openOrExplain(
    BuildContext context,
    SocialPlatform platform,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (await open(platform)) return;
    AppSnackBar.showOn(
      messenger,
      'Could not open ${platform.label}.',
      type: AppSnackBarType.error,
    );
  }

  static Future<bool> _tryLaunch(
    Uri uri, {
    bool onlyIfInstalled = false,
  }) async {
    try {
      if (onlyIfInstalled && !await canLaunchUrl(uri)) return false;
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (error) {
      debugPrint('Could not open social profile: $error');
      return false;
    }
  }
}
