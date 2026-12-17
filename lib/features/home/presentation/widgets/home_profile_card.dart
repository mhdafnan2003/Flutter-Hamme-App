import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/providers/onboarding_providers.dart';
import 'package:hamme_app/features/profile/presentation/utils/change_profile_photo.dart';
import 'package:hamme_app/utils/constants/colors.dart';
import 'package:hamme_app/utils/constants/fonts.dart';
import 'package:hamme_app/utils/constants/text_strings.dart';
import 'package:hamme_app/utils/constants/image_strings.dart';

class HomeProfileCard extends ConsumerStatefulWidget {
  const HomeProfileCard({super.key});

  @override
  ConsumerState<HomeProfileCard> createState() => _HomeProfileCardState();
}

class _HomeProfileCardState extends ConsumerState<HomeProfileCard> {
  Uint8List? _lastLocalAvatarBytes;

  @override
  Widget build(BuildContext context) {
    final draft =
        ref.watch(onboardingDraftProvider).value ?? const OnboardingDraft();
    final profileName =
        (draft.name != null && draft.name!.trim().isNotEmpty)
            ? draft.name!.trim()
            : TTexts.homeProfileName;
    final profileImageUrl = draft.profileImageUrl;
    final username = draft.username?.trim();
    final hasUsername = username != null && username.isNotEmpty;
    final hasProfileImage =
        profileImageUrl != null && profileImageUrl.isNotEmpty;
    // During onboarding, show the image the user just selected immediately.
    // The Cloudinary URL replaces this preview after the background upload
    // finishes.
    final selectedOnboardingImage = ref.watch(onboardingProfileImageProvider);
    final isChangingPhoto = ref.watch(profilePhotoChangeInProgressProvider);
    if (selectedOnboardingImage != null) {
      _lastLocalAvatarBytes = selectedOnboardingImage.bytes;
    }

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: TColors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 40,
                spreadRadius: -8,
              ),
            ],
          ),
          child: Column(
            children: [
              Container(
                width: double.infinity,
                height: 134,
                decoration: const BoxDecoration(
                  color: Color(0xFFA678FF),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                ),
                child: Stack(
                  children: [
                    Positioned(
                      top: 8,
                      right: 12,
                      child: Semantics(
                        button: true,
                        label: 'Edit profile',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => context.push('/profile'),
                          child: SizedBox(
                            width: 32,
                            height: 32,
                            child: Center(
                              child: SvgPicture.asset(
                                'assets/icons/home_edit.svg',
                                width: 24,
                                height: 24,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.only(bottom: hasUsername ? 12 : 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              profileName,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: TFonts.nunito,
                                fontWeight: FontWeight.w800,
                                fontSize: 20,
                                height: 1.35,
                                color: TColors.white,
                              ),
                            ),
                            if (hasUsername)
                              Text(
                                username.startsWith('@')
                                    ? username
                                    : '@$username',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: TFonts.nunito,
                                  fontWeight: FontWeight.w500,
                                  fontSize: 12,
                                  height: 4 / 3,
                                  color: TColors.white,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  TTexts.homePrompt,
                  style: TextStyle(
                    fontFamily: TFonts.nunito,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    height: 25 / 18,
                    color: Colors.black,
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          top: -53,
          // Tapping the photo changes it (the picker opens directly).
          child: Semantics(
            button: true,
            label: 'Change profile photo',
            child: GestureDetector(
              onTap:
                  isChangingPhoto
                      ? null
                      : () => changeProfilePhoto(context, ref),
              child: Stack(
            children: [
              Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: TColors.hammeSurface,
                ),
                child:
                    selectedOnboardingImage != null
                        ? ClipOval(
                          child: Image.memory(
                            selectedOnboardingImage.bytes,
                            fit: BoxFit.cover,
                            width: 120,
                            height: 120,
                          ),
                        )
                        : hasProfileImage
                        ? ClipOval(
                          child: Image.network(
                            profileImageUrl,
                            fit: BoxFit.cover,
                            width: 120,
                            height: 120,
                            loadingBuilder: (context, child, loadingProgress) {
                              if (loadingProgress != null &&
                                  _lastLocalAvatarBytes != null) {
                                return Image.memory(
                                  _lastLocalAvatarBytes!,
                                  fit: BoxFit.cover,
                                  width: 120,
                                  height: 120,
                                );
                              }
                              return child;
                            },
                            frameBuilder: (context, child, frame, _) {
                              if (frame != null &&
                                  _lastLocalAvatarBytes != null) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted) {
                                    setState(
                                      () => _lastLocalAvatarBytes = null,
                                    );
                                  }
                                });
                              }
                              return child;
                            },
                          ),
                        )
                        : const Icon(
                          CupertinoIcons.person_solid,
                          size: 60,
                          color: TColors.grey,
                        ),
              ),
              if (draft.socialPlatform != null &&
                  draft.socialPlatform!.isNotEmpty)
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child: Image.asset(
                      draft.socialPlatform == TTexts.socialInstagram
                          ? TImages.instagramIcon
                          : TImages.snapchatIcon,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) {
                        return Container(
                          decoration: BoxDecoration(
                            color:
                                draft.socialPlatform == TTexts.socialSnapchat
                                    ? TColors.snapchatYellow
                                    : TColors.hammePrimary,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            draft.socialPlatform == TTexts.socialInstagram
                                ? CupertinoIcons.camera_fill
                                : CupertinoIcons.chat_bubble_fill,
                            color: Colors.white,
                            size: 20,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              if (isChangingPhoto)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.35),
                    ),
                    child: const Center(
                      child: CupertinoActivityIndicator(color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
            ),
          ),
        ),
      ],
    );
  }
}
