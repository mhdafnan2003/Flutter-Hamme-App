import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../providers/safety_providers.dart';
import '../../../../utils/popups/app_snack_bar.dart';
import '../../domain/models/report_result.dart';
import '../../domain/models/safety_target.dart';
import '../safety_error_message.dart';
import 'report_sheet.dart';
import 'safety_dialogs.dart';

enum _SafetyAction { hide, report, block }

enum _Outcome { done, gone, failed }

/// Opens "Report user / Block user" for [target] and runs the flow the user
/// picks. With [offerHide], a vote can also be hidden without reporting it.
///
/// The item leaves Play, Inbox and Matches as soon as the user confirms. If
/// the request then fails it comes back and the user is offered a retry.
/// [onRemoved] runs once the server has confirmed and this flow's sheets and
/// dialogs are closed — use it to leave a screen that shows the item.
Future<void> showSafetyActions(
  BuildContext context,
  SafetyTarget target, {
  bool offerHide = true,
  VoidCallback? onRemoved,
}) async {
  // Resolve these up front: the card or row that opened the flow leaves the
  // tree as soon as its item is hidden.
  final controller = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(safetyControllerProvider.notifier);
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.maybeOf(context);

  final action = await showCupertinoModalPopup<_SafetyAction>(
    context: context,
    builder:
        (sheetContext) => CupertinoActionSheet(
          title: Text(_sheetTitle(target)),
          actions: [
            if (offerHide && target.canHide)
              CupertinoActionSheetAction(
                onPressed:
                    () => Navigator.of(sheetContext).pop(_SafetyAction.hide),
                child: const Text('Hide this vote'),
              ),
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed:
                  () => Navigator.of(sheetContext).pop(_SafetyAction.report),
              child: const Text(SafetyTexts.report),
            ),
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed:
                  () => Navigator.of(sheetContext).pop(_SafetyAction.block),
              child: const Text(SafetyTexts.block),
            ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.of(sheetContext).pop(),
            child: safetyNeutralLabel(sheetContext, 'Cancel'),
          ),
        ),
  );
  if (action == null || !navigator.mounted) return;

  await _runAction(
    action,
    controller: controller,
    navigator: navigator,
    messenger: messenger,
    target: target,
    onRemoved: onRemoved,
  );
}

/// Runs the "Report user" flow for [target] straight away, without the action
/// sheet: the same report sheet, server call and confirmation as
/// [showSafetyActions]. Used where Report has its own button (Sender hints).
Future<void> reportSafetyTarget(
  BuildContext context,
  SafetyTarget target, {
  VoidCallback? onRemoved,
}) => _runDirect(context, _SafetyAction.report, target, onRemoved);

/// Runs the "Block user" flow for [target] straight away: the same confirmation,
/// retry and server call as [showSafetyActions].
Future<void> blockSafetyTarget(
  BuildContext context,
  SafetyTarget target, {
  VoidCallback? onRemoved,
}) => _runDirect(context, _SafetyAction.block, target, onRemoved);

Future<void> _runDirect(
  BuildContext context,
  _SafetyAction action,
  SafetyTarget target,
  VoidCallback? onRemoved,
) {
  final controller = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(safetyControllerProvider.notifier);
  return _runAction(
    action,
    controller: controller,
    navigator: Navigator.of(context, rootNavigator: true),
    messenger: ScaffoldMessenger.maybeOf(context),
    target: target,
    onRemoved: onRemoved,
  );
}

Future<void> _runAction(
  _SafetyAction action, {
  required SafetyController controller,
  required NavigatorState navigator,
  required ScaffoldMessengerState? messenger,
  required SafetyTarget target,
  VoidCallback? onRemoved,
}) async {
  switch (action) {
    case _SafetyAction.hide:
      final outcome = await _runWithRetry(
        navigator,
        failureTitle: "Couldn't hide this vote",
        run: () => controller.hide(target),
      );
      if (outcome == _Outcome.failed) return;
      onRemoved?.call();
      AppSnackBar.showOn(
        messenger,
        outcome == _Outcome.gone ? _goneMessage(target) : 'Vote hidden.',
        type: AppSnackBarType.success,
      );

    case _SafetyAction.report:
      final outcome = await showReportSheet(navigator.context, target);
      if (outcome == null) return;
      onRemoved?.call();
      if (outcome.alreadyRemoved) {
        AppSnackBar.showOn(messenger, _goneMessage(target));
      } else if (navigator.mounted) {
        await showSafetyResult(
          navigator.context,
          SafetyTexts.result(
            target.name,
            reported: true,
            blocked: outcome.blocked,
          ),
          details: [
            SafetyTexts.reportReview,
            if (outcome.blockRequested && !outcome.blocked)
              SafetyTexts.couldNotBlock,
          ].join('\n\n'),
        );
      }

    case _SafetyAction.block:
      final confirmed = await confirmSafetyAction(
        navigator.context,
        SafetyTexts.confirmBlock,
      );
      if (!confirmed || !navigator.mounted) return;
      var blocked = false;
      final outcome = await _runWithRetry(
        navigator,
        failureTitle: "Couldn't block ${target.subject}",
        run: () async => blocked = await controller.block(target),
      );
      if (outcome == _Outcome.failed) return;
      onRemoved?.call();
      if (outcome == _Outcome.gone) {
        AppSnackBar.showOn(messenger, _goneMessage(target));
      } else if (navigator.mounted) {
        await showSafetyResult(
          navigator.context,
          blocked
              ? SafetyTexts.result(target.name, blocked: true)
              : SafetyTexts.couldNotBlock,
        );
      }
  }
}

String _sheetTitle(SafetyTarget target) {
  final isMatch = target.matchId != null;
  if (target.anonymous) return isMatch ? 'Anonymous match' : 'Anonymous vote';
  final name = target.name;
  if (name == null) return isMatch ? 'Match' : 'Vote';
  return isMatch ? name : 'Vote from $name';
}

String _goneMessage(SafetyTarget target) {
  if (target.interactionId == null) return 'This person is no longer on Hamme.';
  return target.matchId == null
      ? 'This vote was already removed.'
      : 'This match was already removed.';
}

/// Runs [run] until it succeeds, the item turns out to be gone already, or the
/// user gives up after an error.
Future<_Outcome> _runWithRetry(
  NavigatorState navigator, {
  required String failureTitle,
  required Future<void> Function() run,
}) async {
  while (true) {
    try {
      await run();
      return _Outcome.done;
    } on SafetyTargetGoneException {
      return _Outcome.gone;
    } catch (error) {
      if (!navigator.mounted) return _Outcome.failed;
      final retry = await showCupertinoDialog<bool>(
        context: navigator.context,
        builder:
            (dialogContext) => CupertinoAlertDialog(
              title: Text(failureTitle),
              content: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(safetyErrorMessage(error)),
              ),
              actions: [
                CupertinoDialogAction(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: safetyNeutralLabel(dialogContext, 'Cancel'),
                ),
                CupertinoDialogAction(
                  isDefaultAction: true,
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Try again'),
                ),
              ],
            ),
      );
      if (retry != true) return _Outcome.failed;
    }
  }
}
