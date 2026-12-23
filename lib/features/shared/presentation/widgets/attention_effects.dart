import 'dart:math' as math;

import 'package:flutter/material.dart';

/// All values of the small button animations, to tune them in one place.
abstract final class AttentionEffects {
  static const double bounceHeight = 4;
  static const Duration bounceTime = Duration(milliseconds: 1600);

  // Measured from the client's clips. Each step is (milliseconds since the
  // loop started, value); the value stays the same between two equal steps.

  /// "Get new reactions" and the "rewind" clip: a dip, a quick pop, a dip.
  static const Duration popTime = Duration(milliseconds: 2000);
  static const List<(int, double)> popScale = [
    (0, 1),
    (130, 1.005),
    (330, 0.986),
    (490, 1.05),
    (680, 0.986),
    (880, 1.005),
    (1080, 1),
  ];

  /// "Who sent this": grows, shakes left and right twice, shrinks, rests.
  static const Duration growShakeTime = Duration(milliseconds: 2000);
  static const List<(int, double)> growShakeScale = [
    (0, 1),
    (420, 1.1),
    (900, 1.1),
    (1350, 1),
  ];
  static const List<(int, double)> growShakeDegrees = [
    (0, 0),
    (230, 0),
    (450, -2),
    (570, 2),
    (700, -2),
    (830, 2),
    (1030, 0),
  ];

  /// The light of the "rewind" clip: a sharp slanted edge with a soft tail.
  static const Duration shimmerSweep = Duration(milliseconds: 500);
  static const Duration shimmerRest = Duration(milliseconds: 700);
  static const Color shimmerColor = Color(0x4DFFFFFF);
  static const double shimmerTail = 0.4;
  static const double shimmerSlant = 0.44;
}

/// Lets a photo hop up a little, over and over.
class BounceEffect extends StatelessWidget {
  const BounceEffect({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Loop(
    duration: AttentionEffects.bounceTime,
    builder:
        (_, t, child) => Transform.translate(
          offset: Offset(
            0,
            -AttentionEffects.bounceHeight * math.sin(math.pi * t),
          ),
          child: child,
        ),
    child: child,
  );
}

/// Value of [steps] at [t] (0 to 1) of a loop that takes [loop].
double _valueAt(List<(int, double)> steps, Duration loop, double t) {
  final ms = t * loop.inMilliseconds;
  for (var i = 1; i < steps.length; i++) {
    final (start, from) = steps[i - 1];
    final (end, to) = steps[i];
    if (ms < end) {
      final part = Curves.easeInOut.transform((ms - start) / (end - start));
      return from + (to - from) * part;
    }
  }
  return steps.last.$2;
}

/// Lets a button pop up quickly, then rest.
class PopEffect extends StatelessWidget {
  const PopEffect({required this.child, this.enabled = true, super.key});

  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) => _Loop(
    duration: AttentionEffects.popTime,
    enabled: enabled,
    builder:
        (_, t, child) => Transform.scale(
          scale: _valueAt(
            AttentionEffects.popScale,
            AttentionEffects.popTime,
            t,
          ),
          child: child,
        ),
    child: child,
  );
}

/// The "rewind" clip: [PopEffect] and [ShimmerEffect] together.
class PopShimmerEffect extends StatelessWidget {
  const PopShimmerEffect({
    required this.child,
    required this.borderRadius,
    this.enabled = true,
    super.key,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool enabled;

  @override
  Widget build(BuildContext context) => PopEffect(
    enabled: enabled,
    child: ShimmerEffect(
      enabled: enabled,
      borderRadius: borderRadius,
      child: child,
    ),
  );
}

/// Lets a button grow, shake left and right, shrink back, then rest.
class GrowShakeEffect extends StatelessWidget {
  const GrowShakeEffect({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Loop(
    duration: AttentionEffects.growShakeTime,
    builder:
        (_, t, child) => Transform.rotate(
          angle:
              _valueAt(
                AttentionEffects.growShakeDegrees,
                AttentionEffects.growShakeTime,
                t,
              ) *
              math.pi /
              180,
          child: Transform.scale(
            scale: _valueAt(
              AttentionEffects.growShakeScale,
              AttentionEffects.growShakeTime,
              t,
            ),
            child: child,
          ),
        ),
    child: child,
  );
}

/// Sweeps a light band over a button, then rests before the next sweep.
class ShimmerEffect extends StatelessWidget {
  const ShimmerEffect({
    required this.child,
    required this.borderRadius,
    this.enabled = true,
    super.key,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool enabled;

  static final _cycle =
      AttentionEffects.shimmerSweep + AttentionEffects.shimmerRest;
  static final _sweepShare =
      AttentionEffects.shimmerSweep.inMilliseconds / _cycle.inMilliseconds;

  @override
  Widget build(BuildContext context) => _Loop(
    duration: _cycle,
    enabled: enabled,
    builder:
        (_, t, child) => CustomPaint(
          foregroundPainter: _ShimmerPainter(
            progress: (t / _sweepShare).clamp(0.0, 1.0),
            borderRadius: borderRadius,
          ),
          child: child,
        ),
    child: child,
  );
}

class _ShimmerPainter extends CustomPainter {
  _ShimmerPainter({required this.progress, required this.borderRadius});

  final double progress;
  final BorderRadius borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final tail = size.width * AttentionEffects.shimmerTail;
    final slant = size.height * AttentionEffects.shimmerSlant;
    // From just before the left end until the tail has left the right end.
    final edge = (size.width + tail + slant) * progress - slant;
    final band = Rect.fromLTWH(edge - tail, 0, tail, size.height);
    canvas
      ..save()
      ..clipRRect(borderRadius.toRRect(Offset.zero & size))
      // Leans the band to the right at the top.
      ..translate(slant, 0)
      ..skew(-AttentionEffects.shimmerSlant, 0)
      ..drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            colors: [
              AttentionEffects.shimmerColor.withValues(alpha: 0),
              AttentionEffects.shimmerColor,
            ],
          ).createShader(band),
      )
      ..restore();
  }

  // Taps belong to the button below.
  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_ShimmerPainter old) =>
      old.progress != progress || old.borderRadius != borderRadius;
}

/// Runs [builder] with 0 to 1 again and again.
///
/// Stands still at 0 when the phone asks for reduced motion. On a hidden tab or
/// below another page Flutter mutes the ticker, so nothing runs there.
class _Loop extends StatefulWidget {
  const _Loop({
    required this.duration,
    required this.builder,
    required this.child,
    this.enabled = true,
  });

  final bool enabled;
  final Duration duration;
  final ValueWidgetBuilder<double> builder;
  final Widget child;

  @override
  State<_Loop> createState() => _LoopState();
}

class _LoopState extends State<_Loop> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startOrStop();
  }

  @override
  void didUpdateWidget(_Loop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _startOrStop();
  }

  void _startOrStop() {
    // Android reports "Remove animations" in MediaQuery; the iPhone's "Reduce
    // Motion" has its own flag.
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .reduceMotion;
    if (!widget.enabled || reduceMotion) {
      _controller.value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ValueListenableBuilder(
      valueListenable: _controller,
      builder: widget.builder,
      child: widget.child,
    ),
  );
}
