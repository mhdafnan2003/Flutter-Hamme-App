import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:hamme_app/core/constants/app_constants.dart';
import 'package:hamme_app/core/utils/link_launcher.dart';
import 'package:hamme_app/utils/constants/colors.dart';
import 'package:hamme_app/utils/constants/fonts.dart';

/// Small print under the first sign-up button: continuing is the agreement.
class TermsConsentText extends StatefulWidget {
  const TermsConsentText({super.key});

  @override
  State<TermsConsentText> createState() => _TermsConsentTextState();
}

class _TermsConsentTextState extends State<TermsConsentText> {
  late final _terms =
      TapGestureRecognizer()
        ..onTap = () => openExternalLink(context, kTermsOfUseUrl);
  late final _privacy =
      TapGestureRecognizer()
        ..onTap = () => openExternalLink(context, kPrivacyPolicyUrl);

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const link = TextStyle(decoration: TextDecoration.underline);
    return Text.rich(
      TextSpan(
        text: 'By continuing, you agree to our ',
        children: [
          TextSpan(text: 'Terms of Use', style: link, recognizer: _terms),
          const TextSpan(text: ' and have read and agreed to our '),
          TextSpan(text: 'Privacy Policy', style: link, recognizer: _privacy),
        ],
      ),
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontFamily: TFonts.nunito,
        fontWeight: FontWeight.w600,
        fontSize: 12,
        height: 16 / 12,
        color: TColors.hammeMutedText,
      ),
    );
  }
}
