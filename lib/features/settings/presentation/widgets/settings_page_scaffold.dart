import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../../../utils/constants/fonts.dart';
import '../../../profile/presentation/utils/profile_icons.dart';

/// Colours of the Profile + Settings design, with dark-theme variants.
abstract final class SettingsColors {
  static const Color sectionLabel = Color(0xFF868B94);
  static const Color destructive = Color(0xFFFF0000);
  static const Color switchOn = Color(0xFF34C759);
  static const Color switchOff = Color(0xFFE2E2E5);

  static Color card(BuildContext context) =>
      _isDark(context) ? const Color(0xFF242428) : const Color(0xFFF6F7F9);

  static Color iconCircle(BuildContext context) =>
      _isDark(context) ? const Color(0xFF34343A) : const Color(0xFFE7EBEE);

  static Color text(BuildContext context) =>
      _isDark(context) ? Colors.white : Colors.black;

  static bool _isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;
}

/// Goes back, or home when this page was opened directly (e.g. a deep link).
void leaveSettingsPage(BuildContext context) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go('/home');
  }
}

/// The new-design page header: a back chevron and a centred title.
class SettingsHeader extends StatelessWidget {
  const SettingsHeader({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final color = SettingsColors.text(context);
    return SizedBox(
      height: 63,
      width: double.infinity,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 64),
            child: Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: TFonts.nunito,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
          Positioned(
            left: 12,
            child: IconButton(
              tooltip: 'Back',
              onPressed: () => leaveSettingsPage(context),
              icon: SvgPicture.asset(
                ProfileIcons.chevronLeft,
                width: 24,
                height: 24,
                colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsPageScaffold extends StatelessWidget {
  const SettingsPageScaffold({
    required this.title,
    required this.child,
    super.key,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) leaveSettingsPage(context);
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Column(
            children: [SettingsHeader(title: title), Expanded(child: child)],
          ),
        ),
      ),
    );
  }
}

/// A labelled group of rows on a rounded grey card.
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    required this.title,
    required this.children,
    this.icon,
    super.key,
  });

  final String title;
  final IconData? icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 8),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, color: SettingsColors.sectionLabel, size: 18),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontFamily: TFonts.nunito,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: SettingsColors.sectionLabel,
                  ),
                ),
              ),
            ],
          ),
        ),
        Material(
          color: SettingsColors.card(context),
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: children),
          ),
        ),
      ],
    );
  }
}

/// One row: a round icon, a title and (by default) an arrow.
///
/// Give the icon as a design SVG ([svgAsset]) or an [icon].
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    required this.title,
    this.icon,
    this.svgAsset,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.foregroundColor,
    this.keepSvgColors = false,
    super.key,
  });

  final IconData? icon;
  final String? svgAsset;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color? foregroundColor;

  /// Keep the SVG's own colours (e.g. the red trash can).
  final bool keepSvgColors;

  @override
  Widget build(BuildContext context) {
    final color = foregroundColor ?? SettingsColors.text(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 18, 8),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: SettingsColors.iconCircle(context),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child:
                    svgAsset != null
                        ? SvgPicture.asset(
                          svgAsset!,
                          width: 20,
                          height: 20,
                          colorFilter:
                              keepSvgColors
                                  ? null
                                  : ColorFilter.mode(color, BlendMode.srcIn),
                        )
                        : Icon(icon, size: 20, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: TFonts.nunito,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                        color: color,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontFamily: TFonts.nunito,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: SettingsColors.sectionLabel,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing ??
                  SvgPicture.asset(
                    ProfileIcons.arrowRight,
                    width: 24,
                    height: 24,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The design's iOS-style switch (green when on).
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Switch.adaptive(
      value: value,
      onChanged: onChanged,
      activeTrackColor: SettingsColors.switchOn,
      inactiveTrackColor: SettingsColors.switchOff,
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    );
  }
}
