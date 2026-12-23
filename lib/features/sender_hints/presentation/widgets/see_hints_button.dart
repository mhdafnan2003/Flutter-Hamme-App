import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../models/match_record.dart';
import '../../../../providers/billing_providers.dart';
import '../../../../providers/onboarding_providers.dart';
import '../../../../routes/route_paths.dart';
import '../../../../utils/constants/fonts.dart';
import '../../../shared/presentation/widgets/attention_effects.dart';
import 'who_is_this_dialog.dart';

/// Opens Sender hints for an anonymous web-vote [match]. Someone without Pro
/// sees the Pro page first: buying it there continues to the hints, backing out
/// asks once more ([showWhoIsThisDialog]), and saying yes there starts the
/// payment right away. The backend checks Pro again.
///
/// Returns true when the user reported or blocked the voter from the hints
/// screen, so the caller can leave a screen that shows the match.
Future<bool> openSenderHints(BuildContext context, MatchRecord match) async {
  final container = ProviderScope.containerOf(context, listen: false);
  var page = '/pro';
  while (!container.read(isProProvider)) {
    await context.push(page);
    if (!context.mounted) return false;
    if (container.read(isProProvider)) break;
    final draft = await container.read(onboardingDraftProvider.future);
    if (!context.mounted) return false;
    final wantsToKnow = await showWhoIsThisDialog(context, name: draft.name);
    if (!wantsToKnow || !context.mounted) return false;
    page = '/pro?buy=1';
  }
  final removed = await context.push<bool>(
    RoutePaths.senderHints,
    extra: match,
  );
  return removed == true;
}

/// White "👀 Who sent this" pill (design node l4nUs), shown on every match that came
/// from an anonymous web vote, Pro or not. Pair it with [openSenderHints].
class RevealButton extends StatelessWidget {
  const RevealButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  static const label = 'Who sent this';
  static const _shape = StadiumBorder();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GrowShakeEffect(
        child: Container(
          key: const Key('reveal-button'),
          width: double.infinity,
          height: 62,
          decoration: const ShapeDecoration(
            color: Colors.white,
            shape: _shape,
            shadows: [BoxShadow(color: Color(0x40000000), blurRadius: 3.5)],
          ),
          child: Material(
            color: Colors.transparent,
            shape: _shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Image.asset(
                          'assets/images/pro/eyes.png',
                          width: 32,
                          height: 32,
                          filterQuality: FilterQuality.high,
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          label,
                          style: TextStyle(
                            fontFamily: TFonts.nunito,
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: Colors.black,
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
      ),
    );
  }
}
