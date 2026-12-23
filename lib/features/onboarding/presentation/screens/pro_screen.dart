import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/core/utils/app_exception.dart';
import 'package:hamme_app/core/constants/app_constants.dart';
import 'package:hamme_app/core/utils/link_launcher.dart';
import 'package:hamme_app/features/shared/presentation/widgets/attention_effects.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/providers/billing_providers.dart';
import 'package:hamme_app/providers/onboarding_providers.dart';
import 'package:hamme_app/providers/onboarding_photo_provider.dart';
import 'package:hamme_app/providers/onboarding_registration_provider.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hamme_app/utils/constants/colors.dart';
import 'package:hamme_app/utils/constants/fonts.dart';
import 'package:hamme_app/utils/constants/image_strings.dart';

import '../widgets/footer_link.dart';
import '../widgets/pro_feature.dart';
import '../widgets/went_pro_today.dart';
import 'package:hamme_app/utils/popups/app_snack_bar.dart';

class ProScreen extends ConsumerStatefulWidget {
  const ProScreen({
    super.key,
    this.isOnboarding = true,
    this.startPurchase = false,
  });

  /// When false, the screen acts as a standalone upgrade page reachable from
  /// the profile. It will not run onboarding/guest-register logic and will pop
  /// back instead of navigating to home.
  final bool isOnboarding;

  /// Opens the store's payment sheet at once, as if Continue was tapped.
  final bool startPurchase;

  @override
  ConsumerState<ProScreen> createState() => _ProScreenState();
}

class _ProScreenState extends ConsumerState<ProScreen> {
  bool _isSubmitting = false;
  bool _isStartingPurchase = false;
  bool _isRestoringProfile = false;
  String? _errorText;
  bool _leavingForPro = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _handleRegistrationError(ref.read(onboardingRegistrationProvider));
      if (ref.read(isProProvider)) {
        unawaited(_dismiss());
      } else if (widget.startPurchase) {
        unawaited(_buyPro());
      }
    });
  }

  /// The top-right close button. In the upgrade flow it simply dismisses the
  /// paywall; during onboarding it proceeds (skips Pro) to the home screen.
  Future<void> _dismiss() async {
    if (!widget.isOnboarding) {
      if (!mounted) return;
      if (_leavingForPro) return;
      _leavingForPro = true;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/home');
      }
      return;
    }
    await _completeOnboarding();
  }

  /// Starts a real in-app purchase for the Pro subscription.
  Future<void> _buyPro() async {
    if (widget.isOnboarding && !await _awaitRegistration()) return;
    if (!mounted) return;
    await ref.read(billingControllerProvider.notifier).buyPro();
  }

  /// A verified purchase completes onboarding. Close continues on the free plan.
  Future<void> _continueOnboardingWithPurchase() async {
    if (_isStartingPurchase) return;
    setState(() => _isStartingPurchase = true);
    try {
      await _buyPro();
    } finally {
      if (mounted) setState(() => _isStartingPurchase = false);
    }
  }

  Future<void> _restoreProProfile() async {
    if (_isRestoringProfile) return;
    setState(() {
      _isRestoringProfile = true;
      _errorText = null;
    });

    try {
      if (widget.isOnboarding && !await _awaitRegistration()) return;
      if (!mounted) return;
      final purchaseRestored =
          await ref.read(billingControllerProvider.notifier).restorePurchases();
      if (!purchaseRestored || !mounted) return;

      if (widget.isOnboarding) {
        await _completeOnboarding();
      } else if (mounted) {
        _showRestored();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText =
            error is AppException
                ? error.message
                : 'Could not restore Pro. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() => _isRestoringProfile = false);
      }
    }
  }

  void _showRestored() {
    AppSnackBar.show(
      context,
      'Pro restored to this profile.',
      type: AppSnackBarType.success,
    );
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Future<void> _confirmSubscriptionRestore() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Restore your Pro subscription?'),
            content: const Text(
              'An active Pro subscription was found on your store account. Link it to this Hamme profile? If it is linked to another profile, Pro access will move here. Your old profile and its data will not be restored. You will not be charged again.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Restore Pro'),
              ),
            ],
          ),
    );
    if (!mounted) return;
    final controller = ref.read(billingControllerProvider.notifier);
    if (confirmed != true) {
      controller.dismissRestore();
      return;
    }
    setState(() => _isRestoringProfile = true);
    final restored = await controller.confirmRestore();
    if (!mounted) return;
    setState(() => _isRestoringProfile = false);
    if (restored) {
      if (widget.isOnboarding) {
        await _completeOnboarding();
      } else {
        _showRestored();
      }
    }
  }

  /// Onboarding-only: finalize registration / profile sync, then go home.
  Future<void> _completeOnboarding() async {
    if (_isSubmitting) return;
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    final draft = ref.read(onboardingDraftProvider).value;
    if (draft == null) {
      setState(() {
        _isSubmitting = false;
        _errorText = 'Onboarding data missing. Please try again.';
      });
      return;
    }

    try {
      if (!await _awaitRegistration() || !mounted) return;

      // Retry a failed photo upload without holding up navigation to Home.
      unawaited(ref.read(onboardingPhotoUploadProvider.notifier).syncProfile());

      await ref.read(onboardingCompletionProvider.notifier).markComplete();
      debugPrint('[Onboarding] onboarding marked complete');
      if (!mounted) return;
      context.go('/home');
    } catch (e) {
      debugPrint('Onboarding completion failed: $e');
      if (!mounted) return;
      setState(() {
        _errorText =
            e is AppException
                ? e.message
                : 'Could not complete setup. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  bool _returningToUsername = false;

  void _handleRegistrationError(AsyncValue<bool> registration) {
    if (!widget.isOnboarding ||
        !registration.hasError ||
        _returningToUsername ||
        !mounted) {
      return;
    }
    final error = registration.error;
    if (error is AppException && error.isAccountBanned) return;
    _returningToUsername = true;
    context.go('/onboarding/social_media');
  }

  Future<bool> _awaitRegistration() async {
    if (ref.read(authControllerProvider).valueOrNull != null) return true;
    final success =
        await ref.read(onboardingRegistrationProvider.notifier).start();
    if (!mounted) return false;
    if (!success) {
      _handleRegistrationError(ref.read(onboardingRegistrationProvider));
    }
    return success;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<bool>>(onboardingRegistrationProvider, (_, next) {
      _handleRegistrationError(next);
    });
    final billing = ref.watch(billingControllerProvider);
    final isUpgrade = !widget.isOnboarding;
    final headerHeight = 156.0;
    // The design places the footer just above the home-indicator area rather
    // than adding a second bottom inset below an already padded footer.
    final footerBottomPadding = (MediaQuery.paddingOf(context).bottom - 5)
        .clamp(20.0, double.infinity);

    ref.listen<bool>(
      billingControllerProvider.select((s) => s.restoreRequired),
      (previous, next) {
        if (next && previous != true) unawaited(_confirmSubscriptionRestore());
      },
    );

    // A new Pro purchase can dismiss the paywall. A restored purchase goes
    // through the explicit confirmation flow to link this profile.
    ref.listen<bool>(isProProvider, (previous, next) {
      if (next == true && (previous != true)) {
        if (_isRestoringProfile ||
            ref.read(billingControllerProvider).restoreRequired) {
          return;
        }
        if (!mounted) return;
        AppSnackBar.show(
          context,
          'You are now Pro! 🎉',
          type: AppSnackBarType.success,
        );
        if (widget.isOnboarding) {
          unawaited(_completeOnboarding());
        } else {
          unawaited(_dismiss());
        }
      }
    });

    // The big CTA performs a real purchase in the upgrade flow and just
    // continues onboarding otherwise.
    final bool ctaBusy =
        billing.busy ||
        _isSubmitting ||
        _isStartingPurchase ||
        _isRestoringProfile;
    final String ctaLabel =
        billing.paymentAwaitingApproval
            ? 'Payment pending'
            : billing.verificationRequired
            ? 'Restore purchase'
            : billing.error != null
            ? 'Try again'
            : 'Continue';
    final Future<void> Function() onCta =
        isUpgrade ? _buyPro : _continueOnboardingWithPurchase;
    final String? errorText =
        _errorText ??
        billing.error ??
        (billing.paymentAwaitingApproval
            ? 'Your payment is pending with the store. Pro unlocks after approval. You can close this page; do not purchase again.'
            : null);

    return Scaffold(
      backgroundColor: TColors.white,
      body: Stack(
        children: [
          Column(
            children: [
              SizedBox(
                height: headerHeight,
                width: double.infinity,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: SvgPicture.asset(
                        TImages.proHeaderCurve,
                        fit: BoxFit.fill,
                      ),
                    ),
                    Positioned(
                      top: 78,
                      left: MediaQuery.sizeOf(context).width / 2 - 46.5,
                      child: Image.asset(
                        TImages.proHammeLogo,
                        width: 143,
                        height: 38,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                    // 44pt hit target at full opacity: App Review expects
                    // the free path out of a paywall to be easy to find.
                    Positioned(
                      top: 64,
                      right: 16,
                      child: GestureDetector(
                        key: const Key('pro-close'),
                        onTap: _dismiss,
                        behavior: HitTestBehavior.opaque,
                        child: Semantics(
                          button: true,
                          label: 'Close',
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(
                              child: SvgPicture.asset(
                                TImages.proClose,
                                width: 20,
                                height: 20,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      const horizontalPadding = 28.0;
                      const referenceGapTotal =
                          showWentProToday ? 158.0 : 148.0;
                      // Use a compact composition on shorter phones so the
                      // plan details and pinned legal actions fit together.
                      // A message under the button needs room too; without it
                      // the lines below were pushed out of view.
                      final errorStyle = TextStyle(
                        color:
                            billing.paymentAwaitingApproval &&
                                    billing.error == null
                                ? TColors.hammePrimary
                                : Colors.redAccent,
                        fontFamily: TFonts.nunito,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                        height: 16 / 12,
                      );
                      const errorGap = 6.0;
                      final errorHeight =
                          errorText == null
                              ? 0.0
                              : errorGap +
                                  measureText(
                                    context,
                                    errorText,
                                    errorStyle,
                                    maxWidth:
                                        constraints.maxWidth -
                                        2 * horizontalPadding,
                                  ).height;
                      final footerHeight = 19.0 + footerBottomPadding;
                      // Space left for the gaps when the full-size (492pt) or
                      // the compact (376pt) parts and the message are placed.
                      final room =
                          constraints.maxHeight - footerHeight - errorHeight;
                      final compact =
                          constraints.maxHeight < 608 ||
                          (errorText != null && room < 492 + 40);
                      // The smallest phones (320x568) must still show the
                      // price without scrolling.
                      final tiny =
                          constraints.maxHeight < 460 ||
                          (errorText != null && room < 376 + 20);
                      final titleHeight =
                          tiny
                              ? 44.0
                              : compact
                              ? 60.0
                              : 76.0;
                      final featureCardHeight =
                          tiny
                              ? 196.0
                              : compact
                              ? 214.0
                              : 308.0;
                      final featurePadding =
                          tiny
                              ? 9.0
                              : compact
                              ? 16.0
                              : 23.0;
                      final featureRowHeight = compact ? 52.0 : 62.0;
                      final featureGap =
                          tiny
                              ? 10.0
                              : compact
                              ? 12.0
                              : 38.0;
                      final lastFeatureGap =
                          tiny
                              ? 10.0
                              : compact
                              ? 12.0
                              : 36.0;
                      final ctaHeight =
                          tiny
                              ? 48.0
                              : compact
                              ? 56.0
                              : 62.0;
                      final billingHeight = 22.0;
                      final fixedContentHeight =
                          titleHeight +
                          featureCardHeight +
                          (showWentProToday ? WentProToday.height : 0) +
                          ctaHeight +
                          errorHeight +
                          billingHeight;
                      final gapScale = ((constraints.maxHeight -
                                  fixedContentHeight -
                                  footerHeight) /
                              referenceGapTotal)
                          .clamp(0.0, 1.25);

                      // One width for all rows, so they shrink by the same
                      // amount on narrow phones and keep equal text sizes.
                      final featureTextWidth =
                          ProFeature.widestText(context, const [
                            (
                              'See who reacted to you',
                              'Get hints to help you reveal your\nviewers.',
                            ),
                            (
                              'Unlimited Rewinds',
                              'Picked wrong? Go back and change\nyour pick.',
                            ),
                            (
                              'Unlimited Play',
                              'No waiting, Play every profile,\nanytime.',
                            ),
                          ]);

                      double gap(double referenceValue) =>
                          referenceValue * gapScale;
                      final ctaWidth =
                          (MediaQuery.sizeOf(context).width - 48)
                              .clamp(0.0, 345.0)
                              .toDouble();

                      return Column(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight:
                                      constraints.maxHeight - footerHeight,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: horizontalPadding,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(height: gap(40)),
                                      SizedBox(
                                        height: titleHeight,
                                        child: const _UnlockTitle(),
                                      ),
                                      SizedBox(height: gap(32)),
                                      Container(
                                        width: double.infinity,
                                        height: featureCardHeight,
                                        padding: EdgeInsets.fromLTRB(
                                          16,
                                          featurePadding,
                                          12,
                                          featurePadding,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEBEAFA),
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xFF9B6AFF),
                                          ),
                                        ),
                                        child: Column(
                                          children: [
                                            SizedBox(
                                              height: featureRowHeight,
                                              child: ProFeature(
                                                icon: const _ProFeatureIcon(
                                                  TImages.proEyes,
                                                ),
                                                title: 'See who reacted to you',
                                                subtitle:
                                                    'Get hints to help you reveal your\nviewers.',
                                                textWidth: featureTextWidth,
                                              ),
                                            ),
                                            SizedBox(height: featureGap),
                                            SizedBox(
                                              height: featureRowHeight,
                                              child: ProFeature(
                                                icon: const _ProFeatureIcon(
                                                  TImages.proRewind,
                                                ),
                                                title: 'Unlimited Rewinds',
                                                subtitle:
                                                    'Picked wrong? Go back and change\nyour pick.',
                                                textWidth: featureTextWidth,
                                              ),
                                            ),
                                            SizedBox(height: lastFeatureGap),
                                            SizedBox(
                                              height: featureRowHeight,
                                              child: ProFeature(
                                                icon: const _ProFeatureIcon(
                                                  TImages.proInfinity,
                                                ),
                                                title: 'Unlimited Play',
                                                subtitle:
                                                    'No waiting, Play every profile,\nanytime.',
                                                textWidth: featureTextWidth,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (showWentProToday) ...[
                                        SizedBox(height: gap(36)),
                                        const WentProToday(),
                                        SizedBox(height: gap(14)),
                                      ] else
                                        SizedBox(height: gap(40)),
                                      SizedBox(
                                        height: ctaHeight,
                                        child: OverflowBox(
                                          minWidth: ctaWidth,
                                          maxWidth: ctaWidth,
                                          minHeight: ctaHeight,
                                          maxHeight: ctaHeight,
                                          child: SizedBox(
                                            width: ctaWidth,
                                            height: ctaHeight,
                                            child: PopShimmerEffect(
                                              enabled: !ctaBusy,
                                              borderRadius:
                                                  BorderRadius.circular(33),
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  borderRadius:
                                                      BorderRadius.circular(33),
                                                  gradient:
                                                      const LinearGradient(
                                                        begin:
                                                            Alignment.topCenter,
                                                        end:
                                                            Alignment
                                                                .bottomCenter,
                                                        colors: [
                                                          Color(0xFF9F6FFF),
                                                          Color(0xFF7838FE),
                                                        ],
                                                      ),
                                                ),
                                                child: ElevatedButton(
                                                  onPressed:
                                                      ctaBusy
                                                          ? () {}
                                                          : () => onCta(),
                                                  style: ElevatedButton.styleFrom(
                                                    backgroundColor:
                                                        Colors.transparent,
                                                    shadowColor:
                                                        Colors.transparent,
                                                    // The app theme would add a
                                                    // thin blue line.
                                                    side: BorderSide.none,
                                                    padding: EdgeInsets.zero,
                                                    shape: RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            33,
                                                          ),
                                                    ),
                                                  ),
                                                  child:
                                                      ctaBusy &&
                                                              !billing
                                                                  .paymentAwaitingApproval
                                                          ? const SizedBox(
                                                            width: 24,
                                                            height: 24,
                                                            child: CircularProgressIndicator(
                                                              strokeWidth: 2.5,
                                                              valueColor:
                                                                  AlwaysStoppedAnimation<
                                                                    Color
                                                                  >(
                                                                    Colors
                                                                        .white,
                                                                  ),
                                                            ),
                                                          )
                                                          : Text(
                                                            ctaLabel,
                                                            style:
                                                                const TextStyle(
                                                                  fontFamily:
                                                                      TFonts
                                                                          .nunito,
                                                                  fontSize: 20,
                                                                  height:
                                                                      27 / 20,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w800,
                                                                  color: Color(
                                                                    0xFFFBFBFB,
                                                                  ),
                                                                ),
                                                          ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (errorText != null) ...[
                                        const SizedBox(height: errorGap),
                                        Text(
                                          errorText,
                                          style: errorStyle,
                                          textAlign: TextAlign.center,
                                        ),
                                      ],
                                      SizedBox(height: gap(12)),
                                      // The design's one line; the price comes
                                      // from the store. Renewal and cancel terms
                                      // are behind the Terms link below.
                                      SizedBox(
                                        height: 22,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            billing.proProduct != null
                                                ? 'pro renews for ${billing.proProduct!.price}/wk'
                                                : 'Loading price…',
                                            style: const TextStyle(
                                              fontFamily: TFonts.nunito,
                                              fontSize: 16,
                                              height: 22 / 16,
                                              fontWeight: FontWeight.w500,
                                              color: Color(0xFF98999A),
                                            ),
                                          ),
                                        ),
                                      ),
                                      SizedBox(height: gap(24)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            height: 19,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 44,
                              ),
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: FooterLink(
                                      label: 'Privacy',
                                      onTap:
                                          () => openExternalLink(
                                            context,
                                            kPrivacyPolicyUrl,
                                          ),
                                    ),
                                  ),
                                  FooterLink(
                                    label: 'Restore',
                                    onTap:
                                        billing.busy || _isRestoringProfile
                                            ? null
                                            : _restoreProProfile,
                                  ),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: FooterLink(
                                      label: 'Terms',
                                      onTap:
                                          () => openExternalLink(
                                            context,
                                            kTermsOfUseUrl,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(height: footerBottomPadding),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _UnlockTitle extends StatelessWidget {
  const _UnlockTitle();

  static const _titleStyle = TextStyle(
    fontFamily: TFonts.nunito,
    fontSize: 28,
    height: 38 / 28,
    fontWeight: FontWeight.w900,
    color: Colors.white,
  );

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (bounds) {
              return const LinearGradient(
                colors: [Color(0xFF9000FF), Color(0xFFD200BD)],
              ).createShader(bounds);
            },
            child: const Text(
              'Unlock Unlimited',
              textAlign: TextAlign.center,
              style: _titleStyle,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (bounds) {
                  return const LinearGradient(
                    colors: [Color(0xFF9000FF), Color(0xFFD200BD)],
                  ).createShader(bounds);
                },
                child: const Text('Access ', style: _titleStyle),
              ),
              Image.asset(
                TImages.proUnlocked,
                width: 28,
                height: 28,
                filterQuality: FilterQuality.high,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A 32pt feature emoji, exported from the design at 4x.
class _ProFeatureIcon extends StatelessWidget {
  const _ProFeatureIcon(this.asset);

  final String asset;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      asset,
      width: 32,
      height: 32,
      filterQuality: FilterQuality.high,
    );
  }
}
