import 'package:flutter/material.dart';

import '../../../../core/widgets/emoji_image.dart';
import '../../../../core/widgets/gradient_button.dart';
import '../../../../utils/constants/fonts.dart';
import '../../../../utils/constants/image_strings.dart';
import '../../../../utils/constants/text_strings.dart';
import '../../../shared/presentation/widgets/attention_effects.dart';

/// Raises the "Allow notifications" sheet from the bottom. True when the user
/// taps Allow, null when they close it.
Future<bool?> showNotificationPromptSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.white,
    barrierColor: Colors.black.withValues(alpha: 0.4),
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 450),
      reverseDuration: Duration(milliseconds: 250),
    ),
    // The sheet's default text style spaces letters out, the design does not.
    builder:
        (_) => DefaultTextStyle.merge(
          style: const TextStyle(letterSpacing: 0),
          child: const NotificationPromptSheet(),
        ),
  );
}

class NotificationPromptSheet extends StatelessWidget {
  const NotificationPromptSheet({super.key});

  static const _circleColor = Color(0xFFF0F5FF);

  @override
  Widget build(BuildContext context) {
    // The design leaves 61 below the button, home indicator included.
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        top: 40,
        bottom: bottomInset > 37 ? bottomInset + 24 : 61,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            key: const Key('notification-prompt-circle'),
            width: 120,
            height: 120,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: _circleColor,
              shape: BoxShape.circle,
            ),
            child: Image.asset(
              TImages.notificationBell,
              width: 73,
              height: 73,
              excludeFromSemantics: true,
            ),
          ),
          const SizedBox(height: 39),
          const Padding(
            // Less on the right, so narrow phones break the line as designed.
            padding: EdgeInsets.only(left: 55, right: 24),
            child: SizedBox(
              width: double.infinity,
              child: Text(
                TTexts.notificationPromptTitle,
                style: TextStyle(
                  fontFamily: TFonts.nunito,
                  fontWeight: FontWeight.w700,
                  fontSize: 22,
                  height: 30 / 22,
                  color: Colors.black,
                ),
              ),
            ),
          ),
          const SizedBox(height: 21),
          for (final (index, text) in TTexts.notificationPromptItems.indexed)
            Padding(
              padding: EdgeInsets.fromLTRB(39, index == 0 ? 0 : 12, 39, 0),
              child: _PromptItem(text),
            ),
          const SizedBox(height: 30),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: PopShimmerEffect(
              borderRadius: BorderRadius.circular(40),
              child: GradientButton(
                label: TTexts.notificationPromptAllow,
                fontSize: 20,
                onTap: () => Navigator.of(context).pop(true),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PromptItem extends StatelessWidget {
  const _PromptItem(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4)],
      ),
      child: EmojiText(
        text,
        style: const TextStyle(
          fontFamily: TFonts.nunito,
          fontWeight: FontWeight.w600,
          fontSize: 16,
          height: 22 / 16,
          color: Colors.black,
        ),
      ),
    );
  }
}
