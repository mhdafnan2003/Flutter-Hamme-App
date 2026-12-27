import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../providers/notification_permission_providers.dart';
import 'notification_prompt_sheet.dart';

/// Raises the "Allow notifications" sheet once the Share tab has been in view
/// for [delay] while the phone blocks our notifications.
///
/// Wraps the tab shell: a page or a dialog on top of it holds the sheet back,
/// and the wait starts again when the Share tab is back in view.
class NotificationPromptHost extends ConsumerStatefulWidget {
  const NotificationPromptHost({
    required this.onShareTab,
    required this.child,
    super.key,
  });

  static const delay = Duration(seconds: 3);

  final bool onShareTab;
  final Widget child;

  @override
  ConsumerState<NotificationPromptHost> createState() =>
      _NotificationPromptHostState();
}

class _NotificationPromptHostState
    extends ConsumerState<NotificationPromptHost> {
  Timer? _timer;
  bool _inView = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(notificationPermissionProvider, (_, _) => _update());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also changes when a page or dialog covers the tabs.
    _inView = ModalRoute.of(context)?.isCurrent ?? true;
    _update();
  }

  @override
  void didUpdateWidget(NotificationPromptHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  bool get _wanted =>
      _inView &&
      widget.onShareTab &&
      !_busy &&
      ref.read(notificationPermissionProvider) == false;

  void _update() {
    if (!_wanted) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer(NotificationPromptHost.delay, () {
      _timer = null;
      unawaited(_show());
    });
  }

  Future<void> _show() async {
    if (!_wanted) return;
    _busy = true;
    try {
      if (!await NotificationPromptHistory.isDue()) return;
      if (!mounted || !_inView || !widget.onShareTab) return;
      await NotificationPromptHistory.markShown();
      if (!mounted) return;
      final allow = await showNotificationPromptSheet(context);
      if (allow == true && mounted) await turnOnNotifications(ref);
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
