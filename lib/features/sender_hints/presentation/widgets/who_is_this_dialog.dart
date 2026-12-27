import 'package:flutter/material.dart';

import '../../../../core/widgets/emoji_image.dart';
import '../../../../utils/constants/fonts.dart';

/// Asks once more after someone left the Pro page from "Who sent this".
/// Returns true for "I WANT TO KNOW"; "NO" and a tap outside return false.
Future<bool> showWhoIsThisDialog(BuildContext context, {String? name}) async {
  final wantsToKnow = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => WhoIsThisDialog(name: name),
  );
  return wantsToKnow == true;
}

class WhoIsThisDialog extends StatelessWidget {
  const WhoIsThisDialog({super.key, this.name});

  /// The signed-in user's own name; the question works without it.
  final String? name;

  static const _divider = Divider(
    height: 1,
    thickness: 1,
    color: Color(0xFFD1D1D6),
  );

  static const _textStyle = TextStyle(
    fontFamily: TFonts.nunito,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    height: 1.5,
    color: Colors.black,
  );

  String get _question {
    const rest = 'you sure\nyou don’t want to know\nwho’s this? 😳';
    final name = this.name?.trim() ?? '';
    return name.isEmpty ? 'Are $rest' : '$name!!! are $rest';
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      constraints: const BoxConstraints(maxWidth: 268),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: EmojiText(
                _question,
                textAlign: TextAlign.center,
                style: _textStyle,
              ),
            ),
            _divider,
            _Answer(
              label: 'I WANT TO KNOW',
              color: const Color(0xFFFF3B30),
              onPressed: () => Navigator.of(context).pop(true),
            ),
            _divider,
            _Answer(
              label: 'NO',
              color: Colors.black,
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer({
    required this.label,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size.fromHeight(52),
        shape: const RoundedRectangleBorder(),
        textStyle: WhoIsThisDialog._textStyle.copyWith(
          fontWeight: FontWeight.w800,
        ),
      ),
      child: Text(label),
    );
  }
}
