import 'dart:math' as math;

import 'package:flutter/material.dart';

/// All values of the small button animations, to tune them in one place.
abstract final class AttentionEffects {
  static const double bounceHeight = 4;
  static const Duration bounceTime = Duration(milliseconds: 1600);

  static const double pulseScale = 1.04;
  static const Duration pulseTime = Duration(milliseconds: 1400);

  static const Duration shimmerSweep = Duration(milliseconds: 1200);
  static const Duration shimmerRest = Duration(milliseconds: 1800);
  static const Color shimmerColor = Color(0x66FFFFFF);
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

/// Lets a button grow a little and shrink back, over and over.
class PulseEffect extends StatelessWidget {
  const PulseEffect({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Loop(
    duration: AttentionEffects.pulseTime,
    builder:
        (_, t, child) => Transform.scale(
          scale:
              1 +
              (AttentionEffects.pulseScale - 1) *
                  (1 - math.cos(2 * math.pi * t)) /
                  2,
          child: child,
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
    final bandWidth = size.width * 0.35;
    final band = Rect.fromLTWH(
      (size.width + bandWidth) * progress - bandWidth,
      0,
      bandWidth,
      size.height,
    );
    final clear = AttentionEffects.shimmerColor.withValues(alpha: 0);
    canvas
      ..save()
      ..clipRRect(borderRadius.toRRect(Offset.zero & size))
      ..drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            begin: const Alignment(-1, -0.3),
            end: const Alignment(1, 0.3),
            colors: [clear, AttentionEffects.shimmerColor, clear],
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
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) {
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
