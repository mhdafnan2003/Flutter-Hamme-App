import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../providers/profile_providers.dart';
import '../../../../utils/constants/fonts.dart';
import '../../../../utils/popups/app_snack_bar.dart';
import '../../../profile/presentation/utils/profile_icons.dart';
import '../widgets/settings_page_scaffold.dart';

/// Pause or resume the user's poll link (no new reactions while paused).
class PauseLinkScreen extends ConsumerWidget {
  const PauseLinkScreen({super.key});

  Future<void> _setPaused(
    BuildContext context,
    WidgetRef ref,
    bool paused,
  ) async {
    try {
      await ref.read(linkPauseProvider.notifier).setPaused(paused);
    } catch (_) {
      if (context.mounted) {
        AppSnackBar.show(
          context,
          paused
              ? 'Could not pause your link. Please try again.'
              : 'Could not resume your link. Please try again.',
          type: AppSnackBarType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paused = ref.watch(linkPauseProvider);
    final textColor = SettingsColors.text(context);

    return SettingsPageScaffold(
      title: 'Pause my link',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 40, 20, 40),
        children: [
          Center(
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                color: SettingsColors.card(context),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: SvgPicture.asset(
                ProfileIcons.closeCircle,
                width: 40,
                height: 40,
                colorFilter: ColorFilter.mode(textColor, BlendMode.srcIn),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Stop receiving reactions',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: TFonts.nunito,
              fontWeight: FontWeight.w800,
              fontSize: 20,
              color: textColor,
            ),
          ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 30),
            child: Text(
              'You can pause your link to stop receiving reactions',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: TFonts.nunito,
                fontWeight: FontWeight.w600,
                fontSize: 18,
                color: textColor,
              ),
            ),
          ),
          const SizedBox(height: 60),
          Container(
            constraints: const BoxConstraints(minHeight: 60),
            padding: const EdgeInsets.fromLTRB(27, 6, 12, 6),
            decoration: BoxDecoration(
              color: SettingsColors.card(context),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Pause link',
                    style: TextStyle(
                      fontFamily: TFonts.nunito,
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                      color: textColor,
                    ),
                  ),
                ),
                paused.when(
                  data:
                      (value) => SettingsSwitch(
                        value: value,
                        onChanged: (next) => _setPaused(context, ref, next),
                      ),
                  loading:
                      () => const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: CupertinoActivityIndicator(),
                      ),
                  error:
                      (_, _) => TextButton(
                        onPressed: () => ref.invalidate(linkPauseProvider),
                        child: const Text('Retry'),
                      ),
                ),
              ],
            ),
          ),
          if (paused.valueOrNull == true) ...[
            const SizedBox(height: 12),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Your link is paused. People who open it can\'t react until '
                'you turn this off.',
                style: TextStyle(
                  fontFamily: TFonts.nunito,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: SettingsColors.sectionLabel,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
