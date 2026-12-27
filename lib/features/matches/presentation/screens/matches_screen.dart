import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/core/widgets/anonymous_photo.dart';
import 'package:hamme_app/core/utils/social_launcher.dart';
import 'package:hamme_app/core/widgets/animated_spoiler.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:hamme_app/providers/interaction_providers.dart';
import 'package:hamme_app/providers/onboarding_providers.dart';
import 'package:hamme_app/providers/safety_providers.dart';
import 'package:hamme_app/utils/constants/colors.dart';
import 'package:hamme_app/utils/constants/fonts.dart';
import 'package:hamme_app/utils/constants/text_strings.dart';
import 'package:hamme_app/utils/popups/app_snack_bar.dart';
import 'package:hamme_app/features/notifications/presentation/widgets/turn_on_notifications_banner.dart';
import 'package:hamme_app/features/shared/presentation/widgets/get_new_reactions_button.dart';
import 'package:hamme_app/features/shared/presentation/widgets/hamme_top_bar.dart';

import 'match_reply_screen.dart';

class MatchesScreen extends ConsumerStatefulWidget {
  const MatchesScreen({super.key});

  @override
  ConsumerState<MatchesScreen> createState() => _MatchesScreenState();
}

class _MatchesScreenState extends ConsumerState<MatchesScreen> {
  @override
  void initState() {
    super.initState();
    // build() creates matchesProvider (via visibleMatchesProvider), and that
    // first build already fetches. Refetch only when the list was loaded
    // earlier; invalidating a first fetch that is still in flight would send
    // a second request.
    if (ref.exists(matchesProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.invalidate(matchesProvider);
      });
    }
  }

  // Leaves the list at once and comes back if the server can't be reached.
  Future<void> _removeMatch(MatchRecord match) async {
    try {
      await ref.read(safetyControllerProvider.notifier).hideMatch(match);
    } catch (_) {
      if (!mounted) return;
      AppSnackBar.show(
        context,
        "Couldn't remove this match. Please try again.",
        type: AppSnackBarType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Hidden, reported and blocked matches drop out of this list at once.
    final matches = ref.watch(visibleMatchesProvider);
    final currentUserImageUrl =
        ref.watch(onboardingDraftProvider).value?.profileImageUrl;
    final isEmpty = matches.hasValue && matches.requireValue.isEmpty;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/home');
        }
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              // ── Top Bar ───────────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 2, 24, 0),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/home');
                        }
                      },
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: const BoxDecoration(
                          color: TColors.hammeSurface,
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: SvgPicture.asset(
                            'assets/icons/icon_line/matches_chevron_left.svg',
                            width: 9,
                            height: 16,
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: Center(child: const HammeWordmark())),
                    const SizedBox(width: 40),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              const TurnOnNotificationsBanner(
                subtitle: TTexts.turnOnNotificationsMatches,
                margin: EdgeInsets.fromLTRB(20, 15, 20, 0),
              ),

              // ── Match List ────────────────────────────────────────────────
              Expanded(
                child: matches.when(
                  data: (items) {
                    if (items.isEmpty) return const _EmptyMatchesView();
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 10),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 18),
                      itemBuilder: (_, index) {
                        final match = items[index];
                        return _MatchTile(
                          match: match,
                          currentUserImageUrl: currentUserImageUrl,
                          onDismiss: () => _removeMatch(match),
                        );
                      },
                    );
                  },
                  loading:
                      () => const Center(child: CupertinoActivityIndicator()),
                  error:
                      (error, _) => Center(
                        child: Text(
                          "Couldn't load your matches. Please try again later.",
                          style: const TextStyle(fontFamily: TFonts.nunito),
                        ),
                      ),
                ),
              ),

              // ── Footer ────────────────────────────────────────────────────
              if (!isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 21, top: 10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Image.asset(
                            'assets/images/matches_police_light.png',
                            width: 16,
                            height: 16,
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            'Matches vanish after 24 hours',
                            style: TextStyle(
                              fontFamily: TFonts.nunito,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFB2B2B2),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Purple grains that cover an anonymous person's name and account.
const _anonymousTextColor = Color(0xFF9A66FF);

class _MatchTile extends StatelessWidget {
  const _MatchTile({
    required this.match,
    required this.currentUserImageUrl,
    required this.onDismiss,
  });
  final MatchRecord match;
  final String? currentUserImageUrl;
  final VoidCallback onDismiss;

  void _openMatchDetails(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder:
            (_) => MatchReplyScreen(
              match: match,
              currentUserImageUrl: currentUserImageUrl,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = match.matchedUser;
    final isAnonymous = match.anonymous;
    final name = user.name.trim().isNotEmpty ? user.name.trim() : 'Someone';
    final account = switch (SocialAccounts.of(user).preferred) {
      SocialPlatform.instagram => 'ig: ${user.instagramId.trim()}',
      SocialPlatform.snapchat => 'snap: ${user.snapchatId.trim()}',
      null => '@${user.shareCode}',
    };

    return GestureDetector(
      onTap: () => _openMatchDetails(context),
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          // Avatar
          if (isAnonymous)
            const AnonymousPhoto(
              key: Key('match-avatar'),
              size: 52,
              crispEdge: false,
            )
          else
            Container(
              key: const Key('match-avatar'),
              width: 52,
              height: 52,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFE5E5EA),
              ),
              clipBehavior: Clip.antiAlias,
              child:
                  user.avatarUrl != null && user.avatarUrl!.isNotEmpty
                      ? Image.network(user.avatarUrl!, fit: BoxFit.cover)
                      : Center(
                        child: Text(
                          name.characters.first.toUpperCase(),
                          style: const TextStyle(
                            fontFamily: TFonts.nunito,
                            fontWeight: FontWeight.w900,
                            fontSize: 20,
                            color: Colors.black54,
                          ),
                        ),
                      ),
            ),
          const SizedBox(width: 16),

          // Name & Social
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isAnonymous) ...[
                  const AnimatedSpoiler(
                    width: 132,
                    height: 20,
                    particleColor: _anonymousTextColor,
                  ),
                  const SizedBox(height: 5),
                  const AnimatedSpoiler(
                    width: 96,
                    height: 14,
                    particleColor: _anonymousTextColor,
                    semanticLabel: 'Hidden anonymous social profile',
                  ),
                ] else ...[
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: TFonts.nunito,
                      fontWeight: FontWeight.w800,
                      fontSize: 20,
                      color: Colors.black,
                    ),
                  ),
                  Text(
                    account,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: TFonts.nunito,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: Colors.black,
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Close button
          GestureDetector(
            onTap: onDismiss,
            child: Container(
              key: const Key('match-close'),
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: Color(0xFFF2F2F7),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: SvgPicture.asset(
                'assets/icons/icon_line/close_bold.svg',
                width: 12,
                height: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyMatchesView extends StatelessWidget {
  const _EmptyMatchesView();

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(child: _BlurredRows()),
        // Positions are shares of the height, so they follow the phone size.
        // When the text is too tall for that, the page scrolls.
        LayoutBuilder(
          builder: (context, constraints) {
            final height = constraints.maxHeight;
            final buttonBottom = height * 0.23;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: height,
                  minWidth: constraints.maxWidth,
                ),
                child: Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        height * 0.248,
                        24,
                        buttonBottom + GetNewReactionsButton.height + 16,
                      ),
                      child: const _EmptyMatchesText(),
                    ),
                    Positioned(
                      left: 28,
                      right: 28,
                      bottom: buttonBottom,
                      child: const Center(child: GetNewReactionsButton()),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _EmptyMatchesText extends StatelessWidget {
  const _EmptyMatchesText();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          key: const Key('matches-empty-title'),
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'No matches yet ',
                style: TextStyle(
                  fontFamily: TFonts.nunito,
                  fontSize: 28,
                  height: 38 / 28,
                  fontWeight: FontWeight.w900,
                  color: TColors.hammepinkcolor,
                ),
              ),
              Image.asset(
                'assets/images/matches_pleading_face.png',
                width: 32,
                height: 32,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'A match happens when someone\npicks the same option as you',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: TFonts.nunito,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Colors.black,
            ),
          ),
        ),
      ],
    );
  }
}

/// Grey rows behind the empty page: sharp at the top, softer lower down.
class _BlurredRows extends StatelessWidget {
  const _BlurredRows();

  /// Edge blur of each row, in four steps. A blurred shadow of the row's shape
  /// is much cheaper on old phones than blurring the page itself.
  static const _blurPerRow = <double>[0, 0, 2, 2, 4, 4, 7, 7, 7];
  static const _color = Color(0xFFEBEBEB);

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 43, 24, 0),
      itemCount: _blurPerRow.length,
      separatorBuilder: (_, _) => const SizedBox(height: 16),
      itemBuilder:
          (_, index) => Center(
            child: Container(
              key: Key('matches-skeleton-$index'),
              width: 297,
              height: 56,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(color: _color, blurRadius: _blurPerRow[index]),
                ],
              ),
            ),
          ),
    );
  }
}
