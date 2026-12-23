import 'package:flutter/material.dart';
import 'package:hamme_app/core/utils/social_launcher.dart';
import 'package:hamme_app/core/widgets/animated_spoiler.dart';
import 'package:hamme_app/core/widgets/app_close_circle_button.dart';
import 'package:hamme_app/features/matches/presentation/widgets/match_reply_actions.dart';
import 'package:hamme_app/features/play/presentation/widgets/match_success_overlay.dart'
    show MatchAvatarPair, MatchThemeConfig;
import 'package:hamme_app/features/safety/domain/models/safety_target.dart';
import 'package:hamme_app/features/safety/presentation/widgets/safety_actions.dart';
import 'package:hamme_app/features/safety/presentation/widgets/safety_menu_button.dart';
import 'package:hamme_app/features/sender_hints/presentation/widgets/see_hints_button.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:hamme_app/utils/constants/fonts.dart';

/// A match with its Reply (known person) or "Who sent this" (anonymous voter)
/// button. Opened from the Matches list, and used by MatchSuccessOverlay and
/// PollMatchOverlay for a match that was just made.
class MatchReplyScreen extends StatefulWidget {
  const MatchReplyScreen({
    super.key,
    required this.match,
    required this.currentUserImageUrl,
    this.onDismiss,
    this.showSafetyActions = true,
  });

  final MatchRecord match;
  final String? currentUserImageUrl;
  final VoidCallback? onDismiss;
  final bool showSafetyActions;

  @override
  State<MatchReplyScreen> createState() => _MatchReplyScreenState();
}

class _MatchReplyScreenState extends State<MatchReplyScreen> {
  MatchRecord get match => widget.match;
  String? get currentUserImageUrl => widget.currentUserImageUrl;

  bool get _isAnonymous => match.anonymous;

  void _dismiss() {
    if (widget.onDismiss != null) {
      widget.onDismiss!();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openSafetyActions(BuildContext context) {
    return showSafetyActions(
      context,
      SafetyTarget.match(match),
      onRemoved: () => _leaveRemovedMatch(context),
    );
  }

  // The match is gone (reported or blocked), so leave its detail screen.
  void _leaveRemovedMatch(BuildContext context) {
    if (!context.mounted) return;
    if (widget.onDismiss != null) {
      _dismiss();
      return;
    }
    final route = ModalRoute.of(context);
    if (route == null) return;
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else if (route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  // Anonymous matches come from anonymous web votes: the only ones with
  // Sender hints. Non-Pro users get the Pro page instead.
  Future<void> _openSenderHints(BuildContext context) async {
    final removed = await openSenderHints(context, match);
    if (removed && context.mounted) _leaveRemovedMatch(context);
  }

  @override
  Widget build(BuildContext context) {
    final user = match.matchedUser;
    final name = user.name.trim().isNotEmpty ? user.name.trim() : 'Someone';
    final theme = MatchThemeConfig.fromType(match.type);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: theme.bgGradient,
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Align(
                alignment: Alignment.center,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 74, 16, 74),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 361),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.topCenter,
                            children: [
                              Container(
                                margin: const EdgeInsets.only(top: 58),
                                height: 225,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(48),
                                  border: Border.all(
                                    color: theme.solidBorder,
                                    width: 8,
                                  ),
                                ),
                                child: Container(
                                  key: const Key('match-reply-card'),
                                  width: double.infinity,
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    58,
                                    16,
                                    12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(40),
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 8,
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      const SizedBox(
                                        height: 49,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            'It’s a Match!',
                                            style: TextStyle(
                                              fontFamily: TFonts.nunito,
                                              fontSize: 36,
                                              fontWeight: FontWeight.w900,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      SizedBox(
                                        height: 44,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: _ReplyDescription(
                                            name: name,
                                            choiceText: theme.choiceText,
                                            anonymous: _isAnonymous,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                child: MatchAvatarPair(
                                  currentUserImageUrl: currentUserImageUrl,
                                  currentUserFallbackText: 'Y',
                                  otherImageUrl:
                                      _isAnonymous ? null : user.avatarUrl,
                                  otherFallbackText: name.characters.first,
                                  ringColor: theme.solidBorder,
                                  centerIcon: Image.asset(
                                    theme.emojiAsset,
                                    width: theme.emojiSizeInCircle(42),
                                    height: theme.emojiSizeInCircle(42),
                                  ),
                                  plainOtherAvatar: _isAnonymous,
                                ),
                              ),
                            ],
                          ),
                          if (!_isAnonymous)
                            MatchReplyActions(
                              accounts: SocialAccounts.of(user),
                              switchColor: theme.socialPillColor,
                            ),
                          if (_isAnonymous) ...[
                            // Design l4nUs: 40pt below the card's outer rim.
                            const SizedBox(height: 40),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: RevealButton(
                                onPressed: () => _openSenderHints(context),
                              ),
                            ),
                          ],
                          const SizedBox(height: 30),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 24,
                top: 19,
                child: AppCloseCircleButton(onPressed: _dismiss),
              ),
              // Lines its 36pt circle up with the close button; the extra
              // 6pt on each side is tap target.
              if (widget.showSafetyActions)
                Positioned(
                  left: 18,
                  top: 13,
                  child: SafetyMenuButton(
                    onPressed: () => _openSafetyActions(context),
                    label:
                        _isAnonymous
                            ? 'Hide, report or block this anonymous voter'
                            : 'Report or block $name',
                    iconColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.25),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReplyDescription extends StatelessWidget {
  const _ReplyDescription({
    required this.name,
    required this.choiceText,
    required this.anonymous,
  });

  final String name;
  final String choiceText;
  final bool anonymous;

  static const _style = TextStyle(
    fontFamily: TFonts.nunito,
    fontSize: 16,
    fontWeight: FontWeight.w800,
    color: Colors.white,
    height: 1.4,
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (anonymous)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const AnimatedSpoiler(
                width: 92,
                height: 19,
                particleColor: Colors.white,
              ),
              Text(' also chose $choiceText.', style: _style),
            ],
          )
        else
          Text(
            '$name also chose $choiceText.',
            maxLines: 1,
            style: _style,
            textAlign: TextAlign.center,
          ),
        const Text(
          'You both want the same thing.',
          textAlign: TextAlign.center,
          style: _style,
        ),
      ],
    );
  }
}
