import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/core/widgets/emoji_image.dart';
import 'package:hamme_app/features/shared/presentation/widgets/attention_effects.dart';
import 'package:hamme_app/features/shared/presentation/widgets/share_highlight.dart';
import 'package:hamme_app/utils/constants/fonts.dart';
import 'package:hamme_app/utils/constants/text_strings.dart';

/// The purple "Get new reactions" button on the empty Play and Matches pages.
///
/// Opens the Share tab, also from a page pushed on top of the tabs, and makes
/// the card with the Share button glow once.
class GetNewReactionsButton extends ConsumerWidget {
  const GetNewReactionsButton({super.key});

  static const double height = 68;
  static const double maxWidth = 337;

  static const _fill = Color(0xFF8C14FE);
  static const _border = Color(0xFFB160FF);
  static const _bottomShade = Color(0xFF460094);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void openShare() {
      ref.read(shareHighlightProvider.notifier).request();
      context.go('/home');
    }

    return Semantics(
      button: true,
      label: TTexts.getNewReactions,
      excludeSemantics: true,
      onTap: openShare,
      child: GestureDetector(
        onTap: openShare,
        child: PopEffect(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: maxWidth),
            child: Container(
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: _fill,
                borderRadius: BorderRadius.circular(height / 2),
                border: Border.all(color: _border, width: 3),
                boxShadow: const [
                  BoxShadow(color: _bottomShade, offset: Offset(0, 2)),
                ],
              ),
              child: const Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      EmojiImage(emoji: '👈', size: 28),
                      SizedBox(width: 6),
                      Text(
                        TTexts.getNewReactions,
                        style: TextStyle(
                          fontFamily: TFonts.nunito,
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
