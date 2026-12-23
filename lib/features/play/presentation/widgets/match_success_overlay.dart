import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hamme_app/features/matches/presentation/screens/match_reply_screen.dart';
import 'package:hamme_app/models/app_user.dart';
import 'package:hamme_app/models/interaction_result.dart';
import 'package:hamme_app/models/interaction_type.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:hamme_app/utils/constants/fonts.dart';

/// Look and wording of a match, per type.
class MatchThemeConfig {
  const MatchThemeConfig({
    required this.choiceText,
    this.bgGradient = _pinkGradient,
    this.solidBorder = _pink,
    this.socialPillColor = _pinkPill,
  });

  // Every match type is pink, as in the design. To give Friend or Frenemy its
  // own colors again, pass them in [fromType].
  static const _pink = Color(0xFFFF3C9E);
  static const _pinkGradient = [Color(0xFFCF59E7), _pink];
  static const _pinkPill = Color(0xFFF589DE);

  final List<Color> bgGradient;
  final Color solidBorder;
  final Color socialPillColor;
  final String choiceText;

  String get emojiAsset => switch (choiceText) {
    'Friend' => 'assets/icons/emoji_friend.png',
    'Frenemy' => 'assets/icons/emoji_frenemy.png',
    _ => 'assets/icons/emoji_crush.png',
  };

  // Frenemy's horns fill the image corners. Give them extra room inside
  // the circular badge so the white rim stays visible.
  double emojiSizeInCircle(double circleSize) =>
      choiceText == 'Frenemy' ? circleSize * 2 / 3 : circleSize - 6;

  static MatchThemeConfig fromType(InteractionType type) => switch (type) {
    InteractionType.crush => const MatchThemeConfig(choiceText: 'Crush'),
    InteractionType.friend => const MatchThemeConfig(choiceText: 'Friend'),
    InteractionType.frenemy => const MatchThemeConfig(choiceText: 'Frenemy'),
  };
}

/// Full-screen celebration shown immediately after a new match is created:
/// the match screen, with haptics on arrival.
class MatchSuccessOverlay extends StatefulWidget {
  const MatchSuccessOverlay({
    super.key,
    required this.result,
    required this.currentUserImageUrl,
    required this.onDismiss,
  });

  final InteractionResult result;
  final String? currentUserImageUrl;
  final VoidCallback onDismiss;

  @override
  State<MatchSuccessOverlay> createState() => _MatchSuccessOverlayState();
}

class _MatchSuccessOverlayState extends State<MatchSuccessOverlay> {
  @override
  void initState() {
    super.initState();
    _triggerMatchHaptics();
  }

  Future<void> _triggerMatchHaptics() async {
    HapticFeedback.mediumImpact();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    HapticFeedback.heavyImpact();
  }

  // The match, with gaps filled from the vote it came from.
  MatchRecord get _match {
    final vote = widget.result.interaction;
    final voter = AppUser(
      id: vote.fromUser ?? '',
      name: _firstText([vote.fromUserName, vote.fromUserUsername]),
      email: '',
      instagramId: vote.fromUserInstagramId ?? '',
      snapchatId: vote.fromUserSnapchatId ?? '',
      avatarUrl: vote.fromUserProfileImageUrl,
      shareCode: vote.fromUserShareCode ?? '',
    );
    final match = widget.result.match;
    if (match == null) {
      return MatchRecord(
        id: 'local:${vote.id}',
        type: vote.type,
        matchedUser: voter,
        createdAt: vote.createdAt,
      );
    }
    if (match.anonymous) return match;
    final user = match.matchedUser;
    return match.copyWith(
      matchedUser: user.copyWith(
        name: _firstText([user.name, voter.name]),
        avatarUrl: user.avatarUrl ?? voter.avatarUrl,
      ),
    );
  }

  static String _firstText(List<String?> options) => options
      .map((option) => option?.trim() ?? '')
      .firstWhere((option) => option.isNotEmpty, orElse: () => '');

  @override
  Widget build(BuildContext context) => MatchReplyScreen(
    match: _match,
    currentUserImageUrl: widget.currentUserImageUrl,
    onDismiss: widget.onDismiss,
    showSafetyActions: false,
  );
}

/// Brings the two matching profiles together with a short entrance animation.
class MatchAvatarPair extends StatefulWidget {
  const MatchAvatarPair({
    super.key,
    required this.currentUserImageUrl,
    required this.currentUserFallbackText,
    required this.otherImageUrl,
    required this.otherFallbackText,
    required this.ringColor,
    required this.centerIcon,
    this.avatarSize = 116,
    this.centerSize = 42,
    this.plainOtherAvatar = false,
    this.animate = true,
  });

  final String? currentUserImageUrl;
  final String currentUserFallbackText;
  final String? otherImageUrl;
  final String otherFallbackText;
  final Color ringColor;
  final Widget centerIcon;
  final double avatarSize;
  final double centerSize;
  final bool plainOtherAvatar;
  final bool animate;

  @override
  State<MatchAvatarPair> createState() => _MatchAvatarPairState();
}

class _MatchAvatarPairState extends State<MatchAvatarPair>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entranceController;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
      value: widget.animate ? 0 : 1,
    );
    if (widget.animate) _entranceController.forward();
  }

  @override
  void dispose() {
    _entranceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _entranceController,
      builder: (context, child) {
        final arrival = Curves.easeOutBack.transform(_entranceController.value);
        final centerScale = Curves.easeOutBack.transform(
          Interval(0.56, 1).transform(_entranceController.value),
        );

        return SizedBox(
          width: widget.avatarSize * 1.94,
          height: widget.avatarSize,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned(
                left: 0,
                child: Transform.translate(
                  offset: Offset(-190 * (1 - arrival), 0),
                  child: Transform.scale(
                    scale: 0.86 + (0.14 * arrival),
                    child: MatchAvatar(
                      imageUrl: widget.currentUserImageUrl,
                      fallbackText: widget.currentUserFallbackText,
                      ringColor: widget.ringColor,
                      size: widget.avatarSize,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                child: Transform.translate(
                  offset: Offset(190 * (1 - arrival), 0),
                  child: Transform.scale(
                    scale: 0.86 + (0.14 * arrival),
                    child: MatchAvatar(
                      imageUrl: widget.otherImageUrl,
                      fallbackText: widget.otherFallbackText,
                      ringColor: widget.ringColor,
                      size: widget.avatarSize,
                      plainCircle: widget.plainOtherAvatar,
                    ),
                  ),
                ),
              ),
              Transform.scale(
                scale: centerScale,
                child: Container(
                  width: widget.centerSize,
                  height: widget.centerSize,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: widget.centerIcon,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class MatchAvatar extends StatelessWidget {
  const MatchAvatar({
    super.key,
    required this.imageUrl,
    required this.fallbackText,
    required this.ringColor,
    this.size = 116,
    this.plainCircle = false,
  });

  final String? imageUrl;
  final String fallbackText;
  final Color ringColor;
  final double size;
  final bool plainCircle;

  Widget _fallback() => Container(
    color: const Color(0xFFF2F2F7),
    alignment: Alignment.center,
    child: Text(
      fallbackText.toUpperCase(),
      style: const TextStyle(
        fontFamily: TFonts.nunito,
        fontWeight: FontWeight.w900,
        fontSize: 32,
        color: Colors.black54,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: ringColor, shape: BoxShape.circle),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
        child:
            plainCircle
                ? const ClipOval(child: _BlurredSilhouette())
                : ClipOval(
                  child:
                      imageUrl != null && imageUrl!.isNotEmpty
                          ? Image.network(
                            imageUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => _fallback(),
                          )
                          : _fallback(),
                ),
      ),
    );
  }
}

/// Stand-in for an anonymous voter's photo (design node l4nUs): a blurred grey
/// silhouette. Never built from the real photo, so nothing can leak through.
class _BlurredSilhouette extends StatelessWidget {
  const _BlurredSilhouette();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const Key('anonymous-avatar-blur'),
      color: Colors.white,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = constraints.biggest.shortestSide;
          return ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: side * 0.06,
              sigmaY: side * 0.06,
              tileMode: TileMode.decal,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  top: side * 0.18,
                  child: Container(
                    width: side * 0.36,
                    height: side * 0.4,
                    decoration: const BoxDecoration(
                      color: Color(0xFFB9B4B4),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Positioned(
                  top: side * 0.62,
                  child: Container(
                    width: side * 0.78,
                    height: side * 0.6,
                    decoration: const BoxDecoration(
                      color: Color(0xFFCFCBCB),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
