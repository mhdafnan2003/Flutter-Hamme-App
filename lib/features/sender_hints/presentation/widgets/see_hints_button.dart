import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../models/match_record.dart';
import '../../../../providers/billing_providers.dart';
import '../../../../routes/route_paths.dart';
import '../../../../utils/constants/fonts.dart';
import 'sender_hints_pro_badge.dart';

/// Opens Sender hints for an anonymous web-vote [match]: the Pro page for a
/// non-Pro user, the hints screen otherwise. The backend checks Pro again.
///
/// Returns true when the user reported or blocked the voter from the hints
/// screen, so the caller can leave a screen that shows the match.
Future<bool> openSenderHints(BuildContext context, MatchRecord match) async {
  final isPro = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(isProProvider);
  if (!isPro) {
    await context.push('/pro');
    return false;
  }
  final removed = await context.push<bool>(
    RoutePaths.senderHints,
    extra: match,
  );
  return removed == true;
}

/// "See hints" (with a PRO badge), shown on every match that came from an
/// anonymous web vote, Pro or not.
class SeeHintsButton extends StatelessWidget {
  const SeeHintsButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('see-hints-button'),
      width: double.infinity,
      height: 62,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          elevation: 0,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/images/pro/eyes.png',
                width: 24,
                height: 24,
                filterQuality: FilterQuality.high,
              ),
              const SizedBox(width: 8),
              const Text(
                'See hints',
                style: TextStyle(
                  fontFamily: TFonts.nunito,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              const SenderHintsProBadge(shadow: false),
            ],
          ),
        ),
      ),
    );
  }
}
