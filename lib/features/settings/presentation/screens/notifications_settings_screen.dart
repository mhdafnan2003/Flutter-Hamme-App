import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../providers/settings_providers.dart';
import '../../../profile/presentation/utils/profile_icons.dart';
import '../widgets/settings_page_scaffold.dart';

class NotificationsSettingsScreen extends ConsumerStatefulWidget {
  const NotificationsSettingsScreen({super.key});

  @override
  ConsumerState<NotificationsSettingsScreen> createState() =>
      _NotificationsSettingsScreenState();
}

class _NotificationsSettingsScreenState
    extends ConsumerState<NotificationsSettingsScreen> {
  @override
  void initState() {
    super.initState();
    // The server decides which pushes are sent, and another device may have
    // changed the settings since they were saved here.
    unawaited(ref.read(notificationSettingsProvider.notifier).syncWithServer());
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(notificationSettingsProvider);
    final controller = ref.read(notificationSettingsProvider.notifier);

    return SettingsPageScaffold(
      title: 'Notifications',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 13, 20, 40),
        children: [
          Material(
            color: SettingsColors.card(context),
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                children: [
                  _SwitchRow(
                    svgAsset: ProfileIcons.message,
                    title: 'Reminders to post',
                    value: settings.reminders,
                    onChanged: controller.setReminders,
                  ),
                  // Match notifications follow this switch too.
                  _SwitchRow(
                    svgAsset: ProfileIcons.messageWrite,
                    title: 'New reactions',
                    value: settings.messages,
                    onChanged: controller.setNewReactions,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.svgAsset,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String svgAsset;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8.5),
        child: SettingsTile(
          svgAsset: svgAsset,
          title: title,
          onTap: () => onChanged(!value),
          trailing: SettingsSwitch(value: value, onChanged: onChanged),
        ),
      ),
    );
  }
}
