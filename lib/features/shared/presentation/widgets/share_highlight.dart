import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// True from the moment "Get new reactions" is tapped until the Share tab has
/// picked it up, so the glow plays once and not on a normal tab change.
final shareHighlightProvider = NotifierProvider<ShareHighlight, bool>(
  ShareHighlight.new,
);

class ShareHighlight extends Notifier<bool> {
  @override
  bool build() => false;

  void request() => state = true;

  void consume() => state = false;
}

/// Glows once around [child] when [shareHighlightProvider] is requested.
///
/// With reduced motion a still outline shows for the same time.
class ShareHighlightGlow extends ConsumerStatefulWidget {
  const ShareHighlightGlow({
    required this.child,
    this.borderRadius = 24,
    super.key,
  });

  static const glowDuration = Duration(seconds: 2);
  static const glowColor = Color(0xFF8C14FE);

  final Widget child;
  final double borderRadius;

  @override
  ConsumerState<ShareHighlightGlow> createState() => _ShareHighlightGlowState();
}

class _ShareHighlightGlowState extends ConsumerState<ShareHighlightGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: ShareHighlightGlow.glowDuration,
      // The outline must also stay for the full time with reduced motion.
      animationBehavior: AnimationBehavior.preserve,
    );
    // The Share tab may be built for the first time by the button itself.
    if (ref.read(shareHighlightProvider)) _playAfterFrame();
    ref.listenManual(shareHighlightProvider, (_, requested) {
      if (requested) _playAfterFrame();
    });
  }

  void _playAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !ref.read(shareHighlightProvider)) return;
      ref.read(shareHighlightProvider.notifier).consume();
      _controller.forward(from: 0);
      // On short phones the card can be below the visible part.
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        const color = ShareHighlightGlow.glowColor;
        final strength =
            !_controller.isAnimating
                ? 0.0
                : reduceMotion
                ? 1.0
                : math.sin(math.pi * _controller.value);
        return DecoratedBox(
          key: const Key('share-highlight'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            boxShadow:
                strength == 0 || reduceMotion
                    ? null
                    : [
                      BoxShadow(
                        color: color.withValues(alpha: 0.6 * strength),
                        blurRadius: 24,
                        spreadRadius: 3,
                      ),
                    ],
          ),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border:
                  strength == 0
                      ? null
                      : Border.all(
                        color: color.withValues(alpha: strength),
                        width: 2,
                      ),
            ),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}
