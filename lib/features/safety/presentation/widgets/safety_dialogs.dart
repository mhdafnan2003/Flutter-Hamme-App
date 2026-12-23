import 'package:flutter/cupertino.dart';

/// Every text of the report and block flow that the design prescribes.
abstract final class SafetyTexts {
  static const report = 'Report user';
  static const block = 'Block user';

  static const confirmBlock = 'Are you sure you want to block this user?';
  static const confirmReport = 'Are you sure you want to report this user?';
  static const confirmBlockAndReport =
      'Are you sure you want to block and report this user?';

  static const reportReview =
      'Thanks for letting us know. Our team reviews every report within 24 '
      'hours.';
  static const couldNotBlock = 'This user could not be blocked.';

  /// What the server confirmed, without a [name] for an anonymous person.
  static String result(
    String? name, {
    bool reported = false,
    bool blocked = false,
  }) {
    final who = name == null ? 'This user' : "'$name'";
    final what = [if (blocked) 'blocked', if (reported) 'reported'];
    return '$who has been ${what.join(' and ')}';
  }
}

/// Label of a button that changes nothing. Blue as designed: the app theme
/// would tint it purple.
Widget safetyNeutralLabel(BuildContext context, String text) => Text(
  text,
  style: TextStyle(color: CupertinoColors.systemBlue.resolveFrom(context)),
);

/// Asks [question] with Cancel (blue) and Yes (red).
Future<bool> confirmSafetyAction(BuildContext context, String question) async {
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder:
        (dialogContext) => CupertinoAlertDialog(
          title: Text(question),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: safetyNeutralLabel(dialogContext, 'Cancel'),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Yes'),
            ),
          ],
        ),
  );
  return confirmed == true;
}

/// Shows the result of a report or block to the user who did it.
Future<void> showSafetyResult(
  BuildContext context,
  String message, {
  String? details,
}) {
  return showCupertinoDialog<void>(
    context: context,
    builder:
        (dialogContext) => CupertinoAlertDialog(
          title: Text(message),
          content:
              details == null
                  ? null
                  : Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(details),
                  ),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: safetyNeutralLabel(dialogContext, 'Back'),
            ),
          ],
        ),
  );
}
