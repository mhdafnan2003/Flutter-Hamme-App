import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/constants/community_rules.dart';
import '../../../../core/utils/link_launcher.dart';
import '../../../../providers/app_links_provider.dart';
import '../../../../providers/auth_providers.dart';
import '../../../../providers/onboarding_providers.dart';
import '../../../../routes/route_paths.dart';
import '../../../../utils/constants/colors.dart';
import '../../../../utils/constants/fonts.dart';
import '../../../../utils/constants/text_strings.dart';
import '../../../../utils/popups/app_snack_bar.dart';
import '../../../notifications/presentation/widgets/turn_on_notifications_banner.dart';
import '../../../settings/presentation/widgets/delete_account_dialog.dart';
import '../../../settings/presentation/widgets/settings_page_scaffold.dart';
import '../utils/change_profile_photo.dart';
import '../utils/profile_icons.dart';

/// The Profile page, which is also Settings: photo, name and poll handle,
/// then the Settings and More rows.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _isDeletingAccount = false;
  bool _isLoggingOut = false;

  Future<void> _deleteAccount() async {
    if (_isDeletingAccount) return;
    final confirmed = await confirmAccountDeletion(context);
    if (!confirmed || !mounted) return;

    setState(() => _isDeletingAccount = true);
    try {
      await ref.read(authControllerProvider.notifier).deleteAccount();
    } catch (_) {
      if (mounted) {
        AppSnackBar.show(
          context,
          'Could not delete your account. Please try again.',
          type: AppSnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isDeletingAccount = false);
    }
  }

  /// Account details appended to support emails so we can find the profile.
  String _accountDetails() {
    final user = ref.read(authControllerProvider).valueOrNull?.user;
    final platform = switch (Theme.of(context).platform) {
      TargetPlatform.iOS => 'iOS',
      TargetPlatform.android => 'Android',
      final other => other.name,
    };
    return [
      '---',
      'Please keep these details so we can find your account:',
      if (user != null && user.shareCode.isNotEmpty)
        'Share code: ${user.shareCode}',
      if (user != null) 'User ID: ${user.id}',
      'Platform: $platform',
    ].join('\n');
  }

  /// "I need help": support questions and safety reports (App Review 1.2).
  void _needHelp() {
    emailSupport(
      context,
      subject: 'Hamme support',
      body:
          'How can we help? If you are reporting a safety concern, tell us '
          'who was involved, when it happened, and where in the app you saw '
          'it.\n\n\n${_accountDetails()}',
    );
  }

  Future<void> _logoutForOnboardingPreview() async {
    if (_isLoggingOut) return;
    setState(() => _isLoggingOut = true);
    try {
      await ref.read(authControllerProvider.notifier).logout();
      // The router redirects signed-out users to onboarding automatically.
    } catch (_) {
      if (mounted) {
        AppSnackBar.show(
          context,
          'Could not log out. Please try again.',
          type: AppSnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isLoggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) leaveSettingsPage(context);
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Column(
            children: [
              const SettingsHeader(title: 'Profile'),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
                  children: [
                    const _ProfileHeader(),
                    const SizedBox(height: 24),
                    const Center(child: _FollowOnInstagramButton()),
                    TurnOnNotificationsBanner(
                      subtitle: TTexts.turnOnNotificationsReactions,
                      margin: const EdgeInsets.only(top: 24),
                      color: SettingsColors.card(context),
                      textColor: SettingsColors.text(context),
                    ),
                    const SizedBox(height: 32),
                    SettingsSection(
                      title: 'Settings',
                      children: [
                        SettingsTile(
                          svgAsset: ProfileIcons.bell,
                          title: 'Notifications',
                          onTap: () => context.push(RoutePaths.notifications),
                        ),
                        SettingsTile(
                          svgAsset: ProfileIcons.star,
                          title: 'Hamme Pro',
                          onTap: () => context.push('/pro'),
                        ),
                        SettingsTile(
                          svgAsset: ProfileIcons.closeCircle,
                          title: 'Pause my link',
                          onTap: () => context.push(RoutePaths.pauseLink),
                        ),
                      ],
                    ),
                    const SizedBox(height: 26),
                    SettingsSection(
                      title: 'More',
                      children: [
                        SettingsTile(
                          svgAsset: ProfileIcons.mail,
                          title: 'I need help',
                          onTap: _needHelp,
                        ),
                        // Community guidelines and Blocked users aren't in
                        // the design but stay for App Review 1.2.
                        SettingsTile(
                          svgAsset: ProfileIcons.people,
                          title: 'Community guidelines',
                          onTap:
                              () =>
                                  context.push(RoutePaths.communityGuidelines),
                        ),
                        SettingsTile(
                          svgAsset: ProfileIcons.blocked,
                          title: 'Blocked users',
                          onTap: () => context.push(RoutePaths.blockedUsers),
                        ),
                        SettingsTile(
                          svgAsset: ProfileIcons.shield,
                          title: 'Safety resources',
                          onTap:
                              () => openExternalLink(
                                context,
                                kSafetyResourcesUrl,
                              ),
                        ),
                        SettingsTile(
                          svgAsset: ProfileIcons.terms,
                          title: 'Terms of use',
                          onTap:
                              () => openExternalLink(context, kTermsOfUseUrl),
                        ),
                        SettingsTile(
                          svgAsset: ProfileIcons.privacy,
                          title: 'Privacy policy',
                          onTap:
                              () =>
                                  openExternalLink(context, kPrivacyPolicyUrl),
                        ),
                        SettingsTile(
                          svgAsset: ProfileIcons.trash,
                          keepSvgColors: true,
                          title: 'Delete account',
                          foregroundColor: SettingsColors.destructive,
                          onTap: _isDeletingAccount ? null : _deleteAccount,
                          trailing:
                              _isDeletingAccount
                                  ? const SizedBox(
                                    width: 24,
                                    child: CupertinoActivityIndicator(),
                                  )
                                  : null,
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Text(
                        'You can also email $kSupportEmail any time. '
                        '${CommunityRules.reviewPromise} '
                        '${CommunityRules.emergencyNotice}',
                        style: TextStyle(
                          fontFamily: TFonts.nunito,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: SettingsColors.sectionLabel,
                        ),
                      ),
                    ),
                    if (AppConstants.showDeveloperLogoutButton) ...[
                      const SizedBox(height: 16),
                      Center(
                        child: TextButton.icon(
                          onPressed:
                              _isLoggingOut
                                  ? null
                                  : _logoutForOnboardingPreview,
                          icon: const Icon(CupertinoIcons.arrow_right_square),
                          label: Text(
                            _isLoggingOut ? 'Logging out…' : 'Log out (dev)',
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: TColors.darkGrey,
                            textStyle: const TextStyle(
                              fontFamily: TFonts.nunito,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Profile photo with the camera badge, the user's name and `@shareCode`.
class _ProfileHeader extends ConsumerWidget {
  const _ProfileHeader();

  static const double _photoSize = 120;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).value?.user;
    final draft = ref.watch(onboardingDraftProvider).value;
    final isChanging = ref.watch(profilePhotoChangeInProgressProvider);

    final accountName = user?.name.trim() ?? '';
    final draftName = draft?.name?.trim() ?? '';
    final name =
        accountName.isNotEmpty
            ? accountName
            : (draftName.isNotEmpty ? draftName : 'Your profile');
    final shareCode = (user?.shareCode ?? '').trim().replaceAll('@', '');
    // The account photo first, then the one saved during onboarding (the
    // same source the home card uses).
    final photoUrl =
        (user?.avatarUrl?.isNotEmpty ?? false)
            ? user!.avatarUrl
            : draft?.profileImageUrl;
    final hasPhoto = photoUrl != null && photoUrl.isNotEmpty;
    final textColor = SettingsColors.text(context);

    return Column(
      children: [
        Semantics(
          button: true,
          label: 'Change profile photo',
          child: GestureDetector(
            onTap: isChanging ? null : () => changeProfilePhoto(context, ref),
            child: SizedBox(
              width: _photoSize,
              height: _photoSize,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: _photoSize,
                    height: _photoSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: SettingsColors.card(context),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child:
                        hasPhoto
                            ? Image.network(
                              photoUrl,
                              fit: BoxFit.cover,
                              errorBuilder:
                                  (_, _, _) => const _PhotoPlaceholder(),
                            )
                            : const _PhotoPlaceholder(),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child:
                          isChanging
                              ? const CupertinoActivityIndicator(radius: 8)
                              : SvgPicture.asset(
                                ProfileIcons.camera,
                                width: 24,
                                height: 24,
                              ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          name,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: TFonts.nunito,
            fontWeight: FontWeight.w700,
            fontSize: 20,
            color: textColor,
          ),
        ),
        if (shareCode.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '@$shareCode',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: TFonts.nunito,
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: Color(0xFF8092AA),
            ),
          ),
        ],
      ],
    );
  }
}

class _PhotoPlaceholder extends StatelessWidget {
  const _PhotoPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(
        CupertinoIcons.person_solid,
        size: 60,
        color: TColors.darkGrey,
      ),
    );
  }
}

/// Opens Hamme's Instagram ([hammeInstagramUrlProvider]) in the app or browser.
class _FollowOnInstagramButton extends ConsumerWidget {
  const _FollowOnInstagramButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final instagramUrl =
        ref.watch(hammeInstagramUrlProvider).valueOrNull ?? kHammeInstagramUrl;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48, maxWidth: 298),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            colors: [Color(0xFFFF0085), Color(0xFFFF5452)],
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: () => openExternalLink(context, instagramUrl),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Flexible(
                    child: Text(
                      'Follow us on instagram',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: TFonts.nunito,
                        fontWeight: FontWeight.w700,
                        fontSize: 20,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SvgPicture.asset(
                    ProfileIcons.chevronRight,
                    width: 22,
                    height: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
