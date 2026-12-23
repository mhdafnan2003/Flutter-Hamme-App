import 'package:flutter/material.dart';

import '../../../../core/utils/social_launcher.dart';
import '../../../../utils/constants/fonts.dart';
import '../../../../utils/popups/app_snack_bar.dart';

/// Black Reply button under a match, which opens the other person's social
/// profile. The Instagram/Snapchat switch shows only when they added both.
class MatchReplyActions extends StatefulWidget {
  const MatchReplyActions({
    super.key,
    required this.accounts,
    required this.switchColor,
  });

  final SocialAccounts accounts;
  final Color switchColor;

  @override
  State<MatchReplyActions> createState() => _MatchReplyActionsState();
}

class _MatchReplyActionsState extends State<MatchReplyActions> {
  SocialPlatform? _selected;

  SocialPlatform? get _platform {
    final selected = _selected;
    if (selected != null && widget.accounts.has(selected)) return selected;
    return widget.accounts.preferred;
  }

  static String _icon(SocialPlatform? platform) =>
      platform == SocialPlatform.snapchat
          ? 'assets/icons/snap-fill.png'
          : 'assets/icons/insta-outline-white.png';

  Future<void> _reply() async {
    final platform = _platform;
    if (platform == null) {
      AppSnackBar.show(
        context,
        'This match hasn’t added an Instagram or Snapchat handle yet.',
      );
      return;
    }
    await widget.accounts.openOrExplain(context, platform);
  }

  Widget _switch() {
    final platform = _platform;
    return Container(
      key: const Key('match-social-pill'),
      width: 84,
      height: 38,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(19),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final option in SocialPlatform.values)
            Semantics(
              label: 'Reply on ${option.label}',
              selected: option == platform,
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _selected = option),
                child: Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: option == platform ? widget.switchColor : null,
                    shape: BoxShape.circle,
                  ),
                  child: Image.asset(
                    _icon(option),
                    width: 20,
                    height: 20,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.accounts.hasBoth) ...[
          const SizedBox(height: 48),
          _switch(),
          const SizedBox(height: 16),
        ] else
          const SizedBox(height: 40),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            key: const Key('match-reply-button'),
            width: double.infinity,
            height: 62,
            child: ElevatedButton.icon(
              onPressed: _reply,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                // The app theme would add a thin blue line around the button.
                side: BorderSide.none,
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
                elevation: 0,
              ),
              icon: Image.asset(
                _icon(_platform),
                width: 24,
                height: 24,
                color: Colors.white,
              ),
              label: const Text(
                'Reply',
                style: TextStyle(
                  fontFamily: TFonts.nunito,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
