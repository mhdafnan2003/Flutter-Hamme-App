import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../providers/notification_permission_providers.dart';
import '../../../../utils/constants/fonts.dart';
import '../../../../utils/constants/image_strings.dart';
import '../../../../utils/constants/text_strings.dart';

/// "Turn on Notifications" with a switch. Takes no space while notifications
/// are on, see [notificationsOffProvider].
class TurnOnNotificationsBanner extends ConsumerStatefulWidget {
  const TurnOnNotificationsBanner({
    required this.subtitle,
    this.margin = EdgeInsets.zero,
    this.color = const Color(0xFFF5F5F6),
    this.textColor = Colors.black,
    super.key,
  });

  final String subtitle;
  final EdgeInsets margin;
  final Color color;
  final Color textColor;

  @override
  ConsumerState<TurnOnNotificationsBanner> createState() =>
      _TurnOnNotificationsBannerState();
}

class _TurnOnNotificationsBannerState
    extends ConsumerState<TurnOnNotificationsBanner> {
  /// The switch shows on while the phone asks, and falls back if refused.
  bool _turningOn = false;

  Future<void> _turnOn() async {
    if (_turningOn) return;
    setState(() => _turningOn = true);
    try {
      await turnOnNotifications(ref);
    } finally {
      if (mounted) setState(() => _turningOn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child:
          ref.watch(notificationsOffProvider)
              ? Padding(padding: widget.margin, child: _card())
              : const SizedBox(width: double.infinity),
    );
  }

  Widget _card() {
    return MergeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _turnOn,
        child: Container(
          key: const Key('turn-on-notifications'),
          constraints: const BoxConstraints(minHeight: 99),
          padding: const EdgeInsets.fromLTRB(20, 14, 18, 14),
          decoration: BoxDecoration(
            color: widget.color,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(text: TTexts.turnOnNotifications),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 7),
                              child: Image.asset(
                                TImages.notificationBell,
                                width: 22,
                                height: 22,
                                excludeFromSemantics: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      style: TextStyle(
                        fontFamily: TFonts.nunito,
                        fontWeight: FontWeight.w800,
                        fontSize: 17.5,
                        color: widget.textColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: const TextStyle(
                        fontFamily: TFonts.nunito,
                        fontWeight: FontWeight.w500,
                        fontSize: 13.3,
                        height: 18.5 / 13.3,
                        color: Color(0xFF8E8E93),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              CupertinoSwitch(
                value: _turningOn,
                onChanged: (_) => _turnOn(),
                activeTrackColor: const Color(0xFF34C759),
                inactiveTrackColor: const Color(0xFFE2E2E5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
